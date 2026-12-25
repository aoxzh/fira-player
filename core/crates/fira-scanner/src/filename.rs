// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 智能电影 / 剧集 / 中文番剧字幕组文件名解析器（LIB-03）。
//!
//! 实际解析管线由 [`crate::smart_parser`] 驱动，本模块保留兼容的公开结构与入口函数。

use fira_types::{HdrFormat, MediaKind};
use serde::{Deserialize, Serialize};

/// 文件名解析结果。
///
/// 新增字段全部使用 `#[serde(default)]`，确保 `.fira/index` 旧版 CBOR v1 分片无缝反序列化。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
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
    /// 双语片名拆分出的第二标题（通常为英文/原名，无 NFO 时写入 `original_title`）。
    #[serde(default)]
    pub secondary_title: Option<String>,
    /// 多级祖先目录融合出的干净片名提示（供二次回退刮削使用）。
    #[serde(default)]
    pub folder_title_hint: Option<String>,
    /// 分部 / Cour 提示（如 `Part.2` / `Cour 2` / `下篇`）。
    #[serde(default)]
    pub part_hint: Option<u32>,
    /// 是否包含 `最终季` / `Final Season` 标记。
    #[serde(default)]
    pub is_final_season: bool,
    /// 文件名或父目录中嵌入的 TMDB ID（如 `{tmdb-27205}` / `[tmdbid=27205]`）。
    #[serde(default)]
    pub embedded_tmdb_id: Option<i64>,
    /// 文件名或父目录中嵌入的 IMDb ID（如 `[tt1375666]`）。
    #[serde(default)]
    pub embedded_imdb_id: Option<String>,
    /// 文件名或父目录中嵌入的 Bangumi ID（如 `{bgm-400602}`）。
    #[serde(default)]
    pub embedded_bangumi_id: Option<i64>,
    /// 文件名或父目录中嵌入的 TVDB ID（如 `{tvdb-81189}`）。
    #[serde(default)]
    pub embedded_tvdb_id: Option<i64>,
    /// 解析质量启发式置信度（`0.0..=1.0`，供 Match Workbench 排序与展示）。
    #[serde(default)]
    pub parse_confidence: f32,
    /// Jellyfin / 动漫特典分类（如 `trailer` / `behind_the_scenes` / `deleted_scene` / `featurette` /
    /// `interview` / `scene` / `short` / `ncop_nced` / `menu` / `bonus` / `special`）。
    #[serde(default)]
    pub extra_kind: Option<String>,
    /// 特典所属父影片 / 剧集的规范化相对目录路径（已向上跳过 `Extras`/`特典`/`Season 1` 等子目录）。
    #[serde(default)]
    pub extra_parent_dir: Option<String>,
    /// 特典所属父影片 / 剧集的清洗后片名（用于同源目录或标题关联）。
    #[serde(default)]
    pub extra_parent_title: Option<String>,
}

impl ParsedFilename {
    /// 是否为识别出的 Jellyfin / 动漫特典附加视频。
    pub fn is_extra(&self) -> bool {
        self.extra_kind.is_some()
    }
}

impl Default for ParsedFilename {
    fn default() -> Self {
        Self {
            title: String::new(),
            kind: MediaKind::Movie,
            year: None,
            season: None,
            episode: None,
            resolution: None,
            hdr: HdrFormat::Sdr,
            video_codec: None,
            release_group: None,
            secondary_title: None,
            folder_title_hint: None,
            part_hint: None,
            is_final_season: false,
            embedded_tmdb_id: None,
            embedded_imdb_id: None,
            embedded_bangumi_id: None,
            embedded_tvdb_id: None,
            parse_confidence: 0.0,
            extra_kind: None,
            extra_parent_dir: None,
            extra_parent_title: None,
        }
    }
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
    let ancestors: Vec<&str> = parent_dir.into_iter().collect();
    crate::smart_parser::parse_filename_with_ancestors(file_name, &ancestors, season_hint, None)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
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

    #[test]
    fn legacy_cbor_parsed_filename_deserializes_with_defaults() {
        #[derive(Serialize)]
        struct LegacyParsedFilename {
            title: String,
            kind: MediaKind,
            year: Option<i32>,
            season: Option<u32>,
            episode: Option<u32>,
            resolution: Option<String>,
            hdr: HdrFormat,
            video_codec: Option<String>,
            release_group: Option<String>,
        }
        let legacy = LegacyParsedFilename {
            title: "Inception".into(),
            kind: MediaKind::Movie,
            year: Some(2010),
            season: None,
            episode: None,
            resolution: Some("4K".into()),
            hdr: HdrFormat::Hdr10,
            video_codec: Some("hevc".into()),
            release_group: None,
        };
        let mut buf = Vec::new();
        ciborium::ser::into_writer(&legacy, &mut buf).expect("encode legacy");
        let decoded: ParsedFilename =
            ciborium::de::from_reader(buf.as_slice()).expect("decode into new ParsedFilename");
        assert_eq!(decoded.title, "Inception");
        assert_eq!(decoded.year, Some(2010));
        assert_eq!(decoded.secondary_title, None);
        assert_eq!(decoded.embedded_tmdb_id, None);
        assert!(!decoded.is_final_season);
    }
}
