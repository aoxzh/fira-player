// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 片头/片尾/前情提要/下集预告区间持久化存储与整季传播（ENR-08）。

use crate::db::{DbResultExt, Library};
use fira_scanner::intro_detect::{
    propagate_season_segment, IntroSegmentKind, SeasonEpisodeSpec, SOURCE_CHAPTER, SOURCE_EMBY,
    SOURCE_JELLYFIN, SOURCE_MANUAL, SOURCE_SEASON_PROPAGATED,
};
use fira_types::{now_ms, FiraError, Result};
use rusqlite::{params, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// 写入或更新 `intro_segment` 表的输入结构。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IntroSegmentInput {
    /// 跨设备稳定媒体标识（`media_item.uid` / `item_stable_id`）。
    pub item_stable_id: String,
    /// 跳过区间类型。
    pub kind: IntroSegmentKind,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒，严格大于 `start_ms`）。
    pub end_ms: u64,
    /// 来源标识（`chapter` / `jellyfin` / `emby` / `manual` / `season_propagated`）。
    pub source: String,
    /// 置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

/// 持久化在 `intro_segment` 表中的记录。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IntroSegmentRecord {
    /// 自增主键 ID。
    pub id: i64,
    /// 跨设备稳定媒体标识。
    pub item_stable_id: String,
    /// 跳过区间类型。
    pub kind: IntroSegmentKind,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒）。
    pub end_ms: u64,
    /// 来源标识。
    pub source: String,
    /// 置信度（`0.0..=1.0`）。
    pub confidence: f32,
    /// 最近更新时间（Unix 毫秒）。
    pub updated_at: i64,
}

fn source_priority(source: &str) -> u8 {
    match source {
        SOURCE_MANUAL => 4,
        SOURCE_CHAPTER => 3,
        SOURCE_JELLYFIN | SOURCE_EMBY => 2,
        SOURCE_SEASON_PROPAGATED => 1,
        _ => 0,
    }
}

fn map_intro_segment_row(row: &Row<'_>) -> rusqlite::Result<IntroSegmentRecord> {
    let kind_raw: String = row.get(2)?;
    let kind = IntroSegmentKind::parse(&kind_raw).unwrap_or(IntroSegmentKind::Intro);
    let confidence: f64 = row.get(6)?;
    Ok(IntroSegmentRecord {
        id: row.get(0)?,
        item_stable_id: row.get(1)?,
        kind,
        start_ms: row.get::<_, i64>(3)?.max(0) as u64,
        end_ms: row.get::<_, i64>(4)?.max(0) as u64,
        source: row.get(5)?,
        confidence: confidence as f32,
        updated_at: row.get(7)?,
    })
}

fn upsert_segment_tx(
    conn: &rusqlite::Connection,
    input: &IntroSegmentInput,
    updated_at: i64,
) -> Result<IntroSegmentRecord> {
    let clamped_confidence = if input.confidence.is_finite() {
        input.confidence.clamp(0.0, 1.0)
    } else {
        0.0
    };
    conn.execute(
        "INSERT INTO intro_segment (
            item_stable_id, kind, start_ms, end_ms, source, confidence, updated_at
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
         ON CONFLICT(item_stable_id, kind, source) DO UPDATE SET
            start_ms = excluded.start_ms,
            end_ms = excluded.end_ms,
            confidence = excluded.confidence,
            updated_at = excluded.updated_at",
        params![
            input.item_stable_id,
            input.kind.as_str(),
            input.start_ms as i64,
            input.end_ms as i64,
            input.source,
            f64::from(clamped_confidence),
            updated_at,
        ],
    )
    .db()?;

    conn.query_row(
        "SELECT id, item_stable_id, kind, start_ms, end_ms, source, confidence, updated_at
         FROM intro_segment
         WHERE item_stable_id = ?1 AND kind = ?2 AND source = ?3",
        params![input.item_stable_id, input.kind.as_str(), input.source],
        map_intro_segment_row,
    )
    .db()
}

impl Library {
    /// 新增或覆盖一条跳过区间（按 `(item_stable_id, kind, source)` 幂等更新）。
    pub async fn upsert_intro_segment(
        &self,
        input: IntroSegmentInput,
    ) -> Result<IntroSegmentRecord> {
        let stable_id = input.item_stable_id.trim().to_string();
        let source = input.source.trim().to_string();
        if stable_id.is_empty() {
            return Err(FiraError::invalid(
                "upsert_intro_segment requires non-empty item_stable_id",
            ));
        }
        if source.is_empty() {
            return Err(FiraError::invalid(
                "upsert_intro_segment requires non-empty source",
            ));
        }
        if input.end_ms <= input.start_ms {
            return Err(FiraError::invalid(
                "upsert_intro_segment requires end_ms > start_ms",
            ));
        }

        let normalized = IntroSegmentInput {
            item_stable_id: stable_id,
            kind: input.kind,
            start_ms: input.start_ms,
            end_ms: input.end_ms,
            source,
            confidence: input.confidence,
        };
        let now = now_ms();
        self.write(move |conn| upsert_segment_tx(conn, &normalized, now))
            .await
    }

    /// 读取指定条目的全部跳过区间（按起始时间升序、同时间段按来源优先级与置信度降序）。
    pub async fn get_intro_segments(
        &self,
        item_stable_id: &str,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let stable_id = item_stable_id.to_string();
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, item_stable_id, kind, start_ms, end_ms, source, confidence, updated_at
                     FROM intro_segment
                     WHERE item_stable_id = ?1
                     ORDER BY start_ms ASC, confidence DESC, id ASC",
                )
                .db()?;
            let rows = stmt
                .query_map(params![stable_id], map_intro_segment_row)
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            out.sort_by(|a, b| {
                a.start_ms
                    .cmp(&b.start_ms)
                    .then_with(|| source_priority(&b.source).cmp(&source_priority(&a.source)))
                    .then_with(|| b.confidence.total_cmp(&a.confidence))
            });
            Ok(out)
        })
        .await
    }

    /// 按 PRD 优先级（`manual` > `chapter` > `jellyfin`/`emby` > `season_propagated`）为每种类型选出唯一生效区间。
    pub async fn resolve_effective_intro_segments(
        &self,
        item_stable_id: &str,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let all = self.get_intro_segments(item_stable_id).await?;
        let mut chosen: HashMap<IntroSegmentKind, IntroSegmentRecord> = HashMap::new();
        for seg in all {
            match chosen.get(&seg.kind) {
                Some(cur) => {
                    let cur_key = (source_priority(&cur.source), cur.updated_at);
                    let new_key = (source_priority(&seg.source), seg.updated_at);
                    if new_key > cur_key || (new_key == cur_key && seg.confidence > cur.confidence)
                    {
                        chosen.insert(seg.kind, seg);
                    }
                }
                None => {
                    chosen.insert(seg.kind, seg);
                }
            }
        }
        let mut out: Vec<IntroSegmentRecord> = chosen.into_values().collect();
        out.sort_by_key(|s| s.start_ms);
        Ok(out)
    }

    /// 删除指定条目的跳过区间（可按 `kind` 与 `source` 精确过滤），返回删除行数。
    pub async fn delete_intro_segment(
        &self,
        item_stable_id: &str,
        kind: Option<IntroSegmentKind>,
        source: Option<&str>,
    ) -> Result<u64> {
        let stable_id = item_stable_id.to_string();
        let source_owned = source.map(str::to_string);
        self.write(move |conn| {
            let deleted = match (kind, source_owned) {
                (Some(k), Some(s)) => conn
                    .execute(
                        "DELETE FROM intro_segment
                         WHERE item_stable_id = ?1 AND kind = ?2 AND source = ?3",
                        params![stable_id, k.as_str(), s],
                    )
                    .db()?,
                (Some(k), None) => conn
                    .execute(
                        "DELETE FROM intro_segment
                         WHERE item_stable_id = ?1 AND kind = ?2",
                        params![stable_id, k.as_str()],
                    )
                    .db()?,
                (None, Some(s)) => conn
                    .execute(
                        "DELETE FROM intro_segment
                         WHERE item_stable_id = ?1 AND source = ?2",
                        params![stable_id, s],
                    )
                    .db()?,
                (None, None) => conn
                    .execute(
                        "DELETE FROM intro_segment WHERE item_stable_id = ?1",
                        params![stable_id],
                    )
                    .db()?,
            };
            Ok(deleted as u64)
        })
        .await
    }

    /// 按主键 ID 删除单条跳过区间记录。
    pub async fn delete_intro_segment_by_id(&self, id: i64) -> Result<bool> {
        self.write(move |conn| {
            let deleted = conn
                .execute("DELETE FROM intro_segment WHERE id = ?1", params![id])
                .db()?;
            Ok(deleted > 0)
        })
        .await
    }

    /// 将当前单集手动标记的 OP/ED 保存为 `manual`，并传播到同剧集同季的所有兄弟单集（来源记为 `season_propagated`）。
    ///
    /// 返回本次写入的全部记录（首条为源单集的 `manual` 记录，其余为兄弟单集的传播候选）。
    pub async fn apply_season_intro_segments(
        &self,
        source_item_stable_id: &str,
        kind: IntroSegmentKind,
        start_ms: u64,
        end_ms: u64,
    ) -> Result<Vec<IntroSegmentRecord>> {
        let stable_id = source_item_stable_id.trim().to_string();
        if stable_id.is_empty() {
            return Err(FiraError::invalid(
                "apply_season_intro_segments requires non-empty item_stable_id",
            ));
        }
        if end_ms <= start_ms {
            return Err(FiraError::invalid(
                "apply_season_intro_segments requires end_ms > start_ms",
            ));
        }

        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;

            let primary = upsert_segment_tx(
                &tx,
                &IntroSegmentInput {
                    item_stable_id: stable_id.clone(),
                    kind,
                    start_ms,
                    end_ms,
                    source: SOURCE_MANUAL.to_string(),
                    confidence: 1.0,
                },
                now,
            )?;

            let mut results = vec![primary];

            // 查询源单集所属的剧集与季号
            let parent_and_season: Option<(Option<i64>, Option<i64>)> = tx
                .query_row(
                    "SELECT parent_id, season_no
                     FROM media_item
                     WHERE uid = ?1 AND kind = 'episode'",
                    params![stable_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .db()?;

            if let Some((Some(parent_id), season_no)) = parent_and_season {
                let mut stmt = tx
                    .prepare(
                        "SELECT uid, duration_ms
                         FROM media_item
                         WHERE parent_id = ?1
                           AND kind = 'episode'
                           AND COALESCE(season_no, 1) = COALESCE(?2, 1)
                           AND uid != ?3
                         ORDER BY episode_no ASC, id ASC",
                    )
                    .db()?;
                let sibling_rows = stmt
                    .query_map(params![parent_id, season_no, stable_id], |r| {
                        Ok(SeasonEpisodeSpec {
                            item_stable_id: r.get(0)?,
                            duration_ms: r.get::<_, i64>(1)?.max(0) as u64,
                        })
                    })
                    .db()?;
                let mut siblings = Vec::new();
                for row in sibling_rows {
                    siblings.push(row.db()?);
                }
                drop(stmt);

                let propagated =
                    propagate_season_segment(&stable_id, kind, start_ms, end_ms, &siblings);
                for item in propagated {
                    let rec = upsert_segment_tx(
                        &tx,
                        &IntroSegmentInput {
                            item_stable_id: item.item_stable_id,
                            kind: item.segment.kind,
                            start_ms: item.segment.start_ms,
                            end_ms: item.segment.end_ms,
                            source: SOURCE_SEASON_PROPAGATED.to_string(),
                            confidence: item.segment.confidence,
                        },
                        now,
                    )?;
                    results.push(rec);
                }
            }

            tx.commit().db()?;
            Ok(results)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "fira_intro_seg_{tag}_{}_{n}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    #[tokio::test]
    async fn intro_segment_crud_and_priority_resolution() {
        let db_path = temp_db("crud");
        let lib = Library::open(&db_path).expect("open db");

        let chapter_rec = lib
            .upsert_intro_segment(IntroSegmentInput {
                item_stable_id: "tmdb:tv:200:s1e1".into(),
                kind: IntroSegmentKind::Intro,
                start_ms: 10_000,
                end_ms: 100_000,
                source: SOURCE_CHAPTER.into(),
                confidence: 0.9,
            })
            .await
            .expect("upsert chapter");
        assert!(chapter_rec.id > 0);
        assert_eq!(chapter_rec.start_ms, 10_000);

        // 幂等更新相同 (item_stable_id, kind, source)
        let updated = lib
            .upsert_intro_segment(IntroSegmentInput {
                item_stable_id: "tmdb:tv:200:s1e1".into(),
                kind: IntroSegmentKind::Intro,
                start_ms: 12_000,
                end_ms: 102_000,
                source: SOURCE_CHAPTER.into(),
                confidence: 0.95,
            })
            .await
            .expect("update chapter");
        assert_eq!(updated.start_ms, 12_000);
        assert_eq!(updated.end_ms, 102_000);

        // 插入手动标记，生效优先级高于 chapter
        lib.upsert_intro_segment(IntroSegmentInput {
            item_stable_id: "tmdb:tv:200:s1e1".into(),
            kind: IntroSegmentKind::Intro,
            start_ms: 15_000,
            end_ms: 105_000,
            source: SOURCE_MANUAL.into(),
            confidence: 1.0,
        })
        .await
        .expect("upsert manual");

        let all = lib
            .get_intro_segments("tmdb:tv:200:s1e1")
            .await
            .expect("get segments");
        assert_eq!(all.len(), 2);

        let effective = lib
            .resolve_effective_intro_segments("tmdb:tv:200:s1e1")
            .await
            .expect("resolve");
        assert_eq!(effective.len(), 1);
        assert_eq!(effective[0].source, SOURCE_MANUAL);
        assert_eq!(effective[0].start_ms, 15_000);

        // 删除手动标记后自动回落到 chapter
        let removed = lib
            .delete_intro_segment(
                "tmdb:tv:200:s1e1",
                Some(IntroSegmentKind::Intro),
                Some(SOURCE_MANUAL),
            )
            .await
            .expect("delete manual");
        assert_eq!(removed, 1);

        let effective_after = lib
            .resolve_effective_intro_segments("tmdb:tv:200:s1e1")
            .await
            .expect("resolve after delete");
        assert_eq!(effective_after.len(), 1);
        assert_eq!(effective_after[0].source, SOURCE_CHAPTER);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn apply_season_intro_segments_propagates_to_same_season_siblings() {
        let db_path = temp_db("season");
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Anime".into(),
                addresses: vec!["C:\\Anime".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let make_ep = |name: &str, duration_ms: u64| ScannedVideo {
            path: VfsPath::parse(&format!("Frieren/{name}")).expect("path"),
            size: 100_000,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename(name, Some("Frieren")),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".into(),
                duration_ms,
                ..Default::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };

        let scanned = vec![
            make_ep("Frieren S01E01.mkv", 1_440_000),
            make_ep("Frieren S01E02.mkv", 1_440_000),
            make_ep("Frieren S01E03.mkv", 1_360_000),
            make_ep("Frieren S02E01.mkv", 1_440_000),
        ];

        lib.ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");

        let series_list = lib
            .list_media(Some(fira_types::MediaKind::Series), 10, 0)
            .await
            .expect("list series");
        assert_eq!(series_list.len(), 1);
        let detail = lib
            .get_media_detail(series_list[0].id)
            .await
            .expect("detail");
        assert_eq!(detail.episodes.len(), 4);

        let s1e1 = detail
            .episodes
            .iter()
            .find(|e| e.season_no == Some(1) && e.episode_no == Some(1))
            .expect("s1e1");
        let s1e2 = detail
            .episodes
            .iter()
            .find(|e| e.season_no == Some(1) && e.episode_no == Some(2))
            .expect("s1e2");
        let s1e3 = detail
            .episodes
            .iter()
            .find(|e| e.season_no == Some(1) && e.episode_no == Some(3))
            .expect("s1e3");
        let s2e1 = detail
            .episodes
            .iter()
            .find(|e| e.season_no == Some(2) && e.episode_no == Some(1))
            .expect("s2e1");

        let applied = lib
            .apply_season_intro_segments(&s1e1.uid.0, IntroSegmentKind::Outro, 1_310_000, 1_400_000)
            .await
            .expect("apply season");

        // 应覆盖 S01E01(manual)、S01E02(propagated)、S01E03(propagated, 截断到 1_360_000)，不影响 S02E01
        assert_eq!(applied.len(), 3);
        assert_eq!(applied[0].item_stable_id, s1e1.uid.0);
        assert_eq!(applied[0].source, SOURCE_MANUAL);

        let ep2_segs = lib.get_intro_segments(&s1e2.uid.0).await.expect("ep2");
        assert_eq!(ep2_segs.len(), 1);
        assert_eq!(ep2_segs[0].source, SOURCE_SEASON_PROPAGATED);
        assert_eq!(ep2_segs[0].start_ms, 1_310_000);
        assert_eq!(ep2_segs[0].end_ms, 1_400_000);

        let ep3_segs = lib.get_intro_segments(&s1e3.uid.0).await.expect("ep3");
        assert_eq!(ep3_segs.len(), 1);
        assert_eq!(ep3_segs[0].start_ms, 1_310_000);
        assert_eq!(ep3_segs[0].end_ms, 1_360_000);

        let s2_segs = lib.get_intro_segments(&s2e1.uid.0).await.expect("s2e1");
        assert!(s2_segs.is_empty());

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn ingests_jellyfin_media_segments_json_into_sqlite() {
        use fira_scanner::intro_detect::{normalize_media_segments, MediaSegmentsResponse};

        let db_path = temp_db("jellyfin_json");
        let lib = Library::open(&db_path).expect("open db");

        let json = r#"{
            "Items": [
                {"Type": "Intro", "StartTicks": 150000000, "EndTicks": 1050000000},
                {"Type": "Outro", "StartTicks": 13200000000, "EndTicks": 14100000000},
                {"Type": "Commercial", "StartTicks": 5000000000, "EndTicks": 5200000000}
            ]
        }"#;
        let resp: MediaSegmentsResponse = serde_json::from_str(json).expect("parse jellyfin json");
        let segments = normalize_media_segments(&resp.items, SOURCE_JELLYFIN);
        assert_eq!(segments.len(), 2);

        for seg in segments {
            lib.upsert_intro_segment(IntroSegmentInput {
                item_stable_id: "tmdb:tv:999:s1e1".into(),
                kind: seg.kind,
                start_ms: seg.start_ms,
                end_ms: seg.end_ms,
                source: seg.source,
                confidence: seg.confidence,
            })
            .await
            .expect("persist jellyfin segment");
        }

        let stored = lib
            .get_intro_segments("tmdb:tv:999:s1e1")
            .await
            .expect("get stored");
        assert_eq!(stored.len(), 2);
        assert_eq!(stored[0].kind, IntroSegmentKind::Intro);
        assert_eq!(stored[0].start_ms, 15_000);
        assert_eq!(stored[0].end_ms, 105_000);
        assert_eq!(stored[1].kind, IntroSegmentKind::Outro);
        assert_eq!(stored[1].start_ms, 1_320_000);
        assert_eq!(stored[1].end_ms, 1_410_000);

        let _ = std::fs::remove_file(&db_path);
    }
}
