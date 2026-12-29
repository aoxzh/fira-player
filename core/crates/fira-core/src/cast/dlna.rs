// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! DLNA / UPnP MediaRenderer 发现与推送控制（基于 `rupnp`）。
//!
//! 支持符合 UPnP AVTransport:1 与 RenderingControl:1 的局域网电视、投影仪与媒体播放器。

use super::{CastDevice, CastKind, CastMediaItem};
use fira_types::{ErrorCode, FiraError, Result};
use futures_util::TryStreamExt;
use rupnp::ssdp::{SearchTarget, URN};
use rupnp::{Device, Service};
use std::collections::HashMap;
use std::time::Duration;

const AV_TRANSPORT: URN = URN::service("schemas-upnp-org", "AVTransport", 1);
const AV_TRANSPORT_V2: URN = URN::service("schemas-upnp-org", "AVTransport", 2);
const RENDERING_CONTROL: URN = URN::service("schemas-upnp-org", "RenderingControl", 1);
const RENDERING_CONTROL_V2: URN = URN::service("schemas-upnp-org", "RenderingControl", 2);

fn find_av_transport(device: &Device) -> Option<Service> {
    device
        .find_service(&AV_TRANSPORT)
        .or_else(|| device.find_service(&AV_TRANSPORT_V2))
        .cloned()
}

fn find_rendering_control(device: &Device) -> Option<Service> {
    device
        .find_service(&RENDERING_CONTROL)
        .or_else(|| device.find_service(&RENDERING_CONTROL_V2))
        .cloned()
}

/// 发现局域网内支持 `AVTransport:1` 或 `AVTransport:2` 的 DLNA / UPnP 渲染设备。
pub async fn discover(timeout: Duration) -> Result<Vec<CastDevice>> {
    let target_v1 = SearchTarget::URN(AV_TRANSPORT);
    let target_v2 = SearchTarget::URN(AV_TRANSPORT_V2);
    let (res_v1, res_v2) = tokio::join!(
        rupnp::discover(&target_v1, timeout, None),
        rupnp::discover(&target_v2, timeout, None),
    );
    let mut found: HashMap<String, CastDevice> = HashMap::new();
    let mut any_ok = false;
    let mut last_err = None;
    for res in [res_v1, res_v2] {
        match res {
            Ok(devices) => {
                any_ok = true;
                let mut devices = std::pin::pin!(devices);
                while let Ok(Some(dev)) = devices.try_next().await {
                    if find_av_transport(&dev).is_none() {
                        continue;
                    }
                    let uri = dev.url();
                    let host = uri.host().unwrap_or_default().to_string();
                    if host.is_empty() {
                        continue;
                    }
                    let port = uri.port_u16().unwrap_or(80);
                    let id = dev.udn().to_string();
                    let name = dev.friendly_name().to_string();
                    let model = {
                        let m = dev.model_name().trim();
                        if m.is_empty() {
                            None
                        } else {
                            Some(m.to_string())
                        }
                    };
                    let location_url = Some(uri.to_string());
                    found.insert(
                        id.clone(),
                        CastDevice {
                            id,
                            name,
                            model,
                            kind: CastKind::Dlna,
                            host,
                            port,
                            location_url,
                        },
                    );
                }
            }
            Err(e) => {
                last_err = Some(e);
            }
        }
    }
    if !any_ok {
        if let Some(e) = last_err {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("upnp discover: {e}"),
            ));
        }
    }
    Ok(found.into_values().collect())
}

/// 一条 DLNA / UPnP 播放控制会话。
pub(crate) struct DlnaSession {
    device: Device,
    av_transport: Service,
    rendering_control: Option<Service>,
}

impl DlnaSession {
    /// 按设备描述 XML URL 连接渲染器，写入视频 URI + DIDL-Lite 元数据并立即起播。
    pub(crate) async fn connect_and_load(location_url: &str, item: &CastMediaItem) -> Result<Self> {
        let uri: rupnp::http::Uri = location_url
            .parse()
            .map_err(|e| FiraError::invalid(format!("invalid dlna url {location_url}: {e}")))?;
        let device = Device::from_url(uri)
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("dlna device xml: {e}")))?;
        let av_transport = find_av_transport(&device).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Unsupported,
                "DLNA device does not expose AVTransport:1 or AVTransport:2",
            )
        })?;
        let rendering_control = find_rendering_control(&device);

        let sess = Self {
            device,
            av_transport,
            rendering_control,
        };

        // 先停止旧的播放（部分设备不 Stop 直接 SetAVTransportURI 会拒绝）。
        let _ = sess.stop().await;

        let didl = build_didl_lite(item);
        let set_uri_args = format!(
            "<InstanceID>0</InstanceID>\
             <CurrentURI>{}</CurrentURI>\
             <CurrentURIMetaData>{}</CurrentURIMetaData>",
            xml_escape(&item.stream_url),
            xml_escape(&didl),
        );
        sess.av_action("SetAVTransportURI", &set_uri_args).await?;
        sess.play().await?;
        if item.start_position_ms > 0 {
            let _ = sess.seek(item.start_position_ms).await;
        }
        Ok(sess)
    }

    pub(crate) async fn play(&self) -> Result<()> {
        self.av_action("Play", "<InstanceID>0</InstanceID><Speed>1</Speed>")
            .await
            .map(|_| ())
    }

    pub(crate) async fn pause(&self) -> Result<()> {
        self.av_action("Pause", "<InstanceID>0</InstanceID>")
            .await
            .map(|_| ())
    }

    pub(crate) async fn stop(&self) -> Result<()> {
        self.av_action("Stop", "<InstanceID>0</InstanceID>")
            .await
            .map(|_| ())
    }

    pub(crate) async fn seek(&self, position_ms: u64) -> Result<()> {
        let target = format_dlna_time(position_ms);
        let args =
            format!("<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>{target}</Target>");
        self.av_action("Seek", &args).await.map(|_| ())
    }

    pub(crate) async fn set_volume(&self, volume: f32) -> Result<()> {
        let Some(rc) = &self.rendering_control else {
            return Err(FiraError::new(
                ErrorCode::Unsupported,
                "DLNA renderer does not support volume control",
            ));
        };
        let level = (volume.clamp(0.0, 1.0) * 100.0).round() as u32;
        let args = format!(
            "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>{level}</DesiredVolume>"
        );
        rc.action(self.device.url(), "SetVolume", &args)
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("dlna SetVolume: {e}")))?;
        Ok(())
    }

    pub(crate) async fn get_volume(&self) -> Result<f32> {
        let Some(rc) = &self.rendering_control else {
            return Ok(1.0);
        };
        let resp = rc
            .action(
                self.device.url(),
                "GetVolume",
                "<InstanceID>0</InstanceID><Channel>Master</Channel>",
            )
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("dlna GetVolume: {e}")))?;
        let vol = resp
            .get("CurrentVolume")
            .and_then(|s| s.trim().parse::<f32>().ok())
            .map(|v| (v / 100.0).clamp(0.0, 1.0))
            .unwrap_or(1.0);
        Ok(vol)
    }

    /// 轮询播放状态，返回 `(is_playing, position_ms, duration_ms)`。
    pub(crate) async fn poll_status(&self) -> Result<(bool, u64, u64)> {
        let transport = self
            .av_action("GetTransportInfo", "<InstanceID>0</InstanceID>")
            .await?;
        let is_playing = transport
            .get("CurrentTransportState")
            .is_some_and(|s| s == "PLAYING" || s == "TRANSITIONING");
        let pos_info = self
            .av_action("GetPositionInfo", "<InstanceID>0</InstanceID>")
            .await?;
        let pos_ms = pos_info
            .get("RelTime")
            .and_then(|s| parse_dlna_time(s))
            .unwrap_or(0);
        let dur_ms = pos_info
            .get("TrackDuration")
            .and_then(|s| parse_dlna_time(s))
            .unwrap_or(0);
        Ok((is_playing, pos_ms, dur_ms))
    }

    async fn av_action(&self, name: &str, args: &str) -> Result<HashMap<String, String>> {
        self.av_transport
            .action(self.device.url(), name, args)
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("dlna {name}: {e}")))
    }
}

/// 构造标准 DIDL-Lite 视频元数据 XML（供 DLNA 设备显示标题、副标题、封面、时长与可选外挂字幕）。
fn build_didl_lite(item: &CastMediaItem) -> String {
    let duration_attr = if item.duration_ms > 0 {
        format!(" duration=\"{}\"", format_dlna_time(item.duration_ms))
    } else {
        String::new()
    };
    let art_elem = match &item.artwork_url {
        Some(url) => format!("<upnp:albumArtURI>{}</upnp:albumArtURI>", xml_escape(url)),
        None => String::new(),
    };
    let creator = if item.subtitle.is_empty() {
        String::new()
    } else {
        format!("<dc:creator>{}</dc:creator>", xml_escape(&item.subtitle))
    };
    let mut subtitle_elems = String::new();
    let sec_ns = if let Some(first_sub) = item.subtitles.first() {
        let sub_type = if first_sub.format.eq_ignore_ascii_case("vtt") {
            "vtt"
        } else {
            "srt"
        };
        let escaped_sub_url = xml_escape(&first_sub.url);
        subtitle_elems.push_str(&format!(
            "<sec:CaptionInfoEx sec:type=\"{sub_type}\">{escaped_sub_url}</sec:CaptionInfoEx>"
        ));
        for sub in &item.subtitles {
            let sub_mime = if sub.mime_type.is_empty() {
                "text/srt"
            } else {
                sub.mime_type.as_str()
            };
            subtitle_elems.push_str(&format!(
                "<res protocolInfo=\"http-get:*:{}:*\">{}</res>",
                xml_escape(sub_mime),
                xml_escape(&sub.url)
            ));
        }
        " xmlns:sec=\"http://www.sec.co.kr/\""
    } else {
        ""
    };
    format!(
        "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" \
         xmlns:dc=\"http://purl.org/dc/elements/1.1/\" \
         xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\"{sec_ns}>\
         <item id=\"fira-{}\" parentID=\"0\" restricted=\"1\">\
         <dc:title>{}</dc:title>\
         {creator}\
         {art_elem}\
         <upnp:class>object.item.videoItem.movie</upnp:class>\
         <res protocolInfo=\"http-get:*:{}:DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\"{duration_attr}>{}</res>\
         {subtitle_elems}\
         </item></DIDL-Lite>",
        item.item_id,
        xml_escape(&item.title),
        xml_escape(&item.mime_type),
        xml_escape(&item.stream_url),
    )
}

fn format_dlna_time(ms: u64) -> String {
    let total_secs = ms / 1_000;
    let h = total_secs / 3_600;
    let m = (total_secs % 3_600) / 60;
    let s = total_secs % 60;
    format!("{h:02}:{m:02}:{s:02}")
}

fn parse_dlna_time(text: &str) -> Option<u64> {
    let mut parts = text.trim().split(':');
    let h: u64 = parts.next()?.parse().ok()?;
    let m: u64 = parts.next()?.parse().ok()?;
    let s_str = parts.next()?;
    let s: f64 = s_str.parse().ok()?;
    Some(((h * 3_600 + m * 60) * 1_000) + (s * 1_000.0) as u64)
}

fn xml_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for c in input.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            _ => out.push(c),
        }
    }
    out
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    fn sample() -> CastMediaItem {
        CastMediaItem {
            item_id: 42,
            stream_url: "http://192.168.1.5:5000/stream/abc.mkv".into(),
            artwork_url: None,
            mime_type: "video/x-matroska".into(),
            title: "Dune & <Part Two>".into(),
            subtitle: "S01E01".into(),
            duration_ms: 226_000,
            start_position_ms: 0,
            delivery_mode: "lan_relay",
            subtitles: Vec::new(),
        }
    }

    #[test]
    fn dlna_time_formats_and_parses() {
        assert_eq!(format_dlna_time(226_000), "00:03:46");
        assert_eq!(parse_dlna_time("00:03:46"), Some(226_000));
        assert_eq!(parse_dlna_time("01:02:03.500"), Some(3_723_500));
    }

    #[test]
    fn didl_lite_describes_a_video() {
        let didl = build_didl_lite(&sample());
        assert!(didl.contains("object.item.videoItem.movie"));
        assert!(didl.contains("video/x-matroska"));
        assert!(didl.contains("Dune &amp; &lt;Part Two&gt;"));
        assert!(didl.contains("duration=\"00:03:46\""));

        let mut with_sub = sample();
        with_sub.subtitles.push(super::super::CastSubtitleTrack {
            url: "http://192.168.1.5:5000/stream/sub.srt".into(),
            title: "Chinese".into(),
            language: Some("zh".into()),
            mime_type: "application/x-subrip".into(),
            format: "srt".into(),
        });
        let sub_didl = build_didl_lite(&with_sub);
        assert!(sub_didl.contains("xmlns:sec=\"http://www.sec.co.kr/\""));
        assert!(sub_didl.contains(
            "<sec:CaptionInfoEx sec:type=\"srt\">http://192.168.1.5:5000/stream/sub.srt</sec:CaptionInfoEx>"
        ));
        assert!(sub_didl.contains("application/x-subrip"));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn connect_and_load_supports_avtransport_v2_fallback() {
        use std::sync::{Arc, Mutex};
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let soap_actions: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
        let actions_clone = soap_actions.clone();

        let desc_xml = r#"<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <specVersion><major>1</major><minor>0</minor></specVersion>
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:2</deviceType>
    <friendlyName>AVTransport V2 TV</friendlyName>
    <manufacturer>FiraTest</manufacturer>
    <modelName>MockRendererV2</modelName>
    <UDN>uuid:avt2-test-renderer</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:2</serviceType>
        <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
        <controlURL>/upnp/control/AVTransport2</controlURL>
        <eventSubURL>/upnp/event/AVTransport2</eventSubURL>
        <SCPDURL>/upnp/scpd/AVTransport2.xml</SCPDURL>
      </service>
    </serviceList>
  </device>
</root>"#;

        let server = tokio::spawn(async move {
            for _ in 0..8 {
                let Ok((mut sock, _)) = listener.accept().await else {
                    break;
                };
                let mut buf = vec![0u8; 8192];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    continue;
                }
                let req = String::from_utf8_lossy(&buf[..n]).to_string();
                let first_line = req.lines().next().unwrap_or_default();
                if first_line.starts_with("GET /description.xml") {
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        desc_xml.len(),
                        desc_xml
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("POST /upnp/control/AVTransport2") {
                    for line in req.lines() {
                        if line.to_ascii_lowercase().starts_with("soapaction:") {
                            actions_clone.lock().unwrap().push(line.to_string());
                        }
                    }
                    let soap_resp = r#"<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><u:Response xmlns:u="urn:schemas-upnp-org:service:AVTransport:2"/></s:Body></s:Envelope>"#;
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        soap_resp.len(),
                        soap_resp
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                }
            }
        });

        let loc = format!("http://{addr}/description.xml");
        let sess = DlnaSession::connect_and_load(&loc, &sample())
            .await
            .expect("AVTransport:2 renderer must connect and load");
        assert_eq!(
            sess.av_transport.service_type().to_string(),
            "urn:schemas-upnp-org:service:AVTransport:2"
        );
        let actions = soap_actions.lock().unwrap().clone();
        assert!(actions
            .iter()
            .any(|a| a.contains("AVTransport:2#SetAVTransportURI")));
        assert!(actions.iter().any(|a| a.contains("AVTransport:2#Play")));
        server.abort();
    }

    #[test]
    fn didl_lite_includes_sec_caption_info_and_subtitle_res() {
        let mut item = sample();
        item.subtitles.push(super::super::CastSubtitleTrack {
            url: "http://192.168.1.5:5000/stream/sub.srt".into(),
            title: "English".into(),
            language: Some("en".into()),
            mime_type: "text/srt".into(),
            format: "srt".into(),
        });
        let xml = build_didl_lite(&item);
        assert!(xml.contains("xmlns:sec=\"http://www.sec.co.kr/\""));
        assert!(xml.contains("<sec:CaptionInfoEx sec:type=\"srt\">http://192.168.1.5:5000/stream/sub.srt</sec:CaptionInfoEx>"));
        assert!(xml.contains("http-get:*:text/srt:*"));
    }
}
