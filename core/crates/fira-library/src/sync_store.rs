// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 跨设备同步队列存储：本地写入追加 HLC 操作，远端拉取按字段级 LWW 物化到 SQLite；
//! 对扫库前先到达的收藏/片单成员/手动元数据持久化暂存并在入库或重关联后幂等回放；
//! 对片单删除持久化 LWW/HLC 墓碑，防止离线重命名复活已删片单。

use crate::db::DbResultExt;
use crate::normalize::{search_keys, sort_key};
use crate::Library;
use fira_sync::{EntityKind, Hlc, HlcClock, SyncOp};
use fira_types::{now_ms, FiraError, MediaUid, Result, WatchProgress};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;
use std::collections::BTreeMap;

/// 仅保留在本机的设置键前缀（设备 ID、同步通道配置、扫描器指纹缓存、临时 Fix Match 覆写、网络/离线/局域网同步与当前激活家庭档案等不参与跨设备同步）。
const LOCAL_SETTING_PREFIXES: &[&str] = &[
    "sync.",
    "scanner.",
    "connect.",
    "cast.",
    "enrich.manual_",
    "plugins.official_nsfw_",
    "profile.active_id",
    "network.",
    "offline.",
    "lan_sync.",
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
    let latest_tombstone: Option<String> = conn
        .query_row(
            "SELECT deleted_hlc FROM sync_collection_tombstone ORDER BY deleted_hlc DESC LIMIT 1",
            [],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let now = now_ms();
    for raw in [latest_outbox, latest_state, latest_tombstone]
        .into_iter()
        .flatten()
    {
        if let Some(h) = Hlc::parse(&raw) {
            clock.observe(&h, now);
        }
    }
    Ok(clock.tick(now))
}

/// 在写事务中追加一条本机产生的同步操作，并推进字段最新 HLC；
/// 同时维护片单删除墓碑与清理被本地更新覆盖的待匹配缓存。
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
    let now = now_ms();
    let value_json = match value.as_ref() {
        Some(v) => Some(
            serde_json::to_string(v)
                .map_err(|e| FiraError::internal(format!("encode sync value: {e}")))?,
        ),
        None => None,
    };
    conn.execute(
        "INSERT INTO sync_outbox(hlc, entity, entity_id, field, value_json, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        params![hlc_str, entity.as_str(), entity_id, field, value_json, now],
    )
    .db()?;
    conn.execute(
        "INSERT INTO sync_field_state(entity, entity_id, field, hlc)
         VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(entity, entity_id, field) DO UPDATE SET hlc = excluded.hlc",
        params![entity.as_str(), entity_id, field, hlc_str],
    )
    .db()?;
    // 本地新写入覆盖任何更旧的待匹配缓存字段，避免后续回放把较旧远端值写回。
    conn.execute(
        "DELETE FROM sync_pending_field
         WHERE entity = ?1 AND entity_id = ?2 AND field = ?3 AND hlc <= ?4",
        params![entity.as_str(), entity_id, field, hlc_str],
    )
    .db()?;
    // 维护片单删除墓碑，确保本机删除后即使后续收到其他设备的旧重命名字段也不会复活片单。
    if matches!(entity, EntityKind::Collection | EntityKind::Playlist) && field == "deleted" {
        match value.as_ref().and_then(Value::as_bool) {
            Some(true) => {
                record_collection_tombstone_tx(conn, entity_id, &hlc_str, now)?;
                clear_pending_for_collection_tx(conn, entity_id)?;
            }
            Some(false) => {
                clear_collection_tombstone_if_older_tx(conn, entity_id, &hlc_str)?;
            }
            None => {}
        }
    }
    Ok(())
}

/// 应用远端同步操作或回放待匹配操作后的统计。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SyncApplySummary {
    /// 收到的操作条数（回放时为检查的待匹配字段条数）。
    pub received: u64,
    /// 实际生效（物化到本地库）的操作条数。
    pub applied: u64,
    /// 目标媒体/片单尚未入库、已持久化暂存待匹配的操作条数。
    pub pending_match: u64,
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

impl SyncApplySummary {
    fn accumulate_applied(&mut self, other: &SyncApplySummary) {
        self.applied += other.applied;
        self.watch_progress += other.watch_progress;
        self.favorites += other.favorites;
        self.settings += other.settings;
        self.collections += other.collections;
        self.metadata_overrides += other.metadata_overrides;
    }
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

    /// 查询当前尚在 SQLite 中暂存、等待本地扫库或重关联匹配的同步字段条数。
    pub async fn pending_sync_match_count(&self) -> Result<u64> {
        self.read(|conn| {
            let count: i64 = conn
                .query_row("SELECT COUNT(*) FROM sync_pending_field", [], |r| r.get(0))
                .db()?;
            Ok(count.max(0) as u64)
        })
        .await
    }

    /// 显式幂等回放所有已暂存的待匹配同步字段（适用于扫库完成后重试或外部 ID 重关联后补偿）。
    pub async fn replay_pending_sync_ops(&self) -> Result<SyncApplySummary> {
        self.write(|conn| {
            let tx = conn.transaction().db()?;
            let summary = replay_all_pending_tx(&tx, now_ms())?;
            tx.commit().db()?;
            Ok(summary)
        })
        .await
    }

    /// 应用远端同步操作：字段级 LWW 比较后物化到观影进度、收藏、片单、手动元数据覆盖与设置，并推进游标；
    /// 对尚未入库的目标媒体，持久化暂存最新字段值并计入 `pending_match`，待扫库入库或重关联后自动幂等回放。
    pub async fn apply_remote_sync_ops(
        &self,
        channel: String,
        ops: Vec<SyncOp>,
    ) -> Result<SyncApplySummary> {
        self.write(move |conn| {
            let mut ops = ops;
            ops.sort_by(|a, b| a.hlc.cmp(&b.hlc));
            let tx = conn.transaction().db()?;
            let now = now_ms();
            let mut summary = SyncApplySummary {
                received: ops.len() as u64,
                ..Default::default()
            };
            let mut progress_rows: BTreeMap<String, (WatchProgress, u64)> = BTreeMap::new();
            let mut collection_rows: BTreeMap<String, PendingCollection> = BTreeMap::new();
            let mut collection_item_rows: BTreeMap<(EntityKind, String), PendingCollectionItem> =
                BTreeMap::new();
            let mut overlay_rows: BTreeMap<(EntityKind, String), PendingMediaOverlay> =
                BTreeMap::new();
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
                match op.entity {
                    EntityKind::WatchProgress => {
                        let _ = apply_watch_progress_field(
                            &tx,
                            &mut progress_rows,
                            &op.entity_id,
                            &op.field,
                            &value,
                        )?;
                    }
                    EntityKind::TrackState => {
                        match apply_track_state_field(&tx, op, &hlc_str, &value, now)? {
                            TrackStateOutcome::Applied => {
                                summary.applied += 1;
                                summary.favorites += 1;
                            }
                            TrackStateOutcome::PendingMatch => {
                                summary.pending_match += 1;
                            }
                            TrackStateOutcome::Ignored => {}
                        }
                    }
                    EntityKind::Setting => {
                        if apply_setting_field(&tx, op, &value)? {
                            summary.applied += 1;
                            summary.settings += 1;
                        }
                    }
                    EntityKind::Collection | EntityKind::Playlist => {
                        let _ = apply_collection_field(
                            &tx,
                            &mut collection_rows,
                            op.entity,
                            &op.entity_id,
                            &op.field,
                            &hlc_str,
                            &value,
                        )?;
                    }
                    EntityKind::CollectionItem | EntityKind::PlaylistItem => {
                        let _ = apply_collection_item_field(
                            &tx,
                            &mut collection_item_rows,
                            op.entity,
                            &op.entity_id,
                            &op.field,
                            &hlc_str,
                            &value,
                        )?;
                    }
                    EntityKind::MediaOverlay | EntityKind::TrackOverlay => {
                        let _ = apply_media_overlay_field(
                            &tx,
                            &mut overlay_rows,
                            op.entity,
                            &op.entity_id,
                            &op.field,
                            &hlc_str,
                            &value,
                        )?;
                    }
                    _ => {}
                }

                tx.execute(
                    "INSERT INTO sync_field_state(entity, entity_id, field, hlc)
                     VALUES (?1, ?2, ?3, ?4)
                     ON CONFLICT(entity, entity_id, field) DO UPDATE SET hlc = excluded.hlc",
                    params![op.entity.as_str(), op.entity_id, op.field, hlc_str],
                )
                .db()?;
            }

            for (uid, (progress, op_count)) in progress_rows {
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
                summary.applied += op_count;
                summary.watch_progress += 1;
            }

            // 先物化片单本体，再物化片单成员关系，确保同批次创建+加片单一次收敛。
            let mut materialized_collections: Vec<String> = Vec::new();
            for (col_uid, col) in collection_rows {
                match materialize_collection(&tx, &col_uid, &col, now)? {
                    MaterializeOutcome::Applied { entity_changed } => {
                        summary.applied += col.winning_op_count;
                        if entity_changed {
                            summary.collections += 1;
                            if col.deleted_op.as_ref().map(|(d, _)| *d) != Some(true) {
                                materialized_collections.push(col_uid);
                            }
                        }
                    }
                    MaterializeOutcome::PendingMatch => {
                        summary.pending_match += col.winning_op_count;
                    }
                    MaterializeOutcome::Ignored => {}
                }
            }

            // 若本批次新建或恢复了片单，先回放此前因片单尚未到达而暂存的片单成员。
            for col_uid in materialized_collections {
                let replayed = replay_pending_for_collection_uid_tx(&tx, &col_uid, now)?;
                summary.accumulate_applied(&replayed);
            }

            for ((entity, entity_id), item) in collection_item_rows {
                match materialize_collection_item(&tx, entity, &entity_id, &item, now)? {
                    MaterializeOutcome::Applied { entity_changed } => {
                        summary.applied += item.winning_op_count;
                        if entity_changed {
                            summary.collections += 1;
                        }
                    }
                    MaterializeOutcome::PendingMatch => {
                        summary.pending_match += item.winning_op_count;
                    }
                    MaterializeOutcome::Ignored => {}
                }
            }

            for ((entity, item_uid), overlay) in overlay_rows {
                match materialize_media_overlay(&tx, entity, &item_uid, &overlay, now)? {
                    MaterializeOutcome::Applied { entity_changed } => {
                        summary.applied += overlay.winning_op_count;
                        if entity_changed {
                            summary.metadata_overrides += 1;
                        }
                    }
                    MaterializeOutcome::PendingMatch => {
                        summary.pending_match += overlay.winning_op_count;
                    }
                    MaterializeOutcome::Ignored => {}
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum TrackStateOutcome {
    Applied,
    PendingMatch,
    Ignored,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum MaterializeOutcome {
    Applied { entity_changed: bool },
    PendingMatch,
    Ignored,
}

fn record_collection_tombstone_tx(
    conn: &Connection,
    collection_uid: &str,
    deleted_hlc: &str,
    now: i64,
) -> Result<()> {
    conn.execute(
        "INSERT INTO sync_collection_tombstone(collection_uid, deleted_hlc, deleted_at)
         VALUES (?1, ?2, ?3)
         ON CONFLICT(collection_uid) DO UPDATE SET
           deleted_hlc = CASE WHEN excluded.deleted_hlc > sync_collection_tombstone.deleted_hlc
                              THEN excluded.deleted_hlc
                              ELSE sync_collection_tombstone.deleted_hlc END,
           deleted_at = excluded.deleted_at",
        params![collection_uid, deleted_hlc, now],
    )
    .db()?;
    Ok(())
}

fn clear_collection_tombstone_if_older_tx(
    conn: &Connection,
    collection_uid: &str,
    restore_hlc: &str,
) -> Result<()> {
    conn.execute(
        "DELETE FROM sync_collection_tombstone
         WHERE collection_uid = ?1 AND deleted_hlc < ?2",
        params![collection_uid, restore_hlc],
    )
    .db()?;
    Ok(())
}

fn load_collection_tombstone_hlc_tx(
    conn: &Connection,
    collection_uid: &str,
) -> Result<Option<String>> {
    conn.query_row(
        "SELECT deleted_hlc FROM sync_collection_tombstone WHERE collection_uid = ?1",
        params![collection_uid],
        |r| r.get(0),
    )
    .optional()
    .db()
}

fn clear_pending_for_collection_tx(conn: &Connection, collection_uid: &str) -> Result<()> {
    conn.execute(
        "DELETE FROM sync_pending_field
         WHERE target_collection_uid = ?1
            OR (entity IN ('collection', 'playlist') AND entity_id = ?1)",
        params![collection_uid],
    )
    .db()?;
    Ok(())
}

fn clear_pending_entity_tx(conn: &Connection, entity: EntityKind, entity_id: &str) -> Result<()> {
    conn.execute(
        "DELETE FROM sync_pending_field WHERE entity = ?1 AND entity_id = ?2",
        params![entity.as_str(), entity_id],
    )
    .db()?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn upsert_pending_field_tx(
    conn: &Connection,
    entity: EntityKind,
    entity_id: &str,
    field: &str,
    hlc: &str,
    value: &Value,
    target_item_uid: Option<&str>,
    target_collection_uid: Option<&str>,
    now: i64,
) -> Result<()> {
    let value_json = serde_json::to_string(value)
        .map_err(|e| FiraError::internal(format!("encode pending sync value: {e}")))?;
    conn.execute(
        "INSERT INTO sync_pending_field
         (entity, entity_id, field, hlc, value_json, target_item_uid, target_collection_uid, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
         ON CONFLICT(entity, entity_id, field) DO UPDATE SET
           hlc = CASE WHEN excluded.hlc >= sync_pending_field.hlc THEN excluded.hlc ELSE sync_pending_field.hlc END,
           value_json = CASE WHEN excluded.hlc >= sync_pending_field.hlc THEN excluded.value_json ELSE sync_pending_field.value_json END,
           target_item_uid = COALESCE(excluded.target_item_uid, sync_pending_field.target_item_uid),
           target_collection_uid = COALESCE(excluded.target_collection_uid, sync_pending_field.target_collection_uid),
           updated_at = excluded.updated_at",
        params![
            entity.as_str(),
            entity_id,
            field,
            hlc,
            value_json,
            target_item_uid,
            target_collection_uid,
            now,
        ],
    )
    .db()?;
    Ok(())
}

fn load_pending_fields_for_entity_tx(
    conn: &Connection,
    entity: EntityKind,
    entity_id: &str,
) -> Result<Vec<(String, String, Value)>> {
    let mut stmt = conn
        .prepare(
            "SELECT field, hlc, value_json
             FROM sync_pending_field
             WHERE entity = ?1 AND entity_id = ?2
             ORDER BY hlc ASC",
        )
        .db()?;
    let rows = stmt
        .query_map(params![entity.as_str(), entity_id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
            ))
        })
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        let (field, hlc, raw) = row.db()?;
        let val = match raw {
            Some(s) => serde_json::from_str(&s).unwrap_or(Value::Null),
            None => Value::Null,
        };
        out.push((field, hlc, val));
    }
    Ok(out)
}

/// 解析媒体 UID 对应的本地 `media_item.id`：优先精确匹配 `uid`，
/// 未命中时对规范外部 ID UID（`tmdb:*` / `bangumi:*` / `imdb:*`）按绑定列回退匹配，
/// 支持先扫描本地文件名、后刮削/Fix Match 绑定外部 ID 的重关联场景。
fn resolve_media_item_id_by_uid_tx(conn: &Connection, target_uid: &str) -> Result<Option<i64>> {
    if let Some(id) = conn
        .query_row(
            "SELECT id FROM media_item WHERE uid = ?1 LIMIT 1",
            params![target_uid],
            |r| r.get::<_, i64>(0),
        )
        .optional()
        .db()?
    {
        return Ok(Some(id));
    }

    if let Some(rest) = target_uid.strip_prefix("tmdb:movie:") {
        if let Ok(tid) = rest.parse::<i64>() {
            return conn
                .query_row(
                    "SELECT id FROM media_item WHERE kind = 'movie' AND tmdb_id = ?1 LIMIT 1",
                    params![tid],
                    |r| r.get(0),
                )
                .optional()
                .db();
        }
    } else if let Some(rest) = target_uid.strip_prefix("tmdb:tv:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() == 1 {
            if let Ok(tid) = parts[0].parse::<i64>() {
                return conn
                    .query_row(
                        "SELECT id FROM media_item WHERE kind = 'series' AND tmdb_id = ?1 LIMIT 1",
                        params![tid],
                        |r| r.get(0),
                    )
                    .optional()
                    .db();
            }
        } else if parts.len() == 3 {
            if let (Ok(tid), Some(s_str), Some(e_str)) = (
                parts[0].parse::<i64>(),
                parts[1].strip_prefix('s'),
                parts[2].strip_prefix('e'),
            ) {
                if let (Ok(season_no), Ok(episode_no)) =
                    (s_str.parse::<i64>(), e_str.parse::<i64>())
                {
                    return conn
                        .query_row(
                            "SELECT ep.id
                             FROM media_item ep
                             JOIN media_item s ON s.id = ep.parent_id
                             WHERE ep.kind = 'episode'
                               AND s.kind = 'series'
                               AND s.tmdb_id = ?1
                               AND ep.season_no = ?2
                               AND ep.episode_no = ?3
                             LIMIT 1",
                            params![tid, season_no, episode_no],
                            |r| r.get(0),
                        )
                        .optional()
                        .db();
                }
            }
        }
    } else if let Some(rest) = target_uid.strip_prefix("bangumi:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() == 1 {
            if let Ok(bid) = parts[0].parse::<i64>() {
                return conn
                    .query_row(
                        "SELECT id FROM media_item WHERE kind IN ('movie', 'series') AND bangumi_id = ?1 LIMIT 1",
                        params![bid],
                        |r| r.get(0),
                    )
                    .optional()
                    .db();
            }
        } else if parts.len() == 2 {
            if let (Ok(bid), Some(e_str)) = (parts[0].parse::<i64>(), parts[1].strip_prefix('e')) {
                if let Ok(episode_no) = e_str.parse::<i64>() {
                    return conn
                        .query_row(
                            "SELECT ep.id
                             FROM media_item ep
                             JOIN media_item s ON s.id = ep.parent_id
                             WHERE ep.kind = 'episode'
                               AND s.bangumi_id = ?1
                               AND COALESCE(ep.season_no, 1) = 1
                               AND ep.episode_no = ?2
                             LIMIT 1",
                            params![bid, episode_no],
                            |r| r.get(0),
                        )
                        .optional()
                        .db();
                }
            }
        } else if parts.len() == 3 {
            if let (Ok(bid), Some(s_str), Some(e_str)) = (
                parts[0].parse::<i64>(),
                parts[1].strip_prefix('s'),
                parts[2].strip_prefix('e'),
            ) {
                if let (Ok(season_no), Ok(episode_no)) =
                    (s_str.parse::<i64>(), e_str.parse::<i64>())
                {
                    return conn
                        .query_row(
                            "SELECT ep.id
                             FROM media_item ep
                             JOIN media_item s ON s.id = ep.parent_id
                             WHERE ep.kind = 'episode'
                               AND s.bangumi_id = ?1
                               AND ep.season_no = ?2
                               AND ep.episode_no = ?3
                             LIMIT 1",
                            params![bid, season_no, episode_no],
                            |r| r.get(0),
                        )
                        .optional()
                        .db();
                }
            }
        }
    } else if let Some(iid) = target_uid.strip_prefix("imdb:") {
        let trimmed = iid.trim();
        if !trimmed.is_empty() {
            return conn
                .query_row(
                    "SELECT id FROM media_item WHERE LOWER(imdb_id) = LOWER(?1) LIMIT 1",
                    params![trimmed],
                    |r| r.get(0),
                )
                .optional()
                .db();
        }
    }

    Ok(None)
}

fn candidate_uids_for_media_id_tx(conn: &Connection, item_id: i64) -> Result<Vec<String>> {
    type MediaIdentityRow = (
        String,
        String,
        Option<i64>,
        Option<i64>,
        Option<i64>,
        Option<i64>,
        Option<i64>,
        Option<String>,
    );
    let row: Option<MediaIdentityRow> = conn
        .query_row(
            "SELECT uid, kind, parent_id, season_no, episode_no, tmdb_id, bangumi_id, imdb_id
             FROM media_item WHERE id = ?1",
            params![item_id],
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
                ))
            },
        )
        .optional()
        .db()?;
    let Some((uid, kind, parent_id, season_no, episode_no, tmdb_id, bangumi_id, imdb_id)) = row
    else {
        return Ok(Vec::new());
    };

    let mut out = vec![uid];
    match kind.as_str() {
        "movie" => {
            if let Some(tid) = tmdb_id {
                out.push(MediaUid::from_tmdb("movie", tid).0);
            }
            if let Some(bid) = bangumi_id {
                out.push(MediaUid::from_bangumi(bid, None).0);
            }
        }
        "series" => {
            if let Some(tid) = tmdb_id {
                out.push(MediaUid::from_tmdb("tv", tid).0);
            }
            if let Some(bid) = bangumi_id {
                out.push(MediaUid::from_bangumi(bid, None).0);
            }
        }
        "episode" => {
            if let Some(pid) = parent_id {
                let parent_ids: Option<(Option<i64>, Option<i64>)> = conn
                    .query_row(
                        "SELECT tmdb_id, bangumi_id FROM media_item WHERE id = ?1",
                        params![pid],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .db()?;
                if let Some((p_tmdb, p_bgm)) = parent_ids {
                    if let (Some(tid), Some(s), Some(e)) = (p_tmdb, season_no, episode_no) {
                        if s >= 0 && e >= 0 {
                            out.push(MediaUid::from_tmdb_episode(tid, s as u32, e as u32).0);
                        }
                    }
                    if let (Some(bid), Some(e)) = (p_bgm, episode_no) {
                        if e >= 0 {
                            let s_u32 = season_no.filter(|&s| s >= 0).map_or(1, |s| s as u32);
                            out.push(MediaUid::from_bangumi_episode(bid, s_u32, e as u32).0);
                        }
                    }
                }
            }
        }
        _ => {}
    }
    if let Some(iid) = imdb_id.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        out.push(MediaUid::from_imdb(iid).0);
    }

    let mut deduped = Vec::with_capacity(out.len());
    for u in out {
        if !deduped.contains(&u) {
            deduped.push(u);
        }
    }
    Ok(deduped)
}

fn is_pending_field_stale_tx(
    conn: &Connection,
    entity: EntityKind,
    entity_id: &str,
    field: &str,
    pending_hlc: &str,
) -> Result<bool> {
    let state_hlc: Option<String> = conn
        .query_row(
            "SELECT hlc FROM sync_field_state
             WHERE entity = ?1 AND entity_id = ?2 AND field = ?3",
            params![entity.as_str(), entity_id, field],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    Ok(state_hlc.is_some_and(|h| h.as_str() > pending_hlc))
}

#[derive(Debug)]
struct PendingRow {
    entity: EntityKind,
    entity_id: String,
    field: String,
    hlc: String,
    value: Value,
}

fn replay_pending_rows_tx(
    conn: &Connection,
    rows: Vec<PendingRow>,
    now: i64,
) -> Result<SyncApplySummary> {
    if rows.is_empty() {
        return Ok(SyncApplySummary::default());
    }
    let mut summary = SyncApplySummary {
        received: rows.len() as u64,
        ..Default::default()
    };

    let mut track_rows: Vec<PendingRow> = Vec::new();
    let mut collection_rows: BTreeMap<String, PendingCollection> = BTreeMap::new();
    let mut collection_item_rows: BTreeMap<(EntityKind, String), PendingCollectionItem> =
        BTreeMap::new();
    let mut overlay_rows: BTreeMap<(EntityKind, String), PendingMediaOverlay> = BTreeMap::new();

    for row in rows {
        if is_pending_field_stale_tx(conn, row.entity, &row.entity_id, &row.field, &row.hlc)? {
            conn.execute(
                "DELETE FROM sync_pending_field
                 WHERE entity = ?1 AND entity_id = ?2 AND field = ?3 AND hlc = ?4",
                params![row.entity.as_str(), row.entity_id, row.field, row.hlc],
            )
            .db()?;
            continue;
        }
        match row.entity {
            EntityKind::TrackState => track_rows.push(row),
            EntityKind::Collection | EntityKind::Playlist => {
                let _ = apply_collection_field(
                    conn,
                    &mut collection_rows,
                    row.entity,
                    &row.entity_id,
                    &row.field,
                    &row.hlc,
                    &row.value,
                )?;
            }
            EntityKind::CollectionItem | EntityKind::PlaylistItem => {
                let _ = apply_collection_item_field_without_reload(
                    &mut collection_item_rows,
                    row.entity,
                    &row.entity_id,
                    &row.field,
                    &row.hlc,
                    &row.value,
                );
            }
            EntityKind::MediaOverlay | EntityKind::TrackOverlay => {
                let _ = apply_media_overlay_field_without_reload(
                    &mut overlay_rows,
                    row.entity,
                    &row.entity_id,
                    &row.field,
                    &row.hlc,
                    &row.value,
                );
            }
            _ => {}
        }
    }

    for (col_uid, col) in collection_rows {
        match materialize_collection(conn, &col_uid, &col, now)? {
            MaterializeOutcome::Applied { entity_changed } => {
                summary.applied += col.winning_op_count;
                if entity_changed {
                    summary.collections += 1;
                }
            }
            MaterializeOutcome::PendingMatch => {
                summary.pending_match += col.winning_op_count;
            }
            MaterializeOutcome::Ignored => {}
        }
    }

    for row in track_rows {
        if row.field != "favorite" {
            conn.execute(
                "DELETE FROM sync_pending_field
                 WHERE entity = ?1 AND entity_id = ?2 AND field = ?3",
                params![row.entity.as_str(), row.entity_id, row.field],
            )
            .db()?;
            continue;
        }
        if let Some(item_id) = resolve_media_item_id_by_uid_tx(conn, &row.entity_id)? {
            let favorite = row.value.as_bool().unwrap_or(false);
            conn.execute(
                "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE id = ?3",
                params![i32::from(favorite), now, item_id],
            )
            .db()?;
            conn.execute(
                "DELETE FROM sync_pending_field
                 WHERE entity = ?1 AND entity_id = ?2 AND field = ?3",
                params![row.entity.as_str(), row.entity_id, row.field],
            )
            .db()?;
            summary.applied += 1;
            summary.favorites += 1;
        } else {
            summary.pending_match += 1;
        }
    }

    for ((entity, entity_id), item) in collection_item_rows {
        match materialize_collection_item(conn, entity, &entity_id, &item, now)? {
            MaterializeOutcome::Applied { entity_changed } => {
                summary.applied += item.winning_op_count;
                if entity_changed {
                    summary.collections += 1;
                }
            }
            MaterializeOutcome::PendingMatch => {
                summary.pending_match += item.winning_op_count;
            }
            MaterializeOutcome::Ignored => {}
        }
    }

    for ((entity, item_uid), overlay) in overlay_rows {
        match materialize_media_overlay(conn, entity, &item_uid, &overlay, now)? {
            MaterializeOutcome::Applied { entity_changed } => {
                summary.applied += overlay.winning_op_count;
                if entity_changed {
                    summary.metadata_overrides += 1;
                }
            }
            MaterializeOutcome::PendingMatch => {
                summary.pending_match += overlay.winning_op_count;
            }
            MaterializeOutcome::Ignored => {}
        }
    }

    Ok(summary)
}

fn collect_pending_rows_from_stmt(
    stmt: &mut rusqlite::Statement<'_>,
    params: &[&dyn rusqlite::ToSql],
) -> Result<Vec<PendingRow>> {
    let rows = stmt
        .query_map(params, |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, Option<String>>(4)?,
            ))
        })
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        let (entity_str, entity_id, field, hlc, value_json) = row.db()?;
        let Some(entity) = EntityKind::parse(&entity_str) else {
            continue;
        };
        let value = match value_json {
            Some(raw) => serde_json::from_str(&raw).unwrap_or(Value::Null),
            None => Value::Null,
        };
        out.push(PendingRow {
            entity,
            entity_id,
            field,
            hlc,
            value,
        });
    }
    Ok(out)
}

/// 当某个 `media_item` 被扫描入库、更新或通过刮削/Fix Match 重关联外部 ID 后，
/// 快速按索引检索并幂等回放所有匹配该条目的暂存同步字段。
pub(crate) fn replay_pending_for_media_id_tx(
    conn: &Connection,
    item_id: i64,
    now: i64,
) -> Result<SyncApplySummary> {
    let candidate_uids = candidate_uids_for_media_id_tx(conn, item_id)?;
    if candidate_uids.is_empty() {
        return Ok(SyncApplySummary::default());
    }
    let mut rows = Vec::new();
    let mut stmt = conn
        .prepare(
            "SELECT entity, entity_id, field, hlc, value_json
             FROM sync_pending_field
             WHERE target_item_uid = ?1
             ORDER BY hlc ASC",
        )
        .db()?;
    for uid in &candidate_uids {
        let matched = collect_pending_rows_from_stmt(&mut stmt, &[uid])?;
        rows.extend(matched);
    }
    drop(stmt);
    if rows.is_empty() {
        return Ok(SyncApplySummary::default());
    }
    rows.sort_by(|a, b| a.hlc.cmp(&b.hlc));
    replay_pending_rows_tx(conn, rows, now)
}

fn replay_pending_for_collection_uid_tx(
    conn: &Connection,
    col_uid: &str,
    now: i64,
) -> Result<SyncApplySummary> {
    let mut stmt = conn
        .prepare(
            "SELECT entity, entity_id, field, hlc, value_json
             FROM sync_pending_field
             WHERE target_collection_uid = ?1
               AND entity IN ('collection_item', 'playlist_item')
             ORDER BY hlc ASC",
        )
        .db()?;
    let rows = collect_pending_rows_from_stmt(&mut stmt, &[&col_uid])?;
    drop(stmt);
    replay_pending_rows_tx(conn, rows, now)
}

fn replay_all_pending_tx(conn: &Connection, now: i64) -> Result<SyncApplySummary> {
    let mut stmt = conn
        .prepare(
            "SELECT entity, entity_id, field, hlc, value_json
             FROM sync_pending_field
             ORDER BY hlc ASC",
        )
        .db()?;
    let rows = collect_pending_rows_from_stmt(&mut stmt, &[])?;
    drop(stmt);
    replay_pending_rows_tx(conn, rows, now)
}

fn apply_watch_progress_field(
    conn: &Connection,
    rows: &mut BTreeMap<String, (WatchProgress, u64)>,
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
        rows.insert(item_uid.to_string(), (progress, 0));
    }
    let Some((progress, count)) = rows.get_mut(item_uid) else {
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
    *count += 1;
    Ok(true)
}

fn apply_track_state_field(
    conn: &Connection,
    op: &SyncOp,
    hlc_str: &str,
    value: &Value,
    now: i64,
) -> Result<TrackStateOutcome> {
    if op.field != "favorite" {
        return Ok(TrackStateOutcome::Ignored);
    }
    let favorite = value.as_bool().unwrap_or(false);
    if let Some(item_id) = resolve_media_item_id_by_uid_tx(conn, &op.entity_id)? {
        conn.execute(
            "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE id = ?3",
            params![i32::from(favorite), now, item_id],
        )
        .db()?;
        conn.execute(
            "DELETE FROM sync_pending_field
             WHERE entity = ?1 AND entity_id = ?2 AND field = 'favorite'",
            params![op.entity.as_str(), op.entity_id],
        )
        .db()?;
        return Ok(TrackStateOutcome::Applied);
    }
    upsert_pending_field_tx(
        conn,
        op.entity,
        &op.entity_id,
        &op.field,
        hlc_str,
        value,
        Some(&op.entity_id),
        None,
        now,
    )?;
    Ok(TrackStateOutcome::PendingMatch)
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
    entity: Option<EntityKind>,
    name: Option<String>,
    description: Option<String>,
    is_smart: Option<bool>,
    smart_rules_json: Option<Option<String>>,
    /// 物化前已持久化的删除墓碑 HLC（若片单当前处于已删状态）。
    existing_tombstone_hlc: Option<String>,
    /// 本批次中胜出的 `deleted` 字段操作 `(is_deleted, hlc_str)`。
    deleted_op: Option<(bool, String)>,
    winning_op_count: u64,
    winning_fields: Vec<(String, String, Value)>,
}

fn set_collection_field_value(
    entry: &mut PendingCollection,
    field: &str,
    hlc_str: &str,
    value: &Value,
) -> bool {
    match field {
        "name" => {
            if let Some(s) = value.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                entry.name = Some(s.to_string());
            }
            true
        }
        "description" => {
            entry.description = Some(value.as_str().unwrap_or_default().trim().to_string());
            true
        }
        "is_smart" => {
            entry.is_smart = Some(value.as_bool().unwrap_or(false));
            true
        }
        "smart_rules_json" => {
            entry.smart_rules_json = Some(value.as_str().map(str::to_string));
            true
        }
        "deleted" => {
            entry.deleted_op = Some((value.as_bool().unwrap_or(false), hlc_str.to_string()));
            true
        }
        _ => false,
    }
}

fn apply_collection_field(
    conn: &Connection,
    rows: &mut BTreeMap<String, PendingCollection>,
    entity: EntityKind,
    collection_uid: &str,
    field: &str,
    hlc_str: &str,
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
        let existing_tombstone_hlc = load_collection_tombstone_hlc_tx(conn, collection_uid)?;
        let mut pending = PendingCollection {
            entity: Some(entity),
            existing_tombstone_hlc,
            ..Default::default()
        };
        if let Some((name, description, is_smart, smart_rules_json)) = existing {
            pending.name = Some(name);
            pending.description = Some(description);
            pending.is_smart = Some(is_smart != 0);
            pending.smart_rules_json = Some(smart_rules_json);
        } else {
            // 合并此前未集齐 `name` 时暂存的片单字段（如先到达 description）。
            for (pf, phlc, pval) in load_pending_fields_for_entity_tx(conn, entity, collection_uid)?
            {
                let _ = set_collection_field_value(&mut pending, &pf, &phlc, &pval);
            }
        }
        rows.insert(collection_uid.to_string(), pending);
    }
    let Some(entry) = rows.get_mut(collection_uid) else {
        return Ok(false);
    };
    if entry.entity.is_none() {
        entry.entity = Some(entity);
    }
    if !set_collection_field_value(entry, field, hlc_str, value) {
        return Ok(false);
    }
    entry.winning_op_count += 1;
    entry
        .winning_fields
        .push((field.to_string(), hlc_str.to_string(), value.clone()));
    Ok(true)
}

fn materialize_collection(
    conn: &Connection,
    col_uid: &str,
    pending: &PendingCollection,
    now: i64,
) -> Result<MaterializeOutcome> {
    let entity = pending.entity.unwrap_or(EntityKind::Collection);

    if let Some((is_deleted, ref op_hlc)) = pending.deleted_op {
        if is_deleted {
            conn.execute("DELETE FROM collection WHERE uid = ?1", params![col_uid])
                .db()?;
            record_collection_tombstone_tx(conn, col_uid, op_hlc, now)?;
            clear_pending_for_collection_tx(conn, col_uid)?;
            return Ok(MaterializeOutcome::Applied {
                entity_changed: true,
            });
        }
        // `deleted == false`：只有当不存在墓碑，或显式恢复/创建的 HLC 严格晚于已持久化删除墓碑时才允许创建/恢复。
        if let Some(ref tomb_hlc) = pending.existing_tombstone_hlc {
            if op_hlc.as_str() <= tomb_hlc.as_str() {
                conn.execute("DELETE FROM collection WHERE uid = ?1", params![col_uid])
                    .db()?;
                clear_pending_for_collection_tx(conn, col_uid)?;
                return Ok(MaterializeOutcome::Ignored);
            }
            clear_collection_tombstone_if_older_tx(conn, col_uid, op_hlc)?;
        }
    } else if pending.existing_tombstone_hlc.is_some() {
        // 片单已存在生效删除墓碑，且本批次不含严格更新的显式 `deleted = false` 恢复/重建操作：
        // 绝不能因其他设备的离线重命名/修改描述而复活该片单。
        conn.execute("DELETE FROM collection WHERE uid = ?1", params![col_uid])
            .db()?;
        clear_pending_for_collection_tx(conn, col_uid)?;
        return Ok(MaterializeOutcome::Ignored);
    }

    let Some(name) = pending
        .name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    else {
        for (field, hlc, val) in &pending.winning_fields {
            upsert_pending_field_tx(
                conn,
                entity,
                col_uid,
                field,
                hlc,
                val,
                None,
                Some(col_uid),
                now,
            )?;
        }
        return Ok(MaterializeOutcome::PendingMatch);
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
    clear_pending_entity_tx(conn, entity, col_uid)?;
    Ok(MaterializeOutcome::Applied {
        entity_changed: true,
    })
}

#[derive(Debug, Default)]
struct PendingCollectionItem {
    present: Option<bool>,
    position: Option<i64>,
    added_at: Option<i64>,
    winning_op_count: u64,
    winning_fields: Vec<(String, String, Value)>,
}

fn set_collection_item_field_value(
    entry: &mut PendingCollectionItem,
    field: &str,
    value: &Value,
) -> bool {
    match field {
        "present" => {
            entry.present = Some(value.as_bool().unwrap_or(false));
            true
        }
        "position" => {
            entry.position = Some(value.as_i64().unwrap_or(0));
            true
        }
        "added_at" => {
            entry.added_at = Some(value.as_i64().unwrap_or(0));
            true
        }
        _ => false,
    }
}

fn apply_collection_item_field(
    conn: &Connection,
    rows: &mut BTreeMap<(EntityKind, String), PendingCollectionItem>,
    entity: EntityKind,
    entity_id: &str,
    field: &str,
    hlc_str: &str,
    value: &Value,
) -> Result<bool> {
    if !entity_id.contains('/') {
        return Ok(false);
    }
    let known = matches!(field, "present" | "position" | "added_at");
    if !known {
        return Ok(false);
    }
    let key = (entity, entity_id.to_string());
    if !rows.contains_key(&key) {
        let mut pending = PendingCollectionItem::default();
        for (pf, _, pval) in load_pending_fields_for_entity_tx(conn, entity, entity_id)? {
            let _ = set_collection_item_field_value(&mut pending, &pf, &pval);
        }
        rows.insert(key.clone(), pending);
    }
    let Some(entry) = rows.get_mut(&key) else {
        return Ok(false);
    };
    if !set_collection_item_field_value(entry, field, value) {
        return Ok(false);
    }
    entry.winning_op_count += 1;
    entry
        .winning_fields
        .push((field.to_string(), hlc_str.to_string(), value.clone()));
    Ok(true)
}

fn apply_collection_item_field_without_reload(
    rows: &mut BTreeMap<(EntityKind, String), PendingCollectionItem>,
    entity: EntityKind,
    entity_id: &str,
    field: &str,
    hlc_str: &str,
    value: &Value,
) -> bool {
    if !entity_id.contains('/') {
        return false;
    }
    let entry = rows.entry((entity, entity_id.to_string())).or_default();
    if !set_collection_item_field_value(entry, field, value) {
        return false;
    }
    entry.winning_op_count += 1;
    entry
        .winning_fields
        .push((field.to_string(), hlc_str.to_string(), value.clone()));
    true
}

fn materialize_collection_item(
    conn: &Connection,
    entity: EntityKind,
    entity_id: &str,
    pending: &PendingCollectionItem,
    now: i64,
) -> Result<MaterializeOutcome> {
    let Some((collection_uid, item_uid)) = entity_id.split_once('/') else {
        return Ok(MaterializeOutcome::Ignored);
    };
    // 片单已删除（存在墓碑）时，不物化也不滞留待匹配成员。
    if load_collection_tombstone_hlc_tx(conn, collection_uid)?.is_some() {
        clear_pending_entity_tx(conn, entity, entity_id)?;
        return Ok(MaterializeOutcome::Ignored);
    }

    let collection_row: Option<(i64, i64)> = conn
        .query_row(
            "SELECT id, is_smart FROM collection WHERE uid = ?1",
            params![collection_uid],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .db()?;
    if matches!(collection_row, Some((_, 1))) {
        clear_pending_entity_tx(conn, entity, entity_id)?;
        return Ok(MaterializeOutcome::Ignored);
    }
    let collection_id = collection_row.map(|(id, _)| id);
    let item_id = resolve_media_item_id_by_uid_tx(conn, item_uid)?;

    let (Some(collection_id), Some(item_id)) = (collection_id, item_id) else {
        // 目标媒体尚未入库时，若最新状态是 `present = false`（移出片单），只需清理旧的待匹配记录即可。
        if pending.present == Some(false) && item_id.is_none() {
            clear_pending_entity_tx(conn, entity, entity_id)?;
            return Ok(MaterializeOutcome::Applied {
                entity_changed: false,
            });
        }
        for (field, hlc, val) in &pending.winning_fields {
            upsert_pending_field_tx(
                conn,
                entity,
                entity_id,
                field,
                hlc,
                val,
                Some(item_uid),
                Some(collection_uid),
                now,
            )?;
        }
        return Ok(MaterializeOutcome::PendingMatch);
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
        clear_pending_entity_tx(conn, entity, entity_id)?;
        return Ok(MaterializeOutcome::Applied {
            entity_changed: true,
        });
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
        clear_pending_entity_tx(conn, entity, entity_id)?;
        return Ok(MaterializeOutcome::Applied {
            entity_changed: true,
        });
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
        clear_pending_entity_tx(conn, entity, entity_id)?;
        if affected > 0 {
            conn.execute(
                "UPDATE collection SET updated_at = ?1 WHERE id = ?2",
                params![now, collection_id],
            )
            .db()?;
            return Ok(MaterializeOutcome::Applied {
                entity_changed: true,
            });
        }
    }
    Ok(MaterializeOutcome::Ignored)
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
    winning_op_count: u64,
    winning_fields: Vec<(String, String, Value)>,
}

fn set_media_overlay_field_value(
    entry: &mut PendingMediaOverlay,
    field: &str,
    value: &Value,
) -> bool {
    match field {
        "title" => {
            if let Some(s) = value.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                entry.title = Some(s.to_string());
            }
            true
        }
        "original_title" => {
            entry.original_title = Some(
                value
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            );
            true
        }
        "year" => {
            entry.year = Some(value.as_i64().map(|v| v as i32));
            true
        }
        "overview" => {
            entry.overview = Some(value.as_str().map(str::to_string));
            true
        }
        "rating" => {
            entry.rating = Some(value.as_f64());
            true
        }
        "tmdb_id" => {
            entry.tmdb_id = Some(value.as_i64());
            true
        }
        "bangumi_id" => {
            entry.bangumi_id = Some(value.as_i64());
            true
        }
        "imdb_id" => {
            entry.imdb_id = Some(
                value
                    .as_str()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
            );
            true
        }
        "overlay_json" => {
            entry.overlay_json = Some(value.clone());
            true
        }
        _ => false,
    }
}

fn apply_media_overlay_field(
    conn: &Connection,
    rows: &mut BTreeMap<(EntityKind, String), PendingMediaOverlay>,
    entity: EntityKind,
    item_uid: &str,
    field: &str,
    hlc_str: &str,
    value: &Value,
) -> Result<bool> {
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
        return Ok(false);
    }
    let key = (entity, item_uid.to_string());
    if !rows.contains_key(&key) {
        let mut pending = PendingMediaOverlay::default();
        for (pf, _, pval) in load_pending_fields_for_entity_tx(conn, entity, item_uid)? {
            let _ = set_media_overlay_field_value(&mut pending, &pf, &pval);
        }
        rows.insert(key.clone(), pending);
    }
    let Some(entry) = rows.get_mut(&key) else {
        return Ok(false);
    };
    if !set_media_overlay_field_value(entry, field, value) {
        return Ok(false);
    }
    entry.winning_op_count += 1;
    entry
        .winning_fields
        .push((field.to_string(), hlc_str.to_string(), value.clone()));
    Ok(true)
}

fn apply_media_overlay_field_without_reload(
    rows: &mut BTreeMap<(EntityKind, String), PendingMediaOverlay>,
    entity: EntityKind,
    item_uid: &str,
    field: &str,
    hlc_str: &str,
    value: &Value,
) -> bool {
    let entry = rows.entry((entity, item_uid.to_string())).or_default();
    if !set_media_overlay_field_value(entry, field, value) {
        return false;
    }
    entry.winning_op_count += 1;
    entry
        .winning_fields
        .push((field.to_string(), hlc_str.to_string(), value.clone()));
    true
}

fn materialize_media_overlay(
    conn: &Connection,
    entity: EntityKind,
    item_uid: &str,
    pending: &PendingMediaOverlay,
    now: i64,
) -> Result<MaterializeOutcome> {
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
    let Some(resolved_id) = resolve_media_item_id_by_uid_tx(conn, item_uid)? else {
        for (field, hlc, val) in &pending.winning_fields {
            upsert_pending_field_tx(
                conn,
                entity,
                item_uid,
                field,
                hlc,
                val,
                Some(item_uid),
                None,
                now,
            )?;
        }
        return Ok(MaterializeOutcome::PendingMatch);
    };

    let existing: Option<ExistingMediaOverlayRow> = conn
        .query_row(
            "SELECT id, title, original_title, year, overview, rating,
                    tmdb_id, imdb_id, bangumi_id, overlay_json
             FROM media_item WHERE id = ?1",
            params![resolved_id],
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
        return Ok(MaterializeOutcome::PendingMatch);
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

    clear_pending_entity_tx(conn, entity, item_uid)?;
    Ok(MaterializeOutcome::Applied {
        entity_changed: true,
    })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::ManualMetadataOverride;
    use fira_scanner::{filename::parse_video_filename, ScannedVideo};
    use fira_types::{SourceConfig, SourceKind};
    use fira_vfs::VfsPath;
    use serde_json::json;

    fn temp_db(label: &str) -> std::path::PathBuf {
        let path = std::env::temp_dir().join(format!(
            "fira_sync_store_{label}_{}_{}.sqlite",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    async fn seed_movie_with_nfo(
        lib: &Library,
        filename: &str,
        tmdb_id: Option<i64>,
    ) -> fira_types::MediaItemId {
        let sources = lib.list_sources().await.unwrap();
        let src_id = if let Some(existing) = sources.first().and_then(|s| s.config.id) {
            existing
        } else {
            lib.add_source(SourceConfig {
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
            .unwrap()
        };
        let nfo = tmdb_id.map(|tid| fira_scanner::ParsedNfo {
            tmdb_id: Some(tid),
            ..Default::default()
        });
        let video = ScannedVideo {
            path: VfsPath::parse(filename).unwrap(),
            size: 1024,
            mtime_ms: 1000,
            parsed: parse_video_filename(filename, None),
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
        };
        lib.ingest_scanned_videos(src_id, vec![video])
            .await
            .unwrap();
        let all = lib.list_media(None, 20, 0).await.unwrap();
        all[0].id
    }

    #[tokio::test]
    async fn sync_before_scan_persists_pending_and_replays_after_scan_and_restart() {
        let path_a = temp_db("pending_a");
        let path_b = temp_db("pending_b");
        let lib_a = Library::open(&path_a).unwrap();
        let lib_b = Library::open(&path_b).unwrap();

        let movie_a = seed_movie_with_nfo(&lib_a, "Dune (2021).mkv", Some(438631)).await;
        lib_a.set_favorite(movie_a, true).await.unwrap();
        let col_a = lib_a
            .create_collection("Sci-Fi Vault".into(), "Best".into(), false, None)
            .await
            .unwrap();
        lib_a.add_to_collection(col_a, movie_a).await.unwrap();
        lib_a
            .set_manual_metadata_override(
                movie_a,
                ManualMetadataOverride {
                    title: Some("沙丘 2021 收藏版".into()),
                    overview: Some("手动同步简介".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();

        let ops = lib_a.list_pending_sync_ops(100).await.unwrap();
        assert!(!ops.is_empty());

        // B 尚未扫库，先应用远端同步操作：片单本身生效，收藏/片单成员/手动标题暂存待匹配
        let summary = lib_b
            .apply_remote_sync_ops("test-nas".into(), ops.clone())
            .await
            .unwrap();
        assert_eq!(summary.received, ops.len() as u64);
        assert_eq!(summary.favorites, 0);
        assert_eq!(summary.metadata_overrides, 0);
        // 1 favorite + 3 collection_item fields + 3 media_overlay fields (title, overview, overlay_json) = 7 pending
        assert_eq!(summary.pending_match, 7);
        assert_eq!(summary.applied + summary.pending_match, summary.received);
        assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);

        // 模拟应用重启：关闭再重新打开 B 的 SQLite
        drop(lib_b);
        let lib_b = Library::open(&path_b).unwrap();
        assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);

        // 显式重放一次（仍在扫库前）：应幂等保留 7 条待匹配
        let pre_replay = lib_b.replay_pending_sync_ops().await.unwrap();
        assert_eq!(pre_replay.applied, 0);
        assert_eq!(pre_replay.pending_match, 7);

        // B 执行扫库：upsert 自动触发幂等回放
        let movie_b = seed_movie_with_nfo(&lib_b, "Dune (2021).mkv", Some(438631)).await;
        assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);

        let detail_b = lib_b.get_media_detail(movie_b).await.unwrap();
        assert!(detail_b.summary.is_favorite);
        assert_eq!(detail_b.summary.title, "沙丘 2021 收藏版");
        assert_eq!(detail_b.summary.overview.as_deref(), Some("手动同步简介"));

        let cols_b = lib_b.list_collections().await.unwrap();
        assert_eq!(cols_b.len(), 1);
        assert_eq!(cols_b[0].name, "Sci-Fi Vault");
        assert_eq!(cols_b[0].item_count, 1);

        let hits = lib_b.search_media("沙丘", 10).await.unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].id, movie_b);

        // 再次显式回放：幂等无副作用
        let post_replay = lib_b.replay_pending_sync_ops().await.unwrap();
        assert_eq!(post_replay.received, 0);
        assert_eq!(post_replay.applied, 0);
        assert_eq!(post_replay.pending_match, 0);

        drop(lib_a);
        drop(lib_b);
        let _ = std::fs::remove_file(&path_a);
        let _ = std::fs::remove_file(&path_b);
    }

    #[tokio::test]
    async fn offline_rename_never_resurrects_deleted_collection_and_newer_restore_works() {
        let path_b = temp_db("tombstone_b");
        let lib_b = Library::open(&path_b).unwrap();

        let col_uid = "col-offline-conflict-1";
        let create_ops = vec![
            SyncOp {
                hlc: Hlc {
                    wall_ms: 1_000,
                    counter: 0,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "name".into(),
                value: Some(json!("Initial")),
            },
            SyncOp {
                hlc: Hlc {
                    wall_ms: 1_000,
                    counter: 1,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "deleted".into(),
                value: Some(json!(false)),
            },
        ];
        lib_b
            .apply_remote_sync_ops("ch".into(), create_ops)
            .await
            .unwrap();
        assert_eq!(lib_b.list_collections().await.unwrap().len(), 1);

        // B 在 t=2030 删除该片单
        let del_op = vec![SyncOp {
            hlc: Hlc {
                wall_ms: 2_030,
                counter: 0,
                device: "dev-b".into(),
            },
            entity: EntityKind::Collection,
            entity_id: col_uid.into(),
            field: "deleted".into(),
            value: Some(json!(true)),
        }];
        lib_b
            .apply_remote_sync_ops("ch".into(), del_op)
            .await
            .unwrap();
        assert!(lib_b.list_collections().await.unwrap().is_empty());

        // A 在 t=2000 离线重命名（含旧版客户端附带的 deleted=false@2000）到达 B：绝不能复活
        let older_rename = vec![
            SyncOp {
                hlc: Hlc {
                    wall_ms: 2_000,
                    counter: 0,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "name".into(),
                value: Some(json!("Renamed Offline")),
            },
            SyncOp {
                hlc: Hlc {
                    wall_ms: 2_000,
                    counter: 1,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "deleted".into(),
                value: Some(json!(false)),
            },
        ];
        lib_b
            .apply_remote_sync_ops("ch".into(), older_rename)
            .await
            .unwrap();
        assert!(
            lib_b.list_collections().await.unwrap().is_empty(),
            "older rename must not resurrect tombstoned collection"
        );

        // 即使另一设备在 t=2050 仅发来 name 字段（无显式 deleted=false），同样绝不复活
        let rename_only = vec![SyncOp {
            hlc: Hlc {
                wall_ms: 2_050,
                counter: 0,
                device: "dev-a".into(),
            },
            entity: EntityKind::Collection,
            entity_id: col_uid.into(),
            field: "name".into(),
            value: Some(json!("Late Rename Without Restore")),
        }];
        lib_b
            .apply_remote_sync_ops("ch".into(), rename_only)
            .await
            .unwrap();
        assert!(
            lib_b.list_collections().await.unwrap().is_empty(),
            "rename without explicit newer restore must not resurrect deleted collection"
        );

        // 只有严格更新的显式恢复（deleted=false @ t=3000 > t=2030）才允许重建
        let explicit_restore = vec![
            SyncOp {
                hlc: Hlc {
                    wall_ms: 3_000,
                    counter: 0,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "name".into(),
                value: Some(json!("Explicitly Restored")),
            },
            SyncOp {
                hlc: Hlc {
                    wall_ms: 3_000,
                    counter: 1,
                    device: "dev-a".into(),
                },
                entity: EntityKind::Collection,
                entity_id: col_uid.into(),
                field: "deleted".into(),
                value: Some(json!(false)),
            },
        ];
        lib_b
            .apply_remote_sync_ops("ch".into(), explicit_restore)
            .await
            .unwrap();
        let cols = lib_b.list_collections().await.unwrap();
        assert_eq!(cols.len(), 1);
        assert_eq!(cols[0].name, "Explicitly Restored");

        drop(lib_b);
        let _ = std::fs::remove_file(&path_b);
    }

    #[test]
    fn local_only_settings_exclude_device_local_profile_network_offline_and_lan_sync() {
        for key in [
            "profile.active_id",
            "network.metered",
            "network.manual_away",
            "offline.quota_mb",
            "offline.wifi_only",
            "offline.auto_clean_watched",
            "lan_sync.enabled",
            "lan_sync.port",
            "sync.device_id",
            "__fira_cmd__:scan:cancel",
            "__fira_query__:source:diagnose:{}",
        ] {
            assert!(
                is_local_only_setting(key),
                "device-local setting `{key}` must never sync across devices"
            );
        }
        assert!(!is_local_only_setting("player.default_subtitle_lang"));
        assert!(!is_local_only_setting("ui.theme_mode"));
    }
}
