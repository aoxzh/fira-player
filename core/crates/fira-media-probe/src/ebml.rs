// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Matroska / WebM（EBML）容器解析器。
//!
//! 优先使用开源 `matroska-demuxer`（Zlib/MIT/Apache-2.0）完整解析 `Info`、`Tracks`、
//! `Colour`（BT.2020 / PQ HDR10 / HLG / MasteringMetadata）与 `Chapters`，并补充扫描
//! Matroska v4 Dolby Vision `BlockAdditionMapping`（`dvcC` / `dvvC`）。
//! 当网络分片截断或文件缺少非关键必填字段导致严格解封装失败时，优雅回退至容错头部扫描器。

use crate::{normalize_codec_name, promote_primary_video, DolbyVisionConfig};
use fira_types::{ChapterMark, HdrFormat, MediaStreamInfo, StreamKind, VideoProbeInfo};
use matroska_demuxer::{MatroskaFile, TrackType, TransferCharacteristics};
use std::io::Cursor;

const ID_SEGMENT: u32 = 0x1853_8067;
const ID_INFO: u32 = 0x1549_A966;
const ID_TIMESTAMP_SCALE: u32 = 0x002A_D7B1;
const ID_DURATION: u32 = 0x4489;
const ID_TRACKS: u32 = 0x1654_AE6B;
const ID_TRACK_ENTRY: u32 = 0xAE;
const ID_TRACK_NUMBER: u32 = 0xD7;
const ID_TRACK_TYPE: u32 = 0x83;
const ID_FLAG_DEFAULT: u32 = 0x88;
const ID_FLAG_FORCED: u32 = 0x55AA;
const ID_CODEC_ID: u32 = 0x86;
const ID_LANGUAGE: u32 = 0x0022_B59C;
const ID_LANGUAGE_BCP47: u32 = 0x0022_B59D;
const ID_NAME: u32 = 0x536E;
const ID_VIDEO: u32 = 0xE0;
const ID_PIXEL_WIDTH: u32 = 0xB0;
const ID_PIXEL_HEIGHT: u32 = 0xBA;
const ID_COLOUR: u32 = 0x55B0;
const ID_TRANSFER_CHARACTERISTICS: u32 = 0x55BA;
const ID_AUDIO: u32 = 0xE1;
const ID_CHANNELS: u32 = 0x9F;
const ID_BLOCK_ADDITION_MAPPING: u32 = 0x41E4;
const ID_BLOCK_ADD_ID_TYPE: u32 = 0x41E7;
const ID_BLOCK_ADD_ID_EXTRA_DATA: u32 = 0x41ED;
const ID_CHAPTERS: u32 = 0x1043_A770;
const ID_EDITION_ENTRY: u32 = 0x45B9;
const ID_CHAPTER_ATOM: u32 = 0xB6;
const ID_CHAPTER_TIME_START: u32 = 0x91;
const ID_CHAPTER_TIME_END: u32 = 0x92;
const ID_CHAPTER_DISPLAY: u32 = 0x80;
const ID_CHAP_STRING: u32 = 0x85;
const ID_CLUSTER: u32 = 0x1F43_B675;

/// Dolby Vision `BlockAddIDType` 魔数（`dvcC` / `dvvC` / `dvwC`）。
const DVCC_ID: u64 = 0x6476_6343;
const DVVC_ID: u64 = 0x6476_7643;
const DVWC_ID: u64 = 0x6476_7743;

/// 从文件头部字节切片解析 Matroska / WebM 信息。
pub fn parse_ebml(buf: &[u8], ext_hint: &str) -> VideoProbeInfo {
    parse_ebml_with_dv(buf, ext_hint).0
}

/// 从文件头部字节切片解析 Matroska / WebM 信息及可选的 Dolby Vision 配置记录。
pub fn parse_ebml_with_dv(
    buf: &[u8],
    ext_hint: &str,
) -> (VideoProbeInfo, Option<DolbyVisionConfig>) {
    let (has_dv, dv_config) = parse_header_dolby_vision(buf);

    if let Some(mut info) = parse_with_matroska_demuxer(buf, ext_hint) {
        if has_dv && info.streams.iter().any(|s| s.kind == StreamKind::Video) {
            info.hdr = HdrFormat::DolbyVision;
        }
        return (info, dv_config);
    }

    let mut info = parse_ebml_tolerant(buf, ext_hint);
    if has_dv && info.streams.iter().any(|s| s.kind == StreamKind::Video) {
        info.hdr = HdrFormat::DolbyVision;
    }
    (info, dv_config)
}

fn parse_with_matroska_demuxer(buf: &[u8], ext_hint: &str) -> Option<VideoProbeInfo> {
    let mkv = MatroskaFile::open(Cursor::new(buf)).ok()?;

    let doc_type = mkv.ebml_header().doc_type().trim_end_matches('\0');
    let container = if ext_hint == "webm" || doc_type == "webm" {
        "webm".to_string()
    } else {
        "mkv".to_string()
    };

    let mut info = VideoProbeInfo {
        container,
        ..Default::default()
    };

    let ts_scale = mkv.info().timestamp_scale().get() as f64;
    if let Some(d) = mkv.info().duration() {
        let ns = d * ts_scale;
        if ns.is_finite() && ns > 0.0 {
            info.duration_ms = (ns / 1_000_000.0).round() as u64;
        }
    }

    for track in mkv.tracks() {
        let kind = match track.track_type() {
            TrackType::Video => StreamKind::Video,
            TrackType::Audio => StreamKind::Audio,
            TrackType::Subtitle => StreamKind::Subtitle,
            _ => continue,
        };

        let codec = normalize_codec_name(track.codec_id().trim_end_matches('\0'));
        let language = track
            .language_bcp47()
            .or_else(|| track.language())
            .map(|s| s.trim_end_matches('\0').trim())
            .filter(|s| !s.is_empty() && *s != "und")
            .map(ToString::to_string);
        let title = track
            .name()
            .map(|s| s.trim_end_matches('\0').trim())
            .filter(|s| !s.is_empty())
            .map(ToString::to_string);

        let (width, height, track_hdr) = if let Some(video) = track.video() {
            let w = u32::try_from(video.pixel_width().get()).ok();
            let h = u32::try_from(video.pixel_height().get()).ok();
            let mut hdr = HdrFormat::Sdr;
            if let Some(colour) = video.colour() {
                match colour.transfer_characteristics() {
                    Some(TransferCharacteristics::Bt2100) => hdr = HdrFormat::Hdr10,
                    Some(TransferCharacteristics::Hlg) => hdr = HdrFormat::Hlg,
                    _ => {}
                }
            }
            (w, h, hdr)
        } else {
            (None, None, HdrFormat::Sdr)
        };

        let channels = track
            .audio()
            .and_then(|a| u16::try_from(a.channels().get()).ok());

        let stream = MediaStreamInfo {
            index: i32::try_from(track.track_number().get()).unwrap_or(0),
            kind,
            codec,
            language,
            title,
            width,
            height,
            channels,
            is_default: track.flag_default(),
            is_forced: track.flag_forced(),
            is_external: false,
            external_path: None,
        };

        if kind == StreamKind::Video {
            promote_primary_video(&mut info, &stream);
            if track_hdr != HdrFormat::Sdr && info.hdr == HdrFormat::Sdr {
                info.hdr = track_hdr;
            }
        }
        info.streams.push(stream);
    }

    if let Some(editions) = mkv.chapters() {
        if let Some(edition) = editions.first() {
            for atom in edition.chapter_atoms() {
                let title = atom
                    .displays()
                    .first()
                    .map(|d| d.string().trim_end_matches('\0').trim().to_string())
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| format!("Chapter {}", info.chapters.len() + 1));
                let start_ms = atom.time_start() / 1_000_000;
                let end_ms = atom.time_end().map(|ns| ns / 1_000_000);
                info.chapters.push(ChapterMark {
                    title,
                    start_ms,
                    end_ms,
                });
            }
        }
    }

    (!info.streams.is_empty() || info.duration_ms > 0).then_some(info)
}

/// 结构化扫描 EBML `Segment -> Tracks -> TrackEntry`，仅识别视频轨的 DV 编码 ID 或
/// `BlockAdditionMapping`（`dvcC`/`dvvC`/`dvwC`），避免标题/标签中的 `"DOVI"` 字符串误报。
fn parse_header_dolby_vision(buf: &[u8]) -> (bool, Option<DolbyVisionConfig>) {
    let mut pos = 0usize;
    while let Some((id, size, body_start)) = read_element(buf, pos) {
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_SEGMENT {
            let mut seg_pos = body_start;
            while seg_pos < body_end {
                let Some((sid, ssize, sbody_start)) = read_element(buf, seg_pos) else {
                    break;
                };
                if sid == ID_CLUSTER {
                    break;
                }
                let sbody_end = sbody_start.saturating_add(ssize).min(body_end);
                if sid == ID_TRACKS {
                    return scan_tracks_for_dv(&buf[sbody_start..sbody_end]);
                }
                if sbody_end <= seg_pos {
                    break;
                }
                seg_pos = sbody_end;
            }
            break;
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    (false, None)
}

fn scan_tracks_for_dv(buf: &[u8]) -> (bool, Option<DolbyVisionConfig>) {
    let mut pos = 0usize;
    let mut has_dv = false;
    let mut dv_cfg = None;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_TRACK_ENTRY {
            let (entry_dv, entry_cfg) = scan_track_entry_for_dv(&buf[body_start..body_end]);
            if entry_dv {
                has_dv = true;
                if dv_cfg.is_none() {
                    dv_cfg = entry_cfg;
                }
            }
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    (has_dv, dv_cfg)
}

fn scan_track_entry_for_dv(buf: &[u8]) -> (bool, Option<DolbyVisionConfig>) {
    let mut pos = 0usize;
    let mut is_video = false;
    let mut has_dv = false;
    let mut dv_cfg = None;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_TRACK_TYPE => {
                is_video = read_uint(payload) == Some(1);
            }
            ID_CODEC_ID => {
                if let Ok(s) = std::str::from_utf8(payload) {
                    if is_dv_codec_id(s.trim_end_matches('\0')) {
                        has_dv = true;
                    }
                }
            }
            ID_BLOCK_ADDITION_MAPPING => {
                if let Some(cfg_opt) = parse_block_addition_dv(payload) {
                    has_dv = true;
                    if dv_cfg.is_none() {
                        dv_cfg = cfg_opt;
                    }
                }
            }
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    if is_video {
        (has_dv, dv_cfg)
    } else {
        (false, None)
    }
}

fn is_dv_codec_id(raw: &str) -> bool {
    let lower = raw.trim().to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "dvh1" | "dvhe" | "dby1" | "dva1" | "dvav" | "dav1"
    ) || lower.contains("/dvh1")
        || lower.contains("/dvhe")
        || lower.contains("/dby1")
        || lower.contains("/dav1")
}

/// 容错 EBML 头部扫描器：在网络分片截断或非严格 MKV 文件上兜底解析 Info / Tracks / Chapters。
fn parse_ebml_tolerant(buf: &[u8], ext_hint: &str) -> VideoProbeInfo {
    let mut info = VideoProbeInfo {
        container: if ext_hint == "webm" {
            "webm".to_string()
        } else {
            "mkv".to_string()
        },
        ..Default::default()
    };

    let mut pos = 0usize;
    let mut timestamp_scale: u64 = 1_000_000;
    let mut raw_duration: Option<f64> = None;

    while let Some((id, size, body_start)) = read_element(buf, pos) {
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_SEGMENT {
            parse_segment(
                buf,
                body_start,
                body_end,
                &mut timestamp_scale,
                &mut raw_duration,
                &mut info,
            );
            break;
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }

    if let Some(d) = raw_duration {
        let ns = d * (timestamp_scale as f64);
        if ns.is_finite() && ns > 0.0 {
            info.duration_ms = (ns / 1_000_000.0).round() as u64;
        }
    }

    info
}

fn parse_segment(
    buf: &[u8],
    start: usize,
    end: usize,
    timestamp_scale: &mut u64,
    raw_duration: &mut Option<f64>,
    info: &mut VideoProbeInfo,
) {
    let mut pos = start;
    while pos < end {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        if id == ID_CLUSTER {
            break;
        }
        let body_end = body_start.saturating_add(size).min(end);
        match id {
            ID_INFO => parse_info(&buf[body_start..body_end], timestamp_scale, raw_duration),
            ID_TRACKS => parse_tracks(&buf[body_start..body_end], info),
            ID_CHAPTERS => parse_chapters(&buf[body_start..body_end], &mut info.chapters),
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_info(buf: &[u8], timestamp_scale: &mut u64, raw_duration: &mut Option<f64>) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_TIMESTAMP_SCALE => {
                if let Some(v) = read_uint(payload) {
                    if v > 0 {
                        *timestamp_scale = v;
                    }
                }
            }
            ID_DURATION => {
                *raw_duration = read_float(payload);
            }
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_tracks(buf: &[u8], info: &mut VideoProbeInfo) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_TRACK_ENTRY {
            if let Some((stream, hdr)) = parse_track_entry(&buf[body_start..body_end]) {
                if stream.kind == StreamKind::Video {
                    promote_primary_video(info, &stream);
                    if hdr == HdrFormat::DolbyVision
                        || (hdr != HdrFormat::Sdr && info.hdr == HdrFormat::Sdr)
                    {
                        info.hdr = hdr;
                    }
                }
                info.streams.push(stream);
            }
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_track_entry(buf: &[u8]) -> Option<(MediaStreamInfo, HdrFormat)> {
    let mut pos = 0;
    let mut index: i32 = 0;
    let mut kind: Option<StreamKind> = None;
    let mut codec = String::new();
    let mut language: Option<String> = None;
    let mut title: Option<String> = None;
    let mut width: Option<u32> = None;
    let mut height: Option<u32> = None;
    let mut channels: Option<u16> = None;
    let mut is_default = true;
    let mut is_forced = false;
    let mut hdr = HdrFormat::Sdr;

    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_TRACK_NUMBER => {
                if let Some(n) = read_uint(payload) {
                    index = n as i32;
                }
            }
            ID_TRACK_TYPE => {
                kind = match read_uint(payload) {
                    Some(1) => Some(StreamKind::Video),
                    Some(2) => Some(StreamKind::Audio),
                    Some(17) => Some(StreamKind::Subtitle),
                    _ => None,
                };
            }
            ID_FLAG_DEFAULT => {
                if let Some(v) = read_uint(payload) {
                    is_default = v != 0;
                }
            }
            ID_FLAG_FORCED => {
                if let Some(v) = read_uint(payload) {
                    is_forced = v != 0;
                }
            }
            ID_CODEC_ID => {
                if let Ok(s) = std::str::from_utf8(payload) {
                    let trimmed = s.trim_end_matches('\0');
                    if is_dv_codec_id(trimmed) {
                        hdr = HdrFormat::DolbyVision;
                    }
                    codec = normalize_codec_name(trimmed);
                }
            }
            ID_LANGUAGE_BCP47 | ID_LANGUAGE => {
                if language.is_none() || id == ID_LANGUAGE_BCP47 {
                    if let Ok(s) = std::str::from_utf8(payload) {
                        let s = s.trim_end_matches('\0').trim();
                        if !s.is_empty() && s != "und" {
                            language = Some(s.to_string());
                        }
                    }
                }
            }
            ID_NAME => {
                if let Ok(s) = std::str::from_utf8(payload) {
                    let s = s.trim_end_matches('\0').trim();
                    if !s.is_empty() {
                        title = Some(s.to_string());
                    }
                }
            }
            ID_VIDEO => parse_video_block(payload, &mut width, &mut height, &mut hdr),
            ID_AUDIO => parse_audio_block(payload, &mut channels),
            ID_BLOCK_ADDITION_MAPPING if parse_block_addition_dv(payload).is_some() => {
                hdr = HdrFormat::DolbyVision;
            }
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }

    let kind = kind?;
    Some((
        MediaStreamInfo {
            index,
            kind,
            codec,
            language,
            title,
            width,
            height,
            channels,
            is_default,
            is_forced,
            is_external: false,
            external_path: None,
        },
        hdr,
    ))
}

fn parse_block_addition_dv(buf: &[u8]) -> Option<Option<DolbyVisionConfig>> {
    let mut pos = 0;
    let mut is_dv = false;
    let mut extra_data: Option<&[u8]> = None;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_BLOCK_ADD_ID_TYPE => {
                if let Some(val) = read_uint(payload) {
                    if val == DVCC_ID || val == DVVC_ID || val == DVWC_ID {
                        is_dv = true;
                    }
                }
            }
            ID_BLOCK_ADD_ID_EXTRA_DATA => {
                extra_data = Some(payload);
            }
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    if is_dv {
        Some(extra_data.and_then(DolbyVisionConfig::parse_config_record))
    } else {
        None
    }
}

fn parse_video_block(
    buf: &[u8],
    width: &mut Option<u32>,
    height: &mut Option<u32>,
    hdr: &mut HdrFormat,
) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_PIXEL_WIDTH => *width = read_uint(payload).and_then(|v| u32::try_from(v).ok()),
            ID_PIXEL_HEIGHT => *height = read_uint(payload).and_then(|v| u32::try_from(v).ok()),
            ID_COLOUR => parse_colour_block(payload, hdr),
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_colour_block(buf: &[u8], hdr: &mut HdrFormat) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        if id == ID_TRANSFER_CHARACTERISTICS && *hdr != HdrFormat::DolbyVision {
            match read_uint(payload) {
                Some(16) => *hdr = HdrFormat::Hdr10,
                Some(18) => *hdr = HdrFormat::Hlg,
                _ => {}
            }
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_audio_block(buf: &[u8], channels: &mut Option<u16>) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_CHANNELS {
            *channels = read_uint(&buf[body_start..body_end]).and_then(|v| u16::try_from(v).ok());
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_chapters(buf: &[u8], out: &mut Vec<ChapterMark>) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_EDITION_ENTRY {
            parse_edition_entry(&buf[body_start..body_end], out);
            break;
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_edition_entry(buf: &[u8], out: &mut Vec<ChapterMark>) {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_CHAPTER_ATOM {
            if let Some(mark) = parse_chapter_atom(&buf[body_start..body_end], out.len() + 1) {
                out.push(mark);
            }
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
}

fn parse_chapter_atom(buf: &[u8], fallback_idx: usize) -> Option<ChapterMark> {
    let mut pos = 0;
    let mut start_ns: Option<u64> = None;
    let mut end_ns: Option<u64> = None;
    let mut title: Option<String> = None;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        let payload = &buf[body_start..body_end];
        match id {
            ID_CHAPTER_TIME_START => start_ns = read_uint(payload),
            ID_CHAPTER_TIME_END => end_ns = read_uint(payload),
            ID_CHAPTER_DISPLAY if title.is_none() => {
                title = parse_chapter_display(payload);
            }
            _ => {}
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    Some(ChapterMark {
        title: title.unwrap_or_else(|| format!("Chapter {fallback_idx}")),
        start_ms: start_ns? / 1_000_000,
        end_ms: end_ns.map(|ns| ns / 1_000_000),
    })
}

fn parse_chapter_display(buf: &[u8]) -> Option<String> {
    let mut pos = 0;
    while pos < buf.len() {
        let Some((id, size, body_start)) = read_element(buf, pos) else {
            break;
        };
        let body_end = body_start.saturating_add(size).min(buf.len());
        if id == ID_CHAP_STRING {
            if let Ok(s) = std::str::from_utf8(&buf[body_start..body_end]) {
                let trimmed = s.trim_end_matches('\0').trim();
                if !trimmed.is_empty() {
                    return Some(trimmed.to_string());
                }
            }
        }
        if body_end <= pos {
            break;
        }
        pos = body_end;
    }
    None
}

fn read_element(buf: &[u8], pos: usize) -> Option<(u32, usize, usize)> {
    let (id, id_len) = read_vint_id(buf.get(pos..)?)?;
    let size_pos = pos + id_len;
    let (size_opt, size_len) = read_vint_size(buf.get(size_pos..)?)?;
    let body_start = size_pos + size_len;
    let size = match size_opt {
        Some(s) => usize::try_from(s).unwrap_or(buf.len().saturating_sub(body_start)),
        None => buf.len().saturating_sub(body_start),
    };
    Some((id, size, body_start))
}

fn read_vint_id(slice: &[u8]) -> Option<(u32, usize)> {
    let first = *slice.first()?;
    if first == 0 {
        return None;
    }
    let len = (first.leading_zeros() as usize) + 1;
    if len > 4 || slice.len() < len {
        return None;
    }
    let mut val = 0u32;
    for &b in &slice[..len] {
        val = (val << 8) | u32::from(b);
    }
    Some((val, len))
}

fn read_vint_size(slice: &[u8]) -> Option<(Option<u64>, usize)> {
    let first = *slice.first()?;
    if first == 0 {
        return None;
    }
    let len = (first.leading_zeros() as usize) + 1;
    if len > 8 || slice.len() < len {
        return None;
    }
    let mask = (1u8 << (8 - len)).wrapping_sub(1);
    let mut val = u64::from(first & mask);
    let mut all_ones = (first & mask) == mask;
    for &b in &slice[1..len] {
        val = (val << 8) | u64::from(b);
        if b != 0xFF {
            all_ones = false;
        }
    }
    Some((if all_ones { None } else { Some(val) }, len))
}

fn read_uint(payload: &[u8]) -> Option<u64> {
    if payload.is_empty() || payload.len() > 8 {
        return None;
    }
    let mut v = 0u64;
    for &b in payload {
        v = (v << 8) | u64::from(b);
    }
    Some(v)
}

fn read_float(payload: &[u8]) -> Option<f64> {
    match payload.len() {
        4 => Some(f64::from(f32::from_be_bytes([
            payload[0], payload[1], payload[2], payload[3],
        ]))),
        8 => Some(f64::from_be_bytes([
            payload[0], payload[1], payload[2], payload[3], payload[4], payload[5], payload[6],
            payload[7],
        ])),
        _ => None,
    }
}

#[cfg(test)]
pub(crate) mod tests {
    fn elem(id: &[u8], body: &[u8]) -> Vec<u8> {
        let mut out = Vec::from(id);
        let len = body.len();
        if len < 127 {
            out.push(0x80 | (len as u8));
        } else {
            out.push(0x40 | ((len >> 8) as u8));
            out.push((len & 0xFF) as u8);
        }
        out.extend_from_slice(body);
        out
    }

    fn standard_ebml_header() -> Vec<u8> {
        let mut hdr_body = Vec::new();
        hdr_body.extend(elem(&[0x42, 0x82], b"matroska"));
        hdr_body.extend(elem(&[0x42, 0x87], &[4]));
        hdr_body.extend(elem(&[0x42, 0x85], &[2]));
        elem(&[0x1A, 0x45, 0xDF, 0xA3], &hdr_body)
    }

    pub(crate) fn build_sample_mkv() -> Vec<u8> {
        let ebml_hdr = standard_ebml_header();

        let mut info_body = Vec::new();
        info_body.extend(elem(&[0x2A, 0xD7, 0xB1], &1_000_000u32.to_be_bytes()));
        info_body.extend(elem(&[0x44, 0x89], &120_000.0f64.to_be_bytes()));
        info_body.extend(elem(&[0x4D, 0x80], b"FiraTestMuxer"));
        info_body.extend(elem(&[0x57, 0x41], b"FiraTestWriter"));
        let info = elem(&[0x15, 0x49, 0xA9, 0x66], &info_body);

        let colour = elem(&[0x55, 0xB0], &elem(&[0x55, 0xBA], &[16]));
        let mut video_block = Vec::new();
        video_block.extend(elem(&[0xB0], &3840u16.to_be_bytes()));
        video_block.extend(elem(&[0xBA], &2160u16.to_be_bytes()));
        video_block.extend(colour);

        let mut t1 = Vec::new();
        t1.extend(elem(&[0xD7], &[1]));
        t1.extend(elem(&[0x73, 0xC5], &[101]));
        t1.extend(elem(&[0x83], &[1]));
        t1.extend(elem(&[0x86], b"V_MPEGH/ISO/HEVC"));
        t1.extend(elem(&[0xE0], &video_block));

        let mut t2 = Vec::new();
        t2.extend(elem(&[0xD7], &[2]));
        t2.extend(elem(&[0x73, 0xC5], &[102]));
        t2.extend(elem(&[0x83], &[2]));
        t2.extend(elem(&[0x86], b"A_FLAC"));
        t2.extend(elem(&[0x22, 0xB5, 0x9C], b"jpn"));
        t2.extend(elem(&[0xE1], &elem(&[0x9F], &[2])));

        let mut t3 = Vec::new();
        t3.extend(elem(&[0xD7], &[3]));
        t3.extend(elem(&[0x73, 0xC5], &[103]));
        t3.extend(elem(&[0x83], &[17]));
        t3.extend(elem(&[0x86], b"S_TEXT/ASS"));
        t3.extend(elem(&[0x22, 0xB5, 0x9C], b"chi"));
        t3.extend(elem(&[0x53, 0x6E], "简体特效字幕".as_bytes()));

        let mut tracks_body = Vec::new();
        tracks_body.extend(elem(&[0xAE], &t1));
        tracks_body.extend(elem(&[0xAE], &t2));
        tracks_body.extend(elem(&[0xAE], &t3));
        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &tracks_body);

        // Chapters: Opening (0s) + Episode (90s)
        let mut ch1 = Vec::new();
        ch1.extend(elem(&[0x73, 0xC4], &[1]));
        ch1.extend(elem(&[0x91], &0u64.to_be_bytes()));
        ch1.extend(elem(&[0x92], &(90_000_000_000u64).to_be_bytes()));
        ch1.extend(elem(&[0x80], &elem(&[0x85], b"Opening")));

        let mut ch2 = Vec::new();
        ch2.extend(elem(&[0x73, 0xC4], &[2]));
        ch2.extend(elem(&[0x91], &(90_000_000_000u64).to_be_bytes()));
        ch2.extend(elem(&[0x80], &elem(&[0x85], b"Episode")));

        let mut ed_body = Vec::new();
        ed_body.extend(elem(&[0xB6], &ch1));
        ed_body.extend(elem(&[0xB6], &ch2));
        let chapters = elem(&[0x10, 0x43, 0xA7, 0x70], &elem(&[0x45, 0xB9], &ed_body));

        let mut seg_body = Vec::new();
        seg_body.extend(info);
        seg_body.extend(tracks);
        seg_body.extend(chapters);
        let seg = elem(&[0x18, 0x53, 0x80, 0x67], &seg_body);

        let mut out = ebml_hdr;
        out.extend(seg);
        out
    }

    pub(crate) fn build_sample_dv_mkv() -> Vec<u8> {
        let ebml_hdr = standard_ebml_header();

        let mut info_body = Vec::new();
        info_body.extend(elem(&[0x2A, 0xD7, 0xB1], &1_000_000u32.to_be_bytes()));
        info_body.extend(elem(&[0x44, 0x89], &60_000.0f64.to_be_bytes()));
        info_body.extend(elem(&[0x4D, 0x80], b"mkvmerge"));
        info_body.extend(elem(&[0x57, 0x41], b"libebml"));
        let info = elem(&[0x15, 0x49, 0xA9, 0x66], &info_body);

        let mut video_block = Vec::new();
        video_block.extend(elem(&[0xB0], &3840u16.to_be_bytes()));
        video_block.extend(elem(&[0xBA], &2160u16.to_be_bytes()));

        let bam = elem(&[0x41, 0xE4], &elem(&[0x41, 0xE7], b"dvvC"));
        let mut t1 = Vec::new();
        t1.extend(elem(&[0xD7], &[1]));
        t1.extend(elem(&[0x73, 0xC5], &[201]));
        t1.extend(elem(&[0x83], &[1]));
        t1.extend(elem(&[0x86], b"V_MPEGH/ISO/HEVC"));
        t1.extend(elem(&[0xE0], &video_block));
        t1.extend(bam);

        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &elem(&[0xAE], &t1));
        let mut seg_body = Vec::new();
        seg_body.extend(info);
        seg_body.extend(tracks);

        let mut out = ebml_hdr;
        out.extend(elem(&[0x18, 0x53, 0x80, 0x67], &seg_body));
        out
    }

    pub(crate) fn build_sample_mkv_with_title(title: &str) -> Vec<u8> {
        let ebml_hdr = standard_ebml_header();

        let mut info_body = Vec::new();
        info_body.extend(elem(&[0x2A, 0xD7, 0xB1], &1_000_000u32.to_be_bytes()));
        info_body.extend(elem(&[0x44, 0x89], &60_000.0f64.to_be_bytes()));
        info_body.extend(elem(&[0x7B, 0xA9], title.as_bytes()));
        let info = elem(&[0x15, 0x49, 0xA9, 0x66], &info_body);

        let mut video_block = Vec::new();
        video_block.extend(elem(&[0xB0], &1920u16.to_be_bytes()));
        video_block.extend(elem(&[0xBA], &1080u16.to_be_bytes()));

        let mut t1 = Vec::new();
        t1.extend(elem(&[0xD7], &[1]));
        t1.extend(elem(&[0x73, 0xC5], &301u16.to_be_bytes()));
        t1.extend(elem(&[0x83], &[1]));
        t1.extend(elem(&[0x86], b"V_MPEGH/ISO/HEVC"));
        t1.extend(elem(&[0x53, 0x6E], title.as_bytes()));
        t1.extend(elem(&[0xE0], &video_block));

        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &elem(&[0xAE], &t1));
        let mut seg_body = Vec::new();
        seg_body.extend(info);
        seg_body.extend(tracks);

        let mut out = ebml_hdr;
        out.extend(elem(&[0x18, 0x53, 0x80, 0x67], &seg_body));
        out
    }

    pub(crate) fn build_sample_dv_mkv_with_record(record: &[u8; 24]) -> Vec<u8> {
        let ebml_hdr = standard_ebml_header();

        let mut info_body = Vec::new();
        info_body.extend(elem(&[0x2A, 0xD7, 0xB1], &1_000_000u32.to_be_bytes()));
        info_body.extend(elem(&[0x44, 0x89], &60_000.0f64.to_be_bytes()));
        let info = elem(&[0x15, 0x49, 0xA9, 0x66], &info_body);

        let mut video_block = Vec::new();
        video_block.extend(elem(&[0xB0], &3840u16.to_be_bytes()));
        video_block.extend(elem(&[0xBA], &2160u16.to_be_bytes()));

        let mut bam_body = Vec::new();
        bam_body.extend(elem(&[0x41, 0xE7], b"dvvC"));
        bam_body.extend(elem(&[0x41, 0xED], record));
        let bam = elem(&[0x41, 0xE4], &bam_body);

        let mut t1 = Vec::new();
        t1.extend(elem(&[0xD7], &[1]));
        t1.extend(elem(&[0x73, 0xC5], &401u16.to_be_bytes()));
        t1.extend(elem(&[0x83], &[1]));
        t1.extend(elem(&[0x86], b"V_MPEGH/ISO/HEVC"));
        t1.extend(elem(&[0xE0], &video_block));
        t1.extend(bam);

        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &elem(&[0xAE], &t1));
        let mut seg_body = Vec::new();
        seg_body.extend(info);
        seg_body.extend(tracks);

        let mut out = ebml_hdr;
        out.extend(elem(&[0x18, 0x53, 0x80, 0x67], &seg_body));
        out
    }
}
