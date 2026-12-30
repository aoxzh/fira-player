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
    pub scan_mode: String,
    pub allow_insecure_tls: bool,
    pub last_scanned_at: Option<i64>,
    pub last_scan_error: Option<String>,
}

/// 媒体源测速报告 DTO。
#[derive(Debug, Clone)]
pub struct SourceSpeedTestDto {
    pub source_id: i64,
    pub tested_path: String,
    pub bytes_read: u64,
    pub latency_ms: u64,
    pub elapsed_ms: u64,
    pub mbps: f64,
    pub mb_per_sec: f64,
}

/// Trakt 双向观影历史同步报告 DTO。
#[derive(Debug, Clone)]
pub struct TraktSyncReportDto {
    pub pulled: u32,
    pub matched: u32,
    pub updated: u32,
}

/// Trakt `/sync/playback` 单条暂停续播条目 DTO。
#[derive(Debug, Clone)]
pub struct TraktPlaybackItemDto {
    pub id: u64,
    pub progress: f32,
    pub paused_at: String,
    pub title: String,
    pub year: Option<i32>,
    pub tmdb_id: Option<u64>,
    pub imdb_id: Option<String>,
    pub season: Option<u32>,
    pub episode: Option<u32>,
}

/// Trakt `/sync/playback` 续播进度同步报告 DTO。
#[derive(Debug, Clone)]
pub struct TraktPlaybackSyncReportDto {
    pub pulled: u32,
    pub matched: u32,
    pub updated: u32,
    pub skipped: u32,
}

/// 家庭用户档案 DTO（永不暴露 `pin_hash`）。
#[derive(Debug, Clone)]
pub struct UserProfileDto {
    pub id: i64,
    pub uid: String,
    pub name: String,
    pub avatar_color: String,
    pub is_kids: bool,
    pub max_rating: Option<String>,
    pub has_pin: bool,
    pub created_at: i64,
    pub updated_at: i64,
}

/// 分档案观影进度 DTO。
#[derive(Debug, Clone)]
pub struct ProfileWatchProgressDto {
    pub profile_id: i64,
    pub media_uid: String,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub is_watched: bool,
    pub play_count: u32,
    pub last_played_at: i64,
}

/// 手动元数据覆盖与外部 ID 绑定 DTO（用于编辑片名/年份/简介/评分与 TMDB/Bangumi/IMDb 绑定）。
#[derive(Debug, Clone)]
pub struct ManualMetadataOverrideDto {
    pub title: Option<String>,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub tmdb_id: Option<i64>,
    pub clear_tmdb_id: bool,
    pub bangumi_id: Option<i64>,
    pub clear_bangumi_id: bool,
    pub imdb_id: Option<String>,
    pub clear_imdb_id: bool,
    pub overlay_json: Option<String>,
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
    pub dolby_vision_profile: Option<u8>,
    pub dolby_vision_compat_id: Option<u8>,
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

/// 实时只读检索返回的单个刮削候选 DTO（TMM/fnOS Fix Match）。
#[derive(Debug, Clone)]
pub struct SearchEnrichCandidateDto {
    pub provider: String,
    pub provider_id: String,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub confidence: f32,
}

/// 手动应用选中刮削候选的回写结果 DTO。
#[derive(Debug, Clone)]
pub struct ApplyEnrichResultDto {
    pub item_id: i64,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub episodes_updated: u32,
    pub nfo_written: bool,
    pub nfo_path: Option<String>,
}

/// 影片识别工作台（Match Workbench）条目 DTO。
#[derive(Debug, Clone)]
pub struct MatchWorkbenchItemDto {
    pub item_id: i64,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub poster_path: Option<String>,
    pub source_id: Option<i64>,
    pub source_name: Option<String>,
    pub file_path: Option<String>,
    pub status: String,
    pub parsed_title_guess: String,
    pub parsed_secondary_title: Option<String>,
    pub parsed_year_guess: Option<i32>,
    pub parsed_season: Option<u32>,
    pub parsed_episode: Option<u32>,
    pub parse_confidence: f32,
    pub top_candidate: Option<EnrichCandidateDto>,
}

/// 批量一键智能刮削未识别条目的汇总结果 DTO。
#[derive(Debug, Clone)]
pub struct BatchScrapeResultDto {
    pub processed: u32,
    pub auto_applied: u32,
    pub pending_review: u32,
    pub no_match: u32,
    pub nfo_written: u32,
}

/// 单个条目 TMM `.nfo` + 侧车艺术图导出报告 DTO。
#[derive(Debug, Clone)]
pub struct NfoBundleReportDto {
    pub main_nfo_path: String,
    pub main_outcome: String,
    pub episodes_written: u32,
    pub episodes_skipped: u32,
    pub artwork_written: u32,
    pub artwork_skipped: u32,
}

/// 批量 TMM `.nfo` 导出报告 DTO。
#[derive(Debug, Clone)]
pub struct BatchNfoExportReportDto {
    pub written: u32,
    pub skipped: u32,
    pub failed: u32,
    pub episodes_written: u32,
    pub artwork_written: u32,
    pub errors: Vec<String>,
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

/// 初始化核心（幂等）：打开 SQLite、初始化持久化轮转文件日志器、启动本机 `127.0.0.1` 回环 Range 代理。
#[frb]
pub fn init_core(data_dir: String) -> std::result::Result<u16, String> {
    if let Some(existing) = STATE.get() {
        return Ok(existing.core.proxy().local_addr().port());
    }
    let dir = PathBuf::from(&data_dir);
    let _ = std::fs::create_dir_all(&dir);
    let log_dir = crate::logger::init_file_logger(&dir);
    let creds = Arc::new(FileCredentials::open(&dir));
    let creds_store: Arc<dyn CredentialStore> = creds.clone();

    let runtime = crate::build_core_runtime().map_err(|e| e.to_string())?;

    let core = runtime
        .block_on(FiraCore::open(&dir, Some(creds_store)))
        .map_err(|e| e.to_string())?;
    let port = core.proxy().local_addr().port();

    tracing::info!(
        target: "fira_bridge",
        port,
        log_dir = %log_dir.display(),
        "FiraCore initialized"
    );

    let _ = STATE.set(Arc::new(AppState {
        runtime,
        core,
        credentials: creds,
    }));
    Ok(port)
}

/// 返回持久化核心诊断日志目录路径（`<data_dir>/logs`，含 `fira-core.log`）。
#[frb]
pub fn get_log_dir() -> std::result::Result<String, String> {
    if let Some(dir) = crate::logger::current_log_dir() {
        return Ok(dir.to_string_lossy().to_string());
    }
    Err("FiraCore is not initialized; call init_core first".to_string())
}

/// 本机自动发现的常见媒体文件夹 DTO（VLC 风格零配置扫描）。
#[derive(Debug, Clone)]
pub struct LocalMediaFolderDto {
    pub path: String,
    pub label: String,
    pub video_count: u32,
}

/// 自动发现当前设备上的常见视频目录（`Videos` / `Movies` / `Downloads` / Android 媒体目录）
/// 并返回有界快速统计的视频数量（深度 ≤ 2，耗时 < 200ms）。
#[frb]
pub fn discover_local_media_folders() -> std::result::Result<Vec<LocalMediaFolderDto>, String> {
    let folders = fira_core::local_discovery::discover_local_media_folders();
    Ok(folders
        .into_iter()
        .map(|f| LocalMediaFolderDto {
            path: f.path,
            label: f.label,
            video_count: f.video_count,
        })
        .collect())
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

/// 暂停指定离线下载任务（保留 `.part` 断点文件并标记为 `"paused"`）。
#[frb]
pub fn offline_pause(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_pause(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_offline_dto(rec))
}

/// 恢复已暂停的离线下载任务（校验 Wi-Fi-only 后从 `.part` 断点续传）。
#[frb]
pub fn offline_resume(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_resume(MediaItemId(item_id)))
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

/// 按类型列出库健康问题（missing_poster / unmatched_metadata / missing_file / optical_disc）。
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
        "optical_disc" | "bdmv" | "disc" => fira_core::HealthIssueKind::OpticalDisc,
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
                fira_core::HealthIssueKind::OpticalDisc => "optical_disc",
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
                    connection_type: if away && metered {
                        fira_core::NetworkConnectionType::Cellular
                    } else if current_ssid.is_some() {
                        fira_core::NetworkConnectionType::Wifi
                    } else {
                        fira_core::NetworkConnectionType::Unknown
                    },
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
        .map(|r| {
            let scan_mode = r.config.scan_mode().as_str().to_string();
            let allow_insecure_tls = r.config.allow_insecure_tls();
            SourceDto {
                id: r.config.id.map(|i| i.0).unwrap_or(0),
                kind: r.config.kind.as_str().to_string(),
                name: r.config.name,
                addresses: r.config.addresses,
                root_path: r.config.root_path,
                username: r.config.options.get("username").cloned(),
                credential_ref: r.config.credential_ref,
                enabled: r.config.enabled,
                scan_mode,
                allow_insecure_tls,
                last_scanned_at: r.last_scanned_at,
                last_scan_error: r.last_scan_error,
            }
        })
        .collect())
}

/// 设置指定媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`）。
#[frb]
pub fn set_source_scan_mode(source_id: i64, scan_mode: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = SourceScanMode::parse(&scan_mode).ok_or_else(|| {
        format!("unsupported scan_mode '{scan_mode}' (expected all|selected|on_demand|direct)")
    })?;
    st.runtime
        .block_on(st.core.set_source_scan_mode(SourceId(source_id), parsed))
        .map_err(|e| e.to_string())
}

/// 读取指定媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`）。
#[frb]
pub fn get_source_scan_mode(source_id: i64) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let mode = st
        .runtime
        .block_on(st.core.get_source_scan_mode(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    Ok(mode.as_str().to_string())
}

/// 对指定媒体源执行内置顺序读取测速（默认 8 MiB，上限 32 MiB）。
#[frb]
pub fn benchmark_source_speed(
    source_id: i64,
    sample_bytes: Option<u64>,
) -> std::result::Result<SourceSpeedTestDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(
            st.core
                .benchmark_source_speed(SourceId(source_id), sample_bytes),
        )
        .map_err(|e| e.to_string())?;
    Ok(SourceSpeedTestDto {
        source_id: report.source_id.0,
        tested_path: report.tested_path,
        bytes_read: report.bytes_read,
        latency_ms: report.latency_ms,
        elapsed_ms: report.elapsed_ms,
        mbps: report.mbps,
        mb_per_sec: report.mb_per_sec,
    })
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported server kind: {kind}"))?;
    if !matches!(parsed_kind, SourceKind::Jellyfin | SourceKind::Emby) {
        return Err(format!("unsupported server kind: {kind}"));
    }
    st.runtime
        .block_on(st.core.server_login_with_tls(
            parsed_kind,
            &address,
            &username,
            &password,
            allow_insecure_tls.unwrap_or(false),
        ))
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let mut config = SourceConfig {
        id: None,
        kind: parsed_kind,
        name,
        addresses: vec![address],
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(allow_insecure_tls.unwrap_or(false));
    let id = st
        .runtime
        .block_on(st.core.add_source(config))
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
    allow_insecure_tls: Option<bool>,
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
    let mut config = SourceConfig {
        id: None,
        kind: parsed_kind,
        name,
        addresses: cleaned_addresses,
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(allow_insecure_tls.unwrap_or(false));
    let id = st
        .runtime
        .block_on(st.core.add_source(config))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}

/// 修改已保存媒体源的配置并刷新其 VFS 连接缓存。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn update_source(
    source_id: i64,
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let existing = st
        .runtime
        .block_on(st.core.library().get_source(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    let effective_insecure_tls =
        allow_insecure_tls.unwrap_or_else(|| existing.config.allow_insecure_tls());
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
    let mut config = SourceConfig {
        id: Some(SourceId(source_id)),
        kind: parsed_kind,
        name,
        addresses: cleaned_addresses,
        root_path,
        credential_ref,
        options,
        enabled: existing.config.enabled,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(effective_insecure_tls);
    st.runtime
        .block_on(st.core.update_source(config))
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(
        &kind,
        address,
        root_path,
        username,
        credential_ref,
        allow_insecure_tls.unwrap_or(false),
    )?;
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
    let config = build_temp_source_config(
        &kind,
        address,
        String::new(),
        username,
        credential_ref,
        false,
    )?;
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(
        &kind,
        address,
        String::new(),
        username,
        credential_ref,
        allow_insecure_tls.unwrap_or(false),
    )?;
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

/// 获取「继续观看」列表（自动按当前激活家庭档案隔离与分级过滤）。
#[frb]
pub fn list_continue_watching(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_continue_watching(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 获取 Jellyfin 风格的「接下来观看（Next Up）」下一集正片列表。
#[frb]
pub fn list_next_up_episodes(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_next_up_episodes(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 获取 Jellyfin 风格的「更多类似内容（More Like This）」本地相似影视推荐。
#[frb]
pub fn list_similar_items(
    item_id: i64,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_similar_items(MediaItemId(item_id), limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」，并写入 HLC 跨设备同步操作。
#[frb]
pub fn mark_series_or_season_watched(
    series_id: i64,
    season_no: Option<i32>,
    watched: bool,
) -> std::result::Result<u32, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .mark_series_or_season_watched(MediaItemId(series_id), season_no, watched),
        )
        .map_err(|e| e.to_string())
}

/// 显式切换单个条目（电影、单集或整剧）的已看/未看状态（可靠取消已看并清零断点）。
#[frb]
pub fn set_item_watched(item_id: i64, watched: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_item_watched(MediaItemId(item_id), watched))
        .map_err(|e| e.to_string())
}

/// 显式切换剧集指定季全部单集的已看/未看状态，返回更新分集数。
#[frb]
pub fn set_season_watched(
    series_id: i64,
    season_number: i32,
    watched: bool,
) -> std::result::Result<u32, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .set_season_watched(MediaItemId(series_id), season_number, watched),
        )
        .map_err(|e| e.to_string())
}

/// 手动覆盖单部影视条目的元数据（标题/原名/年份/简介/评分/外部 ID 与 overlay_json）并写入跨设备同步队列。
#[frb]
pub fn apply_manual_metadata_override(
    item_id: i64,
    override_data: ManualMetadataOverrideDto,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let overlay_json = match override_data.overlay_json {
        Some(raw) if !raw.trim().is_empty() => Some(
            serde_json::from_str::<serde_json::Value>(&raw)
                .map_err(|e| format!("invalid overlay_json: {e}"))?,
        ),
        _ => None,
    };
    let payload = fira_core::ManualMetadataOverride {
        title: override_data.title,
        original_title: override_data.original_title,
        year: override_data.year,
        overview: override_data.overview,
        rating: override_data.rating,
        tmdb_id: if override_data.clear_tmdb_id {
            Some(None)
        } else {
            override_data.tmdb_id.map(Some)
        },
        bangumi_id: if override_data.clear_bangumi_id {
            Some(None)
        } else {
            override_data.bangumi_id.map(Some)
        },
        imdb_id: if override_data.clear_imdb_id {
            Some(None)
        } else {
            override_data.imdb_id.map(Some)
        },
        overlay_json,
    };
    st.runtime
        .block_on(
            st.core
                .set_manual_metadata_override(MediaItemId(item_id), payload),
        )
        .map_err(|e| e.to_string())
}

/// 进度条悬停预览单帧 DTO（`.bif` 单帧 JPEG 字节或 WebVTT 雪碧图裁剪坐标）。
#[derive(Debug, Clone)]
pub struct TrickplayFrameDto {
    /// 来源类型：`"bif"` 或 `"sprite"`。
    pub kind: String,
    /// 命中帧的时间戳（毫秒）。
    pub timestamp_ms: u64,
    /// BIF 模式下的单帧 JPEG 字节（雪碧图模式下为 `None`）。
    pub jpeg_bytes: Option<Vec<u8>>,
    /// 雪碧图模式下的图片 URL（BIF 模式下为 `None`）。
    pub image_url: Option<String>,
    /// 雪碧图裁剪起点 X（像素）。
    pub x: u32,
    /// 雪碧图裁剪起点 Y（像素）。
    pub y: u32,
    /// 雪碧图裁剪宽度（像素）。
    pub w: u32,
    /// 雪碧图裁剪高度（像素）。
    pub h: u32,
}

/// 查询指定影片在 `position_ms` 处的进度条缩略图预览帧（支持 `.bif` 与 WebVTT 雪碧图）。
#[frb]
pub fn get_trickplay_frame_for_item(
    item_id: i64,
    position_ms: u64,
) -> std::result::Result<Option<TrickplayFrameDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let frame = st
        .runtime
        .block_on(
            st.core
                .get_trickplay_frame_for_item(MediaItemId(item_id), position_ms),
        )
        .map_err(|e| e.to_string())?;
    Ok(frame.map(|f| TrickplayFrameDto {
        kind: f.kind,
        timestamp_ms: f.timestamp_ms,
        jpeg_bytes: f.jpeg_bytes,
        image_url: f.image_url,
        x: f.x,
        y: f.y,
        w: f.w,
        h: f.h,
    }))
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
        .block_on(st.core.get_media_detail(MediaItemId(item_id)))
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

/// 多语言全文搜索（拼音 / 简繁 / 假名 / 原名），自动按当前激活家庭档案执行内容分级过滤。
#[frb]
pub fn search_media(query: String, limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.search_media(&query, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 按指定家庭档案执行多语言全文搜索（在分页/LIMIT 前强制执行儿童模式与内容分级规则）。
#[frb]
pub fn search_media_for_profile(
    profile_id: i64,
    query: String,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.search_media_for_profile(profile_id, &query, limit))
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

/// 按指定家庭档案解析播放目标（遵守内容分级门禁，并读取该档案的独立续播位置）。
#[frb]
pub fn resolve_playback_for_profile(
    item_id: i64,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_playback_for_profile(MediaItemId(item_id), profile_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 为指定影视条目的特定文件版本（`file_id`）解析完整播放目标（含完整路径/代理 URL 与外挂字幕）。
#[frb]
pub fn resolve_playback_for_file(
    item_id: i64,
    file_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_playback_for_file(MediaItemId(item_id), file_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 按指定家庭档案为特定文件版本（`file_id`）解析完整播放目标。
#[frb]
pub fn resolve_playback_for_file_and_profile(
    item_id: i64,
    file_id: i64,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(st.core.resolve_playback_for_file_and_profile(
            MediaItemId(item_id),
            file_id,
            profile_id,
        ))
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

/// 保存观影进度（自动路由至当前激活家庭档案）。
#[frb]
pub fn save_watch_progress(
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.save_watch_progress(WatchProgress {
            item_uid,
            position_ms,
            duration_ms,
            ..Default::default()
        }))
        .map_err(|e| e.to_string())
}

/// 按显式捕获的家庭档案 ID 保存观影进度（避免播放途中切换档案时写错归属）。
#[frb]
pub fn save_watch_progress_for_profile(
    profile_id: i64,
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.save_watch_progress_for_profile(
            Some(profile_id),
            WatchProgress {
                item_uid,
                position_ms,
                duration_ms,
                ..Default::default()
            },
        ))
        .map_err(|e| e.to_string())
}

/// 清除单个条目的「继续观看」未看完续播断点（不将其标记为已看）。
#[frb]
pub fn clear_watch_progress(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.clear_watch_progress(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}

/// 切换收藏状态。
#[frb]
pub fn set_favorite(item_id: i64, favorite: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_favorite(MediaItemId(item_id), favorite))
        .map_err(|e| e.to_string())
}

/// 读取应用设置。
#[frb]
pub fn get_setting(key: String) -> std::result::Result<Option<String>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.get_setting(key))
        .map_err(|e| e.to_string())
}

/// 写入应用设置（同时支持内部维护命令路由）。
#[frb]
pub fn set_setting(key: String, value: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_setting(key, value))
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

/// 实时只读多提供方刮削候选搜索（不修改数据库，供 Fix Match 界面实时挑选）。
#[frb]
pub fn search_enrich_candidates(
    query: String,
    year: Option<i32>,
    kind: String,
    provider: Option<String>,
    limit: u32,
) -> std::result::Result<Vec<SearchEnrichCandidateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = MediaKind::parse(&kind).unwrap_or(MediaKind::Movie);
    let hits = st
        .runtime
        .block_on(st.core.search_enrich_candidates(
            &query,
            year,
            parsed_kind,
            provider.as_deref(),
            limit,
        ))
        .map_err(|e| e.to_string())?;
    Ok(hits
        .into_iter()
        .map(|c| SearchEnrichCandidateDto {
            provider: c.provider,
            provider_id: c.provider_id,
            media_kind: c.media_kind.as_str().to_string(),
            title: c.title,
            original_title: c.original_title,
            year: c.year,
            overview: c.overview,
            rating: c.rating,
            poster_url: c.poster_url,
            backdrop_url: c.backdrop_url,
            confidence: c.confidence,
        })
        .collect())
}

/// 手动将用户选中的外部提供方候选绑定至影视条目（支持 Movie <-> Series 重分类、全季分集匹配与 `.nfo` 导出）。
#[frb]
pub fn apply_enrich_candidate(
    item_id: i64,
    provider: String,
    external_id: String,
    target_kind: Option<String>,
    apply_to_series: bool,
    write_nfo: bool,
) -> std::result::Result<ApplyEnrichResultDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_target_kind = target_kind
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .and_then(MediaKind::parse);
    let res = st
        .runtime
        .block_on(st.core.apply_enrich_candidate(
            MediaItemId(item_id),
            &provider,
            &external_id,
            parsed_target_kind,
            apply_to_series,
            write_nfo,
        ))
        .map_err(|e| e.to_string())?;
    Ok(ApplyEnrichResultDto {
        item_id: res.item_id.0,
        media_kind: res.media_kind.as_str().to_string(),
        title: res.title,
        original_title: res.original_title,
        year: res.year,
        episodes_updated: res.episodes_updated,
        nfo_written: res.nfo_written,
        nfo_path: res.nfo_path,
    })
}

/// 列出未识别、待确认或缺失海报的影视条目，并附带 `smart_parser` 实时预测（供 Match Workbench 使用）。
#[frb]
pub fn list_unmatched_or_low_confidence_items(
    source_id: Option<i64>,
    filter: String,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MatchWorkbenchItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_unmatched_or_low_confidence_items(
            source_id.map(SourceId),
            &filter,
            limit,
            offset,
        ))
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|item| MatchWorkbenchItemDto {
            item_id: item.item_id.0,
            media_kind: item.media_kind.as_str().to_string(),
            title: item.title,
            original_title: item.original_title,
            year: item.year,
            poster_path: item.poster_path,
            source_id: item.source_id.map(|s| s.0),
            source_name: item.source_name,
            file_path: item.file_path,
            status: item.status,
            parsed_title_guess: item.parsed_title_guess,
            parsed_secondary_title: item.parsed_secondary_title,
            parsed_year_guess: item.parsed_year_guess,
            parsed_season: item.parsed_season,
            parsed_episode: item.parsed_episode,
            parse_confidence: item.parse_confidence,
            top_candidate: item.top_candidate.map(|c| EnrichCandidateDto {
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
            }),
        })
        .collect())
}

/// 一键批量智能刮削未识别条目（自动重解析原始 NAS/网盘路径，可选同步写出 TMM `.nfo`）。
#[frb]
pub fn batch_auto_scrape_unmatched(
    source_id: Option<i64>,
    write_nfo: bool,
    limit: u32,
) -> std::result::Result<BatchScrapeResultDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let res = st
        .runtime
        .block_on(
            st.core
                .batch_auto_scrape_unmatched(source_id.map(SourceId), write_nfo, limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(BatchScrapeResultDto {
        processed: res.processed,
        auto_applied: res.auto_applied,
        pending_review: res.pending_review,
        no_match: res.no_match,
        nfo_written: res.nfo_written,
    })
}

/// 导出单个条目的 TMM/Kodi/fnOS 兼容 `.nfo` 完整包（主 NFO + 可选全集 NFO + 可选侧车 `poster.jpg`/`fanart.jpg`）。
#[frb]
pub fn write_nfo_bundle_for_item(
    item_id: i64,
    overwrite: bool,
    include_episodes: bool,
    include_artwork: bool,
) -> std::result::Result<NfoBundleReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rep = st
        .runtime
        .block_on(st.core.write_nfo_bundle_for_item(
            MediaItemId(item_id),
            overwrite,
            include_episodes,
            include_artwork,
        ))
        .map_err(|e| e.to_string())?;
    Ok(NfoBundleReportDto {
        main_nfo_path: rep.main_nfo_path,
        main_outcome: match rep.main_outcome {
            fira_scanner::NfoWriteOutcome::Written => "written".to_string(),
            fira_scanner::NfoWriteOutcome::SkippedExisting => "skipped_existing".to_string(),
        },
        episodes_written: rep.episodes_written,
        episodes_skipped: rep.episodes_skipped,
        artwork_written: rep.artwork_written,
        artwork_skipped: rep.artwork_skipped,
    })
}

/// 批量导出 TMM `.nfo` 与侧车艺术图（`item_ids` 为空时按 `source_id` 或全库导出）。
#[frb]
pub fn batch_write_nfo(
    item_ids: Vec<i64>,
    source_id: Option<i64>,
    overwrite: bool,
    include_episodes: bool,
    include_artwork: bool,
) -> std::result::Result<BatchNfoExportReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let ids = item_ids.into_iter().map(MediaItemId).collect();
    let rep = st
        .runtime
        .block_on(st.core.batch_write_nfo(
            ids,
            source_id.map(SourceId),
            overwrite,
            include_episodes,
            include_artwork,
        ))
        .map_err(|e| e.to_string())?;
    Ok(BatchNfoExportReportDto {
        written: rep.written,
        skipped: rep.skipped,
        failed: rep.failed,
        episodes_written: rep.episodes_written,
        artwork_written: rep.artwork_written,
        errors: rep.errors,
    })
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
    if let Some(text) = kind.strip_prefix("text:") {
        return Ok(Control::SendText {
            text: text.to_string(),
        });
    }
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
        "seek_forward" => {
            let ms = position_ms.unwrap_or(10_000).min(86_400_000);
            Ok(Control::SeekRelative {
                delta_ms: i64::try_from(ms).unwrap_or(10_000),
            })
        }
        "seek_backward" => {
            let ms = position_ms.unwrap_or(10_000).min(86_400_000);
            Ok(Control::SeekRelative {
                delta_ms: -i64::try_from(ms).unwrap_or(10_000),
            })
        }
        "seek_relative" => {
            let delta_ms = if let Some(sec) = volume {
                (f64::from(sec) * 1000.0).round() as i64
            } else {
                let ms = position_ms.unwrap_or(0).min(86_400_000);
                i64::try_from(ms).unwrap_or(0)
            };
            Ok(Control::SeekRelative {
                delta_ms: delta_ms.clamp(-86_400_000, 86_400_000),
            })
        }
        "volume" => Ok(Control::Volume {
            volume: volume.unwrap_or(1.0).clamp(0.0, 1.0),
        }),
        "toggle_mute" => Ok(Control::ToggleMute),
        "toggle_fullscreen" => Ok(Control::ToggleFullscreen),
        "cycle_audio" => Ok(Control::CycleAudio),
        "cycle_subtitle" => Ok(Control::CycleSubtitle),
        "set_speed" => Ok(Control::SetSpeed {
            speed: volume.unwrap_or(1.0).clamp(0.25, 4.0),
        }),
        "dpad_up" => Ok(Control::DpadUp),
        "dpad_down" => Ok(Control::DpadDown),
        "dpad_left" => Ok(Control::DpadLeft),
        "dpad_right" => Ok(Control::DpadRight),
        "dpad_select" => Ok(Control::DpadSelect),
        "back" => Ok(Control::Back),
        "menu" => Ok(Control::Menu),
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
        C::SeekRelative { delta_ms } => LocalCommandDto {
            kind: "seek_relative".into(),
            position_ms: Some(delta_ms.unsigned_abs()),
            volume: Some((delta_ms as f64 / 1000.0) as f32),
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
        C::ToggleMute => LocalCommandDto {
            kind: "toggle_mute".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::ToggleFullscreen => LocalCommandDto {
            kind: "toggle_fullscreen".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::CycleAudio => LocalCommandDto {
            kind: "cycle_audio".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::CycleSubtitle => LocalCommandDto {
            kind: "cycle_subtitle".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::SetSpeed { speed } => LocalCommandDto {
            kind: "set_speed".into(),
            position_ms: None,
            volume: Some(speed),
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadUp => LocalCommandDto {
            kind: "dpad_up".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadDown => LocalCommandDto {
            kind: "dpad_down".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadLeft => LocalCommandDto {
            kind: "dpad_left".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadRight => LocalCommandDto {
            kind: "dpad_right".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadSelect => LocalCommandDto {
            kind: "dpad_select".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Back => LocalCommandDto {
            kind: "back".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Menu => LocalCommandDto {
            kind: "menu".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::SendText { text } => LocalCommandDto {
            kind: format!("text:{text}"),
            position_ms: None,
            volume: None,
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
    allow_insecure_tls: bool,
) -> std::result::Result<SourceConfig, String> {
    let parsed_kind =
        SourceKind::parse(kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let mut cfg = SourceConfig {
        id: None,
        kind: parsed_kind,
        name: String::new(),
        addresses: vec![address.trim().to_string()],
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    cfg.set_allow_insecure_tls(allow_insecure_tls);
    Ok(cfg)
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
        dolby_vision_profile: t.dolby_vision_profile,
        dolby_vision_compat_id: t.dolby_vision_compat_id,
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

// ---------------------------------------------------------------------------
// PRD Phase 2/3 Extended Bridge DTOs & APIs (ENR-03/05/06/07/08, LIB-06/08,
// SRC-07/09, OFF-02, Plugin Store Channel)
// ---------------------------------------------------------------------------

/// 在线字幕检索候选 DTO（ENR-05）。
#[derive(Debug, Clone)]
pub struct OnlineSubtitleResultDto {
    pub provider: String,
    pub id: String,
    pub file_id: String,
    pub file_name: String,
    pub language: String,
    pub format: String,
    pub rating: Option<f32>,
    pub download_count: u64,
    pub hearing_impaired: bool,
    pub release: Option<String>,
    pub fps: Option<f32>,
    pub moviehash_match: bool,
    pub from_trusted: bool,
}

/// 在线字幕下载结果 DTO（ENR-05）。
#[derive(Debug, Clone)]
pub struct OnlineSubtitleDownloadDto {
    pub provider: String,
    pub file_id: String,
    pub file_name: String,
    pub format: String,
    pub content_utf8: String,
    pub remaining_downloads: Option<u64>,
    pub saved_path: Option<String>,
}

/// AI 双语字幕翻译请求 DTO（ENR-06）。
#[derive(Debug, Clone)]
pub struct BilingualTranslationRequestDto {
    pub source_content: String,
    pub format_hint: Option<String>,
    pub focus_time_ms: u64,
    /// `"bilingual_translated_top"` | `"bilingual_original_top"` | `"translated_only"`。
    pub mode: String,
    pub secondary_style_tag: Option<String>,
    pub base_url: String,
    pub api_key: Option<String>,
    pub model: String,
    pub target_lang: String,
    pub batch_size: Option<u32>,
    pub concurrency: Option<u32>,
}

/// AI 双语字幕翻译结果 DTO（ENR-06）。
#[derive(Debug, Clone)]
pub struct BilingualTranslationResultDto {
    pub content: String,
    pub format: String,
    pub source_hash: String,
    pub target_lang: String,
    pub provider: String,
    pub from_cache: bool,
}

/// 单条弹幕 DTO（ENR-07）。
#[derive(Debug, Clone)]
pub struct DanmakuCommentDto {
    pub time_sec: f64,
    /// `"scroll"` | `"top"` | `"bottom"`。
    pub mode: String,
    pub color_rgb: u32,
    pub text: String,
    pub source: String,
}

/// 弹幕拉取结果 DTO（ENR-07）。
#[derive(Debug, Clone)]
pub struct DanmakuFetchResultDto {
    pub comments: Vec<DanmakuCommentDto>,
    pub source: String,
    pub matched_episode_id: Option<u64>,
    pub shift_sec: f64,
}

/// NFO 侧车写回报告 DTO（ENR-03）。
#[derive(Debug, Clone)]
pub struct NfoWriteReportDto {
    pub path: String,
    /// `"written"` | `"skipped_existing"`。
    pub outcome: String,
}

/// 片头/片尾/前情提要/预告跳过区间 DTO（ENR-08）。
#[derive(Debug, Clone)]
pub struct IntroSegmentDto {
    pub id: i64,
    pub item_stable_id: String,
    /// `"intro"` | `"outro"` | `"recap"` | `"preview"`。
    pub kind: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub source: String,
    pub confidence: f32,
    pub updated_at: i64,
}

/// 单部影片演职员条目 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct ItemCreditDto {
    pub person_id: i64,
    pub name: String,
    pub original_name: Option<String>,
    pub tmdb_id: Option<i64>,
    pub profile_image_path: Option<String>,
    pub role: String,
    pub character_name: Option<String>,
    pub position: u32,
}

/// 演职员详情页单条本地关联作品 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct PersonCreditItemDto {
    pub item: MediaItemDto,
    pub role: String,
    pub character_name: Option<String>,
}

/// 演职员详情 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct PersonDetailDto {
    pub id: i64,
    pub name: String,
    pub original_name: Option<String>,
    pub tmdb_id: Option<i64>,
    pub biography: Option<String>,
    pub profile_image_path: Option<String>,
    pub roles: Vec<String>,
    pub credits: Vec<PersonCreditItemDto>,
}

/// 类型标签及关联作品计数 DTO（LIB-06）。
#[derive(Debug, Clone)]
pub struct GenreCountDto {
    pub id: i64,
    pub name: String,
    pub item_count: u64,
}

/// 资料库多维筛选条件 DTO（LIB-06）。
#[derive(Debug, Clone)]
pub struct LibraryFilterDto {
    /// `"all"` | `"movie"` | `"series"` | `"anime"` | `"other"`。
    pub kind: String,
    pub genre: Option<String>,
    pub year_min: Option<i32>,
    pub year_max: Option<i32>,
    pub hdr_only: bool,
    pub min_resolution_height: Option<u32>,
    /// `"all"` | `"unwatched"` | `"in_progress"` | `"watched"`。
    pub watched_state: String,
    pub favorites_only: bool,
    /// `"added_desc"` | `"title_asc"` | `"title_desc"` | `"year_desc"` | `"year_asc"` | `"rating_desc"`。
    pub sort_by: String,
    pub limit: u32,
    pub offset: u32,
}

/// 多版本影片单版本 DTO（SRC-09）。
#[derive(Debug, Clone)]
pub struct MediaVersionDto {
    pub item_id: i64,
    pub file_id: i64,
    pub source_id: i64,
    pub source_name: String,
    pub source_kind: String,
    pub is_local: bool,
    pub is_lan_direct: bool,
    pub path: String,
    pub version_label: String,
    pub quality_score: i64,
    pub container: String,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub resolution: Option<String>,
    pub hdr_type: String,
    pub video_codec: Option<String>,
    pub size_bytes: u64,
    pub duration_ms: u64,
    pub bitrate_bps: Option<u64>,
    pub dv_profile: Option<u8>,
    pub dv_compat_id: Option<u8>,
}

/// DLNA MediaServer 设备信息 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaMediaServerDto {
    pub udn: String,
    pub friendly_name: String,
    pub manufacturer: Option<String>,
    pub model_name: Option<String>,
    pub base_url: String,
    pub content_directory_control_url: String,
}

/// DLNA `ContentDirectory:1` 浏览条目 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaBrowseItemDto {
    pub object_id: String,
    pub parent_id: String,
    pub title: String,
    pub is_container: bool,
    pub child_count: Option<u64>,
    pub upnp_class: Option<String>,
    pub stream_url: Option<String>,
    pub mime_type: Option<String>,
    pub size_bytes: Option<u64>,
    pub duration_ms: Option<u64>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub album_art_url: Option<String>,
}

/// DLNA `ContentDirectory:1` 浏览分页 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaBrowsePageDto {
    pub items: Vec<DlnaBrowseItemDto>,
    pub number_returned: u64,
    pub total_matches: u64,
    pub update_id: Option<String>,
}

/// 写入或清除 OpenSubtitles API Key（存入系统钥匙串，ENR-05）。
#[frb]
pub fn set_opensubtitles_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_opensubtitles_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}

/// 写入或清除弹弹play 开放平台凭据（存入系统钥匙串，ENR-07）。
#[frb]
pub fn set_dandanplay_credentials(
    app_id: Option<String>,
    app_secret: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_dandanplay_credentials(app_id.as_deref(), app_secret.as_deref())
        .map_err(|e| e.to_string())
}

/// 写入或清除 AI 双语字幕翻译 API Key（存入系统钥匙串，ENR-06）。
#[frb]
pub fn set_ai_translator_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_ai_translator_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}

/// 在线搜索字幕（支持 OpenSubtitles 64 位头尾哈希匹配与片名/季集检索，ENR-05）。
#[frb]
pub fn search_online_subtitles(
    item_id: Option<i64>,
    title: Option<String>,
    imdb_id: Option<String>,
    tmdb_id: Option<u64>,
    season: Option<u32>,
    episode: Option<u32>,
    languages: Vec<String>,
) -> std::result::Result<Vec<OnlineSubtitleResultDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let mut query = fira_enrich::SubtitleSearchQuery::new();
    if let Some(t) = title {
        query = query.with_title(t);
    }
    if let Some(imdb) = imdb_id {
        query = query.with_imdb_id(imdb);
    }
    if let Some(tmdb) = tmdb_id {
        query = query.with_tmdb_id(tmdb);
    }
    query.season = season;
    query.episode = episode;
    if !languages.is_empty() {
        query = query.with_languages(languages);
    }
    let results = s
        .runtime
        .block_on(
            s.core
                .search_online_subtitles(item_id.map(MediaItemId), query),
        )
        .map_err(|e| e.to_string())?;
    Ok(results.into_iter().map(to_online_subtitle_dto).collect())
}

/// 下载在线字幕候选，可选保存到视频同目录侧车或应用本地字幕缓存（ENR-05）。
#[frb]
pub fn download_online_subtitle(
    subtitle: OnlineSubtitleResultDto,
    save_next_to_item_id: Option<i64>,
) -> std::result::Result<OnlineSubtitleDownloadDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let input = from_online_subtitle_dto(subtitle);
    let downloaded = s
        .runtime
        .block_on(
            s.core
                .download_online_subtitle(&input, save_next_to_item_id.map(MediaItemId)),
        )
        .map_err(|e| e.to_string())?;
    Ok(OnlineSubtitleDownloadDto {
        provider: downloaded.subtitle.provider.clone(),
        file_id: downloaded.subtitle.file_id.clone(),
        file_name: downloaded.subtitle.file_name.clone(),
        format: downloaded.subtitle.format.clone(),
        content_utf8: downloaded.subtitle.to_utf8_lossy(),
        remaining_downloads: downloaded.subtitle.remaining_downloads,
        saved_path: downloaded.saved_path,
    })
}

/// AI 双语字幕翻译（优先命中 SQLite 翻译缓存，ENR-06）。
#[frb]
pub fn translate_subtitle_bilingual(
    req: BilingualTranslationRequestDto,
) -> std::result::Result<BilingualTranslationResultDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let mut cfg =
        fira_enrich::SubtitleTranslatorConfig::new(req.base_url, req.model, req.target_lang)
            .with_api_key(req.api_key);
    if let Some(batch) = req.batch_size {
        cfg = cfg.with_batching(batch as usize, req.concurrency.unwrap_or(3) as usize);
    } else if let Some(conc) = req.concurrency {
        let default_batch = cfg.batch_size;
        cfg = cfg.with_batching(default_batch, conc as usize);
    }
    let core_req = fira_core::BilingualTranslationRequest {
        source_content: req.source_content,
        format_hint: req.format_hint.as_deref().and_then(parse_subtitle_format),
        focus_time_ms: req.focus_time_ms,
        mode: parse_bilingual_mode(&req.mode),
        ass_options: fira_enrich::AssBilingualOptions {
            secondary_style_tag: req.secondary_style_tag,
        },
        translator_config: cfg,
    };
    let outcome = s
        .runtime
        .block_on(s.core.translate_subtitle_bilingual(core_req))
        .map_err(|e| e.to_string())?;
    Ok(BilingualTranslationResultDto {
        content: outcome.content,
        format: outcome.format.extension().to_string(),
        source_hash: outcome.cache_key.source_hash,
        target_lang: outcome.cache_key.target_lang,
        provider: outcome.cache_key.provider,
        from_cache: outcome.from_cache,
    })
}

/// 拉取影片弹幕（优先本地/VFS 同目录 `.xml`/`.json`，按需回落在线弹弹play，ENR-07）。
#[frb]
pub fn fetch_danmaku_for_item(
    item_id: i64,
    allow_online: bool,
) -> std::result::Result<DanmakuFetchResultDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let fetched = s
        .runtime
        .block_on(
            s.core
                .fetch_danmaku_for_item(MediaItemId(item_id), allow_online),
        )
        .map_err(|e| e.to_string())?;
    Ok(DanmakuFetchResultDto {
        comments: fetched
            .comments
            .into_iter()
            .map(|c| DanmakuCommentDto {
                time_sec: c.time_sec,
                mode: match c.mode {
                    fira_enrich::DanmakuMode::Scroll => "scroll".to_string(),
                    fira_enrich::DanmakuMode::Top => "top".to_string(),
                    fira_enrich::DanmakuMode::Bottom => "bottom".to_string(),
                },
                color_rgb: c.color_rgb,
                text: c.text,
                source: c.source,
            })
            .collect(),
        source: fetched.source,
        matched_episode_id: fetched.matched_episode_id,
        shift_sec: fetched.shift_sec,
    })
}

/// 显式写回标准 Kodi / Jellyfin / TMM `.nfo` 侧车文件（`overwrite = false` 保护已有文件，ENR-03）。
#[frb]
pub fn write_nfo_for_item(
    item_id: i64,
    overwrite: bool,
) -> std::result::Result<NfoWriteReportDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let report = s
        .runtime
        .block_on(s.core.write_nfo_for_item(MediaItemId(item_id), overwrite))
        .map_err(|e| e.to_string())?;
    Ok(NfoWriteReportDto {
        path: report.path,
        outcome: match report.outcome {
            fira_scanner::NfoWriteOutcome::Written => "written".to_string(),
            fira_scanner::NfoWriteOutcome::SkippedExisting => "skipped_existing".to_string(),
        },
    })
}

/// 获取指定条目的有效片头/片尾/前情提要/预告跳过区间（ENR-08）。
#[frb]
pub fn get_intro_segments_for_item(
    item_id: i64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.get_intro_segments_for_item(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_intro_segment_dto).collect())
}

/// 手动保存单条跳过区间（`source = "manual"`，ENR-08）。
#[frb]
pub fn save_manual_intro_segment(
    item_id: i64,
    kind: String,
    start_ms: u64,
    end_ms: u64,
) -> std::result::Result<IntroSegmentDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_kind = fira_core::IntroSegmentKind::parse(&kind)
        .ok_or_else(|| format!("invalid intro segment kind: {kind}"))?;
    let rec = s
        .runtime
        .block_on(s.core.save_manual_intro_segment(
            MediaItemId(item_id),
            parsed_kind,
            start_ms,
            end_ms,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_intro_segment_dto(rec))
}

/// 将手动标记的 OP/ED 应用并传播到同剧集同季兄弟单集（ENR-08）。
#[frb]
pub fn apply_season_intro_segment(
    item_id: i64,
    kind: String,
    start_ms: u64,
    end_ms: u64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_kind = fira_core::IntroSegmentKind::parse(&kind)
        .ok_or_else(|| format!("invalid intro segment kind: {kind}"))?;
    let recs = s
        .runtime
        .block_on(s.core.apply_season_intro_segment(
            MediaItemId(item_id),
            parsed_kind,
            start_ms,
            end_ms,
        ))
        .map_err(|e| e.to_string())?;
    Ok(recs.into_iter().map(to_intro_segment_dto).collect())
}

/// 从 Jellyfin / Emby 媒体服务器同步 `MediaSegments` 跳过区间到本地数据库（ENR-08）。
#[frb]
pub fn sync_server_intro_segments(
    item_id: i64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let recs = s
        .runtime
        .block_on(s.core.sync_server_intro_segments(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(recs.into_iter().map(to_intro_segment_dto).collect())
}

/// 查询指定影片的演职员列表（LIB-08）。
#[frb]
pub fn list_item_credits(item_id: i64) -> std::result::Result<Vec<ItemCreditDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_item_credits(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| ItemCreditDto {
            person_id: c.person_id,
            name: c.name,
            original_name: c.original_name,
            tmdb_id: c.tmdb_id,
            profile_image_path: c.profile_image_path,
            role: c.role.as_str().to_string(),
            character_name: c.character_name,
            position: c.position,
        })
        .collect())
}

/// 查询演职员详情及其在本机资料库中的全部参演/主创作品（LIB-08）。
#[frb]
pub fn get_person_detail(person_id: i64) -> std::result::Result<PersonDetailDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let detail = s
        .runtime
        .block_on(s.core.get_person_detail(person_id))
        .map_err(|e| e.to_string())?;
    Ok(PersonDetailDto {
        id: detail.id,
        name: detail.name,
        original_name: detail.original_name,
        tmdb_id: detail.tmdb_id,
        biography: detail.biography,
        profile_image_path: detail.profile_image_path,
        roles: detail
            .roles
            .into_iter()
            .map(|r| r.as_str().to_string())
            .collect(),
        credits: detail
            .credits
            .into_iter()
            .map(|c| PersonCreditItemDto {
                item: to_media_dto(c.item),
                role: c.role.as_str().to_string(),
                character_name: c.character_name,
            })
            .collect(),
    })
}

/// 按姓名查找演职员主键 ID（LIB-08）。
#[frb]
pub fn find_person_by_name(name: String) -> std::result::Result<Option<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.runtime
        .block_on(s.core.find_person_by_name(&name))
        .map_err(|e| e.to_string())
}

/// 列出资料库全部类型标签及关联作品数（LIB-06）。
#[frb]
pub fn list_genres() -> std::result::Result<Vec<GenreCountDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_genres())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|g| GenreCountDto {
            id: g.id,
            name: g.name,
            item_count: g.item_count,
        })
        .collect())
}

/// 多维筛选与排序查询资料库（含独立番剧、类型、年份、HDR、4K、观看状态，LIB-06）。
#[frb]
pub fn list_items_filtered(
    filter: LibraryFilterDto,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let core_filter = from_library_filter_dto(filter);
    let items = s
        .runtime
        .block_on(s.core.list_items_filtered(core_filter))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 列出同一影视条目聚合的全部可用文件版本（SRC-09）。
#[frb]
pub fn list_item_versions(item_id: i64) -> std::result::Result<Vec<MediaVersionDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_item_versions(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_media_version_dto).collect())
}

/// 按本地/局域网优先或画质优先策略为多版本影片智能选择最佳版本（SRC-09）。
#[frb]
pub fn select_best_version(
    item_id: i64,
    prefer_local: bool,
) -> std::result::Result<Option<MediaVersionDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let best = s
        .runtime
        .block_on(
            s.core
                .select_best_version(MediaItemId(item_id), prefer_local),
        )
        .map_err(|e| e.to_string())?;
    Ok(best.map(to_media_version_dto))
}

/// 解析 UPnP DLNA MediaServer 设备描述 XML 并提取 `ContentDirectory:1` 控制端点（SRC-07）。
#[frb]
pub fn inspect_dlna_media_server(
    description_url: String,
) -> std::result::Result<DlnaMediaServerDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let server = s
        .runtime
        .block_on(s.core.inspect_dlna_media_server(&description_url))
        .map_err(|e| e.to_string())?;
    Ok(DlnaMediaServerDto {
        udn: server.udn,
        friendly_name: server.friendly_name,
        manufacturer: server.manufacturer,
        model_name: server.model_name,
        base_url: server.base_url,
        content_directory_control_url: server.content_directory_control_url,
    })
}

/// 浏览 DLNA MediaServer `ContentDirectory:1` 指定容器的子目录与视频列表（SRC-07）。
#[frb]
pub fn browse_dlna_media_server(
    control_url: String,
    object_id: String,
    start: u32,
    count: u32,
) -> std::result::Result<DlnaBrowsePageDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let page = s
        .runtime
        .block_on(
            s.core
                .browse_dlna_media_server(&control_url, &object_id, start, count),
        )
        .map_err(|e| e.to_string())?;
    Ok(DlnaBrowsePageDto {
        items: page
            .items
            .into_iter()
            .map(|it| DlnaBrowseItemDto {
                object_id: it.object_id,
                parent_id: it.parent_id,
                title: it.title,
                is_container: it.is_container,
                child_count: it.child_count,
                upnp_class: it.upnp_class,
                stream_url: it.stream_url,
                mime_type: it.mime_type,
                size_bytes: it.size_bytes,
                duration_ms: it.duration_ms,
                width: it.resolution.map(|(w, _)| w),
                height: it.resolution.map(|(_, h)| h),
                album_art_url: it.album_art_url,
            })
            .collect(),
        number_returned: page.number_returned,
        total_matches: page.total_matches,
        update_id: page.update_id,
    })
}

/// 自动清理已看完影片的离线缓存，返回已清理条目 ID 列表（OFF-02）。
#[frb]
pub fn auto_clean_watched_downloads() -> std::result::Result<Vec<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let removed = s
        .runtime
        .block_on(s.core.auto_clean_watched_downloads())
        .map_err(|e| e.to_string())?;
    Ok(removed.into_iter().map(|id| id.0).collect())
}

/// 规划剧集接下来待离线缓存的最多 `count` 集未看单集（OFF-02）。
#[frb]
pub fn plan_next_unwatched_episodes(
    series_or_episode_id: i64,
    count: u32,
) -> std::result::Result<Vec<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let ids = s
        .runtime
        .block_on(
            s.core
                .plan_next_unwatched_episodes(MediaItemId(series_or_episode_id), count as usize),
        )
        .map_err(|e| e.to_string())?;
    Ok(ids.into_iter().map(|id| id.0).collect())
}

/// 按分发渠道（`"open_source"` / `"app_store"`）过滤列出可见的已安装插件（PRD 4.8）。
#[frb]
pub fn list_plugins_for_channel(
    channel: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed = parse_distribution_channel(&channel);
    Ok(s.core
        .list_plugins_for_channel(parsed)
        .into_iter()
        .map(to_plugin_dto)
        .collect())
}

/// 返回内置 100% 合规的公有领域示例规则 JSON（Internet Archive 公版经典电影，PRD 4.8）。
#[frb]
pub fn builtin_public_domain_rule_json() -> String {
    fira_core::internet_archive_public_domain_rule_json().to_string()
}

// ---------------------------------------------------------------------------
// Kazumi Rule Compatibility & Proxied Playback Bridge DTOs & APIs
// ---------------------------------------------------------------------------

/// 已导入的 Kazumi 规则摘要 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRuleDto {
    pub id: String,
    pub enabled: bool,
    pub installed_at: i64,
    pub source_url: Option<String>,
    pub api: String,
    pub kind: String,
    pub name: String,
    pub version: String,
    pub multi_sources: bool,
    pub use_webview: bool,
    pub use_native_player: bool,
    pub use_post: bool,
    pub base_url: String,
    pub search_url: String,
    pub referer: Option<String>,
    pub user_agent: Option<String>,
}

/// Kazumi 搜索命中的单条番剧/视频 DTO。
#[derive(Debug, Clone)]
pub struct KazumiSearchItemDto {
    pub name: String,
    pub url: String,
}

/// 多规则并发搜索中按规则分组的检索结果 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRuleSearchGroupDto {
    pub rule_id: String,
    pub rule_name: String,
    pub items: Vec<KazumiSearchItemDto>,
    pub error: Option<String>,
}

/// Kazumi 线路中的单集 DTO。
#[derive(Debug, Clone)]
pub struct KazumiEpisodeDto {
    pub name: String,
    pub url: String,
}

/// Kazumi 详情页单条播放线路 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRoadDto {
    pub name: String,
    pub episodes: Vec<KazumiEpisodeDto>,
}

/// Kazumi 单集播放流解析与本机防盗链代理装配结果 DTO。
#[derive(Debug, Clone)]
pub struct KazumiPlaybackResolutionDto {
    pub rule_id: String,
    pub proxied_stream_url: Option<String>,
    pub raw_stream_url: Option<String>,
    pub referer: Option<String>,
    pub user_agent: Option<String>,
    pub needs_webview_sniff: bool,
    pub page_url: String,
}

/// 列出全部已导入的 Kazumi 规则。
#[frb]
pub fn kazumi_list_rules() -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .kazumi_list_rules()
        .into_iter()
        .map(to_kazumi_rule_dto)
        .collect())
}

/// 按分发渠道（`"open_source"` / `"app_store"`）列出可见的 Kazumi 规则（商店渠道严格返回空列表）。
#[frb]
pub fn kazumi_list_rules_for_channel(
    channel: String,
) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed = parse_distribution_channel(&channel);
    Ok(s.core
        .kazumi_list_rules_for_channel(parsed)
        .into_iter()
        .map(to_kazumi_rule_dto)
        .collect())
}

/// 导入单条或数组形式的 Kazumi JSON 规则文本并持久化。
#[frb]
pub fn kazumi_import_rule_json(
    json_str: String,
) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let imported = s
        .core
        .kazumi_import_rule_json(&json_str)
        .map_err(|e| e.to_string())?;
    Ok(imported.into_iter().map(to_kazumi_rule_dto).collect())
}

/// 从用户输入的 HTTP/HTTPS URL 导入单条 Kazumi 规则或仓库 `index.json`。
#[frb]
pub fn kazumi_import_from_url(url: String) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let imported = s
        .runtime
        .block_on(s.core.kazumi_import_from_url(&url))
        .map_err(|e| e.to_string())?;
    Ok(imported.into_iter().map(to_kazumi_rule_dto).collect())
}

/// 切换指定 Kazumi 规则的启用状态并持久化。
#[frb]
pub fn kazumi_set_rule_enabled(
    rule_id: String,
    enabled: bool,
) -> std::result::Result<KazumiRuleDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let updated = s
        .core
        .kazumi_set_rule_enabled(&rule_id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(to_kazumi_rule_dto(updated))
}

/// 删除指定已导入的 Kazumi 规则及其本地文件。
#[frb]
pub fn kazumi_delete_rule(rule_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .kazumi_delete_rule(&rule_id)
        .map_err(|e| e.to_string())
}

/// 导出指定 Kazumi 规则的标准 JSON 文本。
#[frb]
pub fn kazumi_export_rule_json(rule_id: String) -> std::result::Result<String, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .kazumi_export_rule_json(&rule_id)
        .map_err(|e| e.to_string())
}

/// 使用单条 Kazumi 规则按关键词搜索。
#[frb]
pub fn kazumi_search_rule(
    rule_id: String,
    keyword: String,
) -> std::result::Result<Vec<KazumiSearchItemDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let items = s
        .runtime
        .block_on(s.core.kazumi_search_rule(&rule_id, &keyword))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|it| KazumiSearchItemDto {
            name: it.name,
            url: it.url,
        })
        .collect())
}

/// 并发搜索全部已启用的 Kazumi 规则（按规则分组返回）。
#[frb]
pub fn kazumi_search_all(
    keyword: String,
) -> std::result::Result<Vec<KazumiRuleSearchGroupDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let groups = s
        .runtime
        .block_on(s.core.kazumi_search_all(&keyword))
        .map_err(|e| e.to_string())?;
    Ok(groups
        .into_iter()
        .map(|g| KazumiRuleSearchGroupDto {
            rule_id: g.rule_id,
            rule_name: g.rule_name,
            items: g
                .items
                .into_iter()
                .map(|it| KazumiSearchItemDto {
                    name: it.name,
                    url: it.url,
                })
                .collect(),
            error: g.error,
        })
        .collect())
}

/// 解析番剧详情页的多线路分集列表。
#[frb]
pub fn kazumi_fetch_roads(
    rule_id: String,
    detail_url: String,
) -> std::result::Result<Vec<KazumiRoadDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let roads = s
        .runtime
        .block_on(s.core.kazumi_fetch_roads(&rule_id, &detail_url))
        .map_err(|e| e.to_string())?;
    Ok(roads
        .into_iter()
        .map(|r| KazumiRoadDto {
            name: r.name,
            episodes: r
                .episodes
                .into_iter()
                .map(|e| KazumiEpisodeDto {
                    name: e.name,
                    url: e.url,
                })
                .collect(),
        })
        .collect())
}

/// 解析单集播放流并自动通过本机回环代理注入 `Referer`/`User-Agent`（或回落 WebView 嗅探）。
#[frb]
pub fn resolve_kazumi_playback(
    rule_id: String,
    episode_url: String,
) -> std::result::Result<KazumiPlaybackResolutionDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let res = s
        .runtime
        .block_on(s.core.resolve_kazumi_playback(&rule_id, &episode_url))
        .map_err(|e| e.to_string())?;
    let referer = res
        .headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("referer"))
        .map(|(_, v)| v.clone());
    let user_agent = res
        .headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("user-agent"))
        .map(|(_, v)| v.clone());
    Ok(KazumiPlaybackResolutionDto {
        rule_id: res.rule_id,
        proxied_stream_url: res.proxy_stream_url,
        raw_stream_url: res.direct_stream_url,
        referer,
        user_agent,
        needs_webview_sniff: res.needs_webview_sniff,
        page_url: res.page_url,
    })
}

fn to_kazumi_rule_dto(stored: fira_core::StoredKazumiRule) -> KazumiRuleDto {
    let referer = (!stored.rule.referer.trim().is_empty()).then_some(stored.rule.referer);
    let user_agent = (!stored.rule.user_agent.trim().is_empty()).then_some(stored.rule.user_agent);
    KazumiRuleDto {
        id: stored.id,
        enabled: stored.enabled,
        installed_at: stored.installed_at,
        source_url: stored.source_url,
        api: stored.rule.api,
        kind: stored.rule.kind,
        name: stored.rule.name,
        version: stored.rule.version,
        multi_sources: stored.rule.multi_sources,
        use_webview: stored.rule.use_webview,
        use_native_player: stored.rule.use_native_player,
        use_post: stored.rule.use_post,
        base_url: stored.rule.base_url,
        search_url: stored.rule.search_url,
        referer,
        user_agent,
    }
}

fn to_online_subtitle_dto(r: fira_enrich::SubtitleSearchResult) -> OnlineSubtitleResultDto {
    OnlineSubtitleResultDto {
        provider: r.provider,
        id: r.id,
        file_id: r.file_id,
        file_name: r.file_name,
        language: r.language,
        format: r.format,
        rating: r.rating,
        download_count: r.download_count,
        hearing_impaired: r.hearing_impaired,
        release: r.release,
        fps: r.fps,
        moviehash_match: r.moviehash_match,
        from_trusted: r.from_trusted,
    }
}

fn from_online_subtitle_dto(dto: OnlineSubtitleResultDto) -> fira_enrich::SubtitleSearchResult {
    fira_enrich::SubtitleSearchResult {
        provider: dto.provider,
        id: dto.id,
        file_id: dto.file_id,
        file_name: dto.file_name,
        language: dto.language,
        format: dto.format,
        rating: dto.rating,
        download_count: dto.download_count,
        hearing_impaired: dto.hearing_impaired,
        release: dto.release,
        fps: dto.fps,
        moviehash_match: dto.moviehash_match,
        from_trusted: dto.from_trusted,
    }
}

fn parse_subtitle_format(raw: &str) -> Option<fira_enrich::SubtitleFormat> {
    match raw
        .trim()
        .trim_start_matches('.')
        .to_ascii_lowercase()
        .as_str()
    {
        "srt" => Some(fira_enrich::SubtitleFormat::Srt),
        "vtt" | "webvtt" => Some(fira_enrich::SubtitleFormat::WebVtt),
        "ass" | "ssa" => Some(fira_enrich::SubtitleFormat::Ass),
        _ => None,
    }
}

fn parse_bilingual_mode(raw: &str) -> fira_enrich::BilingualMode {
    match raw.trim().to_ascii_lowercase().as_str() {
        "bilingual_original_top" | "original_top" => {
            fira_enrich::BilingualMode::BilingualOriginalTop
        }
        "translated_only" => fira_enrich::BilingualMode::TranslatedOnly,
        _ => fira_enrich::BilingualMode::BilingualTranslatedTop,
    }
}

fn parse_distribution_channel(raw: &str) -> fira_core::DistributionChannel {
    match raw.trim().to_ascii_lowercase().as_str() {
        "app_store" | "appstore" | "store" => fira_core::DistributionChannel::AppStore,
        _ => fira_core::DistributionChannel::OpenSource,
    }
}

fn to_intro_segment_dto(rec: fira_core::IntroSegmentRecord) -> IntroSegmentDto {
    IntroSegmentDto {
        id: rec.id,
        item_stable_id: rec.item_stable_id,
        kind: rec.kind.as_str().to_string(),
        start_ms: rec.start_ms,
        end_ms: rec.end_ms,
        source: rec.source,
        confidence: rec.confidence,
        updated_at: rec.updated_at,
    }
}

fn to_media_version_dto(v: fira_core::MediaVersionEntry) -> MediaVersionDto {
    MediaVersionDto {
        item_id: v.item_id.0,
        file_id: v.file_id,
        source_id: v.source_id.0,
        source_name: v.source_name,
        source_kind: v.source_kind.as_str().to_string(),
        is_local: v.is_local,
        is_lan_direct: v.is_lan_direct,
        path: v.path,
        version_label: v.version_label,
        quality_score: v.quality_score,
        container: v.container,
        width: v.width,
        height: v.height,
        resolution: v.resolution,
        hdr_type: v.hdr_type.as_str().to_string(),
        video_codec: v.video_codec,
        size_bytes: v.size_bytes,
        duration_ms: v.duration_ms,
        bitrate_bps: v.bitrate_bps,
        dv_profile: v.dv_profile,
        dv_compat_id: v.dv_compat_id,
    }
}

fn from_library_filter_dto(dto: LibraryFilterDto) -> fira_core::LibraryFilter {
    let kind = match dto.kind.trim().to_ascii_lowercase().as_str() {
        "movie" => fira_core::LibraryKindFilter::Movie,
        "series" => fira_core::LibraryKindFilter::Series,
        "anime" => fira_core::LibraryKindFilter::Anime,
        "other" => fira_core::LibraryKindFilter::Other,
        _ => fira_core::LibraryKindFilter::All,
    };
    let watched_state = match dto.watched_state.trim().to_ascii_lowercase().as_str() {
        "unwatched" => fira_core::WatchedStateFilter::Unwatched,
        "in_progress" => fira_core::WatchedStateFilter::InProgress,
        "watched" => fira_core::WatchedStateFilter::Watched,
        _ => fira_core::WatchedStateFilter::All,
    };
    let sort_by = match dto.sort_by.trim().to_ascii_lowercase().as_str() {
        "added_asc" => fira_core::LibrarySortBy::AddedAsc,
        "title_asc" => fira_core::LibrarySortBy::TitleAsc,
        "title_desc" => fira_core::LibrarySortBy::TitleDesc,
        "year_desc" => fira_core::LibrarySortBy::YearDesc,
        "year_asc" => fira_core::LibrarySortBy::YearAsc,
        "rating_desc" => fira_core::LibrarySortBy::RatingDesc,
        "rating_asc" => fira_core::LibrarySortBy::RatingAsc,
        _ => fira_core::LibrarySortBy::AddedDesc,
    };
    fira_core::LibraryFilter {
        kind,
        genre: dto.genre,
        year_min: dto.year_min,
        year_max: dto.year_max,
        hdr_only: dto.hdr_only,
        min_resolution_height: dto.min_resolution_height,
        watched_state,
        favorites_only: dto.favorites_only,
        sort_by,
        limit: dto.limit,
        offset: dto.offset,
        ..Default::default()
    }
}

// ---------------------------------------------------------------------------
// Wave 4 Bridge DTOs & APIs: Blu-ray Disc Menu & .strm, IPTV Live TV & EPG,
// and Watch Sync / Scrobbler (SCB-01)
// ---------------------------------------------------------------------------

/// 通用键值条目 DTO（用于 HTTP 请求头与 `#KODIPROP:` 属性列表）。
#[derive(Debug, Clone)]
pub struct KeyValueDto {
    pub key: String,
    pub value: String,
}

/// 蓝光播放列表章节 DTO。
#[derive(Debug, Clone)]
pub struct BlurayChapterDto {
    pub index: u32,
    pub title: String,
    pub start_ms: u64,
    pub end_ms: Option<u64>,
    pub play_item_id: u16,
}

/// 蓝光 `STN_table` 音视频/字幕轨道摘要 DTO。
#[derive(Debug, Clone)]
pub struct BlurayStreamSummaryDto {
    pub codec: String,
    pub detail: Option<String>,
    pub language: Option<String>,
}

/// 蓝光原盘单条 `.mpls` 播放列表 DTO。
#[derive(Debug, Clone)]
pub struct BlurayPlaylistDto {
    pub playlist_id: Option<u32>,
    pub name: String,
    pub version: String,
    pub duration_ms: u64,
    pub segment_count: u32,
    pub has_multi_angle: bool,
    pub chapters: Vec<BlurayChapterDto>,
    pub video_streams: Vec<BlurayStreamSummaryDto>,
    pub audio_streams: Vec<BlurayStreamSummaryDto>,
    pub subtitle_streams: Vec<BlurayStreamSummaryDto>,
}

/// 蓝光原盘完整菜单与版本分类 DTO（Kodi 级主正片 / 加长版 / 花絮菜单）。
#[derive(Debug, Clone)]
pub struct BlurayDiscMenuDto {
    pub disc_title: Option<String>,
    pub disc_language: Option<String>,
    pub thumbnails: Vec<String>,
    pub has_hdmv_menu: bool,
    pub has_bdj_menu: bool,
    pub main_feature: Option<BlurayPlaylistDto>,
    pub alternate_editions: Vec<BlurayPlaylistDto>,
    pub extras: Vec<BlurayPlaylistDto>,
}

/// 蓝光播放列表可执行播放计划 DTO。
#[derive(Debug, Clone)]
pub struct BlurayPlaybackPlanDto {
    pub playlist_id: u32,
    pub playlist_name: String,
    pub disc_title: Option<String>,
    pub native_bd_uri: Option<String>,
    pub playable_uri: String,
    pub via_proxy: bool,
    pub segment_urls: Vec<String>,
    pub chapters: Vec<BlurayChapterDto>,
    pub duration_ms: u64,
}

/// 增强型 `.strm` 快捷方式解析与代理装配结果 DTO。
#[derive(Debug, Clone)]
pub struct ResolvedStrmPlaybackDto {
    pub uri: String,
    pub raw_target: String,
    pub via_proxy: bool,
    pub headers: Vec<KeyValueDto>,
    pub kodi_props: Vec<KeyValueDto>,
}

/// IPTV 播放列表记录 DTO。
#[derive(Debug, Clone)]
pub struct IptvPlaylistDto {
    pub id: String,
    pub name: String,
    pub source_url: Option<String>,
    pub epg_urls: Vec<String>,
    pub channel_count: u64,
    pub updated_at: i64,
}

/// IPTV 单个频道 DTO。
#[derive(Debug, Clone)]
pub struct IptvChannelDto {
    pub id: String,
    pub playlist_id: String,
    pub name: String,
    pub stream_url: String,
    pub tvg_id: Option<String>,
    pub tvg_name: Option<String>,
    pub tvg_logo: Option<String>,
    pub tvg_chno: Option<String>,
    pub group_title: Option<String>,
    pub catchup: Option<String>,
    pub catchup_source: Option<String>,
    pub catchup_days: Option<u32>,
    pub user_agent: Option<String>,
    pub referer: Option<String>,
    pub extra_headers: Vec<KeyValueDto>,
    pub is_favorite: bool,
}

/// XMLTV 单条 EPG 节目 DTO。
#[derive(Debug, Clone)]
pub struct EpgProgramDto {
    pub channel_id: String,
    pub start_epoch_secs: i64,
    pub stop_epoch_secs: i64,
    pub title: String,
    pub description: Option<String>,
    pub categories: Vec<String>,
}

/// 频道当前正在播出与下一档 EPG 节目 DTO。
#[derive(Debug, Clone)]
pub struct IptvNowNextDto {
    pub channel_id: String,
    pub epg_channel_id: Option<String>,
    pub now: Option<EpgProgramDto>,
    pub next: Option<EpgProgramDto>,
}

/// IPTV 频道播放解析结果 DTO。
#[derive(Debug, Clone)]
pub struct IptvPlaybackTargetDto {
    pub channel_id: String,
    pub channel_name: String,
    pub uri: String,
    pub via_proxy: bool,
    pub headers: Vec<KeyValueDto>,
}

/// Scrobbler 非敏感配置 DTO（`SCB-01`）。
#[derive(Debug, Clone)]
pub struct ScrobblerConfigDto {
    pub trakt_enabled: bool,
    pub bangumi_enabled: bool,
    pub simkl_enabled: bool,
    pub bangumi_username: Option<String>,
    pub auto_scrobble_threshold_percent: f32,
}

/// Scrobbler 凭据配置状态 DTO（仅布尔值，绝不回传明文令牌）。
#[derive(Debug, Clone)]
pub struct ScrobblerCredentialStatusDto {
    pub has_trakt_client_id: bool,
    pub has_trakt_client_secret: bool,
    pub has_trakt_access_token: bool,
    pub has_bangumi_access_token: bool,
    pub has_simkl_client_id: bool,
    pub has_simkl_access_token: bool,
}

/// Trakt.tv OAuth2 Device Code 授权信息 DTO。
#[derive(Debug, Clone)]
pub struct TraktDeviceCodeDto {
    pub device_code: String,
    pub user_code: String,
    pub verification_url: String,
    pub expires_in: u64,
    pub interval: u64,
}

/// Trakt.tv Device Code 轮询结果 DTO（成功时令牌仅写入系统钥匙串，不回传 Dart）。
#[derive(Debug, Clone)]
pub struct TraktDevicePollDto {
    /// `"pending"` | `"slow_down"` | `"authorized"` | `"expired"` | `"denied"`。
    pub status: String,
    pub authorized: bool,
}

/// 单个 Scrobbler 提供方上报结果 DTO。
#[derive(Debug, Clone)]
pub struct ScrobbleReportDto {
    pub provider: String,
    pub action: Option<String>,
    pub progress_percent: Option<f32>,
    pub marked_watched: bool,
    pub remote_id: Option<String>,
    pub error: Option<String>,
}

/// 扫描本机蓝光原盘目录并返回 Kodi 级菜单与版本分类。
#[frb]
pub fn inspect_bluray_local(dir_path: String) -> std::result::Result<BlurayDiscMenuDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let menu = s
        .runtime
        .block_on(s.core.inspect_bluray_local(std::path::Path::new(&dir_path)))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_disc_menu_dto(menu))
}

/// 扫描文件系统媒体源中的蓝光原盘目录并返回菜单与版本分类。
#[frb]
pub fn inspect_bluray_source(
    source_id: i64,
    rel_path: String,
) -> std::result::Result<BlurayDiscMenuDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let menu = s
        .runtime
        .block_on(s.core.inspect_bluray_source(SourceId(source_id), &rel_path))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_disc_menu_dto(menu))
}

/// 为本机蓝光原盘生成可执行播放计划（`playlist_id` 为空时默认选中主正片）。
#[frb]
pub fn resolve_bluray_playlist_local(
    dir_path: String,
    playlist_id: Option<u32>,
) -> std::result::Result<BlurayPlaybackPlanDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let plan = s
        .runtime
        .block_on(
            s.core
                .resolve_bluray_playlist_local(std::path::Path::new(&dir_path), playlist_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_playback_plan_dto(plan))
}

/// 为文件系统媒体源上的蓝光原盘生成播放计划（远端源自动通过回环代理注册多片段 `.m2ts`）。
#[frb]
pub fn resolve_bluray_playlist_source(
    source_id: i64,
    rel_path: String,
    playlist_id: Option<u32>,
) -> std::result::Result<BlurayPlaybackPlanDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let plan = s
        .runtime
        .block_on(s.core.resolve_bluray_playlist_source(
            SourceId(source_id),
            &rel_path,
            playlist_id,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_playback_plan_dto(plan))
}

/// 为片库中的蓝光原盘条目切换并解析指定播放列表（支持无缝拼接多片段 `.m2ts`），
/// 返回可直接交给播放器打开的 [`PlaybackTargetDto`]。
#[frb]
pub fn resolve_playback_for_bluray_title(
    item_id: i64,
    playlist_id: Option<u32>,
) -> std::result::Result<PlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(
            s.core
                .resolve_playback_for_bluray_title(MediaItemId(item_id), playlist_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(target))
}

/// 按指定家庭档案为片库中的蓝光原盘条目切换并解析指定播放列表。
#[frb]
pub fn resolve_playback_for_bluray_title_for_profile(
    item_id: i64,
    playlist_id: Option<u32>,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(s.core.resolve_playback_for_bluray_title_for_profile(
            MediaItemId(item_id),
            playlist_id,
            profile_id,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(target))
}

/// 解析本机增强型 `.strm` 快捷方式文件（含 `#KODIPROP:`/`#EXTVLCOPT:` 与自定义头回环代理）。
#[frb]
pub fn resolve_strm_local(
    file_path: String,
) -> std::result::Result<ResolvedStrmPlaybackDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let resolved = s
        .runtime
        .block_on(s.core.resolve_strm_local(std::path::Path::new(&file_path)))
        .map_err(|e| e.to_string())?;
    Ok(ResolvedStrmPlaybackDto {
        uri: resolved.uri,
        raw_target: resolved.raw_target,
        via_proxy: resolved.via_proxy,
        headers: resolved
            .headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
        kodi_props: resolved
            .kodi_props
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
    })
}

/// 从 M3U/M3U8 文本导入 IPTV 直播源播放列表。
#[frb]
pub fn iptv_import_m3u_text(
    name: String,
    content: String,
    epg_url: Option<String>,
) -> std::result::Result<IptvPlaylistDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let rec = s
        .core
        .iptv_import_m3u_text(&name, &content, epg_url.as_deref())
        .map_err(|e| e.to_string())?;
    Ok(to_iptv_playlist_dto(rec))
}

/// 从 HTTP/HTTPS URL 下载并导入 IPTV M3U/M3U8 播放列表。
#[frb]
pub fn iptv_import_m3u_url(
    name: String,
    url: String,
) -> std::result::Result<IptvPlaylistDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let rec = s
        .runtime
        .block_on(s.core.iptv_import_m3u_url(&name, &url))
        .map_err(|e| e.to_string())?;
    Ok(to_iptv_playlist_dto(rec))
}

/// 列出全部已导入的 IPTV 播放列表。
#[frb]
pub fn iptv_list_playlists() -> std::result::Result<Vec<IptvPlaylistDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .iptv_list_playlists()
        .into_iter()
        .map(to_iptv_playlist_dto)
        .collect())
}

/// 删除指定 IPTV 播放列表。
#[frb]
pub fn iptv_delete_playlist(playlist_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .iptv_delete_playlist(&playlist_id)
        .map_err(|e| e.to_string())
}

/// 按播放列表、分组、关键词与收藏状态列出 IPTV 频道。
#[frb]
pub fn iptv_list_channels(
    playlist_id: Option<String>,
    group: Option<String>,
    query: Option<String>,
    favorites_only: bool,
) -> std::result::Result<Vec<IptvChannelDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .iptv_list_channels(
            playlist_id.as_deref(),
            group.as_deref(),
            query.as_deref(),
            favorites_only,
        )
        .into_iter()
        .map(to_iptv_channel_dto)
        .collect())
}

/// 列出指定播放列表（或全部播放列表）的 IPTV 频道分组列表。
#[frb]
pub fn iptv_list_groups(playlist_id: Option<String>) -> std::result::Result<Vec<String>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core.iptv_list_groups(playlist_id.as_deref()))
}

/// 切换指定 IPTV 频道的收藏状态，返回切换后的收藏状态。
#[frb]
pub fn iptv_toggle_favorite(channel_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .iptv_toggle_favorite(&channel_id)
        .map_err(|e| e.to_string())
}

/// 加载 XMLTV EPG 文本，返回加载的节目总数。
#[frb]
pub fn iptv_load_epg_xml(xml: String) -> std::result::Result<u64, String> {
    let s = state().map_err(|e| e.to_string())?;
    let count = s.core.iptv_load_epg_xml(&xml).map_err(|e| e.to_string())?;
    Ok(count as u64)
}

/// 从远端 URL 拉取 XMLTV EPG（支持 `.xml` 与 `.xml.gz`），返回加载的节目总数。
#[frb]
pub fn iptv_refresh_epg(epg_url: String) -> std::result::Result<u64, String> {
    let s = state().map_err(|e| e.to_string())?;
    let count = s
        .runtime
        .block_on(s.core.iptv_refresh_epg(&epg_url))
        .map_err(|e| e.to_string())?;
    Ok(count as u64)
}

/// 查询指定 IPTV 频道在某时间点正在播出与下一档 EPG 节目。
#[frb]
pub fn iptv_get_now_next(
    channel_id: String,
    now_epoch_secs: i64,
) -> std::result::Result<IptvNowNextDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let res = s.core.iptv_get_now_next(&channel_id, now_epoch_secs);
    Ok(IptvNowNextDto {
        channel_id: res.channel_id,
        epg_channel_id: res.epg_channel_id,
        now: res.now.map(to_epg_program_dto),
        next: res.next.map(to_epg_program_dto),
    })
}

/// 解析 IPTV 频道播放地址（带 `User-Agent`/`Referer` 时自动经本机回环代理注入）。
#[frb]
pub fn iptv_resolve_playback(
    channel_id: String,
) -> std::result::Result<IptvPlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(s.core.iptv_resolve_playback(&channel_id))
        .map_err(|e| e.to_string())?;
    Ok(IptvPlaybackTargetDto {
        channel_id: target.channel_id,
        channel_name: target.channel_name,
        uri: target.uri,
        via_proxy: target.via_proxy,
        headers: target
            .headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
    })
}

/// 读取 Scrobbler 非敏感配置（`SCB-01`）。
#[frb]
pub fn get_scrobbler_config() -> std::result::Result<ScrobblerConfigDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let cfg = s.core.get_scrobbler_config().map_err(|e| e.to_string())?;
    Ok(to_scrobbler_config_dto(cfg))
}

/// 保存 Scrobbler 非敏感配置到 `<data_dir>/scrobbler.json`（`SCB-01`）。
#[frb]
pub fn save_scrobbler_config(
    config: ScrobblerConfigDto,
) -> std::result::Result<ScrobblerConfigDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let saved = s
        .core
        .save_scrobbler_config(fira_core::ScrobblerConfig {
            trakt_enabled: config.trakt_enabled,
            bangumi_enabled: config.bangumi_enabled,
            simkl_enabled: config.simkl_enabled,
            bangumi_username: config.bangumi_username,
            auto_scrobble_threshold_percent: config.auto_scrobble_threshold_percent,
        })
        .map_err(|e| e.to_string())?;
    Ok(to_scrobbler_config_dto(saved))
}

/// 查询 Trakt / Bangumi / Simkl 凭据配置状态（仅布尔值，不回传明文令牌）。
#[frb]
pub fn scrobbler_credential_status() -> std::result::Result<ScrobblerCredentialStatusDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let st = s.core.scrobbler_credential_status();
    Ok(ScrobblerCredentialStatusDto {
        has_trakt_client_id: st.has_trakt_client_id,
        has_trakt_client_secret: st.has_trakt_client_secret,
        has_trakt_access_token: st.has_trakt_access_token,
        has_bangumi_access_token: st.has_bangumi_access_token,
        has_simkl_client_id: st.has_simkl_client_id,
        has_simkl_access_token: st.has_simkl_access_token,
    })
}

/// 写入或清除 Trakt.tv 凭据（仅存入系统加密钥匙串）。
#[frb]
pub fn set_trakt_credentials(
    client_id: Option<String>,
    client_secret: Option<String>,
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_trakt_credentials(
            client_id.as_deref(),
            client_secret.as_deref(),
            access_token.as_deref(),
        )
        .map_err(|e| e.to_string())
}

/// 写入或清除 Bangumi.tv Personal Access Token（仅存入系统加密钥匙串）。
#[frb]
pub fn set_bangumi_scrobbler_token(
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_bangumi_scrobbler_token(access_token.as_deref())
        .map_err(|e| e.to_string())
}

/// 写入或清除 Simkl 凭据（仅存入系统加密钥匙串）。
#[frb]
pub fn set_simkl_credentials(
    client_id: Option<String>,
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_simkl_credentials(client_id.as_deref(), access_token.as_deref())
        .map_err(|e| e.to_string())
}

/// 发起 Trakt.tv OAuth2 Device Code 授权流程。
#[frb]
pub fn trakt_request_device_code() -> std::result::Result<TraktDeviceCodeDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let code = s
        .runtime
        .block_on(s.core.trakt_request_device_code())
        .map_err(|e| e.to_string())?;
    Ok(TraktDeviceCodeDto {
        device_code: code.device_code,
        user_code: code.user_code,
        verification_url: code.verification_url,
        expires_in: code.expires_in,
        interval: code.interval,
    })
}

/// 轮询 Trakt.tv Device Code 授权状态（授权成功后自动加密保存令牌到钥匙串）。
#[frb]
pub fn trakt_poll_device_token(
    device_code: String,
) -> std::result::Result<TraktDevicePollDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let poll = s
        .runtime
        .block_on(s.core.trakt_poll_device_token(&device_code))
        .map_err(|e| e.to_string())?;
    let (status, authorized) = match poll {
        fira_enrich::TraktDevicePollResult::Pending => ("pending", false),
        fira_enrich::TraktDevicePollResult::SlowDown => ("slow_down", false),
        fira_enrich::TraktDevicePollResult::Authorized(_) => ("authorized", true),
        fira_enrich::TraktDevicePollResult::Expired => ("expired", false),
        fira_enrich::TraktDevicePollResult::Denied => ("denied", false),
    };
    Ok(TraktDevicePollDto {
        status: status.to_string(),
        authorized,
    })
}

/// 从 Trakt.tv 拉取观影历史并按 TMDB / IMDb ID 双向归并到本地 SQLite（自动处理过期/401 令牌轮换）。
#[frb]
pub fn trakt_sync_watched_history(
    limit: Option<u32>,
) -> std::result::Result<TraktSyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.trakt_sync_watched_history(limit.unwrap_or(100)))
        .map_err(|e| e.to_string())?;
    Ok(TraktSyncReportDto {
        pulled: report.pulled,
        matched: report.matched,
        updated: report.updated,
    })
}

/// 从 Trakt.tv 拉取 `/sync/playback` 暂停续播条目列表（自动处理令牌刷新）。
#[frb]
pub fn trakt_pull_playback_progress(
    limit: Option<u32>,
) -> std::result::Result<Vec<TraktPlaybackItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.trakt_pull_playback_progress(limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|item| TraktPlaybackItemDto {
            id: item.id,
            progress: item.progress,
            paused_at: item.paused_at,
            title: item.ids.title,
            year: item.ids.year,
            tmdb_id: item.ids.tmdb_id,
            imdb_id: item.ids.imdb_id,
            season: item.ids.season,
            episode: item.ids.episode,
        })
        .collect())
}

/// 删除 Trakt.tv 上指定 `playback_id` 的续播记录（`DELETE /sync/playback/{id}`）。
#[frb]
pub fn trakt_delete_playback_progress(playback_id: u64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.trakt_delete_playback_progress(playback_id))
        .map_err(|e| e.to_string())
}

/// 从 Trakt.tv 拉取 `/sync/playback` 并按 LWW 规则归并到本地 SQLite 续播进度。
#[frb]
pub fn trakt_sync_playback_progress(
    limit: Option<u32>,
) -> std::result::Result<TraktPlaybackSyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.trakt_sync_playback_progress(limit))
        .map_err(|e| e.to_string())?;
    Ok(TraktPlaybackSyncReportDto {
        pulled: report.pulled,
        matched: report.matched,
        updated: report.updated,
        skipped: report.skipped,
    })
}

/// 将条目播放进度同步上报至全部已启用的 Scrobbler 平台（`action`: `"start"` / `"pause"` / `"stop"`）。
#[frb]
pub fn scrobble_item_playback(
    item_id: i64,
    action: String,
    progress_percent: f32,
) -> std::result::Result<Vec<ScrobbleReportDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_action = match action.trim().to_ascii_lowercase().as_str() {
        "start" => fira_enrich::ScrobbleAction::Start,
        "pause" => fira_enrich::ScrobbleAction::Pause,
        "stop" => fira_enrich::ScrobbleAction::Stop,
        other => return Err(format!("invalid scrobble action: {other}")),
    };
    let reports = s
        .runtime
        .block_on(s.core.scrobble_item_playback(
            MediaItemId(item_id),
            parsed_action,
            progress_percent,
        ))
        .map_err(|e| e.to_string())?;
    Ok(reports
        .into_iter()
        .map(|r| {
            let (act, prog, watched, remote_id) = match r.outcome {
                Some(o) => (
                    Some(o.action.as_str().to_string()),
                    Some(o.progress_percent),
                    o.marked_watched,
                    o.remote_id,
                ),
                None => (None, None, false, None),
            };
            ScrobbleReportDto {
                provider: r.provider,
                action: act,
                progress_percent: prog,
                marked_watched: watched,
                remote_id,
                error: r.error,
            }
        })
        .collect())
}

fn to_bluray_chapter_dto(c: fira_scanner::BdmvChapter) -> BlurayChapterDto {
    BlurayChapterDto {
        index: c.index,
        title: c.title,
        start_ms: c.start_ms,
        end_ms: c.end_ms,
        play_item_id: c.play_item_id,
    }
}

fn to_bluray_playlist_dto(p: fira_scanner::BdmvPlaylist) -> BlurayPlaylistDto {
    let segment_count = p.play_items.len() as u32;
    let (v_streams, a_streams, s_streams) = p.primary_streams();
    let video_streams = v_streams
        .iter()
        .map(|v| {
            let parts: Vec<&str> = [
                v.resolution.as_deref(),
                v.frame_rate.as_deref(),
                v.dynamic_range.as_deref(),
            ]
            .into_iter()
            .flatten()
            .collect();
            BlurayStreamSummaryDto {
                codec: v.codec.clone(),
                detail: (!parts.is_empty()).then(|| parts.join(" ")),
                language: None,
            }
        })
        .collect();
    let audio_streams = a_streams
        .iter()
        .map(|a| BlurayStreamSummaryDto {
            codec: a.codec.clone(),
            detail: a.channels.clone(),
            language: a.language.clone(),
        })
        .collect();
    let subtitle_streams = s_streams
        .iter()
        .map(|s| BlurayStreamSummaryDto {
            codec: s.codec.clone(),
            detail: None,
            language: s.language.clone(),
        })
        .collect();
    BlurayPlaylistDto {
        playlist_id: p.playlist_id,
        name: p.name,
        version: p.version,
        duration_ms: p.total_duration_ms,
        segment_count,
        has_multi_angle: p.has_multi_angle,
        chapters: p.chapters.into_iter().map(to_bluray_chapter_dto).collect(),
        video_streams,
        audio_streams,
        subtitle_streams,
    }
}

fn to_bluray_disc_menu_dto(m: fira_scanner::BdmvDiscMenu) -> BlurayDiscMenuDto {
    BlurayDiscMenuDto {
        disc_title: m.disc_title,
        disc_language: m.disc_language,
        thumbnails: m.thumbnails.into_iter().map(|t| t.href).collect(),
        has_hdmv_menu: m.has_hdmv_menu,
        has_bdj_menu: m.has_bdj_menu,
        main_feature: m.main_feature.map(to_bluray_playlist_dto),
        alternate_editions: m
            .alternate_editions
            .into_iter()
            .map(to_bluray_playlist_dto)
            .collect(),
        extras: m.extras.into_iter().map(to_bluray_playlist_dto).collect(),
    }
}

fn to_bluray_playback_plan_dto(p: fira_core::BlurayPlaybackPlan) -> BlurayPlaybackPlanDto {
    BlurayPlaybackPlanDto {
        playlist_id: p.playlist_id,
        playlist_name: p.playlist_name,
        disc_title: p.disc_title,
        native_bd_uri: p.native_bd_uri,
        playable_uri: p.playable_uri,
        via_proxy: p.via_proxy,
        segment_urls: p.segment_urls,
        chapters: p.chapters.into_iter().map(to_bluray_chapter_dto).collect(),
        duration_ms: p.duration_ms,
    }
}

fn to_iptv_playlist_dto(p: fira_core::IptvPlaylistRecord) -> IptvPlaylistDto {
    IptvPlaylistDto {
        id: p.id,
        name: p.name,
        source_url: p.source_url,
        epg_urls: p.epg_urls,
        channel_count: p.channel_count as u64,
        updated_at: p.updated_at,
    }
}

fn to_iptv_channel_dto(c: fira_core::IptvChannel) -> IptvChannelDto {
    IptvChannelDto {
        id: c.id,
        playlist_id: c.playlist_id,
        name: c.name,
        stream_url: c.stream_url,
        tvg_id: c.tvg_id,
        tvg_name: c.tvg_name,
        tvg_logo: c.tvg_logo,
        tvg_chno: c.tvg_chno,
        group_title: c.group_title,
        catchup: c.catchup,
        catchup_source: c.catchup_source,
        catchup_days: c.catchup_days,
        user_agent: c.user_agent,
        referer: c.referer,
        extra_headers: c
            .extra_headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
        is_favorite: c.is_favorite,
    }
}

fn to_epg_program_dto(p: fira_core::EpgProgram) -> EpgProgramDto {
    EpgProgramDto {
        channel_id: p.channel_id,
        start_epoch_secs: p.start_epoch_secs,
        stop_epoch_secs: p.stop_epoch_secs,
        title: p.title,
        description: p.description,
        categories: p.categories,
    }
}

fn to_scrobbler_config_dto(c: fira_core::ScrobblerConfig) -> ScrobblerConfigDto {
    ScrobblerConfigDto {
        trakt_enabled: c.trakt_enabled,
        bangumi_enabled: c.bangumi_enabled,
        simkl_enabled: c.simkl_enabled,
        bangumi_username: c.bangumi_username,
        auto_scrobble_threshold_percent: c.auto_scrobble_threshold_percent,
    }
}

// ---------------------------------------------------------------------------
// v0.3.0: 媒体服务器零索引直连模式（Direct Mode：Jellyfin / Emby / Plex）
// ---------------------------------------------------------------------------

/// Direct Mode 媒体库 / 分区视图 DTO。
#[derive(Debug, Clone)]
pub struct DirectLibraryViewDto {
    pub source_id: i64,
    pub library_id: String,
    pub name: String,
    pub collection_type: String,
    pub item_count: Option<u32>,
    pub image_url: Option<String>,
}

/// Direct Mode 列表卡片条目摘要 DTO。
#[derive(Debug, Clone)]
pub struct DirectMediaItemDto {
    pub source_id: i64,
    pub remote_id: String,
    pub kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub subtitle: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub runtime_ms: u64,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub series_id: Option<String>,
    pub series_name: Option<String>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub child_count: Option<u32>,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
}

/// Direct Mode 首页三大聚合中心 DTO（Continue Watching / Next Up / Recently Added）。
#[derive(Debug, Clone)]
pub struct DirectHomeSectionsDto {
    pub continue_watching: Vec<DirectMediaItemDto>,
    pub next_up: Vec<DirectMediaItemDto>,
    pub recently_added: Vec<DirectMediaItemDto>,
}

/// Direct Mode 分页浏览 / 搜索结果 DTO。
#[derive(Debug, Clone)]
pub struct DirectBrowsePageDto {
    pub items: Vec<DirectMediaItemDto>,
    pub total_count: u32,
    pub offset: u32,
    pub limit: u32,
    pub has_more: bool,
}

/// Direct Mode 演职员 DTO。
#[derive(Debug, Clone)]
pub struct DirectPersonDto {
    pub name: String,
    pub role: Option<String>,
    pub kind: String,
    pub image_url: Option<String>,
}

/// Direct Mode 章节标记 DTO。
#[derive(Debug, Clone)]
pub struct DirectChapterDto {
    pub title: String,
    pub start_ms: u64,
    pub end_ms: Option<u64>,
}

/// Direct Mode 片头 / 片尾跳过区间 DTO。
#[derive(Debug, Clone)]
pub struct DirectIntroSegmentDto {
    pub kind: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub source: String,
}

/// Direct Mode 剧集季度与分集列表 DTO。
#[derive(Debug, Clone)]
pub struct DirectSeasonDto {
    pub remote_id: String,
    pub title: String,
    pub season_no: u32,
    pub episode_count: Option<u32>,
    pub poster_url: Option<String>,
    pub episodes: Vec<DirectMediaItemDto>,
}

/// Direct Mode 条目完整详情 DTO。
#[derive(Debug, Clone)]
pub struct DirectItemDetailDto {
    pub source_id: i64,
    pub remote_id: String,
    pub kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub genres: Vec<String>,
    pub runtime_ms: u64,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub series_id: Option<String>,
    pub series_name: Option<String>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub container: String,
    pub file_size: u64,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub clearlogo_url: Option<String>,
    pub streams: Vec<MediaStreamDto>,
    pub cast_and_crew: Vec<DirectPersonDto>,
    pub seasons: Vec<DirectSeasonDto>,
    pub chapters: Vec<DirectChapterDto>,
    pub segments: Vec<DirectIntroSegmentDto>,
}

/// Direct Mode 零入库即时播放会话 DTO（经本机回环 Range/HLS 代理，不含原始凭据）。
#[derive(Debug, Clone)]
pub struct PlaybackSessionDto {
    pub source_id: i64,
    pub remote_id: String,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub uri: String,
    pub via_proxy: bool,
    pub container: String,
    pub size_bytes: u64,
    pub resume_position_ms: u64,
    pub duration_ms: u64,
    pub delivery_mode: String,
    pub play_session_id: Option<String>,
    pub media_source_id: Option<String>,
    pub external_subtitles: Vec<ExternalSubtitleDto>,
    pub chapters: Vec<DirectChapterDto>,
    pub segments: Vec<DirectIntroSegmentDto>,
}

fn to_direct_media_item_dto(it: fira_core::DirectMediaItem) -> DirectMediaItemDto {
    DirectMediaItemDto {
        source_id: it.source_id.0,
        remote_id: it.remote_id,
        kind: it.kind,
        title: it.title,
        original_title: it.original_title,
        subtitle: it.subtitle,
        year: it.year,
        overview: it.overview,
        rating: it.rating,
        runtime_ms: it.runtime_ms,
        position_ms: it.position_ms,
        is_watched: it.is_watched,
        is_favorite: it.is_favorite,
        series_id: it.series_id,
        series_name: it.series_name,
        season_no: it.season_no,
        episode_no: it.episode_no,
        child_count: it.child_count,
        resolution_badge: it.resolution_badge,
        hdr_badge: it.hdr_badge,
        video_codec: it.video_codec,
        poster_url: it.poster_url,
        backdrop_url: it.backdrop_url,
    }
}

fn to_direct_chapter_dto(c: fira_core::DirectChapter) -> DirectChapterDto {
    DirectChapterDto {
        title: c.title,
        start_ms: c.start_ms,
        end_ms: c.end_ms,
    }
}

fn to_direct_segment_dto(s: fira_core::DirectIntroSegment) -> DirectIntroSegmentDto {
    DirectIntroSegmentDto {
        kind: s.kind,
        start_ms: s.start_ms,
        end_ms: s.end_ms,
        source: s.source,
    }
}

/// 列出 Jellyfin / Emby / Plex 媒体服务器上的实时媒体库 / 分区视图。
#[frb]
pub fn direct_list_libraries(
    source_id: i64,
) -> std::result::Result<Vec<DirectLibraryViewDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let libs = st
        .runtime
        .block_on(st.core.direct_list_libraries(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    Ok(libs
        .into_iter()
        .map(|v| DirectLibraryViewDto {
            source_id: v.source_id.0,
            library_id: v.library_id,
            name: v.name,
            collection_type: v.collection_type,
            item_count: v.item_count,
            image_url: v.image_url,
        })
        .collect())
}

/// 获取媒体服务器首页实时聚合中心（Continue Watching / Next Up / Recently Added）。
#[frb]
pub fn direct_get_home_sections(
    source_id: i64,
    limit: Option<u32>,
) -> std::result::Result<DirectHomeSectionsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let home = st
        .runtime
        .block_on(st.core.direct_get_home_sections(SourceId(source_id), limit))
        .map_err(|e| e.to_string())?;
    Ok(DirectHomeSectionsDto {
        continue_watching: home
            .continue_watching
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        next_up: home
            .next_up
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        recently_added: home
            .recently_added
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
    })
}

/// 实时分页浏览媒体库 / 合集 / 播放列表 / 季，或执行服务端搜索、排序与筛选。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn direct_browse_items(
    source_id: i64,
    library_id: Option<String>,
    parent_id: Option<String>,
    search_term: Option<String>,
    sort_by: Option<String>,
    filter: Option<String>,
    limit: Option<u32>,
    offset: Option<u32>,
) -> std::result::Result<DirectBrowsePageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let query = fira_core::DirectBrowseQuery {
        library_id,
        parent_id,
        search_term,
        sort_by,
        filter,
        limit,
        offset,
    };
    let page = st
        .runtime
        .block_on(st.core.direct_browse_items(SourceId(source_id), query))
        .map_err(|e| e.to_string())?;
    Ok(DirectBrowsePageDto {
        items: page
            .items
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        total_count: page.total_count,
        offset: page.offset,
        limit: page.limit,
        has_more: page.has_more,
    })
}

/// 实时获取远端条目的完整元数据、演职员、季/集、媒体流、章节与跳过区间。
#[frb]
pub fn direct_get_item_detail(
    source_id: i64,
    remote_id: String,
) -> std::result::Result<DirectItemDetailDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let d = st
        .runtime
        .block_on(
            st.core
                .direct_get_item_detail(SourceId(source_id), &remote_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(DirectItemDetailDto {
        source_id: d.source_id.0,
        remote_id: d.remote_id,
        kind: d.kind,
        title: d.title,
        original_title: d.original_title,
        year: d.year,
        overview: d.overview,
        rating: d.rating,
        genres: d.genres,
        runtime_ms: d.runtime_ms,
        position_ms: d.position_ms,
        is_watched: d.is_watched,
        is_favorite: d.is_favorite,
        series_id: d.series_id,
        series_name: d.series_name,
        season_no: d.season_no,
        episode_no: d.episode_no,
        container: d.container,
        file_size: d.file_size,
        resolution_badge: d.resolution_badge,
        hdr_badge: d.hdr_badge,
        video_codec: d.video_codec,
        poster_url: d.poster_url,
        backdrop_url: d.backdrop_url,
        clearlogo_url: d.clearlogo_url,
        streams: d
            .streams
            .into_iter()
            .map(|s| MediaStreamDto {
                index: s.index,
                kind: match s.kind {
                    StreamKind::Video => "video",
                    StreamKind::Audio => "audio",
                    StreamKind::Subtitle => "subtitle",
                }
                .to_string(),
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
        cast_and_crew: d
            .cast_and_crew
            .into_iter()
            .map(|p| DirectPersonDto {
                name: p.name,
                role: p.role,
                kind: p.kind,
                image_url: p.image_url,
            })
            .collect(),
        seasons: d
            .seasons
            .into_iter()
            .map(|s| DirectSeasonDto {
                remote_id: s.remote_id,
                title: s.title,
                season_no: s.season_no,
                episode_count: s.episode_count,
                poster_url: s.poster_url,
                episodes: s
                    .episodes
                    .into_iter()
                    .map(to_direct_media_item_dto)
                    .collect(),
            })
            .collect(),
        chapters: d.chapters.into_iter().map(to_direct_chapter_dto).collect(),
        segments: d.segments.into_iter().map(to_direct_segment_dto).collect(),
    })
}

/// 零入库即时解析远端条目的本机回环播放会话（Range 直连或 Jellyfin HLS 协商）。
#[frb]
pub fn direct_resolve_playback(
    source_id: i64,
    remote_id: String,
) -> std::result::Result<PlaybackSessionDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(
            st.core
                .direct_resolve_playback(SourceId(source_id), &remote_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(PlaybackSessionDto {
        source_id: s.source_id.0,
        remote_id: s.remote_id,
        item_uid: s.item_uid,
        title: s.title,
        subtitle: s.subtitle,
        uri: s.uri,
        via_proxy: s.via_proxy,
        container: s.container,
        size_bytes: s.size_bytes,
        resume_position_ms: s.resume_position_ms,
        duration_ms: s.duration_ms,
        delivery_mode: s.delivery_mode,
        play_session_id: s.play_session_id,
        media_source_id: s.media_source_id,
        external_subtitles: s
            .external_subtitles
            .into_iter()
            .map(|sub| ExternalSubtitleDto {
                title: sub.title,
                language: sub.language,
                format: sub.format,
                uri: sub.uri,
            })
            .collect(),
        chapters: s.chapters.into_iter().map(to_direct_chapter_dto).collect(),
        segments: s.segments.into_iter().map(to_direct_segment_dto).collect(),
    })
}

/// 实时回写 Direct Mode 播放进度（播放中 / 暂停 / 停止）。
#[frb]
pub fn direct_report_progress(
    source_id: i64,
    remote_id: String,
    position_ms: i64,
    duration_ms: i64,
    is_paused: bool,
    is_stopped: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.direct_report_progress(
            SourceId(source_id),
            &remote_id,
            position_ms,
            duration_ms,
            is_paused,
            is_stopped,
        ))
        .map_err(|e| e.to_string())
}

/// 实时切换远端条目的已看 / 未看状态。
#[frb]
pub fn direct_set_watched(
    source_id: i64,
    remote_id: String,
    watched: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .direct_set_watched(SourceId(source_id), &remote_id, watched),
        )
        .map_err(|e| e.to_string())
}

/// 实时切换远端条目的收藏状态。
#[frb]
pub fn direct_set_favorite(
    source_id: i64,
    remote_id: String,
    favorite: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .direct_set_favorite(SourceId(source_id), &remote_id, favorite),
        )
        .map_err(|e| e.to_string())
}

// =============================================================================
// Official NSFW Metadata Plugin (Default-OFF, Peach-Mitao + MHTI)
// =============================================================================

/// 官方 NSFW 元数据插件配置状态 DTO（默认全部关闭）。
#[derive(Debug, Clone)]
pub struct NsfwPluginConfigDto {
    pub plugin_id: String,
    pub enabled: bool,
    pub disclaimer_accepted_version: Option<String>,
    pub disclaimer_accepted_at: Option<i64>,
    pub tmdb_r18_enabled: bool,
    pub custom_endpoint_url: Option<String>,
    pub has_custom_endpoint_token: bool,
    pub auto_crop_poster: bool,
    pub blur_thumbnails: bool,
    pub has_vault_pin: bool,
}

/// 私有 NSFW 资料库筛选条件 DTO。
#[derive(Debug, Clone)]
pub struct NsfwLibraryFilterDto {
    pub query: Option<String>,
    pub actor: Option<String>,
    pub studio: Option<String>,
    pub series: Option<String>,
    pub subtitled_only: bool,
    pub uncensored_only: bool,
    pub kind: Option<String>,
    pub sort_by: String,
    pub limit: u32,
    pub offset: u32,
}

/// 私有 NSFW 资料库单个分面计数 DTO。
#[derive(Debug, Clone)]
pub struct NsfwFacetCountDto {
    pub name: String,
    pub count: u64,
}

/// 私有 NSFW 资料库全部分面统计 DTO。
#[derive(Debug, Clone)]
pub struct NsfwFacetsDto {
    pub total_items: u64,
    pub actors: Vec<NsfwFacetCountDto>,
    pub studios: Vec<NsfwFacetCountDto>,
    pub series: Vec<NsfwFacetCountDto>,
    pub subtitled_count: u64,
    pub uncensored_count: u64,
    pub ova_count: u64,
}

/// 单条媒体条目的 NSFW 扩展元数据 DTO。
#[derive(Debug, Clone)]
pub struct NsfwItemMetadataDto {
    pub item_id: i64,
    pub is_nsfw: bool,
    pub release_code: Option<String>,
    pub studio_name: Option<String>,
    pub series_name: Option<String>,
    pub subkind: String,
    pub subtitled_c: bool,
    pub uncensored_u: bool,
    pub vr: bool,
    pub four_k: bool,
    pub leak: bool,
    pub part_index: Option<u32>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub extra_tags: Vec<String>,
    pub actors: Vec<String>,
}

/// 私有 NSFW 资料库条目 DTO（基础媒体摘要 + 番号/制片商/系列/标签/出演者）。
#[derive(Debug, Clone)]
pub struct NsfwMediaItemDto {
    pub item: MediaItemDto,
    pub release_code: Option<String>,
    pub studio_name: Option<String>,
    pub series_name: Option<String>,
    pub subkind: String,
    pub subtitled_c: bool,
    pub uncensored_u: bool,
    pub vr: bool,
    pub four_k: bool,
    pub leak: bool,
    pub part_index: Option<u32>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub extra_tags: Vec<String>,
    pub actors: Vec<String>,
}

/// 用户自建 MetaTube / MHTI 兼容元数据后端单条检索结果 DTO。
#[derive(Debug, Clone)]
pub struct CustomNsfwMetadataMatchDto {
    pub provider: String,
    pub number: String,
    pub title: String,
    pub original_title: Option<String>,
    pub summary: Option<String>,
    pub release_date: Option<String>,
    pub year: Option<i32>,
    pub rating: Option<f32>,
    pub studio: Option<String>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub series: Option<String>,
    pub actors: Vec<String>,
    pub genres: Vec<String>,
    pub thumb_url: Option<String>,
    pub cover_url: Option<String>,
}

/// TMDB R18（`include_adult=true`）可见性诊断结果 DTO。
#[derive(Debug, Clone)]
pub struct TmdbR18ProbeDto {
    pub ok: bool,
    pub adult_results_visible: bool,
    pub result_count: u32,
    pub message: String,
}

fn to_nsfw_plugin_config_dto(c: fira_core::NsfwPluginConfig) -> NsfwPluginConfigDto {
    NsfwPluginConfigDto {
        plugin_id: c.plugin_id,
        enabled: c.enabled,
        disclaimer_accepted_version: c.disclaimer_accepted_version,
        disclaimer_accepted_at: c.disclaimer_accepted_at,
        tmdb_r18_enabled: c.tmdb_r18_enabled,
        custom_endpoint_url: c.custom_endpoint_url,
        has_custom_endpoint_token: c.has_custom_endpoint_token,
        auto_crop_poster: c.auto_crop_poster,
        blur_thumbnails: c.blur_thumbnails,
        has_vault_pin: c.has_vault_pin,
    }
}

fn to_nsfw_media_item_dto(m: fira_core::NsfwMediaItem) -> NsfwMediaItemDto {
    NsfwMediaItemDto {
        item: to_media_dto(m.summary),
        release_code: m.release_code,
        studio_name: m.studio_name,
        series_name: m.series_name,
        subkind: m.tags.subkind.as_str().to_string(),
        subtitled_c: m.tags.subtitled_c,
        uncensored_u: m.tags.uncensored_u,
        vr: m.tags.vr,
        four_k: m.tags.four_k,
        leak: m.tags.leak,
        part_index: m.tags.part_index,
        maker: m.tags.maker,
        label: m.tags.label,
        extra_tags: m.tags.extra_tags,
        actors: m.actors,
    }
}

fn to_nsfw_item_metadata_dto(m: fira_core::NsfwItemMetadata) -> NsfwItemMetadataDto {
    NsfwItemMetadataDto {
        item_id: m.item_id.0,
        is_nsfw: m.is_nsfw,
        release_code: m.release_code,
        studio_name: m.studio_name,
        series_name: m.series_name,
        subkind: m.tags.subkind.as_str().to_string(),
        subtitled_c: m.tags.subtitled_c,
        uncensored_u: m.tags.uncensored_u,
        vr: m.tags.vr,
        four_k: m.tags.four_k,
        leak: m.tags.leak,
        part_index: m.tags.part_index,
        maker: m.tags.maker,
        label: m.tags.label,
        extra_tags: m.tags.extra_tags,
        actors: m.actors,
    }
}

/// 读取官方 NSFW 元数据插件当前配置与启用状态。
#[frb]
pub fn get_nsfw_plugin_config() -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.get_nsfw_plugin_config())
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}

/// 启用或禁用官方 NSFW 元数据插件（启用时强制校验非空 `disclaimer_accepted_version`）。
#[frb]
pub fn set_nsfw_plugin_enabled(
    enabled: bool,
    disclaimer_accepted_version: Option<String>,
) -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(
            st.core
                .set_nsfw_plugin_enabled(enabled, disclaimer_accepted_version),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}

/// 更新官方 NSFW 插件设置（TMDB R18、自定义后端 URL、自动右侧裁剪海报、隐私模糊缩略图）。
#[frb]
pub fn update_nsfw_plugin_config(
    tmdb_r18: bool,
    custom_endpoint_url: Option<String>,
    auto_crop_poster: bool,
    blur_thumbnails: bool,
) -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.update_nsfw_plugin_config(
            tmdb_r18,
            custom_endpoint_url,
            auto_crop_poster,
            blur_thumbnails,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}

/// 设置或清除自定义 NSFW 元数据后端的可选 Bearer Token（仅保存于系统加密钥匙串）。
#[frb]
pub fn set_nsfw_custom_endpoint_token(token: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_nsfw_custom_endpoint_token(token.as_deref())
        .map_err(|e| e.to_string())
}

/// 设置或清除私有库 PIN 码（加盐 SHA-256 持久化），返回设置后是否启用 PIN。
#[frb]
pub fn set_nsfw_vault_pin(pin: Option<String>) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_nsfw_vault_pin(pin))
        .map_err(|e| e.to_string())
}

/// 校验私有库 PIN 码。
#[frb]
pub fn verify_nsfw_vault_pin(pin: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.verify_nsfw_vault_pin(&pin))
        .map_err(|e| e.to_string())
}

/// 查询私有 NSFW 资料库（插件关闭时严格返回空列表）。
#[frb]
pub fn list_nsfw_media(
    filter: NsfwLibraryFilterDto,
) -> std::result::Result<Vec<NsfwMediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let core_filter = fira_core::NsfwLibraryFilter {
        query: filter.query,
        actor: filter.actor,
        studio: filter.studio,
        series: filter.series,
        subtitled_only: filter.subtitled_only,
        uncensored_only: filter.uncensored_only,
        kind: filter.kind,
        sort_by: fira_core::NsfwSortBy::parse(&filter.sort_by),
        limit: filter.limit,
        offset: filter.offset,
    };
    let items = st
        .runtime
        .block_on(st.core.list_nsfw_media(core_filter))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_nsfw_media_item_dto).collect())
}

/// 获取私有 NSFW 资料库演员 / 制片商 / 系列分面与统计计数（插件关闭时严格返回空统计）。
#[frb]
pub fn list_nsfw_facets() -> std::result::Result<NsfwFacetsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let facets = st
        .runtime
        .block_on(st.core.list_nsfw_facets())
        .map_err(|e| e.to_string())?;
    Ok(NsfwFacetsDto {
        total_items: facets.total_items,
        actors: facets
            .actors
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        studios: facets
            .studios
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        series: facets
            .series
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        subtitled_count: facets.subtitled_count,
        uncensored_count: facets.uncensored_count,
        ova_count: facets.ova_count,
    })
}

/// 读取单条媒体条目的 NSFW 扩展元数据（插件关闭时返回 `None`）。
#[frb]
pub fn get_nsfw_item_metadata(
    item_id: i64,
) -> std::result::Result<Option<NsfwItemMetadataDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let meta = st
        .runtime
        .block_on(st.core.get_nsfw_item_metadata(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(meta.map(to_nsfw_item_metadata_dto))
}

/// 将单条媒体条目移入或移出私有 NSFW 资料库。
#[frb]
pub fn set_item_nsfw(item_id: i64, is_nsfw: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_item_nsfw(MediaItemId(item_id), is_nsfw))
        .map_err(|e| e.to_string())
}

/// 将整个媒体源及其下条目移入或移出私有 NSFW 资料库，返回受影响条目数。
#[frb]
pub fn set_source_nsfw(source_id: i64, is_nsfw: bool) -> std::result::Result<u64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_source_nsfw(SourceId(source_id), is_nsfw))
        .map_err(|e| e.to_string())
}

/// 读取媒体源是否已标记为私有 NSFW 资料库源。
#[frb]
pub fn get_source_nsfw(source_id: i64) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.get_source_nsfw(SourceId(source_id)))
        .map_err(|e| e.to_string())
}

/// 从条目的本地横版剧照 / `fanart.jpg` 裁剪右侧 47.2% 竖版海报并返回缓存 WebP 路径。
#[frb]
pub fn crop_nsfw_poster_from_fanart(
    item_id: i64,
    width_ratio: Option<f32>,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .crop_nsfw_poster_from_fanart(MediaItemId(item_id), width_ratio),
        )
        .map_err(|e| e.to_string())
}

/// 诊断 TMDB 凭据的 R18（`include_adult=true`）可见性（要求官方 NSFW 插件与 TMDB R18 双开启）。
#[frb]
pub fn test_tmdb_r18_visibility() -> std::result::Result<TmdbR18ProbeDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let res = st
        .runtime
        .block_on(st.core.test_tmdb_r18_visibility())
        .map_err(|e| e.to_string())?;
    Ok(TmdbR18ProbeDto {
        ok: res.ok,
        adult_results_visible: res.adult_results_visible,
        result_count: res.result_count as u32,
        message: res.message,
    })
}

/// 向用户配置的自建 MetaTube / MHTI 兼容 HTTP 元数据后端检索指定番号或标题。
#[frb]
pub fn fetch_custom_nsfw_metadata(
    code: String,
) -> std::result::Result<Vec<CustomNsfwMetadataMatchDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let matches = st
        .runtime
        .block_on(st.core.fetch_custom_nsfw_metadata(&code))
        .map_err(|e| e.to_string())?;
    Ok(matches
        .into_iter()
        .map(|m| CustomNsfwMetadataMatchDto {
            provider: m.provider,
            number: m.number,
            title: m.title,
            original_title: m.original_title,
            summary: m.summary,
            release_date: m.release_date,
            year: m.year,
            rating: m.rating,
            studio: m.studio,
            maker: m.maker,
            label: m.label,
            series: m.series,
            actors: m.actors,
            genres: m.genres,
            thumb_url: m.thumb_url,
            cover_url: m.cover_url,
        })
        .collect())
}

/// 列出指定渠道下可见的全部插件（包含默认关闭的官方 NSFW 插件；`app_store` 渠道始终隐藏）。
#[frb]
pub fn list_plugins_for_channel_with_official(
    channel: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = fira_core::DistributionChannel::parse(&channel)
        .ok_or_else(|| format!("unknown distribution channel: {channel}"))?;
    let plugins = st
        .runtime
        .block_on(st.core.list_plugins_for_channel_with_official(parsed));
    Ok(plugins
        .into_iter()
        .map(|p| InstalledPluginDto {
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
        })
        .collect())
}

fn to_user_profile_dto(p: fira_core::UserProfile) -> UserProfileDto {
    UserProfileDto {
        id: p.id,
        uid: p.uid,
        name: p.name,
        avatar_color: p.avatar_color,
        is_kids: p.is_kids,
        max_rating: p.max_rating,
        has_pin: p.has_pin,
        created_at: p.created_at,
        updated_at: p.updated_at,
    }
}

fn to_profile_watch_progress_dto(p: fira_core::ProfileWatchProgress) -> ProfileWatchProgressDto {
    ProfileWatchProgressDto {
        profile_id: p.profile_id,
        media_uid: p.media_uid,
        position_ms: p.position_ms,
        duration_ms: p.duration_ms,
        is_watched: p.is_watched,
        play_count: p.play_count,
        last_played_at: p.last_played_at,
    }
}

/// 列出全部家庭用户档案（默认 `"owner"` 主档案排在最前）。
#[frb]
pub fn list_profiles() -> std::result::Result<Vec<UserProfileDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_profiles())
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_user_profile_dto).collect())
}

/// 获取当前激活的家庭用户档案（若未设置或已删除，自动回退到 `"owner"`）。
#[frb]
pub fn get_active_profile() -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.get_active_profile())
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}

/// 切换当前激活的家庭用户档案。
#[frb]
pub fn set_active_profile(profile_id: i64) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.set_active_profile(profile_id))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}

/// 新建家庭用户档案（含儿童模式、最高内容分级及可选 4+ 位 PIN）。
#[frb]
pub fn create_profile(
    name: String,
    avatar_color: Option<String>,
    is_kids: bool,
    max_rating: Option<String>,
    pin: Option<String>,
) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.create_profile(fira_core::CreateProfileInput {
            name,
            avatar_color,
            is_kids,
            max_rating,
            pin,
        }))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}

/// 更新家庭用户档案属性（`clear_max_rating` / `clear_pin` 为 `true` 时清除对应配置）。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn update_profile(
    profile_id: i64,
    name: Option<String>,
    avatar_color: Option<String>,
    is_kids: Option<bool>,
    max_rating: Option<String>,
    clear_max_rating: bool,
    pin: Option<String>,
    clear_pin: bool,
) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rating_update = if clear_max_rating {
        Some(None)
    } else {
        max_rating.map(Some)
    };
    let pin_update = if clear_pin { Some(None) } else { pin.map(Some) };
    let profile = st
        .runtime
        .block_on(st.core.update_profile(
            profile_id,
            fira_core::UpdateProfileInput {
                name,
                avatar_color,
                is_kids,
                max_rating: rating_update,
                pin: pin_update,
            },
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}

/// 删除家庭用户档案（默认 `"owner"` 主档案不可删除）。
#[frb]
pub fn delete_profile(profile_id: i64) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_profile(profile_id))
        .map_err(|e| e.to_string())
}

/// 校验家庭档案的访问 PIN（未设 PIN 时返回 `true`）。
#[frb]
pub fn verify_profile_pin(profile_id: i64, pin: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.verify_profile_pin(profile_id, pin))
        .map_err(|e| e.to_string())
}

/// 按档案列出影视条目（带儿童/分级过滤与独立进度）。
#[frb]
pub fn list_media_for_profile(
    profile_id: i64,
    kind: Option<String>,
    query: Option<String>,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = kind.as_deref().and_then(MediaKind::parse);
    let items = st
        .runtime
        .block_on(
            st.core
                .list_media_for_profile(profile_id, parsed_kind, query, limit, offset),
        )
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 按档案列出「继续观看」条目（带儿童/分级过滤与独立进度）。
#[frb]
pub fn list_continue_watching_for_profile(
    profile_id: i64,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(
            st.core
                .list_continue_watching_for_profile(profile_id, limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 列出指定档案的全部观影进度记录。
#[frb]
pub fn list_profile_progress(
    profile_id: i64,
    limit: u32,
) -> std::result::Result<Vec<ProfileWatchProgressDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_profile_progress(profile_id, limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(to_profile_watch_progress_dto)
        .collect())
}

/// 保存指定档案的观影进度记录。
#[frb]
pub fn save_profile_progress(
    profile_id: i64,
    media_uid: String,
    position_ms: u64,
    duration_ms: u64,
    is_watched: Option<bool>,
) -> std::result::Result<ProfileWatchProgressDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let saved = st
        .runtime
        .block_on(st.core.save_profile_progress(
            profile_id,
            fira_core::SaveProfileProgressInput {
                media_uid,
                position_ms,
                duration_ms,
                is_watched,
                last_played_at: None,
            },
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_profile_watch_progress_dto(saved))
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod extended_bridge_tests {
    use super::*;

    #[test]
    fn extended_bridge_end_to_end_flows() {
        let base = std::env::temp_dir().join(format!("fira_bridge_e2e_{}", std::process::id()));
        let data_dir = base.join("data");
        let media_dir = base.join("media");
        let _ = std::fs::remove_dir_all(&base);
        std::fs::create_dir_all(&media_dir).expect("mkdir media");

        // 准备一部带 NFO 与本地侧车弹幕的测试电影
        std::fs::write(
            media_dir.join("Inception (2010) 2160p HDR10.mkv"),
            b"dummy-mkv",
        )
        .expect("write mkv");
        std::fs::write(
            media_dir.join("Inception (2010) 2160p HDR10.xml"),
            r#"<i><d p="12.5,1,25,16777215,1700000000,0,abc,1">梦境开始</d></i>"#,
        )
        .expect("write danmaku");
        std::fs::write(
            media_dir.join("movie.nfo"),
            r#"<?xml version="1.0" encoding="utf-8"?>
            <movie>
              <title>盗梦空间</title>
              <year>2010</year>
              <rating>8.8</rating>
              <uniqueid type="tmdb">27205</uniqueid>
              <genre>科幻</genre>
              <director>Christopher Nolan</director>
              <actor><name>Leonardo DiCaprio</name></actor>
            </movie>"#,
        )
        .expect("write nfo");

        let port = init_core(data_dir.to_string_lossy().to_string()).expect("init_core");
        assert!(port > 0);

        // 凭据写入与清除不报错
        set_opensubtitles_api_key(Some("os-test-key".into())).expect("set os key");
        set_dandanplay_credentials(Some("dd-id".into()), Some("dd-sec".into())).expect("set dd");
        set_ai_translator_api_key(Some("ai-key".into())).expect("set ai");
        set_opensubtitles_api_key(None).expect("clear os key");

        // 公有领域内置规则与商店渠道插件过滤
        let rule_json = builtin_public_domain_rule_json();
        assert!(rule_json.contains("archive.org"));
        let store_plugins = list_plugins_for_channel("app_store".into()).expect("store plugins");
        assert!(store_plugins.is_empty());

        // 添加本机源并扫描入库
        let sid = add_source(
            "local".into(),
            "TestMedia".into(),
            media_dir.to_string_lossy().to_string(),
            String::new(),
            None,
            None,
            None,
        )
        .expect("add_source");
        scan_source(sid, false).expect("scan_source");

        // 筛选 + 类型 + 演职员 + 多版本
        let genres = list_genres().expect("list_genres");
        assert!(genres.iter().any(|g| g.name == "科幻"));

        let filtered = list_items_filtered(LibraryFilterDto {
            kind: "movie".into(),
            genre: Some("科幻".into()),
            year_min: Some(2005),
            year_max: Some(2015),
            hdr_only: true,
            min_resolution_height: Some(2160),
            watched_state: "unwatched".into(),
            favorites_only: false,
            sort_by: "rating_desc".into(),
            limit: 20,
            offset: 0,
        })
        .expect("list_items_filtered");
        assert_eq!(filtered.len(), 1);
        let item_id = filtered[0].id;

        let credits = list_item_credits(item_id).expect("list_item_credits");
        assert_eq!(credits.len(), 2);
        let nolan_id = find_person_by_name("Christopher Nolan".into())
            .expect("find_person")
            .expect("nolan id");
        let nolan = get_person_detail(nolan_id).expect("get_person_detail");
        assert_eq!(nolan.credits.len(), 1);

        let versions = list_item_versions(item_id).expect("list_item_versions");
        assert_eq!(versions.len(), 1);
        let best = select_best_version(item_id, true)
            .expect("select_best_version")
            .expect("best exists");
        assert!(best.is_local);

        // 本地侧车弹幕拉取
        let dm = fetch_danmaku_for_item(item_id, false).expect("fetch_danmaku");
        assert_eq!(dm.source, "sidecar_xml");
        assert_eq!(dm.comments.len(), 1);
        assert_eq!(dm.comments[0].text, "梦境开始");

        // 手动保存片头跳过并读取
        let intro = save_manual_intro_segment(item_id, "intro".into(), 10_000, 95_000)
            .expect("save_manual_intro");
        assert_eq!(intro.kind, "intro");
        let segs = get_intro_segments_for_item(item_id).expect("get_intro_segments");
        assert_eq!(segs.len(), 1);
        assert_eq!(segs[0].start_ms, 10_000);

        // NFO 原子写回（首次写入同名 nfo，二次 overwrite=false 跳过）
        let first_write = write_nfo_for_item(item_id, false).expect("write_nfo 1");
        assert_eq!(first_write.outcome, "written");
        let second_write = write_nfo_for_item(item_id, false).expect("write_nfo 2");
        assert_eq!(second_write.outcome, "skipped_existing");

        // 离线智能清理与续集规划（无异常）
        let cleaned = auto_clean_watched_downloads().expect("auto_clean");
        assert!(cleaned.is_empty());
        let planned = plan_next_unwatched_episodes(item_id, 3).expect("plan_next");
        assert!(planned.is_empty());

        // Kazumi 规则导入 -> 列出 -> 商店渠道隐藏 -> 禁用 -> 导出 -> 删除（仅使用合成 example.invalid 夹具）
        let sample_kazumi_json = r#"{
            "api": "1",
            "type": "anime",
            "name": "Synthetic Fixture Rule",
            "version": "1.0",
            "muliSources": true,
            "useWebview": false,
            "useNativePlayer": true,
            "usePost": false,
            "baseURL": "https://fixture.example.invalid",
            "searchURL": "https://fixture.example.invalid/search?q=@keyword",
            "searchList": "//div[@class='card']",
            "searchName": ".//a/text()",
            "searchResult": ".//a/@href",
            "chapterRoads": "//ul[@class='road']",
            "chapterResult": ".//a"
        }"#;
        let imported = kazumi_import_rule_json(sample_kazumi_json.into()).expect("kazumi import");
        assert_eq!(imported.len(), 1);
        let rule_id = imported[0].id.clone();
        assert!(imported[0].enabled);
        assert!(imported[0].multi_sources);

        let all_rules = kazumi_list_rules().expect("kazumi list");
        assert_eq!(all_rules.len(), 1);
        assert_eq!(all_rules[0].name, "Synthetic Fixture Rule");

        let open_rules =
            kazumi_list_rules_for_channel("open_source".into()).expect("kazumi open_source");
        assert_eq!(open_rules.len(), 1);
        let store_rules =
            kazumi_list_rules_for_channel("app_store".into()).expect("kazumi app_store");
        assert!(store_rules.is_empty());

        let disabled = kazumi_set_rule_enabled(rule_id.clone(), false).expect("kazumi disable");
        assert!(!disabled.enabled);

        let exported = kazumi_export_rule_json(rule_id.clone()).expect("kazumi export");
        assert!(exported.contains("fixture.example.invalid"));

        let deleted = kazumi_delete_rule(rule_id).expect("kazumi delete");
        assert!(deleted);
        assert!(kazumi_list_rules()
            .expect("kazumi list after delete")
            .is_empty());

        // Wave 4: IPTV 导入 -> 分组 -> 收藏 -> XMLTV EPG -> 播放解析 -> 删除（仅合成 example.invalid）
        let m3u = "#EXTM3U\n\
#EXTINF:-1 tvg-id=\"ch1\" group-title=\"News\",Synthetic News HD\n\
#EXTVLCOPT:http-user-agent=FiraLive/1.0\n\
https://live.example.invalid/news/index.m3u8\n";
        let pl = iptv_import_m3u_text("Test IPTV".into(), m3u.into(), None).expect("iptv import");
        assert_eq!(pl.channel_count, 1);
        assert_eq!(iptv_list_playlists().expect("iptv playlists").len(), 1);
        assert_eq!(
            iptv_list_groups(Some(pl.id.clone())).expect("iptv groups"),
            vec!["News".to_string()]
        );
        let chs = iptv_list_channels(Some(pl.id.clone()), Some("News".into()), None, false)
            .expect("iptv channels");
        assert_eq!(chs.len(), 1);
        assert!(iptv_toggle_favorite(chs[0].id.clone()).expect("iptv fav"));

        let epg_xml = r#"<?xml version="1.0" encoding="UTF-8"?>
        <tv>
          <channel id="ch1"><display-name>Synthetic News HD</display-name></channel>
          <programme start="20261223100000 +0000" stop="20261223110000 +0000" channel="ch1">
            <title>Morning Bulletin</title>
          </programme>
          <programme start="20261223110000 +0000" stop="20261223120000 +0000" channel="ch1">
            <title>Noon Report</title>
          </programme>
        </tv>"#;
        let prog_count = iptv_load_epg_xml(epg_xml.into()).expect("load epg");
        assert_eq!(prog_count, 2);
        // 2026-12-23T10:30:00Z = 1798021800
        let nn = iptv_get_now_next(chs[0].id.clone(), 1_798_021_800).expect("now next");
        assert_eq!(
            nn.now.as_ref().map(|p| p.title.as_str()),
            Some("Morning Bulletin")
        );
        assert_eq!(
            nn.next.as_ref().map(|p| p.title.as_str()),
            Some("Noon Report")
        );

        let playback = iptv_resolve_playback(chs[0].id.clone()).expect("iptv playback");
        assert!(playback.via_proxy);
        assert!(playback.uri.starts_with("http://127.0.0.1:"));
        assert!(iptv_delete_playlist(pl.id).expect("iptv delete"));

        // Wave 4: Scrobbler 配置与凭据状态（绝不泄露明文）
        let saved_cfg = save_scrobbler_config(ScrobblerConfigDto {
            trakt_enabled: true,
            bangumi_enabled: true,
            simkl_enabled: false,
            bangumi_username: Some("demo_user".into()),
            auto_scrobble_threshold_percent: 88.0,
        })
        .expect("save scrobbler");
        assert!(saved_cfg.trakt_enabled);
        assert_eq!(
            get_scrobbler_config()
                .expect("get scrobbler")
                .bangumi_username
                .as_deref(),
            Some("demo_user")
        );
        set_trakt_credentials(
            Some("trakt-cid".into()),
            Some("trakt-sec".into()),
            Some("trakt-tok".into()),
        )
        .expect("set trakt");
        set_bangumi_scrobbler_token(Some("bgm-pat".into())).expect("set bgm");
        set_simkl_credentials(Some("simkl-cid".into()), Some("simkl-tok".into()))
            .expect("set simkl");
        let cred_st = scrobbler_credential_status().expect("cred status");
        assert!(cred_st.has_trakt_client_id);
        assert!(cred_st.has_trakt_access_token);
        assert!(cred_st.has_bangumi_access_token);
        assert!(cred_st.has_simkl_access_token);
        set_trakt_credentials(None, None, None).expect("clear trakt");
        set_bangumi_scrobbler_token(None).expect("clear bgm");
        set_simkl_credentials(None, None).expect("clear simkl");

        // Wave 4: .strm 本地快捷方式解析
        let strm_file = media_dir.join("Remote.strm");
        std::fs::write(
            &strm_file,
            "#EXTVLCOPT:http-user-agent=FiraStrm/1.0\nhttps://stream.example.invalid/demo.m3u8\n",
        )
        .expect("write strm");
        let resolved_strm =
            resolve_strm_local(strm_file.to_string_lossy().to_string()).expect("resolve strm");
        assert!(resolved_strm.via_proxy);
        assert_eq!(
            resolved_strm.raw_target,
            "https://stream.example.invalid/demo.m3u8"
        );

        // Wave 6: Jellyfin 后端对齐（Next Up / More Like This / 批量标记季已看 / Trickplay 帧查询）
        let show_dir = media_dir.join("Frieren");
        std::fs::create_dir_all(&show_dir).expect("mkdir show");
        std::fs::write(show_dir.join("Frieren.S01E01.mkv"), b"ep1").expect("write ep1");
        std::fs::write(show_dir.join("Frieren.S01E02.mkv"), b"ep2").expect("write ep2");
        std::fs::write(show_dir.join("Frieren.S02E01.mkv"), b"ep3").expect("write ep3");
        // 同类科幻片用于 More Like This 验证
        std::fs::write(media_dir.join("Interstellar (2014).mkv"), b"interstellar")
            .expect("write interstellar");
        std::fs::write(
            media_dir.join("Interstellar (2014).nfo"),
            r#"<movie><title>星际穿越</title><year>2014</year><genre>科幻</genre><director>Christopher Nolan</director></movie>"#,
        )
        .expect("write interstellar nfo");
        // 为 Inception 添加 WebVTT Trickplay 侧车
        std::fs::write(
            media_dir.join("Inception (2010) 2160p HDR10.trickplay.vtt"),
            "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\nsprite_0.jpg#xywh=160,90,320,180\n",
        )
        .expect("write vtt");
        std::fs::write(
            media_dir.join("sprite_0.jpg"),
            b"\xFF\xD8\xFF\xE0IMG\xFF\xD9",
        )
        .expect("write sprite");

        scan_source(sid, false).expect("rescan");

        // 1. More Like This: Inception -> Interstellar
        let similar = list_similar_items(item_id, 5).expect("list_similar_items");
        assert!(similar.iter().any(|m| m.title == "星际穿越"));

        // 2. Bulk mark Season 1 watched -> Next Up points to S02E01
        let series_list = list_media(Some("series".into()), 10, 0).expect("list series");
        let frieren_id = series_list
            .iter()
            .find(|s| s.title.contains("Frieren"))
            .expect("frieren")
            .id;
        let marked_s1 =
            mark_series_or_season_watched(frieren_id, Some(1), true).expect("mark s1 watched");
        assert_eq!(marked_s1, 2);

        let next_up = list_next_up_episodes(5).expect("list_next_up_episodes");
        assert_eq!(next_up.len(), 1);
        assert_eq!(next_up[0].season_no, Some(2));
        assert_eq!(next_up[0].episode_no, Some(1));

        let unmarked =
            mark_series_or_season_watched(frieren_id, None, false).expect("unmark series");
        assert_eq!(unmarked, 3);
        assert!(list_next_up_episodes(5)
            .expect("next_up after unmark")
            .is_empty());

        // 3. Trickplay WebVTT frame lookup over FRB
        let tp = get_trickplay_frame_for_item(item_id, 3_500)
            .expect("get_trickplay_frame_for_item")
            .expect("trickplay frame");
        assert_eq!(tp.kind, "sprite");
        assert_eq!((tp.x, tp.y, tp.w, tp.h), (160, 90, 320, 180));
        assert!(tp
            .image_url
            .as_deref()
            .is_some_and(|u| u.starts_with("http://127.0.0.1:")));

        // Wave 10: 持久化日志目录 + VLC 风格本机媒体目录自动发现
        let log_dir = get_log_dir().expect("get_log_dir");
        assert!(std::path::Path::new(&log_dir).is_dir());
        let _discovered = discover_local_media_folders().expect("discover_local_media_folders");

        // Wave 11 (LIB-10): Optical Disc / BDMV health_issues via additive kind string
        let bdmv_root = media_dir.join("Solaris_UHD").join("BDMV");
        std::fs::create_dir_all(&bdmv_root).expect("mkdir bdmv");
        std::fs::write(bdmv_root.join("index.bdmv"), b"INDX0300").expect("write index.bdmv");
        scan_source(sid, false).expect("rescan with bdmv");
        let optical = health_issues("optical_disc".into(), 50).expect("health optical_disc");
        assert_eq!(optical.len(), 1);
        assert_eq!(optical[0].kind, "optical_disc");
        assert!(optical[0].path.ends_with("BDMV/index.bdmv"));
        let bdmv_alias = health_issues("bdmv".into(), 50).expect("health bdmv alias");
        assert_eq!(bdmv_alias.len(), 1);

        // v0.3.0: Zero-Index Direct Mode over FRB API
        // 1. Local source rejects scan_mode = "direct"
        assert!(set_source_scan_mode(sid, "direct".into()).is_err());

        // 2. Jellyfin Direct Mode source over lightweight local HTTP mock
        let mock_listener = std::net::TcpListener::bind("127.0.0.1:0").expect("bind mock jf");
        let mock_addr = mock_listener.local_addr().expect("mock addr");
        let mock_handle = std::thread::spawn(move || {
            use std::io::{Read, Write};
            for _ in 0..8 {
                let Ok((mut sock, _)) = mock_listener.accept() else {
                    break;
                };
                let mut buf = [0u8; 4096];
                let n = sock.read(&mut buf).unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..n]);
                let first_line = req.lines().next().unwrap_or("");
                let (status, body) = if first_line.contains("GET /Users/Me") {
                    ("200 OK", r#"{"Id":"u1","Name":"demo"}"#)
                } else if first_line.contains("GET ") && first_line.contains("/Views") {
                    (
                        "200 OK",
                        r#"{"Items":[{"Id":"lib1","Name":"Movies","CollectionType":"movies","ChildCount":12}]}"#,
                    )
                } else if first_line.contains("POST ")
                    && (first_line.contains("/PlayedItems/m1")
                        || first_line.contains("/FavoriteItems/m1")
                        || first_line.contains("/Sessions/Playing/Progress"))
                {
                    ("204 No Content", "")
                } else {
                    ("200 OK", r#"{"Items":[],"TotalRecordCount":0}"#)
                };
                let resp = format!(
                    "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                let _ = sock.write_all(resp.as_bytes());
                if first_line.contains("/FavoriteItems/m1") {
                    break;
                }
            }
        });

        set_credential("cred-direct-jf".into(), "bridge-secret-tok".into())
            .expect("set direct cred");
        let jf_sid = add_source(
            "jellyfin".into(),
            "Direct JF".into(),
            format!("http://{mock_addr}"),
            String::new(),
            Some("demo".into()),
            Some("cred-direct-jf".into()),
            None,
        )
        .expect("add direct jf source");
        set_source_scan_mode(jf_sid, "direct".into()).expect("set direct mode");
        assert_eq!(
            get_source_scan_mode(jf_sid).expect("get direct mode"),
            "direct"
        );
        let libs = direct_list_libraries(jf_sid).expect("direct_list_libraries");
        assert_eq!(libs.len(), 1);
        assert_eq!(libs[0].library_id, "lib1");
        assert_eq!(libs[0].collection_type, "movies");
        direct_report_progress(jf_sid, "m1".into(), 10_000, 100_000, false, false)
            .expect("direct_report_progress");
        direct_set_watched(jf_sid, "m1".into(), true).expect("direct_set_watched");
        direct_set_favorite(jf_sid, "m1".into(), true).expect("direct_set_favorite");
        let _ = mock_handle.join();

        // Official NSFW Metadata Plugin FRB end-to-end verification
        let init_cfg = get_nsfw_plugin_config().expect("get_nsfw_plugin_config");
        assert!(!init_cfg.enabled);
        assert!(set_nsfw_plugin_enabled(true, None).is_err());
        assert!(list_plugins_for_channel_with_official("app_store".into())
            .expect("appstore plugins")
            .iter()
            .all(|p| p.id != fira_core::OFFICIAL_NSFW_PLUGIN_ID));
        assert!(list_plugins_for_channel_with_official("open_source".into())
            .expect("oss plugins")
            .iter()
            .any(|p| p.id == fira_core::OFFICIAL_NSFW_PLUGIN_ID && !p.enabled));

        let enabled_cfg = set_nsfw_plugin_enabled(true, Some("1.0".into())).expect("enable nsfw");
        assert!(enabled_cfg.enabled);
        assert!(set_nsfw_vault_pin(Some("1357".into())).expect("set pin"));
        assert!(verify_nsfw_vault_pin("1357".into()).expect("verify pin ok"));
        assert!(!verify_nsfw_vault_pin("0000".into()).expect("verify pin bad"));
        assert!(!set_nsfw_vault_pin(None).expect("clear pin"));
        set_item_nsfw(item_id, true).expect("mark item nsfw");
        assert!(list_nsfw_media(NsfwLibraryFilterDto {
            query: None,
            actor: None,
            studio: None,
            series: None,
            subtitled_only: false,
            uncensored_only: false,
            kind: None,
            sort_by: "added_desc".into(),
            limit: 20,
            offset: 0,
        })
        .expect("list_nsfw_media")
        .iter()
        .any(|m| m.item.id == item_id));
        let meta = get_nsfw_item_metadata(item_id)
            .expect("get_nsfw_item_metadata")
            .expect("meta present");
        assert!(meta.is_nsfw);
        assert!(list_nsfw_facets().expect("facets").total_items >= 1);
        set_item_nsfw(item_id, false).expect("unmark item nsfw");
        let disabled_cfg = set_nsfw_plugin_enabled(false, None).expect("disable nsfw");
        assert!(!disabled_cfg.enabled);

        // Opt-in self-signed TLS default false + explicit opt-in & update round-trip
        let sources_before = list_sources().expect("list_sources");
        let jf_before = sources_before
            .iter()
            .find(|s| s.id == jf_sid)
            .expect("jf source present");
        assert!(!jf_before.allow_insecure_tls);
        update_source(
            jf_sid,
            "jellyfin".into(),
            "Direct JF".into(),
            vec![format!("http://{mock_addr}")],
            String::new(),
            Some("demo".into()),
            Some("cred-direct-jf".into()),
            Some(true),
        )
        .expect("update_source enable insecure tls");
        let jf_after = list_sources()
            .expect("list_sources after")
            .into_iter()
            .find(|s| s.id == jf_sid)
            .expect("jf source present after");
        assert!(jf_after.allow_insecure_tls);

        // Continue Watching clear_watch_progress clears resume point without marking watched
        let items_for_cw = list_media(None, 20, 0).expect("list_media for cw");
        let cw_target = items_for_cw
            .iter()
            .find(|m| m.id == item_id)
            .expect("item present");
        save_watch_progress(cw_target.uid.clone(), 45_000, 120_000).expect("save cw progress");
        assert!(list_continue_watching(20)
            .expect("list cw before clear")
            .iter()
            .any(|m| m.id == item_id));
        clear_watch_progress(item_id).expect("clear_watch_progress");
        assert!(list_continue_watching(20)
            .expect("list cw after clear")
            .iter()
            .all(|m| m.id != item_id));
        let detail_after_clear = get_media_detail(item_id).expect("detail after clear");
        assert_eq!(detail_after_clear.summary.position_ms, 0);
        assert!(!detail_after_clear.summary.is_watched);

        // Family Profiles CRUD + Active Profile + PIN Verification + Progress Isolation
        let init_profiles = list_profiles().expect("list_profiles");
        assert_eq!(init_profiles.len(), 1);
        let owner = get_active_profile().expect("get_active_profile");
        assert_eq!(owner.uid, "owner");
        assert!(!owner.has_pin);

        let kids = create_profile(
            "Kids Room".into(),
            Some("#2EC4B6".into()),
            true,
            Some("PG".into()),
            Some("2468".into()),
        )
        .expect("create_profile");
        assert!(kids.is_kids);
        assert!(kids.has_pin);
        assert_eq!(kids.max_rating.as_deref(), Some("PG"));
        assert!(verify_profile_pin(kids.id, "2468".into()).expect("verify pin ok"));
        assert!(!verify_profile_pin(kids.id, "9999".into()).expect("verify pin bad"));

        let switched = set_active_profile(kids.id).expect("set_active_profile");
        assert_eq!(switched.id, kids.id);
        assert_eq!(get_active_profile().expect("active is kids").id, kids.id);

        // Save owner progress on cw_target, then verify list_continue_watching respects active Kids profile isolation.
        set_active_profile(owner.id).expect("switch owner");
        save_watch_progress(cw_target.uid.clone(), 45_000, 120_000).expect("save owner cw");
        assert!(list_continue_watching(20)
            .expect("owner cw")
            .iter()
            .any(|m| m.id == item_id));
        set_active_profile(kids.id).expect("switch back kids");
        assert!(
            list_continue_watching(20)
                .expect("kids cw isolated from owner")
                .is_empty(),
            "list_continue_watching must isolate active non-owner profile from owner progress"
        );

        let saved_prof_prog =
            save_profile_progress(kids.id, cw_target.uid.clone(), 30_000, 120_000, None)
                .expect("save_profile_progress");
        assert_eq!(saved_prof_prog.position_ms, 30_000);
        assert_eq!(
            list_continue_watching(20)
                .expect("kids cw shows own progress")
                .len(),
            1
        );
        assert_eq!(
            list_profile_progress(kids.id, 20)
                .expect("list_profile_progress")
                .len(),
            1
        );

        let updated_kids = update_profile(
            kids.id,
            Some("Junior".into()),
            None,
            None,
            None,
            true,
            None,
            true,
        )
        .expect("update_profile");
        assert_eq!(updated_kids.name, "Junior");
        assert!(updated_kids.max_rating.is_none());
        assert!(!updated_kids.has_pin);

        assert!(delete_profile(kids.id).expect("delete_profile"));
        // Deleting the active profile automatically falls back to Owner
        assert_eq!(
            get_active_profile().expect("fallback to owner").uid,
            "owner"
        );

        let _ = std::fs::remove_dir_all(&base);
    }
}
