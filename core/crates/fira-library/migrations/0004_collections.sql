-- Fira Player（焰狮影院）自定义片单与智能片单（Migration 0004）

CREATE TABLE IF NOT EXISTS collection (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    uid              TEXT NOT NULL UNIQUE,
    name             TEXT NOT NULL,
    description      TEXT NOT NULL DEFAULT '',
    is_smart         INTEGER NOT NULL DEFAULT 0,
    smart_rules_json TEXT,
    created_at       INTEGER NOT NULL,
    updated_at       INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS collection_item (
    collection_id INTEGER NOT NULL REFERENCES collection(id) ON DELETE CASCADE,
    item_id       INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
    position      INTEGER NOT NULL DEFAULT 0,
    added_at      INTEGER NOT NULL,
    PRIMARY KEY(collection_id, item_id)
);

CREATE INDEX IF NOT EXISTS idx_collection_item_pos
    ON collection_item(collection_id, position, added_at);