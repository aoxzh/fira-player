// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）核心装配层。

pub mod batch_actions;
pub mod bluray;
pub mod bookmarks;
pub mod cast;
pub mod cast_service;
pub mod connect;
pub mod connect_service;
pub mod custom_libraries;
pub mod direct_mode;
pub mod discover;
pub mod discovery;
pub mod enrich;
pub mod enrich_service;
pub mod iptv;
pub mod kazumi;
pub mod lan_push;
pub mod lan_sync;
pub mod library_service;
pub mod local_discovery;
pub mod media_server;
pub mod network;
pub mod nsfw_plugin;
pub mod offline;
pub mod offline_service;
pub mod playback_diagnostics;
pub mod playback_service;
pub mod plugin_service;
pub mod plugins;
pub mod profile_service;
pub mod rpc_registry;
pub mod scan_service;
pub mod scrobbler;
pub mod source_browse;
pub mod source_diagnose;
pub mod source_service;
pub mod speed_test;
pub mod ssrf;
pub mod stats_rpc;
pub mod stream_proxy;
pub mod subtitles_danmaku;
pub mod sync_engine;
pub mod sync_service;
pub mod tmm_nfo;
pub mod video_playlist;
pub mod yt_download;

#[cfg(test)]
mod core_tests;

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
    PersonSearchItem, ProfileWatchProgress, SaveProfileProgressInput, SmartCollectionRules,
    SourceRecord, UpdateProfileInput, UserProfile, VideoBookmark, ViewingStats, WatchedStateFilter,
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
pub use enrich_service::EnrichProgressSnapshot;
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
pub(crate) use playback_service::{
    is_strm_path, parse_strm_target, PlaybackStreamRecord, TranscodeOrigin,
};
pub use playback_service::{
    DeliveryContext, DeliveryContextOrigin, PlaybackQualityRequest, PlaybackStreamInfo,
};
pub use plugins::{
    parse_glsl_metadata, GalleryPluginView, InstalledPluginInfo, InstalledShaderFile,
    InstalledShaderPack, PluginSettingFieldView, PluginSettingsSnapshot,
    CMD_PLUGIN_INSTALL_BUILTIN_PREFIX, CMD_PLUGIN_NSFW_SECRETS_SET,
    CMD_PLUGIN_PROCESS_GRANT_PREFIX, CMD_PLUGIN_SETTINGS_SET_PREFIX,
    CMD_PLUGIN_SHADER_INSTALL_PREFIX, CMD_RESULT_PLUGIN_PREFIX, QUERY_PLUGIN_GALLERY_PREFIX,
    QUERY_PLUGIN_NSFW_SECRETS_GET, QUERY_PLUGIN_SETTINGS_GET_PREFIX,
    QUERY_PLUGIN_SHADER_PACKS_PREFIX,
};
pub use rpc_registry::{
    LibraryCommand, LibraryQuery, OfflineCommand, OfflineQuery, PlaybackCommand, PlaybackQuery,
    RpcCommand, RpcEnvelope, RpcErrorCode, RpcErrorDto, RpcQuery, RpcResultQuery,
    CMD_OFFLINE_RECONCILE_NETWORK, QUERY_LIBRARY_SEARCH_PERSONS_PREFIX,
    QUERY_PLAYBACK_DELIVERY_CONTEXT_PREFIX, RPC_SCHEMA_VERSION,
};
pub(crate) use scan_service::scan_selected_paths_with_report;
pub use scan_service::{FullScanStats, RescanAllReport, ScanProgressSnapshot};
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
pub(crate) use source_service::{is_media_server, join_local_path, validate_source_addresses};
pub use speed_test::{
    SourceSpeedTestReport, DEFAULT_SPEED_TEST_SAMPLE_BYTES, MAX_SPEED_TEST_SAMPLE_BYTES,
};
pub use stream_proxy::{
    DiskBlockCache, DiskCacheClearReport, DiskCacheConfigPatch, DiskCacheConfigSnapshot,
    DiskCacheStatsSnapshot, LoopbackStreamProxy, CMD_PLAYBACK_CACHE_CLEAR,
    CMD_PLAYBACK_CACHE_SET_CONFIG, CMD_PLAYBACK_CACHE_SET_METERED, CMD_RESULT_PLAYBACK_CACHE_CLEAR,
    CMD_RESULT_PLAYBACK_CACHE_CLEAR_PREFIX, DEFAULT_CACHE_MAX_BYTES, DEFAULT_CACHE_MAX_GB,
    DEFAULT_CELLULAR_CAP_BYTES, DEFAULT_CELLULAR_CAP_MB, DISK_BLOCK_SIZE, MAX_CACHE_MAX_BYTES,
    MAX_CELLULAR_CAP_BYTES, MIN_CACHE_MAX_BYTES, QUERY_PLAYBACK_CACHE_CONFIG,
    QUERY_PLAYBACK_CACHE_STATS, QUOTA_OPTIONS_GB, SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB,
    SETTING_PLAYBACK_CACHE_ENABLED, SETTING_PLAYBACK_CACHE_MAX_GB,
};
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
pub use yt_download::{
    build_quality_presets, build_ytdlp_download_args, is_allowed_ytdlp_release_host,
    is_yt_download_platform_supported, official_ytdlp_asset_name, parse_sha256_sums_entry,
    parse_ytdlp_final_path_line, parse_ytdlp_probe_json, parse_ytdlp_progress_line,
    reconcile_interrupted_tasks_in_place, resolve_preset_format_selector,
    validate_cookies_from_browser, validate_custom_binary_path, validate_custom_output_dir,
    validate_format_selector, validate_subtitle_lang, validate_subtitle_langs_csv,
    validate_yt_video_url, ParsedYtProgressLine, YtDlpEnvironmentStatus, YtDownloadConfig,
    YtDownloadStatus, YtDownloadTask, YtFormatOption, YtProbeInfo, YtQualityPreset,
    YtSubtitleTrack, CMD_RESULT_YT_DOWNLOAD_PREFIX, CMD_YT_DOWNLOAD_CANCEL, CMD_YT_DOWNLOAD_CONFIG,
    CMD_YT_DOWNLOAD_ENQUEUE, CMD_YT_DOWNLOAD_INSTALL_BINARY, CMD_YT_DOWNLOAD_PROBE,
    CMD_YT_DOWNLOAD_REMOVE, CMD_YT_DOWNLOAD_RETRY, MAX_CONCURRENT_YT_DOWNLOADS,
    OFFICIAL_YT_DOWNLOAD_PLUGIN_ID, QUERY_YT_DOWNLOAD_LIST, QUERY_YT_DOWNLOAD_STATUS,
    SETTING_YT_DOWNLOAD_BINARY_PATH, SETTING_YT_DOWNLOAD_COOKIES_BROWSER,
    SETTING_YT_DOWNLOAD_DEFAULT_FORMAT, SETTING_YT_DOWNLOAD_EMBED_SUBS,
    SETTING_YT_DOWNLOAD_ENABLED, SETTING_YT_DOWNLOAD_FFMPEG_PATH, SETTING_YT_DOWNLOAD_OUTPUT_DIR,
    SETTING_YT_DOWNLOAD_SUB_LANGS,
};

use fira_types::*;
use fira_vfs::{FailoverNotFoundPolicy, Vfs};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, OnceLock, RwLock};
use std::time::Duration;
use tokio::sync::broadcast;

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

pub(crate) fn current_unix_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub(crate) fn extract_progress_label(path: &str) -> String {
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

pub(crate) type PolicyVfsCache =
    Arc<RwLock<HashMap<(SourceId, FailoverNotFoundPolicy), Arc<dyn Vfs>>>>;

pub(crate) type DirectTrickplayCache =
    Arc<RwLock<HashMap<(SourceId, String), Option<Arc<subtitles_danmaku::DirectTrickplayData>>>>>;

/// Fira 核心服务实例（由 FFI 桥接层或 `fira-node` 持有）。
#[derive(Clone)]
pub struct FiraCore {
    pub(crate) data_dir: PathBuf,
    pub(crate) library: Library,
    pub(crate) proxy: LoopbackStreamProxy,
    pub(crate) events: broadcast::Sender<CoreEvent>,
    pub(crate) enrich_progress: broadcast::Sender<EnrichProgressSnapshot>,
    pub(crate) scan_progress_state: Arc<RwLock<Option<ScanProgressSnapshot>>>,
    pub(crate) enrich_progress_state: Arc<RwLock<Option<EnrichProgressSnapshot>>>,
    pub(crate) scan_batch_context: Arc<RwLock<Option<(u32, u32)>>>,
    pub(crate) vfs_cache: PolicyVfsCache,
    pub(crate) credentials: Option<Arc<dyn CredentialStore>>,
    pub(crate) network_env: Arc<RwLock<NetworkEnvironment>>,
    pub(crate) network_away: Arc<AtomicBool>,
    pub(crate) connect: Arc<connect::ConnectHub>,
    pub(crate) lan_sync: Arc<lan_sync::LanSyncManager>,
    pub(crate) cast: Arc<cast::CastHub>,
    pub(crate) lan_push: Arc<lan_push::LanPushManager>,
    pub(crate) offline: Arc<offline::OfflineHub>,
    pub(crate) yt_download: Arc<yt_download::YtDownloadHub>,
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
    pub(crate) active_scans: Arc<RwLock<HashMap<SourceId, Arc<AtomicBool>>>>,
    pub(crate) enrich_cancel: Arc<AtomicBool>,
    pub(crate) distribution_channel: Arc<RwLock<DistributionChannel>>,
    pub(crate) bangumi_episode_cache: Arc<RwLock<HashMap<u64, Vec<fira_enrich::BangumiEpisode>>>>,
    pub(crate) playback_streams: Arc<RwLock<HashMap<String, PlaybackStreamRecord>>>,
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
        let proxy =
            LoopbackStreamProxy::start_with_cache_dir(data_dir.join("playback_cache")).await?;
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
        let yt_download_hub = Arc::new(yt_download::YtDownloadHub::open(&data_dir));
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
            yt_download: yt_download_hub,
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
        // 从 SQLite 恢复持久化磁盘块缓存设置与计费网络状态。
        core.hydrate_disk_cache_settings().await;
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

    /// 读取应用设置，并经 [`rpc_registry`] 透明分发 `__fira_query__:*` / `__fira_cmd_result__:*` 内部通道。
    pub async fn get_setting(&self, key: String) -> Result<Option<String>> {
        if let Some(query) = rpc_registry::RpcQuery::parse(&key)? {
            return self.execute_rpc_query(query).await;
        }
        self.library.get_setting(key).await
    }

    /// 写入应用设置，并经 [`rpc_registry`] 透明路由 `__fira_cmd__:*` 维护命令。
    pub async fn set_setting(&self, key: String, value: String) -> Result<()> {
        if let Some(command) = rpc_registry::RpcCommand::parse(&key, &value)? {
            return self.execute_rpc_command(command).await;
        }
        let is_offline_net_key = key == SETTING_OFFLINE_WIFI_ONLY || key == SETTING_NETWORK_METERED;
        let is_cache_key = key == SETTING_PLAYBACK_CACHE_ENABLED
            || key == SETTING_PLAYBACK_CACHE_MAX_GB
            || key == SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB;
        let is_metered_key = key == SETTING_NETWORK_METERED;
        self.library.set_setting(key.clone(), value.clone()).await?;
        if is_cache_key {
            self.sync_disk_cache_setting(&key, &value).await;
        }
        if is_metered_key {
            self.sync_proxy_metered_from_env_and_setting().await;
        }
        if is_offline_net_key {
            self.reconcile_offline_downloads_for_network().await;
        }
        Ok(())
    }

    async fn hydrate_disk_cache_settings(&self) {
        let enabled = self
            .library
            .get_setting(SETTING_PLAYBACK_CACHE_ENABLED.to_string())
            .await
            .ok()
            .flatten()
            .map(|v| parse_bool_setting(&v, true))
            .unwrap_or(true);
        let max_gb = self
            .library
            .get_setting(SETTING_PLAYBACK_CACHE_MAX_GB.to_string())
            .await
            .ok()
            .flatten()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .unwrap_or(DEFAULT_CACHE_MAX_GB);
        let cellular_cap_mb = self
            .library
            .get_setting(SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB.to_string())
            .await
            .ok()
            .flatten()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .unwrap_or(DEFAULT_CELLULAR_CAP_MB);
        let metered = self
            .library
            .get_setting(SETTING_NETWORK_METERED.to_string())
            .await
            .ok()
            .flatten()
            .map(|v| parse_bool_setting(&v, false))
            .unwrap_or(false);
        let patch = DiskCacheConfigPatch {
            enabled: Some(enabled),
            max_gb: Some(max_gb),
            max_bytes: None,
            cellular_cap_mb: Some(cellular_cap_mb),
            cellular_cap_bytes: None,
            metered_active: Some(metered),
            reset_metered_counters: None,
        };
        let _ = self.proxy.apply_disk_cache_config(&patch).await;
    }

    async fn sync_disk_cache_setting(&self, key: &str, value: &str) {
        let patch = match key {
            SETTING_PLAYBACK_CACHE_ENABLED => DiskCacheConfigPatch {
                enabled: Some(parse_bool_setting(value, true)),
                ..Default::default()
            },
            SETTING_PLAYBACK_CACHE_MAX_GB => {
                let Some(max_gb) = value.trim().parse::<u64>().ok() else {
                    return;
                };
                DiskCacheConfigPatch {
                    max_gb: Some(max_gb),
                    ..Default::default()
                }
            }
            SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB => {
                let Some(mb) = value.trim().parse::<u64>().ok() else {
                    return;
                };
                DiskCacheConfigPatch {
                    cellular_cap_mb: Some(mb),
                    ..Default::default()
                }
            }
            _ => return,
        };
        let _ = self.proxy.apply_disk_cache_config(&patch).await;
    }
}

fn parse_bool_setting(raw: &str, default_val: bool) -> bool {
    let trimmed = raw.trim();
    if trimmed.eq_ignore_ascii_case("true") || trimmed == "1" {
        true
    } else if trimmed.eq_ignore_ascii_case("false") || trimmed == "0" {
        false
    } else {
        default_val
    }
}
