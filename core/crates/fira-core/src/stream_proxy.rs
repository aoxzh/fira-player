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
//! 4. 1 MiB 分块 + 有界预读通道（默认超前 16 MiB）+ 16 MiB 热块 LRU 缓存，消除 4K HDR 原盘 Seek 与
//!    容器头尾索引（MKV Cues / MP4 moov）重复回源延迟，实现高流畅度 4K 播放与秒级拖动。
//!
//! 对于 Jellyfin / Emby / Plex 等媒体服务器，代理在服务端注入 `X-Emby-Token` / `X-Plex-Token`
//! 请求头并转发 Range，本机 `libmpv` 始终只看到无凭据的 `127.0.0.1` URL。

use axum::body::Body;
use axum::extract::{Path as AxumPath, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::Router;
use bytes::Bytes;
use fira_types::{FiraError, Result};
use fira_vfs::{Vfs, VfsPath};
use futures_util::StreamExt;
use ring::rand::{SecureRandom, SystemRandom};
use std::collections::{HashMap, VecDeque};
use std::net::SocketAddr;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::mpsc;

/// 每个流令牌的有效期（12 小时）。
const TOKEN_TTL: Duration = Duration::from_secs(12 * 3600);
/// 每次从 VFS 拉取的分块大小（桌面 1 MiB 提升 4K 原盘吞吐；移动端 512 KiB 降低内存峰值与首帧延迟）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const READ_CHUNK_SIZE: u64 = 1024 * 1024;
#[cfg(any(target_os = "android", target_os = "ios"))]
const READ_CHUNK_SIZE: u64 = 512 * 1024;
/// 后台预读缓冲通道槽数（桌面 16×1 MiB = 16 MiB；移动端 12×512 KiB = 6 MiB 兼顾 4K 100Mbps+ 与内存占用）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const PREFETCH_SLOTS: usize = 16;
#[cfg(any(target_os = "android", target_os = "ios"))]
const PREFETCH_SLOTS: usize = 12;
/// 上游 HTTP 流后台预读缓冲通道槽数（解耦上游网络抖动与 libmpv 解复用节奏，防止卡顿与声画不同步）。
const HTTP_PREFETCH_SLOTS: usize = 32;
/// 热块缓存对齐粒度（256 KiB，专为 mpv 头尾探测与 MKV Cues / MP4 moov 随机 Seek 设计）。
const CACHE_BLOCK_SIZE: u64 = 256 * 1024;
/// 全局热块缓存上限（桌面 64×256 KiB = 16 MiB；移动端 32×256 KiB = 8 MiB）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const CACHE_MAX_BLOCKS: usize = 64;
#[cfg(any(target_os = "android", target_os = "ios"))]
const CACHE_MAX_BLOCKS: usize = 32;
/// 仅对长度 <= 2 MiB 的小范围随机读取走热块缓存，顺序大流直通预读通道避免污染缓存。
const CACHEABLE_RANGE_MAX_BYTES: u64 = 2 * 1024 * 1024;
/// 远端流大小探测单次超时（2.5 秒，避免防盗链 CDN 丢弃 HEAD 时阻塞起播）。
const UPSTREAM_PROBE_TIMEOUT: Duration = Duration::from_millis(2500);

#[derive(Default)]
struct BlockLruCache {
    blocks: HashMap<(String, u64), Bytes>,
    order: VecDeque<(String, u64)>,
}

impl BlockLruCache {
    fn get(&mut self, token: &str, block_idx: u64) -> Option<Bytes> {
        let key = (token.to_string(), block_idx);
        let hit = self.blocks.get(&key).cloned()?;
        if let Some(pos) = self.order.iter().position(|k| k == &key) {
            self.order.remove(pos);
        }
        self.order.push_back(key);
        Some(hit)
    }

    fn insert(&mut self, token: &str, block_idx: u64, data: Bytes) {
        let key = (token.to_string(), block_idx);
        if self.blocks.contains_key(&key) {
            if let Some(pos) = self.order.iter().position(|k| k == &key) {
                self.order.remove(pos);
            }
        } else {
            while self.blocks.len() >= CACHE_MAX_BLOCKS {
                if let Some(oldest) = self.order.pop_front() {
                    self.blocks.remove(&oldest);
                } else {
                    break;
                }
            }
        }
        self.blocks.insert(key.clone(), data);
        self.order.push_back(key);
    }
}

/// 文本字幕自动转码 UTF-8 允许的最大字节数（16 MiB；超过或二进制字幕如 `.sup`/`.sub`/`.idx` 原样透传）。
const MAX_TRANSCODE_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;
/// 单个 HLS 流保留的最大改写子 URL 条目数（超过后仅按 FIFO 淘汰最早的非清单/非密钥分片）。
const MAX_HLS_SUB_URLS: usize = 8192;

/// 有界 HLS 子 URL 映射表：采用 FIFO 淘汰最早的分片条目，保留最近条目以及活跃 `.m3u8`/`.key` URL。
struct HlsSubUrlTable {
    map: HashMap<String, String>,
    segment_fifo: VecDeque<String>,
    pinned_fifo: VecDeque<String>,
    max_entries: usize,
}

impl Default for HlsSubUrlTable {
    fn default() -> Self {
        Self::with_limit(MAX_HLS_SUB_URLS)
    }
}

impl HlsSubUrlTable {
    fn with_limit(max_entries: usize) -> Self {
        Self {
            map: HashMap::new(),
            segment_fifo: VecDeque::new(),
            pinned_fifo: VecDeque::new(),
            max_entries: max_entries.max(1),
        }
    }

    fn get(&self, sub_id: &str) -> Option<&String> {
        self.map.get(sub_id)
    }

    fn insert(&mut self, sub_id: String, url: String) {
        let is_pinned = sub_id.ends_with(".m3u8") || sub_id.ends_with(".key");
        if self.map.contains_key(&sub_id) {
            self.map.insert(sub_id, url);
            return;
        }
        while self.map.len() >= self.max_entries {
            if let Some(oldest_seg) = self.segment_fifo.pop_front() {
                self.map.remove(&oldest_seg);
            } else if let Some(oldest_pinned) = self.pinned_fifo.pop_front() {
                self.map.remove(&oldest_pinned);
            } else {
                break;
            }
        }
        self.map.insert(sub_id.clone(), url);
        if is_pinned {
            self.pinned_fifo.push_back(sub_id);
        } else {
            self.segment_fifo.push_back(sub_id);
        }
    }
}

/// 虚拟拼接流（蓝光多片段 `.m2ts` 无缝播放）的单个片段元数据。
#[derive(Clone)]
struct ConcatSegment {
    path: VfsPath,
    offset: u64,
    size: u64,
}

#[derive(Clone)]
enum StreamBacking {
    Vfs {
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
    },
    /// 按序虚拟拼接多个 VFS 文件（专为蓝光无缝分支多片段 `.m2ts` 设计，对播放器暴露为单一可 Range Seek 的 `video/mp2t` 流）。
    Concat {
        vfs: Arc<dyn Vfs>,
        segments: Arc<[ConcatSegment]>,
    },
    /// 内存静态字节（用于已自动转码为 UTF-8 的非 UTF-8 外挂文本字幕）。
    Memory {
        bytes: Bytes,
    },
    Http {
        client: reqwest::Client,
        url: String,
        headers: Vec<(String, String)>,
    },
    Hls {
        client: reqwest::Client,
        url: String,
        headers: Vec<(String, String)>,
        sub_urls: Arc<Mutex<HlsSubUrlTable>>,
        next_sub_id: Arc<std::sync::atomic::AtomicU64>,
    },
}

#[derive(Clone)]
struct RegisteredStream {
    backing: StreamBacking,
    size: u64,
    content_type: &'static str,
    created_at: Instant,
}

#[derive(Clone)]
struct ProxyState {
    tokens: Arc<Mutex<HashMap<String, RegisteredStream>>>,
    block_cache: Arc<Mutex<BlockLruCache>>,
    rng: Arc<SystemRandom>,
    http_no_redirect: reqwest::Client,
    http_follow_redirect: reqwest::Client,
    http_no_redirect_insecure: Arc<OnceLock<reqwest::Client>>,
    http_follow_redirect_insecure: Arc<OnceLock<reqwest::Client>>,
}

impl ProxyState {
    fn client_no_redirect(&self, allow_insecure_tls: bool) -> Result<reqwest::Client> {
        if !allow_insecure_tls {
            return Ok(self.http_no_redirect.clone());
        }
        if let Some(existing) = self.http_no_redirect_insecure.get() {
            return Ok(existing.clone());
        }
        let built = build_pooled_http_client(reqwest::redirect::Policy::none(), true)?;
        Ok(self.http_no_redirect_insecure.get_or_init(|| built).clone())
    }

    fn client_follow_redirect(&self, allow_insecure_tls: bool) -> Result<reqwest::Client> {
        if !allow_insecure_tls {
            return Ok(self.http_follow_redirect.clone());
        }
        if let Some(existing) = self.http_follow_redirect_insecure.get() {
            return Ok(existing.clone());
        }
        let built = build_pooled_http_client(reqwest::redirect::Policy::limited(5), true)?;
        Ok(self
            .http_follow_redirect_insecure
            .get_or_init(|| built)
            .clone())
    }
}

fn build_pooled_http_client(
    redirect: reqwest::redirect::Policy,
    allow_insecure_tls: bool,
) -> Result<reqwest::Client> {
    let mut builder = reqwest::Client::builder()
        .redirect(redirect)
        .connect_timeout(Duration::from_secs(10))
        .read_timeout(Duration::from_secs(30))
        .pool_max_idle_per_host(16)
        .pool_idle_timeout(Duration::from_secs(90))
        .tcp_nodelay(true)
        .tcp_keepalive(Duration::from_secs(30));
    if allow_insecure_tls {
        builder = builder.danger_accept_invalid_certs(true);
    }
    builder
        .build()
        .map_err(|e| FiraError::internal(format!("build pooled stream proxy client: {e}")))
}

/// 为每个入站回环连接显式启用 `TCP_NODELAY`，消除 Nagle 延迟导致的 Seek / HLS / 字幕微卡顿。
struct NoDelayTcpListener(TcpListener);

impl axum::serve::Listener for NoDelayTcpListener {
    type Io = tokio::net::TcpStream;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            match self.0.accept().await {
                Ok((stream, addr)) => {
                    let _ = stream.set_nodelay(true);
                    return (stream, addr);
                }
                Err(err) => {
                    tracing::debug!(target: "fira_core::stream_proxy", error = %err, "loopback accept error");
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
            }
        }
    }

    fn local_addr(&self) -> std::io::Result<Self::Addr> {
        self.0.local_addr()
    }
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
        let listener = NoDelayTcpListener(TcpListener::bind("127.0.0.1:0").await?);
        let addr = listener.0.local_addr()?;
        let state = ProxyState {
            tokens: Arc::new(Mutex::new(HashMap::new())),
            block_cache: Arc::new(Mutex::new(BlockLruCache::default())),
            rng: Arc::new(SystemRandom::new()),
            http_no_redirect: build_pooled_http_client(reqwest::redirect::Policy::none(), false)?,
            http_follow_redirect: build_pooled_http_client(
                reqwest::redirect::Policy::limited(5),
                false,
            )?,
            http_no_redirect_insecure: Arc::new(OnceLock::new()),
            http_follow_redirect_insecure: Arc::new(OnceLock::new()),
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
            .route(
                "/hls/{token}/{sub_id}",
                get(handle_hls_sub).head(handle_hls_sub),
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
        let size = match size_hint {
            Some(s) if s > 0 => s,
            _ => vfs.stat(&path).await?.size,
        };
        let file_name = path.file_name().unwrap_or("media.bin").to_string();
        let content_type = mime_for_filename(&file_name);
        let backing = StreamBacking::Vfs { vfs, path };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &file_name,
            },
        )
    }

    /// 为多片段 VFS 视频（如蓝光无缝分支的多个 `BDMV/STREAM/XXXXX.m2ts`）签发单一无缝回环播放地址。
    ///
    /// 对下游 `libmpv` 表现为单一连续的 `video/mp2t` 流，完整支持跨片段边界的 RFC 9110 `HEAD` / `GET` / `Range: bytes=A-B`。
    pub async fn register_concat_video(
        &self,
        vfs: Arc<dyn Vfs>,
        segments: Vec<(VfsPath, Option<u64>)>,
        file_name: Option<String>,
    ) -> Result<String> {
        if segments.is_empty() {
            return Err(FiraError::invalid(
                "concat stream requires at least one segment",
            ));
        }
        let mut built = Vec::with_capacity(segments.len());
        let mut offset = 0u64;
        for (path, size_hint) in segments {
            let size = match size_hint {
                Some(s) if s > 0 => s,
                _ => vfs.stat(&path).await?.size,
            };
            if size == 0 {
                continue;
            }
            built.push(ConcatSegment { path, offset, size });
            offset = offset.saturating_add(size);
        }
        if built.is_empty() || offset == 0 {
            return Err(FiraError::not_found(
                "concat stream segments are empty or missing",
            ));
        }
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "bluray_title.m2ts".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Concat {
            vfs,
            segments: Arc::from(built),
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size: offset,
                content_type,
                file_name: &name,
            },
        )
    }

    /// 为指定 VFS 外挂字幕文件签发回环访问地址。
    ///
    /// 对于文本字幕格式（`.srt`/`.ass`/`.ssa`/`.vtt`/`.lrc`）且大小 ≤ 16 MiB，
    /// 会自动探测并转码 GB18030/GBK/UTF-16LE/BE/Shift-JIS 等非 UTF-8 编码为干净 UTF-8，
    /// 彻底避免 `libmpv` 在 NAS 外挂中文字幕上出现乱码；二进制字幕（`.sup`/`.sub`/`.idx`）及雪碧图原样按需分块传输。
    pub async fn register_subtitle(&self, vfs: Arc<dyn Vfs>, path: VfsPath) -> Result<String> {
        let size = vfs.stat(&path).await?.size;
        let file_name = path.file_name().unwrap_or("subtitle.bin").to_string();
        let content_type = mime_for_filename(&file_name);

        let (backing, effective_size) = if is_text_subtitle_filename(&file_name)
            && size > 0
            && size <= MAX_TRANSCODE_SUBTITLE_BYTES
        {
            match vfs.read_range(&path, 0..size).await {
                Ok(raw) => {
                    let utf8 = fira_enrich::decode_subtitle_bytes(&raw);
                    let bytes = Bytes::from(utf8.into_bytes());
                    let len = bytes.len() as u64;
                    (StreamBacking::Memory { bytes }, len)
                }
                Err(err) => {
                    tracing::debug!(
                        target: "fira_core::stream_proxy",
                        path = %path.as_str(),
                        error = %err,
                        "subtitle pre-read for UTF-8 transcode failed, falling back to streaming VFS"
                    );
                    (StreamBacking::Vfs { vfs, path }, size)
                }
            }
        } else {
            (StreamBacking::Vfs { vfs, path }, size)
        };

        self.insert_stream(
            "sub",
            &TokenSpec {
                backing,
                size: effective_size,
                content_type,
                file_name: &file_name,
            },
        )
    }

    /// 为上游 HTTP 媒体流（Jellyfin / Emby / Plex 等）签发回环播放地址。
    ///
    /// `headers` 中的认证头（如 `X-Emby-Token` / `X-Plex-Token`）只保存在 Rust 内存中，
    /// 不会出现在返回给 `libmpv` 的本地 URL 或日志中。
    pub async fn register_upstream_video(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        size_hint: Option<u64>,
        file_name: Option<String>,
    ) -> Result<String> {
        self.register_upstream_video_with_tls(url, headers, size_hint, file_name, false)
            .await
    }

    /// 为上游 HTTP 媒体流签发回环播放地址，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    pub async fn register_upstream_video_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        size_hint: Option<u64>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let size = match size_hint {
            Some(s) if s > 0 => s,
            _ => probe_upstream_size(&client, &url, &headers)
                .await
                .unwrap_or(0),
        };
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "media.mkv".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Http {
            client,
            url,
            headers,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &name,
            },
        )
    }

    /// 为上游 HTTP 字幕流签发回环访问地址。
    pub async fn register_upstream_subtitle(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
    ) -> Result<String> {
        self.register_upstream_subtitle_with_tls(url, headers, file_name, false)
            .await
    }

    /// 为上游 HTTP 字幕流签发回环访问地址，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    pub async fn register_upstream_subtitle_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "subtitle.srt".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Http {
            client,
            url,
            headers,
        };
        self.insert_stream(
            "sub",
            &TokenSpec {
                backing,
                size: 0,
                content_type,
                file_name: &name,
            },
        )
    }

    /// 为远端 HTTP/HTTPS 视频流或 HLS (`.m3u8`) 播放列表签发本机回环代理地址（支持自定义 `Referer` /
    /// `User-Agent` / `Origin` 等请求头，专供 Kazumi 规则流与防盗链 CDN 播放）。
    ///
    /// - 对 `.mp4`/`.mkv`/`.webm` 等直连流转发 `Range` 并注入自定义请求头；
    /// - 对 `.m3u8` HLS 清单自动将相对/绝对分片与子清单改写回本机回环令牌路径，
    ///   所有分片与密钥拉取均在 Rust 服务端注入请求头，避免 `libmpv` 遭遇 403 或在日志中泄露请求头。
    pub async fn register_remote_http_stream(
        &self,
        url: String,
        headers: Vec<(String, String)>,
    ) -> Result<String> {
        self.register_remote_http_stream_with_tls(url, headers, false)
            .await
    }

    /// 为远端 HTTP/HTTPS 视频流或 HLS (`.m3u8`) 播放列表签发本机回环代理地址，
    /// 并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    pub async fn register_remote_http_stream_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let parsed = reqwest::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid remote stream URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "remote stream URL must use http or https scheme",
            ));
        }

        let sanitized_headers: Vec<(String, String)> = headers
            .into_iter()
            .filter_map(|(k, v)| {
                let key = k.trim().to_string();
                let val = v.trim().to_string();
                if key.is_empty() || val.is_empty() {
                    return None;
                }
                let lower = key.to_ascii_lowercase();
                if matches!(
                    lower.as_str(),
                    "host" | "content-length" | "transfer-encoding" | "connection" | "range"
                ) {
                    return None;
                }
                Some((key, val))
            })
            .collect();

        let client = self.state.client_follow_redirect(allow_insecure_tls)?;

        let file_name = infer_remote_filename(&parsed);
        let is_hls = looks_like_hls_url(&parsed);

        if is_hls {
            let backing = StreamBacking::Hls {
                client,
                url: parsed.to_string(),
                headers: sanitized_headers,
                sub_urls: Arc::new(Mutex::new(HlsSubUrlTable::default())),
                next_sub_id: Arc::new(std::sync::atomic::AtomicU64::new(1)),
            };
            return self.insert_stream(
                "stream",
                &TokenSpec {
                    backing,
                    size: 0,
                    content_type: "application/vnd.apple.mpegurl; charset=utf-8",
                    file_name: &file_name,
                },
            );
        }

        let size = probe_upstream_size(&client, parsed.as_str(), &sanitized_headers)
            .await
            .unwrap_or(0);
        let content_type = mime_for_filename(&file_name);
        let backing = StreamBacking::Http {
            client,
            url: parsed.to_string(),
            headers: sanitized_headers,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &file_name,
            },
        )
    }

    fn insert_stream(&self, prefix: &str, spec: &TokenSpec<'_>) -> Result<String> {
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
                    backing: spec.backing.clone(),
                    size: spec.size,
                    content_type: spec.content_type,
                    created_at: now,
                },
            );
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/{prefix}/{token}/{encoded_name}",
            self.addr.port()
        ))
    }
}

struct TokenSpec<'a> {
    backing: StreamBacking,
    size: u64,
    content_type: &'static str,
    file_name: &'a str,
}

async fn probe_upstream_size(
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
) -> Option<u64> {
    let mut head = client.head(url);
    for (name, value) in headers {
        head = head.header(name, value);
    }
    match head.timeout(UPSTREAM_PROBE_TIMEOUT).send().await {
        Ok(resp) if resp.status().is_success() => {
            if let Some(len) = resp.content_length() {
                if len > 0 {
                    return Some(len);
                }
            }
        }
        Err(err) if err.is_timeout() => {
            // 上游 HEAD 超时时立即回退到零延迟透传，避免叠加第二次探测把起播拖慢数秒
            return None;
        }
        _ => {}
    }
    let mut get = client.get(url).header(header::RANGE, "bytes=0-0");
    for (name, value) in headers {
        get = get.header(name, value);
    }
    let resp = get.timeout(UPSTREAM_PROBE_TIMEOUT).send().await.ok()?;
    if let Some(raw) = resp
        .headers()
        .get(header::CONTENT_RANGE)
        .and_then(|v| v.to_str().ok())
    {
        if let Some((_, total)) = raw.rsplit_once('/') {
            if let Ok(n) = total.trim().parse::<u64>() {
                if n > 0 {
                    return Some(n);
                }
            }
        }
    }
    if resp.status().is_success() && resp.status() != StatusCode::PARTIAL_CONTENT {
        return resp.content_length();
    }
    None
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
            .cloned()
    };

    let Some(entry) = entry else {
        return StatusCode::NOT_FOUND.into_response();
    };

    let range_header = headers.get(header::RANGE).and_then(|v| v.to_str().ok());

    // HLS 清单模式：拉取并改写分片/子清单 URI 到同一令牌下，所有子请求自动注入 Referer/User-Agent。
    if let StreamBacking::Hls {
        ref client,
        ref url,
        headers: ref upstream_headers,
        ref sub_urls,
        ref next_sub_id,
    } = entry.backing
    {
        if method == Method::HEAD {
            return Response::builder()
                .status(StatusCode::OK)
                .header(header::CONTENT_TYPE, entry.content_type)
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::empty())
                .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
        }
        return fetch_and_rewrite_hls(client, url, upstream_headers, &token, sub_urls, next_sub_id)
            .await;
    }

    // 上游流大小未知时退化透传（仍转发 Range 与自定义请求头）。
    if entry.size == 0 && matches!(entry.backing, StreamBacking::Http { .. }) {
        if method == Method::HEAD {
            return Response::builder()
                .status(StatusCode::OK)
                .header(header::CONTENT_TYPE, entry.content_type)
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::empty())
                .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
        }
        return passthrough_upstream(&entry, range_header).await;
    }

    let total_size = entry.size;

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
        .header(header::CONTENT_TYPE, entry.content_type)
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

    let body = match entry.backing {
        StreamBacking::Vfs { vfs, path } => vfs_body(
            vfs,
            path,
            start,
            end,
            total_size,
            token,
            state.block_cache.clone(),
        ),
        StreamBacking::Concat { vfs, segments } => concat_vfs_body(vfs, segments, start, end),
        StreamBacking::Memory { bytes } => {
            let s = usize::try_from(start).unwrap_or(0).min(bytes.len());
            let e_excl = usize::try_from(end.saturating_add(1))
                .unwrap_or(bytes.len())
                .min(bytes.len());
            Body::from(bytes.slice(s..e_excl))
        }
        StreamBacking::Http {
            client,
            url,
            headers: upstream_headers,
        } => match upstream_body(&client, &url, &upstream_headers, start, end).await {
            Ok(body) => body,
            Err(resp) => return resp,
        },
        StreamBacking::Hls { .. } => return StatusCode::INTERNAL_SERVER_ERROR.into_response(),
    };

    builder
        .body(body)
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

fn vfs_body(
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
    start: u64,
    end: u64,
    total_size: u64,
    token: String,
    block_cache: Arc<Mutex<BlockLruCache>>,
) -> Body {
    let range_len = end.saturating_sub(start) + 1;
    let use_cache = range_len <= CACHEABLE_RANGE_MAX_BYTES;
    // 启动独立预读任务：小范围头尾/Seek 索引走 256 KiB 热块 LRU 缓存，大范围顺序流按 1 MiB 预读 16 MiB。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut cursor = start;
        let stop_exclusive = end + 1;
        while cursor < stop_exclusive {
            if tx.is_closed() {
                break;
            }
            if use_cache {
                let block_idx = cursor / CACHE_BLOCK_SIZE;
                let block_start = block_idx * CACHE_BLOCK_SIZE;
                let block_end = block_start.saturating_add(CACHE_BLOCK_SIZE).min(total_size);
                let cached = block_cache
                    .lock()
                    .ok()
                    .and_then(|mut c| c.get(&token, block_idx));
                let block = match cached {
                    Some(b) => b,
                    None => {
                        let read_res = tokio::select! {
                            biased;
                            _ = tx.closed() => break,
                            res = vfs.read_range(&path, block_start..block_end) => res,
                        };
                        match read_res {
                            Ok(b) if b.is_empty() => break,
                            Ok(b) => {
                                if let Ok(mut c) = block_cache.lock() {
                                    c.insert(&token, block_idx, b.clone());
                                }
                                b
                            }
                            Err(err) => {
                                tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs cached block read failed");
                                let _ = tx.send(Err(std::io::Error::other(err.to_string()))).await;
                                break;
                            }
                        }
                    }
                };
                let slice_start = (cursor - block_start) as usize;
                if slice_start >= block.len() {
                    break;
                }
                let want = (stop_exclusive - cursor) as usize;
                let take = want.min(block.len() - slice_start);
                let chunk = block.slice(slice_start..slice_start + take);
                if tx.send(Ok(chunk)).await.is_err() {
                    break;
                }
                cursor = cursor.saturating_add(take as u64);
                continue;
            }

            let next_end = cursor.saturating_add(READ_CHUNK_SIZE).min(stop_exclusive);
            let read_res = tokio::select! {
                biased;
                _ = tx.closed() => break,
                res = vfs.read_range(&path, cursor..next_end) => res,
            };
            match read_res {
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
    Body::from_stream(stream)
}

fn concat_vfs_body(
    vfs: Arc<dyn Vfs>,
    segments: Arc<[ConcatSegment]>,
    start: u64,
    end: u64,
) -> Body {
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut cursor = start;
        let stop_exclusive = end.saturating_add(1);
        // 二分定位包含 `start` 的首个片段
        let mut seg_idx = segments.partition_point(|s| s.offset.saturating_add(s.size) <= cursor);

        while cursor < stop_exclusive && seg_idx < segments.len() {
            if tx.is_closed() {
                break;
            }
            let seg = &segments[seg_idx];
            let seg_end = seg.offset.saturating_add(seg.size);
            if cursor >= seg_end {
                seg_idx += 1;
                continue;
            }
            let local_start = cursor - seg.offset;
            let global_next_end = cursor
                .saturating_add(READ_CHUNK_SIZE)
                .min(seg_end)
                .min(stop_exclusive);
            let local_end = global_next_end - seg.offset;

            let read_res = tokio::select! {
                biased;
                _ = tx.closed() => break,
                res = vfs.read_range(&seg.path, local_start..local_end) => res,
            };
            match read_res {
                Ok(chunk) if chunk.is_empty() => {
                    // 片段提前 EOF 时绝不跳过字节（否则实际发送字节数少于 Content-Length，导致错位/挂起）。
                    tracing::warn!(
                        target: "fira_core::stream_proxy",
                        segment = %seg.path.as_str(),
                        local_start,
                        expected_end = local_end,
                        "concat vfs segment returned unexpected early EOF"
                    );
                    let _ = tx
                        .send(Err(std::io::Error::new(
                            std::io::ErrorKind::UnexpectedEof,
                            format!(
                                "concat segment '{}' ended early at offset {local_start} (expected up to {local_end})",
                                seg.path.as_str()
                            ),
                        )))
                        .await;
                    break;
                }
                Ok(chunk) => {
                    let n = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                    cursor = cursor.saturating_add(n);
                    if cursor >= seg_end {
                        seg_idx += 1;
                    }
                }
                Err(err) => {
                    tracing::debug!(
                        target: "fira_core::stream_proxy",
                        segment = %seg.path.as_str(),
                        error = %err,
                        "concat vfs segment read failed"
                    );
                    let _ = tx.send(Err(std::io::Error::other(err.to_string()))).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold(rx, |mut rx| async move {
        rx.recv().await.map(|item| (item, rx))
    });
    Body::from_stream(stream)
}

async fn upstream_body(
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
    start: u64,
    end: u64,
) -> std::result::Result<Body, Response> {
    let mut req = client
        .get(url)
        .header(header::RANGE, format!("bytes={start}-{end}"));
    for (name, value) in headers {
        req = req.header(name, value);
    }
    let resp = match req.send().await {
        Ok(r) => r,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "upstream request failed");
            return Err(StatusCode::BAD_GATEWAY.into_response());
        }
    };
    let status = resp.status();
    if !(status.is_success() || status == StatusCode::PARTIAL_CONTENT) {
        let mapped = match status {
            StatusCode::NOT_FOUND => StatusCode::NOT_FOUND,
            StatusCode::RANGE_NOT_SATISFIABLE => StatusCode::RANGE_NOT_SATISFIABLE,
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => StatusCode::BAD_GATEWAY,
            _ => StatusCode::BAD_GATEWAY,
        };
        return Err(mapped.into_response());
    }
    if status == StatusCode::OK && start > 0 {
        // 上游忽略了 Range 请求，直接返回了完整响应；避免返回错位数据。
        return Err(StatusCode::BAD_GATEWAY.into_response());
    }
    Ok(http_stream_body(resp))
}

async fn passthrough_upstream(entry: &RegisteredStream, range_header: Option<&str>) -> Response {
    let StreamBacking::Http {
        client,
        url,
        headers,
    } = &entry.backing
    else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let mut req = client.get(url);
    if let Some(range) = range_header {
        req = req.header(header::RANGE, range);
    }
    for (name, value) in headers {
        req = req.header(name, value);
    }
    let resp = match req.send().await {
        Ok(r) => r,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "upstream passthrough failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };
    let upstream_status = resp.status();
    let status = if upstream_status == StatusCode::PARTIAL_CONTENT {
        StatusCode::PARTIAL_CONTENT
    } else if upstream_status.is_success() {
        StatusCode::OK
    } else if upstream_status == StatusCode::RANGE_NOT_SATISFIABLE {
        StatusCode::RANGE_NOT_SATISFIABLE
    } else {
        StatusCode::BAD_GATEWAY
    };
    let mut builder = Response::builder()
        .status(status)
        .header(header::CONTENT_TYPE, entry.content_type)
        .header(header::CACHE_CONTROL, "no-store");
    if let Some(cr) = resp.headers().get(header::CONTENT_RANGE) {
        builder = builder.header(header::CONTENT_RANGE, cr);
    }
    if let Some(cl) = resp.headers().get(header::CONTENT_LENGTH) {
        builder = builder.header(header::CONTENT_LENGTH, cl);
    }
    if let Some(ar) = resp.headers().get(header::ACCEPT_RANGES) {
        builder = builder.header(header::ACCEPT_RANGES, ar);
    }
    builder
        .body(http_stream_body(resp))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

async fn handle_hls_sub(
    method: Method,
    State(state): State<ProxyState>,
    AxumPath((token, sub_id)): AxumPath<(String, String)>,
    headers: HeaderMap,
) -> Response {
    let entry = {
        let Ok(map) = state.tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        map.get(&token)
            .filter(|e| e.created_at.elapsed() < TOKEN_TTL)
            .cloned()
    };

    let Some(entry) = entry else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let StreamBacking::Hls {
        client,
        headers: upstream_headers,
        sub_urls,
        next_sub_id,
        ..
    } = entry.backing
    else {
        return StatusCode::NOT_FOUND.into_response();
    };

    let target_url = {
        let Ok(map) = sub_urls.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        map.get(&sub_id).cloned()
    };
    let Some(target_url) = target_url else {
        return StatusCode::NOT_FOUND.into_response();
    };

    if sub_id.ends_with(".m3u8") {
        if method == Method::HEAD {
            return Response::builder()
                .status(StatusCode::OK)
                .header(
                    header::CONTENT_TYPE,
                    "application/vnd.apple.mpegurl; charset=utf-8",
                )
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::empty())
                .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
        }
        return fetch_and_rewrite_hls(
            &client,
            &target_url,
            &upstream_headers,
            &token,
            &sub_urls,
            &next_sub_id,
        )
        .await;
    }

    let mut req = if method == Method::HEAD {
        client.head(&target_url)
    } else {
        client.get(&target_url)
    };
    if let Some(range) = headers.get(header::RANGE).and_then(|v| v.to_str().ok()) {
        req = req.header(header::RANGE, range);
    }
    for (name, value) in &upstream_headers {
        req = req.header(name, value);
    }
    let resp = match req.send().await {
        Ok(r) => r,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "hls segment request failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };
    let upstream_status = resp.status();
    if !(upstream_status.is_success() || upstream_status == StatusCode::PARTIAL_CONTENT) {
        return StatusCode::BAD_GATEWAY.into_response();
    }
    let content_type = resp
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string)
        .unwrap_or_else(|| mime_for_filename(&sub_id).to_string());
    let mut builder = Response::builder()
        .status(upstream_status)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::CACHE_CONTROL, "no-store");
    if let Some(cl) = resp.headers().get(header::CONTENT_LENGTH) {
        builder = builder.header(header::CONTENT_LENGTH, cl);
    }
    if let Some(cr) = resp.headers().get(header::CONTENT_RANGE) {
        builder = builder.header(header::CONTENT_RANGE, cr);
    }
    if let Some(ar) = resp.headers().get(header::ACCEPT_RANGES) {
        builder = builder.header(header::ACCEPT_RANGES, ar);
    }
    if method == Method::HEAD {
        return builder
            .body(Body::empty())
            .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
    }
    builder
        .body(http_stream_body(resp))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

async fn fetch_and_rewrite_hls(
    client: &reqwest::Client,
    playlist_url: &str,
    upstream_headers: &[(String, String)],
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
) -> Response {
    let mut req = client.get(playlist_url);
    for (name, value) in upstream_headers {
        req = req.header(name, value);
    }
    let resp = match req.send().await {
        Ok(r) => r,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "hls playlist fetch failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };
    if !resp.status().is_success() {
        return StatusCode::BAD_GATEWAY.into_response();
    }
    let final_url = resp.url().clone();
    let body = match resp.text().await {
        Ok(t) => t,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "hls playlist body read failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };

    let rewritten = rewrite_hls_manifest(&body, &final_url, token, sub_urls, next_sub_id);
    Response::builder()
        .status(StatusCode::OK)
        .header(
            header::CONTENT_TYPE,
            "application/vnd.apple.mpegurl; charset=utf-8",
        )
        .header(header::CACHE_CONTROL, "no-store")
        .body(Body::from(rewritten))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

fn rewrite_hls_manifest(
    manifest: &str,
    base_url: &reqwest::Url,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
) -> String {
    let mut out = String::with_capacity(manifest.len() + 256);
    for raw_line in manifest.lines() {
        let line = raw_line.trim_end_matches('\r');
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push('\n');
            continue;
        }
        if trimmed.starts_with('#') {
            if trimmed.contains("URI=\"") {
                out.push_str(&rewrite_hls_uri_attrs(
                    line,
                    base_url,
                    token,
                    sub_urls,
                    next_sub_id,
                ));
            } else {
                out.push_str(line);
            }
            out.push('\n');
            continue;
        }
        if let Ok(resolved) = base_url.join(trimmed) {
            let sub_path = register_hls_sub_url(&resolved, token, sub_urls, next_sub_id);
            out.push_str(&sub_path);
        } else {
            out.push_str(line);
        }
        out.push('\n');
    }
    out
}

fn rewrite_hls_uri_attrs(
    line: &str,
    base_url: &reqwest::Url,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
) -> String {
    let mut result = String::with_capacity(line.len() + 64);
    let mut rest = line;
    while let Some(pos) = rest.find("URI=\"") {
        result.push_str(&rest[..pos + 5]);
        let after = &rest[pos + 5..];
        let Some(end_quote) = after.find('"') else {
            result.push_str(after);
            return result;
        };
        let uri_val = &after[..end_quote];
        if let Ok(resolved) = base_url.join(uri_val) {
            let proxied = register_hls_sub_url(&resolved, token, sub_urls, next_sub_id);
            result.push_str(&proxied);
        } else {
            result.push_str(uri_val);
        }
        result.push('"');
        rest = &after[end_quote + 1..];
    }
    result.push_str(rest);
    result
}

fn register_hls_sub_url(
    resolved: &reqwest::Url,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
) -> String {
    let ext = if looks_like_hls_url(resolved) {
        "m3u8"
    } else {
        resolved
            .path()
            .rsplit('/')
            .next()
            .and_then(|seg| seg.rsplit_once('.'))
            .map(|(_, e)| e.to_ascii_lowercase())
            .filter(|e| {
                !e.is_empty() && e.len() <= 6 && e.chars().all(|c| c.is_ascii_alphanumeric())
            })
            .as_deref()
            .map(|e| match e {
                "ts" => "ts",
                "m4s" => "m4s",
                "mp4" => "mp4",
                "aac" => "aac",
                "key" => "key",
                "vtt" => "vtt",
                _ => "bin",
            })
            .unwrap_or("ts")
    };
    let seq = next_sub_id.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let sub_id = format!("s{seq}.{ext}");
    if let Ok(mut table) = sub_urls.lock() {
        table.insert(sub_id.clone(), resolved.to_string());
    }
    format!("/hls/{token}/{sub_id}")
}

fn looks_like_hls_url(url: &reqwest::Url) -> bool {
    let path_lower = url.path().to_ascii_lowercase();
    path_lower.ends_with(".m3u8")
        || path_lower.ends_with(".m3u")
        || url
            .query()
            .is_some_and(|q| q.to_ascii_lowercase().contains(".m3u8"))
}

fn infer_remote_filename(url: &reqwest::Url) -> String {
    if looks_like_hls_url(url) {
        return "index.m3u8".to_string();
    }
    url.path()
        .rsplit('/')
        .find(|s| !s.trim().is_empty())
        .filter(|s| s.contains('.'))
        .map(str::to_string)
        .unwrap_or_else(|| "stream.mp4".to_string())
}

fn http_stream_body(resp: reqwest::Response) -> Body {
    // 使用有界后台预读通道平滑上游网络抖动；当 libmpv Seek 断开连接时 `tx.closed()` 立即中止旧拉取。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(HTTP_PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut upstream = resp.bytes_stream();
        loop {
            let next_chunk = tokio::select! {
                biased;
                _ = tx.closed() => break,
                item = upstream.next() => item,
            };
            match next_chunk {
                Some(Ok(chunk)) => {
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                }
                Some(Err(err)) => {
                    let _ = tx.send(Err(std::io::Error::other(err))).await;
                    break;
                }
                None => break,
            }
        }
    });
    let stream = futures_util::stream::unfold(rx, |mut rx| async move {
        rx.recv().await.map(|item| (item, rx))
    });
    Body::from_stream(stream)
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

fn is_text_subtitle_filename(name: &str) -> bool {
    let ext = name
        .rsplit_once('.')
        .map(|(_, e)| e.to_ascii_lowercase())
        .unwrap_or_default();
    matches!(ext.as_str(), "srt" | "ass" | "ssa" | "vtt" | "lrc")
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
        "ts" | "m2ts" | "mts" => "video/mp2t",
        "vob" | "mpg" | "mpeg" => "video/mpeg",
        "m3u8" | "m3u" => "application/vnd.apple.mpegurl; charset=utf-8",
        "avi" => "video/x-msvideo",
        "flv" => "video/x-flv",
        "ass" | "ssa" => "text/x-ssa; charset=utf-8",
        "srt" => "application/x-subrip; charset=utf-8",
        "vtt" => "text/vtt; charset=utf-8",
        "lrc" => "text/plain; charset=utf-8",
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "webp" => "image/webp",
        _ => "application/octet-stream",
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;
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

    #[tokio::test]
    async fn upstream_stream_injects_auth_header_and_forwards_ranges() {
        let payload: Arc<Vec<u8>> = Arc::new((0..300_000u32).map(|i| (i % 241) as u8).collect());
        let upstream_payload = payload.clone();
        let app = Router::new()
            .route(
                "/media.mkv",
                get({
                    let payload = upstream_payload.clone();
                    move |headers: HeaderMap| {
                        let payload = payload.clone();
                        async move {
                            if headers.get("x-test-token").and_then(|v| v.to_str().ok())
                                != Some("secret-token")
                            {
                                return (StatusCode::UNAUTHORIZED, Body::empty()).into_response();
                            }
                            let total = payload.len() as u64;
                            let range = headers
                                .get(header::RANGE)
                                .and_then(|v| v.to_str().ok())
                                .and_then(|h| parse_byte_range(h, total));
                            if let Some((start, end)) = range {
                                let body = payload[start as usize..=end as usize].to_vec();
                                let len = body.len();
                                let mut resp =
                                    (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                                resp.headers_mut().insert(
                                    header::CONTENT_RANGE,
                                    HeaderValue::from_str(&format!("bytes {start}-{end}/{total}"))
                                        .unwrap(),
                                );
                                resp.headers_mut()
                                    .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                                return resp;
                            }
                            (StatusCode::OK, Body::from(payload.to_vec())).into_response()
                        }
                    }
                })
                .head({
                    let payload = payload.clone();
                    move |headers: HeaderMap| {
                        let payload = payload.clone();
                        async move {
                            if headers.get("x-test-token").and_then(|v| v.to_str().ok())
                                != Some("secret-token")
                            {
                                return StatusCode::UNAUTHORIZED.into_response();
                            }
                            let mut resp = StatusCode::OK.into_response();
                            resp.headers_mut()
                                .insert(header::CONTENT_LENGTH, HeaderValue::from(payload.len()));
                            resp
                        }
                    }
                }),
            )
            .with_state(());

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_upstream_video(
                format!("http://{addr}/media.mkv"),
                vec![("X-Test-Token".to_string(), "secret-token".to_string())],
                None,
                Some("media.mkv".to_string()),
            )
            .await
            .expect("register upstream");
        assert!(!url.contains("secret-token"));

        let client = reqwest::Client::new();
        let head = client.head(&url).send().await.expect("head");
        assert_eq!(head.status(), StatusCode::OK);
        assert_eq!(
            head.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("300000")
        );

        let part = client
            .get(&url)
            .header(header::RANGE, "bytes=100-599")
            .send()
            .await
            .expect("range");
        assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            part.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some("bytes 100-599/300000")
        );
        let body = part.bytes().await.expect("bytes");
        assert_eq!(&body[..], &payload[100..600]);
    }

    #[tokio::test]
    async fn remote_http_stream_forwards_referer_and_user_agent_for_mp4_and_hls() {
        let mp4_bytes: Arc<Vec<u8>> = Arc::new((0..65_536u32).map(|i| (i % 199) as u8).collect());
        let mp4_for_get = mp4_bytes.clone();
        let mp4_for_head = mp4_bytes.clone();

        let check_headers = |headers: &HeaderMap| -> bool {
            headers.get(header::REFERER).and_then(|v| v.to_str().ok())
                == Some("https://cdn.example.invalid/watch/1")
                && headers
                    .get(header::USER_AGENT)
                    .and_then(|v| v.to_str().ok())
                    == Some("FiraCustomUA/2.0")
        };

        let app = Router::new()
            .route(
                "/video/ep1.mp4",
                get(move |headers: HeaderMap| {
                    let payload = mp4_for_get.clone();
                    async move {
                        if !check_headers(&headers) {
                            return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                        }
                        let total = payload.len() as u64;
                        if let Some((start, end)) = headers
                            .get(header::RANGE)
                            .and_then(|v| v.to_str().ok())
                            .and_then(|h| parse_byte_range(h, total))
                        {
                            let slice = payload[start as usize..=end as usize].to_vec();
                            let len = slice.len();
                            let mut resp =
                                (StatusCode::PARTIAL_CONTENT, Body::from(slice)).into_response();
                            resp.headers_mut().insert(
                                header::CONTENT_RANGE,
                                HeaderValue::from_str(&format!("bytes {start}-{end}/{total}"))
                                    .unwrap(),
                            );
                            resp.headers_mut()
                                .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                            return resp;
                        }
                        (StatusCode::OK, Body::from(payload.to_vec())).into_response()
                    }
                })
                .head(move |headers: HeaderMap| {
                    let len = mp4_for_head.len();
                    async move {
                        if !check_headers(&headers) {
                            return StatusCode::FORBIDDEN.into_response();
                        }
                        let mut resp = StatusCode::OK.into_response();
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                        resp
                    }
                }),
            )
            .route(
                "/hls/master.m3u8",
                get(move |headers: HeaderMap| async move {
                    if !check_headers(&headers) {
                        return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                    }
                    let playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-KEY:METHOD=AES-128,URI=\"enc.key\"\n#EXTINF:6.0,\nseg0.ts\n#EXT-X-ENDLIST\n";
                    (StatusCode::OK, playlist).into_response()
                }),
            )
            .route(
                "/hls/enc.key",
                get(move |headers: HeaderMap| async move {
                    if !check_headers(&headers) {
                        return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                    }
                    (StatusCode::OK, vec![0xAAu8; 16]).into_response()
                }),
            )
            .route(
                "/hls/seg0.ts",
                get(move |headers: HeaderMap| async move {
                    if !check_headers(&headers) {
                        return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                    }
                    (StatusCode::OK, b"TS-SEGMENT-PAYLOAD".to_vec()).into_response()
                }),
            );

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let custom_headers = vec![
            (
                "Referer".to_string(),
                "https://cdn.example.invalid/watch/1".to_string(),
            ),
            ("User-Agent".to_string(), "FiraCustomUA/2.0".to_string()),
        ];

        // 1. Direct MP4 with Range + custom Referer/UA
        let mp4_proxy_url = proxy
            .register_remote_http_stream(
                format!("http://{addr}/video/ep1.mp4"),
                custom_headers.clone(),
            )
            .await
            .expect("register mp4");
        assert!(!mp4_proxy_url.contains("FiraCustomUA"));

        let client = reqwest::Client::new();
        let part = client
            .get(&mp4_proxy_url)
            .header(header::RANGE, "bytes=128-511")
            .send()
            .await
            .expect("mp4 range");
        assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
        let bytes = part.bytes().await.expect("bytes");
        assert_eq!(&bytes[..], &mp4_bytes[128..512]);

        // 2. HLS .m3u8 manifest rewrite + segment & key header forwarding
        let hls_proxy_url = proxy
            .register_remote_http_stream(format!("http://{addr}/hls/master.m3u8"), custom_headers)
            .await
            .expect("register hls");
        let playlist_resp = client.get(&hls_proxy_url).send().await.expect("get m3u8");
        assert_eq!(playlist_resp.status(), StatusCode::OK);
        let playlist_text = playlist_resp.text().await.expect("text");
        assert!(playlist_text.contains("URI=\"/hls/"));
        let seg_line = playlist_text
            .lines()
            .find(|l| l.starts_with("/hls/") && l.ends_with(".ts"))
            .expect("rewritten ts segment line");
        let seg_url = format!("http://{}{seg_line}", proxy.local_addr());
        let seg_resp = client.get(&seg_url).send().await.expect("get seg");
        assert_eq!(seg_resp.status(), StatusCode::OK);
        assert_eq!(
            seg_resp.bytes().await.unwrap().as_ref(),
            b"TS-SEGMENT-PAYLOAD"
        );
    }

    #[tokio::test]
    async fn vfs_stream_aborts_read_ahead_promptly_on_client_seek_disconnect() {
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
        use std::future::Future;
        use std::ops::Range;
        use std::pin::Pin;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct SlowCountingVfs {
            size: u64,
            reads: Arc<AtomicUsize>,
        }

        impl Vfs for SlowCountingVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }
            fn list_dir<'life0, 'life1, 'async_trait>(
                &'life0 self,
                _dir: &'life1 VfsPath,
            ) -> Pin<Box<dyn Future<Output = Result<Vec<DirEntry>>> + Send + 'async_trait>>
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async { Ok(Vec::new()) })
            }
            fn stat<'life0, 'life1, 'async_trait>(
                &'life0 self,
                _path: &'life1 VfsPath,
            ) -> Pin<Box<dyn Future<Output = Result<FileMeta>> + Send + 'async_trait>>
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                let size = self.size;
                Box::pin(async move {
                    Ok(FileMeta {
                        kind: EntryKind::File,
                        size,
                        mtime_ms: 0,
                    })
                })
            }
            fn read_range<'life0, 'life1, 'async_trait>(
                &'life0 self,
                _path: &'life1 VfsPath,
                range: Range<u64>,
            ) -> Pin<Box<dyn Future<Output = Result<Bytes>> + Send + 'async_trait>>
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                let reads = self.reads.clone();
                Box::pin(async move {
                    let n = reads.fetch_add(1, Ordering::SeqCst);
                    if n >= 2 {
                        tokio::time::sleep(Duration::from_millis(80)).await;
                    }
                    let len = range.end.saturating_sub(range.start) as usize;
                    Ok(Bytes::from(vec![0x5Au8; len]))
                })
            }
            fn write_atomic<'life0, 'life1, 'async_trait>(
                &'life0 self,
                _path: &'life1 VfsPath,
                _data: Bytes,
            ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async { Ok(()) })
            }
            fn create_dir_all<'life0, 'life1, 'async_trait>(
                &'life0 self,
                _path: &'life1 VfsPath,
            ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async { Ok(()) })
            }
        }

        let total_size: u64 = 16 * 1024 * 1024; // 16 MiB = 64 chunks of 256 KiB
        let reads = Arc::new(AtomicUsize::new(0));
        let vfs: Arc<dyn Vfs> = Arc::new(SlowCountingVfs {
            size: total_size,
            reads: reads.clone(),
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_video(
                vfs,
                VfsPath::parse("movie.mkv").expect("path"),
                Some(total_size),
            )
            .await
            .expect("register");

        let client = reqwest::Client::new();
        let mut resp = client.get(&url).send().await.expect("get");
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(header::ACCEPT_RANGES)
                .and_then(|v| v.to_str().ok()),
            Some("bytes")
        );
        assert_eq!(
            resp.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("16777216")
        );

        // Read first chunk then drop response immediately to simulate player seek cancel
        let first = resp.chunk().await.expect("chunk").expect("some");
        assert!(!first.is_empty());
        drop(resp);

        tokio::time::sleep(Duration::from_millis(120)).await;
        let reads_after_drop = reads.load(Ordering::SeqCst);
        // Should have aborted well before reading all 64 chunks
        assert!(
            reads_after_drop < 20,
            "producer kept reading after disconnect: {reads_after_drop} reads"
        );
        // After another pause, no further reads should occur
        tokio::time::sleep(Duration::from_millis(180)).await;
        assert_eq!(
            reads.load(Ordering::SeqCst),
            reads_after_drop,
            "producer did not stop after disconnect"
        );
    }

    #[tokio::test]
    async fn subtitle_proxy_transcodes_gbk_text_subtitles_to_utf8_and_preserves_binary_sup() {
        let dir = std::env::temp_dir().join(format!(
            "fira_proxy_sub_utf8_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        // GBK 编码中文字幕（"你好世界" = C4 E3 BA C3 CA C0 BD E7）
        let mut gbk_srt = b"1\r\n00:00:01,000 --> 00:00:03,000\r\n".to_vec();
        gbk_srt.extend_from_slice(&[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7]);
        gbk_srt.extend_from_slice(b"\r\n");
        std::fs::write(dir.join("movie.chs.srt"), &gbk_srt).expect("write srt");

        // 二进制 PGS .sup 字幕必须保持原始字节不变
        let raw_sup: Vec<u8> = vec![0x50, 0x47, 0x00, 0xFF, 0xFE, 0xC4, 0xE3];
        std::fs::write(dir.join("movie.sup"), &raw_sup).expect("write sup");

        let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
        let proxy = LoopbackStreamProxy::start().await.expect("proxy");

        let srt_url = proxy
            .register_subtitle(vfs.clone(), VfsPath::parse("movie.chs.srt").expect("path"))
            .await
            .expect("register srt");
        let resp = reqwest::get(&srt_url).await.expect("get srt");
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("application/x-subrip; charset=utf-8")
        );
        let text = resp.text().await.expect("utf8 text");
        assert!(text.contains("你好世界"), "unexpected text: {text}");

        let sup_url = proxy
            .register_subtitle(vfs, VfsPath::parse("movie.sup").expect("path"))
            .await
            .expect("register sup");
        let sup_bytes = reqwest::get(&sup_url)
            .await
            .expect("get sup")
            .bytes()
            .await
            .expect("bytes");
        assert_eq!(sup_bytes.as_ref(), raw_sup.as_slice());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn concat_video_serves_seamless_range_requests_across_clip_boundaries() {
        let dir = std::env::temp_dir().join(format!(
            "fira_proxy_concat_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        let clip1 = b"AAAA_CLIP_ONE_1111"; // 18 bytes
        let clip2 = b"BBBB_CLIP_TWO_222222"; // 20 bytes
        let clip3 = b"CCCC_CLIP_THREE"; // 15 bytes
        let mut expected = Vec::new();
        expected.extend_from_slice(clip1);
        expected.extend_from_slice(clip2);
        expected.extend_from_slice(clip3);
        let total = expected.len();

        std::fs::write(dir.join("00001.m2ts"), clip1).expect("write c1");
        std::fs::write(dir.join("00002.m2ts"), clip2).expect("write c2");
        std::fs::write(dir.join("00003.m2ts"), clip3).expect("write c3");

        let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_concat_video(
                vfs,
                vec![
                    (VfsPath::parse("00001.m2ts").expect("p1"), None),
                    (VfsPath::parse("00002.m2ts").expect("p2"), None),
                    (VfsPath::parse("00003.m2ts").expect("p3"), None),
                ],
                Some("00800.mpls.m2ts".to_string()),
            )
            .await
            .expect("register concat");

        let client = reqwest::Client::new();
        // 1. HEAD returns combined length & video/mp2t & Accept-Ranges: bytes
        let head = client.head(&url).send().await.expect("head");
        assert_eq!(head.status(), StatusCode::OK);
        assert_eq!(
            head.headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("video/mp2t")
        );
        assert_eq!(
            head.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some(total.to_string().as_str())
        );
        assert_eq!(
            head.headers()
                .get(header::ACCEPT_RANGES)
                .and_then(|v| v.to_str().ok()),
            Some("bytes")
        );

        // 2. Full GET returns exact concatenation
        let full = client
            .get(&url)
            .send()
            .await
            .expect("get full")
            .bytes()
            .await
            .expect("bytes");
        assert_eq!(full.as_ref(), expected.as_slice());

        // 3. Cross-boundary Range spanning end of clip1 + all of clip2 + start of clip3
        let part = client
            .get(&url)
            .header(header::RANGE, "bytes=14-42")
            .send()
            .await
            .expect("range cross");
        assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            part.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some(format!("bytes 14-42/{total}").as_str())
        );
        let slice = part.bytes().await.expect("slice");
        assert_eq!(slice.as_ref(), &expected[14..=42]);

        // 4. Out-of-bounds Range returns 416
        let oob = client
            .get(&url)
            .header(header::RANGE, "bytes=999-1200")
            .send()
            .await
            .expect("oob");
        assert_eq!(oob.status(), StatusCode::RANGE_NOT_SATISFIABLE);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn hls_sub_url_fifo_evicts_oldest_segments_and_preserves_recent_playlists_and_keys() {
        let sub_urls = Arc::new(Mutex::new(HlsSubUrlTable::default()));
        let next_id = Arc::new(std::sync::atomic::AtomicU64::new(1));

        // Register an active variant playlist and AES key early
        let variant_url = reqwest::Url::parse("https://cdn.example/live/1080p.m3u8").unwrap();
        let key_url = reqwest::Url::parse("https://cdn.example/live/enc.key").unwrap();
        let variant_path = register_hls_sub_url(&variant_url, "tok", &sub_urls, &next_id);
        let key_path = register_hls_sub_url(&key_url, "tok", &sub_urls, &next_id);
        let variant_id = variant_path.rsplit('/').next().unwrap().to_string();
        let key_id = key_path.rsplit('/').next().unwrap().to_string();

        // Register 8,250 media segments (> 8,192 cap)
        let mut seg_ids = Vec::with_capacity(8250);
        for i in 0..8250 {
            let u = reqwest::Url::parse(&format!("https://cdn.example/live/seg_{i}.ts")).unwrap();
            let p = register_hls_sub_url(&u, "tok", &sub_urls, &next_id);
            seg_ids.push(p.rsplit('/').next().unwrap().to_string());
        }

        let table = sub_urls.lock().unwrap();
        assert_eq!(table.map.len(), MAX_HLS_SUB_URLS);
        // Active .m3u8 variant & .key MUST survive FIFO eviction
        assert_eq!(
            table.get(&variant_id).map(String::as_str),
            Some("https://cdn.example/live/1080p.m3u8")
        );
        assert_eq!(
            table.get(&key_id).map(String::as_str),
            Some("https://cdn.example/live/enc.key")
        );
        // Oldest segments were evicted FIFO (2 + 8250 - 8192 = 60 evicted)
        assert!(table.get(&seg_ids[0]).is_none());
        assert!(table.get(&seg_ids[59]).is_none());
        // All recent segments remain resolvable (no mass clear / 404 storm)
        assert!(table.get(&seg_ids[60]).is_some());
        assert!(table.get(&seg_ids[8249]).is_some());
    }

    #[tokio::test]
    async fn concat_vfs_body_propagates_unexpected_eof_on_early_segment_truncation() {
        let dir = std::env::temp_dir().join(format!(
            "fira_concat_eof_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        // Segment 1 is physically only 6 bytes, while the ConcatSegment metadata claims 16 bytes
        // (simulating a NAS file truncated/short-read after registration).
        std::fs::write(dir.join("seg1.m2ts"), b"123456").unwrap();
        std::fs::write(dir.join("seg2.m2ts"), b"ABCDEFGHIJKLMNOP").unwrap();
        let vfs = Arc::new(fira_vfs::LocalVfs::new(&dir).unwrap());

        let segments: Arc<[ConcatSegment]> = Arc::from(vec![
            ConcatSegment {
                path: VfsPath::parse("seg1.m2ts").unwrap(),
                offset: 0,
                size: 16,
            },
            ConcatSegment {
                path: VfsPath::parse("seg2.m2ts").unwrap(),
                offset: 16,
                size: 16,
            },
        ]);
        let body = concat_vfs_body(vfs, segments, 0, 31);
        let mut stream = body.into_data_stream();

        let first = stream
            .next()
            .await
            .expect("first chunk")
            .expect("initial 6 bytes ok");
        assert_eq!(&first[..], b"123456");

        let second = stream.next().await.expect("eof error item");
        let err = second.expect_err("must surface UnexpectedEof instead of skipping bytes");
        assert!(
            err.to_string().contains("ended early"),
            "unexpected error message: {err}"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}
