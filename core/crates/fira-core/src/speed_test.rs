// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 内置媒体源 / 网络共享测速引擎（类似 Infuse Speed Test）。
//!
//! 顺序读取代表性媒体文件（默认 8 MiB，上限 32 MiB，带 30 秒超时保护），
//! 测量首字节延迟（`latency_ms`）、实际读取字节数、总耗时及吞吐率（Mbps & MB/s）。

use crate::FiraCore;
use fira_types::{ErrorCode, FiraError, Result, SourceId, SourceKind};
use fira_vfs::{EntryKind, Vfs, VfsPath};
use futures_util::StreamExt;
use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// 默认测速采样大小（8 MiB）。
pub const DEFAULT_SPEED_TEST_SAMPLE_BYTES: u64 = 8 * 1024 * 1024;
/// 允许的最大测速采样大小（32 MiB）。
pub const MAX_SPEED_TEST_SAMPLE_BYTES: u64 = 32 * 1024 * 1024;
/// 最小测速采样大小（64 KiB）。
const MIN_SPEED_TEST_SAMPLE_BYTES: u64 = 64 * 1024;
/// 单块顺序读取大小（512 KiB）。
const SPEED_TEST_CHUNK_BYTES: u64 = 512 * 1024;
/// 测速总超时上限（30 秒）。
const SPEED_TEST_TIMEOUT: Duration = Duration::from_secs(30);

/// 媒体源吞吐率测速报告。
#[derive(Debug, Clone, PartialEq)]
pub struct SourceSpeedTestReport {
    /// 被测媒体源 ID。
    pub source_id: SourceId,
    /// 实际用于测速的文件路径（或媒体服务器条目 ID）。
    pub tested_path: String,
    /// 实际读取的字节数。
    pub bytes_read: u64,
    /// 首字节延迟（毫秒）。
    pub latency_ms: u64,
    /// 测速总耗时（毫秒，至少为 1）。
    pub elapsed_ms: u64,
    /// 吞吐率（Megabits/sec，十进制 `1e6` bit/s，便于与视频码率对比）。
    pub mbps: f64,
    /// 吞吐率（MiB/s / MB/s，按 `1024 * 1024` 字节计）。
    pub mb_per_sec: f64,
}

impl FiraCore {
    /// 对指定媒体源执行内置顺序读取测速（默认 8 MiB，上限 32 MiB，30 秒超时保护）。
    pub async fn benchmark_source_speed(
        &self,
        source_id: SourceId,
        sample_bytes: Option<u64>,
    ) -> Result<SourceSpeedTestReport> {
        let target_bytes = match sample_bytes {
            Some(0) | None => DEFAULT_SPEED_TEST_SAMPLE_BYTES,
            Some(n) => n.clamp(MIN_SPEED_TEST_SAMPLE_BYTES, MAX_SPEED_TEST_SAMPLE_BYTES),
        };
        let source = self.library.get_source(source_id).await?;
        let db_file = self
            .library
            .find_representative_file_for_source(source_id)
            .await?;

        let work = async move {
            if source.config.kind.is_filesystem() {
                let vfs = self.vfs_for_source(&source.config)?;
                let (vpath, file_size) =
                    locate_vfs_benchmark_file(vfs.as_ref(), &source.config.root_path, db_file)
                        .await?;
                benchmark_vfs_file(source_id, vfs.as_ref(), &vpath, file_size, target_bytes).await
            } else {
                benchmark_media_server_source(
                    self,
                    &source.config,
                    source_id,
                    db_file,
                    target_bytes,
                )
                .await
            }
        };

        tokio::time::timeout(SPEED_TEST_TIMEOUT, work)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "source speed test timed out"))?
    }
}

async fn locate_vfs_benchmark_file(
    vfs: &dyn Vfs,
    root_path: &str,
    db_file: Option<(String, u64)>,
) -> Result<(VfsPath, u64)> {
    if let Some((path, size)) = db_file {
        if let Some(vpath) = VfsPath::parse(&path) {
            if let Ok(meta) = vfs.stat(&vpath).await {
                if meta.kind == EntryKind::File && meta.size > 0 {
                    return Ok((vpath, meta.size));
                }
            } else if size > 0 {
                return Ok((vpath, size));
            }
        }
    }

    // 回退：从根路径广度遍历（最多 2 层深度、12 个目录）寻找代表性文件（优先最大视频文件）
    let root = VfsPath::parse(root_path).unwrap_or_else(VfsPath::root);
    let mut queue: VecDeque<(VfsPath, u8)> = VecDeque::new();
    queue.push_back((root, 0));

    let mut best_video: Option<(VfsPath, u64)> = None;
    let mut best_any: Option<(VfsPath, u64)> = None;
    let mut visited_dirs = 0usize;

    while let Some((dir, depth)) = queue.pop_front() {
        if visited_dirs >= 12 {
            break;
        }
        visited_dirs += 1;
        let entries = match vfs.list_dir(&dir).await {
            Ok(list) => list,
            Err(_) => continue,
        };
        for entry in entries {
            if entry.meta.kind == EntryKind::Dir {
                if depth < 2 {
                    queue.push_back((entry.path, depth + 1));
                }
                continue;
            }
            if entry.meta.kind != EntryKind::File || entry.meta.size == 0 {
                continue;
            }
            let lower = entry.path.as_str().to_ascii_lowercase();
            if lower.ends_with(".strm") {
                continue;
            }
            let is_video = is_likely_video_name(&lower);
            if is_video
                && best_video
                    .as_ref()
                    .is_none_or(|(_, s)| entry.meta.size > *s)
            {
                best_video = Some((entry.path.clone(), entry.meta.size));
            }
            if best_any.as_ref().is_none_or(|(_, s)| entry.meta.size > *s) {
                best_any = Some((entry.path, entry.meta.size));
            }
        }
        if best_video
            .as_ref()
            .is_some_and(|(_, s)| *s >= DEFAULT_SPEED_TEST_SAMPLE_BYTES)
        {
            break;
        }
    }

    best_video.or(best_any).ok_or_else(|| {
        FiraError::not_found("no readable non-empty file found in source to benchmark")
    })
}

async fn benchmark_vfs_file(
    source_id: SourceId,
    vfs: &dyn Vfs,
    vpath: &VfsPath,
    file_size: u64,
    sample_bytes: u64,
) -> Result<SourceSpeedTestReport> {
    let target = if file_size > 0 {
        sample_bytes.min(file_size)
    } else {
        sample_bytes
    };
    let start = Instant::now();
    let mut latency_ms: Option<u64> = None;
    let mut offset = 0u64;

    while offset < target {
        let end = offset.saturating_add(SPEED_TEST_CHUNK_BYTES).min(target);
        let chunk = vfs.read_range(vpath, offset..end).await?;
        if latency_ms.is_none() {
            latency_ms = Some(start.elapsed().as_millis() as u64);
        }
        if chunk.is_empty() {
            break;
        }
        offset = offset.saturating_add(chunk.len() as u64);
        if (chunk.len() as u64) < (end - (offset - chunk.len() as u64)) {
            break;
        }
    }

    let elapsed_ms = start.elapsed().as_millis().max(1) as u64;
    let secs = elapsed_ms as f64 / 1000.0;
    let mb_per_sec = (offset as f64 / (1024.0 * 1024.0)) / secs;
    let mbps = (offset as f64 * 8.0 / 1_000_000.0) / secs;

    Ok(SourceSpeedTestReport {
        source_id,
        tested_path: vpath.as_str().to_string(),
        bytes_read: offset,
        latency_ms: latency_ms.unwrap_or(elapsed_ms),
        elapsed_ms,
        mbps,
        mb_per_sec,
    })
}

async fn benchmark_media_server_source(
    core: &FiraCore,
    config: &fira_types::SourceConfig,
    source_id: SourceId,
    db_file: Option<(String, u64)>,
    sample_bytes: u64,
) -> Result<SourceSpeedTestReport> {
    let (remote_item_id, file_size) = db_file.ok_or_else(|| {
        FiraError::not_found(
            "scan the media server first so a media item is available to benchmark",
        )
    })?;
    let base_url =
        crate::media_server::server_base_url_for_network(config, core.is_network_away())?;
    let token = core
        .resolve_password(config, None)
        .filter(|t| !t.trim().is_empty())
        .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing media server credential"))?;

    let insecure_tls = config.allow_insecure_tls();
    let (url, headers) = match config.kind {
        SourceKind::Jellyfin | SourceKind::Emby => crate::media_server::jellyfin_stream_source(
            config.kind,
            &base_url,
            &token,
            &remote_item_id,
        )?,
        SourceKind::Plex => {
            let (u, h, _, _) = crate::media_server::plex_stream_source_with_tls(
                &base_url,
                &token,
                &remote_item_id,
                insecure_tls,
            )
            .await?;
            (u, h)
        }
        _ => {
            return Err(FiraError::unsupported(
                "unsupported source kind for speed test",
            ))
        }
    };

    let target = if file_size > 0 {
        sample_bytes.min(file_size)
    } else {
        sample_bytes
    };
    let mut client_builder = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .timeout(SPEED_TEST_TIMEOUT);
    if insecure_tls {
        client_builder = client_builder.danger_accept_invalid_certs(true);
    }
    let client = client_builder
        .build()
        .map_err(|e| FiraError::internal(format!("speed test HTTP client: {e}")))?;
    let mut req = client.get(&url).header(
        reqwest::header::RANGE,
        format!("bytes=0-{}", target.saturating_sub(1)),
    );
    for (k, v) in headers {
        req = req.header(k, v);
    }

    let start = Instant::now();
    let resp = req.send().await.map_err(|e| {
        FiraError::new(
            ErrorCode::Network,
            format!("speed test request failed: {e}"),
        )
    })?;
    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("speed test server returned HTTP {}", resp.status()),
        ));
    }

    let mut latency_ms: Option<u64> = None;
    let mut bytes_read = 0u64;
    let mut stream = resp.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let data = chunk
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("speed test stream: {e}")))?;
        if latency_ms.is_none() {
            latency_ms = Some(start.elapsed().as_millis() as u64);
        }
        let remain = target.saturating_sub(bytes_read);
        let take = (data.len() as u64).min(remain);
        bytes_read = bytes_read.saturating_add(take);
        if bytes_read >= target {
            break;
        }
    }

    let elapsed_ms = start.elapsed().as_millis().max(1) as u64;
    let secs = elapsed_ms as f64 / 1000.0;
    let mb_per_sec = (bytes_read as f64 / (1024.0 * 1024.0)) / secs;
    let mbps = (bytes_read as f64 * 8.0 / 1_000_000.0) / secs;

    Ok(SourceSpeedTestReport {
        source_id,
        tested_path: remote_item_id,
        bytes_read,
        latency_ms: latency_ms.unwrap_or(elapsed_ms),
        elapsed_ms,
        mbps,
        mb_per_sec,
    })
}

fn is_likely_video_name(lower: &str) -> bool {
    [
        ".mkv", ".mp4", ".mov", ".m4v", ".ts", ".m2ts", ".avi", ".webm", ".wmv", ".flv", ".iso",
    ]
    .iter()
    .any(|ext| lower.ends_with(ext))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_types::{now_ms, SourceConfig};
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn benchmark_source_speed_reads_sample_and_computes_throughput() {
        let dir = std::env::temp_dir().join(format!(
            "fira_speed_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let payload = vec![0xABu8; 2 * 1024 * 1024]; // 2 MiB
        std::fs::write(media_dir.join("Sample.4K.2024.mkv"), &payload).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local NAS".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // Works even BEFORE scan (falls back to listing root dir)
        let report_unscanned = core
            .benchmark_source_speed(sid, Some(1024 * 1024))
            .await
            .unwrap();
        assert_eq!(report_unscanned.source_id, sid);
        assert_eq!(report_unscanned.bytes_read, 1024 * 1024);
        assert!(report_unscanned.tested_path.contains("Sample.4K.2024.mkv"));
        assert!(report_unscanned.elapsed_ms >= 1);
        assert!(report_unscanned.mbps > 0.0);
        assert!(report_unscanned.mb_per_sec > 0.0);

        // Works AFTER scan too (uses DB media_file)
        core.scan_source(sid, false).await.unwrap();
        let report_scanned = core.benchmark_source_speed(sid, None).await.unwrap();
        assert_eq!(report_scanned.bytes_read, payload.len() as u64);
        assert!(report_scanned.mbps > 0.0);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
