// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! MP4 / M4V / MOV（ISO BMFF）容器解析器。
//!
//! 结合 Mozilla 官方开源 **`mp4parse`（MPL-2.0）** 与 ISO BMFF `colr`（`nclx` PQ=16 / HLG=18）/
//! `dvcC`/`dvvC`/`dvh1`/`dvhe`（Dolby Vision）/ `hvc1`/`hev1`（HEVC）深度检查，
//! 完整覆盖 4K HEVC / AV1 / VP9 / H.264、HDR10 / HLG / 杜比视界与尾部 `moov` 定位。

use crate::{normalize_codec_name, promote_primary_video, DolbyVisionConfig};
use fira_types::{HdrFormat, MediaStreamInfo, StreamKind, VideoProbeInfo};
use mp4parse::{CodecType, SampleEntry, TrackType};
use std::io::Cursor;

/// 在字节切片（文件头或尾）中解析 ISO BMFF / MP4 媒体信息。
pub fn parse_mp4_buffer(buf: &[u8], ext_hint: &str) -> Option<VideoProbeInfo> {
    parse_mp4_buffer_with_dv(buf, ext_hint).map(|(info, _)| info)
}

/// 在字节切片（文件头或尾）中解析 ISO BMFF / MP4 媒体信息与可选的 Dolby Vision 配置记录。
pub fn parse_mp4_buffer_with_dv(
    buf: &[u8],
    ext_hint: &str,
) -> Option<(VideoProbeInfo, Option<DolbyVisionConfig>)> {
    let container = if ext_hint.is_empty() {
        "mp4".to_string()
    } else {
        ext_hint.to_string()
    };

    // 1. 优先通过 Mozilla `mp4parse` 解析标准 faststart MP4（准确提取 AV1 / VP9 / H.264 / AAC / Opus / FLAC）
    let mut mp4_info = parse_with_mp4parse(buf, &container);

    // 2. 结合 `moov` 盒子结构扫描补全 HEVC (`hvc1`/`hev1`)、Dolby Vision (`dvh1`/`dvhe`/`dby1`/`dvcC`/`dvvC`/`dvwC`)、
    //    HDR10 / HLG (`colr` `nclx`)、AC-3 / E-AC-3 / TrueHD / DTS、字幕轨与尾部 `moov`
    let box_parsed = parse_moov_boxes(buf, &container);

    match (mp4_info.take(), box_parsed) {
        (Some(mut base), Some((ext, dv_config))) => {
            if base.duration_ms == 0 {
                base.duration_ms = ext.duration_ms;
            }
            if base.video_codec.is_none() {
                base.video_codec = ext.video_codec;
            }
            if base.width.is_none() {
                base.width = ext.width;
            }
            if base.height.is_none() {
                base.height = ext.height;
            }
            if ext.hdr == HdrFormat::DolbyVision
                || (ext.hdr != HdrFormat::Sdr && base.hdr == HdrFormat::Sdr)
            {
                base.hdr = ext.hdr;
            }
            // Merge streams by `track_id` (`stream.index`) instead of positional zip.
            for e in ext.streams {
                if let Some(b) = base.streams.iter_mut().find(|s| s.index == e.index) {
                    if b.codec.is_empty() || b.codec == "unknown" {
                        b.codec = e.codec;
                    }
                    if b.language.is_none() {
                        b.language = e.language;
                    }
                    if b.width.is_none() {
                        b.width = e.width;
                    }
                    if b.height.is_none() {
                        b.height = e.height;
                    }
                    if b.channels.is_none() {
                        b.channels = e.channels;
                    }
                } else {
                    base.streams.push(e);
                }
            }
            Some((base, dv_config))
        }
        (Some(base), None) => Some((base, None)),
        (None, Some(ext_with_dv)) => Some(ext_with_dv),
        (None, None) => None,
    }
}

fn parse_with_mp4parse(buf: &[u8], container: &str) -> Option<VideoProbeInfo> {
    let mut cursor = Cursor::new(buf);
    let ctx = mp4parse::read_mp4(&mut cursor).ok()?;
    if ctx.tracks.is_empty() {
        return None;
    }

    let mut info = VideoProbeInfo {
        container: container.to_string(),
        ..Default::default()
    };

    let global_timescale = ctx.timescale.map(|t| t.0).unwrap_or(0);

    for (idx, track) in ctx.tracks.iter().enumerate() {
        let kind = match track.track_type {
            TrackType::Video => StreamKind::Video,
            TrackType::Audio => StreamKind::Audio,
            _ => continue,
        };

        // 计算轨道时长（毫秒）并取最大值作为容器时长
        if let (Some(ts), Some(dur)) = (track.timescale, track.duration) {
            if ts.0 > 0 {
                let ms = ((u128::from(dur.0) * 1000) / u128::from(ts.0)) as u64;
                if ms > info.duration_ms {
                    info.duration_ms = ms;
                }
            }
        } else if global_timescale > 0 {
            if let Some(tkhd) = &track.tkhd {
                let ms = ((u128::from(tkhd.duration) * 1000) / u128::from(global_timescale)) as u64;
                if ms > info.duration_ms {
                    info.duration_ms = ms;
                }
            }
        }

        let mut codec = String::new();
        let mut width = track
            .tkhd
            .as_ref()
            .map(|t| t.width >> 16)
            .filter(|&w| w > 0);
        let mut height = track
            .tkhd
            .as_ref()
            .map(|t| t.height >> 16)
            .filter(|&h| h > 0);
        let mut channels: Option<u16> = None;

        if let Some(stsd) = &track.stsd {
            if let Some(entry) = stsd.descriptions.first() {
                match entry {
                    SampleEntry::Video(v) => {
                        codec = map_mp4parse_codec(v.codec_type);
                        if width.is_none() && v.width > 0 {
                            width = Some(u32::from(v.width));
                        }
                        if height.is_none() && v.height > 0 {
                            height = Some(u32::from(v.height));
                        }
                    }
                    SampleEntry::Audio(a) => {
                        codec = map_mp4parse_codec(a.codec_type);
                        if a.channelcount > 0 {
                            channels = u16::try_from(a.channelcount).ok();
                        }
                    }
                    SampleEntry::Unknown => {}
                }
            }
        }

        let stream = MediaStreamInfo {
            index: track
                .track_id
                .and_then(|id| i32::try_from(id).ok())
                .unwrap_or((idx + 1) as i32),
            kind,
            codec,
            language: None,
            title: None,
            width: if kind == StreamKind::Video {
                width
            } else {
                None
            },
            height: if kind == StreamKind::Video {
                height
            } else {
                None
            },
            channels: if kind == StreamKind::Audio {
                channels
            } else {
                None
            },
            is_default: idx == 0,
            is_forced: false,
            is_external: false,
            external_path: None,
        };

        if kind == StreamKind::Video {
            promote_primary_video(&mut info, &stream);
        }
        info.streams.push(stream);
    }

    Some(info)
}

fn map_mp4parse_codec(codec: CodecType) -> String {
    match codec {
        CodecType::H264 => "h264".to_string(),
        CodecType::AV1 => "av1".to_string(),
        CodecType::VP9 => "vp9".to_string(),
        CodecType::VP8 => "vp8".to_string(),
        CodecType::MP4V => "mpeg4".to_string(),
        CodecType::H263 => "h263".to_string(),
        CodecType::AAC => "aac".to_string(),
        CodecType::FLAC => "flac".to_string(),
        CodecType::Opus => "opus".to_string(),
        CodecType::ALAC => "alac".to_string(),
        CodecType::MP3 => "mp3".to_string(),
        CodecType::LPCM => "pcm".to_string(),
        _ => String::new(),
    }
}

fn parse_moov_boxes(
    buf: &[u8],
    container: &str,
) -> Option<(VideoProbeInfo, Option<DolbyVisionConfig>)> {
    let moov = find_moov_box(buf)?;
    let mut info = VideoProbeInfo {
        container: container.to_string(),
        ..Default::default()
    };
    let mut dv_config: Option<DolbyVisionConfig> = None;

    let mut pos = 0usize;
    let mut fallback_track_index = 1i32;
    while let Some((box_type, payload, next_pos)) = read_box(moov, pos) {
        match box_type {
            b"mvhd" => {
                if let Some(ms) = parse_mvhd_duration_ms(payload) {
                    info.duration_ms = ms;
                }
            }
            b"trak" => {
                if let Some((stream, hdr, track_dv)) = parse_trak(payload, fallback_track_index) {
                    if stream.kind == StreamKind::Video {
                        promote_primary_video(&mut info, &stream);
                        if hdr == HdrFormat::DolbyVision
                            || (hdr != HdrFormat::Sdr && info.hdr == HdrFormat::Sdr)
                        {
                            info.hdr = hdr;
                        }
                        if dv_config.is_none() {
                            dv_config = track_dv;
                        }
                    }
                    info.streams.push(stream);
                    fallback_track_index += 1;
                }
            }
            _ => {}
        }
        if next_pos <= pos {
            break;
        }
        pos = next_pos;
    }

    Some((info, dv_config)).filter(|(i, _)| !i.streams.is_empty() || i.duration_ms > 0)
}

fn is_valid_fourcc(btype: &[u8]) -> bool {
    btype.len() == 4 && btype.iter().all(|b| b.is_ascii_graphic() || *b == b' ')
}

/// Parses a top-level ISO BMFF box header (`[size32][fourcc]` + optional `size64` when `size32 == 1`).
/// Returns `(fourcc, total_box_size)` validated against `remaining_file_bytes`.
pub(crate) fn parse_top_level_box_header(
    buf: &[u8],
    remaining_file_bytes: u64,
) -> Option<([u8; 4], u64)> {
    if buf.len() < 8 {
        return None;
    }
    let size32 = u32::from_be_bytes([buf[0], buf[1], buf[2], buf[3]]) as u64;
    let btype = [buf[4], buf[5], buf[6], buf[7]];
    if !is_valid_fourcc(&btype) {
        return None;
    }
    match size32 {
        0 => (remaining_file_bytes >= 8).then_some((btype, remaining_file_bytes)),
        1 => {
            if buf.len() < 16 {
                return None;
            }
            let size64 = u64::from_be_bytes([
                buf[8], buf[9], buf[10], buf[11], buf[12], buf[13], buf[14], buf[15],
            ]);
            (size64 >= 16).then_some((btype, size64))
        }
        n if n >= 8 => Some((btype, n)),
        _ => None,
    }
}

fn find_moov_box(buf: &[u8]) -> Option<&[u8]> {
    // Walk top-level ISO BMFF boxes from `pos == 0`.
    // Faststart MP4s (and seeked trailing `moov` windows) commonly have `moov > 512 KiB` while
    // `mvhd` + `trak -> stsd -> dvcC/colr` sit in the first few KiB, so allow a truncated
    // top-level `moov` validated by `is_plausible_moov_prefix`.
    let mut pos = 0usize;
    while pos < buf.len() {
        if let Some((btype, payload, next)) = read_box_strict(buf, pos) {
            if !is_valid_fourcc(btype) {
                break;
            }
            if btype == b"moov" {
                return is_plausible_moov_payload(payload).then_some(payload);
            }
            if next <= pos {
                break;
            }
            pos = next;
        } else if let Some((btype, payload, _)) = read_box(buf, pos) {
            if !is_valid_fourcc(btype) {
                break;
            }
            if btype == b"moov" {
                return is_plausible_moov_prefix(payload).then_some(payload);
            }
            // Truncated non-`moov` top-level box (e.g. `mdat` extending past the 512 KiB head).
            break;
        } else {
            break;
        }
    }
    // Tail fallback (buffer starts mid-`mdat`): require exact un-clamped box bounds
    // and valid `moov` child structure so arbitrary "moov" payload bytes never match.
    for i in 4..buf.len().saturating_sub(4) {
        if &buf[i..i + 4] == b"moov" {
            let start = i - 4;
            if let Some((_, payload, _)) = read_box_strict(buf, start) {
                if is_plausible_moov_payload(payload) {
                    return Some(payload);
                }
            }
        }
    }
    None
}

fn read_box_strict(buf: &[u8], pos: usize) -> Option<(&[u8], &[u8], usize)> {
    if pos + 8 > buf.len() {
        return None;
    }
    let size32 = u32::from_be_bytes([buf[pos], buf[pos + 1], buf[pos + 2], buf[pos + 3]]) as u64;
    let box_type = &buf[pos + 4..pos + 8];
    let (header_len, total_size) = match size32 {
        0 => (8usize, buf.len().saturating_sub(pos)),
        1 => {
            if pos + 16 > buf.len() {
                return None;
            }
            let size64 = u64::from_be_bytes([
                buf[pos + 8],
                buf[pos + 9],
                buf[pos + 10],
                buf[pos + 11],
                buf[pos + 12],
                buf[pos + 13],
                buf[pos + 14],
                buf[pos + 15],
            ]);
            if size64 < 16 {
                return None;
            }
            (16usize, usize::try_from(size64).ok()?)
        }
        n if n >= 8 => (8usize, n as usize),
        _ => return None,
    };
    let end = pos.checked_add(total_size)?;
    if end > buf.len() || end < pos + header_len {
        return None;
    }
    Some((box_type, &buf[pos + header_len..end], end))
}

fn is_plausible_moov_payload(payload: &[u8]) -> bool {
    let mut pos = 0usize;
    let mut has_mvhd_or_trak = false;
    while pos < payload.len() {
        let Some((btype, _, next)) = read_box_strict(payload, pos) else {
            return false;
        };
        if !is_valid_fourcc(btype) {
            return false;
        }
        if btype == b"mvhd" || btype == b"trak" {
            has_mvhd_or_trak = true;
        }
        if next <= pos {
            return false;
        }
        pos = next;
    }
    has_mvhd_or_trak && pos == payload.len()
}

/// Validates a truncated top-level `moov` prefix: every complete child box before the truncation
/// boundary must have valid strict bounds and ASCII 4CC, the boundary may cut cleanly through at
/// most one final child box (or its header), and `mvhd`/`trak` structure must be present.
fn is_plausible_moov_prefix(payload: &[u8]) -> bool {
    let mut pos = 0usize;
    let mut has_mvhd_or_trak = false;
    while pos < payload.len() {
        if let Some((btype, _, next)) = read_box_strict(payload, pos) {
            if !is_valid_fourcc(btype) {
                return false;
            }
            if btype == b"mvhd" || btype == b"trak" {
                has_mvhd_or_trak = true;
            }
            if next <= pos {
                return false;
            }
            pos = next;
        } else {
            let rem = payload.len() - pos;
            if rem < 8 {
                return has_mvhd_or_trak;
            }
            let size32 = u32::from_be_bytes([
                payload[pos],
                payload[pos + 1],
                payload[pos + 2],
                payload[pos + 3],
            ]) as u64;
            let btype = &payload[pos + 4..pos + 8];
            if !is_valid_fourcc(btype) {
                return false;
            }
            if size32 == 1 && rem < 16 {
                return has_mvhd_or_trak;
            }
            let Some((_, child_payload, _)) = read_box(payload, pos) else {
                return false;
            };
            if has_mvhd_or_trak {
                return true;
            }
            if btype == b"trak" {
                return is_plausible_trak_prefix(child_payload);
            }
            if btype == b"mvhd" {
                return parse_mvhd_duration_ms(child_payload).is_some();
            }
            return false;
        }
    }
    has_mvhd_or_trak
}

fn is_plausible_trak_prefix(payload: &[u8]) -> bool {
    let mut pos = 0usize;
    while pos < payload.len() {
        if let Some((btype, _, next)) = read_box_strict(payload, pos) {
            if !is_valid_fourcc(btype) {
                return false;
            }
            if matches!(btype, b"tkhd" | b"mdia" | b"edts" | b"tref" | b"udta") {
                return true;
            }
            if next <= pos {
                return false;
            }
            pos = next;
        } else {
            let Some((btype, _, _)) = read_box(payload, pos) else {
                return false;
            };
            return matches!(btype, b"tkhd" | b"mdia" | b"edts" | b"tref" | b"udta");
        }
    }
    false
}

fn read_box(buf: &[u8], pos: usize) -> Option<(&[u8], &[u8], usize)> {
    if pos + 8 > buf.len() {
        return None;
    }
    let size32 = u32::from_be_bytes([buf[pos], buf[pos + 1], buf[pos + 2], buf[pos + 3]]) as u64;
    let box_type = &buf[pos + 4..pos + 8];
    let (header_len, total_size) = match size32 {
        0 => (8usize, buf.len().saturating_sub(pos)),
        1 => {
            if pos + 16 > buf.len() {
                return None;
            }
            let size64 = u64::from_be_bytes([
                buf[pos + 8],
                buf[pos + 9],
                buf[pos + 10],
                buf[pos + 11],
                buf[pos + 12],
                buf[pos + 13],
                buf[pos + 14],
                buf[pos + 15],
            ]);
            if size64 < 16 {
                return None;
            }
            (16usize, usize::try_from(size64).unwrap_or(usize::MAX))
        }
        n if n >= 8 => (8usize, n as usize),
        _ => return None,
    };
    let end = pos.saturating_add(total_size).min(buf.len());
    if end < pos + header_len {
        return None;
    }
    Some((box_type, &buf[pos + header_len..end], end))
}

fn parse_mvhd_duration_ms(payload: &[u8]) -> Option<u64> {
    let version = *payload.first()?;
    let (timescale, duration) = if version == 1 && payload.len() >= 32 {
        let ts = u32::from_be_bytes([payload[20], payload[21], payload[22], payload[23]]) as u64;
        let dur = u64::from_be_bytes([
            payload[24],
            payload[25],
            payload[26],
            payload[27],
            payload[28],
            payload[29],
            payload[30],
            payload[31],
        ]);
        (ts, dur)
    } else if version == 0 && payload.len() >= 20 {
        let ts = u32::from_be_bytes([payload[12], payload[13], payload[14], payload[15]]) as u64;
        let dur = u32::from_be_bytes([payload[16], payload[17], payload[18], payload[19]]) as u64;
        (ts, dur)
    } else {
        return None;
    };
    if timescale == 0 {
        return None;
    }
    Some(((u128::from(duration) * 1000) / u128::from(timescale)) as u64)
}

fn parse_trak(
    trak: &[u8],
    fallback_index: i32,
) -> Option<(MediaStreamInfo, HdrFormat, Option<DolbyVisionConfig>)> {
    let mut track_id: Option<i32> = None;
    let mut width: Option<u32> = None;
    let mut height: Option<u32> = None;
    let mut mdia: Option<&[u8]> = None;

    let mut pos = 0;
    while let Some((btype, payload, next)) = read_box(trak, pos) {
        match btype {
            b"tkhd" => {
                if track_id.is_none() {
                    track_id = parse_tkhd_track_id(payload);
                }
                if let Some((w, h)) = parse_tkhd_dimensions(payload) {
                    if w > 0 && h > 0 {
                        width = Some(w);
                        height = Some(h);
                    }
                }
            }
            b"mdia" => mdia = Some(payload),
            _ => {}
        }
        if next <= pos {
            break;
        }
        pos = next;
    }

    let mdia = mdia?;
    let mut kind: Option<StreamKind> = None;
    let mut language: Option<String> = None;
    let mut codec = String::new();
    let mut hdr = HdrFormat::Sdr;
    let mut dv_config: Option<DolbyVisionConfig> = None;
    let mut channels: Option<u16> = None;
    let mut stsd_buf: Option<&[u8]> = None;

    let mut pos = 0;
    while let Some((btype, payload, next)) = read_box(mdia, pos) {
        match btype {
            b"mdhd" => language = parse_mdhd_lang(payload),
            b"hdlr" if payload.len() >= 12 => {
                kind = match &payload[8..12] {
                    b"vide" => Some(StreamKind::Video),
                    b"soun" => Some(StreamKind::Audio),
                    b"sbtl" | b"text" | b"subt" => Some(StreamKind::Subtitle),
                    _ => None,
                };
            }
            b"minf" => {
                if let Some(stbl) = find_child(payload, b"stbl") {
                    stsd_buf = find_child(stbl, b"stsd");
                }
            }
            _ => {}
        }
        if next <= pos {
            break;
        }
        pos = next;
    }

    let kind = kind?;
    if let Some(stsd) = stsd_buf {
        parse_stsd(
            stsd,
            kind,
            &mut codec,
            &mut width,
            &mut height,
            &mut channels,
            &mut hdr,
            &mut dv_config,
        );
    }

    let index = track_id.unwrap_or(fallback_index);
    Some((
        MediaStreamInfo {
            index,
            kind,
            codec,
            language,
            title: None,
            width: if kind == StreamKind::Video {
                width
            } else {
                None
            },
            height: if kind == StreamKind::Video {
                height
            } else {
                None
            },
            channels: if kind == StreamKind::Audio {
                channels
            } else {
                None
            },
            is_default: fallback_index == 1,
            is_forced: false,
            is_external: false,
            external_path: None,
        },
        hdr,
        dv_config,
    ))
}

fn parse_tkhd_track_id(payload: &[u8]) -> Option<i32> {
    let version = *payload.first()?;
    let off = if version == 1 { 20 } else { 12 };
    if payload.len() < off + 4 {
        return None;
    }
    let id = u32::from_be_bytes([
        payload[off],
        payload[off + 1],
        payload[off + 2],
        payload[off + 3],
    ]);
    (id > 0).then(|| i32::try_from(id).ok()).flatten()
}

fn find_child<'a>(parent: &'a [u8], target: &[u8; 4]) -> Option<&'a [u8]> {
    let mut pos = 0;
    while let Some((btype, payload, next)) = read_box(parent, pos) {
        if btype == target {
            return Some(payload);
        }
        if next <= pos {
            break;
        }
        pos = next;
    }
    None
}

fn parse_tkhd_dimensions(payload: &[u8]) -> Option<(u32, u32)> {
    let version = *payload.first()?;
    let off = if version == 1 { 88 } else { 76 };
    if payload.len() < off + 8 {
        return None;
    }
    let w = u32::from_be_bytes([
        payload[off],
        payload[off + 1],
        payload[off + 2],
        payload[off + 3],
    ]) >> 16;
    let h = u32::from_be_bytes([
        payload[off + 4],
        payload[off + 5],
        payload[off + 6],
        payload[off + 7],
    ]) >> 16;
    Some((w, h))
}

fn parse_mdhd_lang(payload: &[u8]) -> Option<String> {
    let version = *payload.first()?;
    let off = if version == 1 { 32 } else { 20 };
    if payload.len() < off + 2 {
        return None;
    }
    let packed = u16::from_be_bytes([payload[off], payload[off + 1]]);
    let c1 = (((packed >> 10) & 0x1F) as u8) + 0x60;
    let c2 = (((packed >> 5) & 0x1F) as u8) + 0x60;
    let c3 = ((packed & 0x1F) as u8) + 0x60;
    if c1.is_ascii_lowercase() && c2.is_ascii_lowercase() && c3.is_ascii_lowercase() {
        let lang = format!("{}{}{}", c1 as char, c2 as char, c3 as char);
        (lang != "und").then_some(lang)
    } else {
        None
    }
}

#[allow(clippy::too_many_arguments)]
fn parse_stsd(
    stsd: &[u8],
    kind: StreamKind,
    codec: &mut String,
    width: &mut Option<u32>,
    height: &mut Option<u32>,
    channels: &mut Option<u16>,
    hdr: &mut HdrFormat,
    dv_config: &mut Option<DolbyVisionConfig>,
) {
    if stsd.len() < 16 {
        return;
    }
    let entry_count = u32::from_be_bytes([stsd[4], stsd[5], stsd[6], stsd[7]]) as usize;
    let mut offset = 8usize;
    for _ in 0..entry_count.max(1) {
        let Some((entry_type, entry_body, next)) = read_box(stsd, offset) else {
            break;
        };
        if let Ok(fourcc) = std::str::from_utf8(entry_type) {
            if codec.is_empty() {
                *codec = normalize_codec_name(fourcc);
            }
            if kind == StreamKind::Video
                && matches!(fourcc, "dvh1" | "dvhe" | "dby1" | "dva1" | "dvav" | "dav1")
            {
                *hdr = HdrFormat::DolbyVision;
            }
        }
        match kind {
            StreamKind::Video => {
                // VisualSampleEntry: width @ 24..26, height @ 26..28, child boxes start at offset 78.
                if width.is_none() && entry_body.len() >= 28 {
                    let w = u16::from_be_bytes([entry_body[24], entry_body[25]]);
                    let h = u16::from_be_bytes([entry_body[26], entry_body[27]]);
                    if w > 0 && h > 0 {
                        *width = Some(u32::from(w));
                        *height = Some(u32::from(h));
                    }
                }
                let mut child_pos = 78usize;
                while let Some((ctype, cpayload, cnext)) = read_box(entry_body, child_pos) {
                    match ctype {
                        b"dvcC" | b"dvvC" | b"dvwC" => {
                            *hdr = HdrFormat::DolbyVision;
                            if dv_config.is_none() {
                                *dv_config = DolbyVisionConfig::parse_config_record(cpayload);
                            }
                        }
                        b"colr" if *hdr != HdrFormat::DolbyVision => {
                            if let Some(colr_hdr) = parse_colr_payload(cpayload) {
                                *hdr = colr_hdr;
                            }
                        }
                        b"hvcC" if codec == "dby1" => *codec = "hevc".to_string(),
                        b"avcC" if codec == "dby1" => *codec = "h264".to_string(),
                        b"av1C" if codec == "dby1" => *codec = "av1".to_string(),
                        _ => {}
                    }
                    if cnext <= child_pos {
                        break;
                    }
                    child_pos = cnext;
                }
            }
            StreamKind::Audio => {
                // AudioSampleEntry: channelcount @ 16..18
                if entry_body.len() >= 18 && channels.is_none() {
                    let ch = u16::from_be_bytes([entry_body[16], entry_body[17]]);
                    if (1..=16).contains(&ch) {
                        *channels = Some(ch);
                    }
                }
            }
            StreamKind::Subtitle => {}
        }
        if next <= offset {
            break;
        }
        offset = next;
    }
}

/// 解析 `colr` 盒载荷（`nclx` / `nclc`）：
/// `colour_type (4B) + colour_primaries (2B) + transfer_characteristics (2B) + matrix_coefficients (2B)`。
fn parse_colr_payload(body: &[u8]) -> Option<HdrFormat> {
    if body.len() >= 10 && (&body[0..4] == b"nclx" || &body[0..4] == b"nclc") {
        let transfer = u16::from_be_bytes([body[6], body[7]]);
        return match transfer {
            16 => Some(HdrFormat::Hdr10),
            18 => Some(HdrFormat::Hlg),
            _ => None,
        };
    }
    None
}

#[cfg(test)]
pub(crate) mod tests {
    fn mkbox(fourcc: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(8 + body.len());
        out.extend_from_slice(&((8 + body.len()) as u32).to_be_bytes());
        out.extend_from_slice(fourcc);
        out.extend_from_slice(body);
        out
    }

    pub(crate) fn build_sample_mp4() -> Vec<u8> {
        let ftyp = mkbox(b"ftyp", b"isom\0\0\x02\0isom");

        let mut mvhd_body = vec![0u8; 20];
        mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
        mvhd_body[16..20].copy_from_slice(&90_000u32.to_be_bytes());
        let mvhd = mkbox(b"mvhd", &mvhd_body);

        // Video trak (4K HEVC + HDR10 colr nclx PQ=16)
        let mut tkhd_body = vec![0u8; 84];
        tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
        tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
        let tkhd = mkbox(b"tkhd", &tkhd_body);

        let mut hdlr_v = vec![0u8; 12];
        hdlr_v[8..12].copy_from_slice(b"vide");
        let hdlr_v = mkbox(b"hdlr", &hdlr_v);

        let mut colr_body = Vec::new();
        colr_body.extend_from_slice(b"nclx");
        colr_body.extend_from_slice(&9u16.to_be_bytes()); // BT.2020 primaries
        colr_body.extend_from_slice(&16u16.to_be_bytes()); // SMPTE ST 2084 PQ (HDR10)
        colr_body.extend_from_slice(&9u16.to_be_bytes()); // BT.2020 NCL matrix
        colr_body.push(0); // limited range
        let colr = mkbox(b"colr", &colr_body);

        let mut v_entry_body = vec![0u8; 78];
        v_entry_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
        v_entry_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
        v_entry_body.extend(colr);
        let stsd_v_entry = mkbox(b"hvc1", &v_entry_body);
        let mut stsd_v_body = vec![0u8; 8];
        stsd_v_body[7] = 1;
        stsd_v_body.extend(stsd_v_entry);
        let minf_v = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_v_body)));
        let mut mdia_v = Vec::new();
        mdia_v.extend(hdlr_v);
        mdia_v.extend(minf_v);
        let mut trak_v_body = Vec::new();
        trak_v_body.extend(tkhd);
        trak_v_body.extend(mkbox(b"mdia", &mdia_v));
        let trak_v = mkbox(b"trak", &trak_v_body);

        // Audio trak
        let mut hdlr_a = vec![0u8; 12];
        hdlr_a[8..12].copy_from_slice(b"soun");
        let hdlr_a = mkbox(b"hdlr", &hdlr_a);
        let mut a_entry_body = vec![0u8; 20];
        a_entry_body[16..18].copy_from_slice(&6u16.to_be_bytes());
        let stsd_a_entry = mkbox(b"mp4a", &a_entry_body);
        let mut stsd_a_body = vec![0u8; 8];
        stsd_a_body[7] = 1;
        stsd_a_body.extend(stsd_a_entry);
        let minf_a = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_a_body)));
        let mut mdia_a = Vec::new();
        mdia_a.extend(hdlr_a);
        mdia_a.extend(minf_a);
        let trak_a = mkbox(b"trak", &mkbox(b"mdia", &mdia_a));

        let mut moov_body = Vec::new();
        moov_body.extend(mvhd);
        moov_body.extend(trak_v);
        moov_body.extend(trak_a);

        let mut out = ftyp;
        out.extend(mkbox(b"moov", &moov_body));
        out
    }

    pub(crate) fn build_sample_mp4_multi_stsd_dv(
        dv_fourcc: &[u8; 4],
        dv_record: &[u8; 24],
    ) -> Vec<u8> {
        let ftyp = mkbox(b"ftyp", b"isom\0\0\x02\0isom");

        let mut mvhd_body = vec![0u8; 20];
        mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
        mvhd_body[16..20].copy_from_slice(&60_000u32.to_be_bytes());
        let mvhd = mkbox(b"mvhd", &mvhd_body);

        let mut tkhd_body = vec![0u8; 84];
        tkhd_body[12..16].copy_from_slice(&1u32.to_be_bytes());
        tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
        tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
        let tkhd = mkbox(b"tkhd", &tkhd_body);

        let mut hdlr_v = vec![0u8; 12];
        hdlr_v[8..12].copy_from_slice(b"vide");
        let hdlr_v = mkbox(b"hdlr", &hdlr_v);

        // First stsd entry: plain SDR HEVC (`hvc1`).
        let mut entry1_body = vec![0u8; 78];
        entry1_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
        entry1_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
        let entry1 = mkbox(b"hvc1", &entry1_body);

        // Second stsd entry: Dolby Vision (`dvcC`) carrying the 24-byte config record.
        let mut entry2_body = vec![0u8; 78];
        entry2_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
        entry2_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
        entry2_body.extend(mkbox(b"dvcC", dv_record));
        let entry2 = mkbox(dv_fourcc, &entry2_body);

        let mut stsd_v_body = vec![0u8; 8];
        stsd_v_body[7] = 2; // entry_count = 2
        stsd_v_body.extend(entry1);
        stsd_v_body.extend(entry2);

        let minf_v = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_v_body)));
        let mut mdia_v = Vec::new();
        mdia_v.extend(hdlr_v);
        mdia_v.extend(minf_v);
        let mut trak_v_body = Vec::new();
        trak_v_body.extend(tkhd);
        trak_v_body.extend(mkbox(b"mdia", &mdia_v));
        let trak_v = mkbox(b"trak", &trak_v_body);

        let mut moov_body = Vec::new();
        moov_body.extend(mvhd);
        moov_body.extend(trak_v);

        let mut out = ftyp;
        out.extend(mkbox(b"moov", &moov_body));
        out
    }

    fn build_large_moov_box(
        dv_fourcc: &[u8; 4],
        dv_record: &[u8; 24],
        stsz_padding_bytes: usize,
    ) -> Vec<u8> {
        let mut mvhd_body = vec![0u8; 20];
        mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
        mvhd_body[16..20].copy_from_slice(&5_400_000u32.to_be_bytes()); // 90 min
        let mvhd = mkbox(b"mvhd", &mvhd_body);

        let mut tkhd_body = vec![0u8; 84];
        tkhd_body[12..16].copy_from_slice(&1u32.to_be_bytes());
        tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
        tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
        let tkhd = mkbox(b"tkhd", &tkhd_body);

        let mut hdlr_v = vec![0u8; 12];
        hdlr_v[8..12].copy_from_slice(b"vide");
        let hdlr_v = mkbox(b"hdlr", &hdlr_v);

        let mut entry_body = vec![0u8; 78];
        entry_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
        entry_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
        entry_body.extend(mkbox(b"dvcC", dv_record));
        let entry = mkbox(dv_fourcc, &entry_body);

        let mut stsd_v_body = vec![0u8; 8];
        stsd_v_body[7] = 1;
        stsd_v_body.extend(entry);

        let mut stbl_body = mkbox(b"stsd", &stsd_v_body);
        // Realistic large sample-size table (`stsz`) pushing `moov` well past 512 KiB.
        stbl_body.extend(mkbox(b"stsz", &vec![0u8; stsz_padding_bytes]));
        let minf_v = mkbox(b"minf", &mkbox(b"stbl", &stbl_body));

        let mut mdia_v = Vec::new();
        mdia_v.extend(hdlr_v);
        mdia_v.extend(minf_v);
        let mut trak_v_body = Vec::new();
        trak_v_body.extend(tkhd);
        trak_v_body.extend(mkbox(b"mdia", &mdia_v));
        let trak_v = mkbox(b"trak", &trak_v_body);

        let mut moov_body = Vec::new();
        moov_body.extend(mvhd);
        moov_body.extend(trak_v);
        mkbox(b"moov", &moov_body)
    }

    pub(crate) fn build_faststart_mp4_with_large_moov(
        dv_fourcc: &[u8; 4],
        dv_record: &[u8; 24],
        stsz_padding_bytes: usize,
    ) -> Vec<u8> {
        let mut out = mkbox(b"ftyp", b"isom\0\0\x02\0isom");
        out.extend(build_large_moov_box(
            dv_fourcc,
            dv_record,
            stsz_padding_bytes,
        ));
        out.extend(mkbox(b"mdat", &vec![0x11u8; 16 * 1024]));
        out
    }

    pub(crate) fn build_trailing_mp4_with_large_moov(
        dv_fourcc: &[u8; 4],
        dv_record: &[u8; 24],
        mdat_bytes: usize,
        stsz_padding_bytes: usize,
    ) -> Vec<u8> {
        let mut out = mkbox(b"ftyp", b"isom\0\0\x02\0isom");
        out.extend(mkbox(b"free", b"pad"));
        // Use a 64-bit `mdat` header (`size32 == 1`) to also exercise 64-bit top-level stepping.
        let mdat_total = 16u64 + mdat_bytes as u64;
        out.extend_from_slice(&1u32.to_be_bytes());
        out.extend_from_slice(b"mdat");
        out.extend_from_slice(&mdat_total.to_be_bytes());
        out.extend(vec![0x22u8; mdat_bytes]);
        out.extend(build_large_moov_box(
            dv_fourcc,
            dv_record,
            stsz_padding_bytes,
        ));
        out
    }
}
