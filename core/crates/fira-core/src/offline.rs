// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 离线缓存任务调度器（PRD `OFF-01` / `OFF-02`）。
//!
//! 支持：
//! - 本地 / VFS（SMB/WebDAV/NFS/SFTP）/ 媒体服务器流式离线下载；
//! - `.part` 真实断点续传（优先经 `Vfs::read_range` 或 HTTP `Range` 从既有偏移恢复，源文件变更自动安全回退至 0）；
//! - 自动打包缓存同目录外挂侧车字幕（`.ass` / `.ssa` / `.srt` / `.vtt`）；
//! - 空间配额限制、已看完缓存自动清理（[`FiraCore::auto_clean_watched_downloads`]）与
//!   下一批未看剧集智能预下载规划（[`FiraCore::plan_next_unwatched_episodes`]）。

use crate::FiraCore;
use fira_library::{MediaItemDetail, OfflineDownloadRecord, OfflineStatus};
use fira_types::{
    now_ms, CoreEvent, ErrorCode, ExternalSubtitleTarget, FiraError, LibraryScope, MediaItemId,
    MediaKind, Result,
};
use fira_vfs::{Vfs, VfsPath};
use futures_util::StreamExt;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncSeekExt, AsyncWriteExt};
use tokio::sync::watch;

/// 离线缓存空间配额设置键（单位 MiB，`"0"` 表示不限）。
pub const SETTING_OFFLINE_QUOTA_MB: &str = "offline.quota_mb";
/// 仅在 Wi-Fi 下允许离线下载设置键（`"true"` / `"false"`，默认 `"true"`）。
pub const SETTING_OFFLINE_WIFI_ONLY: &str = "offline.wifi_only";
/// 当前网络是否处于计费/蜂窝连接设置键（`"true"` / `"false"`）。
pub const SETTING_NETWORK_METERED: &str = "network.metered";
/// 默认配额：20 GiB。
pub const DEFAULT_OFFLINE_QUOTA_MB: u64 = 20 * 1024;

/// 离线下载因计费网络触发仅 Wi-Fi 拦截时的结构化错误前缀。
pub const OFFLINE_WIFI_ONLY_BLOCKED_ERR: &str =
    "wifi_only_metered: offline downloads paused on metered connection while Wi-Fi-only is enabled";

/// VFS 离线下载与断点续传单块读取大小（512 KiB）。
const OFFLINE_VFS_CHUNK_BYTES: u64 = 512 * 1024;

/// 单份离线打包外挂字幕最大体积（16 MiB）。
const MAX_OFFLINE_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;

/// 离线存储空间统计摘要。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OfflineStorageSummary {
    /// 已完成离线缓存占用的字节数。
    pub used_bytes: u64,
    /// 配额上限（MiB；`0` 表示不限制）。
    pub quota_mb: u64,
    /// 已完成数量。
    pub completed_count: u64,
    /// 正在排队或下载中的任务数量。
    pub active_count: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DownloadStopSignal {
    Running,
    Pause,
    Cancel,
}

#[derive(Default)]
pub(crate) struct OfflineHub {
    signals: Mutex<HashMap<MediaItemId, watch::Sender<DownloadStopSignal>>>,
}

impl OfflineHub {
    fn register(&self, id: MediaItemId) -> watch::Receiver<DownloadStopSignal> {
        let (tx, rx) = watch::channel(DownloadStopSignal::Running);
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(prev) = guard.insert(id, tx) {
                let _ = prev.send(DownloadStopSignal::Pause);
            }
        }
        rx
    }

    fn pause(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(tx) = guard.remove(&id) {
                let _ = tx.send(DownloadStopSignal::Pause);
            }
        }
    }

    fn cancel(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(tx) = guard.remove(&id) {
                let _ = tx.send(DownloadStopSignal::Cancel);
            }
        }
    }

    fn finish(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.signals.lock() {
            guard.remove(&id);
        }
    }
}

enum DownloadSource {
    Vfs { vfs: Arc<dyn Vfs>, path: VfsPath },
    Http { url: String },
    LocalPath { path: PathBuf },
}

impl FiraCore {
    /// 离线缓存根目录（`<data_dir>/offline`）。
    pub fn offline_dir(&self) -> PathBuf {
        self.data_dir.join("offline")
    }

    /// 指定离线影片对应的打包外挂字幕目录（`<data_dir>/offline/item_<id>_subs`）。
    pub fn offline_subtitles_dir(&self, item_id: MediaItemId) -> PathBuf {
        self.offline_dir().join(format!("item_{}_subs", item_id.0))
    }

    /// 列出指定影片已随离线包缓存的本地外挂字幕列表（供断网播放挂载）。
    pub fn list_offline_bundled_subtitles(
        &self,
        item_id: MediaItemId,
    ) -> Vec<ExternalSubtitleTarget> {
        let sub_dir = self.offline_subtitles_dir(item_id);
        let Ok(entries) = std::fs::read_dir(&sub_dir) else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_file() {
                continue;
            }
            let Some(ext) = path
                .extension()
                .and_then(|s| s.to_str())
                .map(|s| s.to_ascii_lowercase())
            else {
                continue;
            };
            if !is_supported_offline_subtitle_ext(&ext) {
                continue;
            }
            let file_name = path
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("subtitle")
                .to_string();
            let lang = infer_lang_from_subtitle_name(&file_name);
            out.push(ExternalSubtitleTarget {
                title: file_name,
                language: lang,
                format: ext,
                uri: path.to_string_lossy().to_string(),
            });
        }
        out.sort_by(|a, b| a.title.cmp(&b.title));
        out
    }

    /// 列出全部离线下载记录。
    pub async fn offline_list(&self) -> Result<Vec<OfflineDownloadRecord>> {
        self.library.list_offline_downloads().await
    }

    /// 获取离线缓存空间与任务统计。
    pub async fn offline_storage(&self) -> Result<OfflineStorageSummary> {
        let list = self.library.list_offline_downloads().await?;
        let quota_mb = self.offline_quota_mb().await;
        let mut used_bytes = 0u64;
        let mut completed_count = 0u64;
        let mut active_count = 0u64;
        for item in list {
            match item.status {
                OfflineStatus::Completed => {
                    completed_count += 1;
                    let on_disk = std::fs::metadata(&item.local_path)
                        .map(|m| m.len())
                        .unwrap_or(item.bytes_done);
                    used_bytes = used_bytes.saturating_add(on_disk);
                }
                OfflineStatus::Queued | OfflineStatus::Downloading => {
                    active_count += 1;
                }
                OfflineStatus::Paused | OfflineStatus::Failed | OfflineStatus::Cancelled => {}
            }
        }
        Ok(OfflineStorageSummary {
            used_bytes,
            quota_mb,
            completed_count,
            active_count,
        })
    }

    /// 检查当前是否因开启「仅 Wi-Fi 离线下载」且处于计费/蜂窝网络而被拦截。
    pub async fn is_offline_blocked_by_metered_network(&self) -> bool {
        let wifi_only = self
            .library
            .get_setting(SETTING_OFFLINE_WIFI_ONLY.to_string())
            .await
            .ok()
            .flatten()
            .map(|v| {
                let trimmed = v.trim();
                !(trimmed.eq_ignore_ascii_case("false") || trimmed == "0")
            })
            .unwrap_or(true);
        if !wifi_only {
            return false;
        }
        let env_metered = self.network_env.read().map(|e| e.metered).unwrap_or(false);
        let setting_metered = self
            .library
            .get_setting(SETTING_NETWORK_METERED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| {
                let trimmed = v.trim();
                trimmed.eq_ignore_ascii_case("true") || trimmed == "1"
            });
        env_metered || setting_metered
    }

    /// 读取离线空间配额（MiB，`0` 表示不限制）。
    pub async fn offline_quota_mb(&self) -> u64 {
        self.library
            .get_setting(SETTING_OFFLINE_QUOTA_MB.to_string())
            .await
            .ok()
            .flatten()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .unwrap_or(DEFAULT_OFFLINE_QUOTA_MB)
    }

    /// 设置离线空间配额（MiB，`0` 表示不限制）。
    pub async fn offline_set_quota_mb(&self, quota_mb: u64) -> Result<OfflineStorageSummary> {
        self.library
            .set_setting(SETTING_OFFLINE_QUOTA_MB.to_string(), quota_mb.to_string())
            .await?;
        self.offline_storage().await
    }

    /// 将指定影片加入离线下载队列并立即在后台开始（或从既有 `.part` 断点恢复）缓存，
    /// 同时打包缓存关联的外挂侧车字幕（`.ass`/`.ssa`/`.srt`/`.vtt`）。
    pub async fn offline_enqueue(&self, item_id: MediaItemId) -> Result<OfflineDownloadRecord> {
        if let Some(existing) = self.library.get_offline_download(item_id).await? {
            if existing.status == OfflineStatus::Completed
                && Path::new(&existing.local_path).exists()
            {
                return Ok(existing);
            }
        }

        if self.is_offline_blocked_by_metered_network().await {
            if let Some(existing) = self.library.get_offline_download(item_id).await? {
                let preserved = std::fs::metadata(part_path(Path::new(&existing.local_path)))
                    .map(|m| m.len())
                    .unwrap_or(existing.bytes_done);
                let _ = self
                    .library
                    .update_offline_progress(
                        item_id,
                        OfflineStatus::Paused,
                        preserved,
                        existing.bytes_total.max(preserved),
                        Some(OFFLINE_WIFI_ONLY_BLOCKED_ERR.to_string()),
                    )
                    .await;
            }
            return Err(FiraError::new(
                ErrorCode::Network,
                OFFLINE_WIFI_ONLY_BLOCKED_ERR,
            ));
        }

        let detail = self.library.get_media_detail(item_id).await?;
        let target = self.resolve_playback_uncached(item_id).await?;
        let quota_mb = self.offline_quota_mb().await;
        if quota_mb > 0 {
            let used = self.library.offline_total_bytes().await?;
            let quota_bytes = quota_mb.saturating_mul(1024 * 1024);
            if used.saturating_add(target.size_bytes) > quota_bytes {
                return Err(FiraError::invalid(
                    "offline cache quota exceeded; raise quota or remove old downloads",
                ));
            }
        }

        let dir = self.offline_dir();
        std::fs::create_dir_all(&dir)?;
        let ext =
            crate::connect::stream::extension_from_uri_or_container(&target.container, &target.uri);
        let final_path = dir.join(format!("item_{}.{ext}", item_id.0));
        let local_path_str = final_path.to_string_lossy().to_string();

        let existing_part_bytes = std::fs::metadata(part_path(&final_path))
            .map(|m| m.len())
            .unwrap_or(0);

        let rec = OfflineDownloadRecord {
            item_id,
            item_uid: target.item_uid.clone(),
            title: target.title.clone(),
            subtitle: target.subtitle.clone(),
            container: ext,
            poster_path: detail.summary.poster_path.clone(),
            local_path: local_path_str,
            status: OfflineStatus::Queued,
            bytes_done: existing_part_bytes.min(target.size_bytes.max(existing_part_bytes)),
            bytes_total: target.size_bytes,
            error: None,
            updated_at: now_ms(),
        };
        self.library.upsert_offline_download(rec.clone()).await?;

        let source = self.resolve_download_source(&detail, &target.uri).await;
        let bundled_subs = target.external_subtitles.clone();
        let cancel_rx = self.offline.register(item_id);
        let core = self.clone();
        let expected_size = target.size_bytes;
        tokio::spawn(async move {
            run_download_task(
                core,
                item_id,
                source,
                detail,
                bundled_subs,
                final_path,
                expected_size,
                cancel_rx,
            )
            .await;
        });
        Ok(rec)
    }

    async fn resolve_download_source(
        &self,
        detail: &MediaItemDetail,
        resolved_uri: &str,
    ) -> DownloadSource {
        if let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref()) {
            if let Ok(source) = self.library.get_source(source_id).await {
                if source.config.kind.is_filesystem()
                    && !rel_path.to_ascii_lowercase().ends_with(".strm")
                {
                    if let (Ok(vfs), Some(vpath)) = (
                        self.vfs_for_source(&source.config),
                        VfsPath::parse(rel_path),
                    ) {
                        return DownloadSource::Vfs { vfs, path: vpath };
                    }
                }
            }
        }
        if resolved_uri.starts_with("http://") || resolved_uri.starts_with("https://") {
            DownloadSource::Http {
                url: resolved_uri.to_string(),
            }
        } else {
            DownloadSource::LocalPath {
                path: PathBuf::from(resolved_uri),
            }
        }
    }

    /// 暂停正在进行的离线下载任务（终止后台下载但保留 `.part` 断点文件，并标记为 `"paused"`）。
    pub async fn offline_pause(&self, item_id: MediaItemId) -> Result<OfflineDownloadRecord> {
        self.offline.pause(item_id);
        let existing = self
            .library
            .get_offline_download(item_id)
            .await?
            .ok_or_else(|| {
                FiraError::not_found(format!("offline download {} not found", item_id.0))
            })?;
        if existing.status == OfflineStatus::Completed {
            return Ok(existing);
        }
        let preserved = std::fs::metadata(part_path(Path::new(&existing.local_path)))
            .map(|m| m.len())
            .unwrap_or(existing.bytes_done);
        let total = existing.bytes_total.max(preserved);
        self.library
            .update_offline_progress(item_id, OfflineStatus::Paused, preserved, total, None)
            .await?;
        let updated =
            self.library
                .get_offline_download(item_id)
                .await?
                .unwrap_or(OfflineDownloadRecord {
                    status: OfflineStatus::Paused,
                    bytes_done: preserved,
                    bytes_total: total,
                    error: None,
                    updated_at: now_ms(),
                    ..existing
                });
        Ok(updated)
    }

    /// 恢复已暂停/失败的离线下载任务（先校验仅 Wi-Fi 计费网络限制，再从既有 `.part` 断点续传）。
    pub async fn offline_resume(&self, item_id: MediaItemId) -> Result<OfflineDownloadRecord> {
        let existing = self
            .library
            .get_offline_download(item_id)
            .await?
            .ok_or_else(|| {
                FiraError::not_found(format!("offline download {} not found", item_id.0))
            })?;
        if existing.status == OfflineStatus::Completed && Path::new(&existing.local_path).exists() {
            return Ok(existing);
        }
        self.offline_enqueue(item_id).await
    }

    /// 取消正在进行或已暂停的离线下载任务并清理 `.part` 临时文件。
    pub async fn offline_cancel(&self, item_id: MediaItemId) -> Result<()> {
        self.offline.cancel(item_id);
        if let Ok(Some(existing)) = self.library.get_offline_download(item_id).await {
            if !existing.local_path.is_empty() {
                let _ = std::fs::remove_file(part_path(Path::new(&existing.local_path)));
            }
        }
        self.library
            .update_offline_progress(item_id, OfflineStatus::Cancelled, 0, 0, None)
            .await?;
        Ok(())
    }

    /// 删除离线缓存记录并清理本地视频文件、`.part` 临时文件与打包外挂字幕目录。
    pub async fn offline_remove(&self, item_id: MediaItemId) -> Result<()> {
        self.offline.cancel(item_id);
        if let Some(path) = self.library.delete_offline_download(item_id).await? {
            if !path.is_empty() {
                let p = PathBuf::from(&path);
                let _ = std::fs::remove_file(&p);
                let part = part_path(&p);
                let _ = std::fs::remove_file(part);
            }
        }
        let sub_dir = self.offline_subtitles_dir(item_id);
        if sub_dir.exists() {
            let _ = std::fs::remove_dir_all(sub_dir);
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 自动清理已看完影片的离线缓存，释放存储空间并返回被清理的条目 ID 列表（`OFF-02`）。
    pub async fn auto_clean_watched_downloads(&self) -> Result<Vec<MediaItemId>> {
        let records = self.library.list_offline_downloads().await?;
        let mut removed = Vec::new();
        for rec in records {
            if rec.status != OfflineStatus::Completed {
                continue;
            }
            let is_watched = self
                .library
                .get_media_detail(rec.item_id)
                .await
                .map(|d| d.summary.is_watched)
                .unwrap_or(false);
            if is_watched {
                self.offline_remove(rec.item_id).await?;
                removed.push(rec.item_id);
            }
        }
        Ok(removed)
    }

    /// 规划某部剧集接下来待缓存的最多 `count` 集未看单集（自动跳过已看完或已入队/已缓存的单集，`OFF-02`）。
    ///
    /// 若传入的是单集 ID 且关联了父剧集，将自动解析其所属剧集并规划后续未看集数。
    pub async fn plan_next_unwatched_episodes(
        &self,
        series_or_episode_id: MediaItemId,
        count: usize,
    ) -> Result<Vec<MediaItemId>> {
        if count == 0 {
            return Ok(Vec::new());
        }
        let mut detail = self.library.get_media_detail(series_or_episode_id).await?;
        if detail.summary.kind == MediaKind::Episode {
            if let Some(parent_id) = detail.summary.parent_id {
                detail = self.library.get_media_detail(parent_id).await?;
            }
        }
        if detail.summary.kind != MediaKind::Series {
            return Ok(Vec::new());
        }

        let existing_offline: HashSet<MediaItemId> = self
            .library
            .list_offline_downloads()
            .await?
            .into_iter()
            .filter(|r| {
                matches!(
                    r.status,
                    OfflineStatus::Completed | OfflineStatus::Queued | OfflineStatus::Downloading
                )
            })
            .map(|r| r.item_id)
            .collect();

        let planned: Vec<MediaItemId> = detail
            .episodes
            .into_iter()
            .filter(|ep| !ep.is_watched && !existing_offline.contains(&ep.id))
            .take(count)
            .map(|ep| ep.id)
            .collect();
        Ok(planned)
    }
}

fn part_path(final_path: &Path) -> PathBuf {
    let mut os = final_path.as_os_str().to_os_string();
    os.push(".part");
    PathBuf::from(os)
}

#[allow(clippy::too_many_arguments)]
async fn run_download_task(
    core: FiraCore,
    item_id: MediaItemId,
    source: DownloadSource,
    detail: MediaItemDetail,
    external_subs: Vec<ExternalSubtitleTarget>,
    final_path: PathBuf,
    expected_size: u64,
    signal_rx: watch::Receiver<DownloadStopSignal>,
) {
    let part = part_path(&final_path);
    let existing_bytes = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
    let _ = core
        .library
        .update_offline_progress(
            item_id,
            OfflineStatus::Downloading,
            existing_bytes.min(expected_size.max(existing_bytes)),
            expected_size,
            None,
        )
        .await;

    let res = match source {
        DownloadSource::Vfs { vfs, path } => {
            download_vfs_resumable(
                &core,
                item_id,
                vfs.as_ref(),
                &path,
                &part,
                expected_size,
                signal_rx.clone(),
            )
            .await
        }
        DownloadSource::Http { url } => {
            download_http_resumable(
                &core,
                item_id,
                &url,
                &part,
                expected_size,
                signal_rx.clone(),
            )
            .await
        }
        DownloadSource::LocalPath { path } => {
            copy_local_resumable(
                &core,
                item_id,
                &path,
                &part,
                expected_size,
                signal_rx.clone(),
            )
            .await
        }
    };

    let final_signal = *signal_rx.borrow();
    core.offline.finish(item_id);
    match res {
        Ok((done, total)) => {
            if let Err(err) = std::fs::rename(&part, &final_path) {
                let _ = std::fs::remove_file(&part);
                let _ = core
                    .library
                    .update_offline_progress(
                        item_id,
                        OfflineStatus::Failed,
                        0,
                        total,
                        Some(format!("finalize offline file: {err}")),
                    )
                    .await;
                return;
            }
            // 同步打包外挂侧车字幕（失败不阻塞视频离线完成）
            let _ = bundle_sidecar_subtitles(&core, item_id, &detail, &external_subs).await;

            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Completed,
                    done,
                    total.max(done),
                    None,
                )
                .await;
            let _ = core.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Err(err)
            if err.code == ErrorCode::Cancelled && final_signal == DownloadStopSignal::Pause =>
        {
            // 暂停：保留 `.part` 文件以便下次从断点恢复
            let preserved_bytes = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Paused,
                    preserved_bytes,
                    expected_size.max(preserved_bytes),
                    None,
                )
                .await;
        }
        Err(err) if err.code == ErrorCode::Cancelled => {
            let _ = std::fs::remove_file(&part);
            let _ = core
                .library
                .update_offline_progress(item_id, OfflineStatus::Cancelled, 0, expected_size, None)
                .await;
        }
        Err(err) => {
            // 非取消导致的网络/IO 中断保留 `.part` 文件，便于下次续传恢复
            let preserved_bytes = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Failed,
                    preserved_bytes,
                    expected_size.max(preserved_bytes),
                    Some(err.message),
                )
                .await;
        }
    }
}

/// 基于 `Vfs::read_range` 的真实 `.part` 断点续传下载器。
async fn download_vfs_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    vfs: &dyn Vfs,
    vpath: &VfsPath,
    dest: &Path,
    expected_size: u64,
    signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64)> {
    let remote_size = vfs
        .stat(vpath)
        .await
        .map(|m| m.size)
        .unwrap_or(expected_size);
    let total = remote_size.max(expected_size);

    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
    let can_resume = existing_len > 0 && (total == 0 || existing_len <= total);

    let (mut writer, mut offset) = if can_resume {
        let f = tokio::fs::OpenOptions::new()
            .write(true)
            .append(true)
            .open(dest)
            .await?;
        (f, existing_len)
    } else {
        let f = tokio::fs::File::create(dest).await?;
        (f, 0u64)
    };

    if total > 0 && offset == total {
        writer.flush().await?;
        return Ok((offset, total));
    }

    let mut last_report = offset;
    loop {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = writer.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let end = if total > 0 {
            (offset.saturating_add(OFFLINE_VFS_CHUNK_BYTES)).min(total)
        } else {
            offset.saturating_add(OFFLINE_VFS_CHUNK_BYTES)
        };
        if total > 0 && offset >= total {
            break;
        }
        let chunk = vfs.read_range(vpath, offset..end).await?;
        if chunk.is_empty() {
            break;
        }
        writer.write_all(&chunk).await?;
        offset = offset.saturating_add(chunk.len() as u64);
        if offset.saturating_sub(last_report) >= 512 * 1024 {
            last_report = offset;
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Downloading,
                    offset,
                    total.max(offset),
                    None,
                )
                .await;
        }
        if (chunk.len() as u64) < (end - (offset - chunk.len() as u64)) {
            break;
        }
    }

    writer.flush().await?;
    Ok((offset, total.max(offset)))
}

async fn download_http_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    url: &str,
    dest: &Path,
    expected_size: u64,
    signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64)> {
    let client = reqwest::Client::new();
    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);

    let resp = if existing_len > 0 {
        let r = client
            .get(url)
            .header(reqwest::header::RANGE, format!("bytes={existing_len}-"))
            .send()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("offline http: {e}")))?;
        if r.status() == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            // 远端文件已变化或缩小，回退至 0 重新下载
            client
                .get(url)
                .send()
                .await
                .map_err(|e| FiraError::new(ErrorCode::Network, format!("offline http: {e}")))?
        } else {
            r
        }
    } else {
        client
            .get(url)
            .send()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("offline http: {e}")))?
    };

    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline http status {}", resp.status()),
        ));
    }

    let resumed = existing_len > 0 && resp.status() == reqwest::StatusCode::PARTIAL_CONTENT;
    let total = if resumed {
        parse_content_range_total(resp.headers())
            .or_else(|| {
                resp.content_length()
                    .map(|rem| existing_len.saturating_add(rem))
            })
            .unwrap_or(expected_size)
    } else {
        resp.content_length().unwrap_or(expected_size)
    };

    let (mut file, mut done) = if resumed {
        let f = tokio::fs::OpenOptions::new()
            .write(true)
            .append(true)
            .open(dest)
            .await?;
        (f, existing_len)
    } else {
        let f = tokio::fs::File::create(dest).await?;
        (f, 0u64)
    };

    let mut stream = resp.bytes_stream();
    let mut last_report = done;

    while let Some(chunk) = stream.next().await {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = file.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let bytes =
            chunk.map_err(|e| FiraError::new(ErrorCode::Network, format!("offline chunk: {e}")))?;
        file.write_all(&bytes).await?;
        done = done.saturating_add(bytes.len() as u64);
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Downloading,
                    done,
                    total.max(done),
                    None,
                )
                .await;
        }
    }
    file.flush().await?;
    Ok((done, total.max(done)))
}

async fn copy_local_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    src: &Path,
    dest: &Path,
    expected_size: u64,
    signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64)> {
    use tokio::io::AsyncReadExt;

    let mut reader = tokio::fs::File::open(src).await?;
    let total = reader
        .metadata()
        .await
        .map(|m| m.len())
        .unwrap_or(expected_size);
    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
    let can_resume = existing_len > 0 && existing_len <= total;

    let (mut writer, mut done) = if can_resume {
        reader.seek(std::io::SeekFrom::Start(existing_len)).await?;
        let f = tokio::fs::OpenOptions::new()
            .write(true)
            .append(true)
            .open(dest)
            .await?;
        (f, existing_len)
    } else {
        let f = tokio::fs::File::create(dest).await?;
        (f, 0u64)
    };

    let mut buf = vec![0u8; 256 * 1024];
    let mut last_report = done;

    loop {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = writer.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let n = reader.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        writer.write_all(&buf[..n]).await?;
        done = done.saturating_add(n as u64);
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Downloading,
                    done,
                    total.max(done),
                    None,
                )
                .await;
        }
    }
    writer.flush().await?;
    Ok((done, total.max(done)))
}

async fn bundle_sidecar_subtitles(
    core: &FiraCore,
    item_id: MediaItemId,
    detail: &MediaItemDetail,
    external_subs: &[ExternalSubtitleTarget],
) -> Result<usize> {
    let sub_dir = core.offline_subtitles_dir(item_id);
    let mut saved = 0usize;
    let mut seen_names: HashSet<String> = HashSet::new();

    // 1. 优先打包已解析的外挂字幕目标（兼容本机路径与回环代理 HTTP URL）
    let http = reqwest::Client::new();
    for (idx, sub) in external_subs.iter().enumerate() {
        let ext = sub.format.trim().to_ascii_lowercase();
        if !is_supported_offline_subtitle_ext(&ext) {
            continue;
        }
        let bytes = if sub.uri.starts_with("http://") || sub.uri.starts_with("https://") {
            let Ok(resp) = http.get(&sub.uri).send().await else {
                continue;
            };
            if !resp.status().is_success() {
                continue;
            }
            let Ok(b) = resp.bytes().await else {
                continue;
            };
            b.to_vec()
        } else {
            let p = Path::new(&sub.uri);
            let Ok(meta) = std::fs::metadata(p) else {
                continue;
            };
            if !meta.is_file() || meta.len() > MAX_OFFLINE_SUBTITLE_BYTES {
                continue;
            }
            let Ok(b) = std::fs::read(p) else {
                continue;
            };
            b
        };

        if bytes.is_empty() || (bytes.len() as u64) > MAX_OFFLINE_SUBTITLE_BYTES {
            continue;
        }
        std::fs::create_dir_all(&sub_dir)?;
        let lang = sub
            .language
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("sub");
        let name = format!("sub_{idx:02}.{lang}.{ext}");
        if seen_names.insert(name.clone()) {
            std::fs::write(sub_dir.join(name), bytes)?;
            saved += 1;
        }
    }

    // 2. 若来源为本地目录，补充扫描同目录下与视频同前缀但尚未入库的外挂字幕（.ass/.ssa/.srt/.vtt）
    if let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref()) {
        if let Ok(source) = core.library.get_source(source_id).await {
            if source.config.kind == fira_types::SourceKind::Local {
                if let Some(base) = source.config.addresses.first() {
                    let video_full = PathBuf::from(crate::join_local_path(base, rel_path));
                    if let (Some(parent), Some(stem)) = (
                        video_full.parent(),
                        video_full.file_stem().and_then(|s| s.to_str()),
                    ) {
                        let stem_lower = stem.to_ascii_lowercase();
                        if let Ok(entries) = std::fs::read_dir(parent) {
                            for entry in entries.flatten() {
                                let p = entry.path();
                                if !p.is_file() {
                                    continue;
                                }
                                let Some(ext) = p
                                    .extension()
                                    .and_then(|s| s.to_str())
                                    .map(|s| s.to_ascii_lowercase())
                                else {
                                    continue;
                                };
                                if !is_supported_offline_subtitle_ext(&ext) {
                                    continue;
                                }
                                let Some(fname) = p.file_name().and_then(|s| s.to_str()) else {
                                    continue;
                                };
                                if !fname.to_ascii_lowercase().starts_with(&stem_lower) {
                                    continue;
                                }
                                if !seen_names.insert(fname.to_string()) {
                                    continue;
                                }
                                if let Ok(meta) = std::fs::metadata(&p) {
                                    if meta.len() > 0 && meta.len() <= MAX_OFFLINE_SUBTITLE_BYTES {
                                        if let Ok(bytes) = std::fs::read(&p) {
                                            std::fs::create_dir_all(&sub_dir)?;
                                            std::fs::write(sub_dir.join(fname), bytes)?;
                                            saved += 1;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Ok(saved)
}

fn parse_content_range_total(headers: &reqwest::header::HeaderMap) -> Option<u64> {
    let val = headers.get(reqwest::header::CONTENT_RANGE)?.to_str().ok()?;
    let (_, total_str) = val.rsplit_once('/')?;
    total_str.trim().parse::<u64>().ok()
}

fn is_supported_offline_subtitle_ext(ext: &str) -> bool {
    matches!(ext, "ass" | "ssa" | "srt" | "vtt")
}

fn infer_lang_from_subtitle_name(file_name: &str) -> Option<String> {
    let parts: Vec<&str> = file_name.split('.').collect();
    if parts.len() >= 3 {
        let candidate = parts[parts.len() - 2].trim();
        if !candidate.is_empty() && candidate.len() <= 10 {
            return Some(candidate.to_string());
        }
    }
    None
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_types::{SourceConfig, SourceKind, WatchProgress};
    use std::collections::BTreeMap;
    use std::time::Duration;

    #[tokio::test]
    async fn offline_download_resumes_part_bundles_subtitles_and_smart_cleans() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_v2_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        // 构造含确定字节模式的视频文件 + 同目录外挂字幕
        let payload: Vec<u8> = (0..16_384).map(|i| (i % 251) as u8).collect();
        let src_file = media_dir.join("Blade Runner (1982) 1080p.mp4");
        std::fs::write(&src_file, &payload).unwrap();
        let sidecar_sub = media_dir.join("Blade Runner (1982) 1080p.zh.srt");
        std::fs::write(&sidecar_sub, "1\n00:00:01,000 --> 00:00:03,000\n银翼杀手\n").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let source_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Media".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(source_id, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let item_id = items[0].id;
        let item_uid = items[0].uid.0.clone();

        // 预先写入前 4096 字节的 `.part` 文件模拟上次中断，验证真实断点续传！
        let offline_dir = core.offline_dir();
        std::fs::create_dir_all(&offline_dir).unwrap();
        let pre_part = offline_dir.join(format!("item_{}.mp4.part", item_id.0));
        std::fs::write(&pre_part, &payload[..4096]).unwrap();

        core.offline_enqueue(item_id).await.unwrap();
        let mut completed = None;
        for _ in 0..40 {
            let list = core.offline_list().await.unwrap();
            if let Some(rec) = list.into_iter().find(|r| r.item_id == item_id) {
                if rec.status == OfflineStatus::Completed {
                    completed = Some(rec);
                    break;
                }
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let rec = completed.expect("offline download completed");
        assert_eq!(rec.bytes_done, payload.len() as u64);
        assert_eq!(std::fs::read(&rec.local_path).unwrap(), payload);

        // 验证外挂字幕已随离线包打包，且删除源文件与原字幕后仍可断网挂载
        let bundled = core.list_offline_bundled_subtitles(item_id);
        assert!(!bundled.is_empty());
        std::fs::remove_file(&src_file).unwrap();
        std::fs::remove_file(&sidecar_sub).unwrap();
        let target = core.resolve_playback(item_id).await.unwrap();
        assert_eq!(target.uri, rec.local_path);
        assert!(!target.via_proxy);
        assert!(!target.external_subtitles.is_empty());

        // 标记已看完后执行 auto_clean_watched_downloads 应自动清理视频与打包字幕
        core.save_watch_progress(WatchProgress {
            item_uid,
            position_ms: 95_000,
            duration_ms: 100_000,
            is_watched: true,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();

        let cleaned = core.auto_clean_watched_downloads().await.unwrap();
        assert_eq!(cleaned, vec![item_id]);
        assert!(!Path::new(&rec.local_path).exists());
        assert!(core.list_offline_bundled_subtitles(item_id).is_empty());
        assert!(core.offline_list().await.unwrap().is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn plan_next_unwatched_episodes_skips_watched_and_already_cached() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_plan_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("shows");
        std::fs::create_dir_all(&media_dir).unwrap();
        for ep in 1..=4 {
            std::fs::write(media_dir.join(format!("Andor.S01E0{ep}.mkv")), b"ep").unwrap();
        }

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Shows".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let series = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap();
        let detail = core.library().get_media_detail(series[0].id).await.unwrap();
        assert_eq!(detail.episodes.len(), 4);

        // 第 1 集标记已看完
        core.save_watch_progress(WatchProgress {
            item_uid: detail.episodes[0].uid.0.clone(),
            position_ms: 1000,
            duration_ms: 1000,
            is_watched: true,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();

        // 规划接下来 2 集未看剧集 -> 应返回第 2、3 集
        let planned = core
            .plan_next_unwatched_episodes(series[0].id, 2)
            .await
            .unwrap();
        assert_eq!(planned, vec![detail.episodes[1].id, detail.episodes[2].id]);

        // 传入单集 ID 也应自动解析到所属剧集
        let planned_from_ep = core
            .plan_next_unwatched_episodes(detail.episodes[0].id, 3)
            .await
            .unwrap();
        assert_eq!(
            planned_from_ep,
            vec![
                detail.episodes[1].id,
                detail.episodes[2].id,
                detail.episodes[3].id
            ]
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn offline_wifi_only_blocks_metered_and_pause_preserves_part_for_resume() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_pause_wifi_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let payload = vec![0x5Au8; 256 * 1024];
        std::fs::write(media_dir.join("Dune.2021.mkv"), &payload).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let item_id = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()[0]
            .id;

        // 1. Wi-Fi-only enabled + network.metered=true blocks enqueue with structured error
        core.library()
            .set_setting(SETTING_OFFLINE_WIFI_ONLY.to_string(), "true".to_string())
            .await
            .unwrap();
        core.library()
            .set_setting(SETTING_NETWORK_METERED.to_string(), "true".to_string())
            .await
            .unwrap();
        let blocked_err = core.offline_enqueue(item_id).await.unwrap_err();
        assert!(
            blocked_err.message.contains("wifi_only_metered"),
            "unexpected error: {blocked_err}"
        );

        // 2. Seed a partial download record + .part file, verify pause keeps .part & marks paused
        let offline_dir = core.offline_dir();
        std::fs::create_dir_all(&offline_dir).unwrap();
        let final_path = offline_dir.join(format!("item_{}.mkv", item_id.0));
        let p_path = part_path(&final_path);
        std::fs::write(&p_path, &payload[..64 * 1024]).unwrap();
        let detail = core.library().get_media_detail(item_id).await.unwrap();
        core.library()
            .upsert_offline_download(OfflineDownloadRecord {
                item_id,
                item_uid: detail.summary.uid.0.clone(),
                title: detail.summary.title.clone(),
                subtitle: None,
                container: "mkv".to_string(),
                poster_path: None,
                local_path: final_path.to_string_lossy().to_string(),
                status: OfflineStatus::Downloading,
                bytes_done: 64 * 1024,
                bytes_total: payload.len() as u64,
                error: None,
                updated_at: now_ms(),
            })
            .await
            .unwrap();

        let paused = core.offline_pause(item_id).await.unwrap();
        assert_eq!(paused.status, OfflineStatus::Paused);
        assert_eq!(paused.bytes_done, 64 * 1024);
        assert!(p_path.exists(), "pause must preserve .part file");

        // 3. Resume still blocked while metered + wifi_only=true
        let resume_blocked = core.offline_resume(item_id).await.unwrap_err();
        assert!(resume_blocked.message.contains("wifi_only_metered"));
        assert!(p_path.exists());

        // 4. Disable metered flag -> offline_resume succeeds and finishes from .part
        core.library()
            .set_setting(SETTING_NETWORK_METERED.to_string(), "false".to_string())
            .await
            .unwrap();
        let resumed = core.offline_resume(item_id).await.unwrap();
        assert_eq!(resumed.status, OfflineStatus::Queued);
        assert_eq!(resumed.bytes_done, 64 * 1024);

        for _ in 0..40 {
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
            if let Some(rec) = core.library().get_offline_download(item_id).await.unwrap() {
                if rec.status == OfflineStatus::Completed {
                    break;
                }
            }
        }
        let done = core
            .library()
            .get_offline_download(item_id)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(done.status, OfflineStatus::Completed);
        assert_eq!(std::fs::read(&final_path).unwrap(), payload);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
