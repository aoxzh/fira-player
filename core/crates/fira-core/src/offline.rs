// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 离线缓存任务调度器（PRD `OFF-01` / `OFF-02`）。
//!
//! 支持：
//! - 本地 / VFS（SMB/WebDAV/NFS/SFTP）/ 媒体服务器流式离线下载；
//! - `.part` 真实断点续传，持久化源文件版本指纹（`file_id`/`etag`/`size_bytes`/`mtime_ms`
//!   与断点前缀/边界 SHA-256 校验），源文件变更或截断时拒绝错拼并明确报错提示重下；
//! - 原子 SQLite 事务配额检查与字节预留（含排队/下载中预留字节与已暂停局部字节），
//!   未知长度流边写边校验配额；
//! - 区分连接类型（Wi-Fi / 有线 / 蜂窝）与计费标记，在入队、恢复及网络实时切换至蜂窝/计费时
//!   自动暂停活跃下载并保留 `.part` 进度，切回 Wi-Fi 后自动恢复；
//! - 自动打包缓存同目录外挂侧车字幕（`.ass` / `.ssa` / `.srt` / `.vtt`）；
//! - 已看完缓存自动清理（[`FiraCore::auto_clean_watched_downloads`]）与
//!   下一批未看剧集智能预下载规划（[`FiraCore::plan_next_unwatched_episodes`]）。

use crate::{
    has_remote_address, join_local_path, FiraCore, NetworkConnectionType, NetworkEnvironment,
};
use fira_library::{
    pick_best_version_for_network, MediaItemDetail, OfflineDownloadRecord, OfflineStatus,
};
use fira_types::{
    now_ms, CoreEvent, ErrorCode, ExternalSubtitleTarget, FiraError, LibraryScope, MediaItemId,
    MediaKind, Result, SourceConfig, SourceId,
};
use fira_vfs::{Vfs, VfsPath};
use futures_util::StreamExt;
use ring::digest;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, UNIX_EPOCH};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::sync::{watch, Semaphore};

/// 离线缓存空间配额设置键（单位 MiB，`"0"` 表示不限）。
pub const SETTING_OFFLINE_QUOTA_MB: &str = "offline.quota_mb";
/// 仅在 Wi-Fi 下允许离线下载设置键（`"true"` / `"false"`，默认 `"true"`）。
pub const SETTING_OFFLINE_WIFI_ONLY: &str = "offline.wifi_only";
/// 看完后自动清理离线缓存设置键（`"true"` / `"false"`，默认 `"false"`）。
pub const SETTING_OFFLINE_AUTO_CLEAN_WATCHED: &str = "offline.auto_clean_watched";
/// 同时执行的最大离线下载并发任务数上限（防多任务争抢宽带与磁盘 IO）。
pub const MAX_CONCURRENT_OFFLINE_DOWNLOADS: usize = 2;
/// 当前网络是否处于计费/蜂窝连接设置键（`"true"` / `"false"`）。
pub const SETTING_NETWORK_METERED: &str = "network.metered";
/// 默认配额：20 GiB。
pub const DEFAULT_OFFLINE_QUOTA_MB: u64 = 20 * 1024;

/// 离线下载因计费/蜂窝网络触发仅 Wi-Fi 拦截时的结构化错误前缀。
pub const OFFLINE_WIFI_ONLY_BLOCKED_ERR: &str =
    "wifi_only_metered: offline downloads paused on metered connection while Wi-Fi-only is enabled";

/// 离线下载因源文件版本变化/替换而被中止时的结构化错误前缀。
pub const OFFLINE_SOURCE_CHANGED_ERR: &str =
    "source_changed: source file changed since download started; please re-download";

/// 离线下载因超出磁盘配额而被拒绝或中止时的结构化错误前缀。
pub const OFFLINE_QUOTA_EXCEEDED_ERR: &str =
    "offline_quota_exceeded: offline cache quota exceeded; raise quota or remove old downloads";

/// 零 FRB 变更内部查询前缀：按指定 `file_id` 入队离线下载。
pub const QUERY_OFFLINE_ENQUEUE_FOR_FILE_PREFIX: &str = "__fira_query__:offline:enqueue_for_file:";
/// 零 FRB 变更内部查询键：读取完整离线存储统计（含 `reserved_bytes`）。
pub const QUERY_OFFLINE_STORAGE: &str = "__fira_query__:offline:storage";
/// 零 FRB 变更内部查询前缀：注入完整网络环境（含 `connection_type`）。
pub const QUERY_NETWORK_SET_ENVIRONMENT_PREFIX: &str = "__fira_query__:network:set_environment:";

/// VFS 离线下载与断点续传单块读取大小（512 KiB）。
const OFFLINE_VFS_CHUNK_BYTES: u64 = 512 * 1024;

/// 断点续传边界校验窗口大小（4 KiB）。
const OFFLINE_BOUNDARY_CHECK_BYTES: u64 = 4096;

/// 已知总长度时，连续空读重试上限。
const OFFLINE_SHORT_READ_MAX_EMPTY_RETRIES: usize = 3;

/// 单份离线打包外挂字幕最大体积（16 MiB）。
const MAX_OFFLINE_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;

/// 离线存储空间统计摘要。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct OfflineStorageSummary {
    /// 已完成离线缓存占用的字节数。
    pub used_bytes: u64,
    /// 排队/下载中预留字节数 + 已暂停任务实际占用的局部字节数。
    pub reserved_bytes: u64,
    /// 配额上限（MiB；`0` 表示不限制）。
    pub quota_mb: u64,
    /// 已完成数量。
    pub completed_count: u64,
    /// 正在排队或下载中的任务数量。
    pub active_count: u64,
}

/// 持久化源文件版本身份与断点校验指纹（序列化为 JSON 存于 `offline_download.source_fingerprint`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct OfflineSourceIdentity {
    /// 选择下载的文件版本 ID（`media_file.id`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file_id: Option<i64>,
    /// HTTP `ETag` 或强校验标识。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub etag: Option<String>,
    /// HTTP `Last-Modified` 响应头。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_modified: Option<String>,
    /// 下载开始时观测到的源文件总长度（未知为 0）。
    #[serde(default)]
    pub size_bytes: u64,
    /// 源文件修改时间（Unix 毫秒，不可用为 0）。
    #[serde(default)]
    pub mtime_ms: i64,
    /// `.part` 头部校验采样长度。
    #[serde(default)]
    pub prefix_len: u64,
    /// `.part` 头部采样 SHA-256（十六进制）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub prefix_sha256: Option<String>,
    /// `.part` 断点边界结束偏移量。
    #[serde(default)]
    pub boundary_offset: u64,
    /// `.part` 断点边界采样长度。
    #[serde(default)]
    pub boundary_len: u64,
    /// `.part` 断点边界采样 SHA-256（十六进制）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub boundary_sha256: Option<String>,
}

impl OfflineSourceIdentity {
    fn from_json(raw: Option<&str>) -> Option<Self> {
        raw.and_then(|s| serde_json::from_str::<Self>(s).ok())
    }

    fn to_json(&self) -> Option<String> {
        serde_json::to_string(self).ok()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DownloadStopSignal {
    Running,
    Pause,
    PauseMetered,
    Cancel,
}

struct ActiveDownload {
    generation: u64,
    tx: watch::Sender<DownloadStopSignal>,
}

pub(crate) struct OfflineHub {
    next_generation: AtomicU64,
    signals: Mutex<HashMap<MediaItemId, ActiveDownload>>,
    download_sem: Arc<Semaphore>,
}

impl Default for OfflineHub {
    fn default() -> Self {
        Self {
            next_generation: AtomicU64::new(0),
            signals: Mutex::new(HashMap::new()),
            download_sem: Arc::new(Semaphore::new(MAX_CONCURRENT_OFFLINE_DOWNLOADS)),
        }
    }
}

impl OfflineHub {
    fn register(&self, id: MediaItemId) -> (u64, watch::Receiver<DownloadStopSignal>) {
        let generation = self.next_generation.fetch_add(1, Ordering::Relaxed) + 1;
        let (tx, rx) = watch::channel(DownloadStopSignal::Running);
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(prev) = guard.insert(id, ActiveDownload { generation, tx }) {
                let _ = prev.tx.send(DownloadStopSignal::Pause);
            }
        }
        (generation, rx)
    }

    fn is_active(&self, id: MediaItemId) -> bool {
        self.signals
            .lock()
            .map(|guard| guard.contains_key(&id))
            .unwrap_or(false)
    }

    fn pause(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(active) = guard.remove(&id) {
                let _ = active.tx.send(DownloadStopSignal::Pause);
            }
        }
    }

    fn pause_all_for_metered(&self) -> Vec<MediaItemId> {
        let mut paused = Vec::new();
        if let Ok(mut guard) = self.signals.lock() {
            for (id, active) in guard.drain() {
                let _ = active.tx.send(DownloadStopSignal::PauseMetered);
                paused.push(id);
            }
        }
        paused
    }

    fn cancel(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.signals.lock() {
            if let Some(active) = guard.remove(&id) {
                let _ = active.tx.send(DownloadStopSignal::Cancel);
            }
        }
    }

    /// 仅当当前活跃槽位仍属于 `generation` 时移除，防止已退出的旧下载任务误删新重启任务的停止通道。
    fn finish(&self, id: MediaItemId, generation: u64) {
        if let Ok(mut guard) = self.signals.lock() {
            if guard
                .get(&id)
                .is_some_and(|active| active.generation == generation)
            {
                guard.remove(&id);
            }
        }
    }
}

enum DownloadSource {
    Vfs { vfs: Arc<dyn Vfs>, path: VfsPath },
    Http { url: String },
    LocalPath { path: PathBuf },
}

#[derive(Debug, Deserialize)]
struct EnqueueForFileQuery {
    item_id: i64,
    #[serde(default)]
    file_id: Option<i64>,
}

#[derive(Debug, Deserialize)]
struct SetNetworkEnvironmentQuery {
    #[serde(default)]
    away: bool,
    #[serde(default)]
    metered: bool,
    #[serde(default)]
    low_battery: bool,
    #[serde(default)]
    current_ssid: Option<String>,
    #[serde(default)]
    connection_type: Option<String>,
}

#[derive(Debug, Serialize)]
struct OfflineDownloadJsonDto {
    item_id: i64,
    item_uid: String,
    title: String,
    subtitle: Option<String>,
    container: String,
    poster_path: Option<String>,
    local_path: String,
    status: String,
    bytes_done: u64,
    bytes_total: u64,
    reserved_bytes: u64,
    file_id: Option<i64>,
    error: Option<String>,
    updated_at: i64,
}

impl From<OfflineDownloadRecord> for OfflineDownloadJsonDto {
    fn from(r: OfflineDownloadRecord) -> Self {
        Self {
            item_id: r.item_id.0,
            item_uid: r.item_uid,
            title: r.title,
            subtitle: r.subtitle,
            container: r.container,
            poster_path: r.poster_path,
            local_path: r.local_path,
            status: r.status.as_str().to_string(),
            bytes_done: r.bytes_done,
            bytes_total: r.bytes_total,
            reserved_bytes: r.reserved_bytes,
            file_id: r.file_id,
            error: r.error,
            updated_at: r.updated_at,
        }
    }
}

impl FiraCore {
    /// 透明分发 `__fira_query__:offline:*` 与 `__fira_query__:network:*` 内部查询通道。
    pub(crate) async fn try_handle_offline_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(json_arg) = key.strip_prefix(QUERY_OFFLINE_ENQUEUE_FOR_FILE_PREFIX) {
            let req: EnqueueForFileQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid offline enqueue_for_file json: {e}"))
            })?;
            let rec = self
                .offline_enqueue_for_file(MediaItemId(req.item_id), req.file_id)
                .await?;
            let dto = OfflineDownloadJsonDto::from(rec);
            let json = serde_json::to_string(&dto)
                .map_err(|e| FiraError::internal(format!("encode offline download: {e}")))?;
            return Ok(Some(json));
        }

        if key == QUERY_OFFLINE_STORAGE {
            let summary = self.offline_storage().await?;
            let json = serde_json::to_string(&summary)
                .map_err(|e| FiraError::internal(format!("encode offline storage: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_NETWORK_SET_ENVIRONMENT_PREFIX) {
            let req: SetNetworkEnvironmentQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid network set_environment json: {e}"))
            })?;
            let conn_type = req
                .connection_type
                .as_deref()
                .map(NetworkConnectionType::parse)
                .unwrap_or_else(|| {
                    if req.away && req.metered {
                        NetworkConnectionType::Cellular
                    } else if req.current_ssid.is_some() {
                        NetworkConnectionType::Wifi
                    } else {
                        NetworkConnectionType::Unknown
                    }
                });
            let status = self
                .set_network_environment(NetworkEnvironment {
                    away: req.away,
                    metered: req.metered,
                    low_battery: req.low_battery,
                    current_ssid: req.current_ssid,
                    connection_type: conn_type,
                })
                .await?;
            let json = serde_json::json!({
                "is_away": status.is_away,
                "manual_away": status.manual_away,
                "current_ssid": status.current_ssid,
                "home_ssids": status.home_ssids,
            })
            .to_string();
            return Ok(Some(json));
        }

        Ok(None)
    }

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

    /// 列出对当前激活家庭档案可见的离线下载记录（儿童/分级受限档案自动隐藏受限或 NSFW 缓存）。
    pub async fn offline_list(&self) -> Result<Vec<OfflineDownloadRecord>> {
        let records = self.library.list_offline_downloads().await?;
        let active = match self.get_active_profile().await {
            Ok(p) => p,
            Err(_) => return Ok(records),
        };
        if !active.is_kids && active.max_rating.is_none() {
            return Ok(records);
        }
        let ids: Vec<i64> = records.iter().map(|r| r.item_id.0).collect();
        let allowed: HashSet<i64> = self
            .library
            .filter_allowed_item_ids_for_profile(ids, Some(active.id))
            .await?
            .into_iter()
            .collect();
        Ok(records
            .into_iter()
            .filter(|r| allowed.contains(&r.item_id.0))
            .collect())
    }

    /// 获取离线缓存空间与任务统计（同时暴露已完成 `used_bytes` 与排队/下载/暂停 `reserved_bytes`）。
    pub async fn offline_storage(&self) -> Result<OfflineStorageSummary> {
        let list = self.library.list_offline_downloads().await?;
        let quota_mb = self.offline_quota_mb().await;
        let mut used_bytes = 0u64;
        let mut reserved_bytes = 0u64;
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
                    let reserved = item.reserved_bytes.max(item.bytes_done);
                    reserved_bytes = reserved_bytes.saturating_add(reserved);
                }
                OfflineStatus::Paused => {
                    let partial = if item.local_path.is_empty() {
                        item.bytes_done
                    } else {
                        std::fs::metadata(part_path(Path::new(&item.local_path)))
                            .map(|m| m.len())
                            .unwrap_or(item.bytes_done)
                    };
                    reserved_bytes = reserved_bytes.saturating_add(partial);
                }
                OfflineStatus::Failed | OfflineStatus::Cancelled => {}
            }
        }
        Ok(OfflineStorageSummary {
            used_bytes,
            reserved_bytes,
            quota_mb,
            completed_count,
            active_count,
        })
    }

    /// 检查当前是否因开启「仅 Wi-Fi 离线下载」且处于蜂窝或计费网络而被拦截。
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
        let env_blocked = self
            .network_env
            .read()
            .map(|e| e.is_cellular_or_metered())
            .unwrap_or(false);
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
        env_blocked || setting_metered
    }

    /// 在网络环境或仅 Wi-Fi 开关变化时，实时重评估全部活跃/因计费暂停的离线任务：
    /// - 切入蜂窝/计费网络且开启仅 Wi-Fi：立即暂停全部进行中下载，保留 `.part` 进度并写入 `wifi_only_metered` 原因；
    /// - 切回非计费 Wi-Fi / 有线（或关闭仅 Wi-Fi）：自动恢复此前因 `wifi_only_metered` 自动暂停的任务（不干扰手动暂停任务）。
    pub(crate) async fn reconcile_offline_downloads_for_network(&self) {
        if self.is_offline_blocked_by_metered_network().await {
            let _ = self.offline.pause_all_for_metered();
            if let Ok(records) = self.library.list_offline_downloads().await {
                for rec in records {
                    if matches!(
                        rec.status,
                        OfflineStatus::Queued | OfflineStatus::Downloading
                    ) {
                        let preserved = if rec.local_path.is_empty() {
                            rec.bytes_done
                        } else {
                            std::fs::metadata(part_path(Path::new(&rec.local_path)))
                                .map(|m| m.len())
                                .unwrap_or(rec.bytes_done)
                        };
                        let _ = self
                            .library
                            .update_offline_progress(
                                rec.item_id,
                                OfflineStatus::Paused,
                                preserved,
                                rec.bytes_total.max(preserved),
                                Some(OFFLINE_WIFI_ONLY_BLOCKED_ERR.to_string()),
                            )
                            .await;
                    }
                }
            }
            return;
        }

        if let Ok(records) = self.library.list_offline_downloads().await {
            for rec in records {
                if rec.status == OfflineStatus::Paused
                    && rec
                        .error
                        .as_deref()
                        .is_some_and(|e| e.starts_with("wifi_only_metered"))
                {
                    let _ = self
                        .offline_enqueue_for_file(rec.item_id, rec.file_id)
                        .await;
                }
            }
        }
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
        self.offline_enqueue_for_file(item_id, None).await
    }

    /// 将指定影片加入离线下载队列，可选显式指定多版本 `file_id`；
    /// 未指定时按与播放一致的可用版本回退策略选路（而非盲选缺失的最高画质默认文件）。
    pub async fn offline_enqueue_for_file(
        &self,
        item_id: MediaItemId,
        file_id: Option<i64>,
    ) -> Result<OfflineDownloadRecord> {
        let existing_opt = self.library.get_offline_download(item_id).await?;
        if let Some(existing) = existing_opt.as_ref() {
            let same_file = file_id.is_none() || existing.file_id == file_id;
            if existing.status == OfflineStatus::Completed
                && same_file
                && Path::new(&existing.local_path).exists()
            {
                return Ok(existing.clone());
            }
        }

        if self.is_offline_blocked_by_metered_network().await {
            if let Some(existing) = existing_opt.as_ref() {
                let preserved = if existing.local_path.is_empty() {
                    existing.bytes_done
                } else {
                    std::fs::metadata(part_path(Path::new(&existing.local_path)))
                        .map(|m| m.len())
                        .unwrap_or(existing.bytes_done)
                };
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

        if let Some(existing) = existing_opt.as_ref() {
            let same_file = file_id.is_none() || existing.file_id == file_id;
            if same_file
                && matches!(
                    existing.status,
                    OfflineStatus::Queued | OfflineStatus::Downloading
                )
                && self.offline.is_active(item_id)
            {
                return Ok(existing.clone());
            }
        }

        let (detail, target, selected_file_id, selected_source_id, selected_rel_path) =
            self.resolve_offline_target(item_id, file_id).await?;

        let dir = self.offline_dir();
        std::fs::create_dir_all(&dir)?;
        let ext =
            crate::connect::stream::extension_from_uri_or_container(&target.container, &target.uri);
        let final_path = dir.join(format!("item_{}.{ext}", item_id.0));
        let local_path_str = final_path.to_string_lossy().to_string();

        // 若用户显式切换到另一文件版本，清理旧版本的 `.part` 与指纹，避免不同版本错拼
        let switched_version = existing_opt.as_ref().is_some_and(|prev| {
            prev.file_id.is_some() && selected_file_id.is_some() && prev.file_id != selected_file_id
        });
        if switched_version {
            self.offline.pause(item_id);
            if let Some(prev) = existing_opt.as_ref() {
                if !prev.local_path.is_empty() {
                    let _ = std::fs::remove_file(part_path(Path::new(&prev.local_path)));
                }
            }
            let _ = std::fs::remove_file(part_path(&final_path));
        }

        let prev_fingerprint = if switched_version {
            None
        } else {
            existing_opt
                .as_ref()
                .and_then(|prev| prev.source_fingerprint.clone())
        };

        let existing_part_bytes = std::fs::metadata(part_path(&final_path))
            .map(|m| m.len())
            .unwrap_or(0);

        let initial_reserved = target.size_bytes.max(existing_part_bytes);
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
            file_id: selected_file_id,
            source_fingerprint: prev_fingerprint.clone(),
            reserved_bytes: initial_reserved,
        };

        let quota_bytes = self.offline_quota_mb().await.saturating_mul(1024 * 1024);
        let rec = self
            .library
            .reserve_and_upsert_offline_download(rec, quota_bytes)
            .await?;

        let source = self
            .resolve_download_source(
                selected_source_id,
                selected_rel_path.as_deref(),
                &target.uri,
            )
            .await;
        let bundled_subs = target.external_subtitles.clone();
        let (generation, cancel_rx) = self.offline.register(item_id);
        let core = self.clone();
        let expected_size = target.size_bytes;
        let prev_identity = OfflineSourceIdentity::from_json(prev_fingerprint.as_deref());
        tokio::spawn(async move {
            run_download_task(
                core,
                item_id,
                source,
                selected_file_id,
                selected_source_id,
                selected_rel_path,
                bundled_subs,
                final_path,
                expected_size,
                prev_identity,
                quota_bytes,
                generation,
                cancel_rx,
            )
            .await;
        });
        Ok(rec)
    }

    /// 启动自愈：把上次应用崩溃或强退遗留的 `Downloading` / `Queued` 离线任务状态收口为 `Paused`，
    /// 按磁盘实际 `.part` 大小回收虚占的 `reserved_bytes` 配额，避免残留孤儿状态卡死队列。
    pub async fn reconcile_interrupted_downloads(&self) -> Result<usize> {
        let records = self.offline_list().await?;
        let mut reconciled = 0usize;
        for rec in records {
            if !matches!(
                rec.status,
                OfflineStatus::Downloading | OfflineStatus::Queued
            ) {
                continue;
            }
            if self.offline.is_active(rec.item_id) {
                continue;
            }
            let preserved = if rec.local_path.is_empty() {
                0
            } else {
                std::fs::metadata(part_path(Path::new(&rec.local_path)))
                    .map(|m| m.len())
                    .unwrap_or(0)
            };
            let total = rec.bytes_total.max(preserved);
            self.library
                .update_offline_progress(rec.item_id, OfflineStatus::Paused, preserved, total, None)
                .await?;
            reconciled += 1;
        }
        Ok(reconciled)
    }

    /// 当用户开启 `offline.auto_clean_watched` 时，在观影完成保存后自动清理已看离线缓存。
    pub(crate) async fn maybe_auto_clean_watched_downloads(&self) {
        let enabled = self
            .library
            .get_setting(SETTING_OFFLINE_AUTO_CLEAN_WATCHED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("true"));
        if !enabled {
            return;
        }
        if let Err(err) = self.auto_clean_watched_downloads().await {
            tracing::debug!(
                target: "fira_core::offline",
                error = %err,
                "auto_clean_watched_downloads after watch completion failed"
            );
        }
    }

    async fn resolve_offline_target(
        &self,
        item_id: MediaItemId,
        explicit_file_id: Option<i64>,
    ) -> Result<(
        MediaItemDetail,
        fira_types::PlaybackTarget,
        Option<i64>,
        Option<SourceId>,
        Option<String>,
    )> {
        let detail = self.library.get_media_detail(item_id).await?;
        let versions = self
            .library
            .list_item_versions(detail.summary.id)
            .await
            .unwrap_or_default();

        let (mut target, selected_file_id, selected_source_id, selected_rel_path) =
            if let Some(fid) = explicit_file_id {
                let chosen = versions
                    .iter()
                    .find(|v| v.file_id == fid)
                    .cloned()
                    .ok_or_else(|| {
                        FiraError::not_found(format!(
                            "version file {fid} not found for media item {}",
                            item_id.0
                        ))
                    })?;
                let target = self
                    .resolve_playback_for_file(detail.summary.id, chosen.file_id)
                    .await?;
                (
                    target,
                    Some(chosen.file_id),
                    Some(chosen.source_id),
                    Some(chosen.path),
                )
            } else if !versions.is_empty() {
                let mut source_map: HashMap<SourceId, SourceConfig> = HashMap::new();
                for v in &versions {
                    if let std::collections::hash_map::Entry::Vacant(slot) =
                        source_map.entry(v.source_id)
                    {
                        if let Ok(rec) = self.library.get_source(v.source_id).await {
                            slot.insert(rec.config);
                        }
                    }
                }
                let is_away = self.is_network_away();
                if let Some(chosen) = pick_best_version_for_network(
                    &versions,
                    is_away,
                    |sid| {
                        source_map
                            .get(&sid)
                            .is_some_and(|cfg| has_remote_address(&cfg.addresses))
                    },
                    |entry| {
                        source_map
                            .get(&entry.source_id)
                            .and_then(|cfg| cfg.addresses.first())
                            .is_some_and(|base| {
                                Path::new(&join_local_path(base, &entry.path)).exists()
                            })
                    },
                )
                .cloned()
                {
                    let target = self
                        .resolve_playback_for_file(detail.summary.id, chosen.file_id)
                        .await?;
                    (
                        target,
                        Some(chosen.file_id),
                        Some(chosen.source_id),
                        Some(chosen.path),
                    )
                } else {
                    let target = self.resolve_playback_uncached(item_id).await?;
                    (target, None, detail.source_id, detail.file_path.clone())
                }
            } else {
                let target = self.resolve_playback_uncached(item_id).await?;
                (target, None, detail.source_id, detail.file_path.clone())
            };

        // 若目标为 `.strm` 快捷方式文件，先检验其实际指向地址是否为 HLS `.m3u8`，
        // 避免回环代理重命名为 `.mkv` 后把播放列表文本当作视频下载落盘。
        if let (Some(sid), Some(rel_path)) = (selected_source_id, selected_rel_path.as_ref()) {
            if crate::is_strm_path(rel_path) {
                if let Ok(source) = self.library.get_source(sid).await {
                    let strm_text = if source.config.kind == fira_types::SourceKind::Local {
                        source.config.addresses.first().and_then(|base| {
                            std::fs::read_to_string(crate::join_local_path(base, rel_path)).ok()
                        })
                    } else if source.config.kind.is_filesystem() {
                        if let (Ok(vfs), Some(vpath)) = (
                            self.vfs_for_source(&source.config),
                            VfsPath::parse(rel_path),
                        ) {
                            vfs.read_range(&vpath, 0..4096)
                                .await
                                .ok()
                                .map(|b| String::from_utf8_lossy(&b).to_string())
                        } else {
                            None
                        }
                    } else {
                        None
                    };
                    if let Some(raw) = strm_text {
                        if let Some(strm_target) = crate::parse_strm_target(&raw) {
                            let target_no_q = strm_target
                                .split('?')
                                .next()
                                .unwrap_or(&strm_target)
                                .to_ascii_lowercase();
                            if target_no_q.ends_with(".m3u8") {
                                let _ = self.release_proxy_stream_url(&target.uri);
                                return Err(FiraError::unsupported(
                                    "offline download does not support HLS (.m3u8) streams",
                                ));
                            }
                        }
                    }
                }
            }
        }

        // 离线下载必须使用原始文件直连流（DirectPlay），绝不能把 HLS `.m3u8` 文本清单当成视频文件下载。
        let looks_hls = target.container.eq_ignore_ascii_case("m3u8")
            || target
                .uri
                .split('?')
                .next()
                .unwrap_or(&target.uri)
                .to_ascii_lowercase()
                .ends_with(".m3u8");
        if looks_hls {
            if let (Some(sid), Some(rel_path)) = (selected_source_id, selected_rel_path.as_ref()) {
                if let Ok(source) = self.library.get_source(sid).await {
                    if matches!(
                        source.config.kind,
                        fira_types::SourceKind::Jellyfin | fira_types::SourceKind::Emby
                    ) {
                        if let (Ok(base_url), Some(token)) = (
                            crate::media_server::server_base_url_for_network(
                                &source.config,
                                self.is_network_away(),
                            ),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            let (direct_url, direct_headers) =
                                crate::media_server::jellyfin_stream_source(
                                    source.config.kind,
                                    &base_url,
                                    &token,
                                    rel_path,
                                )?;
                            let direct_container = versions
                                .iter()
                                .find(|v| Some(v.file_id) == selected_file_id)
                                .map(|v| v.container.clone())
                                .filter(|c| !c.trim().is_empty() && !c.eq_ignore_ascii_case("m3u8"))
                                .unwrap_or_else(|| "mkv".to_string());
                            let direct_size = versions
                                .iter()
                                .find(|v| Some(v.file_id) == selected_file_id)
                                .map(|v| v.size_bytes)
                                .unwrap_or(target.size_bytes);
                            let proxied = self
                                .proxy
                                .register_upstream_video_with_tls(
                                    direct_url,
                                    direct_headers,
                                    (direct_size > 0).then_some(direct_size),
                                    Some(format!("video.{direct_container}")),
                                    source.config.allow_insecure_tls(),
                                )
                                .await?;
                            // 释放刚才误协商出的 HLS 代理令牌与服务端转码会话。
                            let _ = self.release_proxy_stream_url(&target.uri);
                            target.uri = proxied;
                            target.container = direct_container;
                            target.size_bytes = direct_size;
                        }
                    }
                }
            }
        }

        let still_hls = target.container.eq_ignore_ascii_case("m3u8")
            || target
                .uri
                .split('?')
                .next()
                .unwrap_or(&target.uri)
                .to_ascii_lowercase()
                .ends_with(".m3u8");
        if still_hls {
            return Err(FiraError::unsupported(
                "offline download does not support HLS (.m3u8) playlist streams; DirectPlay source file is required",
            ));
        }

        Ok((
            detail,
            target,
            selected_file_id,
            selected_source_id,
            selected_rel_path,
        ))
    }

    async fn resolve_download_source(
        &self,
        source_id: Option<SourceId>,
        rel_path: Option<&str>,
        resolved_uri: &str,
    ) -> DownloadSource {
        if let (Some(source_id), Some(rel_path)) = (source_id, rel_path) {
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
        let p_path = part_path(Path::new(&existing.local_path));
        let preserved = std::fs::metadata(&p_path)
            .map(|m| m.len())
            .unwrap_or(existing.bytes_done);
        let total = existing.bytes_total.max(preserved);
        if preserved > 0 && p_path.exists() {
            let base = OfflineSourceIdentity::from_json(existing.source_fingerprint.as_deref())
                .unwrap_or(OfflineSourceIdentity {
                    file_id: existing.file_id,
                    size_bytes: total,
                    ..Default::default()
                });
            if let Ok(updated_id) = compute_part_identity(&p_path, &base) {
                let _ = self
                    .library
                    .update_offline_source_fingerprint(item_id, updated_id.to_json())
                    .await;
            }
        }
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
                    reserved_bytes: preserved,
                    error: None,
                    updated_at: now_ms(),
                    ..existing
                });
        Ok(updated)
    }

    /// 恢复已暂停/失败的离线下载任务（先校验仅 Wi-Fi 计费网络限制与配额，再从既有 `.part` 断点续传）。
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
        self.offline_enqueue_for_file(item_id, existing.file_id)
            .await
    }

    /// 取消正在进行或已暂停的离线下载任务并清理 `.part` 临时文件与配额预留。
    pub async fn offline_cancel(&self, item_id: MediaItemId) -> Result<()> {
        self.offline.cancel(item_id);
        if let Ok(Some(existing)) = self.library.get_offline_download(item_id).await {
            if !existing.local_path.is_empty() {
                let _ = std::fs::remove_file(part_path(Path::new(&existing.local_path)));
            }
        }
        let _ = self
            .library
            .update_offline_source_fingerprint(item_id, None)
            .await;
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

    /// 自动清理当前激活家庭档案已看完影片的离线缓存，释放存储空间并返回被清理的条目 ID 列表（`OFF-02`）。
    pub async fn auto_clean_watched_downloads(&self) -> Result<Vec<MediaItemId>> {
        let records = self.offline_list().await?;
        let mut removed = Vec::new();
        for rec in records {
            if rec.status != OfflineStatus::Completed {
                continue;
            }
            let is_watched = self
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

    /// 规划某部剧集在当前激活家庭档案下接下来待缓存的最多 `count` 集未看单集（自动跳过已看完或已入队/已缓存的单集，`OFF-02`）。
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
        let mut detail = self.get_media_detail(series_or_episode_id).await?;
        if detail.summary.kind == MediaKind::Episode {
            if let Some(parent_id) = detail.summary.parent_id {
                detail = self.get_media_detail(parent_id).await?;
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

fn sha256_hex(bytes: &[u8]) -> String {
    let sum = digest::digest(&digest::SHA256, bytes);
    hex::encode(sum.as_ref())
}

fn source_changed_error(reason: impl std::fmt::Display) -> FiraError {
    FiraError::invalid(format!("{OFFLINE_SOURCE_CHANGED_ERR} ({reason})"))
}

fn is_source_changed_error(err: &FiraError) -> bool {
    err.message.starts_with("source_changed:")
}

fn is_quota_exceeded_error(err: &FiraError) -> bool {
    err.message.starts_with("offline_quota_exceeded:")
}

fn file_mtime_ms(meta: &std::fs::Metadata) -> i64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn read_local_range(path: &Path, start: u64, len: u64) -> Result<Vec<u8>> {
    use std::io::{Read, Seek, SeekFrom};
    let mut f = std::fs::File::open(path)?;
    f.seek(SeekFrom::Start(start))?;
    let mut buf = vec![0u8; len as usize];
    f.read_exact(&mut buf)?;
    Ok(buf)
}

fn compute_part_identity(
    part: &Path,
    base: &OfflineSourceIdentity,
) -> Result<OfflineSourceIdentity> {
    let mut base = base.clone();
    let len = std::fs::metadata(part)?.len();
    if len == 0 {
        base.prefix_len = 0;
        base.prefix_sha256 = None;
        base.boundary_offset = 0;
        base.boundary_len = 0;
        base.boundary_sha256 = None;
        return Ok(base);
    }
    let prefix_len = len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
    let prefix_bytes = read_local_range(part, 0, prefix_len)?;
    base.prefix_len = prefix_len;
    base.prefix_sha256 = Some(sha256_hex(&prefix_bytes));

    let boundary_len = len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
    let boundary_start = len.saturating_sub(boundary_len);
    let boundary_bytes = if boundary_start == 0 && boundary_len == prefix_len {
        prefix_bytes
    } else {
        read_local_range(part, boundary_start, boundary_len)?
    };
    base.boundary_offset = len;
    base.boundary_len = boundary_len;
    base.boundary_sha256 = Some(sha256_hex(&boundary_bytes));
    Ok(base)
}

/// 从 VFS 严格读取 `[start, end)` 全量字节（自动循环续读 short read）。
async fn vfs_read_exact_range(
    vfs: &dyn Vfs,
    vpath: &VfsPath,
    start: u64,
    end: u64,
) -> Result<Vec<u8>> {
    let expected = end.saturating_sub(start) as usize;
    let mut out = Vec::with_capacity(expected);
    let mut cursor = start;
    let mut empty_retries = 0usize;
    while cursor < end {
        let chunk = vfs.read_range(vpath, cursor..end).await?;
        if chunk.is_empty() {
            empty_retries += 1;
            if empty_retries > OFFLINE_SHORT_READ_MAX_EMPTY_RETRIES {
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "offline_truncated: unexpected EOF reading verification range {cursor}..{end}"
                    ),
                ));
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
            continue;
        }
        empty_retries = 0;
        let remain = (end - cursor) as usize;
        let take = chunk.len().min(remain);
        out.extend_from_slice(&chunk[..take]);
        cursor = cursor.saturating_add(take as u64);
    }
    Ok(out)
}

async fn persist_part_checkpoint(
    core: &FiraCore,
    item_id: MediaItemId,
    part: &Path,
    identity: &OfflineSourceIdentity,
) {
    if let Ok(updated) = compute_part_identity(part, identity) {
        let _ = core
            .library
            .update_offline_source_fingerprint(item_id, updated.to_json())
            .await;
    }
}

#[allow(clippy::too_many_arguments)]
async fn run_download_task(
    core: FiraCore,
    item_id: MediaItemId,
    source: DownloadSource,
    selected_file_id: Option<i64>,
    selected_source_id: Option<SourceId>,
    selected_rel_path: Option<String>,
    external_subs: Vec<ExternalSubtitleTarget>,
    final_path: PathBuf,
    expected_size: u64,
    prev_identity: Option<OfflineSourceIdentity>,
    quota_bytes: u64,
    generation: u64,
    signal_rx: watch::Receiver<DownloadStopSignal>,
) {
    let part = part_path(&final_path);
    let mut wait_rx = signal_rx.clone();
    // 使用有界信号量（Semaphore(2)）限制并发离线下载数，排队期间仍响应暂停/取消信号。
    let _permit = tokio::select! {
        biased;
        _ = wait_rx.changed() => {
            if *wait_rx.borrow() != DownloadStopSignal::Running {
                let preserved = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
                if *wait_rx.borrow() != DownloadStopSignal::Cancel {
                    let err_msg = (*wait_rx.borrow() == DownloadStopSignal::PauseMetered)
                        .then(|| OFFLINE_WIFI_ONLY_BLOCKED_ERR.to_string());
                    let _ = core
                        .library
                        .update_offline_progress(
                            item_id,
                            OfflineStatus::Paused,
                            preserved,
                            expected_size.max(preserved),
                            err_msg,
                        )
                        .await;
                }
                core.offline.finish(item_id, generation);
                return;
            }
            match Arc::clone(&core.offline.download_sem).acquire_owned().await {
                Ok(p) => p,
                Err(_) => {
                    core.offline.finish(item_id, generation);
                    return;
                }
            }
        }
        permit = Arc::clone(&core.offline.download_sem).acquire_owned() => {
            match permit {
                Ok(p) => p,
                Err(_) => {
                    core.offline.finish(item_id, generation);
                    return;
                }
            }
        }
    };
    if *signal_rx.borrow() != DownloadStopSignal::Running {
        core.offline.finish(item_id, generation);
        return;
    }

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
                selected_file_id,
                prev_identity.as_ref(),
                quota_bytes,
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
                selected_file_id,
                prev_identity.as_ref(),
                quota_bytes,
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
                selected_file_id,
                prev_identity.as_ref(),
                quota_bytes,
                signal_rx.clone(),
            )
            .await
        }
    };

    let final_signal = *signal_rx.borrow();
    core.offline.finish(item_id, generation);
    match res {
        Ok((done, total, identity)) => {
            let on_disk = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            if on_disk != done || (total > 0 && on_disk != total) {
                let _ = core
                    .library
                    .update_offline_progress(
                        item_id,
                        OfflineStatus::Failed,
                        on_disk,
                        total.max(expected_size),
                        Some(format!(
                            "offline_truncated: final file size mismatch ({on_disk}/{total} bytes)"
                        )),
                    )
                    .await;
                return;
            }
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
            let _ = core
                .library
                .update_offline_source_fingerprint(item_id, identity.to_json())
                .await;
            // 同步打包外挂侧车字幕（失败不阻塞视频离线完成）
            let _ = bundle_sidecar_subtitles(
                &core,
                item_id,
                selected_source_id,
                selected_rel_path.as_deref(),
                &external_subs,
            )
            .await;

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
            if err.code == ErrorCode::Cancelled
                && matches!(
                    final_signal,
                    DownloadStopSignal::Pause | DownloadStopSignal::PauseMetered
                ) =>
        {
            // 暂停：保留 `.part` 文件与校验指纹以便下次安全恢复
            let preserved_bytes = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            if preserved_bytes > 0 && part.exists() {
                let existing_fp = core
                    .library
                    .get_offline_download(item_id)
                    .await
                    .ok()
                    .flatten()
                    .and_then(|r| OfflineSourceIdentity::from_json(r.source_fingerprint.as_deref()))
                    .or(prev_identity)
                    .unwrap_or(OfflineSourceIdentity {
                        file_id: selected_file_id,
                        size_bytes: expected_size,
                        ..Default::default()
                    });
                persist_part_checkpoint(&core, item_id, &part, &existing_fp).await;
            }
            let pause_err = if final_signal == DownloadStopSignal::PauseMetered {
                Some(OFFLINE_WIFI_ONLY_BLOCKED_ERR.to_string())
            } else {
                None
            };
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Paused,
                    preserved_bytes,
                    expected_size.max(preserved_bytes),
                    pause_err,
                )
                .await;
        }
        Err(err) if err.code == ErrorCode::Cancelled => {
            let _ = std::fs::remove_file(&part);
            let _ = core
                .library
                .update_offline_source_fingerprint(item_id, None)
                .await;
            let _ = core
                .library
                .update_offline_progress(item_id, OfflineStatus::Cancelled, 0, expected_size, None)
                .await;
        }
        Err(err) if is_source_changed_error(&err) || is_quota_exceeded_error(&err) => {
            // 源文件已变更或超配额：清理失效 `.part`、清除指纹并释放预留，明确标记 Failed 提示用户重下
            let _ = std::fs::remove_file(&part);
            let _ = core
                .library
                .update_offline_source_fingerprint(item_id, None)
                .await;
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Failed,
                    0,
                    expected_size,
                    Some(err.message),
                )
                .await;
        }
        Err(err) => {
            // 非取消导致的网络/IO 中断保留 `.part` 文件与断点指纹，同时释放配额预留，便于下次安全续传
            let preserved_bytes = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            if preserved_bytes > 0 && part.exists() {
                let existing_fp = core
                    .library
                    .get_offline_download(item_id)
                    .await
                    .ok()
                    .flatten()
                    .and_then(|r| OfflineSourceIdentity::from_json(r.source_fingerprint.as_deref()))
                    .or(prev_identity)
                    .unwrap_or(OfflineSourceIdentity {
                        file_id: selected_file_id,
                        size_bytes: expected_size,
                        ..Default::default()
                    });
                persist_part_checkpoint(&core, item_id, &part, &existing_fp).await;
            }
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

/// 基于 `Vfs::read_range` 的真实 `.part` 断点续传下载器（带版本身份校验、边界字节校验、short-read 续读与严格总长度校验）。
#[allow(clippy::too_many_arguments)]
async fn download_vfs_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    vfs: &dyn Vfs,
    vpath: &VfsPath,
    dest: &Path,
    expected_size: u64,
    selected_file_id: Option<i64>,
    prev_identity: Option<&OfflineSourceIdentity>,
    quota_bytes: u64,
    mut signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64, OfflineSourceIdentity)> {
    let live_meta = vfs.stat(vpath).await.ok();
    let live_size = live_meta.as_ref().map(|m| m.size).unwrap_or(0);
    let live_mtime_ms = live_meta.as_ref().map(|m| m.mtime_ms).unwrap_or(0);

    // 校验远端文件大小是否与扫描值或历史下载身份冲突（防止 16 KiB 缩水为 8 KiB 被误标 Completed）
    if expected_size > 0 && live_size > 0 && live_size != expected_size {
        return Err(source_changed_error(format!(
            "size mismatch: scanned {expected_size}, remote {live_size}"
        )));
    }
    if let Some(prev) = prev_identity {
        if prev.file_id.is_some() && selected_file_id.is_some() && prev.file_id != selected_file_id
        {
            return Err(source_changed_error("selected file_id changed"));
        }
        if prev.size_bytes > 0 && live_size > 0 && prev.size_bytes != live_size {
            return Err(source_changed_error(format!(
                "size changed from {} to {}",
                prev.size_bytes, live_size
            )));
        }
        if prev.mtime_ms > 0 && live_mtime_ms > 0 && prev.mtime_ms != live_mtime_ms {
            return Err(source_changed_error(format!(
                "mtime changed from {} to {}",
                prev.mtime_ms, live_mtime_ms
            )));
        }
    }

    let total = if live_size > 0 {
        live_size
    } else {
        expected_size
    };

    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
    if existing_len > 0 {
        if total > 0 && existing_len > total {
            return Err(source_changed_error(format!(
                "partial size {existing_len} exceeds source size {total}"
            )));
        }
        // 在追加续传前，严格比对头部与断点边界字节（即便同大小、同 mtime 或无历史指纹也能捕获源文件替换）
        let prefix_len = existing_len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
        let local_prefix = read_local_range(dest, 0, prefix_len)?;
        let remote_prefix = vfs_read_exact_range(vfs, vpath, 0, prefix_len).await?;
        if local_prefix != remote_prefix {
            return Err(source_changed_error("prefix bytes mismatch before resume"));
        }
        if let Some(prev) = prev_identity {
            if let Some(ref saved_hash) = prev.prefix_sha256 {
                if prev.prefix_len == prefix_len && sha256_hex(&remote_prefix) != *saved_hash {
                    return Err(source_changed_error("persisted prefix digest mismatch"));
                }
            }
        }
        if existing_len > prefix_len {
            let boundary_len = existing_len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
            let b_start = existing_len.saturating_sub(boundary_len);
            let local_boundary = read_local_range(dest, b_start, boundary_len)?;
            let remote_boundary = vfs_read_exact_range(vfs, vpath, b_start, existing_len).await?;
            if local_boundary != remote_boundary {
                return Err(source_changed_error(
                    "resume boundary bytes mismatch before append",
                ));
            }
            if let Some(prev) = prev_identity {
                if prev.boundary_offset == existing_len && prev.boundary_len == boundary_len {
                    if let Some(ref saved_hash) = prev.boundary_sha256 {
                        if sha256_hex(&remote_boundary) != *saved_hash {
                            return Err(source_changed_error("persisted boundary digest mismatch"));
                        }
                    }
                }
            }
        }
    }

    let mut identity = OfflineSourceIdentity {
        file_id: selected_file_id,
        etag: None,
        last_modified: None,
        size_bytes: total,
        mtime_ms: live_mtime_ms,
        ..Default::default()
    };
    let _ = core
        .library
        .update_offline_source_fingerprint(item_id, identity.to_json())
        .await;

    let (mut writer, mut offset) = if existing_len > 0 {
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
        identity = compute_part_identity(dest, &identity).unwrap_or(identity);
        return Ok((offset, total, identity));
    }

    let mut last_report = offset;
    let mut reserved_cap = expected_size.max(existing_len);
    let mut empty_retries = 0usize;

    loop {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = writer.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        if total > 0 && offset >= total {
            break;
        }
        let end = if total > 0 {
            offset.saturating_add(OFFLINE_VFS_CHUNK_BYTES).min(total)
        } else {
            offset.saturating_add(OFFLINE_VFS_CHUNK_BYTES)
        };

        let chunk = tokio::select! {
            res = vfs.read_range(vpath, offset..end) => res?,
            changed = signal_rx.changed() => {
                if changed.is_ok() && *signal_rx.borrow() != DownloadStopSignal::Running {
                    let _ = writer.flush().await;
                    return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
                }
                continue;
            }
        };

        if chunk.is_empty() {
            if total > 0 {
                empty_retries += 1;
                if empty_retries <= OFFLINE_SHORT_READ_MAX_EMPTY_RETRIES {
                    tokio::time::sleep(Duration::from_millis(20)).await;
                    continue;
                }
                let _ = writer.flush().await;
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!("offline_truncated: unexpected EOF at {offset}/{total} bytes"),
                ));
            }
            break;
        }
        empty_retries = 0;

        if total > 0 && (chunk.len() as u64) > (total - offset) {
            let _ = writer.flush().await;
            return Err(source_changed_error(format!(
                "remote returned more bytes than expected total {total}"
            )));
        }

        let next_offset = offset.saturating_add(chunk.len() as u64);
        if quota_bytes > 0 && (total == 0 || next_offset > reserved_cap) {
            core.library
                .check_and_reserve_offline_bytes(item_id, next_offset, total, quota_bytes)
                .await?;
            reserved_cap = reserved_cap.max(next_offset);
        }

        writer.write_all(&chunk).await?;
        offset = next_offset;
        if offset.saturating_sub(last_report) >= 512 * 1024 {
            last_report = offset;
            let _ = writer.flush().await;
            persist_part_checkpoint(core, item_id, dest, &identity).await;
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
        // 注意：绝不因单次 short read (`chunk.len() < requested`) 提前退出循环；
        // 只要 `total == 0` 或 `offset < total`，必须继续读取直至完整到达 `total` 或真正 EOF。
    }

    writer.flush().await?;
    let on_disk_len = std::fs::metadata(dest)?.len();
    if total > 0 && (offset != total || on_disk_len != total) {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline_truncated: incomplete transfer {on_disk_len}/{total} bytes"),
        ));
    }
    if offset != on_disk_len {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline_truncated: disk size {on_disk_len} != written {offset}"),
        ));
    }
    identity.size_bytes = if total > 0 { total } else { on_disk_len };
    identity = compute_part_identity(dest, &identity).unwrap_or(identity);
    Ok((on_disk_len, identity.size_bytes, identity))
}

#[allow(clippy::too_many_arguments)]
async fn download_http_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    url: &str,
    dest: &Path,
    expected_size: u64,
    selected_file_id: Option<i64>,
    prev_identity: Option<&OfflineSourceIdentity>,
    quota_bytes: u64,
    mut signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64, OfflineSourceIdentity)> {
    let client = reqwest::Client::new();
    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
    let overlap_len = if existing_len > 0 {
        existing_len.min(OFFLINE_BOUNDARY_CHECK_BYTES)
    } else {
        0
    };
    let overlap_start = existing_len.saturating_sub(overlap_len);
    let expected_overlap = if overlap_len > 0 {
        Some(read_local_range(dest, overlap_start, overlap_len)?)
    } else {
        None
    };

    let resp = if existing_len > 0 {
        let r = client
            .get(url)
            .header(reqwest::header::RANGE, format!("bytes={overlap_start}-"))
            .send()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("offline http: {e}")))?;
        if r.status() == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
            return Err(source_changed_error(
                "http 416 range not satisfiable for existing partial",
            ));
        }
        r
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

    let live_etag = resp
        .headers()
        .get(reqwest::header::ETAG)
        .and_then(|v| v.to_str().ok())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    let live_last_modified = resp
        .headers()
        .get(reqwest::header::LAST_MODIFIED)
        .and_then(|v| v.to_str().ok())
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    if let Some(prev) = prev_identity {
        if let (Some(old_etag), Some(new_etag)) = (prev.etag.as_deref(), live_etag.as_deref()) {
            if old_etag != new_etag {
                return Err(source_changed_error(format!(
                    "http ETag changed from {old_etag} to {new_etag}"
                )));
            }
        }
        if let (Some(old_lm), Some(new_lm)) =
            (prev.last_modified.as_deref(), live_last_modified.as_deref())
        {
            if old_lm != new_lm {
                return Err(source_changed_error(format!(
                    "http Last-Modified changed from {old_lm} to {new_lm}"
                )));
            }
        }
    }

    let resumed = existing_len > 0 && resp.status() == reqwest::StatusCode::PARTIAL_CONTENT;
    let total = if resumed {
        let range_total = parse_content_range_total(resp.headers());
        let range_start = parse_content_range_start(resp.headers());
        if let Some(rs) = range_start {
            if rs != overlap_start {
                return Err(source_changed_error(format!(
                    "unexpected Content-Range start {rs}, expected {overlap_start}"
                )));
            }
        }
        range_total
            .or_else(|| {
                resp.content_length()
                    .map(|rem| overlap_start.saturating_add(rem))
            })
            .unwrap_or(expected_size)
    } else {
        resp.content_length().unwrap_or(expected_size)
    };

    if expected_size > 0 && total > 0 && total != expected_size {
        return Err(source_changed_error(format!(
            "http size mismatch: expected {expected_size}, remote {total}"
        )));
    }
    if let Some(prev) = prev_identity {
        if prev.size_bytes > 0 && total > 0 && prev.size_bytes != total {
            return Err(source_changed_error(format!(
                "http size changed from {} to {}",
                prev.size_bytes, total
            )));
        }
    }

    let mut identity = OfflineSourceIdentity {
        file_id: selected_file_id,
        etag: live_etag,
        last_modified: live_last_modified,
        size_bytes: total,
        mtime_ms: 0,
        ..Default::default()
    };
    let _ = core
        .library
        .update_offline_source_fingerprint(item_id, identity.to_json())
        .await;

    let (mut file, mut done, mut overlap_buf) = if resumed {
        let f = tokio::fs::OpenOptions::new()
            .write(true)
            .append(true)
            .open(dest)
            .await?;
        (f, existing_len, Vec::with_capacity(overlap_len as usize))
    } else {
        let f = tokio::fs::File::create(dest).await?;
        (f, 0u64, Vec::new())
    };
    let mut overlap_verified = !resumed || overlap_len == 0;

    let mut stream = resp.bytes_stream();
    let mut last_report = done;
    let mut reserved_cap = expected_size.max(existing_len);

    loop {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = file.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let next = tokio::select! {
            item = stream.next() => item,
            changed = signal_rx.changed() => {
                if changed.is_ok() && *signal_rx.borrow() != DownloadStopSignal::Running {
                    let _ = file.flush().await;
                    return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
                }
                continue;
            }
        };
        let Some(chunk) = next else {
            break;
        };
        let bytes =
            chunk.map_err(|e| FiraError::new(ErrorCode::Network, format!("offline chunk: {e}")))?;

        let slice_to_write: &[u8] = if !overlap_verified {
            let need = (overlap_len as usize).saturating_sub(overlap_buf.len());
            let take = bytes.len().min(need);
            overlap_buf.extend_from_slice(&bytes[..take]);
            if overlap_buf.len() == overlap_len as usize {
                if let Some(ref expected) = expected_overlap {
                    if overlap_buf != *expected {
                        return Err(source_changed_error(
                            "http resume boundary bytes mismatch before append",
                        ));
                    }
                }
                overlap_verified = true;
            }
            &bytes[take..]
        } else {
            &bytes[..]
        };

        if slice_to_write.is_empty() {
            continue;
        }

        let next_done = done.saturating_add(slice_to_write.len() as u64);
        if total > 0 && next_done > total {
            let _ = file.flush().await;
            return Err(source_changed_error(format!(
                "http stream exceeded expected length {total}"
            )));
        }
        if quota_bytes > 0 && (total == 0 || next_done > reserved_cap) {
            core.library
                .check_and_reserve_offline_bytes(item_id, next_done, total, quota_bytes)
                .await?;
            reserved_cap = reserved_cap.max(next_done);
        }

        file.write_all(slice_to_write).await?;
        done = next_done;
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = file.flush().await;
            persist_part_checkpoint(core, item_id, dest, &identity).await;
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

    if !overlap_verified {
        return Err(source_changed_error(
            "http resume ended before completing overlap boundary check",
        ));
    }

    file.flush().await?;
    let on_disk_len = std::fs::metadata(dest)?.len();
    if total > 0 && (done != total || on_disk_len != total) {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline_truncated: http transfer incomplete {on_disk_len}/{total} bytes"),
        ));
    }
    if done != on_disk_len {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline_truncated: disk size {on_disk_len} != written {done}"),
        ));
    }
    identity.size_bytes = if total > 0 { total } else { on_disk_len };
    identity = compute_part_identity(dest, &identity).unwrap_or(identity);
    Ok((on_disk_len, identity.size_bytes, identity))
}

#[allow(clippy::too_many_arguments)]
async fn copy_local_resumable(
    core: &FiraCore,
    item_id: MediaItemId,
    src: &Path,
    dest: &Path,
    expected_size: u64,
    selected_file_id: Option<i64>,
    prev_identity: Option<&OfflineSourceIdentity>,
    quota_bytes: u64,
    mut signal_rx: watch::Receiver<DownloadStopSignal>,
) -> Result<(u64, u64, OfflineSourceIdentity)> {
    let src_meta = std::fs::metadata(src)?;
    let live_size = src_meta.len();
    let live_mtime_ms = file_mtime_ms(&src_meta);

    if expected_size > 0 && live_size != expected_size {
        return Err(source_changed_error(format!(
            "local size mismatch: scanned {expected_size}, live {live_size}"
        )));
    }
    if let Some(prev) = prev_identity {
        if prev.file_id.is_some() && selected_file_id.is_some() && prev.file_id != selected_file_id
        {
            return Err(source_changed_error("selected file_id changed"));
        }
        if prev.size_bytes > 0 && prev.size_bytes != live_size {
            return Err(source_changed_error(format!(
                "local size changed from {} to {}",
                prev.size_bytes, live_size
            )));
        }
        if prev.mtime_ms > 0 && live_mtime_ms > 0 && prev.mtime_ms != live_mtime_ms {
            return Err(source_changed_error(format!(
                "local mtime changed from {} to {}",
                prev.mtime_ms, live_mtime_ms
            )));
        }
    }

    let total = live_size;
    let existing_len = std::fs::metadata(dest).map(|m| m.len()).unwrap_or(0);
    if existing_len > 0 {
        if existing_len > total {
            return Err(source_changed_error(format!(
                "partial size {existing_len} exceeds local source size {total}"
            )));
        }
        let prefix_len = existing_len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
        let local_prefix = read_local_range(dest, 0, prefix_len)?;
        let src_prefix = read_local_range(src, 0, prefix_len)?;
        if local_prefix != src_prefix {
            return Err(source_changed_error(
                "local prefix bytes mismatch before resume",
            ));
        }
        if existing_len > prefix_len {
            let boundary_len = existing_len.min(OFFLINE_BOUNDARY_CHECK_BYTES);
            let b_start = existing_len.saturating_sub(boundary_len);
            let local_boundary = read_local_range(dest, b_start, boundary_len)?;
            let src_boundary = read_local_range(src, b_start, boundary_len)?;
            if local_boundary != src_boundary {
                return Err(source_changed_error(
                    "local resume boundary bytes mismatch before append",
                ));
            }
        }
    }

    let mut identity = OfflineSourceIdentity {
        file_id: selected_file_id,
        etag: None,
        last_modified: None,
        size_bytes: total,
        mtime_ms: live_mtime_ms,
        ..Default::default()
    };
    let _ = core
        .library
        .update_offline_source_fingerprint(item_id, identity.to_json())
        .await;

    let mut reader = tokio::fs::File::open(src).await?;
    let (mut writer, mut done) = if existing_len > 0 {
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
    let mut reserved_cap = expected_size.max(existing_len);

    loop {
        if *signal_rx.borrow() != DownloadStopSignal::Running {
            let _ = writer.flush().await;
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let n = tokio::select! {
            r = reader.read(&mut buf) => r?,
            changed = signal_rx.changed() => {
                if changed.is_ok() && *signal_rx.borrow() != DownloadStopSignal::Running {
                    let _ = writer.flush().await;
                    return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
                }
                continue;
            }
        };
        if n == 0 {
            break;
        }
        let next_done = done.saturating_add(n as u64);
        if quota_bytes > 0 && next_done > reserved_cap {
            core.library
                .check_and_reserve_offline_bytes(item_id, next_done, total, quota_bytes)
                .await?;
            reserved_cap = reserved_cap.max(next_done);
        }
        writer.write_all(&buf[..n]).await?;
        done = next_done;
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = writer.flush().await;
            persist_part_checkpoint(core, item_id, dest, &identity).await;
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
    let on_disk_len = std::fs::metadata(dest)?.len();
    if total > 0 && (done != total || on_disk_len != total) {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline_truncated: local copy incomplete {on_disk_len}/{total} bytes"),
        ));
    }
    identity.size_bytes = on_disk_len;
    identity = compute_part_identity(dest, &identity).unwrap_or(identity);
    Ok((on_disk_len, total, identity))
}

async fn bundle_sidecar_subtitles(
    core: &FiraCore,
    item_id: MediaItemId,
    selected_source_id: Option<SourceId>,
    selected_rel_path: Option<&str>,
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
    if let (Some(source_id), Some(rel_path)) = (selected_source_id, selected_rel_path) {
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

fn parse_content_range_start(headers: &reqwest::header::HeaderMap) -> Option<u64> {
    let val = headers.get(reqwest::header::CONTENT_RANGE)?.to_str().ok()?;
    let rest = val.trim().strip_prefix("bytes ")?;
    let (start_str, _) = rest.split_once('-')?;
    start_str.trim().parse::<u64>().ok()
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
    use async_trait::async_trait;
    use bytes::Bytes;
    use fira_types::{SourceConfig, SourceKind, WatchProgress};
    use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
    use std::collections::BTreeMap;
    use std::ops::Range;
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
    use std::time::Duration;

    /// 测试用内存 VFS：支持模拟 short read、自定义 stat 大小、按块节流和中途替换源文件。
    struct MockChunkVfs {
        data: Mutex<Vec<u8>>,
        reported_size: Mutex<Option<u64>>,
        mtime_ms: Mutex<i64>,
        max_chunk_bytes: usize,
        chunk_delay: Duration,
        read_calls: AtomicUsize,
        gate_after_chunks: Option<(usize, Arc<AtomicBool>)>,
    }

    impl MockChunkVfs {
        fn new(data: Vec<u8>, max_chunk_bytes: usize) -> Self {
            Self {
                data: Mutex::new(data),
                reported_size: Mutex::new(None),
                mtime_ms: Mutex::new(1_700_000_000_000),
                max_chunk_bytes,
                chunk_delay: Duration::ZERO,
                read_calls: AtomicUsize::new(0),
                gate_after_chunks: None,
            }
        }
    }

    #[async_trait]
    impl Vfs for MockChunkVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::WebDav
        }

        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 1,
            }
        }

        async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
            Ok(Vec::new())
        }

        async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
            let size = self
                .reported_size
                .lock()
                .unwrap()
                .unwrap_or_else(|| self.data.lock().unwrap().len() as u64);
            let mtime_ms = *self.mtime_ms.lock().unwrap();
            Ok(FileMeta {
                kind: EntryKind::File,
                size,
                mtime_ms,
            })
        }

        async fn read_range(&self, _path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
            let call_idx = self.read_calls.fetch_add(1, Ordering::SeqCst);
            if !self.chunk_delay.is_zero() {
                tokio::time::sleep(self.chunk_delay).await;
            }
            if let Some((threshold, ref gate)) = self.gate_after_chunks {
                if call_idx >= threshold {
                    while !gate.load(Ordering::Acquire) {
                        tokio::time::sleep(Duration::from_millis(10)).await;
                    }
                }
            }
            let buf = self.data.lock().unwrap();
            let start = (range.start as usize).min(buf.len());
            let mut end = (range.end as usize).min(buf.len());
            if self.max_chunk_bytes > 0 && end.saturating_sub(start) > self.max_chunk_bytes {
                end = start + self.max_chunk_bytes;
            }
            Ok(Bytes::copy_from_slice(&buf[start..end]))
        }

        async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
            Err(FiraError::unsupported("read-only mock"))
        }

        async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
            Err(FiraError::unsupported("read-only mock"))
        }
    }

    async fn wait_for_offline_terminal_or_status(
        core: &FiraCore,
        item_id: MediaItemId,
        target_statuses: &[OfflineStatus],
    ) -> OfflineDownloadRecord {
        for _ in 0..80 {
            if let Some(rec) = core.library().get_offline_download(item_id).await.unwrap() {
                if target_statuses.contains(&rec.status) {
                    return rec;
                }
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        core.library()
            .get_offline_download(item_id)
            .await
            .unwrap()
            .expect("offline record missing")
    }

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
        let rec =
            wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed]).await;
        assert_eq!(rec.status, OfflineStatus::Completed);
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
    async fn issue3_replaced_same_size_source_does_not_stitch_and_cleanly_redownloads() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue3_replace_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let version_a: Vec<u8> = (0..16_384).map(|i| ((i * 7 + 3) % 251) as u8).collect();
        let version_b: Vec<u8> = (0..16_384).map(|i| ((i * 13 + 97) % 251) as u8).collect();
        assert_ne!(&version_a[..4096], &version_b[..4096]);

        let src_file = media_dir.join("Arrival (2016) 1080p.mp4");
        std::fs::write(&src_file, &version_a).unwrap();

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
        let item_id = core.library().list_media(None, 10, 0).await.unwrap()[0].id;

        // 模拟先前已下载版本 A 的前 4 KiB `.part`
        let offline_dir = core.offline_dir();
        std::fs::create_dir_all(&offline_dir).unwrap();
        let final_path = offline_dir.join(format!("item_{}.mp4", item_id.0));
        let p_path = part_path(&final_path);
        std::fs::write(&p_path, &version_a[..4096]).unwrap();

        // 源文件被替换为同等大小（16 KiB）的另一版本 B
        std::fs::write(&src_file, &version_b).unwrap();

        core.offline_enqueue(item_id).await.unwrap();
        let rec = wait_for_offline_terminal_or_status(
            &core,
            item_id,
            &[OfflineStatus::Failed, OfflineStatus::Completed],
        )
        .await;
        assert_eq!(
            rec.status,
            OfflineStatus::Failed,
            "replaced same-size source must NOT stitch into Completed"
        );
        assert!(
            rec.error
                .as_deref()
                .is_some_and(|e| e.starts_with("source_changed:")),
            "expected source_changed error, got {:?}",
            rec.error
        );
        assert!(!final_path.exists(), "stitched final file must not exist");
        assert!(!p_path.exists(), "stale .part must be removed on mismatch");

        // 用户确认重下：应从 0 干净下载版本 B 并逐字节一致
        core.offline_enqueue(item_id).await.unwrap();
        let redownloaded =
            wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed]).await;
        assert_eq!(redownloaded.status, OfflineStatus::Completed);
        assert_eq!(std::fs::read(&final_path).unwrap(), version_b);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue3_shrunk_scanned_source_not_marked_completed() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue3_shrunk_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let original = vec![0x42u8; 16_384];
        let src_file = media_dir.join("Matrix (1999) 1080p.mkv");
        std::fs::write(&src_file, &original).unwrap();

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
        let item_id = core.library().list_media(None, 10, 0).await.unwrap()[0].id;

        // 扫描记录为 16 KiB，但文件在下载前被截断为 8 KiB
        std::fs::write(&src_file, &original[..8_192]).unwrap();

        core.offline_enqueue(item_id).await.unwrap();
        let rec = wait_for_offline_terminal_or_status(
            &core,
            item_id,
            &[OfflineStatus::Failed, OfflineStatus::Completed],
        )
        .await;
        assert_eq!(
            rec.status,
            OfflineStatus::Failed,
            "shrunk 8 KiB file must NOT be falsely marked Completed as 8192/16384"
        );
        assert!(!Path::new(&rec.local_path).exists());

        // 额外验证：即使 VFS stat 仍谎报 16 KiB 但读取流在 8 KiB 处提前 EOF，也绝不能标记 Completed
        let mock_vfs = Arc::new(MockChunkVfs::new(vec![0x77u8; 8_192], 2_048));
        *mock_vfs.reported_size.lock().unwrap() = Some(16_384);
        let vpath = VfsPath::parse("Matrix (1999) 1080p.mkv").unwrap();
        let part_file = dir.join("trunc_stream.mkv.part");
        let (_tx, rx) = watch::channel(DownloadStopSignal::Running);
        let err = download_vfs_resumable(
            &core,
            item_id,
            mock_vfs.as_ref(),
            &vpath,
            &part_file,
            16_384,
            None,
            None,
            0,
            rx,
        )
        .await
        .unwrap_err();
        assert!(
            err.message.contains("offline_truncated"),
            "unexpected error: {err}"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue3_short_read_chunked_vfs_completes_byte_for_byte() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue3_shortread_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let payload: Vec<u8> = (0..16_384).map(|i| ((i * 29 + 11) % 256) as u8).collect();
        // 每次 read_range 最多返回 1000 字节（远小于 512 KiB 请求窗口）
        let mock_vfs = Arc::new(MockChunkVfs::new(payload.clone(), 1_000));
        let vpath = VfsPath::parse("chunked.mkv").unwrap();
        let part_file = dir.join("chunked.mkv.part");
        let (_tx, rx) = watch::channel(DownloadStopSignal::Running);

        let (done, total, _id) = download_vfs_resumable(
            &core,
            MediaItemId(999),
            mock_vfs.as_ref(),
            &vpath,
            &part_file,
            payload.len() as u64,
            None,
            None,
            0,
            rx,
        )
        .await
        .unwrap();

        assert_eq!(done, payload.len() as u64);
        assert_eq!(total, payload.len() as u64);
        assert_eq!(std::fs::read(&part_file).unwrap(), payload);
        assert!(
            mock_vfs.read_calls.load(Ordering::SeqCst) >= 17,
            "expected multiple short-read iterations"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue10_atomic_quota_reservation_blocks_second_6mib_under_8mib_and_no_double_charge() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue10_quota_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let six_mib = 6 * 1024 * 1024;
        std::fs::write(media_dir.join("Show.S01E01.mp4"), vec![0x11u8; six_mib]).unwrap();
        std::fs::write(media_dir.join("Show.S01E02.mp4"), vec![0x22u8; six_mib]).unwrap();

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
        let ep1 = detail.episodes[0].id;
        let ep2 = detail.episodes[1].id;

        // 8 MiB 配额下连续入队两个 6 MiB 文件：第 1 个成功预留 6 MiB，第 2 个必须立即被配额拦截
        core.offline_set_quota_mb(8).await.unwrap();

        let first = core.offline_enqueue(ep1).await.unwrap();
        assert_eq!(first.reserved_bytes, six_mib as u64);

        let second_err = core.offline_enqueue(ep2).await.unwrap_err();
        assert!(
            second_err.message.contains("offline_quota_exceeded"),
            "second 6 MiB enqueue under 8 MiB quota must fail, got: {second_err}"
        );

        // 等待第 1 个完成，验证 used_bytes = 6 MiB、reserved_bytes = 0
        let done1 =
            wait_for_offline_terminal_or_status(&core, ep1, &[OfflineStatus::Completed]).await;
        assert_eq!(done1.status, OfflineStatus::Completed);
        let storage = core.offline_storage().await.unwrap();
        assert_eq!(storage.used_bytes, six_mib as u64);
        assert_eq!(storage.reserved_bytes, 0);

        // 仍超出配额（6 + 6 > 8），第 2 个仍被拦截
        assert!(core.offline_enqueue(ep2).await.is_err());

        // 删除第 1 个释放空间后，验证暂停与重试不会重复扣费（单个 6 MiB 任务在 8 MiB 配额下可反复暂停/恢复）
        core.offline_remove(ep1).await.unwrap();
        let offline_dir = core.offline_dir();
        std::fs::create_dir_all(&offline_dir).unwrap();
        let ep2_final = offline_dir.join(format!("item_{}.mp4", ep2.0));
        let ep2_part = part_path(&ep2_final);
        std::fs::write(&ep2_part, vec![0x22u8; 2 * 1024 * 1024]).unwrap();

        let ep2_detail = core.library().get_media_detail(ep2).await.unwrap();
        core.library()
            .reserve_and_upsert_offline_download(
                OfflineDownloadRecord {
                    item_id: ep2,
                    item_uid: ep2_detail.summary.uid.0.clone(),
                    title: ep2_detail.summary.title.clone(),
                    subtitle: None,
                    container: "mp4".into(),
                    poster_path: None,
                    local_path: ep2_final.to_string_lossy().to_string(),
                    status: OfflineStatus::Downloading,
                    bytes_done: 2 * 1024 * 1024,
                    bytes_total: six_mib as u64,
                    error: None,
                    updated_at: now_ms(),
                    file_id: None,
                    source_fingerprint: None,
                    reserved_bytes: six_mib as u64,
                },
                8 * 1024 * 1024,
            )
            .await
            .unwrap();

        let paused = core.offline_pause(ep2).await.unwrap();
        assert_eq!(paused.status, OfflineStatus::Paused);
        assert_eq!(paused.reserved_bytes, 2 * 1024 * 1024);
        let storage_paused = core.offline_storage().await.unwrap();
        assert_eq!(storage_paused.used_bytes, 0);
        assert_eq!(storage_paused.reserved_bytes, 2 * 1024 * 1024);

        // 暂停后恢复（原局部 2 MiB + 需求 6 MiB）：绝不能重复计为 8+ MiB，必须正常通过并完成
        let resumed = core.offline_resume(ep2).await.unwrap();
        assert_eq!(resumed.status, OfflineStatus::Queued);
        assert_eq!(resumed.reserved_bytes, six_mib as u64);

        let done2 =
            wait_for_offline_terminal_or_status(&core, ep2, &[OfflineStatus::Completed]).await;
        assert_eq!(done2.status, OfflineStatus::Completed);
        assert_eq!(std::fs::metadata(&ep2_final).unwrap().len(), six_mib as u64);

        // 验证取消任务会立即释放配额预留
        core.offline_remove(ep2).await.unwrap();
        core.library()
            .reserve_and_upsert_offline_download(
                OfflineDownloadRecord {
                    item_id: ep1,
                    item_uid: detail.episodes[0].uid.0.clone(),
                    title: detail.episodes[0].title.clone(),
                    subtitle: None,
                    container: "mp4".into(),
                    poster_path: None,
                    local_path: offline_dir
                        .join(format!("item_{}.mp4", ep1.0))
                        .to_string_lossy()
                        .to_string(),
                    status: OfflineStatus::Queued,
                    bytes_done: 0,
                    bytes_total: six_mib as u64,
                    error: None,
                    updated_at: now_ms(),
                    file_id: None,
                    source_fingerprint: None,
                    reserved_bytes: six_mib as u64,
                },
                8 * 1024 * 1024,
            )
            .await
            .unwrap();
        assert_eq!(
            core.offline_storage().await.unwrap().reserved_bytes,
            six_mib as u64
        );
        core.offline_cancel(ep1).await.unwrap();
        assert_eq!(core.offline_storage().await.unwrap().reserved_bytes, 0);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue10_unknown_length_stream_enforces_quota_continuously() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue10_unknown_len_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        // 构造未知长度 VFS（stat 返回 0，但实际数据 3 MiB），配额仅 1 MiB
        let mock_vfs = Arc::new(MockChunkVfs::new(vec![0xABu8; 3 * 1024 * 1024], 256 * 1024));
        *mock_vfs.reported_size.lock().unwrap() = Some(0);
        let vpath = VfsPath::parse("live_unknown.mkv").unwrap();
        let part_file = dir.join("live_unknown.mkv.part");
        let (_tx, rx) = watch::channel(DownloadStopSignal::Running);

        let err = download_vfs_resumable(
            &core,
            MediaItemId(777),
            mock_vfs.as_ref(),
            &vpath,
            &part_file,
            0,
            None,
            None,
            1024 * 1024,
            rx,
        )
        .await
        .unwrap_err();
        assert!(
            err.message.contains("offline_quota_exceeded"),
            "unknown-length stream must abort once quota exceeded, got: {err}"
        );
        assert!(
            std::fs::metadata(&part_file).unwrap().len() <= 1024 * 1024,
            "written bytes must never exceed 1 MiB quota"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue11_cellular_blocks_enqueue_pauses_active_preserving_part_and_resumes_on_wifi() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue11_cellular_live_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let payload: Vec<u8> = (0..64 * 1024).map(|i| (i % 239) as u8).collect();
        let src_file = media_dir.join("Interstellar (2014).mp4");
        std::fs::write(&src_file, &payload).unwrap();
        let real_mtime_ms = file_mtime_ms(&std::fs::metadata(&src_file).unwrap());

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
        let item_id = core.library().list_media(None, 10, 0).await.unwrap()[0].id;
        let detail = core.library().get_media_detail(item_id).await.unwrap();

        // 1. 蜂窝网络下（即便未设置 network.metered 静态键）入队必须被仅 Wi-Fi 策略拦截
        core.set_network_environment(NetworkEnvironment {
            away: true,
            metered: false,
            low_battery: false,
            current_ssid: None,
            connection_type: NetworkConnectionType::Cellular,
        })
        .await
        .unwrap();
        let err = core.offline_enqueue(item_id).await.unwrap_err();
        assert!(err.message.contains("wifi_only_metered"));

        // 2. 切回 Wi-Fi 后启动受控分块 VFS 下载，写入部分分块后实时切换至蜂窝网络
        core.set_network_environment(NetworkEnvironment {
            away: false,
            metered: false,
            low_battery: false,
            current_ssid: Some("HomeWiFi".into()),
            connection_type: NetworkConnectionType::Wifi,
        })
        .await
        .unwrap();

        let offline_dir = core.offline_dir();
        std::fs::create_dir_all(&offline_dir).unwrap();
        let final_path = offline_dir.join(format!("item_{}.mp4", item_id.0));
        let p_path = part_path(&final_path);

        let gate = Arc::new(AtomicBool::new(false));
        let mut mock = MockChunkVfs::new(payload.clone(), 4_096);
        *mock.mtime_ms.lock().unwrap() = real_mtime_ms;
        mock.gate_after_chunks = Some((2, gate.clone()));
        let mock_vfs = Arc::new(mock);

        core.library()
            .reserve_and_upsert_offline_download(
                OfflineDownloadRecord {
                    item_id,
                    item_uid: detail.summary.uid.0.clone(),
                    title: detail.summary.title.clone(),
                    subtitle: None,
                    container: "mp4".into(),
                    poster_path: None,
                    local_path: final_path.to_string_lossy().to_string(),
                    status: OfflineStatus::Queued,
                    bytes_done: 0,
                    bytes_total: payload.len() as u64,
                    error: None,
                    updated_at: now_ms(),
                    file_id: None,
                    source_fingerprint: None,
                    reserved_bytes: payload.len() as u64,
                },
                0,
            )
            .await
            .unwrap();

        let (generation, signal_rx) = core.offline.register(item_id);
        let core_bg = core.clone();
        let final_bg = final_path.clone();
        let payload_len = payload.len() as u64;
        let vpath = VfsPath::parse("Interstellar (2014).mp4").unwrap();
        let task_handle = tokio::spawn(async move {
            run_download_task(
                core_bg,
                item_id,
                DownloadSource::Vfs {
                    vfs: mock_vfs,
                    path: vpath,
                },
                None,
                None,
                None,
                Vec::new(),
                final_bg,
                payload_len,
                None,
                0,
                generation,
                signal_rx,
            )
            .await;
        });

        // 等待前 2 块（8 KiB）写入 `.part` 后任务停在门控处
        for _ in 0..80 {
            if std::fs::metadata(&p_path).map(|m| m.len()).unwrap_or(0) >= 8_192 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(15)).await;
        }
        assert!(
            std::fs::metadata(&p_path).map(|m| m.len()).unwrap_or(0) >= 8_192,
            "expected partial bytes written before cellular switch"
        );

        // 实时切换至蜂窝网络：活跃任务必须立即暂停并保留 `.part` 进度
        core.set_network_environment(NetworkEnvironment {
            away: true,
            metered: true,
            low_battery: false,
            current_ssid: None,
            connection_type: NetworkConnectionType::Cellular,
        })
        .await
        .unwrap();

        // 任务应响应 PauseMetered 信号立即退出（无需打开 gate）
        tokio::time::timeout(Duration::from_secs(3), task_handle)
            .await
            .expect("active task must pause promptly on cellular switch")
            .unwrap();

        let paused = core
            .library()
            .get_offline_download(item_id)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(paused.status, OfflineStatus::Paused);
        assert!(paused.bytes_done >= 8_192);
        assert!(paused
            .error
            .as_deref()
            .is_some_and(|e| e.starts_with("wifi_only_metered")));
        assert!(p_path.exists(), ".part must be preserved on cellular pause");
        assert!(std::fs::metadata(&p_path).unwrap().len() >= 8_192);

        // 3. 切回 Wi-Fi 后，自动恢复（或再次调用 offline_resume 幂等）并从 `.part` 完成下载
        core.set_network_environment(NetworkEnvironment {
            away: false,
            metered: false,
            low_battery: false,
            current_ssid: Some("HomeWiFi".into()),
            connection_type: NetworkConnectionType::Wifi,
        })
        .await
        .unwrap();

        let completed =
            wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed]).await;
        assert_eq!(completed.status, OfflineStatus::Completed);
        assert_eq!(std::fs::read(&final_path).unwrap(), payload);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn issue6_offline_enqueue_supports_explicit_file_id_and_available_fallback() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_issue6_fileid_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();

        let payload_4k = vec![0x4Au8; 12_288];
        let payload_1080 = vec![0x1Bu8; 8_192];
        let file_4k = media_dir.join("Dune (2021) 2160p.mkv");
        let file_1080 = media_dir.join("Dune (2021) 1080p.mkv");
        std::fs::write(&file_4k, &payload_4k).unwrap();
        std::fs::write(&file_1080, &payload_1080).unwrap();
        let nfo = "<movie><title>Dune</title><year>2021</year><tmdbid>438631</tmdbid></movie>";
        std::fs::write(media_dir.join("Dune (2021) 2160p.nfo"), nfo).unwrap();
        std::fs::write(media_dir.join("Dune (2021) 1080p.nfo"), nfo).unwrap();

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

        let items = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let item_id = items[0].id;
        let versions = core.library().list_item_versions(item_id).await.unwrap();
        assert_eq!(versions.len(), 2, "expected 2 merged movie versions");
        {
            let v1080 = versions
                .iter()
                .find(|v| v.path.contains("1080p"))
                .expect("1080p version");
            let v4k = versions
                .iter()
                .find(|v| v.path.contains("2160p"))
                .expect("2160p version");

            // 显式指定 1080p 的 file_id（经内部查询通道验证与直接调用一致）
            let query_key = format!(
                "{}{{\"item_id\":{},\"file_id\":{}}}",
                QUERY_OFFLINE_ENQUEUE_FOR_FILE_PREFIX, item_id.0, v1080.file_id
            );
            let raw = core
                .get_setting(query_key)
                .await
                .unwrap()
                .expect("query json");
            assert!(raw.contains(&format!("\"file_id\":{}", v1080.file_id)));

            let done =
                wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed])
                    .await;
            assert_eq!(done.file_id, Some(v1080.file_id));
            assert_eq!(std::fs::read(&done.local_path).unwrap(), payload_1080);

            // 删除离线缓存并移除 4K 源文件后，不指定 file_id 入队应自动回退到仍存在的 1080p 版本
            core.offline_remove(item_id).await.unwrap();
            std::fs::remove_file(&file_4k).unwrap();
            let _ = v4k;
            core.offline_enqueue(item_id).await.unwrap();
            let fallback_done =
                wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed])
                    .await;
            assert_eq!(fallback_done.file_id, Some(v1080.file_id));
            assert_eq!(
                std::fs::read(&fallback_done.local_path).unwrap(),
                payload_1080
            );
        }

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
                file_id: None,
                source_fingerprint: None,
                reserved_bytes: payload.len() as u64,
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

        let done =
            wait_for_offline_terminal_or_status(&core, item_id, &[OfflineStatus::Completed]).await;
        assert_eq!(done.status, OfflineStatus::Completed);
        assert_eq!(std::fs::read(&final_path).unwrap(), payload);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn offline_hub_stale_finish_does_not_clobber_restarted_download_signal() {
        let hub = OfflineHub::default();
        let id = MediaItemId(42);
        let (gen1, rx1) = hub.register(id);
        let (gen2, rx2) = hub.register(id);
        assert_ne!(gen1, gen2);
        assert_eq!(*rx1.borrow(), DownloadStopSignal::Pause);
        assert_eq!(*rx2.borrow(), DownloadStopSignal::Running);

        // Stale task 1 finishes late: must NOT remove active task 2's channel.
        hub.finish(id, gen1);
        assert!(hub.is_active(id));

        // Cancelling item 42 must still reach active task 2.
        hub.cancel(id);
        assert_eq!(*rx2.borrow(), DownloadStopSignal::Cancel);
        assert!(!hub.is_active(id));
    }

    #[tokio::test]
    async fn offline_reconcile_interrupted_downloads_and_auto_clean_watched_trigger() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_reconcile_autoclean_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let payload = vec![0x55u8; 64 * 1024];
        std::fs::write(media_dir.join("WatchedMovie.2024.mkv"), &payload).unwrap();
        std::fs::write(media_dir.join("InterruptedMovie.2024.mkv"), &payload).unwrap();

        let data_dir = dir.join("data");
        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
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
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let watched_item = items
            .iter()
            .find(|m| m.title.contains("Watched"))
            .unwrap()
            .clone();
        let interrupted_item = items
            .iter()
            .find(|m| m.title.contains("Interrupted"))
            .unwrap()
            .clone();

        // 1. Download WatchedMovie to completion.
        core.offline_enqueue(watched_item.id).await.unwrap();
        let done = wait_for_offline_terminal_or_status(
            &core,
            watched_item.id,
            &[OfflineStatus::Completed],
        )
        .await;
        assert_eq!(done.status, OfflineStatus::Completed);
        assert!(Path::new(&done.local_path).exists());

        // 2. Simulate an interrupted Downloading row left from a crash, then reopen FiraCore.
        core.library()
            .upsert_offline_download(OfflineDownloadRecord {
                item_id: interrupted_item.id,
                item_uid: interrupted_item.uid.0.clone(),
                title: interrupted_item.title.clone(),
                subtitle: None,
                container: "mkv".into(),
                poster_path: None,
                local_path: dir.join("stale.mkv").to_string_lossy().to_string(),
                status: OfflineStatus::Downloading,
                bytes_done: 1024,
                bytes_total: payload.len() as u64,
                error: None,
                updated_at: fira_types::now_ms(),
                file_id: None,
                source_fingerprint: None,
                reserved_bytes: payload.len() as u64,
            })
            .await
            .unwrap();
        drop(core);

        let reopened = FiraCore::open(&data_dir, None).await.unwrap();
        let reconciled = reopened
            .library()
            .get_offline_download(interrupted_item.id)
            .await
            .unwrap()
            .expect("interrupted row exists");
        assert_eq!(
            reconciled.status,
            OfflineStatus::Paused,
            "boot-time reconcile_interrupted_downloads must mark stale Downloading rows as Paused"
        );

        // 3. Enable offline.auto_clean_watched and save watched completion -> local cached copy is cleaned automatically.
        reopened
            .set_setting(
                SETTING_OFFLINE_AUTO_CLEAN_WATCHED.to_string(),
                "true".to_string(),
            )
            .await
            .unwrap();
        reopened
            .save_watch_progress(fira_types::WatchProgress {
                item_uid: watched_item.uid.0.clone(),
                position_ms: 95_000,
                duration_ms: 100_000,
                is_watched: true,
                play_count: 1,
                last_played_at: fira_types::now_ms(),
                selected_audio_lang: None,
                selected_sub_lang: None,
                sub_offset_ms: 0,
                audio_offset_ms: 0,
            })
            .await
            .unwrap();
        assert!(
            reopened
                .library()
                .get_offline_download(watched_item.id)
                .await
                .unwrap()
                .is_none(),
            "watched completed download must be auto-cleaned when offline.auto_clean_watched=true"
        );
        assert!(!Path::new(&done.local_path).exists());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn resolve_offline_target_rejects_hls_m3u8_streams() {
        let dir = std::env::temp_dir().join(format!(
            "fira_offline_reject_hls_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(
            media_dir.join("LiveStream.strm"),
            "https://example.invalid/hls/master.m3u8\n",
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "StrmLocal".into(),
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
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let err = core
            .resolve_offline_target(items[0].id, None)
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::Unsupported);
        assert!(err.message.to_ascii_lowercase().contains("hls"));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
