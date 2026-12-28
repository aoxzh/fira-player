// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 自定义片单与规则驱动智能片单（复用自 Lekis playlists + smart playlists）。

use crate::db::DbResultExt;
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use crate::sync_store::enqueue_local_op;
use crate::Library;
use fira_sync::EntityKind;
use fira_types::{now_ms, FiraError, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::{params, types::Value, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

/// 智能片单筛选规则（序列化为 JSON 存在 `collection.smart_rules_json`）。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SmartCollectionRules {
    /// 限制媒体类型：`"movie"` / `"series"`，为 `None` 时包含全部。
    #[serde(default)]
    pub kind: Option<String>,
    /// 仅包含未看完影片。
    #[serde(default)]
    pub unwatched_only: bool,
    /// 仅包含已收藏影片。
    #[serde(default)]
    pub favorites_only: bool,
    /// 最低评分（0–10）。
    #[serde(default)]
    pub min_rating: Option<f32>,
    /// 最早年份。
    #[serde(default)]
    pub min_year: Option<i32>,
    /// 限制分辨率标签（如 `"4K"` / `"1080p"`）。
    #[serde(default)]
    pub resolution: Option<String>,
    /// 仅包含 HDR / Dolby Vision 影片。
    #[serde(default)]
    pub hdr_only: bool,
    /// 仅包含最近 N 天内入库影片。
    #[serde(default)]
    pub added_within_days: Option<u32>,
    /// 排序方式：`"added_desc"` | `"rating_desc"` | `"year_desc"` | `"title_asc"`。
    #[serde(default = "default_sort_by")]
    pub sort_by: String,
    /// 最大返回条数。
    #[serde(default = "default_limit")]
    pub limit: u32,
}

fn default_sort_by() -> String {
    "added_desc".to_string()
}

fn default_limit() -> u32 {
    120
}

/// 片单概览信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CollectionSummary {
    /// 主键 ID。
    pub id: i64,
    /// 全局稳定 UID。
    pub uid: String,
    /// 片单名称。
    pub name: String,
    /// 备注描述。
    pub description: String,
    /// 是否为智能片单。
    pub is_smart: bool,
    /// 智能片单规则 JSON（手动片单为 `None`）。
    pub smart_rules_json: Option<String>,
    /// 当前包含影片数量。
    pub item_count: u64,
    /// 代表海报路径（取首个含海报条目）。
    pub cover_poster_path: Option<String>,
    /// 最近更新时间（Unix 毫秒）。
    pub updated_at: i64,
}

fn map_summary_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<MediaItemSummary> {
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

fn progress_exprs_for_profile(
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

fn query_smart_items(
    conn: &Connection,
    rules: &SmartCollectionRules,
    profile: Option<&UserProfile>,
) -> Result<Vec<MediaItemSummary>> {
    let mut values: Vec<Value> = Vec::new();
    let (pos_expr, watched_expr, progress_join) = progress_exprs_for_profile(profile, &mut values);
    let mut sql = format!(
        "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                mi.title, mi.original_title, mi.year, mi.overview, mi.rating,
                mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                mi.hdr_badge, mi.video_codec, {pos_expr}, {watched_expr}, mi.is_favorite,
                (SELECT COUNT(*) FROM media_item ch WHERE ch.parent_id = mi.id AND ch.kind = 'episode'),
                COALESCE(mi.overlay_json, '')
         FROM media_item mi
         {progress_join}
         WHERE mi.kind IN ('movie', 'series') AND COALESCE(mi.is_nsfw, 0) = 0"
    );

    if let Some(ref kind) = rules.kind {
        let k = kind.trim().to_ascii_lowercase();
        if k == "movie" || k == "series" {
            values.push(Value::Text(k));
            sql.push_str(&format!(" AND mi.kind = ?{}", values.len()));
        }
    }
    if rules.unwatched_only {
        sql.push_str(&format!(" AND ({watched_expr}) = 0"));
    }
    if rules.favorites_only {
        sql.push_str(" AND mi.is_favorite = 1");
    }
    if let Some(min_rating) = rules.min_rating {
        values.push(Value::Real(f64::from(min_rating)));
        sql.push_str(&format!(
            " AND COALESCE(mi.rating, 0.0) >= ?{}",
            values.len()
        ));
    }
    if let Some(min_year) = rules.min_year {
        values.push(Value::Integer(i64::from(min_year)));
        sql.push_str(&format!(" AND COALESCE(mi.year, 0) >= ?{}", values.len()));
    }
    if let Some(ref res) = rules.resolution {
        let clean = res.trim();
        if !clean.is_empty() {
            values.push(Value::Text(clean.to_string()));
            sql.push_str(&format!(
                " AND LOWER(COALESCE(mi.resolution_badge, '')) = LOWER(?{})",
                values.len()
            ));
        }
    }
    if rules.hdr_only {
        sql.push_str(
            " AND mi.hdr_badge IS NOT NULL AND TRIM(mi.hdr_badge) != '' AND LOWER(mi.hdr_badge) != 'sdr'",
        );
    }
    if let Some(days) = rules.added_within_days {
        if days > 0 {
            let cutoff = now_ms() - i64::from(days) * 86_400_000;
            values.push(Value::Integer(cutoff));
            sql.push_str(&format!(" AND mi.added_at >= ?{}", values.len()));
        }
    }

    let order = match rules.sort_by.as_str() {
        "rating_desc" => "COALESCE(mi.rating, 0) DESC, mi.added_at DESC",
        "year_desc" => "COALESCE(mi.year, 0) DESC, mi.added_at DESC",
        "title_asc" => "mi.sort_title ASC",
        _ => "mi.added_at DESC",
    };
    let limit = rules.limit.clamp(1, 500) as usize;
    let needs_rating_filter =
        profile.is_some_and(|p| p.is_kids || p.max_rating.is_some());
    sql.push_str(&format!(" ORDER BY {order}"));
    if !needs_rating_filter {
        values.push(Value::Integer(limit as i64));
        sql.push_str(&format!(" LIMIT ?{}", values.len()));
    }

    let mut stmt = conn.prepare(&sql).db()?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(values), |r| {
            Ok((map_summary_row(r)?, r.get::<_, String>(21)?))
        })
        .db()?;
    let mut out = Vec::new();
    for r in rows {
        let (summary, overlay_json) = r.db()?;
        if let Some(prof) = profile {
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
        if out.len() >= limit {
            break;
        }
    }
    Ok(out)
}

fn query_manual_items(
    conn: &Connection,
    collection_id: i64,
    profile: Option<&UserProfile>,
) -> Result<Vec<MediaItemSummary>> {
    let mut values: Vec<Value> = Vec::new();
    let (pos_expr, watched_expr, progress_join) = progress_exprs_for_profile(profile, &mut values);
    values.push(Value::Integer(collection_id));
    let col_param = values.len();
    let sql = format!(
        "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                mi.title, mi.original_title, mi.year, mi.overview, mi.rating,
                mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                mi.hdr_badge, mi.video_codec, {pos_expr}, {watched_expr}, mi.is_favorite,
                (SELECT COUNT(*) FROM media_item ch WHERE ch.parent_id = mi.id AND ch.kind = 'episode'),
                COALESCE(mi.overlay_json, '')
         FROM collection_item ci
         JOIN media_item mi ON mi.id = ci.item_id
         {progress_join}
         WHERE ci.collection_id = ?{col_param}
           AND COALESCE(mi.is_nsfw, 0) = 0
         ORDER BY ci.position ASC, ci.added_at DESC"
    );
    let needs_rating_filter =
        profile.is_some_and(|p| p.is_kids || p.max_rating.is_some());
    let mut stmt = conn.prepare(&sql).db()?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(values), |r| {
            Ok((map_summary_row(r)?, r.get::<_, String>(21)?))
        })
        .db()?;
    let mut out = Vec::new();
    for r in rows {
        let (summary, overlay_json) = r.db()?;
        if let Some(prof) = profile {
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
    }
    Ok(out)
}

impl Library {
    /// 列出全部片单（含手动片单与智能片单，动态计算数量与代表海报）。
    pub async fn list_collections(&self) -> Result<Vec<CollectionSummary>> {
        self.list_collections_for_profile(None).await
    }

    /// 按家庭档案列出全部片单（严格排除 NSFW 并应用儿童模式/分级过滤与分档案进度）。
    pub async fn list_collections_for_profile(
        &self,
        profile_id: Option<i64>,
    ) -> Result<Vec<CollectionSummary>> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let mut stmt = conn
                .prepare(
                    "SELECT id, uid, name, description, is_smart, smart_rules_json, updated_at
                     FROM collection
                     ORDER BY is_smart DESC, updated_at DESC, id DESC",
                )
                .db()?;
            type RawCollectionRow = (i64, String, String, String, bool, Option<String>, i64);
            let raw_rows: Vec<RawCollectionRow> = {
                let rows = stmt
                    .query_map([], |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get::<_, i64>(4)? != 0,
                            r.get(5)?,
                            r.get(6)?,
                        ))
                    })
                    .db()?;
                let mut v = Vec::new();
                for r in rows {
                    v.push(r.db()?);
                }
                v
            };

            let mut out = Vec::with_capacity(raw_rows.len());
            for (id, uid, name, description, is_smart, smart_rules_json, updated_at) in raw_rows {
                let items = if is_smart {
                    let rules: SmartCollectionRules = smart_rules_json
                        .as_deref()
                        .and_then(|s| serde_json::from_str(s).ok())
                        .unwrap_or_default();
                    query_smart_items(conn, &rules, profile.as_ref())?
                } else {
                    query_manual_items(conn, id, profile.as_ref())?
                };
                let cover_poster_path = items
                    .iter()
                    .find_map(|m| m.poster_path.clone().filter(|p| !p.trim().is_empty()));
                out.push(CollectionSummary {
                    id,
                    uid,
                    name,
                    description,
                    is_smart,
                    smart_rules_json,
                    item_count: items.len() as u64,
                    cover_poster_path,
                    updated_at,
                });
            }
            Ok(out)
        })
        .await
    }

    /// 新建自定义片单或智能片单。
    pub async fn create_collection(
        &self,
        name: String,
        description: String,
        is_smart: bool,
        smart_rules_json: Option<String>,
    ) -> Result<i64> {
        let trimmed = name.trim().to_string();
        if trimmed.is_empty() {
            return Err(FiraError::invalid("collection name cannot be empty"));
        }
        let normalized_rules = if is_smart {
            let parsed: SmartCollectionRules = smart_rules_json
                .as_deref()
                .map(|s| {
                    serde_json::from_str(s)
                        .map_err(|e| FiraError::invalid(format!("invalid smart rules json: {e}")))
                })
                .transpose()?
                .unwrap_or_default();
            Some(
                serde_json::to_string(&parsed)
                    .map_err(|e| FiraError::internal(format!("serialize smart rules: {e}")))?,
            )
        } else {
            None
        };
        let uid = Uuid::now_v7().to_string();
        let now = now_ms();
        let desc = description.trim().to_string();
        self.write(move |conn| {
            conn.execute(
                "INSERT INTO collection(uid, name, description, is_smart, smart_rules_json, created_at, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![
                    uid,
                    trimmed,
                    desc,
                    if is_smart { 1i64 } else { 0i64 },
                    normalized_rules,
                    now,
                    now
                ],
            )
            .db()?;
            let id = conn.last_insert_rowid();
            enqueue_local_op(conn, EntityKind::Collection, &uid, "name", Some(json!(trimmed)))?;
            enqueue_local_op(
                conn,
                EntityKind::Collection,
                &uid,
                "description",
                Some(json!(desc)),
            )?;
            enqueue_local_op(
                conn,
                EntityKind::Collection,
                &uid,
                "is_smart",
                Some(json!(is_smart)),
            )?;
            enqueue_local_op(
                conn,
                EntityKind::Collection,
                &uid,
                "smart_rules_json",
                Some(json!(normalized_rules)),
            )?;
            enqueue_local_op(
                conn,
                EntityKind::Collection,
                &uid,
                "deleted",
                Some(json!(false)),
            )?;
            Ok(id)
        })
        .await
    }

    /// 更新片单名称、描述或智能规则。
    pub async fn update_collection(
        &self,
        id: i64,
        name: String,
        description: String,
        smart_rules_json: Option<String>,
    ) -> Result<()> {
        let trimmed = name.trim().to_string();
        if trimmed.is_empty() {
            return Err(FiraError::invalid("collection name cannot be empty"));
        }
        if let Some(ref raw) = smart_rules_json {
            let _: SmartCollectionRules = serde_json::from_str(raw)
                .map_err(|e| FiraError::invalid(format!("invalid smart rules json: {e}")))?;
        }
        let now = now_ms();
        let desc = description.trim().to_string();
        self.write(move |conn| {
            let uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM collection WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let affected = conn
                .execute(
                    "UPDATE collection SET name = ?1, description = ?2,
                     smart_rules_json = COALESCE(?3, smart_rules_json), updated_at = ?4
                     WHERE id = ?5",
                    params![trimmed, desc, smart_rules_json, now, id],
                )
                .db()?;
            if affected > 0 {
                if let Some(uid) = uid {
                    enqueue_local_op(
                        conn,
                        EntityKind::Collection,
                        &uid,
                        "name",
                        Some(json!(trimmed)),
                    )?;
                    enqueue_local_op(
                        conn,
                        EntityKind::Collection,
                        &uid,
                        "description",
                        Some(json!(desc)),
                    )?;
                    if let Some(ref rules) = smart_rules_json {
                        enqueue_local_op(
                            conn,
                            EntityKind::Collection,
                            &uid,
                            "smart_rules_json",
                            Some(json!(rules)),
                        )?;
                    }
                    // 注意：重命名/修改描述不发射 `deleted = false`，避免离线重命名误将已被另一设备删除的片单复活。
                }
            }
            Ok(())
        })
        .await
    }

    /// 删除片单（不影响资料库中的影片本身）。
    pub async fn delete_collection(&self, id: i64) -> Result<()> {
        self.write(move |conn| {
            let uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM collection WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let affected = conn
                .execute("DELETE FROM collection WHERE id = ?1", params![id])
                .db()?;
            if affected > 0 {
                if let Some(uid) = uid {
                    enqueue_local_op(
                        conn,
                        EntityKind::Collection,
                        &uid,
                        "deleted",
                        Some(json!(true)),
                    )?;
                }
            }
            Ok(())
        })
        .await
    }

    /// 向手动片单添加影片。
    pub async fn add_to_collection(&self, collection_id: i64, item_id: MediaItemId) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            let col_row: Option<(String, i64)> = conn
                .query_row(
                    "SELECT uid, is_smart FROM collection WHERE id = ?1",
                    params![collection_id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .db()?;
            let collection_uid = match col_row {
                None => return Err(FiraError::not_found("collection not found")),
                Some((_, 1)) => {
                    return Err(FiraError::invalid(
                        "cannot manually add items to a smart collection",
                    ));
                }
                Some((uid, _)) => uid,
            };
            let item_uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let next_pos: i64 = conn
                .query_row(
                    "SELECT COALESCE(MAX(position), -1) + 1 FROM collection_item WHERE collection_id = ?1",
                    params![collection_id],
                    |r| r.get(0),
                )
                .db()?;
            let inserted = conn
                .execute(
                    "INSERT OR IGNORE INTO collection_item(collection_id, item_id, position, added_at)
                     VALUES (?1, ?2, ?3, ?4)",
                    params![collection_id, item_id.0, next_pos, now],
                )
                .db()?;
            conn.execute(
                "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
                params![now, collection_id],
            )
            .db()?;
            if inserted > 0 {
                if let Some(item_uid) = item_uid {
                    let entity_id = format!("{collection_uid}/{item_uid}");
                    enqueue_local_op(
                        conn,
                        EntityKind::CollectionItem,
                        &entity_id,
                        "present",
                        Some(json!(true)),
                    )?;
                    enqueue_local_op(
                        conn,
                        EntityKind::CollectionItem,
                        &entity_id,
                        "position",
                        Some(json!(next_pos)),
                    )?;
                    enqueue_local_op(
                        conn,
                        EntityKind::CollectionItem,
                        &entity_id,
                        "added_at",
                        Some(json!(now)),
                    )?;
                }
            }
            Ok(())
        })
        .await
    }

    /// 从手动片单移除影片。
    pub async fn remove_from_collection(
        &self,
        collection_id: i64,
        item_id: MediaItemId,
    ) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            let collection_uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM collection WHERE id = ?1",
                    params![collection_id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let item_uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let deleted = conn
                .execute(
                    "DELETE FROM collection_item WHERE collection_id = ?1 AND item_id = ?2",
                    params![collection_id, item_id.0],
                )
                .db()?;
            conn.execute(
                "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
                params![now, collection_id],
            )
            .db()?;
            if deleted > 0 {
                if let (Some(collection_uid), Some(item_uid)) = (collection_uid, item_uid) {
                    let entity_id = format!("{collection_uid}/{item_uid}");
                    enqueue_local_op(
                        conn,
                        EntityKind::CollectionItem,
                        &entity_id,
                        "present",
                        Some(json!(false)),
                    )?;
                }
            }
            Ok(())
        })
        .await
    }

    /// 获取片单内的影片列表（智能片单实时按规则求值）。
    pub async fn list_collection_items(&self, collection_id: i64) -> Result<Vec<MediaItemSummary>> {
        self.list_collection_items_for_profile(collection_id, None)
            .await
    }

    /// 按家庭档案获取片单内的影片列表（排除 NSFW、应用分级过滤与分档案进度）。
    pub async fn list_collection_items_for_profile(
        &self,
        collection_id: i64,
        profile_id: Option<i64>,
    ) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let row: Option<(bool, Option<String>)> = conn
                .query_row(
                    "SELECT is_smart, smart_rules_json FROM collection WHERE id = ?1",
                    params![collection_id],
                    |r| Ok((r.get::<_, i64>(0)? != 0, r.get(1)?)),
                )
                .optional()
                .db()?;
            let Some((is_smart, rules_json)) = row else {
                return Err(FiraError::not_found("collection not found"));
            };
            if is_smart {
                let rules: SmartCollectionRules = rules_json
                    .as_deref()
                    .and_then(|s| serde_json::from_str(s).ok())
                    .unwrap_or_default();
                query_smart_items(conn, &rules, profile.as_ref())
            } else {
                query_manual_items(conn, collection_id, profile.as_ref())
            }
        })
        .await
    }

    /// 查询某部影片当前已被加入的所有手动片单 ID。
    pub async fn list_item_collection_ids(&self, item_id: MediaItemId) -> Result<Vec<i64>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare("SELECT collection_id FROM collection_item WHERE item_id = ?1")
                .db()?;
            let rows = stmt.query_map(params![item_id.0], |r| r.get(0)).db()?;
            let mut out = Vec::new();
            for r in rows {
                out.push(r.db()?);
            }
            Ok(out)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_scanner::{filename::parse_video_filename, ScannedVideo};
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn manual_and_smart_collections_work_end_to_end() {
        let tmp = std::env::temp_dir().join(format!("fira_col_test_{}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&tmp);
        let lib = Library::open(&tmp).unwrap();
        let src_id = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/tmp".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let mk = |name: &str, h: u32, hdr: HdrFormat| ScannedVideo {
            path: VfsPath::parse(name).unwrap(),
            size: 1000,
            mtime_ms: 1000,
            parsed: parse_video_filename(name, None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 6_000_000,
                width: Some(h * 16 / 9),
                height: Some(h),
                hdr,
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
        };

        lib.ingest_scanned_videos(
            src_id,
            vec![
                mk("Dune (2021) 2160p HDR10.mkv", 2160, HdrFormat::Hdr10),
                mk("Old Movie (1999) 1080p.mkv", 1080, HdrFormat::Sdr),
            ],
        )
        .await
        .unwrap();

        let all = lib.list_media(None, 20, 0).await.unwrap();
        assert_eq!(all.len(), 2);

        // 手动片单
        let manual_id = lib
            .create_collection("Weekend Watchlist".into(), "Top picks".into(), false, None)
            .await
            .unwrap();
        lib.add_to_collection(manual_id, all[0].id).await.unwrap();
        assert_eq!(
            lib.list_item_collection_ids(all[0].id).await.unwrap(),
            vec![manual_id]
        );
        assert_eq!(lib.list_collection_items(manual_id).await.unwrap().len(), 1);

        // 智能片单：仅 4K HDR 未看
        let rules = serde_json::to_string(&SmartCollectionRules {
            resolution: Some("4K".into()),
            hdr_only: true,
            unwatched_only: true,
            ..SmartCollectionRules::default()
        })
        .unwrap();
        let smart_id = lib
            .create_collection("4K HDR Unwatched".into(), String::new(), true, Some(rules))
            .await
            .unwrap();
        let smart_items = lib.list_collection_items(smart_id).await.unwrap();
        assert_eq!(smart_items.len(), 1);
        assert_eq!(smart_items[0].title, "Dune");

        let cols = lib.list_collections().await.unwrap();
        assert_eq!(cols.len(), 2);

        lib.remove_from_collection(manual_id, all[0].id)
            .await
            .unwrap();
        assert!(lib
            .list_collection_items(manual_id)
            .await
            .unwrap()
            .is_empty());
        lib.delete_collection(manual_id).await.unwrap();
        lib.delete_collection(smart_id).await.unwrap();
        let _ = std::fs::remove_file(&tmp);
    }
}
