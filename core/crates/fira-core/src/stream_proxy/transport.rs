// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Upstream HTTP transport, pooled reqwest clients, range continuation, and TCP listener tuning.

use super::cache::{populate_l1_from_disk_block, BlockCache};
use super::disk_cache::{
    expected_block_len, DiskBlockCache, DISK_BLOCK_SIZE, PREFETCH_AHEAD_BLOCKS,
};
use super::hls::looks_like_hls_url;
use super::range::parse_content_range;
use super::registry::{
    ActiveStreamGuard, ProxyMetrics, ProxyState, RegisteredStream, StreamBacking,
};
use axum::body::Body;
use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use bytes::Bytes;
use fira_types::{FiraError, Result};
use futures_util::StreamExt;
use std::net::SocketAddr;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::sync::mpsc;

/// 上游 HTTP 流后台预读缓冲通道槽数（解耦上游网络抖动与 libmpv 解复用节奏，防止卡顿与声画不同步）。
pub(super) const HTTP_PREFETCH_SLOTS: usize = 32;

/// 远端流大小探测单次超时（2.5 秒，避免防盗链 CDN 丢弃 HEAD 时阻塞起播）。
pub(super) const UPSTREAM_PROBE_TIMEOUT: Duration = Duration::from_millis(2500);

impl ProxyState {
    pub(super) fn client_no_redirect(&self, allow_insecure_tls: bool) -> Result<reqwest::Client> {
        if !allow_insecure_tls {
            return Ok(self.http_no_redirect.clone());
        }
        if let Some(existing) = self.http_no_redirect_insecure.get() {
            return Ok(existing.clone());
        }
        let built = build_pooled_http_client(reqwest::redirect::Policy::none(), true)?;
        Ok(self.http_no_redirect_insecure.get_or_init(|| built).clone())
    }

    pub(super) fn client_follow_redirect(
        &self,
        allow_insecure_tls: bool,
    ) -> Result<reqwest::Client> {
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

pub(super) fn build_pooled_http_client(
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
pub(super) struct NoDelayTcpListener(pub(super) TcpListener);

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

pub(super) async fn probe_upstream_size(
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

/// Pass through upstream expiry/auth status codes (`401`/`403`/`410`) with stripped headers and
/// empty body so `DirectLinkExpiryRefreshGuard` can silently refresh expiring URLs without leaking
/// `WWW-Authenticate` challenges or sensitive error payloads.
pub(super) fn sanitized_expiry_passthrough(status: StatusCode) -> Option<Response> {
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
pub(super) async fn upstream_range_response(
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    content_type: &'static str,
    partial_response: bool,
    start: u64,
    end: u64,
    total_size: u64,
    prefetch_slots: usize,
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
        prefetch_slots,
        guard,
    );
    builder
        .body(body)
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

enum UpstreamBlockError {
    Status(StatusCode),
    Io(std::io::Error),
}

async fn fetch_http_block_exact(
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
    b_start: u64,
    b_end_excl: u64,
) -> std::result::Result<Bytes, UpstreamBlockError> {
    if b_end_excl <= b_start {
        return Ok(Bytes::new());
    }
    let want = b_end_excl.saturating_sub(b_start);
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(0));
    let mut cursor = b_start;
    let inclusive_end = b_end_excl.saturating_sub(1);

    while cursor < b_end_excl {
        let mut req = client
            .get(url)
            .header(header::RANGE, format!("bytes={cursor}-{inclusive_end}"));
        for (name, value) in headers {
            req = req.header(name, value);
        }
        let resp = req
            .send()
            .await
            .map_err(|e| UpstreamBlockError::Io(std::io::Error::other(e)))?;
        let status = resp.status();
        if !(status.is_success() || status == StatusCode::PARTIAL_CONTENT) {
            let mapped = match status {
                StatusCode::NOT_FOUND => StatusCode::NOT_FOUND,
                StatusCode::RANGE_NOT_SATISFIABLE => StatusCode::RANGE_NOT_SATISFIABLE,
                StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN | StatusCode::GONE => status,
                _ => StatusCode::BAD_GATEWAY,
            };
            return Err(UpstreamBlockError::Status(mapped));
        }
        if status == StatusCode::OK && cursor > 0 {
            return Err(UpstreamBlockError::Status(StatusCode::BAD_GATEWAY));
        }
        if status == StatusCode::PARTIAL_CONTENT {
            if let Some(raw_cr) = resp
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok())
            {
                let Some((u_start, _, _)) = parse_content_range(raw_cr) else {
                    return Err(UpstreamBlockError::Status(StatusCode::BAD_GATEWAY));
                };
                if u_start != cursor {
                    return Err(UpstreamBlockError::Status(StatusCode::BAD_GATEWAY));
                }
            }
        }
        let mut stream = resp.bytes_stream();
        let mut received_any = false;
        while cursor < b_end_excl {
            let Some(chunk_res) = stream.next().await else {
                break;
            };
            let bytes = chunk_res.map_err(|e| UpstreamBlockError::Io(std::io::Error::other(e)))?;
            if bytes.is_empty() {
                continue;
            }
            received_any = true;
            let remaining =
                usize::try_from(b_end_excl.saturating_sub(cursor)).unwrap_or(bytes.len());
            let take = bytes.len().min(remaining);
            out.extend_from_slice(&bytes[..take]);
            cursor = cursor.saturating_add(take as u64);
            if cursor >= b_end_excl {
                break;
            }
        }
        if !received_any && cursor < b_end_excl {
            return Err(UpstreamBlockError::Io(std::io::Error::new(
                std::io::ErrorKind::UnexpectedEof,
                "upstream HTTP block ended early",
            )));
        }
        if status == StatusCode::OK {
            break;
        }
    }
    Ok(Bytes::from(out))
}

#[allow(clippy::too_many_arguments)]
async fn fetch_http_disk_block(
    disk_cache: &Arc<DiskBlockCache>,
    key_hash: &str,
    block_idx: u64,
    total_size: u64,
    clear_gen: u64,
    client: &reqwest::Client,
    url: &str,
    headers: &[(String, String)],
) -> std::result::Result<Bytes, UpstreamBlockError> {
    if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
        return Ok(hit);
    }
    let sf_guard = disk_cache.acquire_singleflight(key_hash, block_idx).await;
    if sf_guard.is_none() {
        if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
            return Ok(hit);
        }
    }
    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
    let want_len = expected_block_len(block_idx, total_size);
    let b_end_excl = b_start.saturating_add(want_len);
    let fetched = fetch_http_block_exact(client, url, headers, b_start, b_end_excl).await?;
    disk_cache.record_metered_direct(fetched.len() as u64);
    if want_len > 0 && (fetched.len() as u64) == want_len {
        disk_cache
            .write_block(key_hash, block_idx, total_size, fetched.clone(), clear_gen)
            .await;
    }
    drop(sf_guard);
    Ok(fetched)
}

#[allow(clippy::too_many_arguments)]
fn spawn_http_lookahead_prefetch(
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    start_block: u64,
    total_size: u64,
    clear_gen: u64,
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
) {
    if total_size == 0 || !disk_cache.is_enabled() || disk_cache.is_metered_prefetch_halted() {
        return;
    }
    let file_last_block = (total_size - 1) / DISK_BLOCK_SIZE;
    if start_block > file_last_block {
        return;
    }
    let stop_block = start_block
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);
    tokio::spawn(async move {
        for b in start_block..=stop_block {
            if !disk_cache.is_enabled() || disk_cache.clear_generation() != clear_gen {
                break;
            }
            if disk_cache.contains_block(&key_hash, b) {
                continue;
            }
            let want_len = expected_block_len(b, total_size);
            if want_len == 0 {
                break;
            }
            let Some(sf_guard) = disk_cache.acquire_singleflight(&key_hash, b).await else {
                continue;
            };
            if disk_cache.contains_block(&key_hash, b) {
                drop(sf_guard);
                continue;
            }
            if !disk_cache.reserve_metered_prefetch(want_len) {
                drop(sf_guard);
                break;
            }
            let b_start = b.saturating_mul(DISK_BLOCK_SIZE);
            let b_end_excl = b_start.saturating_add(want_len);
            if let Ok(fetched) =
                fetch_http_block_exact(&client, &url, &headers, b_start, b_end_excl).await
            {
                if (fetched.len() as u64) == want_len {
                    disk_cache
                        .write_block(&key_hash, b, total_size, fetched, clear_gen)
                        .await;
                }
            } else {
                drop(sf_guard);
                break;
            }
            drop(sf_guard);
        }
    });
}

#[allow(clippy::too_many_arguments)]
pub(super) async fn upstream_cached_range_response(
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    content_type: &'static str,
    partial_response: bool,
    start: u64,
    end: u64,
    total_size: u64,
    l1_key: String,
    block_cache: BlockCache,
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Response {
    let first_block = start / DISK_BLOCK_SIZE;
    let last_block = end / DISK_BLOCK_SIZE;
    let range_len = end.saturating_sub(start).saturating_add(1);
    let stop_exclusive = end.saturating_add(1);
    let clear_gen = disk_cache.clear_generation();
    let pin = disk_cache.pin_stream(&key_hash, total_size, first_block);

    let first_data = match fetch_http_disk_block(
        &disk_cache,
        &key_hash,
        first_block,
        total_size,
        clear_gen,
        &client,
        &url,
        &headers,
    )
    .await
    {
        Ok(d) => d,
        Err(UpstreamBlockError::Status(status)) => {
            return Response::builder()
                .status(status)
                .header(header::CACHE_CONTROL, "no-store")
                .body(Body::empty())
                .unwrap_or_else(|_| status.into_response());
        }
        Err(UpstreamBlockError::Io(err)) => {
            tracing::debug!(target: "fira_core::stream_proxy", error = %err, "cached upstream fetch failed");
            return StatusCode::BAD_GATEWAY.into_response();
        }
    };

    populate_l1_from_disk_block(
        &block_cache,
        &l1_key,
        first_block,
        &first_data,
        total_size,
        start,
        range_len,
    );

    let file_last_block = (total_size.saturating_sub(1)) / DISK_BLOCK_SIZE;
    let initial_prefetch_start = if last_block < file_last_block {
        last_block.saturating_add(1)
    } else {
        first_block.saturating_add(1)
    };
    spawn_http_lookahead_prefetch(
        Arc::clone(&disk_cache),
        key_hash.clone(),
        initial_prefetch_start,
        total_size,
        clear_gen,
        client.clone(),
        url.clone(),
        headers.clone(),
    );
    let mut prefetched_through = initial_prefetch_start
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);

    let downstream_status = if partial_response {
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };
    let mut builder = Response::builder()
        .status(downstream_status)
        .header(header::CONTENT_TYPE, content_type)
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_LENGTH, range_len.to_string())
        .header(header::CACHE_CONTROL, "no-store");
    if downstream_status == StatusCode::PARTIAL_CONTENT {
        builder = builder.header(
            header::CONTENT_RANGE,
            format!("bytes {start}-{end}/{total_size}"),
        );
    }

    let first_start = first_block.saturating_mul(DISK_BLOCK_SIZE);
    let first_end = first_start.saturating_add(first_data.len() as u64);
    let first_seg_s = start.max(first_start);
    let first_seg_e = stop_exclusive.min(first_end);
    let first_slice = if first_seg_e > first_seg_s {
        let s = usize::try_from(first_seg_s.saturating_sub(first_start)).unwrap_or(0);
        let e = usize::try_from(first_seg_e.saturating_sub(first_start))
            .unwrap_or(first_data.len())
            .min(first_data.len());
        first_data.slice(s..e)
    } else {
        Bytes::new()
    };

    if first_block == last_block {
        metrics
            .bytes_served
            .fetch_add(first_slice.len() as u64, Ordering::Relaxed);
        drop(pin);
        return builder
            .body(Body::from(first_slice))
            .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
    }

    let slots = disk_cache.effective_pipeline_depth(HTTP_PREFETCH_SLOTS);
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(slots);
    tokio::spawn(async move {
        if !first_slice.is_empty() {
            let n = first_slice.len() as u64;
            if tx.send(Ok(first_slice)).await.is_err() {
                return;
            }
            metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
        }
        for block_idx in (first_block + 1)..=last_block {
            if tx.is_closed() {
                break;
            }
            pin.set_cursor_block(block_idx);
            if block_idx < file_last_block && block_idx.saturating_add(1) > prefetched_through {
                let next_start = block_idx.saturating_add(1);
                spawn_http_lookahead_prefetch(
                    Arc::clone(&disk_cache),
                    key_hash.clone(),
                    next_start,
                    total_size,
                    clear_gen,
                    client.clone(),
                    url.clone(),
                    headers.clone(),
                );
                prefetched_through = next_start
                    .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
                    .min(file_last_block);
            }
            match fetch_http_disk_block(
                &disk_cache,
                &key_hash,
                block_idx,
                total_size,
                clear_gen,
                &client,
                &url,
                &headers,
            )
            .await
            {
                Ok(block) => {
                    populate_l1_from_disk_block(
                        &block_cache,
                        &l1_key,
                        block_idx,
                        &block,
                        total_size,
                        start,
                        range_len,
                    );
                    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
                    let b_end = b_start.saturating_add(block.len() as u64);
                    let seg_s = start.max(b_start);
                    let seg_e = stop_exclusive.min(b_end);
                    if seg_e <= seg_s {
                        break;
                    }
                    let ls = usize::try_from(seg_s.saturating_sub(b_start)).unwrap_or(0);
                    let le = usize::try_from(seg_e.saturating_sub(b_start))
                        .unwrap_or(block.len())
                        .min(block.len());
                    let slice = block.slice(ls..le);
                    let n = slice.len() as u64;
                    if tx.send(Ok(slice)).await.is_err() {
                        break;
                    }
                    metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                }
                Err(UpstreamBlockError::Status(status)) => {
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    let _ = tx
                        .send(Err(std::io::Error::other(format!(
                            "upstream HTTP block failed with status {status}"
                        ))))
                        .await;
                    break;
                }
                Err(UpstreamBlockError::Io(err)) => {
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    let _ = tx.send(Err(err)).await;
                    break;
                }
            }
        }
        drop(pin);
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    builder
        .body(Body::from_stream(stream))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

#[allow(clippy::too_many_arguments)]
pub(super) fn http_range_continuation_body(
    client: reqwest::Client,
    url: String,
    headers: Vec<(String, String)>,
    first_resp: reqwest::Response,
    first_is_full_ok: bool,
    start: u64,
    eff_end: u64,
    prefetch_slots: usize,
    guard: ActiveStreamGuard,
) -> Body {
    let (tx, rx) =
        mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(prefetch_slots.max(1));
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

pub(super) async fn passthrough_upstream(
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

pub(super) fn sanitize_upstream_headers(headers: Vec<(String, String)>) -> Vec<(String, String)> {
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

pub(super) fn infer_remote_filename(url: &reqwest::Url) -> String {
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

pub(super) fn http_stream_body(resp: reqwest::Response, guard: ActiveStreamGuard) -> Body {
    http_stream_body_from_stream(None, resp.bytes_stream(), guard)
}

pub(super) fn http_stream_body_from_stream<S>(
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

pub(super) fn mime_for_filename(name: &str) -> &'static str {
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
