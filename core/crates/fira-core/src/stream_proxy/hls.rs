// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HLS playlist sniffing, manifest URI rewriting, bounded sub-URL table, and segment proxying.

use super::registry::{ProxyState, StreamBacking};
use super::transport::{
    http_stream_body, http_stream_body_from_stream, mime_for_filename, sanitized_expiry_passthrough,
};
use axum::body::Body;
use axum::extract::{Path as AxumPath, State};
use axum::http::{header, HeaderMap, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use bytes::Bytes;
use futures_util::StreamExt;
use std::collections::{HashMap, VecDeque};
use std::sync::{Arc, Mutex};

/// 单个 HLS 流保留的最大改写子 URL 条目数（超过后仅按 FIFO 淘汰最早的非清单/非密钥分片）。
pub(super) const MAX_HLS_SUB_URLS: usize = 8192;
/// 单个 HLS 流保留的最大基础清单 URL 数（供长 VOD 无状态可逆分片映射复用）。
pub(super) const MAX_HLS_BASES: usize = 256;
/// HLS 清单嗅探/改写允许的最大字节数（16 MiB）。
pub(super) const MAX_HLS_PLAYLIST_BYTES: u64 = 16 * 1024 * 1024;
/// 无状态 VOD 分片编码允许的最大相对/绝对引用长度（字节）。
pub(super) const MAX_VOD_REF_BYTES: usize = 2048;

/// 有界 HLS 子 URL 映射表：采用 FIFO 淘汰最早的分片条目，保留最近条目以及活跃 `.m3u8`/`.key` URL，
/// 同时维护有界的基础清单 URL 表以支撑超长 VOD 清单（>8,192 分片）的 O(1) 内存无损寻址。
pub(super) struct HlsSubUrlTable {
    pub(super) map: HashMap<String, String>,
    segment_fifo: VecDeque<String>,
    pinned_fifo: VecDeque<String>,
    pub(super) bases: Vec<String>,
    max_entries: usize,
}

impl Default for HlsSubUrlTable {
    fn default() -> Self {
        Self::with_limit(MAX_HLS_SUB_URLS)
    }
}

impl HlsSubUrlTable {
    pub(super) fn with_limit(max_entries: usize) -> Self {
        Self {
            map: HashMap::new(),
            segment_fifo: VecDeque::new(),
            pinned_fifo: VecDeque::new(),
            bases: Vec::new(),
            max_entries: max_entries.max(1),
        }
    }

    pub(super) fn get(&self, sub_id: &str) -> Option<&String> {
        self.map.get(sub_id)
    }

    pub(super) fn register_base(&mut self, base_url: &str) -> Option<usize> {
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

    pub(super) fn get_base(&self, idx: usize) -> Option<&str> {
        self.bases.get(idx).map(String::as_str)
    }

    pub(super) fn insert(&mut self, sub_id: String, url: String) {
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

pub(super) async fn handle_hls_sub(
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

pub(super) async fn read_bounded_playlist_text(resp: reqwest::Response) -> Option<String> {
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

pub(super) fn is_mpegurl_content_type(ct: Option<&str>) -> bool {
    ct.is_some_and(|s| s.to_ascii_lowercase().contains("mpegurl"))
}

pub(super) fn may_be_untyped_playlist_content_type(ct: Option<&str>) -> bool {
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

pub(super) fn starts_with_extm3u(bytes: &[u8]) -> bool {
    let trimmed = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes);
    let idx = trimmed
        .iter()
        .position(|b| !matches!(b, b' ' | b'\t' | b'\r' | b'\n'))
        .unwrap_or(trimmed.len());
    trimmed[idx..].starts_with(b"#EXTM3U")
}

pub(super) async fn fetch_and_rewrite_hls(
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

pub(super) fn is_vod_or_oversized_hls_manifest(manifest: &str) -> bool {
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

pub(super) fn rewrite_hls_manifest(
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
pub(super) fn rewrite_hls_uri_attrs(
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
pub(super) fn register_hls_sub_url_with_opts(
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
pub(super) fn register_hls_sub_url(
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

pub(super) fn infer_hls_segment_ext(resolved: &reqwest::Url) -> &'static str {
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

pub(super) fn compact_vod_ref<'a>(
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

pub(super) fn vod_mac_tag(sub_key: &[u8; 16], base_id: usize, payload: &[u8]) -> [u8; 8] {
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

pub(super) fn vod_xor_mask(sub_key: &[u8; 16], base_id: usize, tag: &[u8; 8], buf: &mut [u8]) {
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

pub(super) fn encode_vod_sub_id(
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

pub(super) fn resolve_hls_sub_url(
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

pub(super) fn is_sensitive_auth_header(name: &str) -> bool {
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

pub(super) fn same_origin_url(a: &str, b: &str) -> bool {
    match (reqwest::Url::parse(a), reqwest::Url::parse(b)) {
        (Ok(ua), Ok(ub)) => {
            ua.scheme() == ub.scheme()
                && ua.host_str() == ub.host_str()
                && ua.port_or_known_default() == ub.port_or_known_default()
        }
        _ => false,
    }
}

pub(super) fn filter_hls_sub_headers(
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

pub(super) fn base64url_encode(input: &[u8]) -> String {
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

pub(super) fn base64url_decode(input: &str) -> Option<Vec<u8>> {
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

pub(super) fn looks_like_hls_url(url: &reqwest::Url) -> bool {
    let path_lower = url.path().to_ascii_lowercase();
    path_lower.ends_with(".m3u8")
        || path_lower.ends_with(".m3u")
        || url
            .query()
            .is_some_and(|q| q.to_ascii_lowercase().contains(".m3u8"))
}
