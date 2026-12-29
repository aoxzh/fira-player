// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TinyMediaManager (TMM) + 飞牛影视（fnOS Video）风格的多信号乱序路径与目录上下文解析器。
//!
//! 7 阶段确定性解析管线：
//! 1. 嵌入式外部数据库 ID 提取（`{tmdb-...}` / `[tmdbid=...]` / `[tt...]` / `{bgm-...}` / `{tvdb-...}`）；
//! 2. 多级祖先目录上下文融合（跳过 `Movies`/`电影`/`4K HDR`/`Disc 1`/`网盘` 等泛化容器目录）；
//! 3. 激进中文 / PT / 电影天堂 / 压制组噪声剥离；
//! 4. 中文数字季号/分集/特典引擎（`第一季`–`第二十季`、`最终季`、`Part.2`、`第五集`、`第05集`、`番外`）；
//! 5. 目录兄弟文件剧集启发式（拯救 `繁花/01.mkv`、`庆余年/第05集.mp4` 等无 `Season` 子目录的剧集）；
//! 6. 中英双语标题拆分（`流浪地球2.The.Wandering.Earth.II` → 主标题 + `secondary_title`）；
//! 7. 确定性解析置信度打分（`parse_confidence`）。

use crate::filename::ParsedFilename;
use fira_types::{HdrFormat, MediaKind};
use fira_vfs::VfsPath;
use regex::Regex;
use std::collections::HashSet;
use std::sync::OnceLock;

/// 同目录兄弟视频文件的剧集启发式分析结果。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DirSeriesHint {
    /// 同目录是否存在 `>= 2` 个按集号命名或带分集标记的文件。
    pub looks_like_series: bool,
    /// 同目录视频文件总数。
    pub video_count: usize,
}

/// 从文件名或祖先目录中提取的嵌入式外部数据库 ID。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EmbeddedIds {
    /// TMDB 数字 ID。
    pub tmdb_id: Option<i64>,
    /// IMDb `tt...` ID。
    pub imdb_id: Option<String>,
    /// Bangumi 数字 ID。
    pub bangumi_id: Option<i64>,
    /// TVDB 数字 ID。
    pub tvdb_id: Option<i64>,
}

impl EmbeddedIds {
    /// 是否至少提取到了一个外部 ID。
    pub fn has_any(&self) -> bool {
        self.tmdb_id.is_some()
            || self.imdb_id.is_some()
            || self.bangumi_id.is_some()
            || self.tvdb_id.is_some()
    }

    fn merge_missing(&mut self, other: EmbeddedIds) {
        if self.tmdb_id.is_none() {
            self.tmdb_id = other.tmdb_id;
        }
        if self.imdb_id.is_none() {
            self.imdb_id = other.imdb_id;
        }
        if self.bangumi_id.is_none() {
            self.bangumi_id = other.bangumi_id;
        }
        if self.tvdb_id.is_none() {
            self.tvdb_id = other.tvdb_id;
        }
    }
}

/// 多级祖先目录融合出的上下文提示。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct FolderContext {
    /// 最近一个非泛化容器/非纯分季目录的清洗后标题。
    pub folder_title_hint: Option<String>,
    /// 从目录名拆分出的副标题（双语目录名如 `流浪地球2 The Wandering Earth II (2023)`）。
    pub folder_secondary_title: Option<String>,
    /// 目录名中提取的年份。
    pub folder_year_hint: Option<i32>,
    /// 从分季目录或剧集目录提取的季号。
    pub season_hint: Option<u32>,
    /// 从目录提取的 Part / Cour 提示。
    pub part_hint: Option<u32>,
    /// 目录名是否包含 `最终季` / `Final Season`。
    pub is_final_season: bool,
    /// 祖先目录（最多向上 2 层）中嵌入的外部 ID。
    pub embedded_ids: EmbeddedIds,
}

/// 分析同一目录下的视频文件名列表，判断该目录是否属于剧集/番剧文件夹。
pub fn analyze_dir_siblings(file_names: &[&str]) -> DirSeriesHint {
    let mut explicit_ep_count = 0usize;
    let mut bare_numbers: HashSet<u32> = HashSet::new();

    for name in file_names {
        let stem = strip_extension(name);
        let (cleaned_ids, _) = extract_and_strip_embedded_ids(&stem);
        let work = strip_site_and_noise_prefixes(&cleaned_ids);

        if match_standard_tv(&work).is_some()
            || match_explicit_episode(&work).is_some()
            || match_anime_fansub(&work).is_some()
            || match_trailing_bracket_episode(&work).is_some()
        {
            explicit_ep_count += 1;
            continue;
        }
        if let Some((_, ep)) = match_bare_episode_stem(&work) {
            bare_numbers.insert(ep);
        }
    }

    let looks_like_series = explicit_ep_count >= 2 || bare_numbers.len() >= 2;
    DirSeriesHint {
        looks_like_series,
        video_count: file_names.len(),
    }
}

/// 入口 A：对完整 VFS 路径执行 7 阶段智能解析（供扫描器与 Match Workbench 使用）。
pub fn parse_path_smart(
    path: &VfsPath,
    dir_sibling_hint: Option<&DirSeriesHint>,
) -> ParsedFilename {
    let file_name = path.file_name().unwrap_or_default();
    if let Some(extra) = crate::extras::detect_jellyfin_extra(path.as_str(), file_name) {
        let raw_stem = strip_extension(file_name);
        let resolution = detect_resolution(&raw_stem);
        let hdr = detect_hdr(&raw_stem);
        let video_codec = detect_codec(&raw_stem);
        let release_group = extract_true_leading_group(&raw_stem);
        return ParsedFilename {
            title: extra.clean_title,
            kind: MediaKind::Other,
            year: extra.parent_year,
            season: Some(0),
            episode: None,
            resolution,
            hdr,
            video_codec,
            release_group,
            secondary_title: None,
            folder_title_hint: extra.parent_title.clone(),
            part_hint: None,
            is_final_season: false,
            embedded_tmdb_id: None,
            embedded_imdb_id: None,
            embedded_bangumi_id: None,
            embedded_tvdb_id: None,
            parse_confidence: 0.90,
            extra_kind: Some(extra.extra_kind),
            extra_parent_dir: extra.parent_dir,
            extra_parent_title: extra.parent_title,
        };
    }
    let ancestors = collect_ancestors(path.parent().as_ref(), 4);
    let ancestor_refs: Vec<&str> = ancestors.iter().map(String::as_str).collect();
    parse_filename_with_ancestors(file_name, &ancestor_refs, None, dir_sibling_hint)
}

/// 入口 B：针对蓝光 BDMV / DVD `VIDEO_TS` 光盘根目录执行多级祖先融合解析。
pub fn parse_disc_dir_smart(disc_dir: &VfsPath) -> ParsedFilename {
    let ancestors = collect_ancestors(Some(disc_dir), 4);
    let ancestor_refs: Vec<&str> = ancestors.iter().map(String::as_str).collect();
    let ctx = resolve_folder_context(&ancestor_refs);

    let title = ctx
        .folder_title_hint
        .clone()
        .or_else(|| {
            disc_dir
                .file_name()
                .map(|s| clean_title_noise(s, false))
                .filter(|s| !s.is_empty())
        })
        .unwrap_or_else(|| "Blu-ray Disc".to_string());

    let raw_concat = ancestors.join(" ");
    let resolution = detect_resolution(&raw_concat);
    let hdr = detect_hdr(&raw_concat);
    let video_codec = detect_codec(&raw_concat);

    let confidence = compute_parse_confidence(
        &title,
        MediaKind::Movie,
        ctx.folder_year_hint,
        false,
        ctx.embedded_ids.has_any(),
        ctx.folder_secondary_title.is_some(),
        false,
    );

    ParsedFilename {
        title,
        kind: MediaKind::Movie,
        year: ctx.folder_year_hint,
        season: None,
        episode: None,
        resolution,
        hdr,
        video_codec,
        release_group: None,
        secondary_title: ctx.folder_secondary_title,
        folder_title_hint: ctx.folder_title_hint,
        part_hint: ctx.part_hint,
        is_final_season: ctx.is_final_season,
        embedded_tmdb_id: ctx.embedded_ids.tmdb_id,
        embedded_imdb_id: ctx.embedded_ids.imdb_id,
        embedded_bangumi_id: ctx.embedded_ids.bangumi_id,
        embedded_tvdb_id: ctx.embedded_ids.tvdb_id,
        parse_confidence: confidence,
        extra_kind: None,
        extra_parent_dir: None,
        extra_parent_title: None,
    }
}

/// 入口 C：兼容旧 `parse_video_filename_with_context` 签名的智能解析入口。
pub fn parse_filename_with_ancestors(
    file_name: &str,
    ancestors_bottom_up: &[&str],
    explicit_season_hint: Option<u32>,
    dir_sibling_hint: Option<&DirSeriesHint>,
) -> ParsedFilename {
    let raw_stem = strip_extension(file_name);
    let resolution = detect_resolution(&raw_stem);
    let hdr = detect_hdr(&raw_stem);
    let video_codec = detect_codec(&raw_stem);

    // Stage 1: 提取并剥离嵌入式外部 ID（必须在去括号之前运行）
    let (stem_no_ids, mut embedded_ids) = extract_and_strip_embedded_ids(&raw_stem);

    // Stage 2: 多级祖先目录融合
    let folder_ctx = resolve_folder_context(ancestors_bottom_up);
    embedded_ids.merge_missing(folder_ctx.embedded_ids.clone());
    let season_hint = explicit_season_hint.or(folder_ctx.season_hint);

    // Stage 3: 提取真正的字幕组（排除 【4K高码】/【国粤双语】 等画质/状态标签）并清理站点前缀
    let leading_group = extract_true_leading_group(&stem_no_ids);
    let work_stem = strip_site_and_noise_prefixes(&stem_no_ids);

    // Stage 4.1: 标准剧集 `S01E02` / `S1E02-E03` / `1x02`
    if let Some((raw_title, season, episode)) = match_standard_tv(&work_stem) {
        let (title_no_season, _, part_from_title, final_from_title) =
            extract_season_and_part_from_title(&raw_title, true);
        let year = extract_year(&raw_title)
            .or_else(|| extract_year(&work_stem))
            .or(folder_ctx.folder_year_hint);
        return build_episode_result(
            &title_no_season,
            &raw_stem,
            season,
            episode,
            year,
            resolution,
            hdr,
            video_codec,
            leading_group,
            part_from_title.or(folder_ctx.part_hint),
            final_from_title || folder_ctx.is_final_season,
            &folder_ctx,
            embedded_ids,
        );
    }

    // Stage 4.2: 经典番剧字幕组格式 (`[Group][Title][03]` / `[Group][Title][SP01]` / `[Group] Title - 12`)
    // 需在通用显式集号之前运行，避免 `[Group][Title][SP01]` 把 `[Title]` 吞进通用标题清洗里。
    if let Some((group, raw_title, is_special, episode)) = match_anime_fansub(&work_stem) {
        let (title_no_season, season_from_title, part_from_title, final_from_title) =
            extract_season_and_part_from_title(&raw_title, true);
        let season = if is_special {
            0
        } else {
            season_from_title.or(season_hint).unwrap_or(1)
        };
        let year = extract_year(&raw_title)
            .or_else(|| extract_year(&work_stem))
            .or(folder_ctx.folder_year_hint);
        return build_episode_result(
            &title_no_season,
            &raw_stem,
            season,
            episode,
            year,
            resolution,
            hdr,
            video_codec,
            group.or(leading_group),
            part_from_title.or(folder_ctx.part_hint),
            final_from_title || folder_ctx.is_final_season,
            &folder_ctx,
            embedded_ids,
        );
    }

    // Stage 4.3: 显式中文集号 / EP / 特典标记（不依赖空格，支持 `庆余年第二季第05集`、`庆余年 第五集`、`特典01`、`EP05`）
    if let Some(ep_hit) = match_explicit_episode(&work_stem) {
        let (title_no_season, season_from_title, part_from_title, final_from_title) =
            extract_season_and_part_from_title(&ep_hit.raw_title, true);
        let season = if ep_hit.is_special {
            0
        } else {
            season_from_title.or(season_hint).unwrap_or(1)
        };
        let year = extract_year(&ep_hit.raw_title)
            .or_else(|| extract_year(&work_stem))
            .or(folder_ctx.folder_year_hint);
        return build_episode_result(
            &title_no_season,
            &raw_stem,
            season,
            ep_hit.episode,
            year,
            resolution,
            hdr,
            video_codec,
            ep_hit.group.or(leading_group),
            part_from_title.or(folder_ctx.part_hint),
            final_from_title || folder_ctx.is_final_season,
            &folder_ctx,
            embedded_ids,
        );
    }

    // Stage 4.4: 尾随独立集号括号 (`进击的巨人 最终季 Part.2 [03].mkv`)
    if let Some((raw_title, is_special, episode)) = match_trailing_bracket_episode(&work_stem) {
        let (title_no_season, season_from_title, part_from_title, final_from_title) =
            extract_season_and_part_from_title(&raw_title, true);
        let season = if is_special {
            0
        } else {
            season_from_title.or(season_hint).unwrap_or(1)
        };
        let year = extract_year(&raw_title)
            .or_else(|| extract_year(&work_stem))
            .or(folder_ctx.folder_year_hint);
        return build_episode_result(
            &title_no_season,
            &raw_stem,
            season,
            episode,
            year,
            resolution,
            hdr,
            video_codec,
            leading_group,
            part_from_title.or(folder_ctx.part_hint),
            final_from_title || folder_ctx.is_final_season,
            &folder_ctx,
            embedded_ids,
        );
    }

    // Stage 4.5 / Stage 5: 纯集数文件名 (`01.mkv`, `03 - Pilot.mkv`, `SP02.mkv`, `第01集.mkv`)
    // 在以下任意场景触发：
    //   a) 位于分季目录内 (`season_hint.is_some()`)；
    //   b) 同目录兄弟文件像剧集 (`dir_sibling_hint.looks_like_series`)；
    //   c) 位于有效非泛化剧集目录内（如 `繁花/01.mkv`）且集号非片名自身（零填充 `01`..`99` 或 `<= 50`）。
    if let Some((is_special, episode)) = match_bare_episode_stem(&work_stem) {
        let has_sibling_signal = dir_sibling_hint.is_some_and(|h| h.looks_like_series);
        let is_zero_padded_or_small =
            work_stem.trim().starts_with('0') || (1..=50).contains(&episode);
        let has_distinct_folder = folder_ctx
            .folder_title_hint
            .as_deref()
            .is_some_and(|ft| ft != episode.to_string());
        let trigger_loose_ep = season_hint.is_some()
            || has_sibling_signal
            || is_special
            || (has_distinct_folder && is_zero_padded_or_small);

        if trigger_loose_ep {
            let season = if is_special {
                0
            } else {
                season_hint.unwrap_or(1)
            };
            let year = extract_year(&work_stem).or(folder_ctx.folder_year_hint);
            return build_episode_result(
                "",
                &raw_stem,
                season,
                episode,
                year,
                resolution,
                hdr,
                video_codec,
                leading_group,
                folder_ctx.part_hint,
                folder_ctx.is_final_season,
                &folder_ctx,
                embedded_ids,
            );
        }
    }

    // Stage 6: 电影 / 独立视频
    let stem_year = extract_year(&work_stem);
    let cleaned_movie = clean_movie_stem(&work_stem, stem_year);
    let mut used_folder_fallback = false;
    let (final_raw_title, final_year) =
        if cleaned_movie.is_empty() || is_generic_or_opaque_title(&cleaned_movie) {
            if let Some(ref f_title) = folder_ctx.folder_title_hint {
                used_folder_fallback = true;
                (f_title.clone(), stem_year.or(folder_ctx.folder_year_hint))
            } else {
                (
                    if cleaned_movie.is_empty() {
                        raw_stem.clone()
                    } else {
                        cleaned_movie
                    },
                    stem_year.or(folder_ctx.folder_year_hint),
                )
            }
        } else {
            (cleaned_movie, stem_year.or(folder_ctx.folder_year_hint))
        };

    let (primary, secondary) = if used_folder_fallback {
        (final_raw_title, folder_ctx.folder_secondary_title.clone())
    } else {
        let (p, s) = split_bilingual_title(&final_raw_title);
        (p, s.or_else(|| folder_ctx.folder_secondary_title.clone()))
    };

    let confidence = compute_parse_confidence(
        &primary,
        MediaKind::Movie,
        final_year,
        false,
        embedded_ids.has_any(),
        secondary.is_some(),
        used_folder_fallback,
    );

    ParsedFilename {
        title: if primary.is_empty() {
            raw_stem
        } else {
            primary
        },
        kind: MediaKind::Movie,
        year: final_year,
        season: None,
        episode: None,
        resolution,
        hdr,
        video_codec,
        release_group: leading_group,
        secondary_title: secondary,
        folder_title_hint: folder_ctx.folder_title_hint,
        part_hint: folder_ctx.part_hint,
        is_final_season: folder_ctx.is_final_season,
        embedded_tmdb_id: embedded_ids.tmdb_id,
        embedded_imdb_id: embedded_ids.imdb_id,
        embedded_bangumi_id: embedded_ids.bangumi_id,
        embedded_tvdb_id: embedded_ids.tvdb_id,
        parse_confidence: confidence,
        extra_kind: None,
        extra_parent_dir: None,
        extra_parent_title: None,
    }
}

#[allow(clippy::too_many_arguments)]
fn build_episode_result(
    raw_title: &str,
    raw_stem: &str,
    season: u32,
    episode: u32,
    year: Option<i32>,
    resolution: Option<String>,
    hdr: HdrFormat,
    video_codec: Option<String>,
    release_group: Option<String>,
    part_hint: Option<u32>,
    is_final_season: bool,
    folder_ctx: &FolderContext,
    embedded_ids: EmbeddedIds,
) -> ParsedFilename {
    let cleaned = clean_title_noise(raw_title, true);
    let mut used_folder_fallback = false;
    let chosen = if cleaned.is_empty() || is_generic_or_opaque_title(&cleaned) {
        if let Some(ref ft) = folder_ctx.folder_title_hint {
            used_folder_fallback = true;
            ft.clone()
        } else {
            raw_stem.to_string()
        }
    } else {
        cleaned
    };

    let (primary, secondary) = if used_folder_fallback {
        (chosen, folder_ctx.folder_secondary_title.clone())
    } else {
        let (p, s) = split_bilingual_title(&chosen);
        (p, s.or_else(|| folder_ctx.folder_secondary_title.clone()))
    };

    let confidence = compute_parse_confidence(
        &primary,
        MediaKind::Episode,
        year,
        true,
        embedded_ids.has_any(),
        secondary.is_some(),
        used_folder_fallback,
    );

    ParsedFilename {
        title: if primary.is_empty() {
            raw_stem.to_string()
        } else {
            primary
        },
        kind: MediaKind::Episode,
        year,
        season: Some(season),
        episode: Some(episode),
        resolution,
        hdr,
        video_codec,
        release_group,
        secondary_title: secondary,
        folder_title_hint: folder_ctx.folder_title_hint.clone(),
        part_hint,
        is_final_season,
        embedded_tmdb_id: embedded_ids.tmdb_id,
        embedded_imdb_id: embedded_ids.imdb_id,
        embedded_bangumi_id: embedded_ids.bangumi_id,
        embedded_tvdb_id: embedded_ids.tvdb_id,
        parse_confidence: confidence,
        extra_kind: None,
        extra_parent_dir: None,
        extra_parent_title: None,
    }
}

fn compute_parse_confidence(
    title: &str,
    kind: MediaKind,
    year: Option<i32>,
    has_episode_structure: bool,
    has_embedded_id: bool,
    has_bilingual: bool,
    used_folder_fallback: bool,
) -> f32 {
    if has_embedded_id {
        return 0.96;
    }
    let trimmed = title.trim();
    if trimmed.is_empty() || is_generic_or_opaque_title(trimmed) {
        return 0.25;
    }
    let mut score: f32 = if used_folder_fallback {
        if year.is_some() || has_episode_structure {
            0.78
        } else {
            0.65
        }
    } else if has_episode_structure || (kind == MediaKind::Movie && year.is_some()) {
        0.88
    } else {
        0.72
    };
    if has_bilingual {
        score += 0.05;
    }
    score.clamp(0.0, 0.98)
}

// ============================================================================
// Stage 1: Embedded External ID Extractor
// ============================================================================

/// 从任意路径段或文件名提取嵌入式外部 ID，并返回剥离 ID 标记后的字符串。
pub fn extract_and_strip_embedded_ids(input: &str) -> (String, EmbeddedIds) {
    static RE_TMDB: OnceLock<Regex> = OnceLock::new();
    static RE_IMDB: OnceLock<Regex> = OnceLock::new();
    static RE_BGM: OnceLock<Regex> = OnceLock::new();
    static RE_TVDB: OnceLock<Regex> = OnceLock::new();

    let re_tmdb = RE_TMDB.get_or_init(|| {
        Regex::new(r"(?i)(?:[\{\[\(]\s*tmdb(?:id)?\s*[-_=:\s]\s*(?P<id1>\d{1,10})\s*[\}\]\)]|\btmdb(?:id)?\s*[-_=:]\s*(?P<id2>\d{1,10})\b)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let re_imdb = RE_IMDB.get_or_init(|| {
        Regex::new(r"(?i)(?:[\{\[\(]\s*(?:imdb(?:id)?\s*[-_=:\s]\s*)?(?P<id1>tt\d{6,9})\s*[\}\]\)]|\bimdb(?:id)?\s*[-_=:]\s*(?P<id2>tt\d{6,9})\b)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let re_bgm = RE_BGM.get_or_init(|| {
        Regex::new(r"(?i)(?:[\{\[\(]\s*(?:bgm|bangumi)(?:id)?\s*[-_=:\s]\s*(?P<id1>\d{1,10})\s*[\}\]\)]|\b(?:bgm|bangumi)(?:id)?\s*[-_=:]\s*(?P<id2>\d{1,10})\b)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let re_tvdb = RE_TVDB.get_or_init(|| {
        Regex::new(r"(?i)(?:[\{\[\(]\s*tvdb(?:id)?\s*[-_=:\s]\s*(?P<id1>\d{1,10})\s*[\}\]\)]|\btvdb(?:id)?\s*[-_=:]\s*(?P<id2>\d{1,10})\b)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });

    let mut ids = EmbeddedIds::default();
    let mut work = input.to_string();

    if let Some(caps) = re_tmdb.captures(&work) {
        if let Some(m) = caps.name("id1").or_else(|| caps.name("id2")) {
            ids.tmdb_id = m.as_str().parse::<i64>().ok();
        }
        work = re_tmdb.replace_all(&work, " ").into_owned();
    }
    if let Some(caps) = re_imdb.captures(&work) {
        if let Some(m) = caps.name("id1").or_else(|| caps.name("id2")) {
            ids.imdb_id = Some(m.as_str().to_ascii_lowercase());
        }
        work = re_imdb.replace_all(&work, " ").into_owned();
    }
    if let Some(caps) = re_bgm.captures(&work) {
        if let Some(m) = caps.name("id1").or_else(|| caps.name("id2")) {
            ids.bangumi_id = m.as_str().parse::<i64>().ok();
        }
        work = re_bgm.replace_all(&work, " ").into_owned();
    }
    if let Some(caps) = re_tvdb.captures(&work) {
        if let Some(m) = caps.name("id1").or_else(|| caps.name("id2")) {
            ids.tvdb_id = m.as_str().parse::<i64>().ok();
        }
        work = re_tvdb.replace_all(&work, " ").into_owned();
    }

    (work, ids)
}

// ============================================================================
// Stage 2: Multi-Level Ancestor Folder Fusion
// ============================================================================

fn collect_ancestors(start: Option<&VfsPath>, max_levels: usize) -> Vec<String> {
    let mut out = Vec::new();
    let mut current = start.cloned();
    while let Some(dir) = current {
        if out.len() >= max_levels {
            break;
        }
        if let Some(name) = dir.file_name().filter(|s| !s.is_empty()) {
            out.push(name.to_string());
        }
        current = dir.parent();
    }
    out
}

/// 判断目录名是否为应跳过的泛化容器目录（`Movies`/`电影`/`剧集`/`4K HDR`/`Disc 1`/`网盘`/`BDMV`/`VIDEO_TS` 等）。
pub fn is_generic_wrapper_dir(name: &str) -> bool {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return true;
    }
    let lower = trimmed.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "movies"
            | "movie"
            | "film"
            | "films"
            | "tv"
            | "tv shows"
            | "tvshows"
            | "tv_shows"
            | "series"
            | "shows"
            | "anime"
            | "animes"
            | "animation"
            | "drama"
            | "dramas"
            | "documentary"
            | "documentaries"
            | "variety"
            | "downloads"
            | "download"
            | "completed"
            | "complete"
            | "incoming"
            | "nas"
            | "media"
            | "video"
            | "videos"
            | "4k"
            | "uhd"
            | "2160p"
            | "1080p"
            | "720p"
            | "hdr"
            | "hdr10"
            | "dv"
            | "dovi"
            | "remux"
            | "bluray"
            | "blu-ray"
            | "web-dl"
            | "bdmv"
            | "stream"
            | "video_ts"
            | "audio_ts"
            | "subs"
            | "subtitles"
            | "public"
            | "share"
            | "shared"
            | "data"
            | "disk"
            | "volume1"
            | "volume2"
            | "plex"
            | "emby"
            | "jellyfin"
            | "kodi"
            | "tmm"
            | "new folder"
            | "untitled"
            | "collection"
            | "collections"
            | "电影"
            | "影片"
            | "剧集"
            | "电视剧"
            | "美剧"
            | "日剧"
            | "韩剧"
            | "国产剧"
            | "华语剧"
            | "港剧"
            | "台剧"
            | "英剧"
            | "动漫"
            | "番剧"
            | "动画"
            | "国漫"
            | "日漫"
            | "纪录片"
            | "综艺"
            | "合集"
            | "网盘"
            | "下载"
            | "夸克"
            | "夸克网盘"
            | "阿里云盘"
            | "百度网盘"
            | "115"
            | "115网盘"
            | "迅雷"
            | "迅雷下载"
            | "蓝光"
            | "蓝光原盘"
            | "原盘"
            | "高码"
            | "高码率"
            | "4k电影"
            | "4k剧集"
            | "4k原盘"
            | "新建文件夹"
            | "影视"
            | "影视库"
            | "资源"
            | "收藏"
    ) {
        return true;
    }

    // `Disc 1` / `CD 2` / `DVD 1` / `BD1`
    static RE_DISC: OnceLock<Regex> = OnceLock::new();
    let re_disc = RE_DISC.get_or_init(|| {
        Regex::new(r"(?i)^(?:disc|disk|cd|dvd|bd)[\s._\-]*\d{1,2}$")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_disc.is_match(trimmed) {
        return true;
    }

    // 纯画质/编码组合文件夹，如 `4K HDR`、`2160p Remux`、`4K 高码`
    static RE_PURE_TECH_DIR: OnceLock<Regex> = OnceLock::new();
    let re_tech = RE_PURE_TECH_DIR.get_or_init(|| {
        Regex::new(r"(?i)^(?:4k|uhd|2160p|1080p|720p|hdr10\+?|hdr|dv|dovi|sdr|hlg|hevc|h265|x265|av1|remux|bluray|blu-ray|web-dl|10bit|60fps|atmos|truehd|dts|高码率?|蓝光|原盘|杜比视界|中字|双语)(?:[\s._\-+|]+(?:4k|uhd|2160p|1080p|720p|hdr10\+?|hdr|dv|dovi|sdr|hlg|hevc|h265|x265|av1|remux|bluray|blu-ray|web-dl|10bit|60fps|atmos|truehd|dts|高码率?|蓝光|原盘|杜比视界|中字|双语))*$")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    re_tech.is_match(trimmed)
}

/// 判断目录名是否为纯分季目录，若匹配返回 `(season_hint, part_hint, is_final_season)`。
pub fn parse_pure_season_dir(name: &str) -> Option<(Option<u32>, Option<u32>, bool)> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return None;
    }
    let lower = trimmed.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "specials" | "extras" | "extra" | "ova" | "oad" | "sp" | "特别篇" | "特典" | "番外"
    ) {
        return Some((Some(0), None, false));
    }
    if matches!(
        lower.as_str(),
        "final season" | "the final season" | "最终季" | "完结季"
    ) {
        return Some((None, None, true));
    }

    // `Season 01` / `Season 1` / `S02`
    if let Some(rest) = lower.strip_prefix("season") {
        let r = rest.trim_start_matches([' ', '_', '-', '.']);
        if !r.is_empty() && r.chars().all(|c| c.is_ascii_digit()) {
            return Some((r.parse::<u32>().ok(), None, false));
        }
    }
    if let Some(rest) = lower.strip_prefix('s') {
        if (1..=3).contains(&rest.len()) && rest.chars().all(|c| c.is_ascii_digit()) {
            return Some((rest.parse::<u32>().ok(), None, false));
        }
    }

    // `第一季`–`第二十季` / `第2季` / `第2部`
    if let Some(inner) = trimmed
        .strip_prefix('第')
        .and_then(|s| s.strip_suffix('季').or_else(|| s.strip_suffix('部')))
    {
        if let Some(n) = parse_chinese_number(inner.trim()) {
            return Some((Some(n), None, false));
        }
    }

    // `Part 2` / `Cour 2`
    static RE_PART_DIR: OnceLock<Regex> = OnceLock::new();
    let re_part = RE_PART_DIR.get_or_init(|| {
        Regex::new(r"(?i)^(?:part|cour)[\s._\-]*(\d{1,2}|ii|iii|iv)$")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_part.captures(trimmed) {
        if let Some(p) = caps.get(1).and_then(|m| parse_part_token(m.as_str())) {
            return Some((None, Some(p), false));
        }
    }

    None
}

/// 自底向上融合最多 4 层祖先目录，跳过泛化容器与纯分季目录，输出结构化目录上下文。
pub fn resolve_folder_context(ancestors_bottom_up: &[&str]) -> FolderContext {
    let mut ctx = FolderContext::default();

    for (idx, raw_dir) in ancestors_bottom_up.iter().take(4).enumerate() {
        let (stripped_ids_dir, ids) = extract_and_strip_embedded_ids(raw_dir);
        if idx < 3 {
            ctx.embedded_ids.merge_missing(ids);
        }

        let dir_clean_trim = stripped_ids_dir.trim();
        if dir_clean_trim.is_empty() || is_generic_wrapper_dir(dir_clean_trim) {
            continue;
        }

        if let Some((s_hint, p_hint, is_final)) = parse_pure_season_dir(dir_clean_trim) {
            if ctx.season_hint.is_none() {
                ctx.season_hint = s_hint;
            }
            if ctx.part_hint.is_none() {
                ctx.part_hint = p_hint;
            }
            if is_final {
                ctx.is_final_season = true;
            }
            continue;
        }

        // 命中第一个有意义的内容目录（如 `流浪地球2 (2023)`、`庆余年第二季 (2024)`、`繁花`）
        if ctx.folder_title_hint.is_none() {
            let dir_no_prefix = strip_site_and_noise_prefixes(dir_clean_trim);
            let dir_year = extract_year(&dir_no_prefix);
            if ctx.folder_year_hint.is_none() {
                ctx.folder_year_hint = dir_year;
            }

            // 如果目录名内嵌 `第二季` / `最终季` / `Part 2`，提取并剥离之（仅在含季标记时）
            let (without_season, s_in_dir, p_in_dir, final_in_dir) =
                extract_season_and_part_from_title(&dir_no_prefix, false);
            if ctx.season_hint.is_none() {
                ctx.season_hint = s_in_dir;
            }
            if ctx.part_hint.is_none() {
                ctx.part_hint = p_in_dir;
            }
            if final_in_dir {
                ctx.is_final_season = true;
            }

            let cleaned_folder = clean_movie_stem(&without_season, dir_year);
            let candidate_folder = if cleaned_folder.is_empty() {
                clean_title_noise(&without_season, false)
            } else {
                cleaned_folder
            };

            if !candidate_folder.is_empty() && !is_generic_wrapper_dir(&candidate_folder) {
                let (primary, secondary) = split_bilingual_title(&candidate_folder);
                ctx.folder_title_hint = Some(primary);
                ctx.folder_secondary_title = secondary;
            }
        }
    }

    ctx
}

// ============================================================================
// Stage 3: Aggressive Chinese / PT / Torrent Noise Stripping
// ============================================================================

/// 判断开头方括号 `[...]` / `【...】` 是否是画质/语言/站点/状态噪声而非真实字幕组。
fn is_noise_bracket_content(inner: &str) -> bool {
    let trimmed = inner.trim();
    if trimmed.is_empty() {
        return true;
    }
    let lower = trimmed.to_ascii_lowercase();
    let noise_keywords = [
        "4k",
        "2160p",
        "1080p",
        "720p",
        "uhd",
        "hdr",
        "dovi",
        "remux",
        "bluray",
        "blu-ray",
        "web-dl",
        "webrip",
        "bdrip",
        "hevc",
        "h265",
        "x265",
        "h264",
        "x264",
        "10bit",
        "60fps",
        "120fps",
        "atmos",
        "truehd",
        "ddp",
        "aac",
        "flac",
        "www.",
        ".com",
        ".net",
        ".tv",
        "高码",
        "高码率",
        "国粤",
        "国英",
        "国语",
        "粤语",
        "双语",
        "三语",
        "中英",
        "中字",
        "双字",
        "简繁",
        "简中",
        "繁中",
        "特效",
        "内封",
        "内嵌",
        "未删减",
        "无删减",
        "剪辑版",
        "加长版",
        "重制版",
        "修复版",
        "典藏版",
        "60帧",
        "120帧",
        "杜比",
        "全景声",
        "蓝光",
        "原盘",
        "完结",
        "更至",
        "更新至",
        "阳光电影",
        "电影天堂",
        "bt天堂",
        "飘花",
        "高清电台",
        "片源网",
    ];
    if noise_keywords.iter().any(|kw| lower.contains(kw)) {
        return true;
    }
    // `全40集` / `全十二集`
    static RE_ALL_EPS: OnceLock<Regex> = OnceLock::new();
    let re = RE_ALL_EPS.get_or_init(|| {
        Regex::new(r"^全[\d一二三四五六七八九十百]+集$").unwrap_or_else(|_| unreachable!())
    });
    if re.is_match(trimmed) {
        return true;
    }
    // 纯 `DV` / `SDR` / `HLG`
    matches!(lower.as_str(), "dv" | "sdr" | "hlg" | "hq" | "3d" | "imax")
}

/// 仅提取真实的开头字幕组/发布组（忽略 `【4K高码】`、`【中英双字】`、`[www.xxx.com]` 等噪声标签）。
pub fn extract_true_leading_group(stem: &str) -> Option<String> {
    static RE: OnceLock<Regex> = OnceLock::new();
    let re = RE.get_or_init(|| {
        Regex::new(r"^[\[【]([^\]】]{2,32})[\]】]").unwrap_or_else(|_| unreachable!("static regex"))
    });
    let inner = re.captures(stem.trim())?.get(1)?.as_str().trim();
    if is_noise_bracket_content(inner) {
        return None;
    }
    Some(inner.to_string())
}

/// 剥离片头网址前缀、中文下载站前缀、片头噪声方括号标签以及 `全40集.` 等前缀。
pub fn strip_site_and_noise_prefixes(raw: &str) -> String {
    let mut s = raw.trim().to_string();

    // 1. 剥离域名/网址前缀：`www.dytt8.com@`、`[www.xxx.com]`、`https://xxx.com@`
    static RE_URL_PREFIX: OnceLock<Regex> = OnceLock::new();
    let re_url = RE_URL_PREFIX.get_or_init(|| {
        Regex::new(r"(?i)^(?:[\[【(]?\s*(?:https?://)?(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)+\s*[\]】)]?[@\s._\-]*)+")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    // 仅当匹配包含 `@`、`www.` 或常见 TLD 时剥离，避免误伤 `SSSS.DYNAZENON`
    if let Some(m) = re_url.find(&s) {
        let matched = m.as_str().to_ascii_lowercase();
        let looks_like_site = matched.contains("www.")
            || matched.contains('@')
            || matched.contains("http")
            || [".com", ".net", ".org", ".tv", ".cc", ".cn", ".me", ".xyz"]
                .iter()
                .any(|tld| matched.contains(tld));
        if looks_like_site {
            s = s[m.end()..].trim_start().to_string();
        }
    }

    // 2. 循环剥离开头的噪声方括号 `【4K高码】`、`[中英双字]`、`[未删减]` 和中文下载站名
    static RE_LEAD_BRACKET: OnceLock<Regex> = OnceLock::new();
    let re_br = RE_LEAD_BRACKET.get_or_init(|| {
        Regex::new(r"^[\[【]([^\]】]+)[\]】][\s._\-]*")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_SITE_NAME: OnceLock<Regex> = OnceLock::new();
    let re_site = RE_SITE_NAME.get_or_init(|| {
        Regex::new(r"^(?:阳光电影|电影天堂|电影港|BT天堂|飘花电影|高清电台|人人影视|YYeTs|字幕侠|片源网|电影首发站|高清MP4吧|6v电影|悠悠鸟|茶杯狐|低端影视|音范丝|布谷TV|人人美剧|全\d+集|全[一二三四五六七八九十百]+集|更至第?\d+集|更新至第?\d+集)[\s._\-@:：]*")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });

    loop {
        let before = s.clone();
        if let Some(caps) = re_br.captures(&s) {
            let inner = caps.get(1).map(|m| m.as_str()).unwrap_or_default();
            if is_noise_bracket_content(inner) {
                let full_end = caps.get(0).map(|m| m.end()).unwrap_or(0);
                s = s[full_end..].trim_start().to_string();
                continue;
            }
        }
        if let Some(m) = re_site.find(&s) {
            s = s[m.end()..].trim_start().to_string();
            continue;
        }
        if s == before {
            break;
        }
    }

    s
}

fn clean_movie_stem(stem: &str, year: Option<i32>) -> String {
    let mut s = stem.to_string();

    // 若年份出现在片名之后（`idx > 0`），按年份截断后续技术后缀
    if let Some(y) = year {
        let y_str = y.to_string();
        if let Some(idx) = s.find(&y_str) {
            if idx > 0 {
                // 避免截断片名开头的 `(2001)` 或 `2046`
                let prefix_non_punct = s[..idx].chars().any(|c| c.is_alphanumeric());
                if prefix_non_punct {
                    s.truncate(idx);
                }
            }
        }
    }

    // 截断英文画质/编码/音源/PT压制组标记（要求前后分隔边界，避免误伤正常英文单词）
    static RE_ASCII_TECH_CUT: OnceLock<Regex> = OnceLock::new();
    let re_ascii = RE_ASCII_TECH_CUT.get_or_init(|| {
        Regex::new(
            r"(?i)(?:^|[\s._\-\[\(【（])(?:2160p|1080p|1080i|720p|480p|4k|uhd|remux|bluray|blu-ray|bdrip|brrip|web-dl|webdl|webrip|hdtv|hdrip|dvdrip|hevc|h\.?265|x265|avc|h\.?264|x264|av1|10bit|8bit|ma10p|hi10p|hdr10\+|hdr10|hdr|dovi|dolby[\s._-]*vision|dv|hlg|sdr|60fps|120fps|24fps|ddp[\s._-]*5\.1|ddp[\s._-]*2\.0|ddp5\.1|ddp5|ddp|dd5\.1|eac3|ac3|atmos|truehd|dts-hd|dtshd|dts|flac|aac|lpcm|opus|2audio|3audio|bd|frds|chd|hdsky|mteam|wiki|cmct|ourbits|leaguehd|adweb|hhweb|pter|beast|ttg|hdchina|hdarea|pthome|audiences|ubits|zmweb|rarbg|yts|yify)(?:$|[\s._\-\]\)】）])",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(m) = re_ascii.find(&s) {
        if m.start() > 0 {
            s.truncate(m.start());
        }
    }

    // 截断中文画质/配音/字幕/版本噪声
    static RE_ZH_TECH_CUT: OnceLock<Regex> = OnceLock::new();
    let re_zh = RE_ZH_TECH_CUT.get_or_init(|| {
        Regex::new(
            r"(?:^|[\s._\-\[\(【（])(?:国粤英三语|国粤双语|国英双语|国日双语|国韩双语|粤英双语|中英双语|中英双字|中英字幕|简繁英双字|简繁日双语|简繁字幕|简日双语|繁日双语|中文字幕|特效字幕|内封字幕|双语|三语|多语|国语|粤语|中字|双字|简中|繁中|内封|内嵌|硬字幕|软字幕|未删减版?|无删减版?|导演剪辑版|导剪版|加长版|终极版|重制版|修复版|典藏版|珍藏版|高码率?|60帧|120帧|杜比视界|杜比全景声|全景声|蓝光原盘|蓝光|原盘|全\d+集|全[一二三四五六七八九十百]+集|更至第?\d+集|更新至第?\d+集|阳光电影|电影天堂|BT天堂|飘花电影|高清电台|人人影视|字幕侠|片源网)",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(m) = re_zh.find(&s) {
        if m.start() > 0 {
            s.truncate(m.start());
        }
    }

    clean_title_noise(&s, false)
}

/// 清洗片名/剧名中的方括号、圆括号年份、点/下划线与残余技术/中文噪声标签。
pub fn clean_title_noise(raw: &str, strip_trailing_tech: bool) -> String {
    static RE_BRACKET: OnceLock<Regex> = OnceLock::new();
    let re_br = RE_BRACKET.get_or_init(|| {
        Regex::new(r"[\[【][^\]】]*[\]】]").unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_PAREN_YEAR: OnceLock<Regex> = OnceLock::new();
    let re_yr = RE_PAREN_YEAR.get_or_init(|| {
        Regex::new(r"[\(（]\s*(?:19|20)\d{2}\s*[\)）]")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_ZH_INLINE_NOISE: OnceLock<Regex> = OnceLock::new();
    let re_zh = RE_ZH_INLINE_NOISE.get_or_init(|| {
        Regex::new(
            r"(?:国粤英三语|国粤双语|国英双语|国日双语|中英双字|中英字幕|简繁日双语|简繁字幕|中文字幕|特效字幕|内封字幕|未删减版?|无删减版?|导演剪辑版|导剪版|加长版|重制版|修复版|高码率?|60帧|120帧|杜比视界|杜比全景声|全景声|蓝光原盘|阳光电影|电影天堂|BT天堂|全\d+集|更至第?\d+集|更新至第?\d+集)",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });

    let mut work = strip_site_and_noise_prefixes(raw);
    work = re_br.replace_all(&work, " ").into_owned();
    work = re_yr.replace_all(&work, " ").into_owned();
    work = re_zh.replace_all(&work, " ").into_owned();

    if strip_trailing_tech {
        static RE_TRAIL_TECH: OnceLock<Regex> = OnceLock::new();
        let re_tt = RE_TRAIL_TECH.get_or_init(|| {
            Regex::new(r"(?i)(?:[\s._\-]+(?:2160p|1080p|720p|4k|uhd|hdr10\+?|hdr|dv|dovi|hevc|x265|h265|x264|h264|10bit|web-dl|bluray|remux|aac|flac|ddp5\.1|atmos))+$")
                .unwrap_or_else(|_| unreachable!("static regex"))
        });
        work = re_tt.replace(&work, "").into_owned();
    }

    let replaced = work.replace(['.', '_'], " ");
    let trimmed = replaced.trim_matches(|c: char| {
        c.is_whitespace() || matches!(c, '-' | '–' | '—' | '[' | ']' | '{' | '}' | '@' | '|')
    });
    let balanced = strip_unbalanced_or_wrapping_parens(trimmed).trim_matches(|c: char| {
        c.is_whitespace() || matches!(c, '-' | '–' | '—' | '[' | ']' | '{' | '}' | '@' | '|')
    });
    balanced.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// 清理悬空未闭合圆括号或整体包裹括号，同时保留 `(500) Days of Summer` 这类成对出现的片名首括号。
pub(crate) fn strip_unbalanced_or_wrapping_parens(input: &str) -> &str {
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

// ============================================================================
// Stage 4: Chinese Numeral Season / Part / Episode Engine
// ============================================================================

/// 将阿拉伯数字或中文数字（`零`/`〇`、`一`..`九十九`、`一百`..`九百九十九`，兼容 `两`）转换为 `u32`。
pub fn parse_chinese_number(raw: &str) -> Option<u32> {
    let s = raw.trim();
    if s.is_empty() {
        return None;
    }
    if s.chars().all(|c| c.is_ascii_digit()) {
        return s.parse::<u32>().ok();
    }

    let digit = |c: char| -> Option<u32> {
        match c {
            '零' | '〇' => Some(0),
            '一' => Some(1),
            '二' | '两' | '兩' => Some(2),
            '三' => Some(3),
            '四' => Some(4),
            '五' => Some(5),
            '六' => Some(6),
            '七' => Some(7),
            '八' => Some(8),
            '九' => Some(9),
            _ => None,
        }
    };

    let chars: Vec<char> = s.chars().collect();
    // 支持百位：`一百`、`一百零五`、`一百二十三`、`二百五十`
    if let Some(bai_pos) = chars.iter().position(|&c| c == '百') {
        let hundreds = if bai_pos == 0 {
            1
        } else if bai_pos == 1 {
            digit(chars[0])?
        } else {
            return None;
        };
        let rest = &chars[bai_pos + 1..];
        let tail = match rest {
            [] => 0,
            ['零', u] | ['〇', u] => digit(*u)?,
            [u] => digit(*u)? * 10, // 口语如 `一百二` -> 120
            _ => {
                let tail_str: String = rest.iter().collect();
                parse_chinese_number(&tail_str)?
            }
        };
        return Some(hundreds * 100 + tail);
    }

    match chars.as_slice() {
        ['十'] => Some(10),
        [c] => digit(*c),
        ['十', u] => Some(10 + digit(*u)?),
        [t, '十'] => Some(digit(*t)? * 10),
        [t, '十', u] => Some(digit(*t)? * 10 + digit(*u)?),
        _ => None,
    }
}

fn parse_part_token(tok: &str) -> Option<u32> {
    let lower = tok.trim().to_ascii_lowercase();
    match lower.as_str() {
        "1" | "i" | "one" | "上" | "前" => Some(1),
        "2" | "ii" | "two" | "下" | "后" => Some(2),
        "3" | "iii" | "three" | "中" => Some(3),
        "4" | "iv" | "four" => Some(4),
        other => other.parse::<u32>().ok(),
    }
}

/// 从剧集/目录标题中提取并剥离季号（`第二季`/`Season 2`）、Part/Cour（`Part.2`/`Cour 2`）与 `最终季`。
///
/// `allow_bu_as_season`: 仅当确定处于剧集上下文时，把 `第二部` 也视作分季（避免误删电影《沙丘：第二部》的片名）。
fn extract_season_and_part_from_title(
    raw: &str,
    allow_bu_as_season: bool,
) -> (String, Option<u32>, Option<u32>, bool) {
    let mut work = raw.to_string();
    let mut season: Option<u32> = None;
    let mut part: Option<u32> = None;
    let mut is_final = false;

    // 1. 最终季 / Final Season
    static RE_FINAL: OnceLock<Regex> = OnceLock::new();
    let re_final = RE_FINAL.get_or_init(|| {
        Regex::new(
            r"(?i)(?:[\s._\-]*(?:the[\s._\-]+)?final[\s._\-]+season\b|[\s._\-]*(?:最终季|完结季))",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if re_final.is_match(&work) {
        is_final = true;
        work = re_final.replace_all(&work, " ").into_owned();
    }

    // 2. Part.2 / Cour 2 / 下篇
    static RE_PART: OnceLock<Regex> = OnceLock::new();
    let re_part = RE_PART.get_or_init(|| {
        Regex::new(r"(?i)(?:[\s._\-]*\b(?:part|cour)[\s._\-]*(?P<p1>\d{1,2}|iv|iii|ii|i)\b|[\s._\-]*(?P<p2>[上下前后])篇)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_part.captures(&work) {
        if let Some(tok) = caps.name("p1").or_else(|| caps.name("p2")) {
            part = parse_part_token(tok.as_str());
        }
        work = re_part.replace_all(&work, " ").into_owned();
    }

    // 3. 中文季号：`第一季`–`第二十季`、`第2季`（剧集场景下亦支持 `第二部`）
    static RE_ZH_SEASON: OnceLock<Regex> = OnceLock::new();
    let re_zh_s = RE_ZH_SEASON.get_or_init(|| {
        Regex::new(r"[\s._\-]*第\s*(?P<num>\d{1,2}|[一二两兩三四五六七八九十零〇]+)\s*季")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_zh_s.captures(&work) {
        if let Some(n) = caps
            .name("num")
            .and_then(|m| parse_chinese_number(m.as_str()))
        {
            season = Some(n);
            work = re_zh_s.replace_all(&work, " ").into_owned();
        }
    } else if allow_bu_as_season {
        static RE_ZH_BU: OnceLock<Regex> = OnceLock::new();
        let re_zh_bu = RE_ZH_BU.get_or_init(|| {
            Regex::new(r"[\s._\-]*第\s*(?P<num>\d{1,2}|[一二两兩三四五六七八九十零〇]+)\s*部")
                .unwrap_or_else(|_| unreachable!("static regex"))
        });
        if let Some(caps) = re_zh_bu.captures(&work) {
            if let Some(n) = caps
                .name("num")
                .and_then(|m| parse_chinese_number(m.as_str()))
            {
                season = Some(n);
                work = re_zh_bu.replace_all(&work, " ").into_owned();
            }
        }
    }

    // 4. 英文季号：`Season 2` / `S02`（位于末尾或分隔符后）
    if season.is_none() {
        static RE_EN_SEASON: OnceLock<Regex> = OnceLock::new();
        let re_en_s = RE_EN_SEASON.get_or_init(|| {
            Regex::new(r"(?i)[\s._\-]+\b(?:season[\s._\-]*(?P<s1>\d{1,2})|s(?P<s2>0?\d{1,2}))\b")
                .unwrap_or_else(|_| unreachable!("static regex"))
        });
        if let Some(caps) = re_en_s.captures(&work) {
            if let Some(m) = caps.name("s1").or_else(|| caps.name("s2")) {
                if let Ok(n) = m.as_str().parse::<u32>() {
                    season = Some(n);
                    work = re_en_s.replace_all(&work, " ").into_owned();
                }
            }
        }
    }

    (work.trim().to_string(), season, part, is_final)
}

struct ExplicitEpisodeHit {
    group: Option<String>,
    raw_title: String,
    is_special: bool,
    episode: u32,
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

/// 匹配显式分集标记（支持无空格中文 `庆余年第二季第05集`、中文数字 `庆余年 第五集`、`EP05`、特典 `SP01`/`番外02`）。
fn match_explicit_episode(stem: &str) -> Option<ExplicitEpisodeHit> {
    // 1. 中文 `第XX集/话/話`（允许紧贴剧名无空格，也允许阿拉伯数字或中文数字）
    static RE_ZH_INLINE: OnceLock<Regex> = OnceLock::new();
    let re_zh = RE_ZH_INLINE.get_or_init(|| {
        Regex::new(
            r"^(?:[\[【](?P<group>[^\]】]+)[\]】]\s*)?(?P<title>.*?)[\s._\-]*第\s*(?P<ep>\d{1,4}|[一二两兩三四五六七八九十零〇百]+)\s*[集话話](?:$|[\s._\-\[\(【（]|[^\w])",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_zh.captures(stem) {
        let ep = parse_chinese_number(caps.name("ep")?.as_str())?;
        let raw_group = caps
            .name("group")
            .map(|m| m.as_str().trim())
            .filter(|g| !is_noise_bracket_content(g))
            .map(str::to_string);
        let title = caps.name("title").map(|m| m.as_str()).unwrap_or_default();
        return Some(ExplicitEpisodeHit {
            group: raw_group,
            raw_title: title.to_string(),
            is_special: false,
            episode: ep,
        });
    }

    // 2. 特典/番外/OVA/OAD/SP（`SP01`、`OVA 02`、`特典01`、`番外02`、`特别篇01`）
    static RE_SPECIAL: OnceLock<Regex> = OnceLock::new();
    let re_sp = RE_SPECIAL.get_or_init(|| {
        Regex::new(
            r"(?i)^(?:[\[【](?P<group>[^\]】]+)[\]】]\s*)?(?P<title>.*?)(?:^|[\s._\-\[\(【（])(?:SP|OVA|OAD|特典|番外|特别篇|特別篇)[\s._\-]*(?P<ep>\d{1,3}|[一二两兩三四五六七八九十]+)?(?:v\d)?(?:$|[\s._\-\]\)】）])",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_sp.captures(stem) {
        let raw_title = caps.name("title").map(|m| m.as_str()).unwrap_or_default();
        let ep_opt = caps
            .name("ep")
            .and_then(|m| parse_chinese_number(m.as_str()));
        // 仅当存在数字编号、或 stem 本身就是特典文件（如 `OVA.mkv` / `特典.mkv`）时命中，避免误伤电影名含 `SP`
        let has_cn_special = stem.contains("特典")
            || stem.contains("番外")
            || stem.contains("特别篇")
            || stem.contains("特別篇");
        if ep_opt.is_some() || raw_title.trim().is_empty() || has_cn_special {
            let raw_group = caps
                .name("group")
                .map(|m| m.as_str().trim())
                .filter(|g| !is_noise_bracket_content(g))
                .map(str::to_string);
            return Some(ExplicitEpisodeHit {
                group: raw_group,
                raw_title: raw_title.to_string(),
                is_special: true,
                episode: ep_opt.unwrap_or(1),
            });
        }
    }

    // 3. `EP05` / `E05` / `Episode 05`（允许前置剧名或纯集号）
    static RE_EP_TOKEN: OnceLock<Regex> = OnceLock::new();
    let re_ep = RE_EP_TOKEN.get_or_init(|| {
        Regex::new(
            r"(?i)^(?:[\[【](?P<group>[^\]】]+)[\]】]\s*)?(?P<title>.*?)(?:^|[\s._\-\[\(【（])(?:EP|Episode|E)[\s._\-]*(?P<ep>\d{1,4})(?:v\d)?(?:$|[\s._\-\]\)】）])",
        )
        .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_ep.captures(stem) {
        let ep = caps.name("ep")?.as_str().parse::<u32>().ok()?;
        let raw_group = caps
            .name("group")
            .map(|m| m.as_str().trim())
            .filter(|g| !is_noise_bracket_content(g))
            .map(str::to_string);
        let raw_title = caps.name("title").map(|m| m.as_str()).unwrap_or_default();
        return Some(ExplicitEpisodeHit {
            group: raw_group,
            raw_title: raw_title.to_string(),
            is_special: false,
            episode: ep,
        });
    }

    None
}

fn match_anime_fansub(stem: &str) -> Option<(Option<String>, String, bool, u32)> {
    // 形式 A：`[Group][Title][03][1080p]...`
    static RE_BRACKETS: OnceLock<Regex> = OnceLock::new();
    let re_br = RE_BRACKETS.get_or_init(|| {
        Regex::new(r"(?i)^[\[【](?P<group>[^\]】]+)[\]】]\s*[\[【](?P<title>[^\]】]+)[\]】]\s*[\[【](?P<sp>SP|OVA|OAD)?\s*(?P<ep>\d{1,3})(?:v\d)?[\]】]")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_br.captures(stem) {
        let group = caps
            .name("group")
            .map(|m| m.as_str().trim())
            .filter(|g| !is_noise_bracket_content(g))
            .map(str::to_string);
        let title = caps.name("title")?.as_str().to_string();
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        let is_special = caps.name("sp").is_some();
        return Some((group, title, is_special, ep));
    }

    // 形式 B：`[Group] Title - 12 [1080P]` 或 `Title - SP01 [1080P]`
    static RE_DASH: OnceLock<Regex> = OnceLock::new();
    let re_dash = RE_DASH.get_or_init(|| {
        Regex::new(r"(?i)^(?:[\[【](?P<group>[^\]】]+)[\]】]\s*)?(?P<title>.+?)\s*[-–—]\s*(?P<sp>SP|OVA|OAD)?\s*(?P<ep>\d{1,3})(?:v\d)?(?:\s*[话話集]|\s*[\[\(【（]|\s*$)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_dash.captures(stem) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        let group = caps
            .name("group")
            .map(|m| m.as_str().trim())
            .filter(|g| !is_noise_bracket_content(g))
            .map(str::to_string);
        let title = caps.name("title")?.as_str().to_string();
        let is_special = caps.name("sp").is_some();
        return Some((group, title, is_special, ep));
    }

    None
}

/// 匹配尾随独立集号括号，如 `进击的巨人 最终季 Part.2 [03]`、`Title【05】`。
fn match_trailing_bracket_episode(stem: &str) -> Option<(String, bool, u32)> {
    static RE_BR_EP: OnceLock<Regex> = OnceLock::new();
    let re = RE_BR_EP.get_or_init(|| {
        Regex::new(r"(?i)^(?P<title>.+?)\s*[\[【\(（]\s*(?P<sp>SP|OVA|OAD)?\s*(?P<ep>\d{1,3})(?:v\d)?\s*[\]】\)）](?:\s*[\[【\(（].*|\s*$)")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let caps = re.captures(stem)?;
    let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
    // 排除常见编码/分辨率数字，避免误伤 `[264]` / `[265]` / `[720]` / `[480]` / `[576]`
    if matches!(ep, 0 | 264 | 265 | 480 | 576 | 720) {
        return None;
    }
    let title = caps.name("title")?.as_str().trim().to_string();
    if title.is_empty() {
        return None;
    }
    let is_special = caps.name("sp").is_some();
    Some((title, is_special, ep))
}

/// 匹配纯集数文件名：`01`、`01 - Pilot`、`02 [1080p]`。
fn match_bare_episode_stem(stem: &str) -> Option<(bool, u32)> {
    static RE_LEAD_GROUP: OnceLock<Regex> = OnceLock::new();
    let re_lead = RE_LEAD_GROUP.get_or_init(|| {
        Regex::new(r"^(?:[\[【][^\]】]+[\]】]\s*)+")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    let rest = re_lead.replace(stem.trim(), "");
    let rest = rest.trim();

    static RE_NUM: OnceLock<Regex> = OnceLock::new();
    let re_num = RE_NUM.get_or_init(|| {
        Regex::new(r"^(?P<ep>\d{1,3})(?:v\d)?(?:$|[\s._\-\[\(【（])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    if let Some(caps) = re_num.captures(rest) {
        let ep: u32 = caps.name("ep")?.as_str().parse().ok()?;
        if ep == 0 || matches!(ep, 264 | 265 | 480 | 576 | 720) {
            return None;
        }
        // 确保数字后不是 `k` / `p` / `fps` / `bit` / `帧`
        let end = caps.name("ep")?.end();
        let after = rest[end..].to_ascii_lowercase();
        if after.starts_with('p')
            || after.starts_with('k')
            || after.starts_with("fps")
            || after.starts_with("bit")
            || after.starts_with('帧')
        {
            return None;
        }
        return Some((false, ep));
    }

    None
}

// ============================================================================
// Stage 5: Opaque/Generic Stem Detector
// ============================================================================

/// 判断清洗后的片名是否为空洞泛名或纯哈希/乱码（如 `movie`、`video`、`a1b2c3d4e5f6`），应回退使用父目录名。
pub fn is_generic_or_opaque_title(cleaned: &str) -> bool {
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        return true;
    }
    let lower = trimmed.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "movie"
            | "video"
            | "main"
            | "feature"
            | "film"
            | "index"
            | "bdmv"
            | "video_ts"
            | "stream"
            | "clip"
            | "output"
            | "export"
            | "untitled"
            | "1080p"
            | "2160p"
            | "4k"
            | "hdr"
            | "remux"
            | "disc1"
            | "disc 1"
            | "disc2"
            | "disc 2"
            | "cd1"
            | "cd2"
            | "vts 01 1"
            | "电影"
            | "视频"
            | "正片"
    ) {
        return true;
    }

    // 纯 8+ 位十六进制哈希（无空格且包含至少一个数字和一个字母）
    trimmed.len() >= 8
        && !trimmed.contains(' ')
        && trimmed.chars().all(|c| c.is_ascii_hexdigit())
        && trimmed.chars().any(|c| c.is_ascii_digit())
        && trimmed.chars().any(|c| c.is_ascii_alphabetic())
}

// ============================================================================
// Stage 6: Bilingual Dual-Title Splitter
// ============================================================================

/// 将中英双语拼接片名拆分为 `(主标题优先中文, Option<副标题>)`。
///
/// 示例：
/// - `"流浪地球2 The Wandering Earth II"` → `("流浪地球2", Some("The Wandering Earth II"))`
/// - `"奥本海默 Oppenheimer"` → `("奥本海默", Some("Oppenheimer"))`
/// - `"The Matrix 黑客帝国"` → `("黑客帝国", Some("The Matrix"))`
pub fn split_bilingual_title(cleaned: &str) -> (String, Option<String>) {
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        return (String::new(), None);
    }

    let has_cjk = trimmed.chars().any(is_cjk_char);
    let has_ascii_alpha = trimmed.chars().any(|c| c.is_ascii_alphabetic());
    if !has_cjk || !has_ascii_alpha {
        return (trimmed.to_string(), None);
    }

    let tokens: Vec<&str> = trimmed.split_whitespace().collect();
    if tokens.len() < 2 {
        return (trimmed.to_string(), None);
    }

    let first_has_cjk = tokens[0].chars().any(is_cjk_char);
    let last_has_cjk = tokens[tokens.len() - 1].chars().any(is_cjk_char);

    // 形式 A：前段 CJK + 后段纯 Latin（如 `流浪地球2 The Wandering Earth II`）
    if first_has_cjk && !last_has_cjk {
        if let Some(split_idx) = tokens
            .iter()
            .position(|t| !t.chars().any(is_cjk_char) && t.chars().any(|c| c.is_ascii_alphabetic()))
        {
            if split_idx > 0
                && tokens[split_idx..]
                    .iter()
                    .all(|t| !t.chars().any(is_cjk_char))
            {
                let cjk_part = tokens[..split_idx].join(" ");
                let latin_part = tokens[split_idx..].join(" ");
                if is_valid_bilingual_pair(&cjk_part, &latin_part) {
                    return (cjk_part, Some(latin_part));
                }
            }
        }
    }

    // 形式 B：前段纯 Latin + 后段 CJK（如 `The Matrix 黑客帝国`）
    if !first_has_cjk && last_has_cjk {
        if let Some(split_idx) = tokens.iter().position(|t| t.chars().any(is_cjk_char)) {
            if split_idx > 0
                && tokens[..split_idx]
                    .iter()
                    .all(|t| !t.chars().any(is_cjk_char))
            {
                let latin_part = tokens[..split_idx].join(" ");
                let cjk_part = tokens[split_idx..].join(" ");
                if is_valid_bilingual_pair(&cjk_part, &latin_part) {
                    return (cjk_part, Some(latin_part));
                }
            }
        }
    }

    (trimmed.to_string(), None)
}

fn is_valid_bilingual_pair(cjk_part: &str, latin_part: &str) -> bool {
    let cjk_chars = cjk_part.chars().filter(|c| !c.is_whitespace()).count();
    let latin_alpha = latin_part
        .chars()
        .filter(|c| c.is_ascii_alphabetic())
        .count();
    if cjk_chars < 2 || latin_alpha < 3 {
        return false;
    }
    let lower_latin = latin_part.trim().to_ascii_lowercase();
    !matches!(
        lower_latin.as_str(),
        "ii" | "iii"
            | "iv"
            | "vi"
            | "vii"
            | "viii"
            | "ova"
            | "oad"
            | "sp"
            | "tv"
            | "hd"
            | "3d"
            | "imax"
            | "uncut"
            | "remastered"
            | "extended"
            | "directors cut"
            | "director cut"
            | "final"
            | "season"
            | "final season"
            | "the movie"
            | "part i"
            | "part ii"
            | "part iii"
            | "part 1"
            | "part 2"
            | "part 3"
    )
}

fn is_cjk_char(c: char) -> bool {
    ('\u{4E00}'..='\u{9FFF}').contains(&c)
        || ('\u{3400}'..='\u{4DBF}').contains(&c)
        || ('\u{3040}'..='\u{30FF}').contains(&c)
        || ('\u{AC00}'..='\u{D7AF}').contains(&c)
}

// ============================================================================
// Shared Low-Level Detection Helpers
// ============================================================================

pub(crate) fn strip_extension(name: &str) -> String {
    match name.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() && ext.len() <= 6 => stem.to_string(),
        _ => name.to_string(),
    }
}

pub(crate) fn extract_year(text: &str) -> Option<i32> {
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

pub(crate) fn detect_resolution(stem: &str) -> Option<String> {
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

pub(crate) fn detect_hdr(stem: &str) -> HdrFormat {
    let lower = stem.to_ascii_lowercase();
    static RE_DV: OnceLock<Regex> = OnceLock::new();
    let re_dv = RE_DV.get_or_init(|| {
        Regex::new(r"(?:^|[\s._\-\[\(【（])(?:dovi|dolby[\s._\-]*vision|dv)(?:$|[\s._\-\]\)】）])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_HDR: OnceLock<Regex> = OnceLock::new();
    let re_hdr = RE_HDR.get_or_init(|| {
        Regex::new(r"(?:^|[\s._\-\[\(【（])(?:hdr10|hdr)(?:$|[\s._\-\]\)】）])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });
    static RE_HLG: OnceLock<Regex> = OnceLock::new();
    let re_hlg = RE_HLG.get_or_init(|| {
        Regex::new(r"(?:^|[\s._\-\[\(【（])hlg(?:$|[\s._\-\]\)】）])")
            .unwrap_or_else(|_| unreachable!("static regex"))
    });

    if lower.contains("杜比视界") || re_dv.is_match(&lower) {
        HdrFormat::DolbyVision
    } else if lower.contains("hdr10+") || lower.contains("hdr10plus") {
        HdrFormat::Hdr10Plus
    } else if re_hdr.is_match(&lower) {
        HdrFormat::Hdr10
    } else if re_hlg.is_match(&lower) {
        HdrFormat::Hlg
    } else {
        HdrFormat::Sdr
    }
}

pub(crate) fn detect_codec(stem: &str) -> Option<String> {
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

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn strips_chinese_pt_and_site_noise_cleanly() {
        let p1 = parse_path_smart(
            &VfsPath::parse("【4K高码】流浪地球2.国粤双语.HDR.mkv").unwrap(),
            None,
        );
        assert_eq!(p1.kind, MediaKind::Movie);
        assert_eq!(p1.title, "流浪地球2");
        assert_eq!(p1.resolution.as_deref(), Some("4K"));
        assert_eq!(p1.hdr, HdrFormat::Hdr10);
        assert_eq!(p1.release_group, None);

        let p2 = parse_path_smart(
            &VfsPath::parse("www.dytt8.com@阳光电影.流浪地球2.2023.BD.1080P.国语中字.mkv").unwrap(),
            None,
        );
        assert_eq!(p2.kind, MediaKind::Movie);
        assert_eq!(p2.title, "流浪地球2");
        assert_eq!(p2.year, Some(2023));

        let p3 = parse_path_smart(
            &VfsPath::parse(
                "【中英双字】【未删减】【60帧】指环王3：王者无敌.导演剪辑版.2003.4K.HDR.mkv",
            )
            .unwrap(),
            None,
        );
        assert_eq!(p3.kind, MediaKind::Movie);
        assert_eq!(p3.title, "指环王3：王者无敌");
        assert_eq!(p3.year, Some(2003));
        assert_eq!(p3.release_group, None);
    }

    #[test]
    fn parses_loose_episodes_without_season_folder() {
        let p1 = parse_path_smart(&VfsPath::parse("繁花/01.mkv").unwrap(), None);
        assert_eq!(p1.kind, MediaKind::Episode);
        assert_eq!(p1.title, "繁花");
        assert_eq!(p1.season, Some(1));
        assert_eq!(p1.episode, Some(1));

        let p2 = parse_path_smart(&VfsPath::parse("庆余年/第05集.mp4").unwrap(), None);
        assert_eq!(p2.kind, MediaKind::Episode);
        assert_eq!(p2.title, "庆余年");
        assert_eq!(p2.season, Some(1));
        assert_eq!(p2.episode, Some(5));

        let p3 = parse_path_smart(&VfsPath::parse("Show/EP05.mkv").unwrap(), None);
        assert_eq!(p3.kind, MediaKind::Episode);
        assert_eq!(p3.title, "Show");
        assert_eq!(p3.season, Some(1));
        assert_eq!(p3.episode, Some(5));

        let p4 = parse_path_smart(
            &VfsPath::parse("全40集.狂飙.2023.4K.高码率.国语中字/01.mkv").unwrap(),
            None,
        );
        assert_eq!(p4.kind, MediaKind::Episode);
        assert_eq!(p4.title, "狂飙");
        assert_eq!(p4.year, Some(2023));
        assert_eq!(p4.season, Some(1));
        assert_eq!(p4.episode, Some(1));
    }

    #[test]
    fn parses_chinese_numeral_seasons_episodes_and_specials() {
        let p1 = parse_path_smart(&VfsPath::parse("庆余年第二季 第05集.mp4").unwrap(), None);
        assert_eq!(p1.kind, MediaKind::Episode);
        assert_eq!(p1.title, "庆余年");
        assert_eq!(p1.season, Some(2));
        assert_eq!(p1.episode, Some(5));

        let p2 = parse_path_smart(&VfsPath::parse("庆余年第二季第05集.mp4").unwrap(), None);
        assert_eq!(p2.kind, MediaKind::Episode);
        assert_eq!(p2.title, "庆余年");
        assert_eq!(p2.season, Some(2));
        assert_eq!(p2.episode, Some(5));

        let p3 = parse_path_smart(&VfsPath::parse("庆余年 第五集.mkv").unwrap(), None);
        assert_eq!(p3.kind, MediaKind::Episode);
        assert_eq!(p3.title, "庆余年");
        assert_eq!(p3.season, Some(1));
        assert_eq!(p3.episode, Some(5));

        let p4 = parse_path_smart(&VfsPath::parse("庆余年 第十二话.mkv").unwrap(), None);
        assert_eq!(p4.kind, MediaKind::Episode);
        assert_eq!(p4.title, "庆余年");
        assert_eq!(p4.season, Some(1));
        assert_eq!(p4.episode, Some(12));

        let p5 = parse_path_smart(&VfsPath::parse("剧集/庆余年/特典01.mkv").unwrap(), None);
        assert_eq!(p5.kind, MediaKind::Episode);
        assert_eq!(p5.title, "庆余年");
        assert_eq!(p5.season, Some(0));
        assert_eq!(p5.episode, Some(1));

        let p6 = parse_path_smart(&VfsPath::parse("剧集/庆余年/番外02.mkv").unwrap(), None);
        assert_eq!(p6.kind, MediaKind::Episode);
        assert_eq!(p6.title, "庆余年");
        assert_eq!(p6.season, Some(0));
        assert_eq!(p6.episode, Some(2));
    }

    #[test]
    fn parses_final_season_part_and_trailing_bracket_episode() {
        let p = parse_path_smart(
            &VfsPath::parse("进击的巨人 最终季 Part.2 [03].mkv").unwrap(),
            None,
        );
        assert_eq!(p.kind, MediaKind::Episode);
        assert_eq!(p.title, "进击的巨人");
        assert_eq!(p.episode, Some(3));
        assert_eq!(p.part_hint, Some(2));
        assert!(p.is_final_season);
    }

    #[test]
    fn splits_bilingual_dual_titles_into_primary_and_secondary() {
        let p1 = parse_path_smart(
            &VfsPath::parse(
                "流浪地球2.The.Wandering.Earth.II.2023.2160p.HDR.DDP5.1.Atmos-FRDS.mkv",
            )
            .unwrap(),
            None,
        );
        assert_eq!(p1.kind, MediaKind::Movie);
        assert_eq!(p1.title, "流浪地球2");
        assert_eq!(
            p1.secondary_title.as_deref(),
            Some("The Wandering Earth II")
        );
        assert_eq!(p1.year, Some(2023));

        let p2 = parse_path_smart(
            &VfsPath::parse("奥本海默 Oppenheimer (2023) 2160p WEB-DL DV.mkv").unwrap(),
            None,
        );
        assert_eq!(p2.kind, MediaKind::Movie);
        assert_eq!(p2.title, "奥本海默");
        assert_eq!(p2.secondary_title.as_deref(), Some("Oppenheimer"));
        assert_eq!(p2.year, Some(2023));
        assert_eq!(p2.hdr, HdrFormat::DolbyVision);

        let p3 = parse_path_smart(
            &VfsPath::parse("The.Matrix.黑客帝国.1999.1080p.BluRay.x265.10bit-CHD.mkv").unwrap(),
            None,
        );
        assert_eq!(p3.kind, MediaKind::Movie);
        assert_eq!(p3.title, "黑客帝国");
        assert_eq!(p3.secondary_title.as_deref(), Some("The Matrix"));
        assert_eq!(p3.year, Some(1999));

        // 电影续作不应误删 `第二部`
        let p4 = parse_path_smart(&VfsPath::parse("沙丘：第二部 (2024).mkv").unwrap(), None);
        assert_eq!(p4.kind, MediaKind::Movie);
        assert_eq!(p4.title, "沙丘：第二部");
        assert_eq!(p4.year, Some(2024));
    }

    #[test]
    fn extracts_embedded_external_ids_from_filename_and_ancestors() {
        let p1 = parse_path_smart(&VfsPath::parse("Inception {tmdb-27205}.mkv").unwrap(), None);
        assert_eq!(p1.title, "Inception");
        assert_eq!(p1.embedded_tmdb_id, Some(27205));
        assert!(p1.parse_confidence >= 0.95);

        let p2 = parse_path_smart(
            &VfsPath::parse("Dune [tmdbid=438631] (2021).mkv").unwrap(),
            None,
        );
        assert_eq!(p2.title, "Dune");
        assert_eq!(p2.year, Some(2021));
        assert_eq!(p2.embedded_tmdb_id, Some(438631));

        let p3 = parse_path_smart(
            &VfsPath::parse("Movies/盗梦空间 (2010) [tt1375666]/movie.mkv").unwrap(),
            None,
        );
        assert_eq!(p3.kind, MediaKind::Movie);
        assert_eq!(p3.title, "盗梦空间");
        assert_eq!(p3.year, Some(2010));
        assert_eq!(p3.embedded_imdb_id.as_deref(), Some("tt1375666"));

        let p4 = parse_path_smart(
            &VfsPath::parse("番剧/葬送的芙莉莲 {bgm-400602}/第一季/第01集.mkv").unwrap(),
            None,
        );
        assert_eq!(p4.kind, MediaKind::Episode);
        assert_eq!(p4.title, "葬送的芙莉莲");
        assert_eq!(p4.season, Some(1));
        assert_eq!(p4.episode, Some(1));
        assert_eq!(p4.embedded_bangumi_id, Some(400602));

        let p5 = parse_path_smart(
            &VfsPath::parse("Breaking.Bad {tvdb-81189}/Season 1/S01E01.mkv").unwrap(),
            None,
        );
        assert_eq!(p5.kind, MediaKind::Episode);
        assert_eq!(p5.title, "Breaking Bad");
        assert_eq!(p5.embedded_tvdb_id, Some(81189));

        let p6 = parse_path_smart(
            &VfsPath::parse("The Matrix {imdb-tt0133093} [tmdbid=603] (1999).mkv").unwrap(),
            None,
        );
        assert_eq!(p6.kind, MediaKind::Movie);
        assert_eq!(p6.title, "The Matrix");
        assert_eq!(p6.year, Some(1999));
        assert_eq!(p6.embedded_imdb_id.as_deref(), Some("tt0133093"));
        assert_eq!(p6.embedded_tmdb_id, Some(603));
    }

    #[test]
    fn multi_level_folder_fusion_skips_wrappers_and_rescues_opaque_files() {
        let p1 = parse_path_smart(
            &VfsPath::parse("网盘/电影/流浪地球2 (2023)/4K HDR/movie.mkv").unwrap(),
            None,
        );
        assert_eq!(p1.kind, MediaKind::Movie);
        assert_eq!(p1.title, "流浪地球2");
        assert_eq!(p1.year, Some(2023));

        let p2 = parse_path_smart(
            &VfsPath::parse("剧集/繁花 (2023)/Season 1/4K HDR/01.mkv").unwrap(),
            None,
        );
        assert_eq!(p2.kind, MediaKind::Episode);
        assert_eq!(p2.title, "繁花");
        assert_eq!(p2.year, Some(2023));
        assert_eq!(p2.season, Some(1));
        assert_eq!(p2.episode, Some(1));

        let p3 = parse_disc_dir_smart(&VfsPath::parse("电影/星际穿越 (2014)/Disc 1").unwrap());
        assert_eq!(p3.kind, MediaKind::Movie);
        assert_eq!(p3.title, "星际穿越");
        assert_eq!(p3.year, Some(2014));

        // 哈希乱码文件名回退到父目录
        let p4 = parse_path_smart(
            &VfsPath::parse("电影/奥本海默 (2023)/a1b2c3d4e5f6.mkv").unwrap(),
            None,
        );
        assert_eq!(p4.kind, MediaKind::Movie);
        assert_eq!(p4.title, "奥本海默");
        assert_eq!(p4.year, Some(2023));
    }

    #[test]
    fn dir_sibling_hint_detects_bare_series_directories() {
        let hint = analyze_dir_siblings(&["01.mkv", "02.mkv", "03.mkv"]);
        assert!(hint.looks_like_series);
        assert_eq!(hint.video_count, 3);

        let movie_hint = analyze_dir_siblings(&["Inception.2010.mkv", "Interstellar.2014.mkv"]);
        assert!(!movie_hint.looks_like_series);
    }

    #[test]
    fn chinese_number_parser_covers_one_to_hundreds() {
        assert_eq!(parse_chinese_number("一"), Some(1));
        assert_eq!(parse_chinese_number("两"), Some(2));
        assert_eq!(parse_chinese_number("十"), Some(10));
        assert_eq!(parse_chinese_number("十二"), Some(12));
        assert_eq!(parse_chinese_number("二十"), Some(20));
        assert_eq!(parse_chinese_number("二十五"), Some(25));
        assert_eq!(parse_chinese_number("一百零五"), Some(105));
    }
}
