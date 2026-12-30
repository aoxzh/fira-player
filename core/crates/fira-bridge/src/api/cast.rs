// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! DLNA / Chromecast casting and local DLNA DMR receiver FRB APIs.

use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 本机 DLNA MediaRenderer 接收端状态 DTO。
#[derive(Debug, Clone)]
pub struct DlnaReceiverStatusDto {
    pub running: bool,
    pub friendly_name: String,
    pub port: u16,
    pub location_url: Option<String>,
    pub udn: String,
}


/// 可投放设备 DTO。
#[derive(Debug, Clone)]
pub struct CastDeviceDto {
    pub id: String,
    pub name: String,
    pub model: Option<String>,
    pub kind: String,
    pub host: String,
    pub port: u16,
    pub location_url: Option<String>,
}


/// 投放会话状态 DTO。
#[derive(Debug, Clone)]
pub struct CastPlaybackStateDto {
    pub device_id: String,
    pub device_name: String,
    pub kind: String,
    pub is_playing: bool,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub item_id: Option<i64>,
    pub item_uid: String,
    pub title: String,
    pub subtitle: String,
}


/// 启动本机 DLNA MediaRenderer 接收端。
#[frb]
pub fn dlna_receiver_start(
    friendly_name: String,
) -> std::result::Result<DlnaReceiverStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.dlna_receiver_start(friendly_name))
        .map_err(|e| e.to_string())?;
    Ok(DlnaReceiverStatusDto {
        running: s.running,
        friendly_name: s.friendly_name,
        port: s.port,
        location_url: s.location_url,
        udn: s.udn,
    })
}


/// 停止本机 DLNA MediaRenderer 接收端。
#[frb]
pub fn dlna_receiver_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.dlna_receiver_stop())
        .map_err(|e| e.to_string())
}


/// 查询本机 DLNA MediaRenderer 接收端状态。
#[frb]
pub fn dlna_receiver_status() -> std::result::Result<DlnaReceiverStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st.runtime.block_on(st.core.dlna_receiver_status());
    Ok(DlnaReceiverStatusDto {
        running: s.running,
        friendly_name: s.friendly_name,
        port: s.port,
        location_url: s.location_url,
        udn: s.udn,
    })
}


/// 扫描局域网里的 Chromecast 与 DLNA 设备。
#[frb]
pub fn cast_discover(timeout_ms: u32) -> std::result::Result<Vec<CastDeviceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.cast_discover(timeout_ms))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_cast_device_dto).collect())
}


/// 把片库条目投放到 Chromecast / DLNA 设备。
#[frb]
pub fn cast_play(
    device: CastDeviceDto,
    item_id: i64,
    position_ms: u64,
) -> std::result::Result<CastPlaybackStateDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let device = from_cast_device_dto(device)?;
    let state = st
        .runtime
        .block_on(st.core.cast_play(device, MediaItemId(item_id), position_ms))
        .map_err(|e| e.to_string())?;
    Ok(to_cast_state_dto(state))
}


/// 暂停当前投放。
#[frb]
pub fn cast_pause() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_pause())
        .map_err(|e| e.to_string())
}


/// 恢复当前投放。
#[frb]
pub fn cast_resume() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_resume())
        .map_err(|e| e.to_string())
}


/// 投放进度跳转（毫秒）。
#[frb]
pub fn cast_seek(position_ms: u64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_seek(position_ms))
        .map_err(|e| e.to_string())
}


/// 设置投放设备音量（0..=1）。
#[frb]
pub fn cast_set_volume(volume: f32) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_set_volume(volume))
        .map_err(|e| e.to_string())
}


/// 停止投放。
#[frb]
pub fn cast_stop() -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.cast_stop())
        .map_err(|e| e.to_string())
}


/// 查询当前投放状态（无投放返回 None）。
#[frb]
pub fn cast_status() -> std::result::Result<Option<CastPlaybackStateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.cast_status())
        .map_err(|e| e.to_string())?;
    Ok(status.map(to_cast_state_dto))
}


fn cast_kind_str(kind: fira_core::cast::CastKind) -> String {
    match kind {
        fira_core::cast::CastKind::Chromecast => "chromecast",
        fira_core::cast::CastKind::Dlna => "dlna",
    }
    .to_string()
}


fn parse_cast_kind(kind: &str) -> std::result::Result<fira_core::cast::CastKind, String> {
    match kind {
        "chromecast" => Ok(fira_core::cast::CastKind::Chromecast),
        "dlna" => Ok(fira_core::cast::CastKind::Dlna),
        other => Err(format!("unsupported cast kind: {other}")),
    }
}


fn to_cast_device_dto(d: fira_core::cast::CastDevice) -> CastDeviceDto {
    CastDeviceDto {
        id: d.id,
        name: d.name,
        model: d.model,
        kind: cast_kind_str(d.kind),
        host: d.host,
        port: d.port,
        location_url: d.location_url,
    }
}


fn from_cast_device_dto(
    d: CastDeviceDto,
) -> std::result::Result<fira_core::cast::CastDevice, String> {
    Ok(fira_core::cast::CastDevice {
        id: d.id,
        name: d.name,
        model: d.model,
        kind: parse_cast_kind(&d.kind)?,
        host: d.host,
        port: d.port,
        location_url: d.location_url,
    })
}


fn to_cast_state_dto(s: fira_core::cast::CastPlaybackState) -> CastPlaybackStateDto {
    CastPlaybackStateDto {
        device_id: s.device_id,
        device_name: s.device_name,
        kind: cast_kind_str(s.kind),
        is_playing: s.is_playing,
        position_ms: s.position_ms,
        duration_ms: s.duration_ms,
        volume: s.volume,
        item_id: s.item_id,
        item_uid: s.item_uid,
        title: s.title,
        subtitle: s.subtitle,
    }
}

