// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Matroska / WebM（EBML）头部轻量解析器。

use crate::{normalize_codec_name, promote_primary_video};
use fira_types::{HdrFormat, MediaStreamInfo, StreamKind, VideoProbeInfo};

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
const ID_CLUSTER: u32 = 0x1F43_B675;

/// 从文件头部字节切片解析 Matroska / WebM 信息。
pub fn parse_ebml(buf: &[u8], ext_hint: &str) -> VideoProbeInfo {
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

    // 顶层扫描：跳过 EBML 头，进入 Segment 内部解析 Info 与 Tracks，遇到 Cluster 立即停止。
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
                    if hdr != HdrFormat::Sdr && info.hdr == HdrFormat::Sdr {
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
                    codec = normalize_codec_name(s.trim_end_matches('\0'));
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
        if id == ID_TRANSFER_CHARACTERISTICS {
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

    pub(crate) fn build_sample_mkv() -> Vec<u8> {
        let ebml_hdr = elem(&[0x1A, 0x45, 0xDF, 0xA3], &[]);

        let mut info_body = Vec::new();
        info_body.extend(elem(&[0x2A, 0xD7, 0xB1], &1_000_000u32.to_be_bytes()));
        info_body.extend(elem(&[0x44, 0x89], &120_000.0f64.to_be_bytes()));
        let info = elem(&[0x15, 0x49, 0xA9, 0x66], &info_body);

        let colour = elem(&[0x55, 0xB0], &elem(&[0x55, 0xBA], &[16]));
        let mut video_block = Vec::new();
        video_block.extend(elem(&[0xB0], &3840u16.to_be_bytes()));
        video_block.extend(elem(&[0xBA], &2160u16.to_be_bytes()));
        video_block.extend(colour);

        let mut t1 = Vec::new();
        t1.extend(elem(&[0xD7], &[1]));
        t1.extend(elem(&[0x83], &[1]));
        t1.extend(elem(&[0x86], b"V_MPEGH/ISO/HEVC"));
        t1.extend(elem(&[0xE0], &video_block));

        let mut t2 = Vec::new();
        t2.extend(elem(&[0xD7], &[2]));
        t2.extend(elem(&[0x83], &[2]));
        t2.extend(elem(&[0x86], b"A_FLAC"));
        t2.extend(elem(&[0x22, 0xB5, 0x9C], b"jpn"));
        t2.extend(elem(&[0xE1], &elem(&[0x9F], &[2])));

        let mut t3 = Vec::new();
        t3.extend(elem(&[0xD7], &[3]));
        t3.extend(elem(&[0x83], &[17]));
        t3.extend(elem(&[0x86], b"S_TEXT/ASS"));
        t3.extend(elem(&[0x22, 0xB5, 0x9C], b"chi"));
        t3.extend(elem(&[0x53, 0x6E], "简体特效字幕".as_bytes()));

        let mut tracks_body = Vec::new();
        tracks_body.extend(elem(&[0xAE], &t1));
        tracks_body.extend(elem(&[0xAE], &t2));
        tracks_body.extend(elem(&[0xAE], &t3));
        let tracks = elem(&[0x16, 0x54, 0xAE, 0x6B], &tracks_body);

        let mut seg_body = Vec::new();
        seg_body.extend(info);
        seg_body.extend(tracks);
        let seg = elem(&[0x18, 0x53, 0x80, 0x67], &seg_body);

        let mut out = ebml_hdr;
        out.extend(seg);
        out
    }
}
