// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 智能电影 / 剧集 / 中文番剧字幕组文件名解析器（LIB-03）。

use fira_types::{HdrFormat, MediaKind};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::OnceLock;

/// 文件名解析结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedFilename {
    /// 识别出的主标题（电影名或剧集/番剧名）。
    pub title: String,
    /// 推断的媒体类型（`Movie` 或 `Episode`）。
    pub kind: MediaKind,
    /// 年份（如有）。
    pub year: Option<i32>,
    /// 季号（剧集/番剧；特典 `SP`/`OVA` 映射为第 `0` 季）。
    pub season: Option<u32>,
    /// 集号。
    pub episode: Option<u32>,
    /// 分辨率标签（如 `4K` / `1080p` / `720p`）。
    pub resolution: Option<String>,
    /// HDR 标记。
    pub hdr: HdrFormat,
    /// 编码标记（如 `hevc` / `av1` / `h264`）。
    pub video_codec: Option<String>,
    /// 字幕组或发布组名称。
    pub release_group: Option<String>,
}

/// 解析视频文件名（可含父目录名作为剧集名回退提示）。
pub fn parse_video_filename(file_name: &str, parent_dir: Option<&str>) -> ParsedFilename {
    parse_video_filename_with_context(file_name, parent_dir, None)
}

/// 解析视频文件名，支持传入父目录（剧集名提示）与分季目录提取的季号提示（`BUG-NAS-2`）。
pub fn parse_video_filename_with_context(
    file_name: &str,
    parent_dir: Option<&str>,
    season_hint: Option<u32>,
) -> ParsedFilename {
    let stem = strip_extension(file_name);
    let resolution = detect_resolution(&stem);
    let hdr = detect_hdr(&stem);
    let video_codec = detect_codec(&stem);
    let parent_year = parent_dir.and_then(extract_year);

    // 1. 标准剧集 S01E02 / S1E02 / 1x02
    if let Some((raw_title, season, episode)) = match_standard_tv(&stem) {
        let mut title = clean_title(&raw_title);
        if title.is_empty() {
            if let Some(dir) = parent_dir {
                title = clean_title(dir);
            }
        }
        return ParsedFilename {
            title: if title.is_empty() { stem } else { title },
            kind: MediaKind::Episode,
            year: extract_year(&raw_title).or(parent_year),
            season: Some(season),
            episode: Some(episode),
            resolution,
            hdr,
            video_codec,
            release_group: extract_leading_group(file_name),
        };
    }

    // 2. 番剧字幕组格式：
    //    `[ANi] 葬送的芙莉莲 - 12 [1080P][Baha][CHT]`
    //    `[Nekomoe kissaten][Frieren][03][1080p][JPSC]`
    //    `[Group] Title OVA 01 [1080p]`
    if let Some((group, raw_title, is_special, episode)) = match_anime_fansub(&stem) {
        let mut title = clean_title(&raw_title);
        if title.is_empty() {
            if let Some(dir) = parent_dir {
                title = clean_title(dir);
            }
        }
        let season = if is_special {
            0
        } else {
            season_hint.unwrap_or(1)
        };
        return ParsedFilename {
            title: if title.is_empty() { stem } else { title },
            kind: MediaKind::Episode,
            year: extract_year(&raw_title).or(parent_year),
            season: Some(season),
            episode: Some(episode),
            resolution,
            hdr,
            video_codec,
            release_group: group,
        };
    }

    // 2.5 分季目录内的纯集数文件名（如 `Show/第2季/第01集.mkv`、`Show/Season 02/EP01.mkv`、
    //     `Show/Season 02/E05.mkv`、`Show/Season 02/01.mkv`、`Show/Specials/SP01.mkv`）
    if let Some(folder_season) = season_hint {
        if let Some((is_special, episode)) = match_bare_season_episode(&stem) {
            let title = parent_dir
                .map(clean_title)
                .filter(|t| !t.is_empty())
                .unwrap_or_else(|| stem.clone());
            let season = if is_special { 0 } else { folder_season };
            return ParsedFilename {
                title,
                kind: MediaKind::Episode,
                year: extract_year(&stem).or(parent_year),
                season: Some(season),
                episode: Some(episode),
                resolution,
                hdr,
                video_codec,
                release_group: extract_leading_group(file_name),
            };
        }
    }

    // 3. 电影 / 独立视频：提取年份并截断技术后缀
    let year = extract_year(&stem);
    let title = clean_movie_title(&stem, year);
    ParsedFilename {
        title: if title.is_empty() { stem } else { title },
        kind: MediaKind::Movie,
        year,
        season: None,
        episode: None,
        resolution,
        hdr,
        video_codec,
        release_group: extract_leading_group(file_name),
    }
}

fn strip_extension(name: &str) -> String {
    match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() && ext.len() <= 6 => stem.to_string(),
        _ => name.to_string(),
    }
}

fn match_standard_tv(stem: &str) -> Option<(String, u32, u32)> {
    static RE_SXE: OnceLock<Regex> = OnceLock::new();
    let re = RE_SXE.get_or_init(|| {
        Regex::new(r"(?i)^(?P<title>.*?)[\s._\-\[]*(?:S(?P<s>\d{1,2})[\s._\-]*E(?P<e>\d{1,4})|(?P<s2>\d{1,2})x(?P<e2>\d{1,3}))\b")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let caps = re.captures(stem)?;
    let season: u32 = caps
        .name("s")
        .or_else(|| caps.name("s2"))?
        .as_str()
        .parse()
        .ok()?;
    let episode: u32 = caps
        .name("e")
        .or_else(|| caps.name("e2"))?
        .as_str()
        .parse()
        .ok()?;
    let raw_title = caps.name("title").map(|m| m.as_str()).unwrap_or_default();
    Some((raw_title.to_string(), season, episode))
}

fn match_anime_fansub(stem: &str) -> Option<(Option<String>, String, bool, u32)> {
    // 形式 A：`[Group][Title][03][1080p]...`
    static RE_BRACKETS: OnceLock<Regex> = OnceLock::new();
    let re_br = RE_BRACKETS.get_or_init(|| {
        Regex::new(r"(?i)^[\[【](?P<group>[^\]】]+)[\]】]\s*[\[【](?P<title>[^\]】]+)[\]】]\s*[\[【](?P<sp>SP|OVA|OAD)?\s*(?P<ep>\d{1,3})(?:v\d)?[\]】]")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_br.captures(stem) {
        let group = caps.name("group").map(|m| m.as_str().trim().to_string());
        let title = caps.name("title")?.as_str().to_string();
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        let is_special = caps.name("sp").is_some();
        return Some((group, title, is_special, ep));
    }

    // 形式 B：`[Group] Title - 12 [1080P]` 或 `Title - SP01 [1080P]` 或 `Title 第03话`
    static RE_DASH: OnceLock<Regex> = OnceLock::new();
    let re_dash = RE_DASH.get_or_init(|| {
        Regex::new(r"(?i)^(?:[\[【](?P<group>[^\]】]+)[\]】]\s*)?(?P<title>.+?)(?:\s*[-–—]\s*|\s+第\s*)(?P<sp>SP|OVA|OAD)?\s*(?P<ep>\d{1,3})(?:v\d)?(?:\s*[话話集]|\s*[\[\(【（]|\s*$)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_dash.captures(stem) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        let group = caps.name("group").map(|m| m.as_str().trim().to_string());
        let title = caps.name("title")?.as_str().to_string();
        // 避免把 "Movie 2024" 中的年份误判为集数（正则限定 1..=3 位数字，已经排除 4 位年份）
        let is_special = caps.name("sp").is_some();
        return Some((group, title, is_special, ep));
    }

    None
}

/// 匹配位于分季文件夹（如 `Season 02/`、`第2季/`、`Specials/`）内的纯集数文件名。
fn match_bare_season_episode(stem: &str) -> Option<(bool, u32)> {
    // 去掉开头字幕组标签再匹配纯集数
    static RE_LEAD_GROUP: OnceLock<Regex> = OnceLock::new();
    let re_lead = RE_LEAD_GROUP.get_or_init(|| {
        Regex::new(r"^(?:[\[【][^\]】]+[\]】]\s*)+")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let rest = re_lead.replace(stem.trim(), "");
    let rest = rest.trim();

    // `第01集` / `第1话` / `第 05 話`
    static RE_ZH_EP: OnceLock<Regex> = OnceLock::new();
    let re_zh = RE_ZH_EP.get_or_init(|| {
        Regex::new(r"^第\s*(?P<ep>\d{1,4})\s*[集话話](?:$|[\s._\-\[\(【（])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_zh.captures(rest) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        return Some((false, ep));
    }

    // `SP01` / `OVA 02` / `OAD01`
    static RE_SP: OnceLock<Regex> = OnceLock::new();
    let re_sp = RE_SP.get_or_init(|| {
        Regex::new(r"(?i)^(?:SP|OVA|OAD)[\s._\-]*(?P<ep>\d{1,3})(?:v\d)?(?:$|[\s._\-\[\(【（])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_sp.captures(rest) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        return Some((true, ep));
    }

    // `EP01` / `E05` / `Episode 03`
    static RE_EP: OnceLock<Regex> = OnceLock::new();
    let re_ep = RE_EP.get_or_init(|| {
        Regex::new(r"(?i)^(?:EP|Episode|E)[\s._\-]*(?P<ep>\d{1,4})(?:v\d)?(?:$|[\s._\-\[\(【（])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_ep.captures(rest) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        return Some((false, ep));
    }

    // 纯数字集号：`01` / `01 - Pilot` / `02 [1080p]`（限定 1..=3 位，避免误伤 4 位年份）
    static RE_NUM: OnceLock<Regex> = OnceLock::new();
    let re_num = RE_NUM.get_or_init(|| {
        Regex::new(r"^(?P<ep>\d{1,3})(?:v\d)?(?:$|[\s._\-\[\(【（])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_num.captures(rest) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        return Some((false, ep));
    }

    None
}

fn extract_leading_group(file_name: &str) -> Option<String> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"^[\[【]([^\]】]{2,32})[\]】]").unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.captures(file_name)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().trim().to_string())
}

fn extract_year(text: &str) -> Option<i32> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"(?:^|[\s._(\[\-（【])((?:19|20)\d{2})(?:$|[\s._)\]\-）】])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.captures(text)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<i32>().ok())
        .filter(|&y| (1900..=2099).contains(&y))
}

fn detect_resolution(stem: &str) -> Option<String> {
    let lower = stem.to_ascii_lowercase();
    if lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd") {
        Some("4K".to_string())
    } else if lower.contains("1440p") || lower.contains("2k") {
        Some("2K".to_string())
    } else if lower.contains("1080p") || lower.contains("1080i") {
        Some("1080p".to_string())
    } else if lower.contains("720p") {
        Some("720p".to_string())
    } else {
        None
    }
}

fn detect_hdr(stem: &str) -> HdrFormat {
    let lower = stem.to_ascii_lowercase();
    if lower.contains("dolby.vision")
        || lower.contains("dolby vision")
        || lower.contains("dovi")
        || lower.contains(".dv.")
        || lower.contains("[dv]")
    {
        HdrFormat::DolbyVision
    } else if lower.contains("hdr10+") || lower.contains("hdr10plus") {
        HdrFormat::Hdr10Plus
    } else if lower.contains("hdr10") || lower.contains(".hdr.") || lower.contains(" hdr ") {
        HdrFormat::Hdr10
    } else if lower.contains(".hlg.") || lower.contains(" hlg ") {
        HdrFormat::Hlg
    } else {
        HdrFormat::Sdr
    }
}

fn detect_codec(stem: &str) -> Option<String> {
    let lower = stem.to_ascii_lowercase();
    if lower.contains("hevc")
        || lower.contains("x265")
        || lower.contains("h265")
        || lower.contains("h.265")
    {
        Some("hevc".to_string())
    } else if lower.contains("av1") {
        Some("av1".to_string())
    } else if lower.contains("x264")
        || lower.contains("h264")
        || lower.contains("h.264")
        || lower.contains("avc")
    {
        Some("h264".to_string())
    } else {
        None
    }
}

fn clean_movie_title(stem: &str, year: Option<i32>) -> String {
    let mut s = stem.to_string();
    if let Some(y) = year {
        let y_str = y.to_string();
        if let Some(idx) = s.find(&y_str) {
            if idx > 0 {
                s.truncate(idx);
            }
        }
    }
    // 截断常见画质/压制技术标记之后的部分
    static RE_TECH: OnceLock<Regex> = OnceLock::new();
    let re = RE_TECH.get_or_init(|| {
        Regex::new(r"(?i)\b(2160p|1080p|720p|4k|uhd|remux|bluray|blu-ray|bdrip|web-dl|webrip|hevc|x265|x264|hdr10|dovi)\b")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(m) = re.find(&s) {
        if m.start() > 0 {
            s.truncate(m.start());
        }
    }
    clean_title(&s)
}

fn clean_title(raw: &str) -> String {
    // 去掉方括号标签与圆括号年份 `(2024)` / `（2024）`，替换 `.` 与 `_` 为空格
    static RE_BRACKET: OnceLock<Regex> = OnceLock::new();
    let re = RE_BRACKET.get_or_init(|| {
        Regex::new(r"[\[【][^\]】]*[\]】]").unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_PAREN_YEAR: OnceLock<Regex> = OnceLock::new();
    let re_yr = RE_PAREN_YEAR.get_or_init(|| {
        Regex::new(r"[\(（]\s*(?:19|20)\d{2}\s*[\)）]")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let stripped = re.replace_all(raw, " ");
    let stripped = re_yr.replace_all(&stripped, " ");
    let replaced = stripped.replace(['.', '_'], " ");
    let trimmed = replaced
        .trim_matches(|c: char| c.is_whitespace() || matches!(c, '-' | '–' | '—' | '[' | ']'));
    let balanced = strip_unbalanced_or_wrapping_parens(trimmed)
        .trim_matches(|c: char| c.is_whitespace() || matches!(c, '-' | '–' | '—' | '[' | ']'));
    balanced.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// 清理悬空未闭合圆括号（如截断年份后残留的 `Title (`）或整体包裹括号 `"(Title)"`，
/// 同时保留如 `(500) Days of Summer` 这类成对出现的片名首括号。
fn strip_unbalanced_or_wrapping_parens(input: &str) -> &str {
    let mut s = input.trim();
    loop {
        let before = s;
        s = s.trim_start_matches(|c: char| c.is_whitespace() || matches!(c, ')' | '）'));
        s = s.trim_end_matches(|c: char| c.is_whitespace() || matches!(c, '(' | '（'));

        if let Some(rest) = s.strip_suffix(')') {
            let opens = s.chars().filter(|&c| c == '(').count();
            let closes = s.chars().filter(|&c| c == ')').count();
            if closes > opens {
                s = rest.trim_end();
            }
        }
        if let Some(rest) = s.strip_suffix('）') {
            let opens = s.chars().filter(|&c| c == '（').count();
            let closes = s.chars().filter(|&c| c == '）').count();
            if closes > opens {
                s = rest.trim_end();
            }
        }

        if let Some(rest) = s.strip_prefix('(') {
            let opens = s.chars().filter(|&c| c == '(').count();
            let closes = s.chars().filter(|&c| c == ')').count();
            if opens > closes {
                s = rest.trim_start();
            }
        }
        if let Some(rest) = s.strip_prefix('（') {
            let opens = s.chars().filter(|&c| c == '（').count();
            let closes = s.chars().filter(|&c| c == '）').count();
            if opens > closes {
                s = rest.trim_start();
            }
        }

        for (open, close) in [('(', ')'), ('（', '）')] {
            if s.starts_with(open) && s.ends_with(close) {
                let mut depth = 0usize;
                let mut wraps_whole = true;
                for (idx, ch) in s.char_indices() {
                    if ch == open {
                        depth += 1;
                    } else if ch == close {
                        depth = depth.saturating_sub(1);
                        if depth == 0 && idx + ch.len_utf8() < s.len() {
                            wraps_whole = false;
                            break;
                        }
                    }
                }
                if wraps_whole && depth == 0 {
                    s = s[open.len_utf8()..s.len() - close.len_utf8()].trim();
                }
            }
        }

        if s == before {
            break;
        }
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_4k_hdr_movie() {
        let p = parse_video_filename("Inception.2010.2160p.UHD.BluRay.Remux.HDR10.HEVC.mkv", None);
        assert_eq!(p.kind, MediaKind::Movie);
        assert_eq!(p.title, "Inception");
        assert_eq!(p.year, Some(2010));
        assert_eq!(p.resolution.as_deref(), Some("4K"));
        assert_eq!(p.hdr, HdrFormat::Hdr10);
        assert_eq!(p.video_codec.as_deref(), Some("hevc"));
    }

    #[test]
    fn parses_standard_tv_series() {
        let p = parse_video_filename("Breaking.Bad.S01E02.1080p.BluRay.x264.mkv", None);
        assert_eq!(p.kind, MediaKind::Episode);
        assert_eq!(p.title, "Breaking Bad");
        assert_eq!(p.season, Some(1));
        assert_eq!(p.episode, Some(2));
        assert_eq!(p.resolution.as_deref(), Some("1080p"));
    }

    #[test]
    fn parses_chinese_anime_fansub_dash() {
        let p = parse_video_filename(
            "[ANi] 葬送的芙莉莲 - 12 [1080P][Baha][WEB-DL][AAC AVC][CHT].mp4",
            None,
        );
        assert_eq!(p.kind, MediaKind::Episode);
        assert_eq!(p.title, "葬送的芙莉莲");
        assert_eq!(p.season, Some(1));
        assert_eq!(p.episode, Some(12));
        assert_eq!(p.release_group.as_deref(), Some("ANi"));
    }

    #[test]
    fn parses_bracketed_anime_and_specials() {
        let p = parse_video_filename("[Nekomoe kissaten][Frieren][SP01][1080p][HEVC].mkv", None);
        assert_eq!(p.kind, MediaKind::Episode);
        assert_eq!(p.title, "Frieren");
        assert_eq!(p.season, Some(0));
        assert_eq!(p.episode, Some(1));
        assert_eq!(p.video_codec.as_deref(), Some("hevc"));
    }

    #[test]
    fn parses_bare_episodes_and_fansub_with_season_folder_hint() {
        let p1 = parse_video_filename_with_context("第01集.mkv", Some("三体 (2023)"), Some(2));
        assert_eq!(p1.kind, MediaKind::Episode);
        assert_eq!(p1.title, "三体");
        assert_eq!(p1.year, Some(2023));
        assert_eq!(p1.season, Some(2));
        assert_eq!(p1.episode, Some(1));

        let p2 =
            parse_video_filename_with_context("EP05.1080p.mkv", Some("Severance (2022)"), Some(2));
        assert_eq!(p2.kind, MediaKind::Episode);
        assert_eq!(p2.title, "Severance");
        assert_eq!(p2.year, Some(2022));
        assert_eq!(p2.season, Some(2));
        assert_eq!(p2.episode, Some(5));

        let p3 = parse_video_filename_with_context("03.mkv", Some("Frieren（2023）"), Some(2));
        assert_eq!(p3.kind, MediaKind::Episode);
        assert_eq!(p3.title, "Frieren");
        assert_eq!(p3.year, Some(2023));
        assert_eq!(p3.season, Some(2));
        assert_eq!(p3.episode, Some(3));

        let p4 = parse_video_filename_with_context(
            "[ANi] 葬送的芙莉莲 - 01 [1080P].mp4",
            Some("葬送的芙莉莲"),
            Some(2),
        );
        assert_eq!(p4.kind, MediaKind::Episode);
        assert_eq!(p4.title, "葬送的芙莉莲");
        assert_eq!(p4.season, Some(2));
        assert_eq!(p4.episode, Some(1));

        let p5 = parse_video_filename_with_context("SP02.mkv", Some("葬送的芙莉莲"), Some(0));
        assert_eq!(p5.kind, MediaKind::Episode);
        assert_eq!(p5.season, Some(0));
        assert_eq!(p5.episode, Some(2));
    }

    #[test]
    fn preserves_balanced_leading_parens_and_strips_dangling_year_parens() {
        let p_movie = parse_video_filename("(500) Days of Summer (2009).mkv", None);
        assert_eq!(p_movie.kind, MediaKind::Movie);
        assert_eq!(p_movie.title, "(500) Days of Summer");
        assert_eq!(p_movie.year, Some(2009));

        let p_rip = parse_video_filename("(500) Days of Summer_t00.mkv", None);
        assert_eq!(p_rip.kind, MediaKind::Movie);
        assert_eq!(p_rip.title, "(500) Days of Summer t00");

        let p_series = parse_video_filename(
            "Ultraman Leo (1974) - S01E01.mkv",
            Some("Ultraman Leo (1974)"),
        );
        assert_eq!(p_series.kind, MediaKind::Episode);
        assert_eq!(p_series.title, "Ultraman Leo");
        assert_eq!(p_series.year, Some(1974));
        assert_eq!(p_series.season, Some(1));
        assert_eq!(p_series.episode, Some(1));

        let p_dynazenon = parse_video_filename(
            "SSSS.DYNAZENON (2021) - S01E01 - What Is a Kaiju User.mkv",
            Some("SSSS.DYNAZENON (2021)"),
        );
        assert_eq!(p_dynazenon.title, "SSSS DYNAZENON");
        assert_eq!(p_dynazenon.year, Some(2021));

        let p_gridman = parse_video_filename_with_context(
            "S01E01-E03.mkv",
            Some("SSSS.GRIDMAN (2018)"),
            Some(1),
        );
        assert_eq!(p_gridman.kind, MediaKind::Episode);
        assert_eq!(p_gridman.title, "SSSS GRIDMAN");
        assert_eq!(p_gridman.year, Some(2018));
        assert_eq!(p_gridman.season, Some(1));
        assert_eq!(p_gridman.episode, Some(1));
    }
}
