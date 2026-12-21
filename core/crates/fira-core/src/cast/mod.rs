// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体投放：Chromecast（Google Cast v2）与 DLNA / UPnP 电视、投影仪。
//!
//! 视频流通过本机局域网 HTTP Range 服务（[`connect::stream::LanStreamHub`]）提供：
//! - `http://<本机局域网 IP>:<端口>/stream/<令牌>.<扩展名>`
//! - `http://<本机局域网 IP>:<端口>/artwork/<令牌>`

pub mod chromecast;
pub mod dlna;
pub mod dlna_receiver;

pub use dlna_receiver::DlnaReceiverStatus;

use crate::connect::stream::{self, LanStreamHub, StreamEntry};
use crate::FiraCore;
use fira_types::{ErrorCode, FiraError, MediaItemId, MediaKind, Result};
use std::net::{IpAddr, SocketAddr, UdpSocket};
use std::path::PathBuf;
use std::time::{Duration, Instant};
use tokio::sync::Mutex;

/// 投放协议类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CastKind {
    /// Google Cast / Chromecast。
    Chromecast,
    /// DLNA / UPnP MediaRenderer（智能电视、投影仪、机顶盒）。
    Dlna,
}

/// 局域网里发现的一台可投放设备。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CastDevice {
    /// 稳定设备标识（Chromecast UUID / DLNA UDN）。
    pub id: String,
    /// 显示名称。
    pub name: String,
    /// 型号（可选）。
    pub model: Option<String>,
    /// 投放协议类型。
    pub kind: CastKind,
    /// 设备 IP 或主机名。
    pub host: String,
    /// 端口（Chromecast 默认 8009，DLNA 为设备描述 URL 端口）。
    pub port: u16,
    /// DLNA 设备描述 XML 地址（Chromecast 为 `None`）。
    pub location_url: Option<String>,
}

/// 投送到远端设备时的视频元数据。
#[derive(Debug, Clone)]
pub(crate) struct CastMediaItem {
    pub item_id: i64,
    pub stream_url: String,
    pub artwork_url: Option<String>,
    pub mime_type: String,
    pub title: String,
    pub subtitle: String,
    pub duration_ms: u64,
    pub start_position_ms: u64,
}

/// 当前投放会话的状态快照。
#[derive(Debug, Clone, PartialEq)]
pub struct CastPlaybackState {
    /// 目标设备 ID。
    pub device_id: String,
    /// 目标设备名。
    pub device_name: String,
    /// 协议类型。
    pub kind: CastKind,
    /// 是否正在播放。
    pub is_playing: bool,
    /// 当前播放进度（毫秒）。
    pub position_ms: u64,
    /// 视频总时长（毫秒）。
    pub duration_ms: u64,
    /// 目标设备音量（`0.0..=1.0`）。
    pub volume: f32,
    /// 正在投放的条目 ID。
    pub item_id: Option<i64>,
    /// 正在投放的条目跨设备 ID。
    pub item_uid: String,
    /// 标题。
    pub title: String,
    /// 副标题。
    pub subtitle: String,
}

#[allow(clippy::large_enum_variant)]
enum ActiveBackend {
    Chromecast(chromecast::CastSession),
    Dlna(dlna::DlnaSession),
}

struct ActiveCast {
    backend: ActiveBackend,
    state: CastPlaybackState,
}

/// 核心持有的投放管理器。
#[derive(Default)]
pub(crate) struct CastHub {
    active: Mutex<Option<ActiveCast>>,
    streams: LanStreamHub,
    dlna_receiver: Mutex<Option<dlna_receiver::RunningReceiver>>,
}

impl CastHub {
    pub(crate) fn new() -> Self {
        Self::default()
    }
}

/// 探测本机用来访问目标设备的最佳局域网 IP（通过 OS 路由表，不发送任何数据包）。
fn local_ip_for(remote_host: &str, remote_port: u16) -> Result<IpAddr> {
    let target: SocketAddr = format!("{remote_host}:{remote_port}")
        .parse()
        .or_else(|_| -> std::result::Result<SocketAddr, ()> {
            use std::net::ToSocketAddrs;
            (remote_host, remote_port)
                .to_socket_addrs()
                .ok()
                .and_then(|mut it| it.find(SocketAddr::is_ipv4))
                .ok_or(())
        })
        .map_err(|_| FiraError::invalid(format!("invalid cast host: {remote_host}")))?;
    let bind_addr = if target.is_ipv4() {
        "0.0.0.0:0"
    } else {
        "[::]:0"
    };
    let sock = UdpSocket::bind(bind_addr)
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("bind udp probe: {e}")))?;
    sock.connect(target)
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("route probe: {e}")))?;
    let local = sock
        .local_addr()
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("local addr: {e}")))?;
    Ok(local.ip())
}

/// 为指定条目准备局域网可访问的 HTTP 流地址和封面地址，并构造投放元数据。
async fn prepare_media_item(
    core: &FiraCore,
    hub: &CastHub,
    device: &CastDevice,
    item_id: MediaItemId,
    position_ms: u64,
) -> Result<(CastMediaItem, String)> {
    let port = hub.streams.ensure_started().await?;
    let ip = local_ip_for(&device.host, device.port)?;
    let mut detail = core.library().get_media_detail(item_id).await?;
    if detail.summary.kind == MediaKind::Series {
        let next = detail
            .episodes
            .iter()
            .find(|e| !e.is_watched)
            .or_else(|| detail.episodes.first())
            .cloned()
            .ok_or_else(|| FiraError::not_found("series has no playable episodes"))?;
        detail = core.library().get_media_detail(next.id).await?;
    }
    let effective_id = detail.summary.id;
    let target = core.resolve_playback(effective_id).await?;
    let ext = stream::extension_from_uri_or_container(&target.container, &target.uri);
    let content_type = stream::content_type_for_extension(&ext).to_string();
    let source = if target.via_proxy {
        stream::StreamSource::Loopback {
            url: target.uri.clone(),
        }
    } else if target.uri.starts_with("http://") || target.uri.starts_with("https://") {
        // 非回环代理的外部 URL：允许直接投放，由本机流服务转发会泄露凭据或不可控。
        // 这里仍可交给流服务代理转发（无凭据），但更安全的是拒绝未知来源。
        return Err(FiraError::unsupported(
            "casting external URLs is not supported",
        ));
    } else {
        let path = PathBuf::from(&target.uri);
        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        stream::StreamSource::File { path, size }
    };
    let artwork = detail
        .summary
        .poster_path
        .clone()
        .map(PathBuf::from)
        .filter(|p| p.is_file());
    let uid = target.item_uid.clone();
    let token = hub.streams.issue(StreamEntry {
        uid: uid.clone(),
        title: target.title.clone(),
        subtitle: target.subtitle.clone(),
        duration_ms: target.duration_ms,
        source,
        extension: ext.clone(),
        content_type: content_type.clone(),
        artwork: artwork.clone(),
        created_at: Instant::now(),
    })?;
    let host_part = match ip {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => format!("[{v6}]"),
    };
    let stream_url = format!("http://{host_part}:{port}/stream/{token}.{ext}");
    let artwork_url = artwork
        .as_ref()
        .map(|_| format!("http://{host_part}:{port}/artwork/{token}"));
    let subtitle = match (detail.summary.season_no, detail.summary.episode_no) {
        (Some(s), Some(e)) => format!("S{s:02}E{e:02}"),
        _ => detail
            .summary
            .year
            .map(|y| y.to_string())
            .unwrap_or_default(),
    };
    let item = CastMediaItem {
        item_id: effective_id.0,
        stream_url,
        artwork_url,
        mime_type: content_type,
        title: target.title,
        subtitle,
        duration_ms: target.duration_ms,
        start_position_ms: position_ms,
    };
    Ok((item, uid))
}

impl FiraCore {
    /// 扫描局域网里的 Chromecast 与 DLNA / UPnP 设备。
    pub async fn cast_discover(&self, timeout_ms: u32) -> Result<Vec<CastDevice>> {
        let timeout = Duration::from_millis(u64::from(timeout_ms.clamp(500, 10_000)));
        let (cc_res, dlna_res) =
            tokio::join!(chromecast::discover(timeout), dlna::discover(timeout));
        let mut out = Vec::new();
        match cc_res {
            Ok(list) => out.extend(list),
            Err(e) => {
                tracing::debug!(target: "fira_cast", error = %e, "chromecast discovery failed")
            }
        }
        match dlna_res {
            Ok(list) => out.extend(list),
            Err(e) => {
                tracing::debug!(target: "fira_cast", error = %e, "dlna discovery failed")
            }
        }
        out.sort_by_key(|a| a.name.to_lowercase());
        out.dedup_by(|a, b| a.id == b.id && a.kind == b.kind);
        Ok(out)
    }

    /// 把指定片库条目投放到 Chromecast 或 DLNA 设备播放。
    pub async fn cast_play(
        &self,
        device: CastDevice,
        item_id: MediaItemId,
        position_ms: u64,
    ) -> Result<CastPlaybackState> {
        let (item, uid) =
            prepare_media_item(self, &self.cast, &device, item_id, position_ms).await?;

        // 先停掉之前的投放会话（若有）。
        {
            let mut guard = self.cast.active.lock().await;
            if let Some(mut old) = guard.take() {
                match &mut old.backend {
                    ActiveBackend::Chromecast(sess) => {
                        let _ = sess.stop().await;
                    }
                    ActiveBackend::Dlna(sess) => {
                        let _ = sess.stop().await;
                    }
                }
            }
        }

        let backend = match device.kind {
            CastKind::Chromecast => {
                let sess =
                    chromecast::CastSession::connect_and_load(&device.host, device.port, &item)
                        .await?;
                ActiveBackend::Chromecast(sess)
            }
            CastKind::Dlna => {
                let loc = device
                    .location_url
                    .as_deref()
                    .ok_or_else(|| FiraError::invalid("DLNA device is missing location URL"))?;
                let sess = dlna::DlnaSession::connect_and_load(loc, &item).await?;
                ActiveBackend::Dlna(sess)
            }
        };

        let state = CastPlaybackState {
            device_id: device.id,
            device_name: device.name,
            kind: device.kind,
            is_playing: true,
            position_ms: item.start_position_ms,
            duration_ms: item.duration_ms,
            volume: 0.8,
            item_id: Some(item.item_id),
            item_uid: uid,
            title: item.title,
            subtitle: item.subtitle,
        };
        let mut guard = self.cast.active.lock().await;
        *guard = Some(ActiveCast {
            backend,
            state: state.clone(),
        });
        Ok(state)
    }

    /// 暂停当前投放播放。
    pub async fn cast_pause(&self) -> Result<()> {
        let mut guard = self.cast.active.lock().await;
        let Some(active) = guard.as_mut() else {
            return Err(FiraError::not_found("no active cast session"));
        };
        match &mut active.backend {
            ActiveBackend::Chromecast(sess) => sess.pause().await?,
            ActiveBackend::Dlna(sess) => sess.pause().await?,
        }
        active.state.is_playing = false;
        Ok(())
    }

    /// 恢复当前投放播放。
    pub async fn cast_resume(&self) -> Result<()> {
        let mut guard = self.cast.active.lock().await;
        let Some(active) = guard.as_mut() else {
            return Err(FiraError::not_found("no active cast session"));
        };
        match &mut active.backend {
            ActiveBackend::Chromecast(sess) => sess.play().await?,
            ActiveBackend::Dlna(sess) => sess.play().await?,
        }
        active.state.is_playing = true;
        Ok(())
    }

    /// 投放进度跳转（毫秒）。
    pub async fn cast_seek(&self, position_ms: u64) -> Result<()> {
        let mut guard = self.cast.active.lock().await;
        let Some(active) = guard.as_mut() else {
            return Err(FiraError::not_found("no active cast session"));
        };
        match &mut active.backend {
            ActiveBackend::Chromecast(sess) => sess.seek(position_ms).await?,
            ActiveBackend::Dlna(sess) => sess.seek(position_ms).await?,
        }
        active.state.position_ms = position_ms;
        Ok(())
    }

    /// 设置投放设备音量（`0.0..=1.0`）。
    pub async fn cast_set_volume(&self, volume: f32) -> Result<()> {
        let v = volume.clamp(0.0, 1.0);
        let mut guard = self.cast.active.lock().await;
        let Some(active) = guard.as_mut() else {
            return Err(FiraError::not_found("no active cast session"));
        };
        match &mut active.backend {
            ActiveBackend::Chromecast(sess) => sess.set_volume(v).await?,
            ActiveBackend::Dlna(sess) => sess.set_volume(v).await?,
        }
        active.state.volume = v;
        Ok(())
    }

    /// 停止并断开当前投放会话。
    pub async fn cast_stop(&self) -> Result<()> {
        let mut guard = self.cast.active.lock().await;
        if let Some(mut active) = guard.take() {
            match &mut active.backend {
                ActiveBackend::Chromecast(sess) => {
                    let _ = sess.stop().await;
                }
                ActiveBackend::Dlna(sess) => {
                    let _ = sess.stop().await;
                }
            }
        }
        Ok(())
    }

    /// 获取当前投放会话的最新状态（刷新设备端播放进度与状态）。
    pub async fn cast_status(&self) -> Result<Option<CastPlaybackState>> {
        let mut guard = self.cast.active.lock().await;
        let Some(active) = guard.as_mut() else {
            return Ok(None);
        };
        match &mut active.backend {
            ActiveBackend::Chromecast(sess) => {
                if let Ok(Some((playing, pos_ms))) = sess.poll_status().await {
                    active.state.is_playing = playing;
                    active.state.position_ms = pos_ms;
                }
            }
            ActiveBackend::Dlna(sess) => {
                if let Ok((playing, pos_ms, dur_ms)) = sess.poll_status().await {
                    active.state.is_playing = playing;
                    active.state.position_ms = pos_ms;
                    if dur_ms > 0 {
                        active.state.duration_ms = dur_ms;
                    }
                }
                if let Ok(vol) = sess.get_volume().await {
                    active.state.volume = vol;
                }
            }
        }
        Ok(Some(active.state.clone()))
    }
}

impl FiraCore {
    /// 启动本机 DLNA / UPnP MediaRenderer 接收端。
    pub async fn dlna_receiver_start(&self, friendly_name: String) -> Result<DlnaReceiverStatus> {
        let mut guard = self.cast.dlna_receiver.lock().await;
        if let Some(prev) = guard.take() {
            prev.stop();
        }
        let running = dlna_receiver::start(self.connect.clone(), friendly_name, true).await?;
        let status = running.status();
        *guard = Some(running);
        Ok(status)
    }

    /// 停止本机 DLNA MediaRenderer 接收端。
    pub async fn dlna_receiver_stop(&self) -> Result<()> {
        let mut guard = self.cast.dlna_receiver.lock().await;
        if let Some(prev) = guard.take() {
            prev.stop();
        }
        Ok(())
    }

    /// 查询本机 DLNA MediaRenderer 接收端状态。
    pub async fn dlna_receiver_status(&self) -> DlnaReceiverStatus {
        let guard = self.cast.dlna_receiver.lock().await;
        if let Some(running) = guard.as_ref() {
            running.status()
        } else {
            DlnaReceiverStatus {
                running: false,
                friendly_name: self
                    .connect
                    .settings()
                    .map(|s| s.device_name)
                    .unwrap_or_else(|| "Fira Player".to_string()),
                port: 0,
                location_url: None,
                udn: format!("uuid:fira-dmr-{}", self.connect.device_id()),
            }
        }
    }
}
