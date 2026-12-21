-- Fira Player（焰狮影院）离线缓存下载队列（Migration 0005）

CREATE TABLE IF NOT EXISTS offline_download (
    item_id     INTEGER PRIMARY KEY REFERENCES media_item(id) ON DELETE CASCADE,
    item_uid    TEXT NOT NULL,
    title       TEXT NOT NULL,
    subtitle    TEXT,
    container   TEXT NOT NULL DEFAULT '',
    poster_path TEXT,
    local_path  TEXT NOT NULL DEFAULT '',
    status      TEXT NOT NULL,
    bytes_done  INTEGER NOT NULL DEFAULT 0,
    bytes_total INTEGER NOT NULL DEFAULT 0,
    error       TEXT,
    updated_at  INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_offline_download_status ON offline_download(status, updated_at DESC);