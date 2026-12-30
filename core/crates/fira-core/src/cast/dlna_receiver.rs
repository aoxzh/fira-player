// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 本机 DLNA / UPnP MediaRenderer 接收端（复用自 Lekis CST-04）。
//!
//! 启用后在局域网广播自身为标准 `MediaRenderer:1`（`AVTransport:1` +
//! `RenderingControl:1` + `ConnectionManager:1`），手机或其他 DLNA 投屏 App
//! 可直接把视频流推送到本机 Fira Player 播放并双向同步进度与音量。

use crate::connect::protocol::{LocalCommand, PlayerState};
use crate::connect::ConnectHub;
use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::IntoResponse;
use axum::routing::{get, post};
use axum::Router;
use fira_types::{ErrorCode, FiraError, MediaItemId, PlaybackTarget, Result};
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::Arc;
use tokio::sync::{watch, Mutex};

const SSDP_ADDR: Ipv4Addr = Ipv4Addr::new(239, 255, 255, 250);
const SSDP_PORT: u16 = 1900;

/// 本机 DLNA 渲染器接收端的运行状态。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DlnaReceiverStatus {
    /// 是否正在运行。
    pub running: bool,
    /// 对外广播的友好名称。
    pub friendly_name: String,
    /// HTTP 监听端口（未启动时为 0）。
    pub port: u16,
    /// 局域网设备描述 XML 地址（如 `http://192.168.1.5:49152/device.xml`）。
    pub location_url: Option<String>,
    /// 设备 UDN（如 `uuid:fira-dmr-...`）。
    pub udn: String,
}

#[derive(Clone)]
struct ReceiverState {
    connect: Arc<ConnectHub>,
    udn: String,
    friendly_name: String,
    current_uri: Arc<Mutex<String>>,
    current_meta: Arc<Mutex<String>>,
    muted: Arc<Mutex<bool>>,
    pre_mute_volume: Arc<Mutex<f32>>,
}

pub(crate) struct RunningReceiver {
    status: DlnaReceiverStatus,
    shutdown: watch::Sender<bool>,
    tasks: Vec<tokio::task::JoinHandle<()>>,
}

impl RunningReceiver {
    pub(crate) fn status(&self) -> DlnaReceiverStatus {
        self.status.clone()
    }

    pub(crate) fn stop(self) {
        let _ = self.shutdown.send(true);
        for task in self.tasks {
            task.abort();
        }
    }
}

/// 启动本机 DLNA MediaRenderer HTTP/SOAP 服务与 SSDP 响应器。
pub(crate) async fn start(
    connect: Arc<ConnectHub>,
    friendly_name: String,
    enable_ssdp: bool,
) -> Result<RunningReceiver> {
    let name = {
        let trimmed = friendly_name.trim();
        if trimmed.is_empty() {
            "Fira Player".to_string()
        } else {
            trimmed.to_string()
        }
    };
    let udn = format!("uuid:fira-dmr-{}", connect.device_id());
    let listener = tokio::net::TcpListener::bind(("0.0.0.0", 0))
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("bind dlna receiver: {e}")))?;
    let port = listener
        .local_addr()
        .map_err(|e| FiraError::internal(format!("dlna receiver addr: {e}")))?
        .port();
    let local_ip = detect_lan_ipv4().unwrap_or(Ipv4Addr::LOCALHOST);
    let location_url = format!("http://{local_ip}:{port}/device.xml");

    let state = ReceiverState {
        connect,
        udn: udn.clone(),
        friendly_name: name.clone(),
        current_uri: Arc::new(Mutex::new(String::new())),
        current_meta: Arc::new(Mutex::new(String::new())),
        muted: Arc::new(Mutex::new(false)),
        pre_mute_volume: Arc::new(Mutex::new(1.0)),
    };

    let router = build_router(state);
    let (shutdown_tx, mut shutdown_rx) = watch::channel(false);

    let http_task = tokio::spawn(async move {
        let server = axum::serve(listener, router).with_graceful_shutdown(async move {
            let _ = shutdown_rx.changed().await;
        });
        if let Err(e) = server.await {
            tracing::debug!(target: "fira_core::dlna_receiver", error = %e, "dlna receiver http exited");
        }
    });

    let mut tasks = vec![http_task];
    if enable_ssdp {
        let ssdp_shutdown = shutdown_tx.subscribe();
        let ssdp_loc = location_url.clone();
        let ssdp_udn = udn.clone();
        tasks.push(tokio::spawn(async move {
            run_ssdp_responder(ssdp_loc, ssdp_udn, ssdp_shutdown).await;
        }));
    }

    let status = DlnaReceiverStatus {
        running: true,
        friendly_name: name,
        port,
        location_url: Some(location_url),
        udn,
    };
    tracing::info!(
        target: "fira_core::dlna_receiver",
        port,
        name = %status.friendly_name,
        "local DLNA MediaRenderer receiver started"
    );

    Ok(RunningReceiver {
        status,
        shutdown: shutdown_tx,
        tasks,
    })
}

fn build_router(state: ReceiverState) -> Router {
    Router::new()
        .route("/device.xml", get(handle_device_xml))
        .route("/scpd/avtransport.xml", get(handle_avtransport_scpd))
        .route(
            "/scpd/renderingcontrol.xml",
            get(handle_rendering_control_scpd),
        )
        .route(
            "/scpd/connectionmanager.xml",
            get(handle_connection_manager_scpd),
        )
        .route("/upnp/control/avtransport", post(handle_avtransport_soap))
        .route(
            "/upnp/control/renderingcontrol",
            post(handle_rendering_control_soap),
        )
        .route(
            "/upnp/control/connectionmanager",
            post(handle_connection_manager_soap),
        )
        .layer(DefaultBodyLimit::max(256 * 1024))
        .with_state(state)
}

async fn handle_device_xml(State(st): State<ReceiverState>) -> impl IntoResponse {
    let xml = format!(
        concat!(
            r#"<?xml version="1.0" encoding="utf-8"?>"#,
            r#"<root xmlns="urn:schemas-upnp-org:device-1-0">"#,
            r#"<specVersion><major>1</major><minor>0</minor></specVersion>"#,
            r#"<device>"#,
            r#"<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>"#,
            r#"<friendlyName>{name}</friendlyName>"#,
            r#"<manufacturer>Fira Player</manufacturer>"#,
            r#"<modelName>Fira Player Cinema Renderer</modelName>"#,
            r#"<modelNumber>1.0</modelNumber>"#,
            r#"<UDN>{udn}</UDN>"#,
            r#"<serviceList>"#,
            r#"<service>"#,
            r#"<serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>"#,
            r#"<serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>"#,
            r#"<SCPDURL>/scpd/avtransport.xml</SCPDURL>"#,
            r#"<controlURL>/upnp/control/avtransport</controlURL>"#,
            r#"<eventSubURL>/upnp/event/avtransport</eventSubURL>"#,
            r#"</service>"#,
            r#"<service>"#,
            r#"<serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>"#,
            r#"<serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>"#,
            r#"<SCPDURL>/scpd/renderingcontrol.xml</SCPDURL>"#,
            r#"<controlURL>/upnp/control/renderingcontrol</controlURL>"#,
            r#"<eventSubURL>/upnp/event/renderingcontrol</eventSubURL>"#,
            r#"</service>"#,
            r#"<service>"#,
            r#"<serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType>"#,
            r#"<serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId>"#,
            r#"<SCPDURL>/scpd/connectionmanager.xml</SCPDURL>"#,
            r#"<controlURL>/upnp/control/connectionmanager</controlURL>"#,
            r#"<eventSubURL>/upnp/event/connectionmanager</eventSubURL>"#,
            r#"</service>"#,
            r#"</serviceList>"#,
            r#"</device></root>"#
        ),
        name = xml_escape(&st.friendly_name),
        udn = xml_escape(&st.udn),
    );
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
        xml,
    )
}

async fn handle_avtransport_scpd() -> impl IntoResponse {
    const XML: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<scpd xmlns="urn:schemas-upnp-org:service-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <actionList>
    <action><name>SetAVTransportURI</name></action>
    <action><name>Play</name></action>
    <action><name>Pause</name></action>
    <action><name>Stop</name></action>
    <action><name>Seek</name></action>
    <action><name>GetTransportInfo</name></action>
    <action><name>GetPositionInfo</name></action>
    <action><name>GetMediaInfo</name></action>
  </actionList>
  <serviceStateTable/>
</scpd>"#;
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
        XML,
    )
}

async fn handle_rendering_control_scpd() -> impl IntoResponse {
    const XML: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<scpd xmlns="urn:schemas-upnp-org:service-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <actionList>
    <action><name>GetVolume</name></action>
    <action><name>SetVolume</name></action>
    <action><name>GetMute</name></action>
    <action><name>SetMute</name></action>
  </actionList>
  <serviceStateTable/>
</scpd>"#;
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
        XML,
    )
}

async fn handle_connection_manager_scpd() -> impl IntoResponse {
    const XML: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<scpd xmlns="urn:schemas-upnp-org:service-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <actionList>
    <action><name>GetProtocolInfo</name></action>
  </actionList>
  <serviceStateTable/>
</scpd>"#;
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
        XML,
    )
}

async fn handle_avtransport_soap(
    State(st): State<ReceiverState>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let action = soap_action(&headers);
    let body_str = String::from_utf8_lossy(&body);
    let svc = "urn:schemas-upnp-org:service:AVTransport:1";

    let inner = match action.as_str() {
        "SetAVTransportURI" => {
            let uri = xml_tag_text(&body_str, "CurrentURI").unwrap_or_default();
            let meta = xml_tag_text(&body_str, "CurrentURIMetaData").unwrap_or_default();
            match crate::ssrf::validate_outbound_url(
                &uri,
                crate::ssrf::OutboundUrlPolicy::DlnaReceiverUri,
            ) {
                Ok(validated) => {
                    let clean_uri = validated.to_string();
                    *st.current_uri.lock().await = clean_uri.clone();
                    *st.current_meta.lock().await = meta.clone();
                    let (title, subtitle, duration_ms) = parse_didl_summary(&meta, &clean_uri);
                    let container =
                        crate::connect::stream::extension_from_uri_or_container("", &clean_uri);
                    let target = PlaybackTarget {
                        item_id: MediaItemId(0),
                        item_uid: format!("dlna:{clean_uri}"),
                        title,
                        subtitle,
                        uri: clean_uri,
                        via_proxy: false,
                        container,
                        size_bytes: 0,
                        resume_position_ms: 0,
                        duration_ms,
                        dolby_vision_profile: None,
                        dolby_vision_compat_id: None,
                        external_subtitles: Vec::new(),
                    };
                    st.connect.enqueue_command(LocalCommand::PlayQueue {
                        items: vec![target],
                        start: 0,
                        position_ms: 0,
                        play: true,
                    });
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::dlna_receiver",
                        error = %err,
                        "rejected unsafe SetAVTransportURI target"
                    );
                    return (
                        StatusCode::BAD_REQUEST,
                        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
                        r#"<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns="urn:schemas-upnp-org:control-1-0"><errorCode>716</errorCode><errorDescription>Resource not allowed</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>"#.to_string(),
                    );
                }
            }
            String::new()
        }
        "Play" => {
            st.connect.enqueue_command(LocalCommand::Play);
            String::new()
        }
        "Pause" => {
            st.connect.enqueue_command(LocalCommand::Pause);
            String::new()
        }
        "Stop" => {
            st.connect.enqueue_command(LocalCommand::Stop);
            String::new()
        }
        "Seek" => {
            if let Some(target) = xml_tag_text(&body_str, "Target") {
                if let Some(ms) = parse_hms_ms(&target) {
                    st.connect
                        .enqueue_command(LocalCommand::Seek { position_ms: ms });
                }
            }
            String::new()
        }
        "GetTransportInfo" => {
            let snap = st.connect.local_state();
            let state = match snap.state {
                PlayerState::Playing => "PLAYING",
                PlayerState::Paused => "PAUSED_PLAYBACK",
                PlayerState::Buffering => "TRANSITIONING",
                PlayerState::Idle => "STOPPED",
            };
            format!(
                "<CurrentTransportState>{state}</CurrentTransportState>\
                 <CurrentTransportStatus>OK</CurrentTransportStatus>\
                 <CurrentSpeed>1</CurrentSpeed>"
            )
        }
        "GetPositionInfo" => {
            let snap = st.connect.local_state();
            let dur = format_hms_ms(snap.duration_ms);
            let pos = format_hms_ms(snap.position_ms);
            let uri = st.current_uri.lock().await.clone();
            let meta = st.current_meta.lock().await.clone();
            format!(
                "<Track>1</Track>\
                 <TrackDuration>{dur}</TrackDuration>\
                 <TrackMetaData>{}</TrackMetaData>\
                 <TrackURI>{}</TrackURI>\
                 <RelTime>{pos}</RelTime>\
                 <AbsTime>{pos}</AbsTime>\
                 <RelCount>2147483647</RelCount>\
                 <AbsCount>2147483647</AbsCount>",
                xml_escape(&meta),
                xml_escape(&uri),
            )
        }
        "GetMediaInfo" => {
            let snap = st.connect.local_state();
            let dur = format_hms_ms(snap.duration_ms);
            let uri = st.current_uri.lock().await.clone();
            let meta = st.current_meta.lock().await.clone();
            format!(
                "<NrTracks>1</NrTracks>\
                 <MediaDuration>{dur}</MediaDuration>\
                 <CurrentURI>{}</CurrentURI>\
                 <CurrentURIMetaData>{}</CurrentURIMetaData>\
                 <PlayMedium>NETWORK</PlayMedium>",
                xml_escape(&uri),
                xml_escape(&meta),
            )
        }
        _ => String::new(),
    };
    soap_ok(svc, &action, &inner)
}

async fn handle_rendering_control_soap(
    State(st): State<ReceiverState>,
    headers: HeaderMap,
    body: Bytes,
) -> impl IntoResponse {
    let action = soap_action(&headers);
    let body_str = String::from_utf8_lossy(&body);
    let svc = "urn:schemas-upnp-org:service:RenderingControl:1";

    let inner = match action.as_str() {
        "GetVolume" => {
            let vol = (st.connect.local_state().volume.clamp(0.0, 1.0) * 100.0).round() as u32;
            format!("<CurrentVolume>{vol}</CurrentVolume>")
        }
        "SetVolume" => {
            if let Some(raw) = xml_tag_text(&body_str, "DesiredVolume") {
                if let Ok(v) = raw.trim().parse::<u32>() {
                    let norm = (v.min(100) as f32) / 100.0;
                    *st.pre_mute_volume.lock().await = norm;
                    st.connect
                        .enqueue_command(LocalCommand::Volume { volume: norm });
                }
            }
            String::new()
        }
        "GetMute" => {
            let m = if *st.muted.lock().await { "1" } else { "0" };
            format!("<CurrentMute>{m}</CurrentMute>")
        }
        "SetMute" => {
            if let Some(raw) = xml_tag_text(&body_str, "DesiredMute") {
                let want_mute = raw.trim() == "1" || raw.trim().eq_ignore_ascii_case("true");
                let mut muted = st.muted.lock().await;
                if want_mute && !*muted {
                    *st.pre_mute_volume.lock().await = st.connect.local_state().volume;
                    st.connect
                        .enqueue_command(LocalCommand::Volume { volume: 0.0 });
                    *muted = true;
                } else if !want_mute && *muted {
                    let restore = *st.pre_mute_volume.lock().await;
                    st.connect
                        .enqueue_command(LocalCommand::Volume { volume: restore });
                    *muted = false;
                }
            }
            String::new()
        }
        _ => String::new(),
    };
    soap_ok(svc, &action, &inner)
}

async fn handle_connection_manager_soap(headers: HeaderMap) -> impl IntoResponse {
    let action = soap_action(&headers);
    let svc = "urn:schemas-upnp-org:service:ConnectionManager:1";
    let inner = if action == "GetProtocolInfo" {
        "<Source></Source><Sink>http-get:*:video/mp4:*,http-get:*:video/x-matroska:*,http-get:*:video/webm:*,http-get:*:video/MP2T:*,http-get:*:video/quicktime:*,http-get:*:application/x-mpegURL:*,http-get:*:audio/flac:*,http-get:*:audio/mpeg:*,http-get:*:*:*</Sink>"
    } else {
        ""
    };
    soap_ok(svc, &action, inner)
}

fn sanitize_soap_action_name(action: &str) -> &str {
    let trimmed = action.trim();
    if !trimmed.is_empty()
        && trimmed.len() <= 64
        && trimmed
            .bytes()
            .next()
            .is_some_and(|b| b.is_ascii_alphabetic() || b == b'_')
        && trimmed
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
    {
        trimmed
    } else {
        "Action"
    }
}

fn soap_ok(
    service: &str,
    action: &str,
    inner: &str,
) -> (StatusCode, [(header::HeaderName, &'static str); 1], String) {
    let act = sanitize_soap_action_name(action);
    let body = format!(
        concat!(
            r#"<?xml version="1.0" encoding="utf-8"?>"#,
            r#"<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" "#,
            r#"s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">"#,
            r#"<s:Body><u:{act}Response xmlns:u="{svc}">{inner}</u:{act}Response></s:Body></s:Envelope>"#
        ),
        act = act,
        svc = service,
        inner = inner,
    );
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "text/xml; charset=\"utf-8\"")],
        body,
    )
}

fn soap_action(headers: &HeaderMap) -> String {
    let raw = headers
        .get("soapaction")
        .and_then(|v| v.to_str().ok())
        .unwrap_or_default()
        .trim()
        .trim_matches('"');
    raw.rsplit_once('#').map_or(raw, |(_, a)| a).to_string()
}

fn parse_didl_summary(didl: &str, uri: &str) -> (String, Option<String>, u64) {
    let title = xml_tag_text(didl, "title")
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            uri.rsplit('/')
                .next()
                .filter(|s| !s.is_empty())
                .unwrap_or("DLNA Stream")
                .to_string()
        });
    let subtitle = xml_tag_text(didl, "creator")
        .or_else(|| xml_tag_text(didl, "artist"))
        .filter(|s| !s.is_empty())
        .or_else(|| Some("DLNA Cast".to_string()));
    let duration_ms = xml_attr_value(didl, "duration")
        .and_then(|s| parse_hms_ms(&s))
        .unwrap_or(0);
    (title, subtitle, duration_ms)
}

fn xml_tag_text(xml: &str, local: &str) -> Option<String> {
    let mut pos = 0usize;
    while let Some(open) = xml[pos..].find('<') {
        let start = pos + open + 1;
        let end = start + xml[start..].find('>')?;
        let tag = &xml[start..end];
        pos = end + 1;
        if tag.starts_with('/') || tag.starts_with('?') || tag.starts_with('!') {
            continue;
        }
        let name = tag
            .split_whitespace()
            .next()
            .unwrap_or("")
            .trim_end_matches('/');
        let bare = name.rsplit_once(':').map_or(name, |(_, b)| b);
        if bare.eq_ignore_ascii_case(local) {
            if tag.ends_with('/') {
                return Some(String::new());
            }
            let close = xml[pos..].find("</")?;
            return Some(xml_unescape(xml[pos..pos + close].trim()));
        }
    }
    None
}

fn xml_attr_value(xml: &str, attr: &str) -> Option<String> {
    let needle = format!("{attr}=\"");
    let start = xml.find(&needle)? + needle.len();
    let end = start + xml[start..].find('"')?;
    Some(xml[start..end].to_string())
}

fn parse_hms_ms(raw: &str) -> Option<u64> {
    let parts: Vec<&str> = raw.trim().split(':').collect();
    if parts.len() != 3 {
        return None;
    }
    let h: u64 = parts[0].parse().ok()?;
    let m: u64 = parts[1].parse().ok()?;
    let s: f64 = parts[2].parse().ok()?;
    if !s.is_finite() || s < 0.0 || s > 86_400.0 {
        return None;
    }
    let base_secs = h.checked_mul(3600)?.checked_add(m.checked_mul(60)?)?;
    let base_ms = base_secs.checked_mul(1000)?;
    let frac_ms = (s * 1000.0).round() as u64;
    base_ms.checked_add(frac_ms)
}

fn format_hms_ms(ms: u64) -> String {
    let total_secs = ms / 1000;
    let h = total_secs / 3600;
    let m = (total_secs % 3600) / 60;
    let s = total_secs % 60;
    format!("{h:02}:{m:02}:{s:02}")
}

fn xml_escape(raw: &str) -> String {
    raw.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
        .replace('\'', "&apos;")
}

fn xml_unescape(raw: &str) -> String {
    raw.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}

fn probe_default_route_ipv4() -> Option<Ipv4Addr> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("8.8.8.8:80").ok()?;
    match sock.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_loopback() => Some(ip),
        _ => None,
    }
}

fn detect_lan_ipv4() -> Option<Ipv4Addr> {
    let candidates = crate::cast::dlna_probe::enumerate_lan_ipv4_interfaces();
    let route_hint = probe_default_route_ipv4();
    crate::cast::dlna_probe::select_best_local_lan_ipv4(&candidates, route_hint).or(route_hint)
}

async fn run_ssdp_responder(
    location_url: String,
    udn: String,
    mut shutdown: watch::Receiver<bool>,
) {
    let std_sock = match bind_ssdp_socket() {
        Ok(s) => s,
        Err(e) => {
            tracing::debug!(target: "fira_core::dlna_receiver", error = %e, "SSDP multicast socket unavailable; HTTP renderer remains active");
            return;
        }
    };
    if std_sock.set_nonblocking(true).is_err() {
        return;
    }
    let Ok(sock) = tokio::net::UdpSocket::from_std(std_sock) else {
        return;
    };
    let multicast = SocketAddr::from((SSDP_ADDR, SSDP_PORT));
    let targets = [
        "upnp:rootdevice",
        "urn:schemas-upnp-org:device:MediaRenderer:1",
        "urn:schemas-upnp-org:service:AVTransport:1",
        "urn:schemas-upnp-org:service:RenderingControl:1",
    ];
    for nt in targets {
        let notify = format!(
            "NOTIFY * HTTP/1.1\r\n\
             HOST: 239.255.255.250:1900\r\n\
             CACHE-CONTROL: max-age=1800\r\n\
             LOCATION: {location_url}\r\n\
             NT: {nt}\r\n\
             NTS: ssdp:alive\r\n\
             SERVER: FiraPlayer/1.0 UPnP/1.1\r\n\
             USN: {udn}::{nt}\r\n\r\n"
        );
        let _ = sock.send_to(notify.as_bytes(), multicast).await;
    }

    let mut buf = [0u8; 4096];
    loop {
        tokio::select! {
            _ = shutdown.changed() => break,
            res = sock.recv_from(&mut buf) => {
                let Ok((n, from)) = res else { continue };
                let text = String::from_utf8_lossy(&buf[..n]);
                if !text.starts_with("M-SEARCH") {
                    continue;
                }
                let st = text
                    .lines()
                    .find_map(|line| {
                        let (k, v) = line.split_once(':')?;
                        k.trim().eq_ignore_ascii_case("st").then(|| v.trim())
                    })
                    .unwrap_or("");
                let matched = st.eq_ignore_ascii_case("ssdp:all")
                    || st.eq_ignore_ascii_case("upnp:rootdevice")
                    || st.eq_ignore_ascii_case("urn:schemas-upnp-org:device:MediaRenderer:1")
                    || st.eq_ignore_ascii_case("urn:schemas-upnp-org:service:AVTransport:1")
                    || st.eq_ignore_ascii_case("urn:schemas-upnp-org:service:RenderingControl:1");
                if !matched {
                    continue;
                }
                let reply_st = if st.eq_ignore_ascii_case("ssdp:all") {
                    "urn:schemas-upnp-org:device:MediaRenderer:1"
                } else {
                    st
                };
                let reply = format!(
                    "HTTP/1.1 200 OK\r\n\
                     CACHE-CONTROL: max-age=1800\r\n\
                     EXT:\r\n\
                     LOCATION: {location_url}\r\n\
                     SERVER: FiraPlayer/1.0 UPnP/1.1\r\n\
                     ST: {reply_st}\r\n\
                     USN: {udn}::{reply_st}\r\n\r\n"
                );
                let _ = sock.send_to(reply.as_bytes(), from).await;
            }
        }
    }
}

fn bind_ssdp_socket() -> std::io::Result<UdpSocket> {
    let socket = socket2::Socket::new(
        socket2::Domain::IPV4,
        socket2::Type::DGRAM,
        Some(socket2::Protocol::UDP),
    )?;
    socket.set_reuse_address(true)?;
    #[cfg(all(unix, not(target_os = "solaris"), not(target_os = "illumos")))]
    {
        let _ = socket.set_reuse_port(true);
    }
    let addr = SocketAddr::from((Ipv4Addr::UNSPECIFIED, SSDP_PORT));
    socket.bind(&addr.into())?;
    let sock: UdpSocket = socket.into();
    let _ = sock.join_multicast_v4(&SSDP_ADDR, &Ipv4Addr::UNSPECIFIED);
    Ok(sock)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use crate::connect::stream::StreamTokens;

    #[test]
    fn parses_didl_summary_and_hms_times() {
        assert_eq!(parse_hms_ms("00:03:45"), Some(225_000));
        assert_eq!(format_hms_ms(225_000), "00:03:45");
        let didl = r#"<DIDL-Lite><item><dc:title>Dune</dc:title><dc:creator>2021</dc:creator><res duration="02:35:00">http://192.168.1.2/dune.mkv</res></item></DIDL-Lite>"#;
        let (title, sub, dur) = parse_didl_summary(didl, "http://192.168.1.2/dune.mkv");
        assert_eq!(title, "Dune");
        assert_eq!(sub.as_deref(), Some("2021"));
        assert_eq!(dur, 9_300_000);

        // Overflowing timestamps and injected SOAPAction values must not panic or inject XML.
        assert_eq!(parse_hms_ms("99999999999999999:00:00"), None);
        assert_eq!(parse_hms_ms("00:00:NaN"), None);
        assert_eq!(
            sanitize_soap_action_name("SetAVTransportURI"),
            "SetAVTransportURI"
        );
        assert_eq!(sanitize_soap_action_name("Play><evil/>"), "Action");
        assert_eq!(sanitize_soap_action_name(""), "Action");
    }

    #[tokio::test]
    async fn soap_set_uri_enqueues_local_play_queue_command() {
        let dir = std::env::temp_dir().join(format!("fira_dlna_recv_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let hub = Arc::new(ConnectHub::new(
            &dir,
            None,
            "test-dev".into(),
            "windows".into(),
            Arc::new(StreamTokens::default()),
        ));
        let running = start(hub.clone(), "Living Room Fira".into(), false)
            .await
            .unwrap();
        let port = running.status().port;

        let client = reqwest::Client::new();
        let xml = client
            .get(format!("http://127.0.0.1:{port}/device.xml"))
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(xml.contains("Living Room Fira"));
        assert!(xml.contains("MediaRenderer:1"));

        let soap = r#"<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1"><InstanceID>0</InstanceID><CurrentURI>http://192.168.1.5:8080/movie.mp4</CurrentURI><CurrentURIMetaData>&lt;DIDL-Lite&gt;&lt;item&gt;&lt;dc:title&gt;Arrival&lt;/dc:title&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;</CurrentURIMetaData></u:SetAVTransportURI></s:Body></s:Envelope>"#;
        let resp = client
            .post(format!("http://127.0.0.1:{port}/upnp/control/avtransport"))
            .header(
                "SOAPACTION",
                "\"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI\"",
            )
            .body(soap)
            .send()
            .await
            .unwrap();
        assert!(resp.status().is_success());

        let cmds = hub.take_commands();
        assert_eq!(cmds.len(), 1);
        match &cmds[0] {
            LocalCommand::PlayQueue { items, .. } => {
                assert_eq!(items.len(), 1);
                assert_eq!(items[0].title, "Arrival");
                assert_eq!(items[0].uri, "http://192.168.1.5:8080/movie.mp4");
            }
            other => panic!("unexpected command: {other:?}"),
        }

        // SSRF vectors (loopback + cloud metadata) must be rejected with 400 and never enqueued.
        for evil_uri in [
            "http://127.0.0.1:49152/stream/secret",
            "http://169.254.169.254/latest/meta-data/",
        ] {
            let bad_soap = format!(
                r#"<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1"><InstanceID>0</InstanceID><CurrentURI>{evil_uri}</CurrentURI><CurrentURIMetaData></CurrentURIMetaData></u:SetAVTransportURI></s:Body></s:Envelope>"#
            );
            let resp = client
                .post(format!("http://127.0.0.1:{port}/upnp/control/avtransport"))
                .header(
                    "SOAPACTION",
                    "\"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI\"",
                )
                .body(bad_soap)
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), StatusCode::BAD_REQUEST);
        }
        assert!(hub.take_commands().is_empty());

        running.stop();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
