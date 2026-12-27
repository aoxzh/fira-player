// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 观影统计报表（复用自 Lekis listening_stats）。

use crate::db::DbResultExt;
use crate::Library;
use fira_types::{MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::params;

/// 观影与片库统计总览。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ViewingStats {
    /// 电影数量。
    pub total_movies: u64,
    /// 剧集 / 番剧数量。
    pub total_series: u64,
    /// 分集总数。
    pub total_episodes: u64,
    /// 已看完条目数。
    pub watched_count: u64,
    /// 已收藏条目数。
    pub favorite_count: u64,
    /// 估算累计观影时长（毫秒：已看完取片长，在看取当前进度）。
    pub total_watch_ms: u64,
    /// 片库文件总大小（字节）。
    pub total_library_bytes: u64,
    /// 4K / 8K 超高清影片数。
    pub uhd_4k_count: u64,
    /// HDR / Dolby Vision 影片数。
    pub hdr_count: u64,
    /// 最近观看条目列表。
    pub recent_watched: Vec<MediaItemSummary>,
}

impl Library {
    /// 聚合片库规模、观影时长、4K/HDR 占比与最近观看记录。
    pub async fn viewing_stats(&self, recent_limit: u32) -> Result<ViewingStats> {
        let limit = i64::from(recent_limit.clamp(1, 50));
        self.read(move |conn| {
            let total_movies: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item WHERE kind = 'movie' AND COALESCE(is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let total_series: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item WHERE kind = 'series' AND COALESCE(is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let total_episodes: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item WHERE kind = 'episode' AND COALESCE(is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let watched_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM watch_progress wp
                     LEFT JOIN media_item mi ON mi.uid = wp.item_uid
                     WHERE wp.is_watched = 1 AND COALESCE(mi.is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let favorite_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item WHERE is_favorite = 1 AND COALESCE(is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let total_watch_ms: i64 = conn
                .query_row(
                    "SELECT COALESCE(SUM(
                        CASE
                            WHEN wp.is_watched = 1 AND wp.duration_ms > 0
                                THEN wp.duration_ms * MAX(wp.play_count, 1)
                            ELSE wp.position_ms
                        END
                     ), 0)
                     FROM watch_progress wp
                     LEFT JOIN media_item mi ON mi.uid = wp.item_uid
                     WHERE COALESCE(mi.is_nsfw, 0) = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let total_library_bytes: i64 = conn
                .query_row(
                    "SELECT COALESCE(SUM(mf.size), 0)
                     FROM media_file mf
                     LEFT JOIN source s ON s.id = mf.source_id
                     WHERE COALESCE(s.is_nsfw, 0) = 0
                       AND NOT EXISTS (
                           SELECT 1 FROM media_item_file mif
                           INNER JOIN media_item mi ON mi.id = mif.item_id
                           WHERE mif.file_id = mf.id AND COALESCE(mi.is_nsfw, 0) != 0
                       )",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let uhd_4k_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item
                     WHERE kind IN ('movie', 'series')
                       AND COALESCE(is_nsfw, 0) = 0
                       AND UPPER(COALESCE(resolution_badge, '')) IN ('4K', '8K')",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let hdr_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item
                     WHERE kind IN ('movie', 'series')
                       AND COALESCE(is_nsfw, 0) = 0
                       AND hdr_badge IS NOT NULL
                       AND TRIM(hdr_badge) != ''
                       AND LOWER(hdr_badge) != 'sdr'",
                    [],
                    |r| r.get(0),
                )
                .db()?;

            let mut stmt = conn
                .prepare(
                    "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                            mi.title, mi.original_title, mi.year, mi.overview, mi.rating,
                            mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                            mi.hdr_badge, mi.video_codec, COALESCE(wp.position_ms, 0),
                            COALESCE(wp.is_watched, 0), mi.is_favorite,
                            (SELECT COUNT(*) FROM media_item ch WHERE ch.parent_id = mi.id AND ch.kind = 'episode')
                     FROM watch_progress wp
                     JOIN media_item mi ON mi.uid = wp.item_uid
                     WHERE wp.last_played_at > 0 AND COALESCE(mi.is_nsfw, 0) = 0
                     ORDER BY wp.last_played_at DESC
                     LIMIT ?1",
                )
                .db()?;
            let rows = stmt
                .query_map(params![limit], |r| {
                    let kind_str: String = r.get(2)?;
                    Ok(MediaItemSummary {
                        id: MediaItemId(r.get(0)?),
                        uid: MediaUid(r.get(1)?),
                        kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        parent_id: r.get::<_, Option<i64>>(3)?.map(MediaItemId),
                        season_no: r.get::<_, Option<i64>>(4)?.map(|v| v.max(0) as u32),
                        episode_no: r.get::<_, Option<i64>>(5)?.map(|v| v.max(0) as u32),
                        title: r.get(6)?,
                        original_title: r.get(7)?,
                        year: r.get(8)?,
                        overview: r.get(9)?,
                        rating: r.get::<_, Option<f64>>(10)?.map(|v| v as f32),
                        duration_ms: r.get::<_, i64>(11)?.max(0) as u64,
                        poster_path: r.get(12)?,
                        backdrop_path: r.get(13)?,
                        resolution_badge: r.get(14)?,
                        hdr_badge: r.get(15)?,
                        video_codec: r.get(16)?,
                        position_ms: r.get::<_, i64>(17)?.max(0) as u64,
                        is_watched: r.get::<_, i32>(18)? != 0,
                        is_favorite: r.get::<_, i32>(19)? != 0,
                        child_count: r.get::<_, i64>(20)?.max(0) as u32,
                    })
                })
                .db()?;
            let mut recent_watched = Vec::new();
            for row in rows {
                recent_watched.push(row.db()?);
            }

            Ok(ViewingStats {
                total_movies: total_movies.max(0) as u64,
                total_series: total_series.max(0) as u64,
                total_episodes: total_episodes.max(0) as u64,
                watched_count: watched_count.max(0) as u64,
                favorite_count: favorite_count.max(0) as u64,
                total_watch_ms: total_watch_ms.max(0) as u64,
                total_library_bytes: total_library_bytes.max(0) as u64,
                uhd_4k_count: uhd_4k_count.max(0) as u64,
                hdr_count: hdr_count.max(0) as u64,
                recent_watched,
            })
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_scanner::{filename::parse_video_filename, ScannedVideo};
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn viewing_stats_aggregates_library_and_watch_time() {
        let tmp =
            std::env::temp_dir().join(format!("fira_stats_test_{}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&tmp);
        let lib = Library::open(&tmp).unwrap();
        let src_id = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/tmp".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        lib.ingest_scanned_videos(
            src_id,
            vec![ScannedVideo {
                path: VfsPath::parse("Arrival (2016) 2160p HDR10.mkv").unwrap(),
                size: 10_000_000,
                mtime_ms: 1000,
                parsed: parse_video_filename("Arrival (2016) 2160p HDR10.mkv", None),
                nfo: None,
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 7_200_000,
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    video_codec: Some("hevc".into()),
                    ..VideoProbeInfo::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .unwrap();

        let items = lib.list_media(None, 10, 0).await.unwrap();
        lib.save_watch_progress(fira_types::WatchProgress {
            item_uid: items[0].uid.0.clone(),
            position_ms: 3_600_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: fira_types::now_ms(),
            selected_audio_lang: None,
            selected_sub_lang: None,
            sub_offset_ms: 0,
            audio_offset_ms: 0,
        })
        .await
        .unwrap();
        lib.set_favorite(items[0].id, true).await.unwrap();

        let stats = lib.viewing_stats(10).await.unwrap();
        assert_eq!(stats.total_movies, 1);
        assert_eq!(stats.uhd_4k_count, 1);
        assert_eq!(stats.hdr_count, 1);
        assert_eq!(stats.favorite_count, 1);
        assert_eq!(stats.total_watch_ms, 3_600_000);
        assert_eq!(stats.total_library_bytes, 10_000_000);
        assert_eq!(stats.recent_watched.len(), 1);
        assert_eq!(stats.recent_watched[0].title, "Arrival");

        let _ = std::fs::remove_file(&tmp);
    }
}
