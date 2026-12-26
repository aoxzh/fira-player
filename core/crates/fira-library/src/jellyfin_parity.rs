// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Jellyfin 对齐资料库查询与批量操作：
//! - 下一集推荐（Next Up）
//! - 相似影视推荐（More Like This）
//! - 整季 / 整剧批量标记已看 / 未看（原子事务 + HLC 同步）

use crate::db::{DbResultExt, Library};
use crate::sync_store::enqueue_local_op;
use fira_sync::EntityKind;
use fira_types::{now_ms, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::{params, OptionalExtension, Row};
use serde_json::json;
use std::collections::{HashMap, HashSet};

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
    ///
    /// 语义：
    /// - 仅针对正片分集（`season_no > 0`，跳过第 0 季特典），按 `(season_no, episode_no)` 排序；
    /// - 对每部用户至少看完（或播放 >= 90%）一集的剧集，定位其最高已看分集之后的下一集未看正片；
    /// - 若下一集已经处于中途播放（`position_ms > 0` 且未接近看完），则该集属于「继续观看（Continue Watching）」而非「Next Up」，跳过避免重复；
    /// - 结果按各剧集最近一次观看时间 `last_played_at` 倒序排列。
    pub async fn list_next_up_episodes(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        if limit == 0 {
            return Ok(Vec::new());
        }
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                            m.poster_path,
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), p.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0,
                            COALESCE(w.duration_ms, 0),
                            COALESCE(w.last_played_at, 0)
                     FROM media_item m
                     INNER JOIN media_item p ON p.id = m.parent_id
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE m.kind = 'episode'
                       AND m.parent_id IS NOT NULL
                       AND COALESCE(m.season_no, 0) > 0
                       AND COALESCE(m.is_nsfw, 0) = 0
                       AND COALESCE(p.is_nsfw, 0) = 0
                     ORDER BY m.parent_id ASC,
                              COALESCE(m.season_no, 0) ASC,
                              COALESCE(m.episode_no, 0) ASC,
                              m.sort_title ASC,
                              m.id ASC",
                )
                .db()?;

            struct EpRow {
                summary: MediaItemSummary,
                progress_duration_ms: u64,
                last_played_at: i64,
            }

            let mut by_series: HashMap<i64, Vec<EpRow>> = HashMap::new();
            let rows = stmt
                .query_map([], |r| {
                    let summary = map_summary_row(r)?;
                    let progress_duration_ms = r.get::<_, i64>(21)?.max(0) as u64;
                    let last_played_at = r.get::<_, i64>(22)?;
                    Ok(EpRow {
                        summary,
                        progress_duration_ms,
                        last_played_at,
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
    ///
    /// 按共享类型标签（`media_genre`）、共享导演/演职员（`media_credit`）、同媒体类型及年份接近度综合打分。
    pub async fn list_similar_items(
        &self,
        item_id: MediaItemId,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        if limit == 0 {
            return Ok(Vec::new());
        }
        self.read(move |conn| {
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

            // 1. 读取目标条目的类型集合与演职员集合
            let mut target_genres: HashSet<i64> = HashSet::new();
            {
                let mut stmt = conn
                    .prepare("SELECT genre_id FROM media_genre WHERE item_id = ?1")
                    .db()?;
                let rows = stmt
                    .query_map(params![target_id], |r| r.get::<_, i64>(0))
                    .db()?;
                for row in rows {
                    target_genres.insert(row.db()?);
                }
            }

            let mut target_credits: HashMap<i64, String> = HashMap::new();
            {
                let mut stmt = conn
                    .prepare("SELECT person_id, role FROM media_credit WHERE item_id = ?1")
                    .db()?;
                let rows = stmt
                    .query_map(params![target_id], |r| {
                        Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?))
                    })
                    .db()?;
                for row in rows {
                    let (pid, role) = row.db()?;
                    target_credits
                        .entry(pid)
                        .and_modify(|existing| {
                            if role == "director" {
                                *existing = role.clone();
                            }
                        })
                        .or_insert(role);
                }
            }

            // 2. 批量加载所有其他顶层条目的类型与演职员映射
            let mut cand_genres: HashMap<i64, HashSet<i64>> = HashMap::new();
            {
                let mut stmt = conn
                    .prepare(
                        "SELECT mg.item_id, mg.genre_id
                         FROM media_genre mg
                         INNER JOIN media_item m ON m.id = mg.item_id
                         WHERE m.kind IN ('movie', 'series', 'other') AND m.id != ?1",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![target_id], |r| {
                        Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?))
                    })
                    .db()?;
                for row in rows {
                    let (cid, gid) = row.db()?;
                    cand_genres.entry(cid).or_default().insert(gid);
                }
            }

            let mut cand_credits: HashMap<i64, Vec<(i64, String)>> = HashMap::new();
            {
                let mut stmt = conn
                    .prepare(
                        "SELECT mc.item_id, mc.person_id, mc.role
                         FROM media_credit mc
                         INNER JOIN media_item m ON m.id = mc.item_id
                         WHERE m.kind IN ('movie', 'series', 'other') AND m.id != ?1",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![target_id], |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, i64>(1)?,
                            r.get::<_, String>(2)?,
                        ))
                    })
                    .db()?;
                for row in rows {
                    let (cid, pid, role) = row.db()?;
                    cand_credits.entry(cid).or_default().push((pid, role));
                }
            }

            // 3. 遍历候选条目并计算相似度得分
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            (SELECT COUNT(*) FROM media_item c WHERE c.parent_id = m.id AND c.kind = 'episode'),
                            m.added_at
                     FROM media_item m
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE m.kind IN ('movie', 'series', 'other')
                       AND m.parent_id IS NULL
                       AND COALESCE(m.extra_type, '') = ''
                       AND COALESCE(m.is_nsfw, 0) = 0
                       AND m.id != ?1
                       AND m.id != ?2",
                )
                .db()?;

            let mut scored: Vec<(f64, f64, i64, MediaItemSummary)> = Vec::new();
            let rows = stmt
                .query_map(params![target_id, raw_id], |r| {
                    let summary = map_summary_row(r)?;
                    let added_at: i64 = r.get(21)?;
                    Ok((summary, added_at))
                })
                .db()?;

            for row in rows {
                let (summary, added_at) = row.db()?;
                let cid = summary.id.0;

                let shared_genres = cand_genres
                    .get(&cid)
                    .map(|g| g.intersection(&target_genres).count())
                    .unwrap_or(0);
                let union_genres = cand_genres
                    .get(&cid)
                    .map(|g| g.union(&target_genres).count())
                    .unwrap_or(0);

                let mut credit_score = 0.0_f64;
                let mut shared_people: HashSet<i64> = HashSet::new();
                if let Some(people) = cand_credits.get(&cid) {
                    for (pid, role) in people {
                        if let Some(target_role) = target_credits.get(pid) {
                            if shared_people.insert(*pid) {
                                let w = if role == "director" || target_role == "director" {
                                    4.5
                                } else if matches!(
                                    role.as_str(),
                                    "writer" | "studio"
                                ) || matches!(target_role.as_str(), "writer" | "studio")
                                {
                                    2.5
                                } else {
                                    2.0
                                };
                                credit_score += w;
                            }
                        }
                    }
                }

                let same_kind = summary.kind == target_kind;
                let year_diff = match (target_year, summary.year) {
                    (Some(a), Some(b)) => Some(a.abs_diff(b)),
                    _ => None,
                };

                if shared_genres == 0
                    && shared_people.is_empty()
                    && !(same_kind && year_diff.is_some_and(|d| d <= 10))
                {
                    continue;
                }

                let mut score = (shared_genres as f64) * 3.0 + credit_score;
                if shared_genres > 0 && union_genres > 0 {
                    score += 2.0 * (shared_genres as f64 / union_genres as f64);
                }
                if same_kind {
                    score += 1.5;
                }
                if let Some(diff) = year_diff {
                    if diff <= 3 {
                        score += 1.2;
                    } else if diff <= 7 {
                        score += 0.7;
                    } else if diff <= 15 {
                        score += 0.3;
                    }
                }

                let rating = f64::from(summary.rating.unwrap_or(0.0));
                scored.push((score, rating, added_at, summary));
            }

            scored.sort_by(|a, b| {
                b.0.total_cmp(&a.0)
                    .then_with(|| b.1.total_cmp(&a.1))
                    .then_with(|| b.2.cmp(&a.2))
                    .then_with(|| a.3.id.0.cmp(&b.3.id.0))
            });

            Ok(scored
                .into_iter()
                .take(limit as usize)
                .map(|(_, _, _, s)| s)
                .collect())
        })
        .await
    }

    /// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」，并写入 HLC 跨设备同步操作。
    ///
    /// - `watched == true`：`is_watched = 1`、`play_count = MAX(play_count, 1)`、`position_ms = duration_ms`；
    /// - `watched == false`：`is_watched = 0`、`position_ms = 0`；
    /// - 返回实际更新的条目数量。
    pub async fn mark_series_or_season_watched(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
    ) -> Result<u32> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;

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
}
