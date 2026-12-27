// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 私有 NSFW 资料库隔离查询与分面统计（Migration 0011）。
//!
//! 所有标准主页/片库/搜索/继续观看/统计查询均强制过滤 `COALESCE(is_nsfw, 0) = 0`；
//! 仅本模块提供的显式接口读取 `is_nsfw = 1` 条目，并由 `fira-core` 的官方 NSFW 插件开关门禁保护。

use crate::db::{DbResultExt, Library};
use crate::normalize::norm_key;
use fira_types::{
    now_ms, FiraError, MediaItemId, MediaItemSummary, MediaKind, MediaUid, NsfwSubKind, NsfwTags,
    Result, SourceId, IS_NSFW_OPTION_KEY,
};
use rusqlite::types::Value;
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 私有 NSFW 资料库排序方式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NsfwSortBy {
    /// 最近添加优先。
    #[default]
    AddedDesc,
    /// 标题升序。
    TitleAsc,
    /// 标题降序。
    TitleDesc,
    /// 年份降序。
    YearDesc,
    /// 年份升序。
    YearAsc,
    /// 评分降序。
    RatingDesc,
    /// 发行番号升序。
    ReleaseCodeAsc,
}

impl NsfwSortBy {
    /// 从字符串解析排序枚举。
    pub fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "title_asc" => Self::TitleAsc,
            "title_desc" => Self::TitleDesc,
            "year_desc" => Self::YearDesc,
            "year_asc" => Self::YearAsc,
            "rating_desc" => Self::RatingDesc,
            "release_code_asc" | "code_asc" => Self::ReleaseCodeAsc,
            _ => Self::AddedDesc,
        }
    }
}

/// 私有 NSFW 资料库查询筛选条件。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwLibraryFilter {
    /// 关键词检索（匹配番号 `release_code`、标题、原名、制片商、系列、出演者姓名）。
    #[serde(default)]
    pub query: Option<String>,
    /// 按出演者 / 演员姓名筛选。
    #[serde(default)]
    pub actor: Option<String>,
    /// 按制片商 / 厂牌（`studio_name`）筛选。
    #[serde(default)]
    pub studio: Option<String>,
    /// 按系列名称（`series_name`）筛选。
    #[serde(default)]
    pub series: Option<String>,
    /// 仅显示中文字幕（`-C` / `-UC`）。
    #[serde(default)]
    pub subtitled_only: bool,
    /// 仅显示无码 / 破解（`-U` / `-UC`）。
    #[serde(default)]
    pub uncensored_only: bool,
    /// 细分类型筛选：`all` | `jav` | `ova` | `vr` | `movie` | `series` | `other`。
    #[serde(default)]
    pub kind: Option<String>,
    /// 排序方式。
    #[serde(default)]
    pub sort_by: NsfwSortBy,
    /// 分页条数上限（0 表示默认 120）。
    #[serde(default = "default_nsfw_limit")]
    pub limit: u32,
    /// 分页偏移量。
    #[serde(default)]
    pub offset: u32,
}

fn default_nsfw_limit() -> u32 {
    120
}

impl Default for NsfwLibraryFilter {
    fn default() -> Self {
        Self {
            query: None,
            actor: None,
            studio: None,
            series: None,
            subtitled_only: false,
            uncensored_only: false,
            kind: None,
            sort_by: NsfwSortBy::AddedDesc,
            limit: default_nsfw_limit(),
            offset: 0,
        }
    }
}

/// 私有库单个分面（演员 / 制片商 / 系列）计数条目。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwFacetCount {
    /// 分面名称。
    pub name: String,
    /// 关联的顶层私有条目数量。
    pub count: u64,
}

/// 私有库全部分面与统计计数。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwFacets {
    /// 私有库顶层条目总数。
    pub total_items: u64,
    /// 出演者 / 演员列表（按作品数降序）。
    pub actors: Vec<NsfwFacetCount>,
    /// 制片商 / 工作室列表（按作品数降序）。
    pub studios: Vec<NsfwFacetCount>,
    /// 系列列表（按作品数降序）。
    pub series: Vec<NsfwFacetCount>,
    /// 含中文字幕（`-C`）条目数。
    pub subtitled_count: u64,
    /// 含无码 / 破解（`-U`）条目数。
    pub uncensored_count: u64,
    /// 成人动画 / OVA 条目数。
    pub ova_count: u64,
}

/// 单条私有 NSFW 条目的扩展元数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwItemMetadata {
    /// 条目本机 ID。
    pub item_id: MediaItemId,
    /// 是否标记为 NSFW 私有库条目。
    pub is_nsfw: bool,
    /// 标准化发行番号（如 `SSIS-123`）。
    pub release_code: Option<String>,
    /// 制片商 / 工作室名称。
    pub studio_name: Option<String>,
    /// 系列名称。
    pub series_name: Option<String>,
    /// 结构化标签。
    pub tags: NsfwTags,
    /// 关联出演者姓名列表。
    pub actors: Vec<String>,
}

/// 私有 NSFW 资料库浏览条目（基础摘要 + 番号/制片商/系列/标签/演员）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NsfwMediaItem {
    /// 标准媒体摘要。
    pub summary: MediaItemSummary,
    /// 标准化发行番号。
    pub release_code: Option<String>,
    /// 制片商 / 工作室名称。
    pub studio_name: Option<String>,
    /// 系列名称。
    pub series_name: Option<String>,
    /// 结构化标签。
    pub tags: NsfwTags,
    /// 关联出演者姓名列表。
    pub actors: Vec<String>,
}

/// 更新单条媒体 NSFW 元数据的可选载荷。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct NsfwMetadataUpdate {
    /// 若为 `Some(v)`，同步更新 `is_nsfw` 标记。
    pub is_nsfw: Option<bool>,
    /// 若为 `Some(v)`，写入发行番号。
    pub release_code: Option<String>,
    /// 若为 `Some(v)`，写入制片商名称。
    pub studio_name: Option<String>,
    /// 若为 `Some(v)`，写入系列名称。
    pub series_name: Option<String>,
    /// 若为 `Some(v)`，写入结构化标签 JSON。
    pub tags: Option<NsfwTags>,
}

type NsfwSummaryRow = (
    MediaItemSummary,
    Option<String>,
    Option<String>,
    Option<String>,
    Option<String>,
);

type NsfwMetaRow = (
    i32,
    Option<String>,
    Option<String>,
    Option<String>,
    Option<String>,
);

fn map_nsfw_summary_row(r: &Row<'_>) -> rusqlite::Result<NsfwSummaryRow> {
    let kind_str: String = r.get(2)?;
    let summary = MediaItemSummary {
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
    };
    let release_code: Option<String> = r.get(21)?;
    let studio_name: Option<String> = r.get(22)?;
    let series_name: Option<String> = r.get(23)?;
    let nsfw_tags_json: Option<String> = r.get(24)?;
    Ok((
        summary,
        release_code,
        studio_name,
        series_name,
        nsfw_tags_json,
    ))
}

fn load_item_actor_names(conn: &Connection, item_id: i64) -> Result<Vec<String>> {
    let mut stmt = conn
        .prepare(
            "SELECT p.name
             FROM media_credit mc
             INNER JOIN person p ON p.id = mc.person_id
             WHERE mc.item_id = ?1 AND mc.role = 'actor'
             ORDER BY mc.position ASC, mc.id ASC",
        )
        .db()?;
    let rows = stmt
        .query_map(params![item_id], |r| r.get::<_, String>(0))
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row.db()?);
    }
    Ok(out)
}

fn parse_nsfw_tags(raw: Option<&str>) -> NsfwTags {
    raw.and_then(|s| serde_json::from_str::<NsfwTags>(s).ok())
        .unwrap_or_default()
}

fn matches_nsfw_kind(kind_filter: &str, item_kind: MediaKind, tags: &NsfwTags) -> bool {
    match kind_filter {
        "" | "all" => true,
        "jav" => tags.subkind == NsfwSubKind::Jav,
        "ova" | "anime" => tags.subkind == NsfwSubKind::Ova,
        "vr" => tags.vr,
        "movie" => item_kind == MediaKind::Movie,
        "series" => item_kind == MediaKind::Series,
        "other" => item_kind == MediaKind::Other || tags.subkind == NsfwSubKind::Other,
        _ => true,
    }
}

impl Library {
    /// 查询私有 NSFW 资料库顶层条目（支持番号/标题/演员搜索、演员/制片商/系列/中字/无码/类型筛选与排序分页）。
    pub async fn list_nsfw_media(&self, filter: NsfwLibraryFilter) -> Result<Vec<NsfwMediaItem>> {
        self.read(move |conn| {
            let mut sql = String::from(
                "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                        m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                        m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                        COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                        (SELECT COUNT(*) FROM media_item c WHERE c.parent_id = m.id AND c.kind = 'episode'),
                        m.release_code, m.studio_name, m.series_name, m.nsfw_tags_json
                 FROM media_item m
                 LEFT JOIN watch_progress w ON w.item_uid = m.uid
                 WHERE COALESCE(m.is_nsfw, 0) != 0
                   AND m.kind IN ('movie', 'series', 'other')
                   AND m.parent_id IS NULL
                   AND COALESCE(m.extra_type, '') = ''",
            );
            let mut values: Vec<Value> = Vec::new();

            if let Some(ref studio) = filter.studio {
                let trimmed = studio.trim();
                if !trimmed.is_empty() {
                    values.push(Value::Text(trimmed.to_string()));
                    sql.push_str(&format!(
                        " AND LOWER(COALESCE(m.studio_name, '')) = LOWER(?{})",
                        values.len()
                    ));
                }
            }

            if let Some(ref series) = filter.series {
                let trimmed = series.trim();
                if !trimmed.is_empty() {
                    values.push(Value::Text(trimmed.to_string()));
                    sql.push_str(&format!(
                        " AND LOWER(COALESCE(m.series_name, '')) = LOWER(?{})",
                        values.len()
                    ));
                }
            }

            if let Some(ref actor) = filter.actor {
                let norm = norm_key(actor);
                if !norm.is_empty() {
                    values.push(Value::Text(norm));
                    sql.push_str(&format!(
                        " AND EXISTS (
                            SELECT 1 FROM media_credit mc
                            INNER JOIN person p ON p.id = mc.person_id
                            WHERE mc.item_id = m.id
                              AND mc.role = 'actor'
                              AND p.norm_name = ?{}
                        )",
                        values.len()
                    ));
                }
            }

            if let Some(ref q) = filter.query {
                let trimmed = q.trim();
                if !trimmed.is_empty() {
                    let like = format!("%{}%", trimmed.to_ascii_lowercase());
                    let norm_q = norm_key(trimmed);
                    values.push(Value::Text(like.clone()));
                    let p_like = values.len();
                    values.push(Value::Text(format!("%{norm_q}%")));
                    let p_norm = values.len();
                    sql.push_str(&format!(
                        " AND (
                            LOWER(COALESCE(m.release_code, '')) LIKE ?{p_like}
                            OR LOWER(m.title) LIKE ?{p_like}
                            OR LOWER(COALESCE(m.original_title, '')) LIKE ?{p_like}
                            OR LOWER(COALESCE(m.studio_name, '')) LIKE ?{p_like}
                            OR LOWER(COALESCE(m.series_name, '')) LIKE ?{p_like}
                            OR EXISTS (
                                SELECT 1 FROM media_credit mc
                                INNER JOIN person p ON p.id = mc.person_id
                                WHERE mc.item_id = m.id
                                  AND (LOWER(p.name) LIKE ?{p_like} OR p.norm_name LIKE ?{p_norm})
                            )
                        )"
                    ));
                }
            }

            let order_clause = match filter.sort_by {
                NsfwSortBy::AddedDesc => " ORDER BY m.added_at DESC, m.sort_title ASC",
                NsfwSortBy::TitleAsc => " ORDER BY m.sort_title ASC, m.id ASC",
                NsfwSortBy::TitleDesc => " ORDER BY m.sort_title DESC, m.id DESC",
                NsfwSortBy::YearDesc => " ORDER BY COALESCE(m.year, 0) DESC, m.sort_title ASC",
                NsfwSortBy::YearAsc => " ORDER BY COALESCE(m.year, 9999) ASC, m.sort_title ASC",
                NsfwSortBy::RatingDesc => " ORDER BY COALESCE(m.rating, 0.0) DESC, m.sort_title ASC",
                NsfwSortBy::ReleaseCodeAsc => {
                    " ORDER BY CASE WHEN m.release_code IS NULL OR TRIM(m.release_code) = '' THEN 1 ELSE 0 END ASC, UPPER(COALESCE(m.release_code, '')) ASC, m.sort_title ASC"
                }
            };
            sql.push_str(order_clause);

            let mut stmt = conn.prepare(&sql).db()?;
            let raw_rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), map_nsfw_summary_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;

            let kind_filter = filter
                .kind
                .as_deref()
                .map(|s| s.trim().to_ascii_lowercase())
                .unwrap_or_default();
            let limit = if filter.limit == 0 { 120 } else { filter.limit } as usize;
            let offset = filter.offset as usize;

            let mut matched = Vec::new();
            let mut skipped = 0usize;

            for (summary, release_code, studio_name, series_name, tags_raw) in raw_rows {
                let tags = parse_nsfw_tags(tags_raw.as_deref());
                if filter.subtitled_only && !tags.subtitled_c {
                    continue;
                }
                if filter.uncensored_only && !tags.uncensored_u {
                    continue;
                }
                if !matches_nsfw_kind(&kind_filter, summary.kind, &tags) {
                    continue;
                }
                if skipped < offset {
                    skipped += 1;
                    continue;
                }
                let actors = load_item_actor_names(conn, summary.id.0)?;
                matched.push(NsfwMediaItem {
                    summary,
                    release_code,
                    studio_name,
                    series_name,
                    tags,
                    actors,
                });
                if matched.len() >= limit {
                    break;
                }
            }

            Ok(matched)
        })
        .await
    }

    /// 统计私有 NSFW 资料库的演员/制片商/系列分面与中字/无码/OVA 数量。
    pub async fn list_nsfw_facets(&self) -> Result<NsfwFacets> {
        self.read(|conn| {
            let mut facets = NsfwFacets::default();

            let mut item_stmt = conn
                .prepare(
                    "SELECT studio_name, series_name, nsfw_tags_json
                     FROM media_item
                     WHERE COALESCE(is_nsfw, 0) != 0
                       AND kind IN ('movie', 'series', 'other')
                       AND parent_id IS NULL
                       AND COALESCE(extra_type, '') = ''",
                )
                .db()?;
            let mut studio_counts: BTreeMap<String, u64> = BTreeMap::new();
            let mut series_counts: BTreeMap<String, u64> = BTreeMap::new();

            let rows = item_stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, Option<String>>(0)?,
                        r.get::<_, Option<String>>(1)?,
                        r.get::<_, Option<String>>(2)?,
                    ))
                })
                .db()?;
            for row in rows {
                let (studio, series, tags_raw) = row.db()?;
                facets.total_items += 1;
                if let Some(s) = studio
                    .map(|v| v.trim().to_string())
                    .filter(|v| !v.is_empty())
                {
                    *studio_counts.entry(s).or_insert(0) += 1;
                }
                if let Some(s) = series
                    .map(|v| v.trim().to_string())
                    .filter(|v| !v.is_empty())
                {
                    *series_counts.entry(s).or_insert(0) += 1;
                }
                let tags = parse_nsfw_tags(tags_raw.as_deref());
                if tags.subtitled_c {
                    facets.subtitled_count += 1;
                }
                if tags.uncensored_u {
                    facets.uncensored_count += 1;
                }
                if tags.subkind == NsfwSubKind::Ova {
                    facets.ova_count += 1;
                }
            }

            let mut actor_stmt = conn
                .prepare(
                    "SELECT p.name, COUNT(DISTINCT mc.item_id) AS cnt
                     FROM media_credit mc
                     INNER JOIN person p ON p.id = mc.person_id
                     INNER JOIN media_item m ON m.id = mc.item_id
                     WHERE COALESCE(m.is_nsfw, 0) != 0
                       AND m.kind IN ('movie', 'series', 'other')
                       AND m.parent_id IS NULL
                       AND COALESCE(m.extra_type, '') = ''
                       AND mc.role = 'actor'
                     GROUP BY p.id, p.name
                     HAVING cnt > 0
                     ORDER BY cnt DESC, p.name ASC",
                )
                .db()?;
            let actor_rows = actor_stmt
                .query_map([], |r| {
                    Ok(NsfwFacetCount {
                        name: r.get(0)?,
                        count: r.get::<_, i64>(1)?.max(0) as u64,
                    })
                })
                .db()?;
            for row in actor_rows {
                facets.actors.push(row.db()?);
            }

            let mut studios: Vec<NsfwFacetCount> = studio_counts
                .into_iter()
                .map(|(name, count)| NsfwFacetCount { name, count })
                .collect();
            studios.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
            facets.studios = studios;

            let mut series: Vec<NsfwFacetCount> = series_counts
                .into_iter()
                .map(|(name, count)| NsfwFacetCount { name, count })
                .collect();
            series.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
            facets.series = series;

            Ok(facets)
        })
        .await
    }

    /// 读取单条媒体条目的 NSFW 隔离状态与结构化扩展元数据。
    pub async fn get_nsfw_item_metadata(&self, item_id: MediaItemId) -> Result<NsfwItemMetadata> {
        self.read(move |conn| {
            let row: Option<NsfwMetaRow> = conn.query_row(
                    "SELECT COALESCE(is_nsfw, 0), release_code, studio_name, series_name, nsfw_tags_json
                     FROM media_item
                     WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                )
                .optional()
                .db()?;
            let Some((is_nsfw, release_code, studio_name, series_name, tags_raw)) = row else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };
            let actors = load_item_actor_names(conn, item_id.0)?;
            Ok(NsfwItemMetadata {
                item_id,
                is_nsfw: is_nsfw != 0,
                release_code,
                studio_name,
                series_name,
                tags: parse_nsfw_tags(tags_raw.as_deref()),
                actors,
            })
        })
        .await
    }

    /// 更新单条媒体条目的 NSFW 元数据（番号、制片商、系列、标签与隔离标志）。
    pub async fn upsert_nsfw_item_metadata(
        &self,
        item_id: MediaItemId,
        update: NsfwMetadataUpdate,
    ) -> Result<()> {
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
            let tags_json = match update.tags {
                Some(ref t) => Some(
                    serde_json::to_string(t)
                        .map_err(|e| FiraError::internal(format!("encode nsfw tags: {e}")))?,
                ),
                None => None,
            };
            let is_nsfw_val = update.is_nsfw.map(i32::from);
            conn.execute(
                "UPDATE media_item
                 SET is_nsfw = COALESCE(?1, is_nsfw),
                     release_code = COALESCE(?2, release_code),
                     studio_name = COALESCE(?3, studio_name),
                     series_name = COALESCE(?4, series_name),
                     nsfw_tags_json = COALESCE(?5, nsfw_tags_json),
                     updated_at = ?6
                 WHERE id = ?7",
                params![
                    is_nsfw_val,
                    update.release_code,
                    update.studio_name,
                    update.series_name,
                    tags_json,
                    now,
                    item_id.0,
                ],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 显式设置单个媒体条目（及其子集，若为剧集）的 `is_nsfw` 隔离标记。
    pub async fn set_item_nsfw(&self, item_id: MediaItemId, is_nsfw: bool) -> Result<()> {
        let now = now_ms();
        let flag = i32::from(is_nsfw);
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let affected = tx
                .execute(
                    "UPDATE media_item SET is_nsfw = ?1, updated_at = ?2 WHERE id = ?3",
                    params![flag, now, item_id.0],
                )
                .db()?;
            if affected == 0 {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            }
            // 若为剧集，同步级联更新所属子单集，确保单集不会泄漏到主页「继续观看 / Next Up」
            tx.execute(
                "UPDATE media_item SET is_nsfw = ?1, updated_at = ?2 WHERE parent_id = ?3",
                params![flag, now, item_id.0],
            )
            .db()?;
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 设置整个媒体源的 `is_nsfw` 隔离标记，并同步更新该源已入库的全部媒体条目（含所属剧集），返回受影响条目数。
    pub async fn set_source_nsfw(&self, source_id: SourceId, is_nsfw: bool) -> Result<u64> {
        let now = now_ms();
        let flag = i32::from(is_nsfw);
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let options_json: Option<String> = tx
                .query_row(
                    "SELECT options_json FROM source WHERE id = ?1",
                    params![source_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(options_json) = options_json else {
                return Err(FiraError::not_found(format!(
                    "source {source_id} not found"
                )));
            };
            let mut options: BTreeMap<String, String> =
                serde_json::from_str(&options_json).unwrap_or_default();
            if is_nsfw {
                options.insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
            } else {
                options.remove(IS_NSFW_OPTION_KEY);
            }
            let updated_options = serde_json::to_string(&options)
                .map_err(|e| FiraError::invalid(format!("serialize source options: {e}")))?;

            tx.execute(
                "UPDATE source SET is_nsfw = ?1, options_json = ?2 WHERE id = ?3",
                params![flag, updated_options, source_id.0],
            )
            .db()?;

            // 更新直接关联该源文件的媒体条目
            let direct = tx
                .execute(
                    "UPDATE media_item
                     SET is_nsfw = ?1, updated_at = ?2
                     WHERE id IN (
                         SELECT DISTINCT mif.item_id
                         FROM media_item_file mif
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         WHERE mf.source_id = ?3
                     )",
                    params![flag, now, source_id.0],
                )
                .db()?;

            // 同步更新对应剧集父条目
            let parents = tx
                .execute(
                    "UPDATE media_item
                     SET is_nsfw = ?1, updated_at = ?2
                     WHERE id IN (
                         SELECT DISTINCT ep.parent_id
                         FROM media_item ep
                         INNER JOIN media_item_file mif ON mif.item_id = ep.id
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         WHERE mf.source_id = ?3 AND ep.parent_id IS NOT NULL
                     )",
                    params![flag, now, source_id.0],
                )
                .db()?;

            tx.commit().db()?;
            Ok((direct + parents) as u64)
        })
        .await
    }

    /// 读取指定媒体源的 `is_nsfw` 标记。
    pub async fn get_source_nsfw(&self, source_id: SourceId) -> Result<bool> {
        self.read(move |conn| {
            let flag: Option<i32> = conn
                .query_row(
                    "SELECT COALESCE(is_nsfw, 0) FROM source WHERE id = ?1",
                    params![source_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            match flag {
                Some(v) => Ok(v != 0),
                None => Err(FiraError::not_found(format!(
                    "source {source_id} not found"
                ))),
            }
        })
        .await
    }

    /// 更新单个媒体条目的本地海报路径（供右侧 47.2% 裁剪海报写回使用）。
    pub async fn update_item_poster_path(
        &self,
        item_id: MediaItemId,
        poster_path: String,
    ) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            let affected = conn
                .execute(
                    "UPDATE media_item SET poster_path = ?1, updated_at = ?2 WHERE id = ?3",
                    params![poster_path, now, item_id.0],
                )
                .db()?;
            if affected == 0 {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            }
            Ok(())
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::credits::{CreditInput, CreditRole, LibraryFilter};
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo, WatchProgress};
    use fira_vfs::VfsPath;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        std::env::temp_dir().join(format!("fira_nsfw_{tag}_{}_{n}.sqlite", std::process::id()))
    }

    fn make_video(name: &str) -> ScannedVideo {
        ScannedVideo {
            path: VfsPath::parse(name).expect("path"),
            size: 500_000,
            mtime_ms: 1_000,
            parsed: parse_video_filename(name, None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mp4".into(),
                duration_ms: 3_600_000,
                width: Some(3840),
                height: Some(2160),
                hdr: HdrFormat::Hdr10,
                video_codec: Some("hevc".into()),
                ..VideoProbeInfo::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        }
    }

    #[tokio::test]
    async fn nsfw_items_never_leak_into_standard_library_home_search_or_stats() {
        let path = temp_db("isolation");
        let _ = std::fs::remove_file(&path);
        let lib = Library::open(&path).expect("open db");

        let sfw_src = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec!["/sfw".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add sfw source");

        let mut nsfw_opts = BTreeMap::new();
        nsfw_opts.insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
        let nsfw_src = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Private Vault".into(),
                addresses: vec!["/vault".into()],
                root_path: String::new(),
                credential_ref: None,
                options: nsfw_opts,
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add nsfw source");

        assert!(!lib.get_source_nsfw(sfw_src).await.expect("sfw flag"));
        assert!(lib.get_source_nsfw(nsfw_src).await.expect("nsfw flag"));

        lib.ingest_scanned_videos(sfw_src, vec![make_video("Inception (2010).mkv")])
            .await
            .expect("ingest sfw");
        lib.ingest_scanned_videos(
            nsfw_src,
            vec![
                make_video("SSIS-123-UC.mp4"),
                make_video("[Sub] Midnight OVA #01.mkv"),
            ],
        )
        .await
        .expect("ingest nsfw");

        // Record watch progress on an NSFW item to ensure it never leaks into Continue Watching or Stats
        let nsfw_items = lib
            .list_nsfw_media(NsfwLibraryFilter::default())
            .await
            .expect("list nsfw");
        assert_eq!(nsfw_items.len(), 2);

        let jav_item = nsfw_items
            .iter()
            .find(|i| i.summary.title.to_ascii_uppercase().contains("SSIS"))
            .expect("jav item");
        let ova_item = nsfw_items
            .iter()
            .find(|i| i.summary.title.contains("Midnight"))
            .expect("ova item");
        lib.upsert_nsfw_item_metadata(
            jav_item.summary.id,
            NsfwMetadataUpdate {
                is_nsfw: Some(true),
                release_code: Some("SSIS-123".into()),
                studio_name: Some("S1".into()),
                series_name: Some("Starlight".into()),
                tags: Some(NsfwTags {
                    subtitled_c: true,
                    uncensored_u: true,
                    subkind: NsfwSubKind::Jav,
                    ..NsfwTags::default()
                }),
            },
        )
        .await
        .expect("update jav meta");
        lib.upsert_nsfw_item_metadata(
            ova_item.summary.id,
            NsfwMetadataUpdate {
                is_nsfw: Some(true),
                release_code: None,
                studio_name: Some("Studio OVA".into()),
                series_name: None,
                tags: Some(NsfwTags {
                    subtitled_c: true,
                    uncensored_u: false,
                    subkind: NsfwSubKind::Ova,
                    ..NsfwTags::default()
                }),
            },
        )
        .await
        .expect("update ova meta");
        lib.upsert_item_credits(
            jav_item.summary.id,
            vec![CreditInput {
                name: "Performer Alpha".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Actor,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .expect("add actor");
        lib.save_watch_progress(WatchProgress {
            item_uid: jav_item.summary.uid.0.clone(),
            position_ms: 120_000,
            duration_ms: 3_600_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 5_000,
            ..WatchProgress::default()
        })
        .await
        .expect("save nsfw progress");

        // 1. Standard library queries MUST return ONLY SFW "Inception"
        let std_list = lib.list_media(None, 50, 0).await.expect("list_media");
        assert_eq!(std_list.len(), 1);
        assert_eq!(std_list[0].title, "Inception");

        let filtered = lib
            .list_items_filtered(LibraryFilter::default())
            .await
            .expect("list_items_filtered");
        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].title, "Inception");

        // 2. Standard search MUST NOT return NSFW items
        let search_nsfw = lib.search_media("SSIS", 20).await.expect("search SSIS");
        assert!(search_nsfw.is_empty());

        // 3. Continue Watching MUST NOT leak NSFW progress
        let cw = lib.list_continue_watching(20).await.expect("cw");
        assert!(cw.is_empty());

        // 4. Viewing Stats MUST NOT count NSFW items, watch time, or bytes
        let stats = lib.viewing_stats(10).await.expect("stats");
        assert_eq!(stats.total_movies, 1);
        assert_eq!(stats.total_watch_ms, 0);
        assert_eq!(stats.total_library_bytes, 500_000);
        assert!(stats.recent_watched.is_empty());

        // 5. Enrich queue MUST NOT pull NSFW items
        let enrich_queue = lib
            .list_items_needing_enrich(20)
            .await
            .expect("enrich queue");
        assert_eq!(enrich_queue.len(), 1);
        assert_eq!(enrich_queue[0].title, "Inception");

        // 6. Dedicated NSFW query filters & facets work accurately
        let by_code = lib
            .list_nsfw_media(NsfwLibraryFilter {
                query: Some("ssis-123".into()),
                ..NsfwLibraryFilter::default()
            })
            .await
            .expect("filter by code");
        assert_eq!(by_code.len(), 1);
        assert_eq!(by_code[0].release_code.as_deref(), Some("SSIS-123"));
        assert_eq!(by_code[0].actors, vec!["Performer Alpha"]);

        let by_actor = lib
            .list_nsfw_media(NsfwLibraryFilter {
                actor: Some("Performer Alpha".into()),
                uncensored_only: true,
                subtitled_only: true,
                ..NsfwLibraryFilter::default()
            })
            .await
            .expect("filter by actor");
        assert_eq!(by_actor.len(), 1);

        let ova_only = lib
            .list_nsfw_media(NsfwLibraryFilter {
                kind: Some("ova".into()),
                ..NsfwLibraryFilter::default()
            })
            .await
            .expect("filter ova");
        assert_eq!(ova_only.len(), 1);

        let facets = lib.list_nsfw_facets().await.expect("facets");
        assert_eq!(facets.total_items, 2);
        assert_eq!(facets.subtitled_count, 2);
        assert_eq!(facets.uncensored_count, 1);
        assert_eq!(facets.ova_count, 1);
        assert_eq!(facets.actors.len(), 1);
        assert_eq!(facets.actors[0].name, "Performer Alpha");
        assert_eq!(facets.studios.len(), 2);
        assert_eq!(facets.series.len(), 1);

        // 7. Toggling set_item_nsfw(false) moves item back to standard library
        lib.set_item_nsfw(jav_item.summary.id, false)
            .await
            .expect("unmark nsfw");
        assert_eq!(lib.list_media(None, 50, 0).await.expect("list").len(), 2);

        // 8. set_source_nsfw(true) moves it back to vault
        let affected = lib
            .set_source_nsfw(nsfw_src, true)
            .await
            .expect("source nsfw");
        assert!(affected >= 2);
        assert_eq!(lib.list_media(None, 50, 0).await.expect("list").len(), 1);

        let _ = std::fs::remove_file(&path);
    }
}
