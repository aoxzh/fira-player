-- Fira Player（焰狮影院）元数据刮削待确认队列（Migration 0002）

CREATE TABLE IF NOT EXISTS enrich_candidate (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    media_item_id  INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
    provider       TEXT NOT NULL,
    provider_id    TEXT NOT NULL,
    title          TEXT NOT NULL,
    original_title TEXT,
    year           INTEGER,
    overview       TEXT,
    rating         REAL,
    poster_url     TEXT,
    backdrop_url   TEXT,
    confidence     REAL NOT NULL DEFAULT 0.0,
    status         TEXT NOT NULL DEFAULT 'pending',
    created_at     INTEGER NOT NULL,
    UNIQUE(media_item_id, provider, provider_id)
);

CREATE INDEX IF NOT EXISTS idx_enrich_candidate_status ON enrich_candidate(status, media_item_id);
