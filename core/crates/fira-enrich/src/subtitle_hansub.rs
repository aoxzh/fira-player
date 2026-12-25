// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 多源免 API Key 在线字幕检索与下载引擎（参考 `aoxzh/jellyfin-plugin-hansub`）。
//!
//! - [`SubtitleCatClient`]：完整移植自 `aoxzh/jellyfin-plugin-hansub` 的 SubtitleCat 字幕源，
//!   内置 `TitleMatcher`（电影片名+年份、剧集 `SxxExx` 匹配）与 `CodeMatcher`（番号提取与精确排序），
//!   零 API Key、使用浏览器请求头避免 HTTP 403；
//! - [`ThunderSubtitleClient`]：迅雷字幕库（`api-shoulei-ssl.xunlei.com/oracle/subtitle`），
//!   支持迅雷 SHA-1 CID 精确文件哈希匹配与片名检索，零 API Key，海量简繁/双语 ASS/SRT；
//! - [`ShooterSubtitleClient`]：射手/SVPlayer 字幕源（`www.shooter.cn/api/subapi.php`），
//!   支持 4 点 4 KiB MD5 文件哈希精确匹配，零 API Key；
//! - 通用 `.zip` / `.gz` 自动解压选优（防 Zip/Gzip Bomb 体积限制）与字幕有效性校验（拒绝 HTML 错误页）。

use crate::circuit::CircuitBreaker;
use crate::danmaku::compute_dandanplay_file_hash;
use crate::subtitle_search::{
    infer_subtitle_format, sanitize_query_text, DownloadedSubtitle, SubtitleProvider,
    SubtitleSearchQuery, SubtitleSearchResult, MAX_SUBTITLE_DOWNLOAD_BYTES,
};
use crate::subtitle_translate::decode_subtitle_bytes;
use async_trait::async_trait;
use base64::Engine;
use fira_types::{ErrorCode, FiraError, Result};
use flate2::read::GzDecoder;
use regex::Regex;
use serde::Deserialize;
use std::collections::{HashMap, HashSet};
use std::fmt;
use std::io::{Cursor, Read, Seek, SeekFrom};
use std::sync::{Arc, OnceLock};
use std::time::Duration;
use tokio::sync::Semaphore;

/// 默认 SubtitleCat 站点根地址（参考 `aoxzh/jellyfin-plugin-hansub`）。
pub const DEFAULT_SUBTITLECAT_BASE: &str = "https://www.subtitlecat.com";

/// 默认迅雷字幕库接口地址。
pub const DEFAULT_THUNDER_API_BASE: &str = "https://api-shoulei-ssl.xunlei.com/oracle/subtitle";

/// 默认射手（SVPlayer）字幕接口地址。
pub const DEFAULT_SHOOTER_API_BASE: &str = "https://www.shooter.cn/api/subapi.php";

/// 浏览器标准 `User-Agent`（与 `jellyfin-plugin-hansub` 保持一致，避免站点反爬返回 403）。
pub const HANSUB_BROWSER_USER_AGENT: &str =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36";

/// SubtitleCat 单页 HTML 最大允许字节数（2 MiB）。
const MAX_HTML_BYTES: usize = 2 * 1024 * 1024;

/// SubtitleCat 单次搜索最多抓取的详情页候选数量。
const DEFAULT_SUBTITLECAT_MAX_CANDIDATES: usize = 6;

/// SubtitleCat 详情页并发抓取上限。
const SUBTITLECAT_DETAIL_CONCURRENCY: usize = 4;

/// 迅雷 CID 哈希每段读取字节数（20 KiB = `0x5000`）。
pub const THUNDER_CID_CHUNK_SIZE: u64 = 0x5000;

/// 迅雷 CID 三段采样最小文件阈值（60 KiB = `0xF000`）。
pub const THUNDER_CID_THRESHOLD: u64 = 0xF000;

/// 射手（SVPlayer）4 点哈希单点采样字节数（4 KiB）。
pub const SHOOTER_HASH_CHUNK_SIZE: u64 = 4096;

/// 射手（SVPlayer）4 点哈希最小文件体积（8 KiB）。
pub const SHOOTER_HASH_MIN_FILE_SIZE: u64 = 8192;

// ---------------------------------------------------------------------------
// 文件哈希：迅雷 SHA-1 CID & 射手 4 点 MD5（零整文件读取，适配 Vfs::read_range）
// ---------------------------------------------------------------------------

/// 计算迅雷 CID 哈希所需的 `(offset, len)` 区间列表，供 `Vfs::read_range` 使用。
pub fn thunder_cid_ranges(file_size: u64) -> Result<Vec<(u64, u64)>> {
    if file_size == 0 {
        return Err(FiraError::invalid(
            "file size must be positive for Thunder CID hash",
        ));
    }
    if file_size < THUNDER_CID_THRESHOLD {
        return Ok(vec![(0, file_size)]);
    }
    Ok(vec![
        (0, THUNDER_CID_CHUNK_SIZE),
        (file_size / 3, THUNDER_CID_CHUNK_SIZE),
        (file_size - THUNDER_CID_CHUNK_SIZE, THUNDER_CID_CHUNK_SIZE),
    ])
}

/// 根据采样分片计算迅雷 40 位大写十六进制 SHA-1 CID 哈希。
pub fn compute_thunder_cid(chunks: &[&[u8]]) -> Result<String> {
    if chunks.is_empty() || chunks.iter().all(|c| c.is_empty()) {
        return Err(FiraError::invalid(
            "empty chunks provided for Thunder CID hash",
        ));
    }
    let mut hasher = Sha1Hasher::new();
    for chunk in chunks {
        hasher.update(chunk);
    }
    Ok(hex::encode_upper(hasher.finalize()))
}

/// 从 `Read + Seek` 数据源计算迅雷 CID 哈希（最多读取 60 KiB）。
pub fn compute_thunder_cid_from_reader<R: Read + Seek>(reader: &mut R) -> Result<String> {
    let file_size = reader.seek(SeekFrom::End(0))?;
    let ranges = thunder_cid_ranges(file_size)?;
    let mut buffers = Vec::with_capacity(ranges.len());
    for (offset, len) in ranges {
        reader.seek(SeekFrom::Start(offset))?;
        let mut buf = vec![0u8; len as usize];
        reader.read_exact(&mut buf)?;
        buffers.push(buf);
    }
    let slices: Vec<&[u8]> = buffers.iter().map(Vec::as_slice).collect();
    compute_thunder_cid(&slices)
}

/// 计算射手（SVPlayer）4 点 MD5 哈希所需的 4 段 `(offset, len)` 区间。
pub fn shooter_hash_ranges(file_size: u64) -> Result<[(u64, u64); 4]> {
    if file_size < SHOOTER_HASH_MIN_FILE_SIZE {
        return Err(FiraError::invalid(format!(
            "file size {file_size} is smaller than Shooter minimum hash size ({SHOOTER_HASH_MIN_FILE_SIZE} bytes)"
        )));
    }
    let offsets = [
        4096u64,
        (file_size / 3) * 2,
        file_size / 3,
        file_size - 8192,
    ];
    Ok([
        (
            offsets[0],
            (file_size - offsets[0]).min(SHOOTER_HASH_CHUNK_SIZE),
        ),
        (
            offsets[1],
            (file_size - offsets[1]).min(SHOOTER_HASH_CHUNK_SIZE),
        ),
        (
            offsets[2],
            (file_size - offsets[2]).min(SHOOTER_HASH_CHUNK_SIZE),
        ),
        (
            offsets[3],
            (file_size - offsets[3]).min(SHOOTER_HASH_CHUNK_SIZE),
        ),
    ])
}

/// 根据 4 个 4 KiB 采样块计算射手（SVPlayer）分号分隔的 4 点 MD5 哈希。
pub fn compute_shooter_hash(chunks: &[&[u8]; 4]) -> String {
    chunks
        .iter()
        .map(|chunk| compute_dandanplay_file_hash(chunk))
        .collect::<Vec<_>>()
        .join(";")
}

/// 从 `Read + Seek` 数据源计算射手（SVPlayer）4 点 MD5 哈希（仅读取 16 KiB）。
pub fn compute_shooter_hash_from_reader<R: Read + Seek>(reader: &mut R) -> Result<String> {
    let file_size = reader.seek(SeekFrom::End(0))?;
    let ranges = shooter_hash_ranges(file_size)?;
    let mut bufs: Vec<Vec<u8>> = Vec::with_capacity(4);
    for (offset, len) in ranges {
        reader.seek(SeekFrom::Start(offset))?;
        let mut buf = vec![0u8; len as usize];
        reader.read_exact(&mut buf)?;
        bufs.push(buf);
    }
    let arr: [&[u8]; 4] = [&bufs[0], &bufs[1], &bufs[2], &bufs[3]];
    Ok(compute_shooter_hash(&arr))
}

/// 纯 Rust FIPS 180-4 / RFC 3174 SHA-1 实现（零外部依赖、零 `unsafe`）。
struct Sha1Hasher {
    state: [u32; 5],
    total_len: u64,
    buf: [u8; 64],
    buf_len: usize,
}

impl Sha1Hasher {
    fn new() -> Self {
        Self {
            state: [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0],
            total_len: 0,
            buf: [0u8; 64],
            buf_len: 0,
        }
    }

    fn update(&mut self, mut input: &[u8]) {
        self.total_len = self.total_len.wrapping_add(input.len() as u64);
        if self.buf_len > 0 {
            let need = 64 - self.buf_len;
            if input.len() < need {
                self.buf[self.buf_len..self.buf_len + input.len()].copy_from_slice(input);
                self.buf_len += input.len();
                return;
            }
            self.buf[self.buf_len..64].copy_from_slice(&input[..need]);
            let block = self.buf;
            self.compress(&block);
            self.buf_len = 0;
            input = &input[need..];
        }
        for chunk in input.chunks_exact(64) {
            let mut block = [0u8; 64];
            block.copy_from_slice(chunk);
            self.compress(&block);
        }
        let rem = input.len() % 64;
        if rem > 0 {
            self.buf[..rem].copy_from_slice(&input[input.len() - rem..]);
            self.buf_len = rem;
        }
    }

    fn finalize(mut self) -> [u8; 20] {
        let bit_len = self.total_len.wrapping_mul(8);
        self.buf[self.buf_len] = 0x80;
        self.buf_len += 1;
        if self.buf_len > 56 {
            self.buf[self.buf_len..64].fill(0);
            let block = self.buf;
            self.compress(&block);
            self.buf_len = 0;
        }
        self.buf[self.buf_len..56].fill(0);
        self.buf[56..64].copy_from_slice(&bit_len.to_be_bytes());
        let block = self.buf;
        self.compress(&block);

        let mut out = [0u8; 20];
        for (i, word) in self.state.iter().enumerate() {
            out[i * 4..i * 4 + 4].copy_from_slice(&word.to_be_bytes());
        }
        out
    }

    fn compress(&mut self, block: &[u8; 64]) {
        let mut w = [0u32; 80];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([
                block[i * 4],
                block[i * 4 + 1],
                block[i * 4 + 2],
                block[i * 4 + 3],
            ]);
        }
        for i in 16..80 {
            w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotate_left(1);
        }

        let [mut a, mut b, mut c, mut d, mut e] = self.state;
        for (i, &wi) in w.iter().enumerate() {
            let (f, k) = match i {
                0..=19 => ((b & c) | ((!b) & d), 0x5A827999u32),
                20..=39 => (b ^ c ^ d, 0x6ED9EBA1u32),
                40..=59 => ((b & c) | (b & d) | (c & d), 0x8F1BBCDCu32),
                _ => (b ^ c ^ d, 0xCA62C1D6u32),
            };
            let temp = a
                .rotate_left(5)
                .wrapping_add(f)
                .wrapping_add(e)
                .wrapping_add(k)
                .wrapping_add(wi);
            e = d;
            d = c;
            c = b.rotate_left(30);
            b = a;
            a = temp;
        }

        self.state[0] = self.state[0].wrapping_add(a);
        self.state[1] = self.state[1].wrapping_add(b);
        self.state[2] = self.state[2].wrapping_add(c);
        self.state[3] = self.state[3].wrapping_add(d);
        self.state[4] = self.state[4].wrapping_add(e);
    }
}

// ---------------------------------------------------------------------------
// 字幕压缩包自动解压（.zip / .gz）与正文有效性校验
// ---------------------------------------------------------------------------

/// 解压并挑选最佳字幕后的有效载荷。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnpackedSubtitle {
    /// 原始字幕字节（可能为 UTF-8 / UTF-16 / GB18030 / Big5 等，交由 `decode_subtitle_bytes` 转码）。
    pub content: Vec<u8>,
    /// 选中的字幕文件名。
    pub file_name: String,
    /// 识别出的字幕格式扩展名（如 `"ass"`、`"srt"`、`"vtt"`）。
    pub format: String,
}

/// 自动解包 `.zip` / `.gz` 字幕归档，或原样透传纯文本字幕文件。
///
/// 在 `.zip` 归档中按语言偏好与格式优先级（`.ass` > `.ssa` > `.srt` > `.vtt` > `.sub`）自动选择最佳条目，
/// 并严格限制解压后体积不超过 [`MAX_SUBTITLE_DOWNLOAD_BYTES`]（防 Zip/Gzip Bomb）。
pub fn unpack_subtitle_payload(
    raw_bytes: &[u8],
    fallback_file_name: &str,
    preferred_lang: Option<&str>,
) -> Result<UnpackedSubtitle> {
    if raw_bytes.is_empty() {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "downloaded subtitle payload is empty",
        ));
    }

    let lower_name = fallback_file_name.to_ascii_lowercase();
    let is_zip = raw_bytes.starts_with(&[0x50, 0x4B, 0x03, 0x04])
        || raw_bytes.starts_with(&[0x50, 0x4B, 0x05, 0x06])
        || lower_name.ends_with(".zip");
    if is_zip {
        return unpack_zip_subtitle(raw_bytes, preferred_lang);
    }

    let is_gz = raw_bytes.starts_with(&[0x1F, 0x8B]) || lower_name.ends_with(".gz");
    if is_gz {
        return unpack_gzip_subtitle(raw_bytes, fallback_file_name);
    }

    let file_name = if fallback_file_name.trim().is_empty() {
        "subtitle.srt".to_string()
    } else {
        sanitize_query_text(fallback_file_name)
    };
    let format = infer_subtitle_format(&file_name);
    Ok(UnpackedSubtitle {
        content: raw_bytes.to_vec(),
        file_name,
        format,
    })
}

fn unpack_zip_subtitle(raw_bytes: &[u8], preferred_lang: Option<&str>) -> Result<UnpackedSubtitle> {
    let cursor = Cursor::new(raw_bytes);
    let mut archive = zip::ZipArchive::new(cursor).map_err(|e| {
        FiraError::new(
            ErrorCode::Decode,
            format!("failed to open subtitle zip archive: {e}"),
        )
    })?;

    let pref = preferred_lang
        .map(normalize_language_code)
        .unwrap_or_else(|| "zh-cn".to_string());

    let mut best_idx: Option<(usize, i32, String)> = None;
    for idx in 0..archive.len() {
        let entry = match archive.by_index(idx) {
            Ok(e) => e,
            Err(_) => continue,
        };
        if entry.is_dir() {
            continue;
        }
        let name = entry.name().to_string();
        if name.contains("__MACOSX") || name.contains("..") {
            continue;
        }
        let base = sanitize_query_text(&name);
        if base.is_empty() || base.starts_with("._") {
            continue;
        }
        let Some(ext_score) = subtitle_extension_score(&base) else {
            continue;
        };
        if entry.size() == 0 || entry.size() as usize > MAX_SUBTITLE_DOWNLOAD_BYTES {
            continue;
        }
        let score = ext_score + score_subtitle_filename_lang(&base, &pref);
        let is_better = match &best_idx {
            None => true,
            Some((_, best_score, best_name)) => {
                score > *best_score || (score == *best_score && base < *best_name)
            }
        };
        if is_better {
            best_idx = Some((idx, score, base));
        }
    }

    let Some((idx, _, file_name)) = best_idx else {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "zip archive contains no readable subtitle files",
        ));
    };

    let entry = archive.by_index(idx).map_err(|e| {
        FiraError::new(
            ErrorCode::Decode,
            format!("failed to read subtitle entry from zip: {e}"),
        )
    })?;
    let mut content = Vec::new();
    entry
        .take(MAX_SUBTITLE_DOWNLOAD_BYTES as u64 + 1)
        .read_to_end(&mut content)
        .map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to extract subtitle entry from zip: {e}"),
            )
        })?;
    if content.len() > MAX_SUBTITLE_DOWNLOAD_BYTES {
        return Err(FiraError::invalid(format!(
            "extracted subtitle exceeds maximum allowed {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes"
        )));
    }

    let format = infer_subtitle_format(&file_name);
    Ok(UnpackedSubtitle {
        content,
        file_name,
        format,
    })
}

fn unpack_gzip_subtitle(raw_bytes: &[u8], fallback_file_name: &str) -> Result<UnpackedSubtitle> {
    let decoder = GzDecoder::new(Cursor::new(raw_bytes));
    let mut content = Vec::new();
    decoder
        .take(MAX_SUBTITLE_DOWNLOAD_BYTES as u64 + 1)
        .read_to_end(&mut content)
        .map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to decompress gzip subtitle: {e}"),
            )
        })?;
    if content.len() > MAX_SUBTITLE_DOWNLOAD_BYTES {
        return Err(FiraError::invalid(format!(
            "decompressed subtitle exceeds maximum allowed {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes"
        )));
    }

    let stripped = sanitize_query_text(fallback_file_name);
    let file_name = stripped
        .strip_suffix(".gz")
        .or_else(|| stripped.strip_suffix(".GZ"))
        .unwrap_or(&stripped)
        .to_string();
    let file_name = if file_name.is_empty() {
        "subtitle.srt".to_string()
    } else {
        file_name
    };
    let format = infer_subtitle_format(&file_name);
    Ok(UnpackedSubtitle {
        content,
        file_name,
        format,
    })
}

fn subtitle_extension_score(file_name: &str) -> Option<i32> {
    let ext = file_name.rsplit('.').next()?.to_ascii_lowercase();
    match ext.as_str() {
        "ass" => Some(40),
        "ssa" => Some(35),
        "srt" => Some(30),
        "vtt" => Some(20),
        "sub" | "smi" | "lrc" => Some(10),
        _ => None,
    }
}

fn score_subtitle_filename_lang(file_name: &str, preferred_lang: &str) -> i32 {
    let lower = file_name.to_ascii_lowercase();
    let is_chs = lower.contains("chs")
        || lower.contains("zh-cn")
        || lower.contains("zh_cn")
        || lower.contains("zh-hans")
        || lower.contains(".sc.")
        || lower.contains(".gb.")
        || file_name.contains("简体")
        || file_name.contains("简中")
        || file_name.contains("简英")
        || file_name.contains("双语");
    let is_cht = lower.contains("cht")
        || lower.contains("zh-tw")
        || lower.contains("zh_tw")
        || lower.contains("zh-hant")
        || lower.contains(".tc.")
        || lower.contains("big5")
        || file_name.contains("繁体")
        || file_name.contains("繁中")
        || file_name.contains("繁英");
    let is_en = lower.contains(".en.")
        || lower.contains(".eng.")
        || lower.contains("-en.")
        || lower.contains("_en.");
    let is_ja = lower.contains(".ja.")
        || lower.contains(".jp.")
        || lower.contains(".jpn.")
        || lower.contains("-ja.");

    match preferred_lang {
        "zh-cn" => {
            if is_chs {
                50
            } else if is_cht {
                35
            } else {
                0
            }
        }
        "zh-tw" => {
            if is_cht {
                50
            } else if is_chs {
                35
            } else {
                0
            }
        }
        "en" => {
            if is_en {
                50
            } else {
                0
            }
        }
        "ja" => {
            if is_ja {
                50
            } else {
                0
            }
        }
        _ => {
            if is_chs || is_cht {
                20
            } else {
                0
            }
        }
    }
}

/// 校验字节流是否确实为可读字幕内容（拒绝 HTML 错误页、空响应与 JSON 报错体）。
pub fn looks_like_subtitle(bytes: &[u8]) -> bool {
    if bytes.is_empty() {
        return false;
    }
    let sample_len = bytes.len().min(32 * 1024);
    let text = decode_subtitle_bytes(&bytes[..sample_len]);
    let trimmed = text.trim_start_matches(['\u{FEFF}', ' ', '\r', '\n', '\t']);
    if trimmed.is_empty() {
        return false;
    }
    let head_lower = trimmed
        .chars()
        .take(32)
        .collect::<String>()
        .to_ascii_lowercase();
    if head_lower.starts_with("<!doctype")
        || head_lower.starts_with("<html")
        || head_lower.starts_with("{\"")
    {
        return false;
    }
    text.contains("-->")
        || text.contains("[Script Info]")
        || text.contains("Dialogue:")
        || text.contains("WEBVTT")
        || text.contains("<SAMI")
        || (text.contains('{') && text.contains("}{"))
}

// ---------------------------------------------------------------------------
// HanSub TitleMatcher & CodeMatcher（移植自 aoxzh/jellyfin-plugin-hansub）
// ---------------------------------------------------------------------------

/// 标准化字幕语言代码（如 `chs` / `zh-hans` -> `zh-cn`，`cht` / `zh-hant` -> `zh-tw`，`eng` -> `en`）。
pub fn normalize_language_code(raw: &str) -> String {
    let value = raw.trim().to_ascii_lowercase().replace('_', "-");
    match value.as_str() {
        "" => "zh-cn".to_string(),
        "zh" | "chinese" | "chi" | "zho" | "zh-cn" | "zh-hans" | "chs" | "sc" | "gb" => {
            "zh-cn".to_string()
        }
        "zh-tw" | "zh-hk" | "zh-hant" | "cht" | "tc" | "big5" => "zh-tw".to_string(),
        "en" | "eng" | "english" => "en".to_string(),
        "ja" | "jp" | "jpn" | "japanese" => "ja".to_string(),
        "ko" | "kor" | "korean" => "ko".to_string(),
        other => other.to_string(),
    }
}

fn has_latin_letter(value: &str) -> bool {
    value.chars().any(|c| c.is_ascii_alphabetic())
}

/// 参照 `jellyfin-plugin-hansub` `TitleMatcher.ChooseTitle`：
/// SubtitleCat 结果标题以英文发行名为准，因此优先选用含拉丁字母的原名或文件名标题。
pub fn choose_hansub_title(
    metadata_title: Option<&str>,
    original_title: Option<&str>,
    file_title: Option<&str>,
) -> String {
    for candidate in [original_title, metadata_title, file_title]
        .into_iter()
        .flatten()
    {
        let trimmed = candidate.trim();
        if !trimmed.is_empty() && has_latin_letter(trimmed) {
            return trimmed.to_string();
        }
    }
    for candidate in [metadata_title, original_title, file_title]
        .into_iter()
        .flatten()
    {
        let trimmed = candidate.trim();
        if !trimmed.is_empty() {
            return trimmed.to_string();
        }
    }
    String::new()
}

fn normalize_title_for_match(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut pending_space = false;
    for ch in value.chars() {
        let folded = match ch {
            '\u{FF01}'..='\u{FF5E}' => char::from_u32((ch as u32) - 0xFEE0).unwrap_or(ch),
            '\u{3000}' => ' ',
            _ => ch,
        };
        if folded.is_alphanumeric() {
            if pending_space && !out.is_empty() {
                out.push(' ');
            }
            for lc in folded.to_lowercase() {
                out.push(lc);
            }
            pending_space = false;
        } else {
            pending_space = true;
        }
    }
    out.trim().to_string()
}

fn year_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?:^|[^0-9])((?:19|20)\d{2})(?:[^0-9]|$)").unwrap_or_else(|_| unreachable!())
    })
}

fn bracketed_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"[\[\(（【][^\]\)）】]*[\]\)）】]").unwrap_or_else(|_| unreachable!())
    })
}

fn release_token_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)^(?:\d{3,4}[pi]|[248]k|uhd|hdr(?:10)?|sdr|bluray|brrip|bdrip|webrip|webdl|hdtv|dvdrip|remux|hdrip|x264|x265|h264|h265|hevc|avc|aac|ac3|eac3|dts|truehd|atmos|flac|mp3|10bit|8bit|eng|chi|chs|cht|jpn|kor|fre|ger|spa|ita|rus|hindi|tamil|telugu|multi|dual|subs|sub)$",
        )
        .unwrap_or_else(|_| unreachable!())
    })
}

fn episode_regexes() -> &'static [Regex] {
    static RE: OnceLock<Vec<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        vec![
            Regex::new(r"(?i)(?:^|[^0-9])S(?P<s>\d{1,2})[ ._-]?E(?P<e>\d{1,3})(?:[^0-9]|$)")
                .unwrap_or_else(|_| unreachable!()),
            Regex::new(r"(?i)(?:^|[^0-9])(?P<s>\d{1,2})x(?P<e>\d{1,3})(?:[^0-9]|$)")
                .unwrap_or_else(|_| unreachable!()),
            Regex::new(
                r"(?i)Season[ ._-]?(?P<s>\d{1,2})[ ._-]*(?:Episode|Ep|E)[ ._-]?(?P<e>\d{1,3})",
            )
            .unwrap_or_else(|_| unreachable!()),
            Regex::new(r"第\s*(?P<s>\d{1,2})\s*季\s*第\s*(?P<e>\d{1,3})\s*[集话話]")
                .unwrap_or_else(|_| unreachable!()),
        ]
    })
}

fn clean_file_name_stem(path: &str) -> String {
    let base = sanitize_query_text(path);
    if base.is_empty() {
        return String::new();
    }
    let stem = match base.rsplit_once('.') {
        Some((prefix, ext)) if !prefix.is_empty() && ext.len() <= 5 => prefix,
        _ => &base,
    };
    let no_brackets = bracketed_regex().replace_all(stem, " ");
    no_brackets
        .replace(['.', '_'], " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn is_release_token(token: &str) -> bool {
    let key: String = token
        .chars()
        .filter(|c| *c != '-' && *c != '_' && *c != '.')
        .collect();
    !key.is_empty() && release_token_regex().is_match(&key)
}

/// 从文件名提取干净电影片名（移植自 `TitleMatcher.ExtractTitleFromPath`）。
pub fn extract_movie_title_from_path(path: &str, year: Option<i32>) -> String {
    let text = clean_file_name_stem(path);
    if text.is_empty() {
        return String::new();
    }
    let mut tokens: Vec<&str> = text
        .split_whitespace()
        .filter(|t| !is_release_token(t))
        .collect();
    if tokens.is_empty() {
        return String::new();
    }
    if let Some(y) = year.filter(|y| *y > 0) {
        let y_str = y.to_string();
        if let Some(idx) = tokens.iter().position(|t| *t == y_str) {
            if idx > 0 {
                tokens.truncate(idx);
            }
        }
    } else if tokens.len() >= 3 {
        for i in (1..tokens.len() - 1).rev() {
            if tokens[i].len() == 4
                && tokens[i].chars().all(|c| c.is_ascii_digit())
                && (tokens[i].starts_with("19") || tokens[i].starts_with("20"))
            {
                tokens.truncate(i);
                break;
            }
        }
    }
    tokens
        .join(" ")
        .trim_matches([' ', '-', '.', '_'])
        .to_string()
}

/// 从剧集文件名提取剧名（移植自 `TitleMatcher.ExtractSeriesFromPath`）。
pub fn extract_series_from_path(path: &str) -> String {
    let text = clean_file_name_stem(path);
    if text.is_empty() {
        return String::new();
    }
    let mut best_start: Option<usize> = None;
    for re in episode_regexes() {
        if let Some(m) = re.find(&text) {
            let start = m.start();
            if start > 0 && best_start.is_none_or(|b| start < b) {
                best_start = Some(start);
            }
        }
    }
    let Some(end_idx) = best_start else {
        return String::new();
    };
    let prefix = text[..end_idx].trim_matches([' ', '-', '.', '_']);
    let mut tokens: Vec<&str> = prefix
        .split_whitespace()
        .filter(|t| !is_release_token(t))
        .collect();
    if tokens.len() > 1 {
        if let Some(last) = tokens.last() {
            if last.len() == 4
                && last.chars().all(|c| c.is_ascii_digit())
                && (last.starts_with("19") || last.starts_with("20"))
            {
                tokens.pop();
            }
        }
    }
    tokens
        .join(" ")
        .trim_matches([' ', '-', '.', '_'])
        .to_string()
}

fn clean_query_text(value: &str) -> String {
    let no_brackets = bracketed_regex().replace_all(value, " ");
    let replaced = no_brackets.replace(['.', '_'], " ");
    let collapsed = replaced.split_whitespace().collect::<Vec<_>>().join(" ");
    collapsed
        .chars()
        .take(200)
        .collect::<String>()
        .trim()
        .to_string()
}

/// 构造电影检索词（如 `"Inception 2010"`，移植自 `TitleMatcher.BuildMovieQuery`）。
pub fn build_movie_query(name: &str, year: Option<i32>) -> String {
    let mut text = clean_query_text(name);
    if let Some(y) = year.filter(|y| *y > 0) {
        let y_str = y.to_string();
        if text != y_str {
            let has_year = year_regex()
                .captures_iter(&text)
                .filter_map(|c| c.get(1))
                .any(|m| m.as_str() == y_str);
            if !has_year {
                if text.is_empty() {
                    text = y_str;
                } else {
                    text.push(' ');
                    text.push_str(&y_str);
                }
            }
        }
    }
    if text.chars().count() >= 2 {
        text
    } else {
        String::new()
    }
}

/// 构造剧集检索词（如 `"Breaking Bad S01E01"`，移植自 `TitleMatcher.BuildEpisodeQuery`）。
pub fn build_episode_query(series_name: &str, season: Option<u32>, episode: Option<u32>) -> String {
    let mut text = clean_query_text(series_name);
    if text.is_empty() {
        return String::new();
    }
    if let (Some(s), Some(e)) = (season, episode) {
        text.push_str(&format!(" S{s:02}E{e:02}"));
    }
    text
}

fn contains_phrase(haystack: &str, needle: &str) -> bool {
    if haystack.is_empty() || needle.is_empty() {
        return false;
    }
    let padded_h = format!(" {haystack} ");
    let padded_n = format!(" {needle} ");
    padded_h.contains(&padded_n)
}

fn extract_episode_marker(value: &str) -> Option<(u32, u32)> {
    for re in episode_regexes() {
        if let Some(caps) = re.captures(value) {
            let s = caps.name("s")?.as_str().parse::<u32>().ok()?;
            let e = caps.name("e")?.as_str().parse::<u32>().ok()?;
            return Some((s, e));
        }
    }
    None
}

/// 对电影候选标题进行相关性打分（`Some(0)` 精确片名+年份，`Some(1)` 仅片名匹配，`None` 不匹配）。
pub fn rank_movie_title(
    result_title: &str,
    movie_name: &str,
    year: Option<i32>,
    strict: bool,
) -> Option<u32> {
    let title = normalize_title_for_match(result_title);
    let name = normalize_title_for_match(movie_name);
    if name.chars().count() < 2 {
        return None;
    }
    if !contains_phrase(&title, &name) {
        return None;
    }

    let Some(target_year) = year.filter(|y| *y > 0) else {
        return if strict { None } else { Some(0) };
    };

    let mut found_years = HashSet::new();
    for cap in year_regex().captures_iter(result_title) {
        if let Some(m) = cap.get(1) {
            if let Ok(y) = m.as_str().parse::<i32>() {
                found_years.insert(y);
            }
        }
    }
    if found_years.contains(&target_year) {
        Some(0)
    } else if !found_years.is_empty() || strict {
        None
    } else {
        Some(1)
    }
}

/// 对剧集候选标题进行相关性打分（`Some(0)` 精确剧名+季集，`Some(1)` 仅剧名匹配，`None` 不匹配）。
pub fn rank_episode_title(
    result_title: &str,
    series_name: &str,
    season: Option<u32>,
    episode: Option<u32>,
    strict: bool,
) -> Option<u32> {
    let title = normalize_title_for_match(result_title);
    let name = normalize_title_for_match(series_name);
    if name.chars().count() < 2 || !contains_phrase(&title, &name) {
        return None;
    }
    let Some((found_s, found_e)) = extract_episode_marker(result_title) else {
        return if strict { None } else { Some(1) };
    };
    let (Some(target_s), Some(target_e)) = (season, episode) else {
        return if strict { None } else { Some(1) };
    };
    if found_s == target_s && found_e == target_e {
        Some(0)
    } else {
        None
    }
}

/// 从文件名提取发行番号（移植自 `jellyfin-plugin-hansub` `CodeMatcher.TryExtract`）。
pub fn extract_release_code(text: &str) -> Option<String> {
    static EXT_RE: OnceLock<Regex> = OnceLock::new();
    static LEADING_TAG_RE: OnceLock<Regex> = OnceLock::new();
    static QUALITY_HEAD_RE: OnceLock<Regex> = OnceLock::new();
    static FC2_RE: OnceLock<Regex> = OnceLock::new();
    static HEYZO_RE: OnceLock<Regex> = OnceLock::new();
    static FIRST_TOKEN_RE: OnceLock<Regex> = OnceLock::new();
    static TOKEN_RE: OnceLock<Regex> = OnceLock::new();

    let base = sanitize_query_text(text);
    if base.is_empty() {
        return None;
    }

    let ext_re = EXT_RE.get_or_init(|| {
        Regex::new(
            r"(?i)\.(?:mp4|mkv|avi|wmv|mov|m4v|webm|ts|m2ts|mts|mpg|mpeg|flv|rm|rmvb|iso|strm)$",
        )
        .unwrap_or_else(|_| unreachable!())
    });
    let leading_tag_re = LEADING_TAG_RE.get_or_init(|| {
        Regex::new(r"^\s*(?:\[[^\]]*\]|【[^】]*】)\s*").unwrap_or_else(|_| unreachable!())
    });
    let quality_head_re = QUALITY_HEAD_RE.get_or_init(|| {
        Regex::new(r"(?i)^(?:hd|fhd|sd|uhd|4k|2160p?|1080p?|720p?)[-_. ]+")
            .unwrap_or_else(|_| unreachable!())
    });
    let fc2_re = FC2_RE.get_or_init(|| {
        Regex::new(r"(?i)^(?:FC2(?:[-_. ]?PPV)?[-_. ]?|FC[-_])(?P<num>\d{5,8})(?:$|[^0-9])")
            .unwrap_or_else(|_| unreachable!())
    });
    let heyzo_re = HEYZO_RE.get_or_init(|| {
        Regex::new(r"(?i)^heyzo[-_. ]*(?:hd|lt|sd|fhd)?[-_. ]*(?P<num>\d{3,5})(?:$|[^0-9])")
            .unwrap_or_else(|_| unreachable!())
    });
    let first_token_re = FIRST_TOKEN_RE.get_or_init(|| {
        Regex::new(r"^[A-Za-z0-9][A-Za-z0-9._-]*").unwrap_or_else(|_| unreachable!())
    });
    let token_re = TOKEN_RE.get_or_init(|| {
        Regex::new(
            r"^(?P<prefix>\d{3})?(?P<letters>[A-Za-z]{2,8})(?P<sep>[-_.]?)(?P<num>\d{2,5})(?P<suffix>[A-Za-z]{0,2})$",
        )
        .unwrap_or_else(|_| unreachable!())
    });

    let mut stem = ext_re.replace(&base, "").trim().to_string();
    for _ in 0..4 {
        let before = stem.clone();
        stem = leading_tag_re.replace(&stem, "").to_string();
        stem = quality_head_re.replace(&stem, "").to_string();
        stem = stem
            .trim_start_matches([' ', '@', '.', '_', '-'])
            .to_string();
        if stem == before {
            break;
        }
    }
    stem = stem.trim_matches([' ', '@', '.', '_', '-']).to_string();
    if stem.is_empty() {
        return None;
    }

    if let Some(c) = fc2_re.captures(&stem) {
        return Some(format!("FC2-PPV-{}", c.name("num")?.as_str()));
    }
    if let Some(c) = heyzo_re.captures(&stem) {
        return Some(format!("HEYZO-{}", c.name("num")?.as_str()));
    }

    let raw_token = first_token_re.find(&stem)?.as_str();
    let token = strip_code_version_tail(raw_token);
    let caps = token_re.captures(&token)?;
    let letters = caps.name("letters")?.as_str();
    let number = caps.name("num")?.as_str();
    let sep = caps.name("sep").map_or("", |m| m.as_str());
    let prefix = caps.name("prefix").map_or("", |m| m.as_str());
    let suffix = caps.name("suffix").map_or("", |m| m.as_str());

    if letters.len() < 2 || is_code_stopword(letters) {
        return None;
    }
    let all_upper = letters.chars().all(|c| c.is_ascii_uppercase());
    let all_lower = letters.chars().all(|c| c.is_ascii_lowercase());
    if !all_upper && !all_lower {
        return None;
    }
    if sep.is_empty() && number.len() < 3 {
        return None;
    }
    if number.len() < 2 || prefix == "000" {
        return None;
    }

    let candidate = format!(
        "{prefix}{}-{number}{}",
        letters.to_ascii_uppercase(),
        suffix.to_ascii_uppercase()
    );
    if candidate.len() > 24 {
        None
    } else {
        Some(candidate)
    }
}

fn strip_code_version_tail(value: &str) -> String {
    static SEP_TAIL_RE: OnceLock<Regex> = OnceLock::new();
    let re = SEP_TAIL_RE.get_or_init(|| {
        Regex::new(r"(?i)[-_.](?:ch|sub|uc|fhd|4k|hd|c|u)$").unwrap_or_else(|_| unreachable!())
    });
    let mut token = value.to_string();
    for _ in 0..3 {
        let next = re.replace(&token, "").to_string();
        if next == token {
            break;
        }
        token = next;
    }
    token
}

fn is_code_stopword(word: &str) -> bool {
    matches!(
        word.to_ascii_uppercase().as_str(),
        "AAC"
            | "AC3"
            | "AVC"
            | "BD"
            | "BLURAY"
            | "BRRIP"
            | "CD"
            | "CLIP"
            | "DISC"
            | "DTS"
            | "DVD"
            | "DVDRIP"
            | "EP"
            | "EPISODE"
            | "EXTENDED"
            | "FHD"
            | "FULL"
            | "H264"
            | "H265"
            | "HD"
            | "HDR"
            | "HDTV"
            | "HEVC"
            | "HHD"
            | "IMG"
            | "MOVIE"
            | "MP"
            | "MP4"
            | "NO"
            | "PART"
            | "PREVIEW"
            | "REMUX"
            | "SAMPLE"
            | "SD"
            | "SEASON"
            | "SHOW"
            | "SUB"
            | "TEASER"
            | "TRAILER"
            | "UHD"
            | "VID"
            | "VIDEO"
            | "VOL"
            | "VOLUME"
            | "WEB"
            | "WEBRIP"
            | "X264"
            | "X265"
            | "XVID"
    )
}

/// 对番号候选标题打分（`Some(0)` 开头精确匹配，`Some(1)` 包含匹配，`None` 不匹配）。
pub fn rank_title_for_code(title: &str, code: &str) -> Option<u32> {
    let norm_title = normalize_title_for_match(title);
    let norm_code = normalize_title_for_match(code);
    let compact_title: String = norm_title.chars().filter(|c| !c.is_whitespace()).collect();
    let compact_code: String = norm_code.chars().filter(|c| !c.is_whitespace()).collect();
    if compact_code.is_empty() {
        return None;
    }
    if norm_title.starts_with(&norm_code) || compact_title.starts_with(&compact_code) {
        Some(0)
    } else if contains_phrase(&norm_title, &norm_code) || compact_title.contains(&compact_code) {
        Some(1)
    } else {
        None
    }
}

// ---------------------------------------------------------------------------
// Provider 1: SubtitleCatClient（完整移植自 aoxzh/jellyfin-plugin-hansub）
// ---------------------------------------------------------------------------

/// SubtitleCat 在线字幕客户端（移植自 `aoxzh/jellyfin-plugin-hansub`，零 API Key）。
#[derive(Clone)]
pub struct SubtitleCatClient {
    site_base: url::Url,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
    max_candidates: usize,
    enabled: bool,
}

impl fmt::Debug for SubtitleCatClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SubtitleCatClient")
            .field("site_base", &self.site_base.as_str())
            .field("max_candidates", &self.max_candidates)
            .field("enabled", &self.enabled)
            .field("circuit_state", &self.breaker.state())
            .finish()
    }
}

impl SubtitleCatClient {
    /// 使用官方 `https://www.subtitlecat.com` 创建客户端。
    pub fn new() -> Result<Self> {
        let client = build_hansub_http_client(Duration::from_secs(20))?;
        Self::with_endpoint(DEFAULT_SUBTITLECAT_BASE, client)
    }

    /// 使用自定义站点基地址创建客户端（便于代理与离线单测）。
    pub fn with_endpoint(site_base: impl AsRef<str>, client: reqwest::Client) -> Result<Self> {
        let trimmed = site_base.as_ref().trim().trim_end_matches('/');
        let mut parsed = url::Url::parse(trimmed)
            .map_err(|e| FiraError::invalid(format!("invalid SubtitleCat base URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "SubtitleCat base URL must use http or https",
            ));
        }
        parsed.set_path("/");
        parsed.set_query(None);
        parsed.set_fragment(None);
        Ok(Self {
            site_base: parsed,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("subtitlecat")),
            max_candidates: DEFAULT_SUBTITLECAT_MAX_CANDIDATES,
            enabled: true,
        })
    }

    /// 设置每次检索最多抓取的详情页数量。
    pub fn with_max_candidates(mut self, max_candidates: usize) -> Self {
        self.max_candidates = max_candidates.clamp(1, 12);
        self
    }

    /// 自定义提供方熔断器。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = breaker;
        self
    }

    fn build_search_plan(&self, query: &SubtitleSearchQuery) -> Option<SubtitleCatSearchPlan> {
        // 1. 若文件名符合发行番号格式（如 ABC-123 / FC2-PPV-123456），优先番号检索
        if let Some(fname) = query.file_name.as_deref() {
            if let Some(code) = extract_release_code(fname) {
                return Some(SubtitleCatSearchPlan::Code {
                    query_text: code.clone(),
                    code,
                });
            }
        }

        // 2. 剧集模式（带有季号/集号）
        if query.season.is_some() && query.episode.is_some() {
            let file_series = query
                .file_name
                .as_deref()
                .map(extract_series_from_path)
                .filter(|s| !s.is_empty());
            let series = choose_hansub_title(
                query.title.as_deref(),
                query.original_title.as_deref(),
                file_series.as_deref(),
            );
            let q = build_episode_query(&series, query.season, query.episode);
            if !q.is_empty() {
                return Some(SubtitleCatSearchPlan::Episode {
                    query_text: q,
                    series_name: series,
                    season: query.season,
                    episode: query.episode,
                });
            }
        }

        // 3. 电影/通用标题模式
        let file_title = query
            .file_name
            .as_deref()
            .map(|p| extract_movie_title_from_path(p, query.year))
            .filter(|s| !s.is_empty());
        let name = choose_hansub_title(
            query.title.as_deref(),
            query.original_title.as_deref(),
            file_title.as_deref(),
        );
        if name.is_empty() {
            return None;
        }
        let q = build_movie_query(&name, query.year);
        if q.is_empty() {
            return None;
        }
        Some(SubtitleCatSearchPlan::Movie {
            query_text: q,
            movie_name: name,
            year: query.year,
        })
    }

    fn target_languages(requested: &[String]) -> Vec<String> {
        let mut out = Vec::new();
        let mut seen = HashSet::new();
        if requested.is_empty() {
            return vec!["zh-cn".to_string(), "zh-tw".to_string(), "en".to_string()];
        }
        for raw in requested {
            let trimmed = raw.trim().to_ascii_lowercase().replace('_', "-");
            if matches!(trimmed.as_str(), "zh" | "chinese" | "chi" | "zho") {
                for code in ["zh-cn", "zh-tw"] {
                    if seen.insert(code.to_string()) {
                        out.push(code.to_string());
                    }
                }
            } else {
                let norm = normalize_language_code(&trimmed);
                if !norm.is_empty() && seen.insert(norm.clone()) {
                    out.push(norm);
                }
            }
        }
        if out.is_empty() {
            out.push("zh-cn".to_string());
            out.push("en".to_string());
        }
        out
    }

    async fn fetch_html(&self, url: &url::Url) -> Result<String> {
        let bytes = self.fetch_bytes(url, MAX_HTML_BYTES).await?;
        Ok(String::from_utf8_lossy(&bytes).into_owned())
    }

    async fn fetch_bytes(&self, url: &url::Url, max_bytes: usize) -> Result<Vec<u8>> {
        let resp = self
            .client
            .get(url.clone())
            .header(reqwest::header::USER_AGENT, HANSUB_BROWSER_USER_AGENT)
            .header(reqwest::header::ACCEPT_LANGUAGE, "zh-CN,zh;q=0.9,en;q=0.8")
            .header(
                reqwest::header::ACCEPT,
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            )
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("SubtitleCat request failed: {}", e.without_url()),
                )
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.as_u16() == 429 || status.is_server_error() {
                self.breaker.record_failure();
            }
            return Err(FiraError::new(
                if status.as_u16() == 429 {
                    ErrorCode::RateLimited
                } else {
                    ErrorCode::Network
                },
                format!("SubtitleCat returned HTTP {}", status.as_u16()),
            ));
        }

        if let Some(len) = resp.content_length() {
            if len as usize > max_bytes {
                return Err(FiraError::invalid(format!(
                    "SubtitleCat response size {len} exceeds maximum {max_bytes} bytes"
                )));
            }
        }

        let bytes = resp.bytes().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!("failed to read SubtitleCat response: {}", e.without_url()),
            )
        })?;
        if bytes.len() > max_bytes {
            return Err(FiraError::invalid(format!(
                "SubtitleCat response payload {} exceeds maximum {max_bytes} bytes",
                bytes.len()
            )));
        }
        Ok(bytes.to_vec())
    }

    fn normalize_detail_url(&self, raw_href: &str) -> Option<url::Url> {
        static DETAIL_PATH_RE: OnceLock<Regex> = OnceLock::new();
        let detail_re = DETAIL_PATH_RE.get_or_init(|| {
            Regex::new(r"(?i)^/subs/\d+/[^/\\]+\.html$").unwrap_or_else(|_| unreachable!())
        });

        let decoded = decode_html_entities(raw_href.trim());
        let resolved = self.site_base.join(&decoded).ok()?;
        if !self.is_allowed_host(&resolved) {
            return None;
        }
        if detail_re.is_match(resolved.path()) {
            Some(resolved)
        } else {
            None
        }
    }

    fn normalize_subtitle_url(&self, raw_href: &str, detail_url: &url::Url) -> Option<url::Url> {
        static SUB_PATH_RE: OnceLock<Regex> = OnceLock::new();
        let sub_re = SUB_PATH_RE.get_or_init(|| {
            Regex::new(r"(?i)^/subs/\d+/[^/\\]+\.(?:srt|ass|ssa|vtt)$")
                .unwrap_or_else(|_| unreachable!())
        });

        let decoded = decode_html_entities(raw_href.trim());
        let resolved = detail_url.join(&decoded).ok()?;
        if !self.is_allowed_host(&resolved) {
            return None;
        }
        if sub_re.is_match(resolved.path()) {
            Some(resolved)
        } else {
            None
        }
    }

    fn is_allowed_host(&self, url: &url::Url) -> bool {
        if url.scheme() != self.site_base.scheme() || url.port() != self.site_base.port() {
            return false;
        }
        let Some(host) = url.host_str() else {
            return false;
        };
        let Some(base_host) = self.site_base.host_str() else {
            return false;
        };
        if host.eq_ignore_ascii_case(base_host) {
            return true;
        }
        // 允许 subtitlecat.com <-> www.subtitlecat.com
        matches!(
            (
                base_host.to_ascii_lowercase().as_str(),
                host.to_ascii_lowercase().as_str()
            ),
            ("www.subtitlecat.com", "subtitlecat.com") | ("subtitlecat.com", "www.subtitlecat.com")
        )
    }

    fn parse_search_results(&self, html: &str) -> Vec<SubtitleCatCandidate> {
        static TABLE_RE: OnceLock<Regex> = OnceLock::new();
        let table_re = TABLE_RE.get_or_init(|| {
            Regex::new(
                r#"(?is)<table[^>]*class\s*=\s*"[^"]*sub-table[^"]*"[^>]*>(?P<body>.*?)</table>"#,
            )
            .unwrap_or_else(|_| unreachable!())
        });
        let scope = table_re
            .captures(html)
            .and_then(|c| c.name("body"))
            .map_or(html, |m| m.as_str());

        let mut results = Vec::new();
        let mut seen = HashSet::new();
        for caps in html_anchor_regex().captures_iter(scope) {
            let attrs = caps.name("attrs").map_or("", |m| m.as_str());
            let Some(href) = extract_html_attr(attrs, html_href_regex()) else {
                continue;
            };
            let Some(url) = self.normalize_detail_url(&href) else {
                continue;
            };
            if !seen.insert(url.as_str().to_ascii_lowercase()) {
                continue;
            }
            let title = clean_html_text(caps.name("text").map_or("", |m| m.as_str()));
            if title.is_empty() {
                continue;
            }
            let index = results.len();
            results.push(SubtitleCatCandidate { url, title, index });
        }
        results
    }

    fn parse_detail_files(&self, html: &str, detail_url: &url::Url) -> HashMap<String, url::Url> {
        let mut by_lang = HashMap::new();
        for caps in html_anchor_regex().captures_iter(html) {
            let attrs = caps.name("attrs").map_or("", |m| m.as_str());
            let Some(href) = extract_html_attr(attrs, html_href_regex()) else {
                continue;
            };
            let lower_href = href.to_ascii_lowercase();
            if !(lower_href.ends_with(".srt")
                || lower_href.ends_with(".ass")
                || lower_href.ends_with(".vtt"))
            {
                continue;
            }
            let Some(sub_url) = self.normalize_subtitle_url(&href, detail_url) else {
                continue;
            };
            let id_attr = extract_html_attr(attrs, html_id_regex());
            let Some(lang) = detect_subtitlecat_language(id_attr.as_deref(), sub_url.path()) else {
                continue;
            };
            by_lang.entry(lang).or_insert(sub_url);
        }
        by_lang
    }
}

#[derive(Debug, Clone)]
enum SubtitleCatSearchPlan {
    Code {
        query_text: String,
        code: String,
    },
    Movie {
        query_text: String,
        movie_name: String,
        year: Option<i32>,
    },
    Episode {
        query_text: String,
        series_name: String,
        season: Option<u32>,
        episode: Option<u32>,
    },
}

impl SubtitleCatSearchPlan {
    fn query_text(&self) -> &str {
        match self {
            Self::Code { query_text, .. }
            | Self::Movie { query_text, .. }
            | Self::Episode { query_text, .. } => query_text,
        }
    }

    fn rank(&self, candidate_title: &str) -> Option<u32> {
        match self {
            Self::Code { code, .. } => rank_title_for_code(candidate_title, code),
            Self::Movie {
                movie_name, year, ..
            } => rank_movie_title(candidate_title, movie_name, *year, false),
            Self::Episode {
                series_name,
                season,
                episode,
                ..
            } => rank_episode_title(candidate_title, series_name, *season, *episode, false),
        }
    }
}

#[derive(Debug, Clone)]
struct SubtitleCatCandidate {
    url: url::Url,
    title: String,
    index: usize,
}

#[async_trait]
impl SubtitleProvider for SubtitleCatClient {
    fn provider_id(&self) -> &str {
        "subtitlecat"
    }

    fn is_enabled(&self) -> bool {
        self.enabled
    }

    async fn search(&self, query: &SubtitleSearchQuery) -> Result<Vec<SubtitleSearchResult>> {
        if !self.enabled || query.is_empty() {
            return Ok(Vec::new());
        }
        let Some(plan) = self.build_search_plan(query) else {
            return Ok(Vec::new());
        };
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "SubtitleCat provider circuit breaker is open",
            ));
        }

        let mut search_url = self
            .site_base
            .join("index.php")
            .map_err(|e| FiraError::invalid(format!("invalid SubtitleCat search URL: {e}")))?;
        search_url
            .query_pairs_mut()
            .append_pair("search", plan.query_text());

        let search_html = self.fetch_html(&search_url).await?;
        self.breaker.record_success();

        let all_candidates = self.parse_search_results(&search_html);
        if all_candidates.is_empty() {
            return Ok(Vec::new());
        }

        let mut ranked: Vec<(u32, SubtitleCatCandidate)> = all_candidates
            .iter()
            .filter_map(|c| plan.rank(&c.title).map(|r| (r, c.clone())))
            .collect();
        ranked.sort_by_key(|(r, c)| (*r, c.index));

        // 手动搜索若严格短语排序为空（例如用户输入中文片名或简称），温和回退至站点原始排序前 N 条
        let selected: Vec<SubtitleCatCandidate> = if ranked.is_empty() {
            all_candidates
                .into_iter()
                .take(self.max_candidates)
                .collect()
        } else {
            ranked
                .into_iter()
                .map(|(_, c)| c)
                .take(self.max_candidates)
                .collect()
        };

        let targets = Self::target_languages(&query.languages);
        let sem = Arc::new(Semaphore::new(SUBTITLECAT_DETAIL_CONCURRENCY));
        let mut join_set = tokio::task::JoinSet::new();

        for (rank_idx, candidate) in selected.into_iter().enumerate() {
            let this = self.clone();
            let permit_sem = Arc::clone(&sem);
            let targets_clone = targets.clone();
            join_set.spawn(async move {
                let _permit = match permit_sem.acquire_owned().await {
                    Ok(p) => p,
                    Err(_) => return Vec::new(),
                };
                let detail_html = match this.fetch_html(&candidate.url).await {
                    Ok(html) => html,
                    Err(err) => {
                        tracing::debug!(
                            target: "fira_enrich::subtitle_hansub",
                            url = %candidate.url,
                            error = %err,
                            "SubtitleCat detail page fetch failed"
                        );
                        return Vec::new();
                    }
                };
                let files = this.parse_detail_files(&detail_html, &candidate.url);
                let mut rows = Vec::new();
                for (lang_prio, target_lang) in targets_clone.iter().enumerate() {
                    let Some(sub_url) = files.get(target_lang) else {
                        continue;
                    };
                    let format = infer_subtitle_format(sub_url.path());
                    let file_id = encode_subtitlecat_id(
                        sub_url.as_str(),
                        candidate.url.as_str(),
                        target_lang,
                    );
                    let display_name = format!(
                        "{} [{}].{}",
                        candidate.title,
                        lang_badge(target_lang),
                        format
                    );
                    rows.push((
                        lang_prio,
                        rank_idx,
                        SubtitleSearchResult {
                            provider: "subtitlecat".to_string(),
                            id: format!("subcat-{rank_idx}-{target_lang}"),
                            file_id,
                            file_name: display_name,
                            language: target_lang.clone(),
                            format,
                            rating: None,
                            download_count: 0,
                            hearing_impaired: false,
                            release: Some(candidate.title.clone()),
                            fps: None,
                            moviehash_match: false,
                            from_trusted: false,
                        },
                    ));
                }
                rows
            });
        }

        let mut collected = Vec::new();
        while let Some(joined) = join_set.join_next().await {
            if let Ok(mut rows) = joined {
                collected.append(&mut rows);
            }
        }
        collected.sort_by_key(|(lang_prio, rank_idx, _)| (*lang_prio, *rank_idx));
        Ok(collected.into_iter().map(|(_, _, item)| item).collect())
    }

    async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle> {
        if !self.enabled {
            return Err(FiraError::unsupported("SubtitleCat client is disabled"));
        }
        let (file_url_str, detail_url_str, lang) = decode_subtitlecat_id(&result.file_id)?;
        let detail_url = self.normalize_detail_url(&detail_url_str).ok_or_else(|| {
            FiraError::invalid("invalid SubtitleCat detail URL in subtitle file_id")
        })?;

        let primary_url = self.normalize_subtitle_url(&file_url_str, &detail_url);
        let raw_bytes = match primary_url {
            Some(url) => match self.fetch_bytes(&url, MAX_SUBTITLE_DOWNLOAD_BYTES).await {
                Ok(b) => b,
                Err(_) => {
                    // 回退：重新解析详情页以防链接刷新
                    let html = self.fetch_html(&detail_url).await?;
                    let files = self.parse_detail_files(&html, &detail_url);
                    let fallback_url = files
                        .get(&lang)
                        .or_else(|| {
                            if lang == "zh-cn" {
                                files.get("zh-tw")
                            } else if lang == "zh-tw" {
                                files.get("zh-cn")
                            } else {
                                None
                            }
                        })
                        .ok_or_else(|| {
                            FiraError::not_found(format!(
                                "SubtitleCat has no {lang} subtitle on detail page"
                            ))
                        })?;
                    self.fetch_bytes(fallback_url, MAX_SUBTITLE_DOWNLOAD_BYTES)
                        .await?
                }
            },
            None => {
                return Err(FiraError::invalid(
                    "invalid SubtitleCat subtitle URL in file_id",
                ));
            }
        };

        let unpacked =
            unpack_subtitle_payload(&raw_bytes, &result.file_name, Some(&result.language))?;
        if !looks_like_subtitle(&unpacked.content) {
            return Err(FiraError::new(
                ErrorCode::Decode,
                "SubtitleCat returned a file that is not a readable subtitle",
            ));
        }

        self.breaker.record_success();
        Ok(DownloadedSubtitle {
            provider: "subtitlecat".to_string(),
            file_id: result.file_id.clone(),
            file_name: unpacked.file_name,
            format: unpacked.format,
            content: unpacked.content,
            remaining_downloads: None,
        })
    }
}

fn encode_subtitlecat_id(file_url: &str, detail_url: &str, lang: &str) -> String {
    let payload = format!("{file_url}\n{detail_url}\n{lang}");
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(payload.as_bytes())
}

fn decode_subtitlecat_id(encoded: &str) -> Result<(String, String, String)> {
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(encoded.trim())
        .map_err(|_| FiraError::invalid("invalid SubtitleCat subtitle file_id encoding"))?;
    let text = String::from_utf8(bytes)
        .map_err(|_| FiraError::invalid("invalid UTF-8 in SubtitleCat subtitle file_id"))?;
    let mut parts = text.splitn(3, '\n');
    let file_url = parts
        .next()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("missing file URL in SubtitleCat file_id"))?;
    let detail_url = parts
        .next()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("missing detail URL in SubtitleCat file_id"))?;
    let lang = parts.next().unwrap_or("zh-cn");
    Ok((
        file_url.to_string(),
        detail_url.to_string(),
        normalize_language_code(lang),
    ))
}

fn detect_subtitlecat_language(id_attr: Option<&str>, path: &str) -> Option<String> {
    if let Some(id) = id_attr {
        let lower = id.trim().to_ascii_lowercase();
        if let Some(raw_lang) = lower.strip_prefix("download_") {
            if !raw_lang.is_empty() {
                return Some(normalize_language_code(raw_lang));
            }
        }
    }
    static SUFFIX_RE: OnceLock<Regex> = OnceLock::new();
    let re = SUFFIX_RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:^|[-_.])(?P<lang>zh-CN|zh-TW|zh-Hans|zh-Hant|chs|cht|chi|zho|eng|en|ja|jpn|ko|kor)\.(?:srt|ass|ssa|vtt)$",
        )
        .unwrap_or_else(|_| unreachable!())
    });
    let caps = re.captures(path)?;
    Some(normalize_language_code(caps.name("lang")?.as_str()))
}

fn lang_badge(lang: &str) -> &'static str {
    match lang {
        "zh-cn" => "简中",
        "zh-tw" => "繁中",
        "en" => "EN",
        "ja" => "JA",
        "ko" => "KO",
        _ => "SUB",
    }
}

fn html_anchor_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?is)<a\b(?P<attrs>[^>]*)>(?P<text>.*?)</a>")
            .unwrap_or_else(|_| unreachable!())
    })
}

fn html_href_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?i)\bhref\s*=\s*(?:"(?P<dq>[^"]*)"|'(?P<sq>[^']*)')"#)
            .unwrap_or_else(|_| unreachable!())
    })
}

fn html_id_regex() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r#"(?i)\bid\s*=\s*(?:"(?P<dq>[^"]*)"|'(?P<sq>[^']*)')"#)
            .unwrap_or_else(|_| unreachable!())
    })
}

fn extract_html_attr(attrs: &str, re: &Regex) -> Option<String> {
    let caps = re.captures(attrs)?;
    let val = caps
        .name("dq")
        .or_else(|| caps.name("sq"))
        .map(|m| m.as_str())?;
    let trimmed = val.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

fn clean_html_text(raw: &str) -> String {
    static TAG_RE: OnceLock<Regex> = OnceLock::new();
    let tag_re = TAG_RE.get_or_init(|| Regex::new(r"<[^>]+>").unwrap_or_else(|_| unreachable!()));
    let no_tags = tag_re.replace_all(raw, " ");
    let decoded = decode_html_entities(&no_tags);
    decoded.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn decode_html_entities(input: &str) -> String {
    if !input.contains('&') {
        return input.to_string();
    }
    input
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&nbsp;", " ")
}

// ---------------------------------------------------------------------------
// Provider 2: ThunderSubtitleClient（迅雷字幕库，CID 哈希 + 关键词双模，零 API Key）
// ---------------------------------------------------------------------------

/// 迅雷字幕库在线客户端（支持 40 位 SHA-1 CID 精确匹配与片名关键词检索，零 API Key）。
#[derive(Clone)]
pub struct ThunderSubtitleClient {
    api_base: url::Url,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
    allow_http_download: bool,
    enabled: bool,
}

impl fmt::Debug for ThunderSubtitleClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ThunderSubtitleClient")
            .field("api_base", &self.api_base.as_str())
            .field("enabled", &self.enabled)
            .field("circuit_state", &self.breaker.state())
            .finish()
    }
}

impl ThunderSubtitleClient {
    /// 使用官方迅雷字幕接口创建客户端。
    pub fn new() -> Result<Self> {
        let client = build_hansub_http_client(Duration::from_secs(15))?;
        Self::with_endpoint(DEFAULT_THUNDER_API_BASE, client)
    }

    /// 使用自定义端点创建迅雷字幕客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl AsRef<str>, client: reqwest::Client) -> Result<Self> {
        let parsed = url::Url::parse(api_base.as_ref().trim())
            .map_err(|e| FiraError::invalid(format!("invalid Thunder API base URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "Thunder API base URL must use http or https",
            ));
        }
        let allow_http_download = parsed.scheme() == "http";
        Ok(Self {
            api_base: parsed,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("thunder")),
            allow_http_download,
            enabled: true,
        })
    }

    /// 自定义熔断器。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = breaker;
        self
    }

    async fn fetch_thunder_entries(
        &self,
        cid: Option<&str>,
        name: Option<&str>,
    ) -> Result<Vec<ThunderSubtitleEntry>> {
        let mut url = self.api_base.clone();
        {
            let mut pairs = url.query_pairs_mut();
            if let Some(c) = cid.map(str::trim).filter(|c| !c.is_empty()) {
                pairs.append_pair("cid", c);
            }
            if let Some(n) = name.map(str::trim).filter(|n| !n.is_empty()) {
                pairs.append_pair("name", n);
            }
        }

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, HANSUB_BROWSER_USER_AGENT)
            .header(reqwest::header::ACCEPT, "application/json")
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("Thunder subtitle search failed: {}", e.without_url()),
                )
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.as_u16() == 429 || status.is_server_error() {
                self.breaker.record_failure();
            }
            return Err(FiraError::new(
                if status.as_u16() == 429 {
                    ErrorCode::RateLimited
                } else {
                    ErrorCode::Network
                },
                format!("Thunder subtitle search returned HTTP {}", status.as_u16()),
            ));
        }

        let payload: ThunderApiResponse = resp.json().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode Thunder subtitle JSON: {}",
                    e.without_url()
                ),
            )
        })?;

        self.breaker.record_success();
        Ok(payload.data)
    }

    fn build_keyword_query(query: &SubtitleSearchQuery) -> Option<String> {
        let base = query
            .title
            .as_deref()
            .map(sanitize_query_text)
            .filter(|s| !s.is_empty())
            .or_else(|| {
                query
                    .original_title
                    .as_deref()
                    .map(sanitize_query_text)
                    .filter(|s| !s.is_empty())
            })
            .or_else(|| {
                query
                    .file_name
                    .as_deref()
                    .map(sanitize_query_text)
                    .filter(|s| !s.is_empty())
            })?;
        if let (Some(s), Some(e)) = (query.season, query.episode) {
            if !base
                .to_ascii_lowercase()
                .contains(&format!("s{s:02}e{e:02}"))
            {
                return Some(format!("{base} S{s:02}E{e:02}"));
            }
        }
        Some(base)
    }
}

#[derive(Debug, Deserialize)]
struct ThunderApiResponse {
    #[serde(default)]
    data: Vec<ThunderSubtitleEntry>,
}

#[derive(Debug, Deserialize)]
struct ThunderSubtitleEntry {
    #[serde(default)]
    gcid: String,
    #[serde(default)]
    cid: String,
    #[serde(default)]
    url: String,
    #[serde(default)]
    ext: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    simple_name: String,
    #[serde(default)]
    languages: Vec<String>,
    #[serde(default)]
    score: f32,
    #[serde(default)]
    fingerprintf_score: f32,
}

fn map_thunder_language(languages: &[String], name: &str) -> String {
    for raw in languages {
        let trimmed = raw.trim();
        let lower = trimmed.to_ascii_lowercase();
        if trimmed.contains("简体") || trimmed.contains("简中") || lower.contains("chs") {
            return "zh-cn".to_string();
        }
        if trimmed.contains("繁体") || trimmed.contains("繁中") || lower.contains("cht") {
            return "zh-tw".to_string();
        }
        if trimmed.contains("双语") {
            return "zh-cn".to_string();
        }
        if trimmed.contains("英") || lower == "en" || lower == "eng" {
            return "en".to_string();
        }
        if trimmed.contains("日") || lower == "ja" || lower == "jpn" {
            return "ja".to_string();
        }
    }
    let lower_name = name.to_ascii_lowercase();
    if lower_name.contains("cht") || name.contains("繁") {
        "zh-tw".to_string()
    } else if lower_name.contains("chs") || name.contains("简") || name.contains("中") {
        "zh-cn".to_string()
    } else if lower_name.contains(".en.") || lower_name.contains("eng") {
        "en".to_string()
    } else {
        "zh-cn".to_string()
    }
}

#[async_trait]
impl SubtitleProvider for ThunderSubtitleClient {
    fn provider_id(&self) -> &str {
        "thunder"
    }

    fn is_enabled(&self) -> bool {
        self.enabled
    }

    async fn search(&self, query: &SubtitleSearchQuery) -> Result<Vec<SubtitleSearchResult>> {
        if !self.enabled || query.is_empty() {
            return Ok(Vec::new());
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Thunder provider circuit breaker is open",
            ));
        }

        let cid = query
            .thunder_cid
            .as_deref()
            .map(str::trim)
            .filter(|c| c.len() == 40 && c.chars().all(|ch| ch.is_ascii_hexdigit()));
        let keyword = Self::build_keyword_query(query);
        let file_name = query
            .file_name
            .as_deref()
            .map(sanitize_query_text)
            .filter(|s| !s.is_empty());

        if cid.is_none() && keyword.is_none() {
            return Ok(Vec::new());
        }

        let mut raw_entries: Vec<(bool, ThunderSubtitleEntry)> = Vec::new();
        let mut last_err: Option<FiraError> = None;

        if let Some(cid_val) = cid {
            let name_hint = file_name.as_deref().or(keyword.as_deref());
            match self.fetch_thunder_entries(Some(cid_val), name_hint).await {
                Ok(entries) => {
                    for e in entries {
                        raw_entries.push((true, e));
                    }
                }
                Err(err) => last_err = Some(err),
            }
        }

        if let Some(kw) = keyword.as_deref() {
            // 若 CID 命中不足 5 条，补充片名关键词检索
            if raw_entries.len() < 5 {
                match self.fetch_thunder_entries(None, Some(kw)).await {
                    Ok(entries) => {
                        for e in entries {
                            raw_entries.push((false, e));
                        }
                    }
                    Err(err) => {
                        if raw_entries.is_empty() {
                            last_err = Some(err);
                        }
                    }
                }
            }
        }

        if raw_entries.is_empty() {
            if let Some(err) = last_err {
                return Err(err);
            }
            return Ok(Vec::new());
        }

        let requested_langs: HashSet<String> = query
            .languages
            .iter()
            .map(|l| normalize_language_code(l))
            .collect();

        let mut seen_urls = HashSet::new();
        let mut all_results = Vec::new();
        for (idx, (from_cid, entry)) in raw_entries.into_iter().enumerate() {
            let url_trimmed = entry.url.trim();
            if url_trimmed.is_empty() {
                continue;
            }
            let Ok(parsed) = url::Url::parse(url_trimmed) else {
                continue;
            };
            if parsed.scheme() != "https"
                && !(self.allow_http_download && parsed.scheme() == "http")
            {
                continue;
            }
            if !seen_urls.insert(url_trimmed.to_string()) {
                continue;
            }

            let file_name = if !entry.name.trim().is_empty() {
                entry.name.trim().to_string()
            } else if !entry.simple_name.trim().is_empty() {
                entry.simple_name.trim().to_string()
            } else {
                format!(
                    "thunder_{}.{}",
                    idx,
                    if entry.ext.trim().is_empty() {
                        "srt"
                    } else {
                        entry.ext.trim()
                    }
                )
            };
            let format = if !entry.ext.trim().is_empty() {
                entry
                    .ext
                    .trim()
                    .trim_start_matches('.')
                    .to_ascii_lowercase()
            } else {
                infer_subtitle_format(&file_name)
            };
            let language = map_thunder_language(&entry.languages, &file_name);
            let id = if !entry.gcid.trim().is_empty() {
                entry.gcid.trim().to_string()
            } else if !entry.cid.trim().is_empty() {
                entry.cid.trim().to_string()
            } else {
                format!("thunder-{idx}")
            };
            let rating = if entry.score.is_finite() && entry.score > 0.0 {
                Some((entry.score / 10.0).clamp(0.1, 10.0))
            } else {
                None
            };
            let release = if !entry.simple_name.trim().is_empty() {
                Some(entry.simple_name.trim().to_string())
            } else {
                None
            };

            all_results.push(SubtitleSearchResult {
                provider: "thunder".to_string(),
                id,
                file_id: url_trimmed.to_string(),
                file_name,
                language,
                format,
                rating,
                download_count: 0,
                hearing_impaired: false,
                release,
                fps: None,
                moviehash_match: from_cid || entry.fingerprintf_score > 0.0,
                from_trusted: false,
            });
        }

        // 若用户指定了语言列表且存在匹配项，则仅保留匹配语言的候选；否则温和返回全部结果
        if !requested_langs.is_empty() {
            let filtered: Vec<SubtitleSearchResult> = all_results
                .iter()
                .filter(|r| requested_langs.contains(&r.language))
                .cloned()
                .collect();
            if !filtered.is_empty() {
                return Ok(filtered.into_iter().take(20).collect());
            }
        }
        Ok(all_results.into_iter().take(20).collect())
    }

    async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle> {
        if !self.enabled {
            return Err(FiraError::unsupported(
                "Thunder subtitle client is disabled",
            ));
        }
        let url = url::Url::parse(result.file_id.trim())
            .map_err(|_| FiraError::invalid("invalid Thunder subtitle download URL"))?;
        if url.scheme() != "https" && !(self.allow_http_download && url.scheme() == "http") {
            return Err(FiraError::invalid(
                "Thunder subtitle download URL must use https",
            ));
        }

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, HANSUB_BROWSER_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("Thunder subtitle download failed: {}", e.without_url()),
                )
            })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!(
                    "Thunder subtitle download returned HTTP {}",
                    resp.status().as_u16()
                ),
            ));
        }
        if let Some(len) = resp.content_length() {
            if len as usize > MAX_SUBTITLE_DOWNLOAD_BYTES {
                return Err(FiraError::invalid(format!(
                    "Thunder subtitle size {len} exceeds maximum {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes"
                )));
            }
        }
        let bytes = resp.bytes().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!("failed to read Thunder subtitle bytes: {}", e.without_url()),
            )
        })?;
        if bytes.len() > MAX_SUBTITLE_DOWNLOAD_BYTES {
            return Err(FiraError::invalid(format!(
                "Thunder subtitle payload {} exceeds maximum {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes",
                bytes.len()
            )));
        }

        let unpacked = unpack_subtitle_payload(&bytes, &result.file_name, Some(&result.language))?;
        if !looks_like_subtitle(&unpacked.content) {
            return Err(FiraError::new(
                ErrorCode::Decode,
                "Thunder returned a file that is not a readable subtitle",
            ));
        }

        self.breaker.record_success();
        Ok(DownloadedSubtitle {
            provider: "thunder".to_string(),
            file_id: result.file_id.clone(),
            file_name: unpacked.file_name,
            format: unpacked.format,
            content: unpacked.content,
            remaining_downloads: None,
        })
    }
}

// ---------------------------------------------------------------------------
// Provider 3: ShooterSubtitleClient（射手 / SVPlayer 4 点 MD5 哈希匹配，零 API Key）
// ---------------------------------------------------------------------------

/// 射手（SVPlayer）在线字幕客户端（基于 4 点 MD5 文件哈希精确匹配，零 API Key）。
#[derive(Clone)]
pub struct ShooterSubtitleClient {
    api_base: url::Url,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
    allow_http_download: bool,
    enabled: bool,
}

impl fmt::Debug for ShooterSubtitleClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ShooterSubtitleClient")
            .field("api_base", &self.api_base.as_str())
            .field("enabled", &self.enabled)
            .field("circuit_state", &self.breaker.state())
            .finish()
    }
}

impl ShooterSubtitleClient {
    /// 使用官方射手字幕接口创建客户端。
    pub fn new() -> Result<Self> {
        let client = build_hansub_http_client(Duration::from_secs(12))?;
        Self::with_endpoint(DEFAULT_SHOOTER_API_BASE, client)
    }

    /// 使用自定义端点创建射手客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl AsRef<str>, client: reqwest::Client) -> Result<Self> {
        let parsed = url::Url::parse(api_base.as_ref().trim())
            .map_err(|e| FiraError::invalid(format!("invalid Shooter API base URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "Shooter API base URL must use http or https",
            ));
        }
        let allow_http_download = parsed.scheme() == "http";
        Ok(Self {
            api_base: parsed,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("shooter")),
            allow_http_download,
            enabled: true,
        })
    }

    /// 自定义熔断器。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = breaker;
        self
    }
}

#[derive(Debug, Deserialize)]
struct ShooterEntry {
    #[serde(rename = "Desc", default)]
    desc: String,
    #[serde(rename = "Files", default)]
    files: Vec<ShooterFile>,
}

#[derive(Debug, Deserialize)]
struct ShooterFile {
    #[serde(rename = "Ext", default)]
    ext: String,
    #[serde(rename = "Link", default)]
    link: String,
}

#[async_trait]
impl SubtitleProvider for ShooterSubtitleClient {
    fn provider_id(&self) -> &str {
        "shooter"
    }

    fn is_enabled(&self) -> bool {
        self.enabled
    }

    async fn search(&self, query: &SubtitleSearchQuery) -> Result<Vec<SubtitleSearchResult>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let Some(filehash) = query
            .shooter_hash
            .as_deref()
            .map(str::trim)
            .filter(|h| h.split(';').count() == 4)
        else {
            // 射手 API 需要精确 4 点 MD5 文件哈希，纯片名搜索直接跳过以免浪费请求
            return Ok(Vec::new());
        };
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Shooter provider circuit breaker is open",
            ));
        }

        let pathinfo = query
            .file_name
            .as_deref()
            .map(sanitize_query_text)
            .filter(|s| !s.is_empty())
            .or_else(|| {
                query
                    .title
                    .as_deref()
                    .map(sanitize_query_text)
                    .filter(|s| !s.is_empty())
            })
            .unwrap_or_else(|| "video.mkv".to_string());

        let only_english = !query.languages.is_empty()
            && query
                .languages
                .iter()
                .all(|l| normalize_language_code(l) == "en");
        let lang_param = if only_english { "Eng" } else { "Chn" };
        let result_lang = if only_english { "en" } else { "zh-cn" };

        let resp = self
            .client
            .post(self.api_base.clone())
            .header(reqwest::header::USER_AGENT, HANSUB_BROWSER_USER_AGENT)
            .form(&[
                ("filehash", filehash),
                ("pathinfo", pathinfo.as_str()),
                ("format", "json"),
                ("lang", lang_param),
            ])
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("Shooter subtitle search failed: {}", e.without_url()),
                )
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.as_u16() == 429 || status.is_server_error() {
                self.breaker.record_failure();
            }
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("Shooter subtitle search returned HTTP {}", status.as_u16()),
            ));
        }

        let body = resp.bytes().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!("failed to read Shooter response: {}", e.without_url()),
            )
        })?;

        self.breaker.record_success();

        // 射手无命中时返回空体或单字节 0xFF
        if body.is_empty() || body.as_ref() == [0xFF] {
            return Ok(Vec::new());
        }

        let entries: Vec<ShooterEntry> = match serde_json::from_slice(&body) {
            Ok(v) => v,
            Err(_) => return Ok(Vec::new()),
        };

        let stem = pathinfo
            .rsplit_once('.')
            .map_or(pathinfo.as_str(), |(s, _)| s);
        let mut results = Vec::new();
        let mut seen = HashSet::new();
        for (e_idx, entry) in entries.into_iter().enumerate() {
            for (f_idx, file) in entry.files.into_iter().enumerate() {
                let link = file.link.trim();
                if link.is_empty() || !seen.insert(link.to_string()) {
                    continue;
                }
                let Ok(parsed) = url::Url::parse(link) else {
                    continue;
                };
                if parsed.scheme() != "https"
                    && !(self.allow_http_download && parsed.scheme() == "http")
                {
                    continue;
                }
                let ext = file.ext.trim().trim_start_matches('.').to_ascii_lowercase();
                let format = if ext.is_empty() {
                    "srt".to_string()
                } else {
                    ext
                };
                let desc = entry.desc.trim();
                let file_name = if !desc.is_empty() {
                    format!("{stem} ({desc}).{format}")
                } else {
                    format!("{stem}.shooter_{}.{format}", e_idx + 1)
                };

                results.push(SubtitleSearchResult {
                    provider: "shooter".to_string(),
                    id: format!("shooter-{e_idx}-{f_idx}"),
                    file_id: link.to_string(),
                    file_name,
                    language: result_lang.to_string(),
                    format,
                    rating: None,
                    download_count: 0,
                    hearing_impaired: false,
                    release: if desc.is_empty() {
                        Some(pathinfo.clone())
                    } else {
                        Some(desc.to_string())
                    },
                    fps: None,
                    moviehash_match: true,
                    from_trusted: false,
                });
            }
        }
        Ok(results)
    }

    async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle> {
        if !self.enabled {
            return Err(FiraError::unsupported(
                "Shooter subtitle client is disabled",
            ));
        }
        let url = url::Url::parse(result.file_id.trim())
            .map_err(|_| FiraError::invalid("invalid Shooter subtitle download URL"))?;
        if url.scheme() != "https" && !(self.allow_http_download && url.scheme() == "http") {
            return Err(FiraError::invalid(
                "Shooter subtitle download URL must use https",
            ));
        }

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, HANSUB_BROWSER_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("Shooter subtitle download failed: {}", e.without_url()),
                )
            })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!(
                    "Shooter subtitle download returned HTTP {}",
                    resp.status().as_u16()
                ),
            ));
        }
        if let Some(len) = resp.content_length() {
            if len as usize > MAX_SUBTITLE_DOWNLOAD_BYTES {
                return Err(FiraError::invalid(format!(
                    "Shooter subtitle size {len} exceeds maximum {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes"
                )));
            }
        }
        let bytes = resp.bytes().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!("failed to read Shooter subtitle bytes: {}", e.without_url()),
            )
        })?;
        if bytes.len() > MAX_SUBTITLE_DOWNLOAD_BYTES {
            return Err(FiraError::invalid(format!(
                "Shooter subtitle payload {} exceeds maximum {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes",
                bytes.len()
            )));
        }

        let unpacked = unpack_subtitle_payload(&bytes, &result.file_name, Some(&result.language))?;
        if !looks_like_subtitle(&unpacked.content) {
            return Err(FiraError::new(
                ErrorCode::Decode,
                "Shooter returned a file that is not a readable subtitle",
            ));
        }

        self.breaker.record_success();
        Ok(DownloadedSubtitle {
            provider: "shooter".to_string(),
            file_id: result.file_id.clone(),
            file_name: unpacked.file_name,
            format: unpacked.format,
            content: unpacked.content,
            remaining_downloads: None,
        })
    }
}

fn build_hansub_http_client(timeout: Duration) -> Result<reqwest::Client> {
    reqwest::Client::builder()
        .user_agent(HANSUB_BROWSER_USER_AGENT)
        .timeout(timeout)
        .connect_timeout(Duration::from_secs(6))
        .pool_max_idle_per_host(4)
        .build()
        .map_err(|e| FiraError::internal(format!("failed to build subtitle HTTP client: {e}")))
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::subtitle_search::{OpenSubtitlesClient, SubtitleSearchHub};
    use axum::extract::{Form, Query, State};
    use axum::http::StatusCode;
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use flate2::write::GzEncoder;
    use flate2::Compression;
    use std::io::Write;
    use zip::write::SimpleFileOptions;

    #[test]
    fn sha1_matches_rfc3174_vectors() {
        let mut h = Sha1Hasher::new();
        assert_eq!(
            hex::encode(h.finalize()),
            "da39a3ee5e6b4b0d3255bfef95601890afd80709"
        );

        h = Sha1Hasher::new();
        h.update(b"abc");
        assert_eq!(
            hex::encode(h.finalize()),
            "a9993e364706816aba3e25717850c26c9cd0d89d"
        );

        h = Sha1Hasher::new();
        h.update(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq");
        assert_eq!(
            hex::encode(h.finalize()),
            "84983e441c3bd26ebaae4aa1f95129e5e54670f1"
        );
    }

    #[test]
    fn thunder_cid_and_shooter_hash_from_reader_match_range_slices() {
        let mut data = vec![0u8; 100_000];
        for (i, b) in data.iter_mut().enumerate() {
            *b = (i % 251) as u8;
        }

        // Thunder CID
        let ranges = thunder_cid_ranges(data.len() as u64).unwrap();
        assert_eq!(ranges.len(), 3);
        let slices: Vec<&[u8]> = ranges
            .iter()
            .map(|(off, len)| &data[*off as usize..(*off + *len) as usize])
            .collect();
        let expected_cid = compute_thunder_cid(&slices).unwrap();
        assert_eq!(expected_cid.len(), 40);
        assert!(expected_cid
            .chars()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_lowercase()));

        let mut cursor = Cursor::new(&data);
        let reader_cid = compute_thunder_cid_from_reader(&mut cursor).unwrap();
        assert_eq!(reader_cid, expected_cid);

        // Shooter 4-point MD5
        let s_ranges = shooter_hash_ranges(data.len() as u64).unwrap();
        let s_arr: [&[u8]; 4] = [
            &data[s_ranges[0].0 as usize..(s_ranges[0].0 + s_ranges[0].1) as usize],
            &data[s_ranges[1].0 as usize..(s_ranges[1].0 + s_ranges[1].1) as usize],
            &data[s_ranges[2].0 as usize..(s_ranges[2].0 + s_ranges[2].1) as usize],
            &data[s_ranges[3].0 as usize..(s_ranges[3].0 + s_ranges[3].1) as usize],
        ];
        let expected_shooter = compute_shooter_hash(&s_arr);
        assert_eq!(expected_shooter.split(';').count(), 4);

        let mut cursor2 = Cursor::new(&data);
        let reader_shooter = compute_shooter_hash_from_reader(&mut cursor2).unwrap();
        assert_eq!(reader_shooter, expected_shooter);
    }

    #[test]
    fn hansub_title_and_code_matchers_work_like_plugin() {
        assert_eq!(
            choose_hansub_title(Some("盗梦空间"), Some("Inception"), Some("Inception 2010")),
            "Inception"
        );
        assert_eq!(
            extract_movie_title_from_path(
                "Movies/Inception.2010.2160p.WEB-DL.x265.mkv",
                Some(2010)
            ),
            "Inception"
        );
        assert_eq!(
            extract_series_from_path("TV/Breaking.Bad.S01E01.1080p.BluRay.mkv"),
            "Breaking Bad"
        );
        assert_eq!(build_movie_query("Inception", Some(2010)), "Inception 2010");
        assert_eq!(
            build_episode_query("Breaking Bad", Some(1), Some(2)),
            "Breaking Bad S01E02"
        );
        assert_eq!(
            rank_movie_title(
                "Inception.2010.1080p.BluRay",
                "Inception",
                Some(2010),
                false
            ),
            Some(0)
        );
        assert_eq!(
            rank_movie_title("Inception.2012.Fake", "Inception", Some(2010), false),
            None
        );
        assert_eq!(
            rank_episode_title(
                "Breaking.Bad.S01E02.720p",
                "Breaking Bad",
                Some(1),
                Some(2),
                false
            ),
            Some(0)
        );
        assert_eq!(
            extract_release_code("[1080P]ABC-123-ch.mp4"),
            Some("ABC-123".to_string())
        );
        assert_eq!(
            extract_release_code("FC2-PPV-1234567.mkv"),
            Some("FC2-PPV-1234567".to_string())
        );
        assert_eq!(extract_release_code("Inception.2010.1080p.mkv"), None);
    }

    #[test]
    fn zip_and_gzip_unpacking_and_cjk_decoding_work() {
        // 构造包含英文 SRT 与 GB18030 编码简体 ASS 的 ZIP 包
        let mut zip_buf = Cursor::new(Vec::new());
        {
            let mut writer = zip::ZipWriter::new(&mut zip_buf);
            let opts = SimpleFileOptions::default();
            writer.start_file("movie.en.srt", opts).unwrap();
            writer
                .write_all(b"1\n00:00:01,000 --> 00:00:03,000\nHello\n")
                .unwrap();

            writer.start_file("movie.chs.ass", opts).unwrap();
            let (gbk_bytes, _, _) = encoding_rs::GB18030.encode(
                "[Script Info]\nTitle: 测试\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,你好世界\n",
            );
            writer.write_all(&gbk_bytes).unwrap();
            writer.finish().unwrap();
        }
        let unpacked =
            unpack_subtitle_payload(&zip_buf.into_inner(), "bundle.zip", Some("zh-cn")).unwrap();
        assert_eq!(unpacked.file_name, "movie.chs.ass");
        assert_eq!(unpacked.format, "ass");
        assert!(looks_like_subtitle(&unpacked.content));
        let decoded = decode_subtitle_bytes(&unpacked.content);
        assert!(decoded.contains("你好世界"));

        // 构造 GZ 压缩的 Big5 繁体字幕
        let (big5_bytes, _, _) =
            encoding_rs::BIG5.encode("1\n00:00:01,000 --> 00:00:04,000\n繁體中文字幕\n");
        let mut gz = GzEncoder::new(Vec::new(), Compression::default());
        gz.write_all(&big5_bytes).unwrap();
        let gz_bytes = gz.finish().unwrap();
        let unpacked_gz =
            unpack_subtitle_payload(&gz_bytes, "movie.zh-tw.srt.gz", Some("zh-tw")).unwrap();
        assert_eq!(unpacked_gz.file_name, "movie.zh-tw.srt");
        assert_eq!(unpacked_gz.format, "srt");
        assert!(looks_like_subtitle(&unpacked_gz.content));
        assert!(decode_subtitle_bytes(&unpacked_gz.content).contains("繁體中文字幕"));

        // 拒绝 HTML 403 页面
        assert!(!looks_like_subtitle(
            b"<!DOCTYPE html><html><body>403 Forbidden</body></html>"
        ));
    }

    #[tokio::test]
    async fn subtitlecat_search_and_download_flow_works() {
        let app = Router::new()
            .route(
                "/index.php",
                get(|Query(params): Query<HashMap<String, String>>| async move {
                    assert_eq!(
                        params.get("search").map(String::as_str),
                        Some("Dune 2021")
                    );
                    r#"<html><body><table class="table sub-table">
                        <tr><td><a href="subs/1852/Dune.2021.2160p.html">Dune.2021.2160p</a></td></tr>
                        <tr><td><a href="subs/1999/Dune.1984.html">Dune.1984</a></td></tr>
                    </table></body></html>"#
                }),
            )
            .route(
                "/subs/1852/Dune.2021.2160p.html",
                get(|| async {
                    r#"<html><body>
                        <a id="download_zh-CN" href="/subs/1854/Dune.2021-zh-CN.srt">Download</a>
                        <a id="download_en" href="/subs/1852/Dune.2021-en.srt">Download</a>
                    </body></html>"#
                }),
            )
            .route(
                "/subs/1854/Dune.2021-zh-CN.srt",
                get(|| async { "1\n00:00:01,000 --> 00:00:03,000\n沙丘\n" }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let client =
            SubtitleCatClient::with_endpoint(format!("http://{addr}"), reqwest::Client::new())
                .unwrap();

        let query = SubtitleSearchQuery::new()
            .with_title("沙丘")
            .with_original_title("Dune")
            .with_year(2021)
            .with_languages(["zh-cn", "en"]);
        let results = client.search(&query).await.unwrap();
        assert_eq!(results.len(), 2);
        assert_eq!(results[0].provider, "subtitlecat");
        assert_eq!(results[0].language, "zh-cn");
        assert_eq!(results[1].language, "en");

        let dl = client.download(&results[0]).await.unwrap();
        assert_eq!(dl.provider, "subtitlecat");
        assert_eq!(dl.format, "srt");
        assert!(dl.to_utf8_lossy().contains("沙丘"));

        server.abort();
    }

    #[tokio::test]
    async fn thunder_shooter_and_partial_403_resilience_in_hub() {
        let base_url = Arc::new(tokio::sync::Mutex::new(String::new()));
        let app = Router::new()
            .route(
                "/opensubtitles/subtitles",
                get(|| async {
                    (
                        StatusCode::FORBIDDEN,
                        Json(serde_json::json!({ "message": "You cannot consume this service" })),
                    )
                }),
            )
            .route(
                "/thunder/subtitle",
                get(
                    |State(base): State<Arc<tokio::sync::Mutex<String>>>,
                     Query(params): Query<HashMap<String, String>>| async move {
                        let b = base.lock().await.clone();
                        let matched_cid = params.contains_key("cid");
                        Json(serde_json::json!({
                            "code": 0,
                            "data": [{
                                "gcid": "GCID123",
                                "cid": "CID123",
                                "url": format!("{b}/dl/thunder.ass"),
                                "ext": "ass",
                                "name": "盗梦空间.chs.ass",
                                "simple_name": "简体[ASS]盗梦空间",
                                "languages": ["简体"],
                                "score": 85.0,
                                "fingerprintf_score": if matched_cid { 100.0 } else { 0.0 }
                            }]
                        }))
                    },
                ),
            )
            .route(
                "/dl/thunder.ass",
                get(|| async {
                    "[Script Info]\nTitle: Inception\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,盗梦空间\n"
                }),
            )
            .route(
                "/shooter/subapi.php",
                post(
                    |State(base): State<Arc<tokio::sync::Mutex<String>>>,
                     Form(form): Form<HashMap<String, String>>| async move {
                        assert!(form.contains_key("filehash"));
                        let b = base.lock().await.clone();
                        Json(serde_json::json!([{
                            "Desc": "蓝光简英",
                            "Delay": 0,
                            "Files": [{
                                "Ext": "srt",
                                "Link": format!("{b}/dl/shooter.srt")
                            }]
                        }]))
                    },
                ),
            )
            .route(
                "/dl/shooter.srt",
                get(|| async { "1\n00:00:01,000 --> 00:00:03,000\nShooter 精确匹配\n" }),
            )
            .with_state(base_url.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        *base_url.lock().await = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let mut hub = SubtitleSearchHub::new();
        // OpenSubtitles 返回 403，但绝不能拖垮整个多源搜索！
        let os_403 = OpenSubtitlesClient::with_endpoint(
            format!("http://{addr}/opensubtitles"),
            Some("bad-key".to_string()),
            reqwest::Client::new(),
        )
        .unwrap()
        .with_min_interval(Duration::ZERO);
        let thunder = ThunderSubtitleClient::with_endpoint(
            format!("http://{addr}/thunder/subtitle"),
            reqwest::Client::new(),
        )
        .unwrap();
        let shooter = ShooterSubtitleClient::with_endpoint(
            format!("http://{addr}/shooter/subapi.php"),
            reqwest::Client::new(),
        )
        .unwrap();

        hub.register(Arc::new(os_403));
        hub.register(Arc::new(thunder));
        hub.register(Arc::new(shooter));

        let query = SubtitleSearchQuery::new()
            .with_title("盗梦空间")
            .with_file_name("Inception.2010.mkv")
            .with_thunder_cid("0123456789ABCDEF0123456789ABCDEF01234567")
            .with_shooter_hash(
                "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb;cccccccccccccccccccccccccccccccc;dddddddddddddddddddddddddddddddd",
            )
            .with_languages(["zh-cn"]);

        let report = hub.search_all_detailed(&query).await;
        assert_eq!(report.provider_errors.len(), 1);
        assert_eq!(report.provider_errors[0].0, "opensubtitles");
        assert!(report.provider_errors[0].1.contains("403"));
        assert_eq!(report.succeeded_providers.len(), 2);

        let results = hub.search_all_resilient(&query).await.unwrap();
        assert_eq!(results.len(), 2);
        assert!(results
            .iter()
            .any(|r| r.provider == "thunder" && r.moviehash_match));
        assert!(results
            .iter()
            .any(|r| r.provider == "shooter" && r.moviehash_match));

        let thunder_item = results.iter().find(|r| r.provider == "thunder").unwrap();
        let dl_t = hub.download(thunder_item).await.unwrap();
        assert_eq!(dl_t.format, "ass");
        assert!(dl_t.to_utf8_lossy().contains("盗梦空间"));

        let shooter_item = results.iter().find(|r| r.provider == "shooter").unwrap();
        let dl_s = hub.download(shooter_item).await.unwrap();
        assert_eq!(dl_s.format, "srt");
        assert!(dl_s.to_utf8_lossy().contains("Shooter 精确匹配"));

        server.abort();
    }
}
