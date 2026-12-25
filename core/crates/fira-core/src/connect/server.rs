// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 被控端：一个 TCP 端口同时承载控制通道和局域网媒体流。
//!
//! 每个连接单独一个任务，看**第一个字节**分流：`{` 是控制通道（一行一个 JSON，见
//! [`protocol`]），其他按 HTTP 交给 [`stream::serve_connection`]。
//!
//! 控制通道的握手顺序见 [`protocol`] 的模块文档。这里负责被控端那一半：
//!
//! 1. 回 `Welcome`（带上本机身份、`paired`、`accepting`）；
//! 2. 已经配对过 → 校验 `Auth` 的 MAC，回 `AuthOk`；
//!    没配对过 → 生成 6 位配对码，推 [`ConnectEvent::PairingCode`] 让界面显示，
//!    等用户把码输进控制端后校验 `PairConfirm`，成功就把长期密钥存进凭据库；
//! 3. 之后处理 `Request`，并在控制端 `Subscribe` 后把本机播放器上报的状态当 `Event` 推过去。
//!
//! 关掉「允许其他设备控制」时，已经连着的控制端会在一个检查周期内被断开。

use super::crypto::{self, Ephemeral, Transcript};
use super::media;
use super::protocol::{
    read_msg, write_msg, Control, DenyReason, LocalCommand, Msg, Reply, Request, PROTOCOL_VERSION,
};
use super::{stream, ConnectEvent, FiraCore, PairedPeer, DEFAULT_DEVICE_NAME};
use fira_types::{ErrorCode, FiraError, Result};
use std::time::Duration;
use tokio::io::{AsyncWriteExt, BufReader};
use tokio::net::tcp::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;
use tokio::task::JoinSet;

/// 连上来之后多久没说话就断开。
const GREETING_TIMEOUT: Duration = Duration::from_secs(10);
/// 控制端认证 / 发起配对的时限。
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(20);
/// 等用户输入配对码的时限（被控端显示配对码 → 用户在控制端输入）。
const PAIR_TIMEOUT: Duration = Duration::from_secs(120);
/// 检查「允许其他设备控制」的周期。
const CONTROL_CHECK: Duration = Duration::from_secs(1);
/// 发给控制端的待写消息上限（慢的连接不要拖住播放状态）。
const OUT_QUEUE: usize = 64;
/// 收到还没处理的请求上限。
const IN_QUEUE: usize = 16;

/// 接受连接的循环；`connect_stop` 通过 abort 这个任务来断开所有连接。
///
/// [`JoinSet`] 在 drop 时会中止里面所有任务，所以 abort 之后控制端和媒体流都会被断开。
pub(crate) async fn accept_loop(listener: TcpListener, core: FiraCore) {
    let mut connections = JoinSet::new();
    loop {
        tokio::select! {
            accepted = listener.accept() => match accepted {
                Ok((socket, addr)) => {
                    tracing::debug!(target: "fira_connect", %addr, "incoming connection");
                    connections.spawn(handle_connection(socket, core.clone()));
                }
                Err(e) => {
                    // 句柄耗尽之类：等一会再试，不要空转。
                    tracing::warn!(target: "fira_connect", error = %e, "accept failed");
                    tokio::time::sleep(Duration::from_millis(100)).await;
                }
            },
            // 已经结束的连接任务要收掉，否则 JoinSet 会一直攒着它们。
            Some(_) = connections.join_next(), if !connections.is_empty() => {}
        }
    }
}

async fn handle_connection(socket: TcpStream, core: FiraCore) {
    let mut first = [0u8; 1];
    let control = match tokio::time::timeout(GREETING_TIMEOUT, socket.peek(&mut first)).await {
        Ok(Ok(1)) => first[0] == b'{',
        Ok(Ok(_)) => return,
        Ok(Err(e)) => {
            tracing::debug!(target: "fira_connect", error = %e, "connection failed");
            return;
        }
        Err(_) => {
            tracing::debug!(target: "fira_connect", "connection idled before saying anything");
            return;
        }
    };
    let _ = socket.set_nodelay(true);
    if control {
        if let Err(e) = serve_control(socket, core).await {
            tracing::debug!(target: "fira_connect", error = %e, "control connection ended");
        }
    } else {
        let tokens = core.connect.tokens.clone();
        stream::serve_connection(socket, tokens).await;
    }
}

/// 跑完一条控制连接：握手 + 请求 / 推送，直到任一方断开。
async fn serve_control(socket: TcpStream, core: FiraCore) -> Result<()> {
    let (read_half, write_half) = socket.into_split();
    let (out, out_rx) = mpsc::channel::<Msg>(OUT_QUEUE);
    let writer = tokio::spawn(write_loop(write_half, out_rx));
    // 读和写各用一个任务：主循环用通道收消息，这样请求处理、状态推送和「允许控制」检查
    // 都不会把读到一半的行丢掉（`read_msg` 本身不能被取消）。
    let (incoming, incoming_rx) = mpsc::channel::<Result<Msg>>(IN_QUEUE);
    let reader = tokio::spawn(read_loop(read_half, incoming));

    let result = session(&core, incoming_rx, &out).await;

    // 收尾：断开读任务（它可能还卡在套接字上），再把写任务剩下的写完。
    reader.abort();
    drop(out);
    let _ = writer.await;
    result
}

async fn read_loop(read_half: OwnedReadHalf, tx: mpsc::Sender<Result<Msg>>) {
    let mut reader = BufReader::new(read_half);
    loop {
        match read_msg(&mut reader).await {
            Ok(Some(msg)) => {
                if tx.send(Ok(msg)).await.is_err() {
                    return;
                }
            }
            Ok(None) => return,
            Err(e) => {
                let _ = tx.send(Err(e)).await;
                return;
            }
        }
    }
}

async fn write_loop(mut out: OwnedWriteHalf, mut rx: mpsc::Receiver<Msg>) {
    while let Some(msg) = rx.recv().await {
        if write_msg(&mut out, &msg).await.is_err() {
            break;
        }
    }
    let _ = out.shutdown().await;
}

/// 等一条消息；超时 / 对方关闭都变成错误（调用方决定要不要回 `Denied`）。
async fn expect(incoming: &mut mpsc::Receiver<Result<Msg>>, wait: Duration) -> Result<Msg> {
    match tokio::time::timeout(wait, incoming.recv()).await {
        Ok(Some(Ok(msg))) => Ok(msg),
        Ok(Some(Err(e))) => Err(e),
        Ok(None) => Err(FiraError::new(ErrorCode::Network, "connection closed")),
        Err(_) => Err(FiraError::new(ErrorCode::Network, "timed out")),
    }
}

async fn deny(out: &mpsc::Sender<Msg>, reason: DenyReason) {
    let _ = out.send(Msg::Denied { reason }).await;
}

/// 握手阶段拿到的对方身份和会话随机数。
struct Peer {
    device_id: String,
    name: String,
    platform: String,
    transcript: Transcript,
}

/// 握手完成后进入请求循环。返回 `Ok` 表示这条连接正常结束，`Err` 表示协议错误。
async fn session(
    core: &FiraCore,
    mut incoming: mpsc::Receiver<Result<Msg>>,
    out: &mpsc::Sender<Msg>,
) -> Result<()> {
    let hub = &core.connect;
    let Msg::Hello {
        device_id,
        name,
        platform,
        version,
        nonce,
    } = expect(&mut incoming, GREETING_TIMEOUT).await?
    else {
        return Err(FiraError::invalid("expected hello"));
    };
    if version != PROTOCOL_VERSION {
        deny(out, DenyReason::Incompatible).await;
        return Ok(());
    }
    if device_id.trim().is_empty() || device_id == hub.device_id() {
        return Err(FiraError::invalid("bad device id in hello"));
    }
    let key = hub.peers().key(&device_id);
    let accepting = hub.allow_control();
    let server_nonce = crypto::random_hex(16)?;
    let welcome = Msg::Welcome {
        device_id: hub.device_id().to_string(),
        name: hub
            .settings()
            .map(|c| c.device_name)
            .unwrap_or_else(|| DEFAULT_DEVICE_NAME.to_string()),
        platform: hub.platform().to_string(),
        version: PROTOCOL_VERSION,
        nonce: server_nonce.clone(),
        paired: key.is_some(),
        accepting,
    };
    if out.send(welcome).await.is_err() {
        return Ok(());
    }
    if !accepting {
        deny(out, DenyReason::NotAccepting).await;
        return Ok(());
    }
    let peer = Peer {
        transcript: Transcript {
            client_id: device_id.clone(),
            server_id: hub.device_id().to_string(),
            client_nonce: nonce,
            server_nonce,
        },
        device_id,
        name,
        platform,
    };
    // 按控制端实际发来的消息决定走认证还是配对：控制端丢了密钥（重装 / 清数据）时，
    // 它会重新发起配对；仍然需要在被控端屏幕上核对配对码。
    let authenticated = match expect(&mut incoming, HANDSHAKE_TIMEOUT).await? {
        Msg::Auth { mac } => match &key {
            Some(key) => authenticate(&peer, key, &mac, out).await,
            None => {
                deny(out, DenyReason::Protocol).await;
                false
            }
        },
        Msg::PairStart { public_key } => {
            if key.is_some() {
                tracing::info!(target: "fira_connect", peer = %peer.device_id, "controller lost its key; pairing again");
            }
            pair(core, &peer, public_key, &mut incoming, out).await?
        }
        _ => {
            deny(out, DenyReason::Protocol).await;
            false
        }
    };
    if !authenticated {
        return Ok(());
    }
    tracing::info!(target: "fira_connect", peer = %peer.device_id, name = %peer.name, "controller connected");
    let controller = hub.controller_joined(peer.name.clone());
    let result = control(core, &peer, &mut incoming, out).await;
    hub.controller_left(controller);
    tracing::info!(target: "fira_connect", peer = %peer.device_id, "controller disconnected");
    result
}

/// 已经配对过：校验控制端 `Auth` 里的 MAC，回 `AuthOk`。
async fn authenticate(peer: &Peer, key: &[u8], mac: &str, out: &mpsc::Sender<Msg>) -> bool {
    if !crypto::mac_eq(&crypto::auth_mac(key, "c", &peer.transcript), mac) {
        tracing::info!(target: "fira_connect", peer = %peer.device_id, "control authentication failed");
        deny(out, DenyReason::AuthFailed).await;
        return false;
    }
    let reply = Msg::AuthOk {
        mac: crypto::auth_mac(key, "s", &peer.transcript),
    };
    out.send(reply).await.is_ok()
}

/// 配对进行中（被控端这一半）的临时材料。
struct Pairing {
    /// 界面上显示的 6 位配对码。
    code: String,
    /// 本机的临时 X25519 密钥。
    eph: Ephemeral,
    /// 控制端的临时公钥（`PairStart`）。
    client_public: String,
    /// 本机的临时公钥（`PairChallenge`）。
    server_public: String,
}

/// 没配对过：被控端显示 6 位配对码，用户把它输进控制端后两边各自存下长期密钥。
async fn pair(
    core: &FiraCore,
    peer: &Peer,
    public_key: String,
    incoming: &mut mpsc::Receiver<Result<Msg>>,
    out: &mpsc::Sender<Msg>,
) -> Result<bool> {
    let hub = &core.connect;
    if !hub.allow_pair_attempt() {
        deny(out, DenyReason::RateLimited).await;
        return Ok(false);
    }
    let eph = Ephemeral::generate()?;
    let server_public = eph.public_hex.clone();
    let code = crypto::pairing_code()?;
    if out
        .send(Msg::PairChallenge {
            public_key: server_public.clone(),
        })
        .await
        .is_err()
    {
        return Ok(false);
    }
    hub.emit(ConnectEvent::PairingCode {
        peer_id: peer.device_id.clone(),
        peer_name: peer.name.clone(),
        code: code.clone(),
    });
    let pairing = Pairing {
        code,
        eph,
        client_public: public_key,
        server_public,
    };
    let outcome = confirm_pairing(core, peer, pairing, incoming, out).await;
    // 只要配对码已经显示出去过，就一定要告诉界面收起来（成功或失败）。
    hub.emit(ConnectEvent::PairingFinished {
        peer_id: peer.device_id.clone(),
        peer_name: peer.name.clone(),
        success: matches!(outcome, Ok(true)),
    });
    outcome
}

async fn confirm_pairing(
    core: &FiraCore,
    peer: &Peer,
    pairing: Pairing,
    incoming: &mut mpsc::Receiver<Result<Msg>>,
    out: &mpsc::Sender<Msg>,
) -> Result<bool> {
    let Pairing {
        code,
        eph,
        client_public,
        server_public,
    } = pairing;
    let Msg::PairConfirm { mac } = expect(incoming, PAIR_TIMEOUT).await? else {
        deny(out, DenyReason::Protocol).await;
        return Ok(false);
    };
    let shared = eph.agree(&client_public)?;
    let pair_key = crypto::pair_key(
        &shared,
        &code,
        &peer.transcript,
        &client_public,
        &server_public,
    );
    if !crypto::mac_eq(&crypto::pair_confirm(&pair_key, "c"), &mac) {
        deny(out, DenyReason::WrongCode).await;
        return Ok(false);
    }
    if out
        .send(Msg::PairOk {
            mac: crypto::pair_confirm(&pair_key, "s"),
        })
        .await
        .is_err()
    {
        return Ok(false);
    }
    core.connect.peers().save(
        PairedPeer {
            device_id: peer.device_id.clone(),
            name: peer.name.clone(),
            platform: peer.platform.clone(),
            paired_at_ms: super::peers::paired_at_now_ms(),
        },
        &crypto::long_term_key(&pair_key),
    )?;
    tracing::info!(target: "fira_connect", peer = %peer.device_id, "paired");
    Ok(true)
}

/// 已认证：处理请求，并把状态推给订阅过的控制端。
async fn control(
    core: &FiraCore,
    peer: &Peer,
    incoming: &mut mpsc::Receiver<Result<Msg>>,
    out: &mpsc::Sender<Msg>,
) -> Result<()> {
    let hub = &core.connect;
    let mut states = hub.subscribe_local_state();
    let mut subscribed = false;
    let started = tokio::time::Instant::now() + CONTROL_CHECK;
    let mut check = tokio::time::interval_at(started, CONTROL_CHECK);
    loop {
        tokio::select! {
            next = incoming.recv() => {
                let Some(msg) = next else { return Ok(()) };
                let Msg::Request { id, req } = msg? else {
                    // 认证之后只接受 Request（控制端不会主动发别的）。
                    return Err(FiraError::invalid("unexpected control message"));
                };
                if matches!(req, Request::Subscribe) {
                    // 先把当前快照标成已读，免得刚订阅就推一条和 GetState 重复的旧状态。
                    subscribed = true;
                    let _ = states.borrow_and_update();
                }
                let reply = handle_request(core, req).await;
                respond(out, id, reply).await?;
            }
            changed = states.changed(), if subscribed => {
                if changed.is_err() {
                    return Ok(());
                }
                let state = states.borrow_and_update().clone();
                if out.send(Msg::Event { state }).await.is_err() {
                    return Ok(());
                }
            }
            _ = check.tick() => {
                if !hub.allow_control() {
                    tracing::info!(target: "fira_connect", peer = %peer.device_id, "control revoked, closing");
                    deny(out, DenyReason::NotAccepting).await;
                    return Ok(());
                }
            }
        }
    }
}

async fn respond(out: &mpsc::Sender<Msg>, id: u64, reply: Result<Reply>) -> Result<()> {
    let msg = match reply {
        Ok(result) => Msg::Response {
            id,
            result: Some(result),
            error: None,
        },
        Err(e) => Msg::Response {
            id,
            result: None,
            error: Some(e.message),
        },
    };
    out.send(msg)
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "connection closed"))
}

async fn handle_request(core: &FiraCore, req: Request) -> Result<Reply> {
    let hub = &core.connect;
    match req {
        Request::GetState => Ok(Reply::State {
            state: hub.local_state(),
        }),
        Request::Subscribe => Ok(Reply::Ok),
        Request::Control { action } => {
            apply_control(core, action)?;
            Ok(Reply::Ok)
        }
        Request::SetQueue {
            items,
            start,
            position_ms,
            play,
        } => set_queue(core, &items, start, position_ms, play).await,
        Request::GetQueue { offset, limit } => {
            let items = hub.local_queue_page(offset, limit);
            Ok(Reply::Queue { items })
        }
    }
}

/// 控制端推过来的队列：按「同一媒体源 → 自己的片库 → 控制端的局域网流」逐条解析，
/// 交给本机 Flutter 播放器（通过待执行命令队列）。
async fn set_queue(
    core: &FiraCore,
    items: &[super::MediaRef],
    start: u32,
    position_ms: u64,
    play: bool,
) -> Result<Reply> {
    if items.is_empty() {
        return Err(FiraError::invalid("queue must not be empty"));
    }
    let (targets, start, report) = media::resolve_queue(core, items, start).await?;
    if targets.is_empty() {
        return Ok(Reply::Queued { report });
    }
    core.connect.set_local_queue(items.to_vec());
    core.connect.enqueue_command(LocalCommand::PlayQueue {
        items: targets,
        start: u32::try_from(start).unwrap_or(u32::MAX),
        position_ms,
        play,
    });
    Ok(Reply::Queued { report })
}

fn apply_control(core: &FiraCore, action: Control) -> Result<()> {
    let command = match action {
        Control::Play => LocalCommand::Play,
        Control::Pause => LocalCommand::Pause,
        Control::Toggle => LocalCommand::Toggle,
        Control::Stop => LocalCommand::Stop,
        Control::Next => LocalCommand::Next,
        Control::Previous => LocalCommand::Previous,
        Control::Seek { position_ms } => LocalCommand::Seek { position_ms },
        Control::SeekRelative { delta_ms } => LocalCommand::SeekRelative {
            delta_ms: delta_ms.clamp(-86_400_000, 86_400_000),
        },
        Control::Volume { volume } => LocalCommand::Volume {
            volume: volume.clamp(0.0, 1.0),
        },
        Control::ToggleMute => LocalCommand::ToggleMute,
        Control::ToggleFullscreen => LocalCommand::ToggleFullscreen,
        Control::CycleAudio => LocalCommand::CycleAudio,
        Control::CycleSubtitle => LocalCommand::CycleSubtitle,
        Control::SetSpeed { speed } => LocalCommand::SetSpeed {
            speed: speed.clamp(0.25, 4.0),
        },
        Control::DpadUp => LocalCommand::DpadUp,
        Control::DpadDown => LocalCommand::DpadDown,
        Control::DpadLeft => LocalCommand::DpadLeft,
        Control::DpadRight => LocalCommand::DpadRight,
        Control::DpadSelect => LocalCommand::DpadSelect,
        Control::Back => LocalCommand::Back,
        Control::Menu => LocalCommand::Menu,
        Control::SendText { text } => {
            let trimmed: String = text.trim().chars().take(256).collect();
            LocalCommand::SendText { text: trimmed }
        }
    };
    core.connect.enqueue_command(command);
    Ok(())
}
