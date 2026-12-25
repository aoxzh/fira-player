// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 进度条缩略图预览解析器：BIF（`.bif`）二进制索引与 WebVTT / Jellyfin Trickplay 雪碧图（PLY-09）。
//!
//! 同时支持整文件内存零拷贝查询与基于 [`Vfs::read_range`] 的远端按需拉取（仅读 64B 文件头 + 索引表，
//! 悬停时按需只拉取单帧 JPEG 字节区间，绝不整文件下载）。

use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result};
use fira_vfs::{Vfs, VfsPath};
use std::ops::Range;

/// BIF 二进制文件魔数（`\x89BIF\r\n\x1a\n`）。
pub const BIF_MAGIC: [u8; 8] = [0x89, b'B', b'I', b'F', b'\r', b'\n', 0x1a, b'\n'];
/// BIF 固定头部长度（64 字节）。
pub const BIF_HEADER_SIZE: usize = 64;
/// 单条 BIF 索引项长度（timestamp `u32` + byte offset `u32` = 8 字节）。
pub const BIF_INDEX_ENTRY_SIZE: usize = 8;
/// BIF 索引表结束哨兵时间戳标记（`0xFFFF_FFFF`）。
pub const BIF_END_OF_TABLE_TIMESTAMP: u32 = u32::MAX;
/// 防御性最大帧数上限，避免损坏文件引发超大内存分配。
const MAX_BIF_IMAGES: u32 = 500_000;

/// BIF 文件头元数据。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BifHeader {
    /// 格式版本号（通常为 0）。
    pub version: u32,
    /// 包含的缩略图帧总数。
    pub image_count: u32,
    /// 时间戳倍率（毫秒；文件头为 0 时按规范默认 1000 ms）。
    pub timestamp_multiplier_ms: u32,
}

impl BifHeader {
    /// 从至少 64 字节的头部缓冲区解析 [`BifHeader`]。
    pub fn parse(bytes: &[u8]) -> Result<Self> {
        if bytes.len() < BIF_HEADER_SIZE {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!(
                    "bif: header too short ({} < {BIF_HEADER_SIZE} bytes)",
                    bytes.len()
                ),
            ));
        }
        if bytes[..8] != BIF_MAGIC {
            return Err(FiraError::new(
                ErrorCode::Decode,
                "bif: invalid magic bytes",
            ));
        }

        let version = read_u32_le(bytes, 8)?;
        let image_count = read_u32_le(bytes, 12)?;
        if image_count > MAX_BIF_IMAGES {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bif: image_count {image_count} exceeds safety limit {MAX_BIF_IMAGES}"),
            ));
        }
        let raw_multiplier = read_u32_le(bytes, 16)?;
        let timestamp_multiplier_ms = if raw_multiplier == 0 {
            1000
        } else {
            raw_multiplier
        };

        Ok(Self {
            version,
            image_count,
            timestamp_multiplier_ms,
        })
    }

    /// 返回索引表在文件中的字节区间（供 [`Vfs::read_range`] 仅读取索引而不拉取整片 JPEG 数据）。
    pub fn index_byte_range(&self) -> Range<u64> {
        let entries = u64::from(self.image_count) + 1;
        let len = entries.saturating_mul(BIF_INDEX_ENTRY_SIZE as u64);
        (BIF_HEADER_SIZE as u64)..(BIF_HEADER_SIZE as u64).saturating_add(len)
    }

    /// 返回「文件头 + 索引表」合计字节长度。
    pub fn header_and_index_size(&self) -> u64 {
        self.index_byte_range().end
    }
}

/// BIF 索引表中的单帧定位条目。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BifFrameEntry {
    /// 该缩略图对应的视频时间戳（毫秒）。
    pub timestamp_ms: u64,
    /// 该帧 JPEG 在 `.bif` 文件中的起始偏移（字节）。
    pub byte_offset: u64,
    /// 该帧 JPEG 长度（字节）。
    pub byte_len: u64,
}

impl BifFrameEntry {
    /// 返回该帧在 `.bif` 文件中的字节区间（可直接传给 [`Vfs::read_range`]）。
    pub fn byte_range(&self) -> Range<u64> {
        self.byte_offset..self.byte_offset.saturating_add(self.byte_len)
    }
}

/// 已解析的 BIF 头部与帧索引表（不持有 JPEG 载荷，适合长驻内存或配合远端 `Vfs::read_range`）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BifIndex {
    /// 文件头。
    pub header: BifHeader,
    /// 按时间戳升序排列的帧索引。
    pub frames: Vec<BifFrameEntry>,
}

impl BifIndex {
    /// 从包含「64 字节头 + 完整索引表」的缓冲区解析 [`BifIndex`]。
    pub fn parse_header_and_index(bytes: &[u8]) -> Result<Self> {
        let header = BifHeader::parse(bytes)?;
        let index_range = header.index_byte_range();
        let required = usize::try_from(index_range.end).map_err(|_| {
            FiraError::new(
                ErrorCode::Decode,
                "bif: index size overflows platform usize",
            )
        })?;
        if bytes.len() < required {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!(
                    "bif: truncated index table ({} < {required} bytes)",
                    bytes.len()
                ),
            ));
        }
        Self::parse_index_slice(header, &bytes[BIF_HEADER_SIZE..required])
    }

    /// 已知 [`BifHeader`] 后，从单独读取的索引表切片解析 [`BifIndex`]。
    pub fn parse_index_slice(header: BifHeader, index_bytes: &[u8]) -> Result<Self> {
        let count = header.image_count as usize;
        let expected_bytes = (count + 1)
            .checked_mul(BIF_INDEX_ENTRY_SIZE)
            .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bif: index table size overflow"))?;
        if index_bytes.len() < expected_bytes {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!(
                    "bif: index slice too short ({} < {expected_bytes} bytes)",
                    index_bytes.len()
                ),
            ));
        }

        let mut raw_entries: Vec<(u32, u32)> = Vec::with_capacity(count + 1);
        for i in 0..=count {
            let base = i * BIF_INDEX_ENTRY_SIZE;
            let ts = read_u32_le(index_bytes, base)?;
            let offset = read_u32_le(index_bytes, base + 4)?;
            raw_entries.push((ts, offset));
        }

        let sentinel = raw_entries[count];
        if sentinel.0 != BIF_END_OF_TABLE_TIMESTAMP {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!(
                    "bif: missing end-of-table sentinel 0xFFFFFFFF (got 0x{:08X})",
                    sentinel.0
                ),
            ));
        }

        let data_start = header.header_and_index_size();
        let multiplier = u64::from(header.timestamp_multiplier_ms);
        let mut frames = Vec::with_capacity(count);

        for i in 0..count {
            let (ts_units, start_off_u32) = raw_entries[i];
            let (_, end_off_u32) = raw_entries[i + 1];
            let start_off = u64::from(start_off_u32);
            let end_off = u64::from(end_off_u32);
            if start_off < data_start || end_off < start_off {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!(
                        "bif: invalid frame #{i} byte offsets ({start_off}..{end_off}, data_start={data_start})"
                    ),
                ));
            }
            frames.push(BifFrameEntry {
                timestamp_ms: u64::from(ts_units).saturating_mul(multiplier),
                byte_offset: start_off,
                byte_len: end_off - start_off,
            });
        }

        frames.sort_by_key(|f| f.timestamp_ms);
        Ok(Self { header, frames })
    }

    /// 二分查找最匹配给定时间戳（毫秒）的帧条目（取不超过 `timestamp_ms` 的最近帧，早于首帧时回退首帧）。
    pub fn lookup_frame_at(&self, timestamp_ms: u64) -> Option<&BifFrameEntry> {
        if self.frames.is_empty() {
            return None;
        }
        let pos = self
            .frames
            .partition_point(|f| f.timestamp_ms <= timestamp_ms);
        let idx = pos.saturating_sub(1);
        self.frames.get(idx)
    }
}

/// 内存零拷贝 BIF 档案视图（对所有帧偏移做完整边界校验）。
#[derive(Debug, Clone)]
pub struct BifArchive<'a> {
    data: &'a [u8],
    index: BifIndex,
}

impl<'a> BifArchive<'a> {
    /// 解析完整 BIF 字节流并校验每一帧 JPEG 区间均未越界。
    pub fn parse(data: &'a [u8]) -> Result<Self> {
        let index = BifIndex::parse_header_and_index(data)?;
        let total_len = data.len() as u64;
        for (i, frame) in index.frames.iter().enumerate() {
            let end = frame.byte_offset.saturating_add(frame.byte_len);
            if end > total_len {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!(
                        "bif: frame #{i} range {}..{end} exceeds buffer length {total_len}",
                        frame.byte_offset
                    ),
                ));
            }
        }
        Ok(Self { data, index })
    }

    /// 获取 BIF 文件头。
    pub fn header(&self) -> &BifHeader {
        &self.index.header
    }

    /// 获取全部帧索引条目。
    pub fn frames(&self) -> &[BifFrameEntry] {
        &self.index.frames
    }

    /// 获取内部 [`BifIndex`]。
    pub fn index(&self) -> &BifIndex {
        &self.index
    }

    /// 按帧序号零拷贝返回 JPEG 字节切片。
    pub fn jpeg_at_index(&self, idx: usize) -> Option<&'a [u8]> {
        let frame = self.index.frames.get(idx)?;
        let start = usize::try_from(frame.byte_offset).ok()?;
        let end = usize::try_from(frame.byte_offset.checked_add(frame.byte_len)?).ok()?;
        self.data.get(start..end)
    }

    /// 按播放时间戳（毫秒）二分查找并零拷贝返回对应 JPEG 字节切片。
    pub fn lookup_jpeg_at(&self, timestamp_ms: u64) -> Option<&'a [u8]> {
        let frame = self.index.lookup_frame_at(timestamp_ms)?;
        let start = usize::try_from(frame.byte_offset).ok()?;
        let end = usize::try_from(frame.byte_offset.checked_add(frame.byte_len)?).ok()?;
        self.data.get(start..end)
    }
}

/// 将 `(时间戳刻度, JPEG 字节)` 列表编码为标准 Roku/Jellyfin BIF 二进制字节流。
///
/// - `timestamp_multiplier_ms`：每个时间刻度对应的毫秒数（如 `10_000` 表示每 10 秒一帧；传 `0` 按规范视为 `1000`）；
/// - `frames`：按时间戳升序排列的 `(timestamp_unit, jpeg_bytes)` 切片。
pub fn encode_bif(timestamp_multiplier_ms: u32, frames: &[(u32, &[u8])]) -> Result<Vec<u8>> {
    if frames.len() > MAX_BIF_IMAGES as usize {
        return Err(FiraError::invalid(format!(
            "bif: frame count {} exceeds safety limit {MAX_BIF_IMAGES}",
            frames.len()
        )));
    }
    let multiplier = if timestamp_multiplier_ms == 0 {
        1000
    } else {
        timestamp_multiplier_ms
    };
    let count = u32::try_from(frames.len())
        .map_err(|_| FiraError::invalid("bif: frame count overflows u32"))?;

    let index_bytes = (frames.len() + 1)
        .checked_mul(BIF_INDEX_ENTRY_SIZE)
        .ok_or_else(|| FiraError::invalid("bif: index table size overflow"))?;
    let data_start = BIF_HEADER_SIZE
        .checked_add(index_bytes)
        .ok_or_else(|| FiraError::invalid("bif: header + index size overflow"))?;
    let total_payload: usize = frames
        .iter()
        .try_fold(0usize, |acc, (_, jpg)| acc.checked_add(jpg.len()))
        .ok_or_else(|| FiraError::invalid("bif: total JPEG payload overflows usize"))?;
    let total_len = data_start
        .checked_add(total_payload)
        .ok_or_else(|| FiraError::invalid("bif: total file size overflows usize"))?;
    if total_len > u32::MAX as usize {
        return Err(FiraError::invalid(
            "bif: total archive size exceeds 4 GiB BIF u32 offset limit",
        ));
    }

    let mut out = Vec::with_capacity(total_len);
    // 64-byte header
    out.extend_from_slice(&BIF_MAGIC);
    out.extend_from_slice(&0u32.to_le_bytes()); // version = 0
    out.extend_from_slice(&count.to_le_bytes());
    out.extend_from_slice(&multiplier.to_le_bytes());
    out.resize(BIF_HEADER_SIZE, 0);

    // Index table: N entries + 0xFFFFFFFF end sentinel
    let mut offset = data_start as u32;
    for &(ts_unit, jpg) in frames {
        out.extend_from_slice(&ts_unit.to_le_bytes());
        out.extend_from_slice(&offset.to_le_bytes());
        offset = offset
            .checked_add(jpg.len() as u32)
            .ok_or_else(|| FiraError::invalid("bif: frame offset overflow"))?;
    }
    out.extend_from_slice(&BIF_END_OF_TABLE_TIMESTAMP.to_le_bytes());
    out.extend_from_slice(&offset.to_le_bytes());

    // Concatenated JPEG payloads
    for &(_, jpg) in frames {
        out.extend_from_slice(jpg);
    }
    Ok(out)
}

/// 将等间隔采样的 JPEG 帧序列编码为标准 BIF 二进制字节流（第 `i` 帧时间戳为 `i * interval_ms`）。
pub fn encode_bif_from_frames(interval_ms: u32, jpeg_frames: &[Vec<u8>]) -> Result<Vec<u8>> {
    let multiplier = interval_ms.max(1);
    let pairs: Vec<(u32, &[u8])> = jpeg_frames
        .iter()
        .enumerate()
        .map(|(idx, bytes)| (idx as u32, bytes.as_slice()))
        .collect();
    encode_bif(multiplier, &pairs)
}

/// 通过 [`Vfs::read_range`] 仅读取远端 `.bif` 的头部与索引表（不拉取 JPEG 载荷）。
pub async fn read_bif_index_vfs(vfs: &dyn Vfs, path: &VfsPath) -> Result<BifIndex> {
    let header_bytes = vfs.read_range(path, 0..BIF_HEADER_SIZE as u64).await?;
    let header = BifHeader::parse(&header_bytes)?;
    let index_range = header.index_byte_range();
    let index_bytes = vfs.read_range(path, index_range).await?;
    BifIndex::parse_index_slice(header, &index_bytes)
}

/// 配合 [`read_bif_index_vfs`] 按需仅拉取指定时间点对应的单帧 JPEG 字节。
pub async fn read_bif_jpeg_at_vfs(
    vfs: &dyn Vfs,
    path: &VfsPath,
    index: &BifIndex,
    timestamp_ms: u64,
) -> Result<Option<Bytes>> {
    let Some(frame) = index.lookup_frame_at(timestamp_ms) else {
        return Ok(None);
    };
    if frame.byte_len == 0 {
        return Ok(Some(Bytes::new()));
    }
    let jpeg = vfs.read_range(path, frame.byte_range()).await?;
    Ok(Some(jpeg))
}

/// WebVTT / Jellyfin Trickplay 雪碧图单条缩略图定位。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrickplaySpriteCue {
    /// 生效起始时间（毫秒）。
    pub start_ms: u64,
    /// 生效结束时间（毫秒）。
    pub end_ms: u64,
    /// 雪碧图相对路径或 URL（如 `tiles_0.jpg`）。
    pub image_path: String,
    /// 裁剪起点 X（像素）。
    pub x: u32,
    /// 裁剪起点 Y（像素）。
    pub y: u32,
    /// 裁剪宽度（像素）。
    pub width: u32,
    /// 裁剪高度（像素）。
    pub height: u32,
}

/// 已解析的 WebVTT Trickplay 缩略图时间表。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TrickplaySheet {
    /// 按起始时间升序排列的雪碧图定位条目。
    pub cues: Vec<TrickplaySpriteCue>,
}

impl TrickplaySheet {
    /// 查找给定播放时间戳（毫秒）对应的雪碧图裁剪条目。
    pub fn lookup_sprite_at(&self, timestamp_ms: u64) -> Option<&TrickplaySpriteCue> {
        lookup_sprite_at(&self.cues, timestamp_ms)
    }
}

/// 解析 WebVTT / Jellyfin Trickplay 雪碧图清单（如 `00:00:10.000 --> 00:00:20.000` + `tiles_0.jpg#xywh=320,180,320,180`）。
pub fn parse_trickplay_vtt(vtt: &str) -> Result<TrickplaySheet> {
    let text = vtt.strip_prefix('\u{FEFF}').unwrap_or(vtt);
    let lines: Vec<&str> = text.lines().collect();
    let mut cues = Vec::new();
    let mut i = 0;

    while i < lines.len() {
        let line = lines[i].trim();
        i += 1;

        if line.is_empty() || line.starts_with("WEBVTT") {
            continue;
        }
        if line.starts_with("NOTE") || line.starts_with("STYLE") || line.starts_with("REGION") {
            while i < lines.len() && !lines[i].trim().is_empty() {
                i += 1;
            }
            continue;
        }

        // 检查当前行是否为时间轴行，若不是则可能是可选的 Cue ID，尝试下一行
        let timing_line = if line.contains("-->") {
            line
        } else if i < lines.len() && lines[i].contains("-->") {
            let next = lines[i].trim();
            i += 1;
            next
        } else {
            continue;
        };

        let Some((start_ms, end_ms)) = parse_vtt_timing_line(timing_line) else {
            continue;
        };

        // 收集该 cue 对应的载荷行直到空行
        while i < lines.len() {
            let payload = lines[i].trim();
            i += 1;
            if payload.is_empty() {
                break;
            }
            if let Some((image_path, x, y, width, height)) = parse_xywh_reference(payload) {
                cues.push(TrickplaySpriteCue {
                    start_ms,
                    end_ms,
                    image_path,
                    x,
                    y,
                    width,
                    height,
                });
            }
        }
    }

    cues.sort_by_key(|c| c.start_ms);
    Ok(TrickplaySheet { cues })
}

/// 在已按 `start_ms` 升序排列的雪碧图切片中二分查找指定时间戳对应的条目。
pub fn lookup_sprite_at(
    cues: &[TrickplaySpriteCue],
    timestamp_ms: u64,
) -> Option<&TrickplaySpriteCue> {
    if cues.is_empty() {
        return None;
    }
    let pos = cues.partition_point(|c| c.start_ms <= timestamp_ms);
    if pos == 0 {
        return cues.first();
    }
    let candidate = &cues[pos - 1];
    if timestamp_ms < candidate.end_ms || pos == cues.len() {
        Some(candidate)
    } else {
        // 落在相邻两条 cue 的微小间隙时返回最近的前一条
        Some(candidate)
    }
}

fn parse_vtt_timing_line(line: &str) -> Option<(u64, u64)> {
    let (left, right) = line.split_once("-->")?;
    let start_token = left.split_whitespace().next()?;
    let end_token = right.split_whitespace().next()?;
    let start_ms = parse_vtt_timestamp_ms(start_token)?;
    let end_ms = parse_vtt_timestamp_ms(end_token)?;
    (end_ms > start_ms).then_some((start_ms, end_ms))
}

fn parse_vtt_timestamp_ms(raw: &str) -> Option<u64> {
    let clean = raw.trim().replace(',', ".");
    let (hms, frac_ms) = if let Some((main, frac)) = clean.split_once('.') {
        let digits: String = frac.chars().take_while(|c| c.is_ascii_digit()).collect();
        let ms = match digits.len() {
            0 => 0,
            1 => digits.parse::<u64>().ok()? * 100,
            2 => digits.parse::<u64>().ok()? * 10,
            _ => digits[..3].parse::<u64>().ok()?,
        };
        (main, ms)
    } else {
        (clean.as_str(), 0)
    };

    let parts: Vec<&str> = hms.split(':').collect();
    let (h, m, s): (u64, u64, u64) = match parts.len() {
        2 => (0, parts[0].parse().ok()?, parts[1].parse().ok()?),
        3 => (
            parts[0].parse().ok()?,
            parts[1].parse().ok()?,
            parts[2].parse().ok()?,
        ),
        _ => return None,
    };

    h.checked_mul(3600)?
        .checked_add(m.checked_mul(60)?)?
        .checked_add(s)?
        .checked_mul(1000)?
        .checked_add(frac_ms)
}

fn parse_xywh_reference(payload: &str) -> Option<(String, u32, u32, u32, u32)> {
    let (path_part, fragment) = payload.split_once('#')?;
    let image_path = path_part.trim();
    if image_path.is_empty() {
        return None;
    }

    // 支持 `xywh=320,180,320,180` 以及 `xywh=pixel:320,180,320,180`
    let xywh_value = fragment
        .split('&')
        .find_map(|pair| pair.strip_prefix("xywh="))?;
    let coords_raw = xywh_value
        .strip_prefix("pixel:")
        .unwrap_or(xywh_value)
        .trim();
    let nums: Vec<u32> = coords_raw
        .split(',')
        .map(|s| s.trim().parse::<u32>())
        .collect::<std::result::Result<Vec<_>, _>>()
        .ok()?;
    if nums.len() != 4 || nums[2] == 0 || nums[3] == 0 {
        return None;
    }
    Some((image_path.to_string(), nums[0], nums[1], nums[2], nums[3]))
}

fn read_u32_le(bytes: &[u8], offset: usize) -> Result<u32> {
    let slice = bytes
        .get(offset..offset + 4)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bif: unexpected EOF reading u32"))?;
    Ok(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_vfs::LocalVfs;

    fn build_synthetic_bif(multiplier_ms: u32, frames: &[(u32, &[u8])]) -> Vec<u8> {
        let count = frames.len() as u32;
        let data_start = BIF_HEADER_SIZE + (frames.len() + 1) * BIF_INDEX_ENTRY_SIZE;
        let total_payload: usize = frames.iter().map(|(_, b)| b.len()).sum();
        let mut buf = Vec::with_capacity(data_start + total_payload);

        // 64B header
        buf.extend_from_slice(&BIF_MAGIC);
        buf.extend_from_slice(&0u32.to_le_bytes()); // version
        buf.extend_from_slice(&count.to_le_bytes());
        buf.extend_from_slice(&multiplier_ms.to_le_bytes());
        buf.resize(BIF_HEADER_SIZE, 0);

        // Index table + sentinel
        let mut offset = data_start as u32;
        for &(ts, payload) in frames {
            buf.extend_from_slice(&ts.to_le_bytes());
            buf.extend_from_slice(&offset.to_le_bytes());
            offset += payload.len() as u32;
        }
        buf.extend_from_slice(&BIF_END_OF_TABLE_TIMESTAMP.to_le_bytes());
        buf.extend_from_slice(&offset.to_le_bytes());

        // Payloads
        for &(_, payload) in frames {
            buf.extend_from_slice(payload);
        }
        buf
    }

    #[test]
    fn parses_valid_bif_and_binary_searches_start_middle_end() {
        let f0: &[u8] = &[0xFF, 0xD8, 0x01, 0xFF, 0xD9];
        let f1: &[u8] = &[0xFF, 0xD8, 0x02, 0x02, 0xFF, 0xD9];
        let f2: &[u8] = &[0xFF, 0xD8, 0x03, 0x03, 0x03, 0xFF, 0xD9];

        // multiplier = 0 -> defaults to 1000ms per BIF spec
        let bif_bytes = build_synthetic_bif(0, &[(0, f0), (10, f1), (20, f2)]);
        let archive = BifArchive::parse(&bif_bytes).expect("valid bif");

        assert_eq!(archive.header().version, 0);
        assert_eq!(archive.header().image_count, 3);
        assert_eq!(archive.header().timestamp_multiplier_ms, 1000);
        assert_eq!(archive.frames().len(), 3);

        // Start, boundary, middle, end
        assert_eq!(archive.lookup_jpeg_at(0), Some(f0));
        assert_eq!(archive.lookup_jpeg_at(9_999), Some(f0));
        assert_eq!(archive.lookup_jpeg_at(10_000), Some(f1));
        assert_eq!(archive.lookup_jpeg_at(15_500), Some(f1));
        assert_eq!(archive.lookup_jpeg_at(20_000), Some(f2));
        assert_eq!(archive.lookup_jpeg_at(999_000), Some(f2));
    }

    #[test]
    fn rejects_corrupted_bif_buffers() {
        // Bad magic
        assert!(BifArchive::parse(&[0u8; 80]).is_err());

        // Truncated header
        assert!(BifArchive::parse(&BIF_MAGIC).is_err());

        // Truncated JPEG payload (index claims bytes beyond EOF)
        let mut valid = build_synthetic_bif(1000, &[(0, &[0xFF, 0xD8, 0xFF, 0xD9])]);
        valid.pop();
        assert!(BifArchive::parse(&valid).is_err());

        // Corrupted sentinel
        let mut bad_sentinel = build_synthetic_bif(1000, &[(0, &[1, 2, 3])]);
        let sentinel_off = BIF_HEADER_SIZE + BIF_INDEX_ENTRY_SIZE;
        bad_sentinel[sentinel_off..sentinel_off + 4].copy_from_slice(&42u32.to_le_bytes());
        assert!(BifArchive::parse(&bad_sentinel).is_err());
    }

    #[tokio::test]
    async fn vfs_bif_range_reader_fetches_index_and_single_frame() {
        let dir = std::env::temp_dir().join(format!("fira_bif_vfs_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        let f0: &[u8] = b"JPEG-FRAME-0";
        let f1: &[u8] = b"JPEG-FRAME-1-LONGER";
        let bif_bytes = build_synthetic_bif(5000, &[(0, f0), (2, f1)]);
        std::fs::write(dir.join("movie-320.bif"), &bif_bytes).expect("write bif");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let path = VfsPath::parse("movie-320.bif").expect("path");
        let index = read_bif_index_vfs(&vfs, &path).await.expect("read index");
        assert_eq!(index.frames.len(), 2);
        assert_eq!(index.frames[1].timestamp_ms, 10_000);

        let fetched = read_bif_jpeg_at_vfs(&vfs, &path, &index, 12_500)
            .await
            .expect("fetch frame")
            .expect("frame exists");
        assert_eq!(fetched.as_ref(), f1);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn parses_webvtt_trickplay_sprite_sheet_and_looks_up_coordinates() {
        let vtt = "\u{FEFF}WEBVTT\r\n\r\n\
NOTE Jellyfin trickplay sprite sheet\r\n\r\n\
1\r\n\
00:00:00.000 --> 00:00:10.000\r\n\
tiles_0.jpg#xywh=0,0,320,180\r\n\r\n\
00:00:10.000 --> 00:00:20.000\r\n\
tiles_0.jpg#xywh=320,0,320,180\r\n\r\n\
00:20.000 --> 00:30.000 align:start\r\n\
320/tiles_1.jpg#xywh=pixel:320,180,320,180\r\n";

        let sheet = parse_trickplay_vtt(vtt).expect("parse vtt");
        assert_eq!(sheet.cues.len(), 3);

        let c0 = sheet.lookup_sprite_at(0).expect("c0");
        assert_eq!(c0.image_path, "tiles_0.jpg");
        assert_eq!((c0.x, c0.y, c0.width, c0.height), (0, 0, 320, 180));

        let c1 = sheet.lookup_sprite_at(14_999).expect("c1");
        assert_eq!(c1.image_path, "tiles_0.jpg");
        assert_eq!((c1.x, c1.y, c1.width, c1.height), (320, 0, 320, 180));

        let c2 = sheet.lookup_sprite_at(25_000).expect("c2");
        assert_eq!(c2.image_path, "320/tiles_1.jpg");
        assert_eq!((c2.x, c2.y, c2.width, c2.height), (320, 180, 320, 180));
    }

    #[test]
    fn encode_bif_roundtrips_through_archive_parser() {
        let frames = vec![
            vec![0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0xFF, 0xD9],
            vec![0xFF, 0xD8, 0xFF, 0xE0, 0x02, 0x03, 0xFF, 0xD9],
            vec![0xFF, 0xD8, 0xFF, 0xE0, 0x04, 0x05, 0x06, 0xFF, 0xD9],
        ];
        let encoded = encode_bif_from_frames(10_000, &frames).expect("encode bif");
        let archive = BifArchive::parse(&encoded).expect("parse encoded bif");
        assert_eq!(archive.header().version, 0);
        assert_eq!(archive.header().image_count, 3);
        assert_eq!(archive.header().timestamp_multiplier_ms, 10_000);
        assert_eq!(archive.lookup_jpeg_at(0), Some(frames[0].as_slice()));
        assert_eq!(archive.lookup_jpeg_at(14_500), Some(frames[1].as_slice()));
        assert_eq!(archive.lookup_jpeg_at(99_000), Some(frames[2].as_slice()));
    }
}
