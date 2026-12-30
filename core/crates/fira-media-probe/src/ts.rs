// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! MPEG-TS / Blu-ray M2TS（BDAV）轻量流表与时长探测（基于开源 `mpeg2ts-reader`）。
//!
//! 自动识别 188 字节标准 TS 包与 192 字节蓝光 BDAV `.m2ts` 包（4 字节时间戳前缀 + 188 字节 TS），
//! 通过 `mpeg2ts-reader` 解析 PAT / PMT 获取视频（HEVC / H.264 / MPEG-2）、音频（AC-3 / E-AC-3 /
//! TrueHD / DTS / AAC）与 PGS 字幕轨，并利用首尾 PCR 时间戳计算总时长。

use crate::{promote_primary_video, DolbyVisionConfig};
use fira_types::{HdrFormat, MediaStreamInfo, StreamKind, VideoProbeInfo};
use mpeg2ts_reader::descriptor::{CoreDescriptors, Descriptor, DescriptorError};
use mpeg2ts_reader::packet::{Packet, Pid};
use mpeg2ts_reader::psi::pat::PatSection;
use mpeg2ts_reader::psi::pmt::PmtSection;
use mpeg2ts_reader::smptera::FormatIdentifier;
use mpeg2ts_reader::StreamType;
use std::collections::HashSet;

const TS_PACKET_SIZE: usize = 188;
const M2TS_PACKET_SIZE: usize = 192;
const SYNC_BYTE: u8 = 0x47;
const DOVI_DESCRIPTOR_TAG: u8 = 0xB0;

struct RawDescriptor<'buf> {
    tag: u8,
    payload: &'buf [u8],
}

impl<'buf> Descriptor<'buf> for RawDescriptor<'buf> {
    fn from_bytes(buf: &'buf [u8]) -> Result<Self, DescriptorError> {
        if buf.len() < 2 {
            return Err(DescriptorError::BufferTooShort { buflen: buf.len() });
        }
        let tag = buf[0];
        let len = buf[1] as usize;
        let end = 2 + len;
        if end > buf.len() {
            return Err(DescriptorError::TagTooLongForBuffer {
                taglen: len,
                buflen: buf.len(),
            });
        }
        Ok(Self {
            tag,
            payload: &buf[2..end],
        })
    }
}

/// 检测字节切片是否符合 188B MPEG-TS 或 192B BDAV M2TS 同步字模式。
pub fn looks_like_mpeg_ts(buf: &[u8]) -> bool {
    detect_packet_layout(buf).is_some()
}

/// 解析首尾分片中的 MPEG-TS / M2TS 轨道与时长信息。
pub fn parse_mpeg_ts(head: &[u8], tail: Option<&[u8]>, ext_hint: &str) -> Option<VideoProbeInfo> {
    parse_mpeg_ts_with_dv(head, tail, ext_hint).map(|(info, _)| info)
}

/// 解析首尾分片中的 MPEG-TS / M2TS 轨道、时长信息及可选的 Dolby Vision 配置。
pub fn parse_mpeg_ts_with_dv(
    head: &[u8],
    tail: Option<&[u8]>,
    ext_hint: &str,
) -> Option<(VideoProbeInfo, Option<DolbyVisionConfig>)> {
    let (stride, sync_offset) = detect_packet_layout(head)?;
    let container = match ext_hint {
        "m2ts" | "mts" => "m2ts".to_string(),
        _ if stride == M2TS_PACKET_SIZE => "m2ts".to_string(),
        _ => "ts".to_string(),
    };

    let mut pmt_pids = HashSet::<u16>::new();
    let mut info = VideoProbeInfo {
        container,
        ..Default::default()
    };
    let mut dv_config: Option<DolbyVisionConfig> = None;
    let mut seen_stream_pids = HashSet::<u16>::new();
    let mut first_pcr: Option<u64> = None;
    let mut last_head_pcr: Option<u64> = None;

    // 第一遍：收集 PAT 中的 PMT PID 与首部 PCR
    for pkt_slice in iter_ts_packets(head, stride, sync_offset) {
        let pkt = Packet::new(pkt_slice);
        if let Some(pcr) = extract_pcr(&pkt) {
            if first_pcr.is_none() {
                first_pcr = Some(pcr);
            }
            last_head_pcr = Some(pcr);
        }
        if pkt.pid() == Pid::PAT {
            if let Some(section) = extract_psi_section(&pkt) {
                let pat = PatSection::new(section);
                for program in pat.programs() {
                    if let mpeg2ts_reader::psi::pat::ProgramDescriptor::Program { pid, .. } =
                        program
                    {
                        pmt_pids.insert(u16::from(pid));
                    }
                }
            }
        }
    }

    // 第二遍：解析 PMT 轨道清单与注册描述符（含 Blu-ray Dolby Vision / AC-3 / DTS / TrueHD / PGS）
    if !pmt_pids.is_empty() {
        for pkt_slice in iter_ts_packets(head, stride, sync_offset) {
            let pkt = Packet::new(pkt_slice);
            if !pmt_pids.contains(&u16::from(pkt.pid())) {
                continue;
            }
            let Some(section) = extract_psi_section(&pkt) else {
                continue;
            };
            let Ok(pmt) = PmtSection::from_bytes(section) else {
                continue;
            };
            for st in pmt.streams() {
                let elem_pid = u16::from(st.elementary_pid());
                if !seen_stream_pids.insert(elem_pid) {
                    continue;
                }
                let (kind_opt, codec, is_dv, stream_dv_cfg) = classify_stream(&st);
                let Some(kind) = kind_opt else {
                    continue;
                };
                if is_dv && kind == StreamKind::Video {
                    info.hdr = HdrFormat::DolbyVision;
                    if dv_config.is_none() {
                        dv_config = stream_dv_cfg;
                    }
                }
                let idx = (info.streams.len() + 1) as i32;
                let stream = MediaStreamInfo {
                    index: idx,
                    kind,
                    codec,
                    language: None,
                    title: None,
                    width: None,
                    height: None,
                    channels: None,
                    is_default: idx == 1,
                    is_forced: false,
                    is_external: false,
                    external_path: None,
                };
                if kind == StreamKind::Video {
                    promote_primary_video(&mut info, &stream);
                }
                info.streams.push(stream);
            }
            if !info.streams.is_empty() {
                break;
            }
        }
    }

    // 利用尾部 PCR 与首部 PCR 计算精准时长（PCR 基准时钟 90 kHz）
    let last_pcr = tail
        .and_then(|t| find_last_pcr(t, stride))
        .or(last_head_pcr);
    if let (Some(start), Some(end)) = (first_pcr, last_pcr) {
        let delta_90khz = if end >= start {
            end - start
        } else {
            // 处理 33-bit PCR 回绕
            ((1u64 << 33) - start) + end
        };
        info.duration_ms = delta_90khz / 90;
    }

    (!info.streams.is_empty() || info.duration_ms > 0).then_some((info, dv_config))
}

fn detect_packet_layout(buf: &[u8]) -> Option<(usize, usize)> {
    // 1. 标准 188B TS
    if buf.len() >= TS_PACKET_SIZE * 3 {
        for offset in 0..TS_PACKET_SIZE.min(buf.len().saturating_sub(TS_PACKET_SIZE * 2)) {
            if buf[offset] == SYNC_BYTE
                && buf[offset + TS_PACKET_SIZE] == SYNC_BYTE
                && buf[offset + TS_PACKET_SIZE * 2] == SYNC_BYTE
            {
                return Some((TS_PACKET_SIZE, offset));
            }
        }
    }
    // 2. 蓝光 BDAV 192B M2TS（4B 时间戳 + 0x47）
    if buf.len() >= M2TS_PACKET_SIZE * 3 {
        for offset in 0..M2TS_PACKET_SIZE.min(buf.len().saturating_sub(M2TS_PACKET_SIZE * 2)) {
            if buf[offset] == SYNC_BYTE
                && buf[offset + M2TS_PACKET_SIZE] == SYNC_BYTE
                && buf[offset + M2TS_PACKET_SIZE * 2] == SYNC_BYTE
            {
                return Some((M2TS_PACKET_SIZE, offset));
            }
        }
    }
    None
}

fn iter_ts_packets(buf: &[u8], stride: usize, start_offset: usize) -> impl Iterator<Item = &[u8]> {
    let mut pos = start_offset;
    std::iter::from_fn(move || {
        while pos + TS_PACKET_SIZE <= buf.len() {
            let slice = &buf[pos..pos + TS_PACKET_SIZE];
            pos += stride;
            if slice[0] == SYNC_BYTE {
                return Some(slice);
            }
        }
        None
    })
}

fn find_last_pcr(buf: &[u8], stride: usize) -> Option<u64> {
    let (_, sync_offset) = detect_packet_layout(buf)?;
    let mut last = None;
    for pkt_slice in iter_ts_packets(buf, stride, sync_offset) {
        let pkt = Packet::new(pkt_slice);
        if let Some(pcr) = extract_pcr(&pkt) {
            last = Some(pcr);
        }
    }
    last
}

/// 从 TS Adaptation Field 提取 33-bit PCR 基准（单位 90 kHz）。
fn extract_pcr(pkt: &Packet<'_>) -> Option<u64> {
    let af = pkt.adaptation_field()?;
    let pcr = af.pcr().ok()?;
    Some(pcr.base())
}

/// 从单包 PSI（PAT / PMT）提取语法段体（去除 5 字节 section_syntax_header 与末尾 4 字节 CRC32）。
fn extract_psi_section<'a>(pkt: &'a Packet<'a>) -> Option<&'a [u8]> {
    if !pkt.payload_unit_start_indicator() {
        return None;
    }
    let payload = pkt.payload()?;
    let pointer = usize::from(*payload.first()?);
    let table_start = 1 + pointer;
    let section = payload.get(table_start..)?;
    if section.len() < 8 {
        return None;
    }
    let section_len = usize::from(u16::from(section[1] & 0x0F) << 8 | u16::from(section[2]));
    let total = 3 + section_len;
    if total > section.len() || total < 12 {
        return None;
    }
    // 跳过 3 字节通用头 + 5 字节 SectionSyntaxHeader，截掉末尾 4 字节 CRC32
    Some(&section[8..total - 4])
}

fn classify_stream(
    st: &mpeg2ts_reader::psi::pmt::StreamInfo<'_>,
) -> (Option<StreamKind>, String, bool, Option<DolbyVisionConfig>) {
    let mut is_dv = false;
    let mut dv_cfg: Option<DolbyVisionConfig> = None;
    let mut reg_fids: Vec<FormatIdentifier> = Vec::new();

    for desc in st.descriptors::<CoreDescriptors<'_>>().flatten() {
        if let CoreDescriptors::Registration(reg) = desc {
            let fid = reg.format_identifier();
            if fid == FormatIdentifier::from(&b"DOVI"[..])
                || fid == FormatIdentifier::from(&b"dovi"[..])
            {
                is_dv = true;
            } else {
                reg_fids.push(fid);
            }
        }
    }
    for raw_desc in st.descriptors::<RawDescriptor<'_>>().flatten() {
        if raw_desc.tag == DOVI_DESCRIPTOR_TAG {
            if let Some(parsed) = DolbyVisionConfig::parse_ts_descriptor(raw_desc.payload) {
                is_dv = true;
                if dv_cfg.is_none() {
                    dv_cfg = Some(parsed);
                }
            }
        }
    }

    let raw = st.stream_type().0;
    match st.stream_type() {
        StreamType::H265 => (Some(StreamKind::Video), "hevc".to_string(), is_dv, dv_cfg),
        StreamType::H264 => (Some(StreamKind::Video), "h264".to_string(), is_dv, dv_cfg),
        StreamType::H262 | StreamType::ISO_11172_VIDEO => {
            (Some(StreamKind::Video), "mpeg2".to_string(), is_dv, dv_cfg)
        }
        StreamType::ADTS | StreamType::LATM => {
            (Some(StreamKind::Audio), "aac".to_string(), false, None)
        }
        StreamType::ISO_11172_AUDIO | StreamType::ISO_138183_AUDIO => {
            (Some(StreamKind::Audio), "mp3".to_string(), false, None)
        }
        StreamType::ATSC_DOLBY_DIGITAL_AUDIO => {
            (Some(StreamKind::Audio), "ac3".to_string(), false, None)
        }
        // Blu-ray / ATSC 常见扩展流类型：
        // 0x80 LPCM, 0x82/0x85/0x86 DTS/DTS-HD, 0x83 TrueHD, 0x84/0x87 E-AC-3, 0x90 PGS 字幕
        _ => match raw {
            0x80 => (Some(StreamKind::Audio), "pcm".to_string(), false, None),
            0x82 | 0x85 | 0x86 => (Some(StreamKind::Audio), "dts".to_string(), false, None),
            0x83 => (Some(StreamKind::Audio), "truehd".to_string(), false, None),
            0x84 | 0x87 => (Some(StreamKind::Audio), "eac3".to_string(), false, None),
            0x90 => (Some(StreamKind::Subtitle), "pgs".to_string(), false, None),
            0x06 => {
                let has_fid = |tag: &[u8; 4]| reg_fids.contains(&FormatIdentifier::from(&tag[..]));
                if has_fid(b"AC-3") {
                    (Some(StreamKind::Audio), "ac3".to_string(), false, None)
                } else if has_fid(b"EAC3") {
                    (Some(StreamKind::Audio), "eac3".to_string(), false, None)
                } else if has_fid(b"DTS1") || has_fid(b"DTS2") || has_fid(b"DTS3") {
                    (Some(StreamKind::Audio), "dts".to_string(), false, None)
                } else if has_fid(b"HEVC") {
                    (Some(StreamKind::Video), "hevc".to_string(), is_dv, dv_cfg)
                } else if has_fid(b"AV01") {
                    (Some(StreamKind::Video), "av1".to_string(), is_dv, dv_cfg)
                } else {
                    (None, String::new(), false, None)
                }
            }
            _ => (None, String::new(), false, None),
        },
    }
}

#[cfg(test)]
pub(crate) mod tests {
    fn make_ts_packet(pid: u16, pusi: bool, pcr_base: Option<u64>, payload: &[u8]) -> [u8; 188] {
        let mut pkt = [0xFFu8; 188];
        pkt[0] = 0x47;
        pkt[1] = (if pusi { 0x40 } else { 0 }) | (((pid >> 8) as u8) & 0x1F);
        pkt[2] = (pid & 0xFF) as u8;

        let mut idx = 4;
        if let Some(base) = pcr_base {
            pkt[3] = if payload.is_empty() { 0x20 } else { 0x30 };
            pkt[4] = if payload.is_empty() { 183 } else { 7 }; // adaptation field length
            pkt[5] = 0x10; // PCR flag
            pkt[6] = ((base >> 25) & 0xFF) as u8;
            pkt[7] = ((base >> 17) & 0xFF) as u8;
            pkt[8] = ((base >> 9) & 0xFF) as u8;
            pkt[9] = ((base >> 1) & 0xFF) as u8;
            pkt[10] = (((base & 1) << 7) as u8) | 0x7E;
            pkt[11] = 0;
            idx = 12;
        } else {
            pkt[3] = 0x10; // payload only
        }

        if !payload.is_empty() {
            let copy_len = payload.len().min(188 - idx);
            pkt[idx..idx + copy_len].copy_from_slice(&payload[..copy_len]);
        }
        pkt
    }

    fn wrap_m2ts(ts: &[u8; 188]) -> Vec<u8> {
        let mut out = Vec::with_capacity(192);
        out.extend_from_slice(&[0, 0, 0, 0]);
        out.extend_from_slice(ts);
        out
    }

    pub(crate) fn build_sample_ts_head_tail() -> (Vec<u8>, Vec<u8>) {
        // PAT: program 1 -> PMT PID 0x0100
        let pat_section = [
            0x00, // pointer_field
            0x00, // table_id PAT
            0xB0, 0x0D, // section_length = 13 (5 syntax + 4 prog + 4 crc)
            0x00, 0x01, // transport_stream_id
            0xC1, // version 0, current_next = 1
            0x00, 0x00, // section_number, last_section_number
            0x00, 0x01, // program_number = 1
            0xE1, 0x00, // PMT PID = 0x0100
            0x00, 0x00, 0x00, 0x00, // dummy CRC
        ];

        // PMT: PCR PID 0x1011, streams: HEVC (0x24) PID 0x1011 + AC3 (0x81) PID 0x1100
        let pmt_section = [
            0x00, // pointer_field
            0x02, // table_id PMT
            0xB0, 0x17, // section_length = 23 (5 syntax + 4 hdr + 10 streams + 4 crc)
            0x00, 0x01, // program_number = 1
            0xC1, 0x00, 0x00, 0xF0, 0x11, // PCR PID = 0x1011
            0xF0, 0x00, // program_info_length = 0
            0x24, 0xF0, 0x11, 0xF0, 0x00, // HEVC video
            0x81, 0xF1, 0x00, 0xF0, 0x00, // AC-3 audio
            0x00, 0x00, 0x00, 0x00, // dummy CRC
        ];

        let mut head = Vec::new();
        head.extend(wrap_m2ts(&make_ts_packet(0x0000, true, None, &pat_section)));
        head.extend(wrap_m2ts(&make_ts_packet(0x0100, true, None, &pmt_section)));
        // Start PCR = 90_000 (1s)
        head.extend(wrap_m2ts(&make_ts_packet(0x1011, false, Some(90_000), &[])));

        let mut tail = Vec::new();
        // End PCR = 90_000 + 120 * 90_000 = 10_890_000 (+120s)
        tail.extend(wrap_m2ts(&make_ts_packet(
            0x1011,
            false,
            Some(10_890_000),
            &[],
        )));
        tail.extend(wrap_m2ts(&make_ts_packet(0x1011, false, None, &[])));
        tail.extend(wrap_m2ts(&make_ts_packet(0x1011, false, None, &[])));

        (head, tail)
    }

    fn build_single_stream_pmt_ts(stream_type: u8, descriptors: &[u8]) -> (Vec<u8>, Vec<u8>) {
        let pat_section = [
            0x00, 0x00, 0xB0, 0x0D, 0x00, 0x01, 0xC1, 0x00, 0x00, 0x00, 0x01, 0xE1, 0x00, 0x00,
            0x00, 0x00, 0x00,
        ];

        let mut pmt_body = vec![
            0x00,
            0x01, // program_number
            0xC1,
            0x00,
            0x00,
            0xF0,
            0x11, // PCR PID = 0x1011
            0xF0,
            0x00, // program_info_length = 0
            stream_type,
            0xF0,
            0x11,
            0xF0 | (((descriptors.len() >> 8) as u8) & 0x0F),
            (descriptors.len() & 0xFF) as u8,
        ];
        pmt_body.extend_from_slice(descriptors);
        let section_len = pmt_body.len() + 4; // + CRC32
        let mut pmt_section = vec![
            0x00, // pointer_field
            0x02, // table_id PMT
            0xB0 | (((section_len >> 8) as u8) & 0x0F),
            (section_len & 0xFF) as u8,
        ];
        pmt_section.extend_from_slice(&pmt_body);
        pmt_section.extend_from_slice(&[0, 0, 0, 0]); // dummy CRC

        let mut head = Vec::new();
        head.extend(wrap_m2ts(&make_ts_packet(0x0000, true, None, &pat_section)));
        head.extend(wrap_m2ts(&make_ts_packet(0x0100, true, None, &pmt_section)));
        head.extend(wrap_m2ts(&make_ts_packet(0x1011, false, Some(90_000), &[])));

        let mut tail = Vec::new();
        tail.extend(wrap_m2ts(&make_ts_packet(
            0x1011,
            false,
            Some(990_000),
            &[],
        )));
        tail.extend(wrap_m2ts(&make_ts_packet(0x1011, false, None, &[])));
        tail.extend(wrap_m2ts(&make_ts_packet(0x1011, false, None, &[])));

        (head, tail)
    }

    pub(crate) fn build_ts_with_unresolved_dv_stream() -> (Vec<u8>, Vec<u8>) {
        // stream_type 0x06 (private data) with registration descriptor "DOVI" -> kind_opt is None.
        let desc = [0x05, 0x04, b'D', b'O', b'V', b'I'];
        build_single_stream_pmt_ts(0x06, &desc)
    }

    pub(crate) fn build_ts_with_dovi_0xb0_descriptor(dv_payload: &[u8]) -> (Vec<u8>, Vec<u8>) {
        let mut desc = vec![0xB0, dv_payload.len() as u8];
        desc.extend_from_slice(dv_payload);
        build_single_stream_pmt_ts(0x24, &desc)
    }

    pub(crate) fn build_ts_0x06_with_codec_then_dovi(
        codec_fid: &[u8; 4],
        dv_payload: &[u8],
    ) -> (Vec<u8>, Vec<u8>) {
        let mut desc = Vec::new();
        // Registration descriptor for HEVC/AV01 first
        desc.extend_from_slice(&[0x05, 0x04]);
        desc.extend_from_slice(codec_fid);
        // Followed by DOVI registration descriptor (previously clobbered reg_fid)
        desc.extend_from_slice(&[0x05, 0x04, b'D', b'O', b'V', b'I']);
        // Followed by 0xB0 Dolby Vision video stream descriptor
        desc.push(0xB0);
        desc.push(dv_payload.len() as u8);
        desc.extend_from_slice(dv_payload);
        build_single_stream_pmt_ts(0x06, &desc)
    }
}
