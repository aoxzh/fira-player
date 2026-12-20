// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! SQLite WAL 连接池：单写线程 + 2 只读连接（复用自 `moonmusic` 低内存调优参数）。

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
    conn.execute_batch(
        "PRAGMA journal_mode = WAL;
         PRAGMA synchronous = NORMAL;
         PRAGMA foreign_keys = ON;
         PRAGMA busy_timeout = 5000;
         PRAGMA temp_store = MEMORY;
         PRAGMA wal_autocheckpoint = 2000;
         PRAGMA journal_size_limit = 33554432;
         PRAGMA cache_size = -4096;
         PRAGMA mmap_size = 16777216;",
    )
    .db()?;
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

        let readers = (0..READER_COUNT)
            .map(|_| {
                let conn = Connection::open_with_flags(
                    path,
                    OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX,
                )
                .db()?;
                conn.execute_batch(
                    "PRAGMA busy_timeout = 5000;
                     PRAGMA query_only = ON;
                     PRAGMA cache_size = -2048;
                     PRAGMA mmap_size = 16777216;",
                )
                .db()?;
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
