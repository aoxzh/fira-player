// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Connect：在同一局域网的设备间投送播放 / 遥控播放。
//!
//! - **发现**：mDNS / DNS-SD 广播 `_fira._tcp`（TXT 里有设备 ID、名称、平台），同时持续浏览；
//!   也可以手动按 IP:端口添加。
//! - **控制通道**：同一 TCP 端口上一行一个 JSON（[`protocol`]）。第一次连接必须配对：
//!   被控端显示 6 位配对码，用户在控制端输入；之后用长期密钥做双向认证（[`crypto`]）。
//! - **媒体**：被控端优先从自己能访问的地方播放（同一媒体源 → 自己的片库 → 控制端的局域网流），
//!   见 [`media`] 与 [`stream`]。
//! - 本机没有 Rust 播放引擎：被控端的播放状态由 Flutter 播放器通过桥接层上报
//!   （[`FiraCore::connect_report_state`]），远端控制命令进入待执行队列由播放器取走执行。

mod client;
pub(crate) mod crypto;
mod mdns;
pub(crate) mod media;
mod peers;
pub mod protocol;
mod server;
pub(crate) mod stream;

pub use peers::PairedPeer;
pub use protocol::LocalCommand;
pub use protocol::{
    Control, FileRef, MediaRef, PlayerState, QueueReport, RemoteMediaInfo, RemoteState, Reply,
    Request, PROTOCOL_VERSION,
};

use crate::{CredentialStore, FiraCore};
use fira_types::{ErrorCode, FiraError, MediaItemId, Result};
use std::collections::{BTreeMap, HashMap, VecDeque};
use std::net::IpAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::watch;

/// 零 FRB 变更内部命令键：把直连/在线/IPTV/未入库 HTTP(S) 流转交至已配对的 Fira Connect 对端播放。
pub const CMD_CONNECT_PLAY_DIRECT: &str = "__fira_cmd__:connect:play_direct";

/// 设置项：本机在其他设备上显示的名字。
pub const SETTING_DEVICE_NAME: &str = "connect.device_name";
/// 设置项：是否允许其他设备控制本机（默认允许，仍需配对）。
pub const SETTING_ALLOW_CONTROL: &str = "connect.allow_control";
/// 默认监听端口（被占用时退回系统分配）。
pub const DEFAULT_PORT: u16 = 47655;
/// 服务名默认显示名。
pub const DEFAULT_DEVICE_NAME: &str = "Fira Player";

/// 「在其他设备上播放」的设置。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConnectSettings {
    /// 本机名称。
    pub device_name: String,
    /// 允许其他设备控制本机。
    pub allow_control: bool,
}

/// 启动选项。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ConnectStartOptions {
    /// 监听端口；`None` 用 [`DEFAULT_PORT`]（被占用时系统分配），`Some(0)` 直接系统分配。
    pub port: Option<u16>,
    /// 是否在局域网广播 / 浏览（测试里关掉，用手动添加）。
    pub mdns: bool,
}

impl Default for ConnectStartOptions {
    fn default() -> Self {
        Self {
            port: None,
            mdns: true,
        }
    }
}

/// 局域网里的一台 Fira Player。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConnectDevice {
    /// 设备 ID。
    pub device_id: String,
    /// 名称。
    pub name: String,
    /// 平台（android / windows / ...）。
    pub platform: String,
    /// 地址。
    pub host: String,
    /// 端口。
    pub port: u16,
    /// 已经配对过。
    pub paired: bool,
    /// 当前有控制连接。
    pub connected: bool,
}

/// 发起配对的结果。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PairStart {
    /// 已经配对过，连接已建立。
    AlreadyPaired,
    /// 对方屏幕上显示了配对码，等用户输入。
    NeedsCode,
}

/// Connect 事件（界面与测试通过轮询 [`FiraCore::connect_poll_events`] 读取）。
#[derive(Debug, Clone, PartialEq)]
pub enum ConnectEvent {
    /// 设备列表变了。
    DevicesChanged {
        /// 当前局域网里（含手动添加的）所有设备。
        devices: Vec<ConnectDevice>,
    },
    /// 本机作为被控端：有设备请求配对，请把配对码显示出来。
    PairingCode {
        /// 请求配对的设备 ID。
        peer_id: String,
        /// 请求配对的设备名。
        peer_name: String,
        /// 6 位配对码。
        code: String,
    },
    /// 本机作为被控端：配对结束（成功或失败）。
    PairingFinished {
        /// 请求配对的设备 ID。
        peer_id: String,
        /// 请求配对的设备名。
        peer_name: String,
        /// 是否成功。
        success: bool,
    },
    /// 本机作为控制端：远端设备的状态变了。
    RemoteState {
        /// 哪台设备。
        device_id: String,
        /// 它的最新状态。
        state: RemoteState,
    },
    /// 本机作为控制端：和远端设备的连接断了。
    SessionClosed {
        /// 哪台设备。
        device_id: String,
        /// 断开的原因。
        reason: String,
    },
    /// 本机作为被控端：有设备连上 / 断开了。
    ControllersChanged {
        /// 当前连着本机的控制端名字。
        names: Vec<String>,
    },
}

/// 被控端本机播放器上报的状态。
#[derive(Debug, Clone, PartialEq)]
pub struct ConnectPlaybackReport {
    /// 播放阶段。
    pub state: PlayerState,
    /// 当前条目 uid。
    pub uid: String,
    /// 当前条目标题。
    pub title: String,
    /// 副标题。
    pub subtitle: Option<String>,
    /// 容器格式。
    pub container: String,
    /// 当前位置（毫秒）。
    pub position_ms: u64,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 音量（0..=1）。
    pub volume: f32,
    /// 当前队列序号。
    pub queue_index: u32,
    /// 当前队列长度。
    pub queue_len: u32,
    /// 当前播放队列（供控制端 GetQueue 读取）。
    pub queue: Vec<MediaRef>,
}

/// mDNS 看到的 / 手动添加的设备。
#[derive(Debug, Clone)]
pub(crate) struct Discovered {
    pub device_id: String,
    pub name: String,
    pub platform: String,
    pub host: String,
    pub port: u16,
    pub fullname: String,
}

#[derive(Default)]
struct HubState {
    started: bool,
    port: u16,
    settings: Option<ConnectSettings>,
    mdns: Option<mdns::MdnsHandle>,
    accept_task: Option<tokio::task::AbortHandle>,
    devices: BTreeMap<String, Discovered>,
    pub(crate) sessions: HashMap<String, Arc<client::Session>>,
    pub(crate) pending: HashMap<String, Box<client::PendingPair>>,
    controllers: BTreeMap<u64, String>,
}

/// 核心里 Connect 的全部状态。
pub(crate) struct ConnectHub {
    device_id: String,
    platform: String,
    pub(crate) tokens: Arc<stream::StreamTokens>,
    peers: peers::PeerStore,
    state: Mutex<HubState>,
    pair_attempts: Mutex<Vec<Instant>>,
    next_conn: AtomicU64,
    events: Mutex<VecDeque<ConnectEvent>>,
    local_state_tx: watch::Sender<RemoteState>,
    local_queue: Mutex<Vec<MediaRef>>,
    commands: Mutex<VecDeque<LocalCommand>>,
}

impl ConnectHub {
    pub(crate) fn new(
        data_dir: &std::path::Path,
        credentials: Option<Arc<dyn CredentialStore>>,
        device_id: String,
        platform: String,
        tokens: Arc<stream::StreamTokens>,
    ) -> Self {
        let (local_state_tx, _) = watch::channel(RemoteState::default());
        Self {
            device_id,
            platform,
            tokens,
            peers: peers::PeerStore::open(data_dir.join("connect_peers.json"), credentials),
            state: Mutex::new(HubState::default()),
            pair_attempts: Mutex::new(Vec::new()),
            next_conn: AtomicU64::new(1),
            events: Mutex::new(VecDeque::new()),
            local_state_tx,
            local_queue: Mutex::new(Vec::new()),
            commands: Mutex::new(VecDeque::new()),
        }
    }

    pub(crate) fn device_id(&self) -> &str {
        &self.device_id
    }

    pub(crate) fn platform(&self) -> &str {
        &self.platform
    }

    pub(crate) fn emit(&self, event: ConnectEvent) {
        if let Ok(mut events) = self.events.lock() {
            if events.len() >= 256 {
                events.pop_front();
            }
            events.push_back(event);
        }
    }

    pub(crate) fn take_events(&self) -> Vec<ConnectEvent> {
        self.events
            .lock()
            .map(|mut e| e.drain(..).collect())
            .unwrap_or_default()
    }

    fn with_state<R>(&self, f: impl FnOnce(&mut HubState) -> R) -> Option<R> {
        self.state.lock().ok().map(|mut s| f(&mut s))
    }

    pub(crate) fn settings(&self) -> Option<ConnectSettings> {
        self.with_state(|s| s.settings.clone()).flatten()
    }

    pub(crate) fn allow_control(&self) -> bool {
        self.settings().map(|s| s.allow_control).unwrap_or(false)
    }

    pub(crate) fn port(&self) -> u16 {
        self.with_state(|s| s.port).unwrap_or(0)
    }

    pub(crate) fn is_started(&self) -> bool {
        self.with_state(|s| s.started).unwrap_or(false)
    }

    pub(crate) fn device_addr(&self, device_id: &str) -> Option<(String, u16)> {
        self.with_state(|s| s.devices.get(device_id).map(|d| (d.host.clone(), d.port)))
            .flatten()
    }

    pub(crate) fn devices(&self) -> Vec<ConnectDevice> {
        let paired: std::collections::HashSet<String> =
            self.peers.list().into_iter().map(|p| p.device_id).collect();
        self.with_state(|s| {
            s.devices
                .values()
                .map(|d| ConnectDevice {
                    device_id: d.device_id.clone(),
                    name: d.name.clone(),
                    platform: d.platform.clone(),
                    host: d.host.clone(),
                    port: d.port,
                    paired: paired.contains(&d.device_id),
                    connected: s.sessions.contains_key(&d.device_id),
                })
                .collect()
        })
        .unwrap_or_default()
    }

    pub(crate) fn emit_devices(&self) {
        self.emit(ConnectEvent::DevicesChanged {
            devices: self.devices(),
        });
    }

    pub(crate) fn upsert_device(&self, d: Discovered) {
        let changed = self
            .with_state(|s| {
                let changed = s
                    .devices
                    .get(&d.device_id)
                    .map(|old| {
                        old.name != d.name
                            || old.host != d.host
                            || old.port != d.port
                            || old.platform != d.platform
                    })
                    .unwrap_or(true);
                s.devices.insert(d.device_id.clone(), d);
                changed
            })
            .unwrap_or(false);
        if changed {
            self.emit_devices();
        }
    }

    pub(crate) fn remove_device_by_fullname(&self, fullname: &str) {
        let removed = self
            .with_state(|s| {
                let id = s
                    .devices
                    .values()
                    .find(|d| d.fullname == fullname)
                    .map(|d| d.device_id.clone());
                match id {
                    Some(id) if !s.sessions.contains_key(&id) => s.devices.remove(&id).is_some(),
                    _ => false,
                }
            })
            .unwrap_or(false);
        if removed {
            self.emit_devices();
        }
    }

    pub(crate) fn discovered(&self, device_id: &str) -> Option<Discovered> {
        self.with_state(|s| s.devices.get(device_id).cloned())
            .flatten()
    }

    pub(crate) fn session(&self, device_id: &str) -> Option<Arc<client::Session>> {
        self.with_state(|s| s.sessions.get(device_id).cloned())
            .flatten()
    }

    pub(crate) fn insert_session(&self, device_id: String, session: Arc<client::Session>) {
        self.with_state(|s| {
            s.sessions.insert(device_id, session);
        });
        self.emit_devices();
    }

    pub(crate) fn remove_session(&self, device_id: &str) -> Option<Arc<client::Session>> {
        self.with_state(|s| s.sessions.remove(device_id)).flatten()
    }

    pub(crate) fn session_closed(
        &self,
        device_id: &str,
        session: &Arc<client::Session>,
        reason: &str,
    ) {
        let removed = self
            .with_state(|s| match s.sessions.get(device_id) {
                Some(cur) if Arc::ptr_eq(cur, session) => s.sessions.remove(device_id).is_some(),
                _ => false,
            })
            .unwrap_or(false);
        if removed {
            self.emit(ConnectEvent::SessionClosed {
                device_id: device_id.to_string(),
                reason: reason.to_string(),
            });
            self.emit_devices();
        }
    }

    /// 配对请求限流：一分钟最多 5 次。
    pub(crate) fn allow_pair_attempt(&self) -> bool {
        let Ok(mut attempts) = self.pair_attempts.lock() else {
            return false;
        };
        let now = Instant::now();
        attempts.retain(|t| now.duration_since(*t) < Duration::from_secs(60));
        if attempts.len() >= 5 {
            return false;
        }
        attempts.push(now);
        true
    }

    pub(crate) fn controller_joined(&self, name: String) -> u64 {
        let id = self.next_conn.fetch_add(1, Ordering::Relaxed);
        let names = self
            .with_state(|s| {
                s.controllers.insert(id, name);
                s.controllers.values().cloned().collect()
            })
            .unwrap_or_default();
        self.emit(ConnectEvent::ControllersChanged { names });
        id
    }

    pub(crate) fn controller_left(&self, id: u64) {
        let names = self
            .with_state(|s| {
                s.controllers.remove(&id);
                s.controllers.values().cloned().collect()
            })
            .unwrap_or_default();
        self.emit(ConnectEvent::ControllersChanged { names });
    }

    pub(crate) fn peers(&self) -> &peers::PeerStore {
        &self.peers
    }

    pub(crate) fn set_remote_state(&self, device_id: &str, state: RemoteState) {
        self.emit(ConnectEvent::RemoteState {
            device_id: device_id.to_string(),
            state,
        });
    }

    pub(crate) fn local_state(&self) -> RemoteState {
        self.local_state_tx.borrow().clone()
    }

    pub(crate) fn subscribe_local_state(&self) -> watch::Receiver<RemoteState> {
        self.local_state_tx.subscribe()
    }

    pub(crate) fn report_state(&self, report: ConnectPlaybackReport) {
        let media = (!report.uid.is_empty()
            || !report.title.is_empty()
            || report.state != PlayerState::Idle)
            .then(|| RemoteMediaInfo {
                uid: report.uid.clone(),
                title: report.title.clone(),
                subtitle: report.subtitle.clone(),
                container: report.container.clone(),
                duration_ms: report.duration_ms,
            });
        let state = RemoteState {
            state: report.state,
            media,
            position_ms: report.position_ms,
            duration_ms: report.duration_ms,
            volume: report.volume.clamp(0.0, 1.0),
            queue_index: report.queue_index,
            queue_len: report.queue_len,
        };
        if let Ok(mut queue) = self.local_queue.lock() {
            *queue = report.queue;
        }
        let _ = self.local_state_tx.send(state);
    }

    pub(crate) fn local_queue_page(&self, offset: u32, limit: u32) -> Vec<MediaRef> {
        let limit = limit.min(500) as usize;
        self.local_queue
            .lock()
            .map(|q| {
                q.iter()
                    .skip(offset as usize)
                    .take(limit)
                    .cloned()
                    .collect()
            })
            .unwrap_or_default()
    }

    pub(crate) fn set_local_queue(&self, items: Vec<MediaRef>) {
        if let Ok(mut queue) = self.local_queue.lock() {
            *queue = items;
        }
    }

    pub(crate) fn enqueue_command(&self, command: LocalCommand) {
        if let Ok(mut commands) = self.commands.lock() {
            if commands.len() >= 64 {
                commands.pop_front();
            }
            commands.push_back(command);
        }
    }

    pub(crate) fn take_commands(&self) -> Vec<LocalCommand> {
        self.commands
            .lock()
            .map(|mut c| c.drain(..).collect())
            .unwrap_or_default()
    }

    pub(crate) fn shutdown_sessions(&self) -> Vec<Arc<client::Session>> {
        self.with_state(|st| st.sessions.drain().map(|(_, v)| v).collect::<Vec<_>>())
            .unwrap_or_default()
    }

    pub(crate) fn clear_pending(&self) -> Vec<client::PendingPair> {
        self.with_state(|st| st.pending.drain().map(|(_, v)| *v).collect())
            .unwrap_or_default()
    }

    pub(crate) fn take_pending(&self, device_id: &str) -> Option<Box<client::PendingPair>> {
        self.with_state(|st| st.pending.remove(device_id)).flatten()
    }

    pub(crate) fn put_pending(&self, device_id: String, pending: Box<client::PendingPair>) {
        self.with_state(|st| {
            st.pending.insert(device_id, pending);
        });
    }
}

/// 通过路由表探测访问目标设备时使用的本机 IP（不发送数据包）。
async fn local_ip_for(remote_host: &str, remote_port: u16) -> Result<IpAddr> {
    let bind = if remote_host.contains(':') {
        "[::]:0"
    } else {
        "0.0.0.0:0"
    };
    let socket = tokio::net::UdpSocket::bind(bind).await?;
    socket.connect((remote_host, remote_port)).await?;
    Ok(socket.local_addr()?.ip())
}

fn unknown_device(id: &str) -> FiraError {
    FiraError::not_found(format!("connect device {id} not found"))
}

async fn load_settings(core: &FiraCore) -> ConnectSettings {
    let name = core
        .library()
        .get_setting(SETTING_DEVICE_NAME.to_string())
        .await
        .ok()
        .flatten()
        .map(|n| n.trim().to_string())
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| DEFAULT_DEVICE_NAME.to_string());
    let allow = core
        .library()
        .get_setting(SETTING_ALLOW_CONTROL.to_string())
        .await
        .ok()
        .flatten()
        .map(|v| v.trim() != "false")
        .unwrap_or(true);
    ConnectSettings {
        device_name: name,
        allow_control: allow,
    }
}

impl FiraCore {
    /// 开始监听控制连接、在局域网广播本机并浏览其他设备。重复调用直接返回端口。
    pub async fn connect_start(&self, options: ConnectStartOptions) -> Result<u16> {
        if let Some(port) = self
            .connect
            .with_state(|st| st.started.then_some(st.port))
            .flatten()
        {
            return Ok(port);
        }
        let settings = load_settings(self).await;
        let listener = match options.port {
            Some(p) => tokio::net::TcpListener::bind(("0.0.0.0", p)).await?,
            None => match tokio::net::TcpListener::bind(("0.0.0.0", DEFAULT_PORT)).await {
                Ok(l) => l,
                Err(_) => tokio::net::TcpListener::bind(("0.0.0.0", 0)).await?,
            },
        };
        let port = listener.local_addr()?.port();
        let hub = self.connect.clone();
        let task = tokio::spawn(server::accept_loop(listener, self.clone()));
        let mdns = if options.mdns {
            match mdns::start(&hub, port, &settings) {
                Ok(h) => Some(h),
                Err(e) => {
                    tracing::warn!(target: "fira_connect", error = %e, "mDNS unavailable; manual add only");
                    None
                }
            }
        } else {
            None
        };
        hub.with_state(|st| {
            st.started = true;
            st.port = port;
            st.settings = Some(settings);
            st.mdns = mdns;
            st.accept_task = Some(task.abort_handle());
        });
        tracing::info!(target: "fira_connect", port, "connect started");
        Ok(port)
    }

    /// 停止监听并断开所有连接与配对流程。
    pub async fn connect_stop(&self) -> Result<()> {
        let hub = self.connect.clone();
        let (mdns, task) = hub
            .with_state(|st| {
                st.started = false;
                st.port = 0;
                st.devices.clear();
                (st.mdns.take(), st.accept_task.take())
            })
            .unwrap_or((None, None));
        if let Some(task) = task {
            task.abort();
        }
        if let Some(mdns) = mdns {
            mdns.shutdown();
        }
        for pending in hub.clear_pending() {
            drop(pending);
        }
        for session in hub.shutdown_sessions() {
            session.close().await;
        }
        hub.emit_devices();
        Ok(())
    }

    /// 本机监听端口（未启动时为 0）。
    pub fn connect_port(&self) -> u16 {
        self.connect.port()
    }

    /// 本机跨设备设备 ID。
    pub fn connect_device_id(&self) -> String {
        self.connect.device_id().to_string()
    }

    /// 连接服务是否已启动。
    pub fn connect_is_started(&self) -> bool {
        self.connect.is_started()
    }

    /// 当前设置（未启动时从片库设置读取）。
    pub async fn connect_settings(&self) -> Result<ConnectSettings> {
        if let Some(settings) = self.connect.settings() {
            return Ok(settings);
        }
        Ok(load_settings(self).await)
    }

    /// 修改设置：改名后重新广播；关掉"允许控制"会在一个检查周期内断开所有控制端。
    pub async fn connect_set_settings(&self, settings: ConnectSettings) -> Result<()> {
        let name = settings.device_name.trim().to_string();
        if name.is_empty() || name.chars().count() > 60 {
            return Err(FiraError::invalid("device name must be 1-60 characters"));
        }
        self.library()
            .set_setting(SETTING_DEVICE_NAME.to_string(), name.clone())
            .await?;
        self.library()
            .set_setting(
                SETTING_ALLOW_CONTROL.to_string(),
                if settings.allow_control {
                    "true".to_string()
                } else {
                    "false".to_string()
                },
            )
            .await?;
        let normalized = ConnectSettings {
            device_name: name,
            allow_control: settings.allow_control,
        };
        let port = self.connect.port();
        self.connect.with_state(|st| {
            st.settings = Some(normalized.clone());
            if let Some(mdns) = &st.mdns {
                mdns.update(&self.connect, port, &normalized);
            }
        });
        Ok(())
    }

    /// 当前局域网里（含手动添加的）设备列表。
    pub fn connect_devices(&self) -> Vec<ConnectDevice> {
        self.connect.devices()
    }

    /// 手动按 IP:端口探测并添加设备。
    pub async fn connect_add_device(&self, host: String, port: u16) -> Result<ConnectDevice> {
        let host = host.trim().to_string();
        if host.is_empty() || port == 0 {
            return Err(FiraError::invalid("host and port are required"));
        }
        let discovered = client::probe(&self.connect, &host, port).await?;
        let device_id = discovered.device_id.clone();
        self.connect.upsert_device(discovered);
        self.connect
            .devices()
            .into_iter()
            .find(|d| d.device_id == device_id)
            .ok_or_else(|| unknown_device(&device_id))
    }

    fn require_target(&self, device_id: &str) -> Result<Discovered> {
        self.connect
            .discovered(device_id)
            .ok_or_else(|| unknown_device(device_id))
    }

    async fn ensure_session(&self, device_id: &str) -> Result<Arc<client::Session>> {
        if let Some(session) = self.connect.session(device_id) {
            if session.is_alive() {
                return Ok(session);
            }
            self.connect.remove_session(device_id);
        }
        let target = self.require_target(device_id)?;
        match client::open(&self.connect, &target, false).await? {
            client::Opened::Session(session) => {
                let _ = session.subscribe().await;
                self.connect
                    .insert_session(device_id.to_string(), session.clone());
                Ok(session)
            }
            client::Opened::NeedsCode(_) => {
                Err(FiraError::new(ErrorCode::Auth, "device is not paired"))
            }
        }
    }

    /// 发起配对；返回 [`PairStart::NeedsCode`] 时被控端屏幕会显示 6 位配对码。
    pub async fn connect_pair(&self, device_id: String) -> Result<PairStart> {
        let target = self.require_target(&device_id)?;
        if self.connect.session(&device_id).is_some() {
            return Ok(PairStart::AlreadyPaired);
        }
        match client::open(&self.connect, &target, true).await? {
            client::Opened::Session(session) => {
                let _ = session.subscribe().await;
                self.connect.insert_session(device_id, session);
                Ok(PairStart::AlreadyPaired)
            }
            client::Opened::NeedsCode(pending) => {
                self.connect.put_pending(device_id, pending);
                Ok(PairStart::NeedsCode)
            }
        }
    }

    /// 用被控端显示的 6 位配对码完成配对。
    pub async fn connect_pair_confirm(&self, device_id: String, code: String) -> Result<()> {
        let code = code.trim().to_string();
        if code.len() != 6 || !code.bytes().all(|b| b.is_ascii_digit()) {
            return Err(FiraError::invalid("pairing code must be 6 digits"));
        }
        let pending = self
            .connect
            .take_pending(&device_id)
            .ok_or_else(|| FiraError::invalid("no pairing in progress"))?;
        let session = client::finish_pair(&self.connect, *pending, &code).await?;
        let _ = session.subscribe().await;
        self.connect.insert_session(device_id.clone(), session);
        self.connect.emit_devices();
        Ok(())
    }

    /// 取消等待中的配对。
    pub async fn connect_pair_cancel(&self, device_id: String) -> Result<()> {
        let _ = self.connect.take_pending(&device_id);
        Ok(())
    }

    /// 忘记一台设备（删除长期密钥与配对记录）。
    pub async fn connect_forget(&self, device_id: String) -> Result<()> {
        self.connect.peers().forget(&device_id)?;
        if let Some(session) = self.connect.remove_session(&device_id) {
            session.close().await;
        }
        self.connect.emit_devices();
        Ok(())
    }

    /// 断开一台设备的控制连接（保留配对）。
    pub async fn connect_disconnect(&self, device_id: String) -> Result<()> {
        if let Some(session) = self.connect.remove_session(&device_id) {
            session.close().await;
        }
        self.connect.emit_devices();
        Ok(())
    }

    /// 读取远端设备当前播放状态。
    pub async fn connect_remote_state(&self, device_id: String) -> Result<RemoteState> {
        let session = self.ensure_session(&device_id).await?;
        let Reply::State { state } = session.request(Request::GetState).await? else {
            return Err(FiraError::invalid("unexpected reply"));
        };
        self.connect.set_remote_state(&device_id, state.clone());
        Ok(state)
    }

    /// 向远端设备发送播放控制动作。
    pub async fn connect_control(&self, device_id: String, action: Control) -> Result<()> {
        let session = self.ensure_session(&device_id).await?;
        match session.request(Request::Control { action }).await? {
            Reply::Ok => Ok(()),
            _ => Err(FiraError::invalid("unexpected reply")),
        }
    }

    /// 读取远端设备当前队列的一页。
    pub async fn connect_remote_queue(
        &self,
        device_id: String,
        offset: u32,
        limit: u32,
    ) -> Result<Vec<MediaRef>> {
        let session = self.ensure_session(&device_id).await?;
        match session.request(Request::GetQueue { offset, limit }).await? {
            Reply::Queue { items } => Ok(items),
            _ => Err(FiraError::invalid("unexpected reply")),
        }
    }

    /// 向已配对的 Fira Connect 对端设备投送直连 HTTP(S) 流（支持 Direct Mode / 在线流 / IPTV / 未入库视频）。
    ///
    /// - 严格校验 `http://` / `https://` 协议并拒绝云元数据/未指定地址；
    /// - 若 URI 指向本机 `127.0.0.1` 回环代理或带有自定义请求头，则通过本机 Connect LAN 流服务器安全中继，
    ///   保证凭据与请求头不离开本机，且远端设备能通过局域网 IP 可达地播放。
    pub async fn connect_play_direct_on(
        &self,
        device_id: String,
        uri: String,
        title: String,
        headers: Vec<(String, String)>,
        position_ms: u64,
    ) -> Result<QueueReport> {
        let trimmed_device = device_id.trim();
        if trimmed_device.is_empty() {
            return Err(FiraError::invalid("connect:play_direct missing device_id"));
        }
        let parsed = crate::ssrf::validate_outbound_url(
            &uri,
            crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
        )?;
        let (host, port) = self
            .connect
            .device_addr(trimmed_device)
            .ok_or_else(|| unknown_device(trimmed_device))?;
        let session = self.ensure_session(trimmed_device).await?;

        let clean_headers: Vec<(String, String)> = headers
            .into_iter()
            .filter_map(|(k, v)| {
                let k = k.trim();
                let v = v.trim();
                if k.is_empty()
                    || v.is_empty()
                    || k.bytes().any(|b| b == b'\r' || b == b'\n' || b == 0)
                    || v.bytes().any(|b| b == b'\r' || b == b'\n' || b == 0)
                {
                    return None;
                }
                Some((k.to_string(), v.to_string()))
            })
            .collect();

        let is_loopback = parsed.host_str().is_some_and(|h| {
            let clean = h
                .trim_start_matches('[')
                .trim_end_matches(']')
                .to_ascii_lowercase();
            clean == "localhost"
                || clean.ends_with(".localhost")
                || clean.parse::<IpAddr>().is_ok_and(|ip| ip.is_loopback())
        });

        let ext = stream::extension_from_uri_or_container("", parsed.as_str());
        let resolved_title = if title.trim().is_empty() {
            "Direct Stream".to_string()
        } else {
            title.trim().to_string()
        };

        let peer_stream_url = if is_loopback || !clean_headers.is_empty() {
            let loopback_url = if is_loopback {
                parsed.to_string()
            } else {
                self.proxy
                    .register_remote_http_stream(parsed.to_string(), clean_headers)
                    .await?
            };
            let listen_port = {
                let p = self.connect.port();
                if p != 0 {
                    p
                } else {
                    port
                }
            };
            let local_ip = local_ip_for(&host, port).await?;
            let content_type = stream::content_type_for_extension(&ext).to_string();
            let token = self.connect.tokens.issue(stream::StreamEntry {
                uid: format!("direct-handoff:{}", crypto::random_hex(8)?),
                title: resolved_title.clone(),
                subtitle: None,
                duration_ms: 0,
                source: stream::StreamSource::Loopback { url: loopback_url },
                extension: ext.clone(),
                content_type,
                artwork: None,
                created_at: Instant::now(),
            })?;
            let host_part = match local_ip {
                IpAddr::V4(v4) => v4.to_string(),
                IpAddr::V6(v6) => format!("[{v6}]"),
            };
            format!("http://{host_part}:{listen_port}/stream/{token}.{ext}")
        } else {
            parsed.to_string()
        };

        let media_ref = MediaRef {
            uid: format!("direct:{}", crypto::random_hex(8)?),
            title: resolved_title,
            subtitle: None,
            duration_ms: 0,
            container: ext,
            files: Vec::new(),
            stream_url: Some(peer_stream_url),
        };

        match session
            .request(Request::SetQueue {
                items: vec![media_ref],
                start: 0,
                position_ms,
                play: true,
            })
            .await?
        {
            Reply::Queued { report } => Ok(report),
            _ => Err(FiraError::invalid("unexpected reply")),
        }
    }

    /// 经 `set_setting` 分发的 `__fira_cmd__:connect:play_direct` RPC 处理器。
    pub(crate) async fn handle_connect_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key != CMD_CONNECT_PLAY_DIRECT {
            return Err(FiraError::unsupported(format!(
                "unsupported connect command: {key}"
            )));
        }
        #[derive(serde::Deserialize)]
        struct PlayDirectCmd {
            device_id: String,
            uri: String,
            #[serde(default)]
            title: String,
            #[serde(default)]
            headers: Vec<(String, String)>,
            #[serde(default)]
            position_ms: u64,
        }
        let cmd: PlayDirectCmd = serde_json::from_str(value.trim())
            .map_err(|e| FiraError::invalid(format!("invalid connect:play_direct payload: {e}")))?;
        let _ = self
            .connect_play_direct_on(
                cmd.device_id,
                cmd.uri,
                cmd.title,
                cmd.headers,
                cmd.position_ms,
            )
            .await?;
        Ok(())
    }

    /// 让远端设备播放指定片库条目（转交播放队列），返回队列解析报告。
    pub async fn connect_play_on(
        &self,
        device_id: String,
        item_ids: Vec<MediaItemId>,
        start: u32,
        position_ms: u64,
        play: bool,
    ) -> Result<QueueReport> {
        if item_ids.is_empty() {
            return Err(FiraError::invalid("queue must not be empty"));
        }
        let (host, port) = self
            .connect
            .device_addr(&device_id)
            .ok_or_else(|| unknown_device(&device_id))?;
        let session = self.ensure_session(&device_id).await?;
        let mut items = Vec::with_capacity(item_ids.len());
        for item_id in item_ids {
            let stream_url = self
                .lan_stream_url_for_item(item_id, &host, port)
                .await
                .ok();
            let item = media::describe_item(self, item_id, stream_url).await?;
            items.push(item);
        }
        match session
            .request(Request::SetQueue {
                items,
                start,
                position_ms,
                play,
            })
            .await?
        {
            Reply::Queued { report } => Ok(report),
            _ => Err(FiraError::invalid("unexpected reply")),
        }
    }

    /// 为一条片库条目签发局域网流令牌，返回对端可访问的 HTTP Range 地址。
    async fn lan_stream_url_for_item(
        &self,
        item_id: MediaItemId,
        peer_host: &str,
        peer_port: u16,
    ) -> Result<String> {
        let port = {
            let p = self.connect.port();
            if p != 0 {
                p
            } else {
                peer_port
            }
        };
        let target = self.resolve_playback(item_id).await?;
        let ip = local_ip_for(peer_host, peer_port).await?;
        let ext = stream::extension_from_uri_or_container(&target.container, &target.uri);
        let content_type = stream::content_type_for_extension(&ext).to_string();
        let source = if target.uri.starts_with("http://127.0.0.1:")
            || target.uri.starts_with("http://localhost:")
        {
            stream::StreamSource::Loopback {
                url: target.uri.clone(),
            }
        } else if target.uri.starts_with("http://") || target.uri.starts_with("https://") {
            return Err(FiraError::unsupported(
                "refusing to expose non-loopback URL",
            ));
        } else {
            let path = PathBuf::from(&target.uri);
            let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
            stream::StreamSource::File { path, size }
        };
        let token = self.connect.tokens.issue(stream::StreamEntry {
            uid: target.item_uid.clone(),
            title: target.title.clone(),
            subtitle: target.subtitle.clone(),
            duration_ms: target.duration_ms,
            source,
            extension: ext.clone(),
            content_type,
            artwork: None,
            created_at: std::time::Instant::now(),
        })?;
        let host_part = match ip {
            IpAddr::V4(v4) => v4.to_string(),
            IpAddr::V6(v6) => format!("[{v6}]"),
        };
        Ok(format!("http://{host_part}:{port}/stream/{token}.{ext}"))
    }

    /// 被控端：本机播放器上报当前播放状态与队列（供远端控制端读取）。
    pub fn connect_report_state(&self, report: ConnectPlaybackReport) {
        self.connect.report_state(report);
    }

    /// 取出并清空待处理的 Connect 事件（配对码、设备变化、远端状态等）。
    pub fn connect_poll_events(&self) -> Vec<ConnectEvent> {
        self.connect.take_events()
    }

    /// 取出并清空待执行的远端控制命令（由本机播放器执行）。
    pub fn connect_poll_commands(&self) -> Vec<LocalCommand> {
        self.connect.take_commands()
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use std::collections::HashMap;
    use std::sync::Mutex;
    use std::time::Duration;

    #[derive(Default)]
    struct MemCreds {
        map: Mutex<HashMap<String, String>>,
    }

    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.map.lock().ok().and_then(|m| m.get(key).cloned())
        }

        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.map
                .lock()
                .map_err(|_| FiraError::internal("creds poisoned"))?
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }

        fn delete(&self, key: &str) -> Result<()> {
            if let Ok(mut m) = self.map.lock() {
                m.remove(key);
            }
            Ok(())
        }
    }

    async fn test_core(name: &str) -> FiraCore {
        let root = std::env::temp_dir().join(format!(
            "fira-connect-test-{name}-{}-{}",
            std::process::id(),
            peers::paired_at_now_ms()
        ));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).unwrap();
        let creds: Arc<dyn CredentialStore> = Arc::new(MemCreds::default());
        FiraCore::open(&root, Some(creds)).await.unwrap()
    }

    fn wait_for_code(core: &FiraCore, deadline: Duration) -> Option<String> {
        let started = Instant::now();
        while started.elapsed() < deadline {
            for event in core.connect_poll_events() {
                if let ConnectEvent::PairingCode { code, .. } = event {
                    return Some(code);
                }
            }
            std::thread::sleep(Duration::from_millis(25));
        }
        None
    }

    fn opts() -> ConnectStartOptions {
        ConnectStartOptions {
            port: Some(0),
            mdns: false,
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn pairing_then_remote_control_over_a_real_socket() {
        let server = test_core("server").await;
        let client = test_core("client").await;
        let port = server.connect_start(opts()).await.unwrap();
        assert!(port > 0);
        client.connect_start(opts()).await.unwrap();

        let added = client
            .connect_add_device("127.0.0.1".into(), port)
            .await
            .unwrap();
        assert_eq!(added.device_id, server.connect_device_id());
        assert!(!added.paired);

        let device_id = added.device_id.clone();
        let start = client.connect_pair(device_id.clone()).await.unwrap();
        assert_eq!(start, PairStart::NeedsCode);
        let code = wait_for_code(&server, Duration::from_secs(5)).expect("pairing code");
        assert_eq!(code.len(), 6);
        client
            .connect_pair_confirm(device_id.clone(), code)
            .await
            .unwrap();

        // 被控端上报播放状态，控制端读到并收到状态推送。
        server.connect_report_state(ConnectPlaybackReport {
            state: PlayerState::Playing,
            uid: "tmdb:movie:1".into(),
            title: "Dune".into(),
            subtitle: Some("2021".into()),
            container: "mkv".into(),
            position_ms: 12_000,
            duration_ms: 155_000,
            volume: 0.7,
            queue_index: 0,
            queue_len: 1,
            queue: Vec::new(),
        });
        let state = client
            .connect_remote_state(device_id.clone())
            .await
            .unwrap();
        assert_eq!(state.state, PlayerState::Playing);
        assert_eq!(state.media.as_ref().unwrap().title, "Dune");
        assert_eq!(state.position_ms, 12_000);

        // 控制命令进入被控端待执行队列。
        client
            .connect_control(device_id.clone(), Control::Pause)
            .await
            .unwrap();
        client
            .connect_control(
                device_id.clone(),
                Control::Seek {
                    position_ms: 42_000,
                },
            )
            .await
            .unwrap();
        client
            .connect_control(
                device_id.clone(),
                Control::SeekRelative { delta_ms: -10_000 },
            )
            .await
            .unwrap();
        client
            .connect_control(device_id.clone(), Control::ToggleFullscreen)
            .await
            .unwrap();
        client
            .connect_control(device_id.clone(), Control::SetSpeed { speed: 1.5 })
            .await
            .unwrap();
        client
            .connect_control(device_id.clone(), Control::DpadUp)
            .await
            .unwrap();
        client
            .connect_control(
                device_id.clone(),
                Control::SendText {
                    text: "05:30".into(),
                },
            )
            .await
            .unwrap();
        let mut commands = server.connect_poll_commands();
        for _ in 0..40 {
            if commands.len() >= 7 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
            commands.extend(server.connect_poll_commands());
        }
        assert!(commands.contains(&LocalCommand::Pause), "{commands:?}");
        assert!(
            commands.contains(&LocalCommand::Seek {
                position_ms: 42_000
            }),
            "{commands:?}"
        );
        assert!(
            commands.contains(&LocalCommand::SeekRelative { delta_ms: -10_000 }),
            "{commands:?}"
        );
        assert!(
            commands.contains(&LocalCommand::ToggleFullscreen),
            "{commands:?}"
        );
        assert!(
            commands.contains(&LocalCommand::SetSpeed { speed: 1.5 }),
            "{commands:?}"
        );
        assert!(commands.contains(&LocalCommand::DpadUp), "{commands:?}");
        assert!(
            commands.contains(&LocalCommand::SendText {
                text: "05:30".into()
            }),
            "{commands:?}"
        );

        // 断线重连走长期密钥，不需要重新配对。
        client.connect_disconnect(device_id.clone()).await.unwrap();
        client
            .connect_remote_state(device_id.clone())
            .await
            .unwrap();
        let devices = client.connect_devices();
        assert!(
            devices
                .iter()
                .find(|d| d.device_id == device_id)
                .unwrap()
                .paired
        );

        client.connect_stop().await.unwrap();
        server.connect_stop().await.unwrap();
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn same_port_serves_stream_tokens() {
        let core = test_core("stream").await;
        let dir = core.data_dir().join("movies");
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("clip.mp4");
        std::fs::write(&file, b"0123456789abcdef").unwrap();

        let source = core
            .add_source(fira_types::SourceConfig {
                id: None,
                kind: fira_types::SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![dir.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(source, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let item_id = items.first().expect("scanned item").id;

        let port = core.connect_start(opts()).await.unwrap();
        let url = core
            .lan_stream_url_for_item(item_id, "127.0.0.1", port)
            .await
            .unwrap();
        assert!(
            url.starts_with(&format!("http://127.0.0.1:{port}/stream/")),
            "{url}"
        );
        let path = url.split_once(&format!(":{port}")).unwrap().1;

        use std::io::{Read, Write};
        let mut socket = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        socket
            .write_all(
                format!("GET {path} HTTP/1.1\r\nHost: x\r\nRange: bytes=4-7\r\n\r\n").as_bytes(),
            )
            .unwrap();
        let mut response = Vec::new();
        socket.read_to_end(&mut response).unwrap();
        let text = String::from_utf8_lossy(&response);
        assert!(text.starts_with("HTTP/1.1 206"), "{text}");
        assert!(text.ends_with("4567"), "{text}");

        core.connect_stop().await.unwrap();
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn connect_play_direct_rpc_validates_scheme_and_relays_to_paired_peer() {
        let server = test_core("direct-server").await;
        let client = test_core("direct-client").await;
        let port = server.connect_start(opts()).await.unwrap();
        client.connect_start(opts()).await.unwrap();

        let added = client
            .connect_add_device("127.0.0.1".into(), port)
            .await
            .unwrap();
        let device_id = added.device_id.clone();
        let _ = client.connect_pair(device_id.clone()).await.unwrap();
        let code = wait_for_code(&server, Duration::from_secs(5)).expect("pairing code");
        client
            .connect_pair_confirm(device_id.clone(), code)
            .await
            .unwrap();

        // 1. Non-HTTP(S) schemes must be rejected.
        let bad_payload = serde_json::json!({
            "device_id": device_id,
            "uri": "file:///etc/passwd",
            "title": "Evil",
            "headers": [],
            "position_ms": 0
        })
        .to_string();
        assert!(client
            .set_setting(CMD_CONNECT_PLAY_DIRECT.to_string(), bad_payload)
            .await
            .is_err());

        // 2. Valid HTTP stream with custom headers is proxied & delivered via SetQueue -> LocalCommand::Load.
        let ok_payload = serde_json::json!({
            "device_id": device_id,
            "uri": "http://192.0.2.10:8080/live/channel.m3u8",
            "title": "IPTV HD",
            "headers": [["Referer", "https://example.invalid/"]],
            "position_ms": 42_000
        })
        .to_string();
        client
            .set_setting(CMD_CONNECT_PLAY_DIRECT.to_string(), ok_payload)
            .await
            .unwrap();

        let deadline = Instant::now() + Duration::from_secs(5);
        let mut loaded = None;
        while Instant::now() < deadline {
            for cmd in server.connect_poll_commands() {
                if let LocalCommand::PlayQueue {
                    items, position_ms, ..
                } = cmd
                {
                    if let Some(first) = items.into_iter().next() {
                        loaded = Some((first.uri, first.title, position_ms));
                        break;
                    }
                }
            }
            if loaded.is_some() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(25)).await;
        }
        let (uri, title, pos) = loaded.expect("peer must receive LocalCommand::Load");
        assert!(
            uri.contains("/stream/"),
            "header-bearing URI must be relayed: {uri}"
        );
        assert_eq!(title, "IPTV HD");
        assert_eq!(pos, 42_000);

        let _ = client.connect_stop().await;
        let _ = server.connect_stop().await;
    }
}
