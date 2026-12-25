// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体服务器（Jellyfin / Emby / Plex）条目入库：直接以服务器返回的元数据建库，
//! `media_file.path` 保存服务器条目 ID，播放时经回环代理转发并注入认证头。

use crate::db::DbResultExt;
use crate::{insert_stream, link_item_file, upsert_media_item, IngestStats, Library};
use fira_sync::{EntityKind, Hlc};
use fira_types::{now_ms, FiraError, MediaKind, MediaStreamInfo, Result, SourceId};
use rusqlite::{params, Connection, OptionalExtension};

/// 媒体服务器扫描出的一条影视条目。
#[derive(Debug, Clone, PartialEq)]
pub struct ServerMediaEntry {
    /// 跨设备稳定 uid（`server:<kind>:<server_id>:<external_id>`）。
    pub uid: String,
    /// 条目类型（电影 / 剧集 / 单集）。
    pub kind: MediaKind,
    /// 父剧集 uid（仅单集）。
    pub parent_uid: Option<String>,
    /// 父剧集标题（父条目缺失时用于创建占位剧集）。
    pub parent_title: Option<String>,
    /// 父剧集年份。
    pub parent_year: Option<i32>,
    /// 季号（仅单集）。
    pub season_no: Option<u32>,
    /// 集号（仅单集）。
    pub episode_no: Option<u32>,
    /// 标题。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 本地缓存的海报路径。
    pub poster_path: Option<String>,
    /// 本地缓存的横幅剧照路径。
    pub backdrop_path: Option<String>,
    /// 分辨率徽章。
    pub resolution_badge: Option<String>,
    /// HDR 徽章。
    pub hdr_badge: Option<String>,
    /// 视频编码。
    pub video_codec: Option<String>,
    /// 服务器条目 ID（写入 `media_file.path`）。
    pub external_id: String,
    /// 容器格式。
    pub container: String,
    /// 文件大小（字节）。
    pub size_bytes: u64,
    /// 音频 / 视频 / 字幕轨道。
    pub streams: Vec<MediaStreamInfo>,
    /// 服务器上报的已看状态（2-Way Pull Sync：Jellyfin `UserData.Played` / Plex `viewCount > 0`）。
    pub played: Option<bool>,
    /// 服务器上报的播放进度（毫秒：Jellyfin `PlaybackPositionTicks / 10_000` / Plex `viewOffset`）。
    pub playback_position_ms: Option<u64>,
    /// 服务器上报的最近观看时间（Unix 毫秒：Jellyfin `LastPlayedDate` / Plex `lastViewedAt * 1000`）。
    pub last_played_at_ms: Option<i64>,
    /// 服务器上报的收藏状态（Jellyfin `UserData.IsFavorite`）。
    pub is_favorite: Option<bool>,
}

impl Library {
    /// 批量入库媒体服务器扫描结果（自动建立剧集 → 单集父子关系与播放文件映射）。
    pub async fn ingest_server_entries(
        &self,
        source_id: SourceId,
        entries: Vec<ServerMediaEntry>,
    ) -> Result<IngestStats> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let source_row: Option<i32> = tx
                .query_row(
                    "SELECT COALESCE(is_nsfw, 0) FROM source WHERE id = ?1",
                    params![source_id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(source_nsfw_flag) = source_row else {
                return Err(FiraError::not_found(format!(
                    "source {source_id} not found"
                )));
            };
            let source_is_nsfw = source_nsfw_flag != 0;
            let now = now_ms();
            let mut stats = IngestStats::default();

            // 先处理剧集主条目，确保单集能够挂到父条目上。
            let mut ordered: Vec<ServerMediaEntry> = entries
                .iter()
                .filter(|e| e.kind == MediaKind::Series)
                .cloned()
                .collect();
            ordered.extend(entries.into_iter().filter(|e| e.kind != MediaKind::Series));

            for entry in ordered {
                if entry.kind == MediaKind::Series {
                    let item_id = upsert_media_item(
                        &tx,
                        &entry.uid,
                        MediaKind::Series,
                        None,
                        None,
                        None,
                        &entry.title,
                        entry.original_title.as_deref(),
                        entry.year,
                        entry.overview.as_deref(),
                        entry.rating,
                        0,
                        None,
                        None,
                        None,
                        entry.poster_path.as_deref(),
                        entry.backdrop_path.as_deref(),
                        entry.resolution_badge.as_deref(),
                        entry.hdr_badge.as_deref(),
                        entry.video_codec.as_deref(),
                        now,
                    )?;
                    if source_is_nsfw {
                        tx.execute(
                            "UPDATE media_item SET is_nsfw = 1, updated_at = ?1 WHERE id = ?2",
                            params![now, item_id],
                        )
                        .db()?;
                    }
                    reconcile_server_favorite(&tx, item_id, &entry, now)?;
                    continue;
                }

                let parent_id = if entry.kind == MediaKind::Episode {
                    let parent_uid = entry.parent_uid.clone().unwrap_or_default();
                    if parent_uid.is_empty() {
                        None
                    } else if let Some(pid) = find_item_id_by_uid(&tx, &parent_uid)? {
                        Some(pid)
                    } else {
                        let title = entry
                            .parent_title
                            .clone()
                            .unwrap_or_else(|| entry.title.clone());
                        let pid = upsert_media_item(
                            &tx,
                            &parent_uid,
                            MediaKind::Series,
                            None,
                            None,
                            None,
                            &title,
                            None,
                            entry.parent_year.or(entry.year),
                            None,
                            None,
                            0,
                            None,
                            None,
                            None,
                            None,
                            None,
                            None,
                            None,
                            None,
                            now,
                        )?;
                        Some(pid)
                    }
                } else {
                    None
                };

                let item_id = upsert_media_item(
                    &tx,
                    &entry.uid,
                    entry.kind,
                    parent_id,
                    entry.season_no,
                    entry.episode_no,
                    &entry.title,
                    entry.original_title.as_deref(),
                    entry.year,
                    entry.overview.as_deref(),
                    entry.rating,
                    entry.duration_ms,
                    None,
                    None,
                    None,
                    entry.poster_path.as_deref(),
                    entry.backdrop_path.as_deref(),
                    entry.resolution_badge.as_deref(),
                    entry.hdr_badge.as_deref(),
                    entry.video_codec.as_deref(),
                    now,
                )?;

                if entry.external_id.trim().is_empty() {
                    continue;
                }

                let existing_file: Option<i64> = tx
                    .query_row(
                        "SELECT id FROM media_file WHERE source_id = ?1 AND path = ?2",
                        params![source_id.0, entry.external_id],
                        |r| r.get(0),
                    )
                    .optional()
                    .db()?;
                let file_id = if let Some(fid) = existing_file {
                    tx.execute(
                        "UPDATE media_file
                         SET size = ?1, mtime_ms = ?2, container = ?3, duration_ms = ?4,
                             video_codec = ?5, last_seen_at = ?6
                         WHERE id = ?7",
                        params![
                            entry.size_bytes.min(i64::MAX as u64) as i64,
                            now,
                            entry.container,
                            entry.duration_ms.min(i64::MAX as u64) as i64,
                            entry.video_codec,
                            now,
                            fid,
                        ],
                    )
                    .db()?;
                    stats.updated += 1;
                    fid
                } else {
                    tx.execute(
                        "INSERT INTO media_file
                         (source_id, path, size, mtime_ms, container, duration_ms, video_codec, hdr_type, last_seen_at)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
                        params![
                            source_id.0,
                            entry.external_id,
                            entry.size_bytes.min(i64::MAX as u64) as i64,
                            now,
                            entry.container,
                            entry.duration_ms.min(i64::MAX as u64) as i64,
                            entry.video_codec,
                            "sdr",
                            now,
                        ],
                    )
                    .db()?;
                    stats.added += 1;
                    tx.last_insert_rowid()
                };

                tx.execute("DELETE FROM media_stream WHERE file_id = ?1", params![file_id])
                    .db()?;
                for stream in &entry.streams {
                    insert_stream(&tx, file_id, stream)?;
                }
                link_item_file(
                    &tx,
                    item_id,
                    file_id,
                    entry.resolution_badge.as_deref().unwrap_or(""),
                )?;
                if source_is_nsfw {
                    tx.execute(
                        "UPDATE media_item SET is_nsfw = 1, updated_at = ?1 WHERE id = ?2",
                        params![now, item_id],
                    )
                    .db()?;
                    if let Some(pid) = parent_id {
                        tx.execute(
                            "UPDATE media_item SET is_nsfw = 1, updated_at = ?1 WHERE id = ?2",
                            params![now, pid],
                        )
                        .db()?;
                    }
                }
                reconcile_server_favorite(&tx, item_id, &entry, now)?;
                reconcile_server_watch_progress(&tx, &entry, now)?;
            }

            tx.commit().db()?;
            Ok(stats)
        })
        .await
    }
}

fn latest_local_hlc_ms(conn: &Connection, entity: EntityKind, entity_id: &str) -> Result<i64> {
    let mut stmt = conn
        .prepare("SELECT hlc FROM sync_field_state WHERE entity = ?1 AND entity_id = ?2")
        .db()?;
    let rows = stmt
        .query_map(params![entity.as_str(), entity_id], |r| {
            r.get::<_, String>(0)
        })
        .db()?;
    let mut max_ms = 0i64;
    for row in rows {
        let raw = row.db()?;
        if let Some(hlc) = Hlc::parse(&raw) {
            max_ms = max_ms.max(hlc.wall_ms);
        }
    }
    Ok(max_ms)
}

fn reconcile_server_favorite(
    conn: &Connection,
    item_id: i64,
    entry: &ServerMediaEntry,
    now: i64,
) -> Result<()> {
    let Some(remote_fav) = entry.is_favorite else {
        return Ok(());
    };
    let remote_ts = entry.last_played_at_ms.unwrap_or(0);
    let local_hlc_ms = latest_local_hlc_ms(conn, EntityKind::TrackState, &entry.uid)?;
    if local_hlc_ms > 0 && (remote_ts == 0 || local_hlc_ms > remote_ts) {
        return Ok(());
    }
    conn.execute(
        "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE id = ?3",
        params![i32::from(remote_fav), now, item_id],
    )
    .db()?;
    Ok(())
}

fn reconcile_server_watch_progress(
    conn: &Connection,
    entry: &ServerMediaEntry,
    now: i64,
) -> Result<()> {
    if entry.played.is_none() && entry.playback_position_ms.is_none() {
        return Ok(());
    }
    let remote_watched = entry.played.unwrap_or(false);
    let remote_pos = entry.playback_position_ms.unwrap_or(0) as i64;
    let remote_ts = entry.last_played_at_ms.unwrap_or(0);
    let item_dur = entry.duration_ms.min(i64::MAX as u64) as i64;

    let existing: Option<(i64, i64, i32, i64, i64)> = conn
        .query_row(
            "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at
             FROM watch_progress WHERE item_uid = ?1",
            params![entry.uid],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
        )
        .optional()
        .db()?;

    let local_hlc_ms = latest_local_hlc_ms(conn, EntityKind::WatchProgress, &entry.uid)?;

    match existing {
        None => {
            if !remote_watched && remote_pos <= 0 {
                return Ok(());
            }
            let eff_pos = if remote_watched && remote_pos == 0 {
                item_dur
            } else {
                remote_pos
            };
            let eff_ts = if remote_ts > 0 { remote_ts } else { now };
            let plays = if remote_watched { 1i64 } else { 0i64 };
            conn.execute(
                "INSERT INTO watch_progress
                 (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                  sub_offset_ms, audio_offset_ms)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0, 0)",
                params![
                    entry.uid,
                    eff_pos,
                    item_dur,
                    i32::from(remote_watched),
                    plays,
                    eff_ts,
                ],
            )
            .db()?;
        }
        Some((local_pos, local_dur, local_watched_i, local_plays, local_last_played)) => {
            let local_watched = local_watched_i != 0;
            let effective_local_ts = local_last_played.max(local_hlc_ms);
            let eff_dur = local_dur.max(item_dur);

            if remote_ts > 0 {
                // Respect newer local timestamp / HLC
                if remote_ts < effective_local_ts {
                    return Ok(());
                }
                let eff_pos = if remote_watched && remote_pos == 0 {
                    eff_dur
                } else {
                    remote_pos
                };
                let eff_plays = if remote_watched {
                    local_plays.max(1)
                } else {
                    local_plays
                };
                conn.execute(
                    "UPDATE watch_progress
                     SET position_ms = ?1, duration_ms = ?2, is_watched = ?3,
                         play_count = ?4, last_played_at = ?5
                     WHERE item_uid = ?6",
                    params![
                        eff_pos,
                        eff_dur,
                        i32::from(remote_watched),
                        eff_plays,
                        remote_ts,
                        entry.uid,
                    ],
                )
                .db()?;
            } else {
                // Remote has no timestamp: never wipe newer local state, only monotonically advance
                if local_hlc_ms > 0 {
                    return Ok(());
                }
                if remote_watched && !local_watched {
                    let eff_pos = if remote_pos > 0 { remote_pos } else { eff_dur };
                    conn.execute(
                        "UPDATE watch_progress
                         SET position_ms = ?1, duration_ms = ?2, is_watched = 1,
                             play_count = MAX(play_count, 1), last_played_at = MAX(last_played_at, ?3)
                         WHERE item_uid = ?4",
                        params![eff_pos, eff_dur, now, entry.uid],
                    )
                    .db()?;
                } else if !local_watched && remote_pos > local_pos {
                    conn.execute(
                        "UPDATE watch_progress
                         SET position_ms = ?1, duration_ms = ?2, last_played_at = MAX(last_played_at, ?3)
                         WHERE item_uid = ?4",
                        params![remote_pos, eff_dur, now, entry.uid],
                    )
                    .db()?;
                }
            }
        }
    }
    Ok(())
}

fn find_item_id_by_uid(conn: &Connection, uid: &str) -> Result<Option<i64>> {
    conn.query_row(
        "SELECT id FROM media_item WHERE uid = ?1",
        params![uid],
        |r| r.get(0),
    )
    .optional()
    .db()
}

impl Library {
    /// 按跨设备 uid 查询本地条目 ID。
    pub async fn find_item_id_by_uid(&self, uid: String) -> Result<Option<i64>> {
        self.read(move |conn| {
            conn.query_row(
                "SELECT id FROM media_item WHERE uid = ?1",
                params![uid],
                |r| r.get::<_, i64>(0),
            )
            .optional()
            .db()
        })
        .await
    }
}
