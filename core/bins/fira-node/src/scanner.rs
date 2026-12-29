// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Background library scan scheduler, auto-enrichment, and server-side Trickplay (`NOD-02`).

use fira_core::{FiraCore, IngestStats};
use fira_media_probe::trickplay::encode_bif_from_frames;
use fira_types::{now_ms, FiraError, MediaItemId, Result, SourceConfig, SourceKind};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::process::Command;
use tokio::sync::{watch, RwLock};
use tracing::{debug, error, info, warn};

/// Default timeout for a single auto-enrichment pass (non-blocking graceful degradation).
pub const DEFAULT_ENRICH_TIMEOUT_SECS: u64 = 120;
/// Default timeout for generating a Trickplay `.bif` archive for one video file.
pub const DEFAULT_TRICKPLAY_FILE_TIMEOUT_SECS: u64 = 120;
/// Default maximum number of videos processed for Trickplay per scan pass.
pub const DEFAULT_TRICKPLAY_MAX_PER_SCAN: usize = 20;

/// Configuration options controlling post-scan enrichment and server-side Trickplay generation.
#[derive(Debug, Clone)]
pub struct ScannerOptions {
    /// Run automatic metadata enrichment (`fira-enrich`) after scanning.
    pub auto_enrich: bool,
    /// Maximum un-enriched library items processed per scan pass.
    pub enrich_batch_limit: u32,
    /// Timeout for the enrichment phase so offline environments degrade gracefully.
    pub enrich_timeout: Duration,
    /// Run server-side Trickplay `.bif` generation after scanning when FFmpeg is available.
    pub auto_trickplay: bool,
    /// Interval between sampled Trickplay frames in seconds.
    pub trickplay_interval_secs: u32,
    /// Target width (pixels) of Trickplay thumbnail frames.
    pub trickplay_width: u32,
    /// Maximum videos processed for Trickplay in a single scan pass.
    pub trickplay_max_per_scan: usize,
    /// Per-file timeout for FFmpeg frame extraction.
    pub trickplay_file_timeout: Duration,
    /// Path or executable name of external `ffmpeg` binary (zero GPL static linking).
    pub ffmpeg_path: String,
    /// Whether host `ffmpeg` was detected at startup.
    pub ffmpeg_available: bool,
    /// Writable scratch directory for temporary FFmpeg frame extraction.
    pub scratch_dir: PathBuf,
}

impl Default for ScannerOptions {
    fn default() -> Self {
        Self {
            auto_enrich: false,
            enrich_batch_limit: 50,
            enrich_timeout: Duration::from_secs(DEFAULT_ENRICH_TIMEOUT_SECS),
            auto_trickplay: false,
            trickplay_interval_secs: 10,
            trickplay_width: 320,
            trickplay_max_per_scan: DEFAULT_TRICKPLAY_MAX_PER_SCAN,
            trickplay_file_timeout: Duration::from_secs(DEFAULT_TRICKPLAY_FILE_TIMEOUT_SECS),
            ffmpeg_path: "ffmpeg".to_string(),
            ffmpeg_available: false,
            scratch_dir: std::env::temp_dir().join("fira_node_trickplay"),
        }
    }
}

/// Per-run options for [`ScanManager::scan_all_with_options`].
#[derive(Debug, Clone, Copy)]
pub struct ScanRunOptions {
    /// Whether to probe container headers during filesystem scanning.
    pub probe_headers: bool,
    /// Optional override for post-scan metadata enrichment (`None` inherits [`ScannerOptions::auto_enrich`]).
    pub enrich: Option<bool>,
    /// Optional override for post-scan Trickplay `.bif` generation (`None` inherits [`ScannerOptions::auto_trickplay`]).
    pub trickplay: Option<bool>,
}

impl Default for ScanRunOptions {
    fn default() -> Self {
        Self {
            probe_headers: true,
            enrich: None,
            trickplay: None,
        }
    }
}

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
    /// Items automatically enriched in the most recent scan.
    #[serde(default)]
    pub last_enriched_applied: u32,
    /// Items queued for manual enrichment confirmation in the most recent scan.
    #[serde(default)]
    pub last_enriched_pending: u32,
    /// Trickplay `.bif` files generated in the most recent scan.
    #[serde(default)]
    pub last_trickplay_generated: u32,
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
    /// Number of enabled sources skipped because `scan_mode == on_demand` (`SRC-08`).
    #[serde(default)]
    pub sources_skipped_on_demand: usize,
    /// Total files added across sources.
    pub added: u64,
    /// Total files updated across sources.
    pub updated: u64,
    /// Number of items auto-enriched via `fira-enrich` (`NOD-02`).
    #[serde(default)]
    pub enriched_applied: u32,
    /// Number of items placed in the pending enrichment review queue (`NOD-02`).
    #[serde(default)]
    pub enriched_pending: u32,
    /// Number of Trickplay `.bif` archives generated in this scan pass (`NOD-02`).
    #[serde(default)]
    pub trickplay_generated: u32,
    /// Number of videos skipped during Trickplay generation (existing sidecar / unavailable FFmpeg / non-fatal error).
    #[serde(default)]
    pub trickplay_skipped: u32,
    /// Non-fatal per-source or post-processing errors encountered.
    pub errors: Vec<String>,
}

/// Coordinates media directory registration, manual scans, auto-enrichment, Trickplay, and periodic background scans.
pub struct ScanManager {
    core: FiraCore,
    options: ScannerOptions,
    scanning: AtomicBool,
    status: RwLock<ScanStatus>,
}

impl ScanManager {
    /// Create a scan manager backed by the shared [`FiraCore`] instance with default options.
    pub fn new(core: FiraCore) -> Self {
        Self::with_options(core, ScannerOptions::default())
    }

    /// Create a scan manager with explicit auto-enrichment and Trickplay configuration.
    pub fn with_options(core: FiraCore, options: ScannerOptions) -> Self {
        Self {
            core,
            options,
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
                allow_insecure_tls: false,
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

    /// Scan all enabled non-`on_demand` sources sequentially, coalescing overlapping triggers.
    pub async fn scan_all(&self, probe_headers: bool) -> Result<ScanRunResult> {
        self.scan_all_with_options(ScanRunOptions {
            probe_headers,
            enrich: None,
            trickplay: None,
        })
        .await
    }

    /// Scan all enabled non-`on_demand` sources and run configured post-scan enrichment & Trickplay.
    pub async fn scan_all_with_options(&self, run_opts: ScanRunOptions) -> Result<ScanRunResult> {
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
        let mut sources_skipped_on_demand = 0usize;
        let mut errors = Vec::new();

        for source in sources {
            if !source.config.enabled {
                continue;
            }
            let Some(source_id) = source.config.id else {
                continue;
            };
            if source.config.scan_mode().is_on_demand() {
                sources_skipped_on_demand += 1;
                debug!(
                    source_id = source_id.0,
                    name = %source.config.name,
                    "skipping on_demand source during automatic/full scan"
                );
                continue;
            }
            sources_scanned += 1;
            match self
                .core
                .scan_source(source_id, run_opts.probe_headers)
                .await
            {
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

        // Phase 2 (NOD-02): Headless automatic metadata enrichment (non-blocking graceful degradation).
        let run_enrich = run_opts.enrich.unwrap_or(self.options.auto_enrich);
        let mut enriched_applied = 0u32;
        let mut enriched_pending = 0u32;
        if run_enrich && self.options.enrich_batch_limit > 0 {
            match tokio::time::timeout(
                self.options.enrich_timeout,
                self.core.enrich_library(self.options.enrich_batch_limit),
            )
            .await
            {
                Ok(Ok(stats)) => {
                    enriched_applied = stats.auto_applied;
                    enriched_pending = stats.pending_review;
                    if stats.processed > 0 {
                        info!(
                            processed = stats.processed,
                            auto_applied = stats.auto_applied,
                            pending_review = stats.pending_review,
                            no_match = stats.no_match,
                            "headless auto-enrichment pass completed"
                        );
                    }
                }
                Ok(Err(err)) => {
                    warn!(error = %err, "headless auto-enrichment degraded gracefully");
                    errors.push(format!("enrich: {}", err.message));
                }
                Err(_) => {
                    warn!(
                        timeout_secs = self.options.enrich_timeout.as_secs(),
                        "headless auto-enrichment timed out; continuing scan completion"
                    );
                    errors.push("enrich: timed out".to_string());
                }
            }
        }

        // Phase 3 (NOD-02): Server-side Trickplay `.bif` generation for local library videos.
        let run_trickplay = run_opts.trickplay.unwrap_or(self.options.auto_trickplay);
        let (trickplay_generated, trickplay_skipped) = if run_trickplay {
            self.run_trickplay_pass().await
        } else {
            (0, 0)
        };

        let finished_at = now_ms();
        {
            let mut st = self.status.write().await;
            st.is_scanning = false;
            st.total_scans = st.total_scans.saturating_add(1);
            st.last_finished_at = Some(finished_at);
            st.last_added = total.added;
            st.last_updated = total.updated;
            st.last_enriched_applied = enriched_applied;
            st.last_enriched_pending = enriched_pending;
            st.last_trickplay_generated = trickplay_generated;
            st.last_error = if errors.is_empty() {
                None
            } else {
                Some(errors.join("; "))
            };
        }

        Ok(ScanRunResult {
            executed: true,
            sources_scanned,
            sources_skipped_on_demand,
            added: total.added,
            updated: total.updated,
            enriched_applied,
            enriched_pending,
            trickplay_generated,
            trickplay_skipped,
            errors,
        })
    }

    async fn run_trickplay_pass(&self) -> (u32, u32) {
        if !self.options.ffmpeg_available || self.options.trickplay_max_per_scan == 0 {
            debug!("skipping server-side trickplay pass (ffmpeg unavailable or limit is 0)");
            return (0, 0);
        }

        let candidates = match self.collect_local_video_paths().await {
            Ok(paths) => paths,
            Err(err) => {
                warn!(error = %err, "failed to enumerate local videos for trickplay");
                return (0, 0);
            }
        };

        let mut generated = 0u32;
        let mut skipped = 0u32;
        let mut attempted = 0usize;

        for video_path in candidates {
            if has_existing_trickplay_sidecar(&video_path) {
                skipped += 1;
                continue;
            }
            if attempted >= self.options.trickplay_max_per_scan {
                break;
            }
            attempted += 1;
            match generate_trickplay_bif_for_video(
                &self.options.ffmpeg_path,
                &video_path,
                &self.options.scratch_dir,
                self.options.trickplay_interval_secs,
                self.options.trickplay_width,
                self.options.trickplay_file_timeout,
            )
            .await
            {
                Ok(Some(bif_path)) => {
                    generated += 1;
                    info!(bif = %bif_path.display(), "generated server-side trickplay BIF");
                }
                Ok(None) => {
                    skipped += 1;
                }
                Err(err) => {
                    skipped += 1;
                    warn!(
                        video = %video_path.display(),
                        error = %err,
                        "trickplay generation failed for video (non-fatal)"
                    );
                }
            }
        }

        (generated, skipped)
    }

    async fn collect_local_video_paths(&self) -> Result<Vec<PathBuf>> {
        let sources = self.core.library().list_sources().await?;
        let local_roots: BTreeMap<i64, PathBuf> = sources
            .into_iter()
            .filter(|s| s.config.enabled && s.config.kind == SourceKind::Local)
            .filter_map(|s| {
                let id = s.config.id?.0;
                let root = s.config.addresses.first()?;
                Some((id, PathBuf::from(root)))
            })
            .collect();

        if local_roots.is_empty() {
            return Ok(Vec::new());
        }

        let mut items = Vec::new();
        let page_size = 500u32;
        let mut offset = 0u32;
        loop {
            let page = self
                .core
                .library()
                .list_media(None, page_size, offset)
                .await?;
            let count = page.len() as u32;
            items.extend(page);
            if count < page_size {
                break;
            }
            offset = offset.saturating_add(page_size);
        }
        let mut item_ids: Vec<MediaItemId> = Vec::new();
        for item in items {
            if item.kind == fira_types::MediaKind::Series {
                if let Ok(detail) = self.core.library().get_media_detail(item.id).await {
                    for ep in detail.episodes {
                        item_ids.push(ep.id);
                    }
                }
            } else {
                item_ids.push(item.id);
            }
        }

        let mut seen = HashSet::new();
        let mut paths = Vec::new();
        for id in item_ids {
            let Ok(detail) = self.core.library().get_media_detail(id).await else {
                continue;
            };
            let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path) else {
                continue;
            };
            let Some(root_dir) = local_roots.get(&source_id.0) else {
                continue;
            };
            let full = join_local_video_path(root_dir, &rel_path);
            if full.is_file() && seen.insert(full.clone()) {
                paths.push(full);
            }
        }
        Ok(paths)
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

/// Compute the sidecar `<video_stem>.bif` path for a local video file.
pub fn trickplay_bif_path_for(video_path: &Path) -> PathBuf {
    video_path.with_extension("bif")
}

/// Compute the writable fallback `.bif` path under `<data_dir>/trickplay/` for read-only mounts.
pub fn trickplay_fallback_bif_path(data_dir: &Path, key: &str) -> PathBuf {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(key.as_bytes());
    let mut hex = String::with_capacity(32);
    const HEX: &[u8; 16] = b"0123456789abcdef";
    for &b in &digest[..16] {
        hex.push(HEX[(b >> 4) as usize] as char);
        hex.push(HEX[(b & 0x0f) as usize] as char);
    }
    data_dir.join("trickplay").join(format!("{hex}.bif"))
}

/// Atomically write a BIF Trickplay archive next to `video_path`, falling back to
/// `<data_dir>/trickplay/` when the media mount is read-only.
pub fn write_trickplay_bif_with_fallback(
    video_path: &Path,
    data_dir: Option<&Path>,
    fallback_key: &str,
    interval_secs: u32,
    jpeg_frames: &[Vec<u8>],
) -> Result<PathBuf> {
    match write_trickplay_bif_atomic(video_path, interval_secs, jpeg_frames) {
        Ok(path) => Ok(path),
        Err(sidecar_err) => {
            let Some(root) = data_dir else {
                return Err(sidecar_err);
            };
            let target = trickplay_fallback_bif_path(root, fallback_key);
            if let Some(parent) = target.parent() {
                std::fs::create_dir_all(parent)?;
            }
            let interval_ms = interval_secs.max(1).saturating_mul(1000);
            let bytes = encode_bif_from_frames(interval_ms, jpeg_frames)?;
            let tmp = target.with_extension(format!("bif.tmp.{}", uuid::Uuid::new_v4().simple()));
            std::fs::write(&tmp, &bytes)?;
            if let Err(err) = std::fs::rename(&tmp, &target) {
                let _ = std::fs::remove_file(&tmp);
                return Err(err.into());
            }
            Ok(target)
        }
    }
}

/// Returns `true` if a `.bif` or `.trickplay.vtt` sidecar already exists next to `video_path`.
pub fn has_existing_trickplay_sidecar(video_path: &Path) -> bool {
    if trickplay_bif_path_for(video_path).is_file() {
        return true;
    }
    let stem = video_path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or_default();
    if stem.is_empty() {
        return false;
    }
    if let Some(parent) = video_path.parent() {
        if parent.join(format!("{stem}.trickplay.vtt")).is_file() {
            return true;
        }
    }
    false
}

/// Atomically write a BIF Trickplay sidecar archive from already-decoded JPEG frames.
///
/// Uses `fira_media_probe::trickplay::encode_bif_from_frames` and writes via temp file + rename.
pub fn write_trickplay_bif_atomic(
    video_path: &Path,
    interval_secs: u32,
    jpeg_frames: &[Vec<u8>],
) -> Result<PathBuf> {
    if jpeg_frames.is_empty() {
        return Err(FiraError::invalid(
            "cannot write trickplay BIF with zero frames",
        ));
    }
    let interval_ms = interval_secs.max(1).saturating_mul(1000);
    let bytes = encode_bif_from_frames(interval_ms, jpeg_frames)?;
    let target = trickplay_bif_path_for(video_path);
    let tmp = target.with_extension(format!("bif.tmp.{}", uuid::Uuid::new_v4().simple()));
    std::fs::write(&tmp, &bytes)?;
    if let Err(err) = std::fs::rename(&tmp, &target) {
        let _ = std::fs::remove_file(&tmp);
        return Err(err.into());
    }
    Ok(target)
}

/// Extract thumbnails using an external `ffmpeg` subprocess and pack them into `<stem>.bif`.
///
/// Returns `Ok(None)` when a sidecar already exists or FFmpeg extracts zero frames.
pub async fn generate_trickplay_bif_for_video(
    ffmpeg_path: &str,
    video_path: &Path,
    scratch_root: &Path,
    interval_secs: u32,
    width: u32,
    timeout: Duration,
) -> Result<Option<PathBuf>> {
    if has_existing_trickplay_sidecar(video_path) {
        return Ok(None);
    }

    let work_dir = scratch_root.join(format!("tp_{}", uuid::Uuid::new_v4().simple()));
    std::fs::create_dir_all(&work_dir)?;

    struct CleanupDir(PathBuf);
    impl Drop for CleanupDir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }
    let _cleanup = CleanupDir(work_dir.clone());

    let interval = interval_secs.max(1);
    let width = width.clamp(80, 1280);
    let vf = format!("fps=1/{interval},scale={width}:-1:force_original_aspect_ratio=decrease");
    let frame_pattern = work_dir.join("frame_%06d.jpg");

    let mut cmd = Command::new(ffmpeg_path);
    cmd.args(["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-i"])
        .arg(video_path)
        .args(["-vf", &vf, "-q:v", "6"])
        .arg(&frame_pattern)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true);

    let output = tokio::time::timeout(timeout, cmd.output())
        .await
        .map_err(|_| FiraError::internal("ffmpeg trickplay extraction timed out"))?
        .map_err(|e| FiraError::internal(format!("failed to launch ffmpeg: {e}")))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(FiraError::internal(format!(
            "ffmpeg trickplay exited with {}: {}",
            output.status,
            stderr.trim()
        )));
    }

    let work_dir_read = work_dir.clone();
    let video_owned = video_path.to_path_buf();
    let bif_path = tokio::task::spawn_blocking(move || -> Result<Option<PathBuf>> {
        let mut frame_paths: Vec<PathBuf> = std::fs::read_dir(&work_dir_read)?
            .filter_map(|e| e.ok().map(|entry| entry.path()))
            .filter(|p| {
                p.extension()
                    .and_then(|ext| ext.to_str())
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("jpg"))
            })
            .collect();
        frame_paths.sort();
        if frame_paths.is_empty() {
            return Ok(None);
        }
        let mut frames = Vec::with_capacity(frame_paths.len());
        for path in frame_paths {
            let bytes = std::fs::read(&path)?;
            if !bytes.is_empty() {
                frames.push(bytes);
            }
        }
        if frames.is_empty() {
            return Ok(None);
        }
        let path = write_trickplay_bif_atomic(&video_owned, interval, &frames)?;
        Ok(Some(path))
    })
    .await
    .map_err(|e| FiraError::internal(format!("trickplay pack task failed: {e}")))??;

    Ok(bif_path)
}

fn join_local_video_path(root: &Path, rel_path: &str) -> PathBuf {
    let mut full = root.to_path_buf();
    for segment in rel_path.split(['/', '\\']) {
        if !segment.is_empty() && segment != "." && segment != ".." {
            full.push(segment);
        }
    }
    full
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

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use fira_media_probe::trickplay::BifArchive;
    use fira_types::SourceScanMode;

    fn temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_node_scanner_{label}_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[tokio::test]
    async fn trickplay_bif_sidecar_roundtrips_with_fira_core_loader() {
        let root = temp_dir("bif_roundtrip");
        let data_dir = root.join("data");
        let media_dir = root.join("media");
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();

        let video_path = media_dir.join("Dune (2021).mkv");
        std::fs::write(&video_path, b"synthetic-mkv").unwrap();

        let frames = vec![
            vec![0xFF, 0xD8, 0xFF, 0xE0, 0x10, 0xFF, 0xD9],
            vec![0xFF, 0xD8, 0xFF, 0xE0, 0x20, 0x21, 0xFF, 0xD9],
        ];
        let bif_path = write_trickplay_bif_atomic(&video_path, 10, &frames).unwrap();
        assert!(bif_path.is_file());
        assert!(has_existing_trickplay_sidecar(&video_path));

        let raw = std::fs::read(&bif_path).unwrap();
        let archive = BifArchive::parse(&raw).unwrap();
        assert_eq!(archive.frames().len(), 2);
        assert_eq!(archive.lookup_jpeg_at(12_000), Some(frames[1].as_slice()));

        // Verify FiraCore::load_trickplay_for_item reads the generated sidecar seamlessly.
        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let manager = ScanManager::new(core.clone());
        manager
            .ensure_media_dirs_registered(std::slice::from_ref(&media_dir))
            .await
            .unwrap();
        let run = manager.scan_all(false).await.unwrap();
        assert_eq!(run.added, 1);

        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let loaded = core
            .load_trickplay_for_item(items[0].id)
            .await
            .unwrap()
            .expect("trickplay BIF loaded");
        match loaded {
            fira_core::LoadedTrickplay::Bif { index, path } => {
                let jpeg = core
                    .read_trickplay_bif_frame(items[0].id, &path, &index, 12_000)
                    .await
                    .unwrap()
                    .unwrap();
                assert_eq!(jpeg, frames[1]);
            }
            other => panic!("expected BIF trickplay, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&root);
    }

    #[tokio::test]
    async fn missing_ffmpeg_and_on_demand_sources_degrade_gracefully() {
        let root = temp_dir("degrade");
        let data_dir = root.join("data");
        let media_all = root.join("media_all");
        let media_od = root.join("media_od");
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_all).unwrap();
        std::fs::create_dir_all(&media_od).unwrap();
        std::fs::write(media_all.join("Arrival (2016).mkv"), b"dummy").unwrap();
        std::fs::write(media_od.join("RemoteOnly (2024).mkv"), b"dummy").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let mut od_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "OnDemand".into(),
            addresses: vec![media_od.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        od_cfg.set_scan_mode(SourceScanMode::BrowseOnly);
        core.add_source(od_cfg).await.unwrap();

        let opts = ScannerOptions {
            auto_enrich: false,
            auto_trickplay: true,
            ffmpeg_path: "/nonexistent/path/to/ffmpeg-missing".to_string(),
            ffmpeg_available: true,
            scratch_dir: root.join("scratch"),
            ..ScannerOptions::default()
        };
        let manager = ScanManager::with_options(core.clone(), opts);
        manager
            .ensure_media_dirs_registered(std::slice::from_ref(&media_all))
            .await
            .unwrap();

        let run = manager.scan_all(false).await.unwrap();
        assert!(run.executed);
        assert_eq!(run.sources_scanned, 1);
        assert_eq!(run.sources_skipped_on_demand, 1);
        assert_eq!(run.added, 1);
        assert_eq!(run.trickplay_generated, 0);
        assert_eq!(run.trickplay_skipped, 1);
        assert!(run.errors.is_empty());

        let _ = std::fs::remove_dir_all(&root);
    }
}
