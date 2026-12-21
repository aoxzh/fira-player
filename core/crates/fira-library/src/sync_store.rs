// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 跨设备同步队列存储：本地写入追加 HLC 操作，远端拉取按字段级 LWW 物化到 SQLite。

use crate::db::DbResultExt;
use crate::Library;
use fira_sync::{EntityKind, Hlc, HlcClock, SyncOp};
use fira_types::{now_ms, FiraError, Result, WatchProgress};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;
use std::collections::BTreeMap;

/// 仅保留在本机的设置键前缀（设备 ID、同步通道配置等不参与跨设备同步）。
const LOCAL_SETTING_PREFIXES: &[&str] = &["sync.", "connect.", "cast."];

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

    /// 应用远端同步操作：字段级 LWW 比较后物化到观影进度、收藏与设置，并推进游标。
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
