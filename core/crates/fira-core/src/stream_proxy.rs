// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 本机回环 HTTP Range 代理（`127.0.0.1:0`）—— Phase 0 旗舰架构模块。
//!
//! 职责：
//! 1. 将 `fira-vfs` 覆盖的 SMB2/3、WebDAV（OpenList/Alist）、NFSv3、SFTP 与远程媒体流统一映射为
//!    仅本机可访问的 `http://127.0.0.1:<port>/stream/<token>/<filename>` 与 `/sub/<token>/<filename>`；
//! 2. 全量凭据留在 Rust 内存，一次性 128 位 CSPRNG 令牌带 TTL，杜绝日志泄露密码或跨路径访问；
//! 3. 严格支持 RFC 9110 `HEAD` / `GET`、`Accept-Ranges: bytes`、`200 OK`、`206 Partial Content`、`416`；
//! 4. 512 KiB 分块 + 有界预读通道（默认超前 4 MiB）流式喂给 `libmpv`，实现高流畅度 4K Seek。

use axum::body::Body;
use axum::extract::{Path as AxumPath, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::Router;
use bytes::Bytes;
use fira_types::{FiraError, Result};
use fira_vfs::{Vfs, VfsPath};
use ring::rand::{SecureRandom, SystemRandom};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::mpsc;

/// 每个流令牌的有效期（12 小时）。
const TOKEN_TTL: Duration = Duration::from_secs(12 * 3600);
/// 每次从 VFS 拉取的分块大小（512 KiB 兼顾 SMB/WebDAV 吞吐与 Seek 响应）。
const READ_CHUNK_SIZE: u64 = 512 * 1024;
/// 后台预读缓冲通道槽数（8 × 512 KiB = 4 MiB 超前缓冲）。
const PREFETCH_SLOTS: usize = 8;

struct RegisteredStream {
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
    size: u64,
    content_type: &'static str,
    created_at: Instant,
}

#[derive(Clone)]
struct ProxyState {
    tokens: Arc<Mutex<HashMap<String, RegisteredStream>>>,
    rng: Arc<SystemRandom>,
}

/// 仅监听 `127.0.0.1` 随机端口的回环 Range 代理句柄。
#[derive(Clone)]
pub struct LoopbackStreamProxy {
    addr: SocketAddr,
    state: ProxyState,
    _shutdown_tx: Arc<tokio::sync::watch::Sender<bool>>,
}

impl LoopbackStreamProxy {
    /// 启动回环代理服务器（绑定 `127.0.0.1:0`，不对外网暴露）。
    pub async fn start() -> Result<Self> {
        let listener = TcpListener::bind("127.0.0.1:0").await?;
        let addr = listener.local_addr()?;
        let state = ProxyState {
            tokens: Arc::new(Mutex::new(HashMap::new())),
            rng: Arc::new(SystemRandom::new()),
        };
        let (shutdown_tx, mut shutdown_rx) = tokio::sync::watch::channel(false);

        let app = Router::new()
            .route(
                "/stream/{token}/{*filename}",
                get(handle_stream).head(handle_stream),
            )
            .route(
                "/sub/{token}/{*filename}",
                get(handle_stream).head(handle_stream),
            )
            .with_state(state.clone());

        tokio::spawn(async move {
            let server = axum::serve(listener, app).with_graceful_shutdown(async move {
                let _ = shutdown_rx.changed().await;
            });
            if let Err(err) = server.await {
                tracing::warn!(target: "fira_core::stream_proxy", error = %err, "loopback proxy exited");
            }
        });

        tracing::info!(target: "fira_core::stream_proxy", port = addr.port(), "loopback HTTP Range proxy listening");
        Ok(Self {
            addr,
            state,
            _shutdown_tx: Arc::new(shutdown_tx),
        })
    }

    /// 代理监听的本地地址。
    pub fn local_addr(&self) -> SocketAddr {
        self.addr
    }

    /// 为指定 VFS 视频文件签发回环播放地址。
    pub async fn register_video(
        &self,
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
        size_hint: Option<u64>,
    ) -> Result<String> {
        self.register_entry("stream", vfs, path, size_hint).await
    }

    /// 为指定 VFS 外挂字幕文件签发回环访问地址。
    pub async fn register_subtitle(&self, vfs: Arc<dyn Vfs>, path: VfsPath) -> Result<String> {
        self.register_entry("sub", vfs, path, None).await
    }

    async fn register_entry(
        &self,
        prefix: &str,
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
        size_hint: Option<u64>,
    ) -> Result<String> {
        let size = match size_hint {
            Some(s) if s > 0 => s,
            _ => vfs.stat(&path).await?.size,
        };
        let file_name = path.file_name().unwrap_or("media.bin");
        let content_type = mime_for_filename(file_name);
        let token = random_hex_token(&self.state.rng)?;

        {
            let mut map = self
                .state
                .tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy token map poisoned"))?;
            let now = Instant::now();
            map.retain(|_, v| now.duration_since(v.created_at) < TOKEN_TTL);
            map.insert(
                token.clone(),
                RegisteredStream {
                    vfs,
                    path: path.clone(),
                    size,
                    content_type,
                    created_at: now,
                },
            );
        }

        let encoded_name =
            percent_encoding::utf8_percent_encode(file_name, percent_encoding::NON_ALPHANUMERIC);
        Ok(format!(
            "http://127.0.0.1:{}/{prefix}/{token}/{encoded_name}",
            self.addr.port()
        ))
    }
}

async fn handle_stream(
    method: Method,
    State(state): State<ProxyState>,
    AxumPath((token, _filename)): AxumPath<(String, String)>,
    headers: HeaderMap,
) -> Response {
    let entry = {
        let Ok(map) = state.tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        map.get(&token)
            .filter(|e| e.created_at.elapsed() < TOKEN_TTL)
            .map(|e| (e.vfs.clone(), e.path.clone(), e.size, e.content_type))
    };

    let Some((vfs, path, total_size, content_type)) = entry else {
        return StatusCode::NOT_FOUND.into_response();
    };

    let range_header = headers.get(header::RANGE).and_then(|v| v.to_str().ok());

    let (status, start, end) = if let Some(raw_range) = range_header {
        match parse_byte_range(raw_range, total_size) {
            Some((s, e)) => (StatusCode::PARTIAL_CONTENT, s, e),
            None => {
                let mut resp = StatusCode::RANGE_NOT_SATISFIABLE.into_response();
                if let Ok(val) = format!("bytes */{total_size}").parse() {
                    resp.headers_mut().insert(header::CONTENT_RANGE, val);
                }
                return resp;
            }
        }
    } else if total_size == 0 {
        (StatusCode::OK, 0, 0)
    } else {
        (StatusCode::OK, 0, total_size - 1)
    };

    let content_len = if total_size == 0 {
        0
    } else {
        end.saturating_sub(start) + 1
    };

    let mut builder = Response::builder()
        .status(status)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_LENGTH, content_len.to_string())
        .header(header::CACHE_CONTROL, "no-store");

    if status == StatusCode::PARTIAL_CONTENT {
        builder = builder.header(
            header::CONTENT_RANGE,
            format!("bytes {start}-{end}/{total_size}"),
        );
    }

    if method == Method::HEAD || content_len == 0 {
        return builder
            .body(Body::empty())
            .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
    }

    // 启动独立预读任务，按 512 KiB 连续拉取并写入有界通道，避免阻塞消费端。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut cursor = start;
        let stop_exclusive = end + 1;
        while cursor < stop_exclusive {
            let next_end = cursor.saturating_add(READ_CHUNK_SIZE).min(stop_exclusive);
            match vfs.read_range(&path, cursor..next_end).await {
                Ok(chunk) if chunk.is_empty() => break,
                Ok(chunk) => {
                    let n = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        // 下游（如 mpv Seek 中断旧连接）已关闭，立即优雅退出。
                        break;
                    }
                    cursor = cursor.saturating_add(n);
                }
                Err(err) => {
                    tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs chunk read failed");
                    let _ = tx.send(Err(std::io::Error::other(err.to_string()))).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold(rx, |mut rx| async move {
        rx.recv().await.map(|item| (item, rx))
    });

    builder
        .body(Body::from_stream(stream))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

/// 解析 HTTP `Range: bytes=start-end` / `bytes=start-` / `bytes=-suffix`。
pub fn parse_byte_range(header: &str, total: u64) -> Option<(u64, u64)> {
    if total == 0 {
        return None;
    }
    let spec = header.trim().strip_prefix("bytes=")?;
    let first = spec.split(',').next()?.trim();
    let (a, b) = first.split_once('-')?;
    let (start, end) = if a.is_empty() {
        let suffix: u64 = b.parse().ok()?;
        if suffix == 0 {
            return None;
        }
        (total.saturating_sub(suffix), total - 1)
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

fn random_hex_token(rng: &SystemRandom) -> Result<String> {
    let mut buf = [0u8; 16];
    rng.fill(&mut buf)
        .map_err(|_| FiraError::internal("failed to generate stream token"))?;
    Ok(hex::encode(buf))
}

fn mime_for_filename(name: &str) -> &'static str {
    let ext = name
        .rsplit_once('.')
        .map(|(_, e)| e.to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "mkv" => "video/x-matroska",
        "mp4" | "m4v" => "video/mp4",
        "mov" => "video/quicktime",
        "webm" => "video/webm",
        "ts" | "m2ts" => "video/mp2t",
        "avi" => "video/x-msvideo",
        "flv" => "video/x-flv",
        "ass" | "ssa" => "text/x-ssa; charset=utf-8",
        "srt" => "application/x-subrip; charset=utf-8",
        "vtt" => "text/vtt; charset=utf-8",
        _ => "application/octet-stream",
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_vfs::LocalVfs;

    #[tokio::test]
    async fn serves_full_and_partial_ranges_over_loopback() {
        let dir = std::env::temp_dir().join(format!("fira_proxy_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        let payload: Vec<u8> = (0..1_200_000u32).map(|i| (i % 251) as u8).collect();
        std::fs::write(dir.join("sample.mkv"), &payload).expect("write");

        let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
        let proxy = LoopbackStreamProxy::start().await.expect("start proxy");
        let url = proxy
            .register_video(vfs, VfsPath::parse("sample.mkv").expect("path"), None)
            .await
            .expect("register");

        let client = reqwest::Client::new();
        // 1. HEAD
        let head = client.head(&url).send().await.expect("head");
        assert_eq!(head.status(), StatusCode::OK);
        assert_eq!(
            head.headers()
                .get(header::ACCEPT_RANGES)
                .and_then(|v| v.to_str().ok()),
            Some("bytes")
        );

        // 2. Partial Range (206)
        let part = client
            .get(&url)
            .header(header::RANGE, "bytes=1000-600999")
            .send()
            .await
            .expect("range get");
        assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
        let body = part.bytes().await.expect("bytes");
        assert_eq!(body.len(), 600_000);
        assert_eq!(&body[..], &payload[1000..601000]);

        // 3. Invalid Range (416)
        let bad = client
            .get(&url)
            .header(header::RANGE, "bytes=99999999-100000000")
            .send()
            .await
            .expect("bad range");
        assert_eq!(bad.status(), StatusCode::RANGE_NOT_SATISFIABLE);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
