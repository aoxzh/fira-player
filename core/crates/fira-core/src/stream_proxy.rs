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
use moka::sync::Cache;
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::mpsc;

/// 每个流令牌的有效期（12 小时）。
const TOKEN_TTL: Duration = Duration::from_secs(12 * 3600);
/// 代理令牌表最大常驻容量（超过后按 LRU 淘汰最久未访问令牌，避免长时播放/蓝光切轨造成 VFS/字幕句柄泄漏）。
pub const MAX_PROXY_TOKENS: usize = 64;
/// 字幕代理令牌表最大常驻容量（独立于视频流 64 槽位池，避免大目录侧车字幕或批量字幕扫描挤掉在播视频令牌）。
pub const MAX_SUBTITLE_PROXY_TOKENS: usize = 512;
/// 图片代理令牌表最大常驻容量（与 `DirectModeCache` 4096 项对齐，避免浏览海量海报/剧照挤掉活跃视频与字幕播放令牌）。
pub const MAX_IMAGE_PROXY_TOKENS: usize = 4096;
/// 每次从 VFS 拉取的顺序大流分块大小（桌面 2 MiB 解锁 4K REMUX 100+ Mbps 高 BDP 吞吐；移动端 1 MiB 兼顾流畅度与内存峰值）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const READ_CHUNK_SIZE: u64 = 2 * 1024 * 1024;
#[cfg(any(target_os = "android", target_os = "ios"))]
const READ_CHUNK_SIZE: u64 = 1024 * 1024;
/// VFS 并发流水线在途分块数（桌面 4 路并发 = 8 MiB 在途窗口；移动端 3 路并发 = 3 MiB 在途窗口）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const VFS_PIPELINE_DEPTH: usize = 4;
#[cfg(any(target_os = "android", target_os = "ios"))]
const VFS_PIPELINE_DEPTH: usize = 3;
/// 后台预读缓冲通道槽数（桌面 8×2 MiB = 16 MiB；移动端 6×1 MiB = 6 MiB 兼顾 4K 100Mbps+ 与内存占用）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const PREFETCH_SLOTS: usize = 8;
#[cfg(any(target_os = "android", target_os = "ios"))]
const PREFETCH_SLOTS: usize = 6;
/// 上游 HTTP 流后台预读缓冲通道槽数（解耦上游网络抖动与 libmpv 解复用节奏，防止卡顿与声画不同步）。
const HTTP_PREFETCH_SLOTS: usize = 32;
/// 热块缓存对齐粒度（256 KiB，专为 mpv/Media3 头尾探测与 MKV Cues / MP4 moov 随机 Seek 设计）。
const CACHE_BLOCK_SIZE: u64 = 256 * 1024;
/// 无锁 `moka` 热块缓存字节权重上限（桌面 32 MiB；移动端 12 MiB）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const CACHE_MAX_BYTES: u64 = 32 * 1024 * 1024;
#[cfg(any(target_os = "android", target_os = "ios"))]
const CACHE_MAX_BYTES: u64 = 12 * 1024 * 1024;
/// 热块缓存空闲 TTL（5 分钟无访问自动淘汰释放内存）。
const CACHE_IDLE_TTL: Duration = Duration::from_secs(300);
/// 长度 ≤ 2 MiB 的随机小范围读取全部走热块缓存。
const CACHEABLE_RANGE_MAX_BYTES: u64 = 2 * 1024 * 1024;
/// 即使在开放区间 `Range: bytes=0-` / `bytes=N-` 下也始终缓存文件首尾各 2 MiB（MP4 moov / MKV Cues）。
const HOT_EDGE_BYTES: u64 = 2 * 1024 * 1024;
/// 开放区间 Seek 请求起始位置的前 1 MiB 同样写入热块缓存，消除反复微调进度条回源延迟。
const SEEK_HEAD_CACHE_BYTES: u64 = 1024 * 1024;
/// 远端流大小探测单次超时（2.5 秒，避免防盗链 CDN 丢弃 HEAD 时阻塞起播）。
const UPSTREAM_PROBE_TIMEOUT: Duration = Duration::from_millis(2500);
/// 远端字幕预读转码超时（10 秒，超时后自动回退到透明流式代理）。
const UPSTREAM_SUBTITLE_FETCH_TIMEOUT: Duration = Duration::from_secs(10);
/// 远端字幕预读最大手动跳转次数。
const UPSTREAM_SUBTITLE_MAX_REDIRECTS: usize = 5;

/// 无锁字节加权热块缓存类型（`(stream_token, block_idx) -> Bytes`）。
type BlockCache = Cache<(String, u64), Bytes>;

fn build_block_cache() -> BlockCache {
    Cache::builder()
        .max_capacity(CACHE_MAX_BYTES)
        .weigher(|_key, value: &Bytes| u32::try_from(value.len()).unwrap_or(u32::MAX))
        .time_to_idle(CACHE_IDLE_TTL)
        .build()
}

/// 文本字幕自动转码 UTF-8 允许的最大字节数（16 MiB；超过或二进制字幕如 `.sup`/`.sub`/`.idx` 原样透传）。
const MAX_TRANSCODE_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;
/// 单个 HLS 流保留的最大改写子 URL 条目数（超过后仅按 FIFO 淘汰最早的非清单/非密钥分片）。
const MAX_HLS_SUB_URLS: usize = 8192;
/// 单个 HLS 流保留的最大基础清单 URL 数（供长 VOD 无状态可逆分片映射复用）。
const MAX_HLS_BASES: usize = 256;
/// HLS 清单嗅探/改写允许的最大字节数（16 MiB）。
const MAX_HLS_PLAYLIST_BYTES: u64 = 16 * 1024 * 1024;
/// 无状态 VOD 分片编码允许的最大相对/绝对引用长度（字节）。
const MAX_VOD_REF_BYTES: usize = 2048;

/// 有界 HLS 子 URL 映射表：采用 FIFO 淘汰最早的分片条目，保留最近条目以及活跃 `.m3u8`/`.key` URL，
/// 同时维护有界的基础清单 URL 表以支撑超长 VOD 清单（>8,192 分片）的 O(1) 内存无损寻址。
struct HlsSubUrlTable {
    map: HashMap<String, String>,
    segment_fifo: VecDeque<String>,
    pinned_fifo: VecDeque<String>,
    bases: Vec<String>,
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
            bases: Vec::new(),
            max_entries: max_entries.max(1),
        }
    }

    fn get(&self, sub_id: &str) -> Option<&String> {
        self.map.get(sub_id)
    }

    fn register_base(&mut self, base_url: &str) -> Option<usize> {
        if let Some(idx) = self.bases.iter().position(|b| b == base_url) {
            return Some(idx);
        }
        if self.bases.len() >= MAX_HLS_BASES {
            return None;
        }
        let idx = self.bases.len();
        self.bases.push(base_url.to_string());
        Some(idx)
    }

    fn get_base(&self, idx: usize) -> Option<&str> {
        self.bases.get(idx).map(String::as_str)
    }

    fn insert(&mut self, sub_id: String, url: String) {
        let is_pinned = sub_id.ends_with(".m3u8") || sub_id.ends_with(".key");
        if let Some(existing) = self.map.get_mut(&sub_id) {
            *existing = url;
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
        sub_key: [u8; 16],
    },
}

/// RAII guard pinning a registered token while an HTTP response stream is in-flight,
/// preventing LRU eviction mid-playback and bumping `last_accessed_seq` on drop so an immediate
/// seek reconnect stays MRU.
struct ActiveStreamGuard {
    active_refs: Arc<AtomicUsize>,
    last_accessed_seq: Arc<AtomicU64>,
    table_seq: Arc<AtomicU64>,
}

impl ActiveStreamGuard {
    fn acquire(
        active_refs: Arc<AtomicUsize>,
        last_accessed_seq: Arc<AtomicU64>,
        table_seq: Arc<AtomicU64>,
    ) -> Self {
        let seq = table_seq.fetch_add(1, Ordering::AcqRel).saturating_add(1);
        last_accessed_seq.store(seq, Ordering::Release);
        active_refs.fetch_add(1, Ordering::AcqRel);
        Self {
            active_refs,
            last_accessed_seq,
            table_seq,
        }
    }
}

impl Drop for ActiveStreamGuard {
    fn drop(&mut self) {
        let seq = self
            .table_seq
            .fetch_add(1, Ordering::AcqRel)
            .saturating_add(1);
        self.last_accessed_seq.store(seq, Ordering::Release);
        self.active_refs.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Clone)]
struct RegisteredStream {
    backing: StreamBacking,
    size: u64,
    content_type: &'static str,
    created_at: Instant,
    last_accessed_seq: Arc<AtomicU64>,
    active_refs: Arc<AtomicUsize>,
}

impl RegisteredStream {
    fn new(backing: StreamBacking, size: u64, content_type: &'static str) -> Self {
        Self {
            backing,
            size,
            content_type,
            created_at: Instant::now(),
            last_accessed_seq: Arc::new(AtomicU64::new(0)),
            active_refs: Arc::new(AtomicUsize::new(0)),
        }
    }

    fn is_pinned(&self) -> bool {
        self.active_refs.load(Ordering::Acquire) > 0
    }

    fn is_live(&self, now: Instant) -> bool {
        self.is_pinned() || now.duration_since(self.created_at) < TOKEN_TTL
    }
}

/// Bounded LRU token table for [`LoopbackStreamProxy`], skipping actively pinned in-flight streams.
struct TokenTable {
    map: HashMap<String, RegisteredStream>,
    access_seq: Arc<AtomicU64>,
    max_tokens: usize,
}

impl TokenTable {
    fn with_capacity(max_tokens: usize) -> Self {
        Self {
            map: HashMap::new(),
            access_seq: Arc::new(AtomicU64::new(0)),
            max_tokens: max_tokens.max(1),
        }
    }

    fn get(&self, token: &str) -> Option<&RegisteredStream> {
        self.map.get(token)
    }

    fn touch_and_pin(&mut self, token: &str) -> Option<(RegisteredStream, ActiveStreamGuard)> {
        let now = Instant::now();
        let valid = self.map.get(token).is_some_and(|e| e.is_live(now));
        if !valid {
            self.map.remove(token);
            return None;
        }
        let entry = self.map.get(token)?;
        let guard = ActiveStreamGuard::acquire(
            Arc::clone(&entry.active_refs),
            Arc::clone(&entry.last_accessed_seq),
            Arc::clone(&self.access_seq),
        );
        Some((entry.clone(), guard))
    }

    fn insert_bounded(&mut self, token: String, entry: RegisteredStream) -> u64 {
        let now = Instant::now();
        self.map.retain(|_, v| v.is_live(now));
        let mut evicted = 0u64;
        if !self.map.contains_key(&token) {
            while self.map.len() >= self.max_tokens {
                if let Some(lru_key) = self
                    .map
                    .iter()
                    .filter(|(_, v)| !v.is_pinned())
                    .min_by_key(|(_, v)| v.last_accessed_seq.load(Ordering::Acquire))
                    .map(|(k, _)| k.clone())
                {
                    self.map.remove(&lru_key);
                    evicted = evicted.saturating_add(1);
                } else {
                    // All existing tokens are pinned by active in-flight streams; allow temporary
                    // capacity overflow rather than aborting live playback.
                    break;
                }
            }
        }
        let seq = self
            .access_seq
            .fetch_add(1, Ordering::AcqRel)
            .saturating_add(1);
        entry.last_accessed_seq.store(seq, Ordering::Release);
        self.map.insert(token, entry);
        evicted
    }

    fn remove(&mut self, token: &str) -> bool {
        self.map.remove(token).is_some()
    }

    fn active_count(&self) -> usize {
        let now = Instant::now();
        self.map.values().filter(|v| v.is_live(now)).count()
    }
}

/// Lock-free runtime counters for loopback stream proxy diagnostics (C1).
#[derive(Default)]
struct ProxyMetrics {
    cache_hits: AtomicU64,
    cache_misses: AtomicU64,
    bytes_served: AtomicU64,
    evicted_tokens: AtomicU64,
    read_errors: AtomicU64,
}

/// Live loopback stream proxy diagnostics snapshot (C1).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProxyDiagnosticsSnapshot {
    /// Number of currently active (non-expired) registered stream tokens.
    pub active_tokens: usize,
    /// Maximum bounded LRU token capacity.
    pub max_tokens: usize,
    /// Total tokens evicted due to the LRU token capacity cap.
    pub evicted_tokens: u64,
    /// Total hot-block cache hits across VFS and Blu-ray/ISO Concat streams.
    pub cache_hits: u64,
    /// Total hot-block cache misses across VFS and Blu-ray/ISO Concat streams.
    pub cache_misses: u64,
    /// Hot-block cache hit rate percentage (`0.0..=100.0`).
    pub cache_hit_rate_pct: f64,
    /// Approximate resident bytes in the lock-free hot-block cache.
    pub cache_weighted_bytes: u64,
    /// Configured hot-block cache byte ceiling.
    pub cache_capacity_bytes: u64,
    /// Total payload bytes served through the loopback proxy.
    pub bytes_served: u64,
    /// Total stream/upstream read errors recorded.
    pub read_errors: u64,
    /// Active failover backend index (`0`, `1`, ...) for the queried stream URI when backed by `FailoverVfs`.
    pub failover_index: Option<usize>,
    /// Backing kind for the queried stream URI (`"vfs"`, `"concat"`, `"http"`, `"hls"`, `"memory"`), if matched.
    pub stream_backing: Option<String>,
}

#[derive(Clone)]
struct ProxyState {
    tokens: Arc<Mutex<TokenTable>>,
    sub_tokens: Arc<Mutex<TokenTable>>,
    image_tokens: Arc<Mutex<TokenTable>>,
    block_cache: BlockCache,
    metrics: Arc<ProxyMetrics>,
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
        Self::start_with_max_tokens(MAX_PROXY_TOKENS).await
    }

    /// 启动回环代理服务器并指定令牌表最大 LRU 容量。
    pub(crate) async fn start_with_max_tokens(max_tokens: usize) -> Result<Self> {
        let listener = NoDelayTcpListener(TcpListener::bind("127.0.0.1:0").await?);
        let addr = listener.0.local_addr()?;
        let state = ProxyState {
            tokens: Arc::new(Mutex::new(TokenTable::with_capacity(max_tokens))),
            sub_tokens: Arc::new(Mutex::new(TokenTable::with_capacity(
                MAX_SUBTITLE_PROXY_TOKENS,
            ))),
            image_tokens: Arc::new(Mutex::new(TokenTable::with_capacity(
                MAX_IMAGE_PROXY_TOKENS,
            ))),
            block_cache: build_block_cache(),
            metrics: Arc::new(ProxyMetrics::default()),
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
                get(handle_subtitle).head(handle_subtitle),
            )
            .route(
                "/img/{token}/{*filename}",
                get(handle_image).head(handle_image),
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

    /// 显式释放指定回环代理 URL 或令牌，及时回收底层 VFS/ISO/HLS、字幕或图片句柄。
    pub fn release_stream_url(&self, uri_or_token: &str) -> bool {
        let Some(token) = extract_proxy_token(uri_or_token) else {
            return false;
        };
        if uri_or_token.contains("/sub/") {
            return self
                .state
                .sub_tokens
                .lock()
                .map(|mut table| table.remove(&token))
                .unwrap_or(false);
        }
        if uri_or_token.contains("/img/") {
            return self
                .state
                .image_tokens
                .lock()
                .map(|mut table| table.remove(&token))
                .unwrap_or(false);
        }
        let removed_media = self
            .state
            .tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false);
        if removed_media {
            return true;
        }
        let removed_sub = self
            .state
            .sub_tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false);
        if removed_sub {
            return true;
        }
        self.state
            .image_tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false)
    }

    /// 检查给定回环代理 URL 或令牌是否仍处于有效未过期状态（供 `DirectModeCache` 避免复用已淘汰 URL）。
    pub fn is_token_live(&self, uri_or_token: &str) -> bool {
        let Some(token) = extract_proxy_token(uri_or_token) else {
            return false;
        };
        let now = Instant::now();
        let check_table = |lock: &Arc<Mutex<TokenTable>>| {
            lock.lock()
                .map(|table| table.get(&token).is_some_and(|e| e.is_live(now)))
                .unwrap_or(false)
        };
        if uri_or_token.contains("/img/") {
            return check_table(&self.state.image_tokens);
        }
        if uri_or_token.contains("/sub/") {
            return check_table(&self.state.sub_tokens);
        }
        check_table(&self.state.tokens)
            || check_table(&self.state.sub_tokens)
            || check_table(&self.state.image_tokens)
    }

    /// 返回当前未过期的活跃视频流代理令牌数（独立于字幕与图片池）。
    pub fn active_token_count(&self) -> usize {
        self.state
            .tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 返回当前未过期的活跃字幕代理令牌数（独立于视频流 64 槽位池）。
    pub fn active_subtitle_token_count(&self) -> usize {
        self.state
            .sub_tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 返回当前未过期的活跃图片代理令牌数（独立于视频/字幕池）。
    pub fn active_image_token_count(&self) -> usize {
        self.state
            .image_tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 采集回环代理热块缓存命中率、吞吐、令牌与故障转移索引诊断快照。
    pub fn diagnostics_snapshot(&self, uri_or_token: Option<&str>) -> ProxyDiagnosticsSnapshot {
        self.state.block_cache.run_pending_tasks();
        let target_token = uri_or_token.and_then(extract_proxy_token);
        let now = Instant::now();
        let describe_entry = |entry: &RegisteredStream| match &entry.backing {
            StreamBacking::Vfs { vfs, .. } => {
                (vfs.active_failover_index(), Some("vfs".to_string()))
            }
            StreamBacking::Concat { vfs, .. } => {
                (vfs.active_failover_index(), Some("concat".to_string()))
            }
            StreamBacking::Http { .. } => (None, Some("http".to_string())),
            StreamBacking::Hls { .. } => (None, Some("hls".to_string())),
            StreamBacking::Memory { .. } => (None, Some("memory".to_string())),
        };

        let (active_tokens, max_tokens, mut failover_index, mut stream_backing) = self
            .state
            .tokens
            .lock()
            .map(|table| {
                let active = table.active_count();
                let max_t = table.max_tokens;
                let (fo, backing) = target_token
                    .as_deref()
                    .and_then(|tok| table.get(tok))
                    .filter(|e| e.is_live(now))
                    .map(describe_entry)
                    .unwrap_or((None, None));
                (active, max_t, fo, backing)
            })
            .unwrap_or((0, MAX_PROXY_TOKENS, None, None));

        if stream_backing.is_none() {
            if let Some(tok) = target_token.as_deref() {
                if let Ok(table) = self.state.sub_tokens.lock() {
                    if let Some((fo, backing)) = table
                        .get(tok)
                        .filter(|e| e.is_live(now))
                        .map(describe_entry)
                    {
                        failover_index = fo;
                        stream_backing = backing;
                    }
                }
            }
        }

        let cache_hits = self.state.metrics.cache_hits.load(Ordering::Relaxed);
        let cache_misses = self.state.metrics.cache_misses.load(Ordering::Relaxed);
        let total_lookups = cache_hits.saturating_add(cache_misses);
        let cache_hit_rate_pct = if total_lookups == 0 {
            0.0
        } else {
            ((cache_hits as f64) * 1000.0 / (total_lookups as f64)).round() / 10.0
        };

        ProxyDiagnosticsSnapshot {
            active_tokens,
            max_tokens,
            evicted_tokens: self.state.metrics.evicted_tokens.load(Ordering::Relaxed),
            cache_hits,
            cache_misses,
            cache_hit_rate_pct,
            cache_weighted_bytes: self.state.block_cache.weighted_size(),
            cache_capacity_bytes: CACHE_MAX_BYTES,
            bytes_served: self.state.metrics.bytes_served.load(Ordering::Relaxed),
            read_errors: self.state.metrics.read_errors.load(Ordering::Relaxed),
            failover_index,
            stream_backing,
        }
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

        self.insert_subtitle_stream(&TokenSpec {
            backing,
            size: effective_size,
            content_type,
            file_name: &file_name,
        })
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
    ///
    /// 对于文本字幕（`.srt`/`.ass`/`.ssa`/`.vtt`/`.lrc`），会尝试预先拉取（≤ 16 MiB）并自动探测转码
    /// 为干净 UTF-8，避免媒体服务器或远端字幕在 Media3 / libmpv 上出现乱码；失败或超大时回退流式代理。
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

        let (backing, effective_size) = if is_text_subtitle_filename(&name) {
            match fetch_upstream_text_subtitle_utf8(&client, &url, &headers).await {
                Some(bytes) => {
                    let len = bytes.len() as u64;
                    (StreamBacking::Memory { bytes }, len)
                }
                None => (
                    StreamBacking::Http {
                        client,
                        url,
                        headers,
                    },
                    0,
                ),
            }
        } else {
            (
                StreamBacking::Http {
                    client,
                    url,
                    headers,
                },
                0,
            )
        };

        self.insert_subtitle_stream(&TokenSpec {
            backing,
            size: effective_size,
            content_type,
            file_name: &name,
        })
    }

    /// 为远端需要认证头的图片资源（海报、背景图、头像、Trickplay 雪碧图）签发独立图片池回环 URL。
    ///
    /// 使用容量为 [`MAX_IMAGE_PROXY_TOKENS`]（4096）的独立 `image_tokens` LRU 表，
    /// 彻底隔离海量浏览图片请求与活跃视频/字幕播放流（64 槽位 `tokens` 表）。
    pub async fn register_upstream_image_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "image.jpg".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Http {
            client,
            url,
            headers,
        };
        self.insert_image_stream(&TokenSpec {
            backing,
            size: 0,
            content_type,
            file_name: &name,
        })
    }

    /// 为内存中的静态图片字节（如 Trickplay 缩略图/雪碧图缓存）签发独立图片池回环 URL。
    pub fn register_memory_image(&self, bytes: Bytes, file_name: &str) -> Result<String> {
        let size = bytes.len() as u64;
        let content_type = mime_for_filename(file_name);
        self.insert_image_stream(&TokenSpec {
            backing: StreamBacking::Memory { bytes },
            size,
            content_type,
            file_name,
        })
    }

    /// 为指定 VFS 图片文件（如本地/NAS Trickplay 雪碧图）签发独立图片池回环 URL（不占用 64 上限的媒体流令牌池）。
    pub async fn register_vfs_image(&self, vfs: Arc<dyn Vfs>, path: VfsPath) -> Result<String> {
        let size = vfs.stat(&path).await?.size;
        let file_name = path.file_name().unwrap_or("image.jpg").to_string();
        let content_type = mime_for_filename(&file_name);
        self.insert_image_stream(&TokenSpec {
            backing: StreamBacking::Vfs { vfs, path },
            size,
            content_type,
            file_name: &file_name,
        })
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

    /// 强制按 HLS 清单代理模式注册上游 HTTP/HTTPS 流（用于 Jellyfin / Emby 转码流等已协商为 HLS
    /// 的上游地址，即使上游路径不含 `.m3u8` 扩展名也能完整改写子清单与相对分片路径并注入鉴权头）。
    pub async fn register_upstream_hls_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let parsed = reqwest::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid upstream HLS URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "upstream HLS URL must use http or https scheme",
            ));
        }

        let sanitized_headers = sanitize_upstream_headers(headers);
        let client = self.state.client_follow_redirect(allow_insecure_tls)?;
        let sub_key = random_sub_key(&self.state.rng)?;
        let backing = StreamBacking::Hls {
            client,
            url: parsed.to_string(),
            headers: sanitized_headers,
            sub_urls: Arc::new(Mutex::new(HlsSubUrlTable::default())),
            next_sub_id: Arc::new(std::sync::atomic::AtomicU64::new(1)),
            sub_key,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size: 0,
                content_type: "application/vnd.apple.mpegurl; charset=utf-8",
                file_name: "index.m3u8",
            },
        )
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

        let sanitized_headers = sanitize_upstream_headers(headers);

        let client = self.state.client_follow_redirect(allow_insecure_tls)?;

        let file_name = infer_remote_filename(&parsed);
        let is_hls = looks_like_hls_url(&parsed);

        if is_hls {
            let sub_key = random_sub_key(&self.state.rng)?;
            let backing = StreamBacking::Hls {
                client,
                url: parsed.to_string(),
                headers: sanitized_headers,
                sub_urls: Arc::new(Mutex::new(HlsSubUrlTable::default())),
                next_sub_id: Arc::new(std::sync::atomic::AtomicU64::new(1)),
                sub_key,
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
            let mut table = self
                .state
                .tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy token map poisoned"))?;
            let evicted = table.insert_bounded(
                token.clone(),
                RegisteredStream::new(spec.backing.clone(), spec.size, spec.content_type),
            );
            if evicted > 0 {
                self.state
                    .metrics
                    .evicted_tokens
                    .fetch_add(evicted, Ordering::Relaxed);
            }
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

    fn insert_subtitle_stream(&self, spec: &TokenSpec<'_>) -> Result<String> {
        let token = random_hex_token(&self.state.rng)?;
        {
            let mut table = self
                .state
                .sub_tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy subtitle token map poisoned"))?;
            let _ = table.insert_bounded(
                token.clone(),
                RegisteredStream::new(spec.backing.clone(), spec.size, spec.content_type),
            );
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/sub/{token}/{encoded_name}",
            self.addr.port()
        ))
    }

    fn insert_image_stream(&self, spec: &TokenSpec<'_>) -> Result<String> {
        let token = random_hex_token(&self.state.rng)?;
        {
            let mut table = self
                .state
                .image_tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy image token map poisoned"))?;
            let _ = table.insert_bounded(
                token.clone(),
                RegisteredStream::new(spec.backing.clone(), spec.size, spec.content_type),
            );
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/img/{token}/{encoded_name}",
            self.addr.port()
        ))
    }
}

/// Extracts the proxy stream token from either a loopback proxy URL
/// (`http://127.0.0.1:<port>/(stream|sub|img|hls)/<token>/...`) or a raw hex token string.
fn extract_proxy_token(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(parsed) = reqwest::Url::parse(trimmed) {
        let mut segs = parsed.path_segments()?;
        let kind = segs.next()?;
        if matches!(kind, "stream" | "sub" | "img" | "hls") {
            let tok = segs.next()?.trim();
            if !tok.is_empty() {
                return Some(tok.to_string());
            }
        }
        return None;
    }
    let clean = trimmed.split(['?', '#', '/']).next().unwrap_or_default();
    if !clean.is_empty() && clean.bytes().all(|b| b.is_ascii_hexdigit()) {
        Some(clean.to_string())
    } else {
        None
    }
}

struct TokenSpec<'a> {
    backing: StreamBacking,
    size: u64,
    content_type: &'static str,
    file_name: &'a str,
}

/// 预读上游文本字幕并自动探测转码为 UTF-8（支持跨源不带凭据的有限跳转与 16 MiB 上限）。
async fn fetch_upstream_text_subtitle_utf8(
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
) -> Option<Bytes> {
    let origin = reqwest::Url::parse(url).ok()?;
    let mut current = origin.clone();
    let mut resp_opt = None;

    for _ in 0..=UPSTREAM_SUBTITLE_MAX_REDIRECTS {
        let same_origin = origin.scheme() == current.scheme()
            && origin.host_str() == current.host_str()
            && origin.port_or_known_default() == current.port_or_known_default();
        let mut req = client.get(current.as_str());
        if same_origin {
            for (k, v) in headers {
                req = req.header(k, v);
            }
        }
        let resp = match req.timeout(UPSTREAM_SUBTITLE_FETCH_TIMEOUT).send().await {
            Ok(r) => r,
            Err(err) => {
                tracing::debug!(
                    target: "fira_core::stream_proxy",
                    error = %err,
                    "upstream subtitle pre-fetch failed, falling back to HTTP proxy"
                );
                return None;
            }
        };
        if matches!(resp.status().as_u16(), 301 | 302 | 303 | 307 | 308) {
            let location = resp
                .headers()
                .get(header::LOCATION)
                .and_then(|v| v.to_str().ok())?;
            let next = current.join(location).ok()?;
            if !matches!(next.scheme(), "http" | "https") {
                return None;
            }
            current = next;
            continue;
        }
        resp_opt = Some(resp);
        break;
    }

    let resp = resp_opt?;
    if !resp.status().is_success() {
        return None;
    }
    if resp
        .content_length()
        .is_some_and(|len| len > MAX_TRANSCODE_SUBTITLE_BYTES)
    {
        return None;
    }

    let mut raw = Vec::new();
    let mut stream = resp.bytes_stream();
    while let Some(chunk_res) = stream.next().await {
        let chunk = match chunk_res {
            Ok(c) => c,
            Err(err) => {
                tracing::debug!(
                    target: "fira_core::stream_proxy",
                    error = %err,
                    "upstream subtitle stream read failed, falling back to HTTP proxy"
                );
                return None;
            }
        };
        if (raw.len() as u64).saturating_add(chunk.len() as u64) > MAX_TRANSCODE_SUBTITLE_BYTES {
            return None;
        }
        raw.extend_from_slice(&chunk);
    }
    if raw.is_empty() {
        return None;
    }
    let utf8 = fira_enrich::decode_subtitle_bytes(&raw);
    Some(Bytes::from(utf8.into_bytes()))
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
    let pinned = {
        let Ok(mut table) = state.tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        table.touch_and_pin(&token)
    };
    serve_stream_entry(method, state, token, pinned, headers).await
}

async fn handle_subtitle(
    method: Method,
    State(state): State<ProxyState>,
    AxumPath((token, _filename)): AxumPath<(String, String)>,
    headers: HeaderMap,
) -> Response {
    let pinned = {
        let Ok(mut table) = state.sub_tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        table.touch_and_pin(&token)
    };
    serve_stream_entry(method, state, token, pinned, headers).await
}

async fn handle_image(
    method: Method,
    State(state): State<ProxyState>,
    AxumPath((token, _filename)): AxumPath<(String, String)>,
    headers: HeaderMap,
) -> Response {
    let pinned = {
        let Ok(mut table) = state.image_tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        table.touch_and_pin(&token)
    };
    serve_stream_entry(method, state, token, pinned, headers).await
}

async fn serve_stream_entry(
    method: Method,
    state: ProxyState,
    token: String,
    pinned: Option<(RegisteredStream, ActiveStreamGuard)>,
    headers: HeaderMap,
) -> Response {
    let Some((entry, guard)) = pinned else {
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
        sub_key,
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
        return fetch_and_rewrite_hls(
            client,
            url,
            upstream_headers,
            &token,
            sub_urls,
            next_sub_id,
            &sub_key,
        )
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
        return passthrough_upstream(&entry, range_header, guard).await;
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

    if let StreamBacking::Http {
        client,
        url,
        headers: upstream_headers,
    } = entry.backing
    {
        return upstream_range_response(
            client,
            url,
            upstream_headers,
            entry.content_type,
            status == StatusCode::PARTIAL_CONTENT,
            start,
            end,
            total_size,
            guard,
        )
        .await;
    }

    if let StreamBacking::Vfs { .. } | StreamBacking::Concat { .. } = entry.backing {
        if let Some(cached_bytes) = try_serve_cached_range(
            &state.block_cache,
            &state.metrics,
            &token,
            start,
            end,
            content_len,
        ) {
            return builder
                .body(Body::from(cached_bytes))
                .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
        }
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
            Arc::clone(&state.metrics),
            guard,
        ),
        StreamBacking::Concat { vfs, segments } => concat_vfs_body(
            vfs,
            segments,
            start,
            end,
            total_size,
            token,
            state.block_cache.clone(),
            Arc::clone(&state.metrics),
            guard,
        ),
        StreamBacking::Memory { bytes } => {
            let s = usize::try_from(start).unwrap_or(0).min(bytes.len());
            let e_excl = usize::try_from(end.saturating_add(1))
                .unwrap_or(bytes.len())
                .min(bytes.len());
            let slice = bytes.slice(s..e_excl);
            state
                .metrics
                .bytes_served
                .fetch_add(slice.len() as u64, Ordering::Relaxed);
            Body::from(slice)
        }
        StreamBacking::Http { .. } | StreamBacking::Hls { .. } => {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response()
        }
    };

    builder
        .body(body)
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

/// 判断给定偏移是否属于热块缓存区：
/// 1. 长度 ≤ 2 MiB 的小范围随机读取；
/// 2. 文件前 2 MiB（MP4 ftyp/moov、MKV EBML/SeekHead）；
/// 3. 文件尾 2 MiB（MP4 尾部 moov、MKV 尾部 Cues）；
/// 4. 任意开放区间 Seek 请求起始处的前 1 MiB（消除快速拖动/重开流时的重复回源）。
#[inline]
fn is_hot_cache_offset(offset: u64, req_start: u64, total_size: u64, range_len: u64) -> bool {
    if range_len <= CACHEABLE_RANGE_MAX_BYTES {
        return true;
    }
    if offset < HOT_EDGE_BYTES {
        return true;
    }
    if total_size > 0 && offset >= total_size.saturating_sub(HOT_EDGE_BYTES) {
        return true;
    }
    offset < req_start.saturating_add(SEEK_HEAD_CACHE_BYTES)
}

/// 同步热块缓存快路径：当请求区间 ≤ 2 MiB 且覆盖的全部 256 KiB 对齐块均已命中无锁 `moka` 缓存时，
/// 直接零 `tokio::spawn`、零 `mpsc` 通道、单块零拷贝返回 `Bytes`，大幅压低 Seek 与头尾探测 P95 延迟。
fn try_serve_cached_range(
    block_cache: &BlockCache,
    metrics: &ProxyMetrics,
    token: &str,
    start: u64,
    end: u64,
    content_len: u64,
) -> Option<Bytes> {
    if content_len == 0 || content_len > CACHEABLE_RANGE_MAX_BYTES {
        return None;
    }
    let first_block = start / CACHE_BLOCK_SIZE;
    let last_block = end / CACHE_BLOCK_SIZE;

    if first_block == last_block {
        let block = block_cache.get(&(token.to_string(), first_block))?;
        let block_start = first_block.saturating_mul(CACHE_BLOCK_SIZE);
        let slice_start = usize::try_from(start.saturating_sub(block_start)).ok()?;
        let take = usize::try_from(content_len).ok()?;
        if slice_start.saturating_add(take) > block.len() {
            return None;
        }
        metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
        metrics
            .bytes_served
            .fetch_add(take as u64, Ordering::Relaxed);
        return Some(block.slice(slice_start..slice_start + take));
    }

    let num_blocks =
        usize::try_from(last_block.saturating_sub(first_block).saturating_add(1)).ok()?;
    let mut hits: Vec<Bytes> = Vec::with_capacity(num_blocks);
    for b in first_block..=last_block {
        let block = block_cache.get(&(token.to_string(), b))?;
        hits.push(block);
    }

    let total_len = usize::try_from(content_len).ok()?;
    let mut out = bytes::BytesMut::with_capacity(total_len);
    let stop_exclusive = end.saturating_add(1);
    for (idx, block) in hits.iter().enumerate() {
        let b_idx = first_block.saturating_add(idx as u64);
        let b_start = b_idx.saturating_mul(CACHE_BLOCK_SIZE);
        let b_end = b_start.saturating_add(block.len() as u64);
        let seg_start = start.max(b_start);
        let seg_end = stop_exclusive.min(b_end);
        if seg_end <= seg_start {
            return None;
        }
        let local_s = usize::try_from(seg_start.saturating_sub(b_start)).ok()?;
        let local_e = usize::try_from(seg_end.saturating_sub(b_start)).ok()?;
        if local_e > block.len() {
            return None;
        }
        out.extend_from_slice(&block[local_s..local_e]);
    }
    if out.len() != total_len {
        return None;
    }

    metrics
        .cache_hits
        .fetch_add(num_blocks as u64, Ordering::Relaxed);
    metrics
        .bytes_served
        .fetch_add(total_len as u64, Ordering::Relaxed);
    Some(out.freeze())
}

#[derive(Debug, Clone, Copy)]
enum VfsPlanItem {
    CachedBlock {
        block_idx: u64,
        block_start: u64,
        block_end: u64,
        slice_start: usize,
        slice_len: usize,
    },
    Direct {
        req_start: u64,
        req_end: u64,
    },
}

/// 惰性 O(1) 内存分块规划迭代器（避免 60 GiB 4K REMUX 开放区间 Seek 时一次性分配数万条 `Vec`）。
struct VfsChunkIter {
    cursor: u64,
    req_start: u64,
    stop_exclusive: u64,
    total_size: u64,
    range_len: u64,
    tail_hot_start: u64,
}

impl VfsChunkIter {
    fn new(start: u64, end: u64, total_size: u64) -> Self {
        let stop_exclusive = end.saturating_add(1);
        let range_len = stop_exclusive.saturating_sub(start);
        let tail_hot_start = total_size.saturating_sub(HOT_EDGE_BYTES);
        Self {
            cursor: start,
            req_start: start,
            stop_exclusive,
            total_size,
            range_len,
            tail_hot_start,
        }
    }
}

impl Iterator for VfsChunkIter {
    type Item = VfsPlanItem;

    fn next(&mut self) -> Option<Self::Item> {
        if self.cursor >= self.stop_exclusive {
            return None;
        }
        if is_hot_cache_offset(self.cursor, self.req_start, self.total_size, self.range_len) {
            let block_idx = self.cursor / CACHE_BLOCK_SIZE;
            let block_start = block_idx.saturating_mul(CACHE_BLOCK_SIZE);
            let block_end = block_start
                .saturating_add(CACHE_BLOCK_SIZE)
                .min(self.total_size);
            let slice_start = usize::try_from(self.cursor.saturating_sub(block_start)).unwrap_or(0);
            let take_end = block_end.min(self.stop_exclusive);
            let slice_len = usize::try_from(take_end.saturating_sub(self.cursor)).unwrap_or(0);
            if slice_len == 0 {
                self.cursor = self.stop_exclusive;
                return None;
            }
            self.cursor = take_end;
            Some(VfsPlanItem::CachedBlock {
                block_idx,
                block_start,
                block_end,
                slice_start,
                slice_len,
            })
        } else {
            let mut next_end = self
                .cursor
                .saturating_add(READ_CHUNK_SIZE)
                .min(self.stop_exclusive);
            if self.cursor < self.tail_hot_start && next_end > self.tail_hot_start {
                next_end = self.tail_hot_start;
            }
            if next_end <= self.cursor {
                self.cursor = self.stop_exclusive;
                return None;
            }
            let req_start = self.cursor;
            self.cursor = next_end;
            Some(VfsPlanItem::Direct {
                req_start,
                req_end: next_end,
            })
        }
    }
}

fn plan_vfs_chunks(start: u64, end: u64, total_size: u64) -> VfsChunkIter {
    VfsChunkIter::new(start, end, total_size)
}

/// 完整读取 `[start, end)`（遇到合法短读时自动循环补齐直到 `end` 或真实 EOF），
/// 防止将不完整的短读块写入热块缓存或跳过字节破坏 `Content-Length`。
async fn read_full_range(
    vfs: &Arc<dyn Vfs>,
    path: &VfsPath,
    start: u64,
    end: u64,
) -> Result<Bytes> {
    let want = end.saturating_sub(start);
    if want == 0 {
        return Ok(Bytes::new());
    }
    let first = vfs.read_range(path, start..end).await?;
    if first.is_empty() || (first.len() as u64) >= want {
        return Ok(first);
    }
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(first.len()));
    out.extend_from_slice(&first);
    let mut pos = start.saturating_add(first.len() as u64);
    while pos < end {
        let extra = vfs.read_range(path, pos..end).await?;
        if extra.is_empty() {
            break;
        }
        pos = pos.saturating_add(extra.len() as u64);
        out.extend_from_slice(&extra);
    }
    out.truncate(usize::try_from(want).unwrap_or(out.len()));
    Ok(Bytes::from(out))
}

#[allow(clippy::too_many_arguments)]
fn vfs_body(
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
    start: u64,
    end: u64,
    total_size: u64,
    token: String,
    block_cache: BlockCache,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    let plan = plan_vfs_chunks(start, end, total_size);
    // 启动并发流水线预读任务：
    // - 文件首尾各 2 MiB 与 Seek 起始 1 MiB 始终命中/填充无锁 `moka` 热块缓存；
    // - 顺序大流按 2 MiB（桌面）/ 1 MiB（移动）分块，通过 `buffered(VFS_PIPELINE_DEPTH)` 保持 3–4 路在途并发。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut pipelined = futures_util::stream::iter(plan.into_iter().map(|item| {
            let vfs = Arc::clone(&vfs);
            let path = path.clone();
            let token = token.clone();
            let block_cache = block_cache.clone();
            let metrics = Arc::clone(&metrics);
            async move {
                match item {
                    VfsPlanItem::CachedBlock {
                        block_idx,
                        block_start,
                        block_end,
                        slice_start,
                        slice_len,
                    } => {
                        let key = (token, block_idx);
                        let expected_block_len = block_end.saturating_sub(block_start);
                        let block = if let Some(hit) = block_cache.get(&key) {
                            metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
                            hit
                        } else {
                            metrics.cache_misses.fetch_add(1, Ordering::Relaxed);
                            match read_full_range(&vfs, &path, block_start, block_end).await {
                                Ok(b) => {
                                    // 仅在读满完整对齐块（达到 `block_end`）时入缓存，避免截断/短读污染热块缓存。
                                    if !b.is_empty() && (b.len() as u64) == expected_block_len {
                                        block_cache.insert(key, b.clone());
                                    }
                                    b
                                }
                                Err(err) => return (item, Err(err)),
                            }
                        };
                        if slice_start >= block.len() {
                            return (item, Ok(Bytes::new()));
                        }
                        let take = slice_len.min(block.len() - slice_start);
                        (item, Ok(block.slice(slice_start..slice_start + take)))
                    }
                    VfsPlanItem::Direct { req_start, req_end } => {
                        let expected = req_end.saturating_sub(req_start);
                        let res = vfs.read_range(&path, req_start..req_end).await.map(|b| {
                            if (b.len() as u64) > expected {
                                let take = usize::try_from(expected).unwrap_or(b.len());
                                b.slice(..take)
                            } else {
                                b
                            }
                        });
                        (item, res)
                    }
                }
            }
        }))
        .buffered(VFS_PIPELINE_DEPTH);

        loop {
            let next_item = tokio::select! {
                biased;
                _ = tx.closed() => break,
                item = pipelined.next() => item,
            };
            let Some((item, res)) = next_item else {
                break;
            };
            match res {
                Ok(chunk) if chunk.is_empty() => break,
                Ok(chunk) => {
                    let got = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        // 下游（如 mpv Seek 中断旧连接）已关闭，立即优雅退出并取消在途预读。
                        break;
                    }
                    metrics.bytes_served.fetch_add(got, Ordering::Relaxed);
                    // 若顺序直读分块出现合法短读，补齐该块剩余字节避免跳过数据。
                    if let VfsPlanItem::Direct { req_start, req_end } = item {
                        let expected = req_end.saturating_sub(req_start);
                        if got < expected {
                            let mut rem_start = req_start.saturating_add(got);
                            let mut hit_eof = false;
                            while rem_start < req_end {
                                let fill = tokio::select! {
                                    biased;
                                    _ = tx.closed() => return,
                                    r = vfs.read_range(&path, rem_start..req_end) => r,
                                };
                                match fill {
                                    Ok(extra) if extra.is_empty() => {
                                        hit_eof = true;
                                        break;
                                    }
                                    Ok(extra) => {
                                        let n = extra.len() as u64;
                                        if tx.send(Ok(extra)).await.is_err() {
                                            return;
                                        }
                                        metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                                        rem_start = rem_start.saturating_add(n);
                                    }
                                    Err(err) => {
                                        metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                                        tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs short-read fill failed");
                                        let _ = tx
                                            .send(Err(std::io::Error::other(err.to_string())))
                                            .await;
                                        return;
                                    }
                                }
                            }
                            if hit_eof {
                                break;
                            }
                        }
                    }
                }
                Err(err) => {
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs chunk read failed");
                    let _ = tx.send(Err(std::io::Error::other(err.to_string()))).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

/// 跨虚拟拼接段精确读取 `[start, end)`（遇到短读自动循环补齐，遇到片段提前 EOF 立即连同已读前缀报错，
/// 供 Blu-ray / ISO Concat 热块缓存与跨片段顺序预读共用）。
async fn read_concat_full_range(
    vfs: &Arc<dyn Vfs>,
    segments: &[ConcatSegment],
    start: u64,
    end: u64,
) -> std::result::Result<Bytes, (Option<Bytes>, std::io::Error)> {
    let want = end.saturating_sub(start);
    if want == 0 {
        return Ok(Bytes::new());
    }
    let items = plan_concat_chunks(segments, start, end.saturating_sub(1));
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(0));
    for item in items {
        let mut rem_start = item.local_start;
        while rem_start < item.local_end {
            let chunk = match vfs.read_range(&item.path, rem_start..item.local_end).await {
                Ok(c) => c,
                Err(e) => {
                    let prefix = (!out.is_empty()).then(|| Bytes::from(out));
                    return Err((prefix, std::io::Error::other(e.to_string())));
                }
            };
            if chunk.is_empty() {
                let prefix = (!out.is_empty()).then(|| Bytes::from(out));
                return Err((
                    prefix,
                    std::io::Error::new(
                        std::io::ErrorKind::UnexpectedEof,
                        format!(
                            "concat segment '{}' ended early at offset {} (expected up to {})",
                            item.path.as_str(),
                            rem_start,
                            item.local_end
                        ),
                    ),
                ));
            }
            let take = chunk.len().min(
                usize::try_from(item.local_end.saturating_sub(rem_start)).unwrap_or(chunk.len()),
            );
            out.extend_from_slice(&chunk[..take]);
            rem_start = rem_start.saturating_add(take as u64);
        }
    }
    Ok(Bytes::from(out))
}

#[derive(Clone)]
struct ConcatPlanItem {
    path: VfsPath,
    local_start: u64,
    local_end: u64,
}

fn plan_concat_chunks(segments: &[ConcatSegment], start: u64, end: u64) -> Vec<ConcatPlanItem> {
    let mut plan = Vec::new();
    let mut cursor = start;
    let stop_exclusive = end.saturating_add(1);
    let mut seg_idx = segments.partition_point(|s| s.offset.saturating_add(s.size) <= cursor);

    while cursor < stop_exclusive && seg_idx < segments.len() {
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
        plan.push(ConcatPlanItem {
            path: seg.path.clone(),
            local_start,
            local_end,
        });
        cursor = global_next_end;
        if cursor >= seg_end {
            seg_idx += 1;
        }
    }
    plan
}

#[allow(clippy::too_many_arguments)]
fn concat_vfs_body(
    vfs: Arc<dyn Vfs>,
    segments: Arc<[ConcatSegment]>,
    start: u64,
    end: u64,
    total_size: u64,
    token: String,
    block_cache: BlockCache,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    let plan = plan_vfs_chunks(start, end, total_size);
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(PREFETCH_SLOTS);
    tokio::spawn(async move {
        let mut pipelined = futures_util::stream::iter(plan.into_iter().map(|item| {
            let vfs = Arc::clone(&vfs);
            let segments = Arc::clone(&segments);
            let token = token.clone();
            let block_cache = block_cache.clone();
            let metrics = Arc::clone(&metrics);
            async move {
                match item {
                    VfsPlanItem::CachedBlock {
                        block_idx,
                        block_start,
                        block_end,
                        slice_start,
                        slice_len,
                    } => {
                        let key = (token, block_idx);
                        let expected_block_len = block_end.saturating_sub(block_start);
                        let block = if let Some(hit) = block_cache.get(&key) {
                            metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
                            hit
                        } else {
                            metrics.cache_misses.fetch_add(1, Ordering::Relaxed);
                            match read_concat_full_range(&vfs, &segments, block_start, block_end)
                                .await
                            {
                                Ok(b) => {
                                    if !b.is_empty() && (b.len() as u64) == expected_block_len {
                                        block_cache.insert(key, b.clone());
                                    }
                                    b
                                }
                                Err((partial, err)) => {
                                    let sliced_partial = partial.and_then(|p| {
                                        if slice_start >= p.len() {
                                            None
                                        } else {
                                            let take = slice_len.min(p.len() - slice_start);
                                            (take > 0)
                                                .then(|| p.slice(slice_start..slice_start + take))
                                        }
                                    });
                                    return Err((sliced_partial, err));
                                }
                            }
                        };
                        if slice_start >= block.len() {
                            return Ok(Bytes::new());
                        }
                        let take = slice_len.min(block.len() - slice_start);
                        Ok(block.slice(slice_start..slice_start + take))
                    }
                    VfsPlanItem::Direct { req_start, req_end } => {
                        read_concat_full_range(&vfs, &segments, req_start, req_end).await
                    }
                }
            }
        }))
        .buffered(VFS_PIPELINE_DEPTH);

        loop {
            let next_item = tokio::select! {
                biased;
                _ = tx.closed() => break,
                item = pipelined.next() => item,
            };
            let Some(res) = next_item else {
                break;
            };
            match res {
                Ok(chunk) if chunk.is_empty() => break,
                Ok(chunk) => {
                    let n = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                    metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                }
                Err((partial, err)) => {
                    if let Some(prefix) = partial {
                        let n = prefix.len() as u64;
                        if tx.send(Ok(prefix)).await.is_err() {
                            break;
                        }
                        metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                    }
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    tracing::warn!(
                        target: "fira_core::stream_proxy",
                        error = %err,
                        "concat vfs stream read failed"
                    );
                    let _ = tx.send(Err(err)).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

/// 解析 HTTP `Content-Range: bytes <start>-<end>/<total|*>`。
fn parse_content_range(raw: &str) -> Option<(u64, u64, Option<u64>)> {
    let trimmed = raw.trim();
    if trimmed.len() < 6 || !trimmed[..6].eq_ignore_ascii_case("bytes ") {
        return None;
    }
    let rest = trimmed[6..].trim();
    let (range_part, total_part) = rest.split_once('/')?;
    let (start_s, end_s) = range_part.trim().split_once('-')?;
    let start: u64 = start_s.trim().parse().ok()?;
    let end: u64 = end_s.trim().parse().ok()?;
    if start > end {
        return None;
    }
    let total_trimmed = total_part.trim();
    let total = if total_trimmed == "*" {
        None
    } else {
        let t: u64 = total_trimmed.parse().ok()?;
        if end >= t {
            return None;
        }
        Some(t)
    };
    Some((start, end, total))
}

/// Pass through upstream expiry/auth status codes (`401`/`403`/`410`) with stripped headers and
/// empty body so `DirectLinkExpiryRefreshGuard` can silently refresh expiring URLs without leaking
/// `WWW-Authenticate` challenges or sensitive error payloads.
fn sanitized_expiry_passthrough(status: StatusCode) -> Option<Response> {
    if matches!(
        status,
        StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN | StatusCode::GONE
    ) {
        Some(
            Response::builder()
                .status(status)
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::empty())
                .unwrap_or_else(|_| status.into_response()),
        )
    } else {
        None
    }
}

#[allow(clippy::too_many_arguments)]
async fn upstream_range_response(
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    content_type: &'static str,
    partial_response: bool,
    start: u64,
    end: u64,
    total_size: u64,
    guard: ActiveStreamGuard,
) -> Response {
    let mut req = client
        .get(&url)
        .header(header::RANGE, format!("bytes={start}-{end}"));
    for (name, value) in &headers {
        req = req.header(name, value);
    }
    let first_resp = match req.send().await {
        Ok(r) => r,
        Err(err) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "upstream request failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };
    let upstream_status = first_resp.status();
    if !(upstream_status.is_success() || upstream_status == StatusCode::PARTIAL_CONTENT) {
        let mapped = match upstream_status {
            StatusCode::NOT_FOUND => StatusCode::NOT_FOUND,
            StatusCode::RANGE_NOT_SATISFIABLE => StatusCode::RANGE_NOT_SATISFIABLE,
            // Pass through expiry/auth status codes so DirectLinkExpiryRefreshGuard can
            // trigger silent URL refresh, while dropping upstream headers (e.g. WWW-Authenticate)
            // and sensitive error bodies.
            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN | StatusCode::GONE => upstream_status,
            _ => StatusCode::BAD_GATEWAY,
        };
        return Response::builder()
            .status(mapped)
            .header(header::CACHE_CONTROL, "no-store")
            .body(Body::empty())
            .unwrap_or_else(|_| mapped.into_response());
    }
    if upstream_status == StatusCode::OK && start > 0 {
        // 上游忽略了 Range 请求，直接返回了完整响应；避免返回错位数据。
        return StatusCode::BAD_GATEWAY.into_response();
    }

    let mut eff_total = total_size;
    let mut eff_end = end;
    let first_is_full_ok = upstream_status == StatusCode::OK;

    if upstream_status == StatusCode::PARTIAL_CONTENT {
        if let Some(raw_cr) = first_resp
            .headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok())
        {
            let Some((u_start, _u_end, u_total)) = parse_content_range(raw_cr) else {
                return StatusCode::BAD_GATEWAY.into_response();
            };
            if u_start != start {
                return StatusCode::BAD_GATEWAY.into_response();
            }
            if let Some(actual_total) = u_total {
                if actual_total == 0 || start >= actual_total {
                    let mut resp = StatusCode::RANGE_NOT_SATISFIABLE.into_response();
                    if let Ok(val) = format!("bytes */{actual_total}").parse() {
                        resp.headers_mut().insert(header::CONTENT_RANGE, val);
                    }
                    return resp;
                }
                eff_total = actual_total;
                eff_end = end.min(actual_total - 1);
            }
        }
    } else if first_is_full_ok {
        if let Some(actual_len) = first_resp.content_length() {
            if actual_len == 0 {
                return Response::builder()
                    .status(StatusCode::OK)
                    .header(header::CONTENT_TYPE, content_type)
                    .header(header::ACCEPT_RANGES, "bytes")
                    .header(header::CONTENT_LENGTH, "0")
                    .header(header::CACHE_CONTROL, "no-store")
                    .body(Body::empty())
                    .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
            }
            if actual_len < eff_total {
                eff_total = actual_len;
                eff_end = end.min(actual_len - 1);
            }
        }
    }

    let content_len = eff_end.saturating_sub(start) + 1;
    let downstream_status = if partial_response {
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };

    let mut builder = Response::builder()
        .status(downstream_status)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_LENGTH, content_len.to_string())
        .header(header::CACHE_CONTROL, "no-store");

    if downstream_status == StatusCode::PARTIAL_CONTENT {
        builder = builder.header(
            header::CONTENT_RANGE,
            format!("bytes {start}-{eff_end}/{eff_total}"),
        );
    }

    let body = http_range_continuation_body(
        client,
        url,
        headers,
        first_resp,
        first_is_full_ok,
        start,
        eff_end,
        guard,
    );
    builder
        .body(body)
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

#[allow(clippy::too_many_arguments)]
fn http_range_continuation_body(
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    first_resp: reqwest::Response,
    first_is_full_ok: bool,
    start: u64,
    eff_end: u64,
    guard: ActiveStreamGuard,
) -> Body {
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(HTTP_PREFETCH_SLOTS);
    tokio::spawn(async move {
        let stop_exclusive = eff_end.saturating_add(1);
        let mut cursor = start;
        let mut current_resp = first_resp;
        let mut allow_continuation = !first_is_full_ok;

        loop {
            let mut forwarded_this_resp: u64 = 0;
            let mut upstream = current_resp.bytes_stream();
            loop {
                let remaining = stop_exclusive.saturating_sub(cursor);
                if remaining == 0 {
                    return;
                }
                let next_chunk = tokio::select! {
                    biased;
                    _ = tx.closed() => return,
                    item = upstream.next() => item,
                };
                match next_chunk {
                    Some(Ok(chunk)) => {
                        if chunk.is_empty() {
                            continue;
                        }
                        let take = (chunk.len() as u64).min(remaining) as usize;
                        let out = if take < chunk.len() {
                            chunk.slice(..take)
                        } else {
                            chunk
                        };
                        if tx.send(Ok(out)).await.is_err() {
                            return;
                        }
                        cursor = cursor.saturating_add(take as u64);
                        forwarded_this_resp = forwarded_this_resp.saturating_add(take as u64);
                        if cursor >= stop_exclusive {
                            return;
                        }
                    }
                    Some(Err(err)) => {
                        let _ = tx.send(Err(std::io::Error::other(err))).await;
                        return;
                    }
                    None => break,
                }
            }

            if cursor >= stop_exclusive {
                return;
            }
            if !allow_continuation || forwarded_this_resp == 0 {
                let _ = tx
                    .send(Err(std::io::Error::new(
                        std::io::ErrorKind::UnexpectedEof,
                        format!(
                            "upstream HTTP range ended early at offset {cursor} (expected through {eff_end})"
                        ),
                    )))
                    .await;
                return;
            }

            // 上游返回了合法短 206 分块，继续拉取剩余子区间直到完整满足 [start, eff_end]。
            let mut req = client
                .get(&url)
                .header(header::RANGE, format!("bytes={cursor}-{eff_end}"));
            for (name, value) in &headers {
                req = req.header(name, value);
            }
            let next_resp = tokio::select! {
                biased;
                _ = tx.closed() => return,
                res = req.send() => res,
            };
            let next_resp = match next_resp {
                Ok(r) => r,
                Err(err) => {
                    let _ = tx.send(Err(std::io::Error::other(err))).await;
                    return;
                }
            };
            let status = next_resp.status();
            if status != StatusCode::PARTIAL_CONTENT {
                let _ = tx
                    .send(Err(std::io::Error::new(
                        std::io::ErrorKind::UnexpectedEof,
                        format!("upstream continuation returned unexpected status {status}"),
                    )))
                    .await;
                return;
            }
            if let Some(raw_cr) = next_resp
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok())
            {
                match parse_content_range(raw_cr) {
                    Some((u_start, _, _)) if u_start == cursor => {}
                    _ => {
                        let _ = tx
                            .send(Err(std::io::Error::other(format!(
                                "upstream continuation Content-Range mismatch: {raw_cr} (expected start {cursor})"
                            ))))
                            .await;
                        return;
                    }
                }
            }
            current_resp = next_resp;
            allow_continuation = true;
        }
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

async fn passthrough_upstream(
    entry: &RegisteredStream,
    range_header: Option<&str>,
    guard: ActiveStreamGuard,
) -> Response {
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
    if let Some(passthrough) = sanitized_expiry_passthrough(upstream_status) {
        return passthrough;
    }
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
        .body(http_stream_body(resp, guard))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

async fn handle_hls_sub(
    method: Method,
    State(state): State<ProxyState>,
    AxumPath((token, sub_id)): AxumPath<(String, String)>,
    headers: HeaderMap,
) -> Response {
    let pinned = {
        let Ok(mut table) = state.tokens.lock() else {
            return StatusCode::INTERNAL_SERVER_ERROR.into_response();
        };
        table.touch_and_pin(&token)
    };

    let Some((entry, guard)) = pinned else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let StreamBacking::Hls {
        client,
        url: playlist_url,
        headers: upstream_headers,
        sub_urls,
        next_sub_id,
        sub_key,
    } = entry.backing
    else {
        return StatusCode::NOT_FOUND.into_response();
    };

    let target_url = resolve_hls_sub_url(&sub_id, &sub_urls, &sub_key);
    let Some(target_url) = target_url else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let forward_headers = filter_hls_sub_headers(&playlist_url, &target_url, &upstream_headers);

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
            &forward_headers,
            &token,
            &sub_urls,
            &next_sub_id,
            &sub_key,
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
    for (name, value) in &forward_headers {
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
    if let Some(passthrough) = sanitized_expiry_passthrough(upstream_status) {
        return passthrough;
    }
    if !(upstream_status.is_success() || upstream_status == StatusCode::PARTIAL_CONTENT) {
        return StatusCode::BAD_GATEWAY.into_response();
    }
    let final_url = resp.url().clone();
    let raw_content_type = resp
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string);
    let content_type = raw_content_type
        .clone()
        .unwrap_or_else(|| mime_for_filename(&sub_id).to_string());

    // 无扩展名子清单兜底识别（Issue #17）：
    // 1) 上游响应 Content-Type 明确为 mpegurl；
    // 2) 或响应类型为文本/未知/octet-stream 且首个非空分块以 `#EXTM3U` 开头。
    if method == Method::GET && upstream_status == StatusCode::OK {
        if is_mpegurl_content_type(raw_content_type.as_deref()) {
            let Some(body) = read_bounded_playlist_text(resp).await else {
                return StatusCode::BAD_GATEWAY.into_response();
            };
            let rewritten =
                rewrite_hls_manifest(&body, &final_url, &token, &sub_urls, &next_sub_id, &sub_key);
            return Response::builder()
                .status(StatusCode::OK)
                .header(
                    header::CONTENT_TYPE,
                    "application/vnd.apple.mpegurl; charset=utf-8",
                )
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::from(rewritten))
                .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
        }

        let may_sniff = resp.headers().get(header::CONTENT_RANGE).is_none()
            && resp
                .content_length()
                .is_none_or(|len| len <= MAX_HLS_PLAYLIST_BYTES)
            && may_be_untyped_playlist_content_type(raw_content_type.as_deref());
        if may_sniff {
            let cl_hdr = resp.headers().get(header::CONTENT_LENGTH).cloned();
            let cr_hdr = resp.headers().get(header::CONTENT_RANGE).cloned();
            let ar_hdr = resp.headers().get(header::ACCEPT_RANGES).cloned();
            let mut stream = resp.bytes_stream();
            let mut first_non_empty: Option<Bytes> = None;
            while let Some(item) = stream.next().await {
                match item {
                    Ok(chunk) if chunk.is_empty() => continue,
                    Ok(chunk) => {
                        first_non_empty = Some(chunk);
                        break;
                    }
                    Err(err) => {
                        tracing::debug!(
                            target: "fira_core::stream_proxy",
                            error = %err,
                            "hls sub-resource sniff read failed"
                        );
                        return StatusCode::BAD_GATEWAY.into_response();
                    }
                }
            }

            if let Some(first) = first_non_empty {
                if starts_with_extm3u(&first) {
                    let mut buf = first.to_vec();
                    while let Some(item) = stream.next().await {
                        match item {
                            Ok(chunk) => {
                                if (buf.len() as u64).saturating_add(chunk.len() as u64)
                                    > MAX_HLS_PLAYLIST_BYTES
                                {
                                    return StatusCode::BAD_GATEWAY.into_response();
                                }
                                buf.extend_from_slice(&chunk);
                            }
                            Err(err) => {
                                tracing::debug!(
                                    target: "fira_core::stream_proxy",
                                    error = %err,
                                    "hls sniffed playlist read failed"
                                );
                                return StatusCode::BAD_GATEWAY.into_response();
                            }
                        }
                    }
                    let body = String::from_utf8_lossy(&buf);
                    let rewritten = rewrite_hls_manifest(
                        &body,
                        &final_url,
                        &token,
                        &sub_urls,
                        &next_sub_id,
                        &sub_key,
                    );
                    return Response::builder()
                        .status(StatusCode::OK)
                        .header(
                            header::CONTENT_TYPE,
                            "application/vnd.apple.mpegurl; charset=utf-8",
                        )
                        .header(header::CACHE_CONTROL, "no-store")
                        .body(Body::from(rewritten))
                        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
                }

                let mut builder = Response::builder()
                    .status(upstream_status)
                    .header(header::CONTENT_TYPE, content_type)
                    .header(header::CACHE_CONTROL, "no-store");
                if let Some(cl) = cl_hdr {
                    builder = builder.header(header::CONTENT_LENGTH, cl);
                }
                if let Some(cr) = cr_hdr {
                    builder = builder.header(header::CONTENT_RANGE, cr);
                }
                if let Some(ar) = ar_hdr {
                    builder = builder.header(header::ACCEPT_RANGES, ar);
                }
                return builder
                    .body(http_stream_body_from_stream(Some(first), stream, guard))
                    .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
            } else {
                let mut builder = Response::builder()
                    .status(upstream_status)
                    .header(header::CONTENT_TYPE, content_type)
                    .header(header::CACHE_CONTROL, "no-store");
                if let Some(cl) = cl_hdr {
                    builder = builder.header(header::CONTENT_LENGTH, cl);
                }
                return builder
                    .body(Body::empty())
                    .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
            }
        }
    }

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
        .body(http_stream_body(resp, guard))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

async fn read_bounded_playlist_text(resp: reqwest::Response) -> Option<String> {
    if resp
        .content_length()
        .is_some_and(|len| len > MAX_HLS_PLAYLIST_BYTES)
    {
        return None;
    }
    let mut buf = Vec::new();
    let mut stream = resp.bytes_stream();
    while let Some(item) = stream.next().await {
        let chunk = item.ok()?;
        if (buf.len() as u64).saturating_add(chunk.len() as u64) > MAX_HLS_PLAYLIST_BYTES {
            return None;
        }
        buf.extend_from_slice(&chunk);
    }
    Some(String::from_utf8_lossy(&buf).into_owned())
}

fn is_mpegurl_content_type(ct: Option<&str>) -> bool {
    ct.is_some_and(|s| s.to_ascii_lowercase().contains("mpegurl"))
}

fn may_be_untyped_playlist_content_type(ct: Option<&str>) -> bool {
    let Some(raw) = ct else {
        return true;
    };
    let lower = raw
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    lower.is_empty()
        || lower.starts_with("text/")
        || lower == "application/octet-stream"
        || lower == "binary/octet-stream"
}

fn starts_with_extm3u(bytes: &[u8]) -> bool {
    let trimmed = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes);
    let idx = trimmed
        .iter()
        .position(|b| !matches!(b, b' ' | b'\t' | b'\r' | b'\n'))
        .unwrap_or(trimmed.len());
    trimmed[idx..].starts_with(b"#EXTM3U")
}

async fn fetch_and_rewrite_hls(
    client: &reqwest::Client,
    playlist_url: &str,
    upstream_headers: &[(String, String)],
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
    sub_key: &[u8; 16],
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
    let upstream_status = resp.status();
    if let Some(passthrough) = sanitized_expiry_passthrough(upstream_status) {
        return passthrough;
    }
    if !upstream_status.is_success() {
        return StatusCode::BAD_GATEWAY.into_response();
    }
    let final_url = resp.url().clone();
    let Some(body) = read_bounded_playlist_text(resp).await else {
        tracing::debug!(target: "fira_core::stream_proxy", "hls playlist body read failed or exceeded limit");
        return StatusCode::BAD_GATEWAY.into_response();
    };

    let rewritten = rewrite_hls_manifest(&body, &final_url, token, sub_urls, next_sub_id, sub_key);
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

fn is_vod_or_oversized_hls_manifest(manifest: &str) -> bool {
    let mut uri_lines: usize = 0;
    for raw_line in manifest.lines() {
        let trimmed = raw_line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.starts_with('#') {
            let upper = trimmed.to_ascii_uppercase();
            if upper == "#EXT-X-ENDLIST"
                || upper.starts_with("#EXT-X-ENDLIST:")
                || upper.starts_with("#EXT-X-PLAYLIST-TYPE:VOD")
            {
                return true;
            }
        } else {
            uri_lines += 1;
            if uri_lines > MAX_HLS_SUB_URLS {
                return true;
            }
        }
    }
    false
}

fn rewrite_hls_manifest(
    manifest: &str,
    base_url: &reqwest::Url,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
    sub_key: &[u8; 16],
) -> String {
    let vod_base_id = if is_vod_or_oversized_hls_manifest(manifest) {
        sub_urls
            .lock()
            .ok()
            .and_then(|mut table| table.register_base(base_url.as_str()))
    } else {
        None
    };
    let base_dir = base_url.join("./").ok().map(|u| u.to_string());

    let mut out = String::with_capacity(manifest.len() + 256);
    let mut expect_variant_playlist = false;
    for raw_line in manifest.lines() {
        let line = raw_line.trim_end_matches('\r');
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push('\n');
            continue;
        }
        if trimmed.starts_with('#') {
            let upper_prefix = trimmed.get(..26).unwrap_or(trimmed).to_ascii_uppercase();
            if upper_prefix.starts_with("#EXT-X-STREAM-INF:") {
                expect_variant_playlist = true;
            }
            if trimmed.contains("URI=\"") {
                let uri_is_playlist = upper_prefix.starts_with("#EXT-X-MEDIA:")
                    || upper_prefix.starts_with("#EXT-X-I-FRAME-STREAM-INF:");
                let uri_is_key = upper_prefix.starts_with("#EXT-X-KEY:")
                    || upper_prefix.starts_with("#EXT-X-SESSION-KEY:");
                out.push_str(&rewrite_hls_uri_attrs(
                    line,
                    base_url,
                    base_dir.as_deref(),
                    token,
                    sub_urls,
                    next_sub_id,
                    sub_key,
                    vod_base_id,
                    uri_is_playlist,
                    uri_is_key,
                ));
            } else {
                out.push_str(line);
            }
            out.push('\n');
            continue;
        }
        let is_playlist = expect_variant_playlist;
        expect_variant_playlist = false;
        if let Ok(resolved) = base_url.join(trimmed) {
            if matches!(resolved.scheme(), "http" | "https") {
                let sub_path = register_hls_sub_url_with_opts(
                    &resolved,
                    base_url,
                    base_dir.as_deref(),
                    token,
                    sub_urls,
                    next_sub_id,
                    sub_key,
                    vod_base_id,
                    is_playlist,
                    false,
                );
                out.push_str(&sub_path);
            } else {
                out.push_str(line);
            }
        } else {
            out.push_str(line);
        }
        out.push('\n');
    }
    out
}

#[allow(clippy::too_many_arguments)]
fn rewrite_hls_uri_attrs(
    line: &str,
    base_url: &reqwest::Url,
    base_dir: Option<&str>,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
    sub_key: &[u8; 16],
    vod_base_id: Option<usize>,
    force_playlist: bool,
    force_key: bool,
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
            if matches!(resolved.scheme(), "http" | "https") {
                let proxied = register_hls_sub_url_with_opts(
                    &resolved,
                    base_url,
                    base_dir,
                    token,
                    sub_urls,
                    next_sub_id,
                    sub_key,
                    vod_base_id,
                    force_playlist,
                    force_key,
                );
                result.push_str(&proxied);
            } else {
                result.push_str(uri_val);
            }
        } else {
            result.push_str(uri_val);
        }
        result.push('"');
        rest = &after[end_quote + 1..];
    }
    result.push_str(rest);
    result
}

#[allow(clippy::too_many_arguments)]
fn register_hls_sub_url_with_opts(
    resolved: &reqwest::Url,
    base_url: &reqwest::Url,
    base_dir: Option<&str>,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
    sub_key: &[u8; 16],
    vod_base_id: Option<usize>,
    force_playlist: bool,
    force_key: bool,
) -> String {
    let ext = if force_playlist || looks_like_hls_url(resolved) {
        "m3u8"
    } else if force_key {
        "key"
    } else {
        infer_hls_segment_ext(resolved)
    };

    // 长 VOD 清单分片（非子清单、非密钥）采用有界基础 URL + HMAC 认证可逆编码，
    // 保证无论分片数量是否超过 8,192（如 10,000+ 分片长片），任意历史分片与回跳 Seek 均 O(1) 内存无损可寻址。
    if let Some(base_id) = vod_base_id {
        if ext != "m3u8" && ext != "key" {
            let compact = compact_vod_ref(resolved, base_url, base_dir);
            if let Some(sub_id) = encode_vod_sub_id(base_id, compact, ext, sub_key) {
                return format!("/hls/{token}/{sub_id}");
            }
        }
    }

    let seq = next_sub_id.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let sub_id = format!("s{seq}.{ext}");
    if let Ok(mut table) = sub_urls.lock() {
        table.insert(sub_id.clone(), resolved.to_string());
    }
    format!("/hls/{token}/{sub_id}")
}

#[cfg(test)]
fn register_hls_sub_url(
    resolved: &reqwest::Url,
    token: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    next_sub_id: &Arc<std::sync::atomic::AtomicU64>,
) -> String {
    let dummy_key = [0u8; 16];
    register_hls_sub_url_with_opts(
        resolved,
        resolved,
        None,
        token,
        sub_urls,
        next_sub_id,
        &dummy_key,
        None,
        false,
        false,
    )
}

fn infer_hls_segment_ext(resolved: &reqwest::Url) -> &'static str {
    resolved
        .path()
        .rsplit('/')
        .next()
        .and_then(|seg| seg.rsplit_once('.'))
        .map(|(_, e)| e.to_ascii_lowercase())
        .filter(|e| !e.is_empty() && e.len() <= 6 && e.chars().all(|c| c.is_ascii_alphanumeric()))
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
}

fn compact_vod_ref<'a>(
    resolved: &'a reqwest::Url,
    base_url: &reqwest::Url,
    base_dir: Option<&str>,
) -> &'a str {
    if let Some(dir) = base_dir {
        if let Some(rel) = resolved.as_str().strip_prefix(dir) {
            if !rel.is_empty()
                && !rel.starts_with('?')
                && !rel.starts_with('#')
                && !rel.starts_with('/')
                && base_url.join(rel).ok().as_ref() == Some(resolved)
            {
                return rel;
            }
        }
    }
    resolved.as_str()
}

fn vod_mac_tag(sub_key: &[u8; 16], base_id: usize, payload: &[u8]) -> [u8; 8] {
    let hmac_key = ring::hmac::Key::new(ring::hmac::HMAC_SHA256, sub_key);
    let mut ctx = ring::hmac::Context::with_key(&hmac_key);
    ctx.update(&(base_id as u64).to_be_bytes());
    ctx.update(b":");
    ctx.update(payload);
    let digest = ctx.sign();
    let mut tag = [0u8; 8];
    tag.copy_from_slice(&digest.as_ref()[..8]);
    tag
}

fn vod_xor_mask(sub_key: &[u8; 16], base_id: usize, tag: &[u8; 8], buf: &mut [u8]) {
    let mut counter: u32 = 0;
    let mut offset = 0usize;
    while offset < buf.len() {
        let mut ctx = ring::digest::Context::new(&ring::digest::SHA256);
        ctx.update(sub_key);
        ctx.update(&(base_id as u64).to_be_bytes());
        ctx.update(tag);
        ctx.update(&counter.to_be_bytes());
        let block = ctx.finish();
        let bytes = block.as_ref();
        let take = (buf.len() - offset).min(bytes.len());
        for i in 0..take {
            buf[offset + i] ^= bytes[i];
        }
        offset += take;
        counter = counter.wrapping_add(1);
    }
}

fn encode_vod_sub_id(
    base_id: usize,
    compact_ref: &str,
    ext: &str,
    sub_key: &[u8; 16],
) -> Option<String> {
    let raw = compact_ref.as_bytes();
    if raw.is_empty() || raw.len() > MAX_VOD_REF_BYTES {
        return None;
    }
    let tag = vod_mac_tag(sub_key, base_id, raw);
    let mut masked = raw.to_vec();
    vod_xor_mask(sub_key, base_id, &tag, &mut masked);
    let mut blob = Vec::with_capacity(8 + masked.len());
    blob.extend_from_slice(&tag);
    blob.extend_from_slice(&masked);
    let encoded = base64url_encode(&blob);
    Some(format!("v{base_id}_{encoded}.{ext}"))
}

fn resolve_hls_sub_url(
    sub_id: &str,
    sub_urls: &Arc<Mutex<HlsSubUrlTable>>,
    sub_key: &[u8; 16],
) -> Option<String> {
    if let Some(rest) = sub_id.strip_prefix('v') {
        if let Some((base_s, body_with_ext)) = rest.split_once('_') {
            if let Ok(base_id) = base_s.parse::<usize>() {
                let encoded = body_with_ext
                    .rsplit_once('.')
                    .map(|(b, _)| b)
                    .unwrap_or(body_with_ext);
                let blob = base64url_decode(encoded)?;
                if blob.len() <= 8 {
                    return None;
                }
                let mut tag = [0u8; 8];
                tag.copy_from_slice(&blob[..8]);
                let mut payload = blob[8..].to_vec();
                vod_xor_mask(sub_key, base_id, &tag, &mut payload);
                let expected_tag = vod_mac_tag(sub_key, base_id, &payload);
                if tag != expected_tag {
                    return None;
                }
                let compact_ref = std::str::from_utf8(&payload).ok()?;
                let base_str = {
                    let table = sub_urls.lock().ok()?;
                    table.get_base(base_id)?.to_string()
                };
                let base = reqwest::Url::parse(&base_str).ok()?;
                let joined = base.join(compact_ref).ok()?;
                return matches!(joined.scheme(), "http" | "https").then(|| joined.to_string());
            }
        }
    }
    let table = sub_urls.lock().ok()?;
    let url = table.get(sub_id)?;
    let parsed = reqwest::Url::parse(url).ok()?;
    matches!(parsed.scheme(), "http" | "https").then(|| url.clone())
}

fn is_sensitive_auth_header(name: &str) -> bool {
    matches!(
        name.trim().to_ascii_lowercase().as_str(),
        "authorization"
            | "proxy-authorization"
            | "cookie"
            | "x-emby-token"
            | "x-emby-authorization"
            | "x-mediabrowser-token"
            | "x-plex-token"
    )
}

fn same_origin_url(a: &str, b: &str) -> bool {
    match (reqwest::Url::parse(a), reqwest::Url::parse(b)) {
        (Ok(ua), Ok(ub)) => {
            ua.scheme() == ub.scheme()
                && ua.host_str() == ub.host_str()
                && ua.port_or_known_default() == ub.port_or_known_default()
        }
        _ => false,
    }
}

fn filter_hls_sub_headers(
    playlist_url: &str,
    target_url: &str,
    upstream_headers: &[(String, String)],
) -> Vec<(String, String)> {
    if same_origin_url(playlist_url, target_url) {
        return upstream_headers.to_vec();
    }
    upstream_headers
        .iter()
        .filter(|(k, _)| !is_sensitive_auth_header(k))
        .cloned()
        .collect()
}

fn base64url_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((triple >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((triple >> 12) & 0x3F) as usize] as char);
        if chunk.len() > 1 {
            out.push(TABLE[((triple >> 6) & 0x3F) as usize] as char);
        }
        if chunk.len() > 2 {
            out.push(TABLE[(triple & 0x3F) as usize] as char);
        }
    }
    out
}

fn base64url_decode(input: &str) -> Option<Vec<u8>> {
    let bytes = input.as_bytes();
    if bytes.is_empty() || bytes.len() % 4 == 1 {
        return None;
    }
    let mut out = Vec::with_capacity(bytes.len() * 3 / 4);
    for chunk in bytes.chunks(4) {
        let mut vals = [0u32; 4];
        for (i, &b) in chunk.iter().enumerate() {
            vals[i] = match b {
                b'A'..=b'Z' => (b - b'A') as u32,
                b'a'..=b'z' => (b - b'a' + 26) as u32,
                b'0'..=b'9' => (b - b'0' + 52) as u32,
                b'-' => 62,
                b'_' => 63,
                _ => return None,
            };
        }
        let triple = (vals[0] << 18) | (vals[1] << 12) | (vals[2] << 6) | vals[3];
        out.push(((triple >> 16) & 0xFF) as u8);
        if chunk.len() >= 3 {
            out.push(((triple >> 8) & 0xFF) as u8);
        }
        if chunk.len() == 4 {
            out.push((triple & 0xFF) as u8);
        }
    }
    Some(out)
}

fn sanitize_upstream_headers(headers: Vec<(String, String)>) -> Vec<(String, String)> {
    headers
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
        .collect()
}

fn random_sub_key(rng: &SystemRandom) -> Result<[u8; 16]> {
    let mut key = [0u8; 16];
    rng.fill(&mut key)
        .map_err(|_| FiraError::internal("failed to generate HLS sub key"))?;
    Ok(key)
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

fn http_stream_body(resp: reqwest::Response, guard: ActiveStreamGuard) -> Body {
    http_stream_body_from_stream(None, resp.bytes_stream(), guard)
}

fn http_stream_body_from_stream<S>(
    first_chunk: Option<Bytes>,
    mut upstream: S,
    guard: ActiveStreamGuard,
) -> Body
where
    S: futures_util::Stream<Item = reqwest::Result<Bytes>> + Unpin + Send + 'static,
{
    // 使用有界后台预读通道平滑上游网络抖动；当 libmpv Seek 断开连接时 `tx.closed()` 立即中止旧拉取。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(HTTP_PREFETCH_SLOTS);
    tokio::spawn(async move {
        if let Some(first) = first_chunk {
            if !first.is_empty() && tx.send(Ok(first)).await.is_err() {
                return;
            }
        }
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
    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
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
        let dir =
            std::env::temp_dir().join(format!("fira_concat_eof_{}", uuid::Uuid::new_v4().simple()));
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
        let body = concat_vfs_body(
            vfs,
            segments,
            0,
            31,
            32,
            "eof_test".to_string(),
            build_block_cache(),
            Arc::new(ProxyMetrics::default()),
            ActiveStreamGuard::acquire(
                Arc::new(AtomicUsize::new(0)),
                Arc::new(AtomicU64::new(0)),
                Arc::new(AtomicU64::new(0)),
            ),
        );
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

    #[tokio::test]
    async fn open_ended_range_populates_moka_edge_cache_and_pipelines_concurrent_reads() {
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
        use std::future::Future;
        use std::ops::Range;
        use std::pin::Pin;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct InstrumentedVfs {
            data: Arc<Vec<u8>>,
            reads: Arc<AtomicUsize>,
            in_flight: Arc<AtomicUsize>,
            peak_in_flight: Arc<AtomicUsize>,
        }

        impl Vfs for InstrumentedVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }
            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 8,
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
                let size = self.data.len() as u64;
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
                let data = Arc::clone(&self.data);
                let reads = Arc::clone(&self.reads);
                let in_flight = Arc::clone(&self.in_flight);
                let peak = Arc::clone(&self.peak_in_flight);
                Box::pin(async move {
                    reads.fetch_add(1, Ordering::SeqCst);
                    let cur = in_flight.fetch_add(1, Ordering::SeqCst) + 1;
                    peak.fetch_max(cur, Ordering::SeqCst);
                    tokio::time::sleep(Duration::from_millis(8)).await;
                    in_flight.fetch_sub(1, Ordering::SeqCst);
                    let s = (range.start as usize).min(data.len());
                    let e = (range.end as usize).min(data.len());
                    Ok(Bytes::copy_from_slice(&data[s..e]))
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

        // 6 MiB synthetic file: first 2 MiB + middle 2 MiB + last 2 MiB
        let total = 6 * 1024 * 1024usize;
        let payload: Arc<Vec<u8>> = Arc::new((0..total).map(|i| (i % 251) as u8).collect());
        let reads = Arc::new(AtomicUsize::new(0));
        let in_flight = Arc::new(AtomicUsize::new(0));
        let peak = Arc::new(AtomicUsize::new(0));

        let vfs: Arc<dyn Vfs> = Arc::new(InstrumentedVfs {
            data: Arc::clone(&payload),
            reads: Arc::clone(&reads),
            in_flight: Arc::clone(&in_flight),
            peak_in_flight: Arc::clone(&peak),
        });
        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_video(
                vfs,
                VfsPath::parse("4k_remux.mkv").expect("path"),
                Some(total as u64),
            )
            .await
            .expect("register");

        let client = reqwest::Client::new();
        // Open-ended Range: bytes=0- (length > 2 MiB!)
        let resp = client
            .get(&url)
            .header(header::RANGE, "bytes=0-")
            .send()
            .await
            .expect("open range");
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        let got = resp.bytes().await.expect("bytes");
        assert_eq!(got.as_ref(), payload.as_slice());

        // Verify pipelining actually ran >= 2 concurrent in-flight VFS reads!
        assert!(
            peak.load(Ordering::SeqCst) >= 2,
            "expected pipelined concurrency >= 2, got {}",
            peak.load(Ordering::SeqCst)
        );

        let reads_after_first = reads.load(Ordering::SeqCst);

        // Re-reading head (MP4 moov / MKV SeekHead) and tail (MKV Cues) must hit moka cache with ZERO VFS reads!
        let head_resp = client
            .get(&url)
            .header(header::RANGE, "bytes=0-524287")
            .send()
            .await
            .expect("head revisit");
        assert_eq!(
            head_resp.bytes().await.expect("head bytes").as_ref(),
            &payload[..524_288]
        );

        let tail_start = total - 524_288;
        let tail_resp = client
            .get(&url)
            .header(header::RANGE, format!("bytes={tail_start}-{}", total - 1))
            .send()
            .await
            .expect("tail revisit");
        assert_eq!(
            tail_resp.bytes().await.expect("tail bytes").as_ref(),
            &payload[tail_start..]
        );

        assert_eq!(
            reads.load(Ordering::SeqCst),
            reads_after_first,
            "head/tail reads after open-ended Range: bytes=0- must be 100% cache hits"
        );
    }

    #[tokio::test]
    async fn upstream_subtitle_proxy_transcodes_big5_and_gbk_to_utf8() {
        let big5_expected =
            "1\r\n00:00:01,000 --> 00:00:04,500\r\n歡迎來到影院，這是一段繁體中文電影字幕測試！\r\n";
        let mut big5_raw = b"1\r\n00:00:01,000 --> 00:00:04,500\r\n".to_vec();
        big5_raw.extend_from_slice(&[
            0xC5, 0x77, 0xAA, 0xEF, 0xA8, 0xD3, 0xA8, 0xEC, 0xBC, 0x76, 0xB0, 0x7C, 0xA1, 0x41,
            0xB3, 0x6F, 0xAC, 0x4F, 0xA4, 0x40, 0xAC, 0x71, 0xC1, 0x63, 0xC5, 0xE9, 0xA4, 0xA4,
            0xA4, 0xE5, 0xB9, 0x71, 0xBC, 0x76, 0xA6, 0x72, 0xB9, 0xF5, 0xB4, 0xFA, 0xB8, 0xD5,
            0xA1, 0x49,
        ]);
        big5_raw.extend_from_slice(b"\r\n");
        let big5_bytes: Arc<Vec<u8>> = Arc::new(big5_raw);
        let big5_srv = Arc::clone(&big5_bytes);

        let app = Router::new().route(
            "/subs/movie.cht.srt",
            get(move |headers: HeaderMap| {
                let payload = Arc::clone(&big5_srv);
                async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok()) != Some("tok123") {
                        return (StatusCode::UNAUTHORIZED, Body::empty()).into_response();
                    }
                    (StatusCode::OK, Body::from(payload.as_ref().clone())).into_response()
                }
            }),
        );

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let sub_url = proxy
            .register_upstream_subtitle_with_tls(
                format!("http://{addr}/subs/movie.cht.srt"),
                vec![("X-Emby-Token".to_string(), "tok123".to_string())],
                Some("movie.cht.srt".to_string()),
                false,
            )
            .await
            .expect("register upstream sub");

        let resp = reqwest::get(&sub_url).await.expect("get sub");
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("application/x-subrip; charset=utf-8")
        );
        let text = resp.text().await.expect("utf8 text");
        assert_eq!(text, big5_expected);
    }

    #[tokio::test]
    async fn cached_block_fills_short_reads_without_skipping_bytes_or_poisoning_cache() {
        use fira_types::SourceKind;
        use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
        use std::future::Future;
        use std::ops::Range;
        use std::pin::Pin;
        use std::sync::atomic::{AtomicUsize, Ordering};

        struct ShortReadVfs {
            data: Arc<Vec<u8>>,
            max_per_read: usize,
            reads: Arc<AtomicUsize>,
        }

        impl Vfs for ShortReadVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Nfs
            }
            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 4,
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
                let size = self.data.len() as u64;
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
                let data = Arc::clone(&self.data);
                let cap = self.max_per_read;
                let reads = Arc::clone(&self.reads);
                Box::pin(async move {
                    reads.fetch_add(1, Ordering::SeqCst);
                    let s = (range.start as usize).min(data.len());
                    let e = (range.end as usize).min(data.len());
                    if s >= e {
                        return Ok(Bytes::new());
                    }
                    let take = (e - s).min(cap);
                    Ok(Bytes::copy_from_slice(&data[s..s + take]))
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

        // 700 KiB file (< 2 MiB, all served via CachedBlock) where every VFS read returns at most 64 KiB.
        let total = 700 * 1024usize;
        let payload: Arc<Vec<u8>> = Arc::new((0..total).map(|i| ((i * 7) % 251) as u8).collect());
        let reads = Arc::new(AtomicUsize::new(0));
        let vfs: Arc<dyn Vfs> = Arc::new(ShortReadVfs {
            data: Arc::clone(&payload),
            max_per_read: 64 * 1024,
            reads: Arc::clone(&reads),
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_video(
                vfs,
                VfsPath::parse("short_read.mkv").expect("path"),
                Some(total as u64),
            )
            .await
            .expect("register");

        let client = reqwest::Client::new();
        let first = client
            .get(&url)
            .header(header::RANGE, "bytes=0-")
            .send()
            .await
            .expect("first get");
        assert_eq!(first.status(), StatusCode::PARTIAL_CONTENT);
        let first_bytes = first.bytes().await.expect("first bytes");
        assert_eq!(first_bytes.len(), total);
        assert_eq!(first_bytes.as_ref(), payload.as_slice());

        let reads_after_first = reads.load(Ordering::SeqCst);

        // Re-reading any sub-range across cached blocks must be 100% byte-exact AND trigger 0 VFS reads!
        let second = client
            .get(&url)
            .header(header::RANGE, "bytes=100000-600000")
            .send()
            .await
            .expect("second get");
        let second_bytes = second.bytes().await.expect("second bytes");
        assert_eq!(second_bytes.as_ref(), &payload[100_000..=600_000]);
        assert_eq!(
            reads.load(Ordering::SeqCst),
            reads_after_first,
            "cached blocks must hold full 256 KiB data after short-read assembly"
        );
    }

    #[tokio::test]
    async fn upstream_chunked_short_206_responses_satisfy_full_range_and_seeks() {
        let payload: Arc<Vec<u8>> = Arc::new(b"0123456789ABCDEF".to_vec()); // 16 bytes
        let shrunk_payload: Arc<Vec<u8>> = Arc::new(b"0123456789AB".to_vec()); // 12 bytes

        let p_get = Arc::clone(&payload);
        let p_head = Arc::clone(&payload);
        let s_get = Arc::clone(&shrunk_payload);

        let app = Router::new()
            .route(
                "/chunked.bin",
                get(move |headers: HeaderMap| {
                    let data = Arc::clone(&p_get);
                    async move {
                        let total = data.len() as u64;
                        let range = headers
                            .get(header::RANGE)
                            .and_then(|v| v.to_str().ok())
                            .and_then(|h| parse_byte_range(h, total));
                        if let Some((start, end)) = range {
                            // Simulate upstream capping every 206 response to at most 4 bytes.
                            let chunk_end = end.min(start.saturating_add(3)).min(total - 1);
                            let body = data[start as usize..=chunk_end as usize].to_vec();
                            let len = body.len();
                            let mut resp =
                                (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                            resp.headers_mut().insert(
                                header::CONTENT_RANGE,
                                HeaderValue::from_str(&format!(
                                    "bytes {start}-{chunk_end}/{total}"
                                ))
                                .unwrap(),
                            );
                            resp.headers_mut()
                                .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                            return resp;
                        }
                        (StatusCode::OK, Body::from(data.as_ref().clone())).into_response()
                    }
                })
                .head(move || {
                    let data = Arc::clone(&p_head);
                    async move {
                        let mut resp = (StatusCode::OK, Body::empty()).into_response();
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(data.len()));
                        resp
                    }
                }),
            )
            .route(
                "/shrunk.bin",
                get(move |headers: HeaderMap| {
                    let data = Arc::clone(&s_get);
                    async move {
                        let total = data.len() as u64;
                        let range = headers
                            .get(header::RANGE)
                            .and_then(|v| v.to_str().ok())
                            .and_then(|h| parse_byte_range(h, total));
                        if let Some((start, end)) = range {
                            let chunk_end = end.min(start.saturating_add(3)).min(total - 1);
                            let body = data[start as usize..=chunk_end as usize].to_vec();
                            let len = body.len();
                            let mut resp =
                                (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                            resp.headers_mut().insert(
                                header::CONTENT_RANGE,
                                HeaderValue::from_str(&format!(
                                    "bytes {start}-{chunk_end}/{total}"
                                ))
                                .unwrap(),
                            );
                            resp.headers_mut()
                                .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                            return resp;
                        }
                        (StatusCode::RANGE_NOT_SATISFIABLE, Body::empty()).into_response()
                    }
                }),
            );

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let url = proxy
            .register_upstream_video(
                format!("http://{addr}/chunked.bin"),
                Vec::new(),
                None,
                Some("chunked.bin".to_string()),
            )
            .await
            .expect("register");

        let client = reqwest::Client::new();

        // 1. Open-ended seek Range: bytes=8- (requires 2 upstream 4-byte 206 chunks)
        let r1 = client
            .get(&url)
            .header(header::RANGE, "bytes=8-")
            .send()
            .await
            .expect("r1");
        assert_eq!(r1.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            r1.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some("bytes 8-15/16")
        );
        assert_eq!(
            r1.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("8")
        );
        assert_eq!(r1.bytes().await.expect("r1 bytes").as_ref(), b"89ABCDEF");

        // 2. Consecutive seek Range: bytes=3-12 (requires 3 upstream chunks: 3-6, 7-10, 11-12)
        let r2 = client
            .get(&url)
            .header(header::RANGE, "bytes=3-12")
            .send()
            .await
            .expect("r2");
        assert_eq!(r2.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            r2.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some("bytes 3-12/16")
        );
        assert_eq!(
            r2.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("10")
        );
        assert_eq!(r2.bytes().await.expect("r2 bytes").as_ref(), b"3456789ABC");

        // 3. Consecutive tail seek Range: bytes=14-
        let r3 = client
            .get(&url)
            .header(header::RANGE, "bytes=14-")
            .send()
            .await
            .expect("r3");
        assert_eq!(r3.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            r3.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some("bytes 14-15/16")
        );
        assert_eq!(
            r3.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("2")
        );
        assert_eq!(r3.bytes().await.expect("r3 bytes").as_ref(), b"EF");

        // 4. Full GET without Range header (still stitched across 4-byte 206 chunks)
        let r4 = client.get(&url).send().await.expect("r4");
        assert_eq!(r4.status(), StatusCode::OK);
        assert_eq!(
            r4.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("16")
        );
        assert_eq!(
            r4.bytes().await.expect("r4 bytes").as_ref(),
            b"0123456789ABCDEF"
        );

        // 5. Upstream actual total smaller than stale size_hint (16 -> 12) adjusts headers accurately
        let shrunk_url = proxy
            .register_upstream_video(
                format!("http://{addr}/shrunk.bin"),
                Vec::new(),
                Some(16),
                Some("shrunk.bin".to_string()),
            )
            .await
            .expect("register shrunk");
        let r5 = client
            .get(&shrunk_url)
            .header(header::RANGE, "bytes=8-")
            .send()
            .await
            .expect("r5");
        assert_eq!(r5.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(
            r5.headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()),
            Some("bytes 8-11/12")
        );
        assert_eq!(
            r5.headers()
                .get(header::CONTENT_LENGTH)
                .and_then(|v| v.to_str().ok()),
            Some("4")
        );
        assert_eq!(r5.bytes().await.expect("r5 bytes").as_ref(), b"89AB");
    }

    #[tokio::test]
    async fn hls_three_level_nested_extensionless_subplaylists_with_query_params() {
        use axum::extract::RawQuery;

        let app = Router::new()
            .route(
                "/root/master.m3u8",
                get(|headers: HeaderMap| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    {
                        return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                    }
                    let body = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"Eng\",URI=\"audio/track?lang=en\"\n",
                        "#EXT-X-STREAM-INF:BANDWIDTH=4000000,AUDIO=\"aud\"\n",
                        "variants/hd?profile=main&id=1\n",
                    );
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        body,
                    )
                        .into_response()
                }),
            )
            .route(
                "/root/variants/hd",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("profile=main&id=1")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    // Level 2 points to Level 3 via an extensionless relative path with query params,
                    // plus an untagged extensionless manifest path tested via Content-Type / #EXTM3U sniffing.
                    let body = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-STREAM-INF:BANDWIDTH=2000000\n",
                        "../nested/level3?q=42\n",
                    );
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "text/plain")],
                        body,
                    )
                        .into_response()
                }),
            )
            .route(
                "/root/nested/level3",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("q=42")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    let body = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-TARGETDURATION:4\n",
                        "#EXTINF:4.0,\n",
                        "chunks/seg0.ts?sig=abc\n",
                        "#EXTINF:4.0,\n",
                        "untagged_sub?mode=sniff\n",
                        "#EXT-X-ENDLIST\n",
                    );
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "text/plain")],
                        body,
                    )
                        .into_response()
                }),
            )
            .route(
                "/root/nested/untagged_sub",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("mode=sniff")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    let body = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-TARGETDURATION:4\n",
                        "#EXTINF:4.0,\n",
                        "chunks/seg1.ts?sig=def\n",
                        "#EXT-X-ENDLIST\n",
                    );
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "text/plain")],
                        body,
                    )
                        .into_response()
                }),
            )
            .route(
                "/root/nested/chunks/seg0.ts",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("sig=abc")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    (StatusCode::OK, b"LEVEL3-SEG0-BYTES".as_slice()).into_response()
                }),
            )
            .route(
                "/root/nested/chunks/seg1.ts",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("sig=def")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    (StatusCode::OK, b"SNIFFED-SEG1-BYTES".as_slice()).into_response()
                }),
            )
            .route(
                "/root/audio/track",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("lang=en")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    let body = concat!(
                        "#EXTM3U\n",
                        "#EXT-X-TARGETDURATION:4\n",
                        "#EXTINF:4.0,\n",
                        "a0.aac?tok=a1\n",
                        "#EXT-X-ENDLIST\n",
                    );
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        body,
                    )
                        .into_response()
                }),
            )
            .route(
                "/root/audio/a0.aac",
                get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                    if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                        || q.as_deref() != Some("tok=a1")
                    {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    (StatusCode::OK, b"AUDIO-AAC-BYTES".as_slice()).into_response()
                }),
            );

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let master_url = proxy
            .register_remote_http_stream(
                format!("http://{addr}/root/master.m3u8"),
                vec![("X-Cdn-Auth".to_string(), "hls-secret".to_string())],
            )
            .await
            .expect("register master");
        let proxy_base = reqwest::Url::parse(&master_url).expect("base");

        // Level 1 -> Level 2 (extensionless variant + extensionless audio media playlist)
        let master_text = reqwest::get(&master_url)
            .await
            .expect("get master")
            .text()
            .await
            .expect("master text");
        let level2_rel = master_text
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("level2 uri");
        assert!(
            level2_rel.ends_with(".m3u8"),
            "EXT-X-STREAM-INF extensionless variant must be registered as .m3u8, got {level2_rel}"
        );

        let audio_rel = master_text
            .lines()
            .find(|l| l.starts_with("#EXT-X-MEDIA:"))
            .and_then(|l| l.split("URI=\"").nth(1))
            .and_then(|s| s.split('"').next())
            .expect("audio uri");
        assert!(
            audio_rel.ends_with(".m3u8"),
            "EXT-X-MEDIA extensionless playlist must be registered as .m3u8, got {audio_rel}"
        );

        // Verify audio playlist -> audio segment
        let audio_playlist_url = proxy_base.join(audio_rel).unwrap();
        let audio_m3u8 = reqwest::get(audio_playlist_url)
            .await
            .expect("get audio m3u8")
            .text()
            .await
            .expect("audio text");
        let audio_seg_rel = audio_m3u8
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("audio seg");
        let audio_seg_resp = reqwest::get(proxy_base.join(audio_seg_rel).unwrap())
            .await
            .expect("get audio seg");
        assert_eq!(audio_seg_resp.status(), StatusCode::OK);
        assert_eq!(
            audio_seg_resp.bytes().await.unwrap().as_ref(),
            b"AUDIO-AAC-BYTES"
        );

        // Level 2 -> Level 3 (extensionless nested variant)
        let level2_text = reqwest::get(proxy_base.join(level2_rel).unwrap())
            .await
            .expect("get level2")
            .text()
            .await
            .expect("level2 text");
        let level3_rel = level2_text
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("level3 uri");
        assert!(
            level3_rel.ends_with(".m3u8"),
            "nested EXT-X-STREAM-INF variant must be registered as .m3u8, got {level3_rel}"
        );

        // Level 3 -> seg0.ts + untagged extensionless sub-playlist (sniffed via #EXTM3U)
        let level3_text = reqwest::get(proxy_base.join(level3_rel).unwrap())
            .await
            .expect("get level3")
            .text()
            .await
            .expect("level3 text");
        let level3_uris: Vec<&str> = level3_text
            .lines()
            .filter(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .collect();
        assert_eq!(level3_uris.len(), 2);

        let seg0_resp = reqwest::get(proxy_base.join(level3_uris[0]).unwrap())
            .await
            .expect("get seg0");
        assert_eq!(seg0_resp.status(), StatusCode::OK);
        assert_eq!(
            seg0_resp.bytes().await.unwrap().as_ref(),
            b"LEVEL3-SEG0-BYTES"
        );

        // Second entry is untagged extensionless `untagged_sub?mode=sniff` served as text/plain;
        // #EXTM3U body sniffing must rewrite it using real upstream base URL so chunks/seg1.ts resolves!
        let sniffed_resp = reqwest::get(proxy_base.join(level3_uris[1]).unwrap())
            .await
            .expect("get untagged sub");
        assert_eq!(sniffed_resp.status(), StatusCode::OK);
        let sniffed_text = sniffed_resp.text().await.expect("sniffed text");
        let seg1_rel = sniffed_text
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("seg1 uri");
        let seg1_resp = reqwest::get(proxy_base.join(seg1_rel).unwrap())
            .await
            .expect("get seg1");
        assert_eq!(seg1_resp.status(), StatusCode::OK);
        assert_eq!(
            seg1_resp.bytes().await.unwrap().as_ref(),
            b"SNIFFED-SEG1-BYTES"
        );
    }

    #[tokio::test]
    async fn hls_long_vod_playlist_over_8192_segments_never_evicts_first_segment() {
        use axum::extract::RawQuery;

        const TOTAL_SEGMENTS: usize = 8193;
        let mut manifest = String::from(
            "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:2\n",
        );
        for i in 0..TOTAL_SEGMENTS {
            manifest.push_str(&format!("#EXTINF:2.0,\nseg_{i:05}.ts?k=v{i}\n"));
        }
        manifest.push_str("#EXT-X-ENDLIST\n");
        let manifest = Arc::new(manifest);

        let m_srv = Arc::clone(&manifest);
        let app = Router::new()
            .route(
                "/vod/index.m3u8",
                get(move || {
                    let body = Arc::clone(&m_srv);
                    async move {
                        (
                            StatusCode::OK,
                            [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                            body.as_ref().clone(),
                        )
                    }
                }),
            )
            .route(
                "/vod/{seg}",
                get(
                    |AxumPath(seg): AxumPath<String>, RawQuery(q): RawQuery| async move {
                        let idx_str = seg
                            .strip_prefix("seg_")
                            .and_then(|s| s.strip_suffix(".ts"))
                            .unwrap_or("");
                        let Ok(idx) = idx_str.parse::<usize>() else {
                            return (StatusCode::NOT_FOUND, Body::empty()).into_response();
                        };
                        if q.as_deref() != Some(format!("k=v{idx}").as_str()) {
                            return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                        }
                        (StatusCode::OK, format!("VOD_SEG_{idx:05}_DATA")).into_response()
                    },
                ),
            );

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let playlist_url = proxy
            .register_remote_http_stream(format!("http://{addr}/vod/index.m3u8"), Vec::new())
            .await
            .expect("register vod");
        let proxy_base = reqwest::Url::parse(&playlist_url).expect("base");

        let rewritten = reqwest::get(&playlist_url)
            .await
            .expect("get vod playlist")
            .text()
            .await
            .expect("vod text");
        let seg_uris: Vec<&str> = rewritten
            .lines()
            .filter(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .collect();
        assert_eq!(seg_uris.len(), TOTAL_SEGMENTS);
        assert!(
            !seg_uris[0].contains("k=v0"),
            "encoded VOD segment path must not expose raw query parameters"
        );

        // Segment #0, #1, #8192, and seeking back to #0 must all return 200 with exact bytes.
        for (idx, expected) in [
            (0usize, "VOD_SEG_00000_DATA"),
            (1usize, "VOD_SEG_00001_DATA"),
            (8192usize, "VOD_SEG_08192_DATA"),
            (0usize, "VOD_SEG_00000_DATA"),
        ] {
            let resp = reqwest::get(proxy_base.join(seg_uris[idx]).unwrap())
                .await
                .expect("get vod seg");
            assert_eq!(resp.status(), StatusCode::OK, "segment #{idx} failed");
            assert_eq!(resp.text().await.expect("seg body"), expected);
        }

        // Tampered VOD token must be rejected with 404 (HMAC verification).
        let token = seg_uris[0].split('/').nth(2).expect("token");
        let tampered_resp = reqwest::get(
            proxy_base
                .join(&format!("/hls/{token}/v0_AAAAAAAAAAAAAAAA.ts"))
                .unwrap(),
        )
        .await
        .expect("tampered get");
        assert_eq!(tampered_resp.status(), StatusCode::NOT_FOUND);

        // Verify memory stayed strictly bounded (0 per-segment map entries for VOD!).
        let map_guard = proxy.state.tokens.lock().expect("tokens lock");
        let entry = map_guard.get(token).expect("token entry");
        let mut verified_hls = false;
        if let StreamBacking::Hls { ref sub_urls, .. } = entry.backing {
            let table = sub_urls.lock().expect("sub_urls lock");
            assert!(
                table.map.len() <= MAX_HLS_SUB_URLS,
                "HLS map exceeded cap: {}",
                table.map.len()
            );
            assert_eq!(
                table.map.len(),
                0,
                "VOD segments should use O(1) base table"
            );
            assert_eq!(table.bases.len(), 1);
            verified_hls = true;
        }
        assert!(verified_hls, "expected StreamBacking::Hls");
    }

    #[tokio::test]
    async fn concat_stream_uses_hot_block_cache_across_segment_boundary() {
        use std::sync::atomic::AtomicUsize;

        struct CountingMemoryVfs {
            files: HashMap<String, Bytes>,
            read_calls: Arc<AtomicUsize>,
        }

        #[async_trait::async_trait]
        impl Vfs for CountingMemoryVfs {
            fn kind(&self) -> fira_types::SourceKind {
                fira_types::SourceKind::Local
            }

            fn capabilities(&self) -> fira_vfs::VfsCapabilities {
                fira_vfs::VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }

            async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<fira_vfs::DirEntry>> {
                Ok(Vec::new())
            }

            async fn stat(&self, path: &VfsPath) -> Result<fira_vfs::FileMeta> {
                let data = self
                    .files
                    .get(path.as_str())
                    .ok_or_else(|| FiraError::not_found(path.as_str()))?;
                Ok(fira_vfs::FileMeta {
                    kind: fira_vfs::EntryKind::File,
                    size: data.len() as u64,
                    mtime_ms: 0,
                })
            }

            async fn read_range(
                &self,
                path: &VfsPath,
                range: std::ops::Range<u64>,
            ) -> Result<Bytes> {
                self.read_calls.fetch_add(1, Ordering::SeqCst);
                let data = self
                    .files
                    .get(path.as_str())
                    .ok_or_else(|| FiraError::not_found(path.as_str()))?;
                let s = (range.start as usize).min(data.len());
                let e = (range.end as usize).min(data.len());
                Ok(data.slice(s..e))
            }

            async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }

            async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }
        }

        let mut files = HashMap::new();
        files.insert("seg1.m2ts".to_string(), Bytes::from(vec![b'A'; 180 * 1024]));
        files.insert("seg2.m2ts".to_string(), Bytes::from(vec![b'B'; 180 * 1024]));
        let read_calls = Arc::new(AtomicUsize::new(0));
        let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
            files,
            read_calls: Arc::clone(&read_calls),
        });

        let proxy = LoopbackStreamProxy::start().await.expect("proxy");
        let uri = proxy
            .register_concat_video(
                vfs,
                vec![
                    (VfsPath::parse("seg1.m2ts").unwrap(), None),
                    (VfsPath::parse("seg2.m2ts").unwrap(), None),
                ],
                Some("00001.m2ts".to_string()),
            )
            .await
            .expect("register concat");

        let client = reqwest::Client::new();
        // Range straddling the 180 KiB boundary between seg1 and seg2 inside block 0 (0..256 KiB).
        let r1 = client
            .get(&uri)
            .header(header::RANGE, "bytes=184310-184330")
            .send()
            .await
            .expect("first range");
        assert_eq!(r1.status(), StatusCode::PARTIAL_CONTENT);
        let b1 = r1.bytes().await.expect("b1");
        assert_eq!(b1.len(), 21);
        assert!(b1[..10].iter().all(|&b| b == b'A'));
        assert!(b1[10..].iter().all(|&b| b == b'B'));
        let calls_after_first = read_calls.load(Ordering::SeqCst);
        assert!(calls_after_first >= 2);

        // Repeat same boundary seek: must be served 100% from hot-block cache with 0 extra VFS reads!
        let r2 = client
            .get(&uri)
            .header(header::RANGE, "bytes=184310-184330")
            .send()
            .await
            .expect("second range");
        assert_eq!(r2.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(r2.bytes().await.expect("b2"), b1);
        assert_eq!(
            read_calls.load(Ordering::SeqCst),
            calls_after_first,
            "second boundary seek must hit hot-block cache with 0 extra VFS reads"
        );

        let snap = proxy.diagnostics_snapshot(Some(&uri));
        assert_eq!(snap.stream_backing.as_deref(), Some("concat"));
        assert_eq!(snap.cache_misses, 1);
        assert_eq!(snap.cache_hits, 1);
        assert_eq!(snap.cache_hit_rate_pct, 50.0);
        assert_eq!(snap.bytes_served, 42);
    }

    #[tokio::test]
    async fn bounded_lru_token_cap_evicts_least_recently_used_and_supports_release() {
        let dir = std::env::temp_dir().join(format!("fira-proxy-lru-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        for name in ["a.mkv", "b.mkv", "c.mkv"] {
            std::fs::write(dir.join(name), format!("DATA-{name}")).unwrap();
        }
        let vfs: Arc<dyn Vfs> = Arc::new(fira_vfs::LocalVfs::new(&dir).unwrap());
        let proxy = LoopbackStreamProxy::start_with_max_tokens(2)
            .await
            .expect("proxy");

        let url_a = proxy
            .register_video(Arc::clone(&vfs), VfsPath::parse("a.mkv").unwrap(), None)
            .await
            .unwrap();
        let url_b = proxy
            .register_video(Arc::clone(&vfs), VfsPath::parse("b.mkv").unwrap(), None)
            .await
            .unwrap();
        assert_eq!(proxy.active_token_count(), 2);

        // Touch `url_a` so `url_b` becomes least recently used.
        let client = reqwest::Client::new();
        let resp_a = client.head(&url_a).send().await.unwrap();
        assert_eq!(resp_a.status(), StatusCode::OK);

        // Registering `url_c` must evict `url_b`, keeping `url_a` and `url_c` alive.
        let url_c = proxy
            .register_video(Arc::clone(&vfs), VfsPath::parse("c.mkv").unwrap(), None)
            .await
            .unwrap();
        assert_eq!(proxy.active_token_count(), 2);
        assert_eq!(
            client.head(&url_b).send().await.unwrap().status(),
            StatusCode::NOT_FOUND
        );
        assert_eq!(
            client.head(&url_a).send().await.unwrap().status(),
            StatusCode::OK
        );
        assert_eq!(
            client.head(&url_c).send().await.unwrap().status(),
            StatusCode::OK
        );

        let snap = proxy.diagnostics_snapshot(Some(&url_a));
        assert_eq!(snap.max_tokens, 2);
        assert_eq!(snap.active_tokens, 2);
        assert_eq!(snap.evicted_tokens, 1);

        // Explicit release on stop drops token immediately.
        assert!(proxy.release_stream_url(&url_a));
        assert!(!proxy.release_stream_url(&url_a));
        assert_eq!(proxy.active_token_count(), 1);
        assert_eq!(
            client.head(&url_a).send().await.unwrap().status(),
            StatusCode::NOT_FOUND
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn lazy_vfs_chunk_planner_is_o1_memory_and_hls_blocks_non_http_and_cross_origin_auth() {
        // 60 GiB remux open-ended seek produces chunks lazily without allocating a huge Vec.
        let total = 60u64 * 1024 * 1024 * 1024;
        let mut iter = plan_vfs_chunks(0, total - 1, total);
        let first = iter.next().expect("first chunk");
        assert!(matches!(
            first,
            VfsPlanItem::CachedBlock { block_idx: 0, .. }
        ));

        // Malicious non-http(s) URIs inside HLS manifests are never proxied.
        let sub_urls = Arc::new(Mutex::new(HlsSubUrlTable::default()));
        let next_sub_id = Arc::new(std::sync::atomic::AtomicU64::new(1));
        let sub_key = [7u8; 16];
        let base = reqwest::Url::parse("https://cdn.example.invalid/live/index.m3u8").unwrap();
        let manifest = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"file:///etc/passwd\"\n#EXTINF:4.0,\nftp://evil.invalid/seg.ts\n#EXTINF:4.0,\nseg01.ts\n#EXT-X-ENDLIST\n";
        let rewritten =
            rewrite_hls_manifest(manifest, &base, "tok1", &sub_urls, &next_sub_id, &sub_key);
        assert!(rewritten.contains("URI=\"file:///etc/passwd\""));
        assert!(rewritten.contains("ftp://evil.invalid/seg.ts"));
        assert!(rewritten.contains("/hls/tok1/"));

        // Cross-origin HLS segment requests strip auth tokens while keeping Referer/User-Agent.
        let hdrs = vec![
            ("X-Emby-Token".into(), "secret-token".into()),
            ("Authorization".into(), "Bearer secret".into()),
            ("Referer".into(), "https://cdn.example.invalid/".into()),
            ("User-Agent".into(), "FiraPlayer".into()),
        ];
        let same = filter_hls_sub_headers(
            "https://media.example.invalid/hls/index.m3u8",
            "https://media.example.invalid/hls/seg0.ts",
            &hdrs,
        );
        assert_eq!(same.len(), 4);
        let cross = filter_hls_sub_headers(
            "https://media.example.invalid/hls/index.m3u8",
            "https://other-cdn.example.invalid/seg0.ts",
            &hdrs,
        );
        assert_eq!(cross.len(), 2);
        assert!(cross.iter().all(|(k, _)| !is_sensitive_auth_header(k)));
    }

    #[tokio::test]
    async fn image_pool_isolation_never_evicts_active_media_tokens() {
        let dir = std::env::temp_dir().join(format!(
            "fira_proxy_img_pool_test_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("movie.mkv"), b"media-payload").unwrap();

        let proxy = LoopbackStreamProxy::start_with_max_tokens(2).await.unwrap();
        let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).unwrap());
        let media_url = proxy
            .register_video(Arc::clone(&vfs), VfsPath::parse("movie.mkv").unwrap(), None)
            .await
            .unwrap();
        assert!(proxy.is_token_live(&media_url));

        // Register 100 images into the dedicated image_tokens pool -> must NEVER evict media_url!
        let mut last_img_url = String::new();
        for i in 0..100 {
            last_img_url = proxy
                .register_memory_image(
                    Bytes::from_static(b"\xFF\xD8\xFF\xD9"),
                    &format!("p{i}.jpg"),
                )
                .unwrap();
            assert!(last_img_url.contains("/img/"));
        }
        assert_eq!(proxy.active_token_count(), 1);
        assert_eq!(proxy.active_image_token_count(), 100);
        assert!(proxy.is_token_live(&media_url));
        assert!(proxy.is_token_live(&last_img_url));

        let client = reqwest::Client::new();
        assert_eq!(
            client
                .get(&media_url)
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap(),
            Bytes::from_static(b"media-payload")
        );
        assert_eq!(
            client
                .get(&last_img_url)
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap(),
            Bytes::from_static(b"\xFF\xD8\xFF\xD9")
        );

        assert!(proxy.release_stream_url(&last_img_url));
        assert!(!proxy.is_token_live(&last_img_url));
        assert!(proxy.is_token_live(&media_url));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn upstream_expiry_status_codes_pass_through_without_www_authenticate_or_body() {
        async fn serve_status(status: StatusCode) -> Response {
            Response::builder()
                .status(status)
                .header(header::WWW_AUTHENTICATE, "Bearer realm=\"secret-upstream\"")
                .header("x-secret-debug", "should-be-stripped")
                .body(Body::from("sensitive upstream error body"))
                .unwrap()
        }

        let app = Router::new()
            .route(
                "/401",
                get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
            )
            .route(
                "/403",
                get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
            )
            .route(
                "/410",
                get(|| async { serve_status(StatusCode::GONE).await }),
            );
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.unwrap();
        let client = reqwest::Client::new();

        for (path, expected) in [
            ("/401", StatusCode::UNAUTHORIZED),
            ("/403", StatusCode::FORBIDDEN),
            ("/410", StatusCode::GONE),
        ] {
            let upstream_url = format!("http://{addr}{path}");

            // 1. Known size -> upstream_range_response path
            let ranged_uri = proxy
                .register_upstream_video(
                    upstream_url.clone(),
                    vec![],
                    Some(1024),
                    Some("video.mkv".to_string()),
                )
                .await
                .unwrap();
            let resp = client
                .get(&ranged_uri)
                .header(header::RANGE, "bytes=0-127")
                .send()
                .await
                .unwrap();
            assert_eq!(resp.status(), expected, "ranged path for {path}");
            assert!(
                resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
                "ranged path must strip WWW-Authenticate for {path}"
            );
            assert!(
                resp.headers().get("x-secret-debug").is_none(),
                "ranged path must strip arbitrary upstream headers for {path}"
            );
            assert!(
                resp.bytes().await.unwrap().is_empty(),
                "ranged path must strip upstream body for {path}"
            );

            // 2. Unknown size -> passthrough_upstream path
            let passthrough_uri = proxy
                .register_upstream_video(upstream_url, vec![], None, Some("video.mkv".to_string()))
                .await
                .unwrap();
            let resp = client.get(&passthrough_uri).send().await.unwrap();
            assert_eq!(resp.status(), expected, "passthrough path for {path}");
            assert!(
                resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
                "passthrough path must strip WWW-Authenticate for {path}"
            );
            assert!(
                resp.headers().get("x-secret-debug").is_none(),
                "passthrough path must strip arbitrary upstream headers for {path}"
            );
            assert!(
                resp.bytes().await.unwrap().is_empty(),
                "passthrough path must strip upstream body for {path}"
            );
        }

        server_task.abort();
    }

    #[tokio::test]
    async fn hls_manifest_subplaylist_and_segment_expiry_status_codes_pass_through_sanitized() {
        async fn serve_status(status: StatusCode) -> Response {
            Response::builder()
                .status(status)
                .header(header::WWW_AUTHENTICATE, "Bearer realm=\"secret-hls\"")
                .header("x-secret-debug", "hls-leak")
                .body(Body::from("sensitive hls error payload"))
                .unwrap()
        }

        let app = Router::new()
            .route(
                "/master_401.m3u8",
                get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
            )
            .route(
                "/master_403.m3u8",
                get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
            )
            .route(
                "/master_410.m3u8",
                get(|| async { serve_status(StatusCode::GONE).await }),
            )
            .route(
                "/ok_master.m3u8",
                get(|| async {
                    Response::builder()
                        .status(StatusCode::OK)
                        .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
                        .body(Body::from(
                            "#EXTM3U\n\
                             #EXT-X-STREAM-INF:BANDWIDTH=4000000\n\
                             variant_401.m3u8\n\
                             #EXT-X-STREAM-INF:BANDWIDTH=2000000\n\
                             variant_403.m3u8\n\
                             #EXT-X-STREAM-INF:BANDWIDTH=1000000\n\
                             variant_410.m3u8\n",
                        ))
                        .unwrap()
                }),
            )
            .route(
                "/ok_media.m3u8",
                get(|| async {
                    Response::builder()
                        .status(StatusCode::OK)
                        .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
                        .body(Body::from(
                            "#EXTM3U\n\
                             #EXT-X-TARGETDURATION:4\n\
                             #EXTINF:4.0,\n\
                             seg_401.ts\n\
                             #EXTINF:4.0,\n\
                             seg_403.ts\n\
                             #EXTINF:4.0,\n\
                             seg_410.ts\n\
                             #EXT-X-ENDLIST\n",
                        ))
                        .unwrap()
                }),
            )
            .route(
                "/variant_401.m3u8",
                get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
            )
            .route(
                "/variant_403.m3u8",
                get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
            )
            .route(
                "/variant_410.m3u8",
                get(|| async { serve_status(StatusCode::GONE).await }),
            )
            .route(
                "/seg_401.ts",
                get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
            )
            .route(
                "/seg_403.ts",
                get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
            )
            .route(
                "/seg_410.ts",
                get(|| async { serve_status(StatusCode::GONE).await }),
            );

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server_task = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let proxy = LoopbackStreamProxy::start().await.unwrap();
        let client = reqwest::Client::new();

        let assert_sanitized = |resp: &reqwest::Response, expected: StatusCode, ctx: &str| {
            assert_eq!(resp.status(), expected, "{ctx}");
            assert_eq!(
                resp.headers()
                    .get(header::CACHE_CONTROL)
                    .and_then(|v| v.to_str().ok()),
                Some("no-store"),
                "{ctx} must set Cache-Control: no-store"
            );
            assert!(
                resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
                "{ctx} must strip WWW-Authenticate"
            );
            assert!(
                resp.headers().get("x-secret-debug").is_none(),
                "{ctx} must strip arbitrary upstream headers"
            );
        };

        // 1. Master HLS playlist fetch (`fetch_and_rewrite_hls`)
        for (path, expected) in [
            ("/master_401.m3u8", StatusCode::UNAUTHORIZED),
            ("/master_403.m3u8", StatusCode::FORBIDDEN),
            ("/master_410.m3u8", StatusCode::GONE),
        ] {
            let uri = proxy
                .register_upstream_hls_with_tls(format!("http://{addr}{path}"), vec![], false)
                .await
                .unwrap();
            let resp = client.get(&uri).send().await.unwrap();
            assert_sanitized(&resp, expected, &format!("master {path}"));
            assert!(resp.bytes().await.unwrap().is_empty());
        }

        // 2. Sub-playlist (`handle_hls_sub` -> `.m3u8` -> `fetch_and_rewrite_hls`)
        let ok_master_uri = proxy
            .register_upstream_hls_with_tls(format!("http://{addr}/ok_master.m3u8"), vec![], false)
            .await
            .unwrap();
        let master_body = client
            .get(&ok_master_uri)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        let variant_uris: Vec<&str> = master_body
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .collect();
        assert_eq!(variant_uris.len(), 3);
        let base_master = reqwest::Url::parse(&ok_master_uri).unwrap();
        for (rel, expected) in variant_uris.into_iter().zip([
            StatusCode::UNAUTHORIZED,
            StatusCode::FORBIDDEN,
            StatusCode::GONE,
        ]) {
            let resp = client
                .get(base_master.join(rel).unwrap())
                .send()
                .await
                .unwrap();
            assert_sanitized(&resp, expected, &format!("variant {rel}"));
            assert!(resp.bytes().await.unwrap().is_empty());
        }

        // 3. HLS segment (`handle_hls_sub` -> `.ts`)
        let ok_media_uri = proxy
            .register_upstream_hls_with_tls(format!("http://{addr}/ok_media.m3u8"), vec![], false)
            .await
            .unwrap();
        let media_body = client
            .get(&ok_media_uri)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        let seg_uris: Vec<&str> = media_body
            .lines()
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with('#'))
            .collect();
        assert_eq!(seg_uris.len(), 3);
        let base_media = reqwest::Url::parse(&ok_media_uri).unwrap();
        for (rel, expected) in seg_uris.into_iter().zip([
            StatusCode::UNAUTHORIZED,
            StatusCode::FORBIDDEN,
            StatusCode::GONE,
        ]) {
            let resp = client
                .get(base_media.join(rel).unwrap())
                .send()
                .await
                .unwrap();
            assert_sanitized(&resp, expected, &format!("segment {rel}"));
            assert!(resp.bytes().await.unwrap().is_empty());
        }

        server_task.abort();
    }

    #[tokio::test]
    async fn subtitle_pool_isolation_and_active_stream_pinning_prevent_mid_playback_eviction() {
        use tokio::sync::Notify;

        struct GatedVfs {
            inner: LocalVfs,
            first_read_started: Arc<Notify>,
            allow_finish: Arc<Notify>,
            gate_armed: Arc<std::sync::atomic::AtomicBool>,
        }

        #[async_trait::async_trait]
        impl Vfs for GatedVfs {
            fn kind(&self) -> fira_types::SourceKind {
                self.inner.kind()
            }
            fn capabilities(&self) -> fira_vfs::VfsCapabilities {
                self.inner.capabilities()
            }
            async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<fira_vfs::DirEntry>> {
                self.inner.list_dir(dir).await
            }
            async fn stat(&self, path: &VfsPath) -> Result<fira_vfs::FileMeta> {
                self.inner.stat(path).await
            }
            async fn read_range(
                &self,
                path: &VfsPath,
                range: std::ops::Range<u64>,
            ) -> Result<Bytes> {
                if self.gate_armed.swap(false, Ordering::AcqRel) {
                    self.first_read_started.notify_one();
                    self.allow_finish.notified().await;
                }
                self.inner.read_range(path, range).await
            }
            async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
                self.inner.write_atomic(path, data).await
            }
            async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
                self.inner.create_dir_all(path).await
            }
        }

        let dir = std::env::temp_dir().join(format!(
            "fira_proxy_pin_sub_pool_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let video_payload = vec![0xABu8; 32 * 1024];
        std::fs::write(dir.join("active.mkv"), &video_payload).unwrap();
        std::fs::write(dir.join("other.mkv"), b"other-video").unwrap();
        std::fs::write(
            dir.join("sub.srt"),
            b"1\n00:00:00,000 --> 00:00:01,000\nHi\n",
        )
        .unwrap();

        let proxy = LoopbackStreamProxy::start_with_max_tokens(2).await.unwrap();
        let first_read_started = Arc::new(Notify::new());
        let allow_finish = Arc::new(Notify::new());
        let gated_vfs: Arc<dyn Vfs> = Arc::new(GatedVfs {
            inner: LocalVfs::new(&dir).unwrap(),
            first_read_started: Arc::clone(&first_read_started),
            allow_finish: Arc::clone(&allow_finish),
            gate_armed: Arc::new(std::sync::atomic::AtomicBool::new(true)),
        });
        let plain_vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).unwrap());

        let active_url = proxy
            .register_video(
                Arc::clone(&gated_vfs),
                VfsPath::parse("active.mkv").unwrap(),
                None,
            )
            .await
            .unwrap();

        // 1. Registering 100 `/sub/` tokens goes into the isolated `sub_tokens` pool and NEVER
        //    evicts the `/stream/` token (even with max_tokens = 2).
        let mut last_sub_url = String::new();
        for _ in 0..100 {
            last_sub_url = proxy
                .register_subtitle(Arc::clone(&plain_vfs), VfsPath::parse("sub.srt").unwrap())
                .await
                .unwrap();
            assert!(last_sub_url.contains("/sub/"));
        }
        assert_eq!(proxy.active_token_count(), 1);
        assert_eq!(proxy.active_subtitle_token_count(), 100);
        assert!(proxy.is_token_live(&active_url));
        assert!(proxy.is_token_live(&last_sub_url));

        let client = reqwest::Client::new();
        let sub_resp = client.get(&last_sub_url).send().await.unwrap();
        assert_eq!(sub_resp.status(), StatusCode::OK);
        assert!(sub_resp.text().await.unwrap().contains("Hi"));
        assert!(proxy.release_stream_url(&last_sub_url));
        assert!(!proxy.is_token_live(&last_sub_url));

        // 2. Start an in-flight GET on `active_url` and wait until the VFS read is actively running.
        let active_url_bg = active_url.clone();
        let client_bg = client.clone();
        let inflight = tokio::spawn(async move {
            let resp = client_bg.get(&active_url_bg).send().await.unwrap();
            assert_eq!(resp.status(), StatusCode::OK);
            resp.bytes().await.unwrap()
        });
        first_read_started.notified().await;

        // While `active_url` is pinned in-flight, flood the 2-slot video token table with 10 batch
        // registrations (simulating season batch scans / episode prefetch).
        let mut batch_urls = Vec::new();
        for _ in 0..10 {
            let u = proxy
                .register_video(
                    Arc::clone(&plain_vfs),
                    VfsPath::parse("other.mkv").unwrap(),
                    None,
                )
                .await
                .unwrap();
            batch_urls.push(u);
        }

        // `active_url` MUST still be live (pinned tokens are skipped by LRU eviction), while
        // older unpinned batch tokens were evicted!
        assert!(
            proxy.is_token_live(&active_url),
            "in-flight active video stream token must never be LRU-evicted"
        );
        assert!(!proxy.is_token_live(&batch_urls[0]));
        assert!(proxy.is_token_live(batch_urls.last().unwrap()));

        // Let the in-flight response finish and verify payload integrity.
        allow_finish.notify_one();
        let body = inflight.await.unwrap();
        assert_eq!(body.as_ref(), video_payload.as_slice());

        // Dropping the guard bumps `last_accessed_seq` to MRU, so an immediate seek reconnect
        // after finishing the open Range stream STILL succeeds even if another token registers.
        let _extra = proxy
            .register_video(
                Arc::clone(&plain_vfs),
                VfsPath::parse("other.mkv").unwrap(),
                None,
            )
            .await
            .unwrap();
        let seek_resp = client
            .get(&active_url)
            .header(header::RANGE, "bytes=0-15")
            .send()
            .await
            .unwrap();
        assert_eq!(seek_resp.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(seek_resp.bytes().await.unwrap().len(), 16);

        // Once completely idle and displaced by 2 newer registrations, normal LRU eviction reclaims it.
        let _n1 = proxy
            .register_video(
                Arc::clone(&plain_vfs),
                VfsPath::parse("other.mkv").unwrap(),
                None,
            )
            .await
            .unwrap();
        let _n2 = proxy
            .register_video(
                Arc::clone(&plain_vfs),
                VfsPath::parse("other.mkv").unwrap(),
                None,
            )
            .await
            .unwrap();
        assert_eq!(proxy.active_token_count(), 2);
        assert!(!proxy.is_token_live(&active_url));

        let _ = std::fs::remove_dir_all(&dir);
    }
}
