// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HTTP routes and JSON API handlers for `fira-node`.

use crate::auth::{bearer_auth_middleware, BearerAuth};
use crate::config::NodeConfig;
use crate::scanner::{
    trickplay_bif_path_for, trickplay_fallback_bif_path, ScanManager, ScanRunResult, ScanStatus,
};
use crate::sync_hub::SyncHub;
use crate::syncplay::{
    normalize_room_code, CreateRoomRequest, CreateRoomResponse, RoomInfoResponse, SyncPlayHub,
};
use crate::transcode::{
    content_type_for_segment, rewrite_hls_playlist_uris, validate_media_input_path,
    HlsSegmentFormat, HwAccelCapabilities, QualityPreset, TranscodeManager, TranscodeSessionInfo,
};
use crate::web_ui::serve_web_dashboard;
use axum::body::Body;
use axum::extract::ws::WebSocketUpgrade;
use axum::extract::{ConnectInfo, FromRequestParts, Path as AxumPath, Query, State};
use axum::http::request::Parts;
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::middleware;
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::{Json, Router};
use bytes::Bytes;
use fira_core::FiraCore;
use fira_library::{
    CreateProfileInput, GenreCount, IntroSegmentRecord, LibraryHealthReport, MediaItemDetail,
    MediaVersionEntry, PersonDetail, ProfileWatchProgress, SaveProfileProgressInput, UserProfile,
};
use fira_sync::{HttpPullRequest, HttpPullResponse, HttpPushRequest, HttpPushResponse};
use fira_types::{
    ErrorCode, FiraError, MediaItemId, MediaItemSummary, MediaKind, PlaybackTarget, SourceKind,
    StreamKind,
};
use futures_util::Stream;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::{HashMap, VecDeque};
use std::io::SeekFrom;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::str::FromStr;
use std::sync::{Arc, Mutex as StdMutex};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::net::TcpStream;
use tokio_util::io::ReaderStream;

/// HTTP header selecting a family profile (`id` or `uid`) for scoped catalog & progress queries.
pub const PROFILE_HEADER: &str = "x-fira-profile";

/// Maximum PIN verification attempts allowed per client IP within [`PIN_RATE_LIMIT_WINDOW`].
pub const PIN_RATE_LIMIT_MAX_ATTEMPTS: usize = 5;
/// Sliding window duration for per-IP PIN brute-force rate limiting.
pub const PIN_RATE_LIMIT_WINDOW: Duration = Duration::from_secs(60);
/// Hard cap on tracked client IP buckets to prevent unbounded memory growth.
const PIN_RATE_LIMIT_MAX_KEYS: usize = 4096;
/// Maximum HTTP response header bytes buffered when relaying a loopback proxy stream.
const MAX_LOOPBACK_RESPONSE_HEADER_BYTES: usize = 16 * 1024;

/// Per-IP sliding-window rate limiter protecting `/api/v1/profiles/{id}/verify-pin`.
#[derive(Debug)]
pub struct PinRateLimiter {
    max_attempts: usize,
    window: Duration,
    buckets: StdMutex<HashMap<String, VecDeque<Instant>>>,
}

impl Default for PinRateLimiter {
    fn default() -> Self {
        Self::new(PIN_RATE_LIMIT_MAX_ATTEMPTS, PIN_RATE_LIMIT_WINDOW)
    }
}

impl PinRateLimiter {
    /// Construct a PIN rate limiter with explicit max attempts and sliding window.
    pub fn new(max_attempts: usize, window: Duration) -> Self {
        Self {
            max_attempts: max_attempts.max(1),
            window: window.max(Duration::from_secs(1)),
            buckets: StdMutex::new(HashMap::new()),
        }
    }

    /// Record an attempt for `key` or return `Err(retry_after_secs)` when rate-limited.
    pub fn check_and_record(&self, key: &str) -> Result<(), u64> {
        let now = Instant::now();
        let Ok(mut map) = self.buckets.lock() else {
            return Ok(());
        };
        if map.len() >= PIN_RATE_LIMIT_MAX_KEYS && !map.contains_key(key) {
            map.retain(|_, q| {
                while q
                    .front()
                    .is_some_and(|ts| now.saturating_duration_since(*ts) >= self.window)
                {
                    q.pop_front();
                }
                !q.is_empty()
            });
            if map.len() >= PIN_RATE_LIMIT_MAX_KEYS {
                if let Some(evict_key) = map.keys().next().cloned() {
                    map.remove(&evict_key);
                }
            }
        }
        let q = map.entry(key.to_string()).or_default();
        while q
            .front()
            .is_some_and(|ts| now.saturating_duration_since(*ts) >= self.window)
        {
            q.pop_front();
        }
        if q.len() >= self.max_attempts {
            let oldest = q.front().copied().unwrap_or(now);
            let remaining = self
                .window
                .saturating_sub(now.saturating_duration_since(oldest));
            return Err(remaining.as_secs().max(1));
        }
        q.push_back(now);
        Ok(())
    }

    /// Reset attempts for `key` after a successful PIN verification.
    pub fn clear(&self, key: &str) {
        if let Ok(mut map) = self.buckets.lock() {
            map.remove(key);
        }
    }
}

/// Client IP extractor resilient in both live TCP servers (`ConnectInfo`) and `tower::ServiceExt::oneshot` tests.
struct ClientIp(String);

impl<S> FromRequestParts<S> for ClientIp
where
    S: Send + Sync,
{
    type Rejection = std::convert::Infallible;

    async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, Self::Rejection> {
        let connect_ip = parts
            .extensions
            .get::<ConnectInfo<SocketAddr>>()
            .map(|ci| ci.0.ip());

        // Only consult proxy headers when there is no non-loopback direct peer address
        // (e.g. behind a local reverse proxy or in unit tests), preventing IP spoofing.
        let allow_forwarded = connect_ip.is_none_or(|ip| ip.is_loopback());
        if allow_forwarded {
            if let Some(xff) = parts
                .headers
                .get("x-forwarded-for")
                .and_then(|v| v.to_str().ok())
                .and_then(|raw| raw.split(',').next())
                .map(str::trim)
                .filter(|s| !s.is_empty() && s.len() <= 64)
            {
                return Ok(Self(xff.to_string()));
            }
            if let Some(real_ip) = parts
                .headers
                .get("x-real-ip")
                .and_then(|v| v.to_str().ok())
                .map(str::trim)
                .filter(|s| !s.is_empty() && s.len() <= 64)
            {
                return Ok(Self(real_ip.to_string()));
            }
        }

        if let Some(ip) = connect_ip {
            return Ok(Self(ip.to_string()));
        }
        Ok(Self("local".to_string()))
    }
}

/// Shared state passed to all `fira-node` HTTP handlers.
#[derive(Clone)]
pub struct AppState {
    /// Immutable node configuration.
    pub config: Arc<NodeConfig>,
    /// Server startup instant for uptime calculation.
    pub started_at: Instant,
    /// Shared Fira Player Rust core.
    pub core: FiraCore,
    /// Persistent remote sync hub (`NOD-04`).
    pub sync_hub: Arc<SyncHub>,
    /// Real-time SyncPlay Watch-Together room hub.
    pub syncplay: Arc<SyncPlayHub>,
    /// Background & manual library scan manager (`NOD-02`).
    pub scanner: Arc<ScanManager>,
    /// Adaptive hardware HLS transcoder manager (`NOD-03`).
    pub transcoder: Arc<TranscodeManager>,
    /// Detected FFmpeg / hardware acceleration capabilities.
    pub hwaccel_caps: HwAccelCapabilities,
    /// Shared Bearer & session-scoped HLS token verifier.
    pub auth: Arc<BearerAuth>,
    /// Per-IP rate limiter for profile PIN verification.
    pub pin_rate_limiter: Arc<PinRateLimiter>,
}

/// Structured HTTP error response (never leaks secrets or raw internal paths).
#[derive(Debug)]
pub struct ApiError {
    status: StatusCode,
    code: &'static str,
    message: String,
}

impl ApiError {
    fn new(status: StatusCode, code: &'static str, message: impl Into<String>) -> Self {
        Self {
            status,
            code,
            message: message.into(),
        }
    }

    fn bad_request(message: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, "invalid_argument", message)
    }

    fn not_found(message: impl Into<String>) -> Self {
        Self::new(StatusCode::NOT_FOUND, "not_found", message)
    }
}

impl From<FiraError> for ApiError {
    fn from(err: FiraError) -> Self {
        let (status, code) = match err.code {
            ErrorCode::InvalidArgument => (StatusCode::BAD_REQUEST, "invalid_argument"),
            ErrorCode::NotFound => (StatusCode::NOT_FOUND, "not_found"),
            ErrorCode::Auth => (StatusCode::UNAUTHORIZED, "unauthorized"),
            ErrorCode::PermissionDenied => (StatusCode::FORBIDDEN, "permission_denied"),
            ErrorCode::RateLimited => (StatusCode::TOO_MANY_REQUESTS, "rate_limited"),
            ErrorCode::Unsupported => (StatusCode::NOT_IMPLEMENTED, "unsupported"),
            ErrorCode::Network => (StatusCode::BAD_GATEWAY, "network_error"),
            _ => (StatusCode::INTERNAL_SERVER_ERROR, "internal_error"),
        };
        Self::new(status, code, err.message)
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (
            self.status,
            Json(json!({
                "error": self.code,
                "message": self.message,
            })),
        )
            .into_response()
    }
}

/// Build the complete Axum [`Router`] with Bearer authentication middleware.
pub fn build_router(state: AppState) -> Router {
    let auth = Arc::clone(&state.auth);

    Router::new()
        .route("/", get(serve_web_dashboard))
        .route("/web", get(serve_web_dashboard))
        .route("/web/vendor/hls.min.js", get(serve_local_hls_js))
        .route("/healthz", get(healthz))
        .route("/api/v1/info", get(node_info))
        .route("/api/v1/sources", get(list_sources))
        .route("/api/v1/profiles", get(list_profiles).post(create_profile))
        .route("/api/v1/profiles/{id}", delete(delete_profile))
        .route("/api/v1/profiles/{id}/verify-pin", post(verify_profile_pin))
        .route(
            "/api/v1/profiles/{id}/progress",
            get(list_profile_progress).post(save_profile_progress),
        )
        .route("/api/v1/library/summary", get(library_summary))
        .route("/api/v1/library/health", get(library_health))
        .route("/api/v1/library/items", get(list_items))
        .route("/api/v1/library/continue", get(list_continue_watching))
        .route("/api/v1/items", get(list_items))
        .route("/api/v1/items/{id}", get(get_item_detail))
        .route("/api/v1/items/{id}/stream", get(stream_item_direct))
        .route("/api/v1/items/{id}/subtitles", get(list_item_subtitles))
        .route(
            "/api/v1/items/{id}/subtitles/{index}",
            get(get_item_subtitle),
        )
        .route("/api/v1/items/{id}/artwork/{kind}", get(get_item_artwork))
        .route("/api/v1/items/{id}/trickplay.bif", get(get_item_trickplay))
        .route("/api/v1/items/{id}/versions", get(list_item_versions))
        .route(
            "/api/v1/items/{id}/intro-segments",
            get(list_item_intro_segments),
        )
        .route("/api/v1/genres", get(list_genres))
        .route("/api/v1/people/{id}", get(get_person_detail))
        .route("/api/v1/scan", post(trigger_scan))
        .route("/api/sync/v1/push", post(sync_push))
        .route("/api/sync/v1/pull", post(sync_pull))
        .route("/api/sync/v1/devices", get(sync_devices))
        .route("/api/syncplay/v1/rooms", post(create_syncplay_room))
        .route("/api/syncplay/v1/rooms/{code}", get(get_syncplay_room))
        .route("/api/syncplay/v1/ws/{code}", get(syncplay_ws_upgrade))
        .route("/api/v1/transcode/sessions", post(create_transcode_session))
        .route(
            "/api/v1/transcode/{id}/master.m3u8",
            get(get_transcode_master),
        )
        .route(
            "/api/v1/transcode/{id}/{segment}",
            get(get_transcode_segment),
        )
        .route("/api/v1/transcode/{id}", delete(delete_transcode_session))
        .layer(middleware::from_fn_with_state(auth, bearer_auth_middleware))
        .with_state(state)
}

/// Optional same-origin `hls.min.js` loader from `<data_dir>/web/hls.min.js` (zero external CDN).
async fn serve_local_hls_js(State(state): State<AppState>) -> Result<Response, ApiError> {
    let web_dir = state.config.data_dir.join("web");
    let candidate = web_dir.join("hls.min.js");
    let resolved = tokio::task::spawn_blocking(move || -> Option<PathBuf> {
        let canon_dir = std::fs::canonicalize(&web_dir).ok()?;
        let canon_file = std::fs::canonicalize(&candidate).ok()?;
        if canon_file.starts_with(&canon_dir) && canon_file.is_file() {
            Some(canon_file)
        } else {
            None
        }
    })
    .await
    .ok()
    .flatten();

    let Some(path) = resolved else {
        return Err(ApiError::not_found("local hls.min.js not installed"));
    };
    let bytes = tokio::fs::read(&path)
        .await
        .map_err(|_| ApiError::not_found("local hls.min.js not readable"))?;
    Response::builder()
        .status(StatusCode::OK)
        .header(
            header::CONTENT_TYPE,
            "application/javascript; charset=utf-8",
        )
        .header(header::CACHE_CONTROL, "public, max-age=3600")
        .header(header::X_CONTENT_TYPE_OPTIONS, "nosniff")
        .body(Body::from(bytes))
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })
}

#[derive(Debug, Serialize)]
struct HealthResponse {
    status: &'static str,
    service: &'static str,
    version: &'static str,
    uptime_secs: u64,
}

async fn healthz(State(state): State<AppState>) -> Json<HealthResponse> {
    Json(HealthResponse {
        status: "ok",
        service: "fira-node",
        version: env!("CARGO_PKG_VERSION"),
        uptime_secs: state.started_at.elapsed().as_secs(),
    })
}

#[derive(Debug, Serialize)]
struct NodeInfoResponse {
    service: &'static str,
    version: &'static str,
    uptime_secs: u64,
    auth_enabled: bool,
    hwaccel: HwAccelCapabilities,
    library: LibraryCounts,
    scan: ScanStatus,
    sync_devices: usize,
    active_transcode_sessions: usize,
    active_syncplay_rooms: usize,
}

#[derive(Debug, Serialize)]
struct LibraryCounts {
    movies: u64,
    series: u64,
    episodes: u64,
    total_bytes: u64,
    sources: usize,
}

async fn node_info(State(state): State<AppState>) -> Result<Json<NodeInfoResponse>, ApiError> {
    let stats = state.core.viewing_stats(1).await?;
    let sources = state.core.library().list_sources().await?.len();
    let scan = state.scanner.status().await;
    let sync_devices = state.sync_hub.list_devices().await?.len();
    let active_transcode_sessions = state.transcoder.active_session_count().await;
    let active_syncplay_rooms = state.syncplay.active_room_count().await;

    Ok(Json(NodeInfoResponse {
        service: "fira-node",
        version: env!("CARGO_PKG_VERSION"),
        uptime_secs: state.started_at.elapsed().as_secs(),
        auth_enabled: state.config.token.is_some(),
        hwaccel: state.hwaccel_caps.clone(),
        library: LibraryCounts {
            movies: stats.total_movies,
            series: stats.total_series,
            episodes: stats.total_episodes,
            total_bytes: stats.total_library_bytes,
            sources,
        },
        scan,
        sync_devices,
        active_transcode_sessions,
        active_syncplay_rooms,
    }))
}

#[derive(Debug, Serialize)]
struct LibrarySummaryResponse {
    total_movies: u64,
    total_series: u64,
    total_episodes: u64,
    watched_count: u64,
    favorite_count: u64,
    total_watch_ms: u64,
    total_library_bytes: u64,
    uhd_4k_count: u64,
    hdr_count: u64,
    sources_count: usize,
    scan: ScanStatus,
}

async fn library_summary(
    State(state): State<AppState>,
) -> Result<Json<LibrarySummaryResponse>, ApiError> {
    let stats = state.core.viewing_stats(5).await?;
    let sources_count = state.core.library().list_sources().await?.len();
    let scan = state.scanner.status().await;

    Ok(Json(LibrarySummaryResponse {
        total_movies: stats.total_movies,
        total_series: stats.total_series,
        total_episodes: stats.total_episodes,
        watched_count: stats.watched_count,
        favorite_count: stats.favorite_count,
        total_watch_ms: stats.total_watch_ms,
        total_library_bytes: stats.total_library_bytes,
        uhd_4k_count: stats.uhd_4k_count,
        hdr_count: stats.hdr_count,
        sources_count,
        scan,
    }))
}

#[derive(Debug, Deserialize)]
struct HealthQuery {
    limit: Option<u32>,
}

async fn library_health(
    State(state): State<AppState>,
    Query(query): Query<HealthQuery>,
) -> Result<Json<LibraryHealthReport>, ApiError> {
    let limit = query.limit.unwrap_or(100).clamp(1, 500);
    let report = state.core.health_report(limit).await?;
    Ok(Json(report))
}

#[derive(Debug, Deserialize)]
struct ItemsQuery {
    kind: Option<String>,
    q: Option<String>,
    limit: Option<u32>,
    offset: Option<u32>,
}

#[derive(Debug, Serialize)]
struct ItemsResponse {
    items: Vec<MediaItemSummary>,
    count: usize,
    limit: u32,
    offset: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    profile_id: Option<i64>,
}

async fn resolve_optional_profile(
    state: &AppState,
    headers: &HeaderMap,
) -> Result<Option<UserProfile>, ApiError> {
    let Some(raw) = headers.get(PROFILE_HEADER) else {
        return Ok(None);
    };
    let selector = raw
        .to_str()
        .map_err(|_| ApiError::bad_request("invalid X-Fira-Profile header encoding"))?
        .trim();
    if selector.is_empty() {
        return Ok(None);
    }
    let profile = state.core.library().resolve_profile(selector).await?;
    Ok(Some(profile))
}

async fn list_items(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<ItemsQuery>,
) -> Result<Json<ItemsResponse>, ApiError> {
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let offset = query.offset.unwrap_or(0);
    let kind = match query
        .kind
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(raw) => Some(MediaKind::parse(raw).ok_or_else(|| {
            ApiError::bad_request(format!(
                "unsupported kind '{raw}' (expected movie|series|season|episode|other)"
            ))
        })?),
        None => None,
    };
    let q = query
        .q
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);

    let profile = resolve_optional_profile(&state, &headers).await?;
    let (items, profile_id) = if let Some(prof) = profile {
        let items = state
            .core
            .library()
            .list_media_for_profile(prof.id, kind, q, limit, offset)
            .await?;
        (items, Some(prof.id))
    } else if let Some(ref search_q) = q {
        (
            state.core.library().search_media(search_q, limit).await?,
            None,
        )
    } else {
        (
            state.core.library().list_media(kind, limit, offset).await?,
            None,
        )
    };

    let count = items.len();
    Ok(Json(ItemsResponse {
        items,
        count,
        limit,
        offset,
        profile_id,
    }))
}

#[derive(Debug, Deserialize)]
struct ContinueQuery {
    limit: Option<u32>,
}

#[derive(Debug, Serialize)]
struct ContinueWatchingResponse {
    items: Vec<MediaItemSummary>,
    count: usize,
    limit: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    profile_id: Option<i64>,
}

async fn list_continue_watching(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<ContinueQuery>,
) -> Result<Json<ContinueWatchingResponse>, ApiError> {
    let limit = query.limit.unwrap_or(20).clamp(1, 100);
    let profile = resolve_optional_profile(&state, &headers).await?;
    let (items, profile_id) = if let Some(prof) = profile {
        let items = state
            .core
            .library()
            .list_continue_watching_for_profile(prof.id, limit)
            .await?;
        (items, Some(prof.id))
    } else {
        (
            state.core.library().list_continue_watching(limit).await?,
            None,
        )
    };
    let count = items.len();
    Ok(Json(ContinueWatchingResponse {
        items,
        count,
        limit,
        profile_id,
    }))
}

#[derive(Debug, Serialize)]
struct SourceSummaryItem {
    id: i64,
    kind: String,
    name: String,
    enabled: bool,
    scan_mode: String,
    last_scanned_at: Option<i64>,
    last_scan_error: Option<String>,
}

#[derive(Debug, Serialize)]
struct SourcesListResponse {
    sources: Vec<SourceSummaryItem>,
    count: usize,
}

async fn list_sources(
    State(state): State<AppState>,
) -> Result<Json<SourcesListResponse>, ApiError> {
    let records = state.core.library().list_sources().await?;
    let sources: Vec<SourceSummaryItem> = records
        .into_iter()
        .map(|rec| {
            let scan_mode = rec.config.scan_mode().as_str().to_string();
            SourceSummaryItem {
                id: rec.config.id.map(|id| id.0).unwrap_or(0),
                kind: rec.config.kind.as_str().to_string(),
                name: rec.config.name,
                enabled: rec.config.enabled,
                scan_mode,
                last_scanned_at: rec.last_scanned_at,
                last_scan_error: rec.last_scan_error,
            }
        })
        .collect();
    let count = sources.len();
    Ok(Json(SourcesListResponse { sources, count }))
}

#[derive(Debug, Serialize)]
struct ProfilesListResponse {
    profiles: Vec<UserProfile>,
    count: usize,
}

async fn list_profiles(
    State(state): State<AppState>,
) -> Result<Json<ProfilesListResponse>, ApiError> {
    let profiles = state.core.library().list_profiles().await?;
    let count = profiles.len();
    Ok(Json(ProfilesListResponse { profiles, count }))
}

async fn create_profile(
    State(state): State<AppState>,
    Json(req): Json<CreateProfileInput>,
) -> Result<(StatusCode, Json<UserProfile>), ApiError> {
    let created = state.core.library().create_profile(req).await?;
    Ok((StatusCode::CREATED, Json(created)))
}

async fn delete_profile(
    State(state): State<AppState>,
    AxumPath(profile_id): AxumPath<i64>,
) -> Result<StatusCode, ApiError> {
    if state.core.library().delete_profile(profile_id).await? {
        Ok(StatusCode::NO_CONTENT)
    } else {
        Err(ApiError::not_found(format!(
            "user profile {profile_id} not found"
        )))
    }
}

#[derive(Debug, Deserialize)]
struct VerifyPinRequest {
    pin: String,
}

#[derive(Debug, Serialize)]
struct VerifyPinResponse {
    profile_id: i64,
    valid: bool,
}

async fn verify_profile_pin(
    State(state): State<AppState>,
    ClientIp(client_ip): ClientIp,
    AxumPath(profile_id): AxumPath<i64>,
    Json(req): Json<VerifyPinRequest>,
) -> Result<Response, ApiError> {
    if let Err(retry_after) = state.pin_rate_limiter.check_and_record(&client_ip) {
        return Ok((
            StatusCode::TOO_MANY_REQUESTS,
            [(header::RETRY_AFTER, retry_after.to_string())],
            Json(json!({
                "error": "rate_limited",
                "message": "too many PIN verification attempts; please retry later",
                "retry_after_secs": retry_after,
            })),
        )
            .into_response());
    }
    let valid = state
        .core
        .library()
        .verify_profile_pin(profile_id, req.pin)
        .await?;
    if valid {
        state.pin_rate_limiter.clear(&client_ip);
    }
    Ok(Json(VerifyPinResponse { profile_id, valid }).into_response())
}

#[derive(Debug, Deserialize)]
struct ProfileProgressQuery {
    limit: Option<u32>,
}

#[derive(Debug, Serialize)]
struct ProfileProgressListResponse {
    profile_id: i64,
    progress: Vec<ProfileWatchProgress>,
    count: usize,
}

async fn list_profile_progress(
    State(state): State<AppState>,
    AxumPath(profile_id): AxumPath<i64>,
    Query(query): Query<ProfileProgressQuery>,
) -> Result<Json<ProfileProgressListResponse>, ApiError> {
    let limit = query.limit.unwrap_or(100).clamp(1, 500);
    let progress = state
        .core
        .library()
        .list_profile_progress(profile_id, limit)
        .await?;
    let count = progress.len();
    Ok(Json(ProfileProgressListResponse {
        profile_id,
        progress,
        count,
    }))
}

async fn save_profile_progress(
    State(state): State<AppState>,
    AxumPath(profile_id): AxumPath<i64>,
    Json(req): Json<SaveProfileProgressInput>,
) -> Result<Json<ProfileWatchProgress>, ApiError> {
    let saved = state
        .core
        .library()
        .save_profile_progress(profile_id, req)
        .await?;
    Ok(Json(saved))
}

fn content_type_for_video_ext(raw: &str) -> &'static str {
    let trimmed = raw.trim().trim_start_matches('.');
    if trimmed.is_empty() {
        return "application/octet-stream";
    }
    let lower = trimmed.to_ascii_lowercase();
    for token in lower.split(',').map(str::trim) {
        let ct = match token {
            "mp4" | "m4v" => Some("video/mp4"),
            "webm" => Some("video/webm"),
            "mkv" | "matroska" => Some("video/x-matroska"),
            "mov" | "qt" => Some("video/quicktime"),
            "ts" | "m2ts" | "mts" | "mpegts" => Some("video/mp2t"),
            "ogv" | "ogg" => Some("video/ogg"),
            "avi" => Some("video/x-msvideo"),
            "flv" => Some("video/x-flv"),
            "wmv" | "asf" => Some("video/x-ms-wmv"),
            "mpg" | "mpeg" | "vob" => Some("video/mpeg"),
            "3gp" => Some("video/3gpp"),
            _ => None,
        };
        if let Some(found) = ct {
            return found;
        }
    }
    "application/octet-stream"
}

fn content_type_for_video_path(path: &Path) -> &'static str {
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        let ct = content_type_for_video_ext(ext);
        if ct != "application/octet-stream" {
            return ct;
        }
    }
    // Also support bare container strings such as "mkv", "mp4", or "m2ts" passed via Path::new(&container).
    if let Some(raw) = path.to_str() {
        if !raw.contains('/') && !raw.contains('\\') {
            return content_type_for_video_ext(raw);
        }
    }
    "application/octet-stream"
}

fn content_type_for_playback_target(container: &str, uri: &str) -> &'static str {
    let by_container = content_type_for_video_ext(container);
    if by_container != "application/octet-stream" {
        return by_container;
    }
    let path_only = uri.split(['?', '#']).next().unwrap_or("");
    if !path_only.is_empty() {
        let by_uri = content_type_for_video_path(Path::new(path_only));
        if by_uri != "application/octet-stream" {
            return by_uri;
        }
    }
    "application/octet-stream"
}

fn parse_byte_range(header_val: &str, total: u64) -> Option<(u64, u64)> {
    if total == 0 {
        return None;
    }
    let spec = header_val.trim().strip_prefix("bytes=")?;
    let first = spec.split(',').next()?.trim();
    let (start_s, end_s) = first.split_once('-')?;
    if start_s.is_empty() {
        let suffix: u64 = end_s.trim().parse().ok()?;
        if suffix == 0 {
            return None;
        }
        let start = total.saturating_sub(suffix);
        Some((start, total - 1))
    } else {
        let start: u64 = start_s.trim().parse().ok()?;
        if start >= total {
            return None;
        }
        let end = if end_s.trim().is_empty() {
            total - 1
        } else {
            end_s.trim().parse::<u64>().ok()?.min(total - 1)
        };
        if start > end {
            return None;
        }
        Some((start, end))
    }
}

fn release_target_proxy_urls(core: &FiraCore, uris: &[String]) {
    let proxy = core.proxy();
    for uri in uris {
        let _ = proxy.release_stream_url(uri);
    }
}

fn collect_proxy_urls(target: &PlaybackTarget) -> Vec<String> {
    let mut urls = Vec::new();
    if target.via_proxy && !target.uri.is_empty() {
        urls.push(target.uri.clone());
    }
    for sub in &target.external_subtitles {
        if is_loopback_http_uri(&sub.uri) {
            urls.push(sub.uri.clone());
        }
    }
    urls
}

fn is_loopback_http_uri(uri: &str) -> bool {
    parse_loopback_http_uri(uri).is_some()
}

fn parse_loopback_http_uri(uri: &str) -> Option<(u16, String)> {
    let rest = uri.strip_prefix("http://")?;
    let (authority, path_and_query) = match rest.find('/') {
        Some(idx) => (&rest[..idx], &rest[idx..]),
        None => (rest, "/"),
    };
    let (host, port_str) = authority.rsplit_once(':')?;
    if host != "127.0.0.1" && host != "localhost" && host != "[::1]" {
        return None;
    }
    let port: u16 = port_str.parse().ok()?;
    if port == 0
        || path_and_query
            .bytes()
            .any(|b| b == b'\r' || b == b'\n' || b == 0)
    {
        return None;
    }
    Some((port, path_and_query.to_string()))
}

struct LoopbackProxyRelayStream {
    initial: Option<Bytes>,
    inner: ReaderStream<TcpStream>,
    core: FiraCore,
    proxy_urls: Vec<String>,
}

impl Drop for LoopbackProxyRelayStream {
    fn drop(&mut self) {
        release_target_proxy_urls(&self.core, &self.proxy_urls);
    }
}

impl Stream for LoopbackProxyRelayStream {
    type Item = std::io::Result<Bytes>;

    fn poll_next(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        let this = self.get_mut();
        if let Some(buf) = this.initial.take() {
            if !buf.is_empty() {
                return Poll::Ready(Some(Ok(buf)));
            }
        }
        Pin::new(&mut this.inner).poll_next(cx)
    }
}

async fn proxy_loopback_http_stream(
    core: &FiraCore,
    uri: &str,
    proxy_urls_to_release: Vec<String>,
    req_headers: &HeaderMap,
    fallback_content_type: &str,
) -> Result<Response, ApiError> {
    struct Guard<'a> {
        core: &'a FiraCore,
        urls: Vec<String>,
        armed: bool,
    }
    impl Drop for Guard<'_> {
        fn drop(&mut self) {
            if self.armed {
                release_target_proxy_urls(self.core, &self.urls);
            }
        }
    }

    let mut guard = Guard {
        core,
        urls: proxy_urls_to_release,
        armed: true,
    };

    let Some((port, path_and_query)) = parse_loopback_http_uri(uri) else {
        return Err(ApiError::new(
            StatusCode::BAD_GATEWAY,
            "invalid_proxy_stream",
            "remote stream URI is not a valid internal loopback proxy endpoint",
        ));
    };

    let mut stream = TcpStream::connect(("127.0.0.1", port)).await.map_err(|e| {
        ApiError::new(
            StatusCode::BAD_GATEWAY,
            "network_error",
            format!("failed to connect to internal stream proxy: {e}"),
        )
    })?;

    let mut request_head =
        format!("GET {path_and_query} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n");
    if let Some(range) = req_headers
        .get(header::RANGE)
        .and_then(|v| v.to_str().ok())
        .map(str::trim)
        .filter(|r| !r.is_empty() && !r.bytes().any(|b| b == b'\r' || b == b'\n' || b == 0))
    {
        request_head.push_str("Range: ");
        request_head.push_str(range);
        request_head.push_str("\r\n");
    }
    request_head.push_str("\r\n");

    stream
        .write_all(request_head.as_bytes())
        .await
        .map_err(|e| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "network_error",
                format!("failed writing loopback proxy request: {e}"),
            )
        })?;

    let mut head_buf = Vec::with_capacity(1024);
    let mut tmp = [0u8; 2048];
    let header_end = loop {
        let n = stream.read(&mut tmp).await.map_err(|e| {
            ApiError::new(
                StatusCode::BAD_GATEWAY,
                "network_error",
                format!("failed reading loopback proxy response: {e}"),
            )
        })?;
        if n == 0 {
            return Err(ApiError::new(
                StatusCode::BAD_GATEWAY,
                "network_error",
                "internal stream proxy closed connection before response headers",
            ));
        }
        head_buf.extend_from_slice(&tmp[..n]);
        if let Some(pos) = head_buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos;
        }
        if head_buf.len() > MAX_LOOPBACK_RESPONSE_HEADER_BYTES {
            return Err(ApiError::new(
                StatusCode::BAD_GATEWAY,
                "network_error",
                "internal stream proxy response headers too large",
            ));
        }
    };

    let head_str = String::from_utf8_lossy(&head_buf[..header_end]);
    let mut lines = head_str.split("\r\n");
    let status_line = lines.next().unwrap_or("");
    let status_code = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|code| code.parse::<u16>().ok())
        .and_then(|code| StatusCode::from_u16(code).ok())
        .unwrap_or(StatusCode::BAD_GATEWAY);

    let mut builder = Response::builder()
        .status(status_code)
        .header(header::CACHE_CONTROL, "private, no-store");
    let mut upstream_content_type: Option<String> = None;
    for line in lines {
        if let Some((name, val)) = line.split_once(':') {
            let trimmed_val = val.trim();
            if name.eq_ignore_ascii_case("content-type") {
                if !trimmed_val.is_empty() {
                    upstream_content_type = Some(trimmed_val.to_string());
                }
            } else if name.eq_ignore_ascii_case("content-length") {
                builder = builder.header(header::CONTENT_LENGTH, trimmed_val);
            } else if name.eq_ignore_ascii_case("content-range") {
                builder = builder.header(header::CONTENT_RANGE, trimmed_val);
            } else if name.eq_ignore_ascii_case("accept-ranges") {
                builder = builder.header(header::ACCEPT_RANGES, trimmed_val);
            }
        }
    }
    let effective_content_type = match upstream_content_type.as_deref() {
        Some(ct)
            if !ct
                .split(';')
                .next()
                .unwrap_or("")
                .trim()
                .eq_ignore_ascii_case("application/octet-stream") =>
        {
            ct
        }
        Some(ct) if fallback_content_type == "application/octet-stream" => ct,
        _ => fallback_content_type,
    };
    builder = builder.header(header::CONTENT_TYPE, effective_content_type);

    let leftover = Bytes::copy_from_slice(&head_buf[header_end + 4..]);
    guard.armed = false;
    let urls = std::mem::take(&mut guard.urls);
    let relay = LoopbackProxyRelayStream {
        initial: if leftover.is_empty() {
            None
        } else {
            Some(leftover)
        },
        inner: ReaderStream::new(stream),
        core: core.clone(),
        proxy_urls: urls,
    };

    builder.body(Body::from_stream(relay)).map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })
}

async fn stream_local_file_with_range(
    path: &Path,
    content_type: &str,
    cache_control: &str,
    headers: &HeaderMap,
) -> Result<Response, ApiError> {
    let mut file = tokio::fs::File::open(path)
        .await
        .map_err(|_| ApiError::not_found("media file not accessible"))?;
    let total = file
        .metadata()
        .await
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })?
        .len();

    if let Some(range_raw) = headers.get(header::RANGE).and_then(|v| v.to_str().ok()) {
        let Some((start, end)) = parse_byte_range(range_raw, total) else {
            return Response::builder()
                .status(StatusCode::RANGE_NOT_SATISFIABLE)
                .header(header::CONTENT_RANGE, format!("bytes */{total}"))
                .body(Body::empty())
                .map_err(|e| {
                    ApiError::new(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "internal_error",
                        e.to_string(),
                    )
                });
        };
        let len = end - start + 1;
        file.seek(SeekFrom::Start(start)).await.map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })?;
        let stream = ReaderStream::new(file.take(len));
        return Response::builder()
            .status(StatusCode::PARTIAL_CONTENT)
            .header(header::CONTENT_TYPE, content_type)
            .header(header::ACCEPT_RANGES, "bytes")
            .header(header::CONTENT_LENGTH, len.to_string())
            .header(
                header::CONTENT_RANGE,
                format!("bytes {start}-{end}/{total}"),
            )
            .header(header::CACHE_CONTROL, cache_control)
            .body(Body::from_stream(stream))
            .map_err(|e| {
                ApiError::new(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "internal_error",
                    e.to_string(),
                )
            });
    }

    let stream = ReaderStream::new(file);
    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_LENGTH, total.to_string())
        .header(header::CACHE_CONTROL, cache_control)
        .body(Body::from_stream(stream))
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })
}

async fn stream_item_direct(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let profile = resolve_optional_profile(&state, &headers).await?;
    let target = if let Some(prof) = profile {
        state
            .core
            .resolve_playback_for_profile(MediaItemId(item_id), prof.id)
            .await?
    } else {
        state.core.resolve_playback(MediaItemId(item_id)).await?
    };

    if target.via_proxy {
        let proxy_urls = collect_proxy_urls(&target);
        let fallback_ct = content_type_for_playback_target(&target.container, &target.uri);
        return proxy_loopback_http_stream(
            &state.core,
            &target.uri,
            proxy_urls,
            &headers,
            fallback_ct,
        )
        .await;
    }

    if target.uri.starts_with("http://") || target.uri.starts_with("https://") {
        return Err(ApiError::new(
            StatusCode::BAD_GATEWAY,
            "unsupported_remote_stream",
            "unproxied remote HTTP streams cannot be served via direct file stream",
        ));
    }

    let requested = PathBuf::from(&target.uri);
    let media_dirs = state.config.media_dirs.clone();
    let clean_path =
        tokio::task::spawn_blocking(move || validate_media_input_path(&requested, &media_dirs))
            .await
            .map_err(|e| {
                ApiError::new(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "internal_error",
                    e.to_string(),
                )
            })??;
    let content_type = content_type_for_video_path(&clean_path);
    stream_local_file_with_range(&clean_path, content_type, "private, no-store", &headers).await
}

async fn load_item_detail_guarded(
    state: &AppState,
    item_id: i64,
    headers: &HeaderMap,
) -> Result<(MediaItemDetail, Option<i64>), ApiError> {
    let profile = resolve_optional_profile(state, headers).await?;
    if let Some(prof) = profile {
        let detail = state
            .core
            .get_media_detail_for_profile(MediaItemId(item_id), prof.id)
            .await?;
        Ok((detail, Some(prof.id)))
    } else {
        let detail = state
            .core
            .library()
            .get_media_detail(MediaItemId(item_id))
            .await?;
        Ok((detail, None))
    }
}

async fn resolve_local_video_path_for_detail(
    state: &AppState,
    detail: &MediaItemDetail,
) -> Option<PathBuf> {
    let (Some(source_id), Some(rel_path)) = (detail.source_id, detail.file_path.as_deref()) else {
        return None;
    };
    let sources = state.core.library().list_sources().await.ok()?;
    let source = sources
        .into_iter()
        .find(|s| s.config.id == Some(source_id) && s.config.kind == SourceKind::Local)?;
    let root = PathBuf::from(source.config.addresses.first()?);
    let mut full = root;
    for seg in rel_path.split(['/', '\\']) {
        if !seg.is_empty() && seg != "." && seg != ".." {
            full.push(seg);
        }
    }
    let media_dirs = state.config.media_dirs.clone();
    tokio::task::spawn_blocking(move || validate_media_input_path(&full, &media_dirs).ok())
        .await
        .ok()
        .flatten()
}

fn validate_path_in_allowed_roots(requested: &Path, roots: &[PathBuf]) -> Option<PathBuf> {
    let canon_target = std::fs::canonicalize(requested).ok()?;
    if !canon_target.is_file() {
        return None;
    }
    for root in roots {
        if let Ok(canon_root) = std::fs::canonicalize(root) {
            if canon_target.starts_with(&canon_root) {
                return Some(canon_target);
            }
        }
    }
    None
}

fn allowed_asset_roots(config: &NodeConfig) -> Vec<PathBuf> {
    let mut roots = Vec::with_capacity(config.media_dirs.len() + 1);
    roots.push(config.data_dir.clone());
    roots.extend(config.media_dirs.iter().cloned());
    roots
}

fn content_type_for_image_path(path: &Path) -> &'static str {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase());
    match ext.as_deref() {
        Some("jpg" | "jpeg") => "image/jpeg",
        Some("png") => "image/png",
        Some("webp") => "image/webp",
        Some("avif") => "image/avif",
        Some("gif") => "image/gif",
        _ => "application/octet-stream",
    }
}

fn content_type_for_subtitle_ext(ext: &str) -> &'static str {
    match ext.to_ascii_lowercase().as_str() {
        "vtt" => "text/vtt; charset=utf-8",
        "srt" => "application/x-subrip; charset=utf-8",
        "ass" | "ssa" => "text/x-ssa; charset=utf-8",
        "ttml" | "xml" | "dfxp" => "application/ttml+xml; charset=utf-8",
        _ => "application/octet-stream",
    }
}

#[derive(Debug, Clone)]
struct ResolvedLocalSubtitle {
    title: String,
    language: Option<String>,
    format: String,
    path: PathBuf,
}

fn collect_local_subtitles_sync(
    detail: &MediaItemDetail,
    video_path: Option<&Path>,
    allowed_roots: &[PathBuf],
) -> Vec<ResolvedLocalSubtitle> {
    let mut results = Vec::new();
    let mut seen_paths = std::collections::HashSet::new();

    for stream in &detail.streams {
        if stream.kind != StreamKind::Subtitle || !stream.is_external {
            continue;
        }
        let Some(ref ext_path) = stream.external_path else {
            continue;
        };
        let candidate = PathBuf::from(ext_path);
        let resolved = if candidate.is_absolute() {
            validate_path_in_allowed_roots(&candidate, allowed_roots)
        } else if let Some(parent) = video_path.and_then(Path::parent) {
            validate_path_in_allowed_roots(&parent.join(&candidate), allowed_roots)
        } else {
            None
        };
        if let Some(canon) = resolved {
            if seen_paths.insert(canon.clone()) {
                let fmt = canon
                    .extension()
                    .and_then(|e| e.to_str())
                    .unwrap_or(&stream.codec)
                    .to_ascii_lowercase();
                let title = stream
                    .title
                    .clone()
                    .or_else(|| {
                        canon
                            .file_name()
                            .and_then(|n| n.to_str())
                            .map(str::to_string)
                    })
                    .unwrap_or_else(|| "Subtitle".to_string());
                results.push(ResolvedLocalSubtitle {
                    title,
                    language: stream.language.clone(),
                    format: fmt,
                    path: canon,
                });
            }
        }
    }

    // Discover sidecar subtitles in the video's directory using the unified strict matcher
    // shared with fira-scanner and fira-core (delimiter boundaries + sibling longest-stem ownership).
    if let (Some(parent), Some(stem)) = (
        video_path.and_then(Path::parent),
        video_path
            .and_then(Path::file_stem)
            .and_then(|s| s.to_str()),
    ) {
        if let Ok(entries) = std::fs::read_dir(parent) {
            let mut candidates: Vec<PathBuf> = entries
                .filter_map(|e| e.ok().map(|entry| entry.path()))
                .filter(|p| p.is_file())
                .collect();
            candidates.sort();
            let sibling_video_stems: Vec<String> = candidates
                .iter()
                .filter_map(|p| {
                    let fname = p.file_name().and_then(|n| n.to_str())?;
                    if fira_scanner::is_video_file(fname) {
                        p.file_stem().and_then(|s| s.to_str()).map(str::to_string)
                    } else {
                        None
                    }
                })
                .collect();
            for cand in candidates {
                let ext = cand
                    .extension()
                    .and_then(|e| e.to_str())
                    .map(|s| s.to_ascii_lowercase())
                    .unwrap_or_default();
                let fname = cand
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or_default();
                if !fira_scanner::sidecar_subtitle_matches_video(
                    fname,
                    stem,
                    sibling_video_stems.iter().map(String::as_str),
                ) {
                    continue;
                }
                if let Some(canon) = validate_path_in_allowed_roots(&cand, allowed_roots) {
                    if seen_paths.insert(canon.clone()) {
                        let language = fira_scanner::detect_subtitle_language(fname, stem);
                        results.push(ResolvedLocalSubtitle {
                            title: fname.to_string(),
                            language,
                            format: ext,
                            path: canon,
                        });
                    }
                }
            }
        }
    }

    results
}

fn resolve_trickplay_bif_sync(
    data_dir: &Path,
    item_uid: &str,
    video_path: Option<&Path>,
    allowed_roots: &[PathBuf],
) -> Option<PathBuf> {
    if let Some(vp) = video_path {
        let sidecar = trickplay_bif_path_for(vp);
        if let Some(canon) = validate_path_in_allowed_roots(&sidecar, allowed_roots) {
            return Some(canon);
        }
    }
    let fallback = trickplay_fallback_bif_path(data_dir, item_uid);
    validate_path_in_allowed_roots(&fallback, std::slice::from_ref(&data_dir.to_path_buf()))
}

#[derive(Debug, Serialize)]
struct ItemStreamResponse {
    index: i32,
    kind: String,
    codec: String,
    language: Option<String>,
    title: Option<String>,
    width: Option<u32>,
    height: Option<u32>,
    channels: Option<u16>,
    is_default: bool,
    is_forced: bool,
    is_external: bool,
}

#[derive(Debug, Serialize)]
struct ItemSubtitleResponse {
    index: usize,
    title: String,
    language: Option<String>,
    format: String,
    url: String,
}

#[derive(Debug, Serialize)]
struct ItemDetailResponse {
    item: MediaItemSummary,
    episodes: Vec<MediaItemSummary>,
    source_id: Option<i64>,
    file_size: u64,
    container: String,
    streams: Vec<ItemStreamResponse>,
    subtitles: Vec<ItemSubtitleResponse>,
    has_poster: bool,
    has_backdrop: bool,
    has_trickplay: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    poster_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    backdrop_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    trickplay_url: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    profile_id: Option<i64>,
}

async fn get_item_detail(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Json<ItemDetailResponse>, ApiError> {
    let (detail, profile_id) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let video_path = resolve_local_video_path_for_detail(&state, &detail).await;
    let allowed_roots = allowed_asset_roots(&state.config);
    let data_dir = state.config.data_dir.clone();
    let detail_for_fs = detail.clone();

    let (subs, has_poster, has_backdrop, has_trickplay) = tokio::task::spawn_blocking(move || {
        let subs =
            collect_local_subtitles_sync(&detail_for_fs, video_path.as_deref(), &allowed_roots);
        let has_poster = detail_for_fs
            .summary
            .poster_path
            .as_deref()
            .and_then(|p| validate_path_in_allowed_roots(Path::new(p), &allowed_roots))
            .is_some();
        let has_backdrop = detail_for_fs
            .summary
            .backdrop_path
            .as_deref()
            .and_then(|p| validate_path_in_allowed_roots(Path::new(p), &allowed_roots))
            .is_some();
        let has_trickplay = resolve_trickplay_bif_sync(
            &data_dir,
            &detail_for_fs.summary.uid.0,
            video_path.as_deref(),
            &allowed_roots,
        )
        .is_some();
        (subs, has_poster, has_backdrop, has_trickplay)
    })
    .await
    .map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })?;

    let streams = detail
        .streams
        .into_iter()
        .map(|s| ItemStreamResponse {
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
        .collect();

    let subtitles = subs
        .into_iter()
        .enumerate()
        .map(|(index, s)| ItemSubtitleResponse {
            index,
            title: s.title,
            language: s.language,
            format: s.format,
            url: format!("/api/v1/items/{item_id}/subtitles/{index}"),
        })
        .collect();

    Ok(Json(ItemDetailResponse {
        item: detail.summary,
        episodes: detail.episodes,
        source_id: detail.source_id.map(|id| id.0),
        file_size: detail.file_size,
        container: detail.container,
        streams,
        subtitles,
        has_poster,
        has_backdrop,
        has_trickplay,
        poster_url: has_poster.then(|| format!("/api/v1/items/{item_id}/artwork/poster")),
        backdrop_url: has_backdrop.then(|| format!("/api/v1/items/{item_id}/artwork/backdrop")),
        trickplay_url: has_trickplay.then(|| format!("/api/v1/items/{item_id}/trickplay.bif")),
        profile_id,
    }))
}

#[derive(Debug, Serialize)]
struct ItemSubtitlesListResponse {
    item_id: i64,
    subtitles: Vec<ItemSubtitleResponse>,
    count: usize,
}

async fn list_item_subtitles(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Json<ItemSubtitlesListResponse>, ApiError> {
    let (detail, _) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let video_path = resolve_local_video_path_for_detail(&state, &detail).await;
    let allowed_roots = allowed_asset_roots(&state.config);
    let subs = tokio::task::spawn_blocking(move || {
        collect_local_subtitles_sync(&detail, video_path.as_deref(), &allowed_roots)
    })
    .await
    .map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })?;
    let subtitles: Vec<ItemSubtitleResponse> = subs
        .into_iter()
        .enumerate()
        .map(|(index, s)| ItemSubtitleResponse {
            index,
            title: s.title,
            language: s.language,
            format: s.format,
            url: format!("/api/v1/items/{item_id}/subtitles/{index}"),
        })
        .collect();
    let count = subtitles.len();
    Ok(Json(ItemSubtitlesListResponse {
        item_id,
        subtitles,
        count,
    }))
}

async fn get_item_subtitle(
    State(state): State<AppState>,
    AxumPath((item_id, index)): AxumPath<(i64, usize)>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let (detail, _) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let video_path = resolve_local_video_path_for_detail(&state, &detail).await;
    let allowed_roots = allowed_asset_roots(&state.config);
    let subs = tokio::task::spawn_blocking(move || {
        collect_local_subtitles_sync(&detail, video_path.as_deref(), &allowed_roots)
    })
    .await
    .map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })?;

    let target = subs
        .into_iter()
        .nth(index)
        .ok_or_else(|| ApiError::not_found("subtitle track not found"))?;
    let content_type = content_type_for_subtitle_ext(&target.format);
    let mut resp =
        stream_local_file_with_range(&target.path, content_type, "private, max-age=300", &headers)
            .await?;
    resp.headers_mut().insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    Ok(resp)
}

async fn get_item_artwork(
    State(state): State<AppState>,
    AxumPath((item_id, kind)): AxumPath<(i64, String)>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let normalized = kind.trim().to_ascii_lowercase();
    if normalized != "poster" && normalized != "backdrop" {
        return Err(ApiError::bad_request(
            "unsupported artwork kind (expected poster|backdrop)",
        ));
    }
    let (detail, _) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let raw_path = if normalized == "poster" {
        detail.summary.poster_path
    } else {
        detail.summary.backdrop_path
    };
    let Some(path_str) = raw_path.filter(|s| !s.trim().is_empty()) else {
        return Err(ApiError::not_found("artwork not available"));
    };
    let allowed_roots = allowed_asset_roots(&state.config);
    let clean_path = tokio::task::spawn_blocking(move || {
        validate_path_in_allowed_roots(Path::new(&path_str), &allowed_roots)
    })
    .await
    .map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })?
    .ok_or_else(|| ApiError::not_found("artwork file not accessible"))?;

    let content_type = content_type_for_image_path(&clean_path);
    let mut resp =
        stream_local_file_with_range(&clean_path, content_type, "private, max-age=3600", &headers)
            .await?;
    resp.headers_mut().insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    Ok(resp)
}

async fn get_item_trickplay(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let (detail, _) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let video_path = resolve_local_video_path_for_detail(&state, &detail).await;
    let allowed_roots = allowed_asset_roots(&state.config);
    let data_dir = state.config.data_dir.clone();
    let uid = detail.summary.uid.0;
    let bif_path = tokio::task::spawn_blocking(move || {
        resolve_trickplay_bif_sync(&data_dir, &uid, video_path.as_deref(), &allowed_roots)
    })
    .await
    .map_err(|e| {
        ApiError::new(
            StatusCode::INTERNAL_SERVER_ERROR,
            "internal_error",
            e.to_string(),
        )
    })?
    .ok_or_else(|| ApiError::not_found("trickplay BIF not available"))?;

    let mut resp = stream_local_file_with_range(
        &bif_path,
        "application/octet-stream",
        "private, max-age=3600",
        &headers,
    )
    .await?;
    resp.headers_mut().insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    Ok(resp)
}

#[derive(Debug, Serialize)]
struct GenresResponse {
    genres: Vec<GenreCount>,
    count: usize,
}

async fn list_genres(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<GenresResponse>, ApiError> {
    let profile = resolve_optional_profile(&state, &headers).await?;
    let genres = state
        .core
        .library()
        .list_genres_for_profile(profile.map(|p| p.id))
        .await?;
    let count = genres.len();
    Ok(Json(GenresResponse { genres, count }))
}

async fn get_person_detail(
    State(state): State<AppState>,
    AxumPath(person_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Json<PersonDetail>, ApiError> {
    let profile = resolve_optional_profile(&state, &headers).await?;
    let detail = state
        .core
        .library()
        .get_person_detail_for_profile(person_id, profile.map(|p| p.id))
        .await?;
    Ok(Json(detail))
}

#[derive(Debug, Serialize)]
struct ItemVersionsResponse {
    item_id: i64,
    versions: Vec<MediaVersionEntry>,
    count: usize,
}

async fn list_item_versions(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Json<ItemVersionsResponse>, ApiError> {
    // Validate that the item exists and passes active profile/parental checks,
    // then query versions through the same profile-aware entrypoint.
    let (detail, profile_id) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let versions = state
        .core
        .library()
        .list_item_versions_for_profile(detail.summary.id, profile_id)
        .await?;
    let count = versions.len();
    Ok(Json(ItemVersionsResponse {
        item_id,
        versions,
        count,
    }))
}

#[derive(Debug, Serialize)]
struct ItemIntroSegmentsResponse {
    item_id: i64,
    item_stable_id: String,
    segments: Vec<IntroSegmentRecord>,
    count: usize,
}

async fn list_item_intro_segments(
    State(state): State<AppState>,
    AxumPath(item_id): AxumPath<i64>,
    headers: HeaderMap,
) -> Result<Json<ItemIntroSegmentsResponse>, ApiError> {
    let (detail, _) = load_item_detail_guarded(&state, item_id, &headers).await?;
    let item_stable_id = detail.summary.uid.0;
    let segments = state
        .core
        .library()
        .resolve_effective_intro_segments(&item_stable_id)
        .await?;
    let count = segments.len();
    Ok(Json(ItemIntroSegmentsResponse {
        item_id,
        item_stable_id,
        segments,
        count,
    }))
}

#[derive(Debug, Default, Deserialize)]
struct TriggerScanRequest {
    #[serde(default = "default_true")]
    probe_headers: bool,
    #[serde(default)]
    enrich: Option<bool>,
    #[serde(default)]
    trickplay: Option<bool>,
}

fn default_true() -> bool {
    true
}

async fn trigger_scan(
    State(state): State<AppState>,
    body: Option<Json<TriggerScanRequest>>,
) -> Result<Json<ScanRunResult>, ApiError> {
    let req = body.map(|b| b.0).unwrap_or(TriggerScanRequest {
        probe_headers: true,
        enrich: None,
        trickplay: None,
    });
    let result = state
        .scanner
        .scan_all_with_options(crate::scanner::ScanRunOptions {
            probe_headers: req.probe_headers,
            enrich: req.enrich,
            trickplay: req.trickplay,
        })
        .await?;
    Ok(Json(result))
}

async fn sync_push(
    State(state): State<AppState>,
    Json(req): Json<HttpPushRequest>,
) -> Result<Json<HttpPushResponse>, ApiError> {
    let resp = state.sync_hub.push(req).await?;
    Ok(Json(resp))
}

async fn sync_pull(
    State(state): State<AppState>,
    Json(req): Json<HttpPullRequest>,
) -> Result<Json<HttpPullResponse>, ApiError> {
    let resp = state.sync_hub.pull(req).await?;
    Ok(Json(resp))
}

#[derive(Debug, Serialize)]
struct SyncDevicesResponse {
    devices: Vec<String>,
}

async fn sync_devices(
    State(state): State<AppState>,
) -> Result<Json<SyncDevicesResponse>, ApiError> {
    let devices = state.sync_hub.list_devices().await?;
    Ok(Json(SyncDevicesResponse { devices }))
}

#[derive(Debug, Deserialize)]
struct CreateTranscodeRequest {
    item_id: Option<i64>,
    file_path: Option<String>,
    quality: Option<String>,
    start_secs: Option<f64>,
    segment_format: Option<String>,
}

async fn create_transcode_session(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<CreateTranscodeRequest>,
) -> Result<(StatusCode, Json<TranscodeSessionInfo>), ApiError> {
    let preset = match req.quality.as_deref() {
        Some(raw) => QualityPreset::from_str(raw).map_err(ApiError::bad_request)?,
        None => QualityPreset::P720,
    };
    let segment_format = match req.segment_format.as_deref() {
        Some(raw) => HlsSegmentFormat::from_str(raw).map_err(ApiError::bad_request)?,
        None => HlsSegmentFormat::Ts,
    };

    if let Some(secs) = req.start_secs {
        if !secs.is_finite() || secs < 0.0 {
            return Err(ApiError::bad_request(
                "start_secs must be a non-negative finite number",
            ));
        }
    }

    let profile = resolve_optional_profile(&state, &headers).await?;
    let mut proxy_urls_to_release: Vec<String> = Vec::new();
    let input = match (req.item_id, req.file_path.as_deref()) {
        (Some(item_id), _) => {
            let target = if let Some(prof) = profile {
                state
                    .core
                    .resolve_playback_for_profile(MediaItemId(item_id), prof.id)
                    .await?
            } else {
                state.core.resolve_playback(MediaItemId(item_id)).await?
            };
            proxy_urls_to_release = collect_proxy_urls(&target);
            target.uri
        }
        (None, Some(path_str)) => {
            if profile
                .as_ref()
                .is_some_and(|p| p.is_kids || p.max_rating.is_some())
            {
                return Err(ApiError::new(
                    StatusCode::FORBIDDEN,
                    "permission_denied",
                    "restricted profiles must transcode via catalog item_id",
                ));
            }
            let req_path = PathBuf::from(path_str);
            let media_dirs = state.config.media_dirs.clone();
            let clean = tokio::task::spawn_blocking(move || {
                validate_media_input_path(&req_path, &media_dirs)
            })
            .await
            .map_err(|e| {
                ApiError::new(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    "internal_error",
                    e.to_string(),
                )
            })??;
            clean.to_string_lossy().to_string()
        }
        (None, None) => {
            return Err(ApiError::bad_request(
                "either item_id or file_path must be provided",
            ));
        }
    };

    let on_cleanup: Option<Box<dyn FnOnce() + Send>> = if proxy_urls_to_release.is_empty() {
        None
    } else {
        let core_clone = state.core.clone();
        Some(Box::new(move || {
            release_target_proxy_urls(&core_clone, &proxy_urls_to_release);
        }))
    };

    let info = state
        .transcoder
        .create_session_with_options(input, preset, req.start_secs, segment_format, on_cleanup)
        .await?;
    Ok((StatusCode::CREATED, Json(info)))
}

async fn get_transcode_master(
    State(state): State<AppState>,
    AxumPath(session_id): AxumPath<String>,
) -> Result<Response, ApiError> {
    let hls_token = state.auth.hls_session_token(&session_id);
    let playlist = state
        .transcoder
        .master_playlist_with_token(&session_id, hls_token.as_deref())
        .await?;
    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
        .header(header::CACHE_CONTROL, "no-cache")
        .body(Body::from(playlist))
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })
}

async fn get_transcode_segment(
    State(state): State<AppState>,
    AxumPath((session_id, segment)): AxumPath<(String, String)>,
) -> Result<Response, ApiError> {
    let file_path = state
        .transcoder
        .resolve_artifact(&session_id, &segment)
        .await?;

    if segment == "index.m3u8" {
        if let Some(hls_token) = state.auth.hls_session_token(&session_id) {
            let raw = tokio::fs::read_to_string(&file_path)
                .await
                .map_err(|_| ApiError::not_found("HLS playlist not available"))?;
            let rewritten = rewrite_hls_playlist_uris(&raw, &hls_token);
            let len = rewritten.len();
            return Response::builder()
                .status(StatusCode::OK)
                .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
                .header(header::CONTENT_LENGTH, len.to_string())
                .header(header::CACHE_CONTROL, "no-cache")
                .body(Body::from(rewritten))
                .map_err(|e| {
                    ApiError::new(
                        StatusCode::INTERNAL_SERVER_ERROR,
                        "internal_error",
                        e.to_string(),
                    )
                });
        }
    }

    let file = tokio::fs::File::open(&file_path)
        .await
        .map_err(|_| ApiError::not_found("HLS segment not available"))?;
    let total = file
        .metadata()
        .await
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })?
        .len();

    let content_type = content_type_for_segment(&segment);
    let cache_control = if segment.ends_with(".m3u8") {
        "no-cache"
    } else {
        "public, max-age=300"
    };

    let stream = ReaderStream::new(file);
    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::CONTENT_LENGTH, total.to_string())
        .header(header::CACHE_CONTROL, cache_control)
        .body(Body::from_stream(stream))
        .map_err(|e| {
            ApiError::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internal_error",
                e.to_string(),
            )
        })
}

async fn delete_transcode_session(
    State(state): State<AppState>,
    AxumPath(session_id): AxumPath<String>,
) -> Result<StatusCode, ApiError> {
    if state.transcoder.delete_session(&session_id).await? {
        Ok(StatusCode::NO_CONTENT)
    } else {
        Err(ApiError::not_found("transcode session not found"))
    }
}

async fn create_syncplay_room(
    State(state): State<AppState>,
    payload: Option<Json<CreateRoomRequest>>,
) -> Result<(StatusCode, Json<CreateRoomResponse>), ApiError> {
    let req = payload.map(|Json(r)| r).unwrap_or_default();
    let created = state.syncplay.try_create_room(req).await?;
    Ok((StatusCode::CREATED, Json(created)))
}

async fn get_syncplay_room(
    State(state): State<AppState>,
    AxumPath(code): AxumPath<String>,
) -> Result<Json<RoomInfoResponse>, ApiError> {
    let normalized = normalize_room_code(&code).ok_or_else(|| {
        ApiError::bad_request("invalid SyncPlay room code (expected 6 alphanumeric characters)")
    })?;
    let info = state
        .syncplay
        .get_room(&normalized)
        .await
        .ok_or_else(|| ApiError::not_found("SyncPlay room not found"))?;
    Ok(Json(info))
}

#[derive(Debug, Deserialize)]
struct SyncPlayWsQuery {
    client_id: Option<String>,
    name: Option<String>,
}

async fn syncplay_ws_upgrade(
    State(state): State<AppState>,
    AxumPath(code): AxumPath<String>,
    Query(query): Query<SyncPlayWsQuery>,
    ws: WebSocketUpgrade,
) -> Result<Response, ApiError> {
    let normalized = normalize_room_code(&code).ok_or_else(|| {
        ApiError::bad_request("invalid SyncPlay room code (expected 6 alphanumeric characters)")
    })?;

    let client_id = query
        .client_id
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| uuid::Uuid::new_v4().simple().to_string());
    state
        .syncplay
        .check_join_allowed(&normalized, &client_id)
        .await?;

    let name = query
        .name
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Guest".to_string());
    let hub = Arc::clone(&state.syncplay);

    Ok(ws.on_upgrade(move |socket| async move {
        hub.handle_socket(socket, normalized, client_id, name).await;
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn video_content_type_handles_paths_bare_containers_and_uri_fallback() {
        assert_eq!(
            content_type_for_video_path(Path::new("mkv")),
            "video/x-matroska"
        );
        assert_eq!(content_type_for_video_path(Path::new("mp4")), "video/mp4");
        assert_eq!(content_type_for_video_path(Path::new("m2ts")), "video/mp2t");
        assert_eq!(
            content_type_for_video_path(Path::new(".webm")),
            "video/webm"
        );
        assert_eq!(
            content_type_for_video_path(Path::new("/media/Dune.2024.MKV")),
            "video/x-matroska"
        );
        assert_eq!(
            content_type_for_video_ext("matroska,webm"),
            "video/x-matroska"
        );
        assert_eq!(
            content_type_for_playback_target("mkv", "http://127.0.0.1:40000/stream/abc"),
            "video/x-matroska"
        );
        assert_eq!(
            content_type_for_playback_target("mp4", "http://127.0.0.1:40000/stream/abc"),
            "video/mp4"
        );
        assert_eq!(
            content_type_for_playback_target("m2ts", "http://127.0.0.1:40000/bluray/00001"),
            "video/mp2t"
        );
        assert_eq!(
            content_type_for_playback_target("", "http://127.0.0.1:40000/stream/movie.mp4?token=1"),
            "video/mp4"
        );
        assert_eq!(
            content_type_for_playback_target("", "http://127.0.0.1:40000/stream/opaque"),
            "application/octet-stream"
        );
    }
}
