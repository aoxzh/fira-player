-- Fira Player（焰狮影院）初始影视资料库结构（Phase 0 / Alpha）

CREATE TABLE IF NOT EXISTS source (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    name TEXT NOT NULL,
    addresses_json TEXT NOT NULL,
    root_path TEXT NOT NULL DEFAULT '',
    credential_ref TEXT,
    options_json TEXT NOT NULL DEFAULT '{}',
    enabled INTEGER NOT NULL DEFAULT 1,
    last_scanned_at INTEGER,
    last_scan_error TEXT,
    created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS media_file (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    source_id INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
    path TEXT NOT NULL,
    size INTEGER NOT NULL DEFAULT 0,
    mtime_ms INTEGER NOT NULL DEFAULT 0,
    container TEXT NOT NULL DEFAULT '',
    duration_ms INTEGER NOT NULL DEFAULT 0,
    video_codec TEXT,
    width INTEGER,
    height INTEGER,
    hdr_type TEXT NOT NULL DEFAULT 'sdr',
    bitrate_bps INTEGER,
    last_seen_at INTEGER NOT NULL,
    UNIQUE(source_id, path)
);

CREATE INDEX IF NOT EXISTS idx_media_file_source ON media_file(source_id);

CREATE TABLE IF NOT EXISTS media_item (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    uid TEXT NOT NULL UNIQUE,
    kind TEXT NOT NULL,
    parent_id INTEGER REFERENCES media_item(id) ON DELETE CASCADE,
    season_no INTEGER,
    episode_no INTEGER,
    title TEXT NOT NULL,
    original_title TEXT,
    sort_title TEXT NOT NULL,
    year INTEGER,
    overview TEXT,
    rating REAL,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    tmdb_id INTEGER,
    imdb_id TEXT,
    bangumi_id INTEGER,
    poster_path TEXT,
    backdrop_path TEXT,
    resolution_badge TEXT,
    hdr_badge TEXT,
    video_codec TEXT,
    is_favorite INTEGER NOT NULL DEFAULT 0,
    overlay_json TEXT NOT NULL DEFAULT '{}',
    added_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_media_item_kind ON media_item(kind, added_at DESC);
CREATE INDEX IF NOT EXISTS idx_media_item_parent ON media_item(parent_id, season_no, episode_no);

CREATE TABLE IF NOT EXISTS media_item_file (
    item_id INTEGER NOT NULL REFERENCES media_item(id) ON DELETE CASCADE,
    file_id INTEGER NOT NULL REFERENCES media_file(id) ON DELETE CASCADE,
    version_label TEXT NOT NULL DEFAULT '',
    quality_score INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(item_id, file_id)
);

CREATE TABLE IF NOT EXISTS media_stream (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    file_id INTEGER NOT NULL REFERENCES media_file(id) ON DELETE CASCADE,
    stream_index INTEGER NOT NULL,
    kind TEXT NOT NULL,
    codec TEXT NOT NULL,
    language TEXT,
    title TEXT,
    width INTEGER,
    height INTEGER,
    channels INTEGER,
    is_default INTEGER NOT NULL DEFAULT 0,
    is_forced INTEGER NOT NULL DEFAULT 0,
    is_external INTEGER NOT NULL DEFAULT 0,
    external_path TEXT
);

CREATE INDEX IF NOT EXISTS idx_media_stream_file ON media_stream(file_id);

CREATE TABLE IF NOT EXISTS watch_progress (
    item_uid TEXT PRIMARY KEY,
    position_ms INTEGER NOT NULL DEFAULT 0,
    duration_ms INTEGER NOT NULL DEFAULT 0,
    is_watched INTEGER NOT NULL DEFAULT 0,
    play_count INTEGER NOT NULL DEFAULT 0,
    last_played_at INTEGER NOT NULL DEFAULT 0,
    selected_audio_lang TEXT,
    selected_sub_lang TEXT,
    sub_offset_ms INTEGER NOT NULL DEFAULT 0,
    audio_offset_ms INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_watch_progress_recent ON watch_progress(last_played_at DESC);

CREATE TABLE IF NOT EXISTS intro_segment (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    item_uid TEXT NOT NULL,
    kind TEXT NOT NULL,
    start_ms INTEGER NOT NULL,
    end_ms INTEGER NOT NULL,
    source TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_intro_segment_uid ON intro_segment(item_uid);

CREATE TABLE IF NOT EXISTS subtitle_translation_cache (
    source_hash TEXT NOT NULL,
    target_lang TEXT NOT NULL,
    provider TEXT NOT NULL,
    content TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY(source_hash, target_lang)
);

CREATE TABLE IF NOT EXISTS setting (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE VIRTUAL TABLE IF NOT EXISTS search_index USING fts5(
    item_id UNINDEXED,
    title,
    keys,
    tokenize = 'unicode61 remove_diacritics 2'
);
