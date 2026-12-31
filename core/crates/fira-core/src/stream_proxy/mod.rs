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

mod cache;
pub mod disk_cache;
mod hls;
mod range;
mod registry;
mod subtitle;
mod transport;
mod vfs_body;

#[cfg(test)]
mod tests;

pub use disk_cache::{
    DiskBlockCache, DiskCacheClearReport, DiskCacheConfigPatch, DiskCacheConfigSnapshot,
    DiskCacheStatsSnapshot, CMD_PLAYBACK_CACHE_CLEAR, CMD_PLAYBACK_CACHE_SET_CONFIG,
    CMD_PLAYBACK_CACHE_SET_METERED, CMD_RESULT_PLAYBACK_CACHE_CLEAR,
    CMD_RESULT_PLAYBACK_CACHE_CLEAR_PREFIX, DEFAULT_CACHE_MAX_BYTES, DEFAULT_CACHE_MAX_GB,
    DEFAULT_CELLULAR_CAP_BYTES, DEFAULT_CELLULAR_CAP_MB, DISK_BLOCK_SIZE, MAX_CACHE_MAX_BYTES,
    MAX_CELLULAR_CAP_BYTES, MIN_CACHE_MAX_BYTES, QUERY_PLAYBACK_CACHE_CONFIG,
    QUERY_PLAYBACK_CACHE_STATS, QUOTA_OPTIONS_GB, SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB,
    SETTING_PLAYBACK_CACHE_ENABLED, SETTING_PLAYBACK_CACHE_MAX_GB,
};
pub use range::parse_byte_range;
pub use registry::{
    ProxyDiagnosticsSnapshot, MAX_IMAGE_PROXY_TOKENS, MAX_PROXY_TOKENS, MAX_SUBTITLE_PROXY_TOKENS,
};

use axum::body::Body;
use axum::extract::{Path as AxumPath, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::Router;
use fira_types::Result;
use ring::rand::SystemRandom;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, OnceLock};
use tokio::net::TcpListener;

use cache::{build_block_cache, try_serve_cached_range};
use hls::{fetch_and_rewrite_hls, handle_hls_sub};
use registry::{
    ActiveStreamGuard, ProxyMetrics, ProxyState, RegisteredStream, StreamBacking, TokenTable,
};
use transport::{
    build_pooled_http_client, passthrough_upstream, upstream_cached_range_response,
    upstream_range_response, NoDelayTcpListener, HTTP_PREFETCH_SLOTS,
};
use vfs_body::{concat_vfs_body, vfs_body};

/// 仅监听 `127.0.0.1` 随机端口的回环 Range 代理句柄。
#[derive(Clone)]
pub struct LoopbackStreamProxy {
    addr: SocketAddr,
    state: ProxyState,
    _shutdown_tx: Arc<tokio::sync::watch::Sender<bool>>,
}

impl LoopbackStreamProxy {
    /// 启动回环代理服务器（绑定 `127.0.0.1:0`，不对外网暴露，仅内存 L1 缓存）。
    pub async fn start() -> Result<Self> {
        Self::start_with_options(MAX_PROXY_TOKENS, None).await
    }

    /// 启动回环代理服务器并挂载跨会话持久化 1 MiB 磁盘块缓存目录。
    pub async fn start_with_cache_dir(cache_dir: PathBuf) -> Result<Self> {
        Self::start_with_options(MAX_PROXY_TOKENS, Some(cache_dir)).await
    }

    /// 启动回环代理服务器并指定令牌表最大 LRU 容量。
    #[cfg(test)]
    pub(crate) async fn start_with_max_tokens(max_tokens: usize) -> Result<Self> {
        Self::start_with_options(max_tokens, None).await
    }

    pub(crate) async fn start_with_options(
        max_tokens: usize,
        cache_dir: Option<PathBuf>,
    ) -> Result<Self> {
        let disk_cache = match cache_dir {
            Some(dir) => Some(DiskBlockCache::open(dir).await?),
            None => None,
        };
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
            disk_cache,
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

    let l1_key = entry.l1_cache_key(&token).to_string();
    let cache_key_hash = entry.cache_key_hash.clone();

    if let StreamBacking::Http {
        client,
        url,
        headers: upstream_headers,
    } = entry.backing
    {
        if let (Some(dc), Some(kh)) = (state.disk_cache.as_ref(), cache_key_hash.as_ref()) {
            if dc.is_enabled() && total_size > 0 {
                if let Some(cached_bytes) = try_serve_cached_range(
                    &state.block_cache,
                    &state.metrics,
                    &l1_key,
                    start,
                    end,
                    content_len,
                ) {
                    return builder
                        .body(Body::from(cached_bytes))
                        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
                }
                return upstream_cached_range_response(
                    client,
                    url,
                    upstream_headers,
                    entry.content_type,
                    status == StatusCode::PARTIAL_CONTENT,
                    start,
                    end,
                    total_size,
                    l1_key,
                    state.block_cache.clone(),
                    Arc::clone(dc),
                    kh.clone(),
                    Arc::clone(&state.metrics),
                    guard,
                )
                .await;
            }
        }
        let prefetch_slots = state.disk_cache.as_ref().map_or(HTTP_PREFETCH_SLOTS, |dc| {
            dc.effective_pipeline_depth(HTTP_PREFETCH_SLOTS)
        });
        return upstream_range_response(
            client,
            url,
            upstream_headers,
            entry.content_type,
            status == StatusCode::PARTIAL_CONTENT,
            start,
            end,
            total_size,
            prefetch_slots,
            guard,
        )
        .await;
    }

    if let StreamBacking::Vfs { .. } | StreamBacking::Concat { .. } = entry.backing {
        if let Some(cached_bytes) = try_serve_cached_range(
            &state.block_cache,
            &state.metrics,
            &l1_key,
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
            l1_key,
            state.block_cache.clone(),
            state.disk_cache.clone(),
            cache_key_hash,
            Arc::clone(&state.metrics),
            guard,
        ),
        StreamBacking::Concat { vfs, segments } => concat_vfs_body(
            vfs,
            segments,
            start,
            end,
            total_size,
            l1_key,
            state.block_cache.clone(),
            state.disk_cache.clone(),
            cache_key_hash,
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
