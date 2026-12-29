// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Zero-Config P2P LAN Watch-Progress Sync (`v0.4.4`).
//!
//! Discovers other FirePlayer instances on the same local Wi-Fi/LAN via UDP
//! broadcast beacons (port `47657`) and exchanges incremental watch-progress
//! deltas + soft-delete tombstones over an ephemeral local HTTP endpoint
//! (`/lan-sync/v1/delta`).
//!
//! Security & privacy invariants:
//! - Strict private-LAN IP enforcement (RFC1918 + link-local; loopback allowed
//!   strictly in explicit test mode) on UDP beacons, inbound HTTP requests, and
//!   outbound HTTP sync calls (zero redirects, no system proxy).
//! - Hard 1 MiB request & response body cap (`LAN_SYNC_MAX_BODY_BYTES`).
//! - Strictly whitelisted 6-field wire record (`item_uid`, `position_ms`,
//!   `duration_ms`, `watched`, `updated_hlc`, `deleted_at_ms`) — zero
//!   credentials, tokens, server URLs, or file paths are ever transmitted.
//! - Immediate graceful shutdown of UDP and HTTP sockets when disabled.

use crate::FiraCore;
use axum::extract::{ConnectInfo, DefaultBodyLimit, State};
use axum::http::StatusCode;
use axum::routing::{get, post};
use axum::{Json, Router};
use fira_library::Library;
use fira_sync::{EntityKind, Hlc, HlcClock, SyncOp};
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, Result};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet, VecDeque};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock, Weak};
use std::time::{Duration, Instant};
use tokio::net::{TcpListener, UdpSocket};
use tokio::sync::{broadcast, watch};
use tokio::task::JoinHandle;

/// UDP discovery beacon port for zero-config LAN watch-progress sync.
pub const LAN_SYNC_UDP_PORT: u16 = 47657;

/// HTTP endpoint path for incremental watch-progress delta exchange.
pub const LAN_SYNC_DELTA_PATH: &str = "/lan-sync/v1/delta";

/// HTTP endpoint path for lightweight peer health/status checks.
pub const LAN_SYNC_STATUS_PATH: &str = "/lan-sync/v1/status";

/// Hard upper bound (1 MiB) for both HTTP request and response payloads.
pub const LAN_SYNC_MAX_BODY_BYTES: usize = 1024 * 1024;

/// Maximum tolerated forward clock drift (5 minutes = 300_000 ms) for remote HLC timestamps.
///
/// Remote records with `updated_hlc.wall_ms > now + LAN_SYNC_MAX_DRIFT_MS` are
/// rejected to prevent HLC clock poisoning and irreversible watch-history wipes.
pub const LAN_SYNC_MAX_DRIFT_MS: i64 = 5 * 60 * 1000;

/// Maximum number of watch-progress records accepted in a single delta POST batch.
pub const LAN_SYNC_MAX_BATCH_RECORDS: usize = 2000;

/// Persisted setting key controlling whether LAN sync is enabled (default `false`).
pub const SETTING_LAN_SYNC_ENABLED: &str = "lan_sync.enabled";

/// Zero-FRB query key returning live LAN sync status JSON.
pub const QUERY_LAN_SYNC_STATUS: &str = "__fira_query__:lan_sync:status";

/// Zero-FRB command key configuring LAN sync (`{"enabled": bool}`).
pub const CMD_LAN_SYNC_CONFIGURE: &str = "__fira_cmd__:lan_sync:configure";

/// Zero-FRB command key triggering an immediate sync round with discovered peers.
pub const CMD_LAN_SYNC_SYNC_NOW: &str = "__fira_cmd__:lan_sync:sync_now";

/// Zero-FRB result key populated by [`CMD_LAN_SYNC_SYNC_NOW`].
pub const CMD_RESULT_LAN_SYNC_SYNC_NOW: &str = "__fira_cmd_result__:lan_sync:sync_now";

const BEACON_MAGIC: &str = "fira-lan-sync";
const PROTOCOL_VERSION: u32 = 1;
const BEACON_INTERVAL: Duration = Duration::from_secs(5);
const PEER_TTL_MS: i64 = 60_000;
const HTTP_TIMEOUT: Duration = Duration::from_secs(5);
const MAX_UID_LEN: usize = 512;
const MAX_HLC_STR_LEN: usize = 256;
const MAX_DEVICE_ID_LEN: usize = 128;
const MAX_BEACON_BYTES: usize = 1024;
const MAX_PEERS: usize = 64;
const MAX_LEDGER_RECORDS: usize = 50_000;
const MAX_PLAYBACK_MS: u64 = 30 * 24 * 60 * 60 * 1000;
const RATE_LIMIT_WINDOW: Duration = Duration::from_secs(60);
const RATE_LIMIT_MAX_REQUESTS: usize = 30;
const RATE_LIMIT_MAX_TRACKED_IPS: usize = 256;
const LEDGER_FILE_NAME: &str = "lan_sync_ledger.json";

static LEDGER_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// Strictly whitelisted watch-progress wire record.
///
/// Only these 6 fields may ever be serialized or deserialized on the LAN sync
/// protocol. No credentials, tokens, server URLs, or filesystem paths exist in
/// this schema.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LanWatchProgressRecord {
    /// Stable media identifier (e.g. `tmdb:movie:603`, `tmdb:tv:1396:s1:e1`).
    pub item_uid: String,
    /// Playback resume position in milliseconds.
    pub position_ms: u64,
    /// Total media duration in milliseconds.
    pub duration_ms: u64,
    /// Whether the item is marked watched.
    pub watched: bool,
    /// Hybrid Logical Clock string for deterministic LWW conflict resolution.
    pub updated_hlc: String,
    /// Soft-delete tombstone timestamp (Unix ms) when history entry was removed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deleted_at_ms: Option<i64>,
}

/// Public summary of a discovered LAN peer returned by [`QUERY_LAN_SYNC_STATUS`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanSyncPeerInfo {
    /// Remote device unique identifier.
    pub device_id: String,
    /// Human-readable device name.
    pub name: String,
    /// Remote platform identifier (e.g. `android`, `windows`, `macos`, `ios`).
    pub platform: String,
    /// Validated private LAN IP address of the peer.
    pub host: String,
    /// Timestamp (Unix ms) of the most recent beacon or delta exchange.
    pub last_seen_ms: i64,
    /// Timestamp (Unix ms) of the last successful sync with this peer.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_sync_ms: Option<i64>,
}

/// Live LAN sync status snapshot returned by [`QUERY_LAN_SYNC_STATUS`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanSyncStatus {
    /// Whether LAN watch-progress sync is enabled in user settings.
    pub enabled: bool,
    /// Whether local UDP/HTTP listeners are currently active.
    pub running: bool,
    /// Number of currently online LAN peers.
    pub peer_count: u32,
    /// Online LAN peer list sorted by name.
    pub peers: Vec<LanSyncPeerInfo>,
    /// Timestamp (Unix ms) of the most recent sync across any peer.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_sync_ms: Option<i64>,
    /// Number of watch-progress/tombstone records merged in the last sync.
    pub last_merged: u64,
    /// Optional non-fatal warning (e.g. UDP discovery port fallback when `:47657` is busy).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub warning: Option<String>,
}

/// Result summary returned by [`CMD_LAN_SYNC_SYNC_NOW`].
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanSyncNowReport {
    /// Total watch-progress and tombstone records merged locally.
    pub merged: u64,
    /// Number of peers successfully contacted during this sync round.
    pub peers_contacted: u32,
}

/// Bidirectional HTTP delta request payload for `POST /lan-sync/v1/delta`.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LanDeltaRequest {
    /// Protocol version (`1`).
    pub protocol_version: u32,
    /// Sender device identifier.
    pub device_id: String,
    /// Sender display name.
    pub device_name: String,
    /// Sender platform identifier.
    pub platform: String,
    /// Optional legacy incremental cursor: responder only returns records with
    /// `updated_hlc > since_hlc` when `since_rev` is omitted.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub since_hlc: Option<String>,
    /// Optional monotonic responder ledger revision cursor. Preferred over
    /// `since_hlc` so records with older remote HLCs are never skipped.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub since_rev: Option<u64>,
    /// Strictly whitelisted watch-progress delta records pushed by sender.
    #[serde(default)]
    pub records: Vec<LanWatchProgressRecord>,
}

/// Bidirectional HTTP delta response payload for `POST /lan-sync/v1/delta`.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct LanDeltaResponse {
    /// Protocol version (`1`).
    pub protocol_version: u32,
    /// Responder device identifier.
    pub device_id: String,
    /// Responder display name.
    pub device_name: String,
    /// Responder platform identifier.
    pub platform: String,
    /// Number of incoming records merged by the responder.
    pub merged: u64,
    /// Monotonic responder ledger revision covering all returned records.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub latest_rev: Option<u64>,
    /// Strictly whitelisted watch-progress delta records returned by responder.
    #[serde(default)]
    pub records: Vec<LanWatchProgressRecord>,
}

/// Lightweight peer status response payload for `GET /lan-sync/v1/status`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LanHttpStatusResponse {
    /// Protocol version (`1`).
    pub protocol_version: u32,
    /// Local device identifier.
    pub device_id: String,
    /// Local device display name.
    pub device_name: String,
    /// Local platform identifier.
    pub platform: String,
    /// Always `true` while the HTTP endpoint is active.
    pub running: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct LanBeaconPacket {
    magic: String,
    v: u32,
    device_id: String,
    name: String,
    platform: String,
    http_port: u16,
}

#[derive(Debug, Clone, Deserialize)]
struct LanSyncConfigurePayload {
    enabled: bool,
    #[serde(default)]
    device_name: Option<String>,
}

#[derive(Debug, Clone)]
struct TrackedPeer {
    device_id: String,
    name: String,
    platform: String,
    host: IpAddr,
    http_port: u16,
    last_seen_ms: i64,
    last_sync_ms: Option<i64>,
    last_sent_hlc: Option<String>,
    last_received_hlc: Option<String>,
    last_sent_rev: Option<u64>,
    last_received_rev: Option<u64>,
    pinned: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct PersistedLedger {
    records: BTreeMap<String, LanWatchProgressRecord>,
    #[serde(default)]
    record_revs: BTreeMap<String, u64>,
    #[serde(default)]
    next_rev: u64,
    #[serde(default)]
    last_sync_ms: Option<i64>,
    #[serde(default)]
    last_merged: u64,
}

struct LedgerState {
    records: BTreeMap<String, LanWatchProgressRecord>,
    record_revs: BTreeMap<String, u64>,
    next_rev: u64,
    clock: HlcClock,
    last_sync_ms: Option<i64>,
    last_merged: u64,
}

impl LedgerState {
    fn upsert_record(&mut self, uid: String, record: LanWatchProgressRecord) -> u64 {
        self.next_rev = self.next_rev.saturating_add(1);
        let rev = self.next_rev;
        self.records.insert(uid.clone(), record);
        self.record_revs.insert(uid, rev);
        rev
    }

    fn snapshot(&self) -> PersistedLedger {
        PersistedLedger {
            records: self.records.clone(),
            record_revs: self.record_revs.clone(),
            next_rev: self.next_rev,
            last_sync_ms: self.last_sync_ms,
            last_merged: self.last_merged,
        }
    }
}

struct RunningServer {
    shutdown_tx: watch::Sender<bool>,
    tasks: Vec<JoinHandle<()>>,
    http_port: u16,
    allow_loopback: bool,
}

impl Drop for RunningServer {
    fn drop(&mut self) {
        let _ = self.shutdown_tx.send(true);
        for task in self.tasks.drain(..) {
            task.abort();
        }
    }
}

/// Non-cyclic handle carrying only what LAN sync HTTP handlers need from [`FiraCore`].
///
/// Holding this instead of [`FiraCore`] avoids the `FiraCore` -> `Arc<LanSyncManager>`
/// -> `RunningServer` -> `HttpRouteState` -> `FiraCore` reference cycle.
#[derive(Clone)]
struct LanSyncRuntimeHandle {
    library: Library,
    events: broadcast::Sender<CoreEvent>,
}

impl LanSyncRuntimeHandle {
    fn from_core(core: &FiraCore) -> Self {
        Self {
            library: core.library().clone(),
            events: core.events.clone(),
        }
    }
}

/// Sliding-window per-IP rate limiter for LAN sync HTTP endpoints.
struct IpRateLimiter {
    window: Duration,
    max_requests: usize,
    hits: Mutex<HashMap<IpAddr, VecDeque<Instant>>>,
}

impl IpRateLimiter {
    fn new(window: Duration, max_requests: usize) -> Self {
        Self {
            window,
            max_requests,
            hits: Mutex::new(HashMap::new()),
        }
    }

    fn check_and_record(&self, ip: IpAddr, now: Instant) -> bool {
        let Ok(mut map) = self.hits.lock() else {
            return false;
        };
        let window = self.window;
        if !map.contains_key(&ip) && map.len() >= RATE_LIMIT_MAX_TRACKED_IPS {
            map.retain(|_, q| {
                while q
                    .front()
                    .is_some_and(|&t| now.saturating_duration_since(t) >= window)
                {
                    q.pop_front();
                }
                !q.is_empty()
            });
            if map.len() >= RATE_LIMIT_MAX_TRACKED_IPS {
                if let Some(oldest_ip) = map
                    .iter()
                    .min_by_key(|(_, q)| q.back().copied().unwrap_or(now))
                    .map(|(k, _)| *k)
                {
                    map.remove(&oldest_ip);
                }
            }
        }
        let q = map.entry(ip).or_default();
        while q
            .front()
            .is_some_and(|&t| now.saturating_duration_since(t) >= window)
        {
            q.pop_front();
        }
        if q.len() >= self.max_requests {
            return false;
        }
        q.push_back(now);
        true
    }
}

/// Options for starting [`LanSyncManager`] (primarily for deterministic testing).
#[derive(Debug, Clone, Copy)]
pub struct LanSyncStartOptions {
    /// HTTP bind IP address (`0.0.0.0` in production, `127.0.0.1` in tests).
    pub http_bind_ip: IpAddr,
    /// HTTP port (`0` for OS-assigned ephemeral port).
    pub http_port: u16,
    /// Whether to bind and broadcast UDP beacons on [`LAN_SYNC_UDP_PORT`].
    pub enable_udp_beacon: bool,
    /// UDP port override (defaults to [`LAN_SYNC_UDP_PORT`]).
    pub udp_port: u16,
    /// Whether loopback IPs (`127.0.0.1` / `::1`) are accepted as valid peers.
    pub allow_loopback: bool,
}

impl Default for LanSyncStartOptions {
    fn default() -> Self {
        Self {
            http_bind_ip: IpAddr::V4(Ipv4Addr::UNSPECIFIED),
            http_port: 0,
            enable_udp_beacon: true,
            udp_port: LAN_SYNC_UDP_PORT,
            allow_loopback: false,
        }
    }
}

/// Validates whether an IP address belongs to an allowed local network subnet.
///
/// Permits RFC1918 IPv4 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`),
/// IPv4 link-local (`169.254.0.0/16`), IPv6 unique-local (`fc00::/7`), and
/// IPv6 link-local (`fe80::/10`). Loopback (`127.0.0.0/8`, `::1`) is accepted
/// ONLY when `allow_loopback` is `true` (explicit in-process test mode).
/// Public, CGNAT (`100.64.0.0/10`), multicast, broadcast, and unspecified IPs
/// are always rejected.
pub fn is_allowed_lan_ip(ip: IpAddr, allow_loopback: bool) -> bool {
    match ip {
        IpAddr::V4(v4) => is_allowed_lan_ipv4(v4, allow_loopback),
        IpAddr::V6(v6) => {
            if let Some(mapped) = v6.to_ipv4_mapped() {
                return is_allowed_lan_ipv4(mapped, allow_loopback);
            }
            if v6.is_unspecified() || v6.is_multicast() {
                return false;
            }
            if v6.is_loopback() {
                return allow_loopback;
            }
            let first = v6.segments()[0];
            let is_link_local = (first & 0xffc0) == 0xfe80;
            let is_unique_local = (first & 0xfe00) == 0xfc00;
            is_link_local || is_unique_local
        }
    }
}

fn is_allowed_lan_ipv4(v4: Ipv4Addr, allow_loopback: bool) -> bool {
    if v4.is_unspecified() || v4.is_broadcast() || v4.is_multicast() {
        return false;
    }
    if v4.is_loopback() {
        return allow_loopback;
    }
    v4.is_private() || v4.is_link_local()
}

fn sanitize_label(raw: &str, fallback: &str) -> String {
    let cleaned: String = raw
        .chars()
        .filter(|c| !c.is_control())
        .take(64)
        .collect::<String>()
        .trim()
        .to_string();
    if cleaned.is_empty() {
        fallback.to_string()
    } else {
        cleaned
    }
}

fn is_valid_item_uid(uid: &str) -> bool {
    let trimmed = uid.trim();
    !trimmed.is_empty() && trimmed.len() <= MAX_UID_LEN && !trimmed.chars().any(char::is_control)
}

fn compare_hlc_str(a: &str, b: &str) -> std::cmp::Ordering {
    match (Hlc::parse(a), Hlc::parse(b)) {
        (Some(ha), Some(hb)) => ha.cmp(&hb),
        _ => a.cmp(b),
    }
}

/// Manager owning the zero-config LAN watch-progress sync lifecycle, peer
/// registry, HLC ledger, UDP discovery beacon, and ephemeral HTTP endpoint.
pub struct LanSyncManager {
    device_id: String,
    platform: String,
    device_name: RwLock<String>,
    ledger_path: PathBuf,
    ledger_save_lock: Mutex<()>,
    ledger: Mutex<LedgerState>,
    peers: Mutex<HashMap<String, TrackedPeer>>,
    udp_warning: RwLock<Option<String>>,
    server: tokio::sync::Mutex<Option<RunningServer>>,
    http_client: reqwest::Client,
}

/// Descriptor used to register or update a discovered LAN sync peer.
#[derive(Debug, Clone)]
pub struct LanSyncPeerEndpoint<'a> {
    /// Remote device unique identifier.
    pub device_id: &'a str,
    /// Human-readable device name.
    pub name: &'a str,
    /// Remote platform identifier.
    pub platform: &'a str,
    /// Validated private LAN IP address.
    pub host: IpAddr,
    /// Remote ephemeral HTTP port.
    pub http_port: u16,
    /// Whether loopback IPs are permitted (explicit test mode only).
    pub allow_loopback: bool,
    /// Whether this peer entry is pinned against TTL expiry (tests/manual).
    pub pinned: bool,
}

impl LanSyncManager {
    /// Creates a new manager (initially stopped; zero sockets bound until started).
    pub fn new(data_dir: &Path, device_id: String, platform: String) -> Self {
        let ledger_path = data_dir.join(LEDGER_FILE_NAME);
        let persisted = load_ledger(&ledger_path);
        let mut clock = HlcClock::new(&device_id);
        let now = now_ms();
        let mut record_revs = persisted.record_revs;
        let mut next_rev = persisted
            .next_rev
            .max(record_revs.values().copied().max().unwrap_or(0));
        for (uid, rec) in &persisted.records {
            if let Some(hlc) = Hlc::parse(&rec.updated_hlc) {
                clock.observe_bounded(&hlc, now, LAN_SYNC_MAX_DRIFT_MS);
            }
            if !record_revs.contains_key(uid) {
                next_rev = next_rev.saturating_add(1);
                record_revs.insert(uid.clone(), next_rev);
            }
        }
        record_revs.retain(|uid, _| persisted.records.contains_key(uid));
        let http_client = reqwest::Client::builder()
            .no_proxy()
            .redirect(reqwest::redirect::Policy::none())
            .timeout(HTTP_TIMEOUT)
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());

        Self {
            device_id,
            platform: sanitize_label(&platform, "unknown"),
            device_name: RwLock::new(crate::connect::DEFAULT_DEVICE_NAME.to_string()),
            ledger_path,
            ledger_save_lock: Mutex::new(()),
            ledger: Mutex::new(LedgerState {
                records: persisted.records,
                record_revs,
                next_rev,
                clock,
                last_sync_ms: persisted.last_sync_ms,
                last_merged: persisted.last_merged,
            }),
            peers: Mutex::new(HashMap::new()),
            udp_warning: RwLock::new(None),
            server: tokio::sync::Mutex::new(None),
            http_client,
        }
    }

    /// Returns this device's sync identifier.
    pub fn device_id(&self) -> &str {
        &self.device_id
    }

    /// Returns the currently bound ephemeral HTTP port when running.
    pub async fn http_port(&self) -> Option<u16> {
        self.server.lock().await.as_ref().map(|s| s.http_port)
    }

    /// Returns whether the LAN sync HTTP/UDP runtime is currently active.
    pub async fn is_running(&self) -> bool {
        self.server.lock().await.is_some()
    }

    fn current_device_name(&self) -> String {
        self.device_name
            .read()
            .map(|g| g.clone())
            .unwrap_or_else(|_| crate::connect::DEFAULT_DEVICE_NAME.to_string())
    }

    fn set_device_name(&self, name: &str) {
        let clean = sanitize_label(name, crate::connect::DEFAULT_DEVICE_NAME);
        if let Ok(mut guard) = self.device_name.write() {
            *guard = clean;
        }
    }

    fn current_udp_warning(&self) -> Option<String> {
        self.udp_warning.read().ok().and_then(|g| g.clone())
    }

    fn set_udp_warning(&self, warning: Option<String>) {
        if let Ok(mut guard) = self.udp_warning.write() {
            *guard = warning;
        }
    }

    /// Serializes ledger persistence under `ledger_save_lock`, always snapshotting
    /// the latest state after acquiring the save lock so concurrent writes can
    /// never race or overwrite newer state on Windows or POSIX.
    fn persist_ledger(&self) {
        let Ok(_save_guard) = self.ledger_save_lock.lock() else {
            return;
        };
        let snapshot = {
            let Ok(ledger_guard) = self.ledger.lock() else {
                return;
            };
            ledger_guard.snapshot()
        };
        save_ledger(&self.ledger_path, &snapshot);
    }

    /// Starts the ephemeral HTTP `/lan-sync/v1/delta` and `/lan-sync/v1/status`
    /// server and optional UDP discovery beacon. Idempotent if already running.
    pub async fn start(self: &Arc<Self>, core: FiraCore, opts: LanSyncStartOptions) -> Result<u16> {
        let mut guard = self.server.lock().await;
        if let Some(running) = guard.as_ref() {
            return Ok(running.http_port);
        }

        if let Ok(Some(saved_name)) = core
            .library()
            .get_setting(crate::connect::SETTING_DEVICE_NAME.to_string())
            .await
        {
            self.set_device_name(&saved_name);
        }

        let runtime = LanSyncRuntimeHandle::from_core(&core);
        drop(core);

        let bind_addr = SocketAddr::new(opts.http_bind_ip, opts.http_port);
        let listener = TcpListener::bind(bind_addr).await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("lan_sync bind http {bind_addr}: {e}"),
            )
        })?;
        let http_port = listener.local_addr()?.port();

        let (shutdown_tx, shutdown_rx) = watch::channel(false);
        let rate_limiter = Arc::new(IpRateLimiter::new(
            RATE_LIMIT_WINDOW,
            RATE_LIMIT_MAX_REQUESTS,
        ));
        let state = HttpRouteState {
            runtime,
            manager: Arc::downgrade(self),
            rate_limiter,
            allow_loopback: opts.allow_loopback,
        };
        let app = Router::new()
            .route(LAN_SYNC_DELTA_PATH, post(handle_delta_post))
            .route(LAN_SYNC_STATUS_PATH, get(handle_status_get))
            .layer(DefaultBodyLimit::max(LAN_SYNC_MAX_BODY_BYTES))
            .with_state(state);

        let mut http_shutdown = shutdown_rx.clone();
        let http_task = tokio::spawn(async move {
            let server = axum::serve(
                listener,
                app.into_make_service_with_connect_info::<SocketAddr>(),
            )
            .with_graceful_shutdown(async move {
                while !*http_shutdown.borrow() {
                    if http_shutdown.changed().await.is_err() {
                        break;
                    }
                }
            });
            if let Err(err) = server.await {
                tracing::debug!(target: "fira_lan_sync", error = %err, "lan sync http server exited");
            }
        });

        let mut tasks = vec![http_task];
        self.set_udp_warning(None);
        if opts.enable_udp_beacon {
            let udp_bind = SocketAddr::new(IpAddr::V4(Ipv4Addr::UNSPECIFIED), opts.udp_port);
            let bound_udp = match bind_udp_reuse(udp_bind) {
                Ok(s) => Some(s),
                Err(err) => {
                    tracing::debug!(
                        target: "fira_lan_sync",
                        port = opts.udp_port,
                        error = %err,
                        "lan_sync udp port busy, falling back to ephemeral udp socket"
                    );
                    match UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).await {
                        Ok(s) => {
                            let _ = s.set_broadcast(true);
                            let fallback_port = s.local_addr().map(|a| a.port()).unwrap_or(0);
                            self.set_udp_warning(Some(format!(
                                "UDP discovery port {} busy ({err}); using fallback port {fallback_port} — outbound discovery beacons still announce this device, but incoming LAN discovery broadcasts may not be received",
                                opts.udp_port
                            )));
                            Some(s)
                        }
                        Err(fallback_err) => {
                            tracing::warn!(
                                target: "fira_lan_sync",
                                error = %fallback_err,
                                "lan_sync udp unavailable"
                            );
                            self.set_udp_warning(Some(format!(
                                "UDP discovery unavailable on port {}: {fallback_err}",
                                opts.udp_port
                            )));
                            None
                        }
                    }
                }
            };
            if let Some(socket) = bound_udp {
                let mgr = Arc::downgrade(self);
                let udp_shutdown = shutdown_rx.clone();
                let udp_task = tokio::spawn(async move {
                    run_udp_beacon_loop(
                        mgr,
                        socket,
                        http_port,
                        opts.udp_port,
                        opts.allow_loopback,
                        udp_shutdown,
                    )
                    .await;
                });
                tasks.push(udp_task);
            }
        }

        *guard = Some(RunningServer {
            shutdown_tx,
            tasks,
            http_port,
            allow_loopback: opts.allow_loopback,
        });
        tracing::info!(
            target: "fira_lan_sync",
            http_port,
            udp_enabled = opts.enable_udp_beacon,
            "lan watch-progress sync started"
        );
        Ok(http_port)
    }

    /// Gracefully stops the HTTP listener and UDP beacon tasks, releasing all sockets.
    pub async fn stop(&self) {
        let running = {
            let mut guard = self.server.lock().await;
            guard.take()
        };
        if let Some(mut srv) = running {
            let _ = srv.shutdown_tx.send(true);
            let tasks = std::mem::take(&mut srv.tasks);
            for mut handle in tasks {
                if tokio::time::timeout(Duration::from_secs(2), &mut handle)
                    .await
                    .is_err()
                {
                    handle.abort();
                }
            }
            self.set_udp_warning(None);
            tracing::info!(target: "fira_lan_sync", "lan watch-progress sync stopped");
        }
    }

    /// Registers a peer directly (used by UDP discovery and in-process tests).
    ///
    /// Rejects non-private IPs (and loopback unless `allow_loopback` is `true`)
    /// as well as self-advertising packets.
    pub fn upsert_peer(&self, peer: LanSyncPeerEndpoint<'_>) -> bool {
        let clean_id = peer.device_id.trim();
        if clean_id.is_empty()
            || clean_id.len() > 128
            || clean_id == self.device_id
            || peer.http_port == 0
            || !is_allowed_lan_ip(peer.host, peer.allow_loopback)
        {
            return false;
        }
        let now = now_ms();
        let Ok(mut map) = self.peers.lock() else {
            return false;
        };
        prune_stale_peers_locked(&mut map, now);
        if !map.contains_key(clean_id) && map.len() >= MAX_PEERS {
            if let Some(oldest_key) = map
                .iter()
                .filter(|(_, p)| !p.pinned)
                .min_by_key(|(_, p)| p.last_seen_ms)
                .map(|(k, _)| k.clone())
            {
                map.remove(&oldest_key);
            } else {
                return false;
            }
        }
        let clean_name = sanitize_label(peer.name, &peer.host.to_string());
        let clean_platform = sanitize_label(peer.platform, "unknown");
        map.entry(clean_id.to_string())
            .and_modify(|p| {
                p.name = clean_name.clone();
                p.platform = clean_platform.clone();
                p.host = peer.host;
                p.http_port = peer.http_port;
                p.last_seen_ms = now;
                if peer.pinned {
                    p.pinned = true;
                }
            })
            .or_insert_with(|| TrackedPeer {
                device_id: clean_id.to_string(),
                name: clean_name,
                platform: clean_platform,
                host: peer.host,
                http_port: peer.http_port,
                last_seen_ms: now,
                last_sync_ms: None,
                last_sent_hlc: None,
                last_received_hlc: None,
                last_sent_rev: None,
                last_received_rev: None,
                pinned: peer.pinned,
            });
        true
    }

    /// Returns a snapshot of online peers after pruning stale entries.
    pub fn list_peers(&self) -> Vec<LanSyncPeerInfo> {
        let now = now_ms();
        let Ok(mut map) = self.peers.lock() else {
            return Vec::new();
        };
        prune_stale_peers_locked(&mut map, now);
        let mut peers: Vec<LanSyncPeerInfo> = map
            .values()
            .map(|p| LanSyncPeerInfo {
                device_id: p.device_id.clone(),
                name: p.name.clone(),
                platform: p.platform.clone(),
                host: p.host.to_string(),
                last_seen_ms: p.last_seen_ms,
                last_sync_ms: p.last_sync_ms,
            })
            .collect();
        peers.sort_by(|a, b| {
            a.name
                .to_lowercase()
                .cmp(&b.name.to_lowercase())
                .then_with(|| a.device_id.cmp(&b.device_id))
        });
        peers
    }

    /// Records a local soft-delete tombstone for `item_uid`, removing it from
    /// `fira-library`'s `watch_progress` and stamping a fresh HLC so LAN peers
    /// converge on the deletion without resurrecting stale progress.
    pub async fn record_local_tombstone(&self, library: &Library, item_uid: &str) -> Result<()> {
        let uid = item_uid.trim();
        if !is_valid_item_uid(uid) {
            return Err(FiraError::invalid(
                "invalid item_uid for lan_sync tombstone",
            ));
        }
        let _ = library.remove_watch_history_entry(None, uid).await?;
        let now = now_ms();
        {
            let mut guard = self
                .ledger
                .lock()
                .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;
            let hlc = guard.clock.tick(now).to_string();
            let existing_duration = guard.records.get(uid).map(|r| r.duration_ms).unwrap_or(0);
            guard.upsert_record(
                uid.to_string(),
                LanWatchProgressRecord {
                    item_uid: uid.to_string(),
                    position_ms: 0,
                    duration_ms: existing_duration,
                    watched: false,
                    updated_hlc: hlc,
                    deleted_at_ms: Some(now),
                },
            );
        }
        self.persist_ledger();
        Ok(())
    }

    /// Reconciles local `fira-library` watch-progress state into the LAN sync
    /// HLC ledger (capturing new playback updates and local history deletions).
    pub async fn refresh_local_snapshot(&self, library: &Library) -> Result<()> {
        // 1. Collect candidate item UIDs + latest HLC from sync_outbox (catches
        //    both catalog-backed and direct UID watch_progress saves).
        let mut outbox_hlcs: HashMap<String, Hlc> = HashMap::new();
        if let Ok(ops) = library.list_pending_sync_ops(4096).await {
            for op in ops {
                if op.entity == EntityKind::WatchProgress && is_valid_item_uid(&op.entity_id) {
                    outbox_hlcs
                        .entry(op.entity_id)
                        .and_modify(|cur| {
                            if op.hlc > *cur {
                                *cur = op.hlc.clone();
                            }
                        })
                        .or_insert(op.hlc);
                }
            }
        }

        // 2. Bulk-load all current SQLite watch_progress rows in a single query
        //    (eliminates per-UID N+1 SQLite queries) and union with outbox + ledger UIDs
        //    so local deletions via `remove_watch_history_entry` are also detected.
        let bulk_progress = library.list_all_watch_progress().await?;

        let tracked_uids: Vec<String> = {
            let guard = self
                .ledger
                .lock()
                .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;
            guard.records.keys().cloned().collect()
        };

        let mut candidate_uids: BTreeSet<String> = outbox_hlcs.keys().cloned().collect();
        for uid in bulk_progress.keys() {
            if is_valid_item_uid(uid) {
                candidate_uids.insert(uid.clone());
            }
        }
        for uid in tracked_uids {
            candidate_uids.insert(uid);
        }

        // 3. Map candidate UIDs directly against the single bulk SQLite snapshot.
        let mut live_progress: HashMap<String, Option<fira_types::WatchProgress>> =
            HashMap::with_capacity(candidate_uids.len());
        for uid in candidate_uids {
            let wp = bulk_progress.get(&uid).cloned();
            live_progress.insert(uid, wp);
        }

        // 4. Reconcile into HLC ledger.
        let now = now_ms();
        let mut dirty = false;
        {
            let mut guard = self
                .ledger
                .lock()
                .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;

            for (uid, maybe_wp) in live_progress {
                let outbox_hlc = outbox_hlcs.get(&uid);
                match maybe_wp {
                    Some(wp) => {
                        let existing = guard.records.get(&uid).cloned();
                        let should_update = match existing.as_ref() {
                            None => true,
                            Some(cur) => {
                                if cur.deleted_at_ms.is_some() {
                                    // Local row exists again after a previous tombstone:
                                    // only revive if outbox has a newer HLC or playback occurred after deletion.
                                    let del_ms = cur.deleted_at_ms.unwrap_or(0);
                                    outbox_hlc.is_some_and(|oh| {
                                        compare_hlc_str(&oh.to_string(), &cur.updated_hlc)
                                            == std::cmp::Ordering::Greater
                                    }) || wp.last_played_at > del_ms
                                } else {
                                    let values_differ = cur.position_ms != wp.position_ms
                                        || cur.duration_ms != wp.duration_ms
                                        || cur.watched != wp.is_watched;
                                    let outbox_newer = outbox_hlc.is_some_and(|oh| {
                                        compare_hlc_str(&oh.to_string(), &cur.updated_hlc)
                                            == std::cmp::Ordering::Greater
                                    });
                                    values_differ || outbox_newer
                                }
                            }
                        };
                        if should_update {
                            let chosen_hlc = if let Some(oh) = outbox_hlc {
                                let is_strictly_newer = existing.as_ref().is_none_or(|cur| {
                                    compare_hlc_str(&oh.to_string(), &cur.updated_hlc)
                                        == std::cmp::Ordering::Greater
                                });
                                if is_strictly_newer
                                    && oh.wall_ms <= now.saturating_add(LAN_SYNC_MAX_DRIFT_MS)
                                {
                                    guard.clock.observe_bounded(oh, now, LAN_SYNC_MAX_DRIFT_MS);
                                    oh.to_string()
                                } else {
                                    guard.clock.tick(now).to_string()
                                }
                            } else if existing.is_none()
                                && wp.last_played_at > 0
                                && wp.last_played_at <= now.saturating_add(LAN_SYNC_MAX_DRIFT_MS)
                            {
                                let synth = Hlc {
                                    wall_ms: wp.last_played_at,
                                    counter: 0,
                                    device: self.device_id.clone(),
                                };
                                guard
                                    .clock
                                    .observe_bounded(&synth, now, LAN_SYNC_MAX_DRIFT_MS);
                                synth.to_string()
                            } else {
                                guard.clock.tick(now).to_string()
                            };
                            guard.upsert_record(
                                uid.clone(),
                                LanWatchProgressRecord {
                                    item_uid: uid,
                                    position_ms: wp.position_ms.min(MAX_PLAYBACK_MS),
                                    duration_ms: wp.duration_ms.min(MAX_PLAYBACK_MS),
                                    watched: wp.is_watched,
                                    updated_hlc: chosen_hlc,
                                    deleted_at_ms: None,
                                },
                            );
                            dirty = true;
                        }
                    }
                    None => {
                        // Previously live record disappeared from watch_progress -> promote to tombstone.
                        if let Some(cur) = guard.records.get(&uid).cloned() {
                            if cur.deleted_at_ms.is_none() {
                                let hlc = guard.clock.tick(now).to_string();
                                guard.upsert_record(
                                    uid,
                                    LanWatchProgressRecord {
                                        item_uid: cur.item_uid,
                                        position_ms: 0,
                                        duration_ms: cur.duration_ms,
                                        watched: false,
                                        updated_hlc: hlc,
                                        deleted_at_ms: Some(now),
                                    },
                                );
                                dirty = true;
                            }
                        }
                    }
                }
            }
        }

        if dirty {
            self.persist_ledger();
        }
        Ok(())
    }

    /// Exports strictly whitelisted delta records newer than `since_hlc`,
    /// bounded so the encoded delta payload stays well within [`LAN_SYNC_MAX_BODY_BYTES`].
    pub fn export_delta(&self, since_hlc: Option<&str>) -> Vec<LanWatchProgressRecord> {
        self.export_delta_with_cursor(None, since_hlc, &HashSet::new())
            .0
    }

    fn export_delta_with_cursor(
        &self,
        since_rev: Option<u64>,
        since_hlc: Option<&str>,
        exclude_uids: &HashSet<String>,
    ) -> (Vec<LanWatchProgressRecord>, u64) {
        let Ok(guard) = self.ledger.lock() else {
            return (Vec::new(), 0);
        };
        let current_rev = guard.next_rev;
        let mut entries: Vec<(u64, LanWatchProgressRecord)> = if let Some(cursor_rev) = since_rev {
            // If responder ledger was recreated with a smaller next_rev, fall back to 0 for full resync.
            let eff_cursor = if cursor_rev > current_rev {
                0
            } else {
                cursor_rev
            };
            let mut list: Vec<(u64, LanWatchProgressRecord)> = guard
                .records
                .iter()
                .filter_map(|(uid, rec)| {
                    if exclude_uids.contains(uid) {
                        return None;
                    }
                    let rev = guard.record_revs.get(uid).copied().unwrap_or(0);
                    (rev > eff_cursor).then(|| (rev, rec.clone()))
                })
                .collect();
            list.sort_by_key(|(rev, _)| *rev);
            list
        } else if let Some(cursor) = since_hlc.filter(|s| !s.is_empty()) {
            let mut list: Vec<(u64, LanWatchProgressRecord)> = guard
                .records
                .iter()
                .filter_map(|(uid, rec)| {
                    if exclude_uids.contains(uid) {
                        return None;
                    }
                    (compare_hlc_str(&rec.updated_hlc, cursor) == std::cmp::Ordering::Greater).then(
                        || {
                            (
                                guard.record_revs.get(uid).copied().unwrap_or(0),
                                rec.clone(),
                            )
                        },
                    )
                })
                .collect();
            list.sort_by(|a, b| compare_hlc_str(&a.1.updated_hlc, &b.1.updated_hlc));
            list
        } else {
            let mut list: Vec<(u64, LanWatchProgressRecord)> = guard
                .records
                .iter()
                .filter_map(|(uid, rec)| {
                    if exclude_uids.contains(uid) {
                        return None;
                    }
                    let rev = guard.record_revs.get(uid).copied().unwrap_or(0);
                    Some((rev, rec.clone()))
                })
                .collect();
            list.sort_by_key(|(rev, _)| *rev);
            list
        };

        // Enforce strict payload size budget (leave headroom for envelope JSON).
        const ENVELOPE_HEADROOM: usize = 4096;
        let max_records_bytes = LAN_SYNC_MAX_BODY_BYTES.saturating_sub(ENVELOPE_HEADROOM);
        let mut total_bytes = 2usize; // "[]"
        let mut bounded = Vec::with_capacity(entries.len());
        let mut last_included_rev = since_rev.filter(|&r| r <= current_rev).unwrap_or(0);
        let mut truncated = false;
        for (rev, rec) in entries.drain(..) {
            let rec_size = serde_json::to_vec(&rec).map(|v| v.len()).unwrap_or(256) + 1;
            if total_bytes.saturating_add(rec_size) > max_records_bytes {
                truncated = true;
                break;
            }
            total_bytes += rec_size;
            last_included_rev = last_included_rev.max(rev);
            bounded.push(rec);
        }
        let latest_rev = if truncated {
            last_included_rev
        } else {
            current_rev
        };
        (bounded, latest_rev)
    }

    /// Merges incoming remote watch-progress & tombstone records into both the
    /// HLC ledger and `fira-library` using deterministic HLC LWW semantics.
    pub async fn merge_remote_records(
        &self,
        core: &FiraCore,
        incoming: &[LanWatchProgressRecord],
    ) -> Result<u64> {
        let runtime = LanSyncRuntimeHandle::from_core(core);
        let (merged, _) = self
            .merge_remote_records_internal(&runtime, incoming)
            .await?;
        Ok(merged)
    }

    async fn merge_remote_records_internal(
        &self,
        runtime: &LanSyncRuntimeHandle,
        incoming: &[LanWatchProgressRecord],
    ) -> Result<(u64, HashSet<String>)> {
        if incoming.is_empty() {
            return Ok((0, HashSet::new()));
        }
        let now = now_ms();
        let max_allowed_wall = now.saturating_add(LAN_SYNC_MAX_DRIFT_MS);
        let mut winners: Vec<(LanWatchProgressRecord, Hlc)> = Vec::new();
        let mut sender_known_uids: HashSet<String> = HashSet::new();

        {
            let mut guard = self
                .ledger
                .lock()
                .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;

            for raw in incoming.iter().take(LAN_SYNC_MAX_BATCH_RECORDS) {
                let uid = raw.item_uid.trim();
                if !is_valid_item_uid(uid) || raw.updated_hlc.len() > MAX_HLC_STR_LEN {
                    continue;
                }
                if raw.position_ms > MAX_PLAYBACK_MS || raw.duration_ms > MAX_PLAYBACK_MS {
                    continue;
                }
                if raw
                    .deleted_at_ms
                    .is_some_and(|d| d < 0 || d > max_allowed_wall)
                {
                    continue;
                }
                let Some(remote_hlc) = Hlc::parse(&raw.updated_hlc) else {
                    continue;
                };
                if remote_hlc.wall_ms < 0
                    || remote_hlc.wall_ms > max_allowed_wall
                    || remote_hlc.device.len() > MAX_DEVICE_ID_LEN
                    || remote_hlc.device.chars().any(char::is_control)
                {
                    tracing::debug!(
                        target: "fira_lan_sync",
                        item_uid = uid,
                        remote_wall_ms = remote_hlc.wall_ms,
                        max_allowed_wall,
                        "rejected remote lan_sync record with out-of-bounds HLC"
                    );
                    continue;
                }
                guard
                    .clock
                    .observe_bounded(&remote_hlc, now, LAN_SYNC_MAX_DRIFT_MS);

                if let Some(local) = guard.records.get(uid) {
                    match compare_hlc_str(&local.updated_hlc, &raw.updated_hlc) {
                        std::cmp::Ordering::Greater => continue,
                        std::cmp::Ordering::Equal => {
                            sender_known_uids.insert(uid.to_string());
                            continue;
                        }
                        std::cmp::Ordering::Less => {}
                    }
                } else if guard.records.len() >= MAX_LEDGER_RECORDS {
                    continue;
                }

                let sanitized = LanWatchProgressRecord {
                    item_uid: uid.to_string(),
                    position_ms: if raw.deleted_at_ms.is_some() {
                        0
                    } else {
                        raw.position_ms
                    },
                    duration_ms: raw.duration_ms,
                    watched: if raw.deleted_at_ms.is_some() {
                        false
                    } else {
                        raw.watched
                    },
                    updated_hlc: remote_hlc.to_string(),
                    deleted_at_ms: raw.deleted_at_ms,
                };
                guard.upsert_record(uid.to_string(), sanitized.clone());
                sender_known_uids.insert(uid.to_string());
                winners.push((sanitized, remote_hlc));
            }
        }

        if winners.is_empty() {
            return Ok((0, sender_known_uids));
        }

        let mut ops: Vec<SyncOp> = Vec::new();
        for (rec, hlc) in &winners {
            if rec.deleted_at_ms.is_some() {
                let _ = runtime
                    .library
                    .remove_watch_history_entry(None, &rec.item_uid)
                    .await?;
            } else {
                let last_played_at = hlc.wall_ms.max(0);
                for (field, value) in [
                    ("position_ms", json!(rec.position_ms)),
                    ("duration_ms", json!(rec.duration_ms)),
                    ("is_watched", json!(rec.watched)),
                    ("last_played_at", json!(last_played_at)),
                ] {
                    ops.push(SyncOp {
                        hlc: hlc.clone(),
                        entity: EntityKind::WatchProgress,
                        entity_id: rec.item_uid.clone(),
                        field: field.to_string(),
                        value: Some(value),
                    });
                }
            }
        }

        if !ops.is_empty() {
            let _ = runtime
                .library
                .apply_remote_sync_ops("lan_sync".to_string(), ops)
                .await?;
        }

        let merged = winners.len() as u64;
        {
            let mut guard = self
                .ledger
                .lock()
                .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;
            guard.last_sync_ms = Some(now);
            guard.last_merged = merged;
        }
        self.persist_ledger();

        let _ = runtime.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok((merged, sender_known_uids))
    }

    /// Executes an incremental bidirectional sync round against all discovered
    /// LAN peers.
    pub async fn sync_all_peers(&self, core: &FiraCore) -> Result<LanSyncNowReport> {
        self.refresh_local_snapshot(core.library()).await?;

        let allow_loopback = self
            .server
            .lock()
            .await
            .as_ref()
            .is_some_and(|s| s.allow_loopback);
        let now = now_ms();
        let peer_targets: Vec<TrackedPeer> = {
            let Ok(mut map) = self.peers.lock() else {
                return Ok(LanSyncNowReport::default());
            };
            prune_stale_peers_locked(&mut map, now);
            map.values().cloned().collect()
        };

        let mut report = LanSyncNowReport::default();
        for peer in peer_targets {
            if !is_allowed_lan_ip(peer.host, allow_loopback) {
                continue;
            }
            match self.sync_with_peer(core, &peer, allow_loopback).await {
                Ok(merged_from_peer) => {
                    report.peers_contacted += 1;
                    report.merged += merged_from_peer;
                }
                Err(err) => {
                    tracing::debug!(
                        target: "fira_lan_sync",
                        peer = %peer.device_id,
                        host = %peer.host,
                        error = %err,
                        "lan sync with peer failed"
                    );
                }
            }
        }

        if report.peers_contacted > 0 {
            let sync_ts = now_ms();
            {
                let mut guard = self
                    .ledger
                    .lock()
                    .map_err(|_| FiraError::internal("lan_sync ledger mutex poisoned"))?;
                guard.last_sync_ms = Some(sync_ts);
                guard.last_merged = report.merged;
            }
            self.persist_ledger();
        }

        Ok(report)
    }

    async fn sync_with_peer(
        &self,
        core: &FiraCore,
        peer: &TrackedPeer,
        allow_loopback: bool,
    ) -> Result<u64> {
        if !is_allowed_lan_ip(peer.host, allow_loopback) {
            return Err(FiraError::invalid(format!(
                "refusing lan_sync to non-private host {}",
                peer.host
            )));
        }

        let (outgoing, next_sent_rev) =
            self.export_delta_with_cursor(peer.last_sent_rev, None, &HashSet::new());
        let max_sent_hlc = outgoing
            .iter()
            .map(|r| r.updated_hlc.as_str())
            .max_by(|a, b| compare_hlc_str(a, b))
            .map(str::to_string);

        let request_payload = LanDeltaRequest {
            protocol_version: PROTOCOL_VERSION,
            device_id: self.device_id.clone(),
            device_name: self.current_device_name(),
            platform: self.platform.clone(),
            since_hlc: peer.last_received_hlc.clone(),
            since_rev: peer.last_received_rev,
            records: outgoing,
        };
        let encoded_req = serde_json::to_vec(&request_payload)
            .map_err(|e| FiraError::internal(format!("encode lan_sync delta: {e}")))?;
        if encoded_req.len() > LAN_SYNC_MAX_BODY_BYTES {
            return Err(FiraError::invalid(
                "lan_sync request payload exceeds 1 MiB limit",
            ));
        }

        let host_authority = match peer.host {
            IpAddr::V4(v4) => format!("{v4}:{}", peer.http_port),
            IpAddr::V6(v6) => format!("[{v6}]:{}", peer.http_port),
        };
        let url = format!("http://{host_authority}{LAN_SYNC_DELTA_PATH}");

        let resp = self
            .http_client
            .post(&url)
            .header(reqwest::header::CONTENT_TYPE, "application/json")
            .body(encoded_req)
            .send()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("lan_sync post {url}: {e}")))?;

        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!(
                    "lan_sync peer {} returned HTTP {}",
                    peer.host,
                    resp.status()
                ),
            ));
        }

        let body_bytes = read_bounded_body(resp, LAN_SYNC_MAX_BODY_BYTES).await?;
        let delta_resp: LanDeltaResponse = serde_json::from_slice(&body_bytes).map_err(|e| {
            FiraError::invalid(format!("invalid lan_sync delta response JSON: {e}"))
        })?;
        if delta_resp.protocol_version != PROTOCOL_VERSION {
            return Err(FiraError::invalid(format!(
                "unsupported lan_sync protocol version {}",
                delta_resp.protocol_version
            )));
        }

        let max_recv_hlc = delta_resp
            .records
            .iter()
            .map(|r| r.updated_hlc.as_str())
            .max_by(|a, b| compare_hlc_str(a, b))
            .map(str::to_string);

        let merged = self.merge_remote_records(core, &delta_resp.records).await?;
        let sync_ts = now_ms();

        if let Ok(mut map) = self.peers.lock() {
            if let Some(entry) = map.get_mut(&peer.device_id) {
                entry.last_seen_ms = sync_ts;
                entry.last_sync_ms = Some(sync_ts);
                entry.last_sent_rev = Some(next_sent_rev);
                if let Some(hlc) = max_sent_hlc {
                    entry.last_sent_hlc = Some(hlc);
                }
                if let Some(rev) = delta_resp.latest_rev {
                    entry.last_received_rev = Some(rev);
                }
                if let Some(hlc) = max_recv_hlc {
                    entry.last_received_hlc = Some(hlc);
                }
            }
        }

        Ok(merged)
    }

    fn ledger_stats(&self) -> (Option<i64>, u64) {
        self.ledger
            .lock()
            .map(|g| (g.last_sync_ms, g.last_merged))
            .unwrap_or((None, 0))
    }
}

#[derive(Clone)]
struct HttpRouteState {
    runtime: LanSyncRuntimeHandle,
    manager: Weak<LanSyncManager>,
    rate_limiter: Arc<IpRateLimiter>,
    allow_loopback: bool,
}

async fn handle_status_get(
    ConnectInfo(remote_addr): ConnectInfo<SocketAddr>,
    State(state): State<HttpRouteState>,
) -> std::result::Result<Json<LanHttpStatusResponse>, StatusCode> {
    if !is_allowed_lan_ip(remote_addr.ip(), state.allow_loopback) {
        return Err(StatusCode::FORBIDDEN);
    }
    if !state
        .rate_limiter
        .check_and_record(remote_addr.ip(), Instant::now())
    {
        return Err(StatusCode::TOO_MANY_REQUESTS);
    }
    let Some(manager) = state.manager.upgrade() else {
        return Err(StatusCode::SERVICE_UNAVAILABLE);
    };
    Ok(Json(LanHttpStatusResponse {
        protocol_version: PROTOCOL_VERSION,
        device_id: manager.device_id().to_string(),
        device_name: manager.current_device_name(),
        platform: manager.platform.clone(),
        running: true,
    }))
}

async fn handle_delta_post(
    ConnectInfo(remote_addr): ConnectInfo<SocketAddr>,
    State(state): State<HttpRouteState>,
    Json(req): Json<LanDeltaRequest>,
) -> std::result::Result<Json<LanDeltaResponse>, StatusCode> {
    if !is_allowed_lan_ip(remote_addr.ip(), state.allow_loopback) {
        return Err(StatusCode::FORBIDDEN);
    }
    if !state
        .rate_limiter
        .check_and_record(remote_addr.ip(), Instant::now())
    {
        return Err(StatusCode::TOO_MANY_REQUESTS);
    }
    let Some(manager) = state.manager.upgrade() else {
        return Err(StatusCode::SERVICE_UNAVAILABLE);
    };
    let clean_device_id = req.device_id.trim();
    if req.protocol_version != PROTOCOL_VERSION
        || clean_device_id.is_empty()
        || clean_device_id.len() > MAX_DEVICE_ID_LEN
        || clean_device_id.chars().any(char::is_control)
        || clean_device_id == manager.device_id()
        || req.device_name.len() > 256
        || req.platform.len() > 64
        || req
            .since_hlc
            .as_ref()
            .is_some_and(|s| s.len() > MAX_HLC_STR_LEN || s.chars().any(char::is_control))
    {
        return Err(StatusCode::BAD_REQUEST);
    }
    if req.records.len() > LAN_SYNC_MAX_BATCH_RECORDS {
        return Err(StatusCode::PAYLOAD_TOO_LARGE);
    }

    let _ = manager.refresh_local_snapshot(&state.runtime.library).await;
    let (merged, sender_known_uids) = manager
        .merge_remote_records_internal(&state.runtime, &req.records)
        .await
        .map_err(|_| StatusCode::INTERNAL_SERVER_ERROR)?;

    let (outgoing, latest_rev) = manager.export_delta_with_cursor(
        req.since_rev,
        req.since_hlc.as_deref(),
        &sender_known_uids,
    );
    let now = now_ms();
    if let Ok(mut peers) = manager.peers.lock() {
        if let Some(existing) = peers.get_mut(clean_device_id) {
            existing.last_seen_ms = now;
            existing.last_sync_ms = Some(now);
            if !req.device_name.trim().is_empty() {
                existing.name = sanitize_label(&req.device_name, &existing.name);
            }
        }
    }

    Ok(Json(LanDeltaResponse {
        protocol_version: PROTOCOL_VERSION,
        device_id: manager.device_id().to_string(),
        device_name: manager.current_device_name(),
        platform: manager.platform.clone(),
        merged,
        latest_rev: Some(latest_rev),
        records: outgoing,
    }))
}

async fn read_bounded_body(resp: reqwest::Response, max_bytes: usize) -> Result<Vec<u8>> {
    if let Some(cl) = resp.content_length() {
        if cl > max_bytes as u64 {
            return Err(FiraError::invalid(format!(
                "lan_sync response exceeds {max_bytes} byte limit"
            )));
        }
    }
    let mut stream = resp.bytes_stream();
    let mut buf = Vec::new();
    while let Some(chunk) = stream.next().await {
        let chunk = chunk
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("lan_sync read body: {e}")))?;
        if buf.len().saturating_add(chunk.len()) > max_bytes {
            return Err(FiraError::invalid(format!(
                "lan_sync response exceeds {max_bytes} byte limit"
            )));
        }
        buf.extend_from_slice(&chunk);
    }
    Ok(buf)
}

async fn send_udp_beacon(
    sock: &UdpSocket,
    mgr: &LanSyncManager,
    http_port: u16,
    target: SocketAddr,
) {
    let packet = LanBeaconPacket {
        magic: BEACON_MAGIC.to_string(),
        v: PROTOCOL_VERSION,
        device_id: mgr.device_id().to_string(),
        name: mgr.current_device_name(),
        platform: mgr.platform.clone(),
        http_port,
    };
    if let Ok(payload) = serde_json::to_vec(&packet) {
        let _ = sock.send_to(&payload, target).await;
    }
}

fn bind_udp_reuse(bind_addr: SocketAddr) -> std::io::Result<UdpSocket> {
    let domain = match bind_addr {
        SocketAddr::V4(_) => socket2::Domain::IPV4,
        SocketAddr::V6(_) => socket2::Domain::IPV6,
    };
    let sock = socket2::Socket::new(domain, socket2::Type::DGRAM, Some(socket2::Protocol::UDP))?;
    sock.set_reuse_address(true)?;
    #[cfg(all(unix, not(target_os = "solaris"), not(target_os = "illumos")))]
    {
        if let Err(err) = sock.set_reuse_port(true) {
            tracing::debug!(
                target: "fira_lan_sync",
                error = %err,
                "SO_REUSEPORT unavailable on this host, continuing with SO_REUSEADDR"
            );
        }
    }
    sock.set_broadcast(true)?;
    sock.set_nonblocking(true)?;
    sock.bind(&socket2::SockAddr::from(bind_addr))?;
    let std_sock: std::net::UdpSocket = sock.into();
    UdpSocket::from_std(std_sock)
}

async fn run_udp_beacon_loop(
    manager: Weak<LanSyncManager>,
    socket: UdpSocket,
    http_port: u16,
    udp_port: u16,
    allow_loopback: bool,
    mut shutdown_rx: watch::Receiver<bool>,
) {
    let _ = socket.set_broadcast(true);
    let broadcast_target = SocketAddr::new(IpAddr::V4(Ipv4Addr::BROADCAST), udp_port);

    // Announce immediately upon startup.
    if let Some(mgr) = manager.upgrade() {
        send_udp_beacon(&socket, &mgr, http_port, broadcast_target).await;
    } else {
        return;
    }

    let mut ticker = tokio::time::interval(BEACON_INTERVAL);
    ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let mut recv_buf = [0u8; MAX_BEACON_BYTES];

    loop {
        tokio::select! {
            _ = shutdown_rx.changed() => {
                if *shutdown_rx.borrow() {
                    break;
                }
            }
            _ = ticker.tick() => {
                let Some(mgr) = manager.upgrade() else {
                    break;
                };
                send_udp_beacon(&socket, &mgr, http_port, broadcast_target).await;
                let now = now_ms();
                if let Ok(mut map) = mgr.peers.lock() {
                    prune_stale_peers_locked(&mut map, now);
                };
            }
            recv = socket.recv_from(&mut recv_buf) => {
                let Some(mgr) = manager.upgrade() else {
                    break;
                };
                if let Ok((len, src_addr)) = recv {
                    if len > 0 && len <= MAX_BEACON_BYTES {
                        if let Ok(packet) = serde_json::from_slice::<LanBeaconPacket>(&recv_buf[..len]) {
                            if packet.magic == BEACON_MAGIC && packet.v == PROTOCOL_VERSION {
                                mgr.upsert_peer(LanSyncPeerEndpoint {
                                    device_id: &packet.device_id,
                                    name: &packet.name,
                                    platform: &packet.platform,
                                    host: src_addr.ip(),
                                    http_port: packet.http_port,
                                    allow_loopback,
                                    pinned: false,
                                });
                            }
                        }
                    }
                }
            }
        }
    }
}

fn prune_stale_peers_locked(map: &mut HashMap<String, TrackedPeer>, now: i64) {
    map.retain(|_, peer| peer.pinned || now.saturating_sub(peer.last_seen_ms) <= PEER_TTL_MS);
}

fn load_ledger(path: &Path) -> PersistedLedger {
    let Ok(bytes) = std::fs::read(path) else {
        return PersistedLedger::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

fn save_ledger(path: &Path, ledger: &PersistedLedger) {
    let Ok(bytes) = serde_json::to_vec(ledger) else {
        return;
    };
    let seq = LEDGER_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let pid = std::process::id();
    let base_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or(LEDGER_FILE_NAME);
    let tmp = path.with_file_name(format!("{base_name}.{pid}.{seq}.tmp"));
    if std::fs::write(&tmp, &bytes).is_ok() {
        if std::fs::rename(&tmp, path).is_err() {
            let _ = std::fs::remove_file(&tmp);
        }
    } else {
        let _ = std::fs::remove_file(&tmp);
    }
}

impl FiraCore {
    /// Returns the live zero-config LAN watch-progress sync status snapshot.
    pub async fn lan_sync_status(&self) -> Result<LanSyncStatus> {
        let enabled = self
            .library()
            .get_setting(SETTING_LAN_SYNC_ENABLED.to_string())
            .await?
            .is_some_and(|v| v == "true" || v == "1");
        let running = self.lan_sync.is_running().await;
        let peers = self.lan_sync.list_peers();
        let peer_count = peers.len() as u32;
        let (last_sync_ms, last_merged) = self.lan_sync.ledger_stats();
        let warning = self.lan_sync.current_udp_warning();
        Ok(LanSyncStatus {
            enabled,
            running,
            peer_count,
            peers,
            last_sync_ms,
            last_merged,
            warning,
        })
    }

    /// Enables or disables zero-config LAN watch-progress sync, persisting the
    /// choice and starting or gracefully shutting down UDP/HTTP sockets.
    pub async fn configure_lan_sync(
        &self,
        enabled: bool,
        opts: LanSyncStartOptions,
    ) -> Result<LanSyncStatus> {
        self.library()
            .set_setting(
                SETTING_LAN_SYNC_ENABLED.to_string(),
                if enabled { "true" } else { "false" }.to_string(),
            )
            .await?;
        if enabled {
            let _ = self.lan_sync.start(self.clone(), opts).await?;
        } else {
            self.lan_sync.stop().await;
        }
        self.lan_sync_status().await
    }

    /// Runs an immediate incremental watch-progress sync round against all
    /// discovered LAN peers.
    pub async fn lan_sync_now(&self) -> Result<LanSyncNowReport> {
        self.lan_sync.sync_all_peers(self).await
    }

    /// Records a local soft-delete tombstone for `item_uid` and removes it from
    /// local watch history so LAN peers propagate the deletion.
    pub async fn lan_sync_record_tombstone(&self, item_uid: &str) -> Result<()> {
        self.lan_sync
            .record_local_tombstone(self.library(), item_uid)
            .await
    }

    /// Starts LAN sync during post-boot initialization if `lan_sync.enabled` is true.
    pub(crate) async fn maybe_autostart_lan_sync(&self) {
        let enabled = self
            .library()
            .get_setting(SETTING_LAN_SYNC_ENABLED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| v == "true" || v == "1");
        if enabled {
            if let Err(err) = self
                .lan_sync
                .start(self.clone(), LanSyncStartOptions::default())
                .await
            {
                tracing::warn!(
                    target: "fira_lan_sync",
                    error = %err,
                    "post-boot lan_sync autostart failed"
                );
            }
        }
    }

    /// Handles zero-FRB `__fira_query__:lan_sync:*` and
    /// `__fira_cmd_result__:lan_sync:sync_now` lookups via `get_setting`.
    pub(crate) async fn try_handle_lan_sync_query(&self, key: &str) -> Result<Option<String>> {
        if key == QUERY_LAN_SYNC_STATUS {
            let status = self.lan_sync_status().await?;
            let json = serde_json::to_string(&status)
                .map_err(|e| FiraError::internal(format!("encode lan_sync status: {e}")))?;
            return Ok(Some(json));
        }
        if key == CMD_RESULT_LAN_SYNC_SYNC_NOW {
            if let Ok(map) = self.rpc_results.lock() {
                if let Some(val) = map.get(CMD_RESULT_LAN_SYNC_SYNC_NOW) {
                    return Ok(Some(val.clone()));
                }
            }
            return self
                .library()
                .get_setting(CMD_RESULT_LAN_SYNC_SYNC_NOW.to_string())
                .await;
        }
        Ok(None)
    }

    /// Handles zero-FRB `__fira_cmd__:lan_sync:*` commands via `set_setting`.
    pub(crate) async fn handle_lan_sync_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key == CMD_LAN_SYNC_CONFIGURE {
            let trimmed = value.trim();
            let (enabled, device_name) = if trimmed.eq_ignore_ascii_case("true") || trimmed == "1" {
                (true, None)
            } else if trimmed.eq_ignore_ascii_case("false") || trimmed == "0" {
                (false, None)
            } else {
                let payload: LanSyncConfigurePayload =
                    serde_json::from_str(trimmed).map_err(|e| {
                        FiraError::invalid(format!("invalid lan_sync:configure json: {e}"))
                    })?;
                (payload.enabled, payload.device_name)
            };
            if let Some(name) = device_name {
                self.lan_sync.set_device_name(&name);
            }
            let _ = self
                .configure_lan_sync(enabled, LanSyncStartOptions::default())
                .await?;
            return Ok(());
        }
        if key == CMD_LAN_SYNC_SYNC_NOW {
            let report = self.lan_sync_now().await?;
            let payload = serde_json::to_string(&report)
                .map_err(|e| FiraError::internal(format!("encode lan_sync report: {e}")))?;
            if let Ok(mut map) = self.rpc_results.lock() {
                map.insert(CMD_RESULT_LAN_SYNC_SYNC_NOW.to_string(), payload);
            }
            return Ok(());
        }
        Err(FiraError::invalid(format!(
            "unknown lan_sync command: {key}"
        )))
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_types::WatchProgress;
    use std::net::Ipv6Addr;

    async fn temp_core(tag: &str) -> (FiraCore, PathBuf) {
        let dir = std::env::temp_dir().join(format!(
            "fira_lan_sync_test_{tag}_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let core = FiraCore::open(&dir, None).await.unwrap();
        (core, dir)
    }

    fn loopback_opts() -> LanSyncStartOptions {
        LanSyncStartOptions {
            http_bind_ip: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: 0,
            enable_udp_beacon: false,
            udp_port: 0,
            allow_loopback: true,
        }
    }

    #[test]
    fn private_ip_validation_rejects_public_and_allows_rfc1918_and_link_local() {
        // Allowed RFC1918 + link-local
        assert!(is_allowed_lan_ip(
            IpAddr::V4(Ipv4Addr::new(10, 0, 0, 5)),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V4(Ipv4Addr::new(172, 16, 1, 2)),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V4(Ipv4Addr::new(172, 31, 255, 254)),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V4(Ipv4Addr::new(192, 168, 1, 88)),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V4(Ipv4Addr::new(169, 254, 12, 34)),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V6("fe80::1".parse::<Ipv6Addr>().unwrap()),
            false
        ));
        assert!(is_allowed_lan_ip(
            IpAddr::V6("fd12:3456:789a::1".parse::<Ipv6Addr>().unwrap()),
            false
        ));
        // IPv4-mapped private IPv6
        assert!(is_allowed_lan_ip(
            IpAddr::V6("::ffff:192.168.1.50".parse::<Ipv6Addr>().unwrap()),
            false
        ));

        // Loopback strictly gated by allow_loopback
        assert!(!is_allowed_lan_ip(IpAddr::V4(Ipv4Addr::LOCALHOST), false));
        assert!(is_allowed_lan_ip(IpAddr::V4(Ipv4Addr::LOCALHOST), true));
        assert!(!is_allowed_lan_ip(IpAddr::V6(Ipv6Addr::LOCALHOST), false));
        assert!(is_allowed_lan_ip(IpAddr::V6(Ipv6Addr::LOCALHOST), true));

        // Public, CGNAT, multicast, broadcast, unspecified always rejected
        for bad in [
            IpAddr::V4(Ipv4Addr::new(8, 8, 8, 8)),
            IpAddr::V4(Ipv4Addr::new(1, 1, 1, 1)),
            IpAddr::V4(Ipv4Addr::new(93, 184, 216, 34)),
            IpAddr::V4(Ipv4Addr::new(100, 64, 0, 1)),
            IpAddr::V4(Ipv4Addr::new(172, 32, 0, 1)),
            IpAddr::V4(Ipv4Addr::new(224, 0, 0, 251)),
            IpAddr::V4(Ipv4Addr::BROADCAST),
            IpAddr::V4(Ipv4Addr::UNSPECIFIED),
            IpAddr::V6("2001:4860:4860::8888".parse::<Ipv6Addr>().unwrap()),
            IpAddr::V6("::ffff:8.8.8.8".parse::<Ipv6Addr>().unwrap()),
            IpAddr::V6(Ipv6Addr::UNSPECIFIED),
        ] {
            assert!(!is_allowed_lan_ip(bad, false), "must reject {bad}");
            assert!(
                !is_allowed_lan_ip(bad, true),
                "must reject {bad} even with loopback"
            );
        }
    }

    #[test]
    fn wire_schema_contains_zero_credentials_and_rejects_unknown_fields() {
        let rec = LanWatchProgressRecord {
            item_uid: "tmdb:movie:603".to_string(),
            position_ms: 95_000,
            duration_ms: 8_160_000,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: 1_735_000_000_000,
                counter: 1,
                device: "dev-a".to_string(),
            }
            .to_string(),
            deleted_at_ms: None,
        };
        let encoded = serde_json::to_string(&rec).unwrap();
        let val: serde_json::Value = serde_json::from_str(&encoded).unwrap();
        let obj = val.as_object().unwrap();
        let allowed_keys: BTreeSet<&str> = [
            "item_uid",
            "position_ms",
            "duration_ms",
            "watched",
            "updated_hlc",
            "deleted_at_ms",
        ]
        .into_iter()
        .collect();
        for key in obj.keys() {
            assert!(
                allowed_keys.contains(key.as_str()),
                "unexpected wire key: {key}"
            );
        }
        // Assert no secret/path/URL keys exist
        for forbidden in [
            "password", "token", "secret", "url", "path", "cookie", "server",
        ] {
            assert!(!encoded.to_lowercase().contains(forbidden));
        }

        // Strict deny_unknown_fields rejects attempts to smuggle credentials/URLs
        let smuggled = r#"{
            "item_uid": "tmdb:movie:603",
            "position_ms": 1000,
            "duration_ms": 5000,
            "watched": false,
            "updated_hlc": "0000001735000000000-00000001-dev-a",
            "token": "leaked-secret"
        }"#;
        assert!(serde_json::from_str::<LanWatchProgressRecord>(smuggled).is_err());
    }

    #[tokio::test]
    async fn two_cores_incremental_merge_and_lww_conflict_resolution() {
        let (core_a, dir_a) = temp_core("merge_a").await;
        let (core_b, dir_b) = temp_core("merge_b").await;

        let port_a = core_a
            .lan_sync
            .start(core_a.clone(), loopback_opts())
            .await
            .unwrap();
        let port_b = core_b
            .lan_sync
            .start(core_b.clone(), loopback_opts())
            .await
            .unwrap();

        assert!(core_a.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: core_b.lan_sync.device_id(),
            name: "Living Room TV",
            platform: "android",
            host: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: port_b,
            allow_loopback: true,
            pinned: true,
        }));
        assert!(core_b.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: core_a.lan_sync.device_id(),
            name: "Desktop PC",
            platform: "windows",
            host: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: port_a,
            allow_loopback: true,
            pinned: true,
        }));

        // Peer A watches Movie 1 to 120s; Peer B watches Movie 2 to 300s.
        core_a
            .library()
            .save_watch_progress(WatchProgress {
                item_uid: "tmdb:movie:1001".to_string(),
                position_ms: 120_000,
                duration_ms: 6_000_000,
                is_watched: false,
                ..Default::default()
            })
            .await
            .unwrap();
        core_b
            .library()
            .save_watch_progress(WatchProgress {
                item_uid: "tmdb:movie:2002".to_string(),
                position_ms: 300_000,
                duration_ms: 7_200_000,
                is_watched: false,
                ..Default::default()
            })
            .await
            .unwrap();

        // Sync round 1 initiated from Peer A: bidirectional exchange merges both sides.
        let r1 = core_a.lan_sync_now().await.unwrap();
        assert_eq!(r1.peers_contacted, 1);
        assert_eq!(r1.merged, 1);

        let a_movie2 = core_a
            .library()
            .watch_progress("tmdb:movie:2002".to_string())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(a_movie2.position_ms, 300_000);
        assert_eq!(a_movie2.duration_ms, 7_200_000);

        let b_movie1 = core_b
            .library()
            .watch_progress("tmdb:movie:1001".to_string())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(b_movie1.position_ms, 120_000);

        // Incremental sync round 2 with no changes merges 0 (idempotent).
        let r2 = core_a.lan_sync_now().await.unwrap();
        assert_eq!(r2.peers_contacted, 1);
        assert_eq!(r2.merged, 0);

        // LWW conflict: Peer A updates Movie 1 to 180s first, then Peer B advances Movie 1 to 450s later.
        core_a
            .library()
            .save_watch_progress(WatchProgress {
                item_uid: "tmdb:movie:1001".to_string(),
                position_ms: 180_000,
                duration_ms: 6_000_000,
                is_watched: false,
                ..Default::default()
            })
            .await
            .unwrap();
        tokio::time::sleep(Duration::from_millis(15)).await;
        core_b
            .library()
            .save_watch_progress(WatchProgress {
                item_uid: "tmdb:movie:1001".to_string(),
                position_ms: 450_000,
                duration_ms: 6_000_000,
                is_watched: false,
                ..Default::default()
            })
            .await
            .unwrap();

        let r3 = core_a.lan_sync_now().await.unwrap();
        assert_eq!(r3.merged, 1);

        // Both peers converge to the newer 450s position from Peer B.
        let a_final = core_a
            .library()
            .watch_progress("tmdb:movie:1001".to_string())
            .await
            .unwrap()
            .unwrap();
        let b_final = core_b
            .library()
            .watch_progress("tmdb:movie:1001".to_string())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(a_final.position_ms, 450_000);
        assert_eq!(b_final.position_ms, 450_000);

        core_a.lan_sync.stop().await;
        core_b.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);
    }

    #[tokio::test]
    async fn tombstone_propagates_and_prevents_stale_resurrection() {
        let (core_a, dir_a) = temp_core("tomb_a").await;
        let (core_b, dir_b) = temp_core("tomb_b").await;

        let _port_a = core_a
            .lan_sync
            .start(core_a.clone(), loopback_opts())
            .await
            .unwrap();
        let port_b = core_b
            .lan_sync
            .start(core_b.clone(), loopback_opts())
            .await
            .unwrap();

        core_a.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: core_b.lan_sync.device_id(),
            name: "Bedroom TV",
            platform: "android",
            host: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: port_b,
            allow_loopback: true,
            pinned: true,
        });

        // Save progress on A and sync to B.
        core_a
            .library()
            .save_watch_progress(WatchProgress {
                item_uid: "tmdb:movie:777".to_string(),
                position_ms: 60_000,
                duration_ms: 3_600_000,
                is_watched: false,
                ..Default::default()
            })
            .await
            .unwrap();
        let _ = core_a.lan_sync_now().await.unwrap();
        assert!(core_b
            .library()
            .watch_progress("tmdb:movie:777".to_string())
            .await
            .unwrap()
            .is_some());

        // Delete history entry on A via tombstone, then sync to B.
        tokio::time::sleep(Duration::from_millis(10)).await;
        core_a
            .lan_sync_record_tombstone("tmdb:movie:777")
            .await
            .unwrap();
        assert!(core_a
            .library()
            .watch_progress("tmdb:movie:777".to_string())
            .await
            .unwrap()
            .is_none());

        let _ = core_a.lan_sync_now().await.unwrap();
        assert!(
            core_b
                .library()
                .watch_progress("tmdb:movie:777".to_string())
                .await
                .unwrap()
                .is_none(),
            "tombstone must remove watch_progress on Peer B"
        );

        // Replaying an older pre-tombstone record must NOT resurrect the deleted item.
        let stale = LanWatchProgressRecord {
            item_uid: "tmdb:movie:777".to_string(),
            position_ms: 60_000,
            duration_ms: 3_600_000,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: 1_000,
                counter: 0,
                device: "stale-peer".to_string(),
            }
            .to_string(),
            deleted_at_ms: None,
        };
        let resurrected = core_b
            .lan_sync
            .merge_remote_records(&core_b, &[stale])
            .await
            .unwrap();
        assert_eq!(resurrected, 0);
        assert!(core_b
            .library()
            .watch_progress("tmdb:movie:777".to_string())
            .await
            .unwrap()
            .is_none());

        core_a.lan_sync.stop().await;
        core_b.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);
    }

    #[tokio::test]
    async fn enforces_body_limit_private_ip_guard_and_graceful_shutdown() {
        let (core, dir) = temp_core("guards").await;

        // 1. Server with allow_loopback = false rejects loopback requests with 403 Forbidden.
        let prod_guard_opts = LanSyncStartOptions {
            http_bind_ip: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: 0,
            enable_udp_beacon: false,
            udp_port: 0,
            allow_loopback: false,
        };
        let guarded_port = core
            .lan_sync
            .start(core.clone(), prod_guard_opts)
            .await
            .unwrap();
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let valid_req = LanDeltaRequest {
            protocol_version: PROTOCOL_VERSION,
            device_id: "remote-peer".to_string(),
            device_name: "Peer".to_string(),
            platform: "linux".to_string(),
            since_hlc: None,
            since_rev: None,
            records: Vec::new(),
        };
        let resp = client
            .post(format!(
                "http://127.0.0.1:{guarded_port}{LAN_SYNC_DELTA_PATH}"
            ))
            .json(&valid_req)
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), reqwest::StatusCode::FORBIDDEN);

        // Public IP peer registration is rejected.
        assert!(!core.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: "evil-peer",
            name: "Public Server",
            platform: "linux",
            host: IpAddr::V4(Ipv4Addr::new(8, 8, 8, 8)),
            http_port: 8080,
            allow_loopback: true,
            pinned: false,
        }));
        assert!(core.lan_sync.list_peers().is_empty());

        core.lan_sync.stop().await;
        assert!(!core.lan_sync.is_running().await);
        // After graceful stop, connecting to the old port fails.
        assert!(client
            .post(format!(
                "http://127.0.0.1:{guarded_port}{LAN_SYNC_DELTA_PATH}"
            ))
            .json(&valid_req)
            .send()
            .await
            .is_err());

        // 2. Restart with allow_loopback = true and verify 1 MiB body limit returns 413 Payload Too Large.
        let port = core
            .lan_sync
            .start(core.clone(), loopback_opts())
            .await
            .unwrap();
        let oversized = vec![b'a'; LAN_SYNC_MAX_BODY_BYTES + 64];
        let limit_resp = client
            .post(format!("http://127.0.0.1:{port}{LAN_SYNC_DELTA_PATH}"))
            .header(reqwest::header::CONTENT_TYPE, "application/json")
            .body(oversized)
            .send()
            .await
            .unwrap();
        assert_eq!(limit_resp.status(), reqwest::StatusCode::PAYLOAD_TOO_LARGE);

        // 3. Verify zero-credential wire response on valid delta exchange.
        let ok_resp = client
            .post(format!("http://127.0.0.1:{port}{LAN_SYNC_DELTA_PATH}"))
            .json(&valid_req)
            .send()
            .await
            .unwrap();
        assert_eq!(ok_resp.status(), reqwest::StatusCode::OK);
        let raw_body = ok_resp.text().await.unwrap();
        for forbidden in [
            "password", "token", "secret", "http://", "https://", "smb://", "webdav",
        ] {
            assert!(
                !raw_body.to_lowercase().contains(forbidden),
                "wire response leaked forbidden token {forbidden}: {raw_body}"
            );
        }

        core.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn zero_frb_rpc_configure_status_and_sync_now_work() {
        let (core, dir) = temp_core("rpc").await;

        // Default disabled & not running.
        let raw_status = core
            .get_setting(QUERY_LAN_SYNC_STATUS.to_string())
            .await
            .unwrap()
            .unwrap();
        let status: LanSyncStatus = serde_json::from_str(&raw_status).unwrap();
        assert!(!status.enabled);
        assert!(!status.running);
        assert_eq!(status.peer_count, 0);

        // Enable via __fira_cmd__:lan_sync:configure.
        core.set_setting(
            CMD_LAN_SYNC_CONFIGURE.to_string(),
            r#"{"enabled":true}"#.to_string(),
        )
        .await
        .unwrap();
        let raw_on = core
            .get_setting(QUERY_LAN_SYNC_STATUS.to_string())
            .await
            .unwrap()
            .unwrap();
        let status_on: LanSyncStatus = serde_json::from_str(&raw_on).unwrap();
        assert!(status_on.enabled);
        assert!(status_on.running);

        // Trigger sync_now via __fira_cmd__:lan_sync:sync_now and read result.
        core.set_setting(CMD_LAN_SYNC_SYNC_NOW.to_string(), "{}".to_string())
            .await
            .unwrap();
        let raw_res = core
            .get_setting(CMD_RESULT_LAN_SYNC_SYNC_NOW.to_string())
            .await
            .unwrap()
            .unwrap();
        let report: LanSyncNowReport = serde_json::from_str(&raw_res).unwrap();
        assert_eq!(report.merged, 0);
        assert_eq!(report.peers_contacted, 0);

        // Disable via __fira_cmd__:lan_sync:configure and verify graceful stop.
        core.set_setting(
            CMD_LAN_SYNC_CONFIGURE.to_string(),
            r#"{"enabled":false}"#.to_string(),
        )
        .await
        .unwrap();
        let raw_off = core
            .get_setting(QUERY_LAN_SYNC_STATUS.to_string())
            .await
            .unwrap()
            .unwrap();
        let status_off: LanSyncStatus = serde_json::from_str(&raw_off).unwrap();
        assert!(!status_off.enabled);
        assert!(!status_off.running);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn rejects_future_hlc_poisoning_and_enforces_field_and_batch_bounds() {
        let (core, dir) = temp_core("hlc_poison").await;
        let now = now_ms();

        // Seed legitimate local progress.
        core.save_watch_progress(WatchProgress {
            item_uid: "tmdb:movie:603".to_string(),
            position_ms: 120_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now,
            ..Default::default()
        })
        .await
        .unwrap();
        core.lan_sync
            .refresh_local_snapshot(core.library())
            .await
            .unwrap();

        // Attempt HLC clock poisoning + irreversible tombstone wipe with i64::MAX wall_ms.
        let poisoned = LanWatchProgressRecord {
            item_uid: "tmdb:movie:603".to_string(),
            position_ms: 0,
            duration_ms: 7_200_000,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: i64::MAX,
                counter: u32::MAX,
                device: "attacker".to_string(),
            }
            .to_string(),
            deleted_at_ms: Some(1),
        };
        let slightly_too_far = LanWatchProgressRecord {
            item_uid: "tmdb:movie:604".to_string(),
            position_ms: 1_000,
            duration_ms: 2_000,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: now + LAN_SYNC_MAX_DRIFT_MS + 60_000,
                counter: 0,
                device: "skewed-peer".to_string(),
            }
            .to_string(),
            deleted_at_ms: None,
        };
        let absurd_duration = LanWatchProgressRecord {
            item_uid: "tmdb:movie:605".to_string(),
            position_ms: u64::MAX,
            duration_ms: u64::MAX,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: now,
                counter: 1,
                device: "peer".to_string(),
            }
            .to_string(),
            deleted_at_ms: None,
        };

        let merged = core
            .lan_sync
            .merge_remote_records(&core, &[poisoned, slightly_too_far, absurd_duration])
            .await
            .unwrap();
        assert_eq!(merged, 0, "all poisoned/invalid records must be rejected");

        // Legitimate progress must remain untouched and local clock must NOT be poisoned.
        let wp = core
            .library()
            .watch_progress("tmdb:movie:603".to_string())
            .await
            .unwrap()
            .expect("legitimate watch progress must survive poisoning attempt");
        assert_eq!(wp.position_ms, 120_000);

        let next_local_tick = {
            let mut g = core.lan_sync.ledger.lock().unwrap();
            g.clock.tick(now_ms())
        };
        assert!(
            next_local_tick.wall_ms <= now_ms() + LAN_SYNC_MAX_DRIFT_MS,
            "local HLC wall_ms must never be poisoned past now + MAX_DRIFT_MS"
        );

        // Over-batch POST (> LAN_SYNC_MAX_BATCH_RECORDS) must return 413 Payload Too Large.
        let port = core
            .lan_sync
            .start(core.clone(), loopback_opts())
            .await
            .unwrap();
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let huge_batch = vec![
            LanWatchProgressRecord {
                item_uid: "tmdb:movie:1".to_string(),
                position_ms: 1000,
                duration_ms: 2000,
                watched: false,
                updated_hlc: Hlc {
                    wall_ms: now,
                    counter: 0,
                    device: "peer".to_string(),
                }
                .to_string(),
                deleted_at_ms: None,
            };
            LAN_SYNC_MAX_BATCH_RECORDS + 1
        ];
        let resp = client
            .post(format!("http://127.0.0.1:{port}{LAN_SYNC_DELTA_PATH}"))
            .json(&LanDeltaRequest {
                protocol_version: PROTOCOL_VERSION,
                device_id: "batch-peer".to_string(),
                device_name: "Peer".to_string(),
                platform: "linux".to_string(),
                since_hlc: None,
                since_rev: None,
                records: huge_batch,
            })
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), reqwest::StatusCode::PAYLOAD_TOO_LARGE);

        core.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn per_ip_rate_limit_applies_to_status_and_delta_endpoints() {
        let (core, dir) = temp_core("rate_limit").await;
        let port = core
            .lan_sync
            .start(core.clone(), loopback_opts())
            .await
            .unwrap();
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let status_url = format!("http://127.0.0.1:{port}{LAN_SYNC_STATUS_PATH}");
        let delta_url = format!("http://127.0.0.1:{port}{LAN_SYNC_DELTA_PATH}");

        for i in 0..RATE_LIMIT_MAX_REQUESTS {
            let r = client.get(&status_url).send().await.unwrap();
            assert_eq!(
                r.status(),
                reqwest::StatusCode::OK,
                "request {i} within budget must succeed"
            );
        }

        // Next request on /status and /delta from same IP must both be 429 Too Many Requests.
        let throttled_status = client.get(&status_url).send().await.unwrap();
        assert_eq!(
            throttled_status.status(),
            reqwest::StatusCode::TOO_MANY_REQUESTS
        );

        let throttled_delta = client
            .post(&delta_url)
            .json(&LanDeltaRequest {
                protocol_version: PROTOCOL_VERSION,
                device_id: "peer-rl".to_string(),
                device_name: "Peer".to_string(),
                platform: "linux".to_string(),
                since_hlc: None,
                since_rev: None,
                records: Vec::new(),
            })
            .send()
            .await
            .unwrap();
        assert_eq!(
            throttled_delta.status(),
            reqwest::StatusCode::TOO_MANY_REQUESTS
        );

        core.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn dropping_fira_core_releases_lan_sync_without_arc_cycle() {
        let (core, dir) = temp_core("arc_cycle").await;
        let port = core
            .lan_sync
            .start(
                core.clone(),
                LanSyncStartOptions {
                    http_bind_ip: IpAddr::V4(Ipv4Addr::LOCALHOST),
                    http_port: 0,
                    enable_udp_beacon: true,
                    udp_port: 0,
                    allow_loopback: true,
                },
            )
            .await
            .unwrap();

        let weak_mgr = Arc::downgrade(&core.lan_sync);
        // Wait briefly for FiraCore::open's post-boot background task to finish and drop its clone.
        tokio::time::sleep(Duration::from_millis(80)).await;
        drop(core);

        // Give aborted tasks a tick to unwind and drop listeners.
        for _ in 0..20 {
            if weak_mgr.upgrade().is_none() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        assert!(
            weak_mgr.upgrade().is_none(),
            "LanSyncManager must drop immediately with FiraCore (no Arc cycle)"
        );
        // Yield briefly so the aborted HTTP task unwinds and releases the OS TCP listener.
        let mut closed = false;
        for _ in 0..20 {
            tokio::time::sleep(Duration::from_millis(15)).await;
            if tokio::net::TcpStream::connect(SocketAddr::from((Ipv4Addr::LOCALHOST, port)))
                .await
                .is_err()
            {
                closed = true;
                break;
            }
        }
        assert!(
            closed,
            "HTTP listener socket must be closed when RunningServer drops"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn local_rev_cursor_delivers_older_hlc_from_third_peer_and_does_not_echo_sender() {
        let (core_a, dir_a) = temp_core("rev_a").await;
        let (core_b, dir_b) = temp_core("rev_b").await;
        let port_a = core_a
            .lan_sync
            .start(core_a.clone(), loopback_opts())
            .await
            .unwrap();
        let port_b = core_b
            .lan_sync
            .start(core_b.clone(), loopback_opts())
            .await
            .unwrap();

        core_b.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: core_a.lan_sync.device_id(),
            name: "Peer A",
            platform: "linux",
            host: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: port_a,
            allow_loopback: true,
            pinned: true,
        });
        core_a.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: core_b.lan_sync.device_id(),
            name: "Peer B",
            platform: "linux",
            host: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: port_b,
            allow_loopback: true,
            pinned: true,
        });

        let now = now_ms();
        // 1. Peer A has a newer-timestamp item X and syncs with Peer B.
        core_a
            .lan_sync
            .merge_remote_records(
                &core_a,
                &[LanWatchProgressRecord {
                    item_uid: "tmdb:movie:100".to_string(),
                    position_ms: 50_000,
                    duration_ms: 100_000,
                    watched: false,
                    updated_hlc: Hlc {
                        wall_ms: now,
                        counter: 0,
                        device: "peer-a".to_string(),
                    }
                    .to_string(),
                    deleted_at_ms: None,
                }],
            )
            .await
            .unwrap();
        let first = core_b.lan_sync_now().await.unwrap();
        assert_eq!(first.merged, 1);

        // 2. Peer C later delivers item Y with an OLDER HLC timestamp (`now - 60_000`) to Peer A.
        core_a
            .lan_sync
            .merge_remote_records(
                &core_a,
                &[LanWatchProgressRecord {
                    item_uid: "tmdb:movie:200".to_string(),
                    position_ms: 30_000,
                    duration_ms: 90_000,
                    watched: false,
                    updated_hlc: Hlc {
                        wall_ms: now - 60_000,
                        counter: 0,
                        device: "peer-c-skewed".to_string(),
                    }
                    .to_string(),
                    deleted_at_ms: None,
                }],
            )
            .await
            .unwrap();

        // 3. Peer B syncs again using `since_rev`: it MUST receive item Y even though Y's HLC < X's HLC!
        let second = core_b.lan_sync_now().await.unwrap();
        assert_eq!(
            second.merged, 1,
            "monotonic local_rev pagination must not drop older-HLC records from a 3rd peer"
        );
        let wp_y = core_b
            .library()
            .watch_progress("tmdb:movie:200".to_string())
            .await
            .unwrap()
            .expect("peer B must receive movie:200");
        assert_eq!(wp_y.position_ms, 30_000);

        // 4. Direct POST /delta must NOT echo back the sender's own just-merged record.
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let sender_rec = LanWatchProgressRecord {
            item_uid: "tmdb:movie:300".to_string(),
            position_ms: 42_000,
            duration_ms: 120_000,
            watched: false,
            updated_hlc: Hlc {
                wall_ms: now + 1_000,
                counter: 0,
                device: "sender-c".to_string(),
            }
            .to_string(),
            deleted_at_ms: None,
        };
        let resp: LanDeltaResponse = client
            .post(format!("http://127.0.0.1:{port_a}{LAN_SYNC_DELTA_PATH}"))
            .json(&LanDeltaRequest {
                protocol_version: PROTOCOL_VERSION,
                device_id: "sender-c".to_string(),
                device_name: "Sender C".to_string(),
                platform: "ios".to_string(),
                since_hlc: None,
                since_rev: None,
                records: vec![sender_rec],
            })
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(resp.merged, 1);
        assert!(
            !resp.records.iter().any(|r| r.item_uid == "tmdb:movie:300"),
            "handle_delta_post must not echo back sender's just-merged record"
        );
        assert!(resp.latest_rev.is_some());

        core_a.lan_sync.stop().await;
        core_b.lan_sync.stop().await;
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);
    }

    #[tokio::test]
    async fn owner_history_removal_clear_progress_and_batch_clear_record_tombstones() {
        use fira_library::{BatchLibraryActionKind, BatchLibraryActionRequest, CreateProfileInput};
        use fira_scanner::filename::parse_video_filename;
        use fira_scanner::ScannedVideo;
        use fira_types::{SourceConfig, SourceKind, VideoProbeInfo};
        use fira_vfs::VfsPath;

        let (core, dir) = temp_core("tombstone_wiring").await;
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![dir.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.library()
            .ingest_scanned_videos(
                sid,
                vec![
                    ScannedVideo {
                        path: VfsPath::parse("Alpha (2020).mkv").unwrap(),
                        size: 1000,
                        mtime_ms: 1000,
                        parsed: parse_video_filename("Alpha (2020).mkv", None),
                        nfo: None,
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 3_600_000,
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                    ScannedVideo {
                        path: VfsPath::parse("Beta (2021).mkv").unwrap(),
                        size: 1000,
                        mtime_ms: 1000,
                        parsed: parse_video_filename("Beta (2021).mkv", None),
                        nfo: None,
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 3_600_000,
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                    ScannedVideo {
                        path: VfsPath::parse("Gamma (2022).mkv").unwrap(),
                        size: 1000,
                        mtime_ms: 1000,
                        parsed: parse_video_filename("Gamma (2022).mkv", None),
                        nfo: None,
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 3_600_000,
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                ],
            )
            .await
            .unwrap();

        let items = core.library().list_media(None, 10, 0).await.unwrap();
        assert_eq!(items.len(), 3);
        let alpha = &items[0];
        let beta = &items[1];
        let gamma = &items[2];

        for item in &items {
            core.save_watch_progress(WatchProgress {
                item_uid: item.uid.0.clone(),
                position_ms: 600_000,
                duration_ms: 3_600_000,
                is_watched: false,
                play_count: 1,
                last_played_at: now_ms(),
                ..Default::default()
            })
            .await
            .unwrap();
        }

        // 1. CMD_STATS_REMOVE_HISTORY on owner profile records a tombstone without needing prior snapshot.
        core.set_setting(
            crate::stats_rpc::CMD_STATS_REMOVE_HISTORY.to_string(),
            json!({ "item_uid": alpha.uid.0 }).to_string(),
        )
        .await
        .unwrap();

        // 2. clear_watch_progress on owner profile records a tombstone.
        core.clear_watch_progress(beta.id).await.unwrap();

        // 3. Batch ClearProgress on owner profile records a tombstone.
        core.execute_batch_library_action(BatchLibraryActionRequest {
            action: BatchLibraryActionKind::ClearProgress,
            item_ids: vec![gamma.id.0],
            profile_id: None,
            collection_id: None,
        })
        .await
        .unwrap();

        // 4. Member/Kids profile history removal must NOT record an owner tombstone.
        let kids = core
            .create_profile(CreateProfileInput {
                name: "Kids".to_string(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".to_string()),
                pin: None,
            })
            .await
            .unwrap();
        core.save_profile_progress(
            kids.id,
            fira_library::SaveProfileProgressInput {
                media_uid: "tmdb:movie:kids-only".to_string(),
                position_ms: 10_000,
                duration_ms: 60_000,
                is_watched: Some(false),
                last_played_at: None,
            },
        )
        .await
        .unwrap();
        core.set_setting(
            crate::stats_rpc::CMD_STATS_REMOVE_HISTORY.to_string(),
            json!({ "profile_id": kids.id, "item_uid": "tmdb:movie:kids-only" }).to_string(),
        )
        .await
        .unwrap();

        let delta = core.lan_sync.export_delta(None);
        for expected_uid in [&alpha.uid.0, &beta.uid.0, &gamma.uid.0] {
            let rec = delta
                .iter()
                .find(|r| &r.item_uid == expected_uid)
                .expect("missing tombstone for cleared/removed owner item");
            assert!(
                rec.deleted_at_ms.is_some(),
                "expected tombstone for {expected_uid}"
            );
        }
        assert!(
            !delta.iter().any(|r| r.item_uid == "tmdb:movie:kids-only"),
            "kids profile deletion must not leak into owner lan_sync ledger"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn concurrent_ledger_saves_are_serialized_with_unique_temp_files() {
        let (core, dir) = temp_core("save_race").await;
        let mut handles = Vec::new();
        for i in 0..16u64 {
            let mgr = Arc::clone(&core.lan_sync);
            handles.push(tokio::spawn(async move {
                let uid = format!("tmdb:movie:{}", 1000 + i);
                {
                    let mut g = mgr.ledger.lock().unwrap();
                    let hlc = g.clock.tick(now_ms()).to_string();
                    g.upsert_record(
                        uid.clone(),
                        LanWatchProgressRecord {
                            item_uid: uid,
                            position_ms: i * 1000,
                            duration_ms: 100_000,
                            watched: false,
                            updated_hlc: hlc,
                            deleted_at_ms: None,
                        },
                    );
                }
                mgr.persist_ledger();
            }));
        }
        for h in handles {
            h.await.unwrap();
        }

        let loaded = load_ledger(&dir.join(LEDGER_FILE_NAME));
        assert_eq!(loaded.records.len(), 16);
        assert_eq!(loaded.next_rev, 16);
        // No leftover .tmp files in data_dir.
        let leftover_tmps: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().ends_with(".tmp"))
            .collect();
        assert!(leftover_tmps.is_empty(), "leftover tmp files found");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn udp_reuse_bind_allows_port_sharing_and_status_surfaces_warning() {
        let s1 = bind_udp_reuse(SocketAddr::from((Ipv4Addr::UNSPECIFIED, 0))).unwrap();
        let port = s1.local_addr().unwrap().port();
        // Second SO_REUSEADDR + SO_REUSEPORT bind on the same port must succeed on macOS, Linux, and Windows.
        let s2 = bind_udp_reuse(SocketAddr::from((Ipv4Addr::UNSPECIFIED, port))).unwrap();
        assert_eq!(s2.local_addr().unwrap().port(), port);
        drop(s2);
        drop(s1);

        // Verify that a fallback ephemeral UDP socket can still announce discovery beacons
        // to a peer listening on the primary UDP discovery port.
        let (peer_core, peer_dir) = temp_core("udp_fallback_peer").await;
        let (sender_core, sender_dir) = temp_core("udp_fallback_sender").await;
        let listener = bind_udp_reuse(SocketAddr::from((Ipv4Addr::LOCALHOST, 0))).unwrap();
        let primary_port = listener.local_addr().unwrap().port();
        let fallback_sock = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        assert_ne!(fallback_sock.local_addr().unwrap().port(), primary_port);

        send_udp_beacon(
            &fallback_sock,
            &sender_core.lan_sync,
            51234,
            SocketAddr::from((Ipv4Addr::LOCALHOST, primary_port)),
        )
        .await;
        let mut buf = [0u8; MAX_BEACON_BYTES];
        let (len, src) = tokio::time::timeout(Duration::from_secs(2), listener.recv_from(&mut buf))
            .await
            .expect("peer should receive beacon from ephemeral fallback port")
            .unwrap();
        let pkt: LanBeaconPacket = serde_json::from_slice(&buf[..len]).unwrap();
        assert_eq!(pkt.magic, BEACON_MAGIC);
        assert_eq!(pkt.http_port, 51234);
        peer_core.lan_sync.upsert_peer(LanSyncPeerEndpoint {
            device_id: &pkt.device_id,
            name: &pkt.name,
            platform: &pkt.platform,
            host: src.ip(),
            http_port: pkt.http_port,
            allow_loopback: true,
            pinned: false,
        });
        assert_eq!(peer_core.lan_sync_status().await.unwrap().peer_count, 1);
        let _ = std::fs::remove_dir_all(&peer_dir);
        let _ = std::fs::remove_dir_all(&sender_dir);

        let (core, dir) = temp_core("udp_warning").await;
        core.lan_sync
            .set_udp_warning(Some("UDP discovery port 47657 busy".to_string()));
        let status = core.lan_sync_status().await.unwrap();
        assert_eq!(
            status.warning.as_deref(),
            Some("UDP discovery port 47657 busy")
        );
        let json = serde_json::to_string(&status).unwrap();
        assert!(json.contains("\"warning\":\"UDP discovery port 47657 busy\""));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
