-- Fira Player（焰狮影院）跨设备同步队列与游标（Migration 0003）

CREATE TABLE IF NOT EXISTS sync_outbox (
    hlc        TEXT PRIMARY KEY,
    entity     TEXT NOT NULL,
    entity_id  TEXT NOT NULL,
    field      TEXT NOT NULL,
    value_json TEXT,
    created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_sync_outbox_created ON sync_outbox(created_at, hlc);

CREATE TABLE IF NOT EXISTS sync_field_state (
    entity    TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    field     TEXT NOT NULL,
    hlc       TEXT NOT NULL,
    PRIMARY KEY(entity, entity_id, field)
);

CREATE TABLE IF NOT EXISTS sync_cursor (
    channel    TEXT NOT NULL,
    device     TEXT NOT NULL,
    hlc        TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY(channel, device)
);
