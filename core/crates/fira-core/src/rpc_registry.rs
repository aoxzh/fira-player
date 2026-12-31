// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Centralized typed RPC registry for zero-FRB `__fira_query__:*`, `__fira_cmd__:*`,
//! and `__fira_cmd_result__:*` channels.
//!
//! `FiraCore::get_setting` and `FiraCore::set_setting` act as thin backward-compatible
//! string shims that parse incoming keys/payloads into strongly typed domain enums
//! (`PlaybackQuery`, `PlaybackCommand`, `OfflineQuery`, `OfflineCommand`, `LibraryQuery`,
//! `LibraryCommand`, etc.) and dispatch through [`FiraCore::execute_rpc_query`] and
//! [`FiraCore::execute_rpc_command`].

use crate::{
    batch_actions, cast, custom_libraries, lan_push, lan_sync, offline, playback_diagnostics,
    plugins, scrobbler, source_diagnose, stats_rpc, stream_proxy, subtitles_danmaku, sync_engine,
    video_playlist, yt_download, DiskCacheConfigPatch, FiraCore, PlaybackQualityRequest,
    CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX, CMD_PURGE_ORPHANS, CMD_RESCAN_ALL_SOURCES,
    CMD_RESCAN_SOURCE, CMD_RESET_ALL_DATA, CMD_RESULT_PURGE_ORPHANS, CMD_RESULT_RESCAN_ALL_SOURCES,
    CMD_RESULT_RESCAN_SOURCE, CMD_SCAN_CANCEL, QUERY_MEDIA_EXTERNAL_IDS_PREFIX,
    QUERY_MEDIA_OVERLAY_PREFIX, QUERY_PLAYBACK_INFO_PREFIX, QUERY_PLAYBACK_RENEGOTIATE_PREFIX,
    QUERY_PROFILE_BLOCKED_SOURCES_PREFIX, SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB,
    SETTING_PLAYBACK_CACHE_ENABLED, SETTING_PLAYBACK_CACHE_MAX_GB,
};
use fira_types::{ErrorCode, FiraError, MediaItemId, Result, SourceId};
use serde::{Deserialize, Serialize};

/// Current schema version for versioned RPC envelopes and typed payload DTOs.
pub const RPC_SCHEMA_VERSION: u32 = 1;

/// Common prefix for all read-only zero-FRB query keys.
pub const RPC_QUERY_PREFIX: &str = "__fira_query__:";

/// Common prefix for all mutating zero-FRB command keys.
pub const RPC_CMD_PREFIX: &str = "__fira_cmd__:";

/// Common prefix for all zero-FRB command result keys.
pub const RPC_CMD_RESULT_PREFIX: &str = "__fira_cmd_result__:";

/// Zero-FRB query prefix returning explicit [`crate::DeliveryContext`] JSON for a playback URI.
pub const QUERY_PLAYBACK_DELIVERY_CONTEXT_PREFIX: &str =
    "__fira_query__:playback:delivery_context:";

/// Zero-FRB query prefix returning matching persons JSON (`__fira_query__:library:search_persons:<json>`).
pub const QUERY_LIBRARY_SEARCH_PERSONS_PREFIX: &str = "__fira_query__:library:search_persons:";

/// Zero-FRB command triggering network-aware offline download queue reconciliation.
pub const CMD_OFFLINE_RECONCILE_NETWORK: &str = "__fira_cmd__:offline:reconcile_network";

#[derive(Debug, Deserialize)]
struct SearchPersonsRequestDto {
    query: String,
    #[serde(default)]
    limit: Option<usize>,
    #[serde(default)]
    profile_id: Option<i64>,
}

#[derive(Debug, Deserialize)]
struct CacheClearRequestDto {
    #[serde(default)]
    req_id: Option<String>,
    #[serde(default)]
    include_pinned: bool,
}

#[derive(Debug, Deserialize)]
struct CacheSetMeteredRequestDto {
    metered: bool,
    #[serde(default)]
    reset_counters: bool,
}

const fn default_rpc_schema_version() -> u32 {
    RPC_SCHEMA_VERSION
}

/// Structured error codes produced by the typed RPC registry.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RpcErrorCode {
    /// Key does not match a valid `__fira_query__:`, `__fira_cmd__:`, or `__fira_cmd_result__:` route.
    InvalidKey,
    /// Query suffix or command value failed typed parsing/validation.
    InvalidPayload,
    /// Top-level RPC domain namespace is unrecognized.
    UnknownNamespace,
    /// Operation within a known namespace is unrecognized.
    UnknownOperation,
    /// Target entity or command result was not found.
    NotFound,
    /// Caller lacks permission (e.g. profile content-rating or private-vault gate).
    PermissionDenied,
    /// Operation is unsupported for the requested resource or platform.
    Unsupported,
    /// Unexpected internal or serialization failure.
    Internal,
}

impl RpcErrorCode {
    /// Stable snake_case string representation for diagnostics and wire envelopes.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::InvalidKey => "invalid_key",
            Self::InvalidPayload => "invalid_payload",
            Self::UnknownNamespace => "unknown_namespace",
            Self::UnknownOperation => "unknown_operation",
            Self::NotFound => "not_found",
            Self::PermissionDenied => "permission_denied",
            Self::Unsupported => "unsupported",
            Self::Internal => "internal",
        }
    }

    /// Convert this structured RPC error code + message into a core [`FiraError`].
    pub fn into_fira_error(self, message: impl Into<String>) -> FiraError {
        let code = match self {
            Self::InvalidKey | Self::InvalidPayload => ErrorCode::InvalidArgument,
            Self::UnknownNamespace | Self::UnknownOperation | Self::Unsupported => {
                ErrorCode::Unsupported
            }
            Self::NotFound => ErrorCode::NotFound,
            Self::PermissionDenied => ErrorCode::PermissionDenied,
            Self::Internal => ErrorCode::Internal,
        };
        FiraError::new(code, message)
    }
}

impl From<&FiraError> for RpcErrorCode {
    fn from(err: &FiraError) -> Self {
        match err.code {
            ErrorCode::InvalidArgument => Self::InvalidPayload,
            ErrorCode::NotFound => Self::NotFound,
            ErrorCode::PermissionDenied | ErrorCode::Auth => Self::PermissionDenied,
            ErrorCode::Unsupported | ErrorCode::NotImplemented => Self::Unsupported,
            _ => Self::Internal,
        }
    }
}

/// Structured error body embedded inside [`RpcEnvelope`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RpcErrorDto {
    /// Machine-readable RPC error classification.
    pub code: RpcErrorCode,
    /// Human/developer diagnostic message.
    pub message: String,
}

impl RpcErrorDto {
    /// Construct a new structured RPC error DTO.
    pub fn new(code: RpcErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// Convert into [`FiraError`] for compatibility with `get_setting`/`set_setting`.
    pub fn into_fira_error(self) -> FiraError {
        self.code.into_fira_error(self.message)
    }
}

/// Unified versioned response envelope for typed RPC consumers.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RpcEnvelope<T> {
    /// Schema version (defaults to [`RPC_SCHEMA_VERSION`]).
    #[serde(default = "default_rpc_schema_version")]
    pub version: u32,
    /// Whether the RPC succeeded.
    pub ok: bool,
    /// Typed response payload when `ok == true`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<T>,
    /// Structured error payload when `ok == false`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<RpcErrorDto>,
}

impl<T> RpcEnvelope<T> {
    /// Build a successful versioned envelope.
    pub fn ok(data: T) -> Self {
        Self {
            version: RPC_SCHEMA_VERSION,
            ok: true,
            data: Some(data),
            error: None,
        }
    }

    /// Build a failure versioned envelope with a structured [`RpcErrorCode`].
    pub fn err(code: RpcErrorCode, message: impl Into<String>) -> Self {
        Self {
            version: RPC_SCHEMA_VERSION,
            ok: false,
            data: None,
            error: Some(RpcErrorDto::new(code, message)),
        }
    }

    /// Wrap a core [`Result<T>`] into a versioned envelope.
    pub fn from_fira_result(res: Result<T>) -> Self {
        match res {
            Ok(data) => Self::ok(data),
            Err(err) => Self::err(RpcErrorCode::from(&err), err.message),
        }
    }
}

/// Versioned request DTO for `__fira_cmd__:playback:stop_session`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlaybackStopSessionDto {
    /// Optional schema version (defaults to `1`).
    #[serde(default = "default_rpc_schema_version")]
    pub version: u32,
    /// Loopback or direct stream URI to stop.
    #[serde(default)]
    pub uri: String,
    /// Optional last playback position in milliseconds.
    #[serde(default)]
    pub position_ms: Option<u64>,
}

/// Versioned request DTO for `__fira_cmd__:scan:cancel`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScanCancelDto {
    /// Optional schema version (defaults to `1`).
    #[serde(default = "default_rpc_schema_version")]
    pub version: u32,
    /// Target source ID to cancel; `None` cancels all active scans.
    #[serde(default)]
    pub source_id: Option<i64>,
}

/// Versioned request DTO for `__fira_cmd__:profile:set_blocked_sources:*`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProfileBlockedSourcesDto {
    /// Optional schema version (defaults to `1`).
    #[serde(default = "default_rpc_schema_version")]
    pub version: u32,
    /// Target family profile ID.
    pub profile_id: i64,
    /// Blocked media source IDs for this profile.
    #[serde(default)]
    pub blocked_source_ids: Vec<i64>,
}

/// Versioned response DTO for `__fira_query__:media:external_ids:<id>`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaExternalIdsDto {
    /// TMDB ID when matched.
    pub tmdb_id: Option<i64>,
    /// IMDB ID when matched.
    pub imdb_id: Option<String>,
    /// Bangumi subject ID when matched.
    pub bangumi_id: Option<i64>,
    /// TVDB ID placeholder for cross-client schema parity.
    pub tvdb_id: Option<i64>,
}

/// Typed read-only queries in the `playback` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PlaybackQuery {
    /// Live loopback proxy diagnostics snapshot (`__fira_query__:playback:proxy_stats:<optional_uri>`).
    ProxyStats {
        /// Optional stream URI/token filter.
        uri: Option<String>,
    },
    /// Playback stream info lookup (`__fira_query__:playback:info:<uri>`).
    StreamInfo {
        /// Target playback URI.
        uri: String,
    },
    /// Explicit delivery context lookup (`__fira_query__:playback:delivery_context:<uri>`).
    DeliveryContext {
        /// Target playback URI.
        uri: String,
    },
    /// Server-side transcode/quality renegotiation (`__fira_query__:playback:renegotiate:<json>`).
    RenegotiateQuality(PlaybackQualityRequest),
    /// Live L1 + L2 persistent disk block cache stats (`__fira_query__:playback:cache_stats`).
    CacheStats,
    /// Persistent disk block cache configuration (`__fira_query__:playback:cache_config`).
    CacheConfig,
}

/// Typed mutating commands in the `playback` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PlaybackCommand {
    /// Release a loopback proxy token (`__fira_cmd__:playback:release_token`).
    ReleaseToken {
        /// Loopback proxy URL or hex token.
        uri_or_token: String,
    },
    /// Stop an active playback/transcode session (`__fira_cmd__:playback:stop_session`).
    StopSession {
        /// Active stream URI.
        uri: String,
        /// Optional playback position in milliseconds.
        position_ms: Option<u64>,
    },
    /// Patch persistent disk cache config and persist SQLite keys (`__fira_cmd__:playback:cache_set_config`).
    CacheSetConfig {
        /// Partial cache configuration patch.
        patch: DiskCacheConfigPatch,
    },
    /// Clear RAM and disk playback caches (`__fira_cmd__:playback:cache_clear`).
    CacheClear {
        /// Optional request identifier for result lookup suffix.
        req_id: Option<String>,
        /// Whether to remove actively pinned stream directories too.
        include_pinned: bool,
    },
    /// Toggle metered/cellular prefetch budgeting (`__fira_cmd__:playback:cache_set_metered`).
    CacheSetMetered {
        /// Whether metered mode is active.
        metered: bool,
        /// Whether to reset metered byte counters.
        reset_counters: bool,
    },
}

/// Typed read-only queries in the `offline` & `network` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OfflineQuery {
    /// Enqueue a specific file version for offline download (`__fira_query__:offline:enqueue_for_file:<json>`).
    EnqueueForFile {
        /// Full raw query key delegated to offline handler.
        raw_key: String,
    },
    /// Query offline storage usage & quota (`__fira_query__:offline:storage`).
    Storage,
    /// Update/query network environment (`__fira_query__:network:set_environment:<json>`).
    SetNetworkEnvironment {
        /// Full raw query key delegated to offline/network handler.
        raw_key: String,
    },
}

/// Typed mutating commands in the `offline` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum OfflineCommand {
    /// Re-evaluate queued/active offline downloads against current network constraints.
    ReconcileNetwork,
}

/// Typed read-only queries in the `library` / `media` / `custom_libraries` / `bookmarks` / `stats` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LibraryQuery {
    /// Query external IDs for a media item (`__fira_query__:media:external_ids:<id>`).
    MediaExternalIds {
        /// Target media item ID.
        item_id: i64,
    },
    /// Query rich overlay JSON + NSFW flag (`__fira_query__:media:overlay:<id>`).
    MediaOverlay {
        /// Target media item ID.
        item_id: i64,
    },
    /// Query filtered library items (`__fira_query__:library:items_filtered:<json>`).
    ItemsFiltered {
        /// Full raw query key.
        raw_key: String,
    },
    /// Search multiple persons (`__fira_query__:library:search_persons:<json>`).
    SearchPersons {
        /// Search query text.
        query: String,
        /// Optional max result count (default `12`, clamped to `1..=50`).
        limit: Option<usize>,
        /// Optional profile ID override (defaults to active profile).
        profile_id: Option<i64>,
    },
    /// Query custom libraries (`list`, `items`, `genres`).
    CustomLibraries {
        /// Full raw query key.
        raw_key: String,
    },
    /// Query timestamp video bookmarks (`__fira_query__:bookmarks:*`).
    Bookmarks {
        /// Full raw query key.
        raw_key: String,
    },
    /// Query detailed viewing stats (`__fira_query__:stats:detailed:<json>`).
    StatsDetailed {
        /// Full raw query key.
        raw_key: String,
    },
    /// List settings by prefix (`__fira_query__:setting:list_prefix:<prefix>`).
    SettingListPrefix {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed mutating commands in the `library` / maintenance / scan domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LibraryCommand {
    /// Batch library action (`__fira_cmd__:library:batch_action`).
    BatchAction {
        /// Command key.
        key: String,
        /// JSON command payload.
        payload: String,
    },
    /// Custom library mutations (`__fira_cmd__:custom_libraries:*`).
    CustomLibraries {
        /// Command key.
        key: String,
        /// JSON command payload.
        payload: String,
    },
    /// Purge orphan media records & artifacts (`__fira_cmd__:purge_orphans`).
    PurgeOrphans,
    /// Wipe all library data, caches, and credentials (`__fira_cmd__:reset_all_data`).
    ResetAllData,
    /// Rescan all enabled sources (`__fira_cmd__:rescan_all_sources`).
    RescanAllSources {
        /// Whether to force full probe rescan.
        force: bool,
    },
    /// Rescan a single source (`__fira_cmd__:rescan_source`).
    RescanSource {
        /// Target source ID.
        source_id: i64,
        /// Whether to force full probe rescan.
        force: bool,
    },
    /// Cooperatively cancel active scan(s) (`__fira_cmd__:scan:cancel`).
    ScanCancel {
        /// Optional source ID; `None` cancels all active scans.
        source_id: Option<i64>,
    },
    /// Viewing stats mutations (`__fira_cmd__:stats:*`).
    Stats {
        /// Command key.
        key: String,
        /// JSON command payload.
        payload: String,
    },
    /// Delete a specific persisted setting (`__fira_cmd__:setting:delete`).
    SettingDelete {
        /// Setting key to delete.
        target_key: String,
    },
}

/// Typed read-only queries in the `profile` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProfileQuery {
    /// Query blocked source IDs for a family profile (`__fira_query__:profile:blocked_sources:<id>`).
    BlockedSources {
        /// Target profile ID.
        profile_id: i64,
    },
}

/// Typed mutating commands in the `profile` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ProfileCommand {
    /// Replace blocked source IDs for a family profile (`__fira_cmd__:profile:set_blocked_sources:*`).
    SetBlockedSources {
        /// Target profile ID.
        profile_id: i64,
        /// Replacement list of blocked source IDs.
        blocked_source_ids: Vec<i64>,
    },
}

/// Typed read-only queries in the `sync` / `lan_sync` / `lan_push` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SyncQuery {
    /// Query pending sync match stats (`__fira_query__:sync:pending_stats`).
    PendingStats,
    /// Query LAN sync status (`__fira_query__:lan_sync:*`).
    LanSync {
        /// Full raw query key.
        raw_key: String,
    },
    /// Poll LAN push uploads (`__fira_query__:lan_push:poll`).
    LanPushPoll,
}

/// Typed mutating commands in the `sync` / `lan_sync` / `lan_push` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SyncCommand {
    /// Cloud/remote sync commands (`__fira_cmd__:sync:*`).
    Sync {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
    /// LAN sync commands (`__fira_cmd__:lan_sync:*`).
    LanSync {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
    /// LAN push commands (`__fira_cmd__:lan_push:start|stop`).
    LanPush {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed read-only queries in the `plugin` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PluginQuery {
    /// Delegated plugin query (`__fira_query__:plugin:*`).
    Delegated {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed mutating commands in the `plugin` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PluginCommand {
    /// Delegated plugin command (`__fira_cmd__:plugin:*`).
    Delegated {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed read-only queries in the `yt_download` optional plugin domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum YtDownloadQuery {
    /// Query `yt-download` environment, binary/ffmpeg status, and config (`__fira_query__:yt_download:status`).
    Status,
    /// Query persisted `yt-download` tasks (`__fira_query__:yt_download:list`).
    List,
}

/// Typed mutating / async commands in the `yt_download` optional plugin domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum YtDownloadCommand {
    /// Delegated `yt_download` command (`__fira_cmd__:yt_download:*`).
    Delegated {
        /// Command key.
        key: String,
        /// JSON command payload.
        payload: String,
    },
}

/// Typed read-only queries in the `discover` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DiscoverQuery {
    /// Delegated discover feed/video query (`__fira_query__:discover:*`).
    Delegated {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed read-only queries in the `cast` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CastQuery {
    /// Delegated cast status / direct cast / DLNA probe query (`__fira_query__:cast:*`).
    Delegated {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed read-only queries in the `source` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SourceQuery {
    /// Structured source connection diagnostics (`__fira_query__:source:diagnose:<json>`).
    Diagnose {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed read-only queries in the `subtitle` / `trickplay` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SubtitleQuery {
    /// Transcode a local subtitle file to UTF-8 if needed (`__fira_query__:subtitle:ensure_utf8:<path>`).
    EnsureUtf8 {
        /// Full raw query key.
        raw_key: String,
    },
    /// Fetch a Direct Mode trickplay preview frame (`__fira_query__:trickplay:direct:<json>`).
    TrickplayDirect {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed mutating commands in the `subtitle` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SubtitleCommand {
    /// Delegated subtitle command (`__fira_cmd__:subtitle:*`).
    Delegated {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed read-only queries in the `playlist` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PlaylistQuery {
    /// Parse or export local/text playlists (`__fira_query__:playlist:parse|export:*`).
    Delegated {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Typed read-only queries in the `scrobbler` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ScrobblerQuery {
    /// Fetch currently watching Bangumi anime (`__fira_query__:scrobbler:bangumi_watching`).
    BangumiWatching,
}

/// Typed mutating commands in the `scrobbler` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ScrobblerCommand {
    /// Delegated scrobbler command (`__fira_cmd__:scrobbler:*`).
    Delegated {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed mutating commands in the `enrich` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EnrichCommand {
    /// Delegated metadata enrichment command (`__fira_cmd__:enrich:*`).
    Delegated {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed mutating commands in the `connect` domain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConnectCommand {
    /// Delegated Connect remote playback command (`__fira_cmd__:connect:*`).
    Delegated {
        /// Command key.
        key: String,
        /// Command payload.
        payload: String,
    },
}

/// Typed in-memory command result reads (`__fira_cmd_result__:*`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RpcResultQuery {
    /// Last LAN sync execution summary (`__fira_cmd_result__:lan_sync:sync_now`).
    LanSyncSyncNow,
    /// Active LAN push session descriptor (`__fira_cmd_result__:lan_push:start`).
    LanPushStart,
    /// Plugin command result (`__fira_cmd_result__:plugin:<req_id>`).
    Plugin {
        /// Full raw result key.
        raw_key: String,
    },
    /// Optional `yt-download` plugin command result (`__fira_cmd_result__:yt_download:<req_id>`).
    YtDownload {
        /// Full raw result key.
        raw_key: String,
    },
    /// Custom libraries command result (`__fira_cmd_result__:custom_libraries:<req_id>`).
    CustomLibraries {
        /// Full raw result key.
        raw_key: String,
    },
    /// Subtitle command result (`__fira_cmd_result__:subtitle:<req_id>`).
    Subtitle {
        /// Full raw result key.
        raw_key: String,
    },
    /// Enrichment command result (`__fira_cmd_result__:enrich:<req_id>`).
    Enrich {
        /// Full raw result key.
        raw_key: String,
    },
    /// Batch library action result (`__fira_cmd_result__:library_batch:<req_id>`).
    LibraryBatch {
        /// Full raw result key.
        raw_key: String,
    },
    /// Playback disk cache clear result (`__fira_cmd_result__:playback:cache_clear[:<req_id>]`).
    PlaybackCacheClear {
        /// Full raw result key.
        raw_key: String,
    },
}

/// Unified typed query parsed from `__fira_query__:*` or in-memory `__fira_cmd_result__:*`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RpcQuery {
    /// Playback stream metadata, delivery context, proxy stats, and renegotiation.
    Playback(PlaybackQuery),
    /// Offline cache storage, file-specific downloads, and network environment.
    Offline(OfflineQuery),
    /// Media overlay, external IDs, filtered library items, custom libraries, bookmarks, stats.
    Library(LibraryQuery),
    /// Family profile queries.
    Profile(ProfileQuery),
    /// Sync / LAN sync / LAN push queries.
    Sync(SyncQuery),
    /// Plugin gallery, settings, shader packs, and NSFW secret queries.
    Plugin(PluginQuery),
    /// Optional `yt-download` (`yt-dlp`) plugin status & task list queries.
    YtDownload(YtDownloadQuery),
    /// Discover trending/upcoming/videos queries.
    Discover(DiscoverQuery),
    /// Cast status, direct cast, and DLNA probe queries.
    Cast(CastQuery),
    /// Source connection diagnostics queries.
    Source(SourceQuery),
    /// Subtitle UTF-8 normalization and Direct Mode trickplay queries.
    Subtitle(SubtitleQuery),
    /// M3U / PLS playlist parse & export queries.
    Playlist(PlaylistQuery),
    /// Scrobbler status queries.
    Scrobbler(ScrobblerQuery),
    /// Ephemeral in-memory command result reads (`__fira_cmd_result__:*`).
    Result(RpcResultQuery),
    /// Unrecognized legacy `__fira_query__:*` key kept for `Ok(None)` backward compatibility.
    UnknownLegacyQuery {
        /// Full raw query key.
        raw_key: String,
    },
}

/// Unified typed mutating command parsed from `__fira_cmd__:*`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RpcCommand {
    /// Playback proxy token release and active session stop commands.
    Playback(PlaybackCommand),
    /// Offline maintenance commands.
    Offline(OfflineCommand),
    /// Library batch actions, custom libraries, rescan, orphan purge, reset, scan cancel, stats, setting delete.
    Library(LibraryCommand),
    /// Family profile mutations.
    Profile(ProfileCommand),
    /// Sync, LAN sync, and LAN push commands.
    Sync(SyncCommand),
    /// Plugin commands.
    Plugin(PluginCommand),
    /// Optional `yt-download` (`yt-dlp`) plugin commands.
    YtDownload(YtDownloadCommand),
    /// Subtitle sidecar commands.
    Subtitle(SubtitleCommand),
    /// Metadata enrichment commands.
    Enrich(EnrichCommand),
    /// Connect remote playback commands.
    Connect(ConnectCommand),
    /// Scrobbler commands.
    Scrobbler(ScrobblerCommand),
}

impl RpcQuery {
    /// Parse a setting key for the `get_setting` compatibility shim.
    ///
    /// Returns:
    /// - `Ok(None)` when `key` is an ordinary persisted setting (or a SQLite-persisted
    ///   `__fira_cmd_result__:*` snapshot such as `progress_scan`, `purge_orphans`, etc.);
    /// - `Ok(Some(RpcQuery))` when `key` belongs to the RPC registry;
    /// - `Err(FiraError)` when a matched RPC route has malformed parameters.
    pub fn parse(key: &str) -> Result<Option<Self>> {
        if !key.starts_with(RPC_QUERY_PREFIX) && !key.starts_with(RPC_CMD_RESULT_PREFIX) {
            return Ok(None);
        }
        // In-memory command results vs SQLite-persisted command results:
        if key.starts_with(RPC_CMD_RESULT_PREFIX) {
            return Ok(Self::parse_in_memory_result(key).map(Self::Result));
        }

        match Self::parse_strict_query(key) {
            Ok(query) => Ok(Some(query)),
            Err(err)
                if matches!(
                    err.code,
                    RpcErrorCode::UnknownNamespace | RpcErrorCode::UnknownOperation
                ) =>
            {
                // Preserve legacy get_setting behavior where unrecognized `__fira_query__:*`
                // keys return `Ok(None)` instead of hitting SQLite or hard-failing.
                Ok(Some(Self::UnknownLegacyQuery {
                    raw_key: key.to_string(),
                }))
            }
            Err(err) => Err(err.into_fira_error()),
        }
    }

    /// Strictly parse a `__fira_query__:*` or in-memory `__fira_cmd_result__:*` key,
    /// returning structured [`RpcErrorDto`] codes on invalid keys, unknown namespaces,
    /// unknown operations, or malformed payloads.
    pub fn parse_strict(key: &str) -> std::result::Result<Self, RpcErrorDto> {
        if key.starts_with(RPC_CMD_RESULT_PREFIX) {
            return Self::parse_in_memory_result(key)
                .map(Self::Result)
                .ok_or_else(|| {
                    RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown in-memory rpc command result key: {key}"),
                    )
                });
        }
        if !key.starts_with(RPC_QUERY_PREFIX) {
            return Err(RpcErrorDto::new(
                RpcErrorCode::InvalidKey,
                format!("key is not an RPC query: {key}"),
            ));
        }
        Self::parse_strict_query(key)
    }

    fn parse_in_memory_result(key: &str) -> Option<RpcResultQuery> {
        if key == lan_sync::CMD_RESULT_LAN_SYNC_SYNC_NOW {
            return Some(RpcResultQuery::LanSyncSyncNow);
        }
        if key == lan_push::CMD_RESULT_LAN_PUSH_START {
            return Some(RpcResultQuery::LanPushStart);
        }
        if key.starts_with(plugins::CMD_RESULT_PLUGIN_PREFIX) {
            return Some(RpcResultQuery::Plugin {
                raw_key: key.to_string(),
            });
        }
        if key.starts_with(yt_download::CMD_RESULT_YT_DOWNLOAD_PREFIX) {
            return Some(RpcResultQuery::YtDownload {
                raw_key: key.to_string(),
            });
        }
        if key.starts_with(custom_libraries::CMD_RESULT_CUSTOM_LIBS_PREFIX) {
            return Some(RpcResultQuery::CustomLibraries {
                raw_key: key.to_string(),
            });
        }
        if key.starts_with(subtitles_danmaku::CMD_RESULT_SUBTITLE_PREFIX) {
            return Some(RpcResultQuery::Subtitle {
                raw_key: key.to_string(),
            });
        }
        if key.starts_with(crate::enrich::CMD_RESULT_ENRICH_PREFIX) {
            return Some(RpcResultQuery::Enrich {
                raw_key: key.to_string(),
            });
        }
        if key.starts_with(batch_actions::CMD_RESULT_LIBRARY_BATCH_PREFIX) {
            return Some(RpcResultQuery::LibraryBatch {
                raw_key: key.to_string(),
            });
        }
        if key == stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR
            || key.starts_with(stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR_PREFIX)
        {
            return Some(RpcResultQuery::PlaybackCacheClear {
                raw_key: key.to_string(),
            });
        }
        None
    }

    fn parse_strict_query(key: &str) -> std::result::Result<Self, RpcErrorDto> {
        let Some(rest) = key.strip_prefix(RPC_QUERY_PREFIX) else {
            return Err(RpcErrorDto::new(
                RpcErrorCode::InvalidKey,
                format!("missing {RPC_QUERY_PREFIX} prefix"),
            ));
        };
        let namespace = rest.split(':').next().unwrap_or("");
        match namespace {
            "sync" => {
                if key == sync_engine::QUERY_SYNC_PENDING_STATS {
                    Ok(Self::Sync(SyncQuery::PendingStats))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown sync query: {key}"),
                    ))
                }
            }
            "lan_sync" => Ok(Self::Sync(SyncQuery::LanSync {
                raw_key: key.to_string(),
            })),
            "lan_push" => {
                if key == lan_push::QUERY_LAN_PUSH_POLL {
                    Ok(Self::Sync(SyncQuery::LanPushPoll))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown lan_push query: {key}"),
                    ))
                }
            }
            "bookmarks" => Ok(Self::Library(LibraryQuery::Bookmarks {
                raw_key: key.to_string(),
            })),
            "stats" => {
                if key.starts_with(stats_rpc::QUERY_STATS_DETAILED_PREFIX) {
                    Ok(Self::Library(LibraryQuery::StatsDetailed {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown stats query: {key}"),
                    ))
                }
            }
            "setting" => {
                if key.starts_with(stats_rpc::QUERY_SETTING_LIST_PREFIX) {
                    Ok(Self::Library(LibraryQuery::SettingListPrefix {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown setting query: {key}"),
                    ))
                }
            }
            "playlist" => {
                if key.starts_with(video_playlist::QUERY_PLAYLIST_PARSE_PREFIX)
                    || key.starts_with(video_playlist::QUERY_PLAYLIST_EXPORT_PREFIX)
                {
                    Ok(Self::Playlist(PlaylistQuery::Delegated {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown playlist query: {key}"),
                    ))
                }
            }
            "cast" => {
                if key == cast::QUERY_CAST_STATUS_KEY
                    || key.starts_with(cast::QUERY_CAST_DIRECT_PREFIX)
                    || key.starts_with(cast::QUERY_CAST_PROBE_DLNA_PREFIX)
                {
                    Ok(Self::Cast(CastQuery::Delegated {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown cast query: {key}"),
                    ))
                }
            }
            "source" => {
                if key.starts_with(source_diagnose::QUERY_SOURCE_DIAGNOSE_PREFIX) {
                    Ok(Self::Source(SourceQuery::Diagnose {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown source query: {key}"),
                    ))
                }
            }
            "trickplay" => {
                if key.starts_with(subtitles_danmaku::QUERY_TRICKPLAY_DIRECT_PREFIX) {
                    Ok(Self::Subtitle(SubtitleQuery::TrickplayDirect {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown trickplay query: {key}"),
                    ))
                }
            }
            "scrobbler" => {
                if key == scrobbler::QUERY_SCROBBLER_BANGUMI_WATCHING {
                    Ok(Self::Scrobbler(ScrobblerQuery::BangumiWatching))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown scrobbler query: {key}"),
                    ))
                }
            }
            "media" => {
                if let Some(raw_id) = key.strip_prefix(QUERY_MEDIA_EXTERNAL_IDS_PREFIX) {
                    let item_id = raw_id.trim().parse::<i64>().map_err(|_| {
                        RpcErrorDto::new(
                            RpcErrorCode::InvalidPayload,
                            format!("invalid media external_ids item_id: {raw_id}"),
                        )
                    })?;
                    return Ok(Self::Library(LibraryQuery::MediaExternalIds { item_id }));
                }
                if let Some(raw_id) = key.strip_prefix(QUERY_MEDIA_OVERLAY_PREFIX) {
                    let item_id = raw_id.trim().parse::<i64>().map_err(|_| {
                        RpcErrorDto::new(
                            RpcErrorCode::InvalidPayload,
                            format!("invalid media overlay item_id: {raw_id}"),
                        )
                    })?;
                    return Ok(Self::Library(LibraryQuery::MediaOverlay { item_id }));
                }
                Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown media query: {key}"),
                ))
            }
            "profile" => {
                if let Some(raw_pid) = key.strip_prefix(QUERY_PROFILE_BLOCKED_SOURCES_PREFIX) {
                    let profile_id = raw_pid.trim().parse::<i64>().map_err(|_| {
                        RpcErrorDto::new(
                            RpcErrorCode::InvalidPayload,
                            format!("invalid profile blocked_sources profile_id: {raw_pid}"),
                        )
                    })?;
                    return Ok(Self::Profile(ProfileQuery::BlockedSources { profile_id }));
                }
                Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown profile query: {key}"),
                ))
            }
            "playback" => {
                if key == stream_proxy::QUERY_PLAYBACK_CACHE_STATS {
                    return Ok(Self::Playback(PlaybackQuery::CacheStats));
                }
                if key == stream_proxy::QUERY_PLAYBACK_CACHE_CONFIG {
                    return Ok(Self::Playback(PlaybackQuery::CacheConfig));
                }
                if let Some(arg) =
                    key.strip_prefix(playback_diagnostics::QUERY_PLAYBACK_PROXY_STATS_PREFIX)
                {
                    let uri = (!arg.trim().is_empty()).then(|| arg.trim().to_string());
                    return Ok(Self::Playback(PlaybackQuery::ProxyStats { uri }));
                }
                if let Some(uri) = key.strip_prefix(QUERY_PLAYBACK_INFO_PREFIX) {
                    return Ok(Self::Playback(PlaybackQuery::StreamInfo {
                        uri: uri.to_string(),
                    }));
                }
                if let Some(uri) = key.strip_prefix(QUERY_PLAYBACK_DELIVERY_CONTEXT_PREFIX) {
                    return Ok(Self::Playback(PlaybackQuery::DeliveryContext {
                        uri: uri.to_string(),
                    }));
                }
                if let Some(json_arg) = key.strip_prefix(QUERY_PLAYBACK_RENEGOTIATE_PREFIX) {
                    let req: PlaybackQualityRequest =
                        serde_json::from_str(json_arg).map_err(|e| {
                            RpcErrorDto::new(
                                RpcErrorCode::InvalidPayload,
                                format!("invalid playback renegotiate request json: {e}"),
                            )
                        })?;
                    return Ok(Self::Playback(PlaybackQuery::RenegotiateQuality(req)));
                }
                Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown playback query: {key}"),
                ))
            }
            "offline" => {
                if key == offline::QUERY_OFFLINE_STORAGE {
                    Ok(Self::Offline(OfflineQuery::Storage))
                } else if key.starts_with(offline::QUERY_OFFLINE_ENQUEUE_FOR_FILE_PREFIX) {
                    Ok(Self::Offline(OfflineQuery::EnqueueForFile {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown offline query: {key}"),
                    ))
                }
            }
            "network" => {
                if key.starts_with(offline::QUERY_NETWORK_SET_ENVIRONMENT_PREFIX) {
                    Ok(Self::Offline(OfflineQuery::SetNetworkEnvironment {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown network query: {key}"),
                    ))
                }
            }
            "plugin" => Ok(Self::Plugin(PluginQuery::Delegated {
                raw_key: key.to_string(),
            })),
            "yt_download" => {
                if key == yt_download::QUERY_YT_DOWNLOAD_STATUS {
                    Ok(Self::YtDownload(YtDownloadQuery::Status))
                } else if key == yt_download::QUERY_YT_DOWNLOAD_LIST {
                    Ok(Self::YtDownload(YtDownloadQuery::List))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown yt_download query: {key}"),
                    ))
                }
            }
            "discover" => Ok(Self::Discover(DiscoverQuery::Delegated {
                raw_key: key.to_string(),
            })),
            "library" => {
                if let Some(json_arg) = key.strip_prefix(QUERY_LIBRARY_SEARCH_PERSONS_PREFIX) {
                    let req: SearchPersonsRequestDto =
                        serde_json::from_str(json_arg).map_err(|e| {
                            RpcErrorDto::new(
                                RpcErrorCode::InvalidPayload,
                                format!("invalid library search_persons request json: {e}"),
                            )
                        })?;
                    return Ok(Self::Library(LibraryQuery::SearchPersons {
                        query: req.query,
                        limit: req.limit,
                        profile_id: req.profile_id,
                    }));
                }
                if key.starts_with(custom_libraries::QUERY_LIBRARY_ITEMS_FILTERED_PREFIX) {
                    Ok(Self::Library(LibraryQuery::ItemsFiltered {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown library query: {key}"),
                    ))
                }
            }
            "custom_libraries" => {
                if key == custom_libraries::QUERY_CUSTOM_LIBS_LIST
                    || key.starts_with(custom_libraries::QUERY_CUSTOM_LIBS_LIST_PREFIX)
                    || key.starts_with(custom_libraries::QUERY_CUSTOM_LIBS_ITEMS_PREFIX)
                    || key.starts_with(custom_libraries::QUERY_CUSTOM_LIBS_GENRES_PREFIX)
                {
                    Ok(Self::Library(LibraryQuery::CustomLibraries {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown custom_libraries query: {key}"),
                    ))
                }
            }
            "subtitle" => {
                if key.starts_with(custom_libraries::QUERY_SUBTITLE_ENSURE_UTF8_PREFIX) {
                    Ok(Self::Subtitle(SubtitleQuery::EnsureUtf8 {
                        raw_key: key.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown subtitle query: {key}"),
                    ))
                }
            }
            _ => Err(RpcErrorDto::new(
                RpcErrorCode::UnknownNamespace,
                format!("unknown rpc query namespace '{namespace}': {key}"),
            )),
        }
    }
}

impl RpcCommand {
    /// Parse a `(key, value)` pair for the `set_setting` compatibility shim.
    ///
    /// Returns `Ok(None)` when `key` is an ordinary persisted setting key rather than
    /// a registered `__fira_cmd__:*` command.
    pub fn parse(key: &str, value: &str) -> Result<Option<Self>> {
        if !key.starts_with(RPC_CMD_PREFIX) {
            return Ok(None);
        }
        match Self::parse_strict(key, value) {
            Ok(cmd) => Ok(Some(cmd)),
            Err(err)
                if matches!(
                    err.code,
                    RpcErrorCode::UnknownNamespace | RpcErrorCode::UnknownOperation
                ) =>
            {
                // Preserve exact legacy fallback behavior for unrecognized keys.
                Ok(None)
            }
            Err(err) => Err(err.into_fira_error()),
        }
    }

    /// Strictly parse a `__fira_cmd__:*` key and payload value into a typed [`RpcCommand`].
    pub fn parse_strict(key: &str, value: &str) -> std::result::Result<Self, RpcErrorDto> {
        let Some(rest) = key.strip_prefix(RPC_CMD_PREFIX) else {
            return Err(RpcErrorDto::new(
                RpcErrorCode::InvalidKey,
                format!("key is not an RPC command: {key}"),
            ));
        };

        // Top-level maintenance commands without a `<namespace>:<op>` separator:
        match key {
            CMD_PURGE_ORPHANS => return Ok(Self::Library(LibraryCommand::PurgeOrphans)),
            CMD_RESET_ALL_DATA => return Ok(Self::Library(LibraryCommand::ResetAllData)),
            CMD_RESCAN_ALL_SOURCES => {
                let trimmed = value.trim();
                let force = !(trimmed == "0" || trimmed.eq_ignore_ascii_case("false"));
                return Ok(Self::Library(LibraryCommand::RescanAllSources { force }));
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
                    RpcErrorDto::new(
                        RpcErrorCode::InvalidPayload,
                        format!("invalid rescan_source id: {value}"),
                    )
                })?;
                return Ok(Self::Library(LibraryCommand::RescanSource {
                    source_id,
                    force,
                }));
            }
            _ => {}
        }

        let namespace = rest.split(':').next().unwrap_or("");
        match namespace {
            "playback" => {
                if key == playback_diagnostics::CMD_PLAYBACK_RELEASE_TOKEN {
                    return Ok(Self::Playback(PlaybackCommand::ReleaseToken {
                        uri_or_token: value.to_string(),
                    }));
                }
                if key == playback_diagnostics::CMD_PLAYBACK_STOP_SESSION {
                    let trimmed = value.trim();
                    let (uri, position_ms) = if trimmed.starts_with('{') {
                        let parsed: PlaybackStopSessionDto = serde_json::from_str(trimmed)
                            .map_err(|e| {
                                RpcErrorDto::new(
                                    RpcErrorCode::InvalidPayload,
                                    format!("invalid playback stop_session json: {e}"),
                                )
                            })?;
                        (parsed.uri, parsed.position_ms)
                    } else {
                        (trimmed.to_string(), None)
                    };
                    return Ok(Self::Playback(PlaybackCommand::StopSession {
                        uri,
                        position_ms,
                    }));
                }
                if key == stream_proxy::CMD_PLAYBACK_CACHE_SET_CONFIG {
                    let patch: DiskCacheConfigPatch =
                        serde_json::from_str(value.trim()).map_err(|e| {
                            RpcErrorDto::new(
                                RpcErrorCode::InvalidPayload,
                                format!("invalid playback cache_set_config json: {e}"),
                            )
                        })?;
                    return Ok(Self::Playback(PlaybackCommand::CacheSetConfig { patch }));
                }
                if key == stream_proxy::CMD_PLAYBACK_CACHE_CLEAR {
                    let trimmed = value.trim();
                    let (req_id, include_pinned) = if trimmed.is_empty() {
                        (None, false)
                    } else if trimmed.starts_with('{') {
                        let parsed: CacheClearRequestDto =
                            serde_json::from_str(trimmed).map_err(|e| {
                                RpcErrorDto::new(
                                    RpcErrorCode::InvalidPayload,
                                    format!("invalid playback cache_clear json: {e}"),
                                )
                            })?;
                        (parsed.req_id, parsed.include_pinned)
                    } else {
                        return Err(RpcErrorDto::new(
                            RpcErrorCode::InvalidPayload,
                            "playback cache_clear payload must be empty or JSON object",
                        ));
                    };
                    return Ok(Self::Playback(PlaybackCommand::CacheClear {
                        req_id,
                        include_pinned,
                    }));
                }
                if key == stream_proxy::CMD_PLAYBACK_CACHE_SET_METERED {
                    let trimmed = value.trim();
                    let (metered, reset_counters) = if trimmed.starts_with('{') {
                        let parsed: CacheSetMeteredRequestDto = serde_json::from_str(trimmed)
                            .map_err(|e| {
                                RpcErrorDto::new(
                                    RpcErrorCode::InvalidPayload,
                                    format!("invalid playback cache_set_metered json: {e}"),
                                )
                            })?;
                        (parsed.metered, parsed.reset_counters)
                    } else if trimmed.eq_ignore_ascii_case("true") || trimmed == "1" {
                        (true, false)
                    } else if trimmed.eq_ignore_ascii_case("false") || trimmed == "0" {
                        (false, false)
                    } else {
                        return Err(RpcErrorDto::new(
                            RpcErrorCode::InvalidPayload,
                            format!("invalid playback cache_set_metered payload: {value}"),
                        ));
                    };
                    return Ok(Self::Playback(PlaybackCommand::CacheSetMetered {
                        metered,
                        reset_counters,
                    }));
                }
                Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown playback command: {key}"),
                ))
            }
            "offline" => {
                if key == CMD_OFFLINE_RECONCILE_NETWORK {
                    Ok(Self::Offline(OfflineCommand::ReconcileNetwork))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown offline command: {key}"),
                    ))
                }
            }
            "plugin" => Ok(Self::Plugin(PluginCommand::Delegated {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "yt_download" => match key {
                yt_download::CMD_YT_DOWNLOAD_CONFIG
                | yt_download::CMD_YT_DOWNLOAD_INSTALL_BINARY
                | yt_download::CMD_YT_DOWNLOAD_PROBE
                | yt_download::CMD_YT_DOWNLOAD_ENQUEUE
                | yt_download::CMD_YT_DOWNLOAD_CANCEL
                | yt_download::CMD_YT_DOWNLOAD_RETRY
                | yt_download::CMD_YT_DOWNLOAD_REMOVE => {
                    Ok(Self::YtDownload(YtDownloadCommand::Delegated {
                        key: key.to_string(),
                        payload: value.to_string(),
                    }))
                }
                _ => Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown yt_download command: {key}"),
                )),
            },
            "sync" => Ok(Self::Sync(SyncCommand::Sync {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "lan_sync" => Ok(Self::Sync(SyncCommand::LanSync {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "lan_push" => {
                if key == lan_push::CMD_LAN_PUSH_START || key == lan_push::CMD_LAN_PUSH_STOP {
                    Ok(Self::Sync(SyncCommand::LanPush {
                        key: key.to_string(),
                        payload: value.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown lan_push command: {key}"),
                    ))
                }
            }
            "custom_libraries" => Ok(Self::Library(LibraryCommand::CustomLibraries {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "subtitle" => Ok(Self::Subtitle(SubtitleCommand::Delegated {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "enrich" => Ok(Self::Enrich(EnrichCommand::Delegated {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "connect" => Ok(Self::Connect(ConnectCommand::Delegated {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "scrobbler" => Ok(Self::Scrobbler(ScrobblerCommand::Delegated {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "scan" => {
                if key == CMD_SCAN_CANCEL {
                    let source_id = if value.trim().is_empty() {
                        None
                    } else {
                        let parsed: ScanCancelDto =
                            serde_json::from_str(value.trim()).map_err(|e| {
                                RpcErrorDto::new(
                                    RpcErrorCode::InvalidPayload,
                                    format!("invalid scan:cancel payload json: {e}"),
                                )
                            })?;
                        parsed.source_id
                    };
                    Ok(Self::Library(LibraryCommand::ScanCancel { source_id }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown scan command: {key}"),
                    ))
                }
            }
            "library" => {
                if key == batch_actions::CMD_LIBRARY_BATCH_ACTION {
                    Ok(Self::Library(LibraryCommand::BatchAction {
                        key: key.to_string(),
                        payload: value.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown library command: {key}"),
                    ))
                }
            }
            "stats" => Ok(Self::Library(LibraryCommand::Stats {
                key: key.to_string(),
                payload: value.to_string(),
            })),
            "profile" => {
                if let Some(suffix) = key.strip_prefix(CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX) {
                    let payload_raw = if !suffix.trim().is_empty() {
                        suffix.trim()
                    } else {
                        value.trim()
                    };
                    let parsed: serde_json::Value =
                        serde_json::from_str(payload_raw).map_err(|e| {
                            RpcErrorDto::new(
                                RpcErrorCode::InvalidPayload,
                                format!("invalid profile:set_blocked_sources payload json: {e}"),
                            )
                        })?;
                    let profile_id = parsed
                        .get("profile_id")
                        .and_then(|v| v.as_i64())
                        .ok_or_else(|| {
                            RpcErrorDto::new(
                                RpcErrorCode::InvalidPayload,
                                "profile:set_blocked_sources requires integer profile_id",
                            )
                        })?;
                    let blocked_source_ids: Vec<i64> = parsed
                        .get("blocked_source_ids")
                        .and_then(|v| v.as_array())
                        .map(|arr| arr.iter().filter_map(|v| v.as_i64()).collect())
                        .unwrap_or_default();
                    return Ok(Self::Profile(ProfileCommand::SetBlockedSources {
                        profile_id,
                        blocked_source_ids,
                    }));
                }
                Err(RpcErrorDto::new(
                    RpcErrorCode::UnknownOperation,
                    format!("unknown profile command: {key}"),
                ))
            }
            "setting" => {
                if key == stats_rpc::CMD_SETTING_DELETE {
                    Ok(Self::Library(LibraryCommand::SettingDelete {
                        target_key: value.to_string(),
                    }))
                } else {
                    Err(RpcErrorDto::new(
                        RpcErrorCode::UnknownOperation,
                        format!("unknown setting command: {key}"),
                    ))
                }
            }
            _ => Err(RpcErrorDto::new(
                RpcErrorCode::UnknownNamespace,
                format!("unknown rpc command namespace '{namespace}': {key}"),
            )),
        }
    }
}

impl FiraCore {
    /// Execute a strongly typed [`RpcQuery`] parsed from `__fira_query__:*` or `__fira_cmd_result__:*`.
    pub async fn execute_rpc_query(&self, query: RpcQuery) -> Result<Option<String>> {
        match query {
            RpcQuery::Playback(pq) => self.execute_playback_query(pq).await,
            RpcQuery::Offline(oq) => self.execute_offline_query(oq).await,
            RpcQuery::Library(lq) => self.execute_library_query(lq).await,
            RpcQuery::Profile(ProfileQuery::BlockedSources { profile_id }) => {
                let blocked = self.library.get_profile_blocked_sources(profile_id).await?;
                let encoded = serde_json::to_string(&blocked)
                    .map_err(|e| FiraError::internal(format!("encode blocked_sources: {e}")))?;
                Ok(Some(encoded))
            }
            RpcQuery::Sync(sq) => self.execute_sync_query(sq).await,
            RpcQuery::Plugin(PluginQuery::Delegated { raw_key }) => {
                self.execute_plugin_query(&raw_key).await
            }
            RpcQuery::YtDownload(YtDownloadQuery::Status) => {
                self.try_handle_yt_download_query(yt_download::QUERY_YT_DOWNLOAD_STATUS)
                    .await
            }
            RpcQuery::YtDownload(YtDownloadQuery::List) => {
                self.try_handle_yt_download_query(yt_download::QUERY_YT_DOWNLOAD_LIST)
                    .await
            }
            RpcQuery::Discover(DiscoverQuery::Delegated { raw_key }) => {
                self.try_handle_discover_query(&raw_key).await
            }
            RpcQuery::Cast(CastQuery::Delegated { raw_key }) => {
                self.execute_cast_query(&raw_key).await
            }
            RpcQuery::Source(SourceQuery::Diagnose { raw_key }) => {
                self.try_handle_source_diagnose_query(&raw_key).await
            }
            RpcQuery::Subtitle(SubtitleQuery::EnsureUtf8 { raw_key }) => {
                self.try_handle_setting_query(&raw_key).await
            }
            RpcQuery::Subtitle(SubtitleQuery::TrickplayDirect { raw_key }) => {
                self.try_handle_trickplay_direct_query(&raw_key).await
            }
            RpcQuery::Playlist(PlaylistQuery::Delegated { raw_key }) => {
                video_playlist::handle_playlist_query(&raw_key)
            }
            RpcQuery::Scrobbler(ScrobblerQuery::BangumiWatching) => {
                self.try_handle_scrobbler_query(scrobbler::QUERY_SCROBBLER_BANGUMI_WATCHING)
                    .await
            }
            RpcQuery::Result(rq) => self.execute_rpc_result_query(rq).await,
            RpcQuery::UnknownLegacyQuery { raw_key } => {
                self.try_handle_setting_query(&raw_key).await
            }
        }
    }

    async fn execute_playback_query(&self, query: PlaybackQuery) -> Result<Option<String>> {
        match query {
            PlaybackQuery::ProxyStats { uri } => {
                let snap = self.proxy_diagnostics_snapshot(uri.as_deref());
                let json = serde_json::to_string(&snap).map_err(|e| {
                    FiraError::internal(format!("encode proxy diagnostics snapshot: {e}"))
                })?;
                Ok(Some(json))
            }
            PlaybackQuery::StreamInfo { uri } => {
                let info = self.get_playback_stream_info(&uri);
                let json = serde_json::to_string(&info)
                    .map_err(|e| FiraError::internal(format!("encode playback info: {e}")))?;
                Ok(Some(json))
            }
            PlaybackQuery::DeliveryContext { uri } => {
                let ctx = self.get_playback_delivery_context(&uri);
                let json = serde_json::to_string(&ctx).map_err(|e| {
                    FiraError::internal(format!("encode playback delivery context: {e}"))
                })?;
                Ok(Some(json))
            }
            PlaybackQuery::RenegotiateQuality(req) => {
                let info = self.renegotiate_playback_quality(req).await?;
                let json = serde_json::to_string(&info).map_err(|e| {
                    FiraError::internal(format!("encode renegotiated playback info: {e}"))
                })?;
                Ok(Some(json))
            }
            PlaybackQuery::CacheStats => {
                let snap = self.proxy.disk_cache_stats();
                let json = serde_json::to_string(&snap)
                    .map_err(|e| FiraError::internal(format!("encode disk cache stats: {e}")))?;
                Ok(Some(json))
            }
            PlaybackQuery::CacheConfig => {
                let snap = self.proxy.disk_cache_config();
                let json = serde_json::to_string(&snap)
                    .map_err(|e| FiraError::internal(format!("encode disk cache config: {e}")))?;
                Ok(Some(json))
            }
        }
    }

    async fn execute_library_query(&self, query: LibraryQuery) -> Result<Option<String>> {
        match query {
            LibraryQuery::MediaExternalIds { item_id } => {
                // 强制按当前激活家庭档案执行内容分级访问校验。
                let _ = self.get_media_detail(MediaItemId(item_id)).await?;
                let (tmdb_id, imdb_id, bangumi_id) = self
                    .library
                    .get_item_external_ids(MediaItemId(item_id))
                    .await?;
                let dto = MediaExternalIdsDto {
                    tmdb_id,
                    imdb_id,
                    bangumi_id,
                    tvdb_id: None,
                };
                let encoded = serde_json::to_string(&dto)
                    .map_err(|e| FiraError::internal(format!("encode media external_ids: {e}")))?;
                Ok(Some(encoded))
            }
            LibraryQuery::MediaOverlay { item_id } => {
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
                Ok(Some(serde_json::Value::Object(map).to_string()))
            }
            LibraryQuery::ItemsFiltered { raw_key } | LibraryQuery::CustomLibraries { raw_key } => {
                self.try_handle_setting_query(&raw_key).await
            }
            LibraryQuery::SearchPersons {
                query,
                limit,
                profile_id,
            } => {
                let items = self
                    .search_persons_for_profile(&query, limit.unwrap_or(12), profile_id)
                    .await?;
                let encoded = serde_json::to_string(&items)
                    .map_err(|e| FiraError::internal(format!("encode search_persons: {e}")))?;
                Ok(Some(encoded))
            }
            LibraryQuery::Bookmarks { raw_key } => self.try_handle_bookmarks_query(&raw_key).await,
            LibraryQuery::StatsDetailed { raw_key }
            | LibraryQuery::SettingListPrefix { raw_key } => {
                self.try_handle_stats_query(&raw_key).await
            }
        }
    }

    async fn execute_rpc_result_query(&self, query: RpcResultQuery) -> Result<Option<String>> {
        match query {
            RpcResultQuery::LanSyncSyncNow => {
                self.try_handle_lan_sync_query(lan_sync::CMD_RESULT_LAN_SYNC_SYNC_NOW)
                    .await
            }
            RpcResultQuery::LanPushStart => {
                self.handle_lan_push_query(lan_push::CMD_RESULT_LAN_PUSH_START)
            }
            RpcResultQuery::Plugin { raw_key } => self.execute_plugin_query(&raw_key).await,
            RpcResultQuery::YtDownload { raw_key } => {
                self.try_handle_yt_download_query(&raw_key).await
            }
            RpcResultQuery::CustomLibraries { raw_key }
            | RpcResultQuery::Subtitle { raw_key }
            | RpcResultQuery::Enrich { raw_key }
            | RpcResultQuery::LibraryBatch { raw_key } => {
                self.try_handle_setting_query(&raw_key).await
            }
            RpcResultQuery::PlaybackCacheClear { raw_key } => {
                let val = self
                    .rpc_results
                    .lock()
                    .ok()
                    .and_then(|mut map| map.remove(&raw_key));
                Ok(val)
            }
        }
    }

    /// Execute a strongly typed [`RpcCommand`] parsed from `__fira_cmd__:*`.
    pub async fn execute_rpc_command(&self, command: RpcCommand) -> Result<()> {
        match command {
            RpcCommand::Playback(PlaybackCommand::ReleaseToken { uri_or_token }) => {
                let _ = self.release_proxy_stream_url(&uri_or_token);
                Ok(())
            }
            RpcCommand::Playback(PlaybackCommand::StopSession { uri, position_ms }) => {
                if !uri.is_empty() {
                    let _ = self.proxy.release_stream_url(&uri);
                    self.spawn_stop_transcode_session_for_uri(&uri, position_ms);
                }
                Ok(())
            }
            RpcCommand::Playback(PlaybackCommand::CacheSetConfig { patch }) => {
                let snap = self.proxy.apply_disk_cache_config(&patch).await;
                if patch.enabled.is_some() {
                    self.library
                        .set_setting(
                            SETTING_PLAYBACK_CACHE_ENABLED.to_string(),
                            if snap.enabled { "true" } else { "false" }.to_string(),
                        )
                        .await?;
                }
                if patch.max_gb.is_some() || patch.max_bytes.is_some() {
                    self.library
                        .set_setting(
                            SETTING_PLAYBACK_CACHE_MAX_GB.to_string(),
                            snap.max_gb.to_string(),
                        )
                        .await?;
                }
                if patch.cellular_cap_mb.is_some() || patch.cellular_cap_bytes.is_some() {
                    self.library
                        .set_setting(
                            SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB.to_string(),
                            snap.cellular_cap_mb.to_string(),
                        )
                        .await?;
                }
                Ok(())
            }
            RpcCommand::Playback(PlaybackCommand::CacheClear {
                req_id,
                include_pinned,
            }) => {
                let report = self.proxy.clear_disk_cache(include_pinned).await;
                let encoded = serde_json::to_string(&report)
                    .map_err(|e| FiraError::internal(format!("encode cache clear report: {e}")))?;
                let result_key = req_id
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|id| {
                        format!(
                            "{}{}",
                            stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR_PREFIX,
                            id
                        )
                    })
                    .unwrap_or_else(|| stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR.to_string());
                if let Ok(mut map) = self.rpc_results.lock() {
                    map.insert(result_key, encoded);
                }
                Ok(())
            }
            RpcCommand::Playback(PlaybackCommand::CacheSetMetered {
                metered,
                reset_counters,
            }) => {
                self.proxy.set_disk_cache_metered(metered, reset_counters);
                Ok(())
            }
            RpcCommand::Offline(cmd) => self.execute_offline_command(cmd).await,
            RpcCommand::Library(cmd) => self.execute_library_command(cmd).await,
            RpcCommand::Profile(ProfileCommand::SetBlockedSources {
                profile_id,
                blocked_source_ids,
            }) => {
                let _ = self
                    .library
                    .set_profile_blocked_sources(profile_id, blocked_source_ids)
                    .await?;
                Ok(())
            }
            RpcCommand::Sync(cmd) => self.execute_sync_command(cmd).await,
            RpcCommand::Plugin(PluginCommand::Delegated { key, payload }) => {
                self.execute_plugin_command(&key, &payload).await
            }
            RpcCommand::YtDownload(YtDownloadCommand::Delegated { key, payload }) => {
                self.handle_yt_download_cmd(&key, &payload).await
            }
            RpcCommand::Subtitle(SubtitleCommand::Delegated { key, payload }) => {
                self.handle_subtitle_cmd(&key, &payload).await
            }
            RpcCommand::Enrich(EnrichCommand::Delegated { key, payload }) => {
                self.execute_enrich_command(&key, &payload).await
            }
            RpcCommand::Connect(ConnectCommand::Delegated { key, payload }) => {
                self.execute_connect_command(&key, &payload).await
            }
            RpcCommand::Scrobbler(ScrobblerCommand::Delegated { key, payload }) => {
                self.handle_scrobbler_cmd(&key, &payload).await
            }
        }
    }

    async fn execute_library_command(&self, command: LibraryCommand) -> Result<()> {
        match command {
            LibraryCommand::BatchAction { key, payload } => {
                self.handle_library_batch_cmd(&key, &payload).await
            }
            LibraryCommand::CustomLibraries { key, payload } => {
                self.handle_custom_library_cmd(&key, &payload).await
            }
            LibraryCommand::PurgeOrphans => {
                let purged = self.purge_orphan_media().await?;
                self.library
                    .set_setting(CMD_RESULT_PURGE_ORPHANS.to_string(), purged.to_string())
                    .await?;
                Ok(())
            }
            LibraryCommand::ResetAllData => self.reset_all_data().await,
            LibraryCommand::RescanAllSources { force } => {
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
            LibraryCommand::RescanSource { source_id, force } => {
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
            LibraryCommand::ScanCancel { source_id } => {
                let _ = self.cancel_scan(source_id.map(SourceId));
                Ok(())
            }
            LibraryCommand::Stats { key, payload } => self.handle_stats_cmd(&key, &payload).await,
            LibraryCommand::SettingDelete { target_key } => {
                self.handle_setting_delete_cmd(&target_key).await
            }
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    #[test]
    fn parses_playback_offline_library_and_profile_queries() {
        assert_eq!(
            RpcQuery::parse("ui.theme").unwrap(),
            None,
            "ordinary settings must bypass RPC registry"
        );
        assert_eq!(
            RpcQuery::parse(crate::SETTING_PROGRESS_SCAN).unwrap(),
            None,
            "SQLite-backed progress snapshot keys must fall through to library.get_setting"
        );

        assert_eq!(
            RpcQuery::parse_strict(
                "__fira_query__:playback:info:http://127.0.0.1:9999/stream/abc/m.mkv"
            )
            .unwrap(),
            RpcQuery::Playback(PlaybackQuery::StreamInfo {
                uri: "http://127.0.0.1:9999/stream/abc/m.mkv".to_string(),
            })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:playback:delivery_context:/movies/demo.mkv")
                .unwrap(),
            RpcQuery::Playback(PlaybackQuery::DeliveryContext {
                uri: "/movies/demo.mkv".to_string(),
            })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:playback:proxy_stats:").unwrap(),
            RpcQuery::Playback(PlaybackQuery::ProxyStats { uri: None })
        );
        assert_eq!(
            RpcQuery::parse_strict(offline::QUERY_OFFLINE_STORAGE).unwrap(),
            RpcQuery::Offline(OfflineQuery::Storage)
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:media:external_ids:42").unwrap(),
            RpcQuery::Library(LibraryQuery::MediaExternalIds { item_id: 42 })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:media:overlay:77").unwrap(),
            RpcQuery::Library(LibraryQuery::MediaOverlay { item_id: 77 })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:profile:blocked_sources:9").unwrap(),
            RpcQuery::Profile(ProfileQuery::BlockedSources { profile_id: 9 })
        );
        assert_eq!(
            RpcQuery::parse_strict(lan_sync::CMD_RESULT_LAN_SYNC_SYNC_NOW).unwrap(),
            RpcQuery::Result(RpcResultQuery::LanSyncSyncNow)
        );
        assert_eq!(
            RpcQuery::parse_strict(yt_download::QUERY_YT_DOWNLOAD_STATUS).unwrap(),
            RpcQuery::YtDownload(YtDownloadQuery::Status)
        );
        assert_eq!(
            RpcQuery::parse_strict(yt_download::QUERY_YT_DOWNLOAD_LIST).unwrap(),
            RpcQuery::YtDownload(YtDownloadQuery::List)
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_cmd_result__:yt_download:req42").unwrap(),
            RpcQuery::Result(RpcResultQuery::YtDownload {
                raw_key: "__fira_cmd_result__:yt_download:req42".to_string(),
            })
        );
    }

    #[test]
    fn parses_playback_offline_library_and_profile_commands() {
        assert_eq!(RpcCommand::parse("ui.language", "en").unwrap(), None);

        assert_eq!(
            RpcCommand::parse_strict(
                playback_diagnostics::CMD_PLAYBACK_STOP_SESSION,
                r#"{"uri":"http://127.0.0.1:1234/stream/t/v.mkv","position_ms":42000}"#,
            )
            .unwrap(),
            RpcCommand::Playback(PlaybackCommand::StopSession {
                uri: "http://127.0.0.1:1234/stream/t/v.mkv".to_string(),
                position_ms: Some(42_000),
            })
        );
        assert_eq!(
            RpcCommand::parse_strict(CMD_OFFLINE_RECONCILE_NETWORK, "").unwrap(),
            RpcCommand::Offline(OfflineCommand::ReconcileNetwork)
        );
        assert_eq!(
            RpcCommand::parse_strict(CMD_RESCAN_SOURCE, "12:0").unwrap(),
            RpcCommand::Library(LibraryCommand::RescanSource {
                source_id: 12,
                force: false,
            })
        );
        assert_eq!(
            RpcCommand::parse_strict(CMD_SCAN_CANCEL, r#"{"source_id":5}"#).unwrap(),
            RpcCommand::Library(LibraryCommand::ScanCancel { source_id: Some(5) })
        );
        assert_eq!(
            RpcCommand::parse_strict(
                CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX,
                r#"{"profile_id":2,"blocked_source_ids":[3,8]}"#,
            )
            .unwrap(),
            RpcCommand::Profile(ProfileCommand::SetBlockedSources {
                profile_id: 2,
                blocked_source_ids: vec![3, 8],
            })
        );
        assert_eq!(
            RpcCommand::parse_strict(
                yt_download::CMD_YT_DOWNLOAD_PROBE,
                r#"{"reqId":"r1","url":"https://example.com/v"}"#,
            )
            .unwrap(),
            RpcCommand::YtDownload(YtDownloadCommand::Delegated {
                key: yt_download::CMD_YT_DOWNLOAD_PROBE.to_string(),
                payload: r#"{"reqId":"r1","url":"https://example.com/v"}"#.to_string(),
            })
        );
        assert_eq!(
            RpcCommand::parse_strict("__fira_cmd__:yt_download:bogus", "{}")
                .unwrap_err()
                .code,
            RpcErrorCode::UnknownOperation
        );
    }

    #[test]
    fn strict_parser_emits_structured_error_codes_and_versioned_envelopes() {
        let invalid_key = RpcQuery::parse_strict("plain.setting").unwrap_err();
        assert_eq!(invalid_key.code, RpcErrorCode::InvalidKey);

        let unknown_ns = RpcQuery::parse_strict("__fira_query__:nonexistent:op").unwrap_err();
        assert_eq!(unknown_ns.code, RpcErrorCode::UnknownNamespace);

        let unknown_op = RpcQuery::parse_strict("__fira_query__:playback:bogus").unwrap_err();
        assert_eq!(unknown_op.code, RpcErrorCode::UnknownOperation);

        let bad_payload =
            RpcQuery::parse_strict("__fira_query__:media:overlay:not_a_num").unwrap_err();
        assert_eq!(bad_payload.code, RpcErrorCode::InvalidPayload);

        let bad_cmd = RpcCommand::parse_strict(CMD_RESCAN_SOURCE, "abc").unwrap_err();
        assert_eq!(bad_cmd.code, RpcErrorCode::InvalidPayload);

        let ok_env = RpcEnvelope::ok(vec![1_i64, 2, 3]);
        assert_eq!(ok_env.version, RPC_SCHEMA_VERSION);
        assert!(ok_env.ok);
        assert_eq!(ok_env.data, Some(vec![1, 2, 3]));
        assert!(ok_env.error.is_none());

        let err_env: RpcEnvelope<()> =
            RpcEnvelope::from_fira_result(Err(FiraError::not_found("missing item")));
        assert_eq!(err_env.version, RPC_SCHEMA_VERSION);
        assert!(!err_env.ok);
        assert_eq!(
            err_env.error.as_ref().map(|e| e.code),
            Some(RpcErrorCode::NotFound)
        );
        let roundtrip: RpcEnvelope<()> =
            serde_json::from_str(&serde_json::to_string(&err_env).unwrap()).unwrap();
        assert_eq!(roundtrip, err_env);
    }

    #[test]
    fn parses_disk_cache_and_search_persons_rpcs() {
        assert_eq!(
            RpcQuery::parse_strict(stream_proxy::QUERY_PLAYBACK_CACHE_STATS).unwrap(),
            RpcQuery::Playback(PlaybackQuery::CacheStats)
        );
        assert_eq!(
            RpcQuery::parse_strict(stream_proxy::QUERY_PLAYBACK_CACHE_CONFIG).unwrap(),
            RpcQuery::Playback(PlaybackQuery::CacheConfig)
        );
        assert_eq!(
            RpcQuery::parse_strict(stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR).unwrap(),
            RpcQuery::Result(RpcResultQuery::PlaybackCacheClear {
                raw_key: stream_proxy::CMD_RESULT_PLAYBACK_CACHE_CLEAR.to_string(),
            })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_cmd_result__:playback:cache_clear:r7").unwrap(),
            RpcQuery::Result(RpcResultQuery::PlaybackCacheClear {
                raw_key: "__fira_cmd_result__:playback:cache_clear:r7".to_string(),
            })
        );
        assert_eq!(
            RpcQuery::parse_strict(
                r#"__fira_query__:library:search_persons:{"query":"Nolan","limit":8,"profile_id":2}"#,
            )
            .unwrap(),
            RpcQuery::Library(LibraryQuery::SearchPersons {
                query: "Nolan".to_string(),
                limit: Some(8),
                profile_id: Some(2),
            })
        );
        assert_eq!(
            RpcQuery::parse_strict("__fira_query__:library:search_persons:{bad")
                .unwrap_err()
                .code,
            RpcErrorCode::InvalidPayload
        );
        assert_eq!(
            RpcCommand::parse_strict(
                stream_proxy::CMD_PLAYBACK_CACHE_SET_METERED,
                r#"{"metered":true,"reset_counters":true}"#,
            )
            .unwrap(),
            RpcCommand::Playback(PlaybackCommand::CacheSetMetered {
                metered: true,
                reset_counters: true,
            })
        );
        assert_eq!(
            RpcCommand::parse_strict(stream_proxy::CMD_PLAYBACK_CACHE_SET_METERED, "false")
                .unwrap(),
            RpcCommand::Playback(PlaybackCommand::CacheSetMetered {
                metered: false,
                reset_counters: false,
            })
        );
        assert_eq!(
            RpcCommand::parse_strict(
                stream_proxy::CMD_PLAYBACK_CACHE_CLEAR,
                r#"{"req_id":"r7","include_pinned":true}"#,
            )
            .unwrap(),
            RpcCommand::Playback(PlaybackCommand::CacheClear {
                req_id: Some("r7".to_string()),
                include_pinned: true,
            })
        );
    }

    #[tokio::test]
    async fn cache_rpcs_and_reset_all_data_sync_with_disk_cache_and_sqlite() {
        let dir = std::env::temp_dir().join(format!("fira_rpc_cache_{}", uuid::Uuid::new_v4()));
        let core = FiraCore::open(&dir, None).await.unwrap();

        let cfg_raw = core
            .get_setting(stream_proxy::QUERY_PLAYBACK_CACHE_CONFIG.to_string())
            .await
            .unwrap()
            .unwrap();
        let cfg: stream_proxy::DiskCacheConfigSnapshot = serde_json::from_str(&cfg_raw).unwrap();
        assert!(cfg.enabled);
        assert_eq!(cfg.max_gb, 2);
        assert_eq!(cfg.cellular_cap_mb, 50);
        assert_eq!(cfg.quota_options_gb, vec![1, 2, 5, 10, 20]);

        core.set_setting(
            stream_proxy::CMD_PLAYBACK_CACHE_SET_CONFIG.to_string(),
            r#"{"enabled":true,"max_gb":5,"cellular_cap_mb":100,"metered_active":true}"#
                .to_string(),
        )
        .await
        .unwrap();
        assert_eq!(
            core.get_setting(SETTING_PLAYBACK_CACHE_MAX_GB.to_string())
                .await
                .unwrap()
                .as_deref(),
            Some("5")
        );
        assert_eq!(
            core.get_setting(SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB.to_string())
                .await
                .unwrap()
                .as_deref(),
            Some("100")
        );

        let stats_raw = core
            .get_setting(stream_proxy::QUERY_PLAYBACK_CACHE_STATS.to_string())
            .await
            .unwrap()
            .unwrap();
        let stats: stream_proxy::DiskCacheStatsSnapshot = serde_json::from_str(&stats_raw).unwrap();
        assert!(stats.metered_active);
        assert_eq!(stats.max_gb, 5);
        assert_eq!(stats.cellular_cap_mb, 100);

        // Seed a file inside playback_cache via proxy, clear with req_id, verify result.
        let src_dir = dir.join("media");
        std::fs::create_dir_all(&src_dir).unwrap();
        std::fs::write(
            src_dir.join("seed.mkv"),
            vec![0x33u8; stream_proxy::DISK_BLOCK_SIZE as usize],
        )
        .unwrap();
        let vfs = std::sync::Arc::new(fira_vfs::LocalVfs::new(&src_dir).unwrap());
        let url = core
            .proxy
            .register_video_cached(
                vfs,
                fira_vfs::VfsPath::parse("seed.mkv").unwrap(),
                Some(stream_proxy::DISK_BLOCK_SIZE),
                Some("vfs:s1:/seed.mkv:1048576:1".to_string()),
            )
            .await
            .unwrap();
        let _ = reqwest::Client::new()
            .get(&url)
            .header(reqwest::header::RANGE, "bytes=0-1048575")
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert!(core.proxy.disk_cache_stats().used_bytes >= stream_proxy::DISK_BLOCK_SIZE);

        core.set_setting(
            stream_proxy::CMD_PLAYBACK_CACHE_CLEAR.to_string(),
            r#"{"req_id":"c1","include_pinned":true}"#.to_string(),
        )
        .await
        .unwrap();
        let clear_raw = core
            .get_setting("__fira_cmd_result__:playback:cache_clear:c1".to_string())
            .await
            .unwrap()
            .unwrap();
        let clear_report: stream_proxy::DiskCacheClearReport =
            serde_json::from_str(&clear_raw).unwrap();
        assert_eq!(clear_report.freed_bytes, stream_proxy::DISK_BLOCK_SIZE);
        assert_eq!(clear_report.removed_blocks, 1);

        // Populate again and verify reset_all_data wipes playback_cache/.
        let _ = reqwest::Client::new()
            .get(&url)
            .header(reqwest::header::RANGE, "bytes=0-1048575")
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert!(core.proxy.disk_cache_stats().used_bytes >= stream_proxy::DISK_BLOCK_SIZE);
        core.reset_all_data().await.unwrap();
        assert_eq!(core.proxy.disk_cache_stats().used_bytes, 0);
        assert_eq!(core.proxy.disk_cache_stats().block_count, 0);

        // Verify search_persons RPC returns [] on empty query.
        let empty_raw = core
            .get_setting(r#"__fira_query__:library:search_persons:{"query":"   "}"#.to_string())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(empty_raw, "[]");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
