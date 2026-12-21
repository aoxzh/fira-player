// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Flutter Rust Bridge 对外 API 与 DTO。

use crate::credentials::FileCredentials;
use crate::{state, AppState, STATE};
use fira_core::{CredentialStore, DiscoveredKind, DiscoveryProtocol, FiraCore, SourceListing};
use fira_types::*;
use flutter_rust_bridge::frb;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;

/// 媒体源 DTO。
#[derive(Debug, Clone)]
pub struct SourceDto {
    pub id: i64,
    pub kind: String,
    pub name: String,
    pub addresses: Vec<String>,
    pub root_path: String,
    pub username: Option<String>,
    pub credential_ref: Option<String>,
    pub enabled: bool,
    pub last_scanned_at: Option<i64>,
    pub last_scan_error: Option<String>,
}

/// 服务器共享 / 导出 DTO（SMB 共享或 NFS 导出）。
#[derive(Debug, Clone)]
pub struct SourceShareDto {
    pub name: String,
    pub comment: String,
}

/// 远端文件浏览器中的单条视频文件 DTO。
#[derive(Debug, Clone)]
pub struct RemoteVideoEntryDto {
    pub name: String,
    pub path: String,
    pub size: u64,
    pub mtime_ms: i64,
    pub imported: bool,
}

/// 远端目录浏览结果 DTO。
#[derive(Debug, Clone)]
pub struct SourceListingDto {
    pub folders: Vec<String>,
    pub video_files: u32,
    pub files: Vec<RemoteVideoEntryDto>,
    pub imported_folders: Vec<String>,
}

/// 已安装插件 DTO（声明式规则 / QuickJS / WASM）。
#[derive(Debug, Clone)]
pub struct InstalledPluginDto {
    pub id: String,
    pub name: String,
    pub version: String,
    pub author: String,
    pub homepage: Option<String>,
    pub kinds: Vec<String>,
    pub runtime: String,
    pub enabled: bool,
    pub capabilities: Vec<String>,
    pub domains: Vec<String>,
    pub verified: bool,
    pub installed_at: i64,
    pub load_error: Option<String>,
}

/// 观影统计总览 DTO。
#[derive(Debug, Clone)]
pub struct ViewingStatsDto {
    pub total_movies: u64,
    pub total_series: u64,
    pub total_episodes: u64,
    pub watched_count: u64,
    pub favorite_count: u64,
    pub total_watch_ms: u64,
    pub total_library_bytes: u64,
    pub uhd_4k_count: u64,
    pub hdr_count: u64,
    pub recent_watched: Vec<MediaItemDto>,
}

/// 离线缓存任务 DTO。
#[derive(Debug, Clone)]
pub struct OfflineDownloadDto {
    pub item_id: i64,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub poster_path: Option<String>,
    pub local_path: String,
    pub status: String,
    pub bytes_done: u64,
    pub bytes_total: u64,
    pub error: Option<String>,
    pub updated_at: i64,
}

/// 离线缓存存储统计 DTO。
#[derive(Debug, Clone)]
pub struct OfflineStorageDto {
    pub used_bytes: u64,
    pub quota_mb: u64,
    pub completed_count: u64,
    pub active_count: u64,
}

/// 本机 DLNA MediaRenderer 接收端状态 DTO。
#[derive(Debug, Clone)]
pub struct DlnaReceiverStatusDto {
    pub running: bool,
    pub friendly_name: String,
    pub port: u16,
    pub location_url: Option<String>,
    pub udn: String,
}

/// 片单（自定义 / 智能）概览 DTO。
#[derive(Debug, Clone)]
pub struct CollectionSummaryDto {
    pub id: i64,
    pub uid: String,
    pub name: String,
    pub description: String,
    pub is_smart: bool,
    pub smart_rules_json: Option<String>,
    pub item_count: u64,
    pub cover_poster_path: Option<String>,
    pub updated_at: i64,
}

/// 媒体库健康总览 DTO。
#[derive(Debug, Clone)]
pub struct HealthSummaryDto {
    pub total_items: u64,
    pub duplicate_group_count: u64,
    pub missing_poster_count: u64,
    pub unmatched_metadata_count: u64,
    pub missing_file_count: u64,
}

/// 重复影片版本 DTO。
#[derive(Debug, Clone)]
pub struct DuplicateVideoEntryDto {
    pub item_id: i64,
    pub file_id: i64,
    pub source_id: i64,
    pub source_name: String,
    pub title: String,
    pub path: String,
    pub container: String,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub size_bytes: u64,
    pub duration_ms: u64,
    pub quality_score: i64,
    pub suggested_keep: bool,
}

/// 重复影片分组 DTO。
#[derive(Debug, Clone)]
pub struct DuplicateVideoGroupDto {
    pub key: String,
    pub title: String,
    pub year: Option<i32>,
    pub keep_file_id: i64,
    pub entries: Vec<DuplicateVideoEntryDto>,
}

/// 媒体库健康问题条目 DTO。
#[derive(Debug, Clone)]
pub struct HealthIssueItemDto {
    pub kind: String,
    pub item_id: i64,
    pub file_id: Option<i64>,
    pub source_id: Option<i64>,
    pub title: String,
    pub year: Option<i32>,
    pub path: String,
    pub detail: String,
}

/// Home / Away 网络故障转移状态。
#[derive(Debug, Clone)]
pub struct NetworkStatusDto {
    pub is_away: bool,
    pub manual_away: bool,
    pub current_ssid: Option<String>,
    pub home_ssids: String,
}

/// 局域网发现结果 DTO。
#[derive(Debug, Clone)]
pub struct DiscoveredServiceDto {
    pub kind: String,
    pub name: String,
    pub host: String,
    pub hostname: Option<String>,
    pub port: u16,
    pub path: Option<String>,
    pub via: String,
}

/// 影视条目摘要 DTO。
#[derive(Debug, Clone)]
pub struct MediaItemDto {
    pub id: i64,
    pub uid: String,
    pub kind: String,
    pub parent_id: Option<i64>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub duration_ms: u64,
    pub poster_path: Option<String>,
    pub backdrop_path: Option<String>,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub child_count: u32,
}

/// 媒体流轨道 DTO。
#[derive(Debug, Clone)]
pub struct MediaStreamDto {
    pub index: i32,
    pub kind: String,
    pub codec: String,
    pub language: Option<String>,
    pub title: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub channels: Option<u16>,
    pub is_default: bool,
    pub is_forced: bool,
    pub is_external: bool,
}

/// 条目详情 DTO。
#[derive(Debug, Clone)]
pub struct MediaDetailDto {
    pub summary: MediaItemDto,
    pub episodes: Vec<MediaItemDto>,
    pub container: String,
    pub file_size: u64,
    pub streams: Vec<MediaStreamDto>,
}

/// 外挂字幕播放目标 DTO。
#[derive(Debug, Clone)]
pub struct ExternalSubtitleDto {
    pub title: String,
    pub language: Option<String>,
    pub format: String,
    pub uri: String,
}

/// 最终播放目标 DTO（本机路径或 `127.0.0.1` 回环 Range 代理 URL）。
#[derive(Debug, Clone)]
pub struct PlaybackTargetDto {
    pub item_id: i64,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub uri: String,
    pub via_proxy: bool,
    pub container: String,
    pub size_bytes: u64,
    pub resume_position_ms: u64,
    pub duration_ms: u64,
    pub external_subtitles: Vec<ExternalSubtitleDto>,
}

/// 可投放设备 DTO。
#[derive(Debug, Clone)]
pub struct CastDeviceDto {
    pub id: String,
    pub name: String,
    pub model: Option<String>,
    pub kind: String,
    pub host: String,
    pub port: u16,
    pub location_url: Option<String>,
}

/// 投放会话状态 DTO。
#[derive(Debug, Clone)]
pub struct CastPlaybackStateDto {
    pub device_id: String,
    pub device_name: String,
    pub kind: String,
    pub is_playing: bool,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub item_id: Option<i64>,
    pub item_uid: String,
    pub title: String,
    pub subtitle: String,
}

/// Connect 设置 DTO。
#[derive(Debug, Clone)]
pub struct ConnectSettingsDto {
    pub device_id: String,
    pub device_name: String,
    pub allow_control: bool,
    pub port: u16,
    pub started: bool,
}

/// 局域网内的一台 Fira Player DTO。
#[derive(Debug, Clone)]
pub struct ConnectDeviceDto {
    pub device_id: String,
    pub name: String,
    pub platform: String,
    pub host: String,
    pub port: u16,
    pub paired: bool,
    pub connected: bool,
}

/// 远端正在播放的视频信息 DTO。
#[derive(Debug, Clone)]
pub struct RemoteMediaInfoDto {
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub duration_ms: u64,
}

/// 远端播放状态 DTO。
#[derive(Debug, Clone)]
pub struct RemoteStateDto {
    pub state: String,
    pub media: Option<RemoteMediaInfoDto>,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub queue_index: u32,
    pub queue_len: u32,
}

/// 媒体源文件引用 DTO。
#[derive(Debug, Clone)]
pub struct FileRefDto {
    pub kind: String,
    pub addresses: Vec<String>,
    pub path: String,
}

/// 远端队列条目 DTO。
#[derive(Debug, Clone)]
pub struct MediaRefDto {
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub duration_ms: u64,
    pub stream_url: Option<String>,
    pub files: Vec<FileRefDto>,
}

/// 队列解析报告 DTO。
#[derive(Debug, Clone)]
pub struct QueueReportDto {
    pub total: u32,
    pub library: u32,
    pub same_source: u32,
    pub stream: u32,
    pub skipped: u32,
}

/// Connect 事件 DTO（`kind` 决定哪些字段有值）。
#[derive(Debug, Clone)]
pub struct ConnectEventDto {
    pub kind: String,
    pub devices: Vec<ConnectDeviceDto>,
    pub peer_id: String,
    pub peer_name: String,
    pub code: String,
    pub success: bool,
    pub device_id: String,
    pub state: Option<RemoteStateDto>,
    pub reason: String,
    pub names: Vec<String>,
}

/// 被控端本机播放器上报的状态 DTO。
#[derive(Debug, Clone)]
pub struct ConnectPlaybackReportDto {
    pub state: String,
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub queue_index: u32,
    pub queue_len: u32,
    pub queue: Vec<MediaRefDto>,
}

/// 发给本机播放器的远端控制命令 DTO。
#[derive(Debug, Clone)]
pub struct LocalCommandDto {
    pub kind: String,
    pub position_ms: Option<u64>,
    pub volume: Option<f32>,
    pub targets: Vec<PlaybackTargetDto>,
    pub start: Option<u32>,
    pub play: Option<bool>,
}

/// 扫描结果统计 DTO。
#[derive(Debug, Clone)]
pub struct ScanStatsDto {
    pub added: u64,
    pub updated: u64,
}

/// 刮削凭据状态 DTO（仅布尔值，不回传明文密钥）。
#[derive(Debug, Clone)]
pub struct EnrichConfigStatusDto {
    pub has_tmdb_key: bool,
    pub has_bangumi_token: bool,
}

/// 刮削执行结果统计 DTO。
#[derive(Debug, Clone)]
pub struct EnrichStatsDto {
    pub processed: u32,
    pub auto_applied: u32,
    pub pending_review: u32,
    pub no_match: u32,
}

/// 刮削待人工确认候选条目 DTO。
#[derive(Debug, Clone)]
pub struct EnrichCandidateDto {
    pub id: i64,
    pub media_item_id: i64,
    pub media_title: String,
    pub media_kind: String,
    pub provider: String,
    pub provider_id: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub confidence: f32,
    pub status: String,
}

/// 跨设备同步配置 DTO（HTTP 令牌只返回保存状态，不回传明文）。
#[derive(Debug, Clone)]
pub struct SyncConfigDto {
    pub enabled: bool,
    pub channel: String,
    pub source_id: Option<i64>,
    pub source_name: Option<String>,
    pub http_url: String,
    pub http_token_saved: bool,
    pub device_id: String,
    pub last_sync_at: Option<i64>,
    pub last_pushed: u64,
    pub last_pulled: u64,
    pub last_applied: u64,
    pub last_error: Option<String>,
}

/// 一次跨设备同步结果 DTO。
#[derive(Debug, Clone)]
pub struct SyncReportDto {
    pub pushed: u64,
    pub pulled: u64,
    pub applied: u64,
    pub watch_progress: u64,
    pub favorites: u64,
    pub settings: u64,
}

/// Plex PIN 授权信息 DTO。
#[derive(Debug, Clone)]
pub struct PlexPinDto {
    pub id: i64,
    pub code: String,
    pub client_identifier: String,
    pub auth_url: String,
    pub expires_in: i64,
}

/// Plex PIN 轮询结果 DTO（不回传明文 token，仅返回钥匙串引用）。
#[derive(Debug, Clone)]
pub struct PlexPollDto {
    pub authorized: bool,
    pub expires_in: i64,
    pub credential_ref: Option<String>,
}

/// plex.tv 发现的 Plex Media Server DTO（token 仅存钥匙串，不回传 Dart）。
#[derive(Debug, Clone)]
pub struct PlexResourceDto {
    pub name: String,
    pub client_identifier: String,
    pub owned: bool,
    pub connections: Vec<String>,
    pub credential_ref: String,
}

/// 初始化核心（幂等）：打开 SQLite、启动本机 `127.0.0.1` 回环 Range 代理。
#[frb]
pub fn init_core(data_dir: String) -> std::result::Result<u16, String> {
    if let Some(existing) = STATE.get() {
        return Ok(existing.core.proxy().local_addr().port());
    }
    let dir = PathBuf::from(&data_dir);
    let _ = std::fs::create_dir_all(&dir);
    let creds = Arc::new(FileCredentials::open(&dir));
    let creds_store: Arc<dyn CredentialStore> = creds.clone();

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .thread_name("fira-core")
        .build()
        .map_err(|e| e.to_string())?;

    let core = runtime
        .block_on(FiraCore::open(&dir, Some(creds_store)))
        .map_err(|e| e.to_string())?;
    let port = core.proxy().local_addr().port();

    let _ = STATE.set(Arc::new(AppState {
        runtime,
        core,
        credentials: creds,
    }));
    Ok(port)
}

/// 写入加密凭据（密码/Token 仅进系统钥匙串，永不回传 Dart）。
#[frb]
pub fn set_credential(credential_ref: String, secret: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .set(&credential_ref, &secret)
        .map_err(|e| e.to_string())
}

/// 删除凭据。
#[frb]
pub fn delete_credential(credential_ref: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .delete(&credential_ref)
        .map_err(|e| e.to_string())
}

/// 列出全部已安装插件。
#[frb]
pub fn plugin_list() -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .plugin_list()
        .into_iter()
        .map(to_plugin_dto)
        .collect())
}

/// 从本地文件夹安装插件（需含 plugin.json）。
#[frb]
pub fn plugin_install_dir(dir_path: String) -> std::result::Result<InstalledPluginDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let info = st
        .core
        .plugin_install_dir(std::path::Path::new(&dir_path))
        .map_err(|e| e.to_string())?;
    Ok(to_plugin_dto(info))
}

/// 导入声明式规则 JSON 或 fira://rule/... 分享码。
#[frb]
pub fn plugin_import_rule(
    raw_text: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .core
        .plugin_import_rule(&raw_text)
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_plugin_dto).collect())
}

/// 导出声明式规则分享码。
#[frb]
pub fn plugin_export_rule_share_code(plugin_id: String) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .plugin_export_rule_share_code(&plugin_id)
        .map_err(|e| e.to_string())
}

/// 启用或禁用插件。
#[frb]
pub fn plugin_set_enabled(
    plugin_id: String,
    enabled: bool,
) -> std::result::Result<InstalledPluginDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let info = st
        .core
        .plugin_set_enabled(&plugin_id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(to_plugin_dto(info))
}

/// 卸载插件。
#[frb]
pub fn plugin_uninstall(plugin_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .plugin_uninstall(&plugin_id)
        .map_err(|e| e.to_string())
}

/// 调用已启用插件的指定能力（返回 JSON 字符串）。
#[frb]
pub fn plugin_invoke(
    plugin_id: String,
    capability: String,
    params_json: String,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.plugin_invoke(&plugin_id, &capability, &params_json))
        .map_err(|e| e.to_string())
}

fn to_plugin_dto(p: fira_core::InstalledPluginInfo) -> InstalledPluginDto {
    InstalledPluginDto {
        id: p.id,
        name: p.name,
        version: p.version,
        author: p.author,
        homepage: p.homepage,
        kinds: p.kinds,
        runtime: p.runtime,
        enabled: p.enabled,
        capabilities: p.capabilities,
        domains: p.domains,
        verified: p.verified,
        installed_at: p.installed_at,
        load_error: p.load_error,
    }
}

/// 获取观影与片库统计总览。
#[frb]
pub fn viewing_stats(recent_limit: u32) -> std::result::Result<ViewingStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.viewing_stats(recent_limit))
        .map_err(|e| e.to_string())?;
    Ok(ViewingStatsDto {
        total_movies: s.total_movies,
        total_series: s.total_series,
        total_episodes: s.total_episodes,
        watched_count: s.watched_count,
        favorite_count: s.favorite_count,
        total_watch_ms: s.total_watch_ms,
        total_library_bytes: s.total_library_bytes,
        uhd_4k_count: s.uhd_4k_count,
        hdr_count: s.hdr_count,
        recent_watched: s.recent_watched.into_iter().map(to_media_dto).collect(),
    })
}

/// 列出全部离线缓存任务。
#[frb]
pub fn offline_list() -> std::result::Result<Vec<OfflineDownloadDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.offline_list())
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_offline_dto).collect())
}

/// 获取离线缓存空间与任务统计。
#[frb]
pub fn offline_storage() -> std::result::Result<OfflineStorageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.offline_storage())
        .map_err(|e| e.to_string())?;
    Ok(OfflineStorageDto {
        used_bytes: s.used_bytes,
        quota_mb: s.quota_mb,
        completed_count: s.completed_count,
        active_count: s.active_count,
    })
}

/// 设置离线空间配额（MiB，0 表示不限）。
#[frb]
pub fn offline_set_quota_mb(quota_mb: u64) -> std::result::Result<OfflineStorageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.offline_set_quota_mb(quota_mb))
        .map_err(|e| e.to_string())?;
    Ok(OfflineStorageDto {
        used_bytes: s.used_bytes,
        quota_mb: s.quota_mb,
        completed_count: s.completed_count,
        active_count: s.active_count,
    })
}

/// 将指定影片加入离线缓存下载队列。
#[frb]
pub fn offline_enqueue(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_enqueue(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_offline_dto(rec))
}

/// 取消指定离线下载任务。
#[frb]
pub fn offline_cancel(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.offline_cancel(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}

/// 删除离线缓存记录并移除本地文件。
#[frb]
pub fn offline_remove(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.offline_remove(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}

fn to_offline_dto(r: fira_core::OfflineDownloadRecord) -> OfflineDownloadDto {
    OfflineDownloadDto {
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
        error: r.error,
        updated_at: r.updated_at,
    }
}

/// 启动本机 DLNA MediaRenderer 接收端。
#[frb]
pub fn dlna_receiver_start(
    friendly_name: String,
) -> std::result::Result<DlnaReceiverStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.dlna_receiver_start(friendly_name))
        .map_err(|e| e.to_string())?;
    Ok(DlnaReceiverStatusDto {
        running: s.running,
        friendly_name: s.friendly_name,
        port: s.port,
        location_url: s.location_url,
        udn: s.udn,
    })
}

/// 停止本机 DLNA MediaRenderer 接收端。
#[frb]
pub fn dlna_receiver_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.dlna_receiver_stop())
        .map_err(|e| e.to_string())
}

/// 查询本机 DLNA MediaRenderer 接收端状态。
#[frb]
pub fn dlna_receiver_status() -> std::result::Result<DlnaReceiverStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st.runtime.block_on(st.core.dlna_receiver_status());
    Ok(DlnaReceiverStatusDto {
        running: s.running,
        friendly_name: s.friendly_name,
        port: s.port,
        location_url: s.location_url,
        udn: s.udn,
    })
}

/// 列出全部片单（自定义与智能）。
#[frb]
pub fn list_collections() -> std::result::Result<Vec<CollectionSummaryDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_collections())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| CollectionSummaryDto {
            id: c.id,
            uid: c.uid,
            name: c.name,
            description: c.description,
            is_smart: c.is_smart,
            smart_rules_json: c.smart_rules_json,
            item_count: c.item_count,
            cover_poster_path: c.cover_poster_path,
            updated_at: c.updated_at,
        })
        .collect())
}

/// 创建片单（is_smart=true 时 smart_rules_json 为筛选规则 JSON）。
#[frb]
pub fn create_collection(
    name: String,
    description: String,
    is_smart: bool,
    smart_rules_json: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .create_collection(name, description, is_smart, smart_rules_json),
        )
        .map_err(|e| e.to_string())
}

/// 更新片单名称、描述或智能规则。
#[frb]
pub fn update_collection(
    id: i64,
    name: String,
    description: String,
    smart_rules_json: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .update_collection(id, name, description, smart_rules_json),
        )
        .map_err(|e| e.to_string())
}

/// 删除片单。
#[frb]
pub fn delete_collection(id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_collection(id))
        .map_err(|e| e.to_string())
}

/// 向手动片单加入影片。
#[frb]
pub fn add_to_collection(collection_id: i64, item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .add_to_collection(collection_id, MediaItemId(item_id)),
        )
        .map_err(|e| e.to_string())
}

/// 从手动片单移除影片。
#[frb]
pub fn remove_from_collection(collection_id: i64, item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .remove_from_collection(collection_id, MediaItemId(item_id)),
        )
        .map_err(|e| e.to_string())
}

/// 列出片单内影片（智能片单实时求值）。
#[frb]
pub fn list_collection_items(collection_id: i64) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_collection_items(collection_id))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 查询某部影片所属的全部手动片单 ID。
#[frb]
pub fn list_item_collection_ids(item_id: i64) -> std::result::Result<Vec<i64>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.list_item_collection_ids(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}

/// 获取媒体库健康总览。
#[frb]
pub fn health_summary() -> std::result::Result<HealthSummaryDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.health_summary())
        .map_err(|e| e.to_string())?;
    Ok(HealthSummaryDto {
        total_items: s.total_items,
        duplicate_group_count: s.duplicate_group_count,
        missing_poster_count: s.missing_poster_count,
        unmatched_metadata_count: s.unmatched_metadata_count,
        missing_file_count: s.missing_file_count,
    })
}

/// 列出重复影片分组。
#[frb]
pub fn health_duplicates() -> std::result::Result<Vec<DuplicateVideoGroupDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let groups = st
        .runtime
        .block_on(st.core.health_duplicates())
        .map_err(|e| e.to_string())?;
    Ok(groups
        .into_iter()
        .map(|g| DuplicateVideoGroupDto {
            key: g.key,
            title: g.title,
            year: g.year,
            keep_file_id: g.keep_file_id,
            entries: g
                .entries
                .into_iter()
                .map(|e| DuplicateVideoEntryDto {
                    item_id: e.item_id.0,
                    file_id: e.file_id,
                    source_id: e.source_id.0,
                    source_name: e.source_name,
                    title: e.title,
                    path: e.path,
                    container: e.container,
                    resolution_badge: e.resolution_badge,
                    hdr_badge: e.hdr_badge,
                    video_codec: e.video_codec,
                    size_bytes: e.size_bytes,
                    duration_ms: e.duration_ms,
                    quality_score: e.quality_score,
                    suggested_keep: e.suggested_keep,
                })
                .collect(),
        })
        .collect())
}

/// 按类型列出库健康问题（missing_poster / unmatched_metadata / missing_file）。
#[frb]
pub fn health_issues(
    kind: String,
    limit: u32,
) -> std::result::Result<Vec<HealthIssueItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = match kind.trim().to_ascii_lowercase().as_str() {
        "missing_poster" => fira_core::HealthIssueKind::MissingPoster,
        "unmatched_metadata" => fira_core::HealthIssueKind::UnmatchedMetadata,
        "missing_file" => fira_core::HealthIssueKind::MissingFile,
        other => return Err(format!("unknown health issue kind: {other}")),
    };
    let items = st
        .runtime
        .block_on(st.core.health_issues(parsed, limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|i| HealthIssueItemDto {
            kind: match i.kind {
                fira_core::HealthIssueKind::MissingPoster => "missing_poster",
                fira_core::HealthIssueKind::UnmatchedMetadata => "unmatched_metadata",
                fira_core::HealthIssueKind::MissingFile => "missing_file",
            }
            .to_string(),
            item_id: i.item_id.0,
            file_id: i.file_id,
            source_id: i.source_id.map(|s| s.0),
            title: i.title,
            year: i.year,
            path: i.path,
            detail: i.detail,
        })
        .collect())
}

/// 从资料库移除指定文件记录（可选同步删除磁盘/NAS 文件）。
#[frb]
pub fn health_remove_file(
    file_id: i64,
    delete_from_disk: bool,
) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.health_remove_file(file_id, delete_from_disk))
        .map_err(|e| e.to_string())
}

/// 清理所有失效本地文件记录与孤立条目。
#[frb]
pub fn health_prune_missing() -> std::result::Result<u64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.health_prune_missing())
        .map_err(|e| e.to_string())
}

/// 读取 Home / Away 网络故障转移状态。
#[frb]
pub fn network_status() -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.network_status())
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
}

/// 更新平台网络环境（蜂窝/SSID/计费/低电量）并重新判定 Home/Away。
#[frb]
pub fn network_set_environment(
    away: bool,
    metered: bool,
    low_battery: bool,
    current_ssid: Option<String>,
) -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(
            st.core
                .set_network_environment(fira_core::NetworkEnvironment {
                    away,
                    metered,
                    low_battery,
                    current_ssid,
                }),
        )
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
}

/// 保存家庭 Wi-Fi SSID 列表与手动外出模式开关。
#[frb]
pub fn network_set_preferences(
    home_ssids: String,
    manual_away: bool,
) -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.set_network_preferences(home_ssids, manual_away))
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
}

/// 局域网自动发现 NAS（SMB / WebDAV / DLNA）。
#[frb]
pub fn discover_lan(timeout_ms: u64) -> std::result::Result<Vec<DiscoveredServiceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let found = st.runtime.block_on(st.core.discover_lan(timeout_ms));
    Ok(found
        .into_iter()
        .map(|s| DiscoveredServiceDto {
            kind: match s.kind {
                DiscoveredKind::Smb => "smb",
                DiscoveredKind::WebDav => "webdav",
                DiscoveredKind::WebDavs => "webdavs",
                DiscoveredKind::MediaServer => "dlna",
            }
            .to_string(),
            name: s.name,
            host: s.host,
            hostname: s.hostname,
            port: s.port,
            path: s.path,
            via: match s.via {
                DiscoveryProtocol::Mdns => "mdns",
                DiscoveryProtocol::WsDiscovery => "ws_discovery",
                DiscoveryProtocol::Ssdp => "ssdp",
            }
            .to_string(),
        })
        .collect())
}

/// 列出全部媒体源。
#[frb]
pub fn list_sources() -> std::result::Result<Vec<SourceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.library().list_sources())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|r| SourceDto {
            id: r.config.id.map(|i| i.0).unwrap_or(0),
            kind: r.config.kind.as_str().to_string(),
            name: r.config.name,
            addresses: r.config.addresses,
            root_path: r.config.root_path,
            username: r.config.options.get("username").cloned(),
            credential_ref: r.config.credential_ref,
            enabled: r.config.enabled,
            last_scanned_at: r.last_scanned_at,
            last_scan_error: r.last_scan_error,
        })
        .collect())
}

/// 向 plex.tv 申请新的 PIN 授权码（Lekis 风格网页 / 扫码登录）。
#[frb]
pub fn plex_create_pin() -> std::result::Result<PlexPinDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let pin = st
        .runtime
        .block_on(fira_core::media_server::plex_create_pin())
        .map_err(|e| e.to_string())?;
    Ok(PlexPinDto {
        id: pin.id,
        code: pin.code,
        client_identifier: pin.client_identifier,
        auth_url: pin.auth_url,
        expires_in: pin.expires_in,
    })
}

/// 轮询 Plex PIN 授权状态；授权成功后将 token 加密写入系统钥匙串并返回引用。
#[frb]
pub fn plex_poll_pin(
    pin_id: i64,
    client_identifier: String,
) -> std::result::Result<PlexPollDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(fira_core::media_server::plex_poll_pin(
            pin_id,
            &client_identifier,
        ))
        .map_err(|e| e.to_string())?;
    let credential_ref = if status.authorized {
        if let Some(token) = status.auth_token.as_deref() {
            let cred_ref = format!("plex_account_{client_identifier}");
            st.credentials
                .set(&cred_ref, token)
                .map_err(|e| e.to_string())?;
            Some(cred_ref)
        } else {
            None
        }
    } else {
        None
    };
    Ok(PlexPollDto {
        authorized: status.authorized,
        expires_in: status.expires_in,
        credential_ref,
    })
}

/// 用已授权的 Plex 凭据引用列出用户账号下的 Plex Media Server（每台服务器的访问
/// token 分别加密存入钥匙串，仅返回凭据引用）。
#[frb]
pub fn plex_discover_resources(
    credential_ref: String,
    client_identifier: String,
) -> std::result::Result<Vec<PlexResourceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let token = st
        .credentials
        .get(&credential_ref)
        .ok_or_else(|| "plex credential not found".to_string())?;
    let servers = st
        .runtime
        .block_on(fira_core::media_server::plex_discover_resources(
            &token,
            &client_identifier,
        ))
        .map_err(|e| e.to_string())?;
    let mut out = Vec::with_capacity(servers.len());
    for server in servers {
        let ref_for_server = if let Some(access) = server.access_token.as_deref() {
            let safe_id: String = server
                .client_identifier
                .chars()
                .map(|c| {
                    if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                        c
                    } else {
                        '_'
                    }
                })
                .collect();
            let cred_ref = format!("plex_server_{safe_id}");
            st.credentials
                .set(&cred_ref, access)
                .map_err(|e| e.to_string())?;
            cred_ref
        } else {
            credential_ref.clone()
        };
        out.push(PlexResourceDto {
            name: server.name,
            client_identifier: server.client_identifier,
            owned: server.owned,
            connections: server.connections,
            credential_ref: ref_for_server,
        });
    }
    Ok(out)
}

/// 登录 Jellyfin / Emby 并将 AccessToken 加密保存到系统钥匙串，返回凭据引用。
#[frb]
pub fn server_login(
    kind: String,
    address: String,
    username: String,
    password: String,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported server kind: {kind}"))?;
    if !matches!(parsed_kind, SourceKind::Jellyfin | SourceKind::Emby) {
        return Err(format!("unsupported server kind: {kind}"));
    }
    st.runtime
        .block_on(
            st.core
                .server_login(parsed_kind, &address, &username, &password),
        )
        .map_err(|e| e.to_string())
}

/// 添加媒体源（支持 local / smb / webdav / nfs / sftp）。
#[frb]
pub fn add_source(
    kind: String,
    name: String,
    address: String,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let id = st
        .runtime
        .block_on(st.core.add_source(SourceConfig {
            id: None,
            kind: parsed_kind,
            name,
            addresses: vec![address],
            root_path,
            credential_ref,
            options,
            enabled: true,
        }))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}

/// 添加媒体源（支持多地址故障转移，如局域网 + 外网/Tailscale）。
#[frb]
pub fn add_source_with_addresses(
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let cleaned_addresses: Vec<String> = addresses
        .into_iter()
        .map(|a| a.trim().to_string())
        .filter(|a| !a.is_empty())
        .collect();
    let id = st
        .runtime
        .block_on(st.core.add_source(SourceConfig {
            id: None,
            kind: parsed_kind,
            name,
            addresses: cleaned_addresses,
            root_path,
            credential_ref,
            options,
            enabled: true,
        }))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}

/// 修改已保存媒体源的配置并刷新其 VFS 连接缓存。
#[frb]
pub fn update_source(
    source_id: i64,
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let existing = st
        .runtime
        .block_on(st.core.library().get_source(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    let mut options = existing.config.options;
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    } else {
        options.remove("username");
    }
    let cleaned_addresses: Vec<String> = addresses
        .into_iter()
        .map(|a| a.trim().to_string())
        .filter(|a| !a.is_empty())
        .collect();
    st.runtime
        .block_on(st.core.update_source(SourceConfig {
            id: Some(SourceId(source_id)),
            kind: parsed_kind,
            name,
            addresses: cleaned_addresses,
            root_path,
            credential_ref,
            options,
            enabled: existing.config.enabled,
        }))
        .map_err(|e| e.to_string())
}

/// 试连媒体源（支持未保存配置与临时密码，20 秒超时）。
#[frb]
pub fn test_source(
    kind: String,
    address: String,
    root_path: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, root_path, username, credential_ref)?;
    st.runtime
        .block_on(st.core.test_source(config, password))
        .map_err(|e| e.to_string())
}

/// 列出服务器上的 SMB 共享 / NFS 导出（支持未保存配置与临时密码，20 秒超时）。
#[frb]
pub fn list_shares(
    kind: String,
    address: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<Vec<SourceShareDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, String::new(), username, credential_ref)?;
    let shares = st
        .runtime
        .block_on(st.core.list_shares(config, password))
        .map_err(|e| e.to_string())?;
    Ok(shares
        .into_iter()
        .map(|s| SourceShareDto {
            name: s.name,
            comment: s.comment,
        })
        .collect())
}

/// 浏览未保存媒体源指定目录下的子文件夹与视频文件（20 秒超时）。
#[frb]
pub fn browse_source(
    kind: String,
    address: String,
    path: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, String::new(), username, credential_ref)?;
    let listing = st
        .runtime
        .block_on(st.core.browse_source(config, &path, password))
        .map_err(|e| e.to_string())?;
    Ok(to_source_listing_dto(listing))
}

/// 浏览已保存媒体源的指定目录（复用 VFS 缓存并标注已入库状态）。
#[frb]
pub fn browse_saved_source(
    source_id: i64,
    path: String,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let listing = st
        .runtime
        .block_on(st.core.browse_saved_source(SourceId(source_id), &path))
        .map_err(|e| e.to_string())?;
    Ok(to_source_listing_dto(listing))
}

/// 删除媒体源。
#[frb]
pub fn delete_source(source_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_source(SourceId(source_id)))
        .map_err(|e| e.to_string())
}

/// 扫描指定媒体源并更新本地资料库。
#[frb]
pub fn scan_source(
    source_id: i64,
    probe_headers: bool,
) -> std::result::Result<ScanStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.scan_source(SourceId(source_id), probe_headers))
        .map_err(|e| e.to_string())?;
    Ok(ScanStatsDto {
        added: stats.added,
        updated: stats.updated,
    })
}

/// 获取「继续观看」列表。
#[frb]
pub fn list_continue_watching(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.library().list_continue_watching(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 按类型列出片库条目（`kind` 为空时返回全部顶层电影与剧集）。
#[frb]
pub fn list_media(
    kind: Option<String>,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = kind.as_deref().and_then(MediaKind::parse);
    let items = st
        .runtime
        .block_on(st.core.library().list_media(parsed_kind, limit, offset))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 获取影视详情（含分集、容器与轨道）。
#[frb]
pub fn get_media_detail(item_id: i64) -> std::result::Result<MediaDetailDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let detail = st
        .runtime
        .block_on(st.core.library().get_media_detail(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(MediaDetailDto {
        summary: to_media_dto(detail.summary),
        episodes: detail.episodes.into_iter().map(to_media_dto).collect(),
        container: detail.container,
        file_size: detail.file_size,
        streams: detail
            .streams
            .into_iter()
            .map(|s| MediaStreamDto {
                index: s.index,
                kind: s.kind.as_str().to_string(),
                codec: s.codec,
                language: s.language,
                title: s.title,
                width: s.width,
                height: s.height,
                channels: s.channels,
                is_default: s.is_default,
                is_forced: s.is_forced,
                is_external: s.is_external,
            })
            .collect(),
    })
}

/// 多语言全文搜索（拼音 / 简繁 / 假名 / 原名）。
#[frb]
pub fn search_media(query: String, limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.library().search_media(&query, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 解析播放目标（本机直传路径，网络源自动签发 `127.0.0.1` 回环 Range 代理 URL）。
#[frb]
pub fn resolve_playback(item_id: i64) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(st.core.resolve_playback(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 直接解析已保存媒体源中任意视频文件的播放目标（远端文件浏览器即时串流）。
#[frb]
pub fn resolve_remote_file_playback(
    source_id: i64,
    rel_path: String,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_remote_file_playback(SourceId(source_id), &rel_path),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 保存观影进度。
#[frb]
pub fn save_watch_progress(
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().save_watch_progress(WatchProgress {
            item_uid,
            position_ms,
            duration_ms,
            ..Default::default()
        }))
        .map_err(|e| e.to_string())
}

/// 切换收藏状态。
#[frb]
pub fn set_favorite(item_id: i64, favorite: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .library()
                .set_favorite(MediaItemId(item_id), favorite),
        )
        .map_err(|e| e.to_string())
}

/// 读取应用设置。
#[frb]
pub fn get_setting(key: String) -> std::result::Result<Option<String>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().get_setting(key))
        .map_err(|e| e.to_string())
}

/// 写入应用设置。
#[frb]
pub fn set_setting(key: String, value: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().set_setting(key, value))
        .map_err(|e| e.to_string())
}

/// 读取当前跨设备同步配置。
#[frb]
pub fn get_sync_config() -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.sync_config())
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}

/// 更新跨设备同步配置（NAS 媒体源或 HTTP 节点；令牌仅写入系统钥匙串）。
#[frb]
pub fn configure_sync(
    enabled: bool,
    channel: String,
    source_id: Option<i64>,
    http_url: Option<String>,
    http_token: Option<String>,
    clear_http_token: bool,
) -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.configure_sync(fira_core::SyncConfigureInput {
            enabled,
            channel,
            source_id,
            http_url,
            http_token,
            clear_http_token,
        }))
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}

/// 立即执行一轮跨设备同步（推送本机操作并拉取合并远端改动）。
#[frb]
pub fn sync_now() -> std::result::Result<SyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.sync_now())
        .map_err(|e| e.to_string())?;
    Ok(SyncReportDto {
        pushed: report.pushed,
        pulled: report.pulled,
        applied: report.applied,
        watch_progress: report.watch_progress,
        favorites: report.favorites,
        settings: report.settings,
    })
}

/// 查询刮削凭据配置状态（仅返回是否已配置，绝不回传密钥原文）。
#[frb]
pub fn get_enrich_config_status() -> std::result::Result<EnrichConfigStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st.core.enrich_config_status();
    Ok(EnrichConfigStatusDto {
        has_tmdb_key: status.has_tmdb_key,
        has_bangumi_token: status.has_bangumi_token,
    })
}

/// 写入或清除 TMDB API Key（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_tmdb_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_tmdb_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}

/// 写入或清除 Bangumi Token（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_bangumi_token(token: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_bangumi_token(token.as_deref())
        .map_err(|e| e.to_string())
}

/// 刮削单个影视条目元数据与海报。
#[frb]
pub fn enrich_media_item(item_id: i64) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_media_item(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}

/// 批量刮削片库中缺失元数据或海报的条目。
#[frb]
pub fn enrich_library(limit: u32) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_library(limit))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}

/// 列出待人工确认的刮削候选条目。
#[frb]
pub fn list_enrich_candidates(limit: u32) -> std::result::Result<Vec<EnrichCandidateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(
            st.core
                .library()
                .list_enrich_candidates(Some("pending"), limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| EnrichCandidateDto {
            id: c.id,
            media_item_id: c.media_item_id.0,
            media_title: c.media_title,
            media_kind: c.media_kind.as_str().to_string(),
            provider: c.provider,
            provider_id: c.provider_id,
            title: c.title,
            original_title: c.original_title,
            year: c.year,
            overview: c.overview,
            rating: c.rating,
            poster_url: c.poster_url,
            backdrop_url: c.backdrop_url,
            confidence: c.confidence,
            status: c.status,
        })
        .collect())
}

/// 确认采用或忽略某条待确认候选元数据。
#[frb]
pub fn resolve_enrich_candidate(
    candidate_id: i64,
    accept: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.resolve_enrich_candidate(candidate_id, accept))
        .map_err(|e| e.to_string())
}

/// 扫描局域网里的 Chromecast 与 DLNA 设备。
#[frb]
pub fn cast_discover(timeout_ms: u32) -> std::result::Result<Vec<CastDeviceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.cast_discover(timeout_ms))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_cast_device_dto).collect())
}

/// 把片库条目投放到 Chromecast / DLNA 设备。
#[frb]
pub fn cast_play(
    device: CastDeviceDto,
    item_id: i64,
    position_ms: u64,
) -> std::result::Result<CastPlaybackStateDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let device = from_cast_device_dto(device)?;
    let state = st
        .runtime
        .block_on(st.core.cast_play(device, MediaItemId(item_id), position_ms))
        .map_err(|e| e.to_string())?;
    Ok(to_cast_state_dto(state))
}

/// 暂停当前投放。
#[frb]
pub fn cast_pause() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_pause())
        .map_err(|e| e.to_string())
}

/// 恢复当前投放。
#[frb]
pub fn cast_resume() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_resume())
        .map_err(|e| e.to_string())
}

/// 投放进度跳转（毫秒）。
#[frb]
pub fn cast_seek(position_ms: u64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_seek(position_ms))
        .map_err(|e| e.to_string())
}

/// 设置投放设备音量（0..=1）。
#[frb]
pub fn cast_set_volume(volume: f32) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_set_volume(volume))
        .map_err(|e| e.to_string())
}

/// 停止投放。
#[frb]
pub fn cast_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_stop())
        .map_err(|e| e.to_string())
}

/// 查询当前投放状态（无投放返回 None）。
#[frb]
pub fn cast_status() -> std::result::Result<Option<CastPlaybackStateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.cast_status())
        .map_err(|e| e.to_string())?;
    Ok(status.map(to_cast_state_dto))
}

/// 启动 Connect（监听控制通道 + mDNS 广播/浏览）。重复调用返回已有端口。
#[frb]
pub fn connect_start() -> std::result::Result<u16, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .connect_start(fira_core::connect::ConnectStartOptions::default()),
        )
        .map_err(|e| e.to_string())
}

/// 停止 Connect 并断开所有连接。
#[frb]
pub fn connect_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_stop())
        .map_err(|e| e.to_string())
}

/// 读取 Connect 设置。
#[frb]
pub fn connect_settings() -> std::result::Result<ConnectSettingsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let settings = st
        .runtime
        .block_on(st.core.connect_settings())
        .map_err(|e| e.to_string())?;
    Ok(to_connect_settings_dto(&st.core, settings))
}

/// 修改 Connect 设置。
#[frb]
pub fn connect_set_settings(
    device_name: String,
    allow_control: bool,
) -> std::result::Result<ConnectSettingsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .connect_set_settings(fira_core::connect::ConnectSettings {
                    device_name,
                    allow_control,
                }),
        )
        .map_err(|e| e.to_string())?;
    let settings = st
        .runtime
        .block_on(st.core.connect_settings())
        .map_err(|e| e.to_string())?;
    Ok(to_connect_settings_dto(&st.core, settings))
}

/// 当前局域网内（含手动添加）的设备列表。
#[frb]
pub fn connect_devices() -> std::result::Result<Vec<ConnectDeviceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_devices()
        .into_iter()
        .map(to_connect_device_dto)
        .collect())
}

/// 手动按 IP:端口添加设备。
#[frb]
pub fn connect_add_device(
    host: String,
    port: u16,
) -> std::result::Result<ConnectDeviceDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let device = st
        .runtime
        .block_on(st.core.connect_add_device(host, port))
        .map_err(|e| e.to_string())?;
    Ok(to_connect_device_dto(device))
}

/// 发起配对；返回 true 表示对方屏幕上会显示 6 位配对码，需要调用 `connect_pair_confirm`。
#[frb]
pub fn connect_pair(device_id: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    let start = st
        .runtime
        .block_on(st.core.connect_pair(device_id))
        .map_err(|e| e.to_string())?;
    Ok(matches!(start, fira_core::connect::PairStart::NeedsCode))
}

/// 用 6 位配对码完成配对。
#[frb]
pub fn connect_pair_confirm(device_id: String, code: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_pair_confirm(device_id, code))
        .map_err(|e| e.to_string())
}

/// 取消等待中的配对。
#[frb]
pub fn connect_pair_cancel(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_pair_cancel(device_id))
        .map_err(|e| e.to_string())
}

/// 忘记已配对设备。
#[frb]
pub fn connect_forget(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_forget(device_id))
        .map_err(|e| e.to_string())
}

/// 断开与指定设备的控制连接（保留配对）。
#[frb]
pub fn connect_disconnect(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_disconnect(device_id))
        .map_err(|e| e.to_string())
}

/// 读取远端设备当前播放状态。
#[frb]
pub fn connect_remote_state(device_id: String) -> std::result::Result<RemoteStateDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let state = st
        .runtime
        .block_on(st.core.connect_remote_state(device_id))
        .map_err(|e| e.to_string())?;
    Ok(to_remote_state_dto(state))
}

/// 向远端设备发送播放控制动作。
#[frb]
pub fn connect_control(
    device_id: String,
    kind: String,
    position_ms: Option<u64>,
    volume: Option<f32>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let action = parse_control(&kind, position_ms, volume)?;
    st.runtime
        .block_on(st.core.connect_control(device_id, action))
        .map_err(|e| e.to_string())
}

/// 读取远端设备当前队列的一页。
#[frb]
pub fn connect_remote_queue(
    device_id: String,
    offset: u32,
    limit: u32,
) -> std::result::Result<Vec<MediaRefDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.connect_remote_queue(device_id, offset, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_ref_dto).collect())
}

/// 让远端设备播放指定片库条目。
#[frb]
pub fn connect_play_on(
    device_id: String,
    item_ids: Vec<i64>,
    start: u32,
    position_ms: u64,
    play: bool,
) -> std::result::Result<QueueReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let ids = item_ids.into_iter().map(MediaItemId).collect();
    let report = st
        .runtime
        .block_on(
            st.core
                .connect_play_on(device_id, ids, start, position_ms, play),
        )
        .map_err(|e| e.to_string())?;
    Ok(QueueReportDto {
        total: report.total,
        library: report.library,
        same_source: report.same_source,
        stream: report.stream,
        skipped: report.skipped,
    })
}

/// 被控端本机播放器上报当前播放状态与队列。
#[frb]
pub fn connect_report_state(report: ConnectPlaybackReportDto) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let state = parse_player_state(&report.state)?;
    let queue = report
        .queue
        .into_iter()
        .map(from_media_ref_dto)
        .collect::<std::result::Result<Vec<_>, _>>()?;
    st.core
        .connect_report_state(fira_core::connect::ConnectPlaybackReport {
            state,
            uid: report.uid,
            title: report.title,
            subtitle: report.subtitle,
            container: report.container,
            position_ms: report.position_ms,
            duration_ms: report.duration_ms,
            volume: report.volume,
            queue_index: report.queue_index,
            queue_len: report.queue_len,
            queue,
        });
    Ok(())
}

/// 取出并清空待处理的 Connect 事件。
#[frb]
pub fn connect_poll_events() -> std::result::Result<Vec<ConnectEventDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_poll_events()
        .into_iter()
        .map(to_connect_event_dto)
        .collect())
}

/// 取出并清空待执行的远端控制命令。
#[frb]
pub fn connect_poll_commands() -> std::result::Result<Vec<LocalCommandDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_poll_commands()
        .into_iter()
        .map(to_local_command_dto)
        .collect())
}

fn cast_kind_str(kind: fira_core::cast::CastKind) -> String {
    match kind {
        fira_core::cast::CastKind::Chromecast => "chromecast",
        fira_core::cast::CastKind::Dlna => "dlna",
    }
    .to_string()
}

fn parse_cast_kind(kind: &str) -> std::result::Result<fira_core::cast::CastKind, String> {
    match kind {
        "chromecast" => Ok(fira_core::cast::CastKind::Chromecast),
        "dlna" => Ok(fira_core::cast::CastKind::Dlna),
        other => Err(format!("unsupported cast kind: {other}")),
    }
}

fn to_cast_device_dto(d: fira_core::cast::CastDevice) -> CastDeviceDto {
    CastDeviceDto {
        id: d.id,
        name: d.name,
        model: d.model,
        kind: cast_kind_str(d.kind),
        host: d.host,
        port: d.port,
        location_url: d.location_url,
    }
}

fn from_cast_device_dto(
    d: CastDeviceDto,
) -> std::result::Result<fira_core::cast::CastDevice, String> {
    Ok(fira_core::cast::CastDevice {
        id: d.id,
        name: d.name,
        model: d.model,
        kind: parse_cast_kind(&d.kind)?,
        host: d.host,
        port: d.port,
        location_url: d.location_url,
    })
}

fn to_cast_state_dto(s: fira_core::cast::CastPlaybackState) -> CastPlaybackStateDto {
    CastPlaybackStateDto {
        device_id: s.device_id,
        device_name: s.device_name,
        kind: cast_kind_str(s.kind),
        is_playing: s.is_playing,
        position_ms: s.position_ms,
        duration_ms: s.duration_ms,
        volume: s.volume,
        item_id: s.item_id,
        item_uid: s.item_uid,
        title: s.title,
        subtitle: s.subtitle,
    }
}

fn player_state_str(state: fira_core::connect::PlayerState) -> String {
    match state {
        fira_core::connect::PlayerState::Idle => "idle",
        fira_core::connect::PlayerState::Playing => "playing",
        fira_core::connect::PlayerState::Paused => "paused",
        fira_core::connect::PlayerState::Buffering => "buffering",
    }
    .to_string()
}

fn parse_player_state(state: &str) -> std::result::Result<fira_core::connect::PlayerState, String> {
    match state {
        "idle" => Ok(fira_core::connect::PlayerState::Idle),
        "playing" => Ok(fira_core::connect::PlayerState::Playing),
        "paused" => Ok(fira_core::connect::PlayerState::Paused),
        "buffering" => Ok(fira_core::connect::PlayerState::Buffering),
        other => Err(format!("unknown player state: {other}")),
    }
}

fn to_connect_settings_dto(
    core: &FiraCore,
    s: fira_core::connect::ConnectSettings,
) -> ConnectSettingsDto {
    ConnectSettingsDto {
        device_id: core.connect_device_id(),
        device_name: s.device_name,
        allow_control: s.allow_control,
        port: core.connect_port(),
        started: core.connect_is_started(),
    }
}

fn to_connect_device_dto(d: fira_core::connect::ConnectDevice) -> ConnectDeviceDto {
    ConnectDeviceDto {
        device_id: d.device_id,
        name: d.name,
        platform: d.platform,
        host: d.host,
        port: d.port,
        paired: d.paired,
        connected: d.connected,
    }
}

fn to_remote_state_dto(s: fira_core::connect::RemoteState) -> RemoteStateDto {
    RemoteStateDto {
        state: player_state_str(s.state),
        media: s.media.map(|m| RemoteMediaInfoDto {
            uid: m.uid,
            title: m.title,
            subtitle: m.subtitle,
            container: m.container,
            duration_ms: m.duration_ms,
        }),
        position_ms: s.position_ms,
        duration_ms: s.duration_ms,
        volume: s.volume,
        queue_index: s.queue_index,
        queue_len: s.queue_len,
    }
}

fn to_media_ref_dto(m: fira_core::connect::MediaRef) -> MediaRefDto {
    MediaRefDto {
        uid: m.uid,
        title: m.title,
        subtitle: m.subtitle,
        container: m.container,
        duration_ms: m.duration_ms,
        stream_url: m.stream_url,
        files: m
            .files
            .into_iter()
            .map(|f| FileRefDto {
                kind: f.kind,
                addresses: f.addresses,
                path: f.path,
            })
            .collect(),
    }
}

fn from_media_ref_dto(m: MediaRefDto) -> std::result::Result<fira_core::connect::MediaRef, String> {
    Ok(fira_core::connect::MediaRef {
        uid: m.uid,
        title: m.title,
        subtitle: m.subtitle,
        container: m.container,
        duration_ms: m.duration_ms,
        stream_url: m.stream_url,
        files: m
            .files
            .into_iter()
            .map(|f| fira_core::connect::FileRef {
                kind: f.kind,
                addresses: f.addresses,
                path: f.path,
            })
            .collect(),
    })
}

fn parse_control(
    kind: &str,
    position_ms: Option<u64>,
    volume: Option<f32>,
) -> std::result::Result<fira_core::connect::Control, String> {
    use fira_core::connect::Control;
    match kind {
        "play" => Ok(Control::Play),
        "pause" => Ok(Control::Pause),
        "toggle" => Ok(Control::Toggle),
        "stop" => Ok(Control::Stop),
        "next" => Ok(Control::Next),
        "previous" => Ok(Control::Previous),
        "seek" => Ok(Control::Seek {
            position_ms: position_ms.unwrap_or(0),
        }),
        "volume" => Ok(Control::Volume {
            volume: volume.unwrap_or(1.0).clamp(0.0, 1.0),
        }),
        other => Err(format!("unsupported control action: {other}")),
    }
}

fn to_connect_event_dto(e: fira_core::connect::ConnectEvent) -> ConnectEventDto {
    use fira_core::connect::ConnectEvent as E;
    let mut dto = ConnectEventDto {
        kind: String::new(),
        devices: Vec::new(),
        peer_id: String::new(),
        peer_name: String::new(),
        code: String::new(),
        success: false,
        device_id: String::new(),
        state: None,
        reason: String::new(),
        names: Vec::new(),
    };
    match e {
        E::DevicesChanged { devices } => {
            dto.kind = "devices_changed".into();
            dto.devices = devices.into_iter().map(to_connect_device_dto).collect();
        }
        E::PairingCode {
            peer_id,
            peer_name,
            code,
        } => {
            dto.kind = "pairing_code".into();
            dto.peer_id = peer_id;
            dto.peer_name = peer_name;
            dto.code = code;
        }
        E::PairingFinished {
            peer_id,
            peer_name,
            success,
        } => {
            dto.kind = "pairing_finished".into();
            dto.peer_id = peer_id;
            dto.peer_name = peer_name;
            dto.success = success;
        }
        E::RemoteState { device_id, state } => {
            dto.kind = "remote_state".into();
            dto.device_id = device_id;
            dto.state = Some(to_remote_state_dto(state));
        }
        E::SessionClosed { device_id, reason } => {
            dto.kind = "session_closed".into();
            dto.device_id = device_id;
            dto.reason = reason;
        }
        E::ControllersChanged { names } => {
            dto.kind = "controllers_changed".into();
            dto.names = names;
        }
    }
    dto
}

fn to_local_command_dto(c: fira_core::connect::LocalCommand) -> LocalCommandDto {
    use fira_core::connect::LocalCommand as C;
    match c {
        C::Play => LocalCommandDto {
            kind: "play".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Pause => LocalCommandDto {
            kind: "pause".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Toggle => LocalCommandDto {
            kind: "toggle".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Stop => LocalCommandDto {
            kind: "stop".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Next => LocalCommandDto {
            kind: "next".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Previous => LocalCommandDto {
            kind: "previous".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Seek { position_ms } => LocalCommandDto {
            kind: "seek".into(),
            position_ms: Some(position_ms),
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Volume { volume } => LocalCommandDto {
            kind: "volume".into(),
            position_ms: None,
            volume: Some(volume),
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::PlayQueue {
            items,
            start,
            position_ms,
            play,
        } => LocalCommandDto {
            kind: "play_queue".into(),
            position_ms: Some(position_ms),
            volume: None,
            targets: items.into_iter().map(to_playback_target_dto).collect(),
            start: Some(start),
            play: Some(play),
        },
    }
}

fn build_temp_source_config(
    kind: &str,
    address: String,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<SourceConfig, String> {
    let parsed_kind =
        SourceKind::parse(kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    Ok(SourceConfig {
        id: None,
        kind: parsed_kind,
        name: String::new(),
        addresses: vec![address.trim().to_string()],
        root_path,
        credential_ref,
        options,
        enabled: true,
    })
}

fn to_source_listing_dto(listing: SourceListing) -> SourceListingDto {
    SourceListingDto {
        folders: listing.folders,
        video_files: listing.video_files,
        files: listing
            .files
            .into_iter()
            .map(|f| RemoteVideoEntryDto {
                name: f.name,
                path: f.path,
                size: f.size,
                mtime_ms: f.mtime_ms,
                imported: f.imported,
            })
            .collect(),
        imported_folders: listing.imported_folders,
    }
}

fn to_sync_config_dto(cfg: fira_core::SyncConfig) -> SyncConfigDto {
    SyncConfigDto {
        enabled: cfg.enabled,
        channel: cfg.channel,
        source_id: cfg.source_id,
        source_name: cfg.source_name,
        http_url: cfg.http_url,
        http_token_saved: cfg.http_token_saved,
        device_id: cfg.device_id,
        last_sync_at: cfg.last_sync_at,
        last_pushed: cfg.last_pushed,
        last_pulled: cfg.last_pulled,
        last_applied: cfg.last_applied,
        last_error: cfg.last_error,
    }
}

fn to_playback_target_dto(t: PlaybackTarget) -> PlaybackTargetDto {
    PlaybackTargetDto {
        item_id: t.item_id.0,
        item_uid: t.item_uid,
        title: t.title,
        subtitle: t.subtitle,
        uri: t.uri,
        via_proxy: t.via_proxy,
        container: t.container,
        size_bytes: t.size_bytes,
        resume_position_ms: t.resume_position_ms,
        duration_ms: t.duration_ms,
        external_subtitles: t
            .external_subtitles
            .into_iter()
            .map(|s| ExternalSubtitleDto {
                title: s.title,
                language: s.language,
                format: s.format,
                uri: s.uri,
            })
            .collect(),
    }
}

fn to_media_dto(m: MediaItemSummary) -> MediaItemDto {
    MediaItemDto {
        id: m.id.0,
        uid: m.uid.0,
        kind: m.kind.as_str().to_string(),
        parent_id: m.parent_id.map(|i| i.0),
        season_no: m.season_no,
        episode_no: m.episode_no,
        title: m.title,
        original_title: m.original_title,
        year: m.year,
        overview: m.overview,
        rating: m.rating,
        duration_ms: m.duration_ms,
        poster_path: m.poster_path,
        backdrop_path: m.backdrop_path,
        resolution_badge: m.resolution_badge,
        hdr_badge: m.hdr_badge,
        video_codec: m.video_codec,
        position_ms: m.position_ms,
        is_watched: m.is_watched,
        is_favorite: m.is_favorite,
        child_count: m.child_count,
    }
}
