// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HTTP routes and JSON API handlers for `fira-node`.

use crate::auth::{bearer_auth_middleware, BearerAuth};
use crate::config::NodeConfig;
use crate::scanner::{ScanManager, ScanRunResult, ScanStatus};
use crate::sync_hub::SyncHub;
use crate::syncplay::{
    normalize_room_code, CreateRoomRequest, CreateRoomResponse, RoomInfoResponse, SyncPlayHub,
};
use crate::transcode::{
    content_type_for_segment, validate_media_input_path, HwAccelCapabilities, QualityPreset,
    TranscodeManager, TranscodeSessionInfo,
};
use axum::body::Body;
use axum::extract::ws::WebSocketUpgrade;
use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{header, StatusCode};
use axum::middleware;
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::{Json, Router};
use fira_core::FiraCore;
use fira_library::{
    GenreCount, IntroSegmentRecord, LibraryHealthReport, MediaVersionEntry, PersonDetail,
};
use fira_sync::{HttpPullRequest, HttpPullResponse, HttpPushRequest, HttpPushResponse};
use fira_types::{ErrorCode, FiraError, MediaItemId, MediaItemSummary, MediaKind};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::path::PathBuf;
use std::str::FromStr;
use std::sync::Arc;
use std::time::Instant;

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
    let auth = Arc::new(BearerAuth::new(state.config.token.as_deref()));

    Router::new()
        .route("/healthz", get(healthz))
        .route("/api/v1/info", get(node_info))
        .route("/api/v1/library/summary", get(library_summary))
        .route("/api/v1/library/health", get(library_health))
        .route("/api/v1/items", get(list_items))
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
}

async fn list_items(
    State(state): State<AppState>,
    Query(query): Query<ItemsQuery>,
) -> Result<Json<ItemsResponse>, ApiError> {
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let offset = query.offset.unwrap_or(0);

    let items = if let Some(q) = query.q.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        state.core.library().search_media(q, limit).await?
    } else {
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
        state.core.library().list_media(kind, limit, offset).await?
    };

    let count = items.len();
    Ok(Json(ItemsResponse {
        items,
        count,
        limit,
        offset,
    }))
}

#[derive(Debug, Serialize)]
struct GenresResponse {
    genres: Vec<GenreCount>,
    count: usize,
}

async fn list_genres(State(state): State<AppState>) -> Result<Json<GenresResponse>, ApiError> {
    let genres = state.core.library().list_genres().await?;
    let count = genres.len();
    Ok(Json(GenresResponse { genres, count }))
}

async fn get_person_detail(
    State(state): State<AppState>,
    AxumPath(person_id): AxumPath<i64>,
) -> Result<Json<PersonDetail>, ApiError> {
    let detail = state.core.library().get_person_detail(person_id).await?;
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
) -> Result<Json<ItemVersionsResponse>, ApiError> {
    let id = MediaItemId(item_id);
    // Validate that the item exists so missing IDs return 404 cleanly.
    let _ = state.core.library().get_media_detail(id).await?;
    let versions = state.core.library().list_item_versions(id).await?;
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
) -> Result<Json<ItemIntroSegmentsResponse>, ApiError> {
    let detail = state
        .core
        .library()
        .get_media_detail(MediaItemId(item_id))
        .await?;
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
}

async fn create_transcode_session(
    State(state): State<AppState>,
    Json(req): Json<CreateTranscodeRequest>,
) -> Result<(StatusCode, Json<TranscodeSessionInfo>), ApiError> {
    let preset = match req.quality.as_deref() {
        Some(raw) => QualityPreset::from_str(raw).map_err(ApiError::bad_request)?,
        None => QualityPreset::P720,
    };

    if let Some(secs) = req.start_secs {
        if !secs.is_finite() || secs < 0.0 {
            return Err(ApiError::bad_request(
                "start_secs must be a non-negative finite number",
            ));
        }
    }

    let input = match (req.item_id, req.file_path.as_deref()) {
        (Some(item_id), _) => {
            let target = state.core.resolve_playback(MediaItemId(item_id)).await?;
            target.uri
        }
        (None, Some(path_str)) => {
            let clean =
                validate_media_input_path(&PathBuf::from(path_str), &state.config.media_dirs)?;
            clean.to_string_lossy().to_string()
        }
        (None, None) => {
            return Err(ApiError::bad_request(
                "either item_id or file_path must be provided",
            ));
        }
    };

    let info = state
        .transcoder
        .create_session(input, preset, req.start_secs)
        .await?;
    Ok((StatusCode::CREATED, Json(info)))
}

async fn get_transcode_master(
    State(state): State<AppState>,
    AxumPath(session_id): AxumPath<String>,
) -> Result<Response, ApiError> {
    let playlist = state.transcoder.master_playlist(&session_id).await?;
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
    let bytes = tokio::fs::read(&file_path)
        .await
        .map_err(|_| ApiError::not_found("HLS segment not available"))?;

    let content_type = content_type_for_segment(&segment);
    let cache_control = if segment.ends_with(".m3u8") {
        "no-cache"
    } else {
        "public, max-age=300"
    };

    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::CACHE_CONTROL, cache_control)
        .body(Body::from(bytes))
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
) -> (StatusCode, Json<CreateRoomResponse>) {
    let req = payload.map(|Json(r)| r).unwrap_or_default();
    let created = state.syncplay.create_room(req).await;
    (StatusCode::CREATED, Json(created))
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
    if !state.syncplay.room_exists(&normalized).await {
        return Err(ApiError::not_found("SyncPlay room not found"));
    }

    let client_id = query
        .client_id
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| uuid::Uuid::new_v4().simple().to_string());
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
