// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 线上协议：TCP 上一行一个 JSON 对象（UTF-8，`\n` 结尾）。
//!
//! 同一个端口还提供局域网媒体流（HTTP/1.1 `GET /stream/<token>.<ext>`），服务端看第一个
//! 字节分流：`{` 是控制通道，其他按 HTTP 处理（见 `stream.rs`）。
//!
//! ```text
//! 控制端                              被控端
//! Hello{id,name,nonce} ─────────────▶
//!                     ◀───────────── Welcome{id,name,nonce,paired,accepting}
//! 已配对： Auth{mac_c} ─────────────▶
//!                     ◀───────────── AuthOk{mac_s}
//! 未配对： PairStart{pub_c} ────────▶   （被控端界面显示 6 位配对码）
//!                     ◀───────────── PairChallenge{pub_s}
//!          PairConfirm{mac_c} ──────▶   （用户在控制端输入配对码）
//!                     ◀───────────── PairOk{mac_s}
//! 之后： Request{id,req} ⇄ Response{id,...}；被控端主动推 Event{state}
//! ```

use fira_types::{FiraError, PlaybackTarget, Result};
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncWrite, AsyncWriteExt};

/// 协议版本。不兼容的修改 +1。
pub const PROTOCOL_VERSION: u32 = 1;
/// DNS-SD 服务类型。
pub const SERVICE_TYPE: &str = "_fira._tcp.local.";
/// 一行最多多大。
pub const MAX_LINE: usize = 8 * 1024 * 1024;

/// 本机或远端播放器阶段。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PlayerState {
    /// 空闲 / 未在播放。
    #[default]
    Idle,
    /// 正在播放。
    Playing,
    /// 已暂停。
    Paused,
    /// 正在缓冲。
    Buffering,
}

/// 正在播放的视频元数据（给远端遥控界面显示）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteMediaInfo {
    /// 跨设备条目 ID。
    #[serde(default)]
    pub uid: String,
    /// 标题。
    pub title: String,
    /// 副标题（年份 / 季集）。
    #[serde(default)]
    pub subtitle: Option<String>,
    /// 容器格式。
    #[serde(default)]
    pub container: String,
    /// 时长（毫秒）。
    #[serde(default)]
    pub duration_ms: u64,
}

/// 被控端 / 远端的播放状态快照。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RemoteState {
    /// 播放阶段。
    pub state: PlayerState,
    /// 当前视频（空闲时为空）。
    #[serde(default)]
    pub media: Option<RemoteMediaInfo>,
    /// 当前位置（毫秒）。
    pub position_ms: u64,
    /// 当前视频时长（毫秒）。
    pub duration_ms: u64,
    /// 音量（0..=1）。
    pub volume: f32,
    /// 当前队列序号（从 0 开始）。
    #[serde(default)]
    pub queue_index: u32,
    /// 当前队列长度。
    #[serde(default)]
    pub queue_len: u32,
}

impl Default for RemoteState {
    fn default() -> Self {
        Self {
            state: PlayerState::Idle,
            media: None,
            position_ms: 0,
            duration_ms: 0,
            volume: 1.0,
            queue_index: 0,
            queue_len: 0,
        }
    }
}

/// 控制端本地媒体源文件引用（用于被控端匹配同一媒体源）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileRef {
    /// 媒体源类型（`local` / `smb` / `webdav` / `jellyfin` ...）。
    pub kind: String,
    /// 媒体源地址列表（已去除凭据）。
    #[serde(default)]
    pub addresses: Vec<String>,
    /// 媒体源内相对路径。
    #[serde(default)]
    pub path: String,
}

/// 控制端发给被控端、要求其播放的单个视频描述。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaRef {
    /// 跨设备条目 ID。
    #[serde(default)]
    pub uid: String,
    /// 标题。
    pub title: String,
    /// 副标题。
    #[serde(default)]
    pub subtitle: Option<String>,
    /// 容器格式。
    #[serde(default)]
    pub container: String,
    /// 时长（毫秒）。
    #[serde(default)]
    pub duration_ms: u64,
    /// 控制端提供的局域网流地址（被控端直接打开播放）。
    #[serde(default)]
    pub stream_url: Option<String>,
    /// 本机媒体源文件引用（同一音源匹配）。
    #[serde(default)]
    pub files: Vec<FileRef>,
}

/// 队列解析报告。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct QueueReport {
    /// 队列条目总数。
    pub total: u32,
    /// 命中本机片库的条目数。
    pub library: u32,
    /// 命中同一媒体源的条目数。
    pub same_source: u32,
    /// 通过控制端局域网流播放的条目数。
    pub stream: u32,
    /// 无法播放而跳过的条目数。
    pub skipped: u32,
}

/// 线上消息。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Msg {
    /// 控制端开口第一句：自我介绍和本次会话的随机数。
    Hello {
        /// 控制端设备 ID。
        device_id: String,
        /// 界面显示的名字。
        name: String,
        /// 平台（`windows` / `android` / ...）。
        platform: String,
        /// 协议版本。
        version: u32,
        /// 控制端随机数（十六进制）。
        nonce: String,
    },
    /// 被控端的回答。
    Welcome {
        /// 被控端设备 ID。
        device_id: String,
        /// 被控端显示的名字。
        name: String,
        /// 被控端平台。
        platform: String,
        /// 协议版本。
        version: u32,
        /// 被控端随机数（十六进制）。
        nonce: String,
        /// 被控端是否认识这个控制端。
        paired: bool,
        /// 被控端是否允许被控制。
        accepting: bool,
    },
    /// 已配对过：控制端证明自己知道长期密钥。
    Auth {
        /// `auth_mac(key, "c", transcript)`。
        mac: String,
    },
    /// 认证通过：被控端也证明一次。
    AuthOk {
        /// `auth_mac(key, "s", transcript)`。
        mac: String,
    },
    /// 没配对过：控制端的临时 X25519 公钥。
    PairStart {
        /// 控制端临时公钥（十六进制）。
        public_key: String,
    },
    /// 被控端的临时公钥（同时界面上显示 6 位配对码）。
    PairChallenge {
        /// 被控端临时公钥（十六进制）。
        public_key: String,
    },
    /// 用户在控制端输入配对码后，证明两边算出的是同一个配对密钥。
    PairConfirm {
        /// `pair_confirm(pair_key, "c")`。
        mac: String,
    },
    /// 配对成功：双方各自保存派生出的长期密钥。
    PairOk {
        /// `pair_confirm(pair_key, "s")`。
        mac: String,
    },
    /// 拒绝（之后服务端关闭连接）。
    Denied {
        /// 拒绝的原因。
        reason: DenyReason,
    },
    /// 一条请求。
    Request {
        /// 控制端自己的序号（回复里原样带回）。
        id: u64,
        /// 请求内容。
        req: Request,
    },
    /// 请求的回复。
    Response {
        /// 对应请求的序号。
        id: u64,
        /// 成功时的结果。
        #[serde(default)]
        result: Option<Reply>,
        /// 失败时的说明。
        #[serde(default)]
        error: Option<String>,
    },
    /// 被控端主动推送的状态。
    Event {
        /// 最新的播放状态。
        state: RemoteState,
    },
}

/// 拒绝原因。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DenyReason {
    /// 对方关闭了“允许其他设备控制”。
    NotAccepting,
    /// 认证失败。
    AuthFailed,
    /// 配对码不对。
    WrongCode,
    /// 配对请求太频繁。
    RateLimited,
    /// 协议版本不兼容。
    Incompatible,
    /// 协议错误。
    Protocol,
}

/// 请求。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Request {
    /// 当前状态。
    GetState,
    /// 开始推送状态（Event）。
    Subscribe,
    /// 播放控制。
    Control {
        /// 交给被控端的动作。
        action: Control,
    },
    /// 把整个播放队列交给被控端。
    SetQueue {
        /// 队列条目。
        items: Vec<MediaRef>,
        /// 起始条目序号。
        start: u32,
        /// 起始位置（毫秒）。
        position_ms: u64,
        /// 是否立刻播放。
        play: bool,
    },
    /// 读取被控端当前队列的一页。
    GetQueue {
        /// 偏移。
        offset: u32,
        /// 最多返回多少条。
        limit: u32,
    },
}

/// 播放控制动作。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Control {
    /// 播放 / 继续。
    Play,
    /// 暂停。
    Pause,
    /// 播放中就暂停，否则开始播放。
    Toggle,
    /// 停止并回到空闲。
    Stop,
    /// 下一集。
    Next,
    /// 上一集。
    Previous,
    /// 跳转。
    Seek {
        /// 目标位置（毫秒）。
        position_ms: u64,
    },
    /// 相对快进 / 快退（正数快进，负数快退，毫秒）。
    SeekRelative {
        /// 相对偏移（毫秒）。
        delta_ms: i64,
    },
    /// 音量。
    Volume {
        /// 0..=1。
        volume: f32,
    },
    /// 静音开关。
    ToggleMute,
    /// 全屏开关。
    ToggleFullscreen,
    /// 切换下一条音轨。
    CycleAudio,
    /// 切换下一条字幕轨（含关闭）。
    CycleSubtitle,
    /// 设置播放倍速（0.25..=4.0）。
    SetSpeed {
        /// 倍速值。
        speed: f32,
    },
    /// 方向键：上。
    DpadUp,
    /// 方向键：下。
    DpadDown,
    /// 方向键：左。
    DpadLeft,
    /// 方向键：右。
    DpadRight,
    /// 方向键：确认 / OK。
    DpadSelect,
    /// 返回键。
    Back,
    /// 菜单 / 信息键。
    Menu,
    /// 远端文本输入（如搜索词或跳转时间 `12:30`）。
    SendText {
        /// 输入文本内容。
        text: String,
    },
}

/// 回复。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Reply {
    /// 完成了，没有返回值。
    Ok,
    /// 当前状态。
    State {
        /// 被控端的状态快照。
        state: RemoteState,
    },
    /// 队列已接收并解析。
    Queued {
        /// 解析报告。
        report: QueueReport,
    },
    /// 队列的一页。
    Queue {
        /// 队列条目。
        items: Vec<MediaRef>,
    },
}

/// 发给本机 Flutter 播放器的待执行命令（被控端收到远端请求后入队）。
#[derive(Debug, Clone, PartialEq)]
pub enum LocalCommand {
    /// 播放。
    Play,
    /// 暂停。
    Pause,
    /// 切换播放 / 暂停。
    Toggle,
    /// 停止播放。
    Stop,
    /// 下一集。
    Next,
    /// 上一集。
    Previous,
    /// 跳转。
    Seek {
        /// 目标位置（毫秒）。
        position_ms: u64,
    },
    /// 相对快进 / 快退（毫秒）。
    SeekRelative {
        /// 相对偏移（毫秒）。
        delta_ms: i64,
    },
    /// 音量。
    Volume {
        /// 0..=1。
        volume: f32,
    },
    /// 静音开关。
    ToggleMute,
    /// 全屏开关。
    ToggleFullscreen,
    /// 切换下一条音轨。
    CycleAudio,
    /// 切换下一条字幕轨。
    CycleSubtitle,
    /// 设置播放倍速。
    SetSpeed {
        /// 倍速（0.25..=4.0）。
        speed: f32,
    },
    /// 方向键：上。
    DpadUp,
    /// 方向键：下。
    DpadDown,
    /// 方向键：左。
    DpadLeft,
    /// 方向键：右。
    DpadRight,
    /// 方向键：确认 / OK。
    DpadSelect,
    /// 返回键。
    Back,
    /// 菜单 / 信息键。
    Menu,
    /// 远端文本输入。
    SendText {
        /// 输入文本内容。
        text: String,
    },
    /// 打开并播放远端推送的队列。
    PlayQueue {
        /// 已解析的播放目标列表。
        items: Vec<PlaybackTarget>,
        /// 起始条目序号。
        start: u32,
        /// 起始位置（毫秒）。
        position_ms: u64,
        /// 是否自动播放。
        play: bool,
    },
}

/// 写一条消息。
pub(crate) async fn write_msg<W: AsyncWrite + Unpin>(w: &mut W, msg: &Msg) -> Result<()> {
    let mut line =
        serde_json::to_vec(msg).map_err(|e| FiraError::internal(format!("encode: {e}")))?;
    line.push(b'\n');
    w.write_all(&line).await?;
    w.flush().await?;
    Ok(())
}

/// 读一条消息；对方关闭连接时返回 `None`。
pub(crate) async fn read_msg<R: AsyncBufRead + Unpin>(r: &mut R) -> Result<Option<Msg>> {
    let mut buf = Vec::new();
    loop {
        let chunk = r.fill_buf().await?;
        if chunk.is_empty() {
            return if buf.is_empty() {
                Ok(None)
            } else {
                Err(FiraError::invalid("connection closed mid-message"))
            };
        }
        if let Some(pos) = chunk.iter().position(|&b| b == b'\n') {
            buf.extend_from_slice(&chunk[..pos]);
            r.consume(pos + 1);
            break;
        }
        let n = chunk.len();
        buf.extend_from_slice(chunk);
        r.consume(n);
        if buf.len() > MAX_LINE {
            return Err(FiraError::invalid("message too large"));
        }
    }
    serde_json::from_slice(&buf)
        .map(Some)
        .map_err(|e| FiraError::invalid(format!("bad message: {e}")))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn messages_roundtrip_through_lines() {
        let msgs = vec![
            Msg::Hello {
                device_id: "a".into(),
                name: "客厅".into(),
                platform: "windows".into(),
                version: PROTOCOL_VERSION,
                nonce: "n".into(),
            },
            Msg::Request {
                id: 7,
                req: Request::Control {
                    action: Control::Seek { position_ms: 1234 },
                },
            },
            Msg::Request {
                id: 8,
                req: Request::SetQueue {
                    items: vec![MediaRef {
                        uid: "h:abc".into(),
                        title: "Dune".into(),
                        container: "mkv".into(),
                        ..Default::default()
                    }],
                    start: 0,
                    position_ms: 100,
                    play: true,
                },
            },
            Msg::Response {
                id: 7,
                result: Some(Reply::Ok),
                error: None,
            },
        ];
        let mut wire = Vec::new();
        for m in &msgs {
            write_msg(&mut wire, m).await.unwrap();
        }
        let mut reader = tokio::io::BufReader::new(&wire[..]);
        let mut n = 0;
        while let Some(m) = read_msg(&mut reader).await.unwrap() {
            assert_eq!(
                serde_json::to_string(&m).unwrap(),
                serde_json::to_string(&msgs[n]).unwrap()
            );
            n += 1;
        }
        assert_eq!(n, 4);
    }

    #[tokio::test]
    async fn extended_remote_controls_roundtrip_through_lines() {
        let msgs = vec![
            Msg::Request {
                id: 10,
                req: Request::Control {
                    action: Control::SeekRelative { delta_ms: -10_000 },
                },
            },
            Msg::Request {
                id: 11,
                req: Request::Control {
                    action: Control::SetSpeed { speed: 1.5 },
                },
            },
            Msg::Request {
                id: 12,
                req: Request::Control {
                    action: Control::ToggleFullscreen,
                },
            },
            Msg::Request {
                id: 13,
                req: Request::Control {
                    action: Control::ToggleMute,
                },
            },
            Msg::Request {
                id: 14,
                req: Request::Control {
                    action: Control::CycleAudio,
                },
            },
            Msg::Request {
                id: 15,
                req: Request::Control {
                    action: Control::CycleSubtitle,
                },
            },
            Msg::Request {
                id: 16,
                req: Request::Control {
                    action: Control::DpadUp,
                },
            },
            Msg::Request {
                id: 17,
                req: Request::Control {
                    action: Control::DpadSelect,
                },
            },
            Msg::Request {
                id: 18,
                req: Request::Control {
                    action: Control::Back,
                },
            },
            Msg::Request {
                id: 19,
                req: Request::Control {
                    action: Control::Menu,
                },
            },
            Msg::Request {
                id: 20,
                req: Request::Control {
                    action: Control::SendText {
                        text: "12:30".into(),
                    },
                },
            },
        ];
        let mut wire = Vec::new();
        for m in &msgs {
            write_msg(&mut wire, m).await.unwrap();
        }
        let mut reader = tokio::io::BufReader::new(&wire[..]);
        let mut n = 0;
        while let Some(m) = read_msg(&mut reader).await.unwrap() {
            assert_eq!(
                serde_json::to_string(&m).unwrap(),
                serde_json::to_string(&msgs[n]).unwrap()
            );
            n += 1;
        }
        assert_eq!(n, msgs.len());
    }
}
