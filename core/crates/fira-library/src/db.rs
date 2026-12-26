// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! SQLite WAL 连接池：单写线程 + 2 只读连接（针对桌面低内存与 Android 闪存零卡顿调优）。

use crate::migrations;
use crate::normalize::norm_key;
use fira_types::{ErrorCode, FiraError, Result};
use rusqlite::functions::FunctionFlags;
use rusqlite::{Connection, OpenFlags};
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};

const READER_COUNT: usize = 2;
const WRITER_CACHE_SIZE_KIB: i64 = -8000;
const READER_CACHE_SIZE_KIB: i64 = -4000;
/// Windows 上禁用 SQLite `mmap_size`，避免多连接各自映射一份数据库虚拟地址视图，交由 OS 页缓存统一管理。
#[cfg(target_os = "windows")]
const MMAP_SIZE_BYTES: i64 = 0;
#[cfg(not(target_os = "windows"))]
const MMAP_SIZE_BYTES: i64 = 16_777_216;
type WriteJob = Box<dyn FnOnce(&mut Connection) + Send>;

/// 将 `rusqlite::Error` 映射为 [`FiraError`]。
pub trait DbResultExt<T> {
    /// 错误转换。
    fn db(self) -> Result<T>;
}

impl<T> DbResultExt<T> for rusqlite::Result<T> {
    fn db(self) -> Result<T> {
        self.map_err(|e| match e {
            rusqlite::Error::QueryReturnedNoRows => FiraError::not_found("row not found"),
            other => FiraError::new(ErrorCode::Database, other.to_string()),
        })
    }
}

/// 影视资料库句柄。可廉价克隆并在异步任务间共享。
#[derive(Clone)]
pub struct Library {
    inner: Arc<Inner>,
}

struct Inner {
    writer: mpsc::Sender<WriteJob>,
    readers: Vec<Mutex<Connection>>,
    next_reader: AtomicUsize,
}

fn configure(conn: &Connection) -> Result<()> {
    let sql = format!(
        "PRAGMA journal_mode = WAL;
         PRAGMA synchronous = NORMAL;
         PRAGMA foreign_keys = ON;
         PRAGMA busy_timeout = 5000;
         PRAGMA temp_store = MEMORY;
         PRAGMA wal_autocheckpoint = 2000;
         PRAGMA journal_size_limit = 33554432;
         PRAGMA cache_size = {WRITER_CACHE_SIZE_KIB};
         PRAGMA mmap_size = {MMAP_SIZE_BYTES};"
    );
    conn.execute_batch(&sql).db()?;
    register_functions(conn)
}

fn register_functions(conn: &Connection) -> Result<()> {
    conn.create_scalar_function(
        "fira_norm",
        1,
        FunctionFlags::SQLITE_UTF8 | FunctionFlags::SQLITE_DETERMINISTIC,
        |ctx| {
            let value: Option<String> = ctx.get(0)?;
            Ok(value.map(|s| norm_key(&s)).unwrap_or_default())
        },
    )
    .db()
}

impl Library {
    /// 打开或新建数据库并执行迁移。
    pub fn open(path: &Path) -> Result<Self> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let mut writer = Connection::open(path).db()?;
        configure(&writer)?;
        let migrated = migrations::run(&mut writer)?;
        if migrated {
            writer.execute_batch("PRAGMA optimize;").db()?;
        }
        // 启动自愈：自动清理旧版本删源或异常中断遗留的悬空文件、孤立影视条目与 FTS5 幽灵索引。
        match crate::purge_orphan_media_conn(&mut writer) {
            Ok(report) if report.has_changes() => {
                tracing::info!(
                    target: "fira_library::maintenance",
                    removed_items = report.removed_item_ids.len(),
                    removed_dangling_files = report.removed_dangling_files,
                    removed_dangling_links = report.removed_dangling_links,
                    removed_dangling_fts = report.removed_dangling_fts,
                    refreshed_items = report.refreshed_items,
                    "startup orphan media purge completed"
                );
            }
            Ok(_) => {}
            Err(err) => {
                tracing::warn!(
                    target: "fira_library::maintenance",
                    error = %err,
                    "startup orphan media purge failed"
                );
            }
        }

        let readers = (0..READER_COUNT)
            .map(|_| {
                let conn = Connection::open_with_flags(
                    path,
                    OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
                )
                .db()?;
                let reader_sql = format!(
                    "PRAGMA foreign_keys = ON;
                     PRAGMA busy_timeout = 5000;
                     PRAGMA query_only = ON;
                     PRAGMA temp_store = MEMORY;
                     PRAGMA cache_size = {READER_CACHE_SIZE_KIB};
                     PRAGMA mmap_size = {MMAP_SIZE_BYTES};"
                );
                conn.execute_batch(&reader_sql).db()?;
                register_functions(&conn)?;
                Ok(Mutex::new(conn))
            })
            .collect::<Result<Vec<_>>>()?;

        let (tx, rx) = mpsc::channel::<WriteJob>();
        std::thread::Builder::new()
            .name("fira-db-writer".into())
            .spawn(move || {
                let mut conn = writer;
                for job in rx {
                    job(&mut conn);
                }
            })?;

        Ok(Self {
            inner: Arc::new(Inner {
                writer: tx,
                readers,
                next_reader: AtomicUsize::new(0),
            }),
        })
    }

    /// 在专用写线程执行事务或写入操作。
    pub async fn write<F, R>(&self, f: F) -> Result<R>
    where
        F: FnOnce(&mut Connection) -> Result<R> + Send + 'static,
        R: Send + 'static,
    {
        let (tx, rx) = tokio::sync::oneshot::channel();
        let job: WriteJob = Box::new(move |conn| {
            let _ = tx.send(f(conn));
        });
        self.inner
            .writer
            .send(job)
            .map_err(|_| FiraError::new(ErrorCode::Database, "database writer stopped"))?;
        rx.await
            .map_err(|_| FiraError::new(ErrorCode::Database, "database writer dropped job"))?
    }

    /// 在只读连接池执行查询操作。
    pub async fn read<F, R>(&self, f: F) -> Result<R>
    where
        F: FnOnce(&Connection) -> Result<R> + Send + 'static,
        R: Send + 'static,
    {
        let inner = self.inner.clone();
        tokio::task::spawn_blocking(move || {
            let idx = inner.next_reader.fetch_add(1, Ordering::Relaxed) % inner.readers.len();
            let guard = inner.readers[idx]
                .lock()
                .map_err(|_| FiraError::internal("db reader mutex poisoned"))?;
            f(&guard)
        })
        .await
        .map_err(|e| FiraError::internal(format!("db read join error: {e}")))?
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn sqlite_writer_and_readers_enable_wal_memory_temp_store_and_sized_cache() {
        let db = std::env::temp_dir().join(format!(
            "fira_db_pragmas_{}_{}.sqlite",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_file(&db);
        let lib = Library::open(&db).expect("open db");
        assert_eq!(READER_COUNT, 2);
        assert_eq!(lib.inner.readers.len(), READER_COUNT);

        let (w_mode, w_sync, w_temp, w_cache, w_busy, w_mmap): (String, i64, i64, i64, i64, i64) =
            lib.write(|conn| {
                let mode: String = conn
                    .query_row("PRAGMA journal_mode;", [], |r| r.get(0))
                    .db()?;
                let sync: i64 = conn
                    .query_row("PRAGMA synchronous;", [], |r| r.get(0))
                    .db()?;
                let temp: i64 = conn
                    .query_row("PRAGMA temp_store;", [], |r| r.get(0))
                    .db()?;
                let cache: i64 = conn
                    .query_row("PRAGMA cache_size;", [], |r| r.get(0))
                    .db()?;
                let busy: i64 = conn
                    .query_row("PRAGMA busy_timeout;", [], |r| r.get(0))
                    .db()?;
                let mmap: i64 = conn.query_row("PRAGMA mmap_size;", [], |r| r.get(0)).db()?;
                Ok((mode, sync, temp, cache, busy, mmap))
            })
            .await
            .expect("writer pragmas");

        assert_eq!(w_mode.to_ascii_lowercase(), "wal");
        assert_eq!(w_sync, 1); // NORMAL
        assert_eq!(w_temp, 2); // MEMORY
        assert_eq!(w_cache, WRITER_CACHE_SIZE_KIB);
        assert_eq!(w_cache, -8000);
        assert_eq!(w_busy, 5000);
        #[cfg(target_os = "windows")]
        assert_eq!(w_mmap, 0);
        #[cfg(not(target_os = "windows"))]
        assert_eq!(w_mmap, 16_777_216);

        // 轮询全部只读连接，确认每条只读连接均配置了有界缓存、只读锁与平台 mmap 策略。
        for _ in 0..READER_COUNT {
            let (r_temp, r_cache, r_busy, r_ro, r_mmap): (i64, i64, i64, i64, i64) = lib
                .read(|conn| {
                    let temp: i64 = conn
                        .query_row("PRAGMA temp_store;", [], |r| r.get(0))
                        .db()?;
                    let cache: i64 = conn
                        .query_row("PRAGMA cache_size;", [], |r| r.get(0))
                        .db()?;
                    let busy: i64 = conn
                        .query_row("PRAGMA busy_timeout;", [], |r| r.get(0))
                        .db()?;
                    let ro: i64 = conn
                        .query_row("PRAGMA query_only;", [], |r| r.get(0))
                        .db()?;
                    let mmap: i64 = conn.query_row("PRAGMA mmap_size;", [], |r| r.get(0)).db()?;
                    Ok((temp, cache, busy, ro, mmap))
                })
                .await
                .expect("reader pragmas");

            assert_eq!(r_temp, 2); // MEMORY
            assert_eq!(r_cache, READER_CACHE_SIZE_KIB);
            assert_eq!(r_cache, -4000);
            assert_eq!(r_busy, 5000);
            assert_eq!(r_ro, 1);
            #[cfg(target_os = "windows")]
            assert_eq!(r_mmap, 0);
            #[cfg(not(target_os = "windows"))]
            assert_eq!(r_mmap, 16_777_216);
        }

        let _ = std::fs::remove_file(&db);
        let _ = std::fs::remove_file(db.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db.with_extension("sqlite-shm"));
    }
}
