// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 元数据刮削待确认队列（`enrich_candidate`）与刮削结果应用。

use crate::db::{DbResultExt, Library};
use crate::normalize::{search_keys, sort_key};
use fira_types::{now_ms, FiraError, MediaItemId, MediaKind, Result};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};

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

/// 剧集已绑定的外部元数据提供方 ID。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SeriesProviderIds {
    /// TMDB TV ID。
    pub tmdb_id: Option<i64>,
    /// Bangumi Subject ID。
    pub bangumi_id: Option<i64>,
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
}

impl Library {
    /// 列出尚需在线刮削补全的顶层电影与剧集条目。
    ///
    /// 筛选条件：顶层 `movie` / `series` 条目中，缺少 `tmdb_id` 且缺少 `bangumi_id`，
    /// 或者缺少 `poster_path` / `overview` 的记录。
    pub async fn list_items_needing_enrich(&self, limit: u32) -> Result<Vec<ItemForEnrich>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.kind, m.title, m.original_title, m.year
                     FROM media_item m
                     WHERE m.kind IN ('movie', 'series')
                       AND ((m.tmdb_id IS NULL AND m.bangumi_id IS NULL)
                            OR m.poster_path IS NULL OR m.poster_path = ''
                            OR m.overview IS NULL OR m.overview = ''
                            OR (m.kind = 'series' AND EXISTS (
                                SELECT 1 FROM media_item ep
                                WHERE ep.parent_id = m.id AND ep.kind = 'episode'
                                  AND (ep.overview IS NULL OR ep.overview = ''
                                       OR ep.poster_path IS NULL OR ep.poster_path = ''
                                       OR ep.backdrop_path IS NULL OR ep.backdrop_path = '')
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
    pub async fn apply_enrich_metadata(
        &self,
        item_id: MediaItemId,
        payload: EnrichApplyPayload,
    ) -> Result<()> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let existing: Option<(String, Option<String>)> = tx
                .query_row(
                    "SELECT title, original_title FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .db()?;

            let Some((existing_title, existing_original)) = existing else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };

            let cleaned_title = payload
                .title
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let final_title = cleaned_title.unwrap_or(&existing_title);

            let cleaned_original = payload
                .original_title
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let final_original = cleaned_original.or(existing_original.as_deref());

            let sort = sort_key(final_title);
            let now = now_ms();

            tx.execute(
                "UPDATE media_item SET
                    title = ?1,
                    original_title = COALESCE(?2, original_title),
                    sort_title = ?3,
                    year = COALESCE(?4, year),
                    overview = COALESCE(?5, overview),
                    rating = COALESCE(?6, rating),
                    poster_path = COALESCE(?7, poster_path),
                    backdrop_path = COALESCE(?8, backdrop_path),
                    tmdb_id = COALESCE(?9, tmdb_id),
                    bangumi_id = COALESCE(?10, bangumi_id),
                    updated_at = ?11
                 WHERE id = ?12",
                params![
                    final_title,
                    cleaned_original,
                    sort,
                    payload.year,
                    payload.overview,
                    payload.rating.map(f64::from),
                    payload.poster_path,
                    payload.backdrop_path,
                    payload.tmdb_id,
                    payload.bangumi_id,
                    now,
                    item_id.0,
                ],
            )
            .db()?;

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
                    "SELECT tmdb_id, bangumi_id FROM media_item WHERE id = ?1",
                    params![series_id.0],
                    |r| {
                        Ok(SeriesProviderIds {
                            tmdb_id: r.get(0)?,
                            bangumi_id: r.get(1)?,
                        })
                    },
                )
                .optional()
                .db()?;
            Ok(row.unwrap_or_default())
        })
        .await
    }

    /// 批量将分集标题、分集剧情简介（`overview`）、剧照与评分写回指定剧集下的子集条目。
    ///
    /// 优先按精确 `(season_no, episode_no)` 匹配；若剧集只有单季且远端提供方（如 Bangumi）
    /// 仅返回第 1 季，则也兼容按 `episode_no` 匹配。返回实际更新的分集数。
    pub async fn apply_episode_enrich_batch(
        &self,
        series_id: MediaItemId,
        updates: Vec<EpisodeEnrichPayload>,
    ) -> Result<u32> {
        if updates.is_empty() {
            return Ok(0);
        }
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut ep_rows: Vec<(i64, u32, u32, String, Option<String>)> = Vec::new();
            {
                let mut stmt = tx
                    .prepare(
                        "SELECT id, COALESCE(season_no, 1), COALESCE(episode_no, 0), title, original_title
                         FROM media_item
                         WHERE parent_id = ?1 AND kind = 'episode'",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![series_id.0], |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, u32>(1)?,
                            r.get::<_, u32>(2)?,
                            r.get::<_, String>(3)?,
                            r.get::<_, Option<String>>(4)?,
                        ))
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
                .filter_map(|(_, s, _, _, _)| (*s > 0).then_some(*s))
                .collect();
            let single_season = distinct_positive_seasons.len() == 1;

            let now = now_ms();
            let mut updated_count = 0u32;

            for (ep_id, s_no, e_no, existing_title, existing_orig) in ep_rows {
                if e_no == 0 {
                    continue;
                }
                let matched = updates
                    .iter()
                    .find(|u| u.season_no == s_no && u.episode_no == e_no)
                    .or_else(|| {
                        if single_season && s_no > 0 {
                            updates
                                .iter()
                                .find(|u| u.season_no == 1 && u.episode_no == e_no)
                        } else {
                            None
                        }
                    });

                let Some(u) = matched else {
                    continue;
                };

                let cleaned_title = u.title.as_deref().map(str::trim).filter(|s| !s.is_empty());
                let final_title = cleaned_title.unwrap_or(&existing_title);
                let cleaned_orig = u
                    .original_title
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
                let cleaned_overview = u
                    .overview
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty());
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
                        original_title = COALESCE(?2, original_title),
                        sort_title = ?3,
                        overview = COALESCE(?4, overview),
                        rating = COALESCE(?5, rating),
                        poster_path = COALESCE(?6, poster_path),
                        backdrop_path = COALESCE(?7, backdrop_path),
                        duration_ms = CASE WHEN duration_ms = 0 AND ?8 IS NOT NULL THEN ?8 ELSE duration_ms END,
                        updated_at = ?9
                     WHERE id = ?10",
                    params![
                        final_title,
                        cleaned_orig,
                        sort,
                        cleaned_overview,
                        u.rating.map(f64::from),
                        cleaned_poster,
                        cleaned_backdrop,
                        u.duration_ms.map(|d| d as i64),
                        now,
                        ep_id,
                    ],
                )
                .db()?;

                // 同步刷新该单集的 FTS5 索引（支持按单集标题检索）
                let final_orig = cleaned_orig.or(existing_orig.as_deref());
                let mut parts: Vec<&str> = vec![final_title];
                if let Some(o) = final_orig {
                    parts.push(o);
                }
                let keys = search_keys(&parts);
                tx.execute("DELETE FROM search_index WHERE item_id = ?1", params![ep_id])
                    .db()?;
                tx.execute(
                    "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
                    params![ep_id, final_title, keys],
                )
                .db()?;

                updated_count += 1;
            }

            tx.commit().db()?;
            Ok(updated_count)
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
}
