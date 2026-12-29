// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 离线缓存任务持久化存储（复用自 Lekis offline.rs）。

use crate::db::DbResultExt;
use crate::Library;
use fira_types::{now_ms, FiraError, MediaItemId, Result};
use rusqlite::{params, OptionalExtension};

/// 离线任务状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OfflineStatus {
    /// 排队等待中。
    Queued,
    /// 正在下载。
    Downloading,
    /// 已暂停（保留 `.part` 断点文件以便恢复）。
    Paused,
    /// 已下载完成，可离线播放。
    Completed,
    /// 下载失败。
    Failed,
    /// 已手动取消。
    Cancelled,
}

impl OfflineStatus {
    /// 转为数据库与 DTO 字符串。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Queued => "queued",
            Self::Downloading => "downloading",
            Self::Paused => "paused",
            Self::Completed => "completed",
            Self::Failed => "failed",
            Self::Cancelled => "cancelled",
        }
    }

    /// 从字符串解析状态。
    pub fn parse(raw: &str) -> Self {
        match raw {
            "queued" => Self::Queued,
            "downloading" => Self::Downloading,
            "paused" => Self::Paused,
            "completed" => Self::Completed,
            "cancelled" => Self::Cancelled,
            _ => Self::Failed,
        }
    }
}

/// 单条离线缓存记录。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OfflineDownloadRecord {
    /// 关联的媒体条目 ID。
    pub item_id: MediaItemId,
    /// 稳定媒体 UID。
    pub item_uid: String,
    /// 标题。
    pub title: String,
    /// 副标题（年份或分集信息）。
    pub subtitle: Option<String>,
    /// 容器扩展名。
    pub container: String,
    /// 海报路径。
    pub poster_path: Option<String>,
    /// 本地离线文件绝对路径。
    pub local_path: String,
    /// 当前状态。
    pub status: OfflineStatus,
    /// 已写入字节数。
    pub bytes_done: u64,
    /// 预计总字节数（未知为 0）。
    pub bytes_total: u64,
    /// 失败原因（若有）。
    pub error: Option<String>,
    /// 最近更新时间（Unix 毫秒）。
    pub updated_at: i64,
    /// 关联的具体文件版本 ID（`media_file.id`）。
    pub file_id: Option<i64>,
    /// 持久化源文件版本指纹（JSON：`file_id`/`etag`/`size_bytes`/`mtime_ms`/断点边界哈希）。
    pub source_fingerprint: Option<String>,
    /// 当前为配额预留的字节数（排队/下载中为预计或已写最大值，暂停为实际局部字节，完成/失败/取消为 0）。
    pub reserved_bytes: u64,
}

fn map_offline_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<OfflineDownloadRecord> {
    let status_raw: String = r.get(7)?;
    Ok(OfflineDownloadRecord {
        item_id: MediaItemId(r.get(0)?),
        item_uid: r.get(1)?,
        title: r.get(2)?,
        subtitle: r.get(3)?,
        container: r.get(4)?,
        poster_path: r.get(5)?,
        local_path: r.get(6)?,
        status: OfflineStatus::parse(&status_raw),
        bytes_done: r.get::<_, i64>(8)?.max(0) as u64,
        bytes_total: r.get::<_, i64>(9)?.max(0) as u64,
        error: r.get(10)?,
        updated_at: r.get(11)?,
        file_id: r.get(12)?,
        source_fingerprint: r.get(13)?,
        reserved_bytes: r.get::<_, i64>(14)?.max(0) as u64,
    })
}

const OFFLINE_SELECT_COLS: &str = "item_id, item_uid, title, subtitle, container, poster_path,
    local_path, status, bytes_done, bytes_total, error, updated_at,
    file_id, source_fingerprint, reserved_bytes";

const COMMITTED_BYTES_EXPR: &str = "COALESCE(SUM(
    CASE status
        WHEN 'completed' THEN bytes_done
        WHEN 'queued' THEN CASE WHEN reserved_bytes > bytes_done THEN reserved_bytes ELSE bytes_done END
        WHEN 'downloading' THEN CASE WHEN reserved_bytes > bytes_done THEN reserved_bytes ELSE bytes_done END
        WHEN 'paused' THEN bytes_done
        ELSE 0
    END
), 0)";

pub(crate) fn load_offline_download_in_db(
    conn: &rusqlite::Connection,
    item_id: MediaItemId,
) -> Result<Option<OfflineDownloadRecord>> {
    let sql = const_offline_by_item_sql();
    let mut stmt = conn.prepare_cached(sql).db()?;
    stmt.query_row(params![item_id.0], map_offline_row)
        .optional()
        .db()
}

fn const_offline_by_item_sql() -> &'static str {
    "SELECT item_id, item_uid, title, subtitle, container, poster_path,
            local_path, status, bytes_done, bytes_total, error, updated_at,
            file_id, source_fingerprint, reserved_bytes
     FROM offline_download
     WHERE item_id = ?1"
}

impl Library {
    /// 列出全部离线缓存记录（按最近更新倒序）。
    pub async fn list_offline_downloads(&self) -> Result<Vec<OfflineDownloadRecord>> {
        self.read(|conn| {
            let sql = format!(
                "SELECT {OFFLINE_SELECT_COLS} FROM offline_download ORDER BY updated_at DESC"
            );
            let mut stmt = conn.prepare_cached(&sql).db()?;
            let rows = stmt.query_map([], map_offline_row).db()?;
            let mut out = Vec::new();
            for r in rows {
                out.push(r.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 查询单条离线缓存记录。
    pub async fn get_offline_download(
        &self,
        item_id: MediaItemId,
    ) -> Result<Option<OfflineDownloadRecord>> {
        self.read(move |conn| load_offline_download_in_db(conn, item_id))
            .await
    }

    /// 新建或覆盖离线缓存记录。
    pub async fn upsert_offline_download(&self, rec: OfflineDownloadRecord) -> Result<()> {
        self.write(move |conn| {
            conn.execute(
                "INSERT INTO offline_download(
                    item_id, item_uid, title, subtitle, container, poster_path,
                    local_path, status, bytes_done, bytes_total, error, updated_at,
                    file_id, source_fingerprint, reserved_bytes
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
                 ON CONFLICT(item_id) DO UPDATE SET
                    item_uid = excluded.item_uid,
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    container = excluded.container,
                    poster_path = excluded.poster_path,
                    local_path = excluded.local_path,
                    status = excluded.status,
                    bytes_done = excluded.bytes_done,
                    bytes_total = excluded.bytes_total,
                    error = excluded.error,
                    updated_at = excluded.updated_at,
                    file_id = excluded.file_id,
                    source_fingerprint = excluded.source_fingerprint,
                    reserved_bytes = excluded.reserved_bytes",
                params![
                    rec.item_id.0,
                    rec.item_uid,
                    rec.title,
                    rec.subtitle,
                    rec.container,
                    rec.poster_path,
                    rec.local_path,
                    rec.status.as_str(),
                    rec.bytes_done as i64,
                    rec.bytes_total as i64,
                    rec.error,
                    rec.updated_at,
                    rec.file_id,
                    rec.source_fingerprint,
                    rec.reserved_bytes as i64,
                ],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 在单个 SQLite 事务中原子地检查配额并预留字节数、写入或更新离线任务记录。
    ///
    /// 配额核算排除 `rec.item_id` 自身，确保暂停恢复或失败重试不会重复扣费：
    /// - `completed`: 计入 `bytes_done`
    /// - `queued` / `downloading`: 计入 `MAX(reserved_bytes, bytes_done)`
    /// - `paused`: 计入实际局部字节 `bytes_done`
    /// - `failed` / `cancelled`: 0（已释放预留）
    pub async fn reserve_and_upsert_offline_download(
        &self,
        mut rec: OfflineDownloadRecord,
        quota_bytes: u64,
    ) -> Result<OfflineDownloadRecord> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let other_committed: i64 = tx
                .query_row(
                    &format!(
                        "SELECT {COMMITTED_BYTES_EXPR} FROM offline_download WHERE item_id != ?1"
                    ),
                    params![rec.item_id.0],
                    |r| r.get(0),
                )
                .db()?;
            let other_committed = other_committed.max(0) as u64;
            let requested = match rec.status {
                OfflineStatus::Queued | OfflineStatus::Downloading => {
                    rec.reserved_bytes.max(rec.bytes_total).max(rec.bytes_done)
                }
                OfflineStatus::Paused => rec.bytes_done,
                OfflineStatus::Completed => rec.bytes_done,
                OfflineStatus::Failed | OfflineStatus::Cancelled => 0,
            };
            if quota_bytes > 0 && other_committed.saturating_add(requested) > quota_bytes {
                return Err(FiraError::invalid(format!(
                    "offline_quota_exceeded: offline cache quota exceeded \
                     (committed={other_committed}, requested={requested}, quota={quota_bytes}); \
                     raise quota or remove old downloads"
                )));
            }
            rec.reserved_bytes = match rec.status {
                OfflineStatus::Queued | OfflineStatus::Downloading => requested,
                OfflineStatus::Paused => rec.bytes_done,
                OfflineStatus::Completed | OfflineStatus::Failed | OfflineStatus::Cancelled => 0,
            };
            tx.execute(
                "INSERT INTO offline_download(
                    item_id, item_uid, title, subtitle, container, poster_path,
                    local_path, status, bytes_done, bytes_total, error, updated_at,
                    file_id, source_fingerprint, reserved_bytes
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15)
                 ON CONFLICT(item_id) DO UPDATE SET
                    item_uid = excluded.item_uid,
                    title = excluded.title,
                    subtitle = excluded.subtitle,
                    container = excluded.container,
                    poster_path = excluded.poster_path,
                    local_path = excluded.local_path,
                    status = excluded.status,
                    bytes_done = excluded.bytes_done,
                    bytes_total = excluded.bytes_total,
                    error = excluded.error,
                    updated_at = excluded.updated_at,
                    file_id = excluded.file_id,
                    source_fingerprint = excluded.source_fingerprint,
                    reserved_bytes = excluded.reserved_bytes",
                params![
                    rec.item_id.0,
                    rec.item_uid,
                    rec.title,
                    rec.subtitle,
                    rec.container,
                    rec.poster_path,
                    rec.local_path,
                    rec.status.as_str(),
                    rec.bytes_done as i64,
                    rec.bytes_total as i64,
                    rec.error,
                    rec.updated_at,
                    rec.file_id,
                    rec.source_fingerprint,
                    rec.reserved_bytes as i64,
                ],
            )
            .db()?;
            tx.commit().db()?;
            Ok(rec)
        })
        .await
    }

    /// 在单个 SQLite 事务中校验未知长度或增长中任务的配额，并原子更新预留字节数。
    pub async fn check_and_reserve_offline_bytes(
        &self,
        item_id: MediaItemId,
        bytes_done: u64,
        bytes_total: u64,
        quota_bytes: u64,
    ) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let other_committed: i64 = tx
                .query_row(
                    &format!(
                        "SELECT {COMMITTED_BYTES_EXPR} FROM offline_download WHERE item_id != ?1"
                    ),
                    params![item_id.0],
                    |r| r.get(0),
                )
                .db()?;
            let other_committed = other_committed.max(0) as u64;
            let needed = bytes_total.max(bytes_done);
            if quota_bytes > 0 && other_committed.saturating_add(needed) > quota_bytes {
                return Err(FiraError::invalid(format!(
                    "offline_quota_exceeded: offline cache quota exceeded while downloading \
                     (committed={other_committed}, needed={needed}, quota={quota_bytes}); \
                     raise quota or remove old downloads"
                )));
            }
            tx.execute(
                "UPDATE offline_download
                 SET bytes_done = ?1,
                     bytes_total = ?2,
                     reserved_bytes = CASE WHEN reserved_bytes > ?3 THEN reserved_bytes ELSE ?3 END,
                     updated_at = ?4
                 WHERE item_id = ?5 AND status IN ('queued', 'downloading')",
                params![
                    bytes_done as i64,
                    bytes_total as i64,
                    needed as i64,
                    now,
                    item_id.0,
                ],
            )
            .db()?;
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 更新持久化源文件版本指纹。
    pub async fn update_offline_source_fingerprint(
        &self,
        item_id: MediaItemId,
        source_fingerprint: Option<String>,
    ) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            conn.execute(
                "UPDATE offline_download
                 SET source_fingerprint = ?1, updated_at = ?2
                 WHERE item_id = ?3",
                params![source_fingerprint, now, item_id.0],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 更新下载进度与状态，并按状态同步维护 `reserved_bytes`（取消/失败/完成释放预留，暂停保留实际局部字节）。
    pub async fn update_offline_progress(
        &self,
        item_id: MediaItemId,
        status: OfflineStatus,
        bytes_done: u64,
        bytes_total: u64,
        error: Option<String>,
    ) -> Result<()> {
        let now = now_ms();
        self.write(move |conn| {
            match status {
                OfflineStatus::Queued | OfflineStatus::Downloading => {
                    let needed = bytes_total.max(bytes_done) as i64;
                    conn.execute(
                        "UPDATE offline_download
                         SET status = ?1,
                             bytes_done = ?2,
                             bytes_total = ?3,
                             error = ?4,
                             reserved_bytes = CASE WHEN reserved_bytes > ?5 THEN reserved_bytes ELSE ?5 END,
                             updated_at = ?6
                         WHERE item_id = ?7",
                        params![
                            status.as_str(),
                            bytes_done as i64,
                            bytes_total as i64,
                            error,
                            needed,
                            now,
                            item_id.0,
                        ],
                    )
                    .db()?;
                }
                OfflineStatus::Paused => {
                    conn.execute(
                        "UPDATE offline_download
                         SET status = ?1,
                             bytes_done = ?2,
                             bytes_total = ?3,
                             error = ?4,
                             reserved_bytes = ?2,
                             updated_at = ?5
                         WHERE item_id = ?6",
                        params![
                            status.as_str(),
                            bytes_done as i64,
                            bytes_total as i64,
                            error,
                            now,
                            item_id.0,
                        ],
                    )
                    .db()?;
                }
                OfflineStatus::Completed | OfflineStatus::Failed | OfflineStatus::Cancelled => {
                    conn.execute(
                        "UPDATE offline_download
                         SET status = ?1,
                             bytes_done = ?2,
                             bytes_total = ?3,
                             error = ?4,
                             reserved_bytes = 0,
                             updated_at = ?5
                         WHERE item_id = ?6",
                        params![
                            status.as_str(),
                            bytes_done as i64,
                            bytes_total as i64,
                            error,
                            now,
                            item_id.0,
                        ],
                    )
                    .db()?;
                }
            }
            Ok(())
        })
        .await
    }

    /// 删除离线缓存记录，返回对应的本地文件路径以便清理磁盘。
    pub async fn delete_offline_download(&self, item_id: MediaItemId) -> Result<Option<String>> {
        self.write(move |conn| {
            let path: Option<String> = conn
                .query_row(
                    "SELECT local_path FROM offline_download WHERE item_id = ?1",
                    params![item_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            conn.execute(
                "DELETE FROM offline_download WHERE item_id = ?1",
                params![item_id.0],
            )
            .db()?;
            Ok(path)
        })
        .await
    }

    /// 统计当前已完成离线缓存占用的总字节数。
    pub async fn offline_total_bytes(&self) -> Result<u64> {
        self.read(|conn| {
            let total: i64 = conn
                .query_row(
                    "SELECT COALESCE(SUM(bytes_done), 0) FROM offline_download WHERE status = 'completed'",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            Ok(total.max(0) as u64)
        })
        .await
    }

    /// 统计当前排队/下载中预留字节数 + 已暂停任务实际局部字节数。
    pub async fn offline_reserved_bytes(&self) -> Result<u64> {
        self.read(|conn| {
            let total: i64 = conn
                .query_row(
                    "SELECT COALESCE(SUM(
                        CASE status
                            WHEN 'queued' THEN CASE WHEN reserved_bytes > bytes_done THEN reserved_bytes ELSE bytes_done END
                            WHEN 'downloading' THEN CASE WHEN reserved_bytes > bytes_done THEN reserved_bytes ELSE bytes_done END
                            WHEN 'paused' THEN bytes_done
                            ELSE 0
                        END
                    ), 0) FROM offline_download",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            Ok(total.max(0) as u64)
        })
        .await
    }
}
