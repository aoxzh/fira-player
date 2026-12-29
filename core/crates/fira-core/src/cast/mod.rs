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
pub mod dlna_probe;
pub mod dlna_receiver;

pub use dlna_receiver::DlnaReceiverStatus;

use crate::connect::crypto;
use crate::connect::stream::{self, LanStreamHub, StreamEntry};
use crate::FiraCore;
use fira_types::{ErrorCode, FiraError, MediaItemId, MediaKind, Result};
use percent_encoding::percent_decode_str;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr, UdpSocket};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex as StdMutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::Mutex;

/// Zero-FRB `get_setting` query prefix for casting a direct HTTP(S) URL or unindexed local file.
pub const QUERY_CAST_DIRECT_PREFIX: &str = "__fira_query__:cast:direct:";

/// Zero-FRB `get_setting` query prefix for manually probing a private LAN DLNA renderer IP/URL.
pub const QUERY_CAST_PROBE_DLNA_PREFIX: &str = "__fira_query__:cast:probe_dlna:";

/// Zero-FRB `get_setting` query key returning the current [`CastPlaybackStateJson`] (including `delivery_mode`).
pub const QUERY_CAST_STATUS_KEY: &str = "__fira_query__:cast:status";

/// Returns `"direct"` when a cast stream passes through directly to the renderer,
/// or `"lan_relay"` when proxied through FirePlayer's local LAN HTTP stream hub.
pub fn delivery_mode_for_uid(uid: &str) -> &'static str {
    if uid.starts_with("direct-url:") {
        "direct"
    } else {
        "lan_relay"
    }
}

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

/// 投放时附带的可选外挂字幕轨（供 Chromecast `tracks[]` 与 DLNA `CaptionInfoEx`/`<res>` 使用）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct CastSubtitleTrack {
    pub url: String,
    pub title: String,
    pub language: Option<String>,
    pub mime_type: String,
    pub format: String,
}

/// 投放会话关联的本地令牌资源，用于在停止或切换投放时主动释放避免内存/文件句柄泄漏。
#[derive(Debug, Clone, Default)]
pub(crate) struct CastAllocatedTokens {
    pub proxy_uris: Vec<String>,
    pub lan_tokens: Vec<String>,
    pub header_proxy_tokens: Vec<String>,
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
    pub delivery_mode: &'static str,
    pub subtitles: Vec<CastSubtitleTrack>,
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
    /// 流媒体投送模式：`"direct"`（直连）或 `"lan_relay"`（局域网代理转发）。
    pub delivery_mode: Option<String>,
}

#[allow(clippy::large_enum_variant)]
enum ActiveBackend {
    Chromecast(chromecast::CastSession),
    Dlna(dlna::DlnaSession),
}

struct ActiveCast {
    backend: ActiveBackend,
    state: CastPlaybackState,
    allocated: CastAllocatedTokens,
}

#[derive(Debug, Clone)]
struct DirectProxyTarget {
    upstream_url: String,
    headers: Vec<(String, String)>,
    created_at: Instant,
}

/// Loopback-only HTTP header-injecting relay used when casting a direct HTTP(S) URL
/// that requires custom headers (`Referer`, `Cookie`, `User-Agent`, `Authorization`)
/// which DLNA renderers / Chromecast cannot attach natively.
#[derive(Default)]
struct DirectHeaderProxy {
    targets: Arc<StdMutex<HashMap<String, DirectProxyTarget>>>,
    port: Mutex<Option<u16>>,
}

impl DirectHeaderProxy {
    async fn ensure_started(&self) -> Result<u16> {
        let mut guard = self.port.lock().await;
        if let Some(port) = *guard {
            return Ok(port);
        }
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let port = listener.local_addr()?.port();
        let targets = self.targets.clone();
        tokio::spawn(async move {
            loop {
                match listener.accept().await {
                    Ok((stream, _)) => {
                        let targets = targets.clone();
                        tokio::spawn(async move {
                            serve_direct_header_proxy(stream, targets).await;
                        });
                    }
                    Err(e) => {
                        tracing::debug!(target: "fira_cast", error = %e, "direct header proxy accept failed");
                        tokio::time::sleep(Duration::from_millis(100)).await;
                    }
                }
            }
        });
        *guard = Some(port);
        Ok(port)
    }

    async fn register(
        &self,
        upstream_url: String,
        headers: Vec<(String, String)>,
    ) -> Result<String> {
        let port = self.ensure_started().await?;
        let token = crypto::random_hex(16)?;
        let mut map = self
            .targets
            .lock()
            .map_err(|_| FiraError::internal("direct header proxy map poisoned"))?;
        let now = Instant::now();
        map.retain(|_, e| now.duration_since(e.created_at) < stream::TOKEN_TTL);
        map.insert(
            token.clone(),
            DirectProxyTarget {
                upstream_url,
                headers,
                created_at: now,
            },
        );
        Ok(format!("http://127.0.0.1:{port}/direct/{token}"))
    }

    fn revoke(&self, token_or_url: &str) -> bool {
        let token = token_or_url
            .rsplit('/')
            .next()
            .unwrap_or(token_or_url)
            .trim();
        if token.is_empty() {
            return false;
        }
        self.targets
            .lock()
            .ok()
            .and_then(|mut map| map.remove(token))
            .is_some()
    }
}

fn is_loopback_host(raw_host: &str) -> bool {
    let host = raw_host
        .trim()
        .trim_start_matches('[')
        .trim_end_matches(']')
        .to_ascii_lowercase();
    if host == "localhost" || host.ends_with(".localhost") {
        return true;
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(v4) => v4.is_loopback(),
            IpAddr::V6(v6) => {
                v6.is_loopback() || v6.to_ipv4_mapped().is_some_and(|v4| v4.is_loopback())
            }
        };
    }
    false
}

fn direct_header_proxy_client() -> Result<&'static reqwest::Client> {
    static CLIENT: OnceLock<std::result::Result<reqwest::Client, String>> = OnceLock::new();
    CLIENT
        .get_or_init(|| {
            let redirect_policy = reqwest::redirect::Policy::custom(|attempt| {
                if attempt.previous().len() >= 5 {
                    return attempt.error("too many redirects");
                }
                let next_url = attempt.url();
                if validate_direct_http_url(next_url.as_str()).is_err() {
                    return attempt.error("redirect target blocked by SSRF policy");
                }
                if next_url.host_str().is_some_and(is_loopback_host) {
                    return attempt.error("redirect to loopback host is blocked");
                }
                attempt.follow()
            });
            reqwest::Client::builder()
                .redirect(redirect_policy)
                .connect_timeout(Duration::from_secs(10))
                .read_timeout(Duration::from_secs(30))
                .pool_max_idle_per_host(8)
                .tcp_nodelay(true)
                .build()
                .map_err(|e| e.to_string())
        })
        .as_ref()
        .map_err(|e| FiraError::internal(format!("build direct header proxy client: {e}")))
}

async fn serve_direct_header_proxy(
    mut stream: TcpStream,
    targets: Arc<StdMutex<HashMap<String, DirectProxyTarget>>>,
) {
    let mut buf = Vec::with_capacity(1024);
    let mut chunk = [0u8; 1024];
    let head_end = loop {
        match tokio::time::timeout(Duration::from_secs(10), stream.read(&mut chunk)).await {
            Ok(Ok(0)) | Err(_) | Ok(Err(_)) => return,
            Ok(Ok(n)) => {
                buf.extend_from_slice(&chunk[..n]);
                if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                    break pos + 4;
                }
                if buf.len() > 16 * 1024 {
                    return;
                }
            }
        }
    };
    let head_text = String::from_utf8_lossy(&buf[..head_end]);
    let mut lines = head_text.split("\r\n");
    let mut first = lines.next().unwrap_or_default().split_whitespace();
    let method = first.next().unwrap_or_default().to_string();
    let path = first.next().unwrap_or_default().to_string();
    if method != "GET" && method != "HEAD" {
        let _ = stream
            .write_all(b"HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            .await;
        return;
    }
    let mut range_hdr: Option<String> = None;
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            if k.trim().eq_ignore_ascii_case("range") {
                range_hdr = Some(v.trim().to_string());
            }
        }
    }
    let token = path
        .strip_prefix("/direct/")
        .map(|s| s.split(['?', '.']).next().unwrap_or_default())
        .unwrap_or_default();
    let target = targets
        .lock()
        .ok()
        .and_then(|m| m.get(token).cloned())
        .filter(|t| t.created_at.elapsed() < stream::TOKEN_TTL);
    let Some(target) = target else {
        let _ = stream
            .write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            .await;
        return;
    };

    let Ok(client) = direct_header_proxy_client() else {
        let _ = stream
            .write_all(
                b"HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            )
            .await;
        return;
    };
    let mut req = if method == "HEAD" {
        client.head(&target.upstream_url)
    } else {
        client.get(&target.upstream_url)
    };
    for (k, v) in &target.headers {
        req = req.header(k.as_str(), v.as_str());
    }
    if let Some(r) = &range_hdr {
        req = req.header("Range", r.as_str());
    }
    let mut resp = match req.send().await {
        Ok(r) => r,
        Err(_) => {
            let _ = stream
                .write_all(
                    b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                )
                .await;
            return;
        }
    };
    let status = resp.status();
    let mut out_head = format!(
        "HTTP/1.1 {} {}\r\nConnection: close\r\n",
        status.as_u16(),
        status.canonical_reason().unwrap_or("OK")
    );
    for name in [
        "content-type",
        "content-length",
        "content-range",
        "accept-ranges",
    ] {
        if let Some(v) = resp.headers().get(name).and_then(|v| v.to_str().ok()) {
            out_head.push_str(&format!("{name}: {v}\r\n"));
        }
    }
    out_head.push_str("\r\n");
    if stream.write_all(out_head.as_bytes()).await.is_err() || method == "HEAD" {
        return;
    }
    while let Ok(Some(bytes)) = resp.chunk().await {
        if stream.write_all(&bytes).await.is_err() {
            break;
        }
    }
}

/// 核心持有的投放管理器。
#[derive(Default)]
pub(crate) struct CastHub {
    active: Mutex<Option<ActiveCast>>,
    streams: LanStreamHub,
    header_proxy: DirectHeaderProxy,
    discovered: Mutex<HashMap<String, CastDevice>>,
    dlna_receiver: Mutex<Option<dlna_receiver::RunningReceiver>>,
}

impl CastHub {
    pub(crate) fn new() -> Self {
        Self::default()
    }
}

/// 探测本机用来访问目标设备的最佳局域网 IP（通过 OS 路由表，不发送任何数据包）。
fn local_ip_for(remote_host: &str, remote_port: u16) -> Result<IpAddr> {
    if let Ok(v4) = remote_host.trim().parse::<std::net::Ipv4Addr>() {
        if dlna_probe::is_private_lan_ipv4(v4) {
            if let Some(local_v4) = dlna_probe::select_lan_ipv4_for_target(v4) {
                return Ok(IpAddr::V4(local_v4));
            }
        }
    }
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

/// 为指定条目准备局域网可访问的 HTTP 流地址、外挂字幕轨和封面地址，并构造投放元数据。
async fn prepare_media_item(
    core: &FiraCore,
    hub: &CastHub,
    device: &CastDevice,
    item_id: MediaItemId,
    position_ms: u64,
) -> Result<(CastMediaItem, String, CastAllocatedTokens)> {
    let port = hub.streams.ensure_started().await?;
    let ip = local_ip_for(&device.host, device.port)?;
    let host_part = match ip {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => format!("[{v6}]"),
    };
    let mut detail = core.get_media_detail(item_id).await?;
    if detail.summary.kind == MediaKind::Series {
        let next = detail
            .episodes
            .iter()
            .find(|e| !e.is_watched)
            .or_else(|| detail.episodes.first())
            .cloned()
            .ok_or_else(|| FiraError::not_found("series has no playable episodes"))?;
        detail = core.get_media_detail(next.id).await?;
    }
    let effective_id = detail.summary.id;
    let target = core.resolve_playback(effective_id).await?;
    let ext = stream::extension_from_uri_or_container(&target.container, &target.uri);
    let content_type = stream::content_type_for_extension(&ext).to_string();
    let uid = target.item_uid.clone();
    let mut allocated = CastAllocatedTokens::default();
    if target.via_proxy {
        allocated.proxy_uris.push(target.uri.clone());
    }
    let artwork = detail
        .summary
        .poster_path
        .clone()
        .map(PathBuf::from)
        .filter(|p| p.is_file());
    let subtitle = match (detail.summary.season_no, detail.summary.episode_no) {
        (Some(s), Some(e)) => format!("S{s:02}E{e:02}"),
        _ => detail
            .summary
            .year
            .map(|y| y.to_string())
            .unwrap_or_default(),
    };

    // 将外挂文本字幕通过 LanStreamHub 暴露给 Chromecast / DLNA 渲染器。
    let mut cast_subtitles = Vec::new();
    for sub in &target.external_subtitles {
        let fmt = sub.format.trim().to_ascii_lowercase();
        let (sub_ext, sub_mime) = match fmt.as_str() {
            "vtt" | "webvtt" => ("vtt", "text/vtt"),
            "srt" => ("srt", "application/x-subrip"),
            "ass" | "ssa" => ("ass", "text/x-ssa"),
            _ => continue,
        };
        let sub_source = if sub.uri.starts_with("http://127.0.0.1:")
            || sub.uri.starts_with("http://localhost:")
        {
            allocated.proxy_uris.push(sub.uri.clone());
            stream::StreamSource::Loopback {
                url: sub.uri.clone(),
            }
        } else if sub.uri.starts_with("http://") || sub.uri.starts_with("https://") {
            cast_subtitles.push(CastSubtitleTrack {
                url: sub.uri.clone(),
                title: sub.title.clone(),
                language: sub.language.clone(),
                mime_type: sub_mime.to_string(),
                format: sub_ext.to_string(),
            });
            continue;
        } else {
            let p = PathBuf::from(&sub.uri);
            let Ok(meta) = std::fs::metadata(&p) else {
                continue;
            };
            stream::StreamSource::File {
                path: p,
                size: meta.len(),
            }
        };
        if let Ok(sub_tok) = hub.streams.issue(StreamEntry {
            uid: format!("{uid}:sub"),
            title: sub.title.clone(),
            subtitle: sub.language.clone(),
            duration_ms: 0,
            source: sub_source,
            extension: sub_ext.to_string(),
            content_type: sub_mime.to_string(),
            artwork: None,
            created_at: Instant::now(),
        }) {
            allocated.lan_tokens.push(sub_tok.clone());
            cast_subtitles.push(CastSubtitleTrack {
                url: format!("http://{host_part}:{port}/stream/{sub_tok}.{sub_ext}"),
                title: sub.title.clone(),
                language: sub.language.clone(),
                mime_type: sub_mime.to_string(),
                format: sub_ext.to_string(),
            });
        }
    }

    if !target.via_proxy
        && (target.uri.starts_with("http://") || target.uri.starts_with("https://"))
    {
        let parsed = validate_direct_http_url(&target.uri)?;
        let item = CastMediaItem {
            item_id: effective_id.0,
            stream_url: parsed.to_string(),
            artwork_url: None,
            mime_type: content_type,
            title: target.title,
            subtitle,
            duration_ms: target.duration_ms,
            start_position_ms: position_ms,
            delivery_mode: "direct",
            subtitles: cast_subtitles,
        };
        return Ok((item, uid, allocated));
    }

    let source = if target.via_proxy {
        stream::StreamSource::Loopback {
            url: target.uri.clone(),
        }
    } else {
        let path = PathBuf::from(&target.uri);
        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        stream::StreamSource::File { path, size }
    };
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
    allocated.lan_tokens.push(token.clone());
    let stream_url = format!("http://{host_part}:{port}/stream/{token}.{ext}");
    let artwork_url = artwork
        .as_ref()
        .map(|_| format!("http://{host_part}:{port}/artwork/{token}"));
    let item = CastMediaItem {
        item_id: effective_id.0,
        stream_url,
        artwork_url,
        mime_type: content_type,
        title: target.title,
        subtitle,
        duration_ms: target.duration_ms,
        start_position_ms: position_ms,
        delivery_mode: "lan_relay",
        subtitles: cast_subtitles,
    };
    Ok((item, uid, allocated))
}

fn validate_direct_http_url(raw: &str) -> Result<url::Url> {
    let parsed = url::Url::parse(raw.trim())
        .map_err(|e| FiraError::invalid(format!("invalid direct cast URL: {e}")))?;
    if parsed.scheme() != "http" && parsed.scheme() != "https" {
        return Err(FiraError::unsupported(format!(
            "unsupported direct cast scheme: {}",
            parsed.scheme()
        )));
    }
    let raw_host = parsed
        .host_str()
        .ok_or_else(|| FiraError::invalid("direct cast URL is missing a host"))?;
    let host = raw_host
        .trim_start_matches('[')
        .trim_end_matches(']')
        .to_ascii_lowercase();
    if host.is_empty()
        || host == "0.0.0.0"
        || host == "::"
        || host == "metadata.google.internal"
        || host == "metadata.goog"
        || host.ends_with(".internal")
        || host.starts_with("fe8")
        || host.starts_with("fe9")
        || host.starts_with("fea")
        || host.starts_with("feb")
        || host.contains("::ffff:169.254.")
        || host.contains("::ffff:0.")
    {
        return Err(FiraError::invalid(format!(
            "direct cast URL host is not allowed: {raw_host}"
        )));
    }
    if let Ok(ip) = host.parse::<std::net::Ipv4Addr>() {
        let [a, b, ..] = ip.octets();
        if a == 0 || (a == 169 && b == 254) {
            return Err(FiraError::invalid(format!(
                "direct cast URL IP is not allowed: {raw_host}"
            )));
        }
    }
    Ok(parsed)
}

fn sanitize_cast_headers(headers: &HashMap<String, String>) -> Result<Vec<(String, String)>> {
    let mut out = Vec::with_capacity(headers.len());
    for (raw_k, raw_v) in headers {
        let k = raw_k.trim();
        let v = raw_v.trim();
        if k.is_empty() || v.is_empty() {
            continue;
        }
        if k.bytes().any(|b| b == b'\r' || b == b'\n' || b == 0)
            || v.bytes().any(|b| b == b'\r' || b == b'\n' || b == 0)
        {
            return Err(FiraError::invalid(format!(
                "invalid control characters in cast HTTP header '{k}'"
            )));
        }
        let lower = k.to_ascii_lowercase();
        if matches!(
            lower.as_str(),
            "host" | "connection" | "content-length" | "transfer-encoding" | "range"
        ) {
            continue;
        }
        reqwest::header::HeaderName::from_bytes(k.as_bytes())
            .map_err(|_| FiraError::invalid(format!("invalid HTTP header name: {k}")))?;
        reqwest::header::HeaderValue::from_str(v)
            .map_err(|_| FiraError::invalid(format!("invalid HTTP header value for '{k}'")))?;
        out.push((k.to_string(), v.to_string()));
    }
    Ok(out)
}

fn resolve_local_cast_file(uri: &str) -> Result<PathBuf> {
    let trimmed = uri.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("cast URI cannot be empty"));
    }
    let path_str = if trimmed
        .get(..7)
        .is_some_and(|p| p.eq_ignore_ascii_case("file://"))
    {
        let parsed = url::Url::parse(trimmed)
            .map_err(|e| FiraError::invalid(format!("invalid file URI: {e}")))?;
        if let Some(host) = parsed.host_str() {
            if !host.is_empty() && !host.eq_ignore_ascii_case("localhost") {
                return Err(FiraError::invalid(
                    "non-local file:// host is not supported for casting",
                ));
            }
        }
        let decoded = percent_decode_str(parsed.path())
            .decode_utf8()
            .map_err(|_| FiraError::invalid("file URI is not valid UTF-8"))?;
        let s = decoded.as_ref();
        let bytes = s.as_bytes();
        if bytes.len() >= 3
            && bytes[0] == b'/'
            && bytes[1].is_ascii_alphabetic()
            && bytes[2] == b':'
        {
            s[1..].to_string()
        } else {
            s.to_string()
        }
    } else if let Some(colon) = trimmed.find(':') {
        // Allow Windows drive paths (`C:\...`, `C:/...`), reject unknown schemes.
        if !(colon == 1 && trimmed.as_bytes()[0].is_ascii_alphabetic()) {
            return Err(FiraError::unsupported(format!(
                "unsupported cast URI scheme: {}",
                &trimmed[..colon]
            )));
        }
        trimmed.to_string()
    } else {
        trimmed.to_string()
    };

    let path = PathBuf::from(&path_str);
    if path
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("cue"))
    {
        return Err(FiraError::unsupported(
            "CUE audio sheets are not supported for video casting",
        ));
    }
    let meta = std::fs::metadata(&path).map_err(|e| {
        FiraError::new(
            ErrorCode::NotFound,
            format!("local cast file not found: {e}"),
        )
    })?;
    if !meta.is_file() {
        return Err(FiraError::invalid("local cast path must be a regular file"));
    }
    Ok(path)
}

fn infer_direct_title(uri: &str, title: Option<&str>) -> String {
    if let Some(t) = title.map(str::trim).filter(|s| !s.is_empty()) {
        return t.to_string();
    }
    let without_query = uri.split(['?', '#']).next().unwrap_or(uri);
    let raw_name = without_query
        .rsplit(['/', '\\'])
        .find(|s| !s.is_empty())
        .unwrap_or("Direct Video");
    let decoded = percent_decode_str(raw_name)
        .decode_utf8()
        .map(|c| c.into_owned())
        .unwrap_or_else(|_| raw_name.to_string());
    if let Some((stem, ext)) = decoded.rsplit_once('.') {
        if !stem.is_empty() && ext.len() <= 8 {
            return stem.to_string();
        }
    }
    decoded
}

/// Prepares a [`CastMediaItem`] for either a direct HTTP(S) URL (with optional custom headers)
/// or an unindexed local video file served over [`LanStreamHub`].
async fn prepare_direct_media_item(
    hub: &CastHub,
    device: &CastDevice,
    uri: &str,
    title: Option<&str>,
    headers: &HashMap<String, String>,
    position_ms: u64,
) -> Result<(CastMediaItem, String, CastAllocatedTokens)> {
    let trimmed = uri.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("cast URI cannot be empty"));
    }
    let clean_headers = sanitize_cast_headers(headers)?;
    let resolved_title = infer_direct_title(trimmed, title);
    let mut allocated = CastAllocatedTokens::default();

    let is_http = trimmed
        .get(..7)
        .is_some_and(|p| p.eq_ignore_ascii_case("http://"))
        || trimmed
            .get(..8)
            .is_some_and(|p| p.eq_ignore_ascii_case("https://"));

    if is_http {
        let parsed = validate_direct_http_url(trimmed)?;
        let ext = stream::extension_from_uri_or_container("", parsed.as_str());
        let mime_type = if ext == "m3u8" {
            "application/vnd.apple.mpegurl".to_string()
        } else {
            stream::content_type_for_extension(&ext).to_string()
        };
        let subtitle = parsed.host_str().unwrap_or_default().to_string();
        let is_loopback = parsed.host_str().is_some_and(is_loopback_host);

        if clean_headers.is_empty() && !is_loopback {
            let uid = format!("direct-url:{}", crypto::random_hex(8)?);
            let item = CastMediaItem {
                item_id: 0,
                stream_url: parsed.to_string(),
                artwork_url: None,
                mime_type,
                title: resolved_title,
                subtitle,
                duration_ms: 0,
                start_position_ms: position_ms,
                delivery_mode: "direct",
                subtitles: Vec::new(),
            };
            return Ok((item, uid, allocated));
        }

        // Loopback URLs (e.g. local VFS/Blu-ray/ISO stream proxy on 127.0.0.1) are unreachable
        // by LAN TVs/Chromecast; relay them through LanStreamHub on the route's LAN IP.
        if clean_headers.is_empty() && is_loopback {
            let port = hub.streams.ensure_started().await?;
            let ip = local_ip_for(&device.host, device.port)?;
            let uid = format!("direct-loopback:{}", crypto::random_hex(8)?);
            let token = hub.streams.issue(StreamEntry {
                uid: uid.clone(),
                title: resolved_title.clone(),
                subtitle: (!subtitle.is_empty()).then_some(subtitle.clone()),
                duration_ms: 0,
                source: stream::StreamSource::Loopback {
                    url: parsed.to_string(),
                },
                extension: ext.clone(),
                content_type: mime_type.clone(),
                artwork: None,
                created_at: Instant::now(),
            })?;
            allocated.lan_tokens.push(token.clone());
            let host_part = match ip {
                IpAddr::V4(v4) => v4.to_string(),
                IpAddr::V6(v6) => format!("[{v6}]"),
            };
            let stream_url = format!("http://{host_part}:{port}/stream/{token}.{ext}");
            let item = CastMediaItem {
                item_id: 0,
                stream_url,
                artwork_url: None,
                mime_type,
                title: resolved_title,
                subtitle,
                duration_ms: 0,
                start_position_ms: position_ms,
                delivery_mode: "lan_relay",
                subtitles: Vec::new(),
            };
            return Ok((item, uid, allocated));
        }

        // Custom headers present: relay through loopback header proxy -> LanStreamHub so
        // credentials / cookies never leave Rust while DLNA / Chromecast get a clean LAN URL.
        let loopback_url = hub
            .header_proxy
            .register(parsed.to_string(), clean_headers)
            .await?;
        allocated.header_proxy_tokens.push(loopback_url.clone());
        let port = hub.streams.ensure_started().await?;
        let ip = local_ip_for(&device.host, device.port)?;
        let uid = format!("direct-proxy:{}", crypto::random_hex(8)?);
        let token = hub.streams.issue(StreamEntry {
            uid: uid.clone(),
            title: resolved_title.clone(),
            subtitle: (!subtitle.is_empty()).then_some(subtitle.clone()),
            duration_ms: 0,
            source: stream::StreamSource::Loopback { url: loopback_url },
            extension: ext.clone(),
            content_type: mime_type.clone(),
            artwork: None,
            created_at: Instant::now(),
        })?;
        allocated.lan_tokens.push(token.clone());
        let host_part = match ip {
            IpAddr::V4(v4) => v4.to_string(),
            IpAddr::V6(v6) => format!("[{v6}]"),
        };
        let stream_url = format!("http://{host_part}:{port}/stream/{token}.{ext}");
        let item = CastMediaItem {
            item_id: 0,
            stream_url,
            artwork_url: None,
            mime_type,
            title: resolved_title,
            subtitle,
            duration_ms: 0,
            start_position_ms: position_ms,
            delivery_mode: "lan_relay",
            subtitles: Vec::new(),
        };
        return Ok((item, uid, allocated));
    }

    // Unindexed local video file: serve via LanStreamHub HTTP Range server.
    let path = resolve_local_cast_file(trimmed)?;
    let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
    let path_str = path.to_string_lossy().into_owned();
    let ext = stream::extension_from_uri_or_container("", &path_str);
    let content_type = stream::content_type_for_extension(&ext).to_string();
    let port = hub.streams.ensure_started().await?;
    let ip = local_ip_for(&device.host, device.port)?;
    let uid = format!("direct-file:{}", crypto::random_hex(8)?);
    let token = hub.streams.issue(StreamEntry {
        uid: uid.clone(),
        title: resolved_title.clone(),
        subtitle: None,
        duration_ms: 0,
        source: stream::StreamSource::File { path, size },
        extension: ext.clone(),
        content_type: content_type.clone(),
        artwork: None,
        created_at: Instant::now(),
    })?;
    allocated.lan_tokens.push(token.clone());
    let host_part = match ip {
        IpAddr::V4(v4) => v4.to_string(),
        IpAddr::V6(v6) => format!("[{v6}]"),
    };
    let stream_url = format!("http://{host_part}:{port}/stream/{token}.{ext}");
    let item = CastMediaItem {
        item_id: 0,
        stream_url,
        artwork_url: None,
        mime_type: content_type,
        title: resolved_title,
        subtitle: Path::new(&path_str)
            .extension()
            .and_then(|e| e.to_str())
            .map(|e| e.to_ascii_uppercase())
            .unwrap_or_default(),
        duration_ms: 0,
        start_position_ms: position_ms,
        delivery_mode: "lan_relay",
        subtitles: Vec::new(),
    };
    Ok((item, uid, allocated))
}

#[derive(Debug, Deserialize)]
struct DirectCastDeviceJson {
    id: String,
    name: String,
    #[serde(default)]
    model: Option<String>,
    kind: String,
    host: String,
    port: u16,
    #[serde(default)]
    location_url: Option<String>,
}

#[derive(Debug, Deserialize)]
struct DirectCastQuery {
    #[serde(default)]
    device_id: Option<String>,
    #[serde(default)]
    device: Option<DirectCastDeviceJson>,
    uri: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    headers: HashMap<String, String>,
    #[serde(default)]
    position_ms: u64,
}

#[derive(Debug, Deserialize)]
struct ProbeDlnaQuery {
    target: String,
    #[serde(default)]
    timeout_ms: Option<u32>,
}

#[derive(Debug, Serialize, Deserialize)]
struct CastDeviceJson {
    id: String,
    name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    model: Option<String>,
    kind: String,
    host: String,
    port: u16,
    #[serde(skip_serializing_if = "Option::is_none")]
    location_url: Option<String>,
}

impl From<CastDevice> for CastDeviceJson {
    fn from(d: CastDevice) -> Self {
        Self {
            id: d.id,
            name: d.name,
            model: d.model,
            kind: match d.kind {
                CastKind::Chromecast => "chromecast".to_string(),
                CastKind::Dlna => "dlna".to_string(),
            },
            host: d.host,
            port: d.port,
            location_url: d.location_url,
        }
    }
}

#[derive(Debug, Serialize, Deserialize)]
struct CastPlaybackStateJson {
    device_id: String,
    device_name: String,
    kind: String,
    is_playing: bool,
    position_ms: u64,
    duration_ms: u64,
    volume: f32,
    item_id: Option<i64>,
    item_uid: String,
    title: String,
    subtitle: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    delivery_mode: Option<String>,
}

impl From<CastPlaybackState> for CastPlaybackStateJson {
    fn from(s: CastPlaybackState) -> Self {
        let delivery_mode = s
            .delivery_mode
            .or_else(|| Some(delivery_mode_for_uid(&s.item_uid).to_string()));
        Self {
            device_id: s.device_id,
            device_name: s.device_name,
            kind: match s.kind {
                CastKind::Chromecast => "chromecast".to_string(),
                CastKind::Dlna => "dlna".to_string(),
            },
            is_playing: s.is_playing,
            position_ms: s.position_ms,
            duration_ms: s.duration_ms,
            volume: s.volume,
            item_id: s.item_id,
            item_uid: s.item_uid,
            title: s.title,
            subtitle: s.subtitle,
            delivery_mode,
        }
    }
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
        {
            let mut cache = self.cast.discovered.lock().await;
            for dev in &out {
                cache.insert(dev.id.clone(), dev.clone());
            }
        }
        Ok(out)
    }

    /// Registers a known cast device in the in-memory lookup cache used by
    /// [`Self::cast_direct_url_or_file`].
    pub async fn cast_register_device(&self, device: CastDevice) {
        let mut cache = self.cast.discovered.lock().await;
        cache.insert(device.id.clone(), device);
    }

    /// Casts a direct HTTP(S) URL or an unindexed local video file to a discovered
    /// Chromecast or DLNA device without requiring a library `MediaItemId`.
    pub async fn cast_direct_url_or_file(
        &self,
        device_id: &str,
        uri: &str,
        title: Option<&str>,
        headers: HashMap<String, String>,
    ) -> Result<CastPlaybackState> {
        let device = {
            let cache = self.cast.discovered.lock().await;
            cache.get(device_id).cloned()
        }
        .ok_or_else(|| {
            FiraError::not_found(format!(
                "cast device '{device_id}' not found; run cast_discover first"
            ))
        })?;
        self.cast_direct_with_device(device, uri, title, headers, 0)
            .await
    }

    async fn cast_direct_with_device(
        &self,
        device: CastDevice,
        uri: &str,
        title: Option<&str>,
        headers: HashMap<String, String>,
        position_ms: u64,
    ) -> Result<CastPlaybackState> {
        let (item, uid, allocated) =
            prepare_direct_media_item(&self.cast, &device, uri, title, &headers, position_ms)
                .await?;
        self.start_cast_session(device, item, uid, None, allocated)
            .await
    }

    /// Zero-FRB `get_setting` query dispatcher for cast queries:
    /// - `__fira_query__:cast:status`
    /// - `__fira_query__:cast:direct:<json>`
    /// - `__fira_query__:cast:probe_dlna:<json>`
    pub(crate) async fn try_handle_cast_direct_query(&self, key: &str) -> Result<Option<String>> {
        if key == QUERY_CAST_STATUS_KEY {
            let status = self.cast_status().await?;
            let Some(state) = status else {
                return Ok(Some("null".to_string()));
            };
            let dto = CastPlaybackStateJson::from(state);
            let json = serde_json::to_string(&dto)
                .map_err(|e| FiraError::internal(format!("encode cast status: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(raw_json) = key.strip_prefix(QUERY_CAST_PROBE_DLNA_PREFIX) {
            let req: ProbeDlnaQuery = serde_json::from_str(raw_json.trim())
                .map_err(|e| FiraError::invalid(format!("invalid cast:probe_dlna json: {e}")))?;
            let timeout =
                Duration::from_millis(u64::from(req.timeout_ms.unwrap_or(1_200).clamp(250, 5_000)));
            let device = dlna_probe::probe_dlna(&req.target, timeout).await?;
            self.cast_register_device(device.clone()).await;
            let dto = CastDeviceJson::from(device);
            let json = serde_json::to_string(&dto)
                .map_err(|e| FiraError::internal(format!("encode probed device: {e}")))?;
            return Ok(Some(json));
        }

        let Some(raw_json) = key.strip_prefix(QUERY_CAST_DIRECT_PREFIX) else {
            return Ok(None);
        };
        let req: DirectCastQuery = serde_json::from_str(raw_json.trim())
            .map_err(|e| FiraError::invalid(format!("invalid cast:direct json: {e}")))?;

        let device = if let Some(inline) = req.device {
            let kind = match inline.kind.trim().to_ascii_lowercase().as_str() {
                "chromecast" => CastKind::Chromecast,
                "dlna" => CastKind::Dlna,
                other => {
                    return Err(FiraError::invalid(format!(
                        "unsupported cast device kind: {other}"
                    )))
                }
            };
            let dev = CastDevice {
                id: inline.id,
                name: inline.name,
                model: inline.model,
                kind,
                host: inline.host,
                port: inline.port,
                location_url: inline.location_url,
            };
            self.cast_register_device(dev.clone()).await;
            dev
        } else if let Some(device_id) = req.device_id.as_deref() {
            let cache = self.cast.discovered.lock().await;
            cache.get(device_id).cloned().ok_or_else(|| {
                FiraError::not_found(format!(
                    "cast device '{device_id}' not found; run cast_discover or provide inline device"
                ))
            })?
        } else {
            return Err(FiraError::invalid(
                "cast:direct json requires either 'device_id' or 'device'",
            ));
        };

        let state = self
            .cast_direct_with_device(
                device,
                &req.uri,
                req.title.as_deref(),
                req.headers,
                req.position_ms,
            )
            .await?;
        let dto = CastPlaybackStateJson::from(state);
        let json = serde_json::to_string(&dto)
            .map_err(|e| FiraError::internal(format!("encode cast state: {e}")))?;
        Ok(Some(json))
    }

    fn release_cast_allocated_tokens(&self, allocated: CastAllocatedTokens) {
        for tok in allocated.lan_tokens {
            let _ = self.cast.streams.revoke(&tok);
        }
        for tok in allocated.header_proxy_tokens {
            let _ = self.cast.header_proxy.revoke(&tok);
        }
        for uri in allocated.proxy_uris {
            let _ = self.release_proxy_stream_url(&uri);
        }
    }

    async fn start_cast_session(
        &self,
        device: CastDevice,
        item: CastMediaItem,
        uid: String,
        item_id: Option<i64>,
        allocated: CastAllocatedTokens,
    ) -> Result<CastPlaybackState> {
        // 先停掉之前的投放会话并释放其代理与 LanStreamHub 令牌（若有）。
        let old_allocated = {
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
                Some(old.allocated)
            } else {
                None
            }
        };
        if let Some(old_tokens) = old_allocated {
            self.release_cast_allocated_tokens(old_tokens);
        }

        let backend_res = match device.kind {
            CastKind::Chromecast => {
                chromecast::CastSession::connect_and_load(&device.host, device.port, &item)
                    .await
                    .map(ActiveBackend::Chromecast)
            }
            CastKind::Dlna => match device.location_url.as_deref() {
                Some(loc) => dlna::DlnaSession::connect_and_load(loc, &item)
                    .await
                    .map(ActiveBackend::Dlna),
                None => Err(FiraError::invalid("DLNA device is missing location URL")),
            },
        };
        let backend = match backend_res {
            Ok(b) => b,
            Err(err) => {
                self.release_cast_allocated_tokens(allocated);
                return Err(err);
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
            item_id,
            item_uid: uid,
            title: item.title,
            subtitle: item.subtitle,
            delivery_mode: Some(item.delivery_mode.to_string()),
        };
        let mut guard = self.cast.active.lock().await;
        *guard = Some(ActiveCast {
            backend,
            state: state.clone(),
            allocated,
        });
        Ok(state)
    }

    /// 把指定片库条目投放到 Chromecast 或 DLNA 设备播放。
    pub async fn cast_play(
        &self,
        device: CastDevice,
        item_id: MediaItemId,
        position_ms: u64,
    ) -> Result<CastPlaybackState> {
        let (item, uid, allocated) =
            prepare_media_item(self, &self.cast, &device, item_id, position_ms).await?;
        let effective_id = item.item_id;
        self.start_cast_session(device, item, uid, Some(effective_id), allocated)
            .await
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

    /// 停止并断开当前投放会话，同时释放关联的回环代理与 LanStreamHub 令牌。
    pub async fn cast_stop(&self) -> Result<()> {
        let old_allocated = {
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
                Some(active.allocated)
            } else {
                None
            }
        };
        if let Some(allocated) = old_allocated {
            self.release_cast_allocated_tokens(allocated);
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

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    fn loopback_cast_device() -> CastDevice {
        CastDevice {
            id: "test-dlna-1".to_string(),
            name: "Living Room TV".to_string(),
            model: Some("MockTV".to_string()),
            kind: CastKind::Dlna,
            host: "127.0.0.1".to_string(),
            port: 8009,
            location_url: Some("http://127.0.0.1:8009/desc.xml".to_string()),
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn direct_http_url_without_headers_passes_straight_through() {
        let hub = CastHub::new();
        let dev = loopback_cast_device();
        let (item, uid, _) = prepare_direct_media_item(
            &hub,
            &dev,
            "https://cdn.example.com/movies/Blade%20Runner.mkv?token=1",
            None,
            &HashMap::new(),
            12_000,
        )
        .await
        .unwrap();

        assert_eq!(
            item.stream_url,
            "https://cdn.example.com/movies/Blade%20Runner.mkv?token=1"
        );
        assert_eq!(item.title, "Blade Runner");
        assert_eq!(item.mime_type, "video/x-matroska");
        assert_eq!(item.start_position_ms, 12_000);
        assert!(uid.starts_with("direct-url:"));
        assert_eq!(delivery_mode_for_uid(&uid), "direct");
        assert_eq!(delivery_mode_for_uid("direct-proxy:abc"), "lan_relay");
        assert_eq!(delivery_mode_for_uid("direct-file:abc"), "lan_relay");
        assert_eq!(delivery_mode_for_uid("direct-loopback:abc"), "lan_relay");

        let json = CastPlaybackStateJson::from(CastPlaybackState {
            device_id: dev.id,
            device_name: dev.name,
            kind: dev.kind,
            is_playing: true,
            position_ms: 12_000,
            duration_ms: 0,
            volume: 0.8,
            item_id: None,
            item_uid: uid,
            title: item.title,
            subtitle: item.subtitle,
            delivery_mode: Some(item.delivery_mode.to_string()),
        });
        let encoded = serde_json::to_string(&json).unwrap();
        assert!(encoded.contains("\"delivery_mode\":\"direct\""));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn direct_http_url_with_custom_headers_relays_headers_and_range() {
        let upstream = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_port = upstream.local_addr().unwrap().port();
        let captured = Arc::new(StdMutex::new(String::new()));
        let captured_clone = captured.clone();

        tokio::spawn(async move {
            if let Ok((mut sock, _)) = upstream.accept().await {
                let mut buf = [0u8; 2048];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                let req_text = String::from_utf8_lossy(&buf[..n]).into_owned();
                *captured_clone.lock().unwrap() = req_text;
                let resp = "HTTP/1.1 206 Partial Content\r\n\
                    Content-Type: video/mp4\r\n\
                    Content-Length: 4\r\n\
                    Content-Range: bytes 2-5/10\r\n\
                    Accept-Ranges: bytes\r\n\
                    Connection: close\r\n\r\n2345";
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        let hub = CastHub::new();
        let dev = loopback_cast_device();
        let mut headers = HashMap::new();
        headers.insert(
            "Referer".to_string(),
            "https://origin.example.com/".to_string(),
        );
        headers.insert("Cookie".to_string(), "sid=abc123".to_string());
        headers.insert("User-Agent".to_string(), "FiraCastTest/1.0".to_string());

        let (item, uid, _) = prepare_direct_media_item(
            &hub,
            &dev,
            &format!("http://127.0.0.1:{upstream_port}/video.mp4"),
            Some("Protected Stream"),
            &headers,
            0,
        )
        .await
        .unwrap();

        assert!(uid.starts_with("direct-proxy:"));
        assert_eq!(item.title, "Protected Stream");
        assert!(item.stream_url.contains("/stream/"));
        assert!(item.stream_url.ends_with(".mp4"));

        let client = reqwest::Client::new();
        let resp = client
            .get(&item.stream_url)
            .header("Range", "bytes=2-5")
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status().as_u16(), 206);
        let body = resp.bytes().await.unwrap();
        assert_eq!(&body[..], b"2345");

        let upstream_req = captured.lock().unwrap().to_ascii_lowercase();
        assert!(upstream_req.contains("referer: https://origin.example.com/"));
        assert!(upstream_req.contains("cookie: sid=abc123"));
        assert!(upstream_req.contains("user-agent: firacasttest/1.0"));
        assert!(upstream_req.contains("range: bytes=2-5"));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn unindexed_local_file_is_served_over_lan_stream_hub_with_range() {
        let dir = std::env::temp_dir().join(format!("fira-cast-direct-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("unindexed_clip.mkv");
        std::fs::write(&file, b"0123456789ABCDEF").unwrap();

        let hub = CastHub::new();
        let dev = loopback_cast_device();
        let (item, uid, _) = prepare_direct_media_item(
            &hub,
            &dev,
            &file.to_string_lossy(),
            None,
            &HashMap::new(),
            0,
        )
        .await
        .unwrap();

        assert!(uid.starts_with("direct-file:"));
        assert_eq!(item.title, "unindexed_clip");
        assert_eq!(item.mime_type, "video/x-matroska");
        assert!(item.stream_url.ends_with(".mkv"));

        let client = reqwest::Client::new();
        let resp = client
            .get(&item.stream_url)
            .header("Range", "bytes=6-11")
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status().as_u16(), 206);
        let body = resp.bytes().await.unwrap();
        assert_eq!(&body[..], b"6789AB");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn direct_cast_rejects_ssrf_crlf_headers_cue_and_missing_files() {
        let hub = CastHub::new();
        let dev = loopback_cast_device();

        let ssrf = prepare_direct_media_item(
            &hub,
            &dev,
            "http://169.254.169.254/latest/meta-data",
            None,
            &HashMap::new(),
            0,
        )
        .await;
        assert!(ssrf.is_err());

        let mut bad_headers = HashMap::new();
        bad_headers.insert("X-Test".to_string(), "ok\r\nX-Injected: evil".to_string());
        let crlf = prepare_direct_media_item(
            &hub,
            &dev,
            "https://example.com/movie.mp4",
            None,
            &bad_headers,
            0,
        )
        .await;
        assert!(crlf.is_err());

        let cue =
            prepare_direct_media_item(&hub, &dev, "album.cue", None, &HashMap::new(), 0).await;
        assert_eq!(cue.unwrap_err().code, ErrorCode::Unsupported);

        let missing = prepare_direct_media_item(
            &hub,
            &dev,
            "/definitely/missing/video_999999.mkv",
            None,
            &HashMap::new(),
            0,
        )
        .await;
        assert_eq!(missing.unwrap_err().code, ErrorCode::NotFound);
    }

    #[test]
    fn is_loopback_host_detects_ipv4_ipv6_localhost_and_mapped_ipv6() {
        assert!(is_loopback_host("127.0.0.1"));
        assert!(is_loopback_host("127.0.0.2"));
        assert!(is_loopback_host("localhost"));
        assert!(is_loopback_host("LOCALHOST"));
        assert!(is_loopback_host("sub.localhost"));
        assert!(is_loopback_host("::1"));
        assert!(is_loopback_host("[::1]"));
        assert!(is_loopback_host("::ffff:127.0.0.1"));
        assert!(!is_loopback_host("192.168.1.50"));
        assert!(!is_loopback_host("cdn.example.com"));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn direct_loopback_url_without_headers_relays_through_lan_stream_hub() {
        let upstream = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let upstream_port = upstream.local_addr().unwrap().port();
        tokio::spawn(async move {
            if let Ok((mut sock, _)) = upstream.accept().await {
                let mut buf = [0u8; 1024];
                let _ = sock.read(&mut buf).await;
                let resp = "HTTP/1.1 206 Partial Content\r\n\
                    Content-Type: video/x-matroska\r\n\
                    Content-Length: 4\r\n\
                    Content-Range: bytes 0-3/8\r\n\
                    Accept-Ranges: bytes\r\n\
                    Connection: close\r\n\r\nMKV1";
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        let hub = CastHub::new();
        let dev = loopback_cast_device();
        let loopback_uri = format!("http://127.0.0.1:{upstream_port}/stream/tok123/bluray.mkv");
        let (item, uid, _) = prepare_direct_media_item(
            &hub,
            &dev,
            &loopback_uri,
            Some("Loopback Relay"),
            &HashMap::new(),
            0,
        )
        .await
        .unwrap();

        assert!(uid.starts_with("direct-loopback:"));
        assert_ne!(item.stream_url, loopback_uri);
        assert!(item.stream_url.contains("/stream/"));
        assert!(item.stream_url.ends_with(".mkv"));

        let client = reqwest::Client::new();
        let resp = client
            .get(&item.stream_url)
            .header("Range", "bytes=0-3")
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status().as_u16(), 206);
        assert_eq!(&resp.bytes().await.unwrap()[..], b"MKV1");
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn direct_header_proxy_blocks_ssrf_redirects_to_metadata_and_loopback() {
        use std::sync::atomic::{AtomicBool, Ordering};

        // Case 1: Redirect to AWS/GCP link-local metadata IP must be blocked.
        let redir_meta = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let redir_meta_port = redir_meta.local_addr().unwrap().port();
        tokio::spawn(async move {
            if let Ok((mut sock, _)) = redir_meta.accept().await {
                let mut buf = [0u8; 1024];
                let _ = sock.read(&mut buf).await;
                let resp = "HTTP/1.1 302 Found\r\n\
                    Location: http://169.254.169.254/latest/meta-data\r\n\
                    Content-Length: 0\r\n\
                    Connection: close\r\n\r\n";
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        // Case 2: Redirect to another loopback service must be blocked without touching it.
        let secret_hit = Arc::new(AtomicBool::new(false));
        let secret_hit_clone = secret_hit.clone();
        let secret_srv = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let secret_port = secret_srv.local_addr().unwrap().port();
        tokio::spawn(async move {
            if let Ok((mut sock, _)) = secret_srv.accept().await {
                secret_hit_clone.store(true, Ordering::SeqCst);
                let _ = sock
                    .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nSECRET")
                    .await;
            }
        });

        let redir_loopback = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let redir_loopback_port = redir_loopback.local_addr().unwrap().port();
        tokio::spawn(async move {
            if let Ok((mut sock, _)) = redir_loopback.accept().await {
                let mut buf = [0u8; 1024];
                let _ = sock.read(&mut buf).await;
                let resp = format!(
                    "HTTP/1.1 302 Found\r\n\
                    Location: http://127.0.0.1:{secret_port}/admin\r\n\
                    Content-Length: 0\r\n\
                    Connection: close\r\n\r\n"
                );
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        let hub = CastHub::new();
        let dev = loopback_cast_device();
        let mut headers = HashMap::new();
        headers.insert(
            "Referer".to_string(),
            "https://origin.example.com/".to_string(),
        );

        let (item1, _, _) = prepare_direct_media_item(
            &hub,
            &dev,
            &format!("http://127.0.0.1:{redir_meta_port}/start.mp4"),
            None,
            &headers,
            0,
        )
        .await
        .unwrap();
        let client = reqwest::Client::new();
        let r1 = client.get(&item1.stream_url).send().await.unwrap();
        assert_eq!(r1.status().as_u16(), 502);

        let (item2, _, _) = prepare_direct_media_item(
            &hub,
            &dev,
            &format!("http://127.0.0.1:{redir_loopback_port}/start.mp4"),
            None,
            &headers,
            0,
        )
        .await
        .unwrap();
        let r2 = client.get(&item2.stream_url).send().await.unwrap();
        assert_eq!(r2.status().as_u16(), 502);
        assert!(
            !secret_hit.load(Ordering::SeqCst),
            "redirect to loopback target must never be contacted"
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn prepare_media_item_respects_active_profile_next_unwatched_episode() {
        use fira_library::{CreateProfileInput, SaveProfileProgressInput};
        use fira_types::{SourceConfig, SourceKind, WatchProgress};
        use std::collections::BTreeMap;

        let dir =
            std::env::temp_dir().join(format!("fira-cast-profile-test-{}", uuid::Uuid::new_v4()));
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Show.S01E01.mkv"), b"EP1-DATA").unwrap();
        std::fs::write(media_dir.join("Show.S01E02.mkv"), b"EP2-DATA").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let source_id = core
            .add_source(SourceConfig {
                id: None,
                name: "Local".to_string(),
                kind: SourceKind::Local,
                addresses: vec![media_dir.to_string_lossy().into_owned()],
                root_path: "/".to_string(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(source_id, false).await.unwrap();

        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let series = items
            .iter()
            .find(|i| i.kind == MediaKind::Series)
            .expect("scanned series");
        let detail = core.get_media_detail(series.id).await.unwrap();
        assert_eq!(detail.episodes.len(), 2);
        let ep1 = &detail.episodes[0];
        let ep2 = &detail.episodes[1];

        // Mark Ep1 watched on the default owner profile (id = 1).
        core.save_watch_progress(WatchProgress {
            item_uid: ep1.uid.to_string(),
            position_ms: 95_000,
            duration_ms: 100_000,
            is_watched: true,
            play_count: 1,
            last_played_at: 1_000,
            selected_audio_lang: None,
            selected_sub_lang: None,
            sub_offset_ms: 0,
            audio_offset_ms: 0,
        })
        .await
        .unwrap();

        let hub = CastHub::new();
        let dev = loopback_cast_device();

        // Owner profile should pick Ep2 as the next unwatched episode.
        let (owner_cast, _, _) = prepare_media_item(&core, &hub, &dev, series.id, 0)
            .await
            .unwrap();
        assert_eq!(owner_cast.item_id, ep2.id.0);

        // Switch to a second member profile who has NOT watched Ep1 yet.
        let member = core
            .create_profile(CreateProfileInput {
                name: "Alice".to_string(),
                avatar_color: Some("#FF6B35".to_string()),
                is_kids: false,
                max_rating: None,
                pin: None,
            })
            .await
            .unwrap();
        core.set_active_profile(member.id).await.unwrap();
        // Record a tiny resume on Ep1 (unwatched) so member has profile progress.
        core.save_profile_progress(
            member.id,
            SaveProfileProgressInput {
                media_uid: ep1.uid.to_string(),
                position_ms: 5_000,
                duration_ms: 100_000,
                is_watched: Some(false),
                last_played_at: None,
            },
        )
        .await
        .unwrap();

        let (member_cast, _, _) = prepare_media_item(&core, &hub, &dev, series.id, 0)
            .await
            .unwrap();
        assert_eq!(
            member_cast.item_id, ep1.id.0,
            "member profile must pick Ep1, not owner's Ep2"
        );
        assert_eq!(member_cast.delivery_mode, "lan_relay");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn cast_playback_state_json_preserves_explicit_direct_delivery_mode_for_library_uid() {
        // Library items have UIDs like `tmdb:movie:603` (not `direct-url:...`);
        // when prepared via direct HTTP pass-through (`!target.via_proxy`), explicit
        // `delivery_mode = Some("direct")` must override the UID heuristic.
        let state = CastPlaybackState {
            device_id: "dlna-1".to_string(),
            device_name: "Living Room TV".to_string(),
            kind: CastKind::Dlna,
            is_playing: true,
            position_ms: 0,
            duration_ms: 7_200_000,
            volume: 0.8,
            item_id: Some(7),
            item_uid: "tmdb:movie:603".to_string(),
            title: "The Matrix".to_string(),
            subtitle: "1999".to_string(),
            delivery_mode: Some("direct".to_string()),
        };
        let json = CastPlaybackStateJson::from(state);
        assert_eq!(json.delivery_mode.as_deref(), Some("direct"));

        // When `delivery_mode` is None, falls back to UID heuristic.
        let fallback_state = CastPlaybackState {
            device_id: "dlna-1".to_string(),
            device_name: "Living Room TV".to_string(),
            kind: CastKind::Dlna,
            is_playing: true,
            position_ms: 0,
            duration_ms: 0,
            volume: 0.8,
            item_id: None,
            item_uid: "direct-file:abc".to_string(),
            title: "Local Clip".to_string(),
            subtitle: "MKV".to_string(),
            delivery_mode: None,
        };
        let fallback_json = CastPlaybackStateJson::from(fallback_state);
        assert_eq!(fallback_json.delivery_mode.as_deref(), Some("lan_relay"));
    }

    #[tokio::test]
    async fn cast_status_query_returns_null_when_idle() {
        let dir = std::env::temp_dir().join(format!(
            "fira_cast_status_query_test_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let core = FiraCore::open(&dir, None).await.unwrap();
        let raw = core
            .get_setting(QUERY_CAST_STATUS_KEY.to_string())
            .await
            .unwrap();
        assert_eq!(raw.as_deref(), Some("null"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn release_cast_allocated_tokens_revokes_lan_and_proxy_tokens() {
        let dir = std::env::temp_dir().join(format!(
            "fira_cast_token_release_test_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("clip.mp4");
        std::fs::write(&file, b"mp4-bytes").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let img_url = core
            .proxy
            .register_memory_image(bytes::Bytes::from_static(b"jpg"), "art.jpg")
            .unwrap();
        assert!(core.proxy.is_token_live(&img_url));

        let mut allocated = CastAllocatedTokens::default();
        allocated.proxy_uris.push(img_url.clone());
        let lan_tok = core
            .cast
            .streams
            .tokens()
            .issue(crate::connect::stream::StreamEntry {
                uid: "test-cast".into(),
                title: "Clip".into(),
                subtitle: None,
                duration_ms: 0,
                source: crate::connect::stream::StreamSource::File {
                    path: file,
                    size: 9,
                },
                extension: "mp4".into(),
                content_type: "video/mp4".into(),
                artwork: None,
                created_at: std::time::Instant::now(),
            })
            .unwrap();
        assert!(core.cast.streams.tokens().lookup(&lan_tok).is_some());
        allocated.lan_tokens.push(lan_tok.clone());

        core.release_cast_allocated_tokens(allocated);
        assert!(!core.proxy.is_token_live(&img_url));
        assert!(core.cast.streams.tokens().lookup(&lan_tok).is_none());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
