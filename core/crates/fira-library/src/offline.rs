// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 离线缓存任务持久化存储（复用自 Lekis offline.rs）。

use crate::db::DbResultExt;
use crate::Library;
use fira_types::{now_ms, MediaItemId, Result};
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
    })
}

impl Library {
    /// 列出全部离线缓存记录（按最近更新倒序）。
    pub async fn list_offline_downloads(&self) -> Result<Vec<OfflineDownloadRecord>> {
        self.read(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT item_id, item_uid, title, subtitle, container, poster_path,
                            local_path, status, bytes_done, bytes_total, error, updated_at
                     FROM offline_download
                     ORDER BY updated_at DESC",
                )
                .db()?;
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
        self.read(move |conn| {
            conn.query_row(
                "SELECT item_id, item_uid, title, subtitle, container, poster_path,
                        local_path, status, bytes_done, bytes_total, error, updated_at
                 FROM offline_download
                 WHERE item_id = ?1",
                params![item_id.0],
                map_offline_row,
            )
            .optional()
            .db()
        })
        .await
    }

    /// 新建或覆盖离线缓存记录。
    pub async fn upsert_offline_download(&self, rec: OfflineDownloadRecord) -> Result<()> {
        self.write(move |conn| {
            conn.execute(
                "INSERT INTO offline_download(
                    item_id, item_uid, title, subtitle, container, poster_path,
                    local_path, status, bytes_done, bytes_total, error, updated_at
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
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
                    updated_at = excluded.updated_at",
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
                ],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 更新下载进度与状态。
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
            conn.execute(
                "UPDATE offline_download
                 SET status = ?1, bytes_done = ?2, bytes_total = ?3, error = ?4, updated_at = ?5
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
}
