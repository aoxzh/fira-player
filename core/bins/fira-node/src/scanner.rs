// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Background library scan scheduler and source registration (`NOD-02`).

use fira_core::{FiraCore, IngestStats};
use fira_types::{now_ms, FiraError, Result, SourceConfig, SourceKind};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{watch, RwLock};
use tracing::{error, info, warn};

/// Snapshot of background scanner status exposed by `/api/v1/info` and `/api/v1/library/summary`.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ScanStatus {
    /// Whether a scan is currently in progress.
    pub is_scanning: bool,
    /// Number of completed scan cycles since node start.
    pub total_scans: u64,
    /// Unix timestamp (ms) when the most recent scan started.
    pub last_started_at: Option<i64>,
    /// Unix timestamp (ms) when the most recent scan finished.
    pub last_finished_at: Option<i64>,
    /// Newly added files in the most recent scan.
    pub last_added: u64,
    /// Updated files in the most recent scan.
    pub last_updated: u64,
    /// Error summary if the most recent scan failed on one or more sources.
    pub last_error: Option<String>,
}

/// Result of a triggered scan pass across all enabled sources.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct ScanRunResult {
    /// Whether a scan was executed (`false` if another scan was already running).
    pub executed: bool,
    /// Number of enabled sources scanned.
    pub sources_scanned: usize,
    /// Total files added across sources.
    pub added: u64,
    /// Total files updated across sources.
    pub updated: u64,
    /// Non-fatal per-source errors encountered.
    pub errors: Vec<String>,
}

/// Coordinates media directory registration, manual scans, and periodic background scans.
pub struct ScanManager {
    core: FiraCore,
    scanning: AtomicBool,
    status: RwLock<ScanStatus>,
}

impl ScanManager {
    /// Create a scan manager backed by the shared [`FiraCore`] instance.
    pub fn new(core: FiraCore) -> Self {
        Self {
            core,
            scanning: AtomicBool::new(false),
            status: RwLock::new(ScanStatus::default()),
        }
    }

    /// Ensure each configured local media directory is registered as a `SourceKind::Local` source.
    pub async fn ensure_media_dirs_registered(&self, media_dirs: &[PathBuf]) -> Result<usize> {
        if media_dirs.is_empty() {
            return Ok(0);
        }
        let existing = self.core.library().list_sources().await?;
        let mut added = 0usize;

        for dir in media_dirs {
            let dir_str = dir.to_string_lossy().to_string();
            let already_exists = existing.iter().any(|src| {
                src.config.kind == SourceKind::Local
                    && src
                        .config
                        .addresses
                        .iter()
                        .any(|addr| normalize_dir_cmp(addr) == normalize_dir_cmp(&dir_str))
            });
            if already_exists {
                continue;
            }

            let name = dir
                .file_name()
                .and_then(|n| n.to_str())
                .filter(|n| !n.trim().is_empty())
                .map(|n| format!("Node Media ({n})"))
                .unwrap_or_else(|| "Node Media".to_string());

            let cfg = SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name,
                addresses: vec![dir_str.clone()],
                root_path: "/".to_string(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
            };

            match self.core.add_source(cfg).await {
                Ok(id) => {
                    info!(source_id = id.0, path = %dir_str, "registered local media directory");
                    added += 1;
                }
                Err(err) => {
                    warn!(path = %dir_str, error = %err, "failed to register media directory");
                }
            }
        }

        Ok(added)
    }

    /// Current scanner status snapshot.
    pub async fn status(&self) -> ScanStatus {
        self.status.read().await.clone()
    }

    /// Scan all enabled sources sequentially, coalescing overlapping triggers.
    pub async fn scan_all(&self, probe_headers: bool) -> Result<ScanRunResult> {
        if self
            .scanning
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return Ok(ScanRunResult {
                executed: false,
                ..Default::default()
            });
        }

        struct ResetGuard<'a>(&'a AtomicBool);
        impl Drop for ResetGuard<'_> {
            fn drop(&mut self) {
                self.0.store(false, Ordering::Release);
            }
        }
        let _reset = ResetGuard(&self.scanning);

        let started_at = now_ms();
        {
            let mut st = self.status.write().await;
            st.is_scanning = true;
            st.last_started_at = Some(started_at);
        }

        let sources = match self.core.library().list_sources().await {
            Ok(s) => s,
            Err(err) => {
                let mut st = self.status.write().await;
                st.is_scanning = false;
                st.last_finished_at = Some(now_ms());
                st.last_error = Some(err.to_string());
                return Err(err);
            }
        };

        let mut total = IngestStats::default();
        let mut sources_scanned = 0usize;
        let mut errors = Vec::new();

        for source in sources {
            if !source.config.enabled {
                continue;
            }
            let Some(source_id) = source.config.id else {
                continue;
            };
            sources_scanned += 1;
            match self.core.scan_source(source_id, probe_headers).await {
                Ok(stats) => {
                    total.added += stats.added;
                    total.updated += stats.updated;
                    info!(
                        source_id = source_id.0,
                        added = stats.added,
                        updated = stats.updated,
                        "source scan completed"
                    );
                }
                Err(err) => {
                    warn!(source_id = source_id.0, error = %err, "source scan failed");
                    errors.push(format!("source {}: {}", source_id.0, err.message));
                }
            }
        }

        let finished_at = now_ms();
        {
            let mut st = self.status.write().await;
            st.is_scanning = false;
            st.total_scans = st.total_scans.saturating_add(1);
            st.last_finished_at = Some(finished_at);
            st.last_added = total.added;
            st.last_updated = total.updated;
            st.last_error = if errors.is_empty() {
                None
            } else {
                Some(errors.join("; "))
            };
        }

        Ok(ScanRunResult {
            executed: true,
            sources_scanned,
            added: total.added,
            updated: total.updated,
            errors,
        })
    }

    /// Spawn the periodic background scan loop. Returns immediately when `interval_secs == 0`.
    pub fn spawn_background_scheduler(
        self: &Arc<Self>,
        interval_secs: u64,
        mut shutdown_rx: watch::Receiver<bool>,
    ) -> Option<tokio::task::JoinHandle<()>> {
        if interval_secs == 0 {
            info!("periodic background scanner disabled (interval = 0)");
            return None;
        }
        let manager = Arc::clone(self);
        let period = Duration::from_secs(interval_secs);

        Some(tokio::spawn(async move {
            info!(interval_secs, "background scan scheduler started");
            let mut ticker = tokio::time::interval(period);
            // Skip immediate tick; run an initial delayed warmup scan instead so startup is fast.
            ticker.tick().await;

            // Initial startup scan after 5 seconds unless shutdown happens first.
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_secs(5)) => {
                    if let Err(err) = manager.scan_all(true).await {
                        error!(error = %err, "initial background scan error");
                    }
                }
                _ = wait_for_shutdown(&mut shutdown_rx) => {
                    info!("background scan scheduler stopped before initial scan");
                    return;
                }
            }

            loop {
                tokio::select! {
                    _ = ticker.tick() => {
                        if let Err(err) = manager.scan_all(true).await {
                            error!(error = %err, "periodic background scan error");
                        }
                    }
                    _ = wait_for_shutdown(&mut shutdown_rx) => {
                        info!("background scan scheduler shutting down");
                        break;
                    }
                }
            }
        }))
    }
}

async fn wait_for_shutdown(rx: &mut watch::Receiver<bool>) {
    loop {
        if *rx.borrow() {
            return;
        }
        if rx.changed().await.is_err() {
            return;
        }
    }
}

fn normalize_dir_cmp(path: &str) -> String {
    let trimmed = path.trim().trim_end_matches(['/', '\\']);
    #[cfg(windows)]
    {
        trimmed.replace('/', "\\").to_ascii_lowercase()
    }
    #[cfg(not(windows))]
    {
        trimmed.to_string()
    }
}

/// Helper to convert scan errors cleanly if needed.
#[allow(dead_code)]
pub fn scan_busy_error() -> FiraError {
    FiraError::invalid("scan already in progress")
}
