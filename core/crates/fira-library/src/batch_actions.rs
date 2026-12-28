// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 原子批量资料库操作（F1 Batch Multi-Select Library Management）：
//! 支持多选影片的已看/未看、收藏/取消收藏、加入/移出片单与清除续播断点，
//! 全程严格遵守家庭档案进度隔离、儿童模式内容分级与非 NSFW 边界。

use crate::db::{DbResultExt, Library};
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use crate::sync_store::enqueue_local_op;
use fira_sync::EntityKind;
use fira_types::{now_ms, FiraError, MediaKind, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::HashSet;

/// 单次批量请求允许的最大条目数，防止恶意或误操作造成长事务锁表。
pub const MAX_BATCH_ACTION_ITEMS: usize = 2_000;

/// 支持的资料库批量操作类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BatchLibraryActionKind {
    /// 批量标记已看（剧集同步标记其全部分集）。
    MarkWatched,
    /// 批量标记未看（清零断点）。
    MarkUnwatched,
    /// 批量加入收藏。
    SetFavorite,
    /// 批量取消收藏。
    UnsetFavorite,
    /// 批量加入手动片单（需提供 `collection_id`）。
    AddToCollection,
    /// 批量移出手动片单（需提供 `collection_id`）。
    RemoveFromCollection,
    /// 批量清除「继续观看」未看完断点。
    ClearProgress,
}

/// 批量操作请求载荷。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchLibraryActionRequest {
    /// 目标操作类型。
    pub action: BatchLibraryActionKind,
    /// 目标影视条目 ID 列表（自动去重并忽略 `<= 0`）。
    pub item_ids: Vec<i64>,
    /// 可选家庭档案 ID（`None` 时按主档案语义执行）。
    #[serde(default)]
    pub profile_id: Option<i64>,
    /// 可选目标手动片单 ID（仅 `AddToCollection` / `RemoveFromCollection` 必填）。
    #[serde(default)]
    pub collection_id: Option<i64>,
}

/// 批量操作执行汇总报告。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BatchLibraryActionReport {
    /// 执行的操作类型名称。
    pub action: String,
    /// 去重后的有效请求条目数。
    pub requested: u32,
    /// 成功变更条目数。
    pub succeeded: u32,
    /// 因权限受限（儿童模式/分级/NSFW）、不存在或已处于目标状态而跳过的条目数。
    pub skipped: u32,
    /// 执行失败的条目数。
    pub failed: u32,
    /// 摘要错误说明（最多保留 20 条）。
    pub errors: Vec<String>,
}

fn action_kind_str(kind: BatchLibraryActionKind) -> &'static str {
    match kind {
        BatchLibraryActionKind::MarkWatched => "mark_watched",
        BatchLibraryActionKind::MarkUnwatched => "mark_unwatched",
        BatchLibraryActionKind::SetFavorite => "set_favorite",
        BatchLibraryActionKind::UnsetFavorite => "unset_favorite",
        BatchLibraryActionKind::AddToCollection => "add_to_collection",
        BatchLibraryActionKind::RemoveFromCollection => "remove_from_collection",
        BatchLibraryActionKind::ClearProgress => "clear_progress",
    }
}

fn collect_watched_targets(
    conn: &Connection,
    item_id: i64,
    uid: String,
    kind: MediaKind,
    duration_ms: i64,
) -> Result<Vec<(String, i64)>> {
    let mut targets = vec![(uid, duration_ms)];
    if kind == MediaKind::Series {
        let mut stmt = conn
            .prepare(
                "SELECT uid, duration_ms
                 FROM media_item
                 WHERE parent_id = ?1 AND kind = 'episode' AND COALESCE(is_nsfw, 0) = 0",
            )
            .db()?;
        let rows = stmt
            .query_map(params![item_id], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0)))
            })
            .db()?;
        for row in rows {
            targets.push(row.db()?);
        }
    }
    Ok(targets)
}

fn apply_watched_for_targets(
    tx: &rusqlite::Transaction<'_>,
    targets: &[(String, i64)],
    watched: bool,
    profile: Option<&UserProfile>,
    now: i64,
) -> Result<()> {
    let is_member = profile.is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);
    if is_member {
        let pid = profile.map(|p| p.id).unwrap_or(0);
        for (uid, dur) in targets {
            if watched {
                tx.execute(
                    "INSERT INTO profile_watch_progress
                     (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                     VALUES (?1, ?2, ?3, ?3, 1, 1, ?4)
                     ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                       duration_ms = CASE
                         WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                         ELSE excluded.duration_ms
                       END,
                       position_ms = CASE
                         WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                         ELSE excluded.position_ms
                       END,
                       is_watched = 1,
                       play_count = CASE
                         WHEN profile_watch_progress.is_watched = 0 THEN MAX(profile_watch_progress.play_count, 0) + 1
                         ELSE MAX(profile_watch_progress.play_count, 1)
                       END,
                       last_played_at = excluded.last_played_at",
                    params![pid, uid, dur, now],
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
                    params![pid, uid, dur, now],
                )
                .db()?;
            }
        }
        return Ok(());
    }

    let owner_pid = profile.map(|p| p.id);
    for (uid, dur) in targets {
        if watched {
            tx.execute(
                "INSERT INTO watch_progress
                 (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                  sub_offset_ms, audio_offset_ms)
                 VALUES (?1, ?2, ?2, 1, 1, ?3, 0, 0)
                 ON CONFLICT(item_uid) DO UPDATE SET
                   duration_ms = CASE
                     WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                     ELSE excluded.duration_ms
                   END,
                   position_ms = CASE
                     WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                     ELSE excluded.position_ms
                   END,
                   is_watched = 1,
                   play_count = MAX(watch_progress.play_count, 1),
                   last_played_at = excluded.last_played_at",
                params![uid, dur, now],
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
                params![uid, dur, now],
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
        if let Some((pos, eff_dur, is_w, plays, last)) = eff {
            for (field, value) in [
                ("position_ms", json!(pos)),
                ("duration_ms", json!(eff_dur)),
                ("is_watched", json!(is_w != 0)),
                ("play_count", json!(plays)),
                ("last_played_at", json!(last)),
            ] {
                enqueue_local_op(tx, EntityKind::WatchProgress, uid, field, Some(value))?;
            }
        }
    }
    Ok(())
}

impl Library {
    /// 校验一组条目 ID 并返回对指定家庭档案合法（非 NSFW 且满足分级上限）的条目 ID 子集。
    pub async fn filter_allowed_item_ids_for_profile(
        &self,
        item_ids: Vec<i64>,
        profile_id: Option<i64>,
    ) -> Result<Vec<i64>> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_rating = profile
                .as_ref()
                .is_some_and(|p| p.is_kids || p.max_rating.is_some());
            let mut seen = HashSet::new();
            let mut allowed = Vec::new();
            for id in item_ids {
                if id <= 0 || !seen.insert(id) {
                    continue;
                }
                let row: Option<(Option<i64>, i32, String)> = conn
                    .query_row(
                        "SELECT parent_id, COALESCE(is_nsfw, 0), COALESCE(overlay_json, '')
                         FROM media_item WHERE id = ?1",
                        params![id],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                    )
                    .optional()
                    .db()?;
                let Some((parent_id, is_nsfw, overlay_json)) = row else {
                    continue;
                };
                if is_nsfw != 0 {
                    continue;
                }
                if let Some(ref prof) = profile {
                    if needs_rating
                        && !item_allowed_for_profile_in_db(
                            conn,
                            prof,
                            id,
                            parent_id,
                            &overlay_json,
                        )?
                    {
                        continue;
                    }
                }
                allowed.push(id);
            }
            Ok(allowed)
        })
        .await
    }

    /// 在单次 SQLite 原子事务中执行批量资料库操作（严格遵守家庭档案隔离与分级限制）。
    pub async fn execute_batch_library_action(
        &self,
        req: BatchLibraryActionRequest,
    ) -> Result<BatchLibraryActionReport> {
        let mut unique_ids = Vec::new();
        let mut seen = HashSet::new();
        for id in req.item_ids {
            if id > 0 && seen.insert(id) {
                unique_ids.push(id);
            }
        }
        if unique_ids.len() > MAX_BATCH_ACTION_ITEMS {
            return Err(FiraError::invalid(format!(
                "batch action exceeds maximum of {MAX_BATCH_ACTION_ITEMS} items"
            )));
        }

        let action = req.action;
        let profile_id = req.profile_id;
        let collection_id = req.collection_id;
        let requested = unique_ids.len() as u32;
        if unique_ids.is_empty() {
            return Ok(BatchLibraryActionReport {
                action: action_kind_str(action).to_string(),
                requested: 0,
                ..Default::default()
            });
        }

        if matches!(
            action,
            BatchLibraryActionKind::AddToCollection | BatchLibraryActionKind::RemoveFromCollection
        ) && collection_id.is_none_or(|c| c <= 0)
        {
            return Err(FiraError::invalid(
                "collection_id is required for collection batch actions",
            ));
        }

        let now = now_ms();
        self.write(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let needs_rating =
                profile.as_ref().is_some_and(|p| p.is_kids || p.max_rating.is_some());
            let is_member = profile
                .as_ref()
                .is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);

            let tx = conn.transaction().db()?;

            let collection_uid: Option<String> = if matches!(
                action,
                BatchLibraryActionKind::AddToCollection
                    | BatchLibraryActionKind::RemoveFromCollection
            ) {
                let cid = collection_id.unwrap_or(0);
                let col_row: Option<(String, i64)> = tx
                    .query_row(
                        "SELECT uid, is_smart FROM collection WHERE id = ?1",
                        params![cid],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .db()?;
                match col_row {
                    None => return Err(FiraError::not_found("collection not found")),
                    Some((_, 1)) => {
                        return Err(FiraError::invalid(
                            "cannot modify items of a smart collection",
                        ));
                    }
                    Some((uid, _)) => Some(uid),
                }
            } else {
                None
            };

            let mut next_col_pos: i64 = if action == BatchLibraryActionKind::AddToCollection {
                tx.query_row(
                    "SELECT COALESCE(MAX(position), -1) + 1
                     FROM collection_item WHERE collection_id = ?1",
                    params![collection_id.unwrap_or(0)],
                    |r| r.get(0),
                )
                .db()?
            } else {
                0
            };

            let mut report = BatchLibraryActionReport {
                action: action_kind_str(action).to_string(),
                requested,
                ..Default::default()
            };

            for item_id in unique_ids {
                let item_row: Option<(String, String, Option<i64>, i64, i32, String)> = tx
                    .query_row(
                        "SELECT uid, kind, parent_id, duration_ms, COALESCE(is_nsfw, 0),
                                COALESCE(overlay_json, '')
                         FROM media_item WHERE id = ?1",
                        params![item_id],
                        |r| {
                            Ok((
                                r.get(0)?,
                                r.get(1)?,
                                r.get(2)?,
                                r.get::<_, i64>(3)?.max(0),
                                r.get(4)?,
                                r.get(5)?,
                            ))
                        },
                    )
                    .optional()
                    .db()?;

                let Some((uid, kind_str, parent_id, duration_ms, is_nsfw, overlay_json)) = item_row
                else {
                    report.skipped += 1;
                    continue;
                };

                if is_nsfw != 0 {
                    report.skipped += 1;
                    continue;
                }

                if let Some(ref prof) = profile {
                    if needs_rating
                        && !item_allowed_for_profile_in_db(
                            &tx,
                            prof,
                            item_id,
                            parent_id,
                            &overlay_json,
                        )?
                    {
                        report.skipped += 1;
                        continue;
                    }
                }

                let kind = MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other);
                match action {
                    BatchLibraryActionKind::MarkWatched | BatchLibraryActionKind::MarkUnwatched => {
                        let targets = collect_watched_targets(&tx, item_id, uid, kind, duration_ms)?;
                        apply_watched_for_targets(
                            &tx,
                            &targets,
                            action == BatchLibraryActionKind::MarkWatched,
                            profile.as_ref(),
                            now,
                        )?;
                        report.succeeded += 1;
                    }
                    BatchLibraryActionKind::SetFavorite | BatchLibraryActionKind::UnsetFavorite => {
                        let fav = action == BatchLibraryActionKind::SetFavorite;
                        tx.execute(
                            "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE id = ?3",
                            params![i32::from(fav), now, item_id],
                        )
                        .db()?;
                        enqueue_local_op(
                            &tx,
                            EntityKind::TrackState,
                            &uid,
                            "favorite",
                            Some(json!(fav)),
                        )?;
                        report.succeeded += 1;
                    }
                    BatchLibraryActionKind::AddToCollection => {
                        let cid = collection_id.unwrap_or(0);
                        let inserted = tx
                            .execute(
                                "INSERT OR IGNORE INTO collection_item(collection_id, item_id, position, added_at)
                                 VALUES (?1, ?2, ?3, ?4)",
                                params![cid, item_id, next_col_pos, now],
                            )
                            .db()?;
                        if inserted > 0 {
                            if let Some(ref col_uid) = collection_uid {
                                let entity_id = format!("{col_uid}/{uid}");
                                enqueue_local_op(
                                    &tx,
                                    EntityKind::CollectionItem,
                                    &entity_id,
                                    "present",
                                    Some(json!(true)),
                                )?;
                                enqueue_local_op(
                                    &tx,
                                    EntityKind::CollectionItem,
                                    &entity_id,
                                    "position",
                                    Some(json!(next_col_pos)),
                                )?;
                                enqueue_local_op(
                                    &tx,
                                    EntityKind::CollectionItem,
                                    &entity_id,
                                    "added_at",
                                    Some(json!(now)),
                                )?;
                            }
                            next_col_pos += 1;
                            report.succeeded += 1;
                        } else {
                            report.skipped += 1;
                        }
                    }
                    BatchLibraryActionKind::RemoveFromCollection => {
                        let cid = collection_id.unwrap_or(0);
                        let deleted = tx
                            .execute(
                                "DELETE FROM collection_item WHERE collection_id = ?1 AND item_id = ?2",
                                params![cid, item_id],
                            )
                            .db()?;
                        if deleted > 0 {
                            if let Some(ref col_uid) = collection_uid {
                                let entity_id = format!("{col_uid}/{uid}");
                                enqueue_local_op(
                                    &tx,
                                    EntityKind::CollectionItem,
                                    &entity_id,
                                    "present",
                                    Some(json!(false)),
                                )?;
                            }
                            report.succeeded += 1;
                        } else {
                            report.skipped += 1;
                        }
                    }
                    BatchLibraryActionKind::ClearProgress => {
                        let targets = collect_watched_targets(&tx, item_id, uid, kind, duration_ms)?;
                        for (t_uid, _) in targets {
                            if is_member {
                                let pid = profile.as_ref().map(|p| p.id).unwrap_or(0);
                                tx.execute(
                                    "UPDATE profile_watch_progress
                                     SET position_ms = 0, is_watched = 0, last_played_at = ?3
                                     WHERE profile_id = ?1 AND media_uid = ?2
                                       AND is_watched = 0 AND position_ms > 0",
                                    params![pid, t_uid, now],
                                )
                                .db()?;
                            } else {
                                tx.execute(
                                    "UPDATE watch_progress
                                     SET position_ms = 0, is_watched = 0, last_played_at = ?2
                                     WHERE item_uid = ?1 AND is_watched = 0 AND position_ms > 0",
                                    params![t_uid, now],
                                )
                                .db()?;
                                if let Some(ref prof) = profile {
                                    tx.execute(
                                        "UPDATE profile_watch_progress
                                         SET position_ms = 0, is_watched = 0, last_played_at = ?3
                                         WHERE profile_id = ?1 AND media_uid = ?2
                                           AND is_watched = 0 AND position_ms > 0",
                                        params![prof.id, t_uid, now],
                                    )
                                    .db()?;
                                }
                            }
                        }
                        report.succeeded += 1;
                    }
                }
            }

            if matches!(
                action,
                BatchLibraryActionKind::AddToCollection
                    | BatchLibraryActionKind::RemoveFromCollection
            ) && report.succeeded > 0
            {
                tx.execute(
                    "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
                    params![now, collection_id.unwrap_or(0)],
                )
                .db()?;
            }

            tx.commit().db()?;
            Ok(report)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::profiles::CreateProfileInput;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    fn temp_db(tag: &str) -> std::path::PathBuf {
        let p = std::env::temp_dir().join(format!(
            "fira_batch_{tag}_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&p);
        p
    }

    fn cleanup_db(p: &std::path::Path) {
        let _ = std::fs::remove_file(p);
        let _ = std::fs::remove_file(p.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(p.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn batch_actions_isolate_member_progress_and_block_restricted_items() {
        let db = temp_db("iso");
        let lib = Library::open(&db).expect("open db");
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
            .unwrap();

        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: VfsPath::parse("Totoro (1988).mkv").unwrap(),
                    size: 1_000_000,
                    mtime_ms: 1000,
                    parsed: parse_video_filename("Totoro (1988).mkv", None),
                    nfo: Some(ParsedNfo {
                        kind: Some(NfoKind::Movie),
                        title: Some("Totoro".into()),
                        year: Some(1988),
                        genres: vec!["Family".into()],
                        ..Default::default()
                    }),
                    series_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 5_000_000,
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
                    path: VfsPath::parse("Saw (2004).mkv").unwrap(),
                    size: 1_000_000,
                    mtime_ms: 2000,
                    parsed: parse_video_filename("Saw (2004).mkv", None),
                    nfo: Some(ParsedNfo {
                        kind: Some(NfoKind::Movie),
                        title: Some("Saw".into()),
                        year: Some(2004),
                        genres: vec!["Horror".into()],
                        ..Default::default()
                    }),
                    series_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 6_000_000,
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
            ],
        )
        .await
        .unwrap();

        let all = lib.list_media(None, 20, 0).await.unwrap();
        let totoro = all.iter().find(|m| m.title == "Totoro").unwrap().id.0;
        let saw = all.iter().find(|m| m.title == "Saw").unwrap().id.0;

        let owner = lib.resolve_profile("owner").await.unwrap();
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                is_kids: true,
                max_rating: Some("PG".into()),
                ..Default::default()
            })
            .await
            .unwrap();

        // Kids batch mark watched: Totoro succeeds, Horror movie Saw is skipped, Owner untouched!
        let rep = lib
            .execute_batch_library_action(BatchLibraryActionRequest {
                action: BatchLibraryActionKind::MarkWatched,
                item_ids: vec![totoro, saw],
                profile_id: Some(kids.id),
                collection_id: None,
            })
            .await
            .unwrap();
        assert_eq!(rep.requested, 2);
        assert_eq!(rep.succeeded, 1);
        assert_eq!(rep.skipped, 1);

        let kids_totoro = lib
            .get_media_detail_for_profile(fira_types::MediaItemId(totoro), kids.id)
            .await
            .unwrap();
        assert!(kids_totoro.summary.is_watched);

        let owner_totoro = lib
            .get_media_detail_for_profile(fira_types::MediaItemId(totoro), owner.id)
            .await
            .unwrap();
        assert!(!owner_totoro.summary.is_watched);

        // Owner batch add to manual collection + favorite
        let col_id = lib
            .create_collection("Weekend".into(), String::new(), false, None)
            .await
            .unwrap();
        let add_rep = lib
            .execute_batch_library_action(BatchLibraryActionRequest {
                action: BatchLibraryActionKind::AddToCollection,
                item_ids: vec![totoro, saw],
                profile_id: Some(owner.id),
                collection_id: Some(col_id),
            })
            .await
            .unwrap();
        assert_eq!(add_rep.succeeded, 2);
        let col_items = lib
            .list_collection_items_for_profile(col_id, Some(kids.id))
            .await
            .unwrap();
        assert_eq!(col_items.len(), 1);
        assert_eq!(col_items[0].id.0, totoro);

        cleanup_db(&db);
    }
}
