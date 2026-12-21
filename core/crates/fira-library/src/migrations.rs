// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 数据库增量迁移。

use crate::db::DbResultExt;
use fira_types::Result;
use rusqlite::Connection;

const MIGRATIONS: &[(i64, &str)] = &[
    (1, include_str!("../migrations/0001_initial.sql")),
    (2, include_str!("../migrations/0002_enrich.sql")),
    (3, include_str!("../migrations/0003_sync.sql")),
    (4, include_str!("../migrations/0004_collections.sql")),
    (5, include_str!("../migrations/0005_offline.sql")),
];

/// 执行所有未应用的 SQL 迁移，返回是否发生了结构变更。
pub fn run(conn: &mut Connection) -> Result<bool> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS _schema_migrations (
            version INTEGER PRIMARY KEY,
            applied_at INTEGER NOT NULL
        );",
    )
    .db()?;

    let current: i64 = conn
        .query_row(
            "SELECT COALESCE(MAX(version), 0) FROM _schema_migrations",
            [],
            |r| r.get(0),
        )
        .db()?;

    let mut changed = false;
    for &(version, sql) in MIGRATIONS {
        if version <= current {
            continue;
        }
        let tx = conn.transaction().db()?;
        tx.execute_batch(sql).db()?;
        tx.execute(
            "INSERT INTO _schema_migrations(version, applied_at) VALUES (?1, ?2)",
            rusqlite::params![version, fira_types::now_ms()],
        )
        .db()?;
        tx.commit().db()?;
        changed = true;
    }
    Ok(changed)
}
