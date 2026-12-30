// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Connect remote device pairing, control, and queue FRB APIs.

use super::playback::{to_playback_target_dto, PlaybackTargetDto};
use crate::state;
use fira_core::FiraCore;
use fira_types::*;
use flutter_rust_bridge::frb;

/// Connect 设置 DTO。
#[derive(Debug, Clone)]
pub struct ConnectSettingsDto {
    pub device_id: String,
    pub device_name: String,
    pub allow_control: bool,
    pub port: u16,
    pub started: bool,
}


/// 局域网内的一台 Fira Player DTO。
#[derive(Debug, Clone)]
pub struct ConnectDeviceDto {
    pub device_id: String,
    pub name: String,
    pub platform: String,
    pub host: String,
    pub port: u16,
    pub paired: bool,
    pub connected: bool,
}


/// 远端正在播放的视频信息 DTO。
#[derive(Debug, Clone)]
pub struct RemoteMediaInfoDto {
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub duration_ms: u64,
}


/// 远端播放状态 DTO。
#[derive(Debug, Clone)]
pub struct RemoteStateDto {
    pub state: String,
    pub media: Option<RemoteMediaInfoDto>,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub queue_index: u32,
    pub queue_len: u32,
}


/// 媒体源文件引用 DTO。
#[derive(Debug, Clone)]
pub struct FileRefDto {
    pub kind: String,
    pub addresses: Vec<String>,
    pub path: String,
}


/// 远端队列条目 DTO。
#[derive(Debug, Clone)]
pub struct MediaRefDto {
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub duration_ms: u64,
    pub stream_url: Option<String>,
    pub files: Vec<FileRefDto>,
}


/// 队列解析报告 DTO。
#[derive(Debug, Clone)]
pub struct QueueReportDto {
    pub total: u32,
    pub library: u32,
    pub same_source: u32,
    pub stream: u32,
    pub skipped: u32,
}


/// Connect 事件 DTO（`kind` 决定哪些字段有值）。
#[derive(Debug, Clone)]
pub struct ConnectEventDto {
    pub kind: String,
    pub devices: Vec<ConnectDeviceDto>,
    pub peer_id: String,
    pub peer_name: String,
    pub code: String,
    pub success: bool,
    pub device_id: String,
    pub state: Option<RemoteStateDto>,
    pub reason: String,
    pub names: Vec<String>,
}


/// 被控端本机播放器上报的状态 DTO。
#[derive(Debug, Clone)]
pub struct ConnectPlaybackReportDto {
    pub state: String,
    pub uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub queue_index: u32,
    pub queue_len: u32,
    pub queue: Vec<MediaRefDto>,
}


/// 发给本机播放器的远端控制命令 DTO。
#[derive(Debug, Clone)]
pub struct LocalCommandDto {
    pub kind: String,
    pub position_ms: Option<u64>,
    pub volume: Option<f32>,
    pub targets: Vec<PlaybackTargetDto>,
    pub start: Option<u32>,
    pub play: Option<bool>,
}


/// 启动 Connect（监听控制通道 + mDNS 广播/浏览）。重复调用返回已有端口。
#[frb]
pub fn connect_start() -> std::result::Result<u16, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .connect_start(fira_core::connect::ConnectStartOptions::default()),
        )
        .map_err(|e| e.to_string())
}


/// 停止 Connect 并断开所有连接。
#[frb]
pub fn connect_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_stop())
        .map_err(|e| e.to_string())
}


/// 读取 Connect 设置。
#[frb]
pub fn connect_settings() -> std::result::Result<ConnectSettingsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let settings = st
        .runtime
        .block_on(st.core.connect_settings())
        .map_err(|e| e.to_string())?;
    Ok(to_connect_settings_dto(&st.core, settings))
}


/// 修改 Connect 设置。
#[frb]
pub fn connect_set_settings(
    device_name: String,
    allow_control: bool,
) -> std::result::Result<ConnectSettingsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .connect_set_settings(fira_core::connect::ConnectSettings {
                    device_name,
                    allow_control,
                }),
        )
        .map_err(|e| e.to_string())?;
    let settings = st
        .runtime
        .block_on(st.core.connect_settings())
        .map_err(|e| e.to_string())?;
    Ok(to_connect_settings_dto(&st.core, settings))
}


/// 当前局域网内（含手动添加）的设备列表。
#[frb]
pub fn connect_devices() -> std::result::Result<Vec<ConnectDeviceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_devices()
        .into_iter()
        .map(to_connect_device_dto)
        .collect())
}


/// 手动按 IP:端口添加设备。
#[frb]
pub fn connect_add_device(
    host: String,
    port: u16,
) -> std::result::Result<ConnectDeviceDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let device = st
        .runtime
        .block_on(st.core.connect_add_device(host, port))
        .map_err(|e| e.to_string())?;
    Ok(to_connect_device_dto(device))
}


/// 发起配对；返回 true 表示对方屏幕上会显示 6 位配对码，需要调用 `connect_pair_confirm`。
#[frb]
pub fn connect_pair(device_id: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    let start = st
        .runtime
        .block_on(st.core.connect_pair(device_id))
        .map_err(|e| e.to_string())?;
    Ok(matches!(start, fira_core::connect::PairStart::NeedsCode))
}


/// 用 6 位配对码完成配对。
#[frb]
pub fn connect_pair_confirm(device_id: String, code: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_pair_confirm(device_id, code))
        .map_err(|e| e.to_string())
}


/// 取消等待中的配对。
#[frb]
pub fn connect_pair_cancel(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_pair_cancel(device_id))
        .map_err(|e| e.to_string())
}


/// 忘记已配对设备。
#[frb]
pub fn connect_forget(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_forget(device_id))
        .map_err(|e| e.to_string())
}


/// 断开与指定设备的控制连接（保留配对）。
#[frb]
pub fn connect_disconnect(device_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.connect_disconnect(device_id))
        .map_err(|e| e.to_string())
}


/// 读取远端设备当前播放状态。
#[frb]
pub fn connect_remote_state(device_id: String) -> std::result::Result<RemoteStateDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let state = st
        .runtime
        .block_on(st.core.connect_remote_state(device_id))
        .map_err(|e| e.to_string())?;
    Ok(to_remote_state_dto(state))
}


/// 向远端设备发送播放控制动作。
#[frb]
pub fn connect_control(
    device_id: String,
    kind: String,
    position_ms: Option<u64>,
    volume: Option<f32>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let action = parse_control(&kind, position_ms, volume)?;
    st.runtime
        .block_on(st.core.connect_control(device_id, action))
        .map_err(|e| e.to_string())
}


/// 读取远端设备当前队列的一页。
#[frb]
pub fn connect_remote_queue(
    device_id: String,
    offset: u32,
    limit: u32,
) -> std::result::Result<Vec<MediaRefDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.connect_remote_queue(device_id, offset, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_ref_dto).collect())
}


/// 让远端设备播放指定片库条目。
#[frb]
pub fn connect_play_on(
    device_id: String,
    item_ids: Vec<i64>,
    start: u32,
    position_ms: u64,
    play: bool,
) -> std::result::Result<QueueReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let ids = item_ids.into_iter().map(MediaItemId).collect();
    let report = st
        .runtime
        .block_on(
            st.core
                .connect_play_on(device_id, ids, start, position_ms, play),
        )
        .map_err(|e| e.to_string())?;
    Ok(QueueReportDto {
        total: report.total,
        library: report.library,
        same_source: report.same_source,
        stream: report.stream,
        skipped: report.skipped,
    })
}


/// 被控端本机播放器上报当前播放状态与队列。
#[frb]
pub fn connect_report_state(report: ConnectPlaybackReportDto) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let state = parse_player_state(&report.state)?;
    let queue = report
        .queue
        .into_iter()
        .map(from_media_ref_dto)
        .collect::<std::result::Result<Vec<_>, _>>()?;
    st.core
        .connect_report_state(fira_core::connect::ConnectPlaybackReport {
            state,
            uid: report.uid,
            title: report.title,
            subtitle: report.subtitle,
            container: report.container,
            position_ms: report.position_ms,
            duration_ms: report.duration_ms,
            volume: report.volume,
            queue_index: report.queue_index,
            queue_len: report.queue_len,
            queue,
        });
    Ok(())
}


/// 取出并清空待处理的 Connect 事件。
#[frb]
pub fn connect_poll_events() -> std::result::Result<Vec<ConnectEventDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_poll_events()
        .into_iter()
        .map(to_connect_event_dto)
        .collect())
}


/// 取出并清空待执行的远端控制命令。
#[frb]
pub fn connect_poll_commands() -> std::result::Result<Vec<LocalCommandDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .connect_poll_commands()
        .into_iter()
        .map(to_local_command_dto)
        .collect())
}


fn player_state_str(state: fira_core::connect::PlayerState) -> String {
    match state {
        fira_core::connect::PlayerState::Idle => "idle",
        fira_core::connect::PlayerState::Playing => "playing",
        fira_core::connect::PlayerState::Paused => "paused",
        fira_core::connect::PlayerState::Buffering => "buffering",
    }
    .to_string()
}


fn parse_player_state(state: &str) -> std::result::Result<fira_core::connect::PlayerState, String> {
    match state {
        "idle" => Ok(fira_core::connect::PlayerState::Idle),
        "playing" => Ok(fira_core::connect::PlayerState::Playing),
        "paused" => Ok(fira_core::connect::PlayerState::Paused),
        "buffering" => Ok(fira_core::connect::PlayerState::Buffering),
        other => Err(format!("unknown player state: {other}")),
    }
}


fn to_connect_settings_dto(
    core: &FiraCore,
    s: fira_core::connect::ConnectSettings,
) -> ConnectSettingsDto {
    ConnectSettingsDto {
        device_id: core.connect_device_id(),
        device_name: s.device_name,
        allow_control: s.allow_control,
        port: core.connect_port(),
        started: core.connect_is_started(),
    }
}


fn to_connect_device_dto(d: fira_core::connect::ConnectDevice) -> ConnectDeviceDto {
    ConnectDeviceDto {
        device_id: d.device_id,
        name: d.name,
        platform: d.platform,
        host: d.host,
        port: d.port,
        paired: d.paired,
        connected: d.connected,
    }
}


fn to_remote_state_dto(s: fira_core::connect::RemoteState) -> RemoteStateDto {
    RemoteStateDto {
        state: player_state_str(s.state),
        media: s.media.map(|m| RemoteMediaInfoDto {
            uid: m.uid,
            title: m.title,
            subtitle: m.subtitle,
            container: m.container,
            duration_ms: m.duration_ms,
        }),
        position_ms: s.position_ms,
        duration_ms: s.duration_ms,
        volume: s.volume,
        queue_index: s.queue_index,
        queue_len: s.queue_len,
    }
}


fn to_media_ref_dto(m: fira_core::connect::MediaRef) -> MediaRefDto {
    MediaRefDto {
        uid: m.uid,
        title: m.title,
        subtitle: m.subtitle,
        container: m.container,
        duration_ms: m.duration_ms,
        stream_url: m.stream_url,
        files: m
            .files
            .into_iter()
            .map(|f| FileRefDto {
                kind: f.kind,
                addresses: f.addresses,
                path: f.path,
            })
            .collect(),
    }
}


fn from_media_ref_dto(m: MediaRefDto) -> std::result::Result<fira_core::connect::MediaRef, String> {
    Ok(fira_core::connect::MediaRef {
        uid: m.uid,
        title: m.title,
        subtitle: m.subtitle,
        container: m.container,
        duration_ms: m.duration_ms,
        stream_url: m.stream_url,
        files: m
            .files
            .into_iter()
            .map(|f| fira_core::connect::FileRef {
                kind: f.kind,
                addresses: f.addresses,
                path: f.path,
            })
            .collect(),
    })
}


fn parse_control(
    kind: &str,
    position_ms: Option<u64>,
    volume: Option<f32>,
) -> std::result::Result<fira_core::connect::Control, String> {
    use fira_core::connect::Control;
    if let Some(text) = kind.strip_prefix("text:") {
        return Ok(Control::SendText {
            text: text.to_string(),
        });
    }
    match kind {
        "play" => Ok(Control::Play),
        "pause" => Ok(Control::Pause),
        "toggle" => Ok(Control::Toggle),
        "stop" => Ok(Control::Stop),
        "next" => Ok(Control::Next),
        "previous" => Ok(Control::Previous),
        "seek" => Ok(Control::Seek {
            position_ms: position_ms.unwrap_or(0),
        }),
        "seek_forward" => {
            let ms = position_ms.unwrap_or(10_000).min(86_400_000);
            Ok(Control::SeekRelative {
                delta_ms: i64::try_from(ms).unwrap_or(10_000),
            })
        }
        "seek_backward" => {
            let ms = position_ms.unwrap_or(10_000).min(86_400_000);
            Ok(Control::SeekRelative {
                delta_ms: -i64::try_from(ms).unwrap_or(10_000),
            })
        }
        "seek_relative" => {
            let delta_ms = if let Some(sec) = volume {
                (f64::from(sec) * 1000.0).round() as i64
            } else {
                let ms = position_ms.unwrap_or(0).min(86_400_000);
                i64::try_from(ms).unwrap_or(0)
            };
            Ok(Control::SeekRelative {
                delta_ms: delta_ms.clamp(-86_400_000, 86_400_000),
            })
        }
        "volume" => Ok(Control::Volume {
            volume: volume.unwrap_or(1.0).clamp(0.0, 1.0),
        }),
        "toggle_mute" => Ok(Control::ToggleMute),
        "toggle_fullscreen" => Ok(Control::ToggleFullscreen),
        "cycle_audio" => Ok(Control::CycleAudio),
        "cycle_subtitle" => Ok(Control::CycleSubtitle),
        "set_speed" => Ok(Control::SetSpeed {
            speed: volume.unwrap_or(1.0).clamp(0.25, 4.0),
        }),
        "dpad_up" => Ok(Control::DpadUp),
        "dpad_down" => Ok(Control::DpadDown),
        "dpad_left" => Ok(Control::DpadLeft),
        "dpad_right" => Ok(Control::DpadRight),
        "dpad_select" => Ok(Control::DpadSelect),
        "back" => Ok(Control::Back),
        "menu" => Ok(Control::Menu),
        other => Err(format!("unsupported control action: {other}")),
    }
}


fn to_connect_event_dto(e: fira_core::connect::ConnectEvent) -> ConnectEventDto {
    use fira_core::connect::ConnectEvent as E;
    let mut dto = ConnectEventDto {
        kind: String::new(),
        devices: Vec::new(),
        peer_id: String::new(),
        peer_name: String::new(),
        code: String::new(),
        success: false,
        device_id: String::new(),
        state: None,
        reason: String::new(),
        names: Vec::new(),
    };
    match e {
        E::DevicesChanged { devices } => {
            dto.kind = "devices_changed".into();
            dto.devices = devices.into_iter().map(to_connect_device_dto).collect();
        }
        E::PairingCode {
            peer_id,
            peer_name,
            code,
        } => {
            dto.kind = "pairing_code".into();
            dto.peer_id = peer_id;
            dto.peer_name = peer_name;
            dto.code = code;
        }
        E::PairingFinished {
            peer_id,
            peer_name,
            success,
        } => {
            dto.kind = "pairing_finished".into();
            dto.peer_id = peer_id;
            dto.peer_name = peer_name;
            dto.success = success;
        }
        E::RemoteState { device_id, state } => {
            dto.kind = "remote_state".into();
            dto.device_id = device_id;
            dto.state = Some(to_remote_state_dto(state));
        }
        E::SessionClosed { device_id, reason } => {
            dto.kind = "session_closed".into();
            dto.device_id = device_id;
            dto.reason = reason;
        }
        E::ControllersChanged { names } => {
            dto.kind = "controllers_changed".into();
            dto.names = names;
        }
    }
    dto
}


fn to_local_command_dto(c: fira_core::connect::LocalCommand) -> LocalCommandDto {
    use fira_core::connect::LocalCommand as C;
    match c {
        C::Play => LocalCommandDto {
            kind: "play".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Pause => LocalCommandDto {
            kind: "pause".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Toggle => LocalCommandDto {
            kind: "toggle".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Stop => LocalCommandDto {
            kind: "stop".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Next => LocalCommandDto {
            kind: "next".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Previous => LocalCommandDto {
            kind: "previous".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Seek { position_ms } => LocalCommandDto {
            kind: "seek".into(),
            position_ms: Some(position_ms),
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::SeekRelative { delta_ms } => LocalCommandDto {
            kind: "seek_relative".into(),
            position_ms: Some(delta_ms.unsigned_abs()),
            volume: Some((delta_ms as f64 / 1000.0) as f32),
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Volume { volume } => LocalCommandDto {
            kind: "volume".into(),
            position_ms: None,
            volume: Some(volume),
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::ToggleMute => LocalCommandDto {
            kind: "toggle_mute".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::ToggleFullscreen => LocalCommandDto {
            kind: "toggle_fullscreen".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::CycleAudio => LocalCommandDto {
            kind: "cycle_audio".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::CycleSubtitle => LocalCommandDto {
            kind: "cycle_subtitle".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::SetSpeed { speed } => LocalCommandDto {
            kind: "set_speed".into(),
            position_ms: None,
            volume: Some(speed),
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadUp => LocalCommandDto {
            kind: "dpad_up".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadDown => LocalCommandDto {
            kind: "dpad_down".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadLeft => LocalCommandDto {
            kind: "dpad_left".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadRight => LocalCommandDto {
            kind: "dpad_right".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::DpadSelect => LocalCommandDto {
            kind: "dpad_select".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Back => LocalCommandDto {
            kind: "back".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::Menu => LocalCommandDto {
            kind: "menu".into(),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::SendText { text } => LocalCommandDto {
            kind: format!("text:{text}"),
            position_ms: None,
            volume: None,
            targets: Vec::new(),
            start: None,
            play: None,
        },
        C::PlayQueue {
            items,
            start,
            position_ms,
            play,
        } => LocalCommandDto {
            kind: "play_queue".into(),
            position_ms: Some(position_ms),
            volume: None,
            targets: items.into_iter().map(to_playback_target_dto).collect(),
            start: Some(start),
            play: Some(play),
        },
    }
}

