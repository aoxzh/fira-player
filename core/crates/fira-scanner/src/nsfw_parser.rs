// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Official NSFW Metadata Parser (Peach-Mitao release codes + MHTI adult-anime cleanup).
//!
//! **Strict Default-OFF Compliance**:
//! - Purely local filename/directory parsing — zero network calls, zero bundled URLs.
//! - Must ONLY be invoked via [`parse_nsfw_filename_if_enabled`] when
//!   `plugins.official_nsfw_enabled == "true"`.

use fira_types::{NsfwSubKind, NsfwTags};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::OnceLock;

/// 解析后的私有 NSFW 文件名元数据（覆盖 Peach-Mitao 番号与 MHTI 里番/OVA 场景）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedNsfwFilename {
    /// 标准化发行番号（如 `SSIS-123`、`FC2-PPV-1234567`、`HEYZO-1234`、`1PON-012345_678`）。
    pub release_code: Option<String>,
    /// 清理后的展示标题 / 检索标题。
    pub clean_title: String,
    /// MHTI 无字幕组前缀的回退检索词（用于刮削二次检索）。
    pub fallback_query: Option<String>,
    /// 内容细分类型（`jav` / `ova` / `other`）。
    pub subkind: NsfwSubKind,
    /// 季号（OVA / SP / OAD / 特典 映射为 `Some(0)`）。
    pub season: Option<u32>,
    /// 集号（支持 `#01`、`＃１`、第1話、Vol.1、尾随裸数字等）。
    pub episode: Option<u32>,
    /// 结构化标签（中文字幕 `-C`、无码 `-U`、4K、流出、VR、分卷序号等）。
    pub tags: NsfwTags,
}

/// 严格默认关闭门禁：仅当 `enabled == true` 时才执行 Peach / MHTI 解析；关闭时始终返回 `None`。
pub fn parse_nsfw_filename_if_enabled(
    enabled: bool,
    filename: &str,
    parent_dir: Option<&str>,
) -> Option<ParsedNsfwFilename> {
    if !enabled {
        return None;
    }
    Some(parse_nsfw_filename(filename, parent_dir))
}

/// 统一入口：优先识别 Peach 发行番号；未命中番号时走 MHTI 里番/OVA 多阶段清理管线。
pub fn parse_nsfw_filename(filename: &str, parent_dir: Option<&str>) -> ParsedNsfwFilename {
    if parse_peach_release_code(filename).is_some() {
        parse_peach_filename(filename)
    } else {
        parse_mhti_anime_filename(filename, parent_dir)
    }
}

/// 仅提取标准化 Peach / 制片商发行番号。
///
/// 支持模式：
/// - `FC2-PPV-1234567` / `FC2PPV-1234567` / `FC2_PPV_1234567` / `FC2-1234567`
/// - `HEYZO-1234` / `HEYZO_1234`
/// - `1PON` / `CARIB` / `10MUSUME` / `PACO` 日期编号（`\d{6}[_-]\d{2,3}`）
/// - `T28-123` / `S2MBD-012` / `MKD-S123` / `N1234`
/// - 标准字母数字番号 `[A-Z]{2,6}[-_ ]?\d{2,5}` -> `ABC-123`（自动过滤 `H264`/`H265`/`1080P`/`CD1`/`S01E01` 等技术词）
pub fn parse_peach_release_code(input: &str) -> Option<String> {
    let stem = strip_video_extension(input);
    let normalized = normalize_fullwidth_ascii(stem);

    // 1. FC2-PPV-1234567
    if let Some(re) = re_fc2() {
        if let Some(caps) = re.captures(&normalized) {
            if let Some(digits) = caps.get(1) {
                return Some(format!("FC2-PPV-{}", digits.as_str()));
            }
        }
    }

    // 2. HEYZO-1234
    if let Some(re) = re_heyzo() {
        if let Some(caps) = re.captures(&normalized) {
            if let Some(digits) = caps.get(1) {
                return Some(format!("HEYZO-{}", digits.as_str()));
            }
        }
    }

    // 3. 1PON / CARIB / 10MUSUME / PACO explicit or bare date code (\d{6}[_-]\d{2,3})
    if let Some(re) = re_date_studio_code() {
        if let Some(caps) = re.captures(&normalized) {
            let prefix = caps
                .get(1)
                .map(|m| canonical_date_studio(m.as_str()))
                .unwrap_or_default();
            let date = caps.get(2).map(|m| m.as_str()).unwrap_or_default();
            let seq = caps.get(3).map(|m| m.as_str()).unwrap_or_default();
            if !date.is_empty() && !seq.is_empty() {
                if prefix.is_empty() {
                    return Some(format!("{date}_{seq}"));
                }
                return Some(format!("{prefix}-{date}_{seq}"));
            }
        }
    }

    // 4. Special alphanumeric prefixes: T28-123, S2MBD-012, MKD-S123, 3DSVR-0123
    if let Some(re) = re_special_studio_code() {
        if let Some(caps) = re.captures(&normalized) {
            let p1 = caps
                .get(1)
                .map(|m| m.as_str().to_ascii_uppercase())
                .unwrap_or_default();
            let p2 = caps
                .get(2)
                .map(|m| m.as_str().to_ascii_uppercase())
                .unwrap_or_default();
            if !p1.is_empty() && !p2.is_empty() {
                return Some(format!("{p1}-{p2}"));
            }
        }
    }

    // 5. Standard studio code: [A-Z]{2,6}[-_ ]?\d{2,5}
    if let Some(re) = re_standard_code() {
        for caps in re.captures_iter(&normalized) {
            let Some(prefix_m) = caps.get(1) else {
                continue;
            };
            let Some(digits_m) = caps.get(2) else {
                continue;
            };
            let prefix = prefix_m.as_str().to_ascii_uppercase();
            let digits = digits_m.as_str();

            if is_non_code_prefix(&prefix) {
                continue;
            }
            // Reject season/episode patterns like S01E02 (where separator is empty and next char is E)
            let end_idx = digits_m.end();
            if normalized
                .as_bytes()
                .get(end_idx)
                .is_some_and(|b| b.is_ascii_alphabetic())
            {
                let next_ch = normalized.as_bytes()[end_idx].to_ascii_uppercase();
                // Allow direct -C / -U / -UC only if separated; glued trailing letters like 1080p / x265 are rejected
                if !matches!(next_ch, b'C' | b'U') || digits.len() < 3 {
                    continue;
                }
            }
            // If no separator between letters and digits, require >= 3 digits to avoid MP4/AC3/CD1/EP01/OV1
            let has_sep = prefix_m.end() < digits_m.start();
            if !has_sep && digits.len() < 3 {
                continue;
            }
            return Some(format!("{prefix}-{digits}"));
        }
    }

    None
}

/// 解析 Peach-Mitao 风格番号文件名（含 `-C`/`-UC` 中字、`-U`/`-UC` 无码、4K、流出、VR、多段分卷）。
pub fn parse_peach_filename(filename: &str) -> ParsedNsfwFilename {
    let stem = strip_video_extension(filename);
    let normalized = normalize_fullwidth_ascii(stem);
    let release_code = parse_peach_release_code(&normalized);

    let mut tags = detect_common_nsfw_tags(&normalized, release_code.as_deref());
    tags.subkind = NsfwSubKind::Jav;

    let clean_title = clean_peach_display_title(&normalized, release_code.as_deref());
    let fallback_query = release_code.clone();

    ParsedNsfwFilename {
        release_code,
        clean_title,
        fallback_query,
        subkind: NsfwSubKind::Jav,
        season: None,
        episode: None,
        tags,
    }
}

/// 解析 MHTI 成人动画（里番 / OVA）文件名：
/// `clean -> normalize -> JP/ZH title -> OVA season-0 -> episode extraction -> fallback query`。
pub fn parse_mhti_anime_filename(filename: &str, parent_dir: Option<&str>) -> ParsedNsfwFilename {
    let stem = strip_video_extension(filename);
    let normalized = normalize_fullwidth_ascii(stem);
    let mut tags = detect_common_nsfw_tags(&normalized, None);

    // Detect OVA / SP / OAD / 特典 -> season = 0
    let is_ova = has_ova_marker(&normalized) || parent_dir.is_some_and(has_ova_marker);
    tags.subkind = if is_ova {
        NsfwSubKind::Ova
    } else {
        NsfwSubKind::Other
    };

    // Stage 1: Strip leading [SubGroup] / 【字幕组】 and date prefixes like (20240501) or [2024.05.01]
    let mut working = normalized.trim().to_string();
    let mut stripped_group = false;

    if let Some(re) = re_leading_bracket_group() {
        while let Some(m) = re.find(&working) {
            if m.start() != 0 {
                break;
            }
            let inner = m.as_str();
            let rest = working[m.end()..].trim();
            if rest.is_empty() {
                // Keep if stripping would leave nothing
                break;
            }
            if !is_date_bracket(inner) {
                stripped_group = true;
            }
            working = rest.to_string();
        }
    }

    // Stage 2: Strip trailing/inline technical & subtitle brackets ([1080p], [HEVC], [无修], [中字], etc.)
    if let Some(re) = re_noise_brackets() {
        working = re.replace_all(&working, " ").into_owned();
    }

    // Stage 3: Extract episode number (#01, ＃01, EP01, 第01話, Vol.1, OVA 1, or trailing bare number)
    let (episode, after_ep) = extract_mhti_episode(&working);
    working = after_ep;

    // Stage 4: Clean residual OVA/resolution/subtitle tokens & normalize spaces
    let clean_title = clean_mhti_title(&working);
    let clean_title = if clean_title.is_empty() {
        parent_dir
            .map(|p| clean_mhti_title(&normalize_fullwidth_ascii(p)))
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| stem.trim().to_string())
    } else {
        clean_title
    };

    // Stage 5: Emit fallback query (parent dir title or cleaned base without subtitles/group prefix)
    let fallback_query = parent_dir
        .map(|p| clean_mhti_title(&normalize_fullwidth_ascii(p)))
        .filter(|p| !p.is_empty() && !p.eq_ignore_ascii_case(&clean_title))
        .or_else(|| {
            if stripped_group {
                Some(clean_title.clone())
            } else {
                None
            }
        });

    let season = if is_ova { Some(0) } else { None };
    let subkind = if is_ova || episode.is_some() {
        NsfwSubKind::Ova
    } else {
        NsfwSubKind::Other
    };
    tags.subkind = subkind;

    ParsedNsfwFilename {
        release_code: None,
        clean_title,
        fallback_query,
        subkind,
        season,
        episode,
        tags,
    }
}

fn detect_common_nsfw_tags(normalized: &str, release_code: Option<&str>) -> NsfwTags {
    let upper = normalized.to_ascii_uppercase();
    let mut tags = NsfwTags::default();

    // Subtitled (-C, -UC, _C, 中字, 中文字幕, CHS, CHT)
    if normalized.contains("中文字幕")
        || normalized.contains("中字")
        || normalized.contains("繁中")
        || normalized.contains("简中")
        || re_tag_uc().is_some_and(|re| re.is_match(&upper))
        || re_tag_c().is_some_and(|re| re.is_match(&upper))
        || re_tag_chs_cht().is_some_and(|re| re.is_match(&upper))
    {
        tags.subtitled_c = true;
    }

    // Uncensored (-U, -UC, _U, 无码, 無碼, 破解, 无修, 無修正, 步兵, UNCENSORED)
    if normalized.contains("无码")
        || normalized.contains("無碼")
        || normalized.contains("破解")
        || normalized.contains("无修")
        || normalized.contains("無修")
        || normalized.contains("步兵")
        || upper.contains("UNCENSORED")
        || re_tag_uc().is_some_and(|re| re.is_match(&upper))
        || re_tag_u().is_some_and(|re| re.is_match(&upper))
    {
        tags.uncensored_u = true;
    }

    // Leak (流出 / LEAK / LEAKED)
    if normalized.contains("流出") || re_tag_leak().is_some_and(|re| re.is_match(&upper)) {
        tags.leak = true;
        tags.uncensored_u = true;
    }

    // 4K / 8K / UHD / 2160P
    if re_tag_4k().is_some_and(|re| re.is_match(&upper)) {
        tags.four_k = true;
    }

    // VR / 8KVR / 3DVR
    if re_tag_vr().is_some_and(|re| re.is_match(&upper)) {
        tags.vr = true;
    }

    // Multi-part: CD1/CD2, Part1/Part2, Disc1/Disc2, -A/-B (strictly not -C which is subtitle!),
    // or -1/-2 after a release code.
    tags.part_index = detect_part_index(&upper, release_code);

    tags
}

fn detect_part_index(upper: &str, release_code: Option<&str>) -> Option<u32> {
    if let Some(re) = re_part_cd() {
        if let Some(caps) = re.captures(upper) {
            if let Some(n) = caps.get(1).and_then(|m| m.as_str().parse::<u32>().ok()) {
                if (1..=20).contains(&n) {
                    return Some(n);
                }
            }
        }
    }
    // Check -A / -B (part 1 / part 2); deliberately exclude -C (Chinese subtitle) and -U (uncensored).
    if let Some(re) = re_part_ab() {
        if let Some(caps) = re.captures(upper) {
            if let Some(letter) = caps.get(1).map(|m| m.as_str()) {
                return match letter {
                    "A" => Some(1),
                    "B" => Some(2),
                    _ => None,
                };
            }
        }
    }
    // Check trailing -1 / -2 right after release code (e.g. SSIS-123-1, SSIS-123-2)
    if let Some(code) = release_code {
        let code_upper = code.to_ascii_uppercase();
        if let Some(idx) = upper.find(&code_upper) {
            let tail = &upper[idx + code_upper.len()..];
            if let Some(re) = re_part_numeric_after_code() {
                if let Some(caps) = re.captures(tail) {
                    if let Some(n) = caps.get(1).and_then(|m| m.as_str().parse::<u32>().ok()) {
                        if (1..=9).contains(&n) {
                            return Some(n);
                        }
                    }
                }
            }
        }
    }
    None
}

fn clean_peach_display_title(normalized: &str, release_code: Option<&str>) -> String {
    let trimmed = normalized.trim();
    let Some(code) = release_code else {
        return trimmed.to_string();
    };
    let mut cleaned = trimmed.to_string();
    if let Some(re) = re_noise_brackets() {
        cleaned = re.replace_all(&cleaned, " ").into_owned();
    }
    let collapsed = collapse_spaces(&cleaned);
    if collapsed.is_empty() {
        code.to_string()
    } else {
        collapsed
    }
}

fn extract_mhti_episode(input: &str) -> (Option<u32>, String) {
    // 1. Explicit #01 / #1 / EP01 / E01 / 第01話 / 第1话 / Vol.01 / OVA 01 / OVA1
    if let Some(re) = re_mhti_explicit_ep() {
        if let Some(caps) = re.captures(input) {
            let num_str = caps
                .get(1)
                .or_else(|| caps.get(2))
                .or_else(|| caps.get(3))
                .or_else(|| caps.get(4))
                .map(|m| m.as_str());
            if let Some(ep) = num_str.and_then(|s| s.parse::<u32>().ok()) {
                if ep > 0 && ep < 1000 {
                    let m = caps.get(0);
                    let rest = if let Some(whole) = m {
                        format!("{} {}", &input[..whole.start()], &input[whole.end()..])
                    } else {
                        input.to_string()
                    };
                    return (Some(ep), rest);
                }
            }
        }
    }

    // 2. Trailing bare episode number (e.g. "Title 01" or "Title - 02"), excluding 4-digit years
    if let Some(re) = re_mhti_trailing_ep() {
        if let Some(caps) = re.captures(input) {
            if let Some(num_m) = caps.get(1) {
                if let Ok(ep) = num_m.as_str().parse::<u32>() {
                    if (1..=99).contains(&ep) {
                        let start = caps.get(0).map(|m| m.start()).unwrap_or(input.len());
                        return (Some(ep), input[..start].to_string());
                    }
                }
            }
        }
    }

    (None, input.to_string())
}

fn clean_mhti_title(input: &str) -> String {
    let mut s = input
        .replace('\u{3000}', " ")
        .replace(['_', '.'], " ")
        .trim()
        .to_string();
    if let Some(re) = re_trailing_ova_word() {
        s = re.replace_all(&s, " ").into_owned();
    }
    let s = s.trim_matches(|c: char| c.is_whitespace() || matches!(c, '-' | '~' | '—' | '–'));
    collapse_spaces(s)
}

fn has_ova_marker(input: &str) -> bool {
    let upper = input.to_ascii_uppercase();
    input.contains("特典")
        || input.contains("里番")
        || input.contains("裏番")
        || re_ova_marker().is_some_and(|re| re.is_match(&upper))
}

fn is_date_bracket(s: &str) -> bool {
    re_date_bracket().is_some_and(|re| re.is_match(s))
}

fn strip_video_extension(filename: &str) -> &str {
    let base = filename.rsplit(['/', '\\']).next().unwrap_or(filename);
    if let Some((stem, ext)) = base.rsplit_once('.') {
        let lower = ext.to_ascii_lowercase();
        if matches!(
            lower.as_str(),
            "mp4"
                | "mkv"
                | "avi"
                | "wmv"
                | "mov"
                | "m4v"
                | "ts"
                | "m2ts"
                | "webm"
                | "flv"
                | "rmvb"
                | "mpg"
                | "mpeg"
                | "iso"
                | "strm"
        ) && !stem.is_empty()
        {
            return stem;
        }
    }
    base
}

/// 将全角 ASCII 字母、数字、井号（`＃`）、连字符（`－`）与空格规范化为半角 ASCII。
fn normalize_fullwidth_ascii(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        let mapped = match ch {
            '\u{3000}' => ' ',
            '\u{FF01}'..='\u{FF5E}' => char::from_u32(ch as u32 - 0xFEE0).unwrap_or(ch),
            '—' | '–' => '-',
            _ => ch,
        };
        out.push(mapped);
    }
    out
}

fn collapse_spaces(input: &str) -> String {
    input.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn canonical_date_studio(raw: &str) -> &'static str {
    match raw.to_ascii_uppercase().as_str() {
        "1PON" | "1PONDO" => "1PON",
        "CARIB" | "CARIBBEAN" | "CARIBBEANCOM" => "CARIB",
        "10MUSUME" | "10MU" => "10MUSUME",
        "PACO" | "PACOPACOMAMA" => "PACO",
        _ => "",
    }
}

fn is_non_code_prefix(prefix: &str) -> bool {
    matches!(
        prefix,
        "MP" | "MKV"
            | "AVI"
            | "WMV"
            | "MOV"
            | "FLV"
            | "TS"
            | "HD"
            | "FHD"
            | "UHD"
            | "HDR"
            | "SDR"
            | "HEVC"
            | "AVC"
            | "AV"
            | "AAC"
            | "AC"
            | "DDP"
            | "DD"
            | "DTS"
            | "FLAC"
            | "FPS"
            | "BIT"
            | "CD"
            | "DISC"
            | "DISK"
            | "PART"
            | "PT"
            | "EP"
            | "OVA"
            | "OAD"
            | "SP"
            | "VOL"
            | "VR"
            | "WEB"
            | "BD"
            | "DVD"
            | "RAW"
            | "CHS"
            | "CHT"
            | "SUB"
            | "DUB"
            | "UNC"
            | "H264"
            | "H265"
            | "X264"
            | "X265"
    )
}

fn re_fc2() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[^0-9A-Za-z])FC2[\s_-]*(?:PPV[\s_-]*)?(\d{5,8})(?:$|[^0-9])").ok()
    })
    .as_ref()
}

fn re_heyzo() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?i)(?:^|[^0-9A-Za-z])HEYZO[\s_-]*(\d{4})(?:$|[^0-9])").ok())
        .as_ref()
}

fn re_date_studio_code() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:(?:\b(1PONDO|1PON|CARIBBEANCOM|CARIBBEAN|CARIB|10MUSUME|10MU|PACOPACOMAMA|PACO)[\s_-]+)|(?:^|[^0-9A-Za-z]))(\d{6})[_-](\d{2,3})(?:$|[^0-9])",
        )
        .ok()
    })
    .as_ref()
}

fn re_special_studio_code() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[^0-9A-Za-z])(T28|S2MBD|MKD|3DSVR|S2M)[\s_-]+(S?\d{2,5})(?:$|[^0-9])")
            .ok()
    })
    .as_ref()
}

fn re_standard_code() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[^0-9A-Za-z])([A-Z]{2,6})[\s_-]?(\d{2,5})(?:$|[^0-9])").ok()
    })
    .as_ref()
}

fn re_tag_uc() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:^|[\s_\-\.\[\(])UC(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_tag_c() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:[\-_])C(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_tag_u() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:[\-_])U(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_tag_chs_cht() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:^|[\s_\-\.\[\(])(CHS|CHT|ZH|CN)(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_tag_leak() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:^|[\s_\-\.\[\(])LEAK(?:ED)?(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_tag_4k() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?:^|[\s_\-\.\[\(])(4K|8K|2160P|4320P|UHD)(?:$|[\s_\-\.\]\)])").ok()
    })
    .as_ref()
}

fn re_tag_vr() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:^|[\s_\-\.\[\(])(VR|8KVR|4KVR|3DVR)(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_part_cd() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?:^|[\s_\-\.\[\(])(?:CD|DISC|DISK|PART|PT)[\s_-]?(\d{1,2})(?:$|[\s_\-\.\]\)])",
        )
        .ok()
    })
    .as_ref()
}

fn re_part_ab() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?:[\-_])([AB])(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_part_numeric_after_code() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[\-_](\d)(?:$|[\s_\-\.\]\)])").ok())
        .as_ref()
}

fn re_leading_bracket_group() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"^(?:\[[^\]]+\]|【[^】]+】|\(\d{4}[.\-/]?\d{2}[.\-/]?\d{2}\)|\([0-9]{6,8}\))\s*",
        )
        .ok()
    })
    .as_ref()
}

fn re_date_bracket() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"^[\[\(]\s*\d{4}[.\-/]?\d{2}[.\-/]?\d{2}\s*[\]\)]$").ok())
        .as_ref()
}

fn re_noise_brackets() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)[\[\(【](?:1080p|2160p|720p|4K|8K|HEVC|H\.?265|H\.?264|x265|x264|10bit|8bit|FLAC|AAC|BDRip|WebRip|DVDRip|RAW|无修|無修|無修正|步兵|骑兵|中字|中文字幕|简中|繁中|CHS|CHT|UNCENSORED|LEAK(?:ED)?)[^\]\)】]*[\]\)】]",
        )
        .ok()
    })
    .as_ref()
}

fn re_mhti_explicit_ep() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:#\s*(\d{1,3})|\b(?:EP|E|VOL\.?|OVA|OAD|SP)[\s._-]*(\d{1,3})\b|第\s*(\d{1,3})\s*[話话集卷]|(\d{1,3})\s*[話话])",
        )
        .ok()
    })
    .as_ref()
}

fn re_mhti_trailing_ep() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"[\s\-~]+(\d{1,2})\s*$").ok())
        .as_ref()
}

fn re_ova_marker() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?:^|[\s_\-\.\[\(])(OVA|OAD|SP|SPECIAL)(?:$|[\s_\-\.\]\)\d])").ok()
    })
    .as_ref()
}

fn re_trailing_ova_word() -> Option<&'static Regex> {
    static RE: OnceLock<Option<Regex>> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)\b(?:OVA|OAD|1080p|2160p|720p|HEVC|x265|x264|BDRip|WebRip)\b").ok()
    })
    .as_ref()
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn disabled_gate_always_returns_none() {
        assert!(parse_nsfw_filename_if_enabled(false, "SSIS-123-UC.mp4", None).is_none());
        assert!(parse_nsfw_filename_if_enabled(
            false,
            "[SubGroup] Sample OVA #01 [1080p].mkv",
            None
        )
        .is_none());
    }

    #[test]
    fn parses_peach_release_codes_and_tags() {
        let p = parse_nsfw_filename_if_enabled(true, "SSIS-123-UC 4K.mp4", None).expect("enabled");
        assert_eq!(p.release_code.as_deref(), Some("SSIS-123"));
        assert_eq!(p.subkind, NsfwSubKind::Jav);
        assert!(p.tags.subtitled_c);
        assert!(p.tags.uncensored_u);
        assert!(p.tags.four_k);
        assert_eq!(p.tags.part_index, None);

        let p_c = parse_peach_filename("ABCD-1234-C CD2.mkv");
        assert_eq!(p_c.release_code.as_deref(), Some("ABCD-1234"));
        assert!(p_c.tags.subtitled_c);
        assert!(!p_c.tags.uncensored_u);
        assert_eq!(p_c.tags.part_index, Some(2));

        let p_ab = parse_peach_filename("IPX-888-B [无码流出].mp4");
        assert_eq!(p_ab.release_code.as_deref(), Some("IPX-888"));
        assert!(p_ab.tags.uncensored_u);
        assert!(p_ab.tags.leak);
        assert_eq!(p_ab.tags.part_index, Some(2));

        assert_eq!(
            parse_peach_release_code("FC2-PPV-1234567_中字.mp4").as_deref(),
            Some("FC2-PPV-1234567")
        );
        assert_eq!(
            parse_peach_release_code("HEYZO_1234_VR.mp4").as_deref(),
            Some("HEYZO-1234")
        );
        assert_eq!(
            parse_peach_release_code("1PON 012345_678.mp4").as_deref(),
            Some("1PON-012345_678")
        );
        assert_eq!(
            parse_peach_release_code("CARIB-091224-001.mp4").as_deref(),
            Some("CARIB-091224_001")
        );
        assert_eq!(
            parse_peach_release_code("T28-612.mp4").as_deref(),
            Some("T28-612")
        );
        assert_eq!(
            parse_peach_release_code("S2MBD-012.mkv").as_deref(),
            Some("S2MBD-012")
        );
        // Technical codecs / standard TV episodes must not falsely match release codes
        assert_eq!(
            parse_peach_release_code("Inception.2010.2160p.H265.DTS.mkv"),
            None
        );
    }

    #[test]
    fn parses_mhti_adult_anime_ova_and_fullwidth_episode() {
        let p = parse_nsfw_filename_if_enabled(
            true,
            "[PinkSub] (20240501) 夜桜の記憶 OVA ＃２ [1080p][HEVC][无修][中字].mkv",
            Some("夜桜の記憶 OVA"),
        )
        .expect("enabled");
        assert_eq!(p.release_code, None);
        assert_eq!(p.subkind, NsfwSubKind::Ova);
        assert_eq!(p.season, Some(0));
        assert_eq!(p.episode, Some(2));
        assert_eq!(p.clean_title, "夜桜の記憶");
        assert!(p.tags.subtitled_c);
        assert!(p.tags.uncensored_u);
        assert!(p.fallback_query.is_some());

        let p2 = parse_mhti_anime_filename("【某字幕组】星屑物语 第03話 [720p].mp4", None);
        assert_eq!(p2.episode, Some(3));
        assert_eq!(p2.clean_title, "星屑物语");
        assert_eq!(p2.fallback_query.as_deref(), Some("星屑物语"));
    }
}
