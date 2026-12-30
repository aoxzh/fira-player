// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Source scanning, progress snapshots, cooperative cancellation, and sidecar artwork ingestion on [`FiraCore`].

use crate::source_service::{is_media_server, join_local_path};
use crate::{
    current_unix_ms, extract_progress_label, media_server, FiraCore, MAX_SIDECAR_ARTWORK_BYTES,
    REMOTE_OP_TIMEOUT, SETTING_PROGRESS_SCAN,
};
use fira_enrich::{ArtworkCache, ArtworkKind};
use fira_library::IngestStats;
use fira_scanner::{ScanOptions, ScannedVideo};
use fira_types::{
    CoreEvent, ErrorCode, FiraError, LibraryScope, MediaKind, Result, ScanPhase, SourceConfig,
    SourceId, SourceKind, SourceScanMode,
};
use fira_vfs::{Vfs, VfsPath};
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, RwLock};


/// 全库自动/手动批量扫库统计（遵循每个源的 [`SourceScanMode`] 策略，`SRC-08`）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct FullScanStats {
    /// 实际执行扫描的媒体源数量。
    pub sources_scanned: usize,
    /// 因配置为 `on_demand`（按需浏览）而在全库扫描中跳过的媒体源数量。
    pub sources_skipped_on_demand: usize,
    /// 合计新增入库文件数。
    pub added: u64,
    /// 合计更新入库文件数。
    pub updated: u64,
    /// 非致命单源错误列表。
    pub errors: Vec<String>,
}



/// 实时片源扫描进度快照（写入 `SETTING_PROGRESS_SCAN` 供 UI 在任意时刻无损读取）。
#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct ScanProgressSnapshot {
    /// 当前是否仍在扫描中。
    pub active: bool,
    /// 本次扫描任务是否已结束（完成、取消或失败）。
    pub finished: bool,
    /// 正在扫描的媒体源 ID。
    pub source_id: i64,
    /// 正在扫描的媒体源名称。
    pub source_name: String,
    /// 当前阶段名称（`walking` / `probing` / `finished` / `failed` / `cancelled`）。
    pub phase: String,
    /// 已发现或已入库的条目数。
    pub done: u64,
    /// 总条目数（遍历阶段未知时为 `None`）。
    pub total: Option<u64>,
    /// 当前正在处理的文件名或目录标签。
    pub current_label: String,
    /// 本次扫描累计新增文件数。
    pub added: u64,
    /// 本次扫描累计更新文件数。
    pub updated: u64,
    /// 本次扫描累计移除失效文件数。
    pub removed: u64,
    /// 批量多源扫描时的当前序号（从 1 开始）。
    pub source_index: Option<u32>,
    /// 批量多源扫描时的总源数量。
    pub source_total: Option<u32>,
    /// 失败时的错误摘要。
    pub error: Option<String>,
    /// 快照最后更新时间戳（毫秒）。
    pub updated_at_ms: i64,
}


/// 全源重新扫描的完整统计摘要（供 Flutter 桥接层展示扫描与清理反馈）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RescanAllReport {
    /// 实际执行扫描的媒体源数量。
    pub sources_scanned: usize,
    /// 合计新增入库文件数。
    pub added: u64,
    /// 合计更新入库文件数。
    pub updated: u64,
    /// 合计移除的失效文件与孤立影视条目数。
    pub orphans_purged: u64,
    /// 扫描失败的媒体源数量。
    pub failed_sources: usize,
    /// 各失败媒体源的错误摘要列表。
    pub errors: Vec<String>,
}


/// 扫描取消令牌 RAII 守卫：确保扫描正常结束、失败或中途被删除取消时自动从 `active_scans` 摘除。
pub(crate) struct ActiveScanGuard {
    source_id: SourceId,
    cancelled: Arc<AtomicBool>,
    registry: Arc<RwLock<HashMap<SourceId, Arc<AtomicBool>>>>,
}

impl ActiveScanGuard {
    pub(crate) fn register(
        registry: Arc<RwLock<HashMap<SourceId, Arc<AtomicBool>>>>,
        source_id: SourceId,
    ) -> Self {
        let cancelled = Arc::new(AtomicBool::new(false));
        if let Ok(mut map) = registry.write() {
            if let Some(prev) = map.insert(source_id, cancelled.clone()) {
                prev.store(true, Ordering::Release);
            }
        }
        Self {
            source_id,
            cancelled,
            registry,
        }
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }

    pub(crate) fn token(&self) -> Arc<AtomicBool> {
        self.cancelled.clone()
    }
}

impl Drop for ActiveScanGuard {
    fn drop(&mut self) {
        if let Ok(mut map) = self.registry.write() {
            if let Some(current) = map.get(&self.source_id) {
                if Arc::ptr_eq(current, &self.cancelled) {
                    map.remove(&self.source_id);
                }
            }
        }
    }
}

struct ScanBatchContextGuard {
    ctx: Arc<RwLock<Option<(u32, u32)>>>,
}

impl ScanBatchContextGuard {
    fn new(ctx: Arc<RwLock<Option<(u32, u32)>>>) -> Self {
        Self { ctx }
    }

    fn set(&self, index: u32, total: u32) {
        if let Ok(mut guard) = self.ctx.write() {
            *guard = Some((index, total));
        }
    }
}

impl Drop for ScanBatchContextGuard {
    fn drop(&mut self) {
        if let Ok(mut guard) = self.ctx.write() {
            *guard = None;
        }
    }
}

impl FiraCore {
    /// 获取最近一次片源扫描进度快照（支持 UI 晚于任务启动时立即同步当前状态）。
    pub fn current_scan_progress(&self) -> Option<ScanProgressSnapshot> {
        self.scan_progress_state.read().ok().and_then(|g| g.clone())
    }


    pub(crate) async fn publish_scan_progress(&self, mut snapshot: ScanProgressSnapshot) {
        if snapshot.source_index.is_none() || snapshot.source_total.is_none() {
            if let Ok(guard) = self.scan_batch_context.read() {
                if let Some((idx, total)) = *guard {
                    snapshot.source_index.get_or_insert(idx);
                    snapshot.source_total.get_or_insert(total);
                }
            }
        }
        snapshot.updated_at_ms = current_unix_ms();
        if let Ok(mut guard) = self.scan_progress_state.write() {
            *guard = Some(snapshot.clone());
        }
        if let Ok(payload) = serde_json::to_string(&snapshot) {
            let _ = self
                .library
                .set_setting(SETTING_PROGRESS_SCAN.to_string(), payload)
                .await;
        }
    }


    /// 按各媒体源配置的 [`SourceScanMode`] 执行全库扫描（`SRC-08`）：
    /// - `all`：扫描源根路径下的全部目录；
    /// - `selected`：仅扫描该源 `selected_paths` 指定的子目录或文件；
    /// - `on_demand`（[`SourceScanMode::BrowseOnly`]）：自动/全库扫描期间跳过，仍可通过
    ///   [`Self::browse_saved_source`] 按需浏览，或通过 [`Self::scan_source`] 显式定向扫描。
    pub async fn scan_all_sources(&self, probe_headers: bool) -> Result<FullScanStats> {
        let sources = self.library.list_sources().await?;
        let mut out = FullScanStats::default();
        let mut eligible = Vec::new();
        for source in sources {
            if !source.config.enabled {
                continue;
            }
            let Some(source_id) = source.config.id else {
                continue;
            };
            if source.config.scan_mode().skips_auto_scan() {
                out.sources_skipped_on_demand += 1;
                continue;
            }
            eligible.push(source_id);
        }
        let total_sources = eligible.len() as u32;
        let batch_guard = ScanBatchContextGuard::new(self.scan_batch_context.clone());
        for (idx, source_id) in eligible.into_iter().enumerate() {
            batch_guard.set((idx + 1) as u32, total_sources);
            out.sources_scanned += 1;
            match self.scan_source(source_id, probe_headers).await {
                Ok(stats) => {
                    out.added += stats.added;
                    out.updated += stats.updated;
                }
                Err(err) => {
                    out.errors
                        .push(format!("source {}: {}", source_id.0, err.message));
                }
            }
        }
        Ok(out)
    }

    /// 重新扫描指定媒体源；当 `force = true` 时驱逐 VFS / DirectMode 缓存并绕过 `.fira/index` 共享索引强制全量探测。
    pub async fn rescan_source(&self, source_id: SourceId, force: bool) -> Result<IngestStats> {
        if force {
            self.invalidate_vfs_cache_for_source(source_id);
            self.direct_cache.clear_source(source_id);
        }
        self.scan_source_inner(source_id, true, force).await
    }

    /// 重新扫描全部已启用媒体源并在扫描结束后自动执行孤立影视条目清理。
    pub async fn rescan_all_sources(&self, force: bool) -> Result<IngestStats> {
        let report = self.rescan_all_sources_report(force).await?;
        Ok(IngestStats {
            added: report.added,
            updated: report.updated,
            removed: report.orphans_purged,
        })
    }

    /// 重新扫描全部已启用媒体源并返回包含扫描源数量、清理孤立条目数与失败摘要的详细报告。
    pub async fn rescan_all_sources_report(&self, force: bool) -> Result<RescanAllReport> {
        let sources = self.library.list_sources().await?;
        let mut out = RescanAllReport::default();
        let eligible: Vec<(SourceId, String)> = sources
            .into_iter()
            .filter(|s| s.config.enabled && !s.config.scan_mode().skips_auto_scan())
            .filter_map(|s| s.config.id.map(|id| (id, s.config.name)))
            .collect();
        let total_sources = eligible.len() as u32;
        let batch_guard = ScanBatchContextGuard::new(self.scan_batch_context.clone());
        for (idx, (source_id, source_name)) in eligible.into_iter().enumerate() {
            batch_guard.set((idx + 1) as u32, total_sources);
            out.sources_scanned += 1;
            match self.rescan_source(source_id, force).await {
                Ok(stats) => {
                    out.added += stats.added;
                    out.updated += stats.updated;
                    out.orphans_purged += stats.removed;
                }
                Err(err) => {
                    out.failed_sources += 1;
                    out.errors.push(format!("{source_name}: {}", err.message));
                    tracing::warn!(
                        target: "fira_core::scanner",
                        source_id = source_id.0,
                        error = %err,
                        "rescan_all_sources single source failed"
                    );
                }
            }
        }
        let purged = self.purge_orphan_media().await?;
        out.orphans_purged += purged;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(out)
    }

    /// 协作式取消正在进行的片源扫描任务（`source_id == None` 时取消全部活跃扫描），返回收到取消信号的扫描数。
    pub fn cancel_scan(&self, source_id: Option<SourceId>) -> usize {
        let Ok(scans) = self.active_scans.read() else {
            return 0;
        };
        match source_id {
            Some(sid) => {
                if let Some(flag) = scans.get(&sid) {
                    flag.store(true, Ordering::Release);
                    1
                } else {
                    0
                }
            }
            None => {
                let mut count = 0usize;
                for flag in scans.values() {
                    flag.store(true, Ordering::Release);
                    count += 1;
                }
                count
            }
        }
    }

    /// 扫描指定文件系统媒体源（本地 / SMB / WebDAV / NFS / SFTP）并入库。
    ///
    /// - 若源配置为 `selected` 模式，仅扫描其 `selected_paths` 列表内的子目录或视频文件；
    /// - 若源配置为 `on_demand` 模式，显式调用本方法定向扫描该源时仍会执行扫描。
    pub async fn scan_source(
        &self,
        source_id: SourceId,
        probe_headers: bool,
    ) -> Result<IngestStats> {
        self.scan_source_inner(source_id, probe_headers, false)
            .await
    }

    async fn scan_source_inner(
        &self,
        source_id: SourceId,
        probe_headers: bool,
        force_bypass_shared_index: bool,
    ) -> Result<IngestStats> {
        let record = self.library.get_source(source_id).await?;
        let scan_guard = ActiveScanGuard::register(self.active_scans.clone(), source_id);
        let cancel_token = scan_guard.token();
        if is_media_server(record.config.kind) {
            return self
                .scan_media_server(source_id, &record.config, &scan_guard)
                .await;
        }
        let vfs = self.vfs_for_source(&record.config)?;
        let root = if record.config.root_path.trim().is_empty() {
            VfsPath::root()
        } else {
            VfsPath::parse(&record.config.root_path)
                .ok_or_else(|| FiraError::invalid("invalid source root_path"))?
        };

        let source_name = record.config.name.clone();
        let initial_label = if root.as_str().is_empty() {
            source_name.clone()
        } else {
            extract_progress_label(root.as_str())
        };
        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Walking,
            done: 0,
            total: None,
        });
        self.publish_scan_progress(ScanProgressSnapshot {
            active: true,
            finished: false,
            source_id: source_id.0,
            source_name: source_name.clone(),
            phase: "walking".to_string(),
            done: 0,
            total: None,
            current_label: initial_label,
            ..Default::default()
        })
        .await;

        let shared_index_enabled = self
            .library
            .get_setting("scanner.shared_index".to_string())
            .await
            .ok()
            .flatten()
            .is_none_or(|v| v != "false");
        let device_id = self.library.local_device_id().await.unwrap_or_default();
        let nfo_fp_setting_key = format!("scanner.nfo_fingerprints.{}", source_id.0);
        let stored_nfo_fingerprints: HashMap<String, u64> = self
            .library
            .get_setting(nfo_fp_setting_key.clone())
            .await
            .ok()
            .flatten()
            .and_then(|raw| serde_json::from_str::<HashMap<String, u64>>(&raw).ok())
            .unwrap_or_default();
        let (known_files, known_nfo_fingerprints, known_probes) = if force_bypass_shared_index {
            (HashMap::new(), HashMap::new(), HashMap::new())
        } else {
            let kf = self
                .library
                .list_known_source_files_for_scan(source_id, probe_headers)
                .await
                .unwrap_or_default();
            let kp = self
                .library
                .list_known_source_probes_for_scan(source_id, probe_headers)
                .await
                .unwrap_or_default();
            (kf, stored_nfo_fingerprints.clone(), kp)
        };
        let options = ScanOptions {
            probe_headers,
            read_nfo: true,
            use_shared_index: shared_index_enabled && !force_bypass_shared_index,
            write_shared_index: shared_index_enabled && record.config.kind != SourceKind::Local,
            device_id,
            known_files,
            known_nfo_fingerprints,
            track_nfo_changes: true,
            known_probes,
            cancel: Some(cancel_token.clone()),
        };
        let scan_mode = record.config.scan_mode();
        let started_at = std::time::Instant::now();
        tracing::info!(
            target: "fira_core::scanner",
            source_id = source_id.0,
            kind = %record.config.kind.as_str(),
            root = %root.as_str(),
            scan_mode = %scan_mode.as_str(),
            probe_headers,
            "starting source scan"
        );

        let mut seen_paths = std::collections::HashSet::new();
        let mut observed_nfo_fingerprints: HashMap<String, u64> = HashMap::new();
        let mut stats = IngestStats::default();
        let mut flushed_batches = 0usize;
        let mut total_processed = 0u64;

        let had_dir_errors = if scan_mode == SourceScanMode::Selected {
            let selected = record.config.selected_paths();
            let selected_report =
                match scan_selected_paths_with_report(vfs.as_ref(), &root, &selected, &options)
                    .await
                {
                    Ok(v) => v,
                    Err(err) if err.code == ErrorCode::Cancelled || scan_guard.is_cancelled() => {
                        self.publish_scan_progress(ScanProgressSnapshot {
                            active: false,
                            finished: true,
                            source_id: source_id.0,
                            source_name: source_name.clone(),
                            phase: "cancelled".to_string(),
                            ..Default::default()
                        })
                        .await;
                        return Ok(IngestStats::default());
                    }
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core::scanner",
                            source_id = source_id.0,
                            error = %err,
                            "selected-path source scan failed"
                        );
                        let _ = self
                            .library
                            .mark_source_scanned(source_id, Some(err.to_string()))
                            .await;
                        let _ = self.events.send(CoreEvent::ScanFailed {
                            source_id,
                            code: err.code,
                            detail: err.message.clone(),
                        });
                        self.publish_scan_progress(ScanProgressSnapshot {
                            active: false,
                            finished: true,
                            source_id: source_id.0,
                            source_name: source_name.clone(),
                            phase: "failed".to_string(),
                            error: Some(err.message.clone()),
                            ..Default::default()
                        })
                        .await;
                        return Err(err);
                    }
                };
            for p in &selected_report.skipped_paths {
                seen_paths.insert(p.clone());
            }
            observed_nfo_fingerprints.extend(selected_report.nfo_fingerprints);
            let videos = selected_report.videos;
            for v in &videos {
                seen_paths.insert(v.path.as_str().to_string());
            }
            if scan_guard.is_cancelled() {
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: false,
                    finished: true,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "cancelled".to_string(),
                    ..Default::default()
                })
                .await;
                return Ok(IngestStats::default());
            }
            let total = videos.len() as u64;
            total_processed = total;
            let _ = self.events.send(CoreEvent::ScanProgress {
                source_id,
                phase: ScanPhase::Probing,
                done: 0,
                total: Some(total),
            });
            self.publish_scan_progress(ScanProgressSnapshot {
                active: true,
                finished: false,
                source_id: source_id.0,
                source_name: source_name.clone(),
                phase: "probing".to_string(),
                done: 0,
                total: Some(total),
                current_label: videos
                    .first()
                    .map(|v| extract_progress_label(v.path.as_str()))
                    .unwrap_or_default(),
                ..Default::default()
            })
            .await;

            const SELECTED_BATCH_SIZE: usize = 24;
            let mut remaining = videos.into_iter();
            let mut ingested_done = 0u64;
            loop {
                let mut chunk: Vec<ScannedVideo> =
                    remaining.by_ref().take(SELECTED_BATCH_SIZE).collect();
                if chunk.is_empty() {
                    break;
                }
                let current_label = chunk
                    .last()
                    .map(|v| extract_progress_label(v.path.as_str()))
                    .unwrap_or_default();
                let resolved_artwork = self
                    .prepare_sidecar_artwork(&record.config, vfs.as_ref(), &mut chunk)
                    .await;
                if scan_guard.is_cancelled() {
                    self.publish_scan_progress(ScanProgressSnapshot {
                        active: false,
                        finished: true,
                        source_id: source_id.0,
                        source_name: source_name.clone(),
                        phase: "cancelled".to_string(),
                        done: ingested_done,
                        total: Some(total),
                        ..Default::default()
                    })
                    .await;
                    return Ok(IngestStats::default());
                }
                let chunk_len = chunk.len() as u64;
                let batch_stats = match self
                    .library
                    .ingest_scanned_videos_with_artwork(source_id, chunk, resolved_artwork)
                    .await
                {
                    Ok(s) => s,
                    Err(err) if err.code == ErrorCode::NotFound || scan_guard.is_cancelled() => {
                        return Ok(IngestStats::default());
                    }
                    Err(err) => return Err(err),
                };
                stats.added += batch_stats.added;
                stats.updated += batch_stats.updated;
                ingested_done += chunk_len;
                flushed_batches += 1;
                let _ = self.events.send(CoreEvent::ScanProgress {
                    source_id,
                    phase: ScanPhase::Probing,
                    done: ingested_done,
                    total: Some(total),
                });
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: true,
                    finished: false,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "probing".to_string(),
                    done: ingested_done,
                    total: Some(total),
                    current_label,
                    added: stats.added,
                    updated: stats.updated,
                    ..Default::default()
                })
                .await;
                let _ = self.events.send(CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                });
            }
            if flushed_batches == 0 {
                let _ = self.events.send(CoreEvent::ScanProgress {
                    source_id,
                    phase: ScanPhase::Probing,
                    done: 0,
                    total: Some(0),
                });
            }
            false
        } else {
            // 流式分批入库：每批达到阈值（或首个非空目录）即刻写入 SQLite 并发送 LibraryChanged，
            // 让大型 NAS 在几秒内就能在片库展示首批影片，不再卡住 60s+ 等待整盘扫描完毕。
            const INCREMENTAL_INGEST_BATCH_SIZE: usize = 24;
            let (tx, mut rx) = tokio::sync::mpsc::channel::<Vec<ScannedVideo>>(4);

            let scan_fut = async {
                let tx_batch = tx;
                let cancel_walk = cancel_token.clone();
                fira_scanner::scan_directory_streaming(
                    vfs.as_ref(),
                    &root,
                    &options,
                    move |batch| {
                        let tx_batch = tx_batch.clone();
                        let cancel_walk = cancel_walk.clone();
                        async move {
                            if cancel_walk.load(Ordering::Acquire) {
                                return Err(FiraError::new(
                                    ErrorCode::NotFound,
                                    "source scan cancelled",
                                ));
                            }
                            tx_batch.send(batch).await.map_err(|_| {
                                FiraError::internal("incremental scan ingest channel closed")
                            })
                        }
                    },
                )
                .await
            };

            let ingest_fut = async {
                let mut pending = Vec::new();
                let mut total_seen = 0u64;
                let mut ingested_so_far = 0u64;
                let mut last_label = String::new();
                while let Some(dir_batch) = rx.recv().await {
                    if cancel_token.load(Ordering::Acquire) {
                        return Err(FiraError::new(ErrorCode::NotFound, "source scan cancelled"));
                    }
                    for v in &dir_batch {
                        seen_paths.insert(v.path.as_str().to_string());
                    }
                    if let Some(last) = dir_batch.last() {
                        last_label = extract_progress_label(last.path.as_str());
                    }
                    total_seen += dir_batch.len() as u64;
                    let _ = self.events.send(CoreEvent::ScanProgress {
                        source_id,
                        phase: ScanPhase::Walking,
                        done: total_seen,
                        total: None,
                    });
                    self.publish_scan_progress(ScanProgressSnapshot {
                        active: true,
                        finished: false,
                        source_id: source_id.0,
                        source_name: source_name.clone(),
                        phase: "walking".to_string(),
                        done: total_seen,
                        total: None,
                        current_label: last_label.clone(),
                        added: stats.added,
                        updated: stats.updated,
                        ..Default::default()
                    })
                    .await;
                    pending.extend(dir_batch);
                    if flushed_batches == 0 || pending.len() >= INCREMENTAL_INGEST_BATCH_SIZE {
                        let mut to_ingest = std::mem::take(&mut pending);
                        let batch_len = to_ingest.len() as u64;
                        let batch_label = to_ingest
                            .last()
                            .map(|v| extract_progress_label(v.path.as_str()))
                            .unwrap_or_else(|| last_label.clone());
                        let resolved_artwork = self
                            .prepare_sidecar_artwork(&record.config, vfs.as_ref(), &mut to_ingest)
                            .await;
                        if cancel_token.load(Ordering::Acquire) {
                            return Err(FiraError::new(
                                ErrorCode::NotFound,
                                "source scan cancelled",
                            ));
                        }
                        let batch_stats = self
                            .library
                            .ingest_scanned_videos_with_artwork(
                                source_id,
                                to_ingest,
                                resolved_artwork,
                            )
                            .await?;
                        stats.added += batch_stats.added;
                        stats.updated += batch_stats.updated;
                        ingested_so_far += batch_len;
                        flushed_batches += 1;
                        let _ = self.events.send(CoreEvent::ScanProgress {
                            source_id,
                            phase: ScanPhase::Probing,
                            done: ingested_so_far,
                            total: None,
                        });
                        self.publish_scan_progress(ScanProgressSnapshot {
                            active: true,
                            finished: false,
                            source_id: source_id.0,
                            source_name: source_name.clone(),
                            phase: "probing".to_string(),
                            done: ingested_so_far,
                            total: None,
                            current_label: batch_label,
                            added: stats.added,
                            updated: stats.updated,
                            ..Default::default()
                        })
                        .await;
                        let _ = self.events.send(CoreEvent::LibraryChanged {
                            scope: LibraryScope::Catalog,
                        });
                    }
                }
                if !pending.is_empty() {
                    if cancel_token.load(Ordering::Acquire) {
                        return Err(FiraError::new(ErrorCode::NotFound, "source scan cancelled"));
                    }
                    let batch_label = pending
                        .last()
                        .map(|v| extract_progress_label(v.path.as_str()))
                        .unwrap_or_else(|| last_label.clone());
                    let resolved_artwork = self
                        .prepare_sidecar_artwork(&record.config, vfs.as_ref(), &mut pending)
                        .await;
                    if cancel_token.load(Ordering::Acquire) {
                        return Err(FiraError::new(ErrorCode::NotFound, "source scan cancelled"));
                    }
                    let batch_stats = self
                        .library
                        .ingest_scanned_videos_with_artwork(source_id, pending, resolved_artwork)
                        .await?;
                    stats.added += batch_stats.added;
                    stats.updated += batch_stats.updated;
                    flushed_batches += 1;
                    last_label = batch_label;
                }
                total_processed = total_seen;
                let _ = self.events.send(CoreEvent::ScanProgress {
                    source_id,
                    phase: ScanPhase::Probing,
                    done: total_seen,
                    total: Some(total_seen),
                });
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: true,
                    finished: false,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "probing".to_string(),
                    done: total_seen,
                    total: Some(total_seen),
                    current_label: last_label,
                    added: stats.added,
                    updated: stats.updated,
                    ..Default::default()
                })
                .await;
                Ok::<(), FiraError>(())
            };

            match tokio::try_join!(scan_fut, ingest_fut) {
                Ok((report, ())) => {
                    for p in report.skipped_paths {
                        seen_paths.insert(p);
                    }
                    observed_nfo_fingerprints.extend(report.nfo_fingerprints);
                    total_processed = seen_paths.len() as u64;
                    report.had_dir_errors
                }
                Err(err)
                    if scan_guard.is_cancelled()
                        || (err.code == ErrorCode::NotFound
                            && self.library.get_source(source_id).await.is_err()) =>
                {
                    tracing::info!(
                        target: "fira_core::scanner",
                        source_id = source_id.0,
                        "source scan aborted because source was deleted"
                    );
                    self.publish_scan_progress(ScanProgressSnapshot {
                        active: false,
                        finished: true,
                        source_id: source_id.0,
                        source_name: source_name.clone(),
                        phase: "cancelled".to_string(),
                        ..Default::default()
                    })
                    .await;
                    return Ok(IngestStats::default());
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::scanner",
                        source_id = source_id.0,
                        error = %err,
                        elapsed_ms = started_at.elapsed().as_millis() as u64,
                        "source scan failed"
                    );
                    let _ = self
                        .library
                        .mark_source_scanned(source_id, Some(err.to_string()))
                        .await;
                    let _ = self.events.send(CoreEvent::ScanFailed {
                        source_id,
                        code: err.code,
                        detail: err.message.clone(),
                    });
                    self.publish_scan_progress(ScanProgressSnapshot {
                        active: false,
                        finished: true,
                        source_id: source_id.0,
                        source_name: source_name.clone(),
                        phase: "failed".to_string(),
                        error: Some(err.message.clone()),
                        ..Default::default()
                    })
                    .await;
                    return Err(err);
                }
            }
        };

        if scan_guard.is_cancelled() {
            return Ok(IngestStats::default());
        }

        // 持久化本次扫描观测到的 `.nfo` 指纹映射，供下次增量扫描感知仅 NFO 变更。
        if !observed_nfo_fingerprints.is_empty() || !stored_nfo_fingerprints.is_empty() {
            let mut merged_fps = stored_nfo_fingerprints;
            merged_fps.extend(observed_nfo_fingerprints);
            if scan_mode == SourceScanMode::All && !had_dir_errors && !seen_paths.is_empty() {
                merged_fps.retain(|path, _| seen_paths.contains(path));
            }
            if let Ok(encoded) = serde_json::to_string(&merged_fps) {
                let _ = self.library.set_setting(nfo_fp_setting_key, encoded).await;
            }
        }

        // BUG-NAS-3: 仅在干净的全量扫描（scan_mode == All 且无任何子目录列目录错误）后清理已删除/重命名的文件。
        // 内部额外带有空目录护栏：若原有库非空但本次扫描返回 0 文件，绝不清空库。
        let removed = if scan_mode == SourceScanMode::All && !had_dir_errors {
            match self
                .library
                .prune_missing_source_paths(source_id, seen_paths)
                .await
            {
                Ok(n) => n,
                Err(err) if err.code == ErrorCode::NotFound || scan_guard.is_cancelled() => {
                    return Ok(IngestStats::default());
                }
                Err(err) => return Err(err),
            }
        } else {
            0
        };
        if scan_guard.is_cancelled() {
            return Ok(IngestStats::default());
        }
        stats.removed = removed;
        // 仅当官方 NSFW 插件已显式启用且该源为私有 NSFW 源时，执行 Peach/MHTI 文件名解析补全。
        self.apply_nsfw_filename_parsing_for_source(source_id).await;
        if scan_guard.is_cancelled() {
            return Ok(IngestStats::default());
        }
        // 自动联动清理任何已删源遗留或本次扫描产生的孤立影视条目与悬空索引。
        if let Ok(purged) = self.purge_orphan_media().await {
            stats.removed += purged;
        }
        if scan_guard.is_cancelled() {
            return Ok(IngestStats::default());
        }
        self.library.mark_source_scanned(source_id, None).await?;

        tracing::info!(
            target: "fira_core::scanner",
            source_id = source_id.0,
            kind = %record.config.kind.as_str(),
            added = stats.added,
            updated = stats.updated,
            removed = stats.removed,
            batches = flushed_batches,
            had_dir_errors,
            elapsed_ms = started_at.elapsed().as_millis() as u64,
            "source scan completed"
        );

        let _ = self.events.send(CoreEvent::ScanFinished {
            source_id,
            added: stats.added,
            updated: stats.updated,
            removed: stats.removed,
        });
        self.publish_scan_progress(ScanProgressSnapshot {
            active: false,
            finished: true,
            source_id: source_id.0,
            source_name,
            phase: "finished".to_string(),
            done: total_processed,
            total: Some(total_processed),
            current_label: String::new(),
            added: stats.added,
            updated: stats.updated,
            removed: stats.removed,
            ..Default::default()
        })
        .await;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    async fn scan_media_server(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        scan_guard: &ActiveScanGuard,
    ) -> Result<IngestStats> {
        // 零索引直连模式不将服务端全量片库导入本地 SQLite
        if config.scan_mode().is_direct() {
            let _ = self.library.mark_source_scanned(source_id, None).await;
            return Ok(IngestStats::default());
        }
        let source_name = config.name.clone();
        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Walking,
            done: 0,
            total: None,
        });
        self.publish_scan_progress(ScanProgressSnapshot {
            active: true,
            finished: false,
            source_id: source_id.0,
            source_name: source_name.clone(),
            phase: "walking".to_string(),
            done: 0,
            total: None,
            current_label: source_name.clone(),
            ..Default::default()
        })
        .await;
        let base_urls =
            match media_server::server_base_urls_for_network(config, self.is_network_away()) {
                Ok(u) => u,
                Err(err) => {
                    let _ = self
                        .library
                        .mark_source_scanned(source_id, Some(err.to_string()))
                        .await;
                    self.publish_scan_progress(ScanProgressSnapshot {
                        active: false,
                        finished: true,
                        source_id: source_id.0,
                        source_name: source_name.clone(),
                        phase: "failed".to_string(),
                        error: Some(err.message.clone()),
                        ..Default::default()
                    })
                    .await;
                    return Err(err);
                }
            };
        let token = match self.resolve_password(config, None) {
            Some(t) if !t.trim().is_empty() => t,
            _ => {
                let err = FiraError::new(ErrorCode::Auth, "missing media server credential");
                let _ = self
                    .library
                    .mark_source_scanned(source_id, Some(err.to_string()))
                    .await;
                let _ = self.events.send(CoreEvent::ScanFailed {
                    source_id,
                    code: err.code,
                    detail: err.message.clone(),
                });
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: false,
                    finished: true,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "failed".to_string(),
                    error: Some(err.message.clone()),
                    ..Default::default()
                })
                .await;
                return Err(err);
            }
        };
        let cache = match ArtworkCache::new(self.data_dir.join("artwork")) {
            Ok(c) => c,
            Err(err) => {
                let _ = self
                    .library
                    .mark_source_scanned(source_id, Some(err.to_string()))
                    .await;
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: false,
                    finished: true,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "failed".to_string(),
                    error: Some(err.message.clone()),
                    ..Default::default()
                })
                .await;
                return Err(err);
            }
        };
        let mut scanned: Result<Vec<fira_library::ServerMediaEntry>> = Err(FiraError::new(
            ErrorCode::Network,
            "all media server URLs failed",
        ));
        let insecure_tls = config.allow_insecure_tls();
        for base_url in &base_urls {
            if scan_guard.is_cancelled() {
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: false,
                    finished: true,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "cancelled".to_string(),
                    ..Default::default()
                })
                .await;
                return Ok(IngestStats::default());
            }
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    media_server::jellyfin_scan_with_tls(
                        config.kind,
                        base_url,
                        &token,
                        &cache,
                        insecure_tls,
                    )
                    .await
                }
                SourceKind::Plex => {
                    media_server::plex_scan_with_tls(base_url, &token, &cache, insecure_tls).await
                }
                _ => Err(FiraError::unsupported("unsupported media server kind")),
            };
            match attempt {
                Ok(list) => {
                    scanned = Ok(list);
                    break;
                }
                Err(err) if err.code == ErrorCode::Network => {
                    scanned = Err(err);
                }
                Err(err) => {
                    scanned = Err(err);
                    break;
                }
            }
        }
        let entries = match scanned {
            Ok(list) => list,
            Err(err) => {
                let _ = self
                    .library
                    .mark_source_scanned(source_id, Some(err.to_string()))
                    .await;
                let _ = self.events.send(CoreEvent::ScanFailed {
                    source_id,
                    code: err.code,
                    detail: err.message.clone(),
                });
                self.publish_scan_progress(ScanProgressSnapshot {
                    active: false,
                    finished: true,
                    source_id: source_id.0,
                    source_name: source_name.clone(),
                    phase: "failed".to_string(),
                    error: Some(err.message.clone()),
                    ..Default::default()
                })
                .await;
                return Err(err);
            }
        };
        let total = entries.len() as u64;
        if scan_guard.is_cancelled() {
            self.publish_scan_progress(ScanProgressSnapshot {
                active: false,
                finished: true,
                source_id: source_id.0,
                source_name: source_name.clone(),
                phase: "cancelled".to_string(),
                ..Default::default()
            })
            .await;
            return Ok(IngestStats::default());
        }
        let first_title = entries
            .first()
            .map(|e| e.title.clone())
            .unwrap_or_else(|| source_name.clone());
        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Probing,
            done: 0,
            total: Some(total),
        });
        self.publish_scan_progress(ScanProgressSnapshot {
            active: true,
            finished: false,
            source_id: source_id.0,
            source_name: source_name.clone(),
            phase: "probing".to_string(),
            done: 0,
            total: Some(total),
            current_label: first_title,
            ..Default::default()
        })
        .await;
        let seen_paths: std::collections::HashSet<String> = entries
            .iter()
            .filter(|e| e.kind != MediaKind::Series && !e.external_id.trim().is_empty())
            .map(|e| e.external_id.clone())
            .collect();
        let mut stats = match self.library.ingest_server_entries(source_id, entries).await {
            Ok(s) => s,
            Err(err) if err.code == ErrorCode::NotFound || scan_guard.is_cancelled() => {
                return Ok(IngestStats::default());
            }
            Err(err) => return Err(err),
        };
        if scan_guard.is_cancelled() {
            self.publish_scan_progress(ScanProgressSnapshot {
                active: false,
                finished: true,
                source_id: source_id.0,
                source_name: source_name.clone(),
                phase: "cancelled".to_string(),
                done: total,
                total: Some(total),
                ..Default::default()
            })
            .await;
            return Ok(IngestStats::default());
        }
        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Probing,
            done: total,
            total: Some(total),
        });
        if !seen_paths.is_empty() {
            match self
                .library
                .prune_missing_source_paths(source_id, seen_paths)
                .await
            {
                Ok(n) => stats.removed += n,
                Err(err) if err.code == ErrorCode::NotFound || scan_guard.is_cancelled() => {
                    return Ok(IngestStats::default());
                }
                Err(err) => return Err(err),
            }
        }
        if let Ok(purged) = self.purge_orphan_media().await {
            stats.removed += purged;
        }
        if scan_guard.is_cancelled() {
            return Ok(IngestStats::default());
        }
        self.library.mark_source_scanned(source_id, None).await?;
        let _ = self.events.send(CoreEvent::ScanFinished {
            source_id,
            added: stats.added,
            updated: stats.updated,
            removed: stats.removed,
        });
        self.publish_scan_progress(ScanProgressSnapshot {
            active: false,
            finished: true,
            source_id: source_id.0,
            source_name,
            phase: "finished".to_string(),
            done: total,
            total: Some(total),
            current_label: String::new(),
            added: stats.added,
            updated: stats.updated,
            removed: stats.removed,
            ..Default::default()
        })
        .await;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }


    pub(crate) async fn prepare_sidecar_artwork(
        &self,
        config: &SourceConfig,
        vfs: &dyn Vfs,
        videos: &mut [ScannedVideo],
    ) -> HashMap<String, String> {
        let mut resolved = HashMap::new();

        fn resolve_nfo_art_candidates(
            video_path: &str,
            raw_art: &str,
            go_up_if_season: bool,
        ) -> (Option<String>, Vec<String>) {
            let t = raw_art.trim().replace('\\', "/");
            if t.is_empty() || t.starts_with("http://") || t.starts_with("https://") {
                return (None, Vec::new());
            }
            let mut dir = video_path.rsplit_once('/').map(|(d, _)| d).unwrap_or("");
            if go_up_if_season {
                if let Some((parent, last)) = dir.rsplit_once('/') {
                    if fira_scanner::is_season_dir_name(last) {
                        dir = parent;
                    }
                } else if fira_scanner::is_season_dir_name(dir) {
                    dir = "";
                }
            }
            let join_dir = |leaf: &str| -> String {
                if dir.is_empty() {
                    leaf.to_string()
                } else {
                    format!("{dir}/{leaf}")
                }
            };
            let is_win_abs = t.len() >= 3
                && t.as_bytes()[0].is_ascii_alphabetic()
                && t.as_bytes()[1] == b':'
                && t.as_bytes()[2] == b'/';
            let is_abs = is_win_abs || t.starts_with('/') || Path::new(&t).is_absolute();
            if is_abs {
                // Emby `<art><poster>` 常写入 NAS/Docker 绝对路径（如 `/media/Show/poster.jpg` 或
                // `/media/Show/Season 01/metadata/ep01.jpg`）：本地源优先尝试原路径，跨机/SMB 回退匹配同目录或 `metadata/`/`extrafanart/` 文件名。
                let segs: Vec<&str> = t
                    .split('/')
                    .filter(|s| !s.is_empty() && *s != "." && *s != "..")
                    .collect();
                let mut rels = Vec::new();
                if let Some(&last) = segs.last() {
                    if segs.len() >= 2 {
                        let prev = segs[segs.len() - 2];
                        if matches!(
                            prev.to_ascii_lowercase().as_str(),
                            "metadata" | "extrafanart" | "backdrops" | ".actors" | "actors"
                        ) {
                            rels.push(join_dir(&format!("{prev}/{last}")));
                        }
                    }
                    rels.push(join_dir(last));
                }
                return (Some(raw_art.trim().to_string()), rels);
            }
            if t.contains("..") {
                return (None, Vec::new());
            }
            (None, vec![join_dir(&t)])
        }

        fn resolve_item_base_dir(video_path: &str, go_up_if_season: bool) -> String {
            let mut dir = video_path.rsplit_once('/').map(|(d, _)| d).unwrap_or("");
            if go_up_if_season {
                if let Some((parent, last)) = dir.rsplit_once('/') {
                    if fira_scanner::is_season_dir_name(last) {
                        dir = parent;
                    }
                } else if fira_scanner::is_season_dir_name(dir) {
                    dir = "";
                }
            }
            dir.to_string()
        }

        fn actor_thumb_stem_candidates(actor_name: &str) -> Vec<String> {
            let trimmed = actor_name.trim();
            if trimmed.is_empty()
                || trimmed.contains('/')
                || trimmed.contains('\\')
                || trimmed.contains("..")
            {
                return Vec::new();
            }
            let underscored = trimmed.split_whitespace().collect::<Vec<_>>().join("_");
            let mut out = Vec::with_capacity(2);
            if !underscored.is_empty() {
                out.push(underscored);
            }
            if !out.iter().any(|s| s.eq_ignore_ascii_case(trimmed)) {
                out.push(trimmed.to_string());
            }
            out
        }

        fn collect_nfo_actor_entries(nfo: &fira_scanner::ParsedNfo) -> Vec<(&str, Option<&str>)> {
            if !nfo.actor_details.is_empty() {
                nfo.actor_details
                    .iter()
                    .map(|a| (a.name.as_str(), a.thumb.as_deref()))
                    .collect()
            } else {
                nfo.actors.iter().map(|n| (n.as_str(), None)).collect()
            }
        }

        const ACTOR_IMAGE_EXTS: &[&str] = &["jpg", "jpeg", "png", "webp"];

        if config.kind == SourceKind::Local {
            let Some(base) = config.addresses.first() else {
                return resolved;
            };
            let try_resolve_local = |video_path: &str,
                                     candidates: &[String],
                                     go_up_if_season: bool,
                                     resolved: &mut HashMap<String, String>|
             -> Option<VfsPath> {
                for raw_art in candidates {
                    let (abs_opt, rels) =
                        resolve_nfo_art_candidates(video_path, raw_art, go_up_if_season);
                    if let Some(ref abs_path) = abs_opt {
                        if Path::new(abs_path).is_file() {
                            resolved.insert(raw_art.trim().to_string(), abs_path.clone());
                            if let Some(vp) = VfsPath::parse(
                                abs_path.trim_start_matches('/').replace('\\', "/").as_str(),
                            ) {
                                resolved.insert(vp.as_str().to_string(), abs_path.clone());
                                return Some(vp);
                            }
                        }
                    }
                    for rel in rels {
                        let candidate = join_local_path(base, &rel);
                        if Path::new(&candidate).is_file() {
                            resolved.insert(raw_art.trim().to_string(), candidate.clone());
                            if let Some(vp) = VfsPath::parse(&rel) {
                                resolved.insert(vp.as_str().to_string(), candidate);
                                return Some(vp);
                            }
                        }
                    }
                }
                None
            };
            let mut local_actors_dir_cache: HashMap<String, Option<HashMap<String, String>>> =
                HashMap::new();
            let resolve_local_actors_for_nfo =
                |video_path: &str,
                 nfo: &fira_scanner::ParsedNfo,
                 go_up_if_season: bool,
                 dir_cache: &mut HashMap<String, Option<HashMap<String, String>>>,
                 resolved: &mut HashMap<String, String>| {
                    let actors = collect_nfo_actor_entries(nfo);
                    if actors.is_empty() {
                        return;
                    }
                    let base_dir = resolve_item_base_dir(video_path, go_up_if_season);
                    let actors_map = dir_cache
                        .entry(base_dir.clone())
                        .or_insert_with(|| {
                            let rel_actors = if base_dir.is_empty() {
                                ".actors".to_string()
                            } else {
                                format!("{base_dir}/.actors")
                            };
                            let abs_actors = join_local_path(base, &rel_actors);
                            let rd = std::fs::read_dir(&abs_actors).ok()?;
                            let mut map = HashMap::new();
                            for ent in rd.flatten() {
                                let path = ent.path();
                                if !path.is_file() {
                                    continue;
                                }
                                let Some(fname) = path.file_name().and_then(|n| n.to_str()) else {
                                    continue;
                                };
                                let lower = fname.to_ascii_lowercase();
                                if let Some((stem, ext)) = lower.rsplit_once('.') {
                                    if ACTOR_IMAGE_EXTS.contains(&ext) {
                                        let full = path.to_string_lossy().to_string();
                                        map.entry(lower.clone()).or_insert_with(|| full.clone());
                                        map.entry(stem.to_string()).or_insert(full);
                                    }
                                }
                            }
                            Some(map)
                        })
                        .as_ref();

                    for (actor_name, raw_thumb) in actors {
                        let mut found: Option<String> = None;
                        if let Some(raw) = raw_thumb.map(str::trim).filter(|s| !s.is_empty()) {
                            if raw.starts_with("http://") || raw.starts_with("https://") {
                                continue;
                            }
                            let (abs_opt, rels) =
                                resolve_nfo_art_candidates(video_path, raw, go_up_if_season);
                            if let Some(ref abs_path) = abs_opt {
                                if Path::new(abs_path).is_file() {
                                    found = Some(abs_path.clone());
                                }
                            }
                            if found.is_none() {
                                for rel in rels {
                                    let candidate = join_local_path(base, &rel);
                                    if Path::new(&candidate).is_file() {
                                        found = Some(candidate);
                                        break;
                                    }
                                }
                            }
                            if let Some(ref resolved_path) = found {
                                resolved.insert(raw.to_string(), resolved_path.clone());
                            }
                        }
                        if found.is_none() {
                            if let Some(map) = actors_map {
                                for stem in actor_thumb_stem_candidates(actor_name) {
                                    if let Some(hit) = map.get(&stem.to_ascii_lowercase()) {
                                        found = Some(hit.clone());
                                        break;
                                    }
                                }
                            }
                        }
                        if let Some(resolved_path) = found {
                            if let Some(raw) = raw_thumb.map(str::trim).filter(|s| !s.is_empty()) {
                                resolved
                                    .entry(raw.to_string())
                                    .or_insert_with(|| resolved_path.clone());
                            }
                            let actor_key = format!(
                                "__actor_thumb__:{}",
                                actor_name.trim().to_ascii_lowercase()
                            );
                            resolved.insert(actor_key, resolved_path);
                        }
                    }
                };
            for video in videos.iter_mut() {
                for p in [
                    &video.sidecar_poster,
                    &video.sidecar_backdrop,
                    &video.sidecar_clearlogo,
                    &video.sidecar_season_poster,
                    &video.sidecar_episode_thumb,
                ]
                .into_iter()
                .flatten()
                {
                    let raw = p.as_str();
                    if !Path::new(raw).is_absolute() {
                        resolved.insert(raw.to_string(), join_local_path(base, raw));
                    }
                }

                // 解析 `.nfo` / `tvshow.nfo` 内的本地路径与 Emby `<art>` 跨机路径回退
                let is_episode = video.parsed.kind == MediaKind::Episode;
                let vpath = video.path.as_str().to_string();
                if let Some(ref nfo) = video.nfo {
                    if !is_episode && video.sidecar_poster.is_none() {
                        video.sidecar_poster =
                            try_resolve_local(&vpath, &nfo.thumbs, false, &mut resolved);
                    } else if is_episode && video.sidecar_episode_thumb.is_none() {
                        video.sidecar_episode_thumb =
                            try_resolve_local(&vpath, &nfo.thumbs, false, &mut resolved);
                    }
                    if !is_episode && video.sidecar_backdrop.is_none() {
                        video.sidecar_backdrop =
                            try_resolve_local(&vpath, &nfo.fanarts, false, &mut resolved);
                    }
                    if video.sidecar_clearlogo.is_none() {
                        video.sidecar_clearlogo =
                            try_resolve_local(&vpath, &nfo.clearlogos, false, &mut resolved);
                    }
                    resolve_local_actors_for_nfo(
                        &vpath,
                        nfo,
                        false,
                        &mut local_actors_dir_cache,
                        &mut resolved,
                    );
                }
                if let Some(ref snfo) = video.series_nfo {
                    if video.sidecar_poster.is_none() {
                        video.sidecar_poster =
                            try_resolve_local(&vpath, &snfo.thumbs, true, &mut resolved);
                    }
                    if video.sidecar_backdrop.is_none() {
                        video.sidecar_backdrop =
                            try_resolve_local(&vpath, &snfo.fanarts, true, &mut resolved);
                    }
                    if video.sidecar_clearlogo.is_none() {
                        video.sidecar_clearlogo =
                            try_resolve_local(&vpath, &snfo.clearlogos, true, &mut resolved);
                    }
                    resolve_local_actors_for_nfo(
                        &vpath,
                        snfo,
                        true,
                        &mut local_actors_dir_cache,
                        &mut resolved,
                    );
                }
                if let Some(ref season_nfo) = video.season_nfo {
                    if is_episode && video.sidecar_season_poster.is_none() {
                        video.sidecar_season_poster =
                            try_resolve_local(&vpath, &season_nfo.thumbs, false, &mut resolved);
                    }
                }
            }
            return resolved;
        }

        let artwork = match ArtworkCache::new(self.data_dir.join("artwork")) {
            Ok(cache) => cache,
            Err(err) => {
                tracing::warn!(
                    target: "fira_core",
                    error = %err,
                    "failed to initialize artwork cache for remote sidecars"
                );
                for video in videos.iter_mut() {
                    video.sidecar_poster = None;
                    video.sidecar_backdrop = None;
                    video.sidecar_clearlogo = None;
                    video.sidecar_season_poster = None;
                    video.sidecar_episode_thumb = None;
                }
                return resolved;
            }
        };

        let mut dedup: HashMap<(ArtworkKind, String), Option<String>> = HashMap::new();
        async fn cache_with_dedup(
            vfs: &dyn Vfs,
            artwork: &ArtworkCache,
            dedup: &mut HashMap<(ArtworkKind, String), Option<String>>,
            kind: ArtworkKind,
            vpath: &VfsPath,
        ) -> Option<String> {
            let key = (kind, vpath.as_str().to_string());
            if let Some(existing) = dedup.get(&key) {
                return existing.clone();
            }
            let stored = cache_remote_sidecar(vfs, artwork, kind, vpath).await;
            dedup.insert(key, stored.clone());
            stored
        }
        #[allow(clippy::too_many_arguments)]
        async fn resolve_remote_nfo_art(
            vfs: &dyn Vfs,
            artwork: &ArtworkCache,
            dedup: &mut HashMap<(ArtworkKind, String), Option<String>>,
            resolved: &mut HashMap<String, String>,
            kind: ArtworkKind,
            video_path: &str,
            candidates: &[String],
            go_up_if_season: bool,
        ) -> Option<VfsPath> {
            for raw_art in candidates {
                let (_, rels) = resolve_nfo_art_candidates(video_path, raw_art, go_up_if_season);
                for rel in rels {
                    let Some(vp) = VfsPath::parse(&rel) else {
                        continue;
                    };
                    if let Some(local_path) = cache_with_dedup(vfs, artwork, dedup, kind, &vp).await
                    {
                        resolved.insert(raw_art.trim().to_string(), local_path.clone());
                        resolved.insert(vp.as_str().to_string(), local_path);
                        return Some(vp);
                    }
                }
            }
            None
        }

        let mut remote_actors_dir_cache: HashMap<String, Option<HashMap<String, VfsPath>>> =
            HashMap::new();
        #[allow(clippy::too_many_arguments)]
        async fn resolve_remote_actors_for_nfo(
            vfs: &dyn Vfs,
            artwork: &ArtworkCache,
            dedup: &mut HashMap<(ArtworkKind, String), Option<String>>,
            actors_dir_cache: &mut HashMap<String, Option<HashMap<String, VfsPath>>>,
            resolved: &mut HashMap<String, String>,
            video_path: &str,
            nfo: &fira_scanner::ParsedNfo,
            go_up_if_season: bool,
        ) {
            let actors = collect_nfo_actor_entries(nfo);
            if actors.is_empty() {
                return;
            }
            let base_dir = resolve_item_base_dir(video_path, go_up_if_season);
            if !actors_dir_cache.contains_key(&base_dir) {
                let rel_actors = if base_dir.is_empty() {
                    ".actors".to_string()
                } else {
                    format!("{base_dir}/.actors")
                };
                let loaded = if let Some(vp) = VfsPath::parse(&rel_actors) {
                    match tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.list_dir(&vp)).await {
                        Ok(Ok(entries)) => {
                            let mut map = HashMap::new();
                            for e in entries {
                                if e.meta.kind != fira_vfs::EntryKind::File {
                                    continue;
                                }
                                let Some(fname) = e.path.file_name() else {
                                    continue;
                                };
                                let lower = fname.to_ascii_lowercase();
                                if let Some((stem, ext)) = lower.rsplit_once('.') {
                                    if ACTOR_IMAGE_EXTS.contains(&ext) {
                                        map.entry(lower.clone()).or_insert_with(|| e.path.clone());
                                        map.entry(stem.to_string()).or_insert(e.path);
                                    }
                                }
                            }
                            Some(map)
                        }
                        _ => None,
                    }
                } else {
                    None
                };
                actors_dir_cache.insert(base_dir.clone(), loaded);
            }
            let actors_map = actors_dir_cache.get(&base_dir).and_then(|o| o.as_ref());

            for (actor_name, raw_thumb) in actors {
                let mut cached_local: Option<String> = None;
                if let Some(raw) = raw_thumb.map(str::trim).filter(|s| !s.is_empty()) {
                    if raw.starts_with("http://") || raw.starts_with("https://") {
                        continue;
                    }
                    let (_, rels) = resolve_nfo_art_candidates(video_path, raw, go_up_if_season);
                    for rel in rels {
                        // 若候选路径位于 `.actors/` 内且已缓存该目录列表，直接按列表命中跳过无效 404 往返。
                        if let Some((parent, leaf)) = rel.rsplit_once('/') {
                            if parent
                                .rsplit('/')
                                .next()
                                .is_some_and(|seg| seg.eq_ignore_ascii_case(".actors"))
                            {
                                if let Some(hit_vp) =
                                    actors_map.and_then(|m| m.get(&leaf.to_ascii_lowercase()))
                                {
                                    if let Some(local) = cache_with_dedup(
                                        vfs,
                                        artwork,
                                        dedup,
                                        ArtworkKind::Poster,
                                        hit_vp,
                                    )
                                    .await
                                    {
                                        cached_local = Some(local);
                                        break;
                                    }
                                }
                                continue;
                            }
                        }
                        let Some(vp) = VfsPath::parse(&rel) else {
                            continue;
                        };
                        if let Some(local) =
                            cache_with_dedup(vfs, artwork, dedup, ArtworkKind::Poster, &vp).await
                        {
                            cached_local = Some(local);
                            break;
                        }
                    }
                }
                if cached_local.is_none() {
                    if let Some(map) = actors_map {
                        for stem in actor_thumb_stem_candidates(actor_name) {
                            if let Some(hit_vp) = map.get(&stem.to_ascii_lowercase()) {
                                if let Some(local) = cache_with_dedup(
                                    vfs,
                                    artwork,
                                    dedup,
                                    ArtworkKind::Poster,
                                    hit_vp,
                                )
                                .await
                                {
                                    cached_local = Some(local);
                                    break;
                                }
                            }
                        }
                    }
                }
                if let Some(local_path) = cached_local {
                    if let Some(raw) = raw_thumb.map(str::trim).filter(|s| !s.is_empty()) {
                        resolved.insert(raw.to_string(), local_path.clone());
                    }
                    let actor_key =
                        format!("__actor_thumb__:{}", actor_name.trim().to_ascii_lowercase());
                    resolved.insert(actor_key, local_path);
                }
            }
        }

        for video in videos.iter_mut() {
            if let Some(ref vpath) = video.sidecar_poster {
                if let Some(local_path) =
                    cache_with_dedup(vfs, &artwork, &mut dedup, ArtworkKind::Poster, vpath).await
                {
                    resolved.insert(vpath.as_str().to_string(), local_path);
                } else {
                    video.sidecar_poster = None;
                }
            }

            if let Some(ref vpath) = video.sidecar_backdrop {
                if let Some(local_path) =
                    cache_with_dedup(vfs, &artwork, &mut dedup, ArtworkKind::Backdrop, vpath).await
                {
                    resolved.insert(vpath.as_str().to_string(), local_path);
                } else {
                    video.sidecar_backdrop = None;
                }
            }

            if let Some(ref vpath) = video.sidecar_clearlogo {
                if let Some(local_path) =
                    cache_with_dedup(vfs, &artwork, &mut dedup, ArtworkKind::Backdrop, vpath).await
                {
                    resolved.insert(vpath.as_str().to_string(), local_path);
                } else {
                    video.sidecar_clearlogo = None;
                }
            }

            if let Some(ref vpath) = video.sidecar_season_poster {
                if let Some(local_path) =
                    cache_with_dedup(vfs, &artwork, &mut dedup, ArtworkKind::Poster, vpath).await
                {
                    resolved.insert(vpath.as_str().to_string(), local_path);
                } else {
                    video.sidecar_season_poster = None;
                }
            }

            if let Some(ref vpath) = video.sidecar_episode_thumb {
                if let Some(local_path) =
                    cache_with_dedup(vfs, &artwork, &mut dedup, ArtworkKind::Backdrop, vpath).await
                {
                    resolved.insert(vpath.as_str().to_string(), local_path);
                } else {
                    video.sidecar_episode_thumb = None;
                }
            }

            // 若直接侧车图缺失或读取失败，逐条尝试 `.nfo`/`tvshow.nfo`/`season.nfo` 相对路径及 Emby `<art>` 跨机文件名回退
            let is_episode = video.parsed.kind == MediaKind::Episode;
            let vpath = video.path.as_str().to_string();
            if let Some(ref nfo) = video.nfo {
                if !is_episode && video.sidecar_poster.is_none() {
                    video.sidecar_poster = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Poster,
                        &vpath,
                        &nfo.thumbs,
                        false,
                    )
                    .await;
                } else if is_episode && video.sidecar_episode_thumb.is_none() {
                    video.sidecar_episode_thumb = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Backdrop,
                        &vpath,
                        &nfo.thumbs,
                        false,
                    )
                    .await;
                }
                if !is_episode && video.sidecar_backdrop.is_none() {
                    video.sidecar_backdrop = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Backdrop,
                        &vpath,
                        &nfo.fanarts,
                        false,
                    )
                    .await;
                }
                if video.sidecar_clearlogo.is_none() {
                    video.sidecar_clearlogo = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Backdrop,
                        &vpath,
                        &nfo.clearlogos,
                        false,
                    )
                    .await;
                }
                resolve_remote_actors_for_nfo(
                    vfs,
                    &artwork,
                    &mut dedup,
                    &mut remote_actors_dir_cache,
                    &mut resolved,
                    &vpath,
                    nfo,
                    false,
                )
                .await;
            }
            if let Some(ref snfo) = video.series_nfo {
                if video.sidecar_poster.is_none() {
                    video.sidecar_poster = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Poster,
                        &vpath,
                        &snfo.thumbs,
                        true,
                    )
                    .await;
                }
                if video.sidecar_backdrop.is_none() {
                    video.sidecar_backdrop = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Backdrop,
                        &vpath,
                        &snfo.fanarts,
                        true,
                    )
                    .await;
                }
                if video.sidecar_clearlogo.is_none() {
                    video.sidecar_clearlogo = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Backdrop,
                        &vpath,
                        &snfo.clearlogos,
                        true,
                    )
                    .await;
                }
                resolve_remote_actors_for_nfo(
                    vfs,
                    &artwork,
                    &mut dedup,
                    &mut remote_actors_dir_cache,
                    &mut resolved,
                    &vpath,
                    snfo,
                    true,
                )
                .await;
            }
            if let Some(ref season_nfo) = video.season_nfo {
                if is_episode && video.sidecar_season_poster.is_none() {
                    video.sidecar_season_poster = resolve_remote_nfo_art(
                        vfs,
                        &artwork,
                        &mut dedup,
                        &mut resolved,
                        ArtworkKind::Poster,
                        &vpath,
                        &season_nfo.thumbs,
                        false,
                    )
                    .await;
                }
            }
        }

        resolved
    }

}

#[derive(Debug)]
pub(crate) struct SelectedPathsScanReport {
    pub(crate) videos: Vec<ScannedVideo>,
    pub(crate) skipped_paths: Vec<String>,
    pub(crate) nfo_fingerprints: HashMap<String, u64>,
    pub(crate) had_dir_errors: bool,
}

/// 在 `SourceScanMode::Selected` 或自定义媒体库定向重扫下仅扫描选定目录与文件，并保留 `skipped_paths` 与目录错误标志。
pub(crate) async fn scan_selected_paths_with_report(
    vfs: &dyn Vfs,
    root: &VfsPath,
    selected_paths: &[String],
    options: &ScanOptions,
) -> Result<SelectedPathsScanReport> {
    if selected_paths.is_empty() {
        return Ok(SelectedPathsScanReport {
            videos: Vec::new(),
            skipped_paths: Vec::new(),
            nfo_fingerprints: HashMap::new(),
            had_dir_errors: false,
        });
    }
    let mut seen = std::collections::HashSet::new();
    let mut collected = Vec::new();
    let mut skipped_paths = Vec::new();
    let mut nfo_fingerprints = HashMap::new();
    let mut had_dir_errors = false;
    let mut succeeded_paths = 0usize;
    let mut last_error: Option<FiraError> = None;
    let root_str = root.as_str();

    for raw in selected_paths {
        if options.is_cancelled() {
            return Err(FiraError::new(
                ErrorCode::Cancelled,
                "source scan cancelled",
            ));
        }
        let Some(parsed) = VfsPath::parse(raw) else {
            continue;
        };
        let target = if root.is_root() {
            parsed
        } else if parsed.is_root() {
            root.clone()
        } else if parsed.as_str() == root_str
            || parsed
                .as_str()
                .strip_prefix(root_str)
                .is_some_and(|rest| rest.starts_with('/'))
        {
            parsed
        } else {
            root.join(parsed.as_str())
        };

        let meta = match vfs.stat(&target).await {
            Ok(m) => m,
            Err(err) if err.code == ErrorCode::NotFound => {
                succeeded_paths += 1;
                continue;
            }
            Err(err) => {
                tracing::warn!(
                    target: "fira_core",
                    path = %target.as_str(),
                    error = %err,
                    "selected path stat failed; continuing remaining selected paths"
                );
                had_dir_errors = true;
                last_error = Some(err);
                continue;
            }
        };
        match meta.kind {
            fira_vfs::EntryKind::Dir => {
                let dir_report = match fira_scanner::scan_directory_with_report(
                    vfs, &target, options,
                )
                .await
                {
                    Ok(r) => r,
                    Err(err) if err.code == ErrorCode::Cancelled || options.is_cancelled() => {
                        return Err(FiraError::new(
                            ErrorCode::Cancelled,
                            "source scan cancelled",
                        ));
                    }
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core",
                            path = %target.as_str(),
                            error = %err,
                            "selected directory scan failed; continuing remaining selected paths"
                        );
                        had_dir_errors = true;
                        last_error = Some(err);
                        continue;
                    }
                };
                succeeded_paths += 1;
                if dir_report.had_dir_errors {
                    had_dir_errors = true;
                }
                for p in dir_report.skipped_paths {
                    if seen.insert(p.clone()) {
                        skipped_paths.push(p);
                    }
                }
                nfo_fingerprints.extend(dir_report.nfo_fingerprints);
                for video in dir_report.videos {
                    if seen.insert(video.path.as_str().to_string()) {
                        collected.push(video);
                    }
                }
            }
            fira_vfs::EntryKind::File => {
                succeeded_paths += 1;
                let Some(file_name) = target.file_name() else {
                    continue;
                };
                if !fira_scanner::is_video_file(file_name)
                    || fira_scanner::is_ignored_video_file(file_name, meta.size)
                {
                    continue;
                }
                if !seen.insert(target.as_str().to_string()) {
                    continue;
                }
                let video_nfo_fp = if options.read_nfo {
                    fira_scanner::compute_single_file_nfo_fingerprint(vfs, &target).await
                } else {
                    0
                };
                let mut video_unchanged = false;
                if let Some(&(known_size, known_mtime)) = options.known_files.get(target.as_str()) {
                    if known_size == meta.size && known_mtime == meta.mtime_ms {
                        video_unchanged = true;
                        let nfo_changed = if !options.read_nfo {
                            false
                        } else if let Some(&known_fp) =
                            options.known_nfo_fingerprints.get(target.as_str())
                        {
                            known_fp != video_nfo_fp
                        } else {
                            options.track_nfo_changes && video_nfo_fp != 0
                        };
                        if !nfo_changed {
                            skipped_paths.push(target.as_str().to_string());
                            nfo_fingerprints.insert(target.as_str().to_string(), video_nfo_fp);
                            continue;
                        }
                    }
                }
                nfo_fingerprints.insert(target.as_str().to_string(), video_nfo_fp);
                let parent_name = target
                    .parent()
                    .and_then(|p| p.file_name().map(str::to_string));
                let mut parsed_name =
                    fira_scanner::filename::parse_video_filename(file_name, parent_name.as_deref());
                let probe = if video_unchanged {
                    options.known_probes.get(target.as_str()).cloned()
                } else if options.probe_headers {
                    fira_media_probe::probe_vfs(vfs, &target, Some(meta.size))
                        .await
                        .ok()
                } else {
                    None
                };
                let sidecars = fira_scanner::probe_single_file_sidecars(
                    vfs,
                    &target,
                    &parsed_name,
                    options.read_nfo,
                )
                .await;
                fira_scanner::apply_nfo_kind_override(
                    &mut parsed_name,
                    sidecars.nfo.as_ref(),
                    sidecars.series_nfo.as_ref(),
                );
                collected.push(ScannedVideo {
                    path: target,
                    size: meta.size,
                    mtime_ms: meta.mtime_ms,
                    parsed: parsed_name,
                    nfo: sidecars.nfo,
                    series_nfo: sidecars.series_nfo,
                    season_nfo: sidecars.season_nfo,
                    probe,
                    external_subtitles: sidecars.external_subtitles,
                    sidecar_poster: sidecars.sidecar_poster,
                    sidecar_backdrop: sidecars.sidecar_backdrop,
                    sidecar_clearlogo: sidecars.sidecar_clearlogo,
                    sidecar_season_poster: sidecars.sidecar_season_poster,
                    sidecar_episode_thumb: sidecars.sidecar_episode_thumb,
                });
            }
            fira_vfs::EntryKind::Other => {
                succeeded_paths += 1;
            }
        }
    }

    if succeeded_paths == 0 && collected.is_empty() && skipped_paths.is_empty() {
        if let Some(err) = last_error {
            return Err(err);
        }
    }

    Ok(SelectedPathsScanReport {
        videos: collected,
        skipped_paths,
        nfo_fingerprints,
        had_dir_errors,
    })
}

/// 在 `SourceScanMode::Selected` 下仅扫描选定的子目录与视频文件，并按路径去重。
#[cfg(test)]
pub(crate) async fn scan_selected_paths(
    vfs: &dyn Vfs,
    root: &VfsPath,
    selected_paths: &[String],
    options: &ScanOptions,
) -> Result<Vec<ScannedVideo>> {
    Ok(
        scan_selected_paths_with_report(vfs, root, selected_paths, options)
            .await?
            .videos,
    )
}

pub(crate) async fn cache_remote_sidecar(
    vfs: &dyn Vfs,
    artwork: &ArtworkCache,
    kind: ArtworkKind,
    path: &VfsPath,
) -> Option<String> {
    let read_result = tokio::time::timeout(
        REMOTE_OP_TIMEOUT,
        vfs.read_range(path, 0..(MAX_SIDECAR_ARTWORK_BYTES + 1)),
    )
    .await;
    let bytes = match read_result {
        Ok(Ok(b)) => b,
        Ok(Err(err)) => {
            tracing::debug!(
                target: "fira_core",
                path = %path.as_str(),
                error = %err,
                "failed to read remote sidecar artwork"
            );
            return None;
        }
        Err(_) => {
            tracing::debug!(
                target: "fira_core",
                path = %path.as_str(),
                "timed out reading remote sidecar artwork"
            );
            return None;
        }
    };
    if bytes.is_empty() || (bytes.len() as u64) > MAX_SIDECAR_ARTWORK_BYTES {
        tracing::debug!(
            target: "fira_core",
            path = %path.as_str(),
            size = bytes.len(),
            "skipping empty or oversized remote sidecar artwork"
        );
        return None;
    }
    match artwork.store_bytes(kind, bytes.to_vec()).await {
        Ok(cached) => Some(cached.to_string_lossy().to_string()),
        Err(err) => {
            tracing::debug!(
                target: "fira_core",
                path = %path.as_str(),
                error = %err,
                "failed to transcode/cache remote sidecar artwork"
            );
            None
        }
    }
}

