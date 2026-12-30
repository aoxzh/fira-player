// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Upstream text subtitle prefetching, redirect handling, and UTF-8 transcoding.

use axum::http::header;
use bytes::Bytes;
use futures_util::StreamExt;
use std::time::Duration;

/// 远端字幕预读转码超时（10 秒，超时后自动回退到透明流式代理）。
pub(super) const UPSTREAM_SUBTITLE_FETCH_TIMEOUT: Duration = Duration::from_secs(10);
/// 远端字幕预读最大手动跳转次数。
pub(super) const UPSTREAM_SUBTITLE_MAX_REDIRECTS: usize = 5;

/// 文本字幕自动转码 UTF-8 允许的最大字节数（16 MiB；超过或二进制字幕如 `.sup`/`.sub`/`.idx` 原样透传）。
pub(super) const MAX_TRANSCODE_SUBTITLE_BYTES: u64 = 16 * 1024 * 1024;

/// 预读上游文本字幕并自动探测转码为 UTF-8（支持跨源不带凭据的有限跳转与 16 MiB 上限）。
pub(super) async fn fetch_upstream_text_subtitle_utf8(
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

pub(super) fn is_text_subtitle_filename(name: &str) -> bool {
    let ext = name
        .rsplit_once('.')
        .map(|(_, e)| e.to_ascii_lowercase())
        .unwrap_or_default();
    matches!(ext.as_str(), "srt" | "ass" | "ssa" | "vtt" | "lrc")
}
