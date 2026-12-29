// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 元数据刮削待确认队列（`enrich_candidate`）与刮削结果应用。

use crate::db::{DbResultExt, Library};
use crate::normalize::{search_keys, sort_key};
use crate::sync_store::enqueue_local_op;
use fira_sync::EntityKind;
use fira_types::{now_ms, FiraError, MediaItemId, MediaKind, MediaUid, Result, SourceId};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value as JsonValue};

/// 需要元数据补全的顶层影视条目摘要。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ItemForEnrich {
    /// 条目本机 ID。
    pub id: MediaItemId,
    /// 条目类型（`Movie` 或 `Series`）。
    pub kind: MediaKind,
    /// 当前标题。
    pub title: String,
    /// 当前原名（可选）。
    pub original_title: Option<String>,
    /// 当前年份（可选）。
    pub year: Option<i32>,
}

/// 带源文件路径与已有外部 ID 的待刮削条目摘要（供 TMM/fnOS 智能重解析批量刮削使用）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ItemForEnrichWithPath {
    /// 条目本机 ID。
    pub id: MediaItemId,
    /// 条目类型（`Movie` 或 `Series`）。
    pub kind: MediaKind,
    /// 当前标题。
    pub title: String,
    /// 当前原名（可选）。
    pub original_title: Option<String>,
    /// 当前年份（可选）。
    pub year: Option<i32>,
    /// 已绑定的 TMDB ID（如有）。
    pub tmdb_id: Option<i64>,
    /// 已绑定的 IMDb ID（如有）。
    pub imdb_id: Option<String>,
    /// 已绑定的 Bangumi ID（如有）。
    pub bangumi_id: Option<i64>,
    /// 所属媒体源 ID（如有）。
    pub source_id: Option<SourceId>,
    /// 代表文件路径（电影为自身文件，剧集为首集文件）。
    pub file_path: Option<String>,
    /// 条目是否带有本地 `.nfo` 元数据（为 `true` 时智能刮削绝不以文件名覆盖 NFO 标题）。
    #[serde(default)]
    pub has_local_nfo: bool,
}

/// 影片识别工作台（Match Workbench）的单行资料库记录。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MatchWorkbenchRow {
    /// 条目本机 ID。
    pub item_id: MediaItemId,
    /// 条目类型（`Movie` / `Series`）。
    pub kind: MediaKind,
    /// 当前标题。
    pub title: String,
    /// 当前原名（可选）。
    pub original_title: Option<String>,
    /// 当前年份（可选）。
    pub year: Option<i32>,
    /// 本地海报路径（如有）。
    pub poster_path: Option<String>,
    /// 已绑定的 TMDB ID（如有）。
    pub tmdb_id: Option<i64>,
    /// 已绑定的 IMDb ID（如有）。
    pub imdb_id: Option<String>,
    /// 已绑定的 Bangumi ID（如有）。
    pub bangumi_id: Option<i64>,
    /// 所属媒体源 ID（如有）。
    pub source_id: Option<SourceId>,
    /// 所属媒体源名称（如有）。
    pub source_name: Option<String>,
    /// 代表文件路径（电影为自身文件，剧集为首集文件）。
    pub file_path: Option<String>,
    /// 状态标识：`"unmatched"` | `"pending_review"` | `"missing_poster"` | `"matched"`。
    pub status: String,
    /// 置信度最高的待确认候选（如有）。
    pub top_candidate: Option<EnrichCandidateRecord>,
}

/// 写入待人工确认队列时的候选输入结构。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichCandidateInput {
    /// 提供方标识（`tmdb` / `bangumi`）。
    pub provider: String,
    /// 提供方条目 ID。
    pub provider_id: String,
    /// 候选主标题。
    pub title: String,
    /// 候选原名。
    pub original_title: Option<String>,
    /// 候选年份。
    pub year: Option<i32>,
    /// 候选简介。
    pub overview: Option<String>,
    /// 候选评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 候选远端海报 URL。
    pub poster_url: Option<String>,
    /// 候选远端剧照 URL。
    pub backdrop_url: Option<String>,
    /// 匹配置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

/// 持久化在 `enrich_candidate` 表中的候选记录。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichCandidateRecord {
    /// 候选记录主键 ID。
    pub id: i64,
    /// 关联的影视条目 ID。
    pub media_item_id: MediaItemId,
    /// 关联影视条目当前标题（便于待确认界面展示对比）。
    pub media_title: String,
    /// 关联影视条目类型。
    pub media_kind: MediaKind,
    /// 提供方标识（`tmdb` / `bangumi`）。
    pub provider: String,
    /// 提供方条目 ID。
    pub provider_id: String,
    /// 候选主标题。
    pub title: String,
    /// 候选原名。
    pub original_title: Option<String>,
    /// 候选年份。
    pub year: Option<i32>,
    /// 候选简介。
    pub overview: Option<String>,
    /// 候选评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 候选远端海报 URL。
    pub poster_url: Option<String>,
    /// 候选远端剧照 URL。
    pub backdrop_url: Option<String>,
    /// 匹配置信度（`0.0..=1.0`）。
    pub confidence: f32,
    /// 审核状态（`pending` / `accepted` / `dismissed`）。
    pub status: String,
    /// 创建时间（Unix 毫秒）。
    pub created_at: i64,
}

/// 单集刮削更新载荷（标题、分集剧情、剧照与评分）。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct EpisodeEnrichPayload {
    /// 季号（0 为特别篇）。
    pub season_no: u32,
    /// 集号。
    pub episode_no: u32,
    /// 分集标题。
    pub title: Option<String>,
    /// 分集原名。
    pub original_title: Option<String>,
    /// 分集剧情简介。
    pub overview: Option<String>,
    /// 缓存到本地的 WebP 分集封面/剧照路径（写入单集 `poster_path`）。
    #[serde(default)]
    pub poster_path: Option<String>,
    /// 缓存到本地的 WebP 分集剧照路径（写入单集 `backdrop_path`）。
    pub backdrop_path: Option<String>,
    /// 分集评分。
    pub rating: Option<f32>,
    /// 参考时长（毫秒，仅在原时长为 0 时补填）。
    pub duration_ms: Option<u64>,
}

/// 剧集 / 影片已绑定的外部元数据提供方 ID。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SeriesProviderIds {
    /// TMDB TV / Movie ID。
    pub tmdb_id: Option<i64>,
    /// Bangumi Subject ID。
    pub bangumi_id: Option<i64>,
    /// IMDb ID（如 `tt0816692`）。
    pub imdb_id: Option<String>,
}

/// 手动元数据覆盖与外部数据库 ID 绑定载荷（用于用户手动修正片名/简介/TMDB/Bangumi/IMDb 与 `overlay_json`，并参与跨设备同步）。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ManualMetadataOverride {
    /// 手动覆盖的主标题（`None` 表示保持不变）。
    pub title: Option<String>,
    /// 手动覆盖的原名（`None` 表示保持不变）。
    pub original_title: Option<String>,
    /// 手动覆盖的年份（`None` 表示保持不变）。
    pub year: Option<i32>,
    /// 手动覆盖的剧情简介（`None` 表示保持不变）。
    pub overview: Option<String>,
    /// 手动覆盖的评分（`None` 表示保持不变）。
    pub rating: Option<f32>,
    /// 手动绑定的 TMDB ID（`Some(Some(id))` 绑定，`Some(None)` 清除，`None` 保持不变）。
    pub tmdb_id: Option<Option<i64>>,
    /// 手动绑定的 Bangumi ID（`Some(Some(id))` 绑定，`Some(None)` 清除，`None` 保持不变）。
    pub bangumi_id: Option<Option<i64>>,
    /// 手动绑定的 IMDb ID（`Some(Some(id))` 绑定，`Some(None)` 清除，`None` 保持不变）。
    pub imdb_id: Option<Option<String>>,
    /// 额外写入 `media_item.overlay_json` 的 JSON 键值对（若为 JSON 对象则合并进已有 `overlay_json`）。
    pub overlay_json: Option<JsonValue>,
}

/// 将刮削元数据应用到 `media_item` 时的更新载荷。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct EnrichApplyPayload {
    /// 新主标题（为空时保留原标题）。
    pub title: Option<String>,
    /// 新原名（为空时保留原值）。
    pub original_title: Option<String>,
    /// 新年份。
    pub year: Option<i32>,
    /// 新简介。
    pub overview: Option<String>,
    /// 新评分。
    pub rating: Option<f32>,
    /// 本地 WebP 海报路径。
    pub poster_path: Option<String>,
    /// 本地 WebP 横幅剧照路径。
    pub backdrop_path: Option<String>,
    /// TMDB 数字 ID。
    pub tmdb_id: Option<i64>,
    /// Bangumi 数字条目 ID。
    pub bangumi_id: Option<i64>,
    /// 若通过待确认队列采纳，填写该候选 ID（将其标为 `accepted`，同条目其余待确认候选标为 `dismissed`）。
    pub accepted_candidate_id: Option<i64>,
    /// 是否显式允许覆写本地 `.nfo` 元数据与本地侧车海报/背景图（默认严格为 `false`，仅用户手动勾选覆写时置 `true`）。
    #[serde(default)]
    pub overwrite_local: bool,
}

impl Library {
    /// 列出尚需在线刮削补全的顶层电影与剧集条目。
    ///
    /// 严格本地优先策略：若条目已由本地 `.nfo` 填充核心字段与本地海报（剧集含全部分集剧情与缩略图），
    /// 即使没有 `tmdb_id`/`bangumi_id` 也不再发起在线刮削请求。
    pub async fn list_items_needing_enrich(&self, limit: u32) -> Result<Vec<ItemForEnrich>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.kind, m.title, m.original_title, m.year
                     FROM media_item m
                     WHERE m.kind IN ('movie', 'series')
                       AND COALESCE(m.is_nsfw, 0) = 0
                       AND NOT (COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 1
                                AND m.poster_path IS NOT NULL AND m.poster_path != '')
                       AND ((COALESCE(json_extract(m.overlay_json, '$.local_nfo'), 0) = 0
                             AND m.tmdb_id IS NULL AND m.bangumi_id IS NULL)
                            OR m.poster_path IS NULL OR m.poster_path = ''
                            OR (COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 0
                                AND (m.overview IS NULL OR m.overview = ''))
                            OR (m.kind = 'series'
                                AND COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 0
                                AND EXISTS (
                                SELECT 1 FROM media_item ep
                                WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                  AND COALESCE(json_extract(ep.overlay_json, '$.lock_data'), 0) = 0
                                  AND (ep.overview IS NULL OR ep.overview = ''
                                       OR ep.poster_path IS NULL OR ep.poster_path = ''
                                       OR (COALESCE(json_extract(ep.overlay_json, '$.local_nfo'), 0) = 0
                                           AND (ep.backdrop_path IS NULL OR ep.backdrop_path = '')))
                            )))
                     ORDER BY m.added_at DESC, m.id ASC
                     LIMIT ?1",
                )
                .db()?;
            let rows = stmt
                .query_map(params![i64::from(limit)], |r| {
                    let kind_str: String = r.get(1)?;
                    Ok(ItemForEnrich {
                        id: MediaItemId(r.get(0)?),
                        kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        title: r.get(2)?,
                        original_title: r.get(3)?,
                        year: r.get(4)?,
                    })
                })
                .db()?;

            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 批量写入或更新某条影视的待确认刮削候选，返回写入条数。
    pub async fn save_enrich_candidates(
        &self,
        media_item_id: MediaItemId,
        candidates: Vec<EnrichCandidateInput>,
    ) -> Result<usize> {
        if candidates.is_empty() {
            return Ok(0);
        }
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let now = now_ms();
            let mut saved = 0usize;
            for cand in candidates {
                tx.execute(
                    "INSERT INTO enrich_candidate
                     (media_item_id, provider, provider_id, title, original_title, year, overview,
                      rating, poster_url, backdrop_url, confidence, status, created_at)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, 'pending', ?12)
                     ON CONFLICT(media_item_id, provider, provider_id) DO UPDATE SET
                       title = excluded.title,
                       original_title = excluded.original_title,
                       year = excluded.year,
                       overview = excluded.overview,
                       rating = excluded.rating,
                       poster_url = excluded.poster_url,
                       backdrop_url = excluded.backdrop_url,
                       confidence = excluded.confidence,
                       status = 'pending',
                       created_at = excluded.created_at",
                    params![
                        media_item_id.0,
                        cand.provider,
                        cand.provider_id,
                        cand.title,
                        cand.original_title,
                        cand.year,
                        cand.overview,
                        cand.rating.map(f64::from),
                        cand.poster_url,
                        cand.backdrop_url,
                        f64::from(cand.confidence),
                        now,
                    ],
                )
                .db()?;
                saved += 1;
            }
            tx.commit().db()?;
            Ok(saved)
        })
        .await
    }

    /// 列出刮削候选队列（默认仅 `pending`，按置信度倒序）。
    pub async fn list_enrich_candidates(
        &self,
        status: Option<&str>,
        limit: u32,
    ) -> Result<Vec<EnrichCandidateRecord>> {
        let status_owned = status.unwrap_or("pending").to_string();
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT c.id, c.media_item_id, m.title, m.kind, c.provider, c.provider_id,
                            c.title, c.original_title, c.year, c.overview, c.rating,
                            c.poster_url, c.backdrop_url, c.confidence, c.status, c.created_at
                     FROM enrich_candidate c
                     INNER JOIN media_item m ON m.id = c.media_item_id
                     WHERE c.status = ?1
                       AND COALESCE(m.is_nsfw, 0) = 0
                     ORDER BY c.confidence DESC, c.created_at DESC, c.id ASC
                     LIMIT ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(params![status_owned, i64::from(limit)], map_candidate_row)
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 按主键读取单条刮削候选记录。
    pub async fn get_enrich_candidate(&self, candidate_id: i64) -> Result<EnrichCandidateRecord> {
        self.read(move |conn| {
            conn.query_row(
                "SELECT c.id, c.media_item_id, m.title, m.kind, c.provider, c.provider_id,
                        c.title, c.original_title, c.year, c.overview, c.rating,
                        c.poster_url, c.backdrop_url, c.confidence, c.status, c.created_at
                 FROM enrich_candidate c
                 INNER JOIN media_item m ON m.id = c.media_item_id
                 WHERE c.id = ?1",
                params![candidate_id],
                map_candidate_row,
            )
            .optional()
            .db()?
            .ok_or_else(|| {
                FiraError::not_found(format!("enrich candidate {candidate_id} not found"))
            })
        })
        .await
    }

    /// 忽略单条待确认刮削候选（标记状态为 `dismissed`）。
    pub async fn dismiss_enrich_candidate(&self, candidate_id: i64) -> Result<()> {
        self.write(move |conn| {
            let affected = conn
                .execute(
                    "UPDATE enrich_candidate SET status = 'dismissed' WHERE id = ?1",
                    params![candidate_id],
                )
                .db()?;
            if affected == 0 {
                return Err(FiraError::not_found(format!(
                    "enrich candidate {candidate_id} not found"
                )));
            }
            Ok(())
        })
        .await
    }

    /// 将刮削得到的元数据写回 `media_item`，刷新 FTS5 `search_index` 搜索键，并更新对应候选状态。
    ///
    /// 严格本地优先策略：当 `payload.overwrite_local == false` 时，绝不覆写任何本地 `.nfo` 填充字段
    /// 或本地侧车海报/背景图，仅对严格 `NULL`/空字符串字段补空；当 `payload.overwrite_local == true`
    /// 时允许覆盖并写入 `overlay_json.manual_overwrite = true` 以防后续重扫回退。
    pub async fn apply_enrich_metadata(
        &self,
        item_id: MediaItemId,
        payload: EnrichApplyPayload,
    ) -> Result<()> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            struct ExistingEnrichRow {
                uid: String,
                title: String,
                original_title: Option<String>,
                sort_title: String,
                year: Option<i32>,
                overview: Option<String>,
                rating: Option<f64>,
                poster_path: Option<String>,
                backdrop_path: Option<String>,
                tmdb_id: Option<i64>,
                bangumi_id: Option<i64>,
                overlay_json: String,
            }
            let existing: Option<ExistingEnrichRow> = tx
                .query_row(
                    "SELECT uid, title, original_title, sort_title, year, overview, rating,
                            poster_path, backdrop_path, tmdb_id, bangumi_id, overlay_json
                     FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        Ok(ExistingEnrichRow {
                            uid: r.get(0)?,
                            title: r.get(1)?,
                            original_title: r.get(2)?,
                            sort_title: r.get(3)?,
                            year: r.get(4)?,
                            overview: r.get(5)?,
                            rating: r.get(6)?,
                            poster_path: r.get(7)?,
                            backdrop_path: r.get(8)?,
                            tmdb_id: r.get(9)?,
                            bangumi_id: r.get(10)?,
                            overlay_json: r.get(11)?,
                        })
                    },
                )
                .optional()
                .db()?;

            let Some(row) = existing else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };

            let mut overlay_obj = serde_json::from_str::<JsonValue>(&row.overlay_json)
                .ok()
                .and_then(|v| v.as_object().cloned())
                .unwrap_or_default();
            let has_local_nfo = overlay_obj
                .get("local_nfo")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let has_lock_data = overlay_obj
                .get("lock_data")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let has_local_poster = overlay_obj
                .get("local_poster")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let has_local_backdrop = overlay_obj
                .get("local_backdrop")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let has_manual_overwrite = overlay_obj
                .get("manual_overwrite")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let local_fields: std::collections::HashSet<String> = overlay_obj
                .get("local_fields")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default();
            let manual_fields: std::collections::HashSet<String> = overlay_obj
                .get("manual_fields")
                .and_then(|v| v.as_array())
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default();
            let overwrite = payload.overwrite_local;

            fn non_empty_str(opt: &Option<String>) -> Option<&str> {
                opt.as_deref().map(str::trim).filter(|s| !s.is_empty())
            }
            fn is_local_art_path(p: Option<&str>) -> bool {
                p.is_some_and(|s| !s.starts_with("http://") && !s.starts_with("https://"))
            }
            let protect_field = |field: &str, has_existing: bool| -> bool {
                !overwrite
                    && (has_lock_data
                        || manual_fields.contains(field)
                        || (has_existing
                            && (has_local_nfo
                                || has_manual_overwrite
                                || local_fields.contains(field))))
            };

            let cleaned_title = payload
                .title
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let final_title = if protect_field("title", !row.title.trim().is_empty()) {
                row.title.as_str()
            } else {
                cleaned_title.unwrap_or(row.title.as_str())
            };

            let cleaned_original = payload
                .original_title
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let existing_orig = non_empty_str(&row.original_title);
            let final_original = if protect_field("original_title", existing_orig.is_some()) {
                existing_orig
            } else {
                cleaned_original.or(existing_orig)
            };

            let final_sort = if !overwrite
                && (has_lock_data
                    || local_fields.contains("sort_title")
                    || manual_fields.contains("title")
                    || ((has_local_nfo || has_manual_overwrite)
                        && !row.sort_title.trim().is_empty()))
            {
                row.sort_title.clone()
            } else {
                sort_key(final_title)
            };

            let final_year = if protect_field("year", row.year.is_some()) {
                row.year
            } else {
                payload.year.or(row.year)
            };

            let cleaned_overview = payload
                .overview
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let existing_overview = non_empty_str(&row.overview);
            let final_overview = if protect_field("overview", existing_overview.is_some()) {
                existing_overview
            } else {
                cleaned_overview.or(existing_overview)
            };

            let final_rating = if protect_field("rating", row.rating.is_some()) {
                row.rating
            } else {
                payload.rating.map(f64::from).or(row.rating)
            };

            let cleaned_poster = payload
                .poster_path
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let existing_poster = non_empty_str(&row.poster_path);
            let poster_protected = !overwrite
                && is_local_art_path(existing_poster)
                && (has_lock_data
                    || has_local_poster
                    || has_local_nfo
                    || local_fields.contains("poster"));
            let final_poster = if poster_protected {
                existing_poster
            } else {
                cleaned_poster.or(existing_poster)
            };

            let cleaned_backdrop = payload
                .backdrop_path
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let existing_backdrop = non_empty_str(&row.backdrop_path);
            let backdrop_protected = !overwrite
                && is_local_art_path(existing_backdrop)
                && (has_lock_data
                    || has_local_backdrop
                    || has_local_nfo
                    || local_fields.contains("backdrop"));
            let final_backdrop = if backdrop_protected {
                existing_backdrop
            } else {
                cleaned_backdrop.or(existing_backdrop)
            };

            let final_tmdb = if protect_field("tmdb_id", row.tmdb_id.is_some()) {
                row.tmdb_id
            } else {
                payload.tmdb_id.or(row.tmdb_id)
            };
            let final_bangumi = if protect_field("bangumi_id", row.bangumi_id.is_some()) {
                row.bangumi_id
            } else {
                payload.bangumi_id.or(row.bangumi_id)
            };

            let now = now_ms();
            let item_uid = row.uid;

            tx.execute(
                "UPDATE media_item SET
                    title = ?1,
                    original_title = ?2,
                    sort_title = ?3,
                    year = ?4,
                    overview = ?5,
                    rating = ?6,
                    poster_path = ?7,
                    backdrop_path = ?8,
                    tmdb_id = ?9,
                    bangumi_id = ?10,
                    updated_at = ?11
                 WHERE id = ?12",
                params![
                    final_title,
                    final_original,
                    final_sort,
                    final_year,
                    final_overview,
                    final_rating,
                    final_poster,
                    final_backdrop,
                    final_tmdb,
                    final_bangumi,
                    now,
                    item_id.0,
                ],
            )
            .db()?;

            if overwrite {
                overlay_obj.insert("manual_overwrite".to_string(), json!(true));
                let overlay_val = JsonValue::Object(overlay_obj.clone());
                let overlay_str = serde_json::to_string(&overlay_val)
                    .map_err(|e| FiraError::internal(format!("encode overlay_json: {e}")))?;
                tx.execute(
                    "UPDATE media_item SET overlay_json = ?1, updated_at = ?2 WHERE id = ?3",
                    params![overlay_str, now, item_id.0],
                )
                .db()?;
            }

            // 刷新 FTS5 搜索索引，使新刮削出的中英文片名立即可被拼音/简繁/全文检索命中。
            tx.execute(
                "DELETE FROM search_index WHERE item_id = ?1",
                params![item_id.0],
            )
            .db()?;
            let mut parts: Vec<&str> = vec![final_title];
            if let Some(orig) = final_original {
                parts.push(orig);
            }
            let keys = search_keys(&parts);
            tx.execute(
                "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
                params![item_id.0, final_title, keys],
            )
            .db()?;

            // 同步更新该条目的待确认候选状态。
            if let Some(cid) = payload.accepted_candidate_id {
                tx.execute(
                    "UPDATE enrich_candidate SET status = 'accepted'
                     WHERE id = ?1 AND media_item_id = ?2",
                    params![cid, item_id.0],
                )
                .db()?;
                tx.execute(
                    "UPDATE enrich_candidate SET status = 'dismissed'
                     WHERE media_item_id = ?1 AND id != ?2 AND status = 'pending'",
                    params![item_id.0, cid],
                )
                .db()?;

                // 用户手动采纳候选匹配属于人工绑定：记录到 overlay_json 并入队跨设备同步。
                overlay_obj.insert("manual_match".to_string(), json!(true));
                if overwrite {
                    overlay_obj.insert("manual_overwrite".to_string(), json!(true));
                }
                if let Some(tid) = final_tmdb {
                    overlay_obj.insert("tmdb_id".to_string(), json!(tid));
                }
                if let Some(bid) = final_bangumi {
                    overlay_obj.insert("bangumi_id".to_string(), json!(bid));
                }
                let overlay_val = JsonValue::Object(overlay_obj);
                let overlay_str = serde_json::to_string(&overlay_val)
                    .map_err(|e| FiraError::internal(format!("encode overlay_json: {e}")))?;
                tx.execute(
                    "UPDATE media_item SET overlay_json = ?1, updated_at = ?2 WHERE id = ?3",
                    params![overlay_str, now, item_id.0],
                )
                .db()?;

                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "overlay_json",
                    Some(overlay_val),
                )?;
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "title",
                    Some(json!(final_title)),
                )?;
                if let Some(o) = final_original {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "original_title",
                        Some(json!(o)),
                    )?;
                }
                if let Some(y) = final_year {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "year",
                        Some(json!(y)),
                    )?;
                }
                if let Some(ov) = final_overview {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "overview",
                        Some(json!(ov)),
                    )?;
                }
                if let Some(r) = final_rating {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "rating",
                        Some(json!(r)),
                    )?;
                }
                if let Some(tid) = final_tmdb {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "tmdb_id",
                        Some(json!(tid)),
                    )?;
                }
                if let Some(bid) = final_bangumi {
                    enqueue_local_op(
                        &tx,
                        EntityKind::MediaOverlay,
                        &item_uid,
                        "bangumi_id",
                        Some(json!(bid)),
                    )?;
                }
            } else {
                if let Some(tid) = payload.tmdb_id {
                    tx.execute(
                        "UPDATE enrich_candidate SET status = 'accepted'
                         WHERE media_item_id = ?1 AND provider = 'tmdb' AND provider_id = ?2",
                        params![item_id.0, tid.to_string()],
                    )
                    .db()?;
                }
                if let Some(bid) = payload.bangumi_id {
                    tx.execute(
                        "UPDATE enrich_candidate SET status = 'accepted'
                         WHERE media_item_id = ?1 AND provider = 'bangumi' AND provider_id = ?2",
                        params![item_id.0, bid.to_string()],
                    )
                    .db()?;
                }
                tx.execute(
                    "UPDATE enrich_candidate SET status = 'dismissed'
                     WHERE media_item_id = ?1 AND status = 'pending'",
                    params![item_id.0],
                )
                .db()?;
            }

            // 外部 ID 绑定/重关联后立即幂等回放此前按 canonical UID 暂存的同步字段。
            let _ = crate::sync_store::replay_pending_for_media_id_tx(&tx, item_id.0, now)?;

            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 读取指定条目的 `overlay_json` 手动元数据覆盖对象。
    pub async fn get_item_overlay_json(&self, item_id: MediaItemId) -> Result<JsonValue> {
        self.read(move |conn| {
            let raw: Option<String> = conn
                .query_row(
                    "SELECT overlay_json FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(raw) = raw else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };
            Ok(serde_json::from_str(&raw).unwrap_or_else(|_| json!({})))
        })
        .await
    }

    /// 读取指定条目的 `overlay_json` 与数据库级 `is_nsfw` 标记（供播放器隐私门禁与 Zero-FRB 查询复用）。
    pub async fn get_item_overlay_and_nsfw(
        &self,
        item_id: MediaItemId,
    ) -> Result<(JsonValue, bool)> {
        self.read(move |conn| {
            let row: Option<(String, i32)> = conn
                .query_row(
                    "SELECT COALESCE(overlay_json, '{}'), COALESCE(is_nsfw, 0)
                     FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .db()?;
            let Some((raw, is_nsfw)) = row else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };
            let val: JsonValue = serde_json::from_str(&raw).unwrap_or_else(|_| json!({}));
            let adult_flag = val.get("adult").and_then(JsonValue::as_bool) == Some(true)
                || val.get("is_nsfw").and_then(JsonValue::as_bool) == Some(true);
            Ok((val, is_nsfw != 0 || adult_flag))
        })
        .await
    }

    /// 写入手动元数据覆盖与外部数据库 ID 绑定（`overlay_json` / `tmdb_id` / `bangumi_id` / `imdb_id`），
    /// 刷新 FTS5 搜索索引，并追加 [`EntityKind::MediaOverlay`] 跨设备同步操作。
    pub async fn set_manual_metadata_override(
        &self,
        item_id: MediaItemId,
        override_data: ManualMetadataOverride,
    ) -> Result<()> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            struct ExistingOverlayRow {
                uid: String,
                title: String,
                original_title: Option<String>,
                year: Option<i32>,
                overview: Option<String>,
                rating: Option<f64>,
                tmdb_id: Option<i64>,
                imdb_id: Option<String>,
                bangumi_id: Option<i64>,
                overlay_json: String,
            }
            let existing: Option<ExistingOverlayRow> = tx
                .query_row(
                    "SELECT uid, title, original_title, year, overview, rating,
                            tmdb_id, imdb_id, bangumi_id, overlay_json
                     FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        Ok(ExistingOverlayRow {
                            uid: r.get(0)?,
                            title: r.get(1)?,
                            original_title: r.get(2)?,
                            year: r.get(3)?,
                            overview: r.get(4)?,
                            rating: r.get(5)?,
                            tmdb_id: r.get(6)?,
                            imdb_id: r.get(7)?,
                            bangumi_id: r.get(8)?,
                            overlay_json: r.get(9)?,
                        })
                    },
                )
                .optional()
                .db()?;

            let Some(ExistingOverlayRow {
                uid: item_uid,
                title: existing_title,
                original_title: existing_original,
                year: existing_year,
                overview: existing_overview,
                rating: existing_rating,
                tmdb_id: existing_tmdb,
                imdb_id: existing_imdb,
                bangumi_id: existing_bangumi,
                overlay_json: existing_overlay_raw,
            }) = existing
            else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };

            let new_title = override_data
                .title
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
            let final_title = new_title.as_deref().unwrap_or(&existing_title);

            // `Some("")` / `Some("   ")` 显式清空 `original_title`，`None` 保持原值不变。
            let normalized_original_override: Option<Option<String>> =
                override_data.original_title.as_deref().map(|s| {
                    let trimmed = s.trim();
                    (!trimmed.is_empty()).then(|| trimmed.to_string())
                });
            let final_original = match &normalized_original_override {
                Some(opt) => opt.as_deref(),
                None => existing_original.as_deref(),
            };

            let final_year = override_data.year.or(existing_year);
            let final_overview = override_data
                .overview
                .as_deref()
                .or(existing_overview.as_deref());
            let final_rating = override_data.rating.map(f64::from).or(existing_rating);

            let final_tmdb = match override_data.tmdb_id {
                Some(v) => v,
                None => existing_tmdb,
            };
            let final_bangumi = match override_data.bangumi_id {
                Some(v) => v,
                None => existing_bangumi,
            };
            let normalized_imdb_override = override_data.imdb_id.as_ref().map(|opt| {
                opt.as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
            });
            let final_imdb = match &normalized_imdb_override {
                Some(v) => v.as_deref(),
                None => existing_imdb.as_deref(),
            };

            let mut edited_fields: Vec<&'static str> = Vec::new();
            if new_title.is_some() {
                edited_fields.push("title");
            }
            if normalized_original_override.is_some() {
                edited_fields.push("original_title");
            }
            if override_data.year.is_some() {
                edited_fields.push("year");
            }
            if override_data.overview.is_some() {
                edited_fields.push("overview");
            }
            if override_data.rating.is_some() {
                edited_fields.push("rating");
            }
            if override_data.tmdb_id.is_some() {
                edited_fields.push("tmdb_id");
            }
            if override_data.bangumi_id.is_some() {
                edited_fields.push("bangumi_id");
            }
            if normalized_imdb_override.is_some() {
                edited_fields.push("imdb_id");
            }

            let mut overlay_val = serde_json::from_str::<JsonValue>(&existing_overlay_raw)
                .unwrap_or_else(|_| json!({}));
            if let Some(ref patch) = override_data.overlay_json {
                match (&mut overlay_val, patch) {
                    (JsonValue::Object(dst), JsonValue::Object(src)) => {
                        for (k, v) in src {
                            dst.insert(k.clone(), v.clone());
                        }
                    }
                    (_, other) => {
                        overlay_val = other.clone();
                    }
                }
            }
            let overlay_modified =
                override_data.overlay_json.is_some() || !edited_fields.is_empty();
            if !edited_fields.is_empty() {
                if !overlay_val.is_object() {
                    overlay_val = json!({});
                }
                if let Some(obj) = overlay_val.as_object_mut() {
                    obj.insert("manual_overwrite".to_string(), json!(true));
                    let mut fields: std::collections::BTreeSet<String> = obj
                        .get("manual_fields")
                        .and_then(|v| v.as_array())
                        .map(|arr| {
                            arr.iter()
                                .filter_map(|v| v.as_str().map(str::to_string))
                                .collect()
                        })
                        .unwrap_or_default();
                    for f in &edited_fields {
                        fields.insert((*f).to_string());
                    }
                    obj.insert(
                        "manual_fields".to_string(),
                        json!(fields.into_iter().collect::<Vec<_>>()),
                    );
                }
            }
            let overlay_str = serde_json::to_string(&overlay_val)
                .map_err(|e| FiraError::internal(format!("encode overlay_json: {e}")))?;

            let sort = sort_key(final_title);
            let now = now_ms();
            tx.execute(
                "UPDATE media_item SET
                    title = ?1,
                    original_title = ?2,
                    sort_title = ?3,
                    year = ?4,
                    overview = ?5,
                    rating = ?6,
                    tmdb_id = ?7,
                    imdb_id = ?8,
                    bangumi_id = ?9,
                    overlay_json = ?10,
                    updated_at = ?11
                 WHERE id = ?12",
                params![
                    final_title,
                    final_original,
                    sort,
                    final_year,
                    final_overview,
                    final_rating,
                    final_tmdb,
                    final_imdb,
                    final_bangumi,
                    overlay_str,
                    now,
                    item_id.0,
                ],
            )
            .db()?;

            if new_title.is_some() || normalized_original_override.is_some() {
                tx.execute(
                    "DELETE FROM search_index WHERE item_id = ?1",
                    params![item_id.0],
                )
                .db()?;
                let mut parts: Vec<&str> = vec![final_title];
                if let Some(orig) = final_original {
                    parts.push(orig);
                }
                let keys = search_keys(&parts);
                tx.execute(
                    "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
                    params![item_id.0, final_title, keys],
                )
                .db()?;
            }

            if let Some(ref t) = new_title {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "title",
                    Some(json!(t)),
                )?;
            }
            if let Some(ref opt_orig) = normalized_original_override {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "original_title",
                    Some(json!(opt_orig)),
                )?;
            }
            if let Some(y) = override_data.year {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "year",
                    Some(json!(y)),
                )?;
            }
            if let Some(ref ov) = override_data.overview {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "overview",
                    Some(json!(ov)),
                )?;
            }
            if let Some(r) = override_data.rating {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "rating",
                    Some(json!(f64::from(r))),
                )?;
            }
            if let Some(tid) = override_data.tmdb_id {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "tmdb_id",
                    Some(json!(tid)),
                )?;
            }
            if let Some(bid) = override_data.bangumi_id {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "bangumi_id",
                    Some(json!(bid)),
                )?;
            }
            if let Some(ref iid) = normalized_imdb_override {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "imdb_id",
                    Some(json!(iid)),
                )?;
            }
            if overlay_modified {
                enqueue_local_op(
                    &tx,
                    EntityKind::MediaOverlay,
                    &item_uid,
                    "overlay_json",
                    Some(overlay_val),
                )?;
            }

            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 读取指定剧集已绑定的 TMDB / Bangumi 外部 ID。
    pub async fn get_series_provider_ids(
        &self,
        series_id: MediaItemId,
    ) -> Result<SeriesProviderIds> {
        self.read(move |conn| {
            let row = conn
                .query_row(
                    "SELECT tmdb_id, bangumi_id, imdb_id FROM media_item WHERE id = ?1",
                    params![series_id.0],
                    |r| {
                        Ok(SeriesProviderIds {
                            tmdb_id: r.get(0)?,
                            bangumi_id: r.get(1)?,
                            imdb_id: r.get(2)?,
                        })
                    },
                )
                .optional()
                .db()?;
            Ok(row.unwrap_or_default())
        })
        .await
    }

    /// 批量将分集标题、分集剧情简介（`overview`）、剧照与评分写回指定剧集下的子集条目（默认严格不覆写本地 NFO/侧车图）。
    pub async fn apply_episode_enrich_batch(
        &self,
        series_id: MediaItemId,
        updates: Vec<EpisodeEnrichPayload>,
    ) -> Result<u32> {
        self.apply_episode_enrich_batch_with_options(series_id, updates, false)
            .await
    }

    /// 批量将分集元数据写回指定剧集下的子集条目；当 `overwrite_local == false` 时仅补填严格空字段，
    /// 绝不覆写本地单集 `.nfo` 字段或本地 `<ep_stem>-thumb.*` 侧车图。
    pub async fn apply_episode_enrich_batch_with_options(
        &self,
        series_id: MediaItemId,
        updates: Vec<EpisodeEnrichPayload>,
        overwrite_local: bool,
    ) -> Result<u32> {
        if updates.is_empty() {
            return Ok(0);
        }
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            struct ExistingEpRow {
                id: i64,
                season_no: u32,
                episode_no: u32,
                title: String,
                original_title: Option<String>,
                overview: Option<String>,
                rating: Option<f64>,
                poster_path: Option<String>,
                backdrop_path: Option<String>,
                overlay_json: String,
            }
            let mut ep_rows: Vec<ExistingEpRow> = Vec::new();
            {
                let mut stmt = tx
                    .prepare(
                        "SELECT id, COALESCE(season_no, 1), COALESCE(episode_no, 0),
                                title, original_title, overview, rating,
                                poster_path, backdrop_path, overlay_json
                         FROM media_item
                         WHERE parent_id = ?1 AND kind = 'episode'",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![series_id.0], |r| {
                        Ok(ExistingEpRow {
                            id: r.get(0)?,
                            season_no: r.get(1)?,
                            episode_no: r.get(2)?,
                            title: r.get(3)?,
                            original_title: r.get(4)?,
                            overview: r.get(5)?,
                            rating: r.get(6)?,
                            poster_path: r.get(7)?,
                            backdrop_path: r.get(8)?,
                            overlay_json: r.get(9)?,
                        })
                    })
                    .db()?;
                for row in rows {
                    ep_rows.push(row.db()?);
                }
            }
            if ep_rows.is_empty() {
                return Ok(0);
            }

            let distinct_positive_seasons: std::collections::HashSet<u32> = ep_rows
                .iter()
                .filter_map(|r| (r.season_no > 0).then_some(r.season_no))
                .collect();
            let single_season = distinct_positive_seasons.len() == 1;

            let now = now_ms();
            let mut updated_count = 0u32;

            for ep in ep_rows {
                if ep.episode_no == 0 {
                    continue;
                }
                let matched = updates
                    .iter()
                    .find(|u| u.season_no == ep.season_no && u.episode_no == ep.episode_no)
                    .or_else(|| {
                        if single_season && ep.season_no > 0 {
                            updates
                                .iter()
                                .find(|u| u.season_no == 1 && u.episode_no == ep.episode_no)
                        } else {
                            None
                        }
                    });

                let Some(u) = matched else {
                    continue;
                };

                let mut overlay_obj = serde_json::from_str::<JsonValue>(&ep.overlay_json)
                    .ok()
                    .and_then(|v| v.as_object().cloned())
                    .unwrap_or_default();
                let has_local_nfo = overlay_obj
                    .get("local_nfo")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                let has_lock_data = overlay_obj
                    .get("lock_data")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                let has_local_poster = overlay_obj
                    .get("local_poster")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                let has_local_backdrop = overlay_obj
                    .get("local_backdrop")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(false);
                let local_fields: std::collections::HashSet<String> = overlay_obj
                    .get("local_fields")
                    .and_then(|v| v.as_array())
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|v| v.as_str().map(str::to_string))
                            .collect()
                    })
                    .unwrap_or_default();

                fn non_empty(opt: &Option<String>) -> Option<&str> {
                    opt.as_deref().map(str::trim).filter(|s| !s.is_empty())
                }
                fn is_local_art(p: Option<&str>) -> bool {
                    p.is_some_and(|s| !s.starts_with("http://") && !s.starts_with("https://"))
                }
                let protect = |field: &str, has_existing: bool| -> bool {
                    !overwrite_local
                        && (has_lock_data
                            || (has_existing && (has_local_nfo || local_fields.contains(field))))
                };

                let cleaned_title = u.title.as_deref().map(str::trim).filter(|s| !s.is_empty());
                let final_title = if protect("title", !ep.title.trim().is_empty()) {
                    ep.title.as_str()
                } else {
                    cleaned_title.unwrap_or(ep.title.as_str())
                };

                let cleaned_orig = u
                    .original_title
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                let existing_orig = non_empty(&ep.original_title);
                let final_orig = if protect("original_title", existing_orig.is_some()) {
                    existing_orig
                } else {
                    cleaned_orig.or(existing_orig)
                };

                let cleaned_overview = u
                    .overview
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                let existing_overview = non_empty(&ep.overview);
                let final_overview = if protect("overview", existing_overview.is_some()) {
                    existing_overview
                } else {
                    cleaned_overview.or(existing_overview)
                };

                let final_rating = if protect("rating", ep.rating.is_some()) {
                    ep.rating
                } else {
                    u.rating.map(f64::from).or(ep.rating)
                };

                let cleaned_backdrop = u
                    .backdrop_path
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                let cleaned_poster = u
                    .poster_path
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .or(cleaned_backdrop);

                let existing_poster = non_empty(&ep.poster_path);
                let poster_protected = !overwrite_local
                    && is_local_art(existing_poster)
                    && (has_lock_data || has_local_poster || has_local_nfo);
                let final_poster = if poster_protected {
                    existing_poster
                } else {
                    cleaned_poster.or(existing_poster)
                };

                let existing_backdrop = non_empty(&ep.backdrop_path);
                let backdrop_protected = !overwrite_local
                    && is_local_art(existing_backdrop)
                    && (has_lock_data || has_local_backdrop || has_local_nfo);
                let final_backdrop = if backdrop_protected {
                    existing_backdrop
                } else {
                    cleaned_backdrop.or(existing_backdrop)
                };

                if cleaned_title.is_none()
                    && cleaned_overview.is_none()
                    && cleaned_backdrop.is_none()
                    && cleaned_poster.is_none()
                    && u.rating.is_none()
                {
                    continue;
                }

                let sort = sort_key(final_title);
                tx.execute(
                    "UPDATE media_item SET
                        title = ?1,
                        original_title = ?2,
                        sort_title = ?3,
                        overview = ?4,
                        rating = ?5,
                        poster_path = ?6,
                        backdrop_path = ?7,
                        duration_ms = CASE WHEN duration_ms = 0 AND ?8 IS NOT NULL THEN ?8 ELSE duration_ms END,
                        updated_at = ?9
                     WHERE id = ?10",
                    params![
                        final_title,
                        final_orig,
                        sort,
                        final_overview,
                        final_rating,
                        final_poster,
                        final_backdrop,
                        u.duration_ms.map(|d| d as i64),
                        now,
                        ep.id,
                    ],
                )
                .db()?;

                if overwrite_local {
                    overlay_obj.insert("manual_overwrite".to_string(), json!(true));
                    if let Ok(overlay_str) = serde_json::to_string(&JsonValue::Object(overlay_obj))
                    {
                        tx.execute(
                            "UPDATE media_item SET overlay_json = ?1, updated_at = ?2 WHERE id = ?3",
                            params![overlay_str, now, ep.id],
                        )
                        .db()?;
                    }
                }

                // 同步刷新该单集的 FTS5 索引（支持按单集标题检索）
                let mut parts: Vec<&str> = vec![final_title];
                if let Some(o) = final_orig {
                    parts.push(o);
                }
                let keys = search_keys(&parts);
                tx.execute("DELETE FROM search_index WHERE item_id = ?1", params![ep.id])
                    .db()?;
                tx.execute(
                    "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
                    params![ep.id, final_title, keys],
                )
                .db()?;

                updated_count += 1;
            }

            tx.commit().db()?;
            Ok(updated_count)
        })
        .await
    }

    /// 按媒体源（可选）列出尚需在线刮削补全的顶层电影与剧集，附带代表文件路径以供 `smart_parser` 重解析。
    pub async fn list_items_needing_enrich_for_source(
        &self,
        source_id: Option<SourceId>,
        limit: u32,
    ) -> Result<Vec<ItemForEnrichWithPath>> {
        let sid_filter = source_id.map(|s| s.0);
        let lim = i64::from(limit.clamp(1, 1000));
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.kind, m.title, m.original_title, m.year,
                            m.tmdb_id, m.imdb_id, m.bangumi_id,
                            COALESCE(
                                (SELECT mf.source_id FROM media_item_file mif
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE mif.item_id = m.id
                                 ORDER BY mif.file_id ASC LIMIT 1),
                                (SELECT mf.source_id FROM media_item ep
                                 JOIN media_item_file mif ON mif.item_id = ep.id
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                 ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                                 LIMIT 1)
                            ) AS rep_source_id,
                            COALESCE(
                                (SELECT mf.path FROM media_item_file mif
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE mif.item_id = m.id
                                 ORDER BY mif.file_id ASC LIMIT 1),
                                (SELECT mf.path FROM media_item ep
                                 JOIN media_item_file mif ON mif.item_id = ep.id
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                 ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                                 LIMIT 1)
                            ) AS rep_file_path,
                            COALESCE(json_extract(m.overlay_json, '$.local_nfo'), 0) AS has_local_nfo
                     FROM media_item m
                     WHERE m.kind IN ('movie', 'series')
                       AND COALESCE(m.is_nsfw, 0) = 0
                       AND NOT (COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 1
                                AND m.poster_path IS NOT NULL AND m.poster_path != '')
                       AND ((COALESCE(json_extract(m.overlay_json, '$.local_nfo'), 0) = 0
                             AND m.tmdb_id IS NULL AND m.bangumi_id IS NULL AND (m.imdb_id IS NULL OR m.imdb_id = ''))
                            OR m.poster_path IS NULL OR m.poster_path = ''
                            OR (COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 0
                                AND (m.overview IS NULL OR m.overview = ''))
                            OR (m.kind = 'series'
                                AND COALESCE(json_extract(m.overlay_json, '$.lock_data'), 0) = 0
                                AND EXISTS (
                                SELECT 1 FROM media_item ep
                                WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                  AND COALESCE(json_extract(ep.overlay_json, '$.lock_data'), 0) = 0
                                  AND (ep.overview IS NULL OR ep.overview = ''
                                       OR ep.poster_path IS NULL OR ep.poster_path = ''
                                       OR (COALESCE(json_extract(ep.overlay_json, '$.local_nfo'), 0) = 0
                                           AND (ep.backdrop_path IS NULL OR ep.backdrop_path = '')))
                            )))
                       AND (?1 IS NULL OR COALESCE(
                                (SELECT mf.source_id FROM media_item_file mif
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE mif.item_id = m.id
                                 ORDER BY mif.file_id ASC LIMIT 1),
                                (SELECT mf.source_id FROM media_item ep
                                 JOIN media_item_file mif ON mif.item_id = ep.id
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                 ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                                 LIMIT 1)
                            ) = ?1)
                     ORDER BY m.added_at DESC, m.id ASC
                     LIMIT ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(params![sid_filter, lim], |r| {
                    let kind_str: String = r.get(1)?;
                    Ok(ItemForEnrichWithPath {
                        id: MediaItemId(r.get(0)?),
                        kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        title: r.get(2)?,
                        original_title: r.get(3)?,
                        year: r.get(4)?,
                        tmdb_id: r.get(5)?,
                        imdb_id: r.get(6)?,
                        bangumi_id: r.get(7)?,
                        source_id: r.get::<_, Option<i64>>(8)?.map(SourceId),
                        file_path: r.get(9)?,
                        has_local_nfo: r.get::<_, i64>(10).unwrap_or(0) != 0,
                    })
                })
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 列出指定媒体源（或全库）中所有顶层电影与剧集 ID（供批量 `.nfo` 导出使用）。
    pub async fn list_top_level_item_ids_for_source(
        &self,
        source_id: Option<SourceId>,
        limit: u32,
    ) -> Result<Vec<MediaItemId>> {
        let sid_filter = source_id.map(|s| s.0);
        let lim = i64::from(limit.clamp(1, 5000));
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id
                     FROM media_item m
                     WHERE m.kind IN ('movie', 'series')
                       AND (?1 IS NULL OR COALESCE(
                                (SELECT mf.source_id FROM media_item_file mif
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE mif.item_id = m.id
                                 ORDER BY mif.file_id ASC LIMIT 1),
                                (SELECT mf.source_id FROM media_item ep
                                 JOIN media_item_file mif ON mif.item_id = ep.id
                                 JOIN media_file mf ON mf.id = mif.file_id
                                 WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                 ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                                 LIMIT 1)
                            ) = ?1)
                     ORDER BY m.added_at DESC, m.id ASC
                     LIMIT ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(params![sid_filter, lim], |r| Ok(MediaItemId(r.get(0)?)))
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 列出未识别、待确认或缺失海报的顶层影视条目（供 TMM/fnOS Match Workbench 使用）。
    ///
    /// `filter`: `"all"` | `"unmatched"` | `"pending_review"` | `"missing_poster"`。
    pub async fn list_unmatched_or_low_confidence_items(
        &self,
        source_id: Option<SourceId>,
        filter: &str,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MatchWorkbenchRow>> {
        let sid_filter = source_id.map(|s| s.0);
        let filter_owned = filter.trim().to_ascii_lowercase();
        let lim = i64::from(limit.clamp(1, 500));
        let off = i64::from(offset);

        self.read(move |conn| {
            let filter_sql = match filter_owned.as_str() {
                "unmatched" => {
                    "m.tmdb_id IS NULL AND m.bangumi_id IS NULL AND (m.imdb_id IS NULL OR m.imdb_id = '')"
                }
                "pending_review" => {
                    "EXISTS (SELECT 1 FROM enrich_candidate ec WHERE ec.media_item_id = m.id AND ec.status = 'pending')"
                }
                "missing_poster" => {
                    "(m.poster_path IS NULL OR m.poster_path = '')"
                }
                _ => {
                    "((m.tmdb_id IS NULL AND m.bangumi_id IS NULL AND (m.imdb_id IS NULL OR m.imdb_id = ''))
                      OR (m.poster_path IS NULL OR m.poster_path = '')
                      OR EXISTS (SELECT 1 FROM enrich_candidate ec WHERE ec.media_item_id = m.id AND ec.status = 'pending'))"
                }
            };

            let sql = format!(
                "SELECT m.id, m.kind, m.title, m.original_title, m.year, m.poster_path,
                        m.tmdb_id, m.imdb_id, m.bangumi_id,
                        COALESCE(
                            (SELECT mf.source_id FROM media_item_file mif
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE mif.item_id = m.id
                             ORDER BY mif.file_id ASC LIMIT 1),
                            (SELECT mf.source_id FROM media_item ep
                             JOIN media_item_file mif ON mif.item_id = ep.id
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                             ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                             LIMIT 1)
                        ) AS rep_source_id,
                        COALESCE(
                            (SELECT mf.path FROM media_item_file mif
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE mif.item_id = m.id
                             ORDER BY mif.file_id ASC LIMIT 1),
                            (SELECT mf.path FROM media_item ep
                             JOIN media_item_file mif ON mif.item_id = ep.id
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                             ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                             LIMIT 1)
                        ) AS rep_file_path
                 FROM media_item m
                 WHERE m.kind IN ('movie', 'series')
                   AND COALESCE(m.is_nsfw, 0) = 0
                   AND {filter_sql}
                   AND (?1 IS NULL OR COALESCE(
                            (SELECT mf.source_id FROM media_item_file mif
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE mif.item_id = m.id
                             ORDER BY mif.file_id ASC LIMIT 1),
                            (SELECT mf.source_id FROM media_item ep
                             JOIN media_item_file mif ON mif.item_id = ep.id
                             JOIN media_file mf ON mf.id = mif.file_id
                             WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                             ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC
                             LIMIT 1)
                        ) = ?1)
                 ORDER BY m.added_at DESC, m.id ASC
                 LIMIT ?2 OFFSET ?3"
            );

            let mut stmt = conn.prepare(&sql).db()?;
            let raw_rows: Vec<_> = stmt
                .query_map(params![sid_filter, lim, off], |r| {
                    let kind_str: String = r.get(1)?;
                    Ok((
                        MediaItemId(r.get(0)?),
                        MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        r.get::<_, String>(2)?,
                        r.get::<_, Option<String>>(3)?,
                        r.get::<_, Option<i32>>(4)?,
                        r.get::<_, Option<String>>(5)?,
                        r.get::<_, Option<i64>>(6)?,
                        r.get::<_, Option<String>>(7)?,
                        r.get::<_, Option<i64>>(8)?,
                        r.get::<_, Option<i64>>(9)?.map(SourceId),
                        r.get::<_, Option<String>>(10)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;

            let mut out = Vec::with_capacity(raw_rows.len());
            for (
                item_id,
                kind,
                title,
                original_title,
                year,
                poster_path,
                tmdb_id,
                imdb_id,
                bangumi_id,
                rep_source_id,
                file_path,
            ) in raw_rows
            {
                let source_name = if let Some(sid) = rep_source_id {
                    conn.query_row(
                        "SELECT name FROM source WHERE id = ?1",
                        params![sid.0],
                        |r| r.get::<_, String>(0),
                    )
                    .optional()
                    .db()?
                } else {
                    None
                };

                let top_candidate = conn
                    .query_row(
                        "SELECT c.id, c.media_item_id, m.title, m.kind, c.provider, c.provider_id,
                                c.title, c.original_title, c.year, c.overview, c.rating,
                                c.poster_url, c.backdrop_url, c.confidence, c.status, c.created_at
                         FROM enrich_candidate c
                         INNER JOIN media_item m ON m.id = c.media_item_id
                         WHERE c.media_item_id = ?1 AND c.status = 'pending'
                         ORDER BY c.confidence DESC, c.created_at DESC, c.id ASC
                         LIMIT 1",
                        params![item_id.0],
                        map_candidate_row,
                    )
                    .optional()
                    .db()?;

                let has_external_id = tmdb_id.is_some()
                    || bangumi_id.is_some()
                    || imdb_id.as_deref().is_some_and(|s| !s.trim().is_empty());
                let has_poster = poster_path.as_deref().is_some_and(|s| !s.trim().is_empty());

                let status = if top_candidate.is_some() {
                    "pending_review".to_string()
                } else if !has_external_id {
                    "unmatched".to_string()
                } else if !has_poster {
                    "missing_poster".to_string()
                } else {
                    "matched".to_string()
                };

                out.push(MatchWorkbenchRow {
                    item_id,
                    kind,
                    title,
                    original_title,
                    year,
                    poster_path,
                    tmdb_id,
                    imdb_id,
                    bangumi_id,
                    source_id: rep_source_id,
                    source_name,
                    file_path,
                    status,
                    top_candidate,
                });
            }

            Ok(out)
        })
        .await
    }

    /// 安全切换顶层媒体条目的类型（`Movie <-> Series`），不丢失已关联的 `media_file` 或 `watch_progress`。
    ///
    /// - `Movie -> Series`：将原条目转为 `series`，并把直挂的 `media_item_file` 迁移至新建的首个 `episode` 子条目；
    /// - `Series -> Movie`：将首个子集的 `media_item_file` 回挂至主条目，移除空分集记录，并把主条目转为 `movie`。
    pub async fn reclassify_media_item_kind(
        &self,
        item_id: MediaItemId,
        target_kind: MediaKind,
    ) -> Result<MediaItemId> {
        if !matches!(target_kind, MediaKind::Movie | MediaKind::Series) {
            return Err(FiraError::invalid(
                "reclassify_media_item_kind only supports Movie or Series",
            ));
        }

        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let existing: Option<(String, String, Option<i32>, i64)> = tx
                .query_row(
                    "SELECT kind, title, year, duration_ms FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
                .optional()
                .db()?;

            let Some((current_kind_str, title, year, duration_ms)) = existing else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };
            let current_kind = MediaKind::parse(&current_kind_str).unwrap_or(MediaKind::Other);
            if current_kind == target_kind {
                return Ok(item_id);
            }

            let now = now_ms();
            match (current_kind, target_kind) {
                (MediaKind::Movie | MediaKind::Other, MediaKind::Series) => {
                    tx.execute(
                        "UPDATE media_item
                         SET kind = 'series', parent_id = NULL, season_no = NULL, episode_no = NULL, updated_at = ?1
                         WHERE id = ?2",
                        params![now, item_id.0],
                    )
                    .db()?;

                    let child_count: i64 = tx
                        .query_row(
                            "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1 AND kind = 'episode'",
                            params![item_id.0],
                            |r| r.get(0),
                        )
                        .db()?;

                    if child_count == 0 {
                        // 查找原电影绑定的全部文件，迁移到子分集下
                        let mut linked_files: Vec<(i64, String, String)> = Vec::new();
                        {
                            let mut stmt = tx
                                .prepare(
                                    "SELECT mif.file_id, COALESCE(mif.version_label, ''), mf.path
                                     FROM media_item_file mif
                                     JOIN media_file mf ON mf.id = mif.file_id
                                     WHERE mif.item_id = ?1
                                     ORDER BY mif.file_id ASC",
                                )
                                .db()?;
                            let rows = stmt
                                .query_map(params![item_id.0], |r| {
                                    Ok((
                                        r.get::<_, i64>(0)?,
                                        r.get::<_, String>(1)?,
                                        r.get::<_, String>(2)?,
                                    ))
                                })
                                .db()?;
                            for row in rows {
                                linked_files.push(row.db()?);
                            }
                        }

                        if !linked_files.is_empty() {
                            let first_path = &linked_files[0].2;
                            let path_parts: Vec<&str> = first_path
                                .split(['/', '\\'])
                                .filter(|s| !s.is_empty())
                                .collect();
                            let parsed_ep = path_parts.split_last().map(|(fname, parents)| {
                                let ancestors: Vec<&str> =
                                    parents.iter().rev().copied().take(4).collect();
                                fira_scanner::smart_parser::parse_filename_with_ancestors(
                                    fname,
                                    &ancestors,
                                    None,
                                    None,
                                )
                            });
                            let season_no = parsed_ep
                                .as_ref()
                                .and_then(|p| p.season)
                                .unwrap_or(1);
                            let episode_no = parsed_ep
                                .as_ref()
                                .and_then(|p| p.episode)
                                .unwrap_or(1);
                            let ep_title = format!("S{season_no:02}E{episode_no:02} · {title}");
                            let ep_uid = MediaUid::from_metadata(
                                "episode",
                                &title,
                                year,
                                Some(season_no),
                                Some(episode_no),
                            );
                            let ep_sort = sort_key(&ep_title);

                            tx.execute(
                                "INSERT INTO media_item (
                                    uid, kind, parent_id, season_no, episode_no, title, sort_title,
                                    year, duration_ms, added_at, updated_at
                                 ) VALUES (?1, 'episode', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?9)",
                                params![
                                    ep_uid.0,
                                    item_id.0,
                                    i64::from(season_no),
                                    i64::from(episode_no),
                                    ep_title,
                                    ep_sort,
                                    year,
                                    duration_ms,
                                    now,
                                ],
                            )
                            .db()?;
                            let ep_id = tx.last_insert_rowid();

                            let ep_keys = search_keys(&[ep_title.as_str()]);
                            tx.execute(
                                "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
                                params![ep_id, ep_title, ep_keys],
                            )
                            .db()?;

                            tx.execute(
                                "DELETE FROM media_item_file WHERE item_id = ?1",
                                params![item_id.0],
                            )
                            .db()?;
                            for (fid, vlabel, _) in linked_files {
                                tx.execute(
                                    "INSERT OR IGNORE INTO media_item_file (item_id, file_id, version_label)
                                     VALUES (?1, ?2, ?3)",
                                    params![ep_id, fid, vlabel],
                                )
                                .db()?;
                            }
                            let _ =
                                crate::sync_store::replay_pending_for_media_id_tx(&tx, ep_id, now)?;
                        }
                    }
                }
                (MediaKind::Series, MediaKind::Movie) => {
                    // 将子集的文件关联回挂到主条目，再清理空分集行
                    let mut child_files: Vec<(i64, String)> = Vec::new();
                    {
                        let mut stmt = tx
                            .prepare(
                                "SELECT mif.file_id, COALESCE(mif.version_label, '')
                                 FROM media_item ep
                                 JOIN media_item_file mif ON mif.item_id = ep.id
                                 WHERE ep.parent_id = ?1 AND ep.kind = 'episode'
                                 ORDER BY COALESCE(ep.season_no, 1) ASC, COALESCE(ep.episode_no, 0) ASC, ep.id ASC",
                            )
                            .db()?;
                        let rows = stmt
                            .query_map(params![item_id.0], |r| {
                                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?))
                            })
                            .db()?;
                        for row in rows {
                            child_files.push(row.db()?);
                        }
                    }

                    for (fid, vlabel) in child_files {
                        tx.execute(
                            "INSERT OR IGNORE INTO media_item_file (item_id, file_id, version_label)
                             VALUES (?1, ?2, ?3)",
                            params![item_id.0, fid, vlabel],
                        )
                        .db()?;
                    }

                    tx.execute(
                        "DELETE FROM search_index WHERE item_id IN (SELECT id FROM media_item WHERE parent_id = ?1)",
                        params![item_id.0],
                    )
                    .db()?;
                    tx.execute(
                        "DELETE FROM media_item WHERE parent_id = ?1",
                        params![item_id.0],
                    )
                    .db()?;
                    tx.execute(
                        "UPDATE media_item
                         SET kind = 'movie', parent_id = NULL, season_no = NULL, episode_no = NULL, updated_at = ?1
                         WHERE id = ?2",
                        params![now, item_id.0],
                    )
                    .db()?;
                }
                (MediaKind::Episode, MediaKind::Movie) => {
                    tx.execute(
                        "UPDATE media_item
                         SET kind = 'movie', parent_id = NULL, season_no = NULL, episode_no = NULL, updated_at = ?1
                         WHERE id = ?2",
                        params![now, item_id.0],
                    )
                    .db()?;
                }
                _ => {
                    tx.execute(
                        "UPDATE media_item SET kind = ?1, updated_at = ?2 WHERE id = ?3",
                        params![target_kind.as_str(), now, item_id.0],
                    )
                    .db()?;
                }
            }

            tx.commit().db()?;
            Ok(item_id)
        })
        .await
    }
}

fn map_candidate_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<EnrichCandidateRecord> {
    let kind_str: String = r.get(3)?;
    Ok(EnrichCandidateRecord {
        id: r.get(0)?,
        media_item_id: MediaItemId(r.get(1)?),
        media_title: r.get(2)?,
        media_kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
        provider: r.get(4)?,
        provider_id: r.get(5)?,
        title: r.get(6)?,
        original_title: r.get(7)?,
        year: r.get(8)?,
        overview: r.get(9)?,
        rating: r.get::<_, Option<f64>>(10)?.map(|v| v as f32),
        poster_url: r.get(11)?,
        backdrop_url: r.get(12)?,
        confidence: r.get::<_, f64>(13)? as f32,
        status: r.get(14)?,
        created_at: r.get(15)?,
    })
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{SourceConfig, SourceKind};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn enrich_queue_lifecycle_updates_fts_search_and_dismissal() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_lib_enrich_test_{}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec!["/movies".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let scanned = vec![ScannedVideo {
            path: VfsPath::parse("Inception.2010.2160p.HDR.mkv").expect("path"),
            size: 10_000_000_000,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename("Inception.2010.2160p.HDR.mkv", None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        }];
        lib.ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");

        // 1. list_items_needing_enrich 应列出刚入库且无外部 ID/海报/简介的电影
        let needing = lib.list_items_needing_enrich(20).await.expect("needing");
        assert_eq!(needing.len(), 1);
        assert_eq!(needing[0].kind, MediaKind::Movie);
        let item_id = needing[0].id;

        // 2. 保存两条待确认候选
        let saved = lib
            .save_enrich_candidates(
                item_id,
                vec![
                    EnrichCandidateInput {
                        provider: "tmdb".into(),
                        provider_id: "27205".into(),
                        title: "盗梦空间".into(),
                        original_title: Some("Inception".into()),
                        year: Some(2010),
                        overview: Some("盗取潜意识秘密的高科技窃贼。".into()),
                        rating: Some(8.4),
                        poster_url: Some("https://image.tmdb.org/t/p/w500/p.jpg".into()),
                        backdrop_url: Some("https://image.tmdb.org/t/p/w1280/b.jpg".into()),
                        confidence: 0.78,
                    },
                    EnrichCandidateInput {
                        provider: "tmdb".into(),
                        provider_id: "99999".into(),
                        title: "盗梦空间：幕后特辑".into(),
                        original_title: Some("Inception Making Of".into()),
                        year: Some(2010),
                        overview: Some("幕后花絮。".into()),
                        rating: Some(6.8),
                        poster_url: None,
                        backdrop_url: None,
                        confidence: 0.62,
                    },
                ],
            )
            .await
            .expect("save candidates");
        assert_eq!(saved, 2);

        // 3. list_enrich_candidates 默认按置信度倒序返回 pending 候选
        let pending = lib.list_enrich_candidates(None, 20).await.expect("list");
        assert_eq!(pending.len(), 2);
        assert_eq!(pending[0].provider_id, "27205");
        assert_eq!(pending[1].provider_id, "99999");

        // 4. get_enrich_candidate 与 dismiss_enrich_candidate
        let second = lib
            .get_enrich_candidate(pending[1].id)
            .await
            .expect("get candidate");
        assert_eq!(second.title, "盗梦空间：幕后特辑");
        lib.dismiss_enrich_candidate(second.id)
            .await
            .expect("dismiss");

        let pending_after_dismiss = lib.list_enrich_candidates(None, 20).await.expect("list");
        assert_eq!(pending_after_dismiss.len(), 1);
        assert_eq!(pending_after_dismiss[0].id, pending[0].id);

        // 5. apply_enrich_metadata 写回元数据并刷新 FTS5 索引
        lib.apply_enrich_metadata(
            item_id,
            EnrichApplyPayload {
                title: Some("盗梦空间".into()),
                original_title: Some("Inception".into()),
                year: Some(2010),
                overview: Some("盗取潜意识秘密的高科技窃贼。".into()),
                rating: Some(8.4),
                poster_path: Some("/cache/posters/abc.webp".into()),
                backdrop_path: Some("/cache/backdrops/def.webp".into()),
                tmdb_id: Some(27205),
                bangumi_id: None,
                accepted_candidate_id: Some(pending[0].id),
                ..Default::default()
            },
        )
        .await
        .expect("apply metadata");

        // 验证新刮削的中文片名及其拼音首字母立即可被 FTS5 搜索命中
        let zh_hits = lib.search_media("盗梦空间", 10).await.expect("search zh");
        assert_eq!(zh_hits.len(), 1);
        assert_eq!(zh_hits[0].id, item_id);
        assert_eq!(
            zh_hits[0].poster_path.as_deref(),
            Some("/cache/posters/abc.webp")
        );

        let py_hits = lib.search_media("dmkj", 10).await.expect("search pinyin");
        assert_eq!(py_hits.len(), 1);
        assert_eq!(py_hits[0].id, item_id);

        // 候选状态已变为 accepted，且待刮削列表不再包含该电影
        let accepted_rec = lib
            .get_enrich_candidate(pending[0].id)
            .await
            .expect("get accepted");
        assert_eq!(accepted_rec.status, "accepted");
        assert!(lib
            .list_enrich_candidates(None, 20)
            .await
            .expect("empty pending")
            .is_empty());
        assert!(lib
            .list_items_needing_enrich(20)
            .await
            .expect("no longer needing")
            .is_empty());

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn manual_metadata_override_survives_rescan_and_auto_enrich_and_clears_original_title() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_manual_override_protect_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                name: "Local".into(),
                kind: SourceKind::Local,
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let make_video = || ScannedVideo {
            path: VfsPath::parse("Solaris.1972.1080p.mkv").expect("path"),
            size: 1_000_000,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename("Solaris.1972.1080p.mkv", None),
            nfo: Some(fira_scanner::ParsedNfo {
                kind: Some(fira_scanner::NfoKind::Movie),
                title: Some("NFO Original Title".into()),
                original_title: Some("Solyaris".into()),
                year: Some(1972),
                overview: Some("Original NFO plot.".into()),
                rating: Some(8.0),
                ..Default::default()
            }),
            series_nfo: None,
            season_nfo: None,
            probe: None,
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
            sidecar_episode_thumb: None,
        };

        lib.ingest_scanned_videos(sid, vec![make_video()])
            .await
            .expect("initial ingest");
        let item = lib
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .expect("list")
            .into_iter()
            .next()
            .expect("movie present");
        assert_eq!(item.title, "NFO Original Title");
        assert_eq!(item.original_title.as_deref(), Some("Solyaris"));

        // 1. User manually edits title, overview, and explicitly clears original_title with "".
        lib.set_manual_metadata_override(
            item.id,
            ManualMetadataOverride {
                title: Some("My Custom Solaris".into()),
                original_title: Some(String::new()),
                overview: Some("Hand-edited summary.".into()),
                year: Some(1973),
                ..Default::default()
            },
        )
        .await
        .expect("manual override");

        let after_edit = lib.get_media_detail(item.id).await.expect("detail");
        assert_eq!(after_edit.summary.title, "My Custom Solaris");
        assert_eq!(
            after_edit.summary.original_title, None,
            "passing Some(\"\") must explicitly clear original_title"
        );
        assert_eq!(
            after_edit.summary.overview.as_deref(),
            Some("Hand-edited summary.")
        );
        assert_eq!(after_edit.summary.year, Some(1973));

        let overlay = lib.get_item_overlay_json(item.id).await.expect("overlay");
        assert_eq!(overlay["manual_overwrite"], serde_json::json!(true));
        let mf = overlay["manual_fields"]
            .as_array()
            .expect("manual_fields array");
        assert!(mf.iter().any(|v| v == "title"));
        assert!(mf.iter().any(|v| v == "original_title"));

        // 2. Subsequent rescan (re-ingesting same file & NFO) must NOT overwrite manual edits.
        lib.ingest_scanned_videos(sid, vec![make_video()])
            .await
            .expect("rescan ingest");
        let after_rescan = lib.get_media_detail(item.id).await.expect("detail rescan");
        assert_eq!(after_rescan.summary.title, "My Custom Solaris");
        assert_eq!(
            after_rescan.summary.overview.as_deref(),
            Some("Hand-edited summary.")
        );
        assert_eq!(after_rescan.summary.year, Some(1973));

        // 3. Auto-enrich (overwrite_local = false) must NOT overwrite manual edits OR refill cleared original_title,
        //    while still allowing missing artwork (poster_path) to be filled.
        lib.apply_enrich_metadata(
            item.id,
            EnrichApplyPayload {
                title: Some("Scraper Title".into()),
                original_title: Some("Scraper Original".into()),
                year: Some(1999),
                overview: Some("Scraper overview.".into()),
                poster_path: Some("/cache/posters/solaris.webp".into()),
                overwrite_local: false,
                ..Default::default()
            },
        )
        .await
        .expect("auto enrich");
        let after_enrich = lib.get_media_detail(item.id).await.expect("detail enrich");
        assert_eq!(after_enrich.summary.title, "My Custom Solaris");
        assert_eq!(
            after_enrich.summary.original_title, None,
            "cleared original_title in manual_fields must not be refilled by auto-enrich"
        );
        assert_eq!(
            after_enrich.summary.overview.as_deref(),
            Some("Hand-edited summary.")
        );
        assert_eq!(after_enrich.summary.year, Some(1973));
        assert_eq!(
            after_enrich.summary.poster_path.as_deref(),
            Some("/cache/posters/solaris.webp"),
            "missing artwork should still be fillable by auto-enrich"
        );

        let _ = std::fs::remove_file(&db_path);
    }
}
