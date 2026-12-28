// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Ephemeral QR-code LAN phone push HTTP server and read-only diagnostics page.
//!
//! Security model:
//! - Bound strictly while the QR modal is open; `stop()` immediately revokes the
//!   token, clears queued payloads, and closes the listener socket.
//! - 192-bit CSPRNG token (`ring::rand::SystemRandom`), verified in constant time
//!   via `ring::hmac::verify`.
//! - Peer source IP is restricted to private LAN addresses (RFC 1918, IPv4
//!   link-local, IPv6 ULA/link-local); loopback is allowed only in test mode.
//! - Request body size is capped at 8 MiB (`MAX_PAYLOAD_BYTES`).
//! - Diagnostics Markdown is strictly HTML-escaped before rendering.
//! - Zero-FRB RPCs routed via `FiraCore::{get_setting,set_setting}`:
//!   - `__fira_cmd__:lan_push:start` -> `__fira_cmd_result__:lan_push:start`
//!   - `__fira_cmd__:lan_push:stop`
//!   - `__fira_query__:lan_push:poll`

use axum::extract::{ConnectInfo, DefaultBodyLimit, Query, State};
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::{Html, IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use fira_types::{ErrorCode, FiraError, Result};
use ring::hmac;
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::net::TcpListener;
use tokio::sync::{oneshot, Mutex as AsyncMutex};
use tokio::task::JoinHandle;
use url::Url;

/// Zero-FRB command key to start an ephemeral LAN push or diagnostics server.
pub const CMD_LAN_PUSH_START: &str = "__fira_cmd__:lan_push:start";

/// Zero-FRB command key to stop the active LAN push server and revoke its token.
pub const CMD_LAN_PUSH_STOP: &str = "__fira_cmd__:lan_push:stop";

/// Zero-FRB result key returning the JSON output of the most recent `lan_push:start`.
pub const CMD_RESULT_LAN_PUSH_START: &str = "__fira_cmd_result__:lan_push:start";

/// Zero-FRB query key returning and draining queued phone push payloads as JSON.
pub const QUERY_LAN_PUSH_POLL: &str = "__fira_query__:lan_push:poll";

/// Maximum accepted HTTP request body size (8 MiB).
pub const MAX_PAYLOAD_BYTES: usize = 8 * 1024 * 1024;

/// Maximum diagnostics Markdown size accepted for `/diagnostics` rendering (512 KiB).
pub const MAX_DIAGNOSTICS_BYTES: usize = 512 * 1024;

/// Maximum queued payloads held in memory before oldest entries are evicted.
pub const MAX_QUEUED_PAYLOADS: usize = 64;

/// Maximum aggregate bytes held in `LanPushManager::queue` across all queued payloads (16 MiB).
pub const MAX_QUEUED_BYTES: usize = 16 * 1024 * 1024;

/// Default session lifetime in milliseconds (10 minutes).
pub const DEFAULT_SESSION_TTL_MS: i64 = 10 * 60 * 1000;

/// Token byte length (192 bits of entropy).
const TOKEN_BYTES: usize = 24;

/// Graceful HTTP shutdown wait before aborting lingering keep-alive tasks.
const STOP_GRACE_TIMEOUT: Duration = Duration::from_millis(120);

const MAX_URL_BYTES: usize = 8192;
const MAX_SERVER_URL_BYTES: usize = 4096;
const MAX_TMDB_KEY_BYTES: usize = 512;
const MAX_FILE_NAME_BYTES: usize = 160;

/// Mode of an ephemeral LAN push HTTP server session.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum LanPushMode {
    /// Interactive mobile web UI accepting validated LAN pushes.
    #[default]
    Push,
    /// Read-only diagnostics report page with 1-tap copy.
    Diagnostics,
}

impl LanPushMode {
    fn as_str(self) -> &'static str {
        match self {
            Self::Push => "push",
            Self::Diagnostics => "diagnostics",
        }
    }
}

/// Supported push payload kinds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LanPushKind {
    /// Direct stream URL (`http`, `https`, `rtsp`, `rtmp`, `rtmps`, `rtp`, `udp`).
    StreamUrl,
    /// User-owned IPTV playlist URL (gated by `allow_iptv`).
    IptvUrl,
    /// User-owned IPTV M3U/TXT inline playlist content (gated by `allow_iptv`).
    IptvText,
    /// Community VOD source URL (`http`/`https`/`fira://`) or JSON manifest (gated by `allow_community_source`).
    CommunitySource,
    /// External subtitle file content (`.srt`, `.ass`, `.ssa`, `.vtt`).
    SubtitleFile,
    /// WebDAV / Jellyfin / Emby / Plex server base URL.
    ServerUrl,
    /// User-provided TMDB API key.
    TmdbKey,
}

impl LanPushKind {
    fn as_str(self) -> &'static str {
        match self {
            Self::StreamUrl => "stream_url",
            Self::IptvUrl => "iptv_url",
            Self::IptvText => "iptv_text",
            Self::CommunitySource => "community_source",
            Self::SubtitleFile => "subtitle_file",
            Self::ServerUrl => "server_url",
            Self::TmdbKey => "tmdb_key",
        }
    }

    fn is_iptv(self) -> bool {
        matches!(self, Self::IptvUrl | Self::IptvText)
    }

    fn is_community_source(self) -> bool {
        matches!(self, Self::CommunitySource)
    }
}

/// Validated payload queued for consumption by the Flutter UI.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanPushPayload {
    /// Monotonically increasing identifier within this manager instance.
    pub id: u64,
    /// Push kind string (`stream_url`, `iptv_url`, `iptv_text`, `subtitle_file`, `server_url`, `tmdb_key`).
    pub kind: String,
    /// Validated payload content.
    pub value: String,
    /// Optional sanitized filename (for subtitle/M3U uploads).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub file_name: Option<String>,
}

/// Parameters accepted by `__fira_cmd__:lan_push:start`.
#[derive(Debug, Clone, Deserialize)]
pub struct LanPushStartRequest {
    /// Operating mode (`push` or `diagnostics`).
    #[serde(default)]
    pub mode: LanPushMode,
    /// Markdown report content rendered on `/diagnostics` (read-only mode).
    #[serde(default)]
    pub diagnostics_markdown: Option<String>,
    /// Whether IPTV push kinds (`iptv_url`, `iptv_text`) are enabled.
    /// App Store builds should pass `false`.
    #[serde(default = "default_true")]
    pub allow_iptv: bool,
    /// Whether the `community_source` push kind is enabled (defaults to `false`).
    #[serde(default)]
    pub allow_community_source: bool,
    /// Optional TTL override in milliseconds (clamped to 10s..=30m).
    #[serde(default)]
    pub ttl_ms: Option<i64>,
}

/// Session descriptor returned by `__fira_cmd_result__:lan_push:start`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanPushSessionInfo {
    /// Full QR target URL containing the 192-bit token.
    pub url: String,
    /// Unix timestamp (milliseconds) when the token expires.
    pub expires_at_ms: i64,
    /// Bound ephemeral TCP port.
    pub port: u16,
    /// Active session mode (`push` or `diagnostics`).
    pub mode: String,
    /// Whether IPTV push kinds are accepted by this session.
    pub allow_iptv: bool,
    /// Whether `community_source` push kind is accepted by this session.
    #[serde(default)]
    pub allow_community_source: bool,
}

#[derive(Debug, Deserialize)]
struct PushRequestBody {
    kind: LanPushKind,
    value: String,
    #[serde(default)]
    file_name: Option<String>,
}

#[derive(Clone)]
struct ServerState {
    mode: LanPushMode,
    allow_iptv: bool,
    allow_community_source: bool,
    allow_loopback: bool,
    expires_at_ms: i64,
    revoked: Arc<AtomicBool>,
    token: Arc<RwLock<Option<String>>>,
    token_hmac_key: Arc<hmac::Key>,
    diagnostics_markdown: Arc<String>,
    queue: Arc<Mutex<VecDeque<LanPushPayload>>>,
    next_id: Arc<AtomicU64>,
}

struct ActiveSession {
    revoked: Arc<AtomicBool>,
    token: Arc<RwLock<Option<String>>>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    task: Option<JoinHandle<()>>,
    addr: SocketAddr,
}

impl ActiveSession {
    fn trigger_revoke(&mut self) {
        self.revoked.store(true, Ordering::Release);
        if let Ok(mut guard) = self.token.write() {
            *guard = None;
        }
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
    }
}

impl Drop for ActiveSession {
    fn drop(&mut self) {
        self.trigger_revoke();
        if let Some(task) = self.task.take() {
            task.abort();
        }
    }
}

/// Manager owning at most one ephemeral LAN push HTTP listener at a time.
pub struct LanPushManager {
    active: AsyncMutex<Option<ActiveSession>>,
    queue: Arc<Mutex<VecDeque<LanPushPayload>>>,
    next_id: Arc<AtomicU64>,
    start_result: Mutex<Option<String>>,
    rng: SystemRandom,
}

impl Default for LanPushManager {
    fn default() -> Self {
        Self::new()
    }
}

impl LanPushManager {
    /// Creates a new idle manager with no listening sockets bound.
    pub fn new() -> Self {
        Self {
            active: AsyncMutex::new(None),
            queue: Arc::new(Mutex::new(VecDeque::new())),
            next_id: Arc::new(AtomicU64::new(1)),
            start_result: Mutex::new(None),
            rng: SystemRandom::new(),
        }
    }

    /// Starts (or replaces) the ephemeral LAN push HTTP server bound to `0.0.0.0:0`.
    pub async fn start(&self, req: LanPushStartRequest) -> Result<LanPushSessionInfo> {
        let lan_ip = detect_lan_ipv4().ok_or_else(|| {
            FiraError::new(ErrorCode::Network, "no private LAN IPv4 address available")
        })?;
        self.start_internal(
            req,
            SocketAddr::from((Ipv4Addr::UNSPECIFIED, 0)),
            lan_ip,
            false,
        )
        .await
    }

    #[cfg(test)]
    pub(crate) async fn start_for_test(
        &self,
        req: LanPushStartRequest,
    ) -> Result<LanPushSessionInfo> {
        self.start_internal(
            req,
            SocketAddr::from((Ipv4Addr::LOCALHOST, 0)),
            Ipv4Addr::LOCALHOST,
            true,
        )
        .await
    }

    async fn start_internal(
        &self,
        req: LanPushStartRequest,
        bind_addr: SocketAddr,
        display_ip: Ipv4Addr,
        allow_loopback: bool,
    ) -> Result<LanPushSessionInfo> {
        // Always stop any previous session cleanly before binding a new one.
        self.stop().await;

        let token = generate_token_b64url(&self.rng)?;
        let token_hmac_key = Arc::new(
            hmac::Key::generate(hmac::HMAC_SHA256, &self.rng)
                .map_err(|_| FiraError::internal("CSPRNG failure generating HMAC key"))?,
        );
        let ttl_ms = req
            .ttl_ms
            .unwrap_or(DEFAULT_SESSION_TTL_MS)
            .clamp(10_000, 30 * 60 * 1000);
        let expires_at_ms = current_unix_ms().saturating_add(ttl_ms);

        let diag_md = truncate_utf8(
            req.diagnostics_markdown.unwrap_or_default(),
            MAX_DIAGNOSTICS_BYTES,
        );

        let listener = TcpListener::bind(bind_addr).await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("bind lan_push listener failed: {e}"),
            )
        })?;
        let local_addr = listener.local_addr().map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("read lan_push local_addr failed: {e}"),
            )
        })?;

        let revoked = Arc::new(AtomicBool::new(false));
        let token_slot = Arc::new(RwLock::new(Some(token.clone())));
        let state = ServerState {
            mode: req.mode,
            allow_iptv: req.allow_iptv,
            allow_community_source: req.allow_community_source,
            allow_loopback,
            expires_at_ms,
            revoked: revoked.clone(),
            token: token_slot.clone(),
            token_hmac_key,
            diagnostics_markdown: Arc::new(diag_md),
            queue: self.queue.clone(),
            next_id: self.next_id.clone(),
        };

        let app = build_router(state);
        let (shutdown_tx, shutdown_rx) = oneshot::channel::<()>();

        let task = tokio::spawn(async move {
            let service = app.into_make_service_with_connect_info::<SocketAddr>();
            let _ = axum::serve(listener, service)
                .with_graceful_shutdown(async move {
                    let _ = shutdown_rx.await;
                })
                .await;
        });

        let mut guard = self.active.lock().await;
        *guard = Some(ActiveSession {
            revoked,
            token: token_slot,
            shutdown_tx: Some(shutdown_tx),
            task: Some(task),
            addr: local_addr,
        });

        let port = local_addr.port();
        let path = match req.mode {
            LanPushMode::Push => "/",
            LanPushMode::Diagnostics => "/diagnostics",
        };
        let url = format!("http://{display_ip}:{port}{path}?token={token}");
        let info = LanPushSessionInfo {
            url,
            expires_at_ms,
            port,
            mode: req.mode.as_str().to_string(),
            allow_iptv: req.allow_iptv,
            allow_community_source: req.allow_community_source,
        };
        if let Ok(encoded) = serde_json::to_string(&info) {
            if let Ok(mut slot) = self.start_result.lock() {
                *slot = Some(encoded);
            }
        }
        Ok(info)
    }

    /// Immediately revokes the token, clears queued payloads, and shuts down the listener.
    pub async fn stop(&self) {
        let session = {
            let mut guard = self.active.lock().await;
            guard.take()
        };
        if let Some(mut s) = session {
            s.trigger_revoke();
            if let Some(mut task) = s.task.take() {
                let finished = tokio::time::timeout(STOP_GRACE_TIMEOUT, &mut task).await;
                if finished.is_err() {
                    task.abort();
                    let _ = task.await;
                }
            }
        }
        if let Ok(mut q) = self.queue.lock() {
            q.clear();
        }
        if let Ok(mut slot) = self.start_result.lock() {
            *slot = None;
        }
    }

    /// Returns whether an ephemeral listener is currently running.
    pub async fn is_running(&self) -> bool {
        self.active.lock().await.is_some()
    }

    /// Returns the bound socket address while running (used for diagnostics/tests).
    pub async fn bound_addr(&self) -> Option<SocketAddr> {
        self.active.lock().await.as_ref().map(|s| s.addr)
    }

    /// Takes and clears the most recent `lan_push:start` JSON result.
    pub fn take_start_result(&self) -> Option<String> {
        self.start_result.lock().ok().and_then(|mut g| g.take())
    }

    /// Drains and returns all queued validated payloads.
    pub fn drain_queue(&self) -> Vec<LanPushPayload> {
        self.queue
            .lock()
            .map(|mut q| q.drain(..).collect())
            .unwrap_or_default()
    }

    /// Drains the payload queue and encodes it as a JSON array string.
    pub fn poll_json(&self) -> String {
        let drained = self.drain_queue();
        serde_json::to_string(&drained).unwrap_or_else(|_| "[]".to_string())
    }
}

/// Returns `true` only for private LAN IP addresses (and loopback when `allow_loopback` is true).
pub fn is_allowed_peer_ip(ip: IpAddr, allow_loopback: bool) -> bool {
    match ip.to_canonical() {
        IpAddr::V4(v4) => {
            v4.is_private() || v4.is_link_local() || (allow_loopback && v4.is_loopback())
        }
        IpAddr::V6(v6) => {
            let first = v6.segments()[0];
            let is_ula = (first & 0xfe00) == 0xfc00;
            let is_link_local = (first & 0xffc0) == 0xfe80;
            is_ula || is_link_local || (allow_loopback && v6.is_loopback())
        }
    }
}

/// Strict HTML escaper preventing XSS when rendering untrusted/diagnostic text into HTML.
pub fn escape_html(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

fn default_true() -> bool {
    true
}

fn current_unix_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn generate_token_b64url(rng: &SystemRandom) -> Result<String> {
    let mut bytes = [0u8; TOKEN_BYTES];
    rng.fill(&mut bytes)
        .map_err(|_| FiraError::internal("CSPRNG failure generating lan_push token"))?;
    Ok(encode_base64url_nopad(&bytes))
}

/// Minimal RFC 4648 unpadded base64url encoder (24 bytes -> 32 URL-safe chars).
fn encode_base64url_nopad(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity((input.len() * 4).div_ceil(3));
    let mut chunks = input.chunks_exact(3);
    for chunk in &mut chunks {
        let n = ((chunk[0] as u32) << 16) | ((chunk[1] as u32) << 8) | (chunk[2] as u32);
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 6) & 0x3f) as usize] as char);
        out.push(TABLE[(n & 0x3f) as usize] as char);
    }
    let rem = chunks.remainder();
    if rem.len() == 1 {
        let n = (rem[0] as u32) << 16;
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
    } else if rem.len() == 2 {
        let n = ((rem[0] as u32) << 16) | ((rem[1] as u32) << 8);
        out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
        out.push(TABLE[((n >> 6) & 0x3f) as usize] as char);
    }
    out
}

fn probe_default_route_ipv4() -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("8.8.8.8:80").ok()?;
    match sock.local_addr().ok()?.ip() {
        IpAddr::V4(ip) if is_allowed_peer_ip(IpAddr::V4(ip), false) => Some(ip),
        _ => None,
    }
}

fn detect_lan_ipv4() -> Option<Ipv4Addr> {
    let candidates = crate::cast::dlna_probe::enumerate_lan_ipv4_interfaces();
    let route_hint = probe_default_route_ipv4();
    crate::cast::dlna_probe::select_best_local_lan_ipv4(&candidates, route_hint).or(route_hint)
}

fn payload_byte_size(payload: &LanPushPayload) -> usize {
    payload
        .kind
        .len()
        .saturating_add(payload.value.len())
        .saturating_add(payload.file_name.as_ref().map_or(0, String::len))
}

fn truncate_utf8(mut s: String, max_bytes: usize) -> String {
    if s.len() <= max_bytes {
        return s;
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    s.truncate(end);
    s
}

fn build_router(state: ServerState) -> Router {
    Router::new()
        .route("/", get(handle_root))
        .route("/diagnostics", get(handle_diagnostics))
        .route("/api/diagnostics", get(handle_diagnostics_raw))
        .route("/api/push", post(handle_push))
        .layer(DefaultBodyLimit::max(MAX_PAYLOAD_BYTES))
        .with_state(state)
}

fn authorize_request(
    state: &ServerState,
    peer: SocketAddr,
    headers: &HeaderMap,
    query: &HashMap<String, String>,
) -> std::result::Result<(), StatusCode> {
    if !is_allowed_peer_ip(peer.ip(), state.allow_loopback) {
        return Err(StatusCode::FORBIDDEN);
    }
    if state.revoked.load(Ordering::Acquire) || current_unix_ms() > state.expires_at_ms {
        return Err(StatusCode::UNAUTHORIZED);
    }
    let expected = state
        .token
        .read()
        .ok()
        .and_then(|g| g.clone())
        .filter(|t| !t.is_empty())
        .ok_or(StatusCode::UNAUTHORIZED)?;

    let provided = headers
        .get("x-fira-push-token")
        .and_then(|v| v.to_str().ok())
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .or_else(|| {
            query
                .get("token")
                .map(|s| s.trim())
                .filter(|s| !s.is_empty())
        })
        .ok_or(StatusCode::UNAUTHORIZED)?;

    let expected_tag = hmac::sign(&state.token_hmac_key, expected.as_bytes());
    if hmac::verify(
        &state.token_hmac_key,
        provided.as_bytes(),
        expected_tag.as_ref(),
    )
    .is_err()
    {
        return Err(StatusCode::UNAUTHORIZED);
    }
    Ok(())
}

fn apply_security_headers(mut resp: Response) -> Response {
    let headers = resp.headers_mut();
    headers.insert(
        header::CACHE_CONTROL,
        HeaderValue::from_static("no-store, max-age=0"),
    );
    headers.insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    headers.insert(header::X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    headers.insert(
        header::REFERRER_POLICY,
        HeaderValue::from_static("no-referrer"),
    );
    headers.insert(
        header::CONTENT_SECURITY_POLICY,
        HeaderValue::from_static(
            "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'",
        ),
    );
    resp
}

fn error_response(status: StatusCode, code: &'static str) -> Response {
    apply_security_headers(
        (
            status,
            Json(serde_json::json!({ "ok": false, "error": code })),
        )
            .into_response(),
    )
}

async fn handle_root(
    State(state): State<ServerState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Query(query): Query<HashMap<String, String>>,
) -> Response {
    if let Err(status) = authorize_request(&state, peer, &headers, &query) {
        return error_response(status, "unauthorized");
    }
    match state.mode {
        LanPushMode::Diagnostics => apply_security_headers(
            Html(render_diagnostics_html(&state.diagnostics_markdown)).into_response(),
        ),
        LanPushMode::Push => apply_security_headers(
            Html(render_push_html(
                state.allow_iptv,
                state.allow_community_source,
            ))
            .into_response(),
        ),
    }
}

async fn handle_diagnostics(
    State(state): State<ServerState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Query(query): Query<HashMap<String, String>>,
) -> Response {
    if let Err(status) = authorize_request(&state, peer, &headers, &query) {
        return error_response(status, "unauthorized");
    }
    apply_security_headers(
        Html(render_diagnostics_html(&state.diagnostics_markdown)).into_response(),
    )
}

async fn handle_diagnostics_raw(
    State(state): State<ServerState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Query(query): Query<HashMap<String, String>>,
) -> Response {
    if let Err(status) = authorize_request(&state, peer, &headers, &query) {
        return error_response(status, "unauthorized");
    }
    let mut resp = (
        StatusCode::OK,
        state.diagnostics_markdown.as_str().to_owned(),
    )
        .into_response();
    resp.headers_mut().insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("text/markdown; charset=utf-8"),
    );
    apply_security_headers(resp)
}

async fn handle_push(
    State(state): State<ServerState>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    Query(query): Query<HashMap<String, String>>,
    body: axum::body::Bytes,
) -> Response {
    if let Err(status) = authorize_request(&state, peer, &headers, &query) {
        return error_response(status, "unauthorized");
    }
    if state.mode != LanPushMode::Push {
        return error_response(StatusCode::FORBIDDEN, "read_only_mode");
    }
    if body.len() > MAX_PAYLOAD_BYTES {
        return error_response(StatusCode::PAYLOAD_TOO_LARGE, "payload_too_large");
    }
    let req: PushRequestBody = match serde_json::from_slice(&body) {
        Ok(parsed) => parsed,
        Err(_) => return error_response(StatusCode::BAD_REQUEST, "invalid_json"),
    };
    if req.kind.is_iptv() && !state.allow_iptv {
        return error_response(StatusCode::FORBIDDEN, "iptv_push_disabled");
    }
    if req.kind.is_community_source() && !state.allow_community_source {
        return error_response(StatusCode::FORBIDDEN, "community_source_push_disabled");
    }
    let validated = match validate_push_payload(req.kind, req.value, req.file_name) {
        Ok(v) => v,
        Err(code) => return error_response(StatusCode::BAD_REQUEST, code),
    };

    let id = state.next_id.fetch_add(1, Ordering::Relaxed);
    let payload = LanPushPayload {
        id,
        kind: req.kind.as_str().to_string(),
        value: validated.0,
        file_name: validated.1,
    };
    if let Ok(mut q) = state.queue.lock() {
        let incoming_bytes = payload_byte_size(&payload);
        let mut queued_bytes: usize = q.iter().map(payload_byte_size).sum();
        while q.len() >= MAX_QUEUED_PAYLOADS
            || (!q.is_empty() && queued_bytes.saturating_add(incoming_bytes) > MAX_QUEUED_BYTES)
        {
            if let Some(evicted) = q.pop_front() {
                queued_bytes = queued_bytes.saturating_sub(payload_byte_size(&evicted));
            }
        }
        q.push_back(payload);
    }

    apply_security_headers(
        (
            StatusCode::OK,
            Json(serde_json::json!({
                "ok": true,
                "id": id,
                "kind": req.kind.as_str(),
            })),
        )
            .into_response(),
    )
}

fn validate_push_payload(
    kind: LanPushKind,
    raw_value: String,
    raw_file_name: Option<String>,
) -> std::result::Result<(String, Option<String>), &'static str> {
    let file_name = raw_file_name.and_then(|name| sanitize_file_name(&name));
    match kind {
        LanPushKind::StreamUrl => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty() || trimmed.len() > MAX_URL_BYTES {
                return Err("invalid_url");
            }
            validate_stream_url(trimmed)?;
            Ok((trimmed.to_string(), file_name))
        }
        LanPushKind::IptvUrl => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty() || trimmed.len() > MAX_URL_BYTES {
                return Err("invalid_url");
            }
            validate_http_url(trimmed)?;
            Ok((trimmed.to_string(), file_name))
        }
        LanPushKind::CommunitySource => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty() {
                return Err("empty_community_source");
            }
            if raw_value.len() > MAX_PAYLOAD_BYTES {
                return Err("payload_too_large");
            }
            if trimmed.starts_with('{') || trimmed.starts_with('[') {
                serde_json::from_str::<serde_json::Value>(trimmed)
                    .map_err(|_| "invalid_community_source")?;
                return Ok((trimmed.to_string(), file_name));
            }
            if trimmed.len() > MAX_URL_BYTES {
                return Err("invalid_community_source");
            }
            let parsed = Url::parse(trimmed).map_err(|_| "invalid_community_source")?;
            match parsed.scheme() {
                "http" | "https" if parsed.host_str().is_some() => {
                    Ok((trimmed.to_string(), file_name))
                }
                "fira"
                    if parsed.host_str().is_some_and(|h| !h.is_empty())
                        || !parsed.path().trim_matches('/').is_empty() =>
                {
                    Ok((trimmed.to_string(), file_name))
                }
                _ => Err("invalid_community_source"),
            }
        }
        LanPushKind::ServerUrl => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty() || trimmed.len() > MAX_SERVER_URL_BYTES {
                return Err("invalid_server_url");
            }
            validate_http_url(trimmed)?;
            Ok((trimmed.to_string(), None))
        }
        LanPushKind::IptvText => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty() {
                return Err("empty_iptv_text");
            }
            if raw_value.len() > MAX_PAYLOAD_BYTES {
                return Err("payload_too_large");
            }
            Ok((raw_value, file_name))
        }
        LanPushKind::SubtitleFile => {
            if raw_value.trim().is_empty() {
                return Err("empty_subtitle");
            }
            if raw_value.len() > MAX_PAYLOAD_BYTES {
                return Err("payload_too_large");
            }
            Ok((raw_value, file_name))
        }
        LanPushKind::TmdbKey => {
            let trimmed = raw_value.trim();
            if trimmed.is_empty()
                || trimmed.len() > MAX_TMDB_KEY_BYTES
                || trimmed.chars().any(char::is_whitespace)
            {
                return Err("invalid_tmdb_key");
            }
            Ok((trimmed.to_string(), None))
        }
    }
}

fn validate_stream_url(raw: &str) -> std::result::Result<(), &'static str> {
    let parsed = Url::parse(raw).map_err(|_| "invalid_url")?;
    match parsed.scheme() {
        "http" | "https" | "rtsp" | "rtmp" | "rtmps" | "rtp" | "udp"
            if parsed.host_str().is_some() =>
        {
            Ok(())
        }
        _ => Err("unsupported_url_scheme"),
    }
}

fn validate_http_url(raw: &str) -> std::result::Result<(), &'static str> {
    let parsed = Url::parse(raw).map_err(|_| "invalid_url")?;
    match parsed.scheme() {
        "http" | "https" if parsed.host_str().is_some() => Ok(()),
        _ => Err("unsupported_url_scheme"),
    }
}

fn sanitize_file_name(raw: &str) -> Option<String> {
    let base = raw.rsplit(['/', '\\']).next().unwrap_or(raw);
    let cleaned: String = base
        .chars()
        .filter(|c| {
            !c.is_control() && !matches!(c, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|')
        })
        .collect();
    let trimmed = cleaned.trim().trim_matches('.');
    if trimmed.is_empty() {
        None
    } else {
        Some(truncate_utf8(trimmed.to_string(), MAX_FILE_NAME_BYTES))
    }
}

fn render_diagnostics_html(markdown: &str) -> String {
    let body_text = if markdown.trim().is_empty() {
        "No diagnostic entries recorded."
    } else {
        markdown
    };
    let escaped = escape_html(body_text);
    format!(
        r#"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Fira Player Diagnostics</title>
<style>
  :root {{ color-scheme: dark; }}
  body {{ margin:0; padding:16px; background:#07070A; color:#F5F5F7; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif; }}
  .card {{ max-width:760px; margin:0 auto; background:#101015; border:1px solid rgba(255,255,255,.12); border-radius:14px; padding:16px; }}
  .head {{ display:flex; align-items:center; justify-content:space-between; gap:12px; margin-bottom:12px; flex-wrap:wrap; }}
  h1 {{ font-size:18px; margin:0; }}
  .note {{ font-size:12px; color:#9E9EA8; margin:0 0 12px; }}
  button {{ background:#F5F5F7; color:#07070A; border:0; border-radius:999px; padding:10px 18px; font-weight:600; font-size:14px; cursor:pointer; }}
  pre {{ margin:0; padding:12px; background:#181820; border:1px solid rgba(255,255,255,.08); border-radius:10px; font-size:12px; line-height:1.45; white-space:pre-wrap; word-break:break-word; overflow-x:auto; }}
  .status {{ font-size:12px; color:#34C759; min-height:18px; margin-top:8px; }}
</style>
</head>
<body>
<div class="card">
  <div class="head">
    <h1>Fira Player Diagnostics</h1>
    <button type="button" id="copyBtn">Copy Report</button>
  </div>
  <p class="note">Read-only local LAN snapshot. Credentials, tokens, IPs, and private paths are sanitized before export.</p>
  <pre id="report">{escaped}</pre>
  <div class="status" id="status" role="status"></div>
</div>
<script>
(function(){{
  var btn = document.getElementById('copyBtn');
  var pre = document.getElementById('report');
  var status = document.getElementById('status');
  btn.addEventListener('click', function(){{
    var txt = pre.textContent || '';
    if (navigator.clipboard && navigator.clipboard.writeText) {{
      navigator.clipboard.writeText(txt).then(function(){{
        status.textContent = 'Copied to clipboard.';
      }}, function(){{ fallbackCopy(txt); }});
    }} else {{
      fallbackCopy(txt);
    }}
  }});
  function fallbackCopy(txt){{
    var ta = document.createElement('textarea');
    ta.value = txt;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.focus();
    ta.select();
    try {{
      document.execCommand('copy');
      status.textContent = 'Copied to clipboard.';
    }} catch (e) {{
      status.textContent = 'Select and copy the report manually.';
    }}
    document.body.removeChild(ta);
  }}
}})();
</script>
</body>
</html>"#
    )
}

fn render_push_html(allow_iptv: bool, allow_community_source: bool) -> String {
    let iptv_options = if allow_iptv {
        r#"<option value="iptv_url">IPTV Playlist URL</option>
        <option value="iptv_text">IPTV M3U / TXT Content</option>"#
    } else {
        ""
    };
    let community_option = if allow_community_source {
        r#"<option value="community_source">Community Source (URL / fira:// / JSON)</option>"#
    } else {
        ""
    };
    let mut note_items = vec!["Stream URL"];
    if allow_iptv {
        note_items.push("IPTV M3U/TXT");
    }
    if allow_community_source {
        note_items.push("Community Source");
    }
    note_items.push("External Subtitles");
    note_items.push("Server URL");
    note_items.push("TMDB API Key");
    let iptv_note = format!("Supports {}.", note_items.join(", "));
    let mut accept_exts = vec![".srt", ".ass", ".ssa", ".vtt"];
    if allow_iptv {
        accept_exts.extend([".m3u", ".m3u8", ".txt"]);
    }
    if allow_community_source {
        accept_exts.push(".json");
    }
    let file_accept = accept_exts.join(",");
    let mut file_kinds = vec!["k === 'subtitle_file'"];
    if allow_iptv {
        file_kinds.push("k === 'iptv_text'");
    }
    if allow_community_source {
        file_kinds.push("k === 'community_source'");
    }
    let show_file_expr = format!("({})", file_kinds.join(" || "));
    format!(
        r#"<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Fira Player LAN Push</title>
<style>
  :root {{ color-scheme: dark; }}
  body {{ margin:0; padding:16px; background:#07070A; color:#F5F5F7; font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif; }}
  .card {{ max-width:540px; margin:0 auto; background:#101015; border:1px solid rgba(255,255,255,.12); border-radius:14px; padding:18px; }}
  h1 {{ font-size:20px; margin:0 0 6px; }}
  .note {{ font-size:13px; color:#9E9EA8; margin:0 0 16px; line-height:1.4; }}
  label {{ display:block; font-size:13px; color:#9E9EA8; margin:12px 0 6px; }}
  select, input[type="text"], textarea {{ width:100%; box-sizing:border-box; background:#181820; color:#F5F5F7; border:1px solid rgba(255,255,255,.14); border-radius:10px; padding:11px 12px; font-size:15px; }}
  textarea {{ min-height:120px; resize:vertical; font-family:monospace; }}
  input[type="file"] {{ width:100%; color:#9E9EA8; font-size:13px; margin-top:4px; }}
  button {{ width:100%; margin-top:16px; background:#F5F5F7; color:#07070A; border:0; border-radius:999px; padding:12px; font-weight:600; font-size:15px; cursor:pointer; }}
  button:disabled {{ opacity:.5; }}
  .status {{ font-size:13px; margin-top:12px; min-height:20px; }}
  .ok {{ color:#34C759; }}
  .err {{ color:#FF4D6D; }}
  .hidden {{ display:none; }}
</style>
</head>
<body>
<div class="card">
  <h1>Send to Fira Player</h1>
  <p class="note">{iptv_note} Local Wi-Fi only — closes immediately when the QR modal closes.</p>
  <form id="pushForm">
    <label for="kind">Type</label>
    <select id="kind">
      <option value="stream_url">Stream URL (HTTP/HTTPS/RTSP/RTMP)</option>
      {iptv_options}
      {community_option}
      <option value="subtitle_file">External Subtitle (.srt / .ass / .vtt)</option>
      <option value="server_url">Media / NAS Server URL</option>
      <option value="tmdb_key">TMDB API Key</option>
    </select>
    <div id="fileWrap" class="hidden">
      <label for="fileInput">Choose file (optional, max 8 MiB)</label>
      <input type="file" id="fileInput" accept="{file_accept}">
    </div>
    <label for="valueInput" id="valueLabel">Value</label>
    <textarea id="valueInput" placeholder="Paste URL, API key, or file contents..."></textarea>
    <button type="submit" id="sendBtn">Send to Device</button>
    <div class="status" id="status" role="status"></div>
  </form>
</div>
<script>
(function(){{
  var token = new URLSearchParams(window.location.search).get('token') || '';
  var kindEl = document.getElementById('kind');
  var fileWrap = document.getElementById('fileWrap');
  var fileInput = document.getElementById('fileInput');
  var valueInput = document.getElementById('valueInput');
  var sendBtn = document.getElementById('sendBtn');
  var statusEl = document.getElementById('status');
  var form = document.getElementById('pushForm');
  var pickedName = null;

  function syncUi(){{
    var k = kindEl.value;
    var showFile = {show_file_expr};
    fileWrap.className = showFile ? '' : 'hidden';
    if (!showFile) pickedName = null;
  }}
  kindEl.addEventListener('change', syncUi);
  syncUi();

  fileInput.addEventListener('change', function(){{
    var f = fileInput.files && fileInput.files[0];
    if (!f) return;
    if (f.size > 8 * 1024 * 1024) {{
      statusEl.className = 'status err';
      statusEl.textContent = 'File exceeds 8 MiB limit.';
      return;
    }}
    pickedName = f.name;
    var reader = new FileReader();
    reader.onload = function(){{
      valueInput.value = String(reader.result || '');
    }};
    reader.readAsText(f);
  }});

  form.addEventListener('submit', function(e){{
    e.preventDefault();
    statusEl.className = 'status';
    statusEl.textContent = 'Sending...';
    sendBtn.disabled = true;
    fetch('/api/push', {{
      method: 'POST',
      headers: {{
        'Content-Type': 'application/json',
        'X-Fira-Push-Token': token
      }},
      body: JSON.stringify({{
        kind: kindEl.value,
        value: valueInput.value,
        file_name: pickedName
      }})
    }}).then(function(r){{
      return r.json().catch(function(){{ return {{}}; }}).then(function(data){{
        if (r.ok && data.ok) {{
          statusEl.className = 'status ok';
          statusEl.textContent = 'Sent successfully.';
          valueInput.value = '';
          pickedName = null;
          fileInput.value = '';
        }} else {{
          statusEl.className = 'status err';
          statusEl.textContent = 'Rejected: ' + (data.error || r.status);
        }}
      }});
    }}).catch(function(){{
      statusEl.className = 'status err';
      statusEl.textContent = 'Connection closed or unreachable.';
    }}).finally(function(){{
      sendBtn.disabled = false;
    }});
  }});
}})();
</script>
</body>
</html>"#
    )
}

impl crate::FiraCore {
    /// Handles `__fira_cmd__:lan_push:start` and `__fira_cmd__:lan_push:stop`.
    pub(crate) async fn handle_lan_push_cmd(&self, key: &str, value: &str) -> Result<()> {
        match key {
            CMD_LAN_PUSH_START => {
                let req: LanPushStartRequest = if value.trim().is_empty() {
                    LanPushStartRequest {
                        mode: LanPushMode::Push,
                        diagnostics_markdown: None,
                        allow_iptv: true,
                        allow_community_source: false,
                        ttl_ms: None,
                    }
                } else {
                    serde_json::from_str(value).map_err(|e| {
                        FiraError::invalid(format!("invalid lan_push:start json: {e}"))
                    })?
                };
                self.lan_push.start(req).await?;
                Ok(())
            }
            CMD_LAN_PUSH_STOP => {
                self.lan_push.stop().await;
                Ok(())
            }
            _ => Err(FiraError::invalid(format!(
                "unknown lan_push command: {key}"
            ))),
        }
    }

    /// Handles `__fira_query__:lan_push:poll` and `__fira_cmd_result__:lan_push:start`.
    pub(crate) fn handle_lan_push_query(&self, key: &str) -> Result<Option<String>> {
        match key {
            CMD_RESULT_LAN_PUSH_START => Ok(self.lan_push.take_start_result()),
            QUERY_LAN_PUSH_POLL => Ok(Some(self.lan_push.poll_json())),
            _ => Ok(None),
        }
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use std::net::{Ipv6Addr, SocketAddrV4};

    fn extract_token(url: &str) -> String {
        Url::parse(url)
            .expect("valid url")
            .query_pairs()
            .find(|(k, _)| k == "token")
            .map(|(_, v)| v.into_owned())
            .expect("token query param")
    }

    #[test]
    fn peer_ip_guard_allows_only_private_lan_and_optional_loopback() {
        assert!(is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(10, 0, 0, 5)),
            false
        ));
        assert!(is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(172, 16, 8, 1)),
            false
        ));
        assert!(is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(192, 168, 1, 20)),
            false
        ));
        assert!(is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(169, 254, 1, 2)),
            false
        ));
        assert!(!is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(8, 8, 8, 8)),
            false
        ));
        assert!(!is_allowed_peer_ip(
            IpAddr::V4(Ipv4Addr::new(100, 64, 0, 1)),
            false
        ));
        assert!(!is_allowed_peer_ip(IpAddr::V4(Ipv4Addr::LOCALHOST), false));
        assert!(is_allowed_peer_ip(IpAddr::V4(Ipv4Addr::LOCALHOST), true));

        assert!(is_allowed_peer_ip(
            IpAddr::V6("fd00::1".parse::<Ipv6Addr>().unwrap()),
            false
        ));
        assert!(is_allowed_peer_ip(
            IpAddr::V6("fe80::1".parse::<Ipv6Addr>().unwrap()),
            false
        ));
        assert!(!is_allowed_peer_ip(
            IpAddr::V6("2001:db8::1".parse::<Ipv6Addr>().unwrap()),
            false
        ));
        assert!(!is_allowed_peer_ip(IpAddr::V6(Ipv6Addr::LOCALHOST), false));
        assert!(is_allowed_peer_ip(IpAddr::V6(Ipv6Addr::LOCALHOST), true));

        // IPv4-mapped IPv6 public address must still be rejected.
        let mapped_pub = IpAddr::V6("::ffff:8.8.8.8".parse::<Ipv6Addr>().unwrap());
        assert!(!is_allowed_peer_ip(mapped_pub, true));
        let mapped_priv = IpAddr::V6("::ffff:192.168.1.9".parse::<Ipv6Addr>().unwrap());
        assert!(is_allowed_peer_ip(mapped_priv, false));
    }

    #[test]
    fn token_has_192_bits_entropy_in_32_url_safe_chars() {
        let rng = SystemRandom::new();
        let t1 = generate_token_b64url(&rng).unwrap();
        let t2 = generate_token_b64url(&rng).unwrap();
        assert_eq!(t1.len(), 32);
        assert_ne!(t1, t2);
        assert!(t1
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_'));
    }

    #[tokio::test]
    async fn auth_rejection_valid_push_and_stop_revocation() {
        let mgr = LanPushManager::new();
        let session = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: true,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        let token = extract_token(&session.url);
        let client = reqwest::Client::new();
        let push_url = format!("http://127.0.0.1:{}/api/push", session.port);

        // Missing token -> 401
        let missing = client
            .post(&push_url)
            .json(&serde_json::json!({
                "kind": "stream_url",
                "value": "https://example.com/movie.mp4"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(missing.status(), StatusCode::UNAUTHORIZED);

        // Wrong token (same length) -> 401
        let bad_token = "A".repeat(token.len());
        let wrong = client
            .post(&push_url)
            .header("X-Fira-Push-Token", &bad_token)
            .json(&serde_json::json!({
                "kind": "stream_url",
                "value": "https://example.com/movie.mp4"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(wrong.status(), StatusCode::UNAUTHORIZED);

        // Valid token -> 200 and queued
        let ok = client
            .post(&push_url)
            .header("X-Fira-Push-Token", &token)
            .json(&serde_json::json!({
                "kind": "subtitle_file",
                "value": "1\n00:00:01,000 --> 00:00:02,000\nHello",
                "file_name": "../../evil/movie.srt"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(ok.status(), StatusCode::OK);

        let drained = mgr.drain_queue();
        assert_eq!(drained.len(), 1);
        assert_eq!(drained[0].kind, "subtitle_file");
        assert_eq!(drained[0].file_name.as_deref(), Some("movie.srt"));
        assert!(mgr.drain_queue().is_empty());

        // Stop closes listener and revokes token immediately.
        let addr = mgr.bound_addr().await.unwrap();
        mgr.stop().await;
        assert!(!mgr.is_running().await);
        let after_stop = tokio::net::TcpStream::connect(addr).await;
        assert!(after_stop.is_err(), "listener must be closed after stop()");

        let req_after_stop = client
            .get(format!("http://127.0.0.1:{}/?token={token}", addr.port()))
            .send()
            .await;
        assert!(req_after_stop.is_err());
    }

    #[tokio::test]
    async fn payload_limit_rejects_over_8_mib() {
        let mgr = LanPushManager::new();
        let session = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: true,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        let token = extract_token(&session.url);
        let client = reqwest::Client::new();
        let oversized = vec![b'a'; MAX_PAYLOAD_BYTES + 1024];

        let resp = client
            .post(format!("http://127.0.0.1:{}/api/push", session.port))
            .header("X-Fira-Push-Token", &token)
            .header(header::CONTENT_TYPE, "application/json")
            .body(oversized)
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::PAYLOAD_TOO_LARGE);
        mgr.stop().await;
    }

    #[tokio::test]
    async fn allow_iptv_false_blocks_iptv_push_and_hides_html_options() {
        let mgr = LanPushManager::new();
        let session = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: false,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        let token = extract_token(&session.url);
        let client = reqwest::Client::new();

        let html = client
            .get(format!("http://127.0.0.1:{}/?token={token}", session.port))
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(!html.contains("iptv_url"));
        assert!(!html.contains("iptv_text"));

        for kind in ["iptv_url", "iptv_text"] {
            let value = if kind == "iptv_url" {
                "https://example.com/list.m3u"
            } else {
                "#EXTM3U\n#EXTINF:-1,Ch\nhttps://example.com/live.m3u8"
            };
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session.port))
                .header("X-Fira-Push-Token", &token)
                .json(&serde_json::json!({ "kind": kind, "value": value }))
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), StatusCode::FORBIDDEN);
        }

        // Stream URL remains allowed for App Store builds.
        let ok = client
            .post(format!("http://127.0.0.1:{}/api/push", session.port))
            .header("X-Fira-Push-Token", &token)
            .json(&serde_json::json!({
                "kind": "stream_url",
                "value": "https://example.com/clip.mp4"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(ok.status(), StatusCode::OK);
        mgr.stop().await;
    }

    #[tokio::test]
    async fn diagnostics_page_escapes_html_and_rejects_pushes() {
        let mgr = LanPushManager::new();
        let xss = "# Report\n<script>alert(\"xss\")</script><img src=x onerror='bad'> & ok";
        let session = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Diagnostics,
                diagnostics_markdown: Some(xss.to_string()),
                allow_iptv: false,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        assert!(session.url.contains("/diagnostics?token="));
        let token = extract_token(&session.url);
        let client = reqwest::Client::new();

        let resp = client.get(&session.url).send().await.unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(header::X_CONTENT_TYPE_OPTIONS)
                .and_then(|v| v.to_str().ok()),
            Some("nosniff")
        );
        let html = resp.text().await.unwrap();
        assert!(!html.contains("<script>alert("));
        assert!(!html.contains("<img src=x onerror="));
        assert!(html.contains("&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;"));
        assert!(html.contains("&lt;img src=x onerror=&#39;bad&#39;&gt; &amp; ok"));

        // Diagnostics session is strictly read-only.
        let push = client
            .post(format!("http://127.0.0.1:{}/api/push", session.port))
            .header("X-Fira-Push-Token", &token)
            .json(&serde_json::json!({
                "kind": "stream_url",
                "value": "https://example.com/a.mp4"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(push.status(), StatusCode::FORBIDDEN);
        mgr.stop().await;
    }

    #[test]
    fn authorize_rejects_public_peer_ip_even_with_valid_token() {
        let token = "valid_test_token_123456789012345".to_string();
        let state = ServerState {
            mode: LanPushMode::Push,
            allow_iptv: true,
            allow_community_source: false,
            allow_loopback: true,
            expires_at_ms: current_unix_ms() + 60_000,
            revoked: Arc::new(AtomicBool::new(false)),
            token: Arc::new(RwLock::new(Some(token.clone()))),
            token_hmac_key: Arc::new(
                hmac::Key::generate(hmac::HMAC_SHA256, &SystemRandom::new()).unwrap(),
            ),
            diagnostics_markdown: Arc::new(String::new()),
            queue: Arc::new(Mutex::new(VecDeque::new())),
            next_id: Arc::new(AtomicU64::new(1)),
        };
        let mut headers = HeaderMap::new();
        headers.insert("x-fira-push-token", HeaderValue::from_str(&token).unwrap());
        let query = HashMap::new();
        let public_peer = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::new(203, 0, 113, 7), 44444));
        assert_eq!(
            authorize_request(&state, public_peer, &headers, &query),
            Err(StatusCode::FORBIDDEN)
        );
        let lan_peer = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::new(192, 168, 10, 42), 55555));
        assert_eq!(
            authorize_request(&state, lan_peer, &headers, &query),
            Ok(())
        );
    }

    #[tokio::test]
    async fn community_source_gating_validation_and_stream_scheme_parity() {
        let mgr = LanPushManager::new();

        // 1. Default allow_community_source = false rejects community_source with 403 and hides HTML option.
        let session_off = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: false,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        assert!(!session_off.allow_community_source);
        let token_off = extract_token(&session_off.url);
        let client = reqwest::Client::new();
        let html_off = client
            .get(&session_off.url)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(!html_off.contains("community_source"));

        let blocked = client
            .post(format!("http://127.0.0.1:{}/api/push", session_off.port))
            .header("X-Fira-Push-Token", &token_off)
            .json(&serde_json::json!({
                "kind": "community_source",
                "value": "fira://source/import?url=https://example.com/feed.json"
            }))
            .send()
            .await
            .unwrap();
        assert_eq!(blocked.status(), StatusCode::FORBIDDEN);

        // 2. Stream URL scheme parity with Dart: http/https/rtsp/rtmp/rtmps/rtp/udp accepted; ftp/file rejected.
        for ok_url in [
            "http://192.168.1.5/live.ts",
            "https://cdn.example.com/stream.m3u8",
            "rtsp://192.168.1.10:554/stream1",
            "rtmp://live.example.com/app/key",
            "rtmps://live.example.com/app/key",
            "rtp://239.0.0.1:5004",
            "udp://239.0.0.1:1234",
        ] {
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session_off.port))
                .header("X-Fira-Push-Token", &token_off)
                .json(&serde_json::json!({ "kind": "stream_url", "value": ok_url }))
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), StatusCode::OK, "expected OK for {ok_url}");
        }
        for bad_url in [
            "file:///etc/passwd",
            "javascript:alert(1)",
            "ftp://host/a.mp4",
        ] {
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session_off.port))
                .header("X-Fira-Push-Token", &token_off)
                .json(&serde_json::json!({ "kind": "stream_url", "value": bad_url }))
                .send()
                .await
                .unwrap();
            assert_eq!(
                resp.status(),
                StatusCode::BAD_REQUEST,
                "expected 400 for {bad_url}"
            );
        }
        let _ = mgr.drain_queue();

        // 3. allow_community_source = true exposes HTML option and accepts http/https/fira:// and JSON manifest.
        let session_on = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: false,
                allow_community_source: true,
                ttl_ms: None,
            })
            .await
            .unwrap();
        assert!(session_on.allow_community_source);
        let token_on = extract_token(&session_on.url);
        let html_on = client
            .get(&session_on.url)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(html_on.contains("community_source"));

        for valid_src in [
            "https://example.com/community-feed.json",
            "http://example.com/vod",
            "fira://rule/import?url=https://example.com/r.json",
            r#"{"name":"Demo","api":"https://example.com/api.php/provide/vod/"}"#,
        ] {
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session_on.port))
                .header("X-Fira-Push-Token", &token_on)
                .json(&serde_json::json!({
                    "kind": "community_source",
                    "value": valid_src
                }))
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), StatusCode::OK, "expected OK for {valid_src}");
        }
        for invalid_src in ["", "   ", "{not-json", "javascript:alert(1)"] {
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session_on.port))
                .header("X-Fira-Push-Token", &token_on)
                .json(&serde_json::json!({
                    "kind": "community_source",
                    "value": invalid_src
                }))
                .send()
                .await
                .unwrap();
            assert_eq!(
                resp.status(),
                StatusCode::BAD_REQUEST,
                "expected 400 for {invalid_src}"
            );
        }
        let drained = mgr.drain_queue();
        assert_eq!(drained.len(), 4);
        assert!(drained.iter().all(|p| p.kind == "community_source"));
        mgr.stop().await;
    }

    #[tokio::test]
    async fn queue_enforces_aggregate_16_mib_byte_cap() {
        let mgr = LanPushManager::new();
        let session = mgr
            .start_for_test(LanPushStartRequest {
                mode: LanPushMode::Push,
                diagnostics_markdown: None,
                allow_iptv: true,
                allow_community_source: false,
                ttl_ms: None,
            })
            .await
            .unwrap();
        let token = extract_token(&session.url);
        let client = reqwest::Client::new();

        // Push five 5 MiB subtitle payloads (25 MiB total); queue must evict oldest to stay <= 16 MiB.
        let five_mib = "x".repeat(5 * 1024 * 1024);
        for i in 0..5 {
            let resp = client
                .post(format!("http://127.0.0.1:{}/api/push", session.port))
                .header("X-Fira-Push-Token", &token)
                .json(&serde_json::json!({
                    "kind": "subtitle_file",
                    "value": five_mib,
                    "file_name": format!("sub_{i}.srt"),
                }))
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), StatusCode::OK);
        }

        let drained = mgr.drain_queue();
        let total_bytes: usize = drained.iter().map(payload_byte_size).sum();
        assert!(
            total_bytes <= MAX_QUEUED_BYTES,
            "queued bytes {total_bytes} exceeded MAX_QUEUED_BYTES ({MAX_QUEUED_BYTES})"
        );
        assert_eq!(drained.len(), 3, "only 3 x 5 MiB fits under 16 MiB cap");
        assert_eq!(drained[0].file_name.as_deref(), Some("sub_2.srt"));
        assert_eq!(drained[2].file_name.as_deref(), Some("sub_4.srt"));
        mgr.stop().await;
    }
}
