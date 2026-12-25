// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Jellyfin 规范与动漫特典二级文件夹 / 文件名后缀识别器。
//!
//! 识别电影与剧集目录下的 `Extras`、`Trailers`、`Behind the Scenes`、`Deleted Scenes`、
//! `Featurettes`、`Interviews`、`Scenes`、`Shorts`、`Bonus`、`特典`、`映像特典`、`花絮`、
//! `预告片`、`NCOP`、`NCED`、`PV`、`CM` 等附加内容，并向上跳过二级特典目录与可选分季目录，
//! 精准解析所属父影片 / 剧集目录与片名。

use crate::smart_parser::{
    clean_title_noise, is_generic_wrapper_dir, parse_pure_season_dir, resolve_folder_context,
    strip_site_and_noise_prefixes,
};
use regex::Regex;
use std::sync::OnceLock;

/// Jellyfin / 动漫特典探测结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DetectedExtra {
    /// 规范化特典分类（`trailer` / `behind_the_scenes` / `deleted_scene` / `featurette` /
    /// `interview` / `scene` / `short` / `ncop_nced` / `menu` / `bonus` / `special` / `sample` / `other`）。
    pub extra_kind: String,
    /// 清洗后的可读特典标题（已剥离 `-trailer` / `-featurette` 等冗余后缀）。
    pub clean_title: String,
    /// 所属父影片 / 剧集的规范化相对目录路径（如 `Dune (2021)` 或 `Movies/Dune (2021)`）。
    pub parent_dir: Option<String>,
    /// 所属父影片 / 剧集的清洗后片名（用于同源目录或标题归组）。
    pub parent_title: Option<String>,
    /// 所属父影片 / 剧集的年份提示（如有）。
    pub parent_year: Option<i32>,
    /// 是否由二级特典子目录触发（用于区分目录级特典与同目录后缀特典）。
    pub matched_by_dir: bool,
}

/// 标准化目录段名称：去首尾空白、转 ASCII 小写，并将连续空白/连字符/下划线折叠为单个空格。
fn normalize_dir_token(segment: &str) -> String {
    let mut out = String::with_capacity(segment.len());
    let mut prev_space = true;
    for ch in segment.trim().chars() {
        if ch.is_whitespace() || ch == '-' || ch == '_' || ch == '.' {
            if !prev_space {
                out.push(' ');
                prev_space = true;
            }
        } else {
            for lc in ch.to_lowercase() {
                out.push(lc);
            }
            prev_space = false;
        }
    }
    out.trim().to_string()
}

/// 判断目录名是否为 Jellyfin / 动漫标准特典二级子目录，返回其默认 `extra_kind`。
///
/// 注意：`specials` 会返回 `Some("special")`，调用方应结合文件是否含 `S00E\d+` / `SP\d+`
/// 正片特别篇编号决定是否保留为第 0 季常规单集。
pub fn classify_extra_dir_name(dir_name: &str) -> Option<&'static str> {
    let norm = normalize_dir_token(dir_name);
    if norm.is_empty() {
        return None;
    }
    match norm.as_str() {
        "trailers" | "trailer" | "pv" | "cm" | "teaser" | "teasers" | "预告" | "预告片"
        | "預告" | "預告片" => Some("trailer"),
        "behind the scenes" | "behindthescenes" | "making of" | "幕后" | "幕后花絮" | "花絮"
        | "幕後" | "幕後花絮" => Some("behind_the_scenes"),
        "deleted scenes" | "deleted scene" | "deleted" | "删减片段" | "刪減片段" => {
            Some("deleted_scene")
        }
        "featurettes" | "featurette" | "片花" => Some("featurette"),
        "interviews" | "interview" | "访谈" | "訪談" => Some("interview"),
        "scenes" | "scene" => Some("scene"),
        "shorts" | "short" => Some("short"),
        "ncop" | "nced" | "ncop nced" | "creditless" | "textless" => Some("ncop_nced"),
        "menu" | "menus" | "bdmenu" | "dvdmenu" => Some("menu"),
        "specials" | "sp" | "ova" | "oad" | "番外" | "番外篇" => Some("special"),
        "extras" | "extra" | "other" | "bonus" | "bonus features" | "special features" | "特典"
        | "映像特典" | "特典映像" => Some("bonus"),
        _ => None,
    }
}

/// 判断目录名是否为高优先级需要延后扫描的特典子目录（在 BFS 队列中排在正片/Season 目录之后）。
pub fn is_extra_dir_name(dir_name: &str) -> bool {
    classify_extra_dir_name(dir_name).is_some()
}

/// 检查文件名是否包含标准电视第 0 季或常规分集编号（如 `S00E01`、`S01E02`、`0x01`）。
fn has_regular_sxe_numbering(stem: &str) -> bool {
    static RE_SXE: OnceLock<Regex> = OnceLock::new();
    let re = RE_SXE.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[\s._\-\[\(])(?:S\d{1,2}[\s._\-]*E\d{1,4}|\d{1,2}x\d{1,3})\b")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.is_match(stem)
}

/// 检查文件名是否为 `Specials` 目录下的标准特别篇单集编号（如 `SP01`、`SP 02`、`S00E01`）。
fn has_specials_episode_numbering(stem: &str) -> bool {
    if has_regular_sxe_numbering(stem) {
        return true;
    }
    static RE_SP_EP: OnceLock<Regex> = OnceLock::new();
    let re = RE_SP_EP.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[\s._\-\[\(])SP[\s._\-]*\d{1,3}(?:$|[\s._\-\]\)])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.is_match(stem)
}

/// 剥离视频扩展名。
fn strip_video_ext(filename: &str) -> &str {
    filename
        .rsplit_once('.')
        .map(|(s, _)| s)
        .unwrap_or(filename)
}

/// 识别标准 Jellyfin 文件名后缀（`-trailer` / `-behindthescenes` / `-deleted` / `-featurette` /
/// `-interview` / `-scene` / `-short` / `-other` / `-sample`），返回 `(extra_kind, stripped_prefix)`。
fn match_jellyfin_filename_suffix(stem: &str) -> Option<(&'static str, String)> {
    // 先临时移除尾随画质/编码括号以便识别 `Movie (2021)-trailer [1080p]`
    static RE_TRAIL_BRACKET: OnceLock<Regex> = OnceLock::new();
    let re_tb = RE_TRAIL_BRACKET.get_or_init(|| {
        Regex::new(r"(?:\s*[\[\(][^\]\)]*(?:2160p|1080p|720p|480p|4k|uhd|hevc|x265|x264|h264|h265|av1|aac|flac|web-dl|bluray|remux|hdr)[^\]\)]*[\]\)])+$")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let work = re_tb.replace(stem.trim(), "").trim().to_string();

    static RE_SUFFIX: OnceLock<Regex> = OnceLock::new();
    let re = RE_SUFFIX.get_or_init(|| {
        Regex::new(
            r"(?i)^(?P<prefix>.*?)[\s._]*-[\s._]*(?P<tag>behindthescenes|behind[\s._-]*the[\s._-]*scenes|deleted[\s._-]*scenes?|deleted|featurettes?|interviews?|trailers?|scenes?|shorts?|others?|samples?)(?:[\s._\-]*(?P<num>\d{1,2}))?$",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });

    let caps = re.captures(&work)?;
    let raw_tag = caps.name("tag")?.as_str();
    let norm_tag = normalize_dir_token(raw_tag);
    let kind = match norm_tag.as_str() {
        "trailer" | "trailers" => "trailer",
        "behindthescenes" | "behind the scenes" => "behind_the_scenes",
        "deleted" | "deleted scene" | "deleted scenes" => "deleted_scene",
        "featurette" | "featurettes" => "featurette",
        "interview" | "interviews" => "interview",
        "scene" | "scenes" => "scene",
        "short" | "shorts" => "short",
        "sample" | "samples" => "sample",
        "other" | "others" => "other",
        _ => return None,
    };

    let prefix = caps
        .name("prefix")
        .map(|m| m.as_str().trim())
        .unwrap_or_default();
    let suffix_num = caps.name("num").map(|m| m.as_str());
    let cleaned_prefix = match suffix_num {
        Some(n) if !prefix.is_empty() => format!("{prefix} {n}"),
        _ => prefix.to_string(),
    };
    Some((kind, cleaned_prefix))
}

/// 识别动漫特典与中文花絮文件名关键词（`NCOP` / `NCED` / `PV` / `CM` / `Menu` / `WebPreview` /
/// `Teaser` / `特典` / `花絮` / `Behind the Scenes` / `Making Of` 等）。
///
/// `inside_extra_dir`: 若文件本身已在特典子目录内，放宽对 `Behind the Scenes` / `Making Of` / `Menu`
/// 等通用英文词的细化分类；若在普通目录内，采用严格边界防止误伤《The Menu (2022)》等正常电影片名。
fn match_extra_filename_tokens(stem: &str, inside_extra_dir: bool) -> Option<&'static str> {
    static RE_NCOP_NCED: OnceLock<Regex> = OnceLock::new();
    let re_nc = RE_NCOP_NCED.get_or_init(|| {
        Regex::new(r"(?i)(?:^|[\s._\-\[\(【（])(?:NCOP|NCED|Creditless[\s._\-]*(?:OP|ED)|Textless[\s._\-]*(?:OP|ED))[\s._\-]*\d*[a-zA-Z]?(?:$|[\s._\-\]\)】）])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_nc.is_match(stem) {
        return Some("ncop_nced");
    }

    static RE_WEB_PREVIEW: OnceLock<Regex> = OnceLock::new();
    let re_wp = RE_WEB_PREVIEW.get_or_init(|| {
        Regex::new(
            r"(?i)(?:^|[\s._\-\[\(【（])Web[\s._\-]*Preview(?:[\s._\-]*\d+)?(?:$|[\s._\-\]\)】）])",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_wp.is_match(stem) {
        return Some("trailer");
    }

    static RE_PV_CM: OnceLock<Regex> = OnceLock::new();
    let re_pv = RE_PV_CM.get_or_init(|| {
        Regex::new(
            r"(?i)(?:^|[\s._\-\[\(【（])(?:PV|CM|Teaser)[\s._\-]*\d{1,3}[a-zA-Z]?(?:$|[\s._\-\]\)】）])|(?:[\[【(]\s*(?:PV|CM|Teaser)\s*[\]】)]|[\s._\-]+(?:PV|CM|Teaser)$)",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_pv.is_match(stem) {
        return Some("trailer");
    }

    static RE_MENU_STRICT: OnceLock<Regex> = OnceLock::new();
    let re_menu = RE_MENU_STRICT.get_or_init(|| {
        Regex::new(
            r"(?i)(?:^|[\s._\-\[\(【（])(?:BD[\s._\-]*Menu|DVD[\s._\-]*Menu|Menu[\s._\-]*\d{1,2})(?:$|[\s._\-\]\)】）])|[\[【(]\s*Menu\s*[\]】)]|-\s*Menu$",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_menu.is_match(stem) {
        return Some("menu");
    }

    // 中文特典 / 花絮 / 预告 / 访谈关键字
    if stem.contains("幕后花絮")
        || stem.contains("幕後花絮")
        || stem.contains("花絮")
        || stem.contains("幕后")
        || stem.contains("幕後")
    {
        return Some("behind_the_scenes");
    }
    if stem.contains("预告片")
        || stem.contains("預告片")
        || stem.contains("预告")
        || stem.contains("預告")
    {
        return Some("trailer");
    }
    if stem.contains("删减片段") || stem.contains("刪減片段") {
        return Some("deleted_scene");
    }
    if stem.contains("访谈") || stem.contains("訪談") {
        return Some("interview");
    }
    if stem.contains("片花") {
        return Some("featurette");
    }
    if stem.contains("映像特典") || stem.contains("特典映像") {
        return Some("bonus");
    }
    if stem.contains("特典") {
        // 剧集直属目录下的编号特别篇（如 `庆余年/特典01.mkv`）由分集解析器保留为 S00E01；
        // 位于特典子目录内或无编号的 `影片 特典.mkv` 则归类为附加特典。
        if inside_extra_dir || !has_numbered_cn_tokuten(stem) {
            return Some("bonus");
        }
    }

    if inside_extra_dir {
        let lower = normalize_dir_token(stem);
        if lower.contains("behind the scenes")
            || lower.contains("behindthescenes")
            || lower.contains("making of")
            || lower == "making"
        {
            return Some("behind_the_scenes");
        }
        if lower.contains("deleted scene") || lower.contains("deleted") {
            return Some("deleted_scene");
        }
        if lower.contains("interview") {
            return Some("interview");
        }
        if lower.contains("featurette") {
            return Some("featurette");
        }
        if lower.contains("trailer") || lower.contains("teaser") || lower == "pv" || lower == "cm" {
            return Some("trailer");
        }
        if lower.contains("menu") {
            return Some("menu");
        }
        if lower.contains("short") {
            return Some("short");
        }
    }

    None
}

/// 检查文件名是否包含剧集编号式的中文特典（如 `特典01`、`特典 2`），以便直属剧集目录保留为 S00E01。
fn has_numbered_cn_tokuten(stem: &str) -> bool {
    static RE_NUM_TOKUTEN: OnceLock<Regex> = OnceLock::new();
    let re = RE_NUM_TOKUTEN.get_or_init(|| {
        Regex::new(r"特典[\s._\-]*(?:\d{1,3}|[一二两兩三四五六七八九十]+)(?:$|[\s._\-\]\)】）])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.is_match(stem)
}

/// 当父目录中未能解析出归属影片时，从特典文件名剥离特典标记后尝试提取父影片名。
fn extract_parent_title_from_extra_stem(raw_prefix: &str) -> (Option<String>, Option<i32>) {
    let cleaned_prefix = strip_site_and_noise_prefixes(raw_prefix);
    let year = extract_year_simple(&cleaned_prefix);
    let title = clean_title_noise(&cleaned_prefix, true);
    if title.is_empty() || is_generic_wrapper_dir(&title) {
        return (None, year);
    }
    (Some(title), year)
}

fn extract_year_simple(s: &str) -> Option<i32> {
    static RE_YEAR: OnceLock<Regex> = OnceLock::new();
    let re = RE_YEAR.get_or_init(|| {
        Regex::new(r"(?:^|[\s._\-\(\[（【])((?:19|20)\d{2})(?:$|[\s._\-\)\]）】])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re.captures(s)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().parse::<i32>().ok())
        .filter(|&y| (1900..=2100).contains(&y))
}

/// 从路径目录段中向上越过特典目录、可选分季目录（如 `Season 1`）与泛化目录（如 `Disc 1`），
/// 解析所属父影片 / 剧集的相对目录路径、片名与年份。
fn resolve_owning_parent(dir_segments: &[&str]) -> (Option<String>, Option<String>, Option<i32>) {
    let mut owner_idx: Option<usize> = None;
    for idx in (0..dir_segments.len()).rev() {
        let seg = dir_segments[idx].trim();
        if seg.is_empty() {
            continue;
        }
        if classify_extra_dir_name(seg).is_some()
            || parse_pure_season_dir(seg).is_some()
            || is_generic_wrapper_dir(seg)
        {
            continue;
        }
        owner_idx = Some(idx);
        break;
    }

    let Some(idx) = owner_idx else {
        return (None, None, None);
    };

    let parent_dir = dir_segments[..=idx].join("/");
    let bottom_up: Vec<&str> = dir_segments[..=idx].iter().rev().copied().collect();
    let folder_ctx = resolve_folder_context(&bottom_up);
    let parent_title = folder_ctx.folder_title_hint.or_else(|| {
        let cleaned = clean_title_noise(dir_segments[idx], false);
        (!cleaned.is_empty()).then_some(cleaned)
    });
    (Some(parent_dir), parent_title, folder_ctx.folder_year_hint)
}

/// 生成干净的可读特典标题。
fn build_clean_extra_title(
    stem: &str,
    suffix_stripped: Option<&str>,
    extra_kind: &str,
    parent_title: Option<&str>,
) -> String {
    let candidate_raw = suffix_stripped
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(stem);

    let cleaned = clean_title_noise(candidate_raw, true);
    if cleaned.is_empty() {
        return default_title_for_extra_kind(extra_kind).to_string();
    }

    // 若文件名是 `Dune (2021)-trailer.mkv`，剥离 `-trailer` 后恰好只剩下父片名 `Dune`，
    // 为避免在影片详情页里显示与影片同名的特典卡片，自动生成更具辨识度的标签（如 `Trailer`）。
    if suffix_stripped.is_some() {
        if let Some(pt) = parent_title {
            if cleaned.eq_ignore_ascii_case(pt.trim()) {
                return default_title_for_extra_kind(extra_kind).to_string();
            }
        }
    }

    cleaned
}

fn default_title_for_extra_kind(kind: &str) -> &'static str {
    match kind {
        "trailer" => "Trailer",
        "behind_the_scenes" => "Behind the Scenes",
        "deleted_scene" => "Deleted Scene",
        "featurette" => "Featurette",
        "interview" => "Interview",
        "scene" => "Scene",
        "short" => "Short",
        "ncop_nced" => "NCOP / NCED",
        "menu" => "Menu",
        "special" => "Special",
        "sample" => "Sample",
        _ => "Bonus",
    }
}

/// 判断给定相对路径与文件名是否属于 Jellyfin / 动漫特典附加内容。
///
/// - `rel_path`: 源内相对路径（如 `Dune (2021)/Extras/Behind the Scenes.mkv` 或 `Frieren/Season 1/Extras/NCOP01.mkv`）；
/// - `filename`: 视频文件名（如 `Behind the Scenes.mkv`）。
///
/// 若命中特典二级文件夹或标准特典后缀/关键字，返回 [`DetectedExtra`]；
/// 若文件为常规正片或携带 `S00E\d+` 剧集特别篇编号（及 `Specials/` 目录下的 `SP\d+`），返回 `None`。
pub fn detect_jellyfin_extra(rel_path: &str, filename: &str) -> Option<DetectedExtra> {
    let norm_path = rel_path.replace('\\', "/");
    let parts: Vec<&str> = norm_path
        .trim_matches('/')
        .split('/')
        .filter(|s| !s.is_empty())
        .collect();

    let effective_filename = if !filename.trim().is_empty() {
        filename.trim()
    } else {
        parts.last().copied().unwrap_or_default()
    };
    if effective_filename.is_empty() {
        return None;
    }
    let stem = strip_video_ext(effective_filename);
    let dir_segments: &[&str] = if parts.len() > 1 {
        &parts[..parts.len() - 1]
    } else {
        &[]
    };

    // 规则 1：任意目录段命中标准 Jellyfin / 动漫特典二级文件夹（从最内层向上查找）
    let mut matched_dir_idx: Option<usize> = None;
    let mut matched_dir_kind: Option<&'static str> = None;
    for (idx, seg) in dir_segments.iter().enumerate().rev() {
        if let Some(kind) = classify_extra_dir_name(seg) {
            matched_dir_idx = Some(idx);
            matched_dir_kind = Some(kind);
            break;
        }
    }

    if let (Some(dir_idx), Some(dir_kind)) = (matched_dir_idx, matched_dir_kind) {
        let matched_dir_norm = normalize_dir_token(dir_segments[dir_idx]);

        // 保留常规 TV 特别篇编号：`S00E01`（所有特典目录）以及 `Specials/` 下的 `SP01`
        if has_regular_sxe_numbering(stem) {
            return None;
        }
        if matched_dir_norm == "specials" && has_specials_episode_numbering(stem) {
            return None;
        }

        // 向上越过特典目录与可选分季目录，定位所属父电影/剧集目录
        let (parent_dir, parent_title, parent_year) =
            resolve_owning_parent(&dir_segments[..dir_idx]);

        // 文件名后缀或关键词优先细化通用目录分类（如 `Extras/NCOP01.mkv` -> `ncop_nced`，
        // `Extras/Behind the Scenes.mkv` -> `behind_the_scenes`，`特典/PV01.mkv` -> `trailer`）
        let suffix_hit = match_jellyfin_filename_suffix(stem);
        let token_hit = match_extra_filename_tokens(stem, true);
        let final_kind = if let Some((sk, _)) = &suffix_hit {
            *sk
        } else if let Some(tk) = token_hit {
            // 若目录本身已是具体分类（如 `Deleted Scenes` / `Interviews`），仅在通用目录或更明确标签时覆盖
            if matches!(dir_kind, "bonus" | "special" | "other") {
                tk
            } else {
                dir_kind
            }
        } else {
            dir_kind
        };

        let clean_title = build_clean_extra_title(
            stem,
            suffix_hit.as_ref().map(|(_, p)| p.as_str()),
            final_kind,
            parent_title.as_deref(),
        );

        return Some(DetectedExtra {
            extra_kind: final_kind.to_string(),
            clean_title,
            parent_dir,
            parent_title,
            parent_year,
            matched_by_dir: true,
        });
    }

    // 规则 2：不在特典子目录内，但文件名携带标准 Jellyfin 后缀或动漫特典关键字
    if has_regular_sxe_numbering(stem) {
        return None;
    }

    if let Some((suffix_kind, stripped_prefix)) = match_jellyfin_filename_suffix(stem) {
        let (dir_parent, dir_title, dir_year) = resolve_owning_parent(dir_segments);
        let (stem_title, stem_year) = extract_parent_title_from_extra_stem(&stripped_prefix);
        let parent_title = dir_title.or(stem_title);
        let parent_year = dir_year.or(stem_year);
        let clean_title = build_clean_extra_title(
            stem,
            Some(&stripped_prefix),
            suffix_kind,
            parent_title.as_deref(),
        );
        return Some(DetectedExtra {
            extra_kind: suffix_kind.to_string(),
            clean_title,
            parent_dir: dir_parent,
            parent_title,
            parent_year,
            matched_by_dir: false,
        });
    }

    if let Some(token_kind) = match_extra_filename_tokens(stem, false) {
        let (dir_parent, dir_title, dir_year) = resolve_owning_parent(dir_segments);
        // 仅当存在所属父目录或可从文件名提取父标题时才归类为特典，避免误伤裸根目录单文件
        let parent_title = dir_title.or_else(|| {
            let (st, _) = extract_parent_title_from_extra_stem(stem);
            st
        });
        let parent_year = dir_year.or_else(|| extract_year_simple(stem));
        let clean_title = build_clean_extra_title(stem, None, token_kind, parent_title.as_deref());
        return Some(DetectedExtra {
            extra_kind: token_kind.to_string(),
            clean_title,
            parent_dir: dir_parent,
            parent_title,
            parent_year,
            matched_by_dir: false,
        });
    }

    None
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn detects_movie_extra_subfolders_and_resolves_parent() {
        let bts = detect_jellyfin_extra(
            "Dune (2021)/Extras/Behind the Scenes.mkv",
            "Behind the Scenes.mkv",
        )
        .expect("should detect extras subfolder");
        assert_eq!(bts.extra_kind, "behind_the_scenes");
        assert_eq!(bts.clean_title, "Behind the Scenes");
        assert_eq!(bts.parent_dir.as_deref(), Some("Dune (2021)"));
        assert_eq!(bts.parent_title.as_deref(), Some("Dune"));
        assert_eq!(bts.parent_year, Some(2021));

        let trailer = detect_jellyfin_extra(
            "Dune (2021)/Trailers/Official-trailer.mkv",
            "Official-trailer.mkv",
        )
        .expect("should detect trailers subfolder");
        assert_eq!(trailer.extra_kind, "trailer");
        assert_eq!(trailer.clean_title, "Official");
        assert_eq!(trailer.parent_dir.as_deref(), Some("Dune (2021)"));
        assert_eq!(trailer.parent_title.as_deref(), Some("Dune"));

        let bonus = detect_jellyfin_extra("Dune (2021)/特典/Making Of.mkv", "Making Of.mkv")
            .expect("should detect chinese tokuten subfolder");
        assert_eq!(bonus.extra_kind, "behind_the_scenes");
        assert_eq!(bonus.clean_title, "Making Of");
        assert_eq!(bonus.parent_dir.as_deref(), Some("Dune (2021)"));
        assert_eq!(bonus.parent_title.as_deref(), Some("Dune"));
    }

    #[test]
    fn walks_up_past_season_folder_for_series_extras() {
        let ncop = detect_jellyfin_extra("Frieren/Season 1/Extras/NCOP01.mkv", "NCOP01.mkv")
            .expect("should detect nested series extra");
        assert_eq!(ncop.extra_kind, "ncop_nced");
        assert_eq!(ncop.clean_title, "NCOP01");
        assert_eq!(ncop.parent_dir.as_deref(), Some("Frieren"));
        assert_eq!(ncop.parent_title.as_deref(), Some("Frieren"));

        let pv = detect_jellyfin_extra("Anime/Frieren (2023)/特典/PV01.mkv", "PV01.mkv")
            .expect("should detect anime pv in tokuten");
        assert_eq!(pv.extra_kind, "trailer");
        assert_eq!(pv.clean_title, "PV01");
        assert_eq!(pv.parent_dir.as_deref(), Some("Anime/Frieren (2023)"));
        assert_eq!(pv.parent_title.as_deref(), Some("Frieren"));
        assert_eq!(pv.parent_year, Some(2023));
    }

    #[test]
    fn preserves_regular_special_episodes_and_avoids_movie_title_false_positives() {
        assert!(detect_jellyfin_extra(
            "Ultraman (1966)/Extras/Ultraman (1966) - S00E01.mkv",
            "Ultraman (1966) - S00E01.mkv"
        )
        .is_none());
        assert!(detect_jellyfin_extra("Frieren/Specials/SP01.mkv", "SP01.mkv").is_none());
        assert!(
            detect_jellyfin_extra("Movies/The Menu (2022).mkv", "The Menu (2022).mkv").is_none()
        );
        assert!(detect_jellyfin_extra(
            "Movies/The Interview (2014).mkv",
            "The Interview (2014).mkv"
        )
        .is_none());
        assert!(detect_jellyfin_extra(
            "Movies/Short Term 12 (2013).mkv",
            "Short Term 12 (2013).mkv"
        )
        .is_none());
    }

    #[test]
    fn detects_jellyfin_filename_suffixes_and_anime_tokens() {
        let tr = detect_jellyfin_extra(
            "Dune (2021)/Dune (2021)-trailer.mkv",
            "Dune (2021)-trailer.mkv",
        )
        .expect("suffix trailer");
        assert_eq!(tr.extra_kind, "trailer");
        assert_eq!(tr.clean_title, "Trailer");
        assert_eq!(tr.parent_dir.as_deref(), Some("Dune (2021)"));
        assert_eq!(tr.parent_title.as_deref(), Some("Dune"));

        let feat = detect_jellyfin_extra(
            "Dune (2021)/Sound Design-featurette.mkv",
            "Sound Design-featurette.mkv",
        )
        .expect("suffix featurette");
        assert_eq!(feat.extra_kind, "featurette");
        assert_eq!(feat.clean_title, "Sound Design");
        assert_eq!(feat.parent_dir.as_deref(), Some("Dune (2021)"));

        let nced = detect_jellyfin_extra(
            "Frieren/[SubGroup] Frieren - NCED02 [1080p].mkv",
            "[SubGroup] Frieren - NCED02 [1080p].mkv",
        )
        .expect("anime nced");
        assert_eq!(nced.extra_kind, "ncop_nced");
        assert_eq!(nced.parent_dir.as_deref(), Some("Frieren"));
        assert_eq!(nced.parent_title.as_deref(), Some("Frieren"));
    }

    #[test]
    fn normalizes_hyphens_underscores_and_case_in_extra_folders() {
        assert_eq!(
            classify_extra_dir_name("Behind_The-Scenes"),
            Some("behind_the_scenes")
        );
        assert_eq!(
            classify_extra_dir_name("Deleted-Scenes"),
            Some("deleted_scene")
        );
        assert_eq!(classify_extra_dir_name("Special_Features"), Some("bonus"));
        assert_eq!(classify_extra_dir_name("映像特典"), Some("bonus"));
        assert_eq!(classify_extra_dir_name("预告片"), Some("trailer"));
    }
}
