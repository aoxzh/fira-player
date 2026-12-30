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

/// Dolby Vision decoder configuration record (`dvcC` / `dvvC` / `dvwC` or MPEG-TS descriptor `0xB0`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DolbyVisionConfig {
    /// Major version of the Dolby Vision configuration record.
    pub dv_version_major: u8,
    /// Minor version of the Dolby Vision configuration record.
    pub dv_version_minor: u8,
    /// Dolby Vision profile identifier (e.g. `5`, `7`, `8`, `10`).
    pub dv_profile: u8,
    /// Dolby Vision level identifier (6 bits).
    pub dv_level: u8,
    /// Whether an RPU sub-stream is present.
    pub rpu_present: bool,
    /// Whether an enhancement layer (EL) is present.
    pub el_present: bool,
    /// Whether a base layer (BL) is present.
    pub bl_present: bool,
    /// Base-layer signal compatibility ID (4 bits; e.g. `Some(0)`=P5, `Some(1)`=HDR10/P8.1,
    /// `Some(4)`=HLG/P8.4, `Some(6)`=P7; `None` when omitted in a v1.0 MPEG-TS `0xB0` descriptor).
    pub bl_signal_compatibility_id: Option<u8>,
}

impl DolbyVisionConfig {
    /// Parses a standard 24-byte ISO BMFF / Matroska Dolby Vision decoder configuration record
    /// (`dvcC` / `dvvC` / `dvwC`).
    pub fn parse_config_record(payload: &[u8]) -> Option<Self> {
        if payload.len() < 24 {
            return None;
        }
        let b2 = payload[2];
        let b3 = payload[3];
        let b4 = payload[4];
        Some(Self {
            dv_version_major: payload[0],
            dv_version_minor: payload[1],
            dv_profile: b2 >> 1,
            dv_level: ((b2 & 0x01) << 5) | (b3 >> 3),
            rpu_present: (b3 & 0x04) != 0,
            el_present: (b3 & 0x02) != 0,
            bl_present: (b3 & 0x01) != 0,
            bl_signal_compatibility_id: Some(b4 >> 4),
        })
    }

    /// Parses an MPEG-TS Dolby Vision video stream descriptor (`tag == 0xB0`) payload.
    ///
    /// When `bl_present` is `false`, bytes `4..6` carry `dependency_pid` (13 bits + 3 reserved)
    /// — so `payload.len() < 6` is truncated/invalid — and `bl_signal_compatibility_id` sits at
    /// optional byte `6`; when `bl_present` is `true`, it sits at optional byte `4`.
    pub fn parse_ts_descriptor(payload: &[u8]) -> Option<Self> {
        if payload.len() < 4 {
            return None;
        }
        let b2 = payload[2];
        let b3 = payload[3];
        let bl_present = (b3 & 0x01) != 0;
        if !bl_present && payload.len() < 6 {
            return None;
        }
        let compat_offset = if bl_present { 4 } else { 6 };
        let bl_signal_compatibility_id = payload.get(compat_offset).map(|&b| b >> 4);
        Some(Self {
            dv_version_major: payload[0],
            dv_version_minor: payload[1],
            dv_profile: b2 >> 1,
            dv_level: ((b2 & 0x01) << 5) | (b3 >> 3),
            rpu_present: (b3 & 0x04) != 0,
            el_present: (b3 & 0x02) != 0,
            bl_present,
            bl_signal_compatibility_id,
        })
    }
}

/// 头部读取上限（512 KiB 足以覆盖含内嵌字体的 4K MKV `Tracks`/`Chapters` 与多数 faststart MP4 `moov`）。
const HEAD_BYTES: u64 = 512 * 1024;
/// 尾部读取上限（覆盖 `moov` 位于末尾的非 faststart MP4 与 TS/M2TS 尾部 PCR 时间戳）。
const TAIL_BYTES: u64 = 512 * 1024;
/// 顶层 ISO BMFF 盒子步进上限（防止畸形文件无限循环）。
const MAX_MP4_TOP_LEVEL_BOXES: usize = 64;
/// 定位尾部 `moov` 时允许发起的额外 16B 盒头 VFS 读取次数上限（杜绝读放大）。
const MAX_MP4_HEADER_VFS_READS: usize = 16;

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
        let (mut info, dv) = ebml::parse_ebml_with_dv(&head, &ext);
        apply_dv_config(&mut info, dv);
        attach_bitrate(&mut info, size);
        return Ok(info);
    }

    // 2. MP4 / M4V / MOV (`ftyp` box at offset 4)
    if head.len() >= 12 && &head[4..8] == b"ftyp" {
        if let Some((mut info, dv)) = mp4::parse_mp4_buffer_with_dv(&head, &ext) {
            apply_dv_config(&mut info, dv);
            attach_bitrate(&mut info, size);
            return Ok(info);
        }
        // 非 faststart MP4：`moov` 常位于文件尾部（可能 > 512 KiB）。
        // 优先沿顶层盒头有界跳转至 `moov` 起始偏移，避免 `moov > 512 KiB` 时盲读尾部漏掉盒头。
        if size > head_len {
            if let Some((mut info, dv)) =
                probe_trailing_mp4_moov(vfs, path, size, &head, &ext).await
            {
                apply_dv_config(&mut info, dv);
                attach_bitrate(&mut info, size);
                return Ok(info);
            }
            let tail_start = size.saturating_sub(TAIL_BYTES);
            let tail = vfs.read_range(path, tail_start..size).await?;
            if let Some((mut info, dv)) = mp4::parse_mp4_buffer_with_dv(&tail, &ext) {
                apply_dv_config(&mut info, dv);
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
        if let Some((mut info, dv)) = ts::parse_mpeg_ts_with_dv(&head, tail.as_deref(), &ext) {
            apply_dv_config(&mut info, dv);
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

async fn probe_trailing_mp4_moov(
    vfs: &dyn Vfs,
    path: &VfsPath,
    size: u64,
    head: &[u8],
    ext: &str,
) -> Option<(VideoProbeInfo, Option<DolbyVisionConfig>)> {
    let head_len = head.len() as u64;
    let mut offset = 0u64;
    let mut vfs_reads = 0usize;

    for _ in 0..MAX_MP4_TOP_LEVEL_BOXES {
        if offset.saturating_add(8) > size {
            break;
        }
        let remaining = size.saturating_sub(offset);
        let mut header_buf = [0u8; 16];
        let header_len: usize;

        if offset < head_len && offset.saturating_add(16) <= head_len {
            let start = offset as usize;
            header_buf.copy_from_slice(&head[start..start + 16]);
            header_len = 16;
        } else if offset < head_len && offset.saturating_add(8) <= head_len {
            let start = offset as usize;
            let avail = (head.len() - start).min(16);
            header_buf[..avail].copy_from_slice(&head[start..start + avail]);
            let size32 =
                u32::from_be_bytes([header_buf[0], header_buf[1], header_buf[2], header_buf[3]]);
            if size32 == 1 && remaining >= 16 {
                if vfs_reads >= MAX_MP4_HEADER_VFS_READS {
                    break;
                }
                vfs_reads += 1;
                let end = offset.saturating_add(16).min(size);
                let bytes = vfs.read_range(path, offset..end).await.ok()?;
                let n = bytes.len().min(16);
                header_buf[..n].copy_from_slice(&bytes[..n]);
                header_len = n;
            } else {
                header_len = avail;
            }
        } else {
            if vfs_reads >= MAX_MP4_HEADER_VFS_READS {
                break;
            }
            vfs_reads += 1;
            let end = offset.saturating_add(16).min(size);
            let bytes = vfs.read_range(path, offset..end).await.ok()?;
            let n = bytes.len().min(16);
            header_buf[..n].copy_from_slice(&bytes[..n]);
            header_len = n;
        }

        let Some((btype, box_size)) =
            mp4::parse_top_level_box_header(&header_buf[..header_len], remaining)
        else {
            break;
        };

        if &btype == b"moov" {
            // Re-read from `moov` start only when it lies past `head` or begins deep enough inside
            // `head` that shifting the 512 KiB window reveals substantially more of `moov`.
            if offset >= 4096 && offset.saturating_add(box_size) > head_len {
                let read_len = box_size.min(HEAD_BYTES).min(remaining);
                if read_len >= 8 {
                    if let Ok(moov_slice) = vfs
                        .read_range(path, offset..offset.saturating_add(read_len))
                        .await
                    {
                        if let Some(parsed) = mp4::parse_mp4_buffer_with_dv(&moov_slice, ext) {
                            return Some(parsed);
                        }
                    }
                }
            }
            break;
        }

        let Some(next) = offset.checked_add(box_size) else {
            break;
        };
        if next <= offset || next > size {
            break;
        }
        offset = next;
    }

    None
}

fn apply_dv_config(info: &mut VideoProbeInfo, dv: Option<DolbyVisionConfig>) {
    if let Some(cfg) = dv {
        info.dv_profile = Some(cfg.dv_profile);
        info.dv_compat_id = cfg.bl_signal_compatibility_id;
    }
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

    fn dv_record(profile: u8, compat: u8, level: u8, el_present: bool) -> [u8; 24] {
        let mut rec = [0u8; 24];
        rec[0] = 1; // dv_version_major
        rec[1] = 0; // dv_version_minor
        rec[2] = (profile << 1) | ((level >> 5) & 0x01);
        rec[3] = (level << 3) | 0x04 | if el_present { 0x02 } else { 0x00 } | 0x01;
        rec[4] = compat << 4;
        rec
    }

    #[test]
    fn parses_dv_config_records_for_p5_p7_p81_p84() {
        for (profile, compat, level, el) in [
            (5, 0, 6, false),
            (7, 6, 9, true),
            (8, 1, 6, false),
            (8, 4, 6, false),
        ] {
            let rec = dv_record(profile, compat, level, el);
            let cfg = DolbyVisionConfig::parse_config_record(&rec).expect("valid 24B record");
            assert_eq!(cfg.dv_version_major, 1);
            assert_eq!(cfg.dv_version_minor, 0);
            assert_eq!(cfg.dv_profile, profile);
            assert_eq!(cfg.dv_level, level);
            assert!(cfg.rpu_present);
            assert_eq!(cfg.el_present, el);
            assert!(cfg.bl_present);
            assert_eq!(cfg.bl_signal_compatibility_id, Some(compat));
        }
        assert!(DolbyVisionConfig::parse_config_record(&[0u8; 23]).is_none());
    }

    #[test]
    fn parses_ts_dv_descriptor_optional_compat_and_validates_bl_absent_length() {
        // v1.0 descriptor with bl_present=1 and only 4 bytes (no compat byte) -> compat is None (NOT Some(0)).
        let v1_no_compat = [1u8, 0, 8 << 1, 0x05]; // profile=8, rpu=1, el=0, bl=1
        let cfg = DolbyVisionConfig::parse_ts_descriptor(&v1_no_compat).expect("valid 4B v1.0");
        assert_eq!(cfg.dv_profile, 8);
        assert!(cfg.bl_present);
        assert_eq!(cfg.bl_signal_compatibility_id, None);

        // !bl_present requires 2-byte dependency_pid (len >= 6); len 4 or 5 must be rejected.
        let el_truncated_4 = [1u8, 0, 7 << 1, 0x06]; // profile=7, rpu=1, el=1, bl=0
        assert!(DolbyVisionConfig::parse_ts_descriptor(&el_truncated_4).is_none());
        let el_truncated_5 = [1u8, 0, 7 << 1, 0x06, 0x10];
        assert!(DolbyVisionConfig::parse_ts_descriptor(&el_truncated_5).is_none());

        // !bl_present with len == 6 (dependency_pid present, compat absent) -> Some with compat=None.
        let el_no_compat = [1u8, 0, 7 << 1, 0x06, 0x10, 0x15];
        let cfg_el = DolbyVisionConfig::parse_ts_descriptor(&el_no_compat).expect("valid 6B EL");
        assert_eq!(cfg_el.dv_profile, 7);
        assert!(!cfg_el.bl_present);
        assert!(cfg_el.el_present);
        assert_eq!(cfg_el.bl_signal_compatibility_id, None);

        // !bl_present with len == 7 (dependency_pid + compat byte at index 6) -> Some(6).
        let el_with_compat = [1u8, 0, 7 << 1, 0x06, 0x10, 0x15, 6 << 4];
        let cfg_el_compat =
            DolbyVisionConfig::parse_ts_descriptor(&el_with_compat).expect("valid 7B EL");
        assert_eq!(cfg_el_compat.dv_profile, 7);
        assert_eq!(cfg_el_compat.bl_signal_compatibility_id, Some(6));
    }

    #[test]
    fn mkv_title_containing_dovi_is_not_misclassified() {
        let buf = ebml::tests::build_sample_mkv_with_title("DOVI Demo SDR Title");
        let (info, dv) = ebml::parse_ebml_with_dv(&buf, "mkv");
        assert_eq!(info.hdr, HdrFormat::Sdr);
        assert!(dv.is_none());
    }

    #[test]
    fn mkv_block_addition_mapping_parses_dv_extra_data_profiles() {
        for (profile, compat, el) in [(5, 0, false), (7, 6, true), (8, 1, false), (8, 4, false)] {
            let rec = dv_record(profile, compat, 6, el);
            let buf = ebml::tests::build_sample_dv_mkv_with_record(&rec);
            let (info, dv) = ebml::parse_ebml_with_dv(&buf, "mkv");
            assert_eq!(info.hdr, HdrFormat::DolbyVision);
            let cfg = dv.expect("expected parsed DolbyVisionConfig from BlockAddIDExtraData");
            assert_eq!(cfg.dv_profile, profile);
            assert_eq!(cfg.bl_signal_compatibility_id, Some(compat));
            assert_eq!(cfg.el_present, el);
        }
    }

    #[test]
    fn mp4_parses_all_stsd_entries_dby1_and_dv_profiles_and_rejects_fake_moov() {
        for (fourcc, profile, compat, el) in [
            (*b"dvh1", 5, 0, false),
            (*b"dvhe", 7, 6, true),
            (*b"dby1", 8, 1, false),
            (*b"hev1", 8, 4, false),
        ] {
            let rec = dv_record(profile, compat, 6, el);
            let buf = mp4::tests::build_sample_mp4_multi_stsd_dv(&fourcc, &rec);
            let (info, dv) = mp4::parse_mp4_buffer_with_dv(&buf, "mp4").expect("valid dv mp4");
            assert_eq!(info.hdr, HdrFormat::DolbyVision);
            let cfg = dv.expect("expected parsed DolbyVisionConfig from second stsd entry");
            assert_eq!(cfg.dv_profile, profile);
            assert_eq!(cfg.bl_signal_compatibility_id, Some(compat));
            assert_eq!(cfg.el_present, el);
        }

        // Random "moov" bytes at top-level or inside payload data must not trigger a false match.
        let mut fake = Vec::new();
        fake.extend_from_slice(&128u32.to_be_bytes());
        fake.extend_from_slice(b"moov");
        fake.extend_from_slice(&[0xAAu8; 32]);
        assert!(mp4::parse_mp4_buffer_with_dv(&fake, "mp4").is_none());

        let mut fake_mid_payload = vec![0x55u8; 16];
        fake_mid_payload.extend_from_slice(&128u32.to_be_bytes());
        fake_mid_payload.extend_from_slice(b"moov");
        fake_mid_payload.extend_from_slice(&[0xAAu8; 32]);
        assert!(mp4::parse_mp4_buffer_with_dv(&fake_mid_payload, "mp4").is_none());
    }

    #[test]
    fn ts_ignores_dv_marker_when_stream_kind_unresolved_and_parses_0xb0_descriptor() {
        let (head_unresolved, tail_unresolved) = ts::tests::build_ts_with_unresolved_dv_stream();
        let (info, dv) = ts::parse_mpeg_ts_with_dv(&head_unresolved, Some(&tail_unresolved), "ts")
            .expect("valid ts with PCR");
        assert_eq!(info.hdr, HdrFormat::Sdr);
        assert!(dv.is_none());

        for (profile, compat, el) in [(5, 0, false), (7, 6, true), (8, 1, false), (8, 4, false)] {
            let rec = dv_record(profile, compat, 6, el);
            let (head, tail) = ts::tests::build_ts_with_dovi_0xb0_descriptor(&rec[..5]);
            let (info, dv) = ts::parse_mpeg_ts_with_dv(&head, Some(&tail), "m2ts").expect("dv ts");
            assert_eq!(info.hdr, HdrFormat::DolbyVision);
            let cfg = dv.expect("expected parsed DolbyVisionConfig from 0xB0 descriptor");
            assert_eq!(cfg.dv_profile, profile);
            assert_eq!(cfg.bl_signal_compatibility_id, Some(compat));
            assert_eq!(cfg.el_present, el);
        }

        // MPEG-TS 0x06 private stream with multiple registration descriptors ([HEVC, DOVI] and
        // [AV01, DOVI]) must NOT let DOVI overwrite HEVC/AV01.
        for (codec_fid, expected_codec) in [(*b"HEVC", "hevc"), (*b"AV01", "av1")] {
            let rec = dv_record(8, 1, 6, false);
            let (head, tail) = ts::tests::build_ts_0x06_with_codec_then_dovi(&codec_fid, &rec[..5]);
            let (info, dv) =
                ts::parse_mpeg_ts_with_dv(&head, Some(&tail), "ts").expect("0x06 dv ts");
            assert_eq!(info.video_codec.as_deref(), Some(expected_codec));
            assert_eq!(info.hdr, HdrFormat::DolbyVision);
            let cfg = dv.expect("expected DV config on 0x06 stream");
            assert_eq!(cfg.dv_profile, 8);
            assert_eq!(cfg.bl_signal_compatibility_id, Some(1));
        }

        // v1.0 4-byte 0xB0 descriptor without compat byte must leave dv_compat_id as None.
        let v1_4b = [1u8, 0, 8 << 1, 0x05];
        let (head4, tail4) = ts::tests::build_ts_with_dovi_0xb0_descriptor(&v1_4b);
        let (mut info4, dv4) = ts::parse_mpeg_ts_with_dv(&head4, Some(&tail4), "ts").expect("ts");
        apply_dv_config(&mut info4, dv4);
        assert_eq!(info4.hdr, HdrFormat::DolbyVision);
        assert_eq!(info4.dv_profile, Some(8));
        assert_eq!(info4.dv_compat_id, None);
    }

    #[tokio::test]
    async fn probe_vfs_handles_faststart_and_trailing_mp4_with_moov_larger_than_512kib() {
        use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};

        struct CountingVfs {
            inner: fira_vfs::local::LocalVfs,
            read_calls: AtomicUsize,
            bytes_read: AtomicU64,
        }

        impl Vfs for CountingVfs {
            fn kind(&self) -> fira_types::SourceKind {
                self.inner.kind()
            }
            fn capabilities(&self) -> fira_vfs::VfsCapabilities {
                self.inner.capabilities()
            }
            fn list_dir<'life0, 'life1, 'async_trait>(
                &'life0 self,
                dir: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<
                    dyn std::future::Future<Output = Result<Vec<fira_vfs::DirEntry>>>
                        + Send
                        + 'async_trait,
                >,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                self.inner.list_dir(dir)
            }
            fn stat<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<
                    dyn std::future::Future<Output = Result<fira_vfs::FileMeta>>
                        + Send
                        + 'async_trait,
                >,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                self.inner.stat(path)
            }
            fn read_range<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
                range: std::ops::Range<u64>,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<bytes::Bytes>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                Box::pin(async move {
                    self.read_calls.fetch_add(1, Ordering::Relaxed);
                    let data = self.inner.read_range(path, range).await?;
                    self.bytes_read
                        .fetch_add(data.len() as u64, Ordering::Relaxed);
                    Ok(data)
                })
            }
            fn write_atomic<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
                data: bytes::Bytes,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                self.inner.write_atomic(path, data)
            }
            fn create_dir_all<'life0, 'life1, 'async_trait>(
                &'life0 self,
                path: &'life1 VfsPath,
            ) -> std::pin::Pin<
                Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
            >
            where
                'life0: 'async_trait,
                'life1: 'async_trait,
                Self: 'async_trait,
            {
                self.inner.create_dir_all(path)
            }
        }

        let dir =
            std::env::temp_dir().join(format!("fira_probe_large_moov_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("create temp dir");

        // 1. Faststart MP4 with moov > 512 KiB (~700 KiB stsz inside video trak) for P5 and P8.1
        for (name, fourcc, profile, compat) in [
            ("faststart_p5.mp4", *b"dvh1", 5u8, 0u8),
            ("faststart_p81.mp4", *b"hev1", 8u8, 1u8),
        ] {
            let mp4_bytes = mp4::tests::build_faststart_mp4_with_large_moov(
                &fourcc,
                &dv_record(profile, compat, 6, false),
                700 * 1024,
            );
            assert!(mp4_bytes.len() > HEAD_BYTES as usize);
            std::fs::write(dir.join(name), &mp4_bytes).expect("write faststart mp4");

            let vfs = CountingVfs {
                inner: fira_vfs::local::LocalVfs::new(&dir).expect("local vfs"),
                read_calls: AtomicUsize::new(0),
                bytes_read: AtomicU64::new(0),
            };
            let info = probe_vfs(&vfs, &VfsPath::parse(name).unwrap(), None)
                .await
                .expect("probe faststart large moov");
            assert_eq!(info.container, "mp4");
            assert_eq!(info.duration_ms, 5_400_000);
            assert_eq!(info.video_codec.as_deref(), Some("hevc"));
            assert_eq!(info.width, Some(3840));
            assert_eq!(info.height, Some(2160));
            assert_eq!(info.hdr, HdrFormat::DolbyVision);
            assert_eq!(info.dv_profile, Some(profile));
            assert_eq!(info.dv_compat_id, Some(compat));
            assert_eq!(
                vfs.read_calls.load(Ordering::Relaxed),
                1,
                "faststart large-moov probe must succeed on the single head read"
            );
            assert_eq!(vfs.bytes_read.load(Ordering::Relaxed), HEAD_BYTES);
        }

        // 2. Non-faststart MP4 with trailing moov > 512 KiB (~700 KiB) after large mdat
        let trailing_bytes = mp4::tests::build_trailing_mp4_with_large_moov(
            b"dvh1",
            &dv_record(8, 1, 6, false),
            600 * 1024,
            700 * 1024,
        );
        std::fs::write(dir.join("trailing_large_moov.mp4"), &trailing_bytes)
            .expect("write trailing mp4");
        let vfs_trailing = CountingVfs {
            inner: fira_vfs::local::LocalVfs::new(&dir).expect("local vfs"),
            read_calls: AtomicUsize::new(0),
            bytes_read: AtomicU64::new(0),
        };
        let trailing_info = probe_vfs(
            &vfs_trailing,
            &VfsPath::parse("trailing_large_moov.mp4").unwrap(),
            None,
        )
        .await
        .expect("probe trailing large moov");
        assert_eq!(trailing_info.duration_ms, 5_400_000);
        assert_eq!(trailing_info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(trailing_info.width, Some(3840));
        assert_eq!(trailing_info.height, Some(2160));
        assert_eq!(trailing_info.hdr, HdrFormat::DolbyVision);
        assert_eq!(trailing_info.dv_profile, Some(8));
        assert_eq!(trailing_info.dv_compat_id, Some(1));
        assert!(
            vfs_trailing.read_calls.load(Ordering::Relaxed) <= 3,
            "trailing large moov should be located via bounded header walk without read amplification"
        );
        assert!(
            vfs_trailing.bytes_read.load(Ordering::Relaxed) <= HEAD_BYTES * 2 + 64,
            "trailing large moov bytes_read exceeded bound: {}",
            vfs_trailing.bytes_read.load(Ordering::Relaxed)
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn probe_vfs_extracts_dv_profile_and_compat_for_mp4_mkv_and_ts() {
        let dir = std::env::temp_dir().join(format!("fira_probe_dv_vfs_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("create temp dir");
        let vfs = fira_vfs::local::LocalVfs::new(&dir).expect("local vfs");

        // 1. MP4 dvcC P5 (profile=5, compat=0)
        let mp4_bytes =
            mp4::tests::build_sample_mp4_multi_stsd_dv(b"dvh1", &dv_record(5, 0, 6, false));
        std::fs::write(dir.join("p5.mp4"), &mp4_bytes).expect("write p5.mp4");
        let mp4_info = probe_vfs(&vfs, &VfsPath::parse("p5.mp4").unwrap(), None)
            .await
            .expect("probe p5.mp4");
        assert_eq!(mp4_info.hdr, HdrFormat::DolbyVision);
        assert_eq!(mp4_info.dv_profile, Some(5));
        assert_eq!(mp4_info.dv_compat_id, Some(0));

        // 2. MKV dvvC P8.1 (profile=8, compat=1)
        let mkv_bytes = ebml::tests::build_sample_dv_mkv_with_record(&dv_record(8, 1, 6, false));
        std::fs::write(dir.join("p81.mkv"), &mkv_bytes).expect("write p81.mkv");
        let mkv_info = probe_vfs(&vfs, &VfsPath::parse("p81.mkv").unwrap(), None)
            .await
            .expect("probe p81.mkv");
        assert_eq!(mkv_info.hdr, HdrFormat::DolbyVision);
        assert_eq!(mkv_info.dv_profile, Some(8));
        assert_eq!(mkv_info.dv_compat_id, Some(1));

        // 3. MPEG-TS DOVI P7 (profile=7, compat=6)
        let p7_rec = dv_record(7, 6, 9, true);
        let (ts_head, ts_tail) = ts::tests::build_ts_with_dovi_0xb0_descriptor(&p7_rec[..5]);
        let mut ts_bytes = ts_head;
        ts_bytes.extend_from_slice(&ts_tail);
        std::fs::write(dir.join("p7.ts"), &ts_bytes).expect("write p7.ts");
        let ts_info = probe_vfs(&vfs, &VfsPath::parse("p7.ts").unwrap(), None)
            .await
            .expect("probe p7.ts");
        assert_eq!(ts_info.hdr, HdrFormat::DolbyVision);
        assert_eq!(ts_info.dv_profile, Some(7));
        assert_eq!(ts_info.dv_compat_id, Some(6));

        // 4. Non-DV HDR10 MKV keeps dv_profile/dv_compat_id empty
        let hdr10_bytes = ebml::tests::build_sample_mkv();
        std::fs::write(dir.join("hdr10.mkv"), &hdr10_bytes).expect("write hdr10.mkv");
        let hdr10_info = probe_vfs(&vfs, &VfsPath::parse("hdr10.mkv").unwrap(), None)
            .await
            .expect("probe hdr10.mkv");
        assert_eq!(hdr10_info.hdr, HdrFormat::Hdr10);
        assert_eq!(hdr10_info.dv_profile, None);
        assert_eq!(hdr10_info.dv_compat_id, None);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn probe_vfs_validates_bundled_dovi_p5_color_card_asset() {
        let asset_path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../app/assets/diagnostics/dovi_p5_color_card.mp4");
        let meta = std::fs::metadata(&asset_path)
            .expect("bundled app/assets/diagnostics/dovi_p5_color_card.mp4 must exist");
        assert!(
            meta.len() > 0 && meta.len() <= 50 * 1024,
            "bundled P5 color card size {} must be <= 50 KiB",
            meta.len()
        );
        let parent = asset_path.parent().expect("asset parent dir");
        let file_name = asset_path
            .file_name()
            .and_then(|s| s.to_str())
            .expect("asset file name");
        let vfs = fira_vfs::local::LocalVfs::new(parent).expect("local vfs");
        let info = probe_vfs(&vfs, &VfsPath::parse(file_name).unwrap(), Some(meta.len()))
            .await
            .expect("probe bundled dovi_p5_color_card.mp4");
        assert_eq!(info.container, "mp4");
        assert_eq!(info.hdr, HdrFormat::DolbyVision);
        assert_eq!(info.dv_profile, Some(5));
        assert_eq!(info.dv_compat_id, Some(0));
        assert_eq!(info.video_codec.as_deref(), Some("hevc"));
        assert_eq!(info.width, Some(1280));
        assert_eq!(info.height, Some(720));
        assert_eq!(info.duration_ms, 2000);
    }
}
