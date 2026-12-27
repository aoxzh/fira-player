// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 跨设备同步队列存储：本地写入追加 HLC 操作，远端拉取按字段级 LWW 物化到 SQLite。

use crate::db::DbResultExt;
use crate::normalize::{search_keys, sort_key};
use crate::Library;
use fira_sync::{EntityKind, Hlc, HlcClock, SyncOp};
use fira_types::{now_ms, FiraError, Result, WatchProgress};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;
use std::collections::BTreeMap;

/// 仅保留在本机的设置键前缀（设备 ID、同步通道配置、临时 Fix Match 覆写与官方 NSFW 插件配置等不参与跨设备同步）。
const LOCAL_SETTING_PREFIXES: &[&str] = &[
    "sync.",
    "connect.",
    "cast.",
    "enrich.manual_",
    "plugins.official_nsfw_",
    "__fira_cmd",
    "__fira_query__",
];

/// 返回该设置键是否仅限本机、不应同步到其他设备。
pub fn is_local_only_setting(key: &str) -> bool {
    LOCAL_SETTING_PREFIXES
        .iter()
        .any(|prefix| key.starts_with(prefix))
}

/// 读取或生成当前设备 ID（保存在本机 setting 表中）。
pub(crate) fn ensure_device_id(conn: &Connection) -> Result<String> {
    let existing: Option<String> = conn
        .query_row(
            "SELECT value FROM setting WHERE key = 'sync.device_id'",
            [],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    if let Some(id) = existing.filter(|s| !s.trim().is_empty()) {
        return Ok(id);
    }
    let id = fira_types::DeviceId::generate().0;
    conn.execute(
        "INSERT INTO setting(key, value) VALUES ('sync.device_id', ?1)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![id],
    )
    .db()?;
    Ok(id)
}

fn next_local_hlc(conn: &Connection, device: &str) -> Result<Hlc> {
    let mut clock = HlcClock::new(device);
    let latest_outbox: Option<String> = conn
        .query_row(
            "SELECT hlc FROM sync_outbox ORDER BY hlc DESC LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let latest_state: Option<String> = conn
        .query_row(
            "SELECT hlc FROM sync_field_state ORDER BY hlc DESC LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let now = now_ms();
    for raw in [latest_outbox, latest_state].into_iter().flatten() {
        if let Some(h) = Hlc::parse(&raw) {
            clock.observe(&h, now);
        }
    }
    Ok(clock.tick(now))
}

/// 在写事务中追加一条本机产生的同步操作，并推进字段最新 HLC。
pub(crate) fn enqueue_local_op(
    conn: &Connection,
    entity: EntityKind,
    entity_id: &str,
    field: &str,
    value: Option<Value>,
) -> Result<()> {
    if entity_id.trim().is_empty() || field.trim().is_empty() {
        return Ok(());
    }
    let device = ensure_device_id(conn)?;
    let hlc = next_local_hlc(conn, &device)?;
    let hlc_str = hlc.to_string();
    let value_json = match value {
        Some(v) => Some(
            serde_json::to_string(&v)
                .map_err(|e| FiraError::internal(format!("encode sync value: {e}")))?,
        ),
        None => None,
    };
    conn.execute(
        "INSERT INTO sync_outbox(hlc, entity, entity_id, field, value_json, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        params![
            hlc_str,
            entity.as_str(),
            entity_id,
            field,
            value_json,
            now_ms()
        ],
    )
    .db()?;
    conn.execute(
        "INSERT INTO sync_field_state(entity, entity_id, field, hlc)
         VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(entity, entity_id, field) DO UPDATE SET hlc = excluded.hlc",
        params![entity.as_str(), entity_id, field, hlc_str],
    )
    .db()?;
    Ok(())
}

/// 应用远端同步操作后的统计。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SyncApplySummary {
    /// 收到的操作条数。
    pub received: u64,
    /// 实际生效（更新了字段状态）的操作条数。
    pub applied: u64,
    /// 物化的观影进度条目数。
    pub watch_progress: u64,
    /// 更新的收藏状态条数。
    pub favorites: u64,
    /// 更新的设置项条数。
    pub settings: u64,
    /// 物化的自定义片单与片单条目变更数。
    pub collections: u64,
    /// 物化的手动元数据覆盖与外部 ID 绑定变更数。
    pub metadata_overrides: u64,
}

impl Library {
    /// 读取或生成当前本机同步设备 ID。
    pub async fn local_device_id(&self) -> Result<String> {
        self.write(|conn| ensure_device_id(conn)).await
    }

    /// 读取待推送的本机同步操作（按 HLC 升序）。
    pub async fn list_pending_sync_ops(&self, limit: u32) -> Result<Vec<SyncOp>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT hlc, entity, entity_id, field, value_json
                     FROM sync_outbox ORDER BY hlc ASC LIMIT ?1",
                )
                .db()?;
            let rows = stmt
                .query_map(params![i64::from(limit)], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, Option<String>>(4)?,
                    ))
                })
                .db()?;
            let mut ops = Vec::new();
            for row in rows {
                let (hlc_str, entity_str, entity_id, field, value_json) = row.db()?;
                let Some(hlc) = Hlc::parse(&hlc_str) else {
                    continue;
                };
                let Some(entity) = EntityKind::parse(&entity_str) else {
                    continue;
                };
                let value = match value_json {
                    Some(raw) => Some(
                        serde_json::from_str(&raw)
                            .map_err(|e| FiraError::internal(format!("decode sync value: {e}")))?,
                    ),
                    None => None,
                };
                ops.push(SyncOp {
                    hlc,
                    entity,
                    entity_id,
                    field,
                    value,
                });
            }
            Ok(ops)
        })
        .await
    }

    /// 推送成功后确认删除这些 HLC 对应的待推送操作。
    pub async fn ack_pending_sync_ops(&self, hlcs: Vec<String>) -> Result<()> {
        if hlcs.is_empty() {
            return Ok(());
        }
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            {
                let mut stmt = tx.prepare("DELETE FROM sync_outbox WHERE hlc = ?1").db()?;
                for hlc in &hlcs {
                    stmt.execute(params![hlc]).db()?;
                }
            }
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 读取某同步通道上记录的远端设备游标 `(device_id, last_hlc)`。
    pub async fn sync_cursors(&self, channel: String) -> Result<Vec<(String, String)>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT device, hlc FROM sync_cursor WHERE channel = ?1 ORDER BY device ASC",
                )
                .db()?;
            let rows = stmt
                .query_map(params![channel], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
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

    /// 应用远端同步操作：字段级 LWW 比较后物化到观影进度、收藏、片单、手动元数据覆盖与设置，并推进游标。
    pub async fn apply_remote_sync_ops(
        &self,
        channel: String,
        ops: Vec<SyncOp>,
    ) -> Result<SyncApplySummary> {
        self.write(move |conn| {
            let mut ops = ops;
            ops.sort_by(|a, b| a.hlc.cmp(&b.hlc));
            let tx = conn.transaction().db()?;
            let mut summary = SyncApplySummary {
                received: ops.len() as u64,
                ..Default::default()
            };
            let mut progress_rows: BTreeMap<String, WatchProgress> = BTreeMap::new();
            let mut collection_rows: BTreeMap<String, PendingCollection> = BTreeMap::new();
            let mut collection_item_rows: BTreeMap<String, PendingCollectionItem> = BTreeMap::new();
            let mut overlay_rows: BTreeMap<String, PendingMediaOverlay> = BTreeMap::new();
            let mut cursor_max: BTreeMap<String, String> = BTreeMap::new();

            for op in &ops {
                let hlc_str = op.hlc.to_string();
                let device = op.hlc.device.clone();
                cursor_max
                    .entry(device)
                    .and_modify(|v| {
                        if hlc_str > *v {
                            *v = hlc_str.clone();
                        }
                    })
                    .or_insert_with(|| hlc_str.clone());

                if op.entity == EntityKind::Setting && is_local_only_setting(&op.entity_id) {
                    continue;
                }
                let existing: Option<String> = tx
                    .query_row(
                        "SELECT hlc FROM sync_field_state WHERE entity = ?1 AND entity_id = ?2 AND field = ?3",
                        params![op.entity.as_str(), op.entity_id, op.field],
                        |r| r.get(0),
                    )
                    .optional()
                    .db()?;
                if let Some(existing) = existing {
                    if existing.as_str() >= hlc_str.as_str() {
                        continue;
                    }
                }

                let value = op.value.clone().unwrap_or(Value::Null);
                let materialized = match op.entity {
                    EntityKind::WatchProgress => apply_watch_progress_field(
                        &tx,
                        &mut progress_rows,
                        &op.entity_id,
                        &op.field,
                        &value,
                    )?,
                    EntityKind::TrackState => apply_track_state_field(&tx, op, &value)?,
                    EntityKind::Setting => apply_setting_field(&tx, op, &value)?,
                    EntityKind::Collection | EntityKind::Playlist => apply_collection_field(
                        &tx,
                        &mut collection_rows,
                        &op.entity_id,
                        &op.field,
                        &value,
                    )?,
                    EntityKind::CollectionItem | EntityKind::PlaylistItem => {
                        apply_collection_item_field(
                            &mut collection_item_rows,
                            &op.entity_id,
                            &op.field,
                            &value,
                        )
                    }
                    EntityKind::MediaOverlay | EntityKind::TrackOverlay => {
                        apply_media_overlay_field(
                            &mut overlay_rows,
                            &op.entity_id,
                            &op.field,
                            &value,
                        )
                    }
                    _ => false,
                };
                tx.execute(
                    "INSERT INTO sync_field_state(entity, entity_id, field, hlc)
                     VALUES (?1, ?2, ?3, ?4)
                     ON CONFLICT(entity, entity_id, field) DO UPDATE SET hlc = excluded.hlc",
                    params![op.entity.as_str(), op.entity_id, op.field, hlc_str],
                )
                .db()?;
                if materialized {
                    summary.applied += 1;
                    match op.entity {
                        EntityKind::TrackState => summary.favorites += 1,
                        EntityKind::Setting => summary.settings += 1,
                        _ => {}
                    }
                }
            }

            for (uid, progress) in progress_rows {
                tx.execute(
                    "INSERT INTO watch_progress
                     (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                      selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                     ON CONFLICT(item_uid) DO UPDATE SET
                       position_ms = excluded.position_ms,
                       duration_ms = excluded.duration_ms,
                       is_watched = excluded.is_watched,
                       play_count = excluded.play_count,
                       last_played_at = excluded.last_played_at,
                       selected_audio_lang = excluded.selected_audio_lang,
                       selected_sub_lang = excluded.selected_sub_lang,
                       sub_offset_ms = excluded.sub_offset_ms,
                       audio_offset_ms = excluded.audio_offset_ms",
                    params![
                        uid,
                        progress.position_ms as i64,
                        progress.duration_ms as i64,
                        i32::from(progress.is_watched),
                        i64::from(progress.play_count),
                        progress.last_played_at,
                        progress.selected_audio_lang,
                        progress.selected_sub_lang,
                        i64::from(progress.sub_offset_ms),
                        i64::from(progress.audio_offset_ms),
                    ],
                )
                .db()?;
                summary.watch_progress += 1;
            }

            let now = now_ms();
            // 先物化片单本体，再物化片单成员关系，确保同批次创建+加片单一次收敛。
            for (col_uid, col) in collection_rows {
                if materialize_collection(&tx, &col_uid, &col, now)? {
                    summary.collections += 1;
                }
            }
            for (entity_id, item) in collection_item_rows {
                if materialize_collection_item(&tx, &entity_id, &item, now)? {
                    summary.collections += 1;
                }
            }
            for (item_uid, overlay) in overlay_rows {
                if materialize_media_overlay(&tx, &item_uid, &overlay, now)? {
                    summary.metadata_overrides += 1;
                }
            }

            for (device, hlc) in cursor_max {
                tx.execute(
                    "INSERT INTO sync_cursor(channel, device, hlc, updated_at)
                     VALUES (?1, ?2, ?3, ?4)
                     ON CONFLICT(channel, device) DO UPDATE SET
                       hlc = CASE WHEN excluded.hlc > sync_cursor.hlc THEN excluded.hlc ELSE sync_cursor.hlc END,
                       updated_at = excluded.updated_at",
                    params![channel, device, hlc, now],
                )
                .db()?;
            }

            tx.commit().db()?;
            Ok(summary)
        })
        .await
    }
}

fn apply_watch_progress_field(
    conn: &Connection,
    rows: &mut BTreeMap<String, WatchProgress>,
    item_uid: &str,
    field: &str,
    value: &Value,
) -> Result<bool> {
    let known = matches!(
        field,
        "position_ms"
            | "duration_ms"
            | "is_watched"
            | "play_count"
            | "last_played_at"
            | "selected_audio_lang"
            | "selected_sub_lang"
            | "sub_offset_ms"
            | "audio_offset_ms"
    );
    if !known {
        return Ok(false);
    }
    if !rows.contains_key(item_uid) {
        let current: Option<crate::WatchProgressRow> = conn
            .query_row(
                "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at,
                        selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms
                 FROM watch_progress WHERE item_uid = ?1",
                params![item_uid],
                |r| {
                    Ok((
                        r.get(0)?,
                        r.get(1)?,
                        r.get(2)?,
                        r.get(3)?,
                        r.get(4)?,
                        r.get(5)?,
                        r.get(6)?,
                        r.get(7)?,
                        r.get(8)?,
                    ))
                },
            )
            .optional()
            .db()?;
        let mut progress = WatchProgress {
            item_uid: item_uid.to_string(),
            ..Default::default()
        };
        if let Some((pos, dur, watched, plays, last, audio, sub, sub_off, audio_off)) = current {
            progress.position_ms = pos.max(0) as u64;
            progress.duration_ms = dur.max(0) as u64;
            progress.is_watched = watched != 0;
            progress.play_count = plays.max(0) as u32;
            progress.last_played_at = last;
            progress.selected_audio_lang = audio;
            progress.selected_sub_lang = sub;
            progress.sub_offset_ms = sub_off as i32;
            progress.audio_offset_ms = audio_off as i32;
        }
        rows.insert(item_uid.to_string(), progress);
    }
    let Some(progress) = rows.get_mut(item_uid) else {
        return Ok(false);
    };
    match field {
        "position_ms" => progress.position_ms = value.as_u64().unwrap_or(0),
        "duration_ms" => progress.duration_ms = value.as_u64().unwrap_or(0),
        "is_watched" => progress.is_watched = value.as_bool().unwrap_or(false),
        "play_count" => {
            progress.play_count = value.as_u64().unwrap_or(0).min(u32::MAX as u64) as u32
        }
        "last_played_at" => progress.last_played_at = value.as_i64().unwrap_or(0),
        "selected_audio_lang" => progress.selected_audio_lang = value.as_str().map(str::to_string),
        "selected_sub_lang" => progress.selected_sub_lang = value.as_str().map(str::to_string),
        "sub_offset_ms" => progress.sub_offset_ms = value.as_i64().unwrap_or(0) as i32,
        "audio_offset_ms" => progress.audio_offset_ms = value.as_i64().unwrap_or(0) as i32,
        _ => return Ok(false),
    }
    Ok(true)
}

fn apply_track_state_field(conn: &Connection, op: &SyncOp, value: &Value) -> Result<bool> {
    if op.field != "favorite" {
        return Ok(false);
    }
    let favorite = value.as_bool().unwrap_or(false);
    conn.execute(
        "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE uid = ?3",
        params![i32::from(favorite), now_ms(), op.entity_id],
    )
    .db()?;
    Ok(true)
}

fn apply_setting_field(conn: &Connection, op: &SyncOp, value: &Value) -> Result<bool> {
    if op.field != "value" {
        return Ok(false);
    }
    let Some(raw) = value.as_str() else {
        return Ok(false);
    };
    conn.execute(
        "INSERT INTO setting(key, value) VALUES (?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![op.entity_id, raw],
    )
    .db()?;
    Ok(true)
}

#[derive(Debug, Default)]
struct PendingCollection {
    name: Option<String>,
    description: Option<String>,
    is_smart: Option<bool>,
    smart_rules_json: Option<Option<String>>,
    deleted: Option<bool>,
}

fn apply_collection_field(
    conn: &Connection,
    rows: &mut BTreeMap<String, PendingCollection>,
    collection_uid: &str,
    field: &str,
    value: &Value,
) -> Result<bool> {
    let known = matches!(
        field,
        "name" | "description" | "is_smart" | "smart_rules_json" | "deleted"
    );
    if !known {
        return Ok(false);
    }
    if !rows.contains_key(collection_uid) {
        let existing: Option<(String, String, i64, Option<String>)> = conn
            .query_row(
                "SELECT name, description, is_smart, smart_rules_json FROM collection WHERE uid = ?1",
                params![collection_uid],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
            )
            .optional()
            .db()?;
        let mut pending = PendingCollection::default();
        if let Some((name, description, is_smart, smart_rules_json)) = existing {
            pending.name = Some(name);
            pending.description = Some(description);
            pending.is_smart = Some(is_smart != 0);
            pending.smart_rules_json = Some(smart_rules_json);
            pending.deleted = Some(false);
        }
        rows.insert(collection_uid.to_string(), pending);
    }
    let Some(entry) = rows.get_mut(collection_uid) else {
        return Ok(false);
    };
    match field {
        "name" => {
            if let Some(s) = value.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                entry.name = Some(s.to_string());
            }
        }
        "description" => {
            entry.description = Some(value.as_str().unwrap_or_default().trim().to_string());
        }
        "is_smart" => {
            entry.is_smart = Some(value.as_bool().unwrap_or(false));
        }
        "smart_rules_json" => {
            entry.smart_rules_json = Some(value.as_str().map(str::to_string));
        }
        "deleted" => {
            entry.deleted = Some(value.as_bool().unwrap_or(false));
        }
        _ => return Ok(false),
    }
    Ok(true)
}

fn materialize_collection(
    conn: &Connection,
    col_uid: &str,
    pending: &PendingCollection,
    now: i64,
) -> Result<bool> {
    if pending.deleted == Some(true) {
        conn.execute("DELETE FROM collection WHERE uid = ?1", params![col_uid])
            .db()?;
        return Ok(true);
    }
    let Some(name) = pending
        .name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    else {
        return Ok(false);
    };
    let description = pending.description.as_deref().unwrap_or("");
    let is_smart = i64::from(pending.is_smart.unwrap_or(false));
    let smart_rules_json = pending.smart_rules_json.as_ref().and_then(|v| v.as_deref());
    conn.execute(
        "INSERT INTO collection(uid, name, description, is_smart, smart_rules_json, created_at, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
         ON CONFLICT(uid) DO UPDATE SET
           name = excluded.name,
           description = excluded.description,
           is_smart = excluded.is_smart,
           smart_rules_json = excluded.smart_rules_json,
           updated_at = excluded.updated_at",
        params![col_uid, name, description, is_smart, smart_rules_json, now, now],
    )
    .db()?;
    Ok(true)
}

#[derive(Debug, Default)]
struct PendingCollectionItem {
    present: Option<bool>,
    position: Option<i64>,
    added_at: Option<i64>,
}

fn apply_collection_item_field(
    rows: &mut BTreeMap<String, PendingCollectionItem>,
    entity_id: &str,
    field: &str,
    value: &Value,
) -> bool {
    if !entity_id.contains('/') {
        return false;
    }
    let known = matches!(field, "present" | "position" | "added_at");
    if !known {
        return false;
    }
    let entry = rows.entry(entity_id.to_string()).or_default();
    match field {
        "present" => entry.present = Some(value.as_bool().unwrap_or(false)),
        "position" => entry.position = Some(value.as_i64().unwrap_or(0)),
        "added_at" => entry.added_at = Some(value.as_i64().unwrap_or(0)),
        _ => return false,
    }
    true
}

fn materialize_collection_item(
    conn: &Connection,
    entity_id: &str,
    pending: &PendingCollectionItem,
    now: i64,
) -> Result<bool> {
    let Some((collection_uid, item_uid)) = entity_id.split_once('/') else {
        return Ok(false);
    };
    let collection_id: Option<i64> = conn
        .query_row(
            "SELECT id FROM collection WHERE uid = ?1 AND is_smart = 0",
            params![collection_uid],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let item_id: Option<i64> = conn
        .query_row(
            "SELECT id FROM media_item WHERE uid = ?1",
            params![item_uid],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let (Some(collection_id), Some(item_id)) = (collection_id, item_id) else {
        return Ok(false);
    };
    if pending.present == Some(false) {
        conn.execute(
            "DELETE FROM collection_item WHERE collection_id = ?1 AND item_id = ?2",
            params![collection_id, item_id],
        )
        .db()?;
        conn.execute(
            "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
            params![now, collection_id],
        )
        .db()?;
        return Ok(true);
    }
    if pending.present == Some(true) {
        let pos = match pending.position {
            Some(p) => p,
            None => conn
                .query_row(
                    "SELECT COALESCE(MAX(position), -1) + 1 FROM collection_item WHERE collection_id = ?1",
                    params![collection_id],
                    |r| r.get(0),
                )
                .db()?,
        };
        let added = pending.added_at.filter(|&v| v > 0).unwrap_or(now);
        conn.execute(
            "INSERT INTO collection_item(collection_id, item_id, position, added_at)
             VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(collection_id, item_id) DO UPDATE SET
               position = excluded.position,
               added_at = excluded.added_at",
            params![collection_id, item_id, pos, added],
        )
        .db()?;
        conn.execute(
            "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
            params![now, collection_id],
        )
        .db()?;
        return Ok(true);
    }
    if pending.position.is_some() || pending.added_at.is_some() {
        // 仅有 position / added_at 变更而无 present=true 时仅更新已存在的成员，绝不复活已删除条目。
        let added = pending.added_at.filter(|&v| v > 0);
        let affected = conn
            .execute(
                "UPDATE collection_item
                 SET position = COALESCE(?1, position),
                     added_at = COALESCE(?2, added_at)
                 WHERE collection_id = ?3 AND item_id = ?4",
                params![pending.position, added, collection_id, item_id],
            )
            .db()?;
        if affected > 0 {
            conn.execute(
                "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
                params![now, collection_id],
            )
            .db()?;
            return Ok(true);
        }
    }
    Ok(false)
}

#[derive(Debug, Default)]
struct PendingMediaOverlay {
    title: Option<String>,
    original_title: Option<Option<String>>,
    year: Option<Option<i32>>,
    overview: Option<Option<String>>,
    rating: Option<Option<f64>>,
    tmdb_id: Option<Option<i64>>,
    bangumi_id: Option<Option<i64>>,
    imdb_id: Option<Option<String>>,
    overlay_json: Option<Value>,
}

fn apply_media_overlay_field(
    rows: &mut BTreeMap<String, PendingMediaOverlay>,
    item_uid: &str,
    field: &str,
    value: &Value,
) -> bool {
    let known = matches!(
        field,
        "title"
            | "original_title"
            | "year"
            | "overview"
            | "rating"
            | "tmdb_id"
            | "bangumi_id"
            | "imdb_id"
            | "overlay_json"
    );
    if !known {
        return false;
    }
    let entry = rows.entry(item_uid.to_string()).or_default();
    match field {
        "title" => {
            if let Some(s) = value.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                entry.title = Some(s.to_string());
            }
        }
        "original_title" => {
            entry.original_title = Some(
                value
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            );
        }
        "year" => {
            entry.year = Some(value.as_i64().map(|v| v as i32));
        }
        "overview" => {
            entry.overview = Some(value.as_str().map(str::to_string));
        }
        "rating" => {
            entry.rating = Some(value.as_f64());
        }
        "tmdb_id" => {
            entry.tmdb_id = Some(value.as_i64());
        }
        "bangumi_id" => {
            entry.bangumi_id = Some(value.as_i64());
        }
        "imdb_id" => {
            entry.imdb_id = Some(
                value
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            );
        }
        "overlay_json" => {
            entry.overlay_json = Some(value.clone());
        }
        _ => return false,
    }
    true
}

fn materialize_media_overlay(
    conn: &Connection,
    item_uid: &str,
    pending: &PendingMediaOverlay,
    now: i64,
) -> Result<bool> {
    struct ExistingMediaOverlayRow {
        id: i64,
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
    let existing: Option<ExistingMediaOverlayRow> = conn
        .query_row(
            "SELECT id, title, original_title, year, overview, rating,
                    tmdb_id, imdb_id, bangumi_id, overlay_json
             FROM media_item WHERE uid = ?1",
            params![item_uid],
            |r| {
                Ok(ExistingMediaOverlayRow {
                    id: r.get(0)?,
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

    let Some(ExistingMediaOverlayRow {
        id: item_id,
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
        return Ok(false);
    };

    let final_title = pending.title.as_deref().unwrap_or(&existing_title);
    let final_original = match &pending.original_title {
        Some(v) => v.as_deref(),
        None => existing_original.as_deref(),
    };
    let final_year = match pending.year {
        Some(v) => v,
        None => existing_year,
    };
    let final_overview = match &pending.overview {
        Some(v) => v.as_deref(),
        None => existing_overview.as_deref(),
    };
    let final_rating = match pending.rating {
        Some(v) => v,
        None => existing_rating,
    };
    let final_tmdb = match pending.tmdb_id {
        Some(v) => v,
        None => existing_tmdb,
    };
    let final_bangumi = match pending.bangumi_id {
        Some(v) => v,
        None => existing_bangumi,
    };
    let final_imdb = match &pending.imdb_id {
        Some(v) => v.as_deref(),
        None => existing_imdb.as_deref(),
    };
    let final_overlay = match &pending.overlay_json {
        Some(v) => serde_json::to_string(v)
            .map_err(|e| FiraError::internal(format!("encode synced overlay_json: {e}")))?,
        None => existing_overlay_raw,
    };

    let sort = sort_key(final_title);
    conn.execute(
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
            final_overlay,
            now,
            item_id,
        ],
    )
    .db()?;

    if pending.title.is_some() || pending.original_title.is_some() {
        conn.execute(
            "DELETE FROM search_index WHERE item_id = ?1",
            params![item_id],
        )
        .db()?;
        let mut parts: Vec<&str> = vec![final_title];
        if let Some(orig) = final_original {
            parts.push(orig);
        }
        let keys = search_keys(&parts);
        conn.execute(
            "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
            params![item_id, final_title, keys],
        )
        .db()?;
    }

    Ok(true)
}
