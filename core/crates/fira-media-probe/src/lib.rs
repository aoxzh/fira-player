// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 纯 Rust 轻量媒体容器探测（仅通过 [`Vfs::read_range`] 读文件头尾，绝不拉取整片）。
//!
//! 用于扫描阶段在不阻塞网络共享与网盘风控的前提下，快速获取 MKV / WebM / MP4 / MOV 的
//! 时长、主视频分辨率、编码、HDR 标记与音字幕轨道清单；完整细节在首次播放时由 `libmpv` 回填。

pub mod ebml;
pub mod mp4;

use fira_types::{MediaStreamInfo, Result, VideoProbeInfo};
use fira_vfs::{Vfs, VfsPath};

/// 头部读取上限（256 KiB 足以覆盖绝大多数 MKV `Tracks`/`Info` 与 faststart MP4 `moov`）。
const HEAD_BYTES: u64 = 256 * 1024;
/// 尾部读取上限（覆盖 `moov` 位于末尾的非 faststart MP4）。
const TAIL_BYTES: u64 = 256 * 1024;

/// 通过 [`Vfs`] 按范围探测单个视频文件的容器与轨道信息。
pub async fn probe_vfs(
    vfs: &dyn Vfs,
    path: &VfsPath,
    size_hint: Option<u64>,
) -> Result<VideoProbeInfo> {
    let size = match size_hint {
        Some(s) if s > 0 => s,
        _ => vfs.stat(path).await?.size,
    };
    let ext = extension_lower(path.as_str()).unwrap_or_default();
    if size == 0 {
        return Ok(VideoProbeInfo {
            container: ext,
            ..Default::default()
        });
    }

    let head_len = size.min(HEAD_BYTES);
    let head = vfs.read_range(path, 0..head_len).await?;

    // 1. Matroska / WebM (EBML magic: 0x1A 0x45 0xDF 0xA3)
    if head.len() >= 4 && head[0..4] == [0x1A, 0x45, 0xDF, 0xA3] {
        let mut info = ebml::parse_ebml(&head, &ext);
        attach_bitrate(&mut info, size);
        return Ok(info);
    }

    // 2. MP4 / M4V / MOV (`ftyp` box at offset 4)
    if head.len() >= 12 && &head[4..8] == b"ftyp" {
        if let Some(mut info) = mp4::parse_mp4_buffer(&head, &ext) {
            attach_bitrate(&mut info, size);
            return Ok(info);
        }
        // 非 faststart MP4：`moov` 常位于文件尾部
        if size > head_len {
            let tail_start = size.saturating_sub(TAIL_BYTES);
            let tail = vfs.read_range(path, tail_start..size).await?;
            if let Some(mut info) = mp4::parse_mp4_buffer(&tail, &ext) {
                attach_bitrate(&mut info, size);
                return Ok(info);
            }
        }
    }

    Ok(VideoProbeInfo {
        container: if ext.is_empty() {
            "unknown".to_string()
        } else {
            ext
        },
        ..Default::default()
    })
}

fn attach_bitrate(info: &mut VideoProbeInfo, size: u64) {
    if info.bitrate_bps.is_none() && info.duration_ms > 0 && size > 0 {
        let bits = u128::from(size) * 8 * 1000;
        let bps = bits / u128::from(info.duration_ms);
        info.bitrate_bps = u64::try_from(bps).ok();
    }
}

pub(crate) fn extension_lower(path: &str) -> Option<String> {
    let name = path.rsplit(['/', '\\']).next()?;
    let (_, ext) = name.rsplit_once('.')?;
    (!ext.is_empty() && ext.len() <= 8).then(|| ext.to_ascii_lowercase())
}

pub(crate) fn normalize_codec_name(raw: &str) -> String {
    let up = raw.trim().to_ascii_uppercase();
    if up.contains("HEVC") || up.contains("HVC1") || up.contains("HEV1") || up.contains("H265") {
        "hevc".to_string()
    } else if up.contains("AVC") || up.contains("H264") {
        "h264".to_string()
    } else if up.contains("AV01") || up.contains("AV1") {
        "av1".to_string()
    } else if up.contains("VP9") || up.contains("VP09") {
        "vp9".to_string()
    } else if up.contains("TRUEHD") {
        "truehd".to_string()
    } else if up.contains("EAC3") || up.contains("EC-3") {
        "eac3".to_string()
    } else if up.contains("AC3") || up.contains("AC-3") {
        "ac3".to_string()
    } else if up.contains("DTS") {
        "dts".to_string()
    } else if up.contains("FLAC") {
        "flac".to_string()
    } else if up.contains("OPUS") {
        "opus".to_string()
    } else if up.contains("AAC") || up.contains("MP4A") {
        "aac".to_string()
    } else if up.contains("ASS") || up.contains("SSA") {
        "ass".to_string()
    } else if up.contains("UTF8") || up.contains("SRT") {
        "srt".to_string()
    } else if up.contains("PGS") {
        "pgs".to_string()
    } else if up.contains("WEBVTT") || up.contains("VTT") {
        "vtt".to_string()
    } else {
        raw.trim().to_ascii_lowercase()
    }
}

pub(crate) fn promote_primary_video(info: &mut VideoProbeInfo, stream: &MediaStreamInfo) {
    if info.video_codec.is_none() {
        info.video_codec = Some(stream.codec.clone());
    }
    if info.width.is_none() {
        info.width = stream.width;
    }
    if info.height.is_none() {
        info.height = stream.height;
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_types::HdrFormat;

    #[test]
    fn parses_synthetic_mkv_header_with_hdr10_and_ass() {
        let buf = ebml::tests::build_sample_mkv();
        let info = ebml::parse_ebml(&buf, "mkv");
        assert_eq!(info.container, "mkv");
        assert_eq!(info.duration_ms, 120_000);
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(info.width, Some(3840));
        assert_eq!(info.height, Some(2160));
        assert_eq!(info.hdr, HdrFormat::Hdr10);
        assert_eq!(info.streams.len(), 3);
        assert_eq!(info.streams[2].codec, "ass");
    }

    #[test]
    fn parses_synthetic_mp4_moov() {
        let buf = mp4::tests::build_sample_mp4();
        let info = mp4::parse_mp4_buffer(&buf, "mp4").expect("valid sample mp4");
        assert_eq!(info.container, "mp4");
        assert_eq!(info.duration_ms, 90_000);
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(info.width, Some(1920));
        assert_eq!(info.height, Some(1080));
        assert_eq!(info.streams.len(), 2);
    }
}
