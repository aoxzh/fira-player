// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 演职员关联（LIB-08）、类型标签与多维影视筛选查询（LIB-06）。

use crate::db::{DbResultExt, Library};
use crate::normalize::norm_key;
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use fira_types::{now_ms, FiraError, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::types::Value;
use rusqlite::{params, Connection, OptionalExtension, Row, Transaction};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};

/// 演职员职别枚举（与前端 `PersonRole` 及 PRD 5.3 对齐）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CreditRole {
    /// 演员。
    Actor,
    /// 导演。
    Director,
    /// 编剧。
    Writer,
    /// 制片人。
    Producer,
    /// 制作公司 / 工作室。
    Studio,
    /// 其他主创。
    Crew,
}

impl CreditRole {
    /// 稳定数据库存储字符串。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Actor => "actor",
            Self::Director => "director",
            Self::Writer => "writer",
            Self::Producer => "producer",
            Self::Studio => "studio",
            Self::Crew => "crew",
        }
    }

    /// 从字符串解析职别（不区分大小写）。
    pub fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "actor" | "cast" => Self::Actor,
            "director" => Self::Director,
            "writer" | "screenplay" | "author" => Self::Writer,
            "producer" => Self::Producer,
            "studio" | "company" => Self::Studio,
            _ => Self::Crew,
        }
    }
}

/// 写入单条演职员关联时的输入载荷。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreditInput {
    /// 演职员姓名。
    pub name: String,
    /// 原名（可选）。
    pub original_name: Option<String>,
    /// TMDB 人物 ID（可选，优先用于去重归并）。
    pub tmdb_id: Option<i64>,
    /// 人物简介（可选）。
    pub biography: Option<String>,
    /// 本地或远端头像路径（可选）。
    pub profile_image_path: Option<String>,
    /// 职别。
    pub role: CreditRole,
    /// 饰演角色名（仅演员常见）。
    pub character_name: Option<String>,
    /// 排序位置（0 起，越小越靠前）。
    pub position: u32,
}

/// 单部影片关联的演职员记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ItemCredit {
    /// 人物主键 ID。
    pub person_id: i64,
    /// 演职员姓名。
    pub name: String,
    /// 原名（可选）。
    pub original_name: Option<String>,
    /// TMDB 人物 ID（可选）。
    pub tmdb_id: Option<i64>,
    /// 头像路径（可选）。
    pub profile_image_path: Option<String>,
    /// 职别。
    pub role: CreditRole,
    /// 饰演角色名（可选）。
    pub character_name: Option<String>,
    /// 排序位置。
    pub position: u32,
}

/// 演职员详情页中的单条关联本地作品记录。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PersonCreditItem {
    /// 本地影视条目摘要。
    pub item: MediaItemSummary,
    /// 该演职员在本作品中的职别。
    pub role: CreditRole,
    /// 饰演角色名（可选）。
    pub character_name: Option<String>,
}

/// 演职员完整详情（供 `PersonDetailPage` 直接消费）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PersonDetail {
    /// 人物主键 ID。
    pub id: i64,
    /// 姓名。
    pub name: String,
    /// 原名（可选）。
    pub original_name: Option<String>,
    /// TMDB 人物 ID（可选）。
    pub tmdb_id: Option<i64>,
    /// 人物简介（可选）。
    pub biography: Option<String>,
    /// 头像路径（可选）。
    pub profile_image_path: Option<String>,
    /// 去重后的主要职别列表。
    pub roles: Vec<CreditRole>,
    /// 本地片库内全部参演/主创电影与剧集（按年份倒序、标题升序）。
    pub credits: Vec<PersonCreditItem>,
}

/// 多演职员检索命中条目（供全局搜索人物区块直接消费）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PersonSearchItem {
    /// 人物主键 ID。
    pub id: i64,
    /// 姓名。
    pub name: String,
    /// 原名（可选）。
    pub original_name: Option<String>,
    /// TMDB 人物 ID（可选）。
    pub tmdb_id: Option<i64>,
    /// 头像路径（可选）。
    pub profile_image_path: Option<String>,
    /// 去重且按主次排序的职别列表。
    pub roles: Vec<CreditRole>,
    /// 主要职别（排序首位，可选）。
    pub primary_role: Option<CreditRole>,
    /// 当前档案可见的关联影视作品数（仅顶层电影/剧集/其他且非 NSFW）。
    pub media_count: u32,
}

/// 资料库类型标签及其关联影片数量。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct GenreCount {
    /// 类型主键 ID。
    pub id: i64,
    /// 显示名称。
    pub name: String,
    /// 关联的顶层影视条目数。
    pub item_count: u64,
}

/// 资料库浏览分类过滤（支持独立番剧视图）。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibraryKindFilter {
    /// 全部顶层条目（电影、剧集、其他）。
    #[default]
    All,
    /// 仅电影。
    Movie,
    /// 仅剧集。
    Series,
    /// 独立番剧分类（命中 Bangumi ID 或动画/番剧类型标签）。
    Anime,
    /// 其他独立视频。
    Other,
}

/// 观看状态筛选条件。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WatchedStateFilter {
    /// 全部状态。
    #[default]
    All,
    /// 未看（无进度且未标已看）。
    Unwatched,
    /// 观看中（有进度且未标已看）。
    InProgress,
    /// 已看完。
    Watched,
}

/// 资料库筛选排序方式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibrarySortBy {
    /// 最近添加优先。
    #[default]
    AddedDesc,
    /// 最早添加优先。
    AddedAsc,
    /// 标题升序（按 `sort_title`）。
    TitleAsc,
    /// 标题降序。
    TitleDesc,
    /// 年份降序。
    YearDesc,
    /// 年份升序。
    YearAsc,
    /// 评分降序。
    RatingDesc,
    /// 评分升序（未评分项排在末尾）。
    RatingAsc,
}

/// 多维资料库筛选条件（PRD `LIB-06`）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LibraryFilter {
    /// 分类（全部 / 电影 / 剧集 / 番剧 / 其他）。
    #[serde(default)]
    pub kind: LibraryKindFilter,
    /// 按类型名称筛选（忽略大小写与简繁规范化）。
    #[serde(default)]
    pub genre: Option<String>,
    /// 最小年份（含）。
    #[serde(default)]
    pub year_min: Option<i32>,
    /// 最大年份（含）。
    #[serde(default)]
    pub year_max: Option<i32>,
    /// 仅显示 HDR / 杜比视界影片。
    #[serde(default)]
    pub hdr_only: bool,
    /// 最低分辨率高度（如 `2160` 表示 4K、`1080` 表示 1080p、`720` 表示 720p）。
    #[serde(default)]
    pub min_resolution_height: Option<u32>,
    /// 视频编码筛选（如 `"hevc"`, `"av1"`, `"h264"`, `"vp9"`；为空表示不限）。
    #[serde(default)]
    pub video_codecs: Vec<String>,
    /// 分辨率档位筛选（如 `"4k"`, `"1080p"`, `"720p"`, `"sd"`；为空表示不限）。
    #[serde(default)]
    pub resolutions: Vec<String>,
    /// 动态范围档位筛选（如 `"dv"`, `"hdr10plus"`, `"hdr10"`, `"hlg"`, `"sdr"`；为空表示不限）。
    #[serde(default)]
    pub dynamic_ranges: Vec<String>,
    /// 最低评分筛选（含）。
    #[serde(default)]
    pub min_rating: Option<f32>,
    /// 观看状态过滤。
    #[serde(default)]
    pub watched_state: WatchedStateFilter,
    /// 仅收藏影片。
    #[serde(default)]
    pub favorites_only: bool,
    /// 可选元数据识别状态筛选：`all` / `unmatched` / `online_matched` / `nfo_matched` / `locked`。
    #[serde(default)]
    pub recognition_status: Option<String>,
    /// 排序方式。
    #[serde(default)]
    pub sort_by: LibrarySortBy,
    /// 分页条数上限（0 表示使用默认 120）。
    #[serde(default = "default_filter_limit")]
    pub limit: u32,
    /// 分页偏移量。
    #[serde(default)]
    pub offset: u32,
}

fn default_filter_limit() -> u32 {
    120
}

impl Default for LibraryFilter {
    fn default() -> Self {
        Self {
            kind: LibraryKindFilter::All,
            genre: None,
            year_min: None,
            year_max: None,
            hdr_only: false,
            min_resolution_height: None,
            video_codecs: Vec::new(),
            resolutions: Vec::new(),
            dynamic_ranges: Vec::new(),
            min_rating: None,
            watched_state: WatchedStateFilter::All,
            favorites_only: false,
            recognition_status: None,
            sort_by: LibrarySortBy::AddedDesc,
            limit: default_filter_limit(),
            offset: 0,
        }
    }
}

/// 统一的 SQL 排序子句（带确定性 `mi.id` 打破平局，用于标准资料库与自定义媒体库，在 `LIMIT`/`OFFSET` 之前生效）。
pub(crate) fn library_sort_order_clause(sort_by: LibrarySortBy) -> &'static str {
    match sort_by {
        LibrarySortBy::AddedDesc => " ORDER BY mi.added_at DESC, mi.sort_title ASC, mi.id DESC",
        LibrarySortBy::AddedAsc => " ORDER BY mi.added_at ASC, mi.id ASC",
        LibrarySortBy::TitleAsc => " ORDER BY mi.sort_title ASC, mi.id ASC",
        LibrarySortBy::TitleDesc => " ORDER BY mi.sort_title DESC, mi.id DESC",
        LibrarySortBy::YearDesc => {
            " ORDER BY COALESCE(mi.year, 0) DESC, mi.sort_title ASC, mi.id DESC"
        }
        LibrarySortBy::YearAsc => {
            " ORDER BY COALESCE(mi.year, 9999) ASC, mi.sort_title ASC, mi.id ASC"
        }
        LibrarySortBy::RatingDesc => {
            " ORDER BY COALESCE(mi.rating, 0.0) DESC, mi.sort_title ASC, mi.id DESC"
        }
        LibrarySortBy::RatingAsc => {
            " ORDER BY CASE WHEN mi.rating IS NULL THEN 1 ELSE 0 END ASC, mi.rating ASC, mi.sort_title ASC, mi.id ASC"
        }
    }
}

fn video_codec_sql_patterns(raw: &str) -> Vec<String> {
    let norm = raw.trim().to_ascii_lowercase();
    match norm.as_str() {
        "hevc" | "h265" | "h.265" | "x265" | "hvc1" | "hev1" => vec![
            "%hevc%".into(),
            "%h265%".into(),
            "%h.265%".into(),
            "%x265%".into(),
            "%hvc1%".into(),
            "%hev1%".into(),
        ],
        "av1" | "av01" => vec!["%av1%".into(), "%av01%".into()],
        "h264" | "h.264" | "avc" | "x264" => vec![
            "%h264%".into(),
            "%h.264%".into(),
            "%avc%".into(),
            "%x264%".into(),
        ],
        "vp9" | "vp09" => vec!["%vp9%".into(), "%vp09%".into()],
        "" => Vec::new(),
        other => vec![format!("%{other}%")],
    }
}

fn append_codec_column_match(
    sql: &mut String,
    values: &mut Vec<Value>,
    col_expr: &str,
    patterns: &[String],
) {
    sql.push('(');
    for (idx, pat) in patterns.iter().enumerate() {
        if idx > 0 {
            sql.push_str(" OR ");
        }
        values.push(Value::Text(pat.clone()));
        sql.push_str(&format!(
            "LOWER(COALESCE({col_expr}, '')) LIKE ?{}",
            values.len()
        ));
    }
    sql.push(')');
}

/// 将可下推的扩展筛选条件（视频编码、分辨率档位、动态范围档位、最低评分）拼接到 SQL `WHERE` 中，
/// 确保筛选在 `ORDER BY` 与 `LIMIT`/`OFFSET` 分页之前执行。
pub(crate) fn append_extended_library_filters_sql(
    sql: &mut String,
    values: &mut Vec<Value>,
    filter: &LibraryFilter,
) {
    // 1. Video codecs (OR across selected codecs)
    let mut codec_patterns: Vec<String> = Vec::new();
    for c in &filter.video_codecs {
        for pat in video_codec_sql_patterns(c) {
            if !codec_patterns.contains(&pat) {
                codec_patterns.push(pat);
            }
        }
    }
    if !codec_patterns.is_empty() {
        sql.push_str(" AND (");
        append_codec_column_match(sql, values, "mi.video_codec", &codec_patterns);
        sql.push_str(
            " OR EXISTS (
                SELECT 1 FROM media_item_file mif
                INNER JOIN media_file mf ON mf.id = mif.file_id
                WHERE mif.item_id = mi.id AND ",
        );
        append_codec_column_match(sql, values, "mf.video_codec", &codec_patterns);
        sql.push_str(
            ") OR EXISTS (
                SELECT 1 FROM media_item ep
                INNER JOIN media_item_file mif ON mif.item_id = ep.id
                INNER JOIN media_file mf ON mf.id = mif.file_id
                WHERE ep.parent_id = mi.id AND ",
        );
        append_codec_column_match(sql, values, "mf.video_codec", &codec_patterns);
        sql.push_str("))");
    }

    // 2. Resolution tiers (OR across selected tiers: "4k", "1080p", "720p", "sd")
    let res_tiers: Vec<String> = filter
        .resolutions
        .iter()
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| matches!(s.as_str(), "4k" | "1080p" | "720p" | "sd"))
        .collect();
    if !res_tiers.is_empty() {
        sql.push_str(" AND (");
        for (idx, tier) in res_tiers.iter().enumerate() {
            if idx > 0 {
                sql.push_str(" OR ");
            }
            let clause = match tier.as_str() {
                "4k" => "(LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%4k%'
                          OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%2160%'
                          OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%uhd%'
                          OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%8k%'
                          OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%4320%'
                          OR (TRIM(COALESCE(mi.resolution_badge, '')) = '' AND (
                              EXISTS (SELECT 1 FROM media_item_file mif INNER JOIN media_file mf ON mf.id = mif.file_id WHERE mif.item_id = mi.id AND (COALESCE(mf.height, 0) >= 2160 OR COALESCE(mf.width, 0) >= 3840))
                              OR EXISTS (SELECT 1 FROM media_item ep INNER JOIN media_item_file mif ON mif.item_id = ep.id INNER JOIN media_file mf ON mf.id = mif.file_id WHERE ep.parent_id = mi.id AND (COALESCE(mf.height, 0) >= 2160 OR COALESCE(mf.width, 0) >= 3840))
                          )))",
                "1080p" => "(LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%1080%'
                             OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%fhd%'
                             OR (TRIM(COALESCE(mi.resolution_badge, '')) = '' AND (
                                 EXISTS (SELECT 1 FROM media_item_file mif INNER JOIN media_file mf ON mf.id = mif.file_id WHERE mif.item_id = mi.id AND COALESCE(mf.height, 0) >= 1080 AND COALESCE(mf.height, 0) < 2160)
                                 OR EXISTS (SELECT 1 FROM media_item ep INNER JOIN media_item_file mif ON mif.item_id = ep.id INNER JOIN media_file mf ON mf.id = mif.file_id WHERE ep.parent_id = mi.id AND COALESCE(mf.height, 0) >= 1080 AND COALESCE(mf.height, 0) < 2160)
                             )))",
                "720p" => "(LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%720%'
                            OR LOWER(TRIM(COALESCE(mi.resolution_badge, ''))) = 'hd'
                            OR (TRIM(COALESCE(mi.resolution_badge, '')) = '' AND (
                                EXISTS (SELECT 1 FROM media_item_file mif INNER JOIN media_file mf ON mf.id = mif.file_id WHERE mif.item_id = mi.id AND COALESCE(mf.height, 0) >= 720 AND COALESCE(mf.height, 0) < 1080)
                                OR EXISTS (SELECT 1 FROM media_item ep INNER JOIN media_item_file mif ON mif.item_id = ep.id INNER JOIN media_file mf ON mf.id = mif.file_id WHERE ep.parent_id = mi.id AND COALESCE(mf.height, 0) >= 720 AND COALESCE(mf.height, 0) < 1080)
                            )))",
                _ => "(LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%480%'
                       OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%576%'
                       OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%360%'
                       OR LOWER(COALESCE(mi.resolution_badge, '')) LIKE '%dvd%'
                       OR LOWER(TRIM(COALESCE(mi.resolution_badge, ''))) = 'sd'
                       OR (TRIM(COALESCE(mi.resolution_badge, '')) = '' AND (
                           EXISTS (SELECT 1 FROM media_item_file mif INNER JOIN media_file mf ON mf.id = mif.file_id WHERE mif.item_id = mi.id AND COALESCE(mf.height, 0) > 0 AND COALESCE(mf.height, 0) < 720)
                           OR EXISTS (SELECT 1 FROM media_item ep INNER JOIN media_item_file mif ON mif.item_id = ep.id INNER JOIN media_file mf ON mf.id = mif.file_id WHERE ep.parent_id = mi.id AND COALESCE(mf.height, 0) > 0 AND COALESCE(mf.height, 0) < 720)
                       )))",
            };
            sql.push_str(clause);
        }
        sql.push(')');
    }

    // 3. Dynamic ranges (OR across selected tiers: "dv", "hdr10plus", "hdr10", "hlg", "sdr")
    let dr_tiers: Vec<String> = filter
        .dynamic_ranges
        .iter()
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| matches!(s.as_str(), "dv" | "hdr10plus" | "hdr10" | "hlg" | "sdr"))
        .collect();
    if !dr_tiers.is_empty() {
        sql.push_str(" AND (");
        for (idx, dr) in dr_tiers.iter().enumerate() {
            if idx > 0 {
                sql.push_str(" OR ");
            }
            let clause = match dr.as_str() {
                "dv" => {
                    "(LOWER(TRIM(COALESCE(mi.hdr_badge, ''))) = 'dv'
                          OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dolby%'
                          OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dovi%'
                          OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dv/%')"
                }
                "hdr10plus" => {
                    "(LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10+%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10plus%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10 plus%')"
                }
                "hlg" => "(LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hlg%')",
                "hdr10" => {
                    "(LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr%'
                             AND NOT (
                                 LOWER(TRIM(COALESCE(mi.hdr_badge, ''))) = 'dv'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dolby%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dovi%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%dv/%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10+%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10plus%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hdr10 plus%'
                                 OR LOWER(COALESCE(mi.hdr_badge, '')) LIKE '%hlg%'
                             ))"
                }
                _ => {
                    "(TRIM(COALESCE(mi.hdr_badge, '')) = ''
                       OR LOWER(TRIM(COALESCE(mi.hdr_badge, ''))) = 'sdr'
                       OR (
                           LOWER(TRIM(COALESCE(mi.hdr_badge, ''))) != 'dv'
                           AND LOWER(COALESCE(mi.hdr_badge, '')) NOT LIKE '%dolby%'
                           AND LOWER(COALESCE(mi.hdr_badge, '')) NOT LIKE '%dovi%'
                           AND LOWER(COALESCE(mi.hdr_badge, '')) NOT LIKE '%dv/%'
                           AND LOWER(COALESCE(mi.hdr_badge, '')) NOT LIKE '%hlg%'
                           AND LOWER(COALESCE(mi.hdr_badge, '')) NOT LIKE '%hdr%'
                       ))"
                }
            };
            sql.push_str(clause);
        }
        sql.push(')');
    }

    // 4. Minimum rating
    if let Some(min_rating) = filter.min_rating {
        values.push(Value::Real(f64::from(min_rating)));
        sql.push_str(&format!(
            " AND mi.rating IS NOT NULL AND mi.rating >= ?{}",
            values.len()
        ));
    }

    // 5. Recognition status (zero SQL added when None / "" / "all" to preserve Migration 17 fast-path)
    if let Some(raw_status) = filter.recognition_status.as_deref() {
        let status = raw_status.trim().to_ascii_lowercase();
        let ov = "CASE WHEN json_valid(mi.overlay_json) THEN mi.overlay_json ELSE '{}' END";
        let has_nfo_sql = format!(
            "(COALESCE(json_extract({ov}, '$.local_nfo'), 0) = 1 \
              OR COALESCE(json_extract({ov}, '$.has_local_nfo'), 0) = 1 \
              OR LOWER(COALESCE(json_extract({ov}, '$.source'), '')) = 'nfo' \
              OR COALESCE(json_extract({ov}, '$.nfo_fingerprint'), '') != '')"
        );
        match status.as_str() {
            "" | "all" => {}
            "unmatched" => {
                sql.push_str(&format!(
                    " AND (LOWER(COALESCE(json_extract({ov}, '$.recognition_status'), '')) = 'unmatched' \
                       OR (mi.uid LIKE 'h:%' \
                           AND COALESCE(json_extract({ov}, '$.recognition_status'), '') = '' \
                           AND NOT {has_nfo_sql}))"
                ));
            }
            "nfo_matched" => {
                sql.push_str(&format!(
                    " AND (LOWER(COALESCE(json_extract({ov}, '$.recognition_status'), '')) = 'nfo_matched' \
                       OR (COALESCE(json_extract({ov}, '$.recognition_status'), '') = '' \
                           AND {has_nfo_sql}))"
                ));
            }
            "online_matched" => {
                sql.push_str(&format!(
                    " AND (LOWER(COALESCE(json_extract({ov}, '$.recognition_status'), '')) = 'online_matched' \
                       OR (COALESCE(json_extract({ov}, '$.recognition_status'), '') = '' \
                           AND NOT {has_nfo_sql} \
                           AND (mi.uid LIKE 'tmdb:%' OR mi.uid LIKE 'imdb:%' OR mi.uid LIKE 'bangumi:%' \
                                OR mi.uid LIKE 'tvdb:%' OR mi.uid LIKE 'anilist:%' OR mi.uid LIKE 'itunes:%' \
                                OR mi.uid LIKE 'tvmaze:%')))"
                ));
            }
            "locked" => {
                sql.push_str(&format!(
                    " AND (COALESCE(json_extract({ov}, '$.lock_data'), 0) = 1 \
                       OR COALESCE(json_extract({ov}, '$.lockdata'), 0) = 1)"
                ));
            }
            _ => {}
        }
    }
}

pub(crate) const ANIME_GENRE_KEYS: &[&str] = &[
    "animation",
    "anime",
    "动画",
    "動畫",
    "番剧",
    "番劇",
    "动漫",
    "動漫",
    "アニメ",
];

pub(crate) fn map_summary_row(r: &Row<'_>) -> rusqlite::Result<MediaItemSummary> {
    let kind_str: String = r.get(2)?;
    Ok(MediaItemSummary {
        id: MediaItemId(r.get(0)?),
        uid: MediaUid(r.get(1)?),
        kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
        parent_id: r.get::<_, Option<i64>>(3)?.map(MediaItemId),
        season_no: r.get::<_, Option<i64>>(4)?.map(|v| v.max(0) as u32),
        episode_no: r.get::<_, Option<i64>>(5)?.map(|v| v.max(0) as u32),
        title: r.get(6)?,
        original_title: r.get(7)?,
        year: r.get(8)?,
        overview: r.get(9)?,
        rating: r.get::<_, Option<f64>>(10)?.map(|v| v as f32),
        duration_ms: r.get::<_, i64>(11)?.max(0) as u64,
        poster_path: r.get(12)?,
        backdrop_path: r.get(13)?,
        resolution_badge: r.get(14)?,
        hdr_badge: r.get(15)?,
        video_codec: r.get(16)?,
        position_ms: r.get::<_, i64>(17)?.max(0) as u64,
        is_watched: r.get::<_, i32>(18)? != 0,
        is_favorite: r.get::<_, i32>(19)? != 0,
        child_count: r.get::<_, i64>(20)?.max(0) as u32,
    })
}

fn upsert_person_tx(tx: &Transaction<'_>, input: &CreditInput, now: i64) -> Result<i64> {
    let name = input.name.trim();
    let norm = norm_key(name);
    let orig = input
        .original_name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let bio = input
        .biography
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let profile = input
        .profile_image_path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let existing: Option<i64> = if let Some(tid) = input.tmdb_id {
        tx.query_row(
            "SELECT id FROM person WHERE tmdb_id = ?1",
            params![tid],
            |r| r.get(0),
        )
        .optional()
        .db()?
        .or(tx
            .query_row(
                "SELECT id FROM person WHERE norm_name = ?1 ORDER BY id ASC LIMIT 1",
                params![norm],
                |r| r.get(0),
            )
            .optional()
            .db()?)
    } else {
        tx.query_row(
            "SELECT id FROM person WHERE norm_name = ?1 ORDER BY id ASC LIMIT 1",
            params![norm],
            |r| r.get(0),
        )
        .optional()
        .db()?
    };

    if let Some(person_id) = existing {
        tx.execute(
            "UPDATE person SET
                name = ?1,
                original_name = COALESCE(?2, original_name),
                norm_name = ?3,
                tmdb_id = COALESCE(?4, tmdb_id),
                biography = COALESCE(?5, biography),
                profile_image_path = COALESCE(?6, profile_image_path),
                updated_at = ?7
             WHERE id = ?8",
            params![
                name,
                orig,
                norm,
                input.tmdb_id,
                bio,
                profile,
                now,
                person_id
            ],
        )
        .db()?;
        Ok(person_id)
    } else {
        tx.execute(
            "INSERT INTO person (name, original_name, norm_name, tmdb_id, biography, profile_image_path, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![name, orig, norm, input.tmdb_id, bio, profile, now],
        )
        .db()?;
        Ok(tx.last_insert_rowid())
    }
}

pub(crate) fn upsert_item_credits_tx(
    tx: &Transaction<'_>,
    item_id: i64,
    credits: &[CreditInput],
    now: i64,
) -> Result<()> {
    tx.execute(
        "DELETE FROM media_credit WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;

    for credit in credits {
        if credit.name.trim().is_empty() {
            continue;
        }
        let person_id = upsert_person_tx(tx, credit, now)?;
        let character = credit
            .character_name
            .as_deref()
            .map(str::trim)
            .unwrap_or_default();
        tx.execute(
            "INSERT INTO media_credit (item_id, person_id, role, character_name, position)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(item_id, person_id, role, character_name) DO UPDATE SET
                position = MIN(media_credit.position, excluded.position)",
            params![
                item_id,
                person_id,
                credit.role.as_str(),
                character,
                i64::from(credit.position),
            ],
        )
        .db()?;
    }
    Ok(())
}

pub(crate) fn upsert_item_genres_tx(
    tx: &Transaction<'_>,
    item_id: i64,
    genres: &[String],
) -> Result<Vec<String>> {
    tx.execute(
        "DELETE FROM media_genre WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;

    let mut seen = HashSet::new();
    let mut saved = Vec::new();
    for raw in genres {
        let name = raw.trim();
        if name.is_empty() {
            continue;
        }
        let norm = norm_key(name);
        if norm.is_empty() || !seen.insert(norm.clone()) {
            continue;
        }

        let genre_id: i64 = match tx
            .query_row(
                "SELECT id FROM genre WHERE norm_name = ?1",
                params![norm],
                |r| r.get(0),
            )
            .optional()
            .db()?
        {
            Some(id) => id,
            None => {
                tx.execute(
                    "INSERT INTO genre (name, norm_name) VALUES (?1, ?2)",
                    params![name, norm],
                )
                .db()?;
                tx.last_insert_rowid()
            }
        };

        tx.execute(
            "INSERT OR IGNORE INTO media_genre (item_id, genre_id) VALUES (?1, ?2)",
            params![item_id, genre_id],
        )
        .db()?;
        saved.push(name.to_string());
    }
    Ok(saved)
}

fn escape_sql_like(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '\\' | '%' | '_' => {
                out.push('\\');
                out.push(ch);
            }
            _ => out.push(ch),
        }
    }
    out
}

fn credit_role_rank(role: CreditRole) -> u8 {
    match role {
        CreditRole::Director => 0,
        CreditRole::Actor => 1,
        CreditRole::Writer => 2,
        CreditRole::Producer => 3,
        CreditRole::Studio => 4,
        CreditRole::Crew => 5,
    }
}

fn parse_sorted_roles(csv: Option<&str>) -> Vec<CreditRole> {
    let Some(raw) = csv else {
        return Vec::new();
    };
    let mut seen = HashSet::new();
    let mut roles = Vec::new();
    for part in raw.split(',') {
        let trimmed = part.trim();
        if trimmed.is_empty() {
            continue;
        }
        let role = CreditRole::parse(trimmed);
        if seen.insert(role) {
            roles.push(role);
        }
    }
    roles.sort_by_key(|r| credit_role_rank(*r));
    roles
}

fn query_item_credits(conn: &Connection, item_id: i64) -> Result<Vec<ItemCredit>> {
    let mut stmt = conn
        .prepare(
            "SELECT p.id, p.name, p.original_name, p.tmdb_id, p.profile_image_path,
                    mc.role, mc.character_name, mc.position
             FROM media_credit mc
             INNER JOIN person p ON p.id = mc.person_id
             WHERE mc.item_id = ?1
             ORDER BY mc.position ASC, mc.id ASC",
        )
        .db()?;
    let rows = stmt
        .query_map(params![item_id], |r| {
            let role_raw: String = r.get(5)?;
            let char_raw: String = r.get(6)?;
            Ok(ItemCredit {
                person_id: r.get(0)?,
                name: r.get(1)?,
                original_name: r.get(2)?,
                tmdb_id: r.get(3)?,
                profile_image_path: r.get(4)?,
                role: CreditRole::parse(&role_raw),
                character_name: (!char_raw.is_empty()).then_some(char_raw),
                position: r.get::<_, i64>(7)?.max(0) as u32,
            })
        })
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row.db()?);
    }
    Ok(out)
}

pub(crate) fn min_width_for_height(min_h: u32) -> u32 {
    if min_h >= 4000 {
        7200
    } else if min_h >= 2000 {
        3600
    } else if min_h >= 1350 {
        2400
    } else if min_h >= 1000 {
        1800
    } else if min_h >= 680 {
        1200
    } else {
        0
    }
}

pub(crate) fn matching_badges_for_height(min_h: u32) -> &'static [&'static str] {
    if min_h >= 4000 {
        &["8K"]
    } else if min_h >= 2000 {
        &["8K", "4K"]
    } else if min_h >= 1350 {
        &["8K", "4K", "2K"]
    } else if min_h >= 1000 {
        &["8K", "4K", "2K", "1080p"]
    } else if min_h >= 680 {
        &["8K", "4K", "2K", "1080p", "720p"]
    } else {
        &["8K", "4K", "2K", "1080p", "720p", "SD"]
    }
}

impl Library {
    /// 替换并保存单部影视条目的演职员清单（自动按 TMDB ID 或规范化姓名去重归并 `person`）。
    pub async fn upsert_item_credits(
        &self,
        item_id: MediaItemId,
        credits: Vec<CreditInput>,
    ) -> Result<Vec<ItemCredit>> {
        self.upsert_item_credits_with_options(item_id, credits, true)
            .await
    }

    /// 保存单部影视条目的演职员清单；当 `overwrite_local == false` 且条目已有演职员记录时绝不删除覆盖。
    pub async fn upsert_item_credits_with_options(
        &self,
        item_id: MediaItemId,
        credits: Vec<CreditInput>,
        overwrite_local: bool,
    ) -> Result<Vec<ItemCredit>> {
        let now = now_ms();
        self.write(move |conn| {
            let exists: Option<i64> = conn
                .query_row(
                    "SELECT id FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            if exists.is_none() {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            }

            let tx = conn.transaction().db()?;
            if !overwrite_local {
                let existing_count: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_credit WHERE item_id = ?1",
                        params![item_id.0],
                        |r| r.get(0),
                    )
                    .db()?;
                if existing_count > 0 {
                    tx.commit().db()?;
                    return query_item_credits(conn, item_id.0);
                }
            }
            upsert_item_credits_tx(&tx, item_id.0, &credits, now)?;
            tx.commit().db()?;
            query_item_credits(conn, item_id.0)
        })
        .await
    }

    /// 查询单部影视条目的演职员列表（按 `position` 升序）。
    pub async fn list_item_credits(&self, item_id: MediaItemId) -> Result<Vec<ItemCredit>> {
        self.read(move |conn| query_item_credits(conn, item_id.0))
            .await
    }

    /// 按姓名查找演职员主键 ID（简繁与大小写规范化匹配）。
    pub async fn find_person_by_name(&self, name: &str) -> Result<Option<i64>> {
        let norm = norm_key(name);
        if norm.is_empty() {
            return Ok(None);
        }
        self.read(move |conn| {
            conn.query_row(
                "SELECT id FROM person WHERE norm_name = ?1 ORDER BY id ASC LIMIT 1",
                params![norm],
                |r| r.get(0),
            )
            .optional()
            .db()
        })
        .await
    }

    /// 按关键字模糊检索多位演职员（简繁 OpenCC 归一、原名匹配、字面转义 `LIKE` 排序并遵守家庭档案门禁）。
    pub async fn search_persons_for_profile(
        &self,
        query: &str,
        limit: usize,
        profile_id: Option<i64>,
    ) -> Result<Vec<PersonSearchItem>> {
        let norm = norm_key(query);
        let raw_lower = query.trim().to_lowercase();
        if norm.is_empty() && raw_lower.is_empty() {
            return Ok(Vec::new());
        }
        let eff_limit = limit.clamp(1, 50);
        let esc_norm = escape_sql_like(&norm);
        let esc_raw = escape_sql_like(&raw_lower);
        let norm_prefix = format!("{esc_norm}%");
        let norm_contains = format!("%{esc_norm}%");
        let raw_contains = format!("%{esc_raw}%");
        let raw_prefix = format!("{esc_raw}%");

        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_filter = profile
                .as_ref()
                .is_some_and(UserProfile::has_item_restrictions);

            if !needs_filter {
                let mut stmt = conn
                    .prepare(
                        "SELECT
                            p.id, p.name, p.original_name, p.tmdb_id, p.profile_image_path,
                            COUNT(DISTINCT mi.id) AS media_count,
                            GROUP_CONCAT(DISTINCT mc.role) AS roles_csv,
                            CASE
                                WHEN p.norm_name = ?1
                                     OR LOWER(COALESCE(p.original_name, '')) = ?1
                                     OR LOWER(COALESCE(p.original_name, '')) = ?6
                                THEN 0
                                WHEN p.norm_name LIKE ?2 ESCAPE '\\'
                                     OR LOWER(COALESCE(p.original_name, '')) LIKE ?2 ESCAPE '\\'
                                     OR LOWER(COALESCE(p.original_name, '')) LIKE ?7 ESCAPE '\\'
                                THEN 1
                                ELSE 2
                            END AS match_rank
                         FROM person p
                         INNER JOIN media_credit mc ON mc.person_id = p.id
                         INNER JOIN media_item mi ON mi.id = mc.item_id
                         WHERE (
                             p.norm_name LIKE ?3 ESCAPE '\\'
                             OR LOWER(p.name) LIKE ?4 ESCAPE '\\'
                             OR LOWER(COALESCE(p.original_name, '')) LIKE ?4 ESCAPE '\\'
                         )
                           AND mi.kind IN ('movie', 'series', 'other')
                           AND mi.parent_id IS NULL
                           AND COALESCE(mi.extra_type, '') = ''
                           AND mi.is_nsfw = 0
                         GROUP BY p.id
                         HAVING media_count > 0
                         ORDER BY
                             match_rank ASC,
                             media_count DESC,
                             CASE WHEN p.profile_image_path IS NOT NULL AND p.profile_image_path != '' THEN 0 ELSE 1 END ASC,
                             p.name COLLATE NOCASE ASC,
                             p.id ASC
                         LIMIT ?5",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(
                        params![
                            norm,
                            norm_prefix,
                            norm_contains,
                            raw_contains,
                            eff_limit as i64,
                            raw_lower,
                            raw_prefix,
                        ],
                        |r| {
                            let roles_csv: Option<String> = r.get(6)?;
                            Ok((
                                r.get::<_, i64>(0)?,
                                r.get::<_, String>(1)?,
                                r.get::<_, Option<String>>(2)?,
                                r.get::<_, Option<i64>>(3)?,
                                r.get::<_, Option<String>>(4)?,
                                r.get::<_, i64>(5)?.max(0) as u32,
                                roles_csv,
                            ))
                        },
                    )
                    .db()?;
                let mut out = Vec::new();
                for row in rows {
                    let (id, name, original_name, tmdb_id, profile_image_path, media_count, csv) =
                        row.db()?;
                    let roles = parse_sorted_roles(csv.as_deref());
                    let primary_role = roles.first().copied();
                    out.push(PersonSearchItem {
                        id,
                        name,
                        original_name,
                        tmdb_id,
                        profile_image_path,
                        roles,
                        primary_role,
                        media_count,
                    });
                }
                return Ok(out);
            }

            let Some(prof) = profile.as_ref() else {
                return Ok(Vec::new());
            };
            let mut stmt = conn
                .prepare(
                    "SELECT
                        p.id, p.name, p.original_name, p.tmdb_id, p.profile_image_path,
                        CASE
                            WHEN p.norm_name = ?1
                                 OR LOWER(COALESCE(p.original_name, '')) = ?1
                                 OR LOWER(COALESCE(p.original_name, '')) = ?5
                            THEN 0
                            WHEN p.norm_name LIKE ?2 ESCAPE '\\'
                                 OR LOWER(COALESCE(p.original_name, '')) LIKE ?2 ESCAPE '\\'
                                 OR LOWER(COALESCE(p.original_name, '')) LIKE ?6 ESCAPE '\\'
                            THEN 1
                            ELSE 2
                        END AS match_rank,
                        mi.id, mi.parent_id, COALESCE(mi.overlay_json, ''), mc.role
                     FROM person p
                     INNER JOIN media_credit mc ON mc.person_id = p.id
                     INNER JOIN media_item mi ON mi.id = mc.item_id
                     WHERE (
                         p.norm_name LIKE ?3 ESCAPE '\\'
                         OR LOWER(p.name) LIKE ?4 ESCAPE '\\'
                         OR LOWER(COALESCE(p.original_name, '')) LIKE ?4 ESCAPE '\\'
                     )
                       AND mi.kind IN ('movie', 'series', 'other')
                       AND mi.parent_id IS NULL
                       AND COALESCE(mi.extra_type, '') = ''
                       AND mi.is_nsfw = 0",
                )
                .db()?;
            let rows = stmt
                .query_map(
                    params![
                        norm,
                        norm_prefix,
                        norm_contains,
                        raw_contains,
                        raw_lower,
                        raw_prefix,
                    ],
                    |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, String>(1)?,
                            r.get::<_, Option<String>>(2)?,
                            r.get::<_, Option<i64>>(3)?,
                            r.get::<_, Option<String>>(4)?,
                            r.get::<_, i32>(5)?,
                            r.get::<_, i64>(6)?,
                            r.get::<_, Option<i64>>(7)?,
                            r.get::<_, String>(8)?,
                            r.get::<_, String>(9)?,
                        ))
                    },
                )
                .db()?;

            struct PersonAgg {
                id: i64,
                name: String,
                original_name: Option<String>,
                tmdb_id: Option<i64>,
                profile_image_path: Option<String>,
                match_rank: i32,
                item_ids: HashSet<i64>,
                roles: HashSet<CreditRole>,
            }
            let mut aggs: BTreeMap<i64, PersonAgg> = BTreeMap::new();
            for row in rows {
                let (
                    pid,
                    name,
                    original_name,
                    tmdb_id,
                    profile_image_path,
                    match_rank,
                    item_id,
                    parent_id,
                    overlay_json,
                    role_raw,
                ) = row.db()?;
                if !item_allowed_for_profile_in_db(conn, prof, item_id, parent_id, &overlay_json)? {
                    continue;
                }
                let entry = aggs.entry(pid).or_insert_with(|| PersonAgg {
                    id: pid,
                    name,
                    original_name,
                    tmdb_id,
                    profile_image_path,
                    match_rank,
                    item_ids: HashSet::new(),
                    roles: HashSet::new(),
                });
                entry.match_rank = entry.match_rank.min(match_rank);
                entry.item_ids.insert(item_id);
                entry.roles.insert(CreditRole::parse(&role_raw));
            }

            let mut ranked: Vec<(i32, u32, u8, String, PersonSearchItem)> = aggs
                .into_values()
                .filter(|a| !a.item_ids.is_empty())
                .map(|a| {
                    let mut roles: Vec<CreditRole> = a.roles.into_iter().collect();
                    roles.sort_by_key(|r| credit_role_rank(*r));
                    let primary_role = roles.first().copied();
                    let has_avatar = if a
                        .profile_image_path
                        .as_deref()
                        .is_some_and(|p| !p.is_empty())
                    {
                        0u8
                    } else {
                        1u8
                    };
                    let media_count = a.item_ids.len() as u32;
                    let sort_name = a.name.to_lowercase();
                    let item = PersonSearchItem {
                        id: a.id,
                        name: a.name,
                        original_name: a.original_name,
                        tmdb_id: a.tmdb_id,
                        profile_image_path: a.profile_image_path,
                        roles,
                        primary_role,
                        media_count,
                    };
                    (a.match_rank, media_count, has_avatar, sort_name, item)
                })
                .collect();

            ranked.sort_by(|a, b| {
                a.0.cmp(&b.0)
                    .then_with(|| b.1.cmp(&a.1))
                    .then_with(|| a.2.cmp(&b.2))
                    .then_with(|| a.3.cmp(&b.3))
                    .then_with(|| a.4.id.cmp(&b.4.id))
            });
            ranked.truncate(eff_limit);
            Ok(ranked.into_iter().map(|(_, _, _, _, item)| item).collect())
        })
        .await
    }

    /// 获取演职员详情及其在本地资料库中参演/主创的全部电影与剧集（LIB-08）。
    pub async fn get_person_detail(&self, person_id: i64) -> Result<PersonDetail> {
        self.get_person_detail_for_profile(person_id, None).await
    }

    /// 按家庭档案获取演职员详情及本地片库作品（强制执行儿童模式/内容分级与分档案进度）。
    pub async fn get_person_detail_for_profile(
        &self,
        person_id: i64,
        profile_id: Option<i64>,
    ) -> Result<PersonDetail> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let (id, name, original_name, tmdb_id, biography, profile_image_path): (
                i64,
                String,
                Option<String>,
                Option<i64>,
                Option<String>,
                Option<String>,
            ) = conn
                .query_row(
                    "SELECT id, name, original_name, tmdb_id, biography, profile_image_path
                     FROM person
                     WHERE id = ?1",
                    params![person_id],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                        ))
                    },
                )
                .optional()
                .db()?
                .ok_or_else(|| FiraError::not_found(format!("person {person_id} not found")))?;

            let mut values: Vec<Value> = Vec::new();
            let (pos_expr, watched_expr, progress_join) =
                credits_progress_exprs(profile.as_ref(), &mut values);
            values.push(Value::Integer(person_id));
            let person_param = values.len();

            let sql = format!(
                "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                        mi.title, mi.original_title, mi.year,
                        CASE WHEN LENGTH(mi.overview) > 240 THEN SUBSTR(mi.overview, 1, 240) ELSE mi.overview END,
                        mi.rating, mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                        mi.hdr_badge, mi.video_codec, {pos_expr}, {watched_expr}, mi.is_favorite,
                        COALESCE(epc.ep_cnt, 0),
                        mc.role, mc.character_name,
                        COALESCE(mi.overlay_json, '')
                 FROM media_credit mc
                 INNER JOIN media_item mi ON mi.id = mc.item_id
                 {progress_join}
                 LEFT JOIN (
                     SELECT parent_id, COUNT(*) AS ep_cnt
                     FROM media_item
                     WHERE kind = 'episode' AND parent_id IS NOT NULL
                     GROUP BY parent_id
                 ) epc ON epc.parent_id = mi.id
                 WHERE mc.person_id = ?{person_param}
                   AND mi.kind IN ('movie', 'series', 'other')
                   AND mi.parent_id IS NULL
                   AND COALESCE(mi.extra_type, '') = ''
                   AND mi.is_nsfw = 0
                 ORDER BY COALESCE(mi.year, 0) DESC, mi.sort_title ASC, mc.position ASC"
            );

            let mut stmt = conn.prepare(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    let item = map_summary_row(r)?;
                    let role_raw: String = r.get(21)?;
                    let char_raw: String = r.get(22)?;
                    let overlay_json: String = r.get(23)?;
                    Ok((
                        PersonCreditItem {
                            item,
                            role: CreditRole::parse(&role_raw),
                            character_name: (!char_raw.is_empty()).then_some(char_raw),
                        },
                        overlay_json,
                    ))
                })
                .db()?;

            let needs_rating_filter = profile.as_ref().is_some_and(UserProfile::has_item_restrictions);
            let mut credits = Vec::new();
            let mut roles = Vec::new();
            let mut seen_roles = HashSet::new();
            for row in rows {
                let (entry, overlay_json) = row.db()?;
                if let Some(ref prof) = profile {
                    if needs_rating_filter
                        && !item_allowed_for_profile_in_db(
                            conn,
                            prof,
                            entry.item.id.0,
                            entry.item.parent_id.map(|p| p.0),
                            &overlay_json,
                        )?
                    {
                        continue;
                    }
                }
                if seen_roles.insert(entry.role) {
                    roles.push(entry.role);
                }
                credits.push(entry);
            }

            Ok(PersonDetail {
                id,
                name,
                original_name,
                tmdb_id,
                biography,
                profile_image_path,
                roles,
                credits,
            })
        })
        .await
    }

    /// 替换并保存单部影视条目的类型标签列表。
    pub async fn upsert_item_genres(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
    ) -> Result<Vec<String>> {
        self.upsert_item_genres_with_options(item_id, genres, true)
            .await
    }

    /// 保存单部影视条目的类型标签列表；当 `overwrite_local == false` 且条目已有类型标签时绝不删除覆盖。
    pub async fn upsert_item_genres_with_options(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
        overwrite_local: bool,
    ) -> Result<Vec<String>> {
        self.write(move |conn| {
            let exists: Option<i64> = conn
                .query_row(
                    "SELECT id FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            if exists.is_none() {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            }

            let tx = conn.transaction().db()?;
            if !overwrite_local {
                let existing_count: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_genre WHERE item_id = ?1",
                        params![item_id.0],
                        |r| r.get(0),
                    )
                    .db()?;
                if existing_count > 0 {
                    let mut stmt = tx
                        .prepare(
                            "SELECT g.name
                             FROM media_genre mg
                             INNER JOIN genre g ON g.id = mg.genre_id
                             WHERE mg.item_id = ?1
                             ORDER BY g.id ASC",
                        )
                        .db()?;
                    let rows = stmt
                        .query_map(params![item_id.0], |r| r.get::<_, String>(0))
                        .db()?;
                    let mut existing = Vec::new();
                    for r in rows {
                        existing.push(r.db()?);
                    }
                    drop(stmt);
                    tx.commit().db()?;
                    return Ok(existing);
                }
            }
            let saved = upsert_item_genres_tx(&tx, item_id.0, &genres)?;
            tx.commit().db()?;
            Ok(saved)
        })
        .await
    }

    /// 查询单部影视条目的全部类型标签名。
    pub async fn list_item_genres(&self, item_id: MediaItemId) -> Result<Vec<String>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT g.name
                     FROM media_genre mg
                     INNER JOIN genre g ON g.id = mg.genre_id
                     WHERE mg.item_id = ?1
                     ORDER BY g.name ASC",
                )
                .db()?;
            let rows = stmt.query_map(params![item_id.0], |r| r.get(0)).db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 列出资料库内全部已关联影视条目的类型标签及数量（按作品数降序）。
    pub async fn list_genres(&self) -> Result<Vec<GenreCount>> {
        self.list_genres_for_profile(None).await
    }

    /// 按家庭档案列出可见影视条目的类型标签及数量（儿童/分级受限档案自动排除受限条目）。
    pub async fn list_genres_for_profile(
        &self,
        profile_id: Option<i64>,
    ) -> Result<Vec<GenreCount>> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_filter = profile
                .as_ref()
                .is_some_and(UserProfile::has_item_restrictions);
            if !needs_filter {
                let mut stmt = conn
                    .prepare_cached(
                        "SELECT g.id, g.name, COUNT(mg.item_id) AS cnt
                         FROM genre g
                         INNER JOIN media_genre mg ON mg.genre_id = g.id
                         INNER JOIN media_item mi ON mi.id = mg.item_id
                         WHERE mi.kind IN ('movie', 'series', 'other')
                           AND mi.parent_id IS NULL
                           AND COALESCE(mi.extra_type, '') = ''
                           AND mi.is_nsfw = 0
                         GROUP BY g.id, g.name
                         HAVING cnt > 0
                         ORDER BY cnt DESC, g.name ASC",
                    )
                    .db()?;
                let rows = stmt
                    .query_map([], |r| {
                        Ok(GenreCount {
                            id: r.get(0)?,
                            name: r.get(1)?,
                            item_count: r.get::<_, i64>(2)?.max(0) as u64,
                        })
                    })
                    .db()?;
                let mut out = Vec::new();
                for row in rows {
                    out.push(row.db()?);
                }
                return Ok(out);
            }

            let Some(ref prof) = profile else {
                return Ok(Vec::new());
            };
            let mut stmt = conn
                .prepare_cached(
                    "SELECT g.id, g.name, mi.id, mi.parent_id, COALESCE(mi.overlay_json, '')
                     FROM genre g
                     INNER JOIN media_genre mg ON mg.genre_id = g.id
                     INNER JOIN media_item mi ON mi.id = mg.item_id
                     WHERE mi.kind IN ('movie', 'series', 'other')
                       AND mi.parent_id IS NULL
                       AND COALESCE(mi.extra_type, '') = ''
                       AND mi.is_nsfw = 0",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, i64>(2)?,
                        r.get::<_, Option<i64>>(3)?,
                        r.get::<_, String>(4)?,
                    ))
                })
                .db()?;
            let mut allowed_cache: BTreeMap<i64, bool> = BTreeMap::new();
            let mut counts: BTreeMap<i64, (String, u64)> = BTreeMap::new();
            for row in rows {
                let (gid, gname, mid, parent_id, overlay_json) = row.db()?;
                let allowed = if let Some(&cached) = allowed_cache.get(&mid) {
                    cached
                } else {
                    let ok =
                        item_allowed_for_profile_in_db(conn, prof, mid, parent_id, &overlay_json)?;
                    allowed_cache.insert(mid, ok);
                    ok
                };
                if allowed {
                    counts
                        .entry(gid)
                        .and_modify(|(_, c)| *c += 1)
                        .or_insert((gname, 1));
                }
            }
            let mut out: Vec<GenreCount> = counts
                .into_iter()
                .map(|(id, (name, item_count))| GenreCount {
                    id,
                    name,
                    item_count,
                })
                .collect();
            out.sort_by(|a, b| {
                b.item_count
                    .cmp(&a.item_count)
                    .then_with(|| a.name.cmp(&b.name))
            });
            Ok(out)
        })
        .await
    }

    /// 多维筛选与排序查询资料库顶层条目（支持独立番剧分类、类型、年份区间、HDR、最低分辨率、观看状态与排序）。
    pub async fn list_items_filtered(
        &self,
        filter: LibraryFilter,
    ) -> Result<Vec<MediaItemSummary>> {
        self.list_items_filtered_for_profile(filter, None).await
    }

    /// 按家庭档案执行多维 SQL 筛选与排序（完整支持番剧/类型/年份/分辨率/HDR/编码/评分/观看状态、分档案进度与分页前分级过滤）。
    pub async fn list_items_filtered_for_profile(
        &self,
        filter: LibraryFilter,
        profile_id: Option<i64>,
    ) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_rating_filter =
                profile.as_ref().is_some_and(UserProfile::has_item_restrictions);
            let overlay_col = if profile
                .as_ref()
                .is_some_and(|p| p.is_kids || p.max_rating.is_some())
            {
                "COALESCE(mi.overlay_json, '')"
            } else {
                "''"
            };
            let mut values: Vec<Value> = Vec::new();
            let (pos_expr, watched_expr, progress_join) =
                credits_progress_exprs(profile.as_ref(), &mut values);
            let mut sql = format!(
                "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                        mi.title, mi.original_title, mi.year,
                        CASE WHEN LENGTH(mi.overview) > 240 THEN SUBSTR(mi.overview, 1, 240) ELSE mi.overview END,
                        mi.rating, mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                        mi.hdr_badge, mi.video_codec, {pos_expr}, {watched_expr}, mi.is_favorite, 0,
                        {overlay_col}
                 FROM media_item mi
                 {progress_join}
                 WHERE mi.is_nsfw = 0"
            );

            match filter.kind {
                LibraryKindFilter::All => {
                    sql.push_str(
                        " AND mi.kind IN ('movie', 'series', 'other') AND mi.parent_id IS NULL AND COALESCE(mi.extra_type, '') = ''",
                    );
                }
                LibraryKindFilter::Movie => {
                    sql.push_str(" AND mi.kind = 'movie' AND mi.parent_id IS NULL");
                }
                LibraryKindFilter::Series => {
                    sql.push_str(" AND mi.kind = 'series' AND mi.parent_id IS NULL");
                }
                LibraryKindFilter::Other => {
                    sql.push_str(
                        " AND mi.kind = 'other' AND mi.parent_id IS NULL AND COALESCE(mi.extra_type, '') = ''",
                    );
                }
                LibraryKindFilter::Anime => {
                    sql.push_str(" AND mi.kind IN ('movie', 'series') AND mi.parent_id IS NULL AND (mi.bangumi_id IS NOT NULL OR EXISTS (SELECT 1 FROM media_genre mg INNER JOIN genre g ON g.id = mg.genre_id WHERE mg.item_id = mi.id AND g.norm_name IN (");
                    for (idx, kw) in ANIME_GENRE_KEYS.iter().enumerate() {
                        if idx > 0 {
                            sql.push_str(", ");
                        }
                        values.push(Value::Text(norm_key(kw)));
                        sql.push_str(&format!("?{}", values.len()));
                    }
                    sql.push_str(")))");
                }
            }

            if let Some(ref genre) = filter.genre {
                let norm = norm_key(genre);
                if !norm.is_empty() {
                    values.push(Value::Text(norm));
                    sql.push_str(&format!(
                        " AND EXISTS (
                            SELECT 1 FROM media_genre mg
                            INNER JOIN genre g ON g.id = mg.genre_id
                            WHERE mg.item_id = mi.id AND g.norm_name = ?{}
                        )",
                        values.len()
                    ));
                }
            }

            if let Some(year_min) = filter.year_min {
                values.push(Value::Integer(i64::from(year_min)));
                sql.push_str(&format!(" AND mi.year IS NOT NULL AND mi.year >= ?{}", values.len()));
            }
            if let Some(year_max) = filter.year_max {
                values.push(Value::Integer(i64::from(year_max)));
                sql.push_str(&format!(" AND mi.year IS NOT NULL AND mi.year <= ?{}", values.len()));
            }

            if filter.hdr_only {
                sql.push_str(
                    " AND (
                        (mi.hdr_badge IS NOT NULL AND TRIM(mi.hdr_badge) != '')
                        OR EXISTS (
                            SELECT 1 FROM media_item_file mif
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE mif.item_id = mi.id AND mf.hdr_type != 'sdr'
                        )
                        OR EXISTS (
                            SELECT 1 FROM media_item ep
                            INNER JOIN media_item_file mif ON mif.item_id = ep.id
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE ep.parent_id = mi.id AND mf.hdr_type != 'sdr'
                        )
                    )",
                );
            }

            if let Some(min_h) = filter.min_resolution_height.filter(|&h| h > 0) {
                let min_w = min_width_for_height(min_h);
                let badges = matching_badges_for_height(min_h);

                values.push(Value::Integer(i64::from(min_h)));
                let h_param = values.len();
                values.push(Value::Integer(i64::from(min_w)));
                let w_param = values.len();

                sql.push_str(&format!(
                    " AND (
                        EXISTS (
                            SELECT 1 FROM media_item_file mif
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE mif.item_id = mi.id
                              AND (COALESCE(mf.height, 0) >= ?{h_param} OR (?{w_param} > 0 AND COALESCE(mf.width, 0) >= ?{w_param}))
                        )
                        OR EXISTS (
                            SELECT 1 FROM media_item ep
                            INNER JOIN media_item_file mif ON mif.item_id = ep.id
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE ep.parent_id = mi.id
                              AND (COALESCE(mf.height, 0) >= ?{h_param} OR (?{w_param} > 0 AND COALESCE(mf.width, 0) >= ?{w_param}))
                        )
                        OR UPPER(COALESCE(mi.resolution_badge, '')) IN ("
                ));
                for (idx, badge) in badges.iter().enumerate() {
                    if idx > 0 {
                        sql.push_str(", ");
                    }
                    values.push(Value::Text(badge.to_ascii_uppercase()));
                    sql.push_str(&format!("?{}", values.len()));
                }
                sql.push_str("))");
            }

            match filter.watched_state {
                WatchedStateFilter::All => {}
                WatchedStateFilter::Unwatched => {
                    sql.push_str(&format!(" AND ({watched_expr}) = 0"));
                }
                WatchedStateFilter::InProgress => {
                    sql.push_str(&format!(
                        " AND ({watched_expr}) = 0 AND ({pos_expr}) > 0"
                    ));
                }
                WatchedStateFilter::Watched => {
                    sql.push_str(&format!(" AND ({watched_expr}) != 0"));
                }
            }

            if filter.favorites_only {
                sql.push_str(" AND mi.is_favorite = 1");
            }

            append_extended_library_filters_sql(&mut sql, &mut values, &filter);
            sql.push_str(library_sort_order_clause(filter.sort_by));

            let limit = if filter.limit == 0 { 120 } else { filter.limit } as usize;
            let offset = filter.offset as usize;

            if !needs_rating_filter {
                values.push(Value::Integer(limit as i64));
                let limit_param = values.len();
                values.push(Value::Integer(offset as i64));
                let offset_param = values.len();
                sql.push_str(&format!(" LIMIT ?{limit_param} OFFSET ?{offset_param}"));
            }

            let mut stmt = conn.prepare_cached(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    Ok((map_summary_row(r)?, r.get::<_, String>(21)?))
                })
                .db()?;
            let mut out = Vec::new();
            let mut skipped = 0usize;
            for row in rows {
                let (summary, overlay_json) = row.db()?;
                if let Some(ref prof) = profile {
                    if needs_rating_filter
                        && !item_allowed_for_profile_in_db(
                            conn,
                            prof,
                            summary.id.0,
                            summary.parent_id.map(|p| p.0),
                            &overlay_json,
                        )?
                    {
                        continue;
                    }
                }
                if needs_rating_filter {
                    if skipped < offset {
                        skipped += 1;
                        continue;
                    }
                    if out.len() >= limit {
                        break;
                    }
                }
                out.push(summary);
            }
            crate::populate_episode_counts(conn, &mut out)?;
            Ok(out)
        })
        .await
    }
}

fn credits_progress_exprs(
    profile: Option<&UserProfile>,
    values: &mut Vec<Value>,
) -> (&'static str, &'static str, String) {
    match profile {
        Some(p) if p.uid != DEFAULT_OWNER_PROFILE_UID => {
            values.push(Value::Integer(p.id));
            let pid_param = values.len();
            (
                "COALESCE(pwp.position_ms, 0)",
                "COALESCE(pwp.is_watched, 0)",
                format!(
                    "LEFT JOIN profile_watch_progress pwp ON pwp.media_uid = mi.uid AND pwp.profile_id = ?{pid_param}"
                ),
            )
        }
        Some(p) => {
            values.push(Value::Integer(p.id));
            let pid_param = values.len();
            (
                "CASE WHEN pwp.media_uid IS NOT NULL AND (wp.item_uid IS NULL OR pwp.last_played_at > wp.last_played_at) THEN pwp.position_ms ELSE COALESCE(wp.position_ms, 0) END",
                "CASE WHEN pwp.media_uid IS NOT NULL AND (wp.item_uid IS NULL OR pwp.last_played_at > wp.last_played_at) THEN pwp.is_watched ELSE COALESCE(wp.is_watched, 0) END",
                format!(
                    "LEFT JOIN profile_watch_progress pwp ON pwp.media_uid = mi.uid AND pwp.profile_id = ?{pid_param}
                     LEFT JOIN watch_progress wp ON wp.item_uid = mi.uid"
                ),
            )
        }
        None => (
            "COALESCE(wp.position_ms, 0)",
            "COALESCE(wp.is_watched, 0)",
            "LEFT JOIN watch_progress wp ON wp.item_uid = mi.uid".to_string(),
        ),
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo, WatchProgress};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "fira_credits_{tag}_{}_{n}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    async fn seed_library(lib: &Library) -> (MediaItemId, MediaItemId, MediaItemId) {
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![r"D:\Media\Library".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let scanned = vec![
            ScannedVideo {
                path: VfsPath::parse("Inception (2010) 2160p HDR10.mkv").expect("p1"),
                size: 20_000_000_000,
                mtime_ms: 1_700_000_000_000,
                parsed: parse_video_filename("Inception (2010) 2160p HDR10.mkv", None),
                nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::Movie),
                    title: Some("盗梦空间".into()),
                    year: Some(2010),
                    rating: Some(8.8),
                    tmdb_id: Some(27205),
                    genres: vec!["科幻".into(), "悬疑".into()],
                    directors: vec!["Christopher Nolan".into()],
                    actors: vec!["Leonardo DiCaprio".into()],
                    ..Default::default()
                }),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 8_880_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Interstellar (2014) 1080p.mkv").expect("p2"),
                size: 8_000_000_000,
                mtime_ms: 1_700_000_001_000,
                parsed: parse_video_filename("Interstellar (2014) 1080p.mkv", None),
                nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::Movie),
                    title: Some("星际穿越".into()),
                    year: Some(2014),
                    rating: Some(9.2),
                    tmdb_id: Some(157336),
                    genres: vec!["科幻".into(), "冒险".into()],
                    directors: vec!["Christopher Nolan".into()],
                    actors: vec!["Matthew McConaughey".into()],
                    ..Default::default()
                }),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 10_140_000,
                    video_codec: Some("h264".into()),
                    width: Some(1920),
                    height: Some(1080),
                    hdr: HdrFormat::Sdr,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Frieren/Frieren S01E01.mkv").expect("p3"),
                size: 1_200_000_000,
                mtime_ms: 1_700_000_002_000,
                parsed: parse_video_filename("Frieren S01E01.mkv", Some("Frieren")),
                nfo: None,
                series_nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::TvShow),
                    title: Some("葬送的芙莉莲".into()),
                    year: Some(2023),
                    rating: Some(9.1),
                    bangumi_id: Some(400_602),
                    genres: vec!["动画".into(), "奇幻".into()],
                    ..Default::default()
                }),
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 1_440_000,
                    video_codec: Some("hevc".into()),
                    width: Some(1920),
                    height: Some(1080),
                    hdr: HdrFormat::Sdr,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
        ];

        lib.ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");

        let all = lib.list_media(None, 20, 0).await.expect("list");
        let inception = all.iter().find(|m| m.title == "盗梦空间").expect("inc").id;
        let interstellar = all.iter().find(|m| m.title == "星际穿越").expect("int").id;
        let frieren = all
            .iter()
            .find(|m| m.title == "葬送的芙莉莲")
            .expect("fri")
            .id;
        (inception, interstellar, frieren)
    }

    #[tokio::test]
    async fn credits_and_person_detail_roundtrip_and_dedup() {
        let db_path = temp_db("person");
        let lib = Library::open(&db_path).expect("open db");
        let (inception, interstellar, _frieren) = seed_library(&lib).await;

        // NFO 入库时自动关联了导演与演员，支持按姓名查找
        let nolan_id = lib
            .find_person_by_name("Christopher Nolan")
            .await
            .expect("find")
            .expect("nolan exists");
        let nolan = lib.get_person_detail(nolan_id).await.expect("nolan detail");
        assert_eq!(nolan.credits.len(), 2);
        assert_eq!(nolan.roles, vec![CreditRole::Director]);
        assert_eq!(nolan.credits[0].item.title, "星际穿越"); // 2014 before 2010
        assert_eq!(nolan.credits[1].item.title, "盗梦空间");

        // 通过 upsert_item_credits 更新丰富人物信息（TMDB ID + 角色名 + 简介）
        let updated = lib
            .upsert_item_credits(
                inception,
                vec![
                    CreditInput {
                        name: "Christopher Nolan".into(),
                        original_name: Some("Christopher Edward Nolan".into()),
                        tmdb_id: Some(525),
                        biography: Some("British-American filmmaker.".into()),
                        profile_image_path: Some("/cache/nolan.webp".into()),
                        role: CreditRole::Director,
                        character_name: None,
                        position: 0,
                    },
                    CreditInput {
                        name: "Leonardo DiCaprio".into(),
                        original_name: None,
                        tmdb_id: Some(6193),
                        biography: None,
                        profile_image_path: Some("/cache/leo.webp".into()),
                        role: CreditRole::Actor,
                        character_name: Some("Dom Cobb".into()),
                        position: 1,
                    },
                ],
            )
            .await
            .expect("upsert credits");
        assert_eq!(updated.len(), 2);
        assert_eq!(updated[1].character_name.as_deref(), Some("Dom Cobb"));

        // 校验同一个人按 norm_name 归并，未产生重复 person 记录
        let nolan_enriched = lib.get_person_detail(nolan_id).await.expect("detail 2");
        assert_eq!(nolan_enriched.tmdb_id, Some(525));
        assert_eq!(
            nolan_enriched.biography.as_deref(),
            Some("British-American filmmaker.")
        );
        assert_eq!(nolan_enriched.credits.len(), 2);

        let inc_credits = lib.list_item_credits(inception).await.expect("list");
        assert_eq!(inc_credits.len(), 2);
        assert_eq!(inc_credits[0].name, "Christopher Nolan");

        // 确认另一部影片的关联不受影响
        let int_credits = lib.list_item_credits(interstellar).await.expect("list int");
        assert_eq!(int_credits.len(), 2);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn genres_and_multidimensional_library_filters_work() {
        let db_path = temp_db("filters");
        let lib = Library::open(&db_path).expect("open db");
        let (inception, interstellar, frieren) = seed_library(&lib).await;

        // 补充/覆盖类型并验证 list_genres 统计
        lib.upsert_item_genres(inception, vec!["科幻".into(), "悬疑".into(), "动作".into()])
            .await
            .expect("upsert genres");
        let inc_genres = lib.list_item_genres(inception).await.expect("item genres");
        assert_eq!(inc_genres.len(), 3);

        let genres = lib.list_genres().await.expect("list genres");
        let scifi = genres.iter().find(|g| g.name == "科幻").expect("scifi");
        assert_eq!(scifi.item_count, 2);

        // 标记星际穿越已看、盗梦空间观看中
        let inc_detail = lib.get_media_detail(inception).await.expect("inc");
        let int_detail = lib.get_media_detail(interstellar).await.expect("int");
        lib.save_watch_progress(WatchProgress {
            item_uid: inc_detail.summary.uid.0.clone(),
            position_ms: 1_200_000,
            duration_ms: 8_880_000,
            is_watched: false,
            ..Default::default()
        })
        .await
        .expect("progress inc");
        lib.save_watch_progress(WatchProgress {
            item_uid: int_detail.summary.uid.0.clone(),
            position_ms: 10_140_000,
            duration_ms: 10_140_000,
            is_watched: true,
            ..Default::default()
        })
        .await
        .expect("progress int");

        // 1. 独立番剧分类过滤
        let anime = lib
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Anime,
                ..Default::default()
            })
            .await
            .expect("anime filter");
        assert_eq!(anime.len(), 1);
        assert_eq!(anime[0].id, frieren);

        // 2. 4K + HDR 组合过滤
        let uhd_hdr = lib
            .list_items_filtered(LibraryFilter {
                hdr_only: true,
                min_resolution_height: Some(2160),
                ..Default::default()
            })
            .await
            .expect("4k hdr filter");
        assert_eq!(uhd_hdr.len(), 1);
        assert_eq!(uhd_hdr[0].id, inception);

        // 3. 类型 + 年份区间 + 评分排序
        let scifi_sorted = lib
            .list_items_filtered(LibraryFilter {
                genre: Some("科幻".into()),
                year_min: Some(2010),
                year_max: Some(2015),
                sort_by: LibrarySortBy::RatingDesc,
                ..Default::default()
            })
            .await
            .expect("scifi sorted");
        assert_eq!(scifi_sorted.len(), 2);
        assert_eq!(scifi_sorted[0].id, interstellar); // 9.2
        assert_eq!(scifi_sorted[1].id, inception); // 8.8

        // 4. 观看状态过滤（in_progress / watched / unwatched）
        let in_prog = lib
            .list_items_filtered(LibraryFilter {
                watched_state: WatchedStateFilter::InProgress,
                ..Default::default()
            })
            .await
            .expect("in_progress");
        assert_eq!(in_prog.len(), 1);
        assert_eq!(in_prog[0].id, inception);

        let watched = lib
            .list_items_filtered(LibraryFilter {
                watched_state: WatchedStateFilter::Watched,
                ..Default::default()
            })
            .await
            .expect("watched");
        assert_eq!(watched.len(), 1);
        assert_eq!(watched[0].id, interstellar);

        // Hide Watched (Unwatched) hides is_watched = 1 while keeping InProgress visible
        let unwatched = lib
            .list_items_filtered(LibraryFilter {
                watched_state: WatchedStateFilter::Unwatched,
                ..Default::default()
            })
            .await
            .expect("unwatched");
        assert_eq!(unwatched.len(), 2);
        let unwatched_ids: Vec<MediaItemId> = unwatched.iter().map(|i| i.id).collect();
        assert!(unwatched_ids.contains(&frieren));
        assert!(unwatched_ids.contains(&inception));
        assert!(!unwatched_ids.contains(&interstellar));

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn sql_filter_pushdown_201_items_sole_av1_on_page_1_and_asc_sorts_stable() {
        let db_path = temp_db("pagination_201_av1_and_asc");
        let lib = Library::open(&db_path).expect("open db");
        let src = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Bulk".into(),
                addresses: vec!["/bulk".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        // Ingest 201 movies:
        // - Item #1: earliest added, rating 1.0, H.264 1080p SDR
        // - Items #2..#200: newer, rating 8.0, H.264 1080p SDR
        // - Item #201: newest, rating 8.0, AV1 4K Dolby Vision (sole AV1 movie, would be on page 2 unfiltered!)
        let mut batch = Vec::with_capacity(201);
        for i in 1..=201u32 {
            let is_av1 = i == 201;
            let is_lowest = i == 1;
            let file_name = format!("Movie_{i:03}.2024.mkv");
            batch.push(ScannedVideo {
                path: VfsPath::parse(&format!("Movies/{file_name}")).unwrap(),
                size: 1000 + u64::from(i),
                mtime_ms: 1_700_000_000 + i64::from(i),
                parsed: parse_video_filename(&file_name, Some("Movies")),
                nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::Movie),
                    title: Some(format!("Movie {i:03}")),
                    year: Some(2024),
                    rating: Some(if is_lowest { 1.0 } else { 8.0 }),
                    tmdb_id: Some(10_000 + i64::from(i)),
                    ..Default::default()
                }),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 5_400_000,
                    video_codec: Some(if is_av1 { "av1".into() } else { "h264".into() }),
                    width: Some(if is_av1 { 3840 } else { 1920 }),
                    height: Some(if is_av1 { 2160 } else { 1080 }),
                    hdr: if is_av1 {
                        HdrFormat::DolbyVision
                    } else {
                        HdrFormat::Sdr
                    },
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            });
        }
        lib.ingest_scanned_videos(src, batch)
            .await
            .expect("ingest 201");

        // Ensure strictly increasing `added_at` so item #1 is earliest and item #201 is newest.
        lib.write(|conn| {
            for i in 1..=201i64 {
                let uid = format!("tmdb:movie:{}", 10_000 + i);
                conn.execute(
                    "UPDATE media_item SET added_at = ?1 WHERE uid = ?2",
                    rusqlite::params![1_700_000_000_000i64 + i * 1000, uid],
                )
                .db()?;
            }
            Ok(())
        })
        .await
        .expect("set added_at");

        // Issue #13: Sole AV1 movie (#201) MUST appear immediately on page 1 (limit=200, offset=0)
        // even under TitleAsc where Movie 201 would otherwise sit on page 2!
        let av1_page1 = lib
            .list_items_filtered(LibraryFilter {
                video_codecs: vec!["av1".into()],
                sort_by: LibrarySortBy::TitleAsc,
                limit: 200,
                offset: 0,
                ..Default::default()
            })
            .await
            .expect("av1 page1");
        assert_eq!(av1_page1.len(), 1);
        assert_eq!(av1_page1[0].title, "Movie 201");

        // Also verify resolution + dynamic range + min_rating SQL pushdown before LIMIT
        let dv_4k = lib
            .list_items_filtered(LibraryFilter {
                resolutions: vec!["4k".into()],
                dynamic_ranges: vec!["dv".into()],
                min_rating: Some(7.5),
                limit: 200,
                offset: 0,
                ..Default::default()
            })
            .await
            .expect("dv 4k");
        assert_eq!(dv_4k.len(), 1);
        assert_eq!(dv_4k[0].title, "Movie 201");

        // Issue #14: RatingAsc sorts globally in SQL before LIMIT (earliest item #1 rated 1.0 MUST be first on page 1)
        let rating_p1 = lib
            .list_items_filtered(LibraryFilter {
                sort_by: LibrarySortBy::RatingAsc,
                limit: 200,
                offset: 0,
                ..Default::default()
            })
            .await
            .expect("rating asc p1");
        let rating_p2 = lib
            .list_items_filtered(LibraryFilter {
                sort_by: LibrarySortBy::RatingAsc,
                limit: 200,
                offset: 200,
                ..Default::default()
            })
            .await
            .expect("rating asc p2");
        assert_eq!(rating_p1.len(), 200);
        assert_eq!(rating_p2.len(), 1);
        assert_eq!(rating_p1[0].title, "Movie 001");
        assert_eq!(rating_p1[0].rating, Some(1.0));
        let mut combined_rating = rating_p1.clone();
        combined_rating.extend(rating_p2);
        assert_eq!(combined_rating[0].id, rating_p1[0].id);

        // Issue #14: AddedAsc sorts globally in SQL before LIMIT (earliest item #1 MUST be first on page 1)
        let added_p1 = lib
            .list_items_filtered(LibraryFilter {
                sort_by: LibrarySortBy::AddedAsc,
                limit: 200,
                offset: 0,
                ..Default::default()
            })
            .await
            .expect("added asc p1");
        let added_p2 = lib
            .list_items_filtered(LibraryFilter {
                sort_by: LibrarySortBy::AddedAsc,
                limit: 200,
                offset: 200,
                ..Default::default()
            })
            .await
            .expect("added asc p2");
        assert_eq!(added_p1.len(), 200);
        assert_eq!(added_p2.len(), 1);
        assert_eq!(added_p1[0].title, "Movie 001");
        assert_eq!(added_p2[0].title, "Movie 201");
        let mut combined_added = added_p1.clone();
        combined_added.extend(added_p2);
        assert_eq!(combined_added[0].id, added_p1[0].id);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn hot_first_screen_queries_hit_partial_sort_indexes_without_temp_btree() {
        let db_path = temp_db("eqp_hot_indexes");
        let lib = Library::open(&db_path).expect("open db");
        let _ = seed_library(&lib).await;

        let plans: Vec<(String, Vec<String>)> = lib
            .read(|conn| {
                let cases = [
                    (
                        "movie_added_desc",
                        "EXPLAIN QUERY PLAN
                         SELECT mi.id FROM media_item mi
                         WHERE mi.is_nsfw = 0 AND mi.kind = 'movie' AND mi.parent_id IS NULL
                         ORDER BY mi.added_at DESC, mi.sort_title ASC, mi.id DESC
                         LIMIT 60 OFFSET 0",
                    ),
                    (
                        "movie_year_desc",
                        "EXPLAIN QUERY PLAN
                         SELECT mi.id FROM media_item mi
                         WHERE mi.is_nsfw = 0 AND mi.kind = 'movie' AND mi.parent_id IS NULL
                         ORDER BY COALESCE(mi.year, 0) DESC, mi.sort_title ASC, mi.id DESC
                         LIMIT 60 OFFSET 0",
                    ),
                    (
                        "movie_rating_desc",
                        "EXPLAIN QUERY PLAN
                         SELECT mi.id FROM media_item mi
                         WHERE mi.is_nsfw = 0 AND mi.kind = 'movie' AND mi.parent_id IS NULL
                         ORDER BY COALESCE(mi.rating, 0.0) DESC, mi.sort_title ASC, mi.id DESC
                         LIMIT 60 OFFSET 0",
                    ),
                    (
                        "all_added_desc",
                        "EXPLAIN QUERY PLAN
                         SELECT mi.id FROM media_item mi
                         WHERE mi.is_nsfw = 0
                           AND mi.kind IN ('movie', 'series', 'other')
                           AND mi.parent_id IS NULL
                           AND COALESCE(mi.extra_type, '') = ''
                         ORDER BY mi.added_at DESC, mi.sort_title ASC, mi.id DESC
                         LIMIT 60 OFFSET 0",
                    ),
                ];
                let mut out = Vec::new();
                for (name, sql) in cases {
                    let mut stmt = conn.prepare(sql).db()?;
                    let details: Vec<String> = stmt
                        .query_map([], |r| r.get::<_, String>(3))
                        .db()?
                        .collect::<rusqlite::Result<Vec<_>>>()
                        .db()?;
                    out.push((name.to_string(), details));
                }
                Ok(out)
            })
            .await
            .expect("explain query plans");

        for (name, details) in plans {
            let joined = details.join(" | ");
            assert!(
                !joined.contains("TEMP B-TREE FOR ORDER BY"),
                "query `{name}` unexpectedly spilled to temp B-tree sort: {joined}"
            );
            assert!(
                joined.contains("_v2"),
                "query `{name}` did not use Migration 17 partial index: {joined}"
            );
        }

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn recognition_status_filter_covers_unmatched_online_nfo_locked_and_all() {
        let db_path = temp_db("recognition_status");
        let lib = Library::open(&db_path).expect("open db");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let mk = |path: &str, nfo: Option<ParsedNfo>| ScannedVideo {
            path: VfsPath::parse(path).expect("path"),
            size: 1024,
            mtime_ms: 1000,
            parsed: parse_video_filename(path, None),
            nfo,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };

        lib.ingest_scanned_videos(
            sid,
            vec![
                mk("Unmatched Raw (2020).mkv", None),
                mk("Online Matched (2021).mkv", None),
                mk(
                    "Nfo Matched (2022).mkv",
                    Some(ParsedNfo {
                        kind: Some(NfoKind::Movie),
                        title: Some("Nfo Matched".into()),
                        year: Some(2022),
                        tmdb_id: Some(22222),
                        ..Default::default()
                    }),
                ),
                mk("Locked Movie (2023).mkv", None),
                mk("Explicit Unmatched (2024).mkv", None),
            ],
        )
        .await
        .expect("ingest");

        let all = lib
            .list_items_filtered(LibraryFilter::default())
            .await
            .expect("all default");
        assert_eq!(all.len(), 5);

        let by_title = |name: &str| all.iter().find(|m| m.title == name).expect(name).id;
        let unmatched_id = by_title("Unmatched Raw");
        let online_id = by_title("Online Matched");
        let nfo_id = by_title("Nfo Matched");
        let locked_id = by_title("Locked Movie");
        let explicit_unmatched_id = by_title("Explicit Unmatched");

        // Promote online_id to tmdb: uid without NFO flag, lock locked_id, and tag explicit_unmatched_id.
        lib.write(move |conn| {
            conn.execute(
                "UPDATE media_item SET uid = 'tmdb:movie:11111', overlay_json = '{}' WHERE id = ?1",
                params![online_id.0],
            )
            .db()?;
            conn.execute(
                "UPDATE media_item SET uid = 'tmdb:movie:33333', overlay_json = '{\"lock_data\":true,\"recognition_status\":\"online_matched\"}' WHERE id = ?1",
                params![locked_id.0],
            )
            .db()?;
            conn.execute(
                "UPDATE media_item SET uid = 'tmdb:movie:44444', overlay_json = '{\"recognition_status\":\"unmatched\"}' WHERE id = ?1",
                params![explicit_unmatched_id.0],
            )
            .db()?;
            conn.execute(
                "UPDATE media_item SET overlay_json = '{\"local_nfo\":true}' WHERE id = ?1",
                params![nfo_id.0],
            )
            .db()?;
            Ok(())
        })
        .await
        .expect("seed overlays");

        let all_explicit = lib
            .list_items_filtered(LibraryFilter {
                recognition_status: Some("all".into()),
                ..LibraryFilter::default()
            })
            .await
            .expect("all explicit");
        assert_eq!(all_explicit.len(), 5);

        let unmatched = lib
            .list_items_filtered(LibraryFilter {
                recognition_status: Some("unmatched".into()),
                ..LibraryFilter::default()
            })
            .await
            .expect("unmatched");
        let mut unmatched_ids: Vec<i64> = unmatched.iter().map(|m| m.id.0).collect();
        unmatched_ids.sort_unstable();
        let mut expected_unmatched = vec![unmatched_id.0, explicit_unmatched_id.0];
        expected_unmatched.sort_unstable();
        assert_eq!(unmatched_ids, expected_unmatched);

        let online = lib
            .list_items_filtered(LibraryFilter {
                recognition_status: Some("online_matched".into()),
                ..LibraryFilter::default()
            })
            .await
            .expect("online");
        let mut online_ids: Vec<i64> = online.iter().map(|m| m.id.0).collect();
        online_ids.sort_unstable();
        let mut expected_online = vec![online_id.0, locked_id.0];
        expected_online.sort_unstable();
        assert_eq!(online_ids, expected_online);

        let nfo = lib
            .list_items_filtered(LibraryFilter {
                recognition_status: Some("nfo_matched".into()),
                ..LibraryFilter::default()
            })
            .await
            .expect("nfo");
        assert_eq!(nfo.len(), 1);
        assert_eq!(nfo[0].id, nfo_id);

        let locked = lib
            .list_items_filtered(LibraryFilter {
                recognition_status: Some("locked".into()),
                ..LibraryFilter::default()
            })
            .await
            .expect("locked");
        assert_eq!(locked.len(), 1);
        assert_eq!(locked[0].id, locked_id);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn search_persons_ranks_escapes_opencc_and_enforces_profile_restrictions() {
        let db_path = temp_db("search_persons");
        let lib = Library::open(&db_path).expect("open db");
        let src_open = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Open".into(),
                addresses: vec!["/open".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("open source");
        let src_blocked = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Blocked".into(),
                addresses: vec!["/blocked".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("blocked source");

        let mk_movie = |path: &str, title: &str| ScannedVideo {
            path: VfsPath::parse(path).expect("path"),
            size: 1024,
            mtime_ms: 1000,
            parsed: parse_video_filename(path, None),
            nfo: Some(ParsedNfo {
                title: Some(title.into()),
                ..ParsedNfo::default()
            }),
            series_nfo: None,
            season_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_clearlogo: None,
            sidecar_episode_thumb: None,
            sidecar_season_poster: None,
        };

        let _ = lib
            .ingest_scanned_videos(
                src_open,
                vec![
                    mk_movie("m1.mkv", "Movie One"),
                    mk_movie("m2.mkv", "Movie Two"),
                ],
            )
            .await
            .expect("ingest open");
        let _ = lib
            .ingest_scanned_videos(src_blocked, vec![mk_movie("b1.mkv", "Blocked Movie")])
            .await
            .expect("ingest blocked");

        let items = lib
            .list_items_filtered(LibraryFilter::default())
            .await
            .expect("list items");
        let m1 = items.iter().find(|i| i.title == "Movie One").unwrap().id;
        let m2 = items.iter().find(|i| i.title == "Movie Two").unwrap().id;
        let b1 = items
            .iter()
            .find(|i| i.title == "Blocked Movie")
            .unwrap()
            .id;

        // Mark m2 as R-rated and create an NSFW item + episode-only item.
        lib.write(move |conn| {
            conn.execute(
                "UPDATE media_item SET overlay_json = '{\"content_rating\":\"R\"}' WHERE id = ?1",
                params![m2.0],
            )
            .db()?;
            conn.execute(
                "INSERT INTO media_item (uid, kind, title, sort_title, is_nsfw, added_at, updated_at)
                 VALUES ('nsfw-item', 'movie', 'Adult', 'adult', 1, 100, 100)",
                [],
            )
            .db()?;
            conn.execute(
                "INSERT INTO media_item (uid, kind, parent_id, title, sort_title, is_nsfw, added_at, updated_at)
                 VALUES ('ep-only', 'episode', ?1, 'Ep1', 'ep1', 0, 100, 100)",
                params![m1.0],
            )
            .db()?;
            Ok(())
        })
        .await
        .expect("seed ratings");

        let (nsfw_id, ep_id): (i64, i64) = lib
            .read(|conn| {
                let n = conn
                    .query_row(
                        "SELECT id FROM media_item WHERE uid = 'nsfw-item'",
                        [],
                        |r| r.get(0),
                    )
                    .db()?;
                let e = conn
                    .query_row("SELECT id FROM media_item WHERE uid = 'ep-only'", [], |r| {
                        r.get(0)
                    })
                    .db()?;
                Ok((n, e))
            })
            .await
            .expect("lookup ids");

        let credit =
            |name: &str, orig: Option<&str>, img: Option<&str>, role: CreditRole| CreditInput {
                name: name.into(),
                original_name: orig.map(str::to_string),
                tmdb_id: None,
                biography: None,
                profile_image_path: img.map(str::to_string),
                role,
                character_name: None,
                position: 0,
            };

        // Exact > Prefix > Substring ranking for "nolan".
        lib.upsert_item_credits(
            m1,
            vec![
                credit("Nolan", Some("Nolan"), None, CreditRole::Actor),
                credit("Nolan Jr", None, Some("/a.jpg"), CreditRole::Director),
                credit(
                    "Christopher Nolan",
                    Some("Christopher Nolan"),
                    Some("/c.jpg"),
                    CreditRole::Director,
                ),
                credit(
                    "周星驰",
                    Some("Stephen Chow"),
                    Some("/s.jpg"),
                    CreditRole::Actor,
                ),
                credit("Literal 100%_\\Name", None, None, CreditRole::Crew),
            ],
        )
        .await
        .unwrap();
        lib.upsert_item_credits(
            m2,
            vec![
                credit(
                    "Christopher Nolan",
                    Some("Christopher Nolan"),
                    Some("/c.jpg"),
                    CreditRole::Writer,
                ),
                credit("Adults Only Star", None, None, CreditRole::Actor),
            ],
        )
        .await
        .unwrap();
        lib.upsert_item_credits(
            b1,
            vec![credit("Blocked Source Star", None, None, CreditRole::Actor)],
        )
        .await
        .unwrap();
        lib.upsert_item_credits(
            MediaItemId(nsfw_id),
            vec![credit("NSFW Only Star", None, None, CreditRole::Actor)],
        )
        .await
        .unwrap();
        lib.upsert_item_credits(
            MediaItemId(ep_id),
            vec![credit("Episode Only Star", None, None, CreditRole::Actor)],
        )
        .await
        .unwrap();

        // Empty query -> []
        assert!(lib
            .search_persons_for_profile("   ", 12, None)
            .await
            .unwrap()
            .is_empty());

        // Ranking: exact ("Nolan") -> prefix ("Nolan Jr") -> substring ("Christopher Nolan")
        let nolan = lib
            .search_persons_for_profile("nolan", 12, None)
            .await
            .unwrap();
        let names: Vec<&str> = nolan.iter().map(|p| p.name.as_str()).collect();
        assert_eq!(names, vec!["Nolan", "Nolan Jr", "Christopher Nolan"]);
        assert_eq!(nolan[2].media_count, 2);
        assert_eq!(nolan[2].primary_role, Some(CreditRole::Director));
        assert_eq!(
            nolan[2].roles,
            vec![CreditRole::Director, CreditRole::Writer]
        );

        // OpenCC Traditional query matches Simplified norm_name.
        let trad = lib
            .search_persons_for_profile("周星馳", 12, None)
            .await
            .unwrap();
        assert_eq!(trad.len(), 1);
        assert_eq!(trad[0].name, "周星驰");

        // Original name match.
        let orig = lib
            .search_persons_for_profile("stephen chow", 12, None)
            .await
            .unwrap();
        assert_eq!(orig.len(), 1);
        assert_eq!(orig[0].name, "周星驰");

        // SQL wildcards %, _, \ treated literally.
        let lit = lib
            .search_persons_for_profile("100%_\\", 12, None)
            .await
            .unwrap();
        assert_eq!(lit.len(), 1);
        assert_eq!(lit[0].name, "Literal 100%_\\Name");
        assert!(
            lib.search_persons_for_profile("%", 12, None)
                .await
                .unwrap()
                .len()
                == 1
        );

        // NSFW-only and episode-only persons excluded even without profile restriction.
        assert!(lib
            .search_persons_for_profile("NSFW Only", 12, None)
            .await
            .unwrap()
            .is_empty());
        assert!(lib
            .search_persons_for_profile("Episode Only", 12, None)
            .await
            .unwrap()
            .is_empty());

        // Restricted Kids profile excludes R-only and blocked-source persons and adjusts media_count.
        let kids = lib
            .create_profile(crate::CreateProfileInput {
                name: "Kids".into(),
                avatar_color: Some("#22AA66".into()),
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();
        lib.set_profile_blocked_sources(kids.id, vec![src_blocked.0])
            .await
            .unwrap();
        assert!(lib
            .search_persons_for_profile("Adults Only", 12, Some(kids.id))
            .await
            .unwrap()
            .is_empty());
        assert!(lib
            .search_persons_for_profile("Blocked Source", 12, Some(kids.id))
            .await
            .unwrap()
            .is_empty());
        let kids_nolan = lib
            .search_persons_for_profile("Christopher Nolan", 12, Some(kids.id))
            .await
            .unwrap();
        assert_eq!(kids_nolan.len(), 1);
        assert_eq!(kids_nolan[0].media_count, 1);

        let _ = std::fs::remove_file(&db_path);
    }
}
