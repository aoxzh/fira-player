// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 数据库增量迁移。

use crate::db::DbResultExt;
use fira_types::Result;
use rusqlite::Connection;

const MIGRATION_0006_INTRO_AND_SUBTITLE_CACHE: &str = r#"
-- Fira Player（焰狮影院）片头片尾跳过区间增强与 AI 字幕翻译缓存多提供方主键（Migration 0006）

CREATE TABLE IF NOT EXISTS intro_segment_v2 (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    item_stable_id TEXT NOT NULL,
    kind           TEXT NOT NULL,
    start_ms       INTEGER NOT NULL,
    end_ms         INTEGER NOT NULL,
    source         TEXT NOT NULL,
    confidence     REAL NOT NULL DEFAULT 1.0,
    updated_at     INTEGER NOT NULL DEFAULT 0,
    UNIQUE(item_stable_id, kind, source)
);

INSERT OR REPLACE INTO intro_segment_v2 (
    id, item_stable_id, kind, start_ms, end_ms, source, confidence, updated_at
)
SELECT id, item_uid, kind, start_ms, end_ms, source, 1.0, 0
FROM intro_segment;

DROP TABLE intro_segment;
ALTER TABLE intro_segment_v2 RENAME TO intro_segment;

CREATE INDEX IF NOT EXISTS idx_intro_segment_stable_id
    ON intro_segment(item_stable_id);

CREATE TABLE IF NOT EXISTS subtitle_translation_cache_v2 (
    source_hash TEXT NOT NULL,
    target_lang TEXT NOT NULL,
    provider    TEXT NOT NULL,
    content     TEXT NOT NULL,
    created_at  INTEGER NOT NULL,
    PRIMARY KEY(source_hash, target_lang, provider)
);

INSERT OR REPLACE INTO subtitle_translation_cache_v2 (
    source_hash, target_lang, provider, content, created_at
)
SELECT source_hash, target_lang, provider, content, created_at
FROM subtitle_translation_cache;

DROP TABLE subtitle_translation_cache;
ALTER TABLE subtitle_translation_cache_v2 RENAME TO subtitle_translation_cache;

CREATE INDEX IF NOT EXISTS idx_subtitle_translation_cache_created
    ON subtitle_translation_cache(created_at ASC);
"#;

const MIGRATION_0007_CREDITS_AND_GENRES: &str = r#"
-- Fira Player（焰狮影院）演职员表与类型标签体系（Migration 0007，LIB-08 / LIB-06）

CREATE TABLE IF NOT EXISTS person (
    id                 INTEGER PRIMARY KEY AUTOINCREMENT,
    name               TEXT NOT NULL,
    original_name      TEXT,
    norm_name          TEXT NOT NULL,
    tmdb_id            INTEGER,
    biography          TEXT,
    profile_image_path TEXT,
    updated_at         INTEGER NOT NULL DEFAULT 0
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_person_tmdb_id
    ON person(tmdb_id) WHERE tmdb_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_person_norm_name
    ON person(norm_name);

CREATE TABLE IF NOT EXISTS media_credit (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    item_id        INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
    person_id      INTEGER NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    role           TEXT NOT NULL,
    character_name TEXT NOT NULL DEFAULT '',
    position       INTEGER NOT NULL DEFAULT 0,
    UNIQUE(item_id, person_id, role, character_name)
);

CREATE INDEX IF NOT EXISTS idx_media_credit_item
    ON media_credit(item_id, position ASC, id ASC);
CREATE INDEX IF NOT EXISTS idx_media_credit_person
    ON media_credit(person_id);

CREATE TABLE IF NOT EXISTS genre (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    name      TEXT NOT NULL,
    norm_name TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS media_genre (
    item_id  INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
    genre_id INTEGER NOT NULL REFERENCES genre(id) ON DELETE CASCADE,
    PRIMARY KEY(item_id, genre_id)
);

CREATE INDEX IF NOT EXISTS idx_media_genre_genre
    ON media_genre(genre_id, item_id);
"#;

const MIGRATION_0008_PERF_INDEXES: &str = r#"
-- Fira Player（焰狮影院）热点查询与移动端低延迟复合索引（Migration 0008）

CREATE INDEX IF NOT EXISTS idx_media_item_kind_updated
    ON media_item(kind, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_media_item_kind_sort
    ON media_item(kind, sort_title ASC);

CREATE INDEX IF NOT EXISTS idx_media_item_favorite
    ON media_item(is_favorite) WHERE is_favorite = 1;

CREATE INDEX IF NOT EXISTS idx_media_item_tmdb
    ON media_item(tmdb_id) WHERE tmdb_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_bangumi
    ON media_item(bangumi_id) WHERE bangumi_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_episode_parent
    ON media_item(parent_id, season_no, episode_no) WHERE kind = 'episode';

CREATE INDEX IF NOT EXISTS idx_media_item_file_file
    ON media_item_file(file_id);

CREATE INDEX IF NOT EXISTS idx_media_item_file_quality
    ON media_item_file(item_id, quality_score DESC);

CREATE INDEX IF NOT EXISTS idx_watch_progress_in_progress
    ON watch_progress(last_played_at DESC, item_uid)
    WHERE position_ms > 0 AND is_watched = 0;

CREATE INDEX IF NOT EXISTS idx_watch_progress_watched
    ON watch_progress(is_watched, last_played_at DESC);
"#;

const MIGRATION_0009_SOURCE_SCAN_MODE: &str = r#"
-- Fira Player（焰狮影院）媒体源独立扫描模式持久化（Migration 0009，SRC-08）

ALTER TABLE source ADD COLUMN scan_mode TEXT NOT NULL DEFAULT 'all';
"#;

const MIGRATION_0010_PROFILES_AND_PARENTAL: &str = r#"
-- Fira Player（焰狮影院）多用户档案、家长控制分级与分档案观影进度（Migration 0010，NOD-05）

CREATE TABLE IF NOT EXISTS user_profile (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    uid          TEXT NOT NULL UNIQUE,
    name         TEXT NOT NULL,
    avatar_color TEXT NOT NULL DEFAULT '#FF6B1A',
    is_kids      INTEGER NOT NULL DEFAULT 0,
    max_rating   TEXT,
    pin_hash     TEXT,
    created_at   INTEGER NOT NULL DEFAULT 0,
    updated_at   INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_user_profile_uid
    ON user_profile(uid);

CREATE TABLE IF NOT EXISTS profile_watch_progress (
    profile_id     INTEGER NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    media_uid      TEXT NOT NULL,
    position_ms    INTEGER NOT NULL DEFAULT 0,
    duration_ms    INTEGER NOT NULL DEFAULT 0,
    is_watched     INTEGER NOT NULL DEFAULT 0,
    play_count     INTEGER NOT NULL DEFAULT 0,
    last_played_at INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(profile_id, media_uid)
);

CREATE INDEX IF NOT EXISTS idx_profile_watch_progress_recent
    ON profile_watch_progress(profile_id, last_played_at DESC);

CREATE INDEX IF NOT EXISTS idx_profile_watch_progress_in_progress
    ON profile_watch_progress(profile_id, last_played_at DESC, media_uid)
    WHERE position_ms > 0 AND is_watched = 0;

INSERT OR IGNORE INTO user_profile (
    uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at
) VALUES (
    'owner', 'Owner', '#FF6B1A', 0, NULL, NULL, 0, 0
);
"#;

const MIGRATION_0011_NSFW_VAULT_ISOLATION: &str = r#"
-- Fira Player（焰狮影院）官方 NSFW 私有库隔离与元数据扩展字段（Migration 0011）

ALTER TABLE source ADD COLUMN is_nsfw INTEGER NOT NULL DEFAULT 0;

ALTER TABLE media_item ADD COLUMN is_nsfw INTEGER NOT NULL DEFAULT 0;
ALTER TABLE media_item ADD COLUMN release_code TEXT;
ALTER TABLE media_item ADD COLUMN studio_name TEXT;
ALTER TABLE media_item ADD COLUMN series_name TEXT;
ALTER TABLE media_item ADD COLUMN nsfw_tags_json TEXT;

CREATE INDEX IF NOT EXISTS idx_media_item_nsfw_kind
    ON media_item(is_nsfw, kind);

CREATE INDEX IF NOT EXISTS idx_media_item_release_code
    ON media_item(release_code) WHERE release_code IS NOT NULL;
"#;

const MIGRATION_0012_JELLYFIN_EXTRAS: &str = r#"
-- Fira Player（焰狮影院）Jellyfin 二级文件夹特典分类与父子索引（Migration 0012）

ALTER TABLE media_item ADD COLUMN extra_type TEXT;

CREATE INDEX IF NOT EXISTS idx_media_item_parent_kind
    ON media_item(parent_id, kind) WHERE parent_id IS NOT NULL;
"#;

const MIGRATION_0013_CUSTOM_LIBRARIES: &str = r#"
-- Fira Player（焰狮影院）自定义媒体库与热点覆盖部分索引（Migration 0013）

CREATE TABLE IF NOT EXISTS custom_library (
    id                INTEGER PRIMARY KEY AUTOINCREMENT,
    uid               TEXT NOT NULL UNIQUE,
    name              TEXT NOT NULL,
    content_type      TEXT NOT NULL DEFAULT 'mixed',
    icon              TEXT NOT NULL DEFAULT 'video_library',
    accent_color      TEXT,
    cover_mode        TEXT NOT NULL DEFAULT 'auto_collage',
    custom_cover_path TEXT,
    default_view_mode TEXT,
    sort_order        INTEGER NOT NULL DEFAULT 0,
    show_on_home      INTEGER NOT NULL DEFAULT 1,
    strict_kind       INTEGER NOT NULL DEFAULT 0,
    hide_for_kids     INTEGER NOT NULL DEFAULT 0,
    last_scanned_at   INTEGER,
    created_at        INTEGER NOT NULL,
    updated_at        INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS custom_library_folder (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    library_id  INTEGER NOT NULL REFERENCES custom_library(id) ON DELETE CASCADE,
    source_id   INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
    folder_path TEXT NOT NULL DEFAULT '',
    created_at  INTEGER NOT NULL,
    UNIQUE(library_id, source_id, folder_path)
);

CREATE INDEX IF NOT EXISTS idx_custom_library_folder_lib
    ON custom_library_folder(library_id);

CREATE INDEX IF NOT EXISTS idx_custom_library_folder_src
    ON custom_library_folder(source_id, folder_path);

CREATE TABLE IF NOT EXISTS custom_library_profile (
    library_id INTEGER NOT NULL REFERENCES custom_library(id) ON DELETE CASCADE,
    profile_id INTEGER NOT NULL REFERENCES user_profile(id) ON DELETE CASCADE,
    PRIMARY KEY(library_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_custom_library_profile_prof
    ON custom_library_profile(profile_id, library_id);

-- 规范化 is_nsfw 空值，使标准资料库查询可直接命中 WHERE is_nsfw = 0 部分索引
UPDATE media_item SET is_nsfw = 0 WHERE is_nsfw IS NULL;
UPDATE source SET is_nsfw = 0 WHERE is_nsfw IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_added
    ON media_item(kind, added_at DESC, sort_title ASC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_title
    ON media_item(kind, sort_title ASC, id ASC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_year
    ON media_item(kind, year DESC, sort_title ASC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_rating
    ON media_item(kind, rating DESC, sort_title ASC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_all_added
    ON media_item(added_at DESC, sort_title ASC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_episode_parent
    ON media_item(parent_id, season_no, episode_no, id)
    WHERE is_nsfw = 0 AND kind = 'episode' AND parent_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_media_credit_person_item
    ON media_credit(person_id, item_id);

CREATE INDEX IF NOT EXISTS idx_watch_progress_item_uid_played
    ON watch_progress(item_uid, last_played_at DESC);
"#;

const MIGRATION_0014_SYNC_PENDING_AND_TOMBSTONES: &str = r#"
-- Fira Player（焰狮影院）跨设备同步待匹配字段暂存与片单删除墓碑（Migration 0014）

CREATE TABLE IF NOT EXISTS sync_pending_field (
    entity                TEXT NOT NULL,
    entity_id             TEXT NOT NULL,
    field                 TEXT NOT NULL,
    hlc                   TEXT NOT NULL,
    value_json            TEXT,
    target_item_uid       TEXT,
    target_collection_uid TEXT,
    updated_at            INTEGER NOT NULL,
    PRIMARY KEY(entity, entity_id, field)
);

CREATE INDEX IF NOT EXISTS idx_sync_pending_field_item
    ON sync_pending_field(target_item_uid)
    WHERE target_item_uid IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_sync_pending_field_collection
    ON sync_pending_field(target_collection_uid)
    WHERE target_collection_uid IS NOT NULL;

CREATE TABLE IF NOT EXISTS sync_collection_tombstone (
    collection_uid TEXT PRIMARY KEY,
    deleted_hlc    TEXT NOT NULL,
    deleted_at     INTEGER NOT NULL
);

INSERT OR IGNORE INTO sync_collection_tombstone(collection_uid, deleted_hlc, deleted_at)
SELECT s.entity_id, MAX(s.hlc), 0
FROM sync_field_state s
WHERE s.entity IN ('collection', 'playlist')
  AND s.field = 'deleted'
  AND NOT EXISTS (SELECT 1 FROM collection c WHERE c.uid = s.entity_id)
GROUP BY s.entity_id;
"#;

const MIGRATION_0015_OFFLINE_RELIABILITY: &str = r#"
-- Fira Player（焰狮影院）离线下载版本身份、断点指纹与配额预留（Migration 0015）

ALTER TABLE offline_download ADD COLUMN file_id INTEGER;
ALTER TABLE offline_download ADD COLUMN source_fingerprint TEXT;
ALTER TABLE offline_download ADD COLUMN reserved_bytes INTEGER NOT NULL DEFAULT 0;
"#;

const MIGRATION_0016_VIDEO_BOOKMARKS: &str = r#"
-- Fira Player（焰狮影院）时间戳视频书签表与分档案索引（Migration 0016，v0.4.2）

CREATE TABLE IF NOT EXISTS video_bookmark (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    item_uid      TEXT NOT NULL,
    profile_id    INTEGER NOT NULL DEFAULT 0,
    position_ms   INTEGER NOT NULL,
    label         TEXT NOT NULL DEFAULT '',
    note          TEXT NOT NULL DEFAULT '',
    created_at_ms INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_video_bookmark_item_profile
    ON video_bookmark(item_uid, profile_id, position_ms);
"#;

const MIGRATION_0017_HOT_SORT_INDEXES: &str = r#"
-- Fira Player（焰狮影院）与确定性排序子句完全对齐的热点部分索引（Migration 0017，v0.5.5）
-- 消除大库首屏分页查询中的 TEMP B-TREE FOR ORDER BY（SQLite 隐式 rowid 为 ASC，与 id DESC 排序不匹配）。

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_added_v2
    ON media_item(is_nsfw, kind, added_at DESC, sort_title ASC, id DESC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_all_added_v2
    ON media_item(is_nsfw, added_at DESC, sort_title ASC, id DESC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_year_v2
    ON media_item(is_nsfw, kind, COALESCE(year, 0) DESC, sort_title ASC, id DESC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_media_item_sfw_top_rating_v2
    ON media_item(is_nsfw, kind, COALESCE(rating, 0.0) DESC, sort_title ASC, id DESC)
    WHERE is_nsfw = 0 AND parent_id IS NULL;
"#;

const MIGRATION_0018_PROFILE_BLOCKED_SOURCES: &str = r#"
-- Fira Player（焰狮影院）分档案媒体源访问控制列表（Migration 0018）

ALTER TABLE user_profile
    ADD COLUMN blocked_source_ids_json TEXT NOT NULL DEFAULT '[]';
"#;

const MIGRATION_0019_MEDIA_FILE_DV_METADATA: &str = r#"
-- Fira Player（焰狮影院）容器探测杜比视界 Profile / Compatibility ID 持久化（Migration 0019）

ALTER TABLE media_file ADD COLUMN dv_profile INTEGER;
ALTER TABLE media_file ADD COLUMN dv_compat_id INTEGER;
"#;

const MIGRATIONS: &[(i64, &str)] = &[
    (1, include_str!("../migrations/0001_initial.sql")),
    (2, include_str!("../migrations/0002_enrich.sql")),
    (3, include_str!("../migrations/0003_sync.sql")),
    (4, include_str!("../migrations/0004_collections.sql")),
    (5, include_str!("../migrations/0005_offline.sql")),
    (6, MIGRATION_0006_INTRO_AND_SUBTITLE_CACHE),
    (7, MIGRATION_0007_CREDITS_AND_GENRES),
    (8, MIGRATION_0008_PERF_INDEXES),
    (9, MIGRATION_0009_SOURCE_SCAN_MODE),
    (10, MIGRATION_0010_PROFILES_AND_PARENTAL),
    (11, MIGRATION_0011_NSFW_VAULT_ISOLATION),
    (12, MIGRATION_0012_JELLYFIN_EXTRAS),
    (13, MIGRATION_0013_CUSTOM_LIBRARIES),
    (14, MIGRATION_0014_SYNC_PENDING_AND_TOMBSTONES),
    (15, MIGRATION_0015_OFFLINE_RELIABILITY),
    (16, MIGRATION_0016_VIDEO_BOOKMARKS),
    (17, MIGRATION_0017_HOT_SORT_INDEXES),
    (18, MIGRATION_0018_PROFILE_BLOCKED_SOURCES),
    (19, MIGRATION_0019_MEDIA_FILE_DV_METADATA),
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

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn migration_v6_preserves_legacy_rows_and_upgrades_constraints() {
        let mut conn = Connection::open_in_memory().expect("open memory db");

        // 模拟老版本数据库仅应用到 Migration 5
        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS _schema_migrations (
                version INTEGER PRIMARY KEY,
                applied_at INTEGER NOT NULL
            );",
        )
        .expect("meta table");
        for &(version, sql) in MIGRATIONS.iter().filter(|(v, _)| *v <= 5) {
            let tx = conn.transaction().expect("tx");
            tx.execute_batch(sql).expect("apply legacy migration");
            tx.execute(
                "INSERT INTO _schema_migrations(version, applied_at) VALUES (?1, 100)",
                rusqlite::params![version],
            )
            .expect("record version");
            tx.commit().expect("commit");
        }

        // 在旧版表结构中写入遗留数据
        conn.execute(
            "INSERT INTO intro_segment(item_uid, kind, start_ms, end_ms, source)
             VALUES ('tmdb:tv:77:s1e1', 'intro', 10000, 95000, 'chapter')",
            [],
        )
        .expect("seed old intro_segment");
        conn.execute(
            "INSERT INTO subtitle_translation_cache(source_hash, target_lang, provider, content, created_at)
             VALUES ('hash1', 'zh-Hans', 'hymt', 'old-sub', 12345)",
            [],
        )
        .expect("seed old subtitle cache");

        // 执行完整迁移至 v6
        let changed = run(&mut conn).expect("run v6 migration");
        assert!(changed);
        let changed_again = run(&mut conn).expect("idempotent rerun");
        assert!(!changed_again);

        // 验证旧 intro_segment 数据迁移到 item_stable_id 并具备默认值与唯一约束
        let (stable_id, kind, start_ms, end_ms, source, confidence): (
            String,
            String,
            i64,
            i64,
            String,
            f64,
        ) = conn
            .query_row(
                "SELECT item_stable_id, kind, start_ms, end_ms, source, confidence
                 FROM intro_segment
                 WHERE item_stable_id = 'tmdb:tv:77:s1e1'",
                [],
                |r| {
                    Ok((
                        r.get(0)?,
                        r.get(1)?,
                        r.get(2)?,
                        r.get(3)?,
                        r.get(4)?,
                        r.get(5)?,
                    ))
                },
            )
            .expect("migrated intro row");
        assert_eq!(stable_id, "tmdb:tv:77:s1e1");
        assert_eq!(kind, "intro");
        assert_eq!(start_ms, 10_000);
        assert_eq!(end_ms, 95_000);
        assert_eq!(source, "chapter");
        assert!((confidence - 1.0).abs() < 1e-6);

        // 唯一约束 (item_stable_id, kind, source) 拒绝重复插入
        let dup_intro = conn.execute(
            "INSERT INTO intro_segment(item_stable_id, kind, start_ms, end_ms, source, confidence, updated_at)
             VALUES ('tmdb:tv:77:s1e1', 'intro', 12000, 96000, 'chapter', 0.9, 200)",
            [],
        );
        assert!(dup_intro.is_err());

        // 验证 subtitle_translation_cache 支持同一 (source_hash, target_lang) 下不同 provider 共存
        conn.execute(
            "INSERT INTO subtitle_translation_cache(source_hash, target_lang, provider, content, created_at)
             VALUES ('hash1', 'zh-Hans', 'openai', 'openai-sub', 67890)",
            [],
        )
        .expect("second provider allowed under new PK");

        let count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM subtitle_translation_cache WHERE source_hash = 'hash1'",
                [],
                |r| r.get(0),
            )
            .expect("count");
        assert_eq!(count, 2);

        // 验证 Migration 7 的演职员与类型表已创建
        for table in ["person", "media_credit", "genre", "media_genre"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                    rusqlite::params![table],
                    |r| r.get(0),
                )
                .expect("check table");
            assert_eq!(exists, 1, "missing table {table}");
        }

        // 验证 Migration 8 的热点复合索引已创建
        for idx in [
            "idx_media_item_kind_updated",
            "idx_media_item_kind_sort",
            "idx_media_item_favorite",
            "idx_media_item_episode_parent",
            "idx_media_item_file_file",
            "idx_media_item_file_quality",
            "idx_watch_progress_in_progress",
            "idx_watch_progress_watched",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    rusqlite::params![idx],
                    |r| r.get(0),
                )
                .expect("check index");
            assert_eq!(exists, 1, "missing index {idx}");
        }

        // 验证 Migration 9 的 source.scan_mode 列已创建且默认值为 'all'
        conn.execute(
            "INSERT INTO source(kind, name, addresses_json, root_path, options_json, enabled, created_at)
             VALUES ('local', 'legacy-src', '[\"/tmp\"]', '', '{}', 1, 100)",
            [],
        )
        .expect("insert source with default scan_mode");
        let mode: String = conn
            .query_row(
                "SELECT scan_mode FROM source WHERE name = 'legacy-src'",
                [],
                |r| r.get(0),
            )
            .expect("query scan_mode");
        assert_eq!(mode, "all");

        // 验证 Migration 10 的多用户档案表、分档案观影进度表与默认 Owner 档案已幂等创建
        for table in ["user_profile", "profile_watch_progress"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                    rusqlite::params![table],
                    |r| r.get(0),
                )
                .expect("check profile table");
            assert_eq!(exists, 1, "missing table {table}");
        }
        let (owner_name, owner_color, owner_kids): (String, String, i32) = conn
            .query_row(
                "SELECT name, avatar_color, is_kids FROM user_profile WHERE uid = 'owner'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .expect("default owner profile seeded");
        assert_eq!(owner_name, "Owner");
        assert_eq!(owner_color, "#FF6B1A");
        assert_eq!(owner_kids, 0);

        // 验证 Migration 11 的 NSFW 私有库隔离列与索引已创建
        for idx in ["idx_media_item_nsfw_kind", "idx_media_item_release_code"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    rusqlite::params![idx],
                    |r| r.get(0),
                )
                .expect("check nsfw index");
            assert_eq!(exists, 1, "missing index {idx}");
        }
        let src_is_nsfw: i32 = conn
            .query_row(
                "SELECT is_nsfw FROM source WHERE name = 'legacy-src'",
                [],
                |r| r.get(0),
            )
            .expect("query source.is_nsfw");
        assert_eq!(src_is_nsfw, 0);

        // 验证 Migration 12 的特典类型列与父子索引已创建
        let extra_idx: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_media_item_parent_kind'",
                [],
                |r| r.get(0),
            )
            .expect("check extra parent index");
        assert_eq!(extra_idx, 1);
        let extra_col: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM pragma_table_info('media_item') WHERE name = 'extra_type'",
                [],
                |r| r.get(0),
            )
            .expect("check extra_type column");
        assert_eq!(extra_col, 1);

        // 验证 Migration 13 的自定义媒体库表与部分覆盖索引已创建
        for table in [
            "custom_library",
            "custom_library_folder",
            "custom_library_profile",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                    rusqlite::params![table],
                    |r| r.get(0),
                )
                .expect("check custom library table");
            assert_eq!(exists, 1, "missing table {table}");
        }
        for idx in [
            "idx_custom_library_folder_lib",
            "idx_custom_library_folder_src",
            "idx_custom_library_profile_prof",
            "idx_media_item_sfw_top_added",
            "idx_media_item_sfw_top_title",
            "idx_media_item_sfw_top_year",
            "idx_media_item_sfw_top_rating",
            "idx_media_item_sfw_all_added",
            "idx_media_item_sfw_episode_parent",
            "idx_media_credit_person_item",
            "idx_watch_progress_item_uid_played",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    rusqlite::params![idx],
                    |r| r.get(0),
                )
                .expect("check migration 13 index");
            assert_eq!(exists, 1, "missing index {idx}");
        }

        // 验证 Migration 14 的跨设备同步待匹配表、片单墓碑表与索引已创建
        for table in ["sync_pending_field", "sync_collection_tombstone"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                    rusqlite::params![table],
                    |r| r.get(0),
                )
                .expect("check migration 14 table");
            assert_eq!(exists, 1, "missing table {table}");
        }
        for idx in [
            "idx_sync_pending_field_item",
            "idx_sync_pending_field_collection",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    rusqlite::params![idx],
                    |r| r.get(0),
                )
                .expect("check migration 14 index");
            assert_eq!(exists, 1, "missing index {idx}");
        }

        // 验证 Migration 15 的离线下载扩展列已创建
        for col in ["file_id", "source_fingerprint", "reserved_bytes"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM pragma_table_info('offline_download') WHERE name = ?1",
                    rusqlite::params![col],
                    |r| r.get(0),
                )
                .expect("check migration 15 offline_download column");
            assert_eq!(exists, 1, "missing offline_download column {col}");
        }

        // 验证 Migration 16 的视频书签表与分档案位置索引已创建
        let bm_table: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'video_bookmark'",
                [],
                |r| r.get(0),
            )
            .expect("check migration 16 video_bookmark table");
        assert_eq!(bm_table, 1, "missing video_bookmark table");

        let bm_idx: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_video_bookmark_item_profile'",
                [],
                |r| r.get(0),
            )
            .expect("check migration 16 video_bookmark index");
        assert_eq!(bm_idx, 1, "missing idx_video_bookmark_item_profile index");

        for col in [
            "id",
            "item_uid",
            "profile_id",
            "position_ms",
            "label",
            "note",
            "created_at_ms",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM pragma_table_info('video_bookmark') WHERE name = ?1",
                    rusqlite::params![col],
                    |r| r.get(0),
                )
                .expect("check video_bookmark column");
            assert_eq!(exists, 1, "missing video_bookmark column {col}");
        }

        // 验证 Migration 17 的热点确定性排序部分索引已创建
        for idx in [
            "idx_media_item_sfw_top_added_v2",
            "idx_media_item_sfw_all_added_v2",
            "idx_media_item_sfw_top_year_v2",
            "idx_media_item_sfw_top_rating_v2",
        ] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ?1",
                    rusqlite::params![idx],
                    |r| r.get(0),
                )
                .expect("check migration 17 index");
            assert_eq!(exists, 1, "missing index {idx}");
        }

        // 验证 Migration 18 的分档案媒体源 ACL 列已创建且默认为 '[]'
        let acl_col: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM pragma_table_info('user_profile') WHERE name = 'blocked_source_ids_json'",
                [],
                |r| r.get(0),
            )
            .expect("check migration 18 blocked_source_ids_json column");
        assert_eq!(acl_col, 1, "missing blocked_source_ids_json column");
        let owner_acl: String = conn
            .query_row(
                "SELECT blocked_source_ids_json FROM user_profile WHERE uid = 'owner'",
                [],
                |r| r.get(0),
            )
            .expect("query owner blocked_source_ids_json");
        assert_eq!(owner_acl, "[]");

        // 验证 Migration 19 的 media_file 杜比视界列已创建且默认为 NULL
        for col in ["dv_profile", "dv_compat_id"] {
            let exists: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM pragma_table_info('media_file') WHERE name = ?1",
                    rusqlite::params![col],
                    |r| r.get(0),
                )
                .expect("check migration 19 media_file column");
            assert_eq!(exists, 1, "missing media_file column {col}");
        }
    }

    #[test]
    fn migration_v19_keeps_existing_media_file_rows_with_null_dv_fields() {
        let mut conn = Connection::open_in_memory().expect("open memory db");
        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS _schema_migrations (
                version INTEGER PRIMARY KEY,
                applied_at INTEGER NOT NULL
            );",
        )
        .expect("meta table");
        for &(version, sql) in MIGRATIONS.iter().filter(|(v, _)| *v <= 18) {
            let tx = conn.transaction().expect("tx");
            tx.execute_batch(sql).expect("apply v1..v18");
            tx.execute(
                "INSERT INTO _schema_migrations(version, applied_at) VALUES (?1, 100)",
                rusqlite::params![version],
            )
            .expect("record version");
            tx.commit().expect("commit");
        }
        conn.execute(
            "INSERT INTO source(kind, name, addresses_json, root_path, options_json, enabled, created_at)
             VALUES ('local', 'src', '[\"/media\"]', '', '{}', 1, 100)",
            [],
        )
        .expect("seed source");
        let src_id = conn.last_insert_rowid();
        conn.execute(
            "INSERT INTO media_file(source_id, path, size, mtime_ms, container, duration_ms, hdr_type, last_seen_at)
             VALUES (?1, 'legacy.mkv', 1024, 1000, 'mkv', 60000, 'dolby_vision', 100)",
            rusqlite::params![src_id],
        )
        .expect("seed legacy media_file");

        assert!(run(&mut conn).expect("run v19"));
        assert!(!run(&mut conn).expect("idempotent rerun"));

        let (dv_profile, dv_compat_id): (Option<i64>, Option<i64>) = conn
            .query_row(
                "SELECT dv_profile, dv_compat_id FROM media_file WHERE path = 'legacy.mkv'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .expect("query migrated row");
        assert_eq!(dv_profile, None);
        assert_eq!(dv_compat_id, None);
    }
}
