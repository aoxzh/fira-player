// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）核心装配层。

pub mod batch_actions;
pub mod bluray;
pub mod bookmarks;
pub mod cast;
pub mod connect;
pub mod custom_libraries;
pub mod direct_mode;
pub mod discover;
pub mod discovery;
pub mod enrich;
pub mod iptv;
pub mod kazumi;
pub mod lan_push;
pub mod lan_sync;
pub mod local_discovery;
pub mod media_server;
pub mod network;
pub mod nsfw_plugin;
pub mod offline;
pub mod playback_diagnostics;
pub mod plugins;
pub mod scrobbler;
pub mod source_browse;
pub mod source_diagnose;
pub mod speed_test;
pub mod ssrf;
pub mod stats_rpc;
pub mod stream_proxy;
pub mod subtitles_danmaku;
pub mod sync_engine;
pub mod tmm_nfo;
pub mod video_playlist;

pub use batch_actions::{CMD_LIBRARY_BATCH_ACTION, CMD_RESULT_LIBRARY_BATCH_PREFIX};
pub use bluray::{
    BlurayPlaybackPlan, RemoteIsoDiscKind, RemoteIsoPlaybackPlan, ResolvedStrmPlayback,
};
pub use bookmarks::{
    QUERY_BOOKMARKS_DELETE_PREFIX, QUERY_BOOKMARKS_LIST_ALL_PREFIX, QUERY_BOOKMARKS_LIST_PREFIX,
    QUERY_BOOKMARKS_PREFIX, QUERY_BOOKMARKS_UPSERT_PREFIX,
};
pub use custom_libraries::CustomLibraryRescanReport;
pub use direct_mode::{
    DirectBrowsePage, DirectBrowseQuery, DirectChapter, DirectHomeSections, DirectIntroSegment,
    DirectItemDetail, DirectLibraryView, DirectMediaItem, DirectPerson, DirectPlaybackSession,
    DirectSeason,
};
pub use discover::{
    cross_match_discover_with_library, extract_tmdb_id_from_uid, DiscoverFeedResponse,
    DiscoverMediaCard, DiscoverVideosResponse, QUERY_DISCOVER_TRENDING_PREFIX,
    QUERY_DISCOVER_UPCOMING_PREFIX, QUERY_DISCOVER_VIDEOS_PREFIX,
};
pub use discovery::{DiscoveredKind, DiscoveredService, DiscoveryProtocol};
pub use enrich::{
    parse_bangumi_subject_genres_and_credits, parse_tmdb_detail_genres_and_credits,
    ApplyEnrichResult, BatchScrapeResult, EnrichConfigStatus, EnrichRunStats, MatchWorkbenchItem,
    SearchEnrichCandidate, CMD_ENRICH_APPLY_CANDIDATE, CMD_ENRICH_CANCEL,
    CMD_ENRICH_SET_MANUAL_OVERWRITE_NEXT, CMD_RESULT_ENRICH_PREFIX, CRED_BANGUMI_TOKEN,
    CRED_TMDB_API_KEY,
};
pub use fira_enrich::{
    decode_subtitle_bytes, BangumiWatchingAnime, ScrobbleAction, ScrobbleMediaIds, ScrobbleOutcome,
    TmdbR18ProbeResult, TraktDeviceCode, TraktDevicePollResult, TraktTokenResponse,
    WatchedHistoryEntry,
};
pub use fira_library::{
    compute_is_watched, normalize_folder_path, pick_best_version_for_network,
    CachedSubtitleTranslation, CollectionSummary, CreateProfileInput, CreditInput, CreditRole,
    CustomLibraryFolder, CustomLibraryFolderInput, CustomLibraryInput, CustomLibrarySummary,
    DeletedSourceReport, DuplicateVideoEntry, DuplicateVideoGroup, EnrichApplyPayload,
    EnrichCandidateInput, EnrichCandidateRecord, GenreCount, HealthIssueItem, HealthIssueKind,
    HealthSummary, IngestStats, IntroSegmentInput, IntroSegmentKind, IntroSegmentRecord,
    ItemCredit, Library, LibraryFilter, LibraryHealthReport, LibraryKindFilter, LibrarySortBy,
    ManualMetadataOverride, MediaItemDetail, MediaVersionEntry, NsfwFacetCount, NsfwFacets,
    NsfwItemMetadata, NsfwLibraryFilter, NsfwMediaItem, NsfwMetadataUpdate, NsfwSortBy,
    OfflineDownloadRecord, OfflineStatus, OrphanPurgeReport, PersonCreditItem, PersonDetail,
    ProfileWatchProgress, SaveProfileProgressInput, SmartCollectionRules, SourceRecord,
    UpdateProfileInput, UserProfile, VideoBookmark, ViewingStats, WatchedStateFilter,
    DEFAULT_OWNER_PROFILE_UID, WATCHED_THRESHOLD_PERCENT,
};
pub use stats_rpc::{CMD_SETTING_DELETE, CMD_STATS_REMOVE_HISTORY, QUERY_STATS_DETAILED_PREFIX};

/// 统一计算播放目标的续播起始位置（毫秒）。
///
/// - 显式「从头播放」（`start_from_beginning == true`）优先级最高，始终返回 `0`；
/// - 已看完条目（`is_watched == true`）自动归零，避免重看时直接跳到片尾；
/// - 其余情况保留已记录的断点 `position_ms`。
pub fn compute_resume_position_ms(
    position_ms: u64,
    is_watched: bool,
    start_from_beginning: bool,
) -> u64 {
    if start_from_beginning || is_watched {
        0
    } else {
        position_ms
    }
}

/// 设置键：当前激活的家庭档案 ID（默认指向 `"owner"` 主档案）。
pub const SETTING_ACTIVE_PROFILE_ID: &str = "profile.active_id";
pub use connect::CMD_CONNECT_PLAY_DIRECT;
pub use fira_media_probe::trickplay::{
    encode_bif, encode_bif_from_frames, BifFrameEntry, BifHeader, BifIndex, TrickplaySheet,
    TrickplaySpriteCue,
};
pub use fira_plugin_host::{
    internet_archive_public_domain_rule_json, DistributionChannel, KazumiEpisode, KazumiRoad,
    KazumiRule, KazumiRuleIndexEntry, KazumiSearchItem,
};
pub use fira_scanner::bdmv::{
    BdmvAudioStream, BdmvChapter, BdmvDiscMenu, BdmvPlayItem, BdmvPlaylist, BdmvSubtitleStream,
    BdmvThumbnail, BdmvTitleEntry, BdmvVideoStream,
};
pub use fira_vfs::{DlnaBrowseItem, DlnaBrowsePage, DlnaMediaServer, ShareInfo};
pub use iptv::{
    build_catchup_url, gunzip_bounded, parse_m3u, parse_xmltv_timestamp, EpgChannelInfo,
    EpgProgram, EpgSchedule, IptvChannel, IptvNowNext, IptvPlaybackTarget, IptvPlaylistMeta,
    IptvPlaylistRecord, ParsedM3u, ParsedM3uChannel,
};
pub use kazumi::{KazumiPlaybackResolution, KazumiRuleSearchGroup, StoredKazumiRule};
pub use local_discovery::LocalMediaFolder;
pub use media_server::{MediaServerConfig, NegotiatedPlaybackStream, StreamDeliveryMode};
pub use network::{
    evaluate_network_away, has_remote_address, order_addresses_for_network, NetworkConnectionType,
    NetworkEnvironment, NetworkStatus, SETTING_HOME_SSIDS, SETTING_MANUAL_AWAY,
};
pub use nsfw_plugin::{
    official_nsfw_plugin_info, official_nsfw_plugin_manifest, validate_custom_nsfw_endpoint_url,
    CustomNsfwMetadataMatch, NsfwPluginConfig, CRED_NSFW_ENDPOINT_TOKEN, OFFICIAL_NSFW_PLUGIN_ID,
    SETTING_NSFW_AUTO_CROP_POSTER, SETTING_NSFW_BLUR_THUMBNAILS, SETTING_NSFW_CUSTOM_ENDPOINT,
    SETTING_NSFW_DISCLAIMER_ACCEPTED_AT, SETTING_NSFW_DISCLAIMER_VERSION, SETTING_NSFW_ENABLED,
    SETTING_NSFW_PIN_HASH, SETTING_NSFW_TMDB_R18,
};
pub use offline::{
    OfflineSourceIdentity, OfflineStorageSummary, DEFAULT_OFFLINE_QUOTA_MB,
    OFFLINE_QUOTA_EXCEEDED_ERR, OFFLINE_SOURCE_CHANGED_ERR, OFFLINE_WIFI_ONLY_BLOCKED_ERR,
    SETTING_NETWORK_METERED, SETTING_OFFLINE_AUTO_CLEAN_WATCHED, SETTING_OFFLINE_QUOTA_MB,
    SETTING_OFFLINE_WIFI_ONLY,
};
pub use playback_diagnostics::CMD_PLAYBACK_STOP_SESSION;
pub use plugins::{
    parse_glsl_metadata, GalleryPluginView, InstalledPluginInfo, InstalledShaderFile,
    InstalledShaderPack, PluginSettingFieldView, PluginSettingsSnapshot,
    CMD_PLUGIN_INSTALL_BUILTIN_PREFIX, CMD_PLUGIN_NSFW_SECRETS_SET,
    CMD_PLUGIN_PROCESS_GRANT_PREFIX, CMD_PLUGIN_SETTINGS_SET_PREFIX,
    CMD_PLUGIN_SHADER_INSTALL_PREFIX, CMD_RESULT_PLUGIN_PREFIX, QUERY_PLUGIN_GALLERY_PREFIX,
    QUERY_PLUGIN_NSFW_SECRETS_GET, QUERY_PLUGIN_SETTINGS_GET_PREFIX,
    QUERY_PLUGIN_SHADER_PACKS_PREFIX,
};
pub use scrobbler::{
    ScrobbleProviderReport, ScrobblerConfig, ScrobblerCredentialStatus, TraktPlaybackSyncReport,
    TraktSyncReport, CMD_RESULT_SCROBBLER_SIMKL_SYNC, CMD_SCROBBLER_SIMKL_SYNC,
    CRED_BANGUMI_ACCESS_TOKEN, CRED_SIMKL_ACCESS_TOKEN, CRED_SIMKL_CLIENT_ID,
    CRED_TRAKT_ACCESS_TOKEN, CRED_TRAKT_CLIENT_ID, CRED_TRAKT_CLIENT_SECRET,
    CRED_TRAKT_REFRESH_TOKEN, DEFAULT_AUTO_SCROBBLE_THRESHOLD_PERCENT,
    QUERY_SCROBBLER_BANGUMI_WATCHING,
};
pub use source_browse::{SourceListing, SourceVideoEntry};
pub use source_diagnose::{SourceDiagnoseResult, QUERY_SOURCE_DIAGNOSE_PREFIX};
pub use speed_test::{
    SourceSpeedTestReport, DEFAULT_SPEED_TEST_SAMPLE_BYTES, MAX_SPEED_TEST_SAMPLE_BYTES,
};
pub use stream_proxy::LoopbackStreamProxy;
pub use subtitles_danmaku::{
    BilingualTranslationOutcome, BilingualTranslationRequest, DanmakuFetchResult,
    DirectTrickplayFrame, LoadedTrickplay, NfoWriteReport, OnlineSubtitleDownloadResult,
    SaveSubtitleSidecarOutcome, SaveSubtitleSidecarRequest, TrickplayFrame,
    CMD_RESULT_SUBTITLE_PREFIX, CMD_SUBTITLE_SAVE_SIDECAR, CRED_AI_TRANSLATOR_API_KEY,
    CRED_DANDANPLAY_APP_ID, CRED_DANDANPLAY_APP_SECRET, CRED_OPENSUBTITLES_API_KEY,
    QUERY_TRICKPLAY_DIRECT_PREFIX,
};
pub use sync_engine::{
    SyncConfig, SyncConfigureInput, SyncReport, CMD_RESULT_SYNC_REPLAY_PENDING,
    CMD_SYNC_REPLAY_PENDING, QUERY_SYNC_PENDING_STATS,
};
pub use tmm_nfo::{BatchNfoExportReport, NfoBundleReport};

use fira_enrich::{ArtworkCache, ArtworkKind};
use fira_scanner::{ScanOptions, ScannedVideo};
use fira_types::*;
use fira_vfs::{Vfs, VfsPath};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock, RwLock};
use std::time::Duration;
use tokio::sync::broadcast;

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

/// 远端试连 / 共享枚举 / 目录浏览统一超时（20 秒）。
pub(crate) const REMOTE_OP_TIMEOUT: Duration = Duration::from_secs(20);

/// 从 NAS 远端侧车读取并转码缓存到本地的最大单张图片大小（8 MiB）。
pub(crate) const MAX_SIDECAR_ARTWORK_BYTES: u64 = 8 * 1024 * 1024;

/// 经 `set_setting` 路由的内部维护命令键（零 FRB 破坏性变更，跨端原生生效）。
pub const CMD_PURGE_ORPHANS: &str = "__fira_cmd__:purge_orphans";
/// `CMD_PURGE_ORPHANS` 执行结果计数写入键。
pub const CMD_RESULT_PURGE_ORPHANS: &str = "__fira_cmd_result__:purge_orphans";
/// 经 `set_setting` 路由的一键清除全部应用数据（重置）命令键。
pub const CMD_RESET_ALL_DATA: &str = "__fira_cmd__:reset_all_data";
/// 经 `set_setting` 路由的全部媒体源强制重新扫描命令键。
pub const CMD_RESCAN_ALL_SOURCES: &str = "__fira_cmd__:rescan_all_sources";
/// `CMD_RESCAN_ALL_SOURCES` 执行结果 JSON 写入键。
pub const CMD_RESULT_RESCAN_ALL_SOURCES: &str = "__fira_cmd_result__:rescan_all_sources";
/// 经 `set_setting` 路由的单源重新扫描命令键（值为 `"<source_id>"` 或 `"<source_id>:<0|1>"`）。
pub const CMD_RESCAN_SOURCE: &str = "__fira_cmd__:rescan_source";
/// `CMD_RESCAN_SOURCE` 执行结果 JSON 写入键。
pub const CMD_RESULT_RESCAN_SOURCE: &str = "__fira_cmd_result__:rescan_source";
/// 经 `set_setting` 路由的协作式取消扫描命令键（负载 `{"source_id": i64|null}`，缺省或 `null` 表示取消全部进行中的扫描）。
pub const CMD_SCAN_CANCEL: &str = "__fira_cmd__:scan:cancel";
/// 实时片源导入/扫描进度快照只读键（以 `__fira_cmd_result__:` 开头，自动排除跨设备同步与配置备份）。
pub const SETTING_PROGRESS_SCAN: &str = "__fira_cmd_result__:progress_scan";
/// 实时元数据刮削进度快照只读键（以 `__fira_cmd_result__:` 开头，自动排除跨设备同步与配置备份）。
pub const SETTING_PROGRESS_ENRICH: &str = "__fira_cmd_result__:progress_enrich";

/// 经 `get_setting` 路由的播放流信息只读查询前缀（零 FRB 变更，返回 [`PlaybackStreamInfo`] JSON）。
pub const QUERY_PLAYBACK_INFO_PREFIX: &str = "__fira_query__:playback:info:";
/// 经 `get_setting` 路由的画质/转码重新协商查询前缀（零 FRB 变更，入参 [`PlaybackQualityRequest`] JSON，返回 [`PlaybackStreamInfo`] JSON）。
pub const QUERY_PLAYBACK_RENEGOTIATE_PREFIX: &str = "__fira_query__:playback:renegotiate:";
/// 经 `get_setting` 路由的单条影视 `overlay_json` 富元数据只读查询前缀（零 FRB 变更，含 `local_clearlogo`/`season_posters`/`seasons`/`lock_data` 等）。
pub const QUERY_MEDIA_OVERLAY_PREFIX: &str = "__fira_query__:media:overlay:";
/// 经 `get_setting` 路由的单条影视外部 ID 只读查询前缀（返回 `{"tmdb_id", "imdb_id", "bangumi_id", "tvdb_id"}`，受当前家庭档案分级门禁保护）。
pub const QUERY_MEDIA_EXTERNAL_IDS_PREFIX: &str = "__fira_query__:media:external_ids:";
/// 经 `get_setting` 路由的家庭档案屏蔽媒体源查询前缀（返回 JSON 数组 `[<i64>, ...]`）。
pub const QUERY_PROFILE_BLOCKED_SOURCES_PREFIX: &str = "__fira_query__:profile:blocked_sources:";
/// 经 `set_setting` 路由的家庭档案屏蔽媒体源更新命令前缀（载荷 `{"profile_id": <i64>, "blocked_source_ids": [<i64>, ...]}`，支持键后缀或 value）。
pub const CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX: &str =
    "__fira_cmd__:profile:set_blocked_sources:";

/// 播放流运行时元数据与转码能力信息（供播放器画质抽屉与播放信息面板展示）。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PlaybackStreamInfo {
    /// 当前生效的播放地址（本地路径或 `127.0.0.1` 回环代理 URL）。
    pub uri: String,
    /// 当前源是否支持服务端转码/画质切换（仅 Jellyfin / Emby 为 `true`）。
    pub transcodable: bool,
    /// 传输方式：`direct_play` / `hls_transcode` / `local_file` / `proxy_stream`。
    pub delivery_mode: String,
    /// 媒体源类型标识（如 `jellyfin` / `emby` / `plex` / `local` / `smb` / `webdav`）。
    pub source_kind: String,
    /// 当前容器或流格式（如 `mkv` / `m3u8` / `mp4`）。
    pub container: String,
    /// 当前播放版本/文件标签（可选）。
    pub version_label: Option<String>,
    /// 原始片源码率（bps，可选）。
    pub source_bitrate_bps: Option<u64>,
    /// 请求的目标最大码率上限（bps；`None` 表示原画/不限码率）。
    pub requested_bitrate_bps: Option<u64>,
    /// 实际协商或估算的流码率（bps，可选）。
    pub actual_bitrate_bps: Option<u64>,
    /// 请求的目标最大分辨率高度（像素；`None` 表示原画）。
    pub requested_max_height: Option<u32>,
    /// 媒体服务器播放会话 ID（可选）。
    pub play_session_id: Option<String>,
    /// 媒体服务器源 ID（可选）。
    pub media_source_id: Option<String>,
}

/// 播放器画质/转码重新协商请求载荷。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PlaybackQualityRequest {
    /// 当前或初始播放地址（`PlaybackTarget.uri` 或上次重新协商返回的 `uri`）。
    pub uri: String,
    /// 目标最大码率（bps；`None` 表示恢复原画）。
    #[serde(default)]
    pub max_bitrate_bps: Option<u64>,
    /// 目标最大高度（像素，如 `720`；`None` 表示不限高度）。
    #[serde(default)]
    pub max_height: Option<u32>,
}

#[derive(Debug, Clone)]
pub(crate) struct TranscodeOrigin {
    pub(crate) source_id: SourceId,
    pub(crate) remote_id: String,
    pub(crate) file_size: u64,
    pub(crate) original_container: String,
    pub(crate) version_label: Option<String>,
    pub(crate) source_bitrate_bps: Option<u64>,
}

#[derive(Debug, Clone)]
struct PlaybackStreamRecord {
    info: PlaybackStreamInfo,
    origin: Option<TranscodeOrigin>,
    recorded_at_ms: i64,
}

const MAX_PLAYBACK_STREAM_RECORDS: usize = 64;

fn normalize_playback_stream_key(uri: &str) -> String {
    let trimmed = uri.trim();
    if let Ok(mut parsed) = reqwest::Url::parse(trimmed) {
        if matches!(parsed.scheme(), "http" | "https")
            && matches!(parsed.host_str(), Some("127.0.0.1" | "localhost"))
        {
            parsed.set_query(None);
            parsed.set_fragment(None);
            return parsed.to_string();
        }
    }
    trimmed.to_string()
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

/// 实时元数据刮削进度快照（广播给订阅者并写入 `SETTING_PROGRESS_ENRICH`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct EnrichProgressSnapshot {
    /// 当前是否仍在刮削中。
    pub active: bool,
    /// 本次刮削任务是否已结束。
    pub finished: bool,
    /// 已处理条目数。
    pub done: u32,
    /// 本批计划刮削总条目数。
    pub total: u32,
    /// 当前正在刮削的影片标题。
    pub current_title: String,
    /// 自动匹配并落库的条目数。
    pub matched: u32,
    /// 进入待人工确认队列的条目数。
    pub pending_review: u32,
    /// 未命中或刮削失败的条目数。
    pub failed: u32,
    /// 失败时的错误摘要。
    pub error: Option<String>,
    /// 快照最后更新时间戳（毫秒）。
    pub updated_at_ms: i64,
}

fn current_unix_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn extract_progress_label(path: &str) -> String {
    let trimmed = path.trim().trim_end_matches(['/', '\\']);
    if trimmed.is_empty() {
        return String::new();
    }
    trimmed
        .rsplit(['/', '\\'])
        .find(|s| !s.is_empty())
        .unwrap_or(trimmed)
        .to_string()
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

/// 系统钥匙串凭据存储抽象：明文密钥仅留在系统钥匙串中，核心层按引用读取。
pub trait CredentialStore: Send + Sync {
    /// 读取指定引用的凭据；不存在或解密失败返回 `None`。
    fn get(&self, key: &str) -> Option<String>;
    /// 写入或覆盖加密凭据。
    fn set(&self, key: &str, secret: &str) -> Result<()>;
    /// 删除凭据。
    fn delete(&self, key: &str) -> Result<()>;
    /// 清空全部已保存凭据（用于「清除应用数据」重置操作）。
    fn clear_all(&self) -> Result<()> {
        Ok(())
    }
}

pub(crate) type DirectTrickplayCache =
    Arc<RwLock<HashMap<(SourceId, String), Option<Arc<subtitles_danmaku::DirectTrickplayData>>>>>;

/// Fira 核心服务实例（由 FFI 桥接层或 `fira-node` 持有）。
#[derive(Clone)]
pub struct FiraCore {
    data_dir: PathBuf,
    library: Library,
    proxy: LoopbackStreamProxy,
    events: broadcast::Sender<CoreEvent>,
    enrich_progress: broadcast::Sender<EnrichProgressSnapshot>,
    scan_progress_state: Arc<RwLock<Option<ScanProgressSnapshot>>>,
    enrich_progress_state: Arc<RwLock<Option<EnrichProgressSnapshot>>>,
    scan_batch_context: Arc<RwLock<Option<(u32, u32)>>>,
    vfs_cache: Arc<RwLock<HashMap<SourceId, Arc<dyn Vfs>>>>,
    credentials: Option<Arc<dyn CredentialStore>>,
    network_env: Arc<RwLock<NetworkEnvironment>>,
    network_away: Arc<AtomicBool>,
    pub(crate) connect: Arc<connect::ConnectHub>,
    pub(crate) lan_sync: Arc<lan_sync::LanSyncManager>,
    pub(crate) cast: Arc<cast::CastHub>,
    pub(crate) lan_push: Arc<lan_push::LanPushManager>,
    pub(crate) offline: Arc<offline::OfflineHub>,
    pub(crate) plugins: Arc<plugins::PluginHub>,
    pub(crate) kazumi: Arc<OnceLock<kazumi::KazumiHub>>,
    pub(crate) iptv: Arc<OnceLock<iptv::IptvHub>>,
    pub(crate) direct_cache: Arc<direct_mode::DirectModeCache>,
    pub(crate) trickplay_cache: Arc<RwLock<HashMap<MediaItemId, Option<Arc<LoadedTrickplay>>>>>,
    pub(crate) trickplay_vfs_cache:
        Arc<RwLock<HashMap<MediaItemId, subtitles_danmaku::CachedTrickplayHandle>>>,
    pub(crate) trickplay_sprite_urls: Arc<RwLock<HashMap<(MediaItemId, String), String>>>,
    pub(crate) direct_trickplay_cache: DirectTrickplayCache,
    pub(crate) direct_trickplay_tile_urls: Arc<RwLock<HashMap<String, String>>>,
    pub(crate) search_candidate_cache:
        Arc<RwLock<HashMap<(String, String), fira_enrich::EnrichMatch>>>,
    pub(crate) rpc_results: Arc<std::sync::Mutex<HashMap<String, String>>>,
    pub(crate) manual_overwrite_next: Arc<std::sync::Mutex<std::collections::HashSet<i64>>>,
    pub(crate) manual_overwrite_next_any: Arc<AtomicBool>,
    active_scans: Arc<RwLock<HashMap<SourceId, Arc<AtomicBool>>>>,
    enrich_cancel: Arc<AtomicBool>,
    distribution_channel: Arc<RwLock<DistributionChannel>>,
    bangumi_episode_cache: Arc<RwLock<HashMap<u64, Vec<fira_enrich::BangumiEpisode>>>>,
    playback_streams: Arc<RwLock<HashMap<String, PlaybackStreamRecord>>>,
}

/// 扫描取消令牌 RAII 守卫：确保扫描正常结束、失败或中途被删除取消时自动从 `active_scans` 摘除。
struct ActiveScanGuard {
    source_id: SourceId,
    cancelled: Arc<AtomicBool>,
    registry: Arc<RwLock<HashMap<SourceId, Arc<AtomicBool>>>>,
}

impl ActiveScanGuard {
    fn register(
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

    fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }

    fn token(&self) -> Arc<AtomicBool> {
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
    /// 初始化核心：打开本地 SQLite、启动 `127.0.0.1` 回环 Range 代理。
    pub async fn open(
        data_dir: impl AsRef<Path>,
        credentials: Option<Arc<dyn CredentialStore>>,
    ) -> Result<Self> {
        let data_dir = data_dir.as_ref().to_path_buf();
        std::fs::create_dir_all(&data_dir)?;
        fira_vfs::sftp::set_known_hosts_path(data_dir.join("ssh_known_hosts"));
        let db_path = data_dir.join("fira-library.sqlite");
        let library = Library::open(&db_path)?;
        let proxy = LoopbackStreamProxy::start().await?;
        let (events, _) = broadcast::channel(256);
        let (enrich_progress, _) = broadcast::channel(256);
        let device_id = library.local_device_id().await?;
        let lan_sync_mgr = Arc::new(lan_sync::LanSyncManager::new(
            &data_dir,
            device_id.clone(),
            std::env::consts::OS.to_string(),
        ));
        let tokens = Arc::new(connect::stream::StreamTokens::default());
        let connect_hub = Arc::new(connect::ConnectHub::new(
            &data_dir,
            credentials.clone(),
            device_id,
            std::env::consts::OS.to_string(),
            tokens,
        ));

        let manual_away = library
            .get_setting(SETTING_MANUAL_AWAY.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| v == "true");

        let initial_locale = library
            .get_setting("app.locale".to_string())
            .await
            .ok()
            .flatten()
            .filter(|s| !s.trim().is_empty() && s.trim() != "system")
            .unwrap_or_else(|| "en".to_string());
        let plugins_hub = Arc::new(plugins::PluginHub::load_from_dir_with_context(
            &data_dir.join("plugins"),
            credentials.as_ref(),
            &initial_locale,
        ));
        let core = Self {
            data_dir,
            library,
            proxy,
            events,
            enrich_progress,
            scan_progress_state: Arc::new(RwLock::new(None)),
            enrich_progress_state: Arc::new(RwLock::new(None)),
            scan_batch_context: Arc::new(RwLock::new(None)),
            vfs_cache: Arc::new(RwLock::new(HashMap::new())),
            credentials,
            network_env: Arc::new(RwLock::new(NetworkEnvironment::default())),
            network_away: Arc::new(AtomicBool::new(manual_away)),
            connect: connect_hub,
            lan_sync: lan_sync_mgr,
            cast: Arc::new(cast::CastHub::new()),
            lan_push: Arc::new(lan_push::LanPushManager::new()),
            offline: Arc::new(offline::OfflineHub::default()),
            plugins: plugins_hub,
            kazumi: Arc::new(OnceLock::new()),
            iptv: Arc::new(OnceLock::new()),
            direct_cache: Arc::new(direct_mode::DirectModeCache::default()),
            trickplay_cache: Arc::new(RwLock::new(HashMap::new())),
            trickplay_vfs_cache: Arc::new(RwLock::new(HashMap::new())),
            trickplay_sprite_urls: Arc::new(RwLock::new(HashMap::new())),
            direct_trickplay_cache: Arc::new(RwLock::new(HashMap::new())),
            direct_trickplay_tile_urls: Arc::new(RwLock::new(HashMap::new())),
            search_candidate_cache: Arc::new(RwLock::new(HashMap::new())),
            rpc_results: Arc::new(std::sync::Mutex::new(HashMap::new())),
            manual_overwrite_next: Arc::new(
                std::sync::Mutex::new(std::collections::HashSet::new()),
            ),
            manual_overwrite_next_any: Arc::new(AtomicBool::new(false)),
            active_scans: Arc::new(RwLock::new(HashMap::new())),
            enrich_cancel: Arc::new(AtomicBool::new(false)),
            distribution_channel: Arc::new(RwLock::new(
                option_env!("FIRA_DISTRIBUTION_CHANNEL")
                    .and_then(DistributionChannel::parse)
                    .unwrap_or(DistributionChannel::OpenSource),
            )),
            bangumi_episode_cache: Arc::new(RwLock::new(HashMap::new())),
            playback_streams: Arc::new(RwLock::new(HashMap::new())),
        };
        // 启动前先把上次崩溃/强退遗留的 `Downloading` / `Queued` 离线任务状态收口为 `Paused`，释放残留锁。
        if let Err(err) = core.reconcile_interrupted_downloads().await {
            tracing::warn!(
                target: "fira_core::offline",
                error = %err,
                "boot-time reconcile_interrupted_downloads failed"
            );
        }
        // 启动自愈移至后台 post-boot 任务执行，避免冷启动被全库 FTS5 孤立扫描阻塞（P0-7）。
        let bg_core = core.clone();
        tokio::spawn(async move {
            tokio::task::yield_now().await;
            if let Err(err) = bg_core.purge_orphan_media().await {
                tracing::warn!(
                    target: "fira_core::maintenance",
                    error = %err,
                    "post-boot background orphan media purge failed"
                );
            }
            bg_core.maybe_autostart_lan_sync().await;
        });
        Ok(core)
    }

    /// 数据目录。
    pub fn data_dir(&self) -> &Path {
        &self.data_dir
    }

    /// 设置当前运行时分发渠道（若编译期已锁定 `FIRA_DISTRIBUTION_CHANNEL=app_store`，则无法降级为 `OpenSource`）。
    pub fn set_distribution_channel(&self, channel: DistributionChannel) {
        if option_env!("FIRA_DISTRIBUTION_CHANNEL").and_then(DistributionChannel::parse)
            == Some(DistributionChannel::AppStore)
        {
            return;
        }
        if let Ok(mut guard) = self.distribution_channel.write() {
            *guard = channel;
        }
    }

    /// 返回当前生效的分发渠道（编译期锁定 > 内存渠道 > 持久化设置 `app.distribution_channel`）。
    pub async fn effective_distribution_channel(&self) -> DistributionChannel {
        if option_env!("FIRA_DISTRIBUTION_CHANNEL").and_then(DistributionChannel::parse)
            == Some(DistributionChannel::AppStore)
        {
            return DistributionChannel::AppStore;
        }
        if let Ok(guard) = self.distribution_channel.read() {
            if *guard == DistributionChannel::AppStore {
                return DistributionChannel::AppStore;
            }
        }
        if let Ok(Some(raw)) = self
            .library
            .get_setting("app.distribution_channel".to_string())
            .await
        {
            if DistributionChannel::parse(&raw) == Some(DistributionChannel::AppStore) {
                return DistributionChannel::AppStore;
            }
        }
        DistributionChannel::OpenSource
    }

    /// 惰性加载并获取 Kazumi 规则中枢（首次访问时从 `<data_dir>/kazumi_rules` 读取）。
    pub(crate) fn kazumi_hub(&self) -> &kazumi::KazumiHub {
        self.kazumi
            .get_or_init(|| kazumi::KazumiHub::load_from_dir(&self.kazumi_rules_dir()))
    }

    /// 惰性加载并获取 IPTV / EPG 中枢（首次访问时从 `<data_dir>/iptv` 读取）。
    pub(crate) fn iptv_hub(&self) -> &iptv::IptvHub {
        self.iptv
            .get_or_init(|| iptv::IptvHub::load_from_dir(&self.iptv_dir()))
    }

    #[cfg(test)]
    pub(crate) fn is_kazumi_loaded(&self) -> bool {
        self.kazumi.get().is_some()
    }

    #[cfg(test)]
    pub(crate) fn is_iptv_loaded(&self) -> bool {
        self.iptv.get().is_some()
    }

    /// 影视资料库句柄。
    pub fn library(&self) -> &Library {
        &self.library
    }

    /// 回环 HTTP Range 代理句柄。
    pub fn proxy(&self) -> &LoopbackStreamProxy {
        &self.proxy
    }

    /// 订阅核心事件流。
    pub fn subscribe(&self) -> broadcast::Receiver<CoreEvent> {
        self.events.subscribe()
    }

    /// 订阅元数据刮削实时进度事件流。
    pub fn subscribe_enrich_progress(&self) -> broadcast::Receiver<EnrichProgressSnapshot> {
        self.enrich_progress.subscribe()
    }

    /// 获取最近一次片源扫描进度快照（支持 UI 晚于任务启动时立即同步当前状态）。
    pub fn current_scan_progress(&self) -> Option<ScanProgressSnapshot> {
        self.scan_progress_state.read().ok().and_then(|g| g.clone())
    }

    /// 获取最近一次元数据刮削进度快照（支持 UI 晚于任务启动时立即同步当前状态）。
    pub fn current_enrich_progress(&self) -> Option<EnrichProgressSnapshot> {
        self.enrich_progress_state
            .read()
            .ok()
            .and_then(|g| g.clone())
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

    pub(crate) async fn publish_enrich_progress(&self, mut snapshot: EnrichProgressSnapshot) {
        snapshot.updated_at_ms = current_unix_ms();
        if let Ok(mut guard) = self.enrich_progress_state.write() {
            *guard = Some(snapshot.clone());
        }
        let _ = self.enrich_progress.send(snapshot.clone());
        if let Ok(payload) = serde_json::to_string(&snapshot) {
            let _ = self
                .library
                .set_setting(SETTING_PROGRESS_ENRICH.to_string(), payload)
                .await;
        }
    }

    /// 读取应用设置，并透明分发 `__fira_query__:*` / `__fira_cmd_result__:*` 内部通道。
    pub async fn get_setting(&self, key: String) -> Result<Option<String>> {
        if key == sync_engine::QUERY_SYNC_PENDING_STATS {
            return self.handle_sync_query(&key).await;
        }
        if key.starts_with("__fira_query__:lan_sync:")
            || key == lan_sync::CMD_RESULT_LAN_SYNC_SYNC_NOW
        {
            return self.try_handle_lan_sync_query(&key).await;
        }
        if key == lan_push::CMD_RESULT_LAN_PUSH_START || key == lan_push::QUERY_LAN_PUSH_POLL {
            return self.handle_lan_push_query(&key);
        }
        if key.starts_with(bookmarks::QUERY_BOOKMARKS_PREFIX) {
            return self.try_handle_bookmarks_query(&key).await;
        }
        if key.starts_with(stats_rpc::QUERY_STATS_DETAILED_PREFIX)
            || key.starts_with(stats_rpc::QUERY_SETTING_LIST_PREFIX)
        {
            return self.try_handle_stats_query(&key).await;
        }
        if key.starts_with(video_playlist::QUERY_PLAYLIST_PARSE_PREFIX)
            || key.starts_with(video_playlist::QUERY_PLAYLIST_EXPORT_PREFIX)
        {
            return video_playlist::handle_playlist_query(&key);
        }
        if key == cast::QUERY_CAST_STATUS_KEY
            || key.starts_with(cast::QUERY_CAST_DIRECT_PREFIX)
            || key.starts_with(cast::QUERY_CAST_PROBE_DLNA_PREFIX)
        {
            return self.try_handle_cast_direct_query(&key).await;
        }
        if key.starts_with(source_diagnose::QUERY_SOURCE_DIAGNOSE_PREFIX) {
            return self.try_handle_source_diagnose_query(&key).await;
        }
        if key.starts_with(subtitles_danmaku::QUERY_TRICKPLAY_DIRECT_PREFIX) {
            return self.try_handle_trickplay_direct_query(&key).await;
        }
        if key == scrobbler::QUERY_SCROBBLER_BANGUMI_WATCHING {
            return self.try_handle_scrobbler_query(&key).await;
        }
        if let Some(raw_id) = key.strip_prefix(QUERY_MEDIA_EXTERNAL_IDS_PREFIX) {
            let item_id = raw_id.trim().parse::<i64>().map_err(|_| {
                FiraError::invalid(format!("invalid media external_ids item_id: {raw_id}"))
            })?;
            // 强制按当前激活家庭档案执行内容分级访问校验。
            let _ = self.get_media_detail(MediaItemId(item_id)).await?;
            let (tmdb_id, imdb_id, bangumi_id) = self
                .library
                .get_item_external_ids(MediaItemId(item_id))
                .await?;
            let encoded = serde_json::json!({
                "tmdb_id": tmdb_id,
                "imdb_id": imdb_id,
                "bangumi_id": bangumi_id,
                "tvdb_id": serde_json::Value::Null,
            })
            .to_string();
            return Ok(Some(encoded));
        }
        if let Some(raw_id) = key.strip_prefix(QUERY_MEDIA_OVERLAY_PREFIX) {
            let item_id = raw_id.trim().parse::<i64>().map_err(|_| {
                FiraError::invalid(format!("invalid media overlay item_id: {raw_id}"))
            })?;
            // 强制按当前激活家庭档案执行儿童/分级访问校验，避免绕过详情页门禁读取受限条目的 overlay_json。
            let _ = self.get_media_detail(MediaItemId(item_id)).await?;
            let (val, is_nsfw) = self
                .library
                .get_item_overlay_and_nsfw(MediaItemId(item_id))
                .await?;
            let mut map = match val {
                serde_json::Value::Object(m) => m,
                _ => serde_json::Map::new(),
            };
            map.insert("is_nsfw".to_string(), serde_json::Value::Bool(is_nsfw));
            return Ok(Some(serde_json::Value::Object(map).to_string()));
        }
        if let Some(raw_pid) = key.strip_prefix(QUERY_PROFILE_BLOCKED_SOURCES_PREFIX) {
            let profile_id = raw_pid.trim().parse::<i64>().map_err(|_| {
                FiraError::invalid(format!(
                    "invalid profile blocked_sources profile_id: {raw_pid}"
                ))
            })?;
            let blocked = self.library.get_profile_blocked_sources(profile_id).await?;
            let encoded = serde_json::to_string(&blocked)
                .map_err(|e| FiraError::internal(format!("encode blocked_sources: {e}")))?;
            return Ok(Some(encoded));
        }
        if key.starts_with("__fira_query__:playback:") {
            return self.handle_playback_setting_query(&key).await;
        }
        if key.starts_with("__fira_query__:offline:") || key.starts_with("__fira_query__:network:")
        {
            return self.try_handle_offline_query(&key).await;
        }
        if key.starts_with("__fira_query__:plugin:")
            || key.starts_with(plugins::CMD_RESULT_PLUGIN_PREFIX)
        {
            return self.try_handle_plugin_query(&key).await;
        }
        if key.starts_with("__fira_query__:discover:") {
            return self.try_handle_discover_query(&key).await;
        }
        if key.starts_with("__fira_query__:")
            || key.starts_with(custom_libraries::CMD_RESULT_CUSTOM_LIBS_PREFIX)
            || key.starts_with(subtitles_danmaku::CMD_RESULT_SUBTITLE_PREFIX)
            || key.starts_with(enrich::CMD_RESULT_ENRICH_PREFIX)
            || key.starts_with(batch_actions::CMD_RESULT_LIBRARY_BATCH_PREFIX)
        {
            return self.try_handle_setting_query(&key).await;
        }
        self.library.get_setting(key).await
    }

    pub(crate) fn record_playback_stream(
        &self,
        info: PlaybackStreamInfo,
        origin: Option<TranscodeOrigin>,
    ) {
        let key = normalize_playback_stream_key(&info.uri);
        if let Ok(mut map) = self.playback_streams.write() {
            if map.len() >= MAX_PLAYBACK_STREAM_RECORDS && !map.contains_key(&key) {
                if let Some(oldest_key) = map
                    .iter()
                    .min_by_key(|(_, rec)| rec.recorded_at_ms)
                    .map(|(k, _)| k.clone())
                {
                    map.remove(&oldest_key);
                }
            }
            map.insert(
                key,
                PlaybackStreamRecord {
                    info,
                    origin,
                    recorded_at_ms: current_unix_ms(),
                },
            );
        }
    }

    /// 查询指定播放 URI 的传输模式、转码能力与码率元数据。
    pub fn get_playback_stream_info(&self, uri: &str) -> PlaybackStreamInfo {
        let key = normalize_playback_stream_key(uri);
        if let Ok(map) = self.playback_streams.read() {
            if let Some(rec) = map.get(&key) {
                return rec.info.clone();
            }
        }
        let trimmed = uri.trim();
        let is_http = trimmed.starts_with("http://") || trimmed.starts_with("https://");
        let is_loopback = reqwest::Url::parse(trimmed)
            .ok()
            .is_some_and(|u| matches!(u.host_str(), Some("127.0.0.1" | "localhost")));
        let delivery_mode = if is_loopback {
            "proxy_stream"
        } else if is_http {
            "direct_play"
        } else {
            "local_file"
        };
        let container = trimmed
            .split('?')
            .next()
            .unwrap_or(trimmed)
            .rsplit(['/', '\\'])
            .next()
            .and_then(|name| name.rsplit_once('.'))
            .map(|(_, ext)| ext.to_ascii_lowercase())
            .unwrap_or_default();
        let version_label = trimmed
            .split('?')
            .next()
            .unwrap_or(trimmed)
            .rsplit(['/', '\\'])
            .next()
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        PlaybackStreamInfo {
            uri: trimmed.to_string(),
            transcodable: false,
            delivery_mode: delivery_mode.to_string(),
            source_kind: if is_http { "unknown" } else { "local" }.to_string(),
            container,
            version_label,
            source_bitrate_bps: None,
            requested_bitrate_bps: None,
            actual_bitrate_bps: None,
            requested_max_height: None,
            play_session_id: None,
            media_source_id: None,
        }
    }

    /// 若指定回环 URI 对应一条已记录的 Jellyfin/Emby 转码或播放会话，后台上报停止并回收服务端 `ActiveEncodings`。
    pub(crate) fn spawn_stop_transcode_session_for_uri(&self, uri: &str, position_ms: Option<u64>) {
        let key = normalize_playback_stream_key(uri);
        let removed = self
            .playback_streams
            .write()
            .ok()
            .and_then(|mut map| map.remove(&key));
        let Some(rec) = removed else {
            return;
        };
        let Some(origin) = rec.origin else {
            return;
        };
        if rec.info.delivery_mode != "hls_transcode" && rec.info.play_session_id.is_none() {
            return;
        }
        let library = self.library.clone();
        let credentials = self.credentials.clone();
        let is_away = self.is_network_away();
        let play_session_id = rec.info.play_session_id;
        let media_source_id = rec.info.media_source_id;
        tokio::spawn(async move {
            let Ok(source) = library.get_source(origin.source_id).await else {
                return;
            };
            if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                return;
            }
            let Ok(base_url) = media_server::server_base_url_for_network(&source.config, is_away)
            else {
                return;
            };
            let token = source
                .config
                .credential_ref
                .as_deref()
                .and_then(|k| credentials.as_ref().and_then(|c| c.get(k)))
                .filter(|t| !t.trim().is_empty());
            let Some(token) = token else {
                return;
            };
            let device_id = library.local_device_id().await.unwrap_or_default();
            let _ = media_server::jellyfin_stop_transcode_session_with_tls(
                source.config.kind,
                &base_url,
                &token,
                &device_id,
                Some(&origin.remote_id),
                media_source_id.as_deref(),
                play_session_id.as_deref(),
                position_ms,
                source.config.allow_insecure_tls(),
            )
            .await;
        });
    }

    /// 为支持服务端转码的媒体服务器流（Jellyfin / Emby）重新协商画质与码率并签发新回环代理地址。
    pub async fn renegotiate_playback_quality(
        &self,
        req: PlaybackQualityRequest,
    ) -> Result<PlaybackStreamInfo> {
        let key = normalize_playback_stream_key(&req.uri);
        let record = self
            .playback_streams
            .read()
            .ok()
            .and_then(|map| map.get(&key).cloned())
            .ok_or_else(|| {
                FiraError::unsupported("playback stream does not support server-side transcoding")
            })?;
        let origin = record
            .origin
            .clone()
            .filter(|_| record.info.transcodable)
            .ok_or_else(|| {
                FiraError::unsupported("playback stream does not support server-side transcoding")
            })?;

        let source = self.library.get_source(origin.source_id).await?;
        if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Err(FiraError::unsupported(
                "only Jellyfin and Emby sources support server-side transcode re-negotiation",
            ));
        }

        let base_url =
            media_server::server_base_url_for_network(&source.config, self.is_network_away())?;
        let token = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing media server credential"))?;
        let insecure_tls = source.config.allow_insecure_tls();
        let device_id = self.library.local_device_id().await.unwrap_or_default();

        let old_was_transcode =
            record.info.delivery_mode == "hls_transcode" || record.info.play_session_id.is_some();

        let requested_bitrate = req.max_bitrate_bps.filter(|&b| b > 0);
        let requested_height = req.max_height.filter(|&h| h > 0);
        let want_transcode = requested_bitrate.is_some() || requested_height.is_some();

        let negotiated = media_server::jellyfin_negotiate_playback_stream_with_device_and_tls(
            source.config.kind,
            &base_url,
            &token,
            &device_id,
            &origin.remote_id,
            requested_bitrate,
            requested_height,
            !want_transcode,
            insecure_tls,
        )
        .await?;

        let is_hls = negotiated.mode == media_server::StreamDeliveryMode::HlsTranscode;
        if want_transcode && !is_hls {
            return Err(FiraError::unsupported(
                "media server did not return a transcode stream for the requested quality",
            ));
        }

        let eff_container = if negotiated.container.trim().is_empty() {
            if is_hls {
                "m3u8".to_string()
            } else if origin.original_container.trim().is_empty() {
                "mkv".to_string()
            } else {
                origin.original_container.clone()
            }
        } else {
            negotiated.container.clone()
        };

        let new_uri = if is_hls {
            self.proxy
                .register_upstream_hls_with_tls(negotiated.url, negotiated.headers, insecure_tls)
                .await?
        } else {
            self.proxy
                .register_upstream_video_with_tls(
                    negotiated.url,
                    negotiated.headers,
                    (origin.file_size > 0).then_some(origin.file_size),
                    Some(format!("video.{eff_container}")),
                    insecure_tls,
                )
                .await?
        };

        let source_bitrate_bps = if !is_hls {
            negotiated.bitrate_bps.or(origin.source_bitrate_bps)
        } else {
            origin.source_bitrate_bps
        };
        let actual_bitrate_bps = negotiated.bitrate_bps.or(source_bitrate_bps);
        let info = PlaybackStreamInfo {
            uri: new_uri,
            transcodable: true,
            delivery_mode: if is_hls {
                "hls_transcode".to_string()
            } else {
                "direct_play".to_string()
            },
            source_kind: source.config.kind.as_str().to_string(),
            container: eff_container,
            version_label: origin.version_label.clone(),
            source_bitrate_bps,
            requested_bitrate_bps: requested_bitrate,
            actual_bitrate_bps,
            requested_max_height: requested_height,
            play_session_id: negotiated.play_session_id.clone(),
            media_source_id: negotiated.media_source_id.clone(),
        };
        let new_key = normalize_playback_stream_key(&info.uri);
        self.record_playback_stream(info.clone(), Some(origin.clone()));

        // Only release the old proxy token, stop the old server transcode session, and remove
        // the old `playback_streams` entry AFTER replacement negotiation & registration succeeded.
        if old_was_transcode {
            let same_session = record.info.play_session_id.is_some()
                && record.info.play_session_id == info.play_session_id;
            if !same_session {
                let _ = media_server::jellyfin_stop_transcode_session_with_tls(
                    source.config.kind,
                    &base_url,
                    &token,
                    &device_id,
                    Some(&origin.remote_id),
                    record.info.media_source_id.as_deref(),
                    record.info.play_session_id.as_deref(),
                    None,
                    insecure_tls,
                )
                .await;
            }
            if new_key != key {
                let _ = self.proxy.release_stream_url(&req.uri);
                if let Ok(mut map) = self.playback_streams.write() {
                    map.remove(&key);
                }
            }
        }

        if is_hls || info.play_session_id.is_some() {
            let kind = source.config.kind;
            let bg_base = base_url.clone();
            let bg_token = token.clone();
            let bg_dev = device_id.clone();
            let bg_remote = origin.remote_id.clone();
            let bg_msid = negotiated.media_source_id;
            let bg_psid = negotiated.play_session_id;
            tokio::spawn(async move {
                let _ = media_server::jellyfin_report_playing_start_with_tls(
                    kind,
                    &bg_base,
                    &bg_token,
                    &bg_dev,
                    &bg_remote,
                    bg_msid.as_deref(),
                    bg_psid.as_deref(),
                    0,
                    is_hls,
                    insecure_tls,
                )
                .await;
            });
        }
        Ok(info)
    }

    async fn handle_playback_setting_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(json) = self.try_handle_proxy_diagnostics_query(key)? {
            return Ok(Some(json));
        }
        if let Some(uri) = key.strip_prefix(QUERY_PLAYBACK_INFO_PREFIX) {
            let info = self.get_playback_stream_info(uri);
            let json = serde_json::to_string(&info)
                .map_err(|e| FiraError::internal(format!("encode playback info: {e}")))?;
            return Ok(Some(json));
        }
        if let Some(json_arg) = key.strip_prefix(QUERY_PLAYBACK_RENEGOTIATE_PREFIX) {
            let req: PlaybackQualityRequest = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid playback renegotiate request json: {e}"))
            })?;
            let info = self.renegotiate_playback_quality(req).await?;
            let json = serde_json::to_string(&info).map_err(|e| {
                FiraError::internal(format!("encode renegotiated playback info: {e}"))
            })?;
            return Ok(Some(json));
        }
        Ok(None)
    }

    /// 写入应用设置，并透明路由 `__fira_cmd__:` 保留维护命令（孤立清理 / 全量重扫 / 清除应用数据 / 自定义媒体库 / 字幕侧车 / 刮削覆写 / 同步待匹配重放）。
    pub async fn set_setting(&self, key: String, value: String) -> Result<()> {
        if self.try_handle_playback_maintenance_cmd(&key, &value)? {
            return Ok(());
        }
        if key.starts_with("__fira_cmd__:plugin:") {
            return self.handle_plugin_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:sync:") {
            return self.handle_sync_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:lan_sync:") {
            return self.handle_lan_sync_cmd(&key, &value).await;
        }
        if key == lan_push::CMD_LAN_PUSH_START || key == lan_push::CMD_LAN_PUSH_STOP {
            return self.handle_lan_push_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:custom_libraries:") {
            return self.handle_custom_library_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:subtitle:") {
            return self.handle_subtitle_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:enrich:") {
            return self.handle_enrich_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:connect:") {
            return self.handle_connect_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:scrobbler:") {
            return self.handle_scrobbler_cmd(&key, &value).await;
        }
        if key == CMD_SCAN_CANCEL {
            let source_id = if value.trim().is_empty() {
                None
            } else {
                let parsed: serde_json::Value =
                    serde_json::from_str(value.trim()).map_err(|e| {
                        FiraError::invalid(format!("invalid scan:cancel payload json: {e}"))
                    })?;
                parsed
                    .get("source_id")
                    .and_then(|v| v.as_i64())
                    .map(SourceId)
            };
            let _ = self.cancel_scan(source_id);
            return Ok(());
        }
        if key == batch_actions::CMD_LIBRARY_BATCH_ACTION {
            return self.handle_library_batch_cmd(&key, &value).await;
        }
        if key.starts_with("__fira_cmd__:stats:") {
            return self.handle_stats_cmd(&key, &value).await;
        }
        if let Some(suffix) = key.strip_prefix(CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX) {
            let payload_raw = if !suffix.trim().is_empty() {
                suffix.trim()
            } else {
                value.trim()
            };
            let parsed: serde_json::Value = serde_json::from_str(payload_raw).map_err(|e| {
                FiraError::invalid(format!(
                    "invalid profile:set_blocked_sources payload json: {e}"
                ))
            })?;
            let profile_id = parsed
                .get("profile_id")
                .and_then(|v| v.as_i64())
                .ok_or_else(|| {
                    FiraError::invalid("profile:set_blocked_sources requires integer profile_id")
                })?;
            let blocked_source_ids: Vec<i64> = parsed
                .get("blocked_source_ids")
                .and_then(|v| v.as_array())
                .map(|arr| arr.iter().filter_map(|v| v.as_i64()).collect())
                .unwrap_or_default();
            let _ = self
                .library
                .set_profile_blocked_sources(profile_id, blocked_source_ids)
                .await?;
            return Ok(());
        }
        if key == stats_rpc::CMD_SETTING_DELETE {
            return self.handle_setting_delete_cmd(&value).await;
        }
        match key.as_str() {
            CMD_PURGE_ORPHANS => {
                let purged = self.purge_orphan_media().await?;
                self.library
                    .set_setting(CMD_RESULT_PURGE_ORPHANS.to_string(), purged.to_string())
                    .await?;
                Ok(())
            }
            CMD_RESET_ALL_DATA => self.reset_all_data().await,
            CMD_RESCAN_ALL_SOURCES => {
                let trimmed = value.trim();
                let force = !(trimmed == "0" || trimmed.eq_ignore_ascii_case("false"));
                let report = self.rescan_all_sources_report(force).await?;
                let payload = serde_json::json!({
                    "sources_scanned": report.sources_scanned,
                    "added": report.added,
                    "updated": report.updated,
                    "orphans_purged": report.orphans_purged,
                    "failed_sources": report.failed_sources,
                    "errors": report.errors,
                })
                .to_string();
                self.library
                    .set_setting(CMD_RESULT_RESCAN_ALL_SOURCES.to_string(), payload)
                    .await?;
                Ok(())
            }
            CMD_RESCAN_SOURCE => {
                let trimmed = value.trim();
                let (id_part, force) = match trimmed.split_once(':') {
                    Some((id_str, force_str)) => {
                        let f = force_str.trim();
                        (
                            id_str.trim(),
                            !(f == "0" || f.eq_ignore_ascii_case("false")),
                        )
                    }
                    None => (trimmed, true),
                };
                let source_id = id_part.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid rescan_source id: {value}"))
                })?;
                let stats = self.rescan_source(SourceId(source_id), force).await?;
                let payload = serde_json::json!({
                    "added": stats.added,
                    "updated": stats.updated,
                    "removed": stats.removed,
                })
                .to_string();
                self.library
                    .set_setting(CMD_RESULT_RESCAN_SOURCE.to_string(), payload)
                    .await?;
                Ok(())
            }
            _ => {
                let is_offline_net_key =
                    key == SETTING_OFFLINE_WIFI_ONLY || key == SETTING_NETWORK_METERED;
                self.library.set_setting(key, value).await?;
                if is_offline_net_key {
                    self.reconcile_offline_downloads_for_network().await;
                }
                Ok(())
            }
        }
    }

    /// 清理片库内所有孤立影视条目、悬空文件/轨道与 FTS5 幽灵索引，同步释放缩略图缓存与残留离线文件，返回清理条数。
    pub async fn purge_orphan_media(&self) -> Result<u64> {
        let report = self.library.purge_orphan_media().await?;
        self.cleanup_purged_item_artifacts(&report.removed_item_ids, &report.removed_offline_paths)
            .await;
        if report.has_changes() {
            tracing::info!(
                target: "fira_core::maintenance",
                removed_items = report.removed_item_ids.len(),
                removed_dangling_files = report.removed_dangling_files,
                removed_dangling_links = report.removed_dangling_links,
                removed_dangling_fts = report.removed_dangling_fts,
                refreshed_items = report.refreshed_items,
                "purged orphan media records"
            );
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        let count = if !report.removed_item_ids.is_empty() {
            report.removed_item_ids.len() as u64
        } else {
            report.removed_dangling_files
                + report.removed_dangling_links
                + report.removed_dangling_fts
        };
        Ok(count)
    }

    async fn cleanup_purged_item_artifacts(
        &self,
        removed_item_ids: &[MediaItemId],
        removed_offline_paths: &[(MediaItemId, String)],
    ) {
        if !removed_item_ids.is_empty() {
            let removed_set: std::collections::HashSet<MediaItemId> =
                removed_item_ids.iter().copied().collect();
            if let Ok(mut tc) = self.trickplay_cache.write() {
                tc.retain(|k, _| !removed_set.contains(k));
            }
            if let Ok(mut tv) = self.trickplay_vfs_cache.write() {
                tv.retain(|k, _| !removed_set.contains(k));
            }
            if let Ok(mut ts) = self.trickplay_sprite_urls.write() {
                ts.retain(|(k, _), _| !removed_set.contains(k));
            }
            for item_id in removed_item_ids {
                let _ = self.offline_remove(*item_id).await;
            }
        }
        for (_, local_path) in removed_offline_paths {
            let p = PathBuf::from(local_path);
            let _ = std::fs::remove_file(&p);
            let mut part = p.as_os_str().to_os_string();
            part.push(".part");
            let _ = std::fs::remove_file(PathBuf::from(part));
        }
    }

    /// 一键清除全部应用数据（重置）：取消全部进行中的扫描与离线下载、清空 SQLite 用户表、
    /// 清理磁盘缓存目录（海报/字幕/缩略图/离线/插件/规则/IPTV）与钥匙串凭据，并广播 `LibraryChanged`。
    pub async fn reset_all_data(&self) -> Result<()> {
        // 1. 立即取消所有进行中的扫库任务并清空内存 RPC 缓存。
        if let Ok(mut scans) = self.active_scans.write() {
            for (_, flag) in scans.drain() {
                flag.store(true, Ordering::Release);
            }
        }
        if let Ok(mut rpc) = self.rpc_results.lock() {
            rpc.clear();
        }

        // 2. 取消并清理所有离线下载任务与本地文件。
        if let Ok(downloads) = self.library.list_offline_downloads().await {
            for dl in downloads {
                let _ = self.offline_cancel(dl.item_id).await;
                let _ = self.offline_remove(dl.item_id).await;
            }
        }

        // 3. 清理全部源凭据与已知内置集成凭据，并调用凭据存储的 `clear_all`。
        if let Some(store) = &self.credentials {
            if let Ok(sources) = self.library.list_sources().await {
                for src in sources {
                    if let Some(cref) = src
                        .config
                        .credential_ref
                        .as_deref()
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                    {
                        let _ = store.delete(cref);
                    }
                }
            }
            for known_key in [
                CRED_TMDB_API_KEY,
                CRED_BANGUMI_TOKEN,
                CRED_NSFW_ENDPOINT_TOKEN,
                CRED_TRAKT_ACCESS_TOKEN,
                CRED_TRAKT_REFRESH_TOKEN,
                CRED_TRAKT_CLIENT_ID,
                CRED_TRAKT_CLIENT_SECRET,
                CRED_BANGUMI_ACCESS_TOKEN,
                CRED_SIMKL_ACCESS_TOKEN,
                CRED_SIMKL_CLIENT_ID,
                CRED_OPENSUBTITLES_API_KEY,
                CRED_DANDANPLAY_APP_ID,
                CRED_DANDANPLAY_APP_SECRET,
                CRED_AI_TRANSLATOR_API_KEY,
                sync_engine::CRED_SYNC_HTTP_TOKEN,
            ] {
                let _ = store.delete(known_key);
            }
            let _ = store.clear_all();
        }

        // 4. 清空内存缓存（VFS / DirectMode / Trickplay / 搜索候选 / 规则 / IPTV / 插件）。
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.clear();
        }
        self.direct_cache.clear_all();
        if let Ok(mut tc) = self.trickplay_cache.write() {
            tc.clear();
        }
        if let Ok(mut tv) = self.trickplay_vfs_cache.write() {
            tv.clear();
        }
        if let Ok(mut ts) = self.trickplay_sprite_urls.write() {
            ts.clear();
        }
        if let Ok(mut dtc) = self.direct_trickplay_cache.write() {
            dtc.clear();
        }
        if let Ok(mut dtu) = self.direct_trickplay_tile_urls.write() {
            dtu.clear();
        }
        if let Ok(mut sc) = self.search_candidate_cache.write() {
            sc.clear();
        }
        if let Ok(mut sp) = self.scan_progress_state.write() {
            *sp = None;
        }
        if let Ok(mut ep) = self.enrich_progress_state.write() {
            *ep = None;
        }
        if let Ok(mut bc) = self.scan_batch_context.write() {
            *bc = None;
        }
        self.network_away.store(false, Ordering::Relaxed);

        if let Some(hub) = self.kazumi.get() {
            hub.clear_all();
        }
        if let Some(hub) = self.iptv.get() {
            hub.clear_all();
        }
        for plugin in self.plugin_list() {
            let _ = self.plugin_uninstall(&plugin.id);
        }

        // 5. 事务性清空数据库全部用户表（保留迁移表与默认 Owner 档案）。
        self.library.reset_all_data().await?;

        // 6. 清理 data_dir 下磁盘缓存目录与外围配置文件（不动已打开的 SQLite 数据库文件）。
        for sub_dir in [
            "artwork",
            "subtitles",
            "trickplay",
            "offline",
            "cache",
            "danmaku",
            "kazumi_rules",
            "iptv",
            "plugins",
        ] {
            let target = self.data_dir.join(sub_dir);
            if target.exists() {
                let _ = std::fs::remove_dir_all(&target);
            }
        }
        let _ = std::fs::remove_file(self.data_dir.join("connect_peers.json"));

        tracing::info!(
            target: "fira_core::maintenance",
            data_dir = %self.data_dir.display(),
            "completed full app data reset"
        );

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 局域网自动发现 NAS（mDNS / WS-Discovery / SSDP，复用自 `moonmusic`）。
    pub async fn discover_lan(&self, timeout_ms: u64) -> Vec<DiscoveredService> {
        discovery::discover(Duration::from_millis(timeout_ms)).await
    }

    // -----------------------------------------------------------------------
    // Jellyfin 对齐能力：Next Up、相似推荐与整季/整剧批量标记已看
    // -----------------------------------------------------------------------

    /// 获取 Jellyfin 风格的「接下来观看（Next Up）」分集列表（自动按当前激活家庭档案隔离与分级过滤）。
    pub async fn list_next_up_episodes(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_next_up_episodes_for_profile(Some(active.id), limit)
            .await
    }

    /// 获取 Jellyfin 风格的「更多类似内容（More Like This）」本地相似影视推荐（按当前激活家庭档案过滤）。
    pub async fn list_similar_items(
        &self,
        item_id: MediaItemId,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_similar_items_for_profile(item_id, Some(active.id), limit)
            .await
    }

    /// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」（按当前激活家庭档案隔离）。
    pub async fn mark_series_or_season_watched(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
    ) -> Result<u32> {
        let active = self.get_active_profile().await?;
        let updated = self
            .library
            .mark_series_or_season_watched_for_profile(series_id, season_no, watched, active.id)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(updated)
    }

    // -----------------------------------------------------------------------
    // 演职员、类型标签、多维筛选与多版本聚合（LIB-08 / LIB-06 / SRC-09）
    // -----------------------------------------------------------------------

    /// 列出指定影片的全部演职员关联（`LIB-08`）。
    pub async fn list_item_credits(&self, item_id: MediaItemId) -> Result<Vec<ItemCredit>> {
        self.library.list_item_credits(item_id).await
    }

    /// 写入或覆盖指定影片的演职员关联（`LIB-08`）。
    pub async fn upsert_item_credits(
        &self,
        item_id: MediaItemId,
        credits: Vec<CreditInput>,
    ) -> Result<Vec<ItemCredit>> {
        self.library.upsert_item_credits(item_id, credits).await
    }

    /// 查询演职员完整资料及其在本地片库参演/主创的全部电影与剧集（按当前激活家庭档案分级过滤，`LIB-08`）。
    pub async fn get_person_detail(&self, person_id: i64) -> Result<PersonDetail> {
        let active = self.get_active_profile().await?;
        self.library
            .get_person_detail_for_profile(person_id, Some(active.id))
            .await
    }

    /// 按姓名规范化查找演职员主键 ID（`LIB-08`）。
    pub async fn find_person_by_name(&self, name: &str) -> Result<Option<i64>> {
        self.library.find_person_by_name(name).await
    }

    /// 列出资料库中对当前激活家庭档案可见的全部类型标签及数量（`LIB-06`）。
    pub async fn list_genres(&self) -> Result<Vec<GenreCount>> {
        let active = self.get_active_profile().await?;
        self.library.list_genres_for_profile(Some(active.id)).await
    }

    /// 写入或更新指定影片的类型标签（`LIB-06`）。
    pub async fn upsert_item_genres(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
    ) -> Result<Vec<String>> {
        self.library.upsert_item_genres(item_id, genres).await
    }

    /// 按分类（含独立番剧视图）、类型、年份、HDR、4K/分辨率、观看状态与排序条件多维筛选资料库（自动应用当前激活家庭档案，`LIB-06`）。
    pub async fn list_items_filtered(
        &self,
        filter: LibraryFilter,
    ) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_items_filtered_for_profile(filter, Some(active.id))
            .await
    }

    /// 列出同一影片跨本机 / NAS / 媒体服务器聚合的全部可用媒体版本（按当前激活家庭档案过滤，`SRC-09`）。
    pub async fn list_item_versions(&self, item_id: MediaItemId) -> Result<Vec<MediaVersionEntry>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_item_versions_for_profile(item_id, Some(active.id))
            .await
    }

    /// 按指定家庭档案列出同一影片的全部可用媒体版本（遵守档案内容分级门禁，`SRC-09`）。
    pub async fn list_item_versions_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<Vec<MediaVersionEntry>> {
        self.library
            .list_item_versions_for_profile(item_id, Some(profile_id))
            .await
    }

    /// 按本地/局域网优先或画质优先策略为多版本影片智能选择最佳播放版本（按当前激活家庭档案过滤，`SRC-09`）。
    pub async fn select_best_version(
        &self,
        item_id: MediaItemId,
        prefer_local: bool,
    ) -> Result<Option<MediaVersionEntry>> {
        let active = self.get_active_profile().await?;
        self.library
            .select_best_version_for_profile(item_id, Some(active.id), prefer_local)
            .await
    }

    // -----------------------------------------------------------------------
    // DLNA / UPnP MediaServer 浏览（SRC-07）
    // -----------------------------------------------------------------------

    /// 拉取并解析 UPnP DLNA MediaServer 设备描述 XML（提取 `ContentDirectory:1` 控制端点）。
    pub async fn inspect_dlna_media_server(
        &self,
        description_url: &str,
    ) -> Result<DlnaMediaServer> {
        let client = fira_vfs::dlna::DlnaBrowserClient::new()?;
        tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            client.fetch_device_description(description_url),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "dlna inspect timed out"))?
    }

    /// 浏览 DLNA MediaServer `ContentDirectory:1` 指定容器的子目录与视频列表（根容器通常为 `"0"`）。
    pub async fn browse_dlna_media_server(
        &self,
        control_url: &str,
        object_id: &str,
        start: u32,
        count: u32,
    ) -> Result<DlnaBrowsePage> {
        let client = fira_vfs::dlna::DlnaBrowserClient::new()?;
        tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            client.browse_children(control_url, object_id, start, count),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "dlna browse timed out"))?
    }

    /// 当前是否处于「外出网络」状态（影响多地址故障转移优先级）。
    pub fn is_network_away(&self) -> bool {
        self.network_away.load(Ordering::Relaxed)
    }

    /// 读取 Home / Away 网络故障转移状态。
    pub async fn network_status(&self) -> Result<NetworkStatus> {
        let home_ssids = self
            .library
            .get_setting(SETTING_HOME_SSIDS.to_string())
            .await?
            .unwrap_or_default();
        let manual_away = self
            .library
            .get_setting(SETTING_MANUAL_AWAY.to_string())
            .await?
            .is_some_and(|v| v == "true");
        let env = self
            .network_env
            .read()
            .map(|g| g.clone())
            .unwrap_or_default();
        let is_away = manual_away || evaluate_network_away(&env, Some(&home_ssids));
        self.apply_network_away(is_away);
        Ok(NetworkStatus {
            is_away,
            manual_away,
            current_ssid: env.current_ssid,
            home_ssids,
        })
    }

    /// 更新平台注入的网络环境（蜂窝 / Wi-Fi / 有线 / 计费 / SSID / 电量），刷新故障转移顺序并实时重评估离线下载策略。
    pub async fn set_network_environment(&self, env: NetworkEnvironment) -> Result<NetworkStatus> {
        if let Ok(mut guard) = self.network_env.write() {
            *guard = env;
        }
        let status = self.network_status().await?;
        self.reconcile_offline_downloads_for_network().await;
        Ok(status)
    }

    /// 更新家庭 Wi-Fi SSID 列表与手动外出模式开关。
    pub async fn set_network_preferences(
        &self,
        home_ssids: String,
        manual_away: bool,
    ) -> Result<NetworkStatus> {
        self.library
            .set_setting(
                SETTING_HOME_SSIDS.to_string(),
                home_ssids.trim().to_string(),
            )
            .await?;
        self.library
            .set_setting(
                SETTING_MANUAL_AWAY.to_string(),
                if manual_away { "true" } else { "false" }.to_string(),
            )
            .await?;
        self.network_status().await
    }

    fn apply_network_away(&self, away: bool) {
        let prev = self.network_away.swap(away, Ordering::Relaxed);
        if prev != away {
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.clear();
            }
            self.direct_cache.clear_all();
        }
    }

    /// 新增媒体源。
    pub async fn add_source(&self, config: SourceConfig) -> Result<SourceId> {
        validate_source_config(&config)?;
        let id = self.library.add_source(config).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(id)
    }

    /// 修改已保存媒体源（`config.id` 必须存在），并驱逐旧 VFS 连接缓存以便按新配置重连。
    pub async fn update_source(&self, config: SourceConfig) -> Result<()> {
        let id = config
            .id
            .ok_or_else(|| FiraError::invalid("update_source requires a source id"))?;
        validate_source_config(&config)?;
        self.library.update_source(config).await?;
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.remove(&id);
        }
        self.direct_cache.clear_source(id);
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(())
    }

    /// 持久化更新单个媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`，`SRC-08`）。
    pub async fn set_source_scan_mode(&self, id: SourceId, mode: SourceScanMode) -> Result<()> {
        if mode.is_direct() {
            let rec = self.library.get_source(id).await?;
            if !is_media_server(rec.config.kind) {
                return Err(FiraError::invalid(
                    "direct scan_mode is only supported for jellyfin, emby, and plex sources",
                ));
            }
        }
        self.library.set_source_scan_mode(id, mode).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(())
    }

    /// 读取单个媒体源当前的扫描模式（`all` / `selected` / `on_demand`）。
    pub async fn get_source_scan_mode(&self, id: SourceId) -> Result<SourceScanMode> {
        let rec = self.library.get_source(id).await?;
        Ok(rec.config.scan_mode())
    }

    /// 显式切换单部影视条目（电影、单集或整剧）的已看/未看状态（按当前激活家庭档案隔离；主档案同步回写媒体服务器）。
    pub async fn set_item_watched(&self, item_id: MediaItemId, watched: bool) -> Result<()> {
        let active = self.get_active_profile().await?;
        self.set_item_watched_for_profile(item_id, watched, active.id)
            .await
    }

    /// 按指定家庭档案显式切换单部影视条目的已看/未看状态。
    pub async fn set_item_watched_for_profile(
        &self,
        item_id: MediaItemId,
        watched: bool,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.library.get_profile(profile_id).await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile.id)
            .await?;
        self.library
            .set_item_watched_for_profile(item_id, watched, profile.id)
            .await?;

        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            let uid = detail.summary.uid.0.clone();
            if let Ok(Some((source_id, remote_item_id))) =
                self.library.find_media_file_link_by_uid(uid).await
            {
                self.spawn_sync_server_watched(source_id, remote_item_id, watched)
                    .await;
            }
        }
        if watched {
            self.maybe_auto_clean_watched_downloads().await;
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    async fn spawn_sync_server_watched(
        &self,
        source_id: SourceId,
        remote_item_id: String,
        watched: bool,
    ) {
        let Ok(source) = self.library.get_source(source_id).await else {
            return;
        };
        let is_away = self.is_network_away();
        let insecure_tls = source.config.allow_insecure_tls();
        let Ok(base_url) = media_server::server_base_url_for_network(&source.config, is_away)
        else {
            return;
        };
        let Some(token) = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
        else {
            return;
        };
        if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            let kind = source.config.kind;
            tokio::spawn(async move {
                let _ = media_server::jellyfin_set_watched_with_tls(
                    kind,
                    &base_url,
                    &token,
                    &remote_item_id,
                    watched,
                    insecure_tls,
                )
                .await;
            });
        } else if source.config.kind == SourceKind::Plex {
            tokio::spawn(async move {
                let _ = media_server::plex_set_watched_with_tls(
                    &base_url,
                    &token,
                    &remote_item_id,
                    watched,
                    insecure_tls,
                )
                .await;
            });
        }
    }

    /// 显式切换剧集指定季全部单集的已看/未看状态（按当前激活家庭档案隔离），返回更新分集数。
    pub async fn set_season_watched(
        &self,
        series_id: MediaItemId,
        season_number: i32,
        watched: bool,
    ) -> Result<u32> {
        let active = self.get_active_profile().await?;
        let detail = self
            .library
            .get_media_detail_for_profile(series_id, active.id)
            .await
            .ok();
        let updated = self
            .library
            .set_season_watched_for_profile(series_id, season_number, watched, active.id)
            .await?;
        if active.uid == DEFAULT_OWNER_PROFILE_UID {
            if let Some(detail) = detail {
                let mut targets: Vec<(SourceId, String)> = Vec::new();
                for ep in detail
                    .episodes
                    .iter()
                    .filter(|e| e.season_no == Some(season_number as u32))
                {
                    if let Ok(Some(link)) = self
                        .library
                        .find_media_file_link_by_uid(ep.uid.0.clone())
                        .await
                    {
                        targets.push(link);
                    }
                }
                for (source_id, remote_id) in targets {
                    self.spawn_sync_server_watched(source_id, remote_id, watched)
                        .await;
                }
            }
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(updated)
    }

    /// 切换单部影视条目的收藏状态，并在主档案且关联媒体服务器（Jellyfin/Emby/Plex）时异步回写服务端。
    pub async fn set_favorite(&self, item_id: MediaItemId, favorite: bool) -> Result<()> {
        let active = self.get_active_profile().await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, active.id)
            .await
            .ok();
        self.library.set_favorite(item_id, favorite).await?;

        if active.uid == DEFAULT_OWNER_PROFILE_UID {
            if let Some(detail) = detail {
                if let Ok(Some((source_id, remote_item_id))) = self
                    .library
                    .find_media_file_link_by_uid(detail.summary.uid.0)
                    .await
                {
                    if let Ok(source) = self.library.get_source(source_id).await {
                        let is_away = self.is_network_away();
                        let insecure_tls = source.config.allow_insecure_tls();
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby)
                            {
                                let kind = source.config.kind;
                                tokio::spawn(async move {
                                    let _ = media_server::jellyfin_set_favorite_with_tls(
                                        kind,
                                        &base_url,
                                        &token,
                                        &remote_item_id,
                                        favorite,
                                        insecure_tls,
                                    )
                                    .await;
                                });
                            } else if source.config.kind == SourceKind::Plex {
                                tokio::spawn(async move {
                                    let _ = media_server::plex_set_favorite_with_tls(
                                        &base_url,
                                        &token,
                                        &remote_item_id,
                                        favorite,
                                        insecure_tls,
                                    )
                                    .await;
                                });
                            }
                        }
                    }
                }
            }
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 清除单个条目的「继续观看」未看完续播断点（按当前激活家庭档案隔离，不将其标记为已看）。
    ///
    /// 若当前为主档案且该条目关联自 Jellyfin / Emby / Plex 且原本处于未看完进行中状态，
    /// 也会在后台尽力向服务端上报 `position_ms = 0, is_watched = false` 以同步移除继续观看。
    pub async fn clear_watch_progress(&self, item_id: MediaItemId) -> Result<()> {
        let active = self.get_active_profile().await?;
        self.clear_watch_progress_for_profile(item_id, active.id)
            .await
    }

    /// 按指定家庭档案清除单个条目的未看完续播断点。
    pub async fn clear_watch_progress_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.library.get_profile(profile_id).await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile.id)
            .await?;
        let was_in_progress = !detail.summary.is_watched && detail.summary.position_ms > 0;
        let mut cleared_owner_uids: Vec<String> = Vec::new();
        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            if was_in_progress {
                cleared_owner_uids.push(detail.summary.uid.0.clone());
            }
            if detail.summary.kind == MediaKind::Series {
                for ep in &detail.episodes {
                    if !ep.is_watched && ep.position_ms > 0 {
                        cleared_owner_uids.push(ep.uid.0.clone());
                    }
                }
            }
        }
        self.library
            .clear_watch_progress_for_profile(item_id, profile.id)
            .await?;

        for cleared_uid in &cleared_owner_uids {
            let _ = self.lan_sync_record_tombstone(cleared_uid).await;
        }

        if profile.uid == DEFAULT_OWNER_PROFILE_UID && was_in_progress {
            let uid = detail.summary.uid.0.clone();
            let dur_ms = detail.summary.duration_ms;
            if let Ok(Some((source_id, remote_item_id))) =
                self.library.find_media_file_link_by_uid(uid).await
            {
                if let Ok(source) = self.library.get_source(source_id).await {
                    let is_away = self.is_network_away();
                    let insecure_tls = source.config.allow_insecure_tls();
                    if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            let kind = source.config.kind;
                            tokio::spawn(async move {
                                let _ = media_server::jellyfin_report_progress_with_tls(
                                    kind,
                                    &base_url,
                                    &token,
                                    &remote_item_id,
                                    0,
                                    false,
                                    insecure_tls,
                                )
                                .await;
                            });
                        }
                    } else if source.config.kind == SourceKind::Plex {
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            tokio::spawn(async move {
                                let _ = media_server::plex_report_progress_with_tls(
                                    &base_url,
                                    &token,
                                    &remote_item_id,
                                    0,
                                    dur_ms,
                                    false,
                                    insecure_tls,
                                )
                                .await;
                            });
                        }
                    }
                }
            }
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 手动覆盖单部影视条目的元数据 / `overlay_json` / 外部数据库 ID 绑定，并入队跨设备同步。
    pub async fn set_manual_metadata_override(
        &self,
        item_id: MediaItemId,
        override_data: ManualMetadataOverride,
    ) -> Result<()> {
        self.library
            .set_manual_metadata_override(item_id, override_data)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 试连未保存或待编辑的媒体源配置（列出 `root_path`，带 20 秒超时）。
    ///
    /// 若提供 `ephemeral_password` 则优先使用该临时密码，否则按 `config.credential_ref`
    /// 从钥匙串读取。
    pub async fn test_source(
        &self,
        config: SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<()> {
        validate_source_addresses(&config)?;
        if is_media_server(config.kind) {
            return self.test_media_server(&config, ephemeral_password).await;
        }
        let password = self.resolve_password(&config, ephemeral_password);
        let dir = VfsPath::parse(&config.root_path).unwrap_or_else(VfsPath::root);
        let probe = async move {
            let vfs = fira_vfs::open(&config, password)?;
            vfs.list_dir(&dir).await.map(|_| ())
        };
        tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "source test timed out"))?
    }

    /// 登录 Jellyfin / Emby 并把 AccessToken 存入系统钥匙串，返回凭据引用（不向 UI 回传 token）。
    pub async fn server_login(
        &self,
        kind: SourceKind,
        address: &str,
        username: &str,
        password: &str,
    ) -> Result<String> {
        self.server_login_with_tls(kind, address, username, password, false)
            .await
    }

    /// 登录 Jellyfin / Emby（支持显式 opt-in 自签名/无效 TLS 证书），并将 AccessToken 存入系统钥匙串。
    pub async fn server_login_with_tls(
        &self,
        kind: SourceKind,
        address: &str,
        username: &str,
        password: &str,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let token = media_server::jellyfin_login_with_tls(
            kind,
            address,
            username,
            password,
            allow_insecure_tls,
        )
        .await?;
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::internal("credential store unavailable"))?;
        let cred_ref = format!("fira_server_{}", uuid::Uuid::new_v4().simple());
        store.set(&cred_ref, &token)?;
        Ok(cred_ref)
    }

    // ------------------------------------------------------------------------
    // 家庭用户档案与家长控制（NOD-05）
    // ------------------------------------------------------------------------

    /// 列出全部家庭用户档案（默认 `"owner"` 主档案排在最前）。
    pub async fn list_profiles(&self) -> Result<Vec<UserProfile>> {
        self.library.list_profiles().await
    }

    /// 按主键 ID 读取单个家庭用户档案。
    pub async fn get_profile(&self, id: i64) -> Result<UserProfile> {
        self.library.get_profile(id).await
    }

    /// 获取当前激活的家庭用户档案（若未配置或目标已被删除，自动回退到 `"owner"` 主档案）。
    pub async fn get_active_profile(&self) -> Result<UserProfile> {
        self.library
            .get_active_or_owner_profile(SETTING_ACTIVE_PROFILE_ID)
            .await
    }

    /// 切换当前激活的家庭用户档案并持久化到 SQLite `setting`。
    pub async fn set_active_profile(&self, id: i64) -> Result<UserProfile> {
        let profile = self.library.get_profile(id).await?;
        self.library
            .set_setting(
                SETTING_ACTIVE_PROFILE_ID.to_string(),
                profile.id.to_string(),
            )
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 新建家庭用户档案。
    pub async fn create_profile(&self, input: CreateProfileInput) -> Result<UserProfile> {
        let profile = self.library.create_profile(input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 更新家庭用户档案属性（名称、头像色、儿童模式、分级上限与 PIN）。
    pub async fn update_profile(&self, id: i64, input: UpdateProfileInput) -> Result<UserProfile> {
        let profile = self.library.update_profile(id, input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 删除家庭用户档案（不可删除 `"owner"`；若删除的是当前激活档案，则自动回退到 `"owner"`）。
    pub async fn delete_profile(&self, id: i64) -> Result<bool> {
        let was_active = self
            .library
            .get_setting(SETTING_ACTIVE_PROFILE_ID.to_string())
            .await?
            .and_then(|s| s.trim().parse::<i64>().ok())
            == Some(id);
        let deleted = self.library.delete_profile(id).await?;
        if deleted && was_active {
            if let Ok(owner) = self
                .library
                .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
                .await
            {
                let _ = self
                    .library
                    .set_setting(SETTING_ACTIVE_PROFILE_ID.to_string(), owner.id.to_string())
                    .await;
            }
        }
        if deleted {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(deleted)
    }

    /// 校验指定家庭档案的访问 PIN（未设 PIN 时返回 `Ok(true)`）。
    pub async fn verify_profile_pin(&self, id: i64, pin: String) -> Result<bool> {
        self.library.verify_profile_pin(id, pin).await
    }

    /// 按指定档案列出影视条目（带分档案进度与儿童/分级过滤）。
    pub async fn list_media_for_profile(
        &self,
        profile_id: i64,
        kind: Option<MediaKind>,
        query: Option<String>,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .list_media_for_profile(profile_id, kind, query, limit, offset)
            .await
    }

    /// 按当前激活家庭档案获取「继续观看」列表（严格隔离进度并执行儿童/分级过滤）。
    pub async fn list_continue_watching(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_continue_watching_for_profile(active.id, limit)
            .await
    }

    /// 按指定档案获取「继续观看」列表（严格隔离进度并执行儿童/分级过滤）。
    pub async fn list_continue_watching_for_profile(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .list_continue_watching_for_profile(profile_id, limit)
            .await
    }

    /// 列出指定档案的全部观影进度记录。
    pub async fn list_profile_progress(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<ProfileWatchProgress>> {
        self.library.list_profile_progress(profile_id, limit).await
    }

    /// 按当前激活家庭档案执行多语言全文检索（在分页/LIMIT 前强制执行儿童模式与分级过滤）。
    pub async fn search_media(&self, query: &str, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .search_media_for_profile(active.id, query, limit)
            .await
    }

    /// 按指定家庭档案执行多语言全文检索（在分页/LIMIT 前强制执行儿童模式与分级过滤）。
    pub async fn search_media_for_profile(
        &self,
        profile_id: i64,
        query: &str,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .search_media_for_profile(profile_id, query, limit)
            .await
    }

    /// 按当前激活家庭档案读取条目详情（强制执行内容分级门禁并返回当前档案独立观影进度）。
    pub async fn get_media_detail(&self, item_id: MediaItemId) -> Result<MediaItemDetail> {
        let active = self.get_active_profile().await?;
        self.library
            .get_media_detail_for_profile(item_id, active.id)
            .await
    }

    /// 按指定家庭档案读取条目详情（强制执行内容分级门禁并返回该档案独立观影进度）。
    pub async fn get_media_detail_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<MediaItemDetail> {
        self.library
            .get_media_detail_for_profile(item_id, profile_id)
            .await
    }

    /// 保存指定档案的观影进度记录。
    pub async fn save_profile_progress(
        &self,
        profile_id: i64,
        input: SaveProfileProgressInput,
    ) -> Result<ProfileWatchProgress> {
        let saved = self
            .library
            .save_profile_progress(profile_id, input)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(saved)
    }

    async fn test_media_server(
        &self,
        config: &SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<()> {
        let base_urls = media_server::server_base_urls_for_network(config, self.is_network_away())?;
        let secret = self.resolve_password(config, ephemeral_password.clone());
        let insecure_tls = config.allow_insecure_tls();
        let probe = async {
            let mut last_err: Option<FiraError> = None;
            for base_url in &base_urls {
                let attempt = match config.kind {
                    SourceKind::Jellyfin | SourceKind::Emby => {
                        let username = config
                            .options
                            .get("username")
                            .map(String::as_str)
                            .unwrap_or("");
                        if let Some(password) =
                            ephemeral_password.as_deref().filter(|p| !p.is_empty())
                        {
                            if !username.trim().is_empty() {
                                // 明文字段按密码处理：先登录验证（返回的 token 不落盘）。
                                media_server::jellyfin_login_with_tls(
                                    config.kind,
                                    base_url,
                                    username,
                                    password,
                                    insecure_tls,
                                )
                                .await
                                .map(|_| ())
                            } else {
                                media_server::jellyfin_ping_with_tls(
                                    config.kind,
                                    base_url,
                                    password,
                                    insecure_tls,
                                )
                                .await
                            }
                        } else {
                            let token = secret.as_deref().ok_or_else(|| {
                                FiraError::new(ErrorCode::Auth, "missing Jellyfin credential")
                            })?;
                            media_server::jellyfin_ping_with_tls(
                                config.kind,
                                base_url,
                                token,
                                insecure_tls,
                            )
                            .await
                        }
                    }
                    SourceKind::Plex => {
                        let token = secret
                            .as_deref()
                            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing Plex token"))?;
                        media_server::plex_ping_with_tls(base_url, token, insecure_tls).await
                    }
                    _ => Err(FiraError::unsupported("unsupported media server kind")),
                };
                match attempt {
                    Ok(()) => return Ok(()),
                    Err(err) if err.code == ErrorCode::Network => {
                        last_err = Some(err);
                    }
                    Err(err) => return Err(err),
                }
            }
            Err(last_err.unwrap_or_else(|| {
                FiraError::new(ErrorCode::Network, "all media server URLs failed")
            }))
        };
        tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "media server test timed out"))?
    }

    /// 枚举服务器上的 SMB 共享或 NFS 导出（支持未保存配置 + 临时密码，带 20 秒超时）。
    pub async fn list_shares(
        &self,
        config: SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<Vec<ShareInfo>> {
        validate_source_addresses(&config)?;
        let password = self.resolve_password(&config, ephemeral_password);
        tokio::time::timeout(REMOTE_OP_TIMEOUT, fira_vfs::list_shares(&config, password))
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "listing shares timed out"))?
    }

    /// 浏览未保存媒体源配置下的指定子目录（添加 SMB / WebDAV / NFS / SFTP 时选目录用，带 20 秒超时）。
    pub async fn browse_source(
        &self,
        config: SourceConfig,
        path: &str,
        ephemeral_password: Option<String>,
    ) -> Result<SourceListing> {
        validate_source_addresses(&config)?;
        if !config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources can be browsed",
            ));
        }
        let dir = VfsPath::parse(path)
            .ok_or_else(|| FiraError::invalid("browse path must not contain .."))?;
        let password = self.resolve_password(&config, ephemeral_password);
        let probe = async move {
            let vfs = fira_vfs::open(&config, password)?;
            vfs.list_dir(&dir).await
        };
        let entries = tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "browse timed out"))??;
        Ok(SourceListing::from_entries(entries))
    }

    /// 浏览已保存媒体源的指定目录：复用 VFS 连接缓存并标注已入库文件与子目录（带 20 秒超时）。
    pub async fn browse_saved_source(
        &self,
        source_id: SourceId,
        path: &str,
    ) -> Result<SourceListing> {
        let record = self.library.get_source(source_id).await?;
        if !record.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources can be browsed",
            ));
        }
        let dir = VfsPath::parse(path)
            .ok_or_else(|| FiraError::invalid("browse path must not contain .."))?;
        let vfs = self.vfs_for_source(&record.config)?;
        let entries = tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.list_dir(&dir))
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "browse timed out"))??;
        let (imported_files, imported_folders) = self
            .library
            .imported_in_dir(source_id, dir.as_str())
            .await
            .unwrap_or_default();
        Ok(SourceListing::from_entries_with_imported(
            entries,
            &imported_files,
            &imported_folders,
        ))
    }

    /// 自动发现当前设备上的常见本地视频目录（VLC 风格零配置发现）。
    pub fn discover_local_media_folders(&self) -> Vec<LocalMediaFolder> {
        local_discovery::discover_local_media_folders()
    }

    /// 直接解析已保存媒体源内任意视频文件的播放目标（免扫库即时串流）：
    /// - 本地源直传绝对路径；
    /// - 网络源注册到 `127.0.0.1` 回环 Range 代理，返回 `item_id = MediaItemId(0)` 与
    ///   `item_uid = "remote:<source_id>:<rel_path>"`；
    /// - `.mpls` / `.bdmv` 自动解析为无缝 `.m2ts` / `Concat` 回环流；`.iso` 返回明确提示。
    pub async fn resolve_remote_file_playback(
        &self,
        source_id: SourceId,
        rel_path: &str,
    ) -> Result<PlaybackTarget> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources support direct file playback",
            ));
        }
        let vpath = VfsPath::parse(rel_path)
            .filter(|p| !p.is_root())
            .ok_or_else(|| FiraError::invalid("invalid remote file path"))?;

        let empty_seen = std::collections::HashSet::new();

        if bluray::is_disc_iso_path(vpath.as_str()) {
            if source.config.kind == SourceKind::Local {
                let base = source
                    .config
                    .addresses
                    .first()
                    .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
                let local_path = join_local_path(base, vpath.as_str());
                let size_bytes = std::fs::metadata(&local_path).map(|m| m.len()).unwrap_or(0);
                let title = vpath
                    .file_name()
                    .unwrap_or("Blu-ray ISO")
                    .rsplit_once('.')
                    .map(|(stem, _)| stem)
                    .unwrap_or("Blu-ray ISO")
                    .to_string();
                let external_subtitles = self
                    .discover_live_sidecar_subtitles(
                        &source.config,
                        None,
                        vpath.as_str(),
                        &empty_seen,
                    )
                    .await;
                return Ok(PlaybackTarget {
                    item_id: MediaItemId(0),
                    item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
                    title,
                    subtitle: Some("Blu-ray / DVD ISO Disc Menu".to_string()),
                    uri: local_path,
                    via_proxy: false,
                    container: "iso".to_string(),
                    size_bytes,
                    resume_position_ms: 0,
                    duration_ms: 0,
                    dolby_vision_profile: None,
                    dolby_vision_compat_id: None,
                    external_subtitles,
                });
            }
            let fallback_title = vpath
                .file_name()
                .unwrap_or("Blu-ray ISO")
                .rsplit_once('.')
                .map(|(stem, _)| stem)
                .filter(|s| !s.is_empty())
                .unwrap_or("Blu-ray ISO")
                .to_string();
            let remote_vfs = self.vfs_for_source(&source.config).ok();
            let external_subtitles = self
                .discover_live_sidecar_subtitles(
                    &source.config,
                    remote_vfs,
                    vpath.as_str(),
                    &empty_seen,
                )
                .await;
            return self
                .resolve_remote_iso_playback_target(
                    source_id,
                    vpath.as_str(),
                    MediaItemId(0),
                    format!("remote:{}:{}", source_id.0, vpath.as_str()),
                    fallback_title,
                    0,
                    0,
                    None,
                    None,
                    external_subtitles,
                )
                .await;
        }
        if bluray::is_bdmv_descriptor_path(vpath.as_str()) {
            let playlist_id = bluray::parse_mpls_playlist_id(vpath.as_str());
            let plan = self
                .resolve_bluray_playlist_source(source_id, vpath.as_str(), playlist_id)
                .await?;
            let remote_vfs = if source.config.kind == SourceKind::Local {
                None
            } else {
                self.vfs_for_source(&source.config).ok()
            };
            let external_subtitles = self
                .discover_live_sidecar_subtitles(
                    &source.config,
                    remote_vfs,
                    vpath.as_str(),
                    &empty_seen,
                )
                .await;
            return Ok(PlaybackTarget {
                item_id: MediaItemId(0),
                item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
                title: plan
                    .disc_title
                    .unwrap_or_else(|| plan.playlist_name.clone()),
                subtitle: Some(plan.playlist_name),
                uri: plan.playable_uri,
                via_proxy: plan.via_proxy,
                container: "m2ts".to_string(),
                size_bytes: 0,
                resume_position_ms: 0,
                duration_ms: plan.duration_ms,
                dolby_vision_profile: None,
                dolby_vision_compat_id: None,
                external_subtitles,
            });
        }

        let (uri, via_proxy, size_bytes, remote_vfs) = if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = join_local_path(base, vpath.as_str());
            let size = std::fs::metadata(&full).map(|m| m.len()).unwrap_or(0);
            (full, false, size, None)
        } else {
            let vfs = self.vfs_for_source(&source.config)?;
            let meta = tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.stat(&vpath))
                .await
                .map_err(|_| FiraError::new(ErrorCode::Network, "remote file stat timed out"))??;
            let url = self
                .proxy
                .register_video(vfs.clone(), vpath.clone(), Some(meta.size))
                .await?;
            (url, true, meta.size, Some(vfs))
        };

        let external_subtitles = self
            .discover_live_sidecar_subtitles(
                &source.config,
                remote_vfs,
                vpath.as_str(),
                &empty_seen,
            )
            .await;

        let file_name = vpath.file_name().unwrap_or(vpath.as_str());
        let title = file_name
            .rsplit_once('.')
            .map(|(stem, _)| stem)
            .filter(|s| !s.is_empty())
            .unwrap_or(file_name)
            .to_string();
        let container = vpath
            .extension()
            .map(str::to_ascii_lowercase)
            .unwrap_or_default();

        Ok(PlaybackTarget {
            item_id: MediaItemId(0),
            item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
            title,
            subtitle: Some(source.config.name),
            uri,
            via_proxy,
            container,
            size_bytes,
            resume_position_ms: 0,
            duration_ms: 0,
            dolby_vision_profile: None,
            dolby_vision_compat_id: None,
            external_subtitles,
        })
    }

    /// 获取观影与片库统计总览（按当前激活家庭档案隔离与分级过滤）。
    pub async fn viewing_stats(&self, recent_limit: u32) -> Result<ViewingStats> {
        let active = self.get_active_profile().await?;
        self.library
            .viewing_stats_for_profile(Some(active.id), recent_limit)
            .await
    }

    /// 列出全部自定义片单与智能片单（按当前激活家庭档案隔离与分级过滤）。
    pub async fn list_collections(&self) -> Result<Vec<CollectionSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_collections_for_profile(Some(active.id))
            .await
    }

    /// 创建自定义或智能片单。
    pub async fn create_collection(
        &self,
        name: String,
        description: String,
        is_smart: bool,
        smart_rules_json: Option<String>,
    ) -> Result<i64> {
        let id = self
            .library
            .create_collection(name, description, is_smart, smart_rules_json)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(id)
    }

    /// 更新片单信息或智能规则。
    pub async fn update_collection(
        &self,
        id: i64,
        name: String,
        description: String,
        smart_rules_json: Option<String>,
    ) -> Result<()> {
        self.library
            .update_collection(id, name, description, smart_rules_json)
            .await
    }

    /// 删除片单。
    pub async fn delete_collection(&self, id: i64) -> Result<()> {
        self.library.delete_collection(id).await
    }

    /// 向手动片单加入影片。
    pub async fn add_to_collection(&self, collection_id: i64, item_id: MediaItemId) -> Result<()> {
        self.library.add_to_collection(collection_id, item_id).await
    }

    /// 从手动片单移出影片。
    pub async fn remove_from_collection(
        &self,
        collection_id: i64,
        item_id: MediaItemId,
    ) -> Result<()> {
        self.library
            .remove_from_collection(collection_id, item_id)
            .await
    }

    /// 获取片单内的影片列表（按当前激活家庭档案隔离并排除 NSFW 与超龄内容）。
    pub async fn list_collection_items(&self, collection_id: i64) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_collection_items_for_profile(collection_id, Some(active.id))
            .await
    }

    /// 查询某部影片所属的手动片单 ID 列表。
    pub async fn list_item_collection_ids(&self, item_id: MediaItemId) -> Result<Vec<i64>> {
        self.library.list_item_collection_ids(item_id).await
    }

    /// 获取媒体库健康总览。
    pub async fn health_summary(&self) -> Result<HealthSummary> {
        self.library.health_summary().await
    }

    /// 生成完整的媒体库健康诊断报告（总览、重复影片、失效文件、缺失海报、未匹配元数据与光盘/BDMV 条目）。
    pub async fn health_report(&self, limit: u32) -> Result<LibraryHealthReport> {
        self.library.health_report(limit).await
    }

    /// 列出重复影片分组。
    pub async fn health_duplicates(&self) -> Result<Vec<DuplicateVideoGroup>> {
        self.library.health_duplicates().await
    }

    /// 按类型列出库健康问题条目。
    pub async fn health_issues(
        &self,
        kind: HealthIssueKind,
        limit: u32,
    ) -> Result<Vec<HealthIssueItem>> {
        self.library.health_issues(kind, limit).await
    }

    /// 删除重复影片文件（可选同时从磁盘/NAS 删除源文件）。
    pub async fn health_remove_file(&self, file_id: i64, delete_from_disk: bool) -> Result<bool> {
        if delete_from_disk {
            if let Some(fref) = self.library.get_media_file_ref(file_id).await? {
                let source = self.library.get_source(fref.source_id).await?;
                if source.config.kind.is_filesystem() {
                    let vfs = self.vfs_for_source(&source.config)?;
                    if let Some(vpath) = VfsPath::parse(&fref.path) {
                        vfs.delete_file(&vpath).await?;
                    }
                }
            }
        }
        let removed = self.library.remove_media_file(file_id).await?;
        if removed {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(removed)
    }

    /// 清理所有失效的本地文件记录与孤立条目。
    pub async fn health_prune_missing(&self) -> Result<u64> {
        let removed = self.library.prune_missing_files().await?;
        if removed > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(removed)
    }

    /// 删除媒体源并原子级联清理其影视库条目、取消进行中的扫描/离线下载并释放 VFS、Direct Mode 与缩略图缓存。
    pub async fn delete_source(&self, id: SourceId) -> Result<()> {
        // 1. 立即通知该源任何进行中的扫描任务取消，防止后台扫库竞态回写已删源条目。
        if let Ok(mut scans) = self.active_scans.write() {
            if let Some(flag) = scans.remove(&id) {
                flag.store(true, Ordering::Release);
            }
        }
        // 2. 释放 VFS、Direct Mode 与 Trickplay 缓存。
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.remove(&id);
        }
        self.direct_cache.clear_source(id);
        if let Ok(mut dtc) = self.direct_trickplay_cache.write() {
            dtc.retain(|(sid, _), _| *sid != id);
        }

        // 3. 在单事务中彻底清理源、文件、独占影视条目、父剧集、FTS5 索引、观影进度、跳过区间与片单/演职员/类型关联。
        let report = self.library.delete_source_and_report(id).await?;

        // 4. 取消被移除条目关联的离线下载任务并清理磁盘缓存与缩略图缓存。
        self.cleanup_purged_item_artifacts(&report.removed_item_ids, &report.removed_offline_paths)
            .await;

        // 5. 顺带清理数据库内可能存在的历史遗留孤立条目，保证删除后片库 100% 同步。
        if let Ok(extra) = self.library.purge_orphan_media().await {
            if extra.has_changes() {
                self.cleanup_purged_item_artifacts(
                    &extra.removed_item_ids,
                    &extra.removed_offline_paths,
                )
                .await;
            }
        }

        // 6. 若该源关联的钥匙串凭据不再被其他媒体源引用，一并安全清除。
        if let (Some(cred_ref), Some(store)) = (&report.orphan_credential_ref, &self.credentials) {
            let _ = store.delete(cred_ref);
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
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
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.remove(&source_id);
            }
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

    /// 解析单个影视条目的播放地址与外挂字幕：
    /// - 本机 `Local` 源直传绝对路径（零 HTTP 开销）；
    /// - `SMB / WebDAV / NFS / SFTP` 网络源签发 `127.0.0.1` 回环 HTTP Range 代理 URL（凭据隔离 + 预读缓冲）；
    /// - `Jellyfin / Emby / Plex` 由回环代理在服务端注入认证头并转发 Range。
    pub async fn resolve_playback(&self, item_id: MediaItemId) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, None, true).await
    }

    /// 按指定家庭档案解析播放目标（遵守内容分级门禁，并读取该档案的独立续播位置与已看归零规则）。
    pub async fn resolve_playback_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, Some(profile_id), true)
            .await
    }

    async fn resolve_playback_bundle(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
        prefer_offline_cache: bool,
    ) -> Result<PlaybackTarget> {
        let bundle = self
            .library
            .load_playback_resolution_bundle(
                item_id,
                profile_id,
                SETTING_ACTIVE_PROFILE_ID,
                prefer_offline_cache,
            )
            .await?;

        let detail = bundle.detail;
        // 优先命中本地已完成的离线缓存文件（断网也能直接本地播放）
        if prefer_offline_cache {
            if let Some(cached) = bundle.offline_download {
                if cached.status == OfflineStatus::Completed
                    && !cached.local_path.is_empty()
                    && Path::new(&cached.local_path).exists()
                {
                    let size_bytes = std::fs::metadata(&cached.local_path)
                        .map(|m| m.len())
                        .unwrap_or(cached.bytes_done);
                    let bundled_subs = self.list_offline_bundled_subtitles(detail.summary.id);
                    let (offline_dv_profile, offline_dv_compat_id) = cached
                        .file_id
                        .and_then(|fid| bundle.versions.iter().find(|v| v.file_id == fid))
                        .map(|v| (v.dv_profile, v.dv_compat_id))
                        .unwrap_or((detail.dv_profile, detail.dv_compat_id));
                    return Ok(PlaybackTarget {
                        item_id: detail.summary.id,
                        item_uid: detail.summary.uid.0,
                        title: detail.summary.title,
                        subtitle: detail.summary.original_title,
                        uri: cached.local_path,
                        via_proxy: false,
                        container: cached.container,
                        size_bytes,
                        resume_position_ms: compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        duration_ms: detail.summary.duration_ms,
                        dolby_vision_profile: offline_dv_profile,
                        dolby_vision_compat_id: offline_dv_compat_id,
                        external_subtitles: bundled_subs,
                    });
                }
            }
        }

        // 多版本聚合与网络感知选路（SRC-09 / SRC-10）：
        // 结合 Home/Away 状态、多地址远端可达性与本机磁盘文件可用性，动态选出最佳播放版本。
        let versions = bundle.versions;
        let sources = bundle.sources;
        if !versions.is_empty() {
            let is_away = self.is_network_away();
            if let Some(chosen) = pick_best_version_for_network(
                &versions,
                is_away,
                |sid| {
                    sources
                        .get(&sid)
                        .is_some_and(|rec| has_remote_address(&rec.config.addresses))
                },
                |entry| {
                    sources
                        .get(&entry.source_id)
                        .and_then(|rec| rec.config.addresses.first())
                        .is_some_and(|base| Path::new(&join_local_path(base, &entry.path)).exists())
                },
            )
            .cloned()
            {
                let streams = if bundle.primary_file_id == Some(chosen.file_id) {
                    detail.streams.clone()
                } else {
                    self.library.list_file_streams(chosen.file_id).await?
                };
                let preloaded_source = sources.get(&chosen.source_id).cloned();
                return self
                    .resolve_playback_with_selected_file_and_source(
                        detail,
                        chosen.source_id,
                        preloaded_source,
                        chosen.path,
                        chosen.size_bytes,
                        chosen.container,
                        chosen.dv_profile,
                        chosen.dv_compat_id,
                        streams,
                    )
                    .await;
            }
        }

        let source_id = detail
            .source_id
            .ok_or_else(|| FiraError::not_found("media item has no linked source file"))?;
        let rel_path = detail
            .file_path
            .clone()
            .ok_or_else(|| FiraError::not_found("media item has no file path"))?;
        let file_size = detail.file_size;
        let container = detail.container.clone();
        let dv_profile = detail.dv_profile;
        let dv_compat_id = detail.dv_compat_id;
        let streams = detail.streams.clone();
        let preloaded_source = sources.get(&source_id).cloned();
        self.resolve_playback_with_selected_file_and_source(
            detail,
            source_id,
            preloaded_source,
            rel_path,
            file_size,
            container,
            dv_profile,
            dv_compat_id,
            streams,
        )
        .await
    }

    /// 为指定影视条目的特定文件版本（`file_id`）解析播放目标（`SRC-09` 手动切换版本）。
    pub async fn resolve_playback_for_file(
        &self,
        item_id: MediaItemId,
        file_id: i64,
    ) -> Result<PlaybackTarget> {
        let active = self.get_active_profile().await?;
        self.resolve_playback_for_file_and_profile(item_id, file_id, active.id)
            .await
    }

    /// 按指定家庭档案为特定文件版本（`file_id`）解析播放目标。
    pub async fn resolve_playback_for_file_and_profile(
        &self,
        item_id: MediaItemId,
        file_id: i64,
        profile_id: i64,
    ) -> Result<PlaybackTarget> {
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile_id)
            .await?;
        let versions = self
            .library
            .list_item_versions_for_profile(detail.summary.id, Some(profile_id))
            .await?;
        let chosen = versions
            .into_iter()
            .find(|v| v.file_id == file_id)
            .ok_or_else(|| {
                FiraError::not_found(format!(
                    "version file {file_id} not found for media item {item_id}"
                ))
            })?;
        let streams = self.library.list_file_streams(chosen.file_id).await?;
        self.resolve_playback_with_selected_file(
            detail,
            chosen.source_id,
            chosen.path,
            chosen.size_bytes,
            chosen.container,
            chosen.dv_profile,
            chosen.dv_compat_id,
            streams,
        )
        .await
    }

    pub(crate) async fn resolve_playback_uncached(
        &self,
        item_id: MediaItemId,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, None, false).await
    }

    #[allow(clippy::too_many_arguments)]
    async fn resolve_playback_with_selected_file(
        &self,
        detail: MediaItemDetail,
        source_id: SourceId,
        rel_path: String,
        file_size: u64,
        container: String,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        streams: Vec<MediaStreamInfo>,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_with_selected_file_and_source(
            detail,
            source_id,
            None,
            rel_path,
            file_size,
            container,
            dv_profile,
            dv_compat_id,
            streams,
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    async fn resolve_playback_with_selected_file_and_source(
        &self,
        detail: MediaItemDetail,
        source_id: SourceId,
        preloaded_source: Option<SourceRecord>,
        rel_path: String,
        file_size: u64,
        container: String,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        streams: Vec<MediaStreamInfo>,
    ) -> Result<PlaybackTarget> {
        let source = match preloaded_source {
            Some(rec) => rec,
            None => self.library.get_source(source_id).await?,
        };

        if source.config.kind.is_filesystem() {
            if bluray::is_disc_iso_path(&rel_path) {
                if source.config.kind == SourceKind::Local {
                    let base =
                        source.config.addresses.first().ok_or_else(|| {
                            FiraError::invalid("local source missing root folder")
                        })?;
                    let local_path = join_local_path(base, &rel_path);
                    let size_bytes = std::fs::metadata(&local_path)
                        .map(|m| m.len())
                        .unwrap_or(file_size);
                    let mut external_subtitles = Vec::new();
                    let mut seen = std::collections::HashSet::new();
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref sp) = s.external_path {
                            seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                            external_subtitles.push(ExternalSubtitleTarget {
                                title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                language: s.language.clone(),
                                format: s.codec.clone(),
                                uri: join_local_path(base, sp),
                            });
                        }
                    }
                    let live_subs = self
                        .discover_live_sidecar_subtitles(&source.config, None, &rel_path, &seen)
                        .await;
                    external_subtitles.extend(live_subs);
                    return Ok(PlaybackTarget {
                        item_id: detail.summary.id,
                        item_uid: detail.summary.uid.0,
                        title: detail.summary.title,
                        subtitle: detail.summary.original_title,
                        uri: local_path,
                        via_proxy: false,
                        container: "iso".to_string(),
                        size_bytes,
                        resume_position_ms: compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        duration_ms: detail.summary.duration_ms,
                        dolby_vision_profile: dv_profile,
                        dolby_vision_compat_id: dv_compat_id,
                        external_subtitles,
                    });
                }
                let mut external_subtitles = Vec::new();
                let mut seen = std::collections::HashSet::new();
                let remote_vfs = self.vfs_for_source(&source.config).ok();
                if let Some(ref vfs) = remote_vfs {
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref sp) = s.external_path {
                            seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                            if let Some(sub_vpath) = VfsPath::parse(sp) {
                                if let Ok(sub_url) =
                                    self.proxy.register_subtitle(vfs.clone(), sub_vpath).await
                                {
                                    external_subtitles.push(ExternalSubtitleTarget {
                                        title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                }
                let live_subs = self
                    .discover_live_sidecar_subtitles(&source.config, remote_vfs, &rel_path, &seen)
                    .await;
                external_subtitles.extend(live_subs);
                return self
                    .resolve_remote_iso_playback_target(
                        source_id,
                        &rel_path,
                        detail.summary.id,
                        detail.summary.uid.0,
                        detail.summary.title,
                        compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        detail.summary.duration_ms,
                        dv_profile,
                        dv_compat_id,
                        external_subtitles,
                    )
                    .await;
            }
            if bluray::is_bdmv_descriptor_path(&rel_path) {
                let playlist_id = bluray::parse_mpls_playlist_id(&rel_path);
                return self
                    .resolve_bluray_playback_with_detail(
                        detail,
                        source_id,
                        Some(source),
                        rel_path,
                        streams,
                        dv_profile,
                        dv_compat_id,
                        playlist_id,
                    )
                    .await;
            }
        }

        let version_label = if is_media_server(source.config.kind) {
            let mut parts: Vec<String> = Vec::new();
            if let Some(ref res) = detail.summary.resolution_badge {
                if !res.trim().is_empty() {
                    parts.push(res.trim().to_string());
                }
            }
            if let Some(ref hdr) = detail.summary.hdr_badge {
                if !hdr.trim().is_empty() {
                    parts.push(hdr.trim().to_string());
                }
            }
            if let Some(ref codec) = detail.summary.video_codec {
                if !codec.trim().is_empty() {
                    parts.push(codec.trim().to_ascii_uppercase());
                }
            }
            if !container.trim().is_empty() {
                parts.push(container.trim().to_ascii_uppercase());
            }
            if !parts.is_empty() {
                Some(parts.join(" · "))
            } else {
                Some(detail.summary.title.clone())
            }
        } else {
            rel_path
                .rsplit(['/', '\\'])
                .next()
                .filter(|s| !s.trim().is_empty())
                .map(str::to_string)
                .or_else(|| Some(detail.summary.title.clone()))
        };
        let estimated_source_bitrate = if file_size > 0 && detail.summary.duration_ms > 0 {
            Some(file_size.saturating_mul(8).saturating_mul(1000) / detail.summary.duration_ms)
        } else {
            None
        };

        let (uri, via_proxy, external_subtitles, eff_container, eff_size_bytes) = if is_media_server(
            source.config.kind,
        ) {
            let base_url =
                media_server::server_base_url_for_network(&source.config, self.is_network_away())?;
            let token = self
                .resolve_password(&source.config, None)
                .filter(|t| !t.trim().is_empty())
                .ok_or_else(|| {
                    FiraError::new(ErrorCode::Auth, "missing media server credential")
                })?;
            let insecure_tls = source.config.allow_insecure_tls();
            let mut subs = Vec::new();
            match source.config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    let direct_play = self
                        .library
                        .get_setting("playback.direct_play".to_string())
                        .await
                        .ok()
                        .flatten()
                        .map(|v| {
                            let t = v.trim();
                            !(t.eq_ignore_ascii_case("false") || t == "0")
                        })
                        .unwrap_or(true);
                    let max_bitrate_bps = self
                        .library
                        .get_setting("playback.max_bitrate_bps".to_string())
                        .await
                        .ok()
                        .flatten()
                        .and_then(|v| v.trim().parse::<u64>().ok())
                        .filter(|&b| b > 0);

                    let device_id = self.library.local_device_id().await.unwrap_or_default();
                    let (
                        url,
                        headers,
                        eff_container,
                        size_hint,
                        is_hls,
                        play_session_id,
                        media_source_id,
                        negotiated_bitrate_bps,
                    ) = if !direct_play || max_bitrate_bps.is_some() {
                        match media_server::jellyfin_negotiate_playback_stream_with_device_and_tls(
                            source.config.kind,
                            &base_url,
                            &token,
                            &device_id,
                            &rel_path,
                            max_bitrate_bps,
                            None,
                            direct_play,
                            insecure_tls,
                        )
                        .await
                        {
                            Ok(negotiated) => {
                                let is_hls = negotiated.mode
                                    == media_server::StreamDeliveryMode::HlsTranscode;
                                let c = if negotiated.container.trim().is_empty() {
                                    if is_hls {
                                        "m3u8".to_string()
                                    } else if container.trim().is_empty() {
                                        "mkv".to_string()
                                    } else {
                                        container.clone()
                                    }
                                } else {
                                    negotiated.container
                                };
                                let hint = if is_hls {
                                    None
                                } else {
                                    (file_size > 0).then_some(file_size)
                                };
                                (
                                    negotiated.url,
                                    negotiated.headers,
                                    c,
                                    hint,
                                    is_hls,
                                    negotiated.play_session_id,
                                    negotiated.media_source_id,
                                    negotiated.bitrate_bps,
                                )
                            }
                            Err(_) => {
                                let (u, h) = media_server::jellyfin_stream_source(
                                    source.config.kind,
                                    &base_url,
                                    &token,
                                    &rel_path,
                                )?;
                                let c = if container.trim().is_empty() {
                                    "mkv".to_string()
                                } else {
                                    container.clone()
                                };
                                (
                                    u,
                                    h,
                                    c,
                                    (file_size > 0).then_some(file_size),
                                    false,
                                    None,
                                    None,
                                    None,
                                )
                            }
                        }
                    } else {
                        let (u, h) = media_server::jellyfin_stream_source(
                            source.config.kind,
                            &base_url,
                            &token,
                            &rel_path,
                        )?;
                        let c = if container.trim().is_empty() {
                            "mkv".to_string()
                        } else {
                            container.clone()
                        };
                        (
                            u,
                            h,
                            c,
                            (file_size > 0).then_some(file_size),
                            false,
                            None,
                            None,
                            None,
                        )
                    };
                    let stream_url = if is_hls {
                        self.proxy
                            .register_upstream_hls_with_tls(url, headers, insecure_tls)
                            .await?
                    } else {
                        self.proxy
                            .register_upstream_video_with_tls(
                                url,
                                headers,
                                size_hint,
                                Some(format!("video.{eff_container}")),
                                insecure_tls,
                            )
                            .await?
                    };
                    let source_bitrate_bps = if !is_hls {
                        negotiated_bitrate_bps.or(estimated_source_bitrate)
                    } else {
                        estimated_source_bitrate
                    };
                    self.record_playback_stream(
                        PlaybackStreamInfo {
                            uri: stream_url.clone(),
                            transcodable: true,
                            delivery_mode: if is_hls {
                                "hls_transcode".to_string()
                            } else {
                                "direct_play".to_string()
                            },
                            source_kind: source.config.kind.as_str().to_string(),
                            container: eff_container.clone(),
                            version_label: version_label.clone(),
                            source_bitrate_bps,
                            requested_bitrate_bps: max_bitrate_bps,
                            actual_bitrate_bps: negotiated_bitrate_bps.or(source_bitrate_bps),
                            requested_max_height: None,
                            play_session_id: play_session_id.clone(),
                            media_source_id: media_source_id.clone(),
                        },
                        Some(TranscodeOrigin {
                            source_id,
                            remote_id: rel_path.clone(),
                            file_size,
                            original_container: container.clone(),
                            version_label: version_label.clone(),
                            source_bitrate_bps,
                        }),
                    );
                    if is_hls || play_session_id.is_some() {
                        let kind = source.config.kind;
                        let bg_base = base_url.clone();
                        let bg_token = token.clone();
                        let bg_dev = device_id.clone();
                        let bg_remote = rel_path.clone();
                        let bg_msid = media_source_id.clone();
                        let bg_psid = play_session_id.clone();
                        let bg_pos = compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        );
                        tokio::spawn(async move {
                            let _ = media_server::jellyfin_report_playing_start_with_tls(
                                kind,
                                &bg_base,
                                &bg_token,
                                &bg_dev,
                                &bg_remote,
                                bg_msid.as_deref(),
                                bg_psid.as_deref(),
                                bg_pos,
                                is_hls,
                                insecure_tls,
                            )
                            .await;
                        });
                    }
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref delivery) = s.external_path {
                            if let Ok((surl, sh)) = media_server::jellyfin_subtitle_source(
                                source.config.kind,
                                &base_url,
                                &token,
                                delivery,
                            ) {
                                if let Ok(sub_url) = self
                                    .proxy
                                    .register_upstream_subtitle_with_tls(
                                        surl,
                                        sh,
                                        Some(format!("subtitle.{}", s.codec)),
                                        insecure_tls,
                                    )
                                    .await
                                {
                                    subs.push(ExternalSubtitleTarget {
                                        title: s.title.clone().unwrap_or_else(|| delivery.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                    (
                        stream_url,
                        true,
                        subs,
                        eff_container,
                        if is_hls { 0 } else { file_size },
                    )
                }
                SourceKind::Plex => {
                    let (url, headers, plex_container, size) =
                        media_server::plex_stream_source_with_tls(
                            &base_url,
                            &token,
                            &rel_path,
                            insecure_tls,
                        )
                        .await?;
                    let size_hint = if size > 0 {
                        Some(size)
                    } else {
                        (file_size > 0).then_some(file_size)
                    };
                    let eff_container = if plex_container.trim().is_empty() {
                        container.as_str()
                    } else {
                        plex_container.as_str()
                    };
                    let eff_container = if eff_container.trim().is_empty() {
                        "mkv"
                    } else {
                        eff_container
                    };
                    let stream_url = self
                        .proxy
                        .register_upstream_video_with_tls(
                            url,
                            headers,
                            size_hint,
                            Some(format!("video.{eff_container}")),
                            insecure_tls,
                        )
                        .await?;
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref stream_key) = s.external_path {
                            if let Ok((surl, sh)) =
                                media_server::plex_subtitle_source(&base_url, &token, stream_key)
                            {
                                if let Ok(sub_url) = self
                                    .proxy
                                    .register_upstream_subtitle_with_tls(
                                        surl,
                                        sh,
                                        Some(format!("subtitle.{}", s.codec)),
                                        insecure_tls,
                                    )
                                    .await
                                {
                                    subs.push(ExternalSubtitleTarget {
                                        title: s
                                            .title
                                            .clone()
                                            .unwrap_or_else(|| stream_key.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                    let eff_size = size_hint.unwrap_or(file_size);
                    self.record_playback_stream(
                        PlaybackStreamInfo {
                            uri: stream_url.clone(),
                            transcodable: false,
                            delivery_mode: "direct_play".to_string(),
                            source_kind: "plex".to_string(),
                            container: eff_container.to_string(),
                            version_label: version_label.clone(),
                            source_bitrate_bps: estimated_source_bitrate,
                            requested_bitrate_bps: None,
                            actual_bitrate_bps: estimated_source_bitrate,
                            requested_max_height: None,
                            play_session_id: None,
                            media_source_id: None,
                        },
                        None,
                    );
                    (stream_url, true, subs, eff_container.to_string(), eff_size)
                }
                _ => return Err(FiraError::unsupported("unsupported media server kind")),
            }
        } else if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = join_local_path(base, &rel_path);
            let mut subs = Vec::new();
            let mut seen = std::collections::HashSet::new();
            for s in streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                    subs.push(ExternalSubtitleTarget {
                        title: s.title.clone().unwrap_or_else(|| sp.clone()),
                        language: s.language.clone(),
                        format: s.codec.clone(),
                        uri: join_local_path(base, sp),
                    });
                }
            }
            let live_subs = self
                .discover_live_sidecar_subtitles(&source.config, None, &rel_path, &seen)
                .await;
            subs.extend(live_subs);
            let (local_uri, local_via_proxy) = if is_strm_path(&rel_path) {
                if let Ok(raw) = std::fs::read_to_string(&full) {
                    if let Some(target_url) = parse_strm_target(&raw) {
                        if target_url.starts_with("http://") || target_url.starts_with("https://") {
                            let proxied = self
                                .proxy
                                .register_upstream_video(
                                    target_url,
                                    Vec::new(),
                                    None,
                                    Some(strm_proxy_filename(&rel_path)),
                                )
                                .await?;
                            (proxied, true)
                        } else {
                            (target_url, false)
                        }
                    } else {
                        (full, false)
                    }
                } else {
                    (full, false)
                }
            } else {
                (full, false)
            };
            self.record_playback_stream(
                PlaybackStreamInfo {
                    uri: local_uri.clone(),
                    transcodable: false,
                    delivery_mode: if local_via_proxy {
                        "proxy_stream".to_string()
                    } else {
                        "local_file".to_string()
                    },
                    source_kind: "local".to_string(),
                    container: container.clone(),
                    version_label: version_label.clone(),
                    source_bitrate_bps: estimated_source_bitrate,
                    requested_bitrate_bps: None,
                    actual_bitrate_bps: estimated_source_bitrate,
                    requested_max_height: None,
                    play_session_id: None,
                    media_source_id: None,
                },
                None,
            );
            (
                local_uri,
                local_via_proxy,
                subs,
                container.clone(),
                file_size,
            )
        } else {
            let vfs = self.vfs_for_source(&source.config)?;
            let vpath = VfsPath::parse(&rel_path)
                .ok_or_else(|| FiraError::invalid("invalid media relative path"))?;
            let stream_url = if is_strm_path(&rel_path) {
                let bytes = vfs.read_range(&vpath, 0..4096).await?;
                let text = String::from_utf8_lossy(&bytes);
                if let Some(target_url) = parse_strm_target(&text) {
                    if target_url.starts_with("http://") || target_url.starts_with("https://") {
                        self.proxy
                            .register_upstream_video(
                                target_url,
                                Vec::new(),
                                None,
                                Some(strm_proxy_filename(&rel_path)),
                            )
                            .await?
                    } else {
                        target_url
                    }
                } else {
                    self.proxy
                        .register_video(vfs.clone(), vpath, Some(file_size))
                        .await?
                }
            } else {
                self.proxy
                    .register_video(vfs.clone(), vpath, Some(file_size))
                    .await?
            };
            let mut subs = Vec::new();
            let mut seen = std::collections::HashSet::new();
            for s in streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                    if let Some(sub_vpath) = VfsPath::parse(sp) {
                        if let Ok(sub_url) =
                            self.proxy.register_subtitle(vfs.clone(), sub_vpath).await
                        {
                            subs.push(ExternalSubtitleTarget {
                                title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                language: s.language.clone(),
                                format: s.codec.clone(),
                                uri: sub_url,
                            });
                        }
                    }
                }
            }
            let live_subs = self
                .discover_live_sidecar_subtitles(&source.config, Some(vfs), &rel_path, &seen)
                .await;
            subs.extend(live_subs);
            self.record_playback_stream(
                PlaybackStreamInfo {
                    uri: stream_url.clone(),
                    transcodable: false,
                    delivery_mode: "proxy_stream".to_string(),
                    source_kind: source.config.kind.as_str().to_string(),
                    container: container.clone(),
                    version_label: version_label.clone(),
                    source_bitrate_bps: estimated_source_bitrate,
                    requested_bitrate_bps: None,
                    actual_bitrate_bps: estimated_source_bitrate,
                    requested_max_height: None,
                    play_session_id: None,
                    media_source_id: None,
                },
                None,
            );
            (stream_url, true, subs, container.clone(), file_size)
        };

        let subtitle = match (detail.summary.season_no, detail.summary.episode_no) {
            (Some(s), Some(e)) => Some(format!("S{s:02}E{e:02}")),
            _ => detail.summary.year.map(|y| y.to_string()),
        };

        // 播放文件系统视频时若尚无片头/片尾跳过区间，后台按 Range 探测容器内封章节并懒写入 `intro_segment`（绝不阻塞起播）。
        if source.config.kind.is_filesystem() {
            self.spawn_lazy_chapter_intro_detection(detail.summary.id);
        }

        Ok(PlaybackTarget {
            item_id: detail.summary.id,
            item_uid: detail.summary.uid.0,
            title: detail.summary.title,
            subtitle,
            uri,
            via_proxy,
            container: eff_container,
            size_bytes: eff_size_bytes,
            resume_position_ms: compute_resume_position_ms(
                detail.summary.position_ms,
                detail.summary.is_watched,
                false,
            ),
            duration_ms: detail.summary.duration_ms,
            dolby_vision_profile: dv_profile,
            dolby_vision_compat_id: dv_compat_id,
            external_subtitles,
        })
    }

    /// 保存本地观影进度（自动路由至当前激活家庭档案；仅主档案写入 `watch_progress` 并回写媒体服务器）。
    ///
    /// 防护：当播放器在首帧前关闭或出错上报 `position_ms == 0 && !is_watched` 时，
    /// 若本机已有断点或已看状态，则既不抹除本机进度也不向远端服务器回写 0。
    pub async fn save_watch_progress(&self, progress: WatchProgress) -> Result<()> {
        self.save_watch_progress_for_profile(None, progress).await
    }

    /// 按显式捕获或当前激活的家庭档案保存观影进度：
    /// - 家庭成员档案仅写入 `profile_watch_progress`（与默认主档案 `watch_progress` 完全隔离）；
    /// - 默认 `"owner"` 主档案写入 `watch_progress` 并使用与本地 SQLite 完全一致的 `is_watched` 结果回写 Jellyfin/Emby/Plex。
    pub async fn save_watch_progress_for_profile(
        &self,
        profile_id: Option<i64>,
        progress: WatchProgress,
    ) -> Result<()> {
        let profile = match profile_id {
            Some(id) => self.library.get_profile(id).await?,
            None => self.get_active_profile().await?,
        };
        let uid = progress.item_uid.clone();
        let pos_ms = progress.position_ms;
        let dur_ms = progress.duration_ms;
        let computed_watched = compute_is_watched(progress.is_watched, pos_ms, dur_ms);

        if profile.uid != DEFAULT_OWNER_PROFILE_UID {
            self.library
                .save_profile_progress(
                    profile.id,
                    SaveProfileProgressInput {
                        media_uid: uid,
                        position_ms: pos_ms,
                        duration_ms: dur_ms,
                        is_watched: Some(computed_watched),
                        last_played_at: (progress.last_played_at > 0)
                            .then_some(progress.last_played_at),
                    },
                )
                .await?;
            if computed_watched {
                self.maybe_auto_clean_watched_downloads().await;
            }
            return Ok(());
        }

        let skip_remote_zero_wipe = if pos_ms == 0 && !computed_watched {
            self.library
                .watch_progress(uid.clone())
                .await
                .ok()
                .flatten()
                .is_some_and(|existing| existing.position_ms > 0 || existing.is_watched)
        } else {
            false
        };

        self.library.save_watch_progress(progress).await?;
        let _ = self
            .library
            .delete_profile_progress_row(profile.id, uid.clone())
            .await;

        let is_watched = self
            .library
            .watch_progress(uid.clone())
            .await
            .ok()
            .flatten()
            .map(|saved| saved.is_watched)
            .unwrap_or(computed_watched);

        if is_watched {
            self.maybe_auto_clean_watched_downloads().await;
        }

        if skip_remote_zero_wipe {
            return Ok(());
        }

        if let Ok(Some((source_id, remote_item_id))) =
            self.library.find_media_file_link_by_uid(uid).await
        {
            if let Ok(source) = self.library.get_source(source_id).await {
                let insecure_tls = source.config.allow_insecure_tls();
                if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                    if let (Ok(base_url), Some(token)) = (
                        media_server::server_base_url_for_network(
                            &source.config,
                            self.is_network_away(),
                        ),
                        self.resolve_password(&source.config, None)
                            .filter(|t| !t.trim().is_empty()),
                    ) {
                        let kind = source.config.kind;
                        tokio::spawn(async move {
                            if let Err(err) = media_server::jellyfin_report_progress_with_tls(
                                kind,
                                &base_url,
                                &token,
                                &remote_item_id,
                                pos_ms,
                                is_watched,
                                insecure_tls,
                            )
                            .await
                            {
                                tracing::debug!(
                                    target: "fira_core::media_server",
                                    error = %err,
                                    "jellyfin progress write-back skipped"
                                );
                            }
                        });
                    }
                } else if source.config.kind == SourceKind::Plex {
                    if let (Ok(base_url), Some(token)) = (
                        media_server::server_base_url_for_network(
                            &source.config,
                            self.is_network_away(),
                        ),
                        self.resolve_password(&source.config, None)
                            .filter(|t| !t.trim().is_empty()),
                    ) {
                        tokio::spawn(async move {
                            if let Err(err) = media_server::plex_report_progress_with_tls(
                                &base_url,
                                &token,
                                &remote_item_id,
                                pos_ms,
                                dur_ms,
                                is_watched,
                                insecure_tls,
                            )
                            .await
                            {
                                tracing::debug!(
                                    target: "fira_core::media_server",
                                    error = %err,
                                    "plex progress write-back skipped"
                                );
                            }
                        });
                    }
                }
            }
        }
        Ok(())
    }

    /// 轻量级实时同目录外挂字幕发现（Local `read_dir` / 远端 VFS 短超时 `list_dir`），
    /// 自动匹配 `<video_stem>.*.{srt,ass,ssa,vtt,sup,sub}` 与 BDMV/VIDEO_TS 光盘根目录字幕，
    /// 与 `media_stream` 已有记录去重，并将远端侧车即时注册到 `LoopbackStreamProxy`。
    pub(crate) async fn discover_live_sidecar_subtitles(
        &self,
        source_config: &SourceConfig,
        remote_vfs: Option<Arc<dyn Vfs>>,
        video_rel_path: &str,
        existing_external_paths: &std::collections::HashSet<String>,
    ) -> Vec<ExternalSubtitleTarget> {
        const LIVE_SUB_TIMEOUT: Duration = Duration::from_secs(3);
        const PLAYABLE_SUB_EXTS: &[&str] = &["srt", "ass", "ssa", "vtt", "sup", "sub"];

        let normalized = video_rel_path.trim().replace('\\', "/");
        let Some(safe_vpath) = VfsPath::parse(&normalized).filter(|p| !p.is_root()) else {
            return Vec::new();
        };
        let parts: Vec<&str> = safe_vpath
            .as_str()
            .split('/')
            .filter(|s| !s.is_empty())
            .collect();
        if parts.is_empty() {
            return Vec::new();
        }

        let disc_idx = parts
            .iter()
            .position(|p| p.eq_ignore_ascii_case("BDMV") || p.eq_ignore_ascii_case("VIDEO_TS"));
        let is_disc = disc_idx.is_some();

        let (search_dir_rel, match_stem) = if let Some(idx) = disc_idx {
            let disc_root = &parts[..idx];
            let dir_rel = disc_root.join("/");
            let stem = disc_root.last().copied().unwrap_or("disc").to_string();
            (dir_rel, stem)
        } else {
            let file_name = *parts.last().unwrap_or(&"");
            let dir_rel = parts[..parts.len() - 1].join("/");
            let stem = file_name
                .rsplit_once('.')
                .map(|(s, _)| s)
                .unwrap_or(file_name)
                .to_string();
            (dir_rel, stem)
        };
        let matches_video_sub = |sub_name: &str, sibling_stems: &[String]| -> Option<String> {
            if sub_name.starts_with('.') {
                return None;
            }
            let lower = sub_name.to_ascii_lowercase();
            let (_, ext) = lower.rsplit_once('.')?;
            if !PLAYABLE_SUB_EXTS.contains(&ext) {
                return None;
            }
            if is_disc {
                return Some(ext.to_string());
            }
            if fira_scanner::sidecar_subtitle_matches_video(
                sub_name,
                &match_stem,
                sibling_stems.iter().map(String::as_str),
            ) {
                return Some(ext.to_string());
            }
            None
        };

        let mut seen: std::collections::HashSet<String> = existing_external_paths
            .iter()
            .map(|p| {
                p.trim_start_matches('/')
                    .replace('\\', "/")
                    .to_ascii_lowercase()
            })
            .collect();
        let mut discovered: Vec<(String, String, String)> = Vec::new();

        if source_config.kind == SourceKind::Local {
            let Some(base) = source_config.addresses.first().cloned() else {
                return Vec::new();
            };
            let dir_fs = if search_dir_rel.is_empty() {
                PathBuf::from(&base)
            } else {
                PathBuf::from(join_local_path(&base, &search_dir_rel))
            };
            let match_stem_for_scan = match_stem.clone();
            let scan_res = tokio::task::spawn_blocking(move || {
                let mut sub_dirs: Vec<(String, PathBuf)> = Vec::new();
                let mut root_files: Vec<String> = Vec::new();
                let mut sibling_video_stems: Vec<String> = Vec::new();
                let mut discovered: Vec<(String, String, String)> = Vec::new();
                let check_sub = |sub_name: &str, sibling_stems: &[String]| -> Option<String> {
                    if sub_name.starts_with('.') {
                        return None;
                    }
                    let lower = sub_name.to_ascii_lowercase();
                    let (_, ext) = lower.rsplit_once('.')?;
                    if !PLAYABLE_SUB_EXTS.contains(&ext) {
                        return None;
                    }
                    if is_disc {
                        return Some(ext.to_string());
                    }
                    if fira_scanner::sidecar_subtitle_matches_video(
                        sub_name,
                        &match_stem_for_scan,
                        sibling_stems.iter().map(String::as_str),
                    ) {
                        return Some(ext.to_string());
                    }
                    None
                };

                // 单次遍历主目录，先采集兄弟视频主干以支持同目录相似片名消歧，同时记录 `subs`/`subtitles` 子目录。
                if let Ok(rd) = std::fs::read_dir(&dir_fs) {
                    for entry in rd.flatten() {
                        let Ok(ft) = entry.file_type() else {
                            continue;
                        };
                        let Some(name) = entry.file_name().to_str().map(str::to_string) else {
                            continue;
                        };
                        if ft.is_dir() {
                            let dl = name.to_ascii_lowercase();
                            if dl == "subs" || dl == "subtitles" {
                                let sub_rel = if search_dir_rel.is_empty() {
                                    name
                                } else {
                                    format!("{search_dir_rel}/{name}")
                                };
                                sub_dirs.push((sub_rel, entry.path()));
                            }
                        } else if ft.is_file() {
                            if !is_disc && fira_scanner::is_video_file(&name) {
                                let stem = name.rsplit_once('.').map(|(s, _)| s).unwrap_or(&name);
                                sibling_video_stems.push(stem.to_string());
                            }
                            root_files.push(name);
                        }
                    }
                }
                for name in root_files {
                    if let Some(ext) = check_sub(&name, &sibling_video_stems) {
                        let rel = if search_dir_rel.is_empty() {
                            name.clone()
                        } else {
                            format!("{search_dir_rel}/{name}")
                        };
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, name, ext));
                        }
                    }
                }
                for (rel_prefix, fs_dir) in sub_dirs {
                    let Ok(rd) = std::fs::read_dir(&fs_dir) else {
                        continue;
                    };
                    for entry in rd.flatten() {
                        if !entry.file_type().is_ok_and(|ft| ft.is_file()) {
                            continue;
                        }
                        let Some(fname) = entry.file_name().to_str().map(str::to_string) else {
                            continue;
                        };
                        let Some(ext) = check_sub(&fname, &sibling_video_stems) else {
                            continue;
                        };
                        let rel = if rel_prefix.is_empty() {
                            fname.clone()
                        } else {
                            format!("{rel_prefix}/{fname}")
                        };
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, fname, ext));
                        }
                    }
                }
                discovered.sort_by(|a, b| a.0.cmp(&b.0));
                discovered
            })
            .await
            .unwrap_or_default();

            return scan_res
                .into_iter()
                .map(|(rel, fname, ext)| ExternalSubtitleTarget {
                    title: fname.clone(),
                    language: fira_scanner::detect_subtitle_language(&fname, &match_stem),
                    format: ext,
                    uri: join_local_path(&base, &rel),
                })
                .collect();
        }

        let Some(vfs) = remote_vfs else {
            return Vec::new();
        };
        let search_vpath = if search_dir_rel.is_empty() {
            VfsPath::root()
        } else {
            match VfsPath::parse(&search_dir_rel) {
                Some(p) => p,
                None => return Vec::new(),
            }
        };
        let entries =
            match tokio::time::timeout(LIVE_SUB_TIMEOUT, vfs.list_dir(&search_vpath)).await {
                Ok(Ok(e)) => e,
                _ => return Vec::new(),
            };

        let mut sub_dirs = Vec::new();
        let mut root_files: Vec<(String, String)> = Vec::new();
        let mut sibling_video_stems: Vec<String> = Vec::new();
        for entry in entries {
            let Some(fname) = entry.path.file_name().map(str::to_string) else {
                continue;
            };
            match entry.meta.kind {
                fira_vfs::EntryKind::Dir => {
                    let dl = fname.to_ascii_lowercase();
                    if dl == "subs" || dl == "subtitles" {
                        sub_dirs.push(entry.path);
                    }
                }
                fira_vfs::EntryKind::File => {
                    if !is_disc && fira_scanner::is_video_file(&fname) {
                        let stem = fname.rsplit_once('.').map(|(s, _)| s).unwrap_or(&fname);
                        sibling_video_stems.push(stem.to_string());
                    }
                    root_files.push((entry.path.as_str().to_string(), fname));
                }
                fira_vfs::EntryKind::Other => {}
            }
        }
        for (rel, fname) in root_files {
            if let Some(ext) = matches_video_sub(&fname, &sibling_video_stems) {
                let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                if seen.insert(norm_key) {
                    discovered.push((rel, fname, ext));
                }
            }
        }
        for sd in sub_dirs {
            if let Ok(Ok(sub_entries)) =
                tokio::time::timeout(LIVE_SUB_TIMEOUT, vfs.list_dir(&sd)).await
            {
                for entry in sub_entries {
                    if entry.meta.kind != fira_vfs::EntryKind::File {
                        continue;
                    }
                    let Some(fname) = entry.path.file_name().map(str::to_string) else {
                        continue;
                    };
                    if let Some(ext) = matches_video_sub(&fname, &sibling_video_stems) {
                        let rel = entry.path.as_str().to_string();
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, fname, ext));
                        }
                    }
                }
            }
        }

        discovered.sort_by(|a, b| a.0.cmp(&b.0));
        let mut out = Vec::with_capacity(discovered.len());
        for (rel, fname, ext) in discovered {
            if let Some(sub_vpath) = VfsPath::parse(&rel) {
                if let Ok(sub_url) = self.proxy.register_subtitle(vfs.clone(), sub_vpath).await {
                    out.push(ExternalSubtitleTarget {
                        title: fname.clone(),
                        language: fira_scanner::detect_subtitle_language(&fname, &match_stem),
                        format: ext,
                        uri: sub_url,
                    });
                }
            }
        }
        out
    }

    async fn prepare_sidecar_artwork(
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

    pub(crate) fn resolve_password(
        &self,
        config: &SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Option<String> {
        if let Some(pwd) = ephemeral_password.filter(|p| !p.is_empty()) {
            return Some(pwd);
        }
        match (&config.credential_ref, &self.credentials) {
            (Some(cref), Some(store)) if !cref.trim().is_empty() => store.get(cref),
            _ => None,
        }
    }

    pub(crate) fn vfs_for_source(&self, config: &SourceConfig) -> Result<Arc<dyn Vfs>> {
        if let Some(id) = config.id {
            if let Ok(cache) = self.vfs_cache.read() {
                if let Some(existing) = cache.get(&id) {
                    return Ok(existing.clone());
                }
            }
        }
        let password = self.resolve_password(config, None);
        let mut effective = config.clone();
        effective.addresses =
            order_addresses_for_network(&config.addresses, self.is_network_away());
        let vfs = fira_vfs::open(&effective, password)?;
        if let Some(id) = config.id {
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.insert(id, vfs.clone());
            }
        }
        Ok(vfs)
    }
}

fn validate_source_addresses(config: &SourceConfig) -> Result<()> {
    if config.addresses.is_empty() || config.addresses.iter().all(|a| a.trim().is_empty()) {
        return Err(FiraError::invalid("source must have at least one address"));
    }
    Ok(())
}

fn is_media_server(kind: SourceKind) -> bool {
    matches!(
        kind,
        SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex
    )
}

fn is_strm_path(path: &str) -> bool {
    path.trim().to_ascii_lowercase().ends_with(".strm")
}

/// 从 `.strm` 快捷方式文件文本中提取首个有效的直链 URL 或目标路径。
pub(crate) fn parse_strm_target(content: &str) -> Option<String> {
    for raw_line in content.lines() {
        let line = raw_line.trim().trim_start_matches('\u{feff}');
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        return Some(line.to_string());
    }
    None
}

fn strm_proxy_filename(rel_path: &str) -> String {
    let base = rel_path.rsplit(['/', '\\']).next().unwrap_or("stream.mkv");
    let stem = base
        .strip_suffix(".strm")
        .or_else(|| base.strip_suffix(".STRM"))
        .unwrap_or(base);
    if stem.contains('.') {
        stem.to_string()
    } else {
        format!("{stem}.mkv")
    }
}

fn validate_source_config(config: &SourceConfig) -> Result<()> {
    validate_source_addresses(config)?;
    if let Some(raw_mode) = config
        .options
        .get(SCAN_MODE_OPTION_KEY)
        .map(String::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let Some(parsed) = SourceScanMode::parse(raw_mode) else {
            return Err(FiraError::invalid(format!(
                "unsupported scan_mode '{raw_mode}' (expected all|selected|on_demand|direct)"
            )));
        };
        if parsed.is_direct() && !is_media_server(config.kind) {
            return Err(FiraError::invalid(
                "direct scan_mode is only supported for jellyfin, emby, and plex sources",
            ));
        }
    }
    for addr in &config.addresses {
        if fira_vfs::address_has_secret(addr) {
            return Err(FiraError::invalid(
                "source address must not contain inline password or secret; store it via credential_ref",
            ));
        }
    }
    if is_media_server(config.kind) {
        media_server::server_base_url(config)?;
    } else if config.kind.is_filesystem() && config.kind != SourceKind::Local {
        // 尽早校验远程源地址格式（如 SMB 缺少共享名、WebDAV/OpenList 缺少 http(s)://），
        // 避免保存无效地址后在扫描阶段才报模糊错误。
        let _ = fira_vfs::open(config, None)?;
    }
    Ok(())
}

/// `scan_selected_paths_with_report` 的完整扫描返回结构（含跳过未变更路径与目录错误标志）。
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
async fn scan_selected_paths(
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

async fn cache_remote_sidecar(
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

#[cfg(test)]
use fira_library::pick_series_playback_episode;

pub(crate) fn join_local_path(base: &str, rel: &str) -> String {
    let mut path = PathBuf::from(base);
    for seg in rel
        .split(['/', '\\'])
        .filter(|s| !s.is_empty() && *s != "." && *s != "..")
    {
        path.push(seg);
    }
    path.to_string_lossy().to_string()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use fira_vfs::LocalVfs;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn local_browse_update_sidecar_and_direct_playback_work() {
        let base_tmp =
            std::env::temp_dir().join(format!("fira_core_nas_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base_tmp);
        let data_dir = base_tmp.join("data");
        let media_dir = base_tmp.join("media");
        let movie_dir = media_dir.join("Dune");
        std::fs::create_dir_all(&movie_dir).expect("mkdir movie");
        std::fs::create_dir_all(media_dir.join("@eaDir")).expect("mkdir sysdir");
        std::fs::write(movie_dir.join("Dune.2021.mkv"), b"fake-mkv-payload").expect("write mkv");
        std::fs::write(media_dir.join("Clip.mp4"), b"fake-mp4").expect("write mp4");
        // Write a tiny valid 1x1 PNG as sidecar poster
        let png_bytes: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];
        std::fs::write(movie_dir.join("poster.png"), png_bytes).expect("write poster");

        let core = FiraCore::open(&data_dir, None).await.expect("open core");
        let cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local Test".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };

        // 1. Test & browse unsaved source
        core.test_source(cfg.clone(), None)
            .await
            .expect("test_source");
        let pre_listing = core
            .browse_source(cfg.clone(), "", None)
            .await
            .expect("browse_source");
        assert_eq!(pre_listing.folders, vec!["Dune"]);
        assert_eq!(pre_listing.video_files, 1);
        assert_eq!(pre_listing.files[0].name, "Clip.mp4");

        // 2. Reject inline secrets in update_source
        let sid = core.add_source(cfg.clone()).await.expect("add_source");
        let bad_cfg = SourceConfig {
            id: Some(sid),
            kind: SourceKind::Smb,
            name: "Bad".into(),
            addresses: vec!["smb://user:secret@nas/movies".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        assert!(core.update_source(bad_cfg).await.is_err());

        // 3. Valid update_source
        let mut updated_cfg = cfg.clone();
        updated_cfg.id = Some(sid);
        updated_cfg.name = "Local Cinema".into();
        core.update_source(updated_cfg)
            .await
            .expect("update_source");

        // 4. Scan and verify local sidecar poster is resolved to absolute local path
        core.scan_source(sid, false).await.expect("scan_source");
        let items = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .expect("list_media");
        let dune = items
            .iter()
            .find(|m| m.title.contains("Dune"))
            .expect("Dune item");
        let expected_poster = movie_dir.join("poster.png").to_string_lossy().to_string();
        assert_eq!(dune.poster_path.as_deref(), Some(expected_poster.as_str()));

        // 5. Browse saved source sees imported file and imported folder
        let saved_listing = core
            .browse_saved_source(sid, "")
            .await
            .expect("browse_saved_source");
        assert_eq!(saved_listing.imported_folders, vec!["Dune"]);
        assert!(saved_listing.files[0].imported);

        // 6. Direct remote file playback
        let target = core
            .resolve_remote_file_playback(sid, "Dune/Dune.2021.mkv")
            .await
            .expect("resolve_remote_file_playback");
        assert_eq!(target.item_id, MediaItemId(0));
        assert_eq!(
            target.item_uid,
            format!("remote:{}:Dune/Dune.2021.mkv", sid.0)
        );
        assert!(!target.via_proxy);
        assert_eq!(target.container, "mkv");
        assert_eq!(target.size_bytes, 16);

        // 7. Remote sidecar caching helper converts VFS PNG into local JPEG cache
        let vfs = LocalVfs::new(&media_dir).expect("local vfs");
        let cache = ArtworkCache::new(data_dir.join("artwork")).expect("artwork cache");
        let cached = cache_remote_sidecar(
            &vfs,
            &cache,
            ArtworkKind::Poster,
            &VfsPath::parse("Dune/poster.png").expect("path"),
        )
        .await
        .expect("cached jpeg path");
        assert!(cached.ends_with(".jpg"));
        assert!(Path::new(&cached).is_file());

        let _ = std::fs::remove_dir_all(&base_tmp);
    }

    #[tokio::test]
    async fn openlist_source_end_to_end_test_browse_and_playback_via_keychain() {
        use axum::http::{header, HeaderMap, StatusCode};
        use axum::routing::{get, post};
        use axum::{Json, Router};
        use std::sync::Mutex;

        struct MemCredStore(Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCredStore {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                if let Ok(mut map) = self.0.lock() {
                    map.insert(key.to_string(), secret.to_string());
                }
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                if let Ok(mut map) = self.0.lock() {
                    map.remove(key);
                }
                Ok(())
            }
        }

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let raw_cdn_url = format!("http://{addr}/cdn/movie.mkv");

        let app = Router::new()
            .route(
                "/api/auth/login",
                post(|Json(body): Json<serde_json::Value>| async move {
                    if body.get("username").and_then(|v| v.as_str()) == Some("alice")
                        && body.get("password").and_then(|v| v.as_str()) == Some("topsecret")
                    {
                        Json(serde_json::json!({
                            "code": 200,
                            "message": "success",
                            "data": { "token": "jwt-openlist-token" }
                        }))
                    } else {
                        Json(serde_json::json!({
                            "code": 401,
                            "message": "invalid credentials",
                            "data": null
                        }))
                    }
                }),
            )
            .route(
                "/api/fs/list",
                post(|headers: HeaderMap, Json(body): Json<serde_json::Value>| async move {
                    if headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok())
                        != Some("jwt-openlist-token")
                    {
                        return Json(serde_json::json!({ "code": 401, "message": "unauth", "data": null }));
                    }
                    let path = body.get("path").and_then(|v| v.as_str()).unwrap_or("/");
                    if path == "/Movies" {
                        Json(serde_json::json!({
                            "code": 200,
                            "message": "success",
                            "data": {
                                "content": [{
                                    "name": "Inception.2010.mkv",
                                    "size": 16,
                                    "is_dir": false,
                                    "modified": "2026-01-01T00:00:00Z"
                                }],
                                "total": 1
                            }
                        }))
                    } else {
                        Json(serde_json::json!({
                            "code": 200,
                            "message": "success",
                            "data": {
                                "content": [{
                                    "name": "Movies",
                                    "size": 0,
                                    "is_dir": true,
                                    "modified": "2026-01-01T00:00:00Z"
                                }],
                                "total": 1
                            }
                        }))
                    }
                }),
            )
            .route(
                "/api/fs/get",
                post({
                    let cdn = raw_cdn_url.clone();
                    move |headers: HeaderMap, Json(_body): Json<serde_json::Value>| {
                        let cdn = cdn.clone();
                        async move {
                            if headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok())
                                != Some("jwt-openlist-token")
                            {
                                return Json(serde_json::json!({ "code": 401, "message": "unauth", "data": null }));
                            }
                            Json(serde_json::json!({
                                "code": 200,
                                "message": "success",
                                "data": {
                                    "name": "Inception.2010.mkv",
                                    "size": 16,
                                    "is_dir": false,
                                    "modified": "2026-01-01T00:00:00Z",
                                    "raw_url": cdn
                                }
                            }))
                        }
                    }
                }),
            )
            .route(
                "/cdn/movie.mkv",
                get(|| async { (StatusCode::OK, b"OPENLIST-STREAM!".to_vec()) }),
            );

        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let base_tmp = std::env::temp_dir().join(format!(
            "fira_core_openlist_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base_tmp);
        let creds = Arc::new(MemCredStore(Mutex::new(HashMap::new())));
        creds.set("cred_ol_1", "topsecret").expect("set cred");

        let core = FiraCore::open(base_tmp.join("data"), Some(creds))
            .await
            .expect("open core");

        assert_eq!(SourceKind::parse("alist"), Some(SourceKind::OpenList));
        assert_eq!(SourceKind::parse("openlist"), Some(SourceKind::OpenList));

        let mut options = std::collections::BTreeMap::new();
        options.insert("username".to_string(), "alice".to_string());
        let cfg = SourceConfig {
            id: None,
            kind: SourceKind::OpenList,
            name: "Cloud OpenList".into(),
            addresses: vec![format!("http://{addr}")],
            root_path: "/Movies".into(),
            credential_ref: Some("cred_ol_1".into()),
            options,
            enabled: true,
            allow_insecure_tls: false,
        };

        // 1. test_source authenticates via keychain credentials and lists /Movies
        core.test_source(cfg.clone(), None)
            .await
            .expect("test_source openlist");

        // 2. add_source + browse_saved_source + resolve_remote_file_playback
        let sid = core.add_source(cfg).await.expect("add_source openlist");
        let listing = core
            .browse_saved_source(sid, "Movies")
            .await
            .expect("browse openlist");
        assert_eq!(listing.files.len(), 1);
        assert_eq!(listing.files[0].name, "Inception.2010.mkv");

        let target = core
            .resolve_remote_file_playback(sid, "Movies/Inception.2010.mkv")
            .await
            .expect("resolve openlist playback");
        assert!(target.via_proxy);
        assert!(target.uri.starts_with("http://127.0.0.1:"));
        assert!(!target.uri.contains("topsecret"));
        assert!(!target.uri.contains("jwt-openlist-token"));

        let body = reqwest::get(&target.uri)
            .await
            .expect("fetch proxied openlist")
            .bytes()
            .await
            .expect("bytes");
        assert_eq!(body.as_ref(), b"OPENLIST-STREAM!");

        server.abort();
        let _ = std::fs::remove_dir_all(&base_tmp);
    }

    #[tokio::test]
    async fn save_watch_progress_zero_position_never_wipes_resume_or_watched_state() {
        let base_tmp = std::env::temp_dir().join(format!(
            "fira_core_progress_guard_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base_tmp);
        let core = FiraCore::open(base_tmp.join("data"), None)
            .await
            .expect("open core");

        let uid = "tmdb:movie:27205".to_string();
        // 1. Save mid-playback resume position (25 min / 2 hr)
        core.save_watch_progress(WatchProgress {
            item_uid: uid.clone(),
            position_ms: 1_500_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 10_000,
            ..Default::default()
        })
        .await
        .expect("save resume");

        // Accidental close before first frame (position_ms == 0, is_watched == false) must NOT wipe 1_500_000
        core.save_watch_progress(WatchProgress {
            item_uid: uid.clone(),
            position_ms: 0,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 0,
            last_played_at: 20_000,
            ..Default::default()
        })
        .await
        .expect("zero close");

        let wp = core
            .library()
            .watch_progress(uid.clone())
            .await
            .expect("read")
            .expect("exists");
        assert_eq!(wp.position_ms, 1_500_000);
        assert!(!wp.is_watched);
        assert_eq!(wp.last_played_at, 10_000);

        // 2. Finish watching (>92% auto-marks watched), then accidental 0 close must NOT clear is_watched
        core.save_watch_progress(WatchProgress {
            item_uid: uid.clone(),
            position_ms: 7_000_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 30_000,
            ..Default::default()
        })
        .await
        .expect("save finished");

        core.save_watch_progress(WatchProgress {
            item_uid: uid.clone(),
            position_ms: 0,
            duration_ms: 0,
            is_watched: false,
            play_count: 0,
            last_played_at: 40_000,
            ..Default::default()
        })
        .await
        .expect("zero close after watched");

        let wp2 = core
            .library()
            .watch_progress(uid)
            .await
            .expect("read2")
            .expect("exists2");
        assert!(wp2.is_watched);
        assert_eq!(wp2.position_ms, 7_000_000);

        let _ = std::fs::remove_dir_all(&base_tmp);
    }

    #[tokio::test]
    async fn webdav_nas_end_to_end_handles_301_redirects_cjk_namespaces_readonly_and_playback() {
        use axum::body::Body;
        use axum::extract::Request;
        use axum::http::{header, StatusCode};
        use axum::response::{IntoResponse, Response};
        use axum::Router;
        use std::sync::Mutex;

        struct MemCredStore(Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCredStore {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                if let Ok(mut map) = self.0.lock() {
                    map.insert(key.to_string(), secret.to_string());
                }
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                if let Ok(mut map) = self.0.lock() {
                    map.remove(key);
                }
                Ok(())
            }
        }

        // base64("nasuser:naspass") == "bmFzdXNlcjpuYXNwYXNz"
        let expected_auth = "Basic bmFzdXNlcjpuYXNwYXNz".to_string();
        let movie_payload = b"WEBDAV-INCEPTION-MKV-BYTES".to_vec();
        let ep_payload = b"WEBDAV-FRIEREN-EP1-BYTES".to_vec();

        // 模拟真实群晖/Apache WebDAV 行为：
        // 1. 要求 Basic 认证（401 on bad creds）；
        // 2. 混合 D: / d: / 无前缀 XML 命名空间；
        // 3. 目录不带结尾 `/` 返回 301 到带 `/` 地址（验证 PROPFIND 跳转不被改写为 GET）；
        // 4. 含中文路径、大写 .MKV、Season 01 子目录与父目录 tvshow.nfo；
        // 5. 只读共享：MKCOL / PUT 返回 403 Forbidden，共享索引写入应优雅降级。
        let app = Router::new().fallback({
            let expected_auth = expected_auth.clone();
            let movie_payload = movie_payload.clone();
            let ep_payload = ep_payload.clone();
            move |req: Request| {
                let expected_auth = expected_auth.clone();
                let movie_payload = movie_payload.clone();
                let ep_payload = ep_payload.clone();
                async move {
                    let auth = req
                        .headers()
                        .get(header::AUTHORIZATION)
                        .and_then(|v| v.to_str().ok());
                    if auth != Some(expected_auth.as_str()) {
                        return (
                            StatusCode::UNAUTHORIZED,
                            [(header::WWW_AUTHENTICATE, "Basic realm=\"NAS\"")],
                            "Unauthorized",
                        )
                            .into_response();
                    }
                    let method = req.method().as_str().to_string();
                    let raw_path = req.uri().path().to_string();
                    let decoded = percent_encoding::percent_decode_str(&raw_path)
                        .decode_utf8_lossy()
                        .into_owned();

                    if method == "MKCOL" || method == "PUT" {
                        return (StatusCode::FORBIDDEN, "read-only share").into_response();
                    }

                    if method == "PROPFIND" {
                        // 模拟 Apache/Synology：对不带结尾 `/` 的目录返回 301 跳转
                        if matches!(
                            decoded.as_str(),
                            "/dav"
                                | "/dav/电影"
                                | "/dav/电影/盗梦空间 (2010)"
                                | "/dav/TV"
                                | "/dav/TV/Frieren"
                                | "/dav/TV/Frieren/Season 01"
                        ) {
                            return Response::builder()
                                .status(StatusCode::MOVED_PERMANENTLY)
                                .header(header::LOCATION, format!("{raw_path}/"))
                                .body(Body::empty())
                                .unwrap();
                        }

                        let xml: Option<&str> = match decoded.as_str() {
                            "/dav/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <d:response xmlns:d="DAV:">
    <d:href>/dav/TV/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <response>
    <href>/dav/@eaDir/</href>
    <propstat><prop><resourcetype><collection/></resourcetype></prop></propstat>
  </response>
</D:multistatus>"#,
                            ),
                            "/dav/电影/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                            ),
                            "/dav/电影/盗梦空间 (2010)/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/Inception.2010.1080p.MKV</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getcontentlength>26</D:getcontentlength></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/movie.nfo</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getcontentlength>82</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                            ),
                            "/dav/TV/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/TV/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/TV/Frieren/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                            ),
                            "/dav/TV/Frieren/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/TV/Frieren/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/TV/Frieren/tvshow.nfo</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>90</d:getcontentlength></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/TV/Frieren/Season%2001/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                            ),
                            "/dav/TV/Frieren/Season 01/" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/TV/Frieren/Season%2001/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/TV/Frieren/Season%2001/%5BSubsPlease%5D%20Sousou%20no%20Frieren%20-%2001%20(1080p).mkv</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>24</d:getcontentlength></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                            ),
                            "/dav/电影/盗梦空间 (2010)/Inception.2010.1080p.MKV" => Some(
                                r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/Inception.2010.1080p.MKV</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getcontentlength>26</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                            ),
                            _ => None,
                        };
                        return match xml {
                            Some(body) => Response::builder()
                                .status(StatusCode::MULTI_STATUS)
                                .header(header::CONTENT_TYPE, "application/xml; charset=utf-8")
                                .body(Body::from(body))
                                .unwrap(),
                            None => StatusCode::NOT_FOUND.into_response(),
                        };
                    }

                    if method == "GET" {
                        let bytes: Option<Vec<u8>> = match decoded.as_str() {
                            "/dav/电影/盗梦空间 (2010)/movie.nfo" => Some(
                                b"<movie><title>\xE7\x9B\x97\xE6\xA2\xA6\xE7\xA9\xBA\xE9\x97\xB4</title><year>2010</year><uniqueid type=\"tmdb\">27205</uniqueid></movie>".to_vec(),
                            ),
                            "/dav/TV/Frieren/tvshow.nfo" => Some(
                                b"<tvshow><title>\xE8\x91\xAC\xE9\x80\x81\xE7\x9A\x84\xE8\x8A\x99\xE8\x8E\x89\xE8\x8E\xB2</title><year>2023</year><uniqueid type=\"tmdb\">209867</uniqueid></tvshow>".to_vec(),
                            ),
                            "/dav/电影/盗梦空间 (2010)/Inception.2010.1080p.MKV" => {
                                Some(movie_payload.clone())
                            }
                            "/dav/TV/Frieren/Season 01/[SubsPlease] Sousou no Frieren - 01 (1080p).mkv" => {
                                Some(ep_payload.clone())
                            }
                            _ => None,
                        };
                        return match bytes {
                            Some(b) => (StatusCode::OK, b).into_response(),
                            None => StatusCode::NOT_FOUND.into_response(),
                        };
                    }

                    StatusCode::METHOD_NOT_ALLOWED.into_response()
                }
            }
        });

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let base_tmp = std::env::temp_dir().join(format!(
            "fira_core_webdav_e2e_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base_tmp);
        let creds = Arc::new(MemCredStore(Mutex::new(HashMap::new())));
        creds.set("src_webdav_1", "naspass").unwrap();
        creds.set("src_webdav_bad", "wrongpass").unwrap();

        let core = FiraCore::open(base_tmp.join("data"), Some(creds))
            .await
            .expect("open core");

        // 1. 错误密码扫描必须返回 Err 并写回 last_scan_error（绝不能静默返回 added=0）
        let mut bad_opts = BTreeMap::new();
        bad_opts.insert("username".to_string(), "nasuser".to_string());
        let bad_sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::WebDav,
                name: "Bad Creds NAS".into(),
                addresses: vec![format!("http://{addr}/dav")],
                root_path: String::new(),
                credential_ref: Some("src_webdav_bad".into()),
                options: bad_opts,
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add bad source");
        let scan_err = core
            .scan_source(bad_sid, false)
            .await
            .expect_err("bad creds scan must fail");
        assert_eq!(scan_err.code, ErrorCode::Auth);
        let bad_rec = core.library().get_source(bad_sid).await.unwrap();
        assert!(bad_rec.last_scan_error.is_some());

        // 2. 正确配置（完全模拟 Flutter network_source_dialog.dart 输出）
        let mut opts = BTreeMap::new();
        opts.insert("username".to_string(), "nasuser".to_string());
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::WebDav,
                name: "Synology WebDAV".into(),
                addresses: vec![format!("http://{addr}/dav")],
                root_path: String::new(),
                credential_ref: Some("src_webdav_1".into()),
                options: opts,
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add webdav source");

        let stats = core.scan_source(sid, false).await.expect("scan webdav");
        assert_eq!(stats.added, 2);

        // 3. list_media 必须立即可见电影（盗梦空间）与剧集（葬送的芙莉莲，继承父目录 tvshow.nfo）
        let items = core.library().list_media(None, 20, 0).await.unwrap();
        assert_eq!(items.len(), 2);
        let movie = items
            .iter()
            .find(|m| m.kind == MediaKind::Movie)
            .expect("movie present");
        assert_eq!(movie.title, "盗梦空间");
        assert_eq!(movie.year, Some(2010));

        let series = items
            .iter()
            .find(|m| m.kind == MediaKind::Series)
            .expect("series present");
        assert_eq!(series.title, "葬送的芙莉莲");
        assert_eq!(series.child_count, 1);

        let detail = core.library().get_media_detail(series.id).await.unwrap();
        assert_eq!(detail.episodes.len(), 1);
        assert_eq!(detail.episodes[0].season_no, Some(1));
        assert_eq!(detail.episodes[0].episode_no, Some(1));

        // 4. resolve_playback 经回环 Range 代理成功拉取字节且不泄露密码
        let target = core.resolve_playback(movie.id).await.expect("playback");
        assert!(target.via_proxy);
        assert!(target.uri.starts_with("http://127.0.0.1:"));
        assert!(!target.uri.contains("naspass"));
        let streamed = reqwest::get(&target.uri)
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(streamed.as_ref(), movie_payload.as_slice());

        // 5. SMB 缺少共享名应在 add_source 阶段即被拦截
        let missing_share = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Smb,
                name: "Missing Share".into(),
                addresses: vec!["smb://192.168.1.10".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await;
        assert!(missing_share.is_err());

        server.abort();
        let _ = std::fs::remove_dir_all(&base_tmp);
    }

    #[tokio::test]
    async fn per_source_scan_mode_persists_and_honors_all_selected_and_on_demand() {
        let base = std::env::temp_dir().join(format!(
            "fira_scan_mode_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let data_dir = base.join("data");
        let dir_all = base.join("src_all");
        let dir_selected = base.join("src_selected");
        let dir_on_demand = base.join("src_on_demand");
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&dir_all).unwrap();
        std::fs::create_dir_all(dir_selected.join("Picked")).unwrap();
        std::fs::create_dir_all(dir_selected.join("Ignored")).unwrap();
        std::fs::create_dir_all(&dir_on_demand).unwrap();

        std::fs::write(dir_all.join("AllMovie (2021).mkv"), b"dummy").unwrap();
        std::fs::write(
            dir_selected.join("Picked").join("PickedMovie (2022).mkv"),
            b"dummy",
        )
        .unwrap();
        std::fs::write(
            dir_selected.join("Ignored").join("IgnoredMovie (2023).mkv"),
            b"dummy",
        )
        .unwrap();
        std::fs::write(dir_on_demand.join("CloudMovie (2024).mkv"), b"dummy").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();

        // 1. 默认 scan_mode = all
        let sid_all = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "All Source".into(),
                addresses: vec![dir_all.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // 2. selected 模式仅扫描 Picked 子目录
        let mut sel_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Selected Source".into(),
            addresses: vec![dir_selected.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        sel_cfg.set_scan_mode(SourceScanMode::Selected);
        sel_cfg.set_selected_paths(vec!["Picked".into()]);
        let sid_selected = core.add_source(sel_cfg).await.unwrap();

        // 3. on_demand 模式
        let mut od_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "OnDemand Source".into(),
            addresses: vec![dir_on_demand.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        od_cfg.set_scan_mode(SourceScanMode::BrowseOnly);
        let sid_od = core.add_source(od_cfg).await.unwrap();

        // 验证非法 scan_mode 在 add_source 时被拒绝
        let mut bad_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Invalid Mode".into(),
            addresses: vec![dir_all.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        bad_cfg
            .options
            .insert(SCAN_MODE_OPTION_KEY.into(), "bogus_mode".into());
        assert!(core.add_source(bad_cfg).await.is_err());

        // 重新打开 Core 验证 SQLite source.scan_mode 持久化
        drop(core);
        let core = FiraCore::open(&data_dir, None).await.unwrap();
        assert_eq!(
            core.library()
                .get_source(sid_all)
                .await
                .unwrap()
                .config
                .scan_mode(),
            SourceScanMode::All
        );
        assert_eq!(
            core.library()
                .get_source(sid_selected)
                .await
                .unwrap()
                .config
                .scan_mode(),
            SourceScanMode::Selected
        );
        assert_eq!(
            core.library()
                .get_source(sid_od)
                .await
                .unwrap()
                .config
                .scan_mode(),
            SourceScanMode::BrowseOnly
        );

        // 全库自动扫描：扫描 all + selected（仅 Picked），跳过 on_demand
        let full = core.scan_all_sources(false).await.unwrap();
        assert_eq!(full.sources_scanned, 2);
        assert_eq!(full.sources_skipped_on_demand, 1);
        assert_eq!(full.added, 2);
        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let titles: Vec<&str> = items.iter().map(|i| i.title.as_str()).collect();
        assert!(titles.contains(&"AllMovie"));
        assert!(titles.contains(&"PickedMovie"));
        assert!(!titles.contains(&"IgnoredMovie"));
        assert!(!titles.contains(&"CloudMovie"));

        // on_demand 源无需扫库即可按需浏览
        let listing = core.browse_saved_source(sid_od, "").await.unwrap();
        assert_eq!(listing.files.len(), 1);
        assert_eq!(listing.files[0].name, "CloudMovie (2024).mkv");

        // 显式定向扫描 on_demand 源时可执行入库
        let targeted = core.scan_source(sid_od, false).await.unwrap();
        assert_eq!(targeted.added, 1);

        // set_source_scan_mode 动态切换持久化
        core.set_source_scan_mode(sid_od, SourceScanMode::All)
            .await
            .unwrap();
        assert_eq!(
            core.library()
                .get_source(sid_od)
                .await
                .unwrap()
                .config
                .scan_mode(),
            SourceScanMode::All
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn nas_series_coalesces_year_mismatch_prunes_deleted_and_guards_empty_unmounted_share() {
        let base = std::env::temp_dir().join(format!(
            "fira_core_nas_prune_coalesce_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let data_dir = base.join("data");
        let media_dir = base.join("nas");
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(media_dir.join("Show (2024)/Season 01")).unwrap();
        std::fs::create_dir_all(media_dir.join("Show/Season 02")).unwrap();

        // One episode under `Show (2024)/Season 01` (year=Some(2024)), another under `Show/Season 02` (year=None)
        std::fs::write(media_dir.join("Show (2024)/Season 01/EP01.mkv"), b"ep1").unwrap();
        std::fs::write(media_dir.join("Show/Season 02/EP01.mkv"), b"ep2").unwrap();
        // Two movies to test prune on delete + watch_progress preservation + empty-share guard
        std::fs::write(media_dir.join("KeepMovie (2020).mkv"), b"keep").unwrap();
        std::fs::write(media_dir.join("OldMovie (2021).mkv"), b"old").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "NAS".into(),
                addresses: vec![media_dir.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let s1 = core.scan_source(sid, false).await.unwrap();
        assert_eq!(s1.added, 4);
        assert_eq!(s1.removed, 0);

        // BUG-NAS-2: `Show (2024)` + `Show` must coalesce into ONE Series card with 2 episodes!
        let series_list = core
            .library()
            .list_media(Some(MediaKind::Series), 20, 0)
            .await
            .unwrap();
        assert_eq!(series_list.len(), 1);
        let detail = core
            .library()
            .get_media_detail(series_list[0].id)
            .await
            .unwrap();
        assert_eq!(detail.episodes.len(), 2);

        // Record watch progress on OldMovie before deleting it from disk
        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap();
        let old_movie = movies
            .iter()
            .find(|m| m.title == "OldMovie")
            .expect("OldMovie present");
        core.library()
            .save_watch_progress(fira_types::WatchProgress {
                item_uid: old_movie.uid.0.clone(),
                position_ms: 42_000,
                duration_ms: 120_000,
                is_watched: false,
                play_count: 1,
                last_played_at: fira_types::now_ms(),
                ..Default::default()
            })
            .await
            .unwrap();

        // BUG-NAS-3: Delete OldMovie on NAS -> clean full scan prunes it and reports removed=1
        std::fs::remove_file(media_dir.join("OldMovie (2021).mkv")).unwrap();
        let s2 = core.scan_source(sid, false).await.unwrap();
        assert_eq!(s2.removed, 1);
        let movies_after = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap();
        assert_eq!(movies_after.len(), 1);
        assert_eq!(movies_after[0].title, "KeepMovie");

        // Re-adding OldMovie later preserves its watch_progress!
        std::fs::write(media_dir.join("OldMovie (2021).mkv"), b"old-back").unwrap();
        let _ = core.scan_source(sid, false).await.unwrap();
        let restored = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap()
            .into_iter()
            .find(|m| m.title == "OldMovie")
            .expect("OldMovie restored");
        assert_eq!(restored.position_ms, 42_000);

        // BUG-NAS-3 Offline-NAS Safety Guard: simulating empty unmounted NAS directory (0 files)
        // MUST NOT wipe existing library items!
        std::fs::remove_dir_all(&media_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();
        let s3 = core.scan_source(sid, false).await.unwrap();
        assert_eq!(s3.removed, 0);
        let movies_guarded = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap();
        assert_eq!(movies_guarded.len(), 2);

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn scan_selected_paths_continues_past_single_failed_path() {
        struct PartialDeniedVfs {
            inner: fira_vfs::LocalVfs,
        }

        impl Vfs for PartialDeniedVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Local
            }
            fn capabilities(&self) -> fira_vfs::VfsCapabilities {
                self.inner.capabilities()
            }
            fn list_dir<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<
                    dyn std::future::Future<Output = Result<Vec<fira_vfs::DirEntry>>>
                        + Send
                        + 'async_trait,
                >,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move {
                    if path.as_str() == "Locked" {
                        return Err(FiraError::new(
                            ErrorCode::PermissionDenied,
                            "access denied to Locked",
                        ));
                    }
                    self.inner.list_dir(path).await
                })
            }
            fn stat<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<
                    dyn std::future::Future<Output = Result<fira_vfs::FileMeta>>
                        + Send
                        + 'async_trait,
                >,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move {
                    if path.as_str() == "Locked" {
                        return Err(FiraError::new(
                            ErrorCode::PermissionDenied,
                            "access denied to Locked",
                        ));
                    }
                    self.inner.stat(path).await
                })
            }
            fn read_range<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
                range: std::ops::Range<u64>,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<bytes::Bytes>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move { self.inner.read_range(path, range).await })
            }
            fn write_atomic<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
                data: bytes::Bytes,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move { self.inner.write_atomic(path, data).await })
            }
            fn create_dir_all<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move { self.inner.create_dir_all(path).await })
            }
        }

        let base = std::env::temp_dir().join(format!(
            "fira_core_selected_resilience_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(base.join("Locked")).unwrap();
        std::fs::create_dir_all(base.join("Good")).unwrap();
        std::fs::write(base.join("Good/Arrival (2016).mkv"), b"movie").unwrap();

        let vfs = PartialDeniedVfs {
            inner: fira_vfs::LocalVfs::new(&base).unwrap(),
        };
        let opts = ScanOptions {
            probe_headers: false,
            use_shared_index: false,
            ..Default::default()
        };

        // One path fails PermissionDenied, second succeeds -> must return Arrival instead of aborting.
        let found = scan_selected_paths(
            &vfs,
            &VfsPath::root(),
            &["Locked".into(), "Good".into()],
            &opts,
        )
        .await
        .unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].parsed.title, "Arrival");

        // All selected paths fail -> must bubble up error.
        let all_fail = scan_selected_paths(&vfs, &VfsPath::root(), &["Locked".into()], &opts).await;
        assert!(all_fail.is_err());

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn scan_source_ingests_batches_incrementally_before_scan_finished() {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_incremental_data_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = std::env::temp_dir().join(format!(
            "fira_core_incremental_media_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();

        // 30 movies across 30 folders -> must flush first batch immediately and then every 24 items
        for i in 1..=30u32 {
            let folder = media_dir.join(format!("Film {i:02} (2020)"));
            std::fs::create_dir_all(&folder).unwrap();
            std::fs::write(folder.join(format!("Film {i:02} (2020).mkv")), b"vid").unwrap();
        }

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let mut rx = core.subscribe();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Incremental NAS".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let stats = core.scan_source(sid, false).await.unwrap();
        assert_eq!(stats.added, 30);
        assert_eq!(stats.updated, 0);

        let mut catalog_changes_before_finish = 0usize;
        let mut saw_finished = false;
        while let Ok(ev) = rx.try_recv() {
            match ev {
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                } if !saw_finished => {
                    catalog_changes_before_finish += 1;
                }
                CoreEvent::ScanFinished {
                    source_id, added, ..
                } if source_id == sid => {
                    assert_eq!(added, 30);
                    saw_finished = true;
                }
                _ => {}
            }
        }
        assert!(saw_finished);
        assert!(
            catalog_changes_before_finish >= 2,
            "expected >=2 incremental LibraryChanged events before ScanFinished, got {catalog_changes_before_finish}"
        );

        let listed = core.library().list_media(None, 50, 0).await.unwrap();
        assert_eq!(listed.len(), 30);

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&media_dir);
    }

    #[tokio::test]
    async fn delete_source_end_to_end_cleans_library_caches_credentials_and_preserves_disk_files() {
        struct MemCreds(std::sync::Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCreds {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0
                    .lock()
                    .map_err(|_| FiraError::internal("poisoned"))?
                    .insert(key.to_string(), secret.to_string());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0
                    .lock()
                    .map_err(|_| FiraError::internal("poisoned"))?
                    .remove(key);
                Ok(())
            }
        }

        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_delete_src_data_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let dir_a = std::env::temp_dir().join(format!(
            "fira_core_delete_src_a_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let dir_b = std::env::temp_dir().join(format!(
            "fira_core_delete_src_b_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(dir_a.join("Severance")).unwrap();
        std::fs::create_dir_all(&dir_b).unwrap();

        let disk_movie_a = dir_a.join("Interstellar (2014).mkv");
        let disk_ep_a = dir_a.join("Severance").join("Severance.S01E01.mkv");
        let disk_movie_b = dir_b.join("Arrival (2016).mkv");
        std::fs::write(&disk_movie_a, b"fake-video-a").unwrap();
        std::fs::write(&disk_ep_a, b"fake-ep-a").unwrap();
        std::fs::write(&disk_movie_b, b"fake-video-b").unwrap();

        let creds = Arc::new(MemCreds(std::sync::Mutex::new(HashMap::new())));
        creds.set("cred_src_a", "secret_token").unwrap();

        let core = FiraCore::open(&data_dir, Some(creds.clone()))
            .await
            .unwrap();
        let src_a = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Source A".into(),
                addresses: vec![dir_a.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: Some("cred_src_a".into()),
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let src_b = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Source B".into(),
                addresses: vec![dir_b.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        core.scan_source(src_a, false).await.unwrap();
        core.scan_source(src_b, false).await.unwrap();

        assert_eq!(
            core.library().list_media(None, 20, 0).await.unwrap().len(),
            3
        );
        assert_eq!(
            core.library()
                .search_media("Interstellar", 10)
                .await
                .unwrap()
                .len(),
            1
        );
        assert_eq!(
            core.library()
                .search_media("Severance", 10)
                .await
                .unwrap()
                .len(),
            2 // series + episode
        );

        let mut rx = core.subscribe();
        // Register a simulated in-flight scan flag for src_a to prove delete_source signals cancellation
        let in_flight_flag = Arc::new(AtomicBool::new(false));
        core.active_scans
            .write()
            .unwrap()
            .insert(src_a, in_flight_flag.clone());

        core.delete_source(src_a).await.unwrap();

        // Active scan was signalled to cancel
        assert!(in_flight_flag.load(Ordering::Acquire));

        // Events emitted for both Sources and Catalog
        let mut saw_sources = false;
        let mut saw_catalog = false;
        while let Ok(ev) = rx.try_recv() {
            match ev {
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Sources,
                } => saw_sources = true,
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                } => saw_catalog = true,
                _ => {}
            }
        }
        assert!(saw_sources && saw_catalog);

        // Source A's videos are completely gone, Source B's Arrival remains
        let remaining = core.library().list_media(None, 20, 0).await.unwrap();
        assert_eq!(remaining.len(), 1);
        assert_eq!(remaining[0].title, "Arrival");
        assert!(core
            .library()
            .search_media("Interstellar", 10)
            .await
            .unwrap()
            .is_empty());
        assert!(core
            .library()
            .search_media("Severance", 10)
            .await
            .unwrap()
            .is_empty());
        assert_eq!(core.library().list_sources().await.unwrap().len(), 1);

        // Orphan credential was cleaned up
        assert!(creds.get("cred_src_a").is_none());

        // Original files on disk are NEVER deleted
        assert!(disk_movie_a.exists());
        assert!(disk_ep_a.exists());
        assert!(disk_movie_b.exists());

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);
    }

    #[tokio::test]
    async fn reset_all_data_wipes_sources_media_settings_fts_caches_and_allows_fresh_scan() {
        struct MemCreds(std::sync::Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCreds {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0
                    .lock()
                    .map_err(|_| FiraError::internal("poisoned"))?
                    .insert(key.to_string(), secret.to_string());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0
                    .lock()
                    .map_err(|_| FiraError::internal("poisoned"))?
                    .remove(key);
                Ok(())
            }
            fn clear_all(&self) -> Result<()> {
                self.0
                    .lock()
                    .map_err(|_| FiraError::internal("poisoned"))?
                    .clear();
                Ok(())
            }
        }

        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_reset_data_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = std::env::temp_dir().join(format!(
            "fira_core_reset_media_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();
        let video_file = media_dir.join("Blade.Runner.2049.2017.mkv");
        std::fs::write(&video_file, b"fake-video-content").unwrap();

        // Pre-create cache dirs to verify reset_all_data cleans disk caches
        let artwork_dir = data_dir.join("artwork");
        let subtitles_dir = data_dir.join("subtitles");
        let trickplay_dir = data_dir.join("trickplay");
        std::fs::create_dir_all(&artwork_dir).unwrap();
        std::fs::create_dir_all(&subtitles_dir).unwrap();
        std::fs::create_dir_all(&trickplay_dir).unwrap();
        std::fs::write(artwork_dir.join("poster.jpg"), b"img").unwrap();
        std::fs::write(subtitles_dir.join("sub.srt"), b"sub").unwrap();
        std::fs::write(trickplay_dir.join("preview.bif"), b"bif").unwrap();

        let creds = Arc::new(MemCreds(std::sync::Mutex::new(HashMap::new())));
        creds.set("src_secret", "top-secret").unwrap();
        creds.set(CRED_TMDB_API_KEY, "tmdb-key").unwrap();

        let core = FiraCore::open(&data_dir, Some(creds.clone()))
            .await
            .unwrap();
        let src_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Main Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: Some("src_secret".into()),
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(src_id, false).await.unwrap();
        core.set_setting("user.pref".into(), "dark".into())
            .await
            .unwrap();
        assert_eq!(
            core.library().list_media(None, 10, 0).await.unwrap().len(),
            1
        );
        assert_eq!(
            core.library()
                .search_media("Blade", 10)
                .await
                .unwrap()
                .len(),
            1
        );

        let active_flag = Arc::new(AtomicBool::new(false));
        core.active_scans
            .write()
            .unwrap()
            .insert(src_id, active_flag.clone());
        let mut rx = core.subscribe();

        // Trigger reset_all_data via maintenance command path in FiraCore::set_setting
        core.set_setting(CMD_RESET_ALL_DATA.into(), "1".into())
            .await
            .unwrap();

        assert!(active_flag.load(Ordering::Acquire));
        assert!(core.library().list_sources().await.unwrap().is_empty());
        assert!(core
            .library()
            .list_media(None, 10, 0)
            .await
            .unwrap()
            .is_empty());
        assert!(core
            .library()
            .search_media("Blade", 10)
            .await
            .unwrap()
            .is_empty());
        assert_eq!(
            core.library()
                .get_setting("user.pref".into())
                .await
                .unwrap(),
            None
        );
        assert!(creds.get("src_secret").is_none());
        assert!(creds.get(CRED_TMDB_API_KEY).is_none());
        assert!(!artwork_dir.exists());
        assert!(!subtitles_dir.exists());
        assert!(!trickplay_dir.exists());

        let mut saw_sources = false;
        let mut saw_catalog = false;
        while let Ok(ev) = rx.try_recv() {
            match ev {
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Sources,
                } => saw_sources = true,
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                } => saw_catalog = true,
                _ => {}
            }
        }
        assert!(saw_sources && saw_catalog);

        // Immediately add a fresh source and scan without restarting FiraCore!
        let fresh_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Fresh After Reset".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let stats = core.scan_source(fresh_id, false).await.unwrap();
        assert_eq!(stats.added, 1);
        assert_eq!(
            core.library().list_media(None, 10, 0).await.unwrap().len(),
            1
        );
        assert!(video_file.exists());

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&media_dir);
    }

    #[tokio::test]
    async fn rescan_all_sources_and_purge_orphan_commands_work_end_to_end() {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_rescan_all_data_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = std::env::temp_dir().join(format!(
            "fira_core_rescan_all_media_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();
        let movie_1 = media_dir.join("Inception (2010).mkv");
        let movie_2 = media_dir.join("Tenet (2020).mkv");
        std::fs::write(&movie_1, b"m1").unwrap();
        std::fs::write(&movie_2, b"m2").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let src_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Nolan".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // Rescan all via set_setting command
        core.set_setting(CMD_RESCAN_ALL_SOURCES.into(), "1".into())
            .await
            .unwrap();
        let res_json = core
            .library()
            .get_setting(CMD_RESULT_RESCAN_ALL_SOURCES.into())
            .await
            .unwrap()
            .expect("rescan result json");
        let parsed: serde_json::Value = serde_json::from_str(&res_json).unwrap();
        assert_eq!(parsed["sources_scanned"], 1);
        assert_eq!(parsed["added"], 2);

        // Delete movie_2 from disk and run rescan_all_sources(true)
        std::fs::remove_file(&movie_2).unwrap();
        let rescan_stats = core.rescan_all_sources(true).await.unwrap();
        assert_eq!(rescan_stats.updated, 1);
        assert!(rescan_stats.removed >= 1);
        let remaining = core.library().list_media(None, 20, 0).await.unwrap();
        assert_eq!(remaining.len(), 1);
        assert_eq!(remaining[0].title, "Inception");

        // Inject a synthetic orphaned media_item directly into SQLite and purge via command
        core.library()
            .write(|conn| {
                conn.execute_batch(
                    "INSERT INTO media_item (uid, kind, title, sort_title, added_at, updated_at)
                     VALUES ('orphan:movie:1', 'movie', 'Stray Movie', 'stray movie', 100, 100);",
                )
                .map_err(|e| FiraError::new(ErrorCode::Database, e.to_string()))?;
                Ok(())
            })
            .await
            .unwrap();
        assert_eq!(
            core.library().list_media(None, 20, 0).await.unwrap().len(),
            2
        );

        core.set_setting(CMD_PURGE_ORPHANS.into(), "1".into())
            .await
            .unwrap();
        let count_str = core
            .library()
            .get_setting(CMD_RESULT_PURGE_ORPHANS.into())
            .await
            .unwrap()
            .expect("purge result count");
        assert_eq!(count_str, "1");
        assert_eq!(
            core.library().list_media(None, 20, 0).await.unwrap().len(),
            1
        );

        // Also test single-source rescan command
        core.set_setting(CMD_RESCAN_SOURCE.into(), format!("{}:1", src_id.0))
            .await
            .unwrap();
        let single_json = core
            .library()
            .get_setting(CMD_RESULT_RESCAN_SOURCE.into())
            .await
            .unwrap()
            .expect("single rescan result");
        let single_parsed: serde_json::Value = serde_json::from_str(&single_json).unwrap();
        assert_eq!(single_parsed["updated"], 1);

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&media_dir);
    }

    #[tokio::test]
    async fn scan_source_emits_walking_probing_and_finished_progress_snapshots() {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_scan_progress_data_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = std::env::temp_dir().join(format!(
            "fira_core_scan_progress_media_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::create_dir_all(&media_dir).unwrap();

        for i in 1..=28u32 {
            let folder = media_dir.join(format!("Cinema {i:02} (2024)"));
            std::fs::create_dir_all(&folder).unwrap();
            std::fs::write(folder.join(format!("Cinema {i:02} (2024).mkv")), b"vid").unwrap();
        }

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let mut rx = core.subscribe();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "NAS Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let stats = core.scan_source(sid, false).await.unwrap();
        assert_eq!(stats.added, 28);

        let mut walking_events = 0usize;
        let mut probing_events = 0usize;
        let mut saw_final_progress = false;
        let mut saw_finished = false;
        while let Ok(ev) = rx.try_recv() {
            match ev {
                CoreEvent::ScanProgress {
                    source_id,
                    phase: ScanPhase::Walking,
                    ..
                } if source_id == sid => walking_events += 1,
                CoreEvent::ScanProgress {
                    source_id,
                    phase: ScanPhase::Probing,
                    done,
                    total,
                } if source_id == sid => {
                    probing_events += 1;
                    if done == 28 && total == Some(28) {
                        saw_final_progress = true;
                    }
                }
                CoreEvent::ScanFinished {
                    source_id, added, ..
                } if source_id == sid => {
                    assert_eq!(added, 28);
                    saw_finished = true;
                }
                _ => {}
            }
        }
        assert!(
            walking_events >= 2,
            "expected >=2 walking progress events, got {walking_events}"
        );
        assert!(
            probing_events >= 2,
            "expected >=2 probing progress events, got {probing_events}"
        );
        assert!(saw_final_progress);
        assert!(saw_finished);

        let snap = core
            .current_scan_progress()
            .expect("scan progress snapshot");
        assert!(!snap.active);
        assert!(snap.finished);
        assert_eq!(snap.source_id, sid.0);
        assert_eq!(snap.source_name, "NAS Movies");
        assert_eq!(snap.done, 28);
        assert_eq!(snap.total, Some(28));
        assert_eq!(snap.added, 28);

        let persisted = core
            .library()
            .get_setting(SETTING_PROGRESS_SCAN.to_string())
            .await
            .unwrap()
            .expect("persisted scan progress json");
        let parsed: ScanProgressSnapshot = serde_json::from_str(&persisted).unwrap();
        assert_eq!(parsed.done, 28);
        assert_eq!(parsed.total, Some(28));
        assert!(parsed.finished);

        let _ = std::fs::remove_dir_all(&data_dir);
        let _ = std::fs::remove_dir_all(&media_dir);
    }

    #[tokio::test]
    async fn core_clear_watch_progress_clears_resume_without_marking_watched() {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_core_clear_cw_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = data_dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Tenet (2020).mkv"), vec![0u8; 4096]).unwrap();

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

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        assert_eq!(movies.len(), 1);
        let tenet = &movies[0];

        core.save_watch_progress(WatchProgress {
            item_uid: tenet.uid.0.clone(),
            position_ms: 1_800_000,
            duration_ms: 9_000_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();
        assert_eq!(
            core.library()
                .list_continue_watching(10)
                .await
                .unwrap()
                .len(),
            1
        );

        core.clear_watch_progress(tenet.id).await.unwrap();
        assert!(core
            .library()
            .list_continue_watching(10)
            .await
            .unwrap()
            .is_empty());

        let detail = core.library().get_media_detail(tenet.id).await.unwrap();
        assert_eq!(detail.summary.position_ms, 0);
        assert!(!detail.summary.is_watched);

        let _ = std::fs::remove_dir_all(&data_dir);
    }

    #[tokio::test]
    async fn kazumi_and_iptv_hubs_initialize_lazily_and_load_persisted_state_on_first_access() {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_lazy_hubs_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&data_dir);

        // 1. 先通过一个实例写入 Kazumi 规则、IPTV 播放列表、收藏与 EPG 缓存并持久化到磁盘。
        let channel_id = {
            let seed = FiraCore::open(&data_dir, None).await.unwrap();
            assert!(!seed.is_kazumi_loaded());
            assert!(!seed.is_iptv_loaded());

            let rule_json = serde_json::json!({
                "api": "1",
                "type": "anime",
                "name": "Lazy Test Source",
                "version": "1.0",
                "muliSources": true,
                "useWebview": false,
                "useNativePlayer": true,
                "usePost": false,
                "userAgent": "FiraLazyTestUA/1.0",
                "baseURL": "https://mock.example.invalid",
                "searchURL": "https://mock.example.invalid/search?q=@keyword",
                "searchList": "//div[@class='card']",
                "searchName": ".//a[@class='title']/text()",
                "searchResult": ".//a[@class='title']/@href",
                "chapterRoads": "//ul[@class='road']",
                "chapterResult": ".//a",
                "referer": "https://mock.example.invalid/"
            })
            .to_string();
            let rules = seed.kazumi_import_rule_json(&rule_json).unwrap();
            assert_eq!(rules.len(), 1);
            assert!(seed.is_kazumi_loaded());
            assert!(!seed.is_iptv_loaded());

            let m3u = "#EXTM3U\n#EXTINF:-1 tvg-id=\"ch1\" group-title=\"News\",Channel One\nhttps://example.com/live/ch1.m3u8\n";
            let pl = seed.iptv_import_m3u_text("Starter TV", m3u, None).unwrap();
            assert_eq!(pl.channel_count, 1);
            assert!(seed.is_iptv_loaded());

            let channels = seed.iptv_list_channels(Some(&pl.id), None, None, false);
            let ch_id = channels[0].id.clone();
            assert!(seed.iptv_toggle_favorite(&ch_id).unwrap());

            let xmltv = r#"<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="ch1"><display-name>Channel One</display-name></channel>
  <programme start="20260401120000 +0000" stop="20260401130000 +0000" channel="ch1">
    <title>Noon News</title>
  </programme>
</tv>"#;
            assert_eq!(seed.iptv_load_epg_xml(xmltv).unwrap(), 1);
            ch_id
        };

        // 2. 重新打开 FiraCore：启动阶段不得急切加载 KazumiHub 或 IptvHub。
        let reopened = FiraCore::open(&data_dir, None).await.unwrap();
        let reopened_clone = reopened.clone();
        assert!(!reopened.is_kazumi_loaded());
        assert!(!reopened.is_iptv_loaded());

        // 3. 首次访问 Kazumi：按需加载且不影响 IPTV 的惰性状态，且克隆共享同一实例。
        let rules = reopened.kazumi_list_rules();
        assert_eq!(rules.len(), 1);
        assert!(reopened.is_kazumi_loaded());
        assert!(reopened_clone.is_kazumi_loaded());
        assert!(!reopened.is_iptv_loaded());

        // 4. 首次访问 IPTV（经由克隆并发触发）：完整恢复播放列表、收藏与 EPG 缓存。
        let favs = reopened_clone.iptv_list_channels(None, None, None, true);
        assert_eq!(favs.len(), 1);
        assert_eq!(favs[0].id, channel_id);
        assert!(reopened.is_iptv_loaded());
        let ts = parse_xmltv_timestamp("20260401123000 +0000").unwrap();
        let nn = reopened.iptv_get_now_next(&channel_id, ts);
        assert_eq!(nn.now.as_ref().map(|p| p.title.as_str()), Some("Noon News"));

        // 5. reset_all_data 应清空已加载中枢的内存与磁盘状态。
        reopened.reset_all_data().await.unwrap();
        assert!(reopened.kazumi_list_rules().is_empty());
        assert!(reopened.iptv_list_playlists().is_empty());

        let _ = std::fs::remove_dir_all(&data_dir);
    }

    #[tokio::test]
    async fn jellyfin_and_emby_library_transcode_serves_ts_segment_not_m3u8() {
        use axum::extract::Path as AxumPath;
        use axum::http::{HeaderMap, StatusCode};
        use axum::response::IntoResponse;
        use axum::routing::{get, post};
        use axum::Router;
        use std::sync::Mutex;

        struct MemCreds(Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCreds {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0
                    .lock()
                    .unwrap()
                    .insert(key.to_string(), secret.to_string());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0.lock().unwrap().remove(key);
                Ok(())
            }
        }

        let ts_bytes: &'static [u8] = b"\x47\x40\x00\x10ORIGIN_JELLYFIN_TS_SEGMENT_0";

        let app = Router::new()
            .route(
                "/Items/{id}/PlaybackInfo",
                post(
                    |AxumPath(id): AxumPath<String>, headers: HeaderMap| async move {
                        if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                            != Some("secret-jf-token")
                        {
                            return (StatusCode::UNAUTHORIZED, "").into_response();
                        }
                        let resp = serde_json::json!({
                            "PlaySessionId": "ps-issue-7",
                            "MediaSources": [{
                                "Id": format!("ms-{id}"),
                                "Container": "mkv",
                                "Bitrate": 24_000_000u64,
                                "SupportsDirectPlay": true,
                                "TranscodingUrl": format!("/videos/{id}/main.m3u8?PlaySessionId=ps-issue-7")
                            }]
                        });
                        (StatusCode::OK, axum::Json(resp)).into_response()
                    },
                ),
            )
            .route(
                "/videos/{id}/main.m3u8",
                get(|headers: HeaderMap| async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                        != Some("secret-jf-token")
                    {
                        return (StatusCode::UNAUTHORIZED, "").into_response();
                    }
                    let m3u8 = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-VERSION:3\n",
                        "#EXT-X-TARGETDURATION:4\n",
                        "#EXTINF:4.0,\n",
                        "seg0.ts\n",
                        "#EXT-X-ENDLIST\n",
                    );
                    (
                        StatusCode::OK,
                        [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        m3u8,
                    )
                        .into_response()
                }),
            )
            .route(
                "/videos/{id}/seg0.ts",
                get(move |headers: HeaderMap| async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                        != Some("secret-jf-token")
                    {
                        return (StatusCode::UNAUTHORIZED, axum::body::Body::empty())
                            .into_response();
                    }
                    (StatusCode::OK, ts_bytes).into_response()
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        for kind in [SourceKind::Jellyfin, SourceKind::Emby] {
            let data_dir = std::env::temp_dir().join(format!(
                "fira_issue7_{}_{}_{}",
                kind.as_str(),
                std::process::id(),
                now_ms()
            ));
            let _ = std::fs::remove_dir_all(&data_dir);
            let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
            creds.set("cred-jf-7", "secret-jf-token").unwrap();
            let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

            let src_id = core
                .add_source(SourceConfig {
                    id: None,
                    name: format!("Mock {}", kind.as_str()),
                    kind,
                    addresses: vec![format!("http://{addr}")],
                    root_path: "/".to_string(),
                    credential_ref: Some("cred-jf-7".to_string()),
                    options: std::collections::BTreeMap::new(),
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();

            core.library()
                .ingest_server_entries(
                    src_id,
                    vec![fira_library::ServerMediaEntry {
                        uid: format!("tmdb:movie:7001:{}", kind.as_str()),
                        kind: MediaKind::Movie,
                        parent_uid: None,
                        parent_title: None,
                        parent_year: None,
                        season_no: None,
                        episode_no: None,
                        title: "Transcode Test Movie".to_string(),
                        original_title: None,
                        year: Some(2024),
                        overview: None,
                        rating: None,
                        duration_ms: 120_000,
                        poster_path: None,
                        backdrop_path: None,
                        resolution_badge: Some("4K".to_string()),
                        hdr_badge: None,
                        video_codec: Some("HEVC".to_string()),
                        external_id: "item-7".to_string(),
                        container: "mkv".to_string(),
                        size_bytes: 500_000_000,
                        streams: Vec::new(),
                        played: None,
                        playback_position_ms: None,
                        last_played_at_ms: None,
                        is_favorite: None,
                    }],
                )
                .await
                .unwrap();

            core.set_setting("playback.direct_play".to_string(), "false".to_string())
                .await
                .unwrap();

            let movies = core
                .library()
                .list_media(Some(MediaKind::Movie), 10, 0)
                .await
                .unwrap();
            assert_eq!(movies.len(), 1);
            let target = core.resolve_playback(movies[0].id).await.unwrap();
            assert!(target.via_proxy);
            assert_eq!(target.container, "m3u8");
            assert_eq!(target.size_bytes, 0);

            let manifest_resp = reqwest::get(&target.uri).await.unwrap();
            assert_eq!(manifest_resp.status(), StatusCode::OK);
            let manifest_text = manifest_resp.text().await.unwrap();
            assert!(manifest_text.starts_with("#EXTM3U"));
            let first_seg_rel = manifest_text
                .lines()
                .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
                .expect("first segment url");
            assert!(
                first_seg_rel.starts_with("/hls/"),
                "HLS segment must be rewritten through /hls/ proxy path, got: {first_seg_rel}"
            );

            let seg_url = reqwest::Url::parse(&target.uri)
                .unwrap()
                .join(first_seg_rel)
                .unwrap();
            let seg_resp = reqwest::get(seg_url).await.unwrap();
            assert_eq!(seg_resp.status(), StatusCode::OK);
            let seg_bytes = seg_resp.bytes().await.unwrap();
            assert_eq!(seg_bytes.as_ref(), ts_bytes);
            assert!(!seg_bytes.starts_with(b"#EXTM3U"));

            let _ = std::fs::remove_dir_all(&data_dir);
        }
    }

    #[tokio::test]
    async fn jellyfin_quality_renegotiation_sends_new_transcode_params_and_updates_playback_info() {
        use axum::extract::{Path as AxumPath, RawQuery};
        use axum::http::{HeaderMap, StatusCode};
        use axum::response::IntoResponse;
        use axum::routing::{get, post};
        use axum::Router;
        use std::sync::Mutex;

        struct MemCreds(Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCreds {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0
                    .lock()
                    .unwrap()
                    .insert(key.to_string(), secret.to_string());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0.lock().unwrap().remove(key);
                Ok(())
            }
        }

        let recorded_playback_infos: Arc<Mutex<Vec<serde_json::Value>>> =
            Arc::new(Mutex::new(Vec::new()));
        let recorded_manifest_queries: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));

        let pb_store = Arc::clone(&recorded_playback_infos);
        let mq_store = Arc::clone(&recorded_manifest_queries);

        let app = Router::new()
            .route(
                "/Items/{id}/PlaybackInfo",
                post(
                    move |AxumPath(id): AxumPath<String>,
                          headers: HeaderMap,
                          axum::Json(payload): axum::Json<serde_json::Value>| {
                        let pb_store = Arc::clone(&pb_store);
                        async move {
                            if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                                != Some("secret-q-token")
                            {
                                return (StatusCode::UNAUTHORIZED, "").into_response();
                            }
                            let max_br = payload
                                .get("MaxStreamingBitrate")
                                .and_then(|v| v.as_u64())
                                .unwrap_or(120_000_000);
                            let max_h = payload.get("MaxHeight").and_then(|v| v.as_u64());
                            pb_store.lock().unwrap().push(payload);

                            let mut transcoding_url =
                                format!("/videos/{id}/master.m3u8?PlaySessionId=ps-q&VideoBitRate={max_br}");
                            if let Some(h) = max_h {
                                transcoding_url.push_str(&format!("&MaxHeight={h}"));
                            }
                            let resp = serde_json::json!({
                                "PlaySessionId": "ps-q",
                                "MediaSources": [{
                                    "Id": format!("ms-{id}"),
                                    "Container": "mkv",
                                    "Bitrate": 24_000_000u64,
                                    "SupportsDirectPlay": true,
                                    "TranscodingUrl": transcoding_url
                                }]
                            });
                            (StatusCode::OK, axum::Json(resp)).into_response()
                        }
                    },
                ),
            )
            .route(
                "/videos/{id}/master.m3u8",
                get(move |headers: HeaderMap, RawQuery(q): RawQuery| {
                    let mq_store = Arc::clone(&mq_store);
                    async move {
                        if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                            != Some("secret-q-token")
                        {
                            return (StatusCode::UNAUTHORIZED, "").into_response();
                        }
                        let query = q.unwrap_or_default();
                        mq_store.lock().unwrap().push(query);
                        let m3u8 = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg720_0.ts\n#EXT-X-ENDLIST\n";
                        (
                            StatusCode::OK,
                            [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                            m3u8,
                        )
                            .into_response()
                    }
                }),
            )
            .route(
                "/videos/{id}/seg720_0.ts",
                get(|| async { (StatusCode::OK, b"TRANSCODED_720P_4MBPS_BYTES".as_slice()) }),
            )
            .route(
                "/Videos/{id}/stream",
                get(|| async { (StatusCode::OK, b"ORIGINAL_DIRECT_PLAY_MKV".as_slice()) })
                    .head(|| async {
                        let mut resp = (StatusCode::OK, axum::body::Body::empty()).into_response();
                        resp.headers_mut().insert(
                            axum::http::header::CONTENT_LENGTH,
                            axum::http::HeaderValue::from_static("24"),
                        );
                        resp
                    }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let data_dir =
            std::env::temp_dir().join(format!("fira_issue9_{}_{}", std::process::id(), now_ms()));
        let _ = std::fs::remove_dir_all(&data_dir);
        let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
        creds.set("cred-jf-9", "secret-q-token").unwrap();
        let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

        let src_id = core
            .add_source(SourceConfig {
                id: None,
                name: "Mock Jellyfin Quality".to_string(),
                kind: SourceKind::Jellyfin,
                addresses: vec![format!("http://{addr}")],
                root_path: "/".to_string(),
                credential_ref: Some("cred-jf-9".to_string()),
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        core.library()
            .ingest_server_entries(
                src_id,
                vec![fira_library::ServerMediaEntry {
                    uid: "tmdb:movie:9001".to_string(),
                    kind: MediaKind::Movie,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Quality Switch Movie".to_string(),
                    original_title: None,
                    year: Some(2024),
                    overview: None,
                    rating: None,
                    duration_ms: 100_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("4K".to_string()),
                    hdr_badge: None,
                    video_codec: Some("HEVC".to_string()),
                    external_id: "item-9".to_string(),
                    container: "mkv".to_string(),
                    size_bytes: 300_000_000,
                    streams: Vec::new(),
                    played: None,
                    playback_position_ms: None,
                    last_played_at_ms: None,
                    is_favorite: None,
                }],
            )
            .await
            .unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let target = core.resolve_playback(movies[0].id).await.unwrap();

        // 1. Query initial playback info via frozen get_setting channel
        let raw_info = core
            .get_setting(format!("{QUERY_PLAYBACK_INFO_PREFIX}{}", target.uri))
            .await
            .unwrap()
            .expect("playback info json");
        let initial_info: PlaybackStreamInfo = serde_json::from_str(&raw_info).unwrap();
        assert!(initial_info.transcodable);
        assert_eq!(initial_info.delivery_mode, "direct_play");
        assert_eq!(
            initial_info.version_label.as_deref(),
            Some("4K · HEVC · MKV")
        );
        assert_eq!(initial_info.requested_bitrate_bps, None);
        assert_eq!(initial_info.requested_max_height, None);

        // 2. Switch to 720p · 4 Mbps via frozen get_setting renegotiate channel
        let req_json = serde_json::to_string(&PlaybackQualityRequest {
            uri: target.uri.clone(),
            max_bitrate_bps: Some(4_000_000),
            max_height: Some(720),
        })
        .unwrap();
        let raw_720 = core
            .get_setting(format!("{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{req_json}"))
            .await
            .unwrap()
            .expect("renegotiated json");
        let info_720: PlaybackStreamInfo = serde_json::from_str(&raw_720).unwrap();
        assert_ne!(info_720.uri, target.uri);
        assert!(info_720.transcodable);
        assert_eq!(info_720.delivery_mode, "hls_transcode");
        assert_eq!(info_720.container, "m3u8");
        assert_eq!(info_720.requested_bitrate_bps, Some(4_000_000));
        assert_eq!(info_720.actual_bitrate_bps, Some(4_000_000));
        assert_eq!(info_720.requested_max_height, Some(720));

        // Verify upstream received the new PlaybackInfo transcode parameters
        {
            let calls = recorded_playback_infos.lock().unwrap();
            assert_eq!(calls.len(), 1);
            assert_eq!(calls[0]["MaxStreamingBitrate"], 4_000_000);
            assert_eq!(calls[0]["MaxHeight"], 720);
            assert_eq!(calls[0]["EnableDirectPlay"], false);
        }

        // Fetch manifest & first segment from the new loopback URI
        let m3u8 = reqwest::get(&info_720.uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        let seg_rel = m3u8
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("seg rel");
        let seg_bytes = reqwest::get(
            reqwest::Url::parse(&info_720.uri)
                .unwrap()
                .join(seg_rel)
                .unwrap(),
        )
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
        assert_eq!(seg_bytes.as_ref(), b"TRANSCODED_720P_4MBPS_BYTES");
        {
            let queries = recorded_manifest_queries.lock().unwrap();
            assert_eq!(queries.len(), 1);
            assert!(
                queries[0].contains("VideoBitRate=4000000") && queries[0].contains("MaxHeight=720"),
                "unexpected upstream manifest query: {}",
                queries[0]
            );
        }

        // 3. Switch back to Original (null bitrate & height) using the newly issued URI
        let orig_req_json = serde_json::to_string(&PlaybackQualityRequest {
            uri: info_720.uri.clone(),
            max_bitrate_bps: None,
            max_height: None,
        })
        .unwrap();
        let raw_orig = core
            .get_setting(format!(
                "{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{orig_req_json}"
            ))
            .await
            .unwrap()
            .expect("original json");
        let info_orig: PlaybackStreamInfo = serde_json::from_str(&raw_orig).unwrap();
        assert_eq!(info_orig.delivery_mode, "direct_play");
        assert_eq!(info_orig.requested_bitrate_bps, None);
        assert_eq!(info_orig.requested_max_height, None);

        // 4. Local non-transcodable path reports transcodable=false and rejects renegotiation
        let local_info_raw = core
            .get_setting(format!("{QUERY_PLAYBACK_INFO_PREFIX}/movies/local_4k.mkv"))
            .await
            .unwrap()
            .expect("local info");
        let local_info: PlaybackStreamInfo = serde_json::from_str(&local_info_raw).unwrap();
        assert!(!local_info.transcodable);
        assert_eq!(local_info.delivery_mode, "local_file");

        let bad_req = serde_json::to_string(&PlaybackQualityRequest {
            uri: "/movies/local_4k.mkv".to_string(),
            max_bitrate_bps: Some(4_000_000),
            max_height: Some(720),
        })
        .unwrap();
        assert!(
            core.get_setting(format!("{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{bad_req}"))
                .await
                .is_err(),
            "non-transcodable local file must reject quality renegotiation"
        );

        let _ = std::fs::remove_dir_all(&data_dir);
    }

    #[test]
    fn watched_threshold_and_resume_position_helpers_are_consistent() {
        // Issue #15: unified 92% watched threshold across 89%, 90%, 91%, 92%, and manual mark-watched.
        assert!(!compute_is_watched(false, 89_000, 100_000));
        assert!(!compute_is_watched(false, 90_000, 100_000));
        assert!(!compute_is_watched(false, 91_000, 100_000));
        assert!(compute_is_watched(false, 92_000, 100_000));
        assert!(compute_is_watched(false, 100_000, 100_000));
        assert!(compute_is_watched(true, 0, 100_000));
        assert!(compute_is_watched(true, 10_000, 100_000));

        // Issue #16: watched items reset resume position to 0; start_from_beginning always wins.
        assert_eq!(compute_resume_position_ms(95_000, true, false), 0);
        assert_eq!(compute_resume_position_ms(95_000, true, true), 0);
        assert_eq!(compute_resume_position_ms(50_000, false, false), 50_000);
        assert_eq!(compute_resume_position_ms(50_000, false, true), 0);
    }

    #[tokio::test]
    async fn kids_profile_search_and_detail_enforce_rating_filter_end_to_end() {
        let dir = std::env::temp_dir().join(format!(
            "fira_issue1_kids_search_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = dir.join("movies");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(
            media_dir.join("Dragon Chronicles (2020).mkv"),
            vec![0u8; 2048],
        )
        .unwrap();
        std::fs::write(
            media_dir.join("Dragon Chronicles Kids (2021).mkv"),
            vec![0u8; 2048],
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let owner = core.get_active_profile().await.unwrap();
        let kids = core
            .create_profile(CreateProfileInput {
                name: "Mia".into(),
                avatar_color: Some("#2EC4B6".into()),
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();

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

        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let r_movie = items
            .iter()
            .find(|m| m.title == "Dragon Chronicles")
            .expect("r movie");
        let pg_movie = items
            .iter()
            .find(|m| m.title == "Dragon Chronicles Kids")
            .expect("pg movie");

        core.set_manual_metadata_override(
            r_movie.id,
            ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({"content_rating": "R"})),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        core.set_manual_metadata_override(
            pg_movie.id,
            ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({"content_rating": "PG"})),
                ..Default::default()
            },
        )
        .await
        .unwrap();

        // Switch to Kids profile: library, search (even with limit=1), detail, and playback block R-rated movie.
        core.set_active_profile(kids.id).await.unwrap();
        let kids_lib = core
            .list_media_for_profile(kids.id, None, None, 20, 0)
            .await
            .unwrap();
        assert_eq!(kids_lib.len(), 1);
        assert_eq!(kids_lib[0].id, pg_movie.id);

        let kids_search = core.search_media("Dragon Chronicles", 1).await.unwrap();
        assert_eq!(kids_search.len(), 1);
        assert_eq!(kids_search[0].id, pg_movie.id);

        let detail_err = core.get_media_detail(r_movie.id).await.unwrap_err();
        assert_eq!(detail_err.code, ErrorCode::PermissionDenied);
        let play_err = core.resolve_playback(r_movie.id).await.unwrap_err();
        assert_eq!(play_err.code, ErrorCode::PermissionDenied);

        // Switch back to adult Owner profile: search & detail succeed for R-rated movie.
        core.set_active_profile(owner.id).await.unwrap();
        let owner_search = core.search_media("Dragon Chronicles", 10).await.unwrap();
        assert_eq!(owner_search.len(), 2);
        assert!(core.get_media_detail(r_movie.id).await.is_ok());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn member_and_owner_profiles_keep_completely_isolated_progress_across_all_views() {
        let dir = std::env::temp_dir().join(format!(
            "fira_issue2_profile_progress_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = dir.join("movies");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Interstellar (2014).mkv"), vec![0u8; 4096]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let owner = core.get_active_profile().await.unwrap();
        let alex = core
            .create_profile(CreateProfileInput {
                name: "Alex".into(),
                avatar_color: Some("#3A86FF".into()),
                is_kids: false,
                max_rating: None,
                pin: None,
            })
            .await
            .unwrap();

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

        let movie = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()
            .pop()
            .expect("movie");

        // Create a custom library pointing at this source.
        let custom_lib = core
            .library()
            .create_custom_library(CustomLibraryInput {
                name: "Sci-Fi Vault".into(),
                content_type: "movie".into(),
                icon: "movie".into(),
                accent_color: None,
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: None,
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: false,
                allowed_profile_ids: vec![],
                folders: vec![CustomLibraryFolderInput {
                    source_id: sid.0,
                    folder_path: String::new(),
                }],
            })
            .await
            .unwrap();

        // 1. Owner plays to 10:00 (600_000 / 3_600_000).
        core.set_active_profile(owner.id).await.unwrap();
        core.save_watch_progress_for_profile(
            Some(owner.id),
            WatchProgress {
                item_uid: movie.uid.0.clone(),
                position_ms: 600_000,
                duration_ms: 3_600_000,
                is_watched: false,
                play_count: 1,
                last_played_at: 10_000,
                ..Default::default()
            },
        )
        .await
        .unwrap();

        assert_eq!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            600_000
        );
        assert_eq!(
            core.resolve_playback(movie.id)
                .await
                .unwrap()
                .resume_position_ms,
            600_000
        );
        let owner_cl = core
            .library()
            .list_custom_library_items(
                custom_lib.id,
                Some(owner.id),
                LibraryFilter {
                    watched_state: WatchedStateFilter::InProgress,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(owner_cl.len(), 1);
        assert_eq!(owner_cl[0].position_ms, 600_000);

        // 2. Switch to Alex: Alex has NO progress yet on any view!
        core.set_active_profile(alex.id).await.unwrap();
        assert!(core
            .list_continue_watching_for_profile(alex.id, 10)
            .await
            .unwrap()
            .is_empty());
        let alex_detail_0 = core.get_media_detail(movie.id).await.unwrap();
        assert_eq!(alex_detail_0.summary.position_ms, 0);
        assert!(!alex_detail_0.summary.is_watched);
        assert_eq!(
            core.resolve_playback(movie.id)
                .await
                .unwrap()
                .resume_position_ms,
            0
        );
        assert!(core
            .library()
            .list_custom_library_items(
                custom_lib.id,
                Some(alex.id),
                LibraryFilter {
                    watched_state: WatchedStateFilter::InProgress,
                    ..Default::default()
                },
            )
            .await
            .unwrap()
            .is_empty());

        // 3. Alex plays to 25:00 (1_500_000 / 3_600_000).
        core.save_watch_progress(WatchProgress {
            item_uid: movie.uid.0.clone(),
            position_ms: 1_500_000,
            duration_ms: 3_600_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 20_000,
            ..Default::default()
        })
        .await
        .unwrap();

        let alex_cw = core
            .list_continue_watching_for_profile(alex.id, 10)
            .await
            .unwrap();
        assert_eq!(alex_cw.len(), 1);
        assert_eq!(alex_cw[0].position_ms, 1_500_000);
        assert_eq!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            1_500_000
        );
        assert_eq!(
            core.resolve_playback(movie.id)
                .await
                .unwrap()
                .resume_position_ms,
            1_500_000
        );
        let alex_cl = core
            .library()
            .list_custom_library_items(
                custom_lib.id,
                Some(alex.id),
                LibraryFilter {
                    watched_state: WatchedStateFilter::InProgress,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(alex_cl.len(), 1);
        assert_eq!(alex_cl[0].position_ms, 1_500_000);

        // 4. Switch back to Owner: Owner is STILL at 600_000 across all views!
        core.set_active_profile(owner.id).await.unwrap();
        assert_eq!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            600_000
        );
        assert_eq!(
            core.resolve_playback(movie.id)
                .await
                .unwrap()
                .resume_position_ms,
            600_000
        );
        let owner_cw = core
            .list_continue_watching_for_profile(owner.id, 10)
            .await
            .unwrap();
        assert_eq!(owner_cw.len(), 1);
        assert_eq!(owner_cw[0].position_ms, 600_000);

        // 5. Captured profile_id write while Owner is active still updates Alex, NOT Owner!
        core.save_watch_progress_for_profile(
            Some(alex.id),
            WatchProgress {
                item_uid: movie.uid.0.clone(),
                position_ms: 1_800_000,
                duration_ms: 3_600_000,
                is_watched: false,
                play_count: 1,
                last_played_at: 30_000,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        assert_eq!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            600_000
        );
        assert_eq!(
            core.get_media_detail_for_profile(movie.id, alex.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            1_800_000
        );

        // 6. Alex marks watched and clears progress without touching Owner!
        core.set_active_profile(alex.id).await.unwrap();
        core.clear_watch_progress(movie.id).await.unwrap();
        assert_eq!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .position_ms,
            0
        );
        core.set_item_watched(movie.id, true).await.unwrap();
        assert!(
            core.get_media_detail(movie.id)
                .await
                .unwrap()
                .summary
                .is_watched
        );
        assert_eq!(
            core.resolve_playback(movie.id)
                .await
                .unwrap()
                .resume_position_ms,
            0
        );

        // Owner is still at 600_000 and unwatched!
        core.set_active_profile(owner.id).await.unwrap();
        let owner_final = core.get_media_detail(movie.id).await.unwrap().summary;
        assert_eq!(owner_final.position_ms, 600_000);
        assert!(!owner_final.is_watched);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn multi_version_resolution_returns_full_paths_and_falls_back_when_preferred_moved() {
        let dir = std::env::temp_dir().join(format!(
            "fira_issue6_multiversion_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let disk_a = dir.join("disk_4k");
        let disk_b = dir.join("disk_1080p");
        std::fs::create_dir_all(&disk_a).unwrap();
        std::fs::create_dir_all(&disk_b).unwrap();

        let file_4k = disk_a.join("Inception (2010) 2160p HDR10.mkv");
        let file_1080 = disk_b.join("Inception (2010) 1080p.mkv");
        let sub_1080 = disk_b.join("Inception (2010) 1080p.en.srt");
        std::fs::write(&file_4k, vec![0u8; 8192]).unwrap();
        std::fs::write(&file_1080, vec![0u8; 4096]).unwrap();
        std::fs::write(&sub_1080, "1\n00:00:01,000 --> 00:00:03,000\nHello\n").unwrap();

        // Confirm CWD != media source directories.
        let cwd = std::env::current_dir().unwrap();
        assert_ne!(cwd, disk_a);
        assert_ne!(cwd, disk_b);

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid_a = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "USB 4K".into(),
                addresses: vec![disk_a.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let sid_b = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "SSD 1080p".into(),
                addresses: vec![disk_b.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid_a, false).await.unwrap();
        core.scan_source(sid_b, false).await.unwrap();

        let movie = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()
            .pop()
            .expect("merged movie");
        let versions = core.list_item_versions(movie.id).await.unwrap();
        assert_eq!(versions.len(), 2);

        let v_1080 = versions
            .iter()
            .find(|v| v.source_id == sid_b)
            .expect("1080p version");

        // Explicit file_id resolution returns full absolute path + sidecar subtitle (never source-relative path).
        let explicit = core
            .resolve_playback_for_file(movie.id, v_1080.file_id)
            .await
            .unwrap();
        assert!(Path::new(&explicit.uri).is_absolute());
        assert!(Path::new(&explicit.uri).exists());
        assert!(explicit.uri.contains("1080p"));
        assert!(!explicit.external_subtitles.is_empty());

        // Move/remove preferred 4K file -> auto-playback falls back to remaining 1080p version with full absolute path.
        std::fs::remove_file(&file_4k).unwrap();
        let fallback = core.resolve_playback(movie.id).await.unwrap();
        assert!(Path::new(&fallback.uri).is_absolute());
        assert!(Path::new(&fallback.uri).exists());
        assert!(fallback.uri.contains("1080p"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn watched_state_agrees_between_local_db_and_jellyfin_plex_at_89_90_91_92_and_manual() {
        use axum::{
            extract::{Query, State},
            routing::{get, post},
            Json, Router,
        };
        use std::sync::Mutex;

        #[derive(Default)]
        struct RecordedCalls {
            jellyfin_is_played: Vec<(u64, bool)>,
            plex_scrobbles: usize,
            plex_timelines: Vec<u64>,
        }

        let state = Arc::new(Mutex::new(RecordedCalls::default()));
        let app = Router::new()
            .without_v07_checks()
            .route(
                "/Sessions/Playing/Stopped",
                post(
                    |State(st): State<Arc<Mutex<RecordedCalls>>>,
                     Json(body): Json<serde_json::Value>| async move {
                        let ticks = body
                            .get("PositionTicks")
                            .and_then(|v| v.as_u64())
                            .unwrap_or(0);
                        let is_played = body
                            .get("IsPlayed")
                            .and_then(|v| v.as_bool())
                            .unwrap_or(false);
                        st.lock()
                            .unwrap()
                            .jellyfin_is_played
                            .push((ticks / 10_000, is_played));
                        axum::http::StatusCode::NO_CONTENT
                    },
                ),
            )
            .route(
                "/:/timeline",
                get(
                    |State(st): State<Arc<Mutex<RecordedCalls>>>,
                     Query(q): Query<HashMap<String, String>>| async move {
                        let time_ms = q
                            .get("time")
                            .and_then(|s| s.parse::<u64>().ok())
                            .unwrap_or(0);
                        st.lock().unwrap().plex_timelines.push(time_ms);
                        axum::http::StatusCode::OK
                    },
                ),
            )
            .route(
                "/:/scrobble",
                get(|State(st): State<Arc<Mutex<RecordedCalls>>>| async move {
                    st.lock().unwrap().plex_scrobbles += 1;
                    axum::http::StatusCode::OK
                }),
            )
            .with_state(state.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            axum::serve(listener, app).await.unwrap();
        });
        let base_url = format!("http://{addr}");

        struct StaticTokenCreds(String);
        impl CredentialStore for StaticTokenCreds {
            fn get(&self, _key: &str) -> Option<String> {
                Some(self.0.clone())
            }
            fn set(&self, _key: &str, _value: &str) -> Result<()> {
                Ok(())
            }
            fn delete(&self, _key: &str) -> Result<()> {
                Ok(())
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_issue15_threshold_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let core = FiraCore::open(
            dir.join("data"),
            Some(Arc::new(StaticTokenCreds("tok123".into()))),
        )
        .await
        .unwrap();

        let jf_sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "Mock Jellyfin".into(),
                addresses: vec![base_url.clone()],
                root_path: String::new(),
                credential_ref: Some("cred_jf_test".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let _ = core
            .library()
            .ingest_server_entries(
                jf_sid,
                vec![fira_library::ServerMediaEntry {
                    uid: "server:jellyfin:mock:jf_movie_1".into(),
                    kind: MediaKind::Movie,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Threshold Test".into(),
                    original_title: None,
                    year: Some(2024),
                    overview: None,
                    rating: None,
                    duration_ms: 100_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("1080p".into()),
                    hdr_badge: None,
                    video_codec: Some("h264".into()),
                    external_id: "jf_movie_1".into(),
                    container: "mkv".into(),
                    size_bytes: 1024,
                    streams: vec![],
                    played: Some(false),
                    playback_position_ms: Some(0),
                    last_played_at_ms: None,
                    is_favorite: Some(false),
                }],
            )
            .await
            .unwrap();

        let movie = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()
            .pop()
            .expect("jf movie");

        // Test 89%, 90%, 91%, 92%: local SQLite and Jellyfin remote writeback must agree at every point!
        for (pct, expected_watched) in [(89u64, false), (90, false), (91, false), (92, true)] {
            let pos = pct * 1_000;
            core.save_watch_progress(WatchProgress {
                item_uid: movie.uid.0.clone(),
                position_ms: pos,
                duration_ms: 100_000,
                is_watched: false,
                play_count: 1,
                last_played_at: 1000 + pct as i64,
                ..Default::default()
            })
            .await
            .unwrap();

            let local = core
                .library()
                .watch_progress(movie.uid.0.clone())
                .await
                .unwrap()
                .expect("saved progress");
            assert_eq!(
                local.is_watched, expected_watched,
                "local DB watched mismatch at {pct}%"
            );
        }

        // Wait briefly for spawned Jellyfin HTTP writeback tasks to land.
        for _ in 0..40 {
            if state.lock().unwrap().jellyfin_is_played.len() >= 4 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        {
            let recorded = state.lock().unwrap();
            assert_eq!(recorded.jellyfin_is_played.len(), 4);
            for (pos, is_played) in &recorded.jellyfin_is_played {
                let expected = *pos >= 92_000;
                assert_eq!(
                    *is_played, expected,
                    "Jellyfin IsPlayed mismatch at position {pos}ms"
                );
            }
        }

        // Plex direct helper: 89/90/91% must NOT scrobble; 92% and manual is_watched=true MUST scrobble!
        for pos in [89_000u64, 90_000, 91_000] {
            media_server::plex_report_progress(&base_url, "ptok", "rk1", pos, 100_000, false)
                .await
                .unwrap();
        }
        assert_eq!(state.lock().unwrap().plex_scrobbles, 0);

        media_server::plex_report_progress(&base_url, "ptok", "rk1", 92_000, 100_000, false)
            .await
            .unwrap();
        assert_eq!(state.lock().unwrap().plex_scrobbles, 1);

        media_server::plex_report_progress(&base_url, "ptok", "rk1", 10_000, 100_000, true)
            .await
            .unwrap();
        assert_eq!(state.lock().unwrap().plex_scrobbles, 2);

        server_task.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn watched_movie_resumes_at_zero_online_and_from_offline_cache_and_iso() {
        let dir = std::env::temp_dir().join(format!(
            "fira_issue16_watched_resume_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let media_dir = dir.join("movies");
        let cache_dir = dir.join("offline_cache");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::create_dir_all(&cache_dir).unwrap();

        let video_path = media_dir.join("Dune (2021).mkv");
        let iso_path = media_dir.join("Blade Runner (1982).iso");
        std::fs::write(&video_path, vec![0u8; 4096]).unwrap();
        std::fs::write(&iso_path, vec![0u8; 4096]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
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

        let items = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let dune = items.iter().find(|m| m.title == "Dune").expect("dune");
        let br = items
            .iter()
            .find(|m| m.title == "Blade Runner")
            .expect("iso movie");

        // Save 95/100s progress (watched = true) for both movies.
        for item in [dune, br] {
            core.save_watch_progress(WatchProgress {
                item_uid: item.uid.0.clone(),
                position_ms: 95_000,
                duration_ms: 100_000,
                is_watched: true,
                play_count: 1,
                last_played_at: 5_000,
                ..Default::default()
            })
            .await
            .unwrap();
        }

        // 1. Online / regular playback returns resume_position_ms == 0.
        let online_target = core.resolve_playback(dune.id).await.unwrap();
        assert_eq!(online_target.resume_position_ms, 0);

        // 2. Local ISO playback returns resume_position_ms == 0.
        let iso_target = core.resolve_playback(br.id).await.unwrap();
        assert_eq!(iso_target.container, "iso");
        assert_eq!(iso_target.resume_position_ms, 0);

        // 3. Completed offline cache hit ALSO returns resume_position_ms == 0!
        let cached_file = cache_dir.join("item_dune.mkv");
        std::fs::write(&cached_file, vec![1u8; 4096]).unwrap();
        core.library()
            .upsert_offline_download(OfflineDownloadRecord {
                item_id: dune.id,
                item_uid: dune.uid.0.clone(),
                file_id: None,
                title: dune.title.clone(),
                subtitle: None,
                container: "mkv".into(),
                poster_path: None,
                local_path: cached_file.to_string_lossy().to_string(),
                status: OfflineStatus::Completed,
                bytes_done: 4096,
                bytes_total: 4096,
                source_fingerprint: None,
                reserved_bytes: 0,
                error: None,
                updated_at: 6_000,
            })
            .await
            .unwrap();

        let offline_target = core.resolve_playback(dune.id).await.unwrap();
        assert_eq!(offline_target.uri, cached_file.to_string_lossy());
        assert_eq!(offline_target.resume_position_ms, 0);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn nfo_only_edit_refreshes_plot_on_incremental_scan_and_force_rescan() {
        let base = std::env::temp_dir().join(format!(
            "fira_core_nfo_incremental_plot_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let data_dir = base.join("data");
        let media_dir = base.join("media");
        let movie_dir = media_dir.join("Dune (2021)");
        let season_dir = media_dir.join("Andor").join("Season 01");
        std::fs::create_dir_all(&movie_dir).unwrap();
        std::fs::create_dir_all(&season_dir).unwrap();

        std::fs::write(movie_dir.join("Dune.2021.mkv"), b"fake-mkv-video-bytes").unwrap();
        std::fs::write(
            movie_dir.join("Dune.2021.nfo"),
            "<movie><title>Dune</title><year>2021</year><plot>Old plot before edit.</plot></movie>",
        )
        .unwrap();
        std::fs::write(
            media_dir.join("Andor").join("tvshow.nfo"),
            "<tvshow><title>Andor</title><plot>Show plot v1.</plot></tvshow>",
        )
        .unwrap();
        std::fs::write(
            season_dir.join("season.nfo"),
            "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Season plot v1.</plot></season>",
        )
        .unwrap();
        std::fs::write(season_dir.join("Andor.S01E01.mkv"), b"fake-ep1-bytes").unwrap();
        std::fs::write(
            season_dir.join("Andor.S01E01.nfo"),
            "<episodedetails><title>Kassa</title><plot>Episode plot v1.</plot></episodedetails>",
        )
        .unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "NfoLocal".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // 1. Initial scan
        let s1 = core.scan_source(sid, true).await.unwrap();
        assert_eq!(s1.added, 2);

        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let movie = items.iter().find(|m| m.title == "Dune").unwrap();
        let series = items.iter().find(|m| m.title == "Andor").unwrap();
        assert_eq!(movie.overview.as_deref(), Some("Old plot before edit."));

        // Seed realistic probe data on movie's media_file & embedded stream (matching exact size/mtime on disk)
        // so we can verify NFO-only incremental scan reuses existing video probe & embedded streams!
        let known_map = core.library().list_known_source_files(sid).await.unwrap();
        let (movie_size, movie_mtime) = known_map["Dune (2021)/Dune.2021.mkv"];
        core.library()
            .ingest_scanned_videos(
                sid,
                vec![ScannedVideo {
                    path: VfsPath::parse("Dune (2021)/Dune.2021.mkv").unwrap(),
                    size: movie_size,
                    mtime_ms: movie_mtime,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Dune.2021.mkv",
                        Some("Dune (2021)"),
                    ),
                    nfo: Some(fira_scanner::ParsedNfo {
                        kind: Some(fira_scanner::NfoKind::Movie),
                        title: Some("Dune".into()),
                        year: Some(2021),
                        overview: Some("Old plot before edit.".into()),
                        ..Default::default()
                    }),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 9_300_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::Hdr10,
                        bitrate_bps: Some(25_000_000),
                        dv_profile: None,
                        dv_compat_id: None,
                        streams: vec![MediaStreamInfo {
                            index: 0,
                            kind: StreamKind::Video,
                            codec: "hevc".into(),
                            language: None,
                            title: Some("4K Main".into()),
                            width: Some(3840),
                            height: Some(2160),
                            channels: None,
                            is_default: true,
                            is_forced: false,
                            is_external: false,
                            external_path: None,
                        }],
                        chapters: vec![],
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();

        // 2. Modify ONLY `<plot>` in movie NFO, episode NFO, and `season.nfo` (do NOT touch .mkv files)
        std::fs::write(
            movie_dir.join("Dune.2021.nfo"),
            "<movie><title>Dune</title><year>2021</year><plot>New plot picked up by normal incremental scan!</plot></movie>",
        )
        .unwrap();
        std::fs::write(
            season_dir.join("season.nfo"),
            "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Season plot v2 from incremental scan!</plot></season>",
        )
        .unwrap();
        std::fs::write(
            season_dir.join("Andor.S01E01.nfo"),
            "<episodedetails><title>Kassa</title><plot>Episode plot v2 from incremental scan!</plot></episodedetails>",
        )
        .unwrap();

        // Normal incremental scan MUST pick up the new plot AND reuse existing video probe/streams!
        let s2 = core.scan_source(sid, true).await.unwrap();
        assert_eq!(s2.updated, 2);

        let movie_detail = core.library().get_media_detail(movie.id).await.unwrap();
        assert_eq!(
            movie_detail.summary.overview.as_deref(),
            Some("New plot picked up by normal incremental scan!")
        );
        assert_eq!(movie_detail.summary.video_codec.as_deref(), Some("hevc"));
        assert_eq!(movie_detail.summary.resolution_badge.as_deref(), Some("4K"));
        assert_eq!(movie_detail.summary.duration_ms, 9_300_000);
        assert!(
            movie_detail
                .streams
                .iter()
                .any(|st| !st.is_external && st.codec == "hevc"),
            "embedded probe streams MUST be preserved on NFO-only incremental scan"
        );

        let series_detail = core.library().get_media_detail(series.id).await.unwrap();
        assert_eq!(
            series_detail.episodes[0].overview.as_deref(),
            Some("Episode plot v2 from incremental scan!")
        );

        // 3. Edit `<plot>` again and run force rescan -> MUST also pick up new plot
        std::fs::write(
            movie_dir.join("Dune.2021.nfo"),
            "<movie><title>Dune</title><year>2021</year><plot>Force rescan updated plot v3.</plot></movie>",
        )
        .unwrap();
        let s3 = core.rescan_source(sid, true).await.unwrap();
        assert_eq!(s3.updated, 2);
        let movie_after_force = core.library().get_media_detail(movie.id).await.unwrap();
        assert_eq!(
            movie_after_force.summary.overview.as_deref(),
            Some("Force rescan updated plot v3.")
        );

        // 4. Verify zero-FRB JSON RPC route `__fira_query__:library:items_filtered:` works end-to-end
        let rpc_key = format!(
            "{}{}",
            custom_libraries::QUERY_LIBRARY_ITEMS_FILTERED_PREFIX,
            serde_json::json!({
                "kind": "movie",
                "video_codecs": ["hevc"],
                "sort_by": "added_asc",
                "limit": 200,
                "offset": 0
            })
        );
        let rpc_raw = core.get_setting(rpc_key).await.unwrap().unwrap();
        let rpc_items: Vec<MediaItemSummary> = serde_json::from_str(&rpc_raw).unwrap();
        assert_eq!(rpc_items.len(), 1);
        assert_eq!(rpc_items[0].title, "Dune");

        let _ = std::fs::remove_dir_all(&base);
    }

    fn make_valid_test_png_bytes() -> Vec<u8> {
        vec![
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ]
    }

    #[tokio::test]
    async fn actor_thumbs_and_media_overlay_query_work_and_enforce_kids_profile() {
        let base = std::env::temp_dir().join(format!(
            "fira_actor_overlay_{}_{}",
            std::process::id(),
            current_unix_ms()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let data_dir = base.join("data");
        let media_dir = base.join("media");
        let show_dir = media_dir.join("Aurora");
        let s01_dir = show_dir.join("Season 01");
        let actors_dir = show_dir.join(".actors");
        std::fs::create_dir_all(&s01_dir).unwrap();
        std::fs::create_dir_all(&actors_dir).unwrap();

        let png_bytes = make_valid_test_png_bytes();
        std::fs::write(show_dir.join("poster.jpg"), &png_bytes).unwrap();
        std::fs::write(show_dir.join("clearlogo.png"), &png_bytes).unwrap();
        std::fs::write(show_dir.join("season01-poster.jpg"), &png_bytes).unwrap();
        std::fs::write(actors_dir.join("Jane_Doe.jpg"), &png_bytes).unwrap();
        std::fs::write(actors_dir.join("John_Smith.png"), &png_bytes).unwrap();
        std::fs::write(s01_dir.join("Aurora.S01E01.mkv"), b"fake-video").unwrap();
        std::fs::write(
            show_dir.join("tvshow.nfo"),
            r#"<tvshow>
                <title>Aurora</title>
                <tagline>Beyond the horizon</tagline>
                <mpaa>R</mpaa>
                <lockdata>true</lockdata>
                <actor>
                    <name>Jane Doe</name>
                    <role>Captain</role>
                    <thumb>.actors/Jane_Doe.jpg</thumb>
                </actor>
                <actor>
                    <name>John Smith</name>
                    <role>Engineer</role>
                </actor>
                <actor>
                    <name>Ghost Actor</name>
                    <role>Mystery</role>
                    <thumb>/nonexistent_docker/People/Ghost_Actor.jpg</thumb>
                </actor>
            </tvshow>"#,
        )
        .unwrap();
        std::fs::write(
            s01_dir.join("season.nfo"),
            r#"<season>
                <seasonnumber>1</seasonnumber>
                <title>Book One: Dawn</title>
                <plot>The journey begins.</plot>
                <year>2024</year>
            </season>"#,
        )
        .unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                name: "Local Show".into(),
                kind: SourceKind::Local,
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

        // 1. Verify Local `.actors/` thumb resolution + fallback + dropping dead paths.
        let series = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap()
            .into_iter()
            .next()
            .expect("series ingested");
        let credits = core.list_item_credits(series.id).await.unwrap();
        let jane = credits.iter().find(|c| c.name == "Jane Doe").expect("jane");
        assert!(
            jane.profile_image_path
                .as_deref()
                .is_some_and(|p| Path::new(p).is_file()),
            "Jane's relative .actors thumb must resolve to an existing file: {:?}",
            jane.profile_image_path
        );
        let john = credits
            .iter()
            .find(|c| c.name == "John Smith")
            .expect("john");
        assert!(
            john.profile_image_path
                .as_deref()
                .is_some_and(|p| Path::new(p).is_file()),
            "John's missing <thumb> must fall back to .actors/John_Smith.png: {:?}",
            john.profile_image_path
        );
        let ghost = credits
            .iter()
            .find(|c| c.name == "Ghost Actor")
            .expect("ghost");
        assert!(
            ghost.profile_image_path.is_none(),
            "Unresolvable Docker/NAS actor thumb path MUST be dropped, got {:?}",
            ghost.profile_image_path
        );

        // 2. Verify zero-FRB `__fira_query__:media:overlay:<id>` exposes rich local metadata.
        let overlay_raw = core
            .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", series.id.0))
            .await
            .expect("overlay query ok")
            .expect("overlay payload present");
        let overlay_val: serde_json::Value = serde_json::from_str(&overlay_raw).unwrap();
        assert_eq!(overlay_val["lock_data"], serde_json::json!(true));
        assert_eq!(
            overlay_val["tagline"],
            serde_json::json!("Beyond the horizon")
        );
        assert!(
            overlay_val["local_clearlogo"]
                .as_str()
                .is_some_and(|p| Path::new(p).is_file()),
            "local_clearlogo must be exposed"
        );
        assert!(
            overlay_val["season_posters"]["1"]
                .as_str()
                .is_some_and(|p| Path::new(p).is_file()),
            "season_posters['1'] must be exposed"
        );
        assert_eq!(
            overlay_val["seasons"]["1"]["title"],
            serde_json::json!("Book One: Dawn")
        );

        // 3. Kids profile must be denied overlay query for R-rated series.
        let kids = core
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();
        core.set_active_profile(kids.id).await.unwrap();
        let denied = core
            .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", series.id.0))
            .await;
        assert!(
            denied.is_err(),
            "Kids profile must not read overlay_json of R-rated series"
        );

        // 4. Verify remote VFS actor thumb caching into ArtworkCache WebP.
        let owner = core
            .library()
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .unwrap();
        core.set_active_profile(owner.id).await.unwrap();
        let local_vfs = LocalVfs::new(&media_dir).unwrap();
        let remote_cfg = SourceConfig {
            id: None,
            name: "Remote Mock".into(),
            kind: SourceKind::Smb,
            addresses: vec!["smb://nas.invalid/media".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        let mut videos = fira_scanner::scan_directory(
            &local_vfs,
            &VfsPath::root(),
            &ScanOptions {
                probe_headers: false,
                read_nfo: true,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .unwrap();
        let remote_resolved = core
            .prepare_sidecar_artwork(&remote_cfg, &local_vfs, &mut videos)
            .await;
        let cached_jane = remote_resolved
            .get(".actors/Jane_Doe.jpg")
            .expect("remote actor thumb must be cached");
        assert!(
            cached_jane.ends_with(".jpg") && Path::new(cached_jane).is_file(),
            "remote actor thumb should be transcoded to cached JPEG: {cached_jane}"
        );
        let cached_john = remote_resolved
            .get("__actor_thumb__:john smith")
            .expect("remote .actors fallback thumb must be cached");
        assert!(cached_john.ends_with(".jpg") && Path::new(cached_john).is_file());

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn profile_blocked_sources_rpc_and_overlay_is_nsfw_flag() {
        let base = std::env::temp_dir().join(format!(
            "fira_profile_acl_rpc_{}_{}",
            std::process::id(),
            current_unix_ms()
        ));
        let data_dir = base.join("data");
        let media_dir = base.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Movie (2023).mkv"), b"fake").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let owner = core
            .library()
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .unwrap();
        let kids = core
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: false,
                max_rating: None,
                pin: None,
            })
            .await
            .unwrap();

        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Restricted".into(),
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
        let movie = &items[0];

        // 1. Owner overlay exposes is_nsfw: false by default, and true when adult flag is set.
        let overlay_raw = core
            .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", movie.id.0))
            .await
            .unwrap()
            .unwrap();
        let overlay_val: serde_json::Value = serde_json::from_str(&overlay_raw).unwrap();
        assert_eq!(overlay_val["is_nsfw"], serde_json::json!(false));

        core.library()
            .set_manual_metadata_override(
                movie.id,
                fira_library::ManualMetadataOverride {
                    overlay_json: Some(serde_json::json!({"adult": true})),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        let overlay_adult_raw = core
            .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", movie.id.0))
            .await
            .unwrap()
            .unwrap();
        let overlay_adult: serde_json::Value = serde_json::from_str(&overlay_adult_raw).unwrap();
        assert_eq!(overlay_adult["is_nsfw"], serde_json::json!(true));

        // 2. Zero-FRB set/query blocked sources via key suffix and value payload.
        let payload = serde_json::json!({
            "profile_id": kids.id,
            "blocked_source_ids": [sid.0, sid.0, -5],
        })
        .to_string();
        core.set_setting(
            format!("{CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX}{payload}"),
            String::new(),
        )
        .await
        .unwrap();
        let queried_raw = core
            .get_setting(format!("{QUERY_PROFILE_BLOCKED_SOURCES_PREFIX}{}", kids.id))
            .await
            .unwrap()
            .unwrap();
        let queried: Vec<i64> = serde_json::from_str(&queried_raw).unwrap();
        assert_eq!(queried, vec![sid.0]);

        // Owner rejects non-empty blocked sources.
        let owner_err = core
            .set_setting(
                CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX.to_string(),
                serde_json::json!({
                    "profile_id": owner.id,
                    "blocked_source_ids": [sid.0],
                })
                .to_string(),
            )
            .await;
        assert!(owner_err.is_err());

        // 3. Playback resolution cleanly denies blocked-source item for Kids profile.
        core.set_active_profile(kids.id).await.unwrap();
        assert!(core.resolve_playback(movie.id).await.is_err());
        core.set_active_profile(owner.id).await.unwrap();
        assert!(core.resolve_playback(movie.id).await.is_ok());

        // 4. Value-only clear resets ACL to empty array.
        core.set_setting(
            CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX.to_string(),
            serde_json::json!({
                "profile_id": kids.id,
                "blocked_source_ids": [],
            })
            .to_string(),
        )
        .await
        .unwrap();
        let cleared_raw = core
            .get_setting(format!("{QUERY_PROFILE_BLOCKED_SOURCES_PREFIX}{}", kids.id))
            .await
            .unwrap()
            .unwrap();
        assert_eq!(cleared_raw, "[]");

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn series_play_skips_specials_and_extras_and_rescan_all_reports_errors() {
        let base = std::env::temp_dir().join(format!(
            "fira_series_play_rescan_{}_{}",
            std::process::id(),
            current_unix_ms()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let data_dir = base.join("data");
        let media_dir = base.join("media");
        let show_dir = media_dir.join("Chronicle");
        let s00_dir = show_dir.join("Season 00");
        let s01_dir = show_dir.join("Season 01");
        let extras_dir = show_dir.join("Trailers");
        std::fs::create_dir_all(&s00_dir).unwrap();
        std::fs::create_dir_all(&s01_dir).unwrap();
        std::fs::create_dir_all(&extras_dir).unwrap();

        std::fs::write(s00_dir.join("Chronicle.S00E01.mkv"), b"special-01").unwrap();
        std::fs::write(s01_dir.join("Chronicle.S01E01.mkv"), b"episode-01").unwrap();
        std::fs::write(s01_dir.join("Chronicle.S01E02.mkv"), b"episode-02").unwrap();
        std::fs::write(extras_dir.join("Official Trailer.mkv"), b"trailer-01").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                name: "Local Series".into(),
                kind: SourceKind::Local,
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
            .unwrap()
            .into_iter()
            .next()
            .expect("series present");
        let detail = core.get_media_detail(series.id).await.unwrap();
        let ep1 = detail
            .episodes
            .iter()
            .find(|e| {
                e.kind == MediaKind::Episode && e.season_no == Some(1) && e.episode_no == Some(1)
            })
            .expect("S01E01");
        let ep2 = detail
            .episodes
            .iter()
            .find(|e| {
                e.kind == MediaKind::Episode && e.season_no == Some(1) && e.episode_no == Some(2)
            })
            .expect("S01E02");

        // 1. Fresh series with unwatched S00E01 + S01E01 + S01E02 + Trailer -> plays S01E01 (NOT S00E01).
        let t1 = core.resolve_playback(series.id).await.unwrap();
        assert_eq!(t1.item_id, ep1.id, "must launch S01E01 instead of S00E01");

        // 2. Watch S01E01 -> plays S01E02 (NOT S00E01).
        core.set_item_watched(ep1.id, true).await.unwrap();
        let t2 = core.resolve_playback(series.id).await.unwrap();
        assert_eq!(
            t2.item_id, ep2.id,
            "must advance to S01E02 instead of S00E01"
        );

        // 3. Start S01E02 (in-progress) while unwatching S01E01 -> resumes S01E02.
        core.set_item_watched(ep1.id, false).await.unwrap();
        core.save_watch_progress(WatchProgress {
            item_uid: ep2.uid.0.clone(),
            position_ms: 90_000,
            duration_ms: 1_800_000,
            is_watched: false,
            play_count: 1,
            last_played_at: current_unix_ms(),
            ..Default::default()
        })
        .await
        .unwrap();
        let t3 = core.resolve_playback(series.id).await.unwrap();
        assert_eq!(t3.item_id, ep2.id, "must resume in-progress S01E02");

        // 4. Mark all regular episodes watched -> restarts S01E01 (NEVER Trailer or S00E01).
        core.set_item_watched(ep1.id, true).await.unwrap();
        core.set_item_watched(ep2.id, true).await.unwrap();
        let t4 = core.resolve_playback(series.id).await.unwrap();
        assert_eq!(
            t4.item_id, ep1.id,
            "all regular watched must restart S01E01, never Trailer or Special"
        );

        // 5. Pure unit checks: only specials falls back to S00E01; only extras returns None.
        let special_only = detail
            .episodes
            .iter()
            .filter(|e| e.season_no == Some(0))
            .cloned()
            .collect::<Vec<_>>();
        let picked_special = pick_series_playback_episode(&special_only)
            .expect("falls back to S00E01 when no regular episodes exist");
        assert_eq!(picked_special.kind, MediaKind::Episode);
        assert_eq!(picked_special.season_no, Some(0));

        let extras_only = detail
            .episodes
            .iter()
            .filter(|e| e.kind == MediaKind::Other)
            .cloned()
            .collect::<Vec<_>>();
        assert!(!extras_only.is_empty());
        assert!(
            pick_series_playback_episode(&extras_only).is_none(),
            "extras alone must never be auto-played"
        );

        // 6. Add a broken local source and run CMD_RESCAN_ALL_SOURCES -> failed_sources & errors are reported.
        let broken_path = base.join("does_not_exist_folder");
        core.add_source(SourceConfig {
            id: None,
            name: "Offline NAS".into(),
            kind: SourceKind::Local,
            addresses: vec![broken_path.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

        core.set_setting(CMD_RESCAN_ALL_SOURCES.to_string(), "1".to_string())
            .await
            .unwrap();
        let raw_res = core
            .get_setting(CMD_RESULT_RESCAN_ALL_SOURCES.to_string())
            .await
            .unwrap()
            .expect("rescan all result");
        let parsed_res: serde_json::Value = serde_json::from_str(&raw_res).unwrap();
        assert_eq!(parsed_res["sources_scanned"], serde_json::json!(2));
        assert_eq!(parsed_res["failed_sources"], serde_json::json!(1));
        let errs = parsed_res["errors"].as_array().expect("errors array");
        assert_eq!(errs.len(), 1);
        assert!(errs[0].as_str().unwrap_or_default().contains("Offline NAS"));

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn scan_cancel_rpc_and_known_probes_and_media_server_sync_back_work() {
        use axum::extract::Query;
        use axum::routing::{delete, get, post, put};
        use axum::{Json, Router};

        let base = std::env::temp_dir().join(format!(
            "fira_core_v056_e2e_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let media_dir = base.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("TestMovie.2024.mkv"), b"fake-mkv").unwrap();

        #[derive(Default)]
        struct MemKeychain(std::sync::Mutex<HashMap<String, String>>);
        impl CredentialStore for MemKeychain {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().unwrap().get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                self.0.lock().unwrap().insert(key.into(), secret.into());
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                self.0.lock().unwrap().remove(key);
                Ok(())
            }
        }
        let creds = Arc::new(MemKeychain::default());
        creds.set("jf_k", "jf-tok").unwrap();
        creds.set("plex_k", "plex-tok").unwrap();

        let core = FiraCore::open(base.join("data"), Some(creds))
            .await
            .unwrap();

        // 1. __fira_cmd__:scan:cancel cancels both specific source_id and all active scans,
        //    and scan_selected_paths_with_report honors cancel token.
        let guard1 = ActiveScanGuard::register(core.active_scans.clone(), SourceId(101));
        let guard2 = ActiveScanGuard::register(core.active_scans.clone(), SourceId(202));
        core.set_setting(
            CMD_SCAN_CANCEL.to_string(),
            serde_json::json!({ "source_id": 101 }).to_string(),
        )
        .await
        .unwrap();
        assert!(guard1.is_cancelled());
        assert!(!guard2.is_cancelled());
        core.set_setting(
            CMD_SCAN_CANCEL.to_string(),
            r#"{"source_id":null}"#.to_string(),
        )
        .await
        .unwrap();
        assert!(guard2.is_cancelled());

        let vfs = LocalVfs::new(&media_dir).unwrap();
        let cancel_flag = Arc::new(AtomicBool::new(true));
        let cancel_err = scan_selected_paths_with_report(
            &vfs,
            &VfsPath::root(),
            &["TestMovie.2024.mkv".to_string()],
            &ScanOptions {
                cancel: Some(cancel_flag),
                ..Default::default()
            },
        )
        .await
        .unwrap_err();
        assert_eq!(cancel_err.code, ErrorCode::Cancelled);

        // 2. Indexed Jellyfin watched/season/favorite sync-back + transcode ActiveEncodings stop
        let jf_calls = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let jf_calls_c = jf_calls.clone();
        let jf_app = Router::new()
            .route(
                "/Users/Me",
                get(|| async { Json(serde_json::json!({ "Id": "user-1" })) }),
            )
            .route(
                "/Items",
                get(|| async {
                    Json(serde_json::json!({
                        "TotalRecordCount": 1,
                        "Items": [{
                            "Id": "jf-ep-1",
                            "Name": "Episode One",
                            "Type": "Episode",
                            "SeriesId": "jf-show-1",
                            "SeriesName": "Demo Show",
                            "ParentIndexNumber": 1,
                            "IndexNumber": 1,
                            "RunTimeTicks": 12_000_000_000i64,
                            "MediaSources": [{
                                "Id": "ms-1",
                                "Container": "mkv",
                                "Size": 1024000,
                                "Bitrate": 8_000_000
                            }]
                        }]
                    }))
                }),
            )
            .route(
                "/Users/{uid}/PlayedItems/jf-ep-1",
                post({
                    let log = jf_calls_c.clone();
                    move || {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push("POST PlayedItems".into());
                            axum::http::StatusCode::OK
                        }
                    }
                })
                .delete({
                    let log = jf_calls_c.clone();
                    move || {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push("DELETE PlayedItems".into());
                            axum::http::StatusCode::OK
                        }
                    }
                }),
            )
            .route(
                "/Users/{uid}/FavoriteItems/jf-ep-1",
                post({
                    let log = jf_calls_c.clone();
                    move || {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push("POST FavoriteItems".into());
                            axum::http::StatusCode::OK
                        }
                    }
                }),
            )
            .route(
                "/Items/jf-ep-1/PlaybackInfo",
                post(|| async {
                    Json(serde_json::json!({
                        "PlaySessionId": "ps-42",
                        "MediaSources": [{
                            "Id": "ms-1",
                            "Container": "mkv",
                            "SupportsDirectPlay": false,
                            "SupportsTranscoding": true,
                            "TranscodingUrl": "/Videos/jf-ep-1/master.m3u8?PlaySessionId=ps-42"
                        }]
                    }))
                }),
            )
            .route(
                "/Sessions/Playing",
                post({
                    let log = jf_calls_c.clone();
                    move || {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push("POST Sessions/Playing".into());
                            axum::http::StatusCode::NO_CONTENT
                        }
                    }
                }),
            )
            .route(
                "/Videos/ActiveEncodings",
                delete({
                    let log = jf_calls_c.clone();
                    move || {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push("DELETE ActiveEncodings".into());
                            axum::http::StatusCode::NO_CONTENT
                        }
                    }
                }),
            );
        let jf_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let jf_addr = jf_listener.local_addr().unwrap();
        let jf_server = tokio::spawn(async move {
            let _ = axum::serve(jf_listener, jf_app).await;
        });

        let jf_sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "JF-Sync".into(),
                addresses: vec![format!("http://{jf_addr}")],
                root_path: String::new(),
                credential_ref: Some("jf_k".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(jf_sid, false).await.unwrap();
        let jf_eps = core
            .library()
            .list_media(Some(MediaKind::Episode), 10, 0)
            .await
            .unwrap();
        let jf_ep = &jf_eps[0];

        core.set_item_watched(jf_ep.id, true).await.unwrap();
        core.set_item_watched(jf_ep.id, false).await.unwrap();
        core.set_favorite(jf_ep.id, true).await.unwrap();
        if let Some(parent_id) = jf_ep.parent_id {
            core.set_season_watched(parent_id, 1, true).await.unwrap();
        }
        // Force transcode playback -> POST /Sessions/Playing -> stop -> DELETE /Videos/ActiveEncodings
        core.set_setting("playback.direct_play".into(), "false".into())
            .await
            .unwrap();
        let target = core.resolve_playback(jf_ep.id).await.unwrap();
        core.set_setting(
            CMD_PLAYBACK_STOP_SESSION.to_string(),
            serde_json::json!({ "uri": target.uri, "position_ms": 5000 }).to_string(),
        )
        .await
        .unwrap();

        // Give spawned Jellyfin sync-back tasks a brief moment to hit localhost mock
        let deadline = std::time::Instant::now() + Duration::from_secs(3);
        loop {
            let snapshot = jf_calls.lock().unwrap().clone();
            if snapshot.iter().any(|s| s == "POST PlayedItems")
                && snapshot.iter().any(|s| s == "DELETE PlayedItems")
                && snapshot.iter().any(|s| s == "POST FavoriteItems")
                && snapshot.iter().any(|s| s == "POST Sessions/Playing")
                && snapshot.iter().any(|s| s == "DELETE ActiveEncodings")
            {
                break;
            }
            if std::time::Instant::now() >= deadline {
                panic!("missing Jellyfin sync-back calls; observed={snapshot:?}");
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }

        // 3. Indexed Plex scan preserves external subtitles + playback proxies them + scrobble/favorite sync-back
        let plex_calls = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let plex_calls_c = plex_calls.clone();
        let plex_app = Router::new()
            .without_v07_checks()
            .route(
                "/library/sections",
                get(|| async {
                    r#"<MediaContainer><Directory key="1" type="movie" title="Movies"/></MediaContainer>"#
                }),
            )
            .route(
                "/library/sections/1/all",
                get(|| async {
                    r#"<MediaContainer totalSize="1">
                        <Video ratingKey="901" type="movie" title="Plex Film" year="2024" duration="7200000">
                            <Media container="mkv" videoCodec="hevc" width="1920" height="1080">
                                <Part key="/library/parts/10/file.mkv" size="2048000" container="mkv">
                                    <Stream streamType="3" codec="srt" language="English" languageCode="eng" displayTitle="English (External)" key="/library/streams/555"/>
                                </Part>
                            </Media>
                        </Video>
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/metadata/901",
                get(|| async {
                    r#"<MediaContainer>
                        <Video ratingKey="901" type="movie" title="Plex Film">
                            <Media container="mkv">
                                <Part key="/library/parts/10/file.mkv" size="2048000" container="mkv"/>
                            </Media>
                        </Video>
                    </MediaContainer>"#
                }),
            )
            .route(
                "/:/scrobble",
                get({
                    let log = plex_calls_c.clone();
                    move |Query(q): Query<HashMap<String, String>>| {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push(format!(
                                "scrobble:{}",
                                q.get("key").cloned().unwrap_or_default()
                            ));
                            axum::http::StatusCode::OK
                        }
                    }
                }),
            )
            .route(
                "/:/rate",
                put({
                    let log = plex_calls_c.clone();
                    move |Query(q): Query<HashMap<String, String>>| {
                        let log = log.clone();
                        async move {
                            log.lock().unwrap().push(format!(
                                "rate:{}:{}",
                                q.get("key").cloned().unwrap_or_default(),
                                q.get("rating").cloned().unwrap_or_default()
                            ));
                            axum::http::StatusCode::OK
                        }
                    }
                }),
            );
        let plex_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let plex_addr = plex_listener.local_addr().unwrap();
        let plex_server = tokio::spawn(async move {
            let _ = axum::serve(plex_listener, plex_app).await;
        });

        let plex_sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Plex,
                name: "Plex-Sync".into(),
                addresses: vec![format!("http://{plex_addr}")],
                root_path: String::new(),
                credential_ref: Some("plex_k".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(plex_sid, false).await.unwrap();
        let plex_movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let plex_movie = plex_movies
            .iter()
            .find(|m| m.title == "Plex Film")
            .expect("scanned Plex movie");
        let plex_target = core.resolve_playback(plex_movie.id).await.unwrap();
        assert_eq!(
            plex_target.external_subtitles.len(),
            1,
            "Plex indexed playback must register external subtitles"
        );
        assert!(plex_target.external_subtitles[0].uri.contains("/sub/"));

        core.set_item_watched(plex_movie.id, true).await.unwrap();
        core.set_favorite(plex_movie.id, true).await.unwrap();
        let deadline = std::time::Instant::now() + Duration::from_secs(3);
        loop {
            let snapshot = plex_calls.lock().unwrap().clone();
            if snapshot.iter().any(|s| s == "scrobble:901")
                && snapshot.iter().any(|s| s == "rate:901:10")
            {
                break;
            }
            if std::time::Instant::now() >= deadline {
                panic!("missing Plex sync-back calls; observed={snapshot:?}");
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }

        jf_server.abort();
        plex_server.abort();
        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn scan_and_live_sidecar_subtitles_and_profile_versions_stay_consistent() {
        let base = std::env::temp_dir().join(format!(
            "fira_v057_sidecar_and_profile_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let media_dir = base.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        for name in [
            "Movie.mkv",
            "Movie.zh-Hans.forced.srt",
            "Movie2.mkv",
            "Movie2.srt",
            "MovieExtra.srt",
            "Movie.2024.mkv",
            "Movie.2024.zh.srt",
        ] {
            std::fs::write(media_dir.join(name), b"payload").unwrap();
        }

        let core = FiraCore::open(base.join("data"), None).await.unwrap();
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

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap();
        let movie = movies
            .iter()
            .find(|m| m.title.eq_ignore_ascii_case("Movie") && m.year.is_none())
            .expect("Movie.mkv item");

        // Drop a brand-new sibling subtitle AFTER scan to verify live sidecar discovery uses
        // the exact same strict matcher & sibling video disambiguation.
        std::fs::write(media_dir.join("Movie forced.srt"), b"live").unwrap();
        std::fs::write(media_dir.join("Movie.2024.en.srt"), b"other-movie").unwrap();

        let target = core.resolve_playback(movie.id).await.unwrap();
        let mut sub_titles: Vec<String> = target
            .external_subtitles
            .iter()
            .map(|s| s.title.clone())
            .collect();
        sub_titles.sort();
        assert_eq!(
            sub_titles,
            vec!["Movie forced.srt", "Movie.zh-Hans.forced.srt"]
        );

        // Profile filtering consistency across list_item_versions / select_best_version / resolve_playback_for_file_and_profile
        let versions = core.list_item_versions(movie.id).await.unwrap();
        assert_eq!(versions.len(), 1);
        let file_id = versions[0].file_id;

        core.set_manual_metadata_override(
            movie.id,
            ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({ "content_rating": "R" })),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        let kids = core
            .library()
            .create_profile(fira_library::CreateProfileInput {
                name: "Kids".to_string(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".to_string()),
                pin: None,
            })
            .await
            .unwrap();

        let err_ver = core
            .list_item_versions_for_profile(movie.id, kids.id)
            .await
            .unwrap_err();
        assert_eq!(err_ver.code, ErrorCode::PermissionDenied);

        let err_play = core
            .resolve_playback_for_file_and_profile(movie.id, file_id, kids.id)
            .await
            .unwrap_err();
        assert_eq!(err_play.code, ErrorCode::PermissionDenied);

        core.set_active_profile(kids.id).await.unwrap();
        assert_eq!(
            core.list_item_versions(movie.id).await.unwrap_err().code,
            ErrorCode::PermissionDenied
        );
        assert_eq!(
            core.select_best_version(movie.id, true)
                .await
                .unwrap_err()
                .code,
            ErrorCode::PermissionDenied
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn resolve_playback_for_file_and_profile_uses_selected_version_dv_fields() {
        let base = std::env::temp_dir().join(format!(
            "fira_core_dv_versions_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let media_dir = base.join("media");
        let data_dir = base.join("data");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::write(media_dir.join("Film.2025.2160p.P81.mkv"), b"p81").unwrap();
        std::fs::write(media_dir.join("Film.2025.2160p.P5.mp4"), b"p5").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "DV Test".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let shared_nfo = || {
            Some(fira_scanner::ParsedNfo {
                kind: Some(fira_scanner::NfoKind::Movie),
                title: Some("DV MultiVersion".into()),
                year: Some(2025),
                tmdb_id: Some(777_123),
                ..Default::default()
            })
        };
        core.library()
            .ingest_scanned_videos(
                sid,
                vec![
                    fira_scanner::ScannedVideo {
                        path: VfsPath::parse("Film.2025.2160p.P81.mkv").unwrap(),
                        size: 30_000_000_000,
                        mtime_ms: 1_000,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Film.2025.2160p.P81.mkv",
                            None,
                        ),
                        nfo: shared_nfo(),
                        series_nfo: None,
                        season_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 7_200_000,
                            video_codec: Some("hevc".into()),
                            width: Some(3840),
                            height: Some(2160),
                            hdr: HdrFormat::DolbyVision,
                            dv_profile: Some(8),
                            dv_compat_id: Some(1),
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                    fira_scanner::ScannedVideo {
                        path: VfsPath::parse("Film.2025.2160p.P5.mp4").unwrap(),
                        size: 12_000_000_000,
                        mtime_ms: 2_000,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Film.2025.2160p.P5.mp4",
                            None,
                        ),
                        nfo: shared_nfo(),
                        series_nfo: None,
                        season_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mp4".into(),
                            duration_ms: 7_200_000,
                            video_codec: Some("hevc".into()),
                            width: Some(3840),
                            height: Some(2160),
                            hdr: HdrFormat::DolbyVision,
                            dv_profile: Some(5),
                            dv_compat_id: Some(0),
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                ],
            )
            .await
            .unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        assert_eq!(movies.len(), 1);
        let movie_id = movies[0].id;
        let owner = core.get_active_profile().await.unwrap();

        // Primary version is larger P8.1 MKV
        let primary_target = core
            .resolve_playback_for_profile(movie_id, owner.id)
            .await
            .unwrap();
        assert_eq!(primary_target.dolby_vision_profile, Some(8));
        assert_eq!(primary_target.dolby_vision_compat_id, Some(1));

        // Explicit selection of smaller P5 MP4 MUST return P5 (5, 0), NOT primary detail's (8, 1)!
        let versions = core
            .list_item_versions_for_profile(movie_id, owner.id)
            .await
            .unwrap();
        let p5_version = versions
            .iter()
            .find(|v| v.path.ends_with("P5.mp4"))
            .unwrap();
        let p5_target = core
            .resolve_playback_for_file_and_profile(movie_id, p5_version.file_id, owner.id)
            .await
            .unwrap();
        assert_eq!(p5_target.dolby_vision_profile, Some(5));
        assert_eq!(p5_target.dolby_vision_compat_id, Some(0));

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn incremental_rescan_lazily_backfills_v18_dv_profile_and_compat_id() {
        fn mkbox(fourcc: &[u8; 4], body: &[u8]) -> Vec<u8> {
            let mut out = Vec::with_capacity(8 + body.len());
            out.extend_from_slice(&((8 + body.len()) as u32).to_be_bytes());
            out.extend_from_slice(fourcc);
            out.extend_from_slice(body);
            out
        }
        let build_p81_mp4 = || {
            let mut dv_rec = [0u8; 24];
            dv_rec[0] = 1;
            dv_rec[2] = 8 << 1;
            dv_rec[3] = (6 << 3) | 0x05;
            dv_rec[4] = 1 << 4;
            let mut mvhd_body = vec![0u8; 20];
            mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
            mvhd_body[16..20].copy_from_slice(&90_000u32.to_be_bytes());
            let mut tkhd_body = vec![0u8; 84];
            tkhd_body[12..16].copy_from_slice(&1u32.to_be_bytes());
            tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
            tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
            let mut hdlr_v = vec![0u8; 12];
            hdlr_v[8..12].copy_from_slice(b"vide");
            let mut entry_body = vec![0u8; 78];
            entry_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
            entry_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
            entry_body.extend(mkbox(b"dvcC", &dv_rec));
            let mut stsd_body = vec![0u8; 8];
            stsd_body[7] = 1;
            stsd_body.extend(mkbox(b"hev1", &entry_body));
            let minf = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_body)));
            let mut mdia = mkbox(b"hdlr", &hdlr_v);
            mdia.extend(minf);
            let mut trak = mkbox(b"tkhd", &tkhd_body);
            trak.extend(mkbox(b"mdia", &mdia));
            let mut moov = mkbox(b"mvhd", &mvhd_body);
            moov.extend(mkbox(b"trak", &trak));
            let mut out = mkbox(b"ftyp", b"isom\0\0\x02\0isom");
            out.extend(mkbox(b"moov", &moov));
            out
        };

        let base = std::env::temp_dir().join(format!(
            "fira_core_v18_dv_backfill_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let media_dir = base.join("media");
        let data_dir = base.join("data");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::create_dir_all(&data_dir).unwrap();

        let dv_bytes = build_p81_mp4();
        std::fs::write(media_dir.join("Dune.2024.2160p.DV.mp4"), &dv_bytes).unwrap();
        std::fs::write(media_dir.join("Plain.2024.1080p.mkv"), b"not-dv-payload").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "BackfillLocal".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let first = core.scan_source(sid, true).await.unwrap();
        assert_eq!(first.added, 2);

        // Simulate a v0.5.8 (v18) DB upgraded by Migration 19: hdr_type='dolby_vision' with
        // dv_profile = NULL and dv_compat_id = NULL, while file (size, mtime_ms) is unchanged!
        let known_before = core.library().list_known_source_files(sid).await.unwrap();
        let (dv_size, dv_mtime) = known_before["Dune.2024.2160p.DV.mp4"];
        core.library()
            .ingest_scanned_videos(
                sid,
                vec![fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Dune.2024.2160p.DV.mp4").unwrap(),
                    size: dv_size,
                    mtime_ms: dv_mtime,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Dune.2024.2160p.DV.mp4",
                        None,
                    ),
                    nfo: None,
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mp4".into(),
                        duration_ms: 90_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: None,
                        dv_compat_id: None,
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let dune = movies.iter().find(|m| m.title == "Dune").expect("dune");
        let before_detail = core.library().get_media_detail(dune.id).await.unwrap();
        assert_eq!(before_detail.dv_profile, None);
        assert_eq!(before_detail.dv_compat_id, None);

        // One normal incremental scan with probe_headers=true must backfill ONLY the DV file!
        let backfill = core.scan_source(sid, true).await.unwrap();
        assert_eq!(backfill.added, 0);
        assert_eq!(backfill.updated, 1);
        let after_detail = core.library().get_media_detail(dune.id).await.unwrap();
        assert_eq!(after_detail.dv_profile, Some(8));
        assert_eq!(after_detail.dv_compat_id, Some(1));

        // Subsequent incremental scan must skip both files cleanly (0 updates).
        let steady = core.scan_source(sid, true).await.unwrap();
        assert_eq!(steady.added, 0);
        assert_eq!(steady.updated, 0);

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn renegotiate_playback_quality_preserves_active_hls_token_and_origin_on_failure() {
        use axum::extract::{Path as AxumPath, RawQuery};
        use axum::http::{HeaderMap, StatusCode};
        use axum::response::IntoResponse;
        use axum::routing::{delete, get, post};
        use axum::Router;
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Mutex;

        struct MemCreds(Mutex<HashMap<String, String>>);
        impl CredentialStore for MemCreds {
            fn get(&self, key: &str) -> Option<String> {
                self.0.lock().ok()?.get(key).cloned()
            }
            fn set(&self, key: &str, secret: &str) -> Result<()> {
                if let Ok(mut m) = self.0.lock() {
                    m.insert(key.to_string(), secret.to_string());
                }
                Ok(())
            }
            fn delete(&self, key: &str) -> Result<()> {
                if let Ok(mut m) = self.0.lock() {
                    m.remove(key);
                }
                Ok(())
            }
        }

        // Mode: 0 = HLS ok, 1 = HTTP 500 error, 2 = direct-play-only (fails want_transcode && !is_hls)
        let mode = Arc::new(AtomicUsize::new(0));
        let stop_calls = Arc::new(AtomicUsize::new(0));
        let session_counter = Arc::new(AtomicUsize::new(1));

        let mode_pb = Arc::clone(&mode);
        let sc_pb = Arc::clone(&session_counter);
        let stops_del = Arc::clone(&stop_calls);

        let app = Router::new()
            .route(
                "/Items/{id}/PlaybackInfo",
                post(
                    move |AxumPath(id): AxumPath<String>,
                          axum::Json(payload): axum::Json<serde_json::Value>| {
                        let mode = Arc::clone(&mode_pb);
                        let sc = Arc::clone(&sc_pb);
                        async move {
                            match mode.load(Ordering::SeqCst) {
                                1 => (StatusCode::INTERNAL_SERVER_ERROR, "upstream boom")
                                    .into_response(),
                                2 => {
                                    // Returns direct-play only without TranscodingUrl when transcode was requested
                                    let resp = serde_json::json!({
                                        "PlaySessionId": "ps-direct-only",
                                        "MediaSources": [{
                                            "Id": format!("ms-{id}"),
                                            "Container": "mkv",
                                            "Bitrate": 24_000_000u64,
                                            "SupportsDirectPlay": true
                                        }]
                                    });
                                    (StatusCode::OK, axum::Json(resp)).into_response()
                                }
                                _ => {
                                    let sid = sc.fetch_add(1, Ordering::SeqCst);
                                    let max_br = payload
                                        .get("MaxStreamingBitrate")
                                        .and_then(|v| v.as_u64())
                                        .unwrap_or(120_000_000);
                                    let transcoding_url = format!(
                                        "/videos/{id}/master.m3u8?PlaySessionId=ps-{sid}&VideoBitRate={max_br}"
                                    );
                                    let resp = serde_json::json!({
                                        "PlaySessionId": format!("ps-{sid}"),
                                        "MediaSources": [{
                                            "Id": format!("ms-{id}"),
                                            "Container": "mkv",
                                            "Bitrate": 24_000_000u64,
                                            "SupportsDirectPlay": true,
                                            "TranscodingUrl": transcoding_url
                                        }]
                                    });
                                    (StatusCode::OK, axum::Json(resp)).into_response()
                                }
                            }
                        }
                    },
                ),
            )
            .route(
                "/videos/{id}/master.m3u8",
                get(|_q: RawQuery| async {
                    let m3u8 = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n";
                    (
                        StatusCode::OK,
                        [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        m3u8,
                    )
                }),
            )
            .route(
                "/videos/{id}/seg0.ts",
                get(|| async { (StatusCode::OK, b"LIVE_HLS_SEGMENT".as_slice()) }),
            )
            .route(
                "/Videos/{id}/stream",
                get(|| async { (StatusCode::OK, b"DIRECT_PLAY".as_slice()) }),
            )
            .route(
                "/Videos/ActiveEncodings",
                delete(move |_headers: HeaderMap| {
                    let stops = Arc::clone(&stops_del);
                    async move {
                        stops.fetch_add(1, Ordering::SeqCst);
                        StatusCode::NO_CONTENT
                    }
                }),
            )
            .route("/Sessions/Playing", post(|| async { StatusCode::NO_CONTENT }))
            .route(
                "/Sessions/Playing/Stopped",
                post(|| async { StatusCode::NO_CONTENT }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let data_dir = std::env::temp_dir().join(format!(
            "fira_reneg_preserve_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&data_dir);
        let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
        creds.set("cred-jf-reneg", "tok-reneg").unwrap();
        let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

        let src_id = core
            .add_source(SourceConfig {
                id: None,
                name: "Mock JF Reneg".into(),
                kind: SourceKind::Jellyfin,
                addresses: vec![format!("http://{addr}")],
                root_path: "/".into(),
                credential_ref: Some("cred-jf-reneg".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        core.library()
            .ingest_server_entries(
                src_id,
                vec![fira_library::ServerMediaEntry {
                    uid: "tmdb:movie:9099".into(),
                    kind: MediaKind::Movie,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Reneg Test".into(),
                    original_title: None,
                    year: Some(2025),
                    overview: None,
                    rating: None,
                    duration_ms: 100_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("4K".into()),
                    hdr_badge: None,
                    video_codec: Some("HEVC".into()),
                    external_id: "item-reneg".into(),
                    container: "mkv".into(),
                    size_bytes: 100_000_000,
                    streams: Vec::new(),
                    played: None,
                    playback_position_ms: None,
                    last_played_at_ms: None,
                    is_favorite: None,
                }],
            )
            .await
            .unwrap();

        let movie = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()
            .remove(0);
        let initial = core.resolve_playback(movie.id).await.unwrap();

        // 1. Establish active HLS transcode session (720p)
        let hls_720 = core
            .renegotiate_playback_quality(PlaybackQualityRequest {
                uri: initial.uri.clone(),
                max_bitrate_bps: Some(4_000_000),
                max_height: Some(720),
            })
            .await
            .unwrap();
        assert_eq!(hls_720.delivery_mode, "hls_transcode");
        assert!(core.proxy().is_token_live(&hls_720.uri));

        // 2. Fail next renegotiation with upstream HTTP 500 -> old HLS token, server session,
        //    and playback_streams TranscodeOrigin MUST remain intact!
        mode.store(1, Ordering::SeqCst);
        assert!(core
            .renegotiate_playback_quality(PlaybackQualityRequest {
                uri: hls_720.uri.clone(),
                max_bitrate_bps: Some(8_000_000),
                max_height: Some(1080),
            })
            .await
            .is_err());
        assert_eq!(stop_calls.load(Ordering::SeqCst), 0);
        assert!(core.proxy().is_token_live(&hls_720.uri));
        assert_eq!(
            reqwest::get(&hls_720.uri).await.unwrap().status(),
            StatusCode::OK
        );
        assert!(core.get_playback_stream_info(&hls_720.uri).transcodable);

        // 3. Fail next renegotiation via `want_transcode && !is_hls` -> old HLS token & origin STILL intact!
        mode.store(2, Ordering::SeqCst);
        let err = core
            .renegotiate_playback_quality(PlaybackQualityRequest {
                uri: hls_720.uri.clone(),
                max_bitrate_bps: Some(8_000_000),
                max_height: Some(1080),
            })
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::Unsupported);
        assert_eq!(stop_calls.load(Ordering::SeqCst), 0);
        assert!(core.proxy().is_token_live(&hls_720.uri));
        assert!(core.get_playback_stream_info(&hls_720.uri).transcodable);

        // 4. Restore server to succeed -> retry on the STILL-preserved old URI succeeds AND THEN
        //    stops the old transcode session and releases the old proxy token!
        mode.store(0, Ordering::SeqCst);
        let hls_1080 = core
            .renegotiate_playback_quality(PlaybackQualityRequest {
                uri: hls_720.uri.clone(),
                max_bitrate_bps: Some(8_000_000),
                max_height: Some(1080),
            })
            .await
            .unwrap();
        assert_ne!(hls_1080.uri, hls_720.uri);
        assert!(core.proxy().is_token_live(&hls_1080.uri));
        assert!(!core.proxy().is_token_live(&hls_720.uri));
        assert_eq!(stop_calls.load(Ordering::SeqCst), 1);

        server_task.abort();
        let _ = std::fs::remove_dir_all(&data_dir);
    }

    #[tokio::test]
    async fn resolve_playback_for_profile_blocks_private_nsfw_and_preserves_allowed_dv_on_offline_fallback(
    ) {
        let base = std::env::temp_dir().join(format!(
            "fira_core_nsfw_offline_dv_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let nsfw_dir = base.join("nsfw");
        let blocked_dir = base.join("blocked");
        let allowed_dir = base.join("allowed");
        let data_dir = base.join("data");
        std::fs::create_dir_all(&nsfw_dir).unwrap();
        std::fs::create_dir_all(&blocked_dir).unwrap();
        std::fs::create_dir_all(&allowed_dir).unwrap();
        std::fs::create_dir_all(&data_dir).unwrap();
        std::fs::write(nsfw_dir.join("Secret.2025.mp4"), b"nsfw").unwrap();
        std::fs::write(blocked_dir.join("Movie.2025.2160p.P5.mp4"), b"p5").unwrap();
        std::fs::write(allowed_dir.join("Movie.2025.1080p.P81.mkv"), b"p81").unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let owner = core.get_active_profile().await.unwrap();
        let kids = core
            .library()
            .create_profile(fira_library::CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();
        let r_profile = core
            .library()
            .create_profile(fira_library::CreateProfileInput {
                name: "RProfile".into(),
                avatar_color: None,
                is_kids: false,
                max_rating: Some("R".into()),
                pin: None,
            })
            .await
            .unwrap();

        let mut nsfw_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NSFW".into(),
            addresses: vec![nsfw_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        nsfw_cfg.set_is_nsfw(true);
        let sid_nsfw = core.add_source(nsfw_cfg).await.unwrap();
        core.scan_source(sid_nsfw, false).await.unwrap();
        let nsfw_item = core
            .library()
            .list_nsfw_media(fira_library::NsfwLibraryFilter::default())
            .await
            .unwrap()
            .remove(0);

        // Kids & R-limited profiles MUST receive PermissionDenied from resolve_playback_for_profile!
        for pid in [kids.id, r_profile.id] {
            let err = core
                .resolve_playback_for_profile(nsfw_item.summary.id, pid)
                .await
                .unwrap_err();
            assert_eq!(err.code, ErrorCode::PermissionDenied);
        }
        assert!(core
            .resolve_playback_for_profile(nsfw_item.summary.id, owner.id)
            .await
            .is_ok());

        // Multi-version blocked source (P5) + allowed source (P8.1) + offline cache without file_id
        let sid_blocked = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Blocked".into(),
                addresses: vec![blocked_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let sid_allowed = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Allowed".into(),
                addresses: vec![allowed_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.library()
            .set_profile_blocked_sources(kids.id, vec![sid_blocked.0])
            .await
            .unwrap();

        let shared_nfo = || {
            Some(fira_scanner::ParsedNfo {
                kind: Some(fira_scanner::NfoKind::Movie),
                title: Some("OfflineDvFallback".into()),
                year: Some(2025),
                tmdb_id: Some(888_456),
                ..Default::default()
            })
        };
        core.library()
            .ingest_scanned_videos(
                sid_blocked,
                vec![fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Movie.2025.2160p.P5.mp4").unwrap(),
                    size: 30_000_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Movie.2025.2160p.P5.mp4",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mp4".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(5),
                        dv_compat_id: Some(0),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();
        core.library()
            .ingest_scanned_videos(
                sid_allowed,
                vec![fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Movie.2025.1080p.P81.mkv").unwrap(),
                    size: 8_000_000_000,
                    mtime_ms: 101,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Movie.2025.1080p.P81.mkv",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(1920),
                        height: Some(1080),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(8),
                        dv_compat_id: Some(1),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();

        let mv = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()
            .into_iter()
            .find(|m| m.title == "OfflineDvFallback")
            .expect("mv");
        let kids_target = core
            .resolve_playback_for_profile(mv.id, kids.id)
            .await
            .unwrap();
        assert_eq!(kids_target.dolby_vision_profile, Some(8));
        assert_eq!(kids_target.dolby_vision_compat_id, Some(1));
        assert!(kids_target.uri.contains("P81.mkv"));

        let _ = std::fs::remove_dir_all(&base);
    }
}
