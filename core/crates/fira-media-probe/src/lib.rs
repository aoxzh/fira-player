// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 纯 Rust 轻量媒体容器探测（仅通过 [`Vfs::read_range`] 读文件头尾，绝不拉取整片）。
//!
//! 集成成熟开源解析库，在扫描阶段快速准确识别 4K / HDR10 / HLG / 杜比视界 / 章节与多音字幕轨：
//! - **Matroska / WebM**：基于 `matroska-demuxer`（Zlib/MIT/Apache-2.0），补充 Dolby Vision
//!   `BlockAdditionMapping` (`dvcC`/`dvvC`) 与网络分片截断容错回退；
//! - **MP4 / M4V / MOV**：基于 Mozilla `mp4parse`（MPL-2.0），结合 `colr` (`nclx`) /
//!   `dvcC`/`dvvC` / `hvc1` 补全 4K HEVC / AV1 / HDR10 / HLG / Dolby Vision；
//! - **MPEG-TS / M2TS（蓝光 Remux）**：基于 `mpeg2ts-reader`（MIT/Apache-2.0），支持 188B TS
//!   与 192B BDAV M2TS 的 PAT/PMT 轨道表与 PCR 时长估算。

pub mod ebml;
pub mod mp4;
pub mod trickplay;
pub mod ts;

pub use trickplay::{
    encode_bif, encode_bif_from_frames, lookup_sprite_at, parse_trickplay_vtt, read_bif_index_vfs,
    read_bif_jpeg_at_vfs, BifArchive, BifFrameEntry, BifHeader, BifIndex, TrickplaySheet,
    TrickplaySpriteCue, BIF_HEADER_SIZE, BIF_MAGIC,
};

use fira_types::{MediaStreamInfo, Result, VideoProbeInfo};
use fira_vfs::{Vfs, VfsPath};

/// 头部读取上限（512 KiB 足以覆盖含内嵌字体的 4K MKV `Tracks`/`Chapters` 与多数 faststart MP4 `moov`）。
const HEAD_BYTES: u64 = 512 * 1024;
/// 尾部读取上限（覆盖 `moov` 位于末尾的非 faststart MP4 与 TS/M2TS 尾部 PCR 时间戳）。
const TAIL_BYTES: u64 = 512 * 1024;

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

    // 3. MPEG-TS / Blu-ray M2TS (188B sync 0x47 or 192B BDAV offset +4 sync 0x47)
    if matches!(ext.as_str(), "ts" | "m2ts" | "mts") || ts::looks_like_mpeg_ts(&head) {
        let tail = if size > head_len {
            let tail_start = size.saturating_sub(TAIL_BYTES.min(256 * 1024));
            vfs.read_range(path, tail_start..size).await.ok()
        } else {
            None
        };
        if let Some(mut info) = ts::parse_mpeg_ts(&head, tail.as_deref(), &ext) {
            attach_bitrate(&mut info, size);
            return Ok(info);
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
    if up.contains("HEVC")
        || up.contains("HVC1")
        || up.contains("HEV1")
        || up.contains("H265")
        || up.contains("DVH1")
        || up.contains("DVHE")
    {
        "hevc".to_string()
    } else if up.contains("AVC")
        || up.contains("H264")
        || up.contains("DVA1")
        || up.contains("DVAV")
    {
        "h264".to_string()
    } else if up.contains("AV01") || up.contains("AV1") || up.contains("DAV1") {
        "av1".to_string()
    } else if up.contains("VP9") || up.contains("VP09") {
        "vp9".to_string()
    } else if up.contains("VP8") || up.contains("VP08") {
        "vp8".to_string()
    } else if up.contains("MPEG2") || up.contains("H262") {
        "mpeg2".to_string()
    } else if up.contains("APCH") || up.contains("APCN") || up.contains("PRORES") {
        "prores".to_string()
    } else if up.contains("TRUEHD") || up.contains("MLPA") {
        "truehd".to_string()
    } else if up.contains("EAC3") || up.contains("EC-3") || up.contains("EC+3") {
        "eac3".to_string()
    } else if up.contains("AC3") || up.contains("AC-3") {
        "ac3".to_string()
    } else if up.contains("DTS") {
        "dts".to_string()
    } else if up.contains("FLAC") {
        "flac".to_string()
    } else if up.contains("ALAC") {
        "alac".to_string()
    } else if up.contains("OPUS") {
        "opus".to_string()
    } else if up.contains("AAC") || up.contains("MP4A") {
        "aac".to_string()
    } else if up.contains("PCM") || up.contains("LPCM") {
        "pcm".to_string()
    } else if up.contains("MP3") || up.contains("MPEG/L3") {
        "mp3".to_string()
    } else if up.contains("ASS") || up.contains("SSA") {
        "ass".to_string()
    } else if up.contains("UTF8") || up.contains("SRT") || up.contains("TX3G") {
        "srt".to_string()
    } else if up.contains("PGS") || up.contains("HDMV/PGS") {
        "pgs".to_string()
    } else if up.contains("VOBSUB") {
        "vobsub".to_string()
    } else if up.contains("WEBVTT") || up.contains("VTT") {
        "vtt".to_string()
    } else {
        raw.trim().to_ascii_lowercase()
    }
}

pub(crate) fn promote_primary_video(info: &mut VideoProbeInfo, stream: &MediaStreamInfo) {
    if info.video_codec.is_none() && !stream.codec.is_empty() {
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
    use fira_types::{HdrFormat, StreamKind};

    #[test]
    fn parses_synthetic_mkv_header_with_hdr10_chapters_and_ass() {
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
        assert_eq!(info.chapters.len(), 2);
        assert_eq!(info.chapters[0].title, "Opening");
        assert_eq!(info.chapters[0].start_ms, 0);
        assert_eq!(info.chapters[1].title, "Episode");
        assert_eq!(info.chapters[1].start_ms, 90_000);
    }

    #[test]
    fn parses_mkv_dolby_vision_block_addition_mapping() {
        let buf = ebml::tests::build_sample_dv_mkv();
        let info = ebml::parse_ebml(&buf, "mkv");
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(info.width, Some(3840));
        assert_eq!(info.height, Some(2160));
        assert_eq!(info.hdr, HdrFormat::DolbyVision);
    }

    #[test]
    fn parses_synthetic_mp4_moov_and_hdr10_colr() {
        let buf = mp4::tests::build_sample_mp4();
        let info = mp4::parse_mp4_buffer(&buf, "mp4").expect("valid sample mp4");
        assert_eq!(info.container, "mp4");
        assert_eq!(info.duration_ms, 90_000);
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(info.width, Some(3840));
        assert_eq!(info.height, Some(2160));
        assert_eq!(info.hdr, HdrFormat::Hdr10);
        assert_eq!(info.streams.len(), 2);
    }

    #[test]
    fn parses_mpeg_ts_pat_pmt_and_pcr_duration() {
        let (head, tail) = ts::tests::build_sample_ts_head_tail();
        assert!(ts::looks_like_mpeg_ts(&head));
        let info = ts::parse_mpeg_ts(&head, Some(&tail), "m2ts").expect("valid ts");
        assert_eq!(info.container, "m2ts");
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert!(info
            .streams
            .iter()
            .any(|s| s.kind == StreamKind::Video && s.codec == "hevc"));
        assert!(info
            .streams
            .iter()
            .any(|s| s.kind == StreamKind::Audio && s.codec == "ac3"));
        assert_eq!(info.duration_ms, 120_000);
    }
}
