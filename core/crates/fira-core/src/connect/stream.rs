// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 局域网媒体流（Chromecast / DLNA 投放与“在另一台设备上播放”共用）：
//! 一个极小的 HTTP/1.1 服务器，只认 `GET|HEAD /stream/<令牌>.<扩展名>` 与
//! `/artwork/<令牌>`，支持 `Range: bytes=a-b`。
//!
//! 令牌是随机生成的 128 位值，12 小时后失效；不知道令牌就读不到任何文件，也列不出目录。
//! 令牌可以指向本机文件，也可以指向本机 `127.0.0.1` 回环代理 URL（NAS / 媒体服务器的
//! Range 透传），凭据始终只留在 Rust 内部。

use super::crypto;
use fira_types::{ErrorCode, FiraError, Result};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

/// 令牌有效期。
pub(crate) const TOKEN_TTL: Duration = Duration::from_secs(12 * 3600);
/// 每次往套接字里写多大一块。
const CHUNK: u64 = 256 * 1024;

/// 令牌背后的媒体来源。
#[derive(Debug, Clone)]
pub(crate) enum StreamSource {
    /// 本机绝对路径文件。
    File {
        /// 文件路径。
        path: PathBuf,
        /// 文件大小（字节）。
        size: u64,
    },
    /// 本机 `127.0.0.1` 回环代理 URL（例如 VFS / Jellyfin / Plex）。
    Loopback {
        /// 回环 URL（绝不含凭据）。
        url: String,
    },
}

/// 一条已签发的局域网流。
#[derive(Debug, Clone)]
#[allow(dead_code)]
pub(crate) struct StreamEntry {
    /// 媒体跨设备 ID。
    pub uid: String,
    /// 标题。
    pub title: String,
    /// 副标题。
    pub subtitle: Option<String>,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 来源。
    pub source: StreamSource,
    /// 扩展名（小写、不含点）。
    pub extension: String,
    /// MIME 类型。
    pub content_type: String,
    /// 本地封面路径（可选）。
    pub artwork: Option<PathBuf>,
    /// 签发时间。
    pub created_at: Instant,
}

/// 流令牌表。
#[derive(Default)]
pub(crate) struct StreamTokens {
    map: Mutex<HashMap<String, StreamEntry>>,
}

impl StreamTokens {
    /// 签发一个新的流令牌。
    pub(crate) fn issue(&self, entry: StreamEntry) -> Result<String> {
        let mut map = self
            .map
            .lock()
            .map_err(|_| FiraError::internal("stream tokens poisoned"))?;
        let now = Instant::now();
        map.retain(|_, e| now.duration_since(e.created_at) < TOKEN_TTL);
        let token = crypto::random_hex(16)?;
        map.insert(token.clone(), entry);
        Ok(token)
    }

    /// 查询令牌（过期返回 `None`）。
    pub(crate) fn lookup(&self, token: &str) -> Option<StreamEntry> {
        let map = self.map.lock().ok()?;
        map.get(token)
            .filter(|e| e.created_at.elapsed() < TOKEN_TTL)
            .cloned()
    }

    /// 显式吊销一条局域网流令牌（在停止投放或切换视频时释放句柄）。
    pub(crate) fn revoke(&self, token: &str) -> bool {
        self.map
            .lock()
            .ok()
            .and_then(|mut map| map.remove(token))
            .is_some()
    }
}

/// 局域网流服务句柄（懒启动）。
#[derive(Default)]
pub(crate) struct LanStreamHub {
    tokens: Arc<StreamTokens>,
    running: tokio::sync::Mutex<Option<u16>>,
}

impl LanStreamHub {
    /// 启动 HTTP 服务（幂等），返回监听端口。
    pub(crate) async fn ensure_started(&self) -> Result<u16> {
        let mut guard = self.running.lock().await;
        if let Some(port) = *guard {
            return Ok(port);
        }
        let listener = TcpListener::bind("0.0.0.0:0").await?;
        let port = listener.local_addr()?.port();
        let tokens = self.tokens.clone();
        tokio::spawn(async move {
            loop {
                match listener.accept().await {
                    Ok((stream, _addr)) => {
                        let tokens = tokens.clone();
                        tokio::spawn(async move {
                            serve_connection(stream, tokens).await;
                        });
                    }
                    Err(e) => {
                        tracing::warn!(target: "fira_connect::stream", error = %e, "accept failed");
                        tokio::time::sleep(Duration::from_millis(100)).await;
                    }
                }
            }
        });
        *guard = Some(port);
        tracing::info!(target: "fira_connect::stream", port, "LAN media stream listening");
        Ok(port)
    }

    /// 签发局域网流令牌。
    pub(crate) fn issue(&self, entry: StreamEntry) -> Result<String> {
        self.tokens.issue(entry)
    }

    /// 显式吊销局域网流令牌。
    pub(crate) fn revoke(&self, token: &str) -> bool {
        self.tokens.revoke(token)
    }

    /// 令牌表（测试与诊断用）。
    #[allow(dead_code)]
    pub(crate) fn tokens(&self) -> Arc<StreamTokens> {
        self.tokens.clone()
    }
}

/// 根据文件路径猜扩展名（给对方的解码器做探测提示）。
pub(crate) fn extension_of(path: &str) -> Option<String> {
    let name = path.rsplit(['/', '\\']).next()?;
    let (_, ext) = name.rsplit_once('.')?;
    let ext = ext.trim().to_ascii_lowercase();
    (!ext.is_empty() && ext.len() <= 5 && ext.bytes().all(|b| b.is_ascii_alphanumeric()))
        .then_some(ext)
}

/// 从 URI 或容器字段解析播放用的扩展名。
pub(crate) fn extension_from_uri_or_container(container: &str, uri: &str) -> String {
    let clean = container
        .trim()
        .trim_start_matches('.')
        .to_ascii_lowercase();
    if !clean.is_empty() && clean.len() <= 5 && clean.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return clean;
    }
    let without_query = uri.split(['?', '#']).next().unwrap_or(uri);
    extension_of(without_query).unwrap_or_else(|| "mp4".to_string())
}

/// 视频容器扩展名 → MIME。
pub(crate) fn content_type_for_extension(ext: &str) -> &'static str {
    match ext.to_ascii_lowercase().as_str() {
        "mp4" | "m4v" => "video/mp4",
        "mkv" => "video/x-matroska",
        "webm" => "video/webm",
        "mov" => "video/quicktime",
        "avi" => "video/x-msvideo",
        "ts" | "m2ts" | "mts" => "video/mp2t",
        "wmv" => "video/x-ms-wmv",
        "flv" => "video/x-flv",
        "mpg" | "mpeg" => "video/mpeg",
        "3gp" => "video/3gpp",
        "ogv" | "ogg" => "video/ogg",
        _ => "application/octet-stream",
    }
}

fn image_content_type(path: &str) -> &'static str {
    match extension_of(path).as_deref() {
        Some("png") => "image/png",
        Some("webp") => "image/webp",
        Some("gif") => "image/gif",
        _ => "image/jpeg",
    }
}

/// 解析 `bytes=a-b` / `bytes=a-` / `bytes=-n`。
fn parse_range(header: &str, total: u64) -> Option<(u64, u64)> {
    let spec = header.trim().strip_prefix("bytes=")?;
    let spec = spec.split(',').next()?.trim();
    let (a, b) = spec.split_once('-')?;
    if total == 0 {
        return None;
    }
    let (start, end) = if a.is_empty() {
        let n: u64 = b.parse().ok()?;
        if n == 0 {
            return None;
        }
        (total.saturating_sub(n), total - 1)
    } else {
        let start: u64 = a.parse().ok()?;
        let end = if b.is_empty() {
            total - 1
        } else {
            b.parse::<u64>().ok()?.min(total - 1)
        };
        (start, end)
    };
    (start <= end && start < total).then_some((start, end))
}

struct HttpRequest {
    method: String,
    path: String,
    range: Option<String>,
}

async fn read_head(stream: &mut TcpStream) -> Result<HttpRequest> {
    let mut buf = Vec::with_capacity(1024);
    let mut chunk = [0u8; 1024];
    let head_end = loop {
        let n = stream.read(&mut chunk).await?;
        if n == 0 {
            return Err(FiraError::invalid("connection closed"));
        }
        buf.extend_from_slice(&chunk[..n]);
        if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos + 4;
        }
        if buf.len() > 16 * 1024 {
            return Err(FiraError::invalid("request head too large"));
        }
    };
    let text = String::from_utf8_lossy(&buf[..head_end]);
    let mut lines = text.split("\r\n");
    let mut first = lines.next().unwrap_or_default().split_whitespace();
    let method = first.next().unwrap_or_default().to_string();
    let path = first.next().unwrap_or_default().to_string();
    let mut range = None;
    for line in lines {
        if let Some((k, v)) = line.split_once(':') {
            if k.trim().eq_ignore_ascii_case("range") {
                range = Some(v.trim().to_string());
            }
        }
    }
    Ok(HttpRequest {
        method,
        path,
        range,
    })
}

async fn respond_status(stream: &mut TcpStream, status: &str) {
    let _ = stream
        .write_all(
            format!(
                "HTTP/1.1 {status}\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
            )
            .as_bytes(),
        )
        .await;
}

pub(crate) async fn serve_connection(mut stream: TcpStream, tokens: Arc<StreamTokens>) {
    let req = match tokio::time::timeout(Duration::from_secs(10), read_head(&mut stream)).await {
        Ok(Ok(req)) => req,
        _ => return,
    };
    if req.method == "OPTIONS" {
        let _ = stream
            .write_all(
                b"HTTP/1.1 204 No Content\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: Range\r\nAccess-Control-Allow-Methods: GET, HEAD, OPTIONS\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
            )
            .await;
        return;
    }
    if req.method != "GET" && req.method != "HEAD" {
        respond_status(&mut stream, "405 Method Not Allowed").await;
        return;
    }
    if let Some(rest) = req.path.strip_prefix("/artwork/") {
        let token = rest.split(['.', '?']).next().unwrap_or_default();
        serve_artwork(&mut stream, &tokens, token, req.method == "HEAD").await;
        return;
    }
    let token = req
        .path
        .strip_prefix("/stream/")
        .map(|t| t.split(['.', '?']).next().unwrap_or_default())
        .unwrap_or_default();
    let Some(entry) = tokens.lookup(token) else {
        respond_status(&mut stream, "404 Not Found").await;
        return;
    };
    let head_only = req.method == "HEAD";
    let result = match &entry.source {
        StreamSource::File { path, size } => {
            serve_file(
                &mut stream,
                path,
                *size,
                &entry.content_type,
                req.range,
                head_only,
            )
            .await
        }
        StreamSource::Loopback { url } => {
            serve_loopback(&mut stream, url, req.range, head_only).await
        }
    };
    if let Err(e) = result {
        tracing::debug!(target: "fira_connect::stream", error = %e, "stream ended with error");
    }
}

async fn serve_artwork(
    stream: &mut TcpStream,
    tokens: &StreamTokens,
    token: &str,
    head_only: bool,
) {
    let Some(entry) = tokens.lookup(token) else {
        respond_status(stream, "404 Not Found").await;
        return;
    };
    let Some(path) = entry.artwork else {
        respond_status(stream, "404 Not Found").await;
        return;
    };
    let bytes = match tokio::fs::read(&path).await {
        Ok(b) if !b.is_empty() => b,
        _ => {
            respond_status(stream, "404 Not Found").await;
            return;
        }
    };
    let head = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        image_content_type(&path.to_string_lossy()),
        bytes.len()
    );
    if stream.write_all(head.as_bytes()).await.is_err() || head_only {
        return;
    }
    let _ = stream.write_all(&bytes).await;
}

async fn write_head(
    stream: &mut TcpStream,
    total: u64,
    range: Option<String>,
    content_type: &str,
) -> Result<Option<(u64, u64)>> {
    let (status, start, end) = match range.as_deref() {
        Some(r) => match parse_range(r, total) {
            Some((a, b)) => ("206 Partial Content", a, b),
            None => {
                let msg = format!(
                    "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
                );
                stream.write_all(msg.as_bytes()).await?;
                return Ok(None);
            }
        },
        None => ("200 OK", 0, total.saturating_sub(1)),
    };
    let len = if total == 0 { 0 } else { end - start + 1 };
    let mut head = format!(
        "HTTP/1.1 {status}\r\n\
         Content-Type: {content_type}\r\n\
         Accept-Ranges: bytes\r\n\
         Content-Length: {len}\r\n\
         Access-Control-Allow-Origin: *\r\n\
         transferMode.dlna.org: Streaming\r\n\
         contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n\
         Connection: close\r\n"
    );
    if status.starts_with("206") {
        head.push_str(&format!("Content-Range: bytes {start}-{end}/{total}\r\n"));
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes()).await?;
    Ok((len > 0).then_some((start, end)))
}

async fn serve_file(
    stream: &mut TcpStream,
    path: &std::path::Path,
    reported_size: u64,
    content_type: &str,
    range: Option<String>,
    head_only: bool,
) -> Result<()> {
    let mut file = tokio::fs::File::open(path).await?;
    let meta_size = file.metadata().await?.len();
    let total = if reported_size > 0 {
        reported_size
    } else {
        meta_size
    };
    let Some((start, end)) = write_head(stream, total, range, content_type).await? else {
        return Ok(());
    };
    if head_only {
        return Ok(());
    }
    file.seek(std::io::SeekFrom::Start(start)).await?;
    let mut left = end - start + 1;
    let mut buf = vec![0u8; CHUNK as usize];
    while left > 0 {
        let want = left.min(CHUNK) as usize;
        let n = file.read(&mut buf[..want]).await?;
        if n == 0 {
            break;
        }
        stream.write_all(&buf[..n]).await?;
        left -= n as u64;
    }
    Ok(())
}

fn loopback_http_client() -> Result<&'static reqwest::Client> {
    static CLIENT: OnceLock<std::result::Result<reqwest::Client, String>> = OnceLock::new();
    CLIENT
        .get_or_init(|| {
            reqwest::Client::builder()
                .redirect(reqwest::redirect::Policy::none())
                .connect_timeout(Duration::from_secs(10))
                .read_timeout(Duration::from_secs(30))
                .pool_max_idle_per_host(8)
                .tcp_nodelay(true)
                .build()
                .map_err(|e| e.to_string())
        })
        .as_ref()
        .map_err(|e| FiraError::internal(format!("build loopback cast http client: {e}")))
}

/// 回环代理转发：把已由 Rust 注入认证头的 Range 响应原样送给局域网播放器。
async fn serve_loopback(
    stream: &mut TcpStream,
    url: &str,
    range: Option<String>,
    head_only: bool,
) -> Result<()> {
    let client = loopback_http_client()?;
    let mut req = if head_only {
        client.head(url)
    } else {
        client.get(url)
    };
    if let Some(r) = &range {
        req = req.header("Range", r.as_str());
    }
    let mut resp = req
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.to_string()))?;
    let status = resp.status();
    if !(status.is_success() || status.as_u16() == 206 || status.as_u16() == 416) {
        let msg = format!(
            "HTTP/1.1 {} {}\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n",
            status.as_u16(),
            status.canonical_reason().unwrap_or("Error")
        );
        stream.write_all(msg.as_bytes()).await?;
        return Ok(());
    }
    let mut head = format!(
        "HTTP/1.1 {} {}\r\nConnection: close\r\nAccept-Ranges: bytes\r\nAccess-Control-Allow-Origin: *\r\n\
         transferMode.dlna.org: Streaming\r\n\
         contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n",
        status.as_u16(),
        status.canonical_reason().unwrap_or("OK")
    );
    for name in ["content-type", "content-length", "content-range"] {
        if let Some(v) = resp.headers().get(name).and_then(|v| v.to_str().ok()) {
            head.push_str(&format!("{name}: {v}\r\n"));
        }
    }
    head.push_str("\r\n");
    stream.write_all(head.as_bytes()).await?;
    if head_only {
        return Ok(());
    }
    while let Some(chunk) = resp
        .chunk()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.to_string()))?
    {
        stream.write_all(&chunk).await?;
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    #[test]
    fn ranges_parse_and_clamp() {
        assert_eq!(parse_range("bytes=0-", 100), Some((0, 99)));
        assert_eq!(parse_range("bytes=10-19", 100), Some((10, 19)));
        assert_eq!(parse_range("bytes=90-200", 100), Some((90, 99)));
        assert_eq!(parse_range("bytes=-10", 100), Some((90, 99)));
        assert_eq!(parse_range("bytes=100-", 100), None);
        assert_eq!(parse_range("bytes=-0", 100), None);
        assert_eq!(parse_range("items=0-1", 100), None);
    }

    #[test]
    fn extensions_and_mime_are_guessed() {
        assert_eq!(extension_of("Dune.2021.MKV").as_deref(), Some("mkv"));
        assert_eq!(extension_of("noext"), None);
        assert_eq!(
            extension_from_uri_or_container("", "http://127.0.0.1:1/stream/a.webm?x=1"),
            "webm"
        );
        assert_eq!(
            extension_from_uri_or_container("mkv", "http://x/a.mp4"),
            "mkv"
        );
        assert_eq!(content_type_for_extension("MKV"), "video/x-matroska");
        assert_eq!(content_type_for_extension("mp4"), "video/mp4");
    }

    fn file_entry(path: &std::path::Path) -> StreamEntry {
        StreamEntry {
            uid: "uid".into(),
            title: "Movie".into(),
            subtitle: None,
            duration_ms: 1000,
            source: StreamSource::File {
                path: path.to_path_buf(),
                size: 0,
            },
            extension: "mp4".into(),
            content_type: "video/mp4".into(),
            artwork: None,
            created_at: Instant::now(),
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn tokens_issue_lookup_and_serve_range() {
        let dir = std::env::temp_dir().join(format!("fira-stream-test-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let file = dir.join("clip.mp4");
        std::fs::write(&file, b"0123456789abcdef").unwrap();
        let hub = LanStreamHub::default();
        let port = hub.ensure_started().await.unwrap();
        let token = hub.issue(file_entry(&file)).unwrap();
        assert_eq!(token.len(), 32);
        assert_eq!(hub.tokens().lookup(&token).unwrap().title, "Movie");
        assert!(hub.tokens().lookup("nope").is_none());

        use std::io::{Read, Write};
        let mut socket = std::net::TcpStream::connect(("127.0.0.1", port)).unwrap();
        socket
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        socket
            .write_all(
                format!("GET /stream/{token}.mp4 HTTP/1.1\r\nHost: x\r\nRange: bytes=4-7\r\n\r\n")
                    .as_bytes(),
            )
            .unwrap();
        let mut response = Vec::new();
        socket.read_to_end(&mut response).unwrap();
        let text = String::from_utf8_lossy(&response);
        assert!(text.starts_with("HTTP/1.1 206"), "{text}");
        assert!(text.contains("Content-Range: bytes 4-7/16"), "{text}");
        assert!(text.ends_with("4567"), "{text}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
