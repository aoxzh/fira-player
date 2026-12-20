// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! MP4 / M4V / MOV（ISO BMFF）`moov` 盒轻量解析器。

use crate::{normalize_codec_name, promote_primary_video};
use fira_types::{HdrFormat, MediaStreamInfo, StreamKind, VideoProbeInfo};

/// 在字节切片（文件头或尾）中定位并解析 `moov` 盒。
pub fn parse_mp4_buffer(buf: &[u8], ext_hint: &str) -> Option<VideoProbeInfo> {
    let moov = find_box(buf, b"moov")?;
    let mut info = VideoProbeInfo {
        container: if ext_hint.is_empty() {
            "mp4".to_string()
        } else {
            ext_hint.to_string()
        },
        ..Default::default()
    };

    let mut pos = 0usize;
    let mut track_index = 1i32;
    while let Some((box_type, payload, next_pos)) = read_box(moov, pos) {
        match box_type {
            b"mvhd" => {
                if let Some(ms) = parse_mvhd_duration_ms(payload) {
                    info.duration_ms = ms;
                }
            }
            b"trak" => {
                if let Some((stream, hdr)) = parse_trak(payload, track_index) {
                    if stream.kind == StreamKind::Video {
                        promote_primary_video(&mut info, &stream);
                        if hdr != HdrFormat::Sdr && info.hdr == HdrFormat::Sdr {
                            info.hdr = hdr;
                        }
                    }
                    info.streams.push(stream);
                    track_index += 1;
                }
            }
            _ => {}
        }
        if next_pos <= pos {
            break;
        }
        pos = next_pos;
    }

    Some(info)
}

fn find_box<'a>(buf: &'a [u8], target: &[u8; 4]) -> Option<&'a [u8]> {
    // 先按标准 box 顺序遍历；若传入的是尾部窗口（起始不是 box 边界），回退搜索 4 字节魔数。
    let mut pos = 0;
    while let Some((btype, payload, next)) = read_box(buf, pos) {
        if btype == target {
            return Some(payload);
        }
        if next <= pos {
            break;
        }
        pos = next;
    }
    for i in 4..buf.len().saturating_sub(4) {
        if &buf[i..i + 4] == target {
            let start = i - 4;
            if let Some((_, payload, _)) = read_box(buf, start) {
                return Some(payload);
            }
        }
    }
    None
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
            (16usize, usize::try_from(size64).ok()?)
        }
        n if n >= 8 => (8usize, n as usize),
        _ => return None,
    };
    let end = pos.checked_add(total_size)?.min(buf.len());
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

fn parse_trak(trak: &[u8], index: i32) -> Option<(MediaStreamInfo, HdrFormat)> {
    let mut width: Option<u32> = None;
    let mut height: Option<u32> = None;
    let mut mdia: Option<&[u8]> = None;

    let mut pos = 0;
    while let Some((btype, payload, next)) = read_box(trak, pos) {
        match btype {
            b"tkhd" => {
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
    let mut channels: Option<u16> = None;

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
                    if let Some(stsd) = find_child(stbl, b"stsd") {
                        parse_stsd(stsd, &mut codec, &mut channels, &mut hdr);
                    }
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
            is_default: index == 1,
            is_forced: false,
            is_external: false,
            external_path: None,
        },
        hdr,
    ))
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

fn parse_stsd(stsd: &[u8], codec: &mut String, channels: &mut Option<u16>, hdr: &mut HdrFormat) {
    // FullBox: 4 bytes version/flags + 4 bytes entry_count
    if stsd.len() < 16 {
        return;
    }
    if let Some((entry_type, entry_body, _)) = read_box(stsd, 8) {
        if let Ok(fourcc) = std::str::from_utf8(entry_type) {
            *codec = normalize_codec_name(fourcc);
            if fourcc == "dvh1" || fourcc == "dvhe" {
                *hdr = HdrFormat::DolbyVision;
            }
        }
        // 音频样本描述里第 16..18 字节为 channelcount
        if entry_body.len() >= 18 && channels.is_none() {
            let ch = u16::from_be_bytes([entry_body[16], entry_body[17]]);
            if (1..=16).contains(&ch) {
                *channels = Some(ch);
            }
        }
        // 检查 Dolby Vision `dvcC` / `dvvC` 子盒标记
        if entry_body.windows(4).any(|w| w == b"dvcC" || w == b"dvvC") {
            *hdr = HdrFormat::DolbyVision;
        }
    }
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

        // Video trak
        let mut tkhd_body = vec![0u8; 84];
        tkhd_body[76..80].copy_from_slice(&(1920u32 << 16).to_be_bytes());
        tkhd_body[80..84].copy_from_slice(&(1080u32 << 16).to_be_bytes());
        let tkhd = mkbox(b"tkhd", &tkhd_body);

        let mut hdlr_v = vec![0u8; 12];
        hdlr_v[8..12].copy_from_slice(b"vide");
        let hdlr_v = mkbox(b"hdlr", &hdlr_v);

        let stsd_v_entry = mkbox(b"hvc1", &[0u8; 16]);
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
}
