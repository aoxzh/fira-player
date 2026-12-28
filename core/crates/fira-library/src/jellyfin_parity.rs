// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Jellyfin 对齐资料库查询与批量操作：
//! - 下一集推荐（Next Up）
//! - 相似影视推荐（More Like This）
//! - 整季 / 整剧批量标记已看 / 未看（原子事务 + HLC 同步）

use crate::db::{DbResultExt, Library};
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use crate::sync_store::enqueue_local_op;
use fira_sync::EntityKind;
use fira_types::{
    now_ms, ErrorCode, FiraError, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result,
};
use rusqlite::{params, types::Value, OptionalExtension, Row};
use serde_json::json;
use std::collections::HashMap;

/// 判定单集“接近看完”的播放进度阈值（90%）。
const NEARLY_FINISHED_PERCENT: u64 = 90;

fn map_summary_row(r: &Row<'_>) -> rusqlite::Result<MediaItemSummary> {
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

fn is_completed_or_nearly_finished(position_ms: u64, duration_ms: u64, is_watched: bool) -> bool {
    is_watched
        || (duration_ms > 0
            && position_ms.saturating_mul(100)
                >= duration_ms.saturating_mul(NEARLY_FINISHED_PERCENT))
}

impl Library {
    /// 获取 Jellyfin 风格的「接下来观看（Next Up）」分集列表。
    pub async fn list_next_up_episodes(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        self.list_next_up_episodes_for_profile(None, limit).await
    }

    /// 按家庭档案获取 Jellyfin 风格的「接下来观看（Next Up）」分集列表（隔离进度并执行儿童/分级过滤）。
    pub async fn list_next_up_episodes_for_profile(
        &self,
        profile_id: Option<i64>,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        if limit == 0 {
            return Ok(Vec::new());
        }
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let is_member = profile
                .as_ref()
                .is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);
            let needs_rating_filter =
                profile.as_ref().is_some_and(|p| p.is_kids || p.max_rating.is_some());

            let (sql, query_values): (String, Vec<Value>) = if is_member {
                let pid = profile.as_ref().map(|p| p.id).unwrap_or(0);
                (
                    "WITH watched_series AS (
                         SELECT DISTINCT ep.parent_id AS series_id
                         FROM profile_watch_progress w
                         CROSS JOIN media_item ep ON ep.uid = w.media_uid
                         WHERE w.profile_id = ?1
                           AND ep.kind = 'episode'
                           AND ep.parent_id IS NOT NULL
                           AND COALESCE(ep.season_no, 0) > 0
                           AND ep.is_nsfw = 0
                           AND (w.is_watched != 0 OR w.position_ms > 0)
                     )
                     SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), p.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), p.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0,
                            COALESCE(w.duration_ms, 0),
                            COALESCE(w.last_played_at, 0),
                            COALESCE(p.overlay_json, '')
                     FROM watched_series ws
                     CROSS JOIN media_item p ON p.id = ws.series_id AND p.is_nsfw = 0
                     CROSS JOIN media_item m ON m.parent_id = ws.series_id
                     LEFT JOIN profile_watch_progress w
                       ON w.media_uid = m.uid AND w.profile_id = ?1
                     WHERE m.kind = 'episode'
                       AND m.parent_id IS NOT NULL
                       AND COALESCE(m.season_no, 0) > 0
                       AND m.is_nsfw = 0
                     ORDER BY m.parent_id ASC,
                              COALESCE(m.season_no, 0) ASC,
                              COALESCE(m.episode_no, 0) ASC,
                              m.sort_title ASC,
                              m.id ASC"
                        .to_string(),
                    vec![Value::Integer(pid)],
                )
            } else if let Some(ref owner) = profile {
                (
                    "WITH owner_eff AS (
                         SELECT media_uid AS item_uid, position_ms, duration_ms, is_watched, last_played_at
                         FROM profile_watch_progress
                         WHERE profile_id = ?1
                         UNION ALL
                         SELECT w.item_uid, w.position_ms, w.duration_ms, w.is_watched, w.last_played_at
                         FROM watch_progress w
                         WHERE NOT EXISTS (
                           SELECT 1 FROM profile_watch_progress p
                           WHERE p.profile_id = ?1 AND p.media_uid = w.item_uid
                         )
                     ),
                     watched_series AS (
                         SELECT DISTINCT ep.parent_id AS series_id
                         FROM owner_eff w
                         CROSS JOIN media_item ep ON ep.uid = w.item_uid
                         WHERE ep.kind = 'episode'
                           AND ep.parent_id IS NOT NULL
                           AND COALESCE(ep.season_no, 0) > 0
                           AND ep.is_nsfw = 0
                           AND (w.is_watched != 0 OR w.position_ms > 0)
                     )
                     SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), p.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), p.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0,
                            COALESCE(w.duration_ms, 0),
                            COALESCE(w.last_played_at, 0),
                            COALESCE(p.overlay_json, '')
                     FROM watched_series ws
                     CROSS JOIN media_item p ON p.id = ws.series_id AND p.is_nsfw = 0
                     CROSS JOIN media_item m ON m.parent_id = ws.series_id
                     LEFT JOIN owner_eff w ON w.item_uid = m.uid
                     WHERE m.kind = 'episode'
                       AND m.parent_id IS NOT NULL
                       AND COALESCE(m.season_no, 0) > 0
                       AND m.is_nsfw = 0
                     ORDER BY m.parent_id ASC,
                              COALESCE(m.season_no, 0) ASC,
                              COALESCE(m.episode_no, 0) ASC,
                              m.sort_title ASC,
                              m.id ASC"
                        .to_string(),
                    vec![Value::Integer(owner.id)],
                )
            } else {
                (
                    "WITH watched_series AS (
                         SELECT DISTINCT ep.parent_id AS series_id
                         FROM watch_progress w
                         CROSS JOIN media_item ep ON ep.uid = w.item_uid
                         WHERE ep.kind = 'episode'
                           AND ep.parent_id IS NOT NULL
                           AND COALESCE(ep.season_no, 0) > 0
                           AND ep.is_nsfw = 0
                           AND (w.is_watched != 0 OR w.position_ms > 0)
                     )
                     SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), p.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), p.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0,
                            COALESCE(w.duration_ms, 0),
                            COALESCE(w.last_played_at, 0),
                            COALESCE(p.overlay_json, '')
                     FROM watched_series ws
                     CROSS JOIN media_item p ON p.id = ws.series_id AND p.is_nsfw = 0
                     CROSS JOIN media_item m ON m.parent_id = ws.series_id
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE m.kind = 'episode'
                       AND m.parent_id IS NOT NULL
                       AND COALESCE(m.season_no, 0) > 0
                       AND m.is_nsfw = 0
                     ORDER BY m.parent_id ASC,
                              COALESCE(m.season_no, 0) ASC,
                              COALESCE(m.episode_no, 0) ASC,
                              m.sort_title ASC,
                              m.id ASC"
                        .to_string(),
                    Vec::new(),
                )
            };

            let mut stmt = conn.prepare(&sql).db()?;

            struct EpRow {
                summary: MediaItemSummary,
                progress_duration_ms: u64,
                last_played_at: i64,
                parent_overlay_json: String,
            }

            let mut by_series: HashMap<i64, Vec<EpRow>> = HashMap::new();
            let rows = stmt
                .query_map(rusqlite::params_from_iter(query_values.iter()), |r| {
                    let summary = map_summary_row(r)?;
                    let progress_duration_ms = r.get::<_, i64>(21)?.max(0) as u64;
                    let last_played_at = r.get::<_, i64>(22)?;
                    let parent_overlay_json: String = r.get(23)?;
                    Ok(EpRow {
                        summary,
                        progress_duration_ms,
                        last_played_at,
                        parent_overlay_json,
                    })
                })
                .db()?;

            for row in rows {
                let ep = row.db()?;
                if let Some(parent_id) = ep.summary.parent_id {
                    by_series.entry(parent_id.0).or_default().push(ep);
                }
            }

            let mut candidates: Vec<(i64, i64, MediaItemSummary)> = Vec::new();
            for (series_id, episodes) in by_series {
                if let Some(ref prof) = profile {
                    if needs_rating_filter {
                        let parent_overlay = episodes
                            .first()
                            .map(|e| e.parent_overlay_json.as_str())
                            .unwrap_or("");
                        if !item_allowed_for_profile_in_db(
                            conn,
                            prof,
                            series_id,
                            None,
                            parent_overlay,
                        )? {
                            continue;
                        }
                    }
                }
                let mut highest_finished_idx: Option<usize> = None;
                let mut latest_played_at: i64 = 0;

                for (idx, ep) in episodes.iter().enumerate() {
                    let eff_duration = if ep.progress_duration_ms > 0 {
                        ep.progress_duration_ms
                    } else {
                        ep.summary.duration_ms
                    };
                    if is_completed_or_nearly_finished(
                        ep.summary.position_ms,
                        eff_duration,
                        ep.summary.is_watched,
                    ) {
                        highest_finished_idx = Some(idx);
                        if ep.last_played_at > latest_played_at {
                            latest_played_at = ep.last_played_at;
                        }
                    }
                }

                let Some(last_idx) = highest_finished_idx else {
                    continue;
                };

                // 紧随最高已看分集之后的下一集正片
                let Some(next_ep) = episodes.get(last_idx + 1) else {
                    continue;
                };

                // 若下一集已经开始看（Continue Watching 中），则不重复出现在 Next Up
                if next_ep.summary.position_ms > 0 || next_ep.summary.is_watched {
                    continue;
                }

                candidates.push((latest_played_at, series_id, next_ep.summary.clone()));
            }

            candidates.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
            Ok(candidates
                .into_iter()
                .take(limit as usize)
                .map(|(_, _, s)| s)
                .collect())
        })
        .await
    }

    /// 获取 Jellyfin 风格的「更多类似内容（More Like This）」本地相似片库推荐。
    pub async fn list_similar_items(
        &self,
        item_id: MediaItemId,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.list_similar_items_for_profile(item_id, None, limit)
            .await
    }

    /// 按家庭档案获取「更多类似内容」推荐（在截断 LIMIT 前强制执行儿童模式/内容分级与分档案进度）。
    pub async fn list_similar_items_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        if limit == 0 {
            return Ok(Vec::new());
        }
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_rating_filter =
                profile.as_ref().is_some_and(|p| p.is_kids || p.max_rating.is_some());
            // 若传入的是单集，自动归并到其父剧集进行相似度匹配
            let target_meta: Option<(i64, String, Option<i64>, Option<i32>)> = conn
                .query_row(
                    "SELECT id, kind, parent_id, year FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
                .optional()
                .db()?;

            let Some((raw_id, raw_kind_str, parent_id, raw_year)) = target_meta else {
                return Ok(Vec::new());
            };

            let (target_id, target_kind, target_year) = if raw_kind_str == "episode" {
                if let Some(pid) = parent_id {
                    let parent: Option<(String, Option<i32>)> = conn
                        .query_row(
                            "SELECT kind, year FROM media_item WHERE id = ?1",
                            params![pid],
                            |r| Ok((r.get(0)?, r.get(1)?)),
                        )
                        .optional()
                        .db()?;
                    if let Some((pk, py)) = parent {
                        (pid, MediaKind::parse(&pk).unwrap_or(MediaKind::Series), py)
                    } else {
                        (
                            raw_id,
                            MediaKind::parse(&raw_kind_str).unwrap_or(MediaKind::Other),
                            raw_year,
                        )
                    }
                } else {
                    (
                        raw_id,
                        MediaKind::parse(&raw_kind_str).unwrap_or(MediaKind::Other),
                        raw_year,
                    )
                }
            } else {
                (
                    raw_id,
                    MediaKind::parse(&raw_kind_str).unwrap_or(MediaKind::Other),
                    raw_year,
                )
            };

            let target_genre_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_genre WHERE item_id = ?1",
                    params![target_id],
                    |r| r.get(0),
                )
                .db()?;

            let candidate_cap = i64::from(limit).saturating_mul(4).max(60);
            let sql_limit = if needs_rating_filter {
                candidate_cap
            } else {
                i64::from(limit)
            };
            let is_member = profile
                .as_ref()
                .is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);
            let (pos_expr, watched_expr, progress_join) = if is_member {
                (
                    "COALESCE(pwp.position_ms, 0)",
                    "COALESCE(pwp.is_watched, 0)",
                    "LEFT JOIN profile_watch_progress pwp ON pwp.media_uid = m.uid AND pwp.profile_id = ?8",
                )
            } else {
                (
                    "COALESCE(w.position_ms, 0)",
                    "COALESCE(w.is_watched, 0)",
                    "LEFT JOIN watch_progress w ON w.item_uid = m.uid",
                )
            };
            let sql = format!(
                "WITH
                 genre_hits AS (
                     SELECT mg.item_id, COUNT(*) AS shared_genres
                     FROM media_genre mg
                     WHERE mg.genre_id IN (SELECT genre_id FROM media_genre WHERE item_id = ?1)
                       AND mg.item_id != ?1
                       AND mg.item_id != ?2
                     GROUP BY mg.item_id
                     ORDER BY shared_genres DESC
                     LIMIT ?6
                 ),
                 credit_hits AS (
                     SELECT item_id, SUM(person_weight) AS credit_score, COUNT(*) AS shared_people
                     FROM (
                         SELECT mc.item_id,
                                mc.person_id,
                                MAX(
                                    CASE
                                        WHEN mc.role = 'director' OR tc.role = 'director' THEN 4.5
                                        WHEN mc.role IN ('writer', 'studio') OR tc.role IN ('writer', 'studio') THEN 2.5
                                        ELSE 2.0
                                    END
                                ) AS person_weight
                         FROM media_credit mc
                         INNER JOIN media_credit tc
                            ON tc.person_id = mc.person_id AND tc.item_id = ?1
                         WHERE mc.item_id != ?1
                           AND mc.item_id != ?2
                         GROUP BY mc.item_id, mc.person_id
                     )
                     GROUP BY item_id
                     ORDER BY credit_score DESC
                     LIMIT ?6
                 ),
                 year_hits AS (
                     SELECT m.id AS item_id
                     FROM media_item m
                     WHERE ?4 IS NOT NULL
                       AND m.is_nsfw = 0
                       AND m.parent_id IS NULL
                       AND COALESCE(m.extra_type, '') = ''
                       AND m.kind = ?3
                       AND m.id != ?1
                       AND m.id != ?2
                       AND m.year IS NOT NULL
                       AND m.year BETWEEN (?4 - 10) AND (?4 + 10)
                     ORDER BY ABS(m.year - ?4) ASC, COALESCE(m.rating, 0.0) DESC, m.added_at DESC
                     LIMIT ?6
                 ),
                 candidate_ids AS (
                     SELECT item_id FROM genre_hits
                     UNION
                     SELECT item_id FROM credit_hits
                     UNION
                     SELECT item_id FROM year_hits
                 ),
                 scored AS (
                     SELECT m.id,
                            (
                                COALESCE(gh.shared_genres, 0) * 3.0
                                + COALESCE(ch.credit_score, 0.0)
                                + CASE
                                    WHEN COALESCE(gh.shared_genres, 0) > 0 THEN
                                        2.0 * CAST(gh.shared_genres AS REAL) /
                                        MAX(
                                            1,
                                            ?5 + (SELECT COUNT(*) FROM media_genre cmg WHERE cmg.item_id = m.id) - gh.shared_genres
                                        )
                                    ELSE 0.0
                                  END
                                + CASE WHEN m.kind = ?3 THEN 1.5 ELSE 0.0 END
                                + CASE
                                    WHEN ?4 IS NOT NULL AND m.year IS NOT NULL THEN
                                        CASE
                                            WHEN ABS(m.year - ?4) <= 3 THEN 1.2
                                            WHEN ABS(m.year - ?4) <= 7 THEN 0.7
                                            WHEN ABS(m.year - ?4) <= 15 THEN 0.3
                                            ELSE 0.0
                                        END
                                    ELSE 0.0
                                  END
                            ) AS sim_score
                     FROM candidate_ids c
                     INNER JOIN media_item m ON m.id = c.item_id
                     LEFT JOIN genre_hits gh ON gh.item_id = m.id
                     LEFT JOIN credit_hits ch ON ch.item_id = m.id
                     WHERE m.kind IN ('movie', 'series', 'other')
                       AND m.parent_id IS NULL
                       AND COALESCE(m.extra_type, '') = ''
                       AND m.is_nsfw = 0
                       AND m.id != ?1
                       AND m.id != ?2
                       AND (
                           COALESCE(gh.shared_genres, 0) > 0
                           OR COALESCE(ch.shared_people, 0) > 0
                           OR (m.kind = ?3 AND ?4 IS NOT NULL AND m.year IS NOT NULL AND ABS(m.year - ?4) <= 10)
                       )
                 )
                 SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                        m.title, m.original_title, m.year,
                        CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                        m.rating, m.duration_ms,
                        m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                        {pos_expr}, {watched_expr}, m.is_favorite,
                        0,
                        COALESCE(m.overlay_json, '')
                 FROM scored sc
                 INNER JOIN media_item m ON m.id = sc.id
                 {progress_join}
                 ORDER BY sc.sim_score DESC,
                          COALESCE(m.rating, 0.0) DESC,
                          m.added_at DESC,
                          m.id ASC
                 LIMIT ?7"
            );

            let mut values = vec![
                Value::Integer(target_id),
                Value::Integer(raw_id),
                Value::Text(target_kind.as_str().to_string()),
                match target_year {
                    Some(y) => Value::Integer(i64::from(y)),
                    None => Value::Null,
                },
                Value::Integer(target_genre_count),
                Value::Integer(candidate_cap),
                Value::Integer(sql_limit),
            ];
            if is_member {
                values.push(Value::Integer(profile.as_ref().map(|p| p.id).unwrap_or(0)));
            }

            let mut stmt = conn.prepare(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    Ok((map_summary_row(r)?, r.get::<_, String>(21)?))
                })
                .db()?;
            let mut out = Vec::new();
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
                out.push(summary);
                if out.len() >= limit as usize {
                    break;
                }
            }
            crate::populate_episode_counts(conn, &mut out)?;
            Ok(out)
        })
        .await
    }

    /// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」，并写入 HLC 跨设备同步操作。
    pub async fn mark_series_or_season_watched(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
    ) -> Result<u32> {
        self.mark_series_or_season_watched_inner(series_id, season_no, watched, None)
            .await
    }

    /// 按家庭档案原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」。
    ///
    /// - 默认 `"owner"` 主档案写入 `watch_progress` + HLC 同步队列并清理主档案陈旧 `profile_watch_progress`；
    /// - 家庭成员档案仅写入 `profile_watch_progress`，不污染主档案进度且执行内容分级检查。
    pub async fn mark_series_or_season_watched_for_profile(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
        profile_id: i64,
    ) -> Result<u32> {
        let profile = self.get_profile(profile_id).await?;
        self.mark_series_or_season_watched_inner(series_id, season_no, watched, Some(profile))
            .await
    }

    async fn mark_series_or_season_watched_inner(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
        profile: Option<UserProfile>,
    ) -> Result<u32> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;

            if let Some(ref prof) = profile {
                if prof.is_kids || prof.max_rating.is_some() {
                    if let Some((parent_id, overlay)) = tx
                        .query_row(
                            "SELECT parent_id, COALESCE(overlay_json, '') FROM media_item WHERE id = ?1",
                            params![series_id.0],
                            |r| Ok((r.get::<_, Option<i64>>(0)?, r.get::<_, String>(1)?)),
                        )
                        .optional()
                        .db()?
                    {
                        if !item_allowed_for_profile_in_db(&tx, prof, series_id.0, parent_id, &overlay)? {
                            return Err(FiraError::new(
                                ErrorCode::PermissionDenied,
                                format!(
                                    "media item {series_id} is restricted for profile '{}'",
                                    prof.name
                                ),
                            ));
                        }
                    }
                }
            }

            let mut targets: Vec<(String, i64)> = Vec::new();
            if let Some(s_no) = season_no {
                let mut stmt = tx
                    .prepare(
                        "SELECT uid, duration_ms
                         FROM media_item
                         WHERE parent_id = ?1
                           AND kind = 'episode'
                           AND COALESCE(season_no, 0) = ?2
                         ORDER BY COALESCE(episode_no, 0) ASC, id ASC",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![series_id.0, s_no], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0)))
                    })
                    .db()?;
                for row in rows {
                    targets.push(row.db()?);
                }
            } else {
                let mut stmt = tx
                    .prepare(
                        "SELECT uid, duration_ms
                         FROM media_item
                         WHERE parent_id = ?1 AND kind = 'episode'
                         ORDER BY COALESCE(season_no, 0) ASC, COALESCE(episode_no, 0) ASC, id ASC",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![series_id.0], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0)))
                    })
                    .db()?;
                for row in rows {
                    targets.push(row.db()?);
                }

                // 若传入的是电影/单集且没有子集，退化为标记该条目自身
                if targets.is_empty() {
                    if let Some((uid, dur)) = tx
                        .query_row(
                            "SELECT uid, duration_ms FROM media_item WHERE id = ?1 AND kind != 'series'",
                            params![series_id.0],
                            |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
                        )
                        .optional()
                        .db()?
                    {
                        targets.push((uid, dur));
                    }
                }
            }

            if targets.is_empty() {
                tx.commit().db()?;
                return Ok(0);
            }

            let now = now_ms();
            let mut updated = 0u32;
            let is_member = profile
                .as_ref()
                .is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);

            if is_member {
                let pid = profile.as_ref().map(|p| p.id).unwrap_or(0);
                for (uid, item_duration_ms) in targets {
                    if watched {
                        tx.execute(
                            "INSERT INTO profile_watch_progress
                             (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                             VALUES (?1, ?2, ?3, ?3, 1, 1, ?4)
                             ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                               position_ms = CASE
                                 WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                                 ELSE excluded.position_ms
                               END,
                               duration_ms = CASE
                                 WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                                 ELSE excluded.duration_ms
                               END,
                               is_watched = 1,
                               play_count = MAX(profile_watch_progress.play_count, 1),
                               last_played_at = excluded.last_played_at",
                            params![pid, uid, item_duration_ms, now],
                        )
                        .db()?;
                    } else {
                        tx.execute(
                            "INSERT INTO profile_watch_progress
                             (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                             VALUES (?1, ?2, 0, ?3, 0, 0, ?4)
                             ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                               position_ms = 0,
                               is_watched = 0,
                               last_played_at = excluded.last_played_at",
                            params![pid, uid, item_duration_ms, now],
                        )
                        .db()?;
                    }
                    updated += 1;
                }
                tx.commit().db()?;
                return Ok(updated);
            }

            let owner_pid = profile.as_ref().map(|p| p.id);
            for (uid, item_duration_ms) in targets {
                if watched {
                    tx.execute(
                        "INSERT INTO watch_progress
                         (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                          sub_offset_ms, audio_offset_ms)
                         VALUES (?1, ?2, ?2, 1, 1, ?3, 0, 0)
                         ON CONFLICT(item_uid) DO UPDATE SET
                           position_ms = CASE
                             WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                             ELSE excluded.position_ms
                           END,
                           duration_ms = CASE
                             WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                             ELSE excluded.duration_ms
                           END,
                           is_watched = 1,
                           play_count = MAX(watch_progress.play_count, 1),
                           last_played_at = excluded.last_played_at",
                        params![uid, item_duration_ms, now],
                    )
                    .db()?;
                } else {
                    tx.execute(
                        "INSERT INTO watch_progress
                         (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                          sub_offset_ms, audio_offset_ms)
                         VALUES (?1, 0, ?2, 0, 0, ?3, 0, 0)
                         ON CONFLICT(item_uid) DO UPDATE SET
                           position_ms = 0,
                           is_watched = 0,
                           last_played_at = excluded.last_played_at",
                        params![uid, item_duration_ms, now],
                    )
                    .db()?;
                }
                if let Some(pid) = owner_pid {
                    tx.execute(
                        "DELETE FROM profile_watch_progress WHERE profile_id = ?1 AND media_uid = ?2",
                        params![pid, uid],
                    )
                    .db()?;
                }

                let eff: Option<(i64, i64, i32, i64, i64)> = tx
                    .query_row(
                        "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at
                         FROM watch_progress WHERE item_uid = ?1",
                        params![uid],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                    )
                    .optional()
                    .db()?;

                if let Some((pos, dur, is_w, plays, last)) = eff {
                    for (field, value) in [
                        ("position_ms", json!(pos)),
                        ("duration_ms", json!(dur)),
                        ("is_watched", json!(is_w != 0)),
                        ("play_count", json!(plays)),
                        ("last_played_at", json!(last)),
                    ] {
                        enqueue_local_op(
                            &tx,
                            EntityKind::WatchProgress,
                            &uid,
                            field,
                            Some(value),
                        )?;
                    }
                }
                updated += 1;
            }

            tx.commit().db()?;
            Ok(updated)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::credits::{CreditInput, CreditRole};
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{SourceConfig, SourceKind, WatchProgress};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    fn scanned_video(rel: &str, year: Option<i32>, rating: Option<f32>) -> ScannedVideo {
        let (parent, file) = match rel.rsplit_once('/') {
            Some((p, f)) => (Some(p), f),
            None => (None, rel),
        };
        let mut parsed = parse_video_filename(file, parent);
        if let Some(y) = year {
            parsed.year = Some(y);
        }
        let nfo = rating.map(|r| fira_scanner::nfo::ParsedNfo {
            rating: Some(r),
            ..Default::default()
        });
        ScannedVideo {
            path: VfsPath::parse(rel).expect("path"),
            size: 1_000_000,
            mtime_ms: 1_700_000_000_000,
            parsed,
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
        }
    }

    async fn setup_lib(tag: &str) -> (Library, std::path::PathBuf, fira_types::SourceId) {
        let db = std::env::temp_dir().join(format!(
            "fira_jellyfin_parity_{tag}_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db);
        let lib = Library::open(&db).expect("open db");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Test".into(),
                addresses: vec!["/mnt/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("source");
        (lib, db, sid)
    }

    #[tokio::test]
    async fn next_up_advances_across_seasons_skips_specials_and_excludes_in_progress() {
        let (lib, db, sid) = setup_lib("next_up").await;

        lib.ingest_scanned_videos(
            sid,
            vec![
                // Series A: S00E01 special + S01E01 + S01E02 + S02E01
                scanned_video("Alpha/Alpha.S00E01.mkv", Some(2022), None),
                scanned_video("Alpha/Alpha.S01E01.mkv", Some(2022), None),
                scanned_video("Alpha/Alpha.S01E02.mkv", Some(2022), None),
                scanned_video("Alpha/Alpha.S02E01.mkv", Some(2022), None),
                // Series B: S01E01 + S01E02
                scanned_video("Beta/Beta.S01E01.mkv", Some(2023), None),
                scanned_video("Beta/Beta.S01E02.mkv", Some(2023), None),
                // Series C: S01E01 watched + S01E02 mid-play (Continue Watching, NOT Next Up) + S01E03
                scanned_video("Gamma/Gamma.S01E01.mkv", Some(2024), None),
                scanned_video("Gamma/Gamma.S01E02.mkv", Some(2024), None),
                scanned_video("Gamma/Gamma.S01E03.mkv", Some(2024), None),
                // Series D: completely finished
                scanned_video("Delta/Delta.S01E01.mkv", Some(2024), None),
            ],
        )
        .await
        .expect("ingest");

        let series = lib
            .list_media(Some(MediaKind::Series), 20, 0)
            .await
            .expect("series");
        let find_ep =
            |series_name: &str, s: u32, e: u32, all: &[(String, Vec<MediaItemSummary>)]| {
                all.iter()
                    .find(|(t, _)| t.eq_ignore_ascii_case(series_name))
                    .expect("series")
                    .1
                    .iter()
                    .find(|ep| ep.season_no == Some(s) && ep.episode_no == Some(e))
                    .expect("ep")
                    .clone()
            };

        let mut details = Vec::new();
        for s in &series {
            let d = lib.get_media_detail(s.id).await.expect("detail");
            details.push((s.title.clone(), d.episodes));
        }

        // Alpha: watched S01E02 (last_played = 1000) -> Next Up should jump to S02E01!
        let a_s1e2 = find_ep("Alpha", 1, 2, &details);
        lib.save_watch_progress(WatchProgress {
            item_uid: a_s1e2.uid.0.clone(),
            position_ms: 1_800_000,
            duration_ms: 1_800_000,
            is_watched: true,
            play_count: 1,
            last_played_at: 1000,
            ..Default::default()
        })
        .await
        .expect("save alpha");

        // Beta: nearly finished S01E01 (91%, last_played = 2000) -> Next Up should be Beta S01E02 FIRST!
        let b_s1e1 = find_ep("Beta", 1, 1, &details);
        lib.save_watch_progress(WatchProgress {
            item_uid: b_s1e1.uid.0.clone(),
            position_ms: 910_000,
            duration_ms: 1_000_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 2000,
            ..Default::default()
        })
        .await
        .expect("save beta");

        // Gamma: S01E01 watched, S01E02 at 30% -> should NOT appear in Next Up (it's in Continue Watching)
        let g_s1e1 = find_ep("Gamma", 1, 1, &details);
        let g_s1e2 = find_ep("Gamma", 1, 2, &details);
        lib.save_watch_progress(WatchProgress {
            item_uid: g_s1e1.uid.0.clone(),
            position_ms: 1_000_000,
            duration_ms: 1_000_000,
            is_watched: true,
            play_count: 1,
            last_played_at: 3000,
            ..Default::default()
        })
        .await
        .expect("save gamma 1");
        lib.save_watch_progress(WatchProgress {
            item_uid: g_s1e2.uid.0.clone(),
            position_ms: 300_000,
            duration_ms: 1_000_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 3500,
            ..Default::default()
        })
        .await
        .expect("save gamma 2");

        // Delta: S01E01 watched (no more episodes) -> excluded
        let d_s1e1 = find_ep("Delta", 1, 1, &details);
        lib.save_watch_progress(WatchProgress {
            item_uid: d_s1e1.uid.0.clone(),
            position_ms: 1_000_000,
            duration_ms: 1_000_000,
            is_watched: true,
            play_count: 1,
            last_played_at: 4000,
            ..Default::default()
        })
        .await
        .expect("save delta");

        let next_up = lib.list_next_up_episodes(10).await.expect("next_up");
        assert_eq!(next_up.len(), 2);
        // Beta was watched more recently (2000 > 1000)
        assert_eq!(next_up[0].season_no, Some(1));
        assert_eq!(next_up[0].episode_no, Some(2));
        // Alpha jumped from S01E02 -> S02E01 (skipping S00E01)
        assert_eq!(next_up[1].season_no, Some(2));
        assert_eq!(next_up[1].episode_no, Some(1));

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn similar_items_ranks_by_shared_genres_credits_kind_and_year() {
        let (lib, db, sid) = setup_lib("similar").await;

        lib.ingest_scanned_videos(
            sid,
            vec![
                scanned_video("Inception (2010).mkv", Some(2010), Some(8.8)),
                scanned_video("Interstellar (2014).mkv", Some(2014), Some(8.7)),
                scanned_video("Arrival (2016).mkv", Some(2016), Some(7.9)),
                scanned_video("Comedy Show/Comedy.S01E01.mkv", Some(1995), Some(7.5)),
            ],
        )
        .await
        .expect("ingest");

        let all = lib.list_media(None, 20, 0).await.expect("list");
        let id_of = |name: &str| all.iter().find(|m| m.title.contains(name)).expect(name).id;

        let inception = id_of("Inception");
        let interstellar = id_of("Interstellar");
        let arrival = id_of("Arrival");
        let comedy = id_of("Comedy");

        // Shared genres: Inception + Interstellar + Arrival share Sci-Fi; Inception + Interstellar also share Thriller & director Nolan
        lib.upsert_item_genres(inception, vec!["Sci-Fi".into(), "Thriller".into()])
            .await
            .unwrap();
        lib.upsert_item_genres(interstellar, vec!["Sci-Fi".into(), "Thriller".into()])
            .await
            .unwrap();
        lib.upsert_item_genres(arrival, vec!["Sci-Fi".into(), "Drama".into()])
            .await
            .unwrap();
        lib.upsert_item_genres(comedy, vec!["Comedy".into()])
            .await
            .unwrap();

        let nolan = CreditInput {
            name: "Christopher Nolan".into(),
            original_name: None,
            tmdb_id: Some(525),
            biography: None,
            profile_image_path: None,
            role: CreditRole::Director,
            character_name: None,
            position: 0,
        };
        lib.upsert_item_credits(inception, vec![nolan.clone()])
            .await
            .unwrap();
        lib.upsert_item_credits(interstellar, vec![nolan])
            .await
            .unwrap();

        let similar = lib.list_similar_items(inception, 5).await.expect("similar");
        assert_eq!(similar.len(), 2);
        // Interstellar (2 shared genres + shared director + 4yr gap) must beat Arrival (1 shared genre)
        assert_eq!(similar[0].id, interstellar);
        assert_eq!(similar[1].id, arrival);
        // Unrelated comedy series from 1995 excluded
        assert!(!similar.iter().any(|s| s.id == comedy));

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn bulk_mark_season_and_series_watched_updates_progress_and_emits_hlc_sync_ops() {
        let (lib, db, sid) = setup_lib("bulk_watched").await;

        lib.ingest_scanned_videos(
            sid,
            vec![
                scanned_video("Frieren/Frieren.S01E01.mkv", Some(2023), None),
                scanned_video("Frieren/Frieren.S01E02.mkv", Some(2023), None),
                scanned_video("Frieren/Frieren.S02E01.mkv", Some(2023), None),
            ],
        )
        .await
        .expect("ingest");

        let series_id = lib
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .expect("series")[0]
            .id;

        // 1. Mark only Season 1 watched
        let marked_s1 = lib
            .mark_series_or_season_watched(series_id, Some(1), true)
            .await
            .expect("mark s1 watched");
        assert_eq!(marked_s1, 2);

        let detail = lib.get_media_detail(series_id).await.expect("detail");
        for ep in &detail.episodes {
            if ep.season_no == Some(1) {
                assert!(ep.is_watched);
                let wp = lib
                    .watch_progress(ep.uid.0.clone())
                    .await
                    .unwrap()
                    .expect("wp");
                assert_eq!(wp.play_count, 1);
            } else {
                assert!(!ep.is_watched);
            }
        }

        // Next Up should now point directly to S02E01!
        let next_up = lib.list_next_up_episodes(5).await.expect("next up");
        assert_eq!(next_up.len(), 1);
        assert_eq!(next_up[0].season_no, Some(2));
        assert_eq!(next_up[0].episode_no, Some(1));

        // Verify HLC sync ops emitted cleanly
        let ops = lib.list_pending_sync_ops(100).await.expect("ops");
        assert!(ops
            .iter()
            .any(|op| op.entity == EntityKind::WatchProgress && op.field == "is_watched"));

        // 2. Mark entire series unwatched
        let unmarked = lib
            .mark_series_or_season_watched(series_id, None, false)
            .await
            .expect("unmark all");
        assert_eq!(unmarked, 3);

        let detail_after = lib.get_media_detail(series_id).await.expect("detail after");
        assert!(detail_after
            .episodes
            .iter()
            .all(|e| !e.is_watched && e.position_ms == 0));
        assert!(lib
            .list_next_up_episodes(5)
            .await
            .expect("next up empty")
            .is_empty());

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn query_plans_use_partial_sfw_indexes_and_watch_progress_first() {
        let (lib, db, _sid) = setup_lib("query_plans").await;

        let plans: (Vec<String>, Vec<String>, Vec<String>) = lib
            .read(|conn| {
                let explain = |sql: &str| -> Result<Vec<String>> {
                    let mut stmt = conn.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).db()?;
                    let rows = stmt.query_map([], |r| r.get::<_, String>(3)).db()?;
                    let mut out = Vec::new();
                    for r in rows {
                        out.push(r.db()?);
                    }
                    Ok(out)
                };

                let top_movies = explain(
                    "SELECT mi.id FROM media_item mi
                     WHERE mi.is_nsfw = 0 AND mi.kind = 'movie' AND mi.parent_id IS NULL
                     ORDER BY mi.added_at DESC, mi.sort_title ASC LIMIT 50",
                )?;
                let next_up = explain(
                    "WITH watched_series AS (
                         SELECT DISTINCT ep.parent_id AS series_id
                         FROM watch_progress w
                         CROSS JOIN media_item ep ON ep.uid = w.item_uid
                         WHERE ep.kind = 'episode' AND ep.parent_id IS NOT NULL
                           AND COALESCE(ep.season_no, 0) > 0 AND ep.is_nsfw = 0
                           AND (w.is_watched != 0 OR w.position_ms > 0)
                     )
                     SELECT m.id FROM watched_series ws
                     CROSS JOIN media_item p ON p.id = ws.series_id AND p.is_nsfw = 0
                     CROSS JOIN media_item m ON m.parent_id = ws.series_id
                     WHERE m.kind = 'episode' AND m.parent_id IS NOT NULL
                       AND COALESCE(m.season_no, 0) > 0 AND m.is_nsfw = 0",
                )?;
                let similar_genres = explain(
                    "SELECT mg.item_id, COUNT(*) FROM media_genre mg
                     WHERE mg.genre_id IN (SELECT genre_id FROM media_genre WHERE item_id = 1)
                       AND mg.item_id != 1
                     GROUP BY mg.item_id",
                )?;
                Ok((top_movies, next_up, similar_genres))
            })
            .await
            .expect("explain plans");

        let top_joined = plans.0.join(" | ");
        assert!(
            top_joined.contains("idx_media_item_sfw_top_added"),
            "expected partial index idx_media_item_sfw_top_added, got: {top_joined}"
        );
        let next_up_joined = plans.1.join(" | ");
        assert!(
            next_up_joined.contains("SCAN w")
                && (next_up_joined.contains("idx_media_item_sfw_episode_parent")
                    || next_up_joined.contains("idx_media_item_parent_kind")),
            "expected next_up to drive from watch_progress + episode parent index, got: {next_up_joined}"
        );
        let sim_joined = plans.2.join(" | ");
        assert!(
            sim_joined.contains("idx_media_genre_genre"),
            "expected similar_genres to use idx_media_genre_genre, got: {sim_joined}"
        );

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn next_up_inherits_parent_poster_and_merges_owner_profile_progress() {
        let (lib, db, sid) = setup_lib("next_up_art_owner").await;
        let mut ep1 = scanned_video("Show/Season 01/Show.S01E01.mkv", None, None);
        ep1.sidecar_poster = Some(VfsPath::parse("Show/poster.jpg").unwrap());
        ep1.sidecar_backdrop = Some(VfsPath::parse("Show/fanart.jpg").unwrap());
        let mut ep2 = scanned_video("Show/Season 01/Show.S01E02.mkv", None, None);
        ep2.sidecar_poster = Some(VfsPath::parse("Show/poster.jpg").unwrap());
        ep2.sidecar_backdrop = Some(VfsPath::parse("Show/fanart.jpg").unwrap());

        let mut resolved = HashMap::new();
        resolved.insert("Show/poster.jpg".into(), "/media/Show/poster.jpg".into());
        resolved.insert("Show/fanart.jpg".into(), "/media/Show/fanart.jpg".into());
        lib.ingest_scanned_videos_with_artwork(sid, vec![ep1, ep2], resolved)
            .await
            .expect("ingest");

        let series = lib
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap()
            .into_iter()
            .next()
            .unwrap();
        let detail = lib.get_media_detail(series.id).await.unwrap();
        let s01e01 = &detail.episodes[0];
        let owner = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .unwrap();

        // Save owner progress via profile_watch_progress -> Next Up for owner profile MUST pick up S01E02 with parent poster & backdrop.
        lib.save_profile_progress(
            owner.id,
            crate::SaveProfileProgressInput {
                media_uid: s01e01.uid.0.clone(),
                position_ms: 2_600_000,
                duration_ms: 2_700_000,
                is_watched: Some(true),
                last_played_at: Some(now_ms()),
            },
        )
        .await
        .expect("save owner profile progress");

        let next_up = lib
            .list_next_up_episodes_for_profile(Some(owner.id), 10)
            .await
            .expect("next_up");
        assert_eq!(next_up.len(), 1);
        assert_eq!(next_up[0].episode_no, Some(2));
        assert_eq!(
            next_up[0].poster_path.as_deref(),
            Some("/media/Show/poster.jpg")
        );
        assert_eq!(
            next_up[0].backdrop_path.as_deref(),
            Some("/media/Show/fanart.jpg")
        );

        let _ = std::fs::remove_file(&db);
    }
}
