// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 时间戳视频书签持久化存储（SQLite Migration 16，v0.4.2）。

use crate::db::{DbResultExt, Library};
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, DEFAULT_OWNER_PROFILE_UID,
};
use fira_types::{now_ms, FiraError, Result};
use rusqlite::{params, types::Value, OptionalExtension, Row};
use serde::{Deserialize, Serialize};

/// 单条时间戳视频书签记录（按 `item_uid` 与 `profile_id` 隔离）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoBookmark {
    /// 自增主键 ID。
    pub id: i64,
    /// 稳定媒体标识（`media_item.uid` 或播放目标稳定 UID）。
    pub item_uid: String,
    /// 家庭档案 ID（默认 `0` 表示主档案 / 未区分档案）。
    pub profile_id: i64,
    /// 书签时间戳位置（毫秒）。
    pub position_ms: i64,
    /// 用户可选标题标签。
    pub label: String,
    /// 用户可选备注。
    pub note: String,
    /// 创建时间（Unix 毫秒）。
    pub created_at_ms: i64,
}

/// 单条时间戳视频书签及其关联影视条目元信息（供全局书签中心使用）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoBookmarkWithMedia {
    /// 书签主键 ID。
    pub id: i64,
    /// 稳定媒体标识。
    pub item_uid: String,
    /// 所属家庭档案 ID。
    pub profile_id: i64,
    /// 书签时间戳位置（毫秒）。
    pub position_ms: i64,
    /// 用户可选标题标签。
    pub label: String,
    /// 用户可选备注。
    pub note: String,
    /// 创建时间（Unix 毫秒）。
    pub created_at_ms: i64,
    /// 关联的本地媒体条目 ID（若存在于资料库）。
    pub item_id: Option<i64>,
    /// 媒体标题（来自资料库条目或回退 `item_uid`）。
    pub media_title: String,
    /// 媒体类型（`movie` / `series` / `episode` / `other`）。
    pub media_kind: String,
    /// 年份（如有）。
    pub year: Option<i32>,
    /// 海报路径（如有）。
    pub poster_path: Option<String>,
    /// 剧照/背景图路径（如有）。
    pub backdrop_path: Option<String>,
    /// 媒体总时长（毫秒）。
    pub duration_ms: u64,
    /// 季号（单集）。
    pub season_no: Option<u32>,
    /// 集号（单集）。
    pub episode_no: Option<u32>,
    /// 所属剧集父级 ID（单集）。
    pub parent_id: Option<i64>,
}

fn map_video_bookmark_row(row: &Row<'_>) -> rusqlite::Result<VideoBookmark> {
    Ok(VideoBookmark {
        id: row.get(0)?,
        item_uid: row.get(1)?,
        profile_id: row.get(2)?,
        position_ms: row.get(3)?,
        label: row.get(4)?,
        note: row.get(5)?,
        created_at_ms: row.get(6)?,
    })
}

impl Library {
    /// 列出指定媒体条目在指定档案下的全部视频书签，按 `position_ms ASC, id ASC` 排序。
    pub async fn list_video_bookmarks(
        &self,
        item_uid: &str,
        profile_id: i64,
    ) -> Result<Vec<VideoBookmark>> {
        let uid = item_uid.trim().to_string();
        if uid.is_empty() {
            return Ok(Vec::new());
        }
        if profile_id < 0 {
            return Err(FiraError::invalid(
                "list_video_bookmarks requires profile_id >= 0",
            ));
        }

        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, item_uid, profile_id, position_ms, label, note, created_at_ms
                     FROM video_bookmark
                     WHERE item_uid = ?1 AND profile_id = ?2
                     ORDER BY position_ms ASC, id ASC",
                )
                .db()?;
            let rows = stmt
                .query_map(params![uid, profile_id], map_video_bookmark_row)
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 新增或更新一条视频书签：
    /// - `id == None` 时插入新记录并返回完整 [`VideoBookmark`]；
    /// - `id == Some(bm_id)` 时在匹配 `(id, item_uid, profile_id)` 的前提下更新位置、标签与备注。
    pub async fn upsert_video_bookmark(
        &self,
        id: Option<i64>,
        item_uid: &str,
        profile_id: i64,
        position_ms: i64,
        label: &str,
        note: &str,
    ) -> Result<VideoBookmark> {
        let uid = item_uid.trim().to_string();
        if uid.is_empty() {
            return Err(FiraError::invalid(
                "upsert_video_bookmark requires non-empty item_uid",
            ));
        }
        if profile_id < 0 {
            return Err(FiraError::invalid(
                "upsert_video_bookmark requires profile_id >= 0",
            ));
        }
        if position_ms < 0 {
            return Err(FiraError::invalid(
                "upsert_video_bookmark requires position_ms >= 0",
            ));
        }

        let clean_label = label.trim().to_string();
        let clean_note = note.trim().to_string();
        let created_at = now_ms();

        self.write(move |conn| {
            let target_id = if let Some(existing_id) = id {
                let updated = conn
                    .execute(
                        "UPDATE video_bookmark
                         SET position_ms = ?1, label = ?2, note = ?3
                         WHERE id = ?4 AND item_uid = ?5 AND profile_id = ?6",
                        params![
                            position_ms,
                            clean_label,
                            clean_note,
                            existing_id,
                            uid,
                            profile_id
                        ],
                    )
                    .db()?;
                if updated == 0 {
                    let exists_other: Option<i64> = conn
                        .query_row(
                            "SELECT id FROM video_bookmark WHERE id = ?1",
                            params![existing_id],
                            |r| r.get(0),
                        )
                        .optional()
                        .db()?;
                    if exists_other.is_some() {
                        return Err(FiraError::invalid(
                            "video bookmark id belongs to another item or profile",
                        ));
                    }
                    return Err(FiraError::not_found(format!(
                        "video bookmark {existing_id} not found"
                    )));
                }
                existing_id
            } else {
                conn.execute(
                    "INSERT INTO video_bookmark (
                        item_uid, profile_id, position_ms, label, note, created_at_ms
                     ) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                    params![
                        uid,
                        profile_id,
                        position_ms,
                        clean_label,
                        clean_note,
                        created_at
                    ],
                )
                .db()?;
                conn.last_insert_rowid()
            };

            conn.query_row(
                "SELECT id, item_uid, profile_id, position_ms, label, note, created_at_ms
                 FROM video_bookmark
                 WHERE id = ?1",
                params![target_id],
                map_video_bookmark_row,
            )
            .db()
        })
        .await
    }

    /// 按主键删除单条视频书签，返回是否实际删除了记录。
    pub async fn delete_video_bookmark(&self, id: i64) -> Result<bool> {
        self.write(move |conn| {
            let affected = conn
                .execute("DELETE FROM video_bookmark WHERE id = ?1", params![id])
                .db()?;
            Ok(affected > 0)
        })
        .await
    }

    /// 删除指定媒体条目在所有档案下的全部视频书签，返回删除行数。
    pub async fn delete_video_bookmarks_for_item(&self, item_uid: &str) -> Result<u64> {
        let uid = item_uid.trim().to_string();
        if uid.is_empty() {
            return Ok(0);
        }
        self.write(move |conn| {
            let affected = conn
                .execute(
                    "DELETE FROM video_bookmark WHERE item_uid = ?1",
                    params![uid],
                )
                .db()?;
            Ok(affected as u64)
        })
        .await
    }

    /// 跨片库列出指定家庭档案下的全部视频书签（关联 `media_item`，严格执行非 NSFW 与内容分级门禁）。
    ///
    /// - 当 `profile_id` 对应默认 `"owner"` 档案且 `include_legacy_zero == true` 时，
    ///   同时兼容读取早期 `profile_id = 0` 的存量书签，避免老用户升级后书签不可见；
    /// - 非主档案严格仅返回 `vb.profile_id = profile_id` 的书签并执行家长分级过滤。
    pub async fn list_all_video_bookmarks(
        &self,
        profile_id: i64,
        query: Option<&str>,
        kind: Option<&str>,
        limit: u32,
        include_legacy_zero: bool,
    ) -> Result<Vec<VideoBookmarkWithMedia>> {
        if profile_id < 0 {
            return Err(FiraError::invalid(
                "list_all_video_bookmarks requires profile_id >= 0",
            ));
        }
        let clean_query = query
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|s| s.to_lowercase());
        let clean_kind = kind
            .map(str::trim)
            .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("all"))
            .map(|s| s.to_ascii_lowercase());
        let cap = limit.clamp(1, 500) as usize;

        self.read(move |conn| {
            let profile = if profile_id > 0 {
                load_profile_by_id(conn, profile_id).ok()
            } else {
                None
            };
            let is_owner = profile
                .as_ref()
                .is_some_and(|p| p.uid == DEFAULT_OWNER_PROFILE_UID);
            let merge_legacy = include_legacy_zero && is_owner;

            let mut sql = String::from(
                "SELECT vb.id, vb.item_uid, vb.profile_id, vb.position_ms, vb.label, vb.note,
                        vb.created_at_ms, mi.id, mi.title, mi.original_title, mi.kind, mi.year,
                        COALESCE(NULLIF(TRIM(mi.poster_path), ''), parent.poster_path),
                        COALESCE(NULLIF(TRIM(mi.backdrop_path), ''), parent.backdrop_path),
                        COALESCE(mi.duration_ms, 0), mi.season_no, mi.episode_no, mi.parent_id,
                        COALESCE(mi.is_nsfw, 0), COALESCE(parent.is_nsfw, 0),
                        COALESCE(mi.overlay_json, '')
                 FROM video_bookmark vb
                 LEFT JOIN media_item mi ON mi.uid = vb.item_uid
                 LEFT JOIN media_item parent ON parent.id = mi.parent_id
                 WHERE ",
            );
            let mut values: Vec<Value> = Vec::new();
            if merge_legacy {
                values.push(Value::Integer(profile_id));
                sql.push_str(&format!("(vb.profile_id = ?{} OR vb.profile_id = 0)", values.len()));
            } else {
                values.push(Value::Integer(profile_id));
                sql.push_str(&format!("vb.profile_id = ?{}", values.len()));
            }
            sql.push_str(" AND COALESCE(mi.is_nsfw, 0) = 0 AND COALESCE(parent.is_nsfw, 0) = 0");

            if let Some(ref k) = clean_kind {
                if k == "series" {
                    sql.push_str(" AND COALESCE(mi.kind, 'other') IN ('series', 'episode')");
                } else {
                    values.push(Value::Text(k.clone()));
                    sql.push_str(&format!(
                        " AND LOWER(COALESCE(mi.kind, 'other')) = ?{}",
                        values.len()
                    ));
                }
            }

            sql.push_str(" ORDER BY vb.created_at_ms DESC, vb.id DESC");

            struct RawRow {
                entry: VideoBookmarkWithMedia,
                original_title: Option<String>,
                overlay_json: String,
            }

            let mut stmt = conn.prepare(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    let item_uid: String = r.get(1)?;
                    let item_id: Option<i64> = r.get(7)?;
                    let title: Option<String> = r.get(8)?;
                    let original_title: Option<String> = r.get(9)?;
                    let kind_raw: Option<String> = r.get(10)?;
                    Ok(RawRow {
                        entry: VideoBookmarkWithMedia {
                            id: r.get(0)?,
                            item_uid: item_uid.clone(),
                            profile_id: r.get(2)?,
                            position_ms: r.get(3)?,
                            label: r.get(4)?,
                            note: r.get(5)?,
                            created_at_ms: r.get(6)?,
                            item_id,
                            media_title: title
                                .filter(|s| !s.trim().is_empty())
                                .unwrap_or(item_uid),
                            media_kind: kind_raw.unwrap_or_else(|| "other".to_string()),
                            year: r.get(11)?,
                            poster_path: r.get(12)?,
                            backdrop_path: r.get(13)?,
                            duration_ms: r.get::<_, i64>(14)?.max(0) as u64,
                            season_no: r.get::<_, Option<i64>>(15)?.map(|v| v.max(0) as u32),
                            episode_no: r.get::<_, Option<i64>>(16)?.map(|v| v.max(0) as u32),
                            parent_id: r.get(17)?,
                        },
                        original_title,
                        overlay_json: r.get(20)?,
                    })
                })
                .db()?;

            let mut out = Vec::new();
            for row in rows {
                let raw = row.db()?;
                if let Some(ref prof) = profile {
                    if prof.is_kids || prof.max_rating.is_some() {
                        if let Some(mid) = raw.entry.item_id {
                            if !item_allowed_for_profile_in_db(
                                conn,
                                prof,
                                mid,
                                raw.entry.parent_id,
                                &raw.overlay_json,
                            )? {
                                continue;
                            }
                        } else if prof.is_kids {
                            // Unindexed direct files/URLs are hidden in Kids Mode global hub.
                            continue;
                        }
                    }
                }
                if let Some(ref needle) = clean_query {
                    let hay = format!(
                        "{} {} {} {}",
                        raw.entry.label.to_lowercase(),
                        raw.entry.note.to_lowercase(),
                        raw.entry.media_title.to_lowercase(),
                        raw.original_title
                            .as_deref()
                            .unwrap_or_default()
                            .to_lowercase()
                    );
                    if !hay.contains(needle) {
                        continue;
                    }
                }
                out.push(raw.entry);
                if out.len() >= cap {
                    break;
                }
            }
            Ok(out)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    fn open_temp_lib() -> (Library, std::path::PathBuf) {
        let path = std::env::temp_dir().join(format!(
            "fira_bookmarks_test_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&path);
        let lib = Library::open(&path).expect("open temp library");
        (lib, path)
    }

    fn cleanup_temp_lib(path: &std::path::Path) {
        let _ = std::fs::remove_file(path);
        let _ = std::fs::remove_file(path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn video_bookmarks_crud_ordering_and_profile_isolation() {
        let (lib, path) = open_temp_lib();

        // Out-of-order inserts for profile 0
        let b_late = lib
            .upsert_video_bookmark(None, "movie:dune", 0, 420_000, "Sandworm", "Great shot")
            .await
            .unwrap();
        let b_early = lib
            .upsert_video_bookmark(None, "movie:dune", 0, 95_000, "Opening", "")
            .await
            .unwrap();
        let b_mid = lib
            .upsert_video_bookmark(None, "movie:dune", 0, 210_000, "Gom Jabbar", "Tense")
            .await
            .unwrap();

        // Different profile & different item must be isolated
        let b_other_profile = lib
            .upsert_video_bookmark(None, "movie:dune", 2, 15_000, "Kids Note", "")
            .await
            .unwrap();
        let b_other_item = lib
            .upsert_video_bookmark(None, "movie:arrival", 0, 60_000, "Heptapod", "")
            .await
            .unwrap();

        let list_p0 = lib.list_video_bookmarks("movie:dune", 0).await.unwrap();
        assert_eq!(list_p0.len(), 3);
        assert_eq!(
            list_p0.iter().map(|b| b.position_ms).collect::<Vec<_>>(),
            vec![95_000, 210_000, 420_000]
        );
        assert_eq!(list_p0[0].id, b_early.id);
        assert_eq!(list_p0[1].id, b_mid.id);
        assert_eq!(list_p0[2].id, b_late.id);
        assert!(list_p0[0].created_at_ms > 0);

        let list_p2 = lib.list_video_bookmarks("movie:dune", 2).await.unwrap();
        assert_eq!(list_p2.len(), 1);
        assert_eq!(list_p2[0].id, b_other_profile.id);

        // Update existing bookmark in place (preserves id & created_at_ms)
        let updated = lib
            .upsert_video_bookmark(
                Some(b_mid.id),
                "movie:dune",
                0,
                215_000,
                "Gom Jabbar (Edited)",
                "Updated note",
            )
            .await
            .unwrap();
        assert_eq!(updated.id, b_mid.id);
        assert_eq!(updated.position_ms, 215_000);
        assert_eq!(updated.label, "Gom Jabbar (Edited)");
        assert_eq!(updated.note, "Updated note");
        assert_eq!(updated.created_at_ms, b_mid.created_at_ms);

        // Cross-profile update with mismatched profile_id is rejected
        assert!(lib
            .upsert_video_bookmark(Some(b_mid.id), "movie:dune", 2, 215_000, "Hijack", "")
            .await
            .is_err());

        // Validation guards
        assert!(lib
            .upsert_video_bookmark(None, "   ", 0, 1000, "Bad", "")
            .await
            .is_err());
        assert!(lib
            .upsert_video_bookmark(None, "movie:dune", 0, -5, "Bad", "")
            .await
            .is_err());
        assert!(lib
            .upsert_video_bookmark(Some(999_999), "movie:dune", 0, 1000, "Missing", "")
            .await
            .is_err());

        // Single delete
        assert!(lib.delete_video_bookmark(b_early.id).await.unwrap());
        assert!(!lib.delete_video_bookmark(b_early.id).await.unwrap());
        assert_eq!(
            lib.list_video_bookmarks("movie:dune", 0)
                .await
                .unwrap()
                .len(),
            2
        );

        // Delete all bookmarks for item across all profiles, leaving other items intact
        let deleted_count = lib
            .delete_video_bookmarks_for_item("movie:dune")
            .await
            .unwrap();
        assert_eq!(deleted_count, 3); // 2 remaining in profile 0 + 1 in profile 2
        assert!(lib
            .list_video_bookmarks("movie:dune", 0)
            .await
            .unwrap()
            .is_empty());
        assert!(lib
            .list_video_bookmarks("movie:dune", 2)
            .await
            .unwrap()
            .is_empty());
        assert_eq!(
            lib.list_video_bookmarks("movie:arrival", 0)
                .await
                .unwrap()
                .len(),
            1
        );
        assert_eq!(b_other_item.item_uid, "movie:arrival");

        cleanup_temp_lib(&path);
    }

    #[tokio::test]
    async fn video_bookmarks_cleared_by_reset_all_data() {
        let (lib, path) = open_temp_lib();

        lib.upsert_video_bookmark(None, "movie:reset", 0, 12_345, "Scene 1", "")
            .await
            .unwrap();
        assert_eq!(
            lib.list_video_bookmarks("movie:reset", 0)
                .await
                .unwrap()
                .len(),
            1
        );

        lib.reset_all_data().await.expect("reset_all_data");

        assert!(lib
            .list_video_bookmarks("movie:reset", 0)
            .await
            .unwrap()
            .is_empty());

        cleanup_temp_lib(&path);
    }
}
