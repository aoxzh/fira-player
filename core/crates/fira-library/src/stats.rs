// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 观影统计报表与分档案观影历史时间线分析（H1 家庭档案隔离 + F3 深度统计与热力图）。

use crate::db::DbResultExt;
use crate::profiles::{
    item_allowed_for_profile_in_db, load_profile_by_id, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use crate::Library;
use fira_types::{now_ms, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::types::Value;
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

/// 观影与片库统计总览。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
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

/// 单日观影活跃桶（供 12 周观影热力图渲染）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DailyWatchActivity {
    /// UTC 日期（`YYYY-MM-DD`）。
    pub date: String,
    /// 当日估算观影时长（毫秒）。
    pub watch_ms: u64,
    /// 当日播放/完成的条目数。
    pub items_count: u32,
}

/// 按月聚合的观影时长柱状图桶。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MonthlyWatchBucket {
    /// 年月标识（`YYYY-MM`）。
    pub month: String,
    /// 当月估算观影时长（毫秒）。
    pub watch_ms: u64,
    /// 当月观看条目数。
    pub items_count: u32,
}

/// 分类统计分布桶（类型 / 年代 / 视频编码 / HDR 规格）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StatBreakdownBucket {
    /// 展示标签。
    pub label: String,
    /// 命中条目数。
    pub count: u64,
}

/// 观影历史时间线单条记录（含精确观看时间、播放次数与进度百分比）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WatchHistoryEntry {
    /// 影视条目摘要。
    pub item: MediaItemSummary,
    /// 最近一次播放时间（Unix 毫秒）。
    pub last_played_at: i64,
    /// 累计播放次数。
    pub play_count: u32,
    /// 播放进度百分比（`0.0..=100.0`）。
    pub progress_percent: f32,
}

/// 分档案完整观影分析与历史时间线快照（F3）。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct DetailedViewingStats {
    /// 当前统计归属的家庭档案 ID。
    pub profile_id: i64,
    /// 当前统计归属的家庭档案显示名。
    pub profile_name: String,
    /// 基础统计总览。
    pub summary: ViewingStats,
    /// 最近 `days` 天每日观影热力图序列（按日期升序，连续补零）。
    pub daily_activity: Vec<DailyWatchActivity>,
    /// 最近 6 个月观影时长序列（按月份升序）。
    pub monthly_watch_ms: Vec<MonthlyWatchBucket>,
    /// 热门类型分布（最多 8 项）。
    pub top_genres: Vec<StatBreakdownBucket>,
    /// 影片年代分布（如 `2020s`、`2010s`）。
    pub decades: Vec<StatBreakdownBucket>,
    /// 视频编码分布（如 `HEVC`、`H.264`、`AV1`、`VP9`）。
    pub codecs: Vec<StatBreakdownBucket>,
    /// 动态范围规格分布（`Dolby Vision` / `HDR10+` / `HDR10` / `HLG` / `SDR`）。
    pub hdr_formats: Vec<StatBreakdownBucket>,
    /// 按最近播放倒序的观影历史时间线。
    pub watch_history: Vec<WatchHistoryEntry>,
    /// 当前连续观影天数（自今日/昨日起算）。
    pub current_streak_days: u32,
    /// 统计窗口内最长连续观影天数。
    pub longest_streak_days: u32,
}

/// Howard Hinnant civil-from-days algorithm (UTC `YYYY-MM-DD`, zero deps, panic-free).
fn unix_days_to_ymd(days_since_epoch: i64) -> (i32, u32, u32) {
    let z = days_since_epoch + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = y + if m <= 2 { 1 } else { 0 };
    (year as i32, m as u32, d as u32)
}

fn format_ymd(days_since_epoch: i64) -> String {
    let (y, m, d) = unix_days_to_ymd(days_since_epoch);
    format!("{y:04}-{m:02}-{d:02}")
}

fn format_ym(year: i32, month: u32) -> String {
    format!("{year:04}-{month:02}")
}

fn normalize_codec_label(raw: Option<&str>) -> String {
    let s = raw.unwrap_or("").trim().to_ascii_lowercase();
    if s.is_empty() {
        return "Other".to_string();
    }
    if s.contains("hevc") || s.contains("265") || s.contains("hvc1") || s.contains("hev1") {
        "HEVC".to_string()
    } else if s.contains("av1") || s.contains("av01") {
        "AV1".to_string()
    } else if s.contains("264") || s.contains("avc") {
        "H.264".to_string()
    } else if s.contains("vp9") || s.contains("vp09") {
        "VP9".to_string()
    } else if s.contains("mpeg2") {
        "MPEG-2".to_string()
    } else {
        s.to_ascii_uppercase()
    }
}

fn normalize_hdr_label(raw: Option<&str>) -> String {
    let s = raw.unwrap_or("").trim().to_ascii_lowercase();
    if s.is_empty() || s == "sdr" {
        "SDR".to_string()
    } else if s == "dv" || s.contains("dolby") || s.contains("dovi") || s.contains("dv/") {
        "Dolby Vision".to_string()
    } else if s.contains("hdr10+") || s.contains("hdr10plus") {
        "HDR10+".to_string()
    } else if s.contains("hlg") {
        "HLG".to_string()
    } else if s.contains("hdr") {
        "HDR10".to_string()
    } else {
        "SDR".to_string()
    }
}

fn decade_label(year: i32) -> String {
    if year < 1970 {
        "Classic (<1970)".to_string()
    } else {
        let dec = (year / 10) * 10;
        format!("{dec}s")
    }
}

fn map_summary_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<MediaItemSummary> {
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
}

struct ProgressRowData {
    summary: MediaItemSummary,
    progress_duration_ms: u64,
    play_count: u32,
    last_played_at: i64,
    overlay_json: String,
}

fn load_profile_progress_rows(
    conn: &Connection,
    profile: Option<&UserProfile>,
) -> Result<Vec<ProgressRowData>> {
    let is_member = profile.is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);
    let (sql, vals): (&str, Vec<Value>) = if is_member {
        let pid = profile.map(|p| p.id).unwrap_or(0);
        (
            "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                    mi.title, mi.original_title, mi.year, mi.overview, mi.rating,
                    mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                    mi.hdr_badge, mi.video_codec, COALESCE(pwp.position_ms, 0),
                    COALESCE(pwp.is_watched, 0), mi.is_favorite,
                    (SELECT COUNT(*) FROM media_item ch WHERE ch.parent_id = mi.id AND ch.kind = 'episode'),
                    COALESCE(pwp.duration_ms, 0), COALESCE(pwp.play_count, 0),
                    COALESCE(pwp.last_played_at, 0), COALESCE(mi.overlay_json, '')
             FROM profile_watch_progress pwp
             INNER JOIN media_item mi ON mi.uid = pwp.media_uid
             WHERE pwp.profile_id = ?1 AND COALESCE(mi.is_nsfw, 0) = 0
             ORDER BY pwp.last_played_at DESC, mi.id DESC",
            vec![Value::Integer(pid)],
        )
    } else {
        (
            "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                    mi.title, mi.original_title, mi.year, mi.overview, mi.rating,
                    mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                    mi.hdr_badge, mi.video_codec, COALESCE(wp.position_ms, 0),
                    COALESCE(wp.is_watched, 0), mi.is_favorite,
                    (SELECT COUNT(*) FROM media_item ch WHERE ch.parent_id = mi.id AND ch.kind = 'episode'),
                    COALESCE(wp.duration_ms, 0), COALESCE(wp.play_count, 0),
                    COALESCE(wp.last_played_at, 0), COALESCE(mi.overlay_json, '')
             FROM watch_progress wp
             INNER JOIN media_item mi ON mi.uid = wp.item_uid
             WHERE COALESCE(mi.is_nsfw, 0) = 0
             ORDER BY wp.last_played_at DESC, mi.id DESC",
            Vec::new(),
        )
    };

    let needs_rating = profile.is_some_and(|p| p.is_kids || p.max_rating.is_some());
    let mut stmt = conn.prepare(sql).db()?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(vals.iter()), |r| {
            Ok(ProgressRowData {
                summary: map_summary_row(r)?,
                progress_duration_ms: r.get::<_, i64>(21)?.max(0) as u64,
                play_count: r.get::<_, i64>(22)?.max(0) as u32,
                last_played_at: r.get::<_, i64>(23)?,
                overlay_json: r.get(24)?,
            })
        })
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        let entry = row.db()?;
        if let Some(prof) = profile {
            if needs_rating
                && !item_allowed_for_profile_in_db(
                    conn,
                    prof,
                    entry.summary.id.0,
                    entry.summary.parent_id.map(|p| p.0),
                    &entry.overlay_json,
                )?
            {
                continue;
            }
        }
        out.push(entry);
    }
    Ok(out)
}

fn estimated_watch_ms(row: &ProgressRowData) -> u64 {
    let eff_dur = if row.progress_duration_ms > 0 {
        row.progress_duration_ms
    } else {
        row.summary.duration_ms
    };
    if row.summary.is_watched && eff_dur > 0 {
        eff_dur.saturating_mul(u64::from(row.play_count.max(1)))
    } else {
        row.summary.position_ms
    }
}

struct ComputedStatsBundle {
    summary: ViewingStats,
    progress_rows: Vec<ProgressRowData>,
    top_genres: Vec<StatBreakdownBucket>,
    decades: Vec<StatBreakdownBucket>,
    codecs: Vec<StatBreakdownBucket>,
    hdr_formats: Vec<StatBreakdownBucket>,
}

fn compute_viewing_stats_in_conn(
    conn: &Connection,
    profile: Option<&UserProfile>,
    recent_limit: u32,
) -> Result<ComputedStatsBundle> {
    let limit = recent_limit.clamp(1, 50) as usize;
    let needs_rating = profile.is_some_and(|p| p.is_kids || p.max_rating.is_some());

    // Scan non-NSFW catalog rows once so counts, 4K/HDR, decades, codecs, and genre breakdowns stay 100% consistent under Kids/rating filters.
    let mut total_movies = 0u64;
    let mut total_series = 0u64;
    let mut total_episodes = 0u64;
    let mut favorite_count = 0u64;
    let mut uhd_4k_count = 0u64;
    let mut hdr_count = 0u64;

    let mut allowed_top_ids: HashMap<i64, bool> = HashMap::new();
    let mut decade_counts: BTreeMap<String, u64> = BTreeMap::new();
    let mut codec_counts: BTreeMap<String, u64> = BTreeMap::new();
    let mut hdr_counts: BTreeMap<String, u64> = BTreeMap::new();

    {
        let mut stmt = conn
            .prepare(
                "SELECT id, kind, parent_id, year, resolution_badge, hdr_badge, video_codec,
                        is_favorite, COALESCE(overlay_json, '')
                 FROM media_item
                 WHERE COALESCE(is_nsfw, 0) = 0",
            )
            .db()?;
        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, Option<i64>>(2)?,
                    r.get::<_, Option<i32>>(3)?,
                    r.get::<_, Option<String>>(4)?,
                    r.get::<_, Option<String>>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, i32>(7)? != 0,
                    r.get::<_, String>(8)?,
                ))
            })
            .db()?;

        for row in rows {
            let (id, kind, parent_id, year, res_badge, hdr_badge, codec, is_fav, overlay_json) =
                row.db()?;
            if let Some(prof) = profile {
                if needs_rating
                    && !item_allowed_for_profile_in_db(conn, prof, id, parent_id, &overlay_json)?
                {
                    if parent_id.is_none() {
                        allowed_top_ids.insert(id, false);
                    }
                    continue;
                }
            }
            if parent_id.is_none() {
                allowed_top_ids.insert(id, true);
            }
            if is_fav {
                favorite_count += 1;
            }
            match kind.as_str() {
                "movie" => total_movies += 1,
                "series" => total_series += 1,
                "episode" => total_episodes += 1,
                _ => {}
            }
            if matches!(kind.as_str(), "movie" | "series") {
                if res_badge
                    .as_deref()
                    .map(str::trim)
                    .is_some_and(|b| b.eq_ignore_ascii_case("4K") || b.eq_ignore_ascii_case("8K"))
                {
                    uhd_4k_count += 1;
                }
                if hdr_badge
                    .as_deref()
                    .map(str::trim)
                    .is_some_and(|b| !b.is_empty() && !b.eq_ignore_ascii_case("sdr"))
                {
                    hdr_count += 1;
                }
                if let Some(y) = year.filter(|&y| (1900..=2100).contains(&y)) {
                    *decade_counts.entry(decade_label(y)).or_insert(0) += 1;
                }
                *codec_counts
                    .entry(normalize_codec_label(codec.as_deref()))
                    .or_insert(0) += 1;
                *hdr_counts
                    .entry(normalize_hdr_label(hdr_badge.as_deref()))
                    .or_insert(0) += 1;
            }
        }
    }

    // Top genres among allowed top-level items
    let mut genre_counts: BTreeMap<String, u64> = BTreeMap::new();
    {
        let mut stmt = conn
            .prepare(
                "SELECT g.name, mg.item_id
                 FROM media_genre mg
                 INNER JOIN genre g ON g.id = mg.genre_id
                 INNER JOIN media_item mi ON mi.id = mg.item_id
                 WHERE mi.kind IN ('movie', 'series', 'other')
                   AND mi.parent_id IS NULL
                   AND COALESCE(mi.is_nsfw, 0) = 0",
            )
            .db()?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))
            .db()?;
        for row in rows {
            let (name, mid) = row.db()?;
            if !needs_rating || allowed_top_ids.get(&mid).copied().unwrap_or(false) {
                *genre_counts.entry(name).or_insert(0) += 1;
            }
        }
    }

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

    let progress_rows = load_profile_progress_rows(conn, profile)?;
    let mut watched_count = 0u64;
    let mut total_watch_ms = 0u64;
    let mut recent_watched = Vec::new();
    for row in &progress_rows {
        if row.summary.is_watched {
            watched_count += 1;
        }
        total_watch_ms = total_watch_ms.saturating_add(estimated_watch_ms(row));
        if row.last_played_at > 0 && recent_watched.len() < limit {
            recent_watched.push(row.summary.clone());
        }
    }

    let mut top_genres: Vec<StatBreakdownBucket> = genre_counts
        .into_iter()
        .map(|(label, count)| StatBreakdownBucket { label, count })
        .collect();
    top_genres.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.label.cmp(&b.label)));
    top_genres.truncate(8);

    let mut decades: Vec<StatBreakdownBucket> = decade_counts
        .into_iter()
        .map(|(label, count)| StatBreakdownBucket { label, count })
        .collect();
    decades.sort_by(|a, b| b.label.cmp(&a.label));

    let mut codecs: Vec<StatBreakdownBucket> = codec_counts
        .into_iter()
        .map(|(label, count)| StatBreakdownBucket { label, count })
        .collect();
    codecs.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.label.cmp(&b.label)));

    let mut hdr_formats: Vec<StatBreakdownBucket> = hdr_counts
        .into_iter()
        .map(|(label, count)| StatBreakdownBucket { label, count })
        .collect();
    hdr_formats.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.label.cmp(&b.label)));

    let summary = ViewingStats {
        total_movies,
        total_series,
        total_episodes,
        watched_count,
        favorite_count,
        total_watch_ms,
        total_library_bytes: total_library_bytes.max(0) as u64,
        uhd_4k_count,
        hdr_count,
        recent_watched,
    };

    Ok(ComputedStatsBundle {
        summary,
        progress_rows,
        top_genres,
        decades,
        codecs,
        hdr_formats,
    })
}

impl Library {
    /// 聚合片库规模、观影时长、4K/HDR 占比与最近观看记录（默认主档案视图）。
    pub async fn viewing_stats(&self, recent_limit: u32) -> Result<ViewingStats> {
        self.viewing_stats_for_profile(None, recent_limit).await
    }

    /// 按家庭档案聚合观影统计总览（成员档案读 `profile_watch_progress` 并强制分级过滤）。
    pub async fn viewing_stats_for_profile(
        &self,
        profile_id: Option<i64>,
        recent_limit: u32,
    ) -> Result<ViewingStats> {
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let bundle = compute_viewing_stats_in_conn(conn, profile.as_ref(), recent_limit)?;
            Ok(bundle.summary)
        })
        .await
    }

    /// 生成分档案深度观影分析快照（12 周热力图、月度观影时长、类型/年代/编码/HDR 分布与观影历史时间线）。
    pub async fn viewing_stats_detailed(
        &self,
        profile_id: Option<i64>,
        days: u32,
        history_limit: u32,
    ) -> Result<DetailedViewingStats> {
        let window_days = i64::from(days.clamp(7, 365));
        let hist_cap = history_limit.clamp(1, 200) as usize;
        let now = now_ms();
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let ComputedStatsBundle {
                summary,
                progress_rows,
                top_genres,
                decades,
                codecs,
                hdr_formats,
            } = compute_viewing_stats_in_conn(conn, profile.as_ref(), hist_cap as u32)?;

            let today_day = now / 86_400_000;
            let start_day = today_day - (window_days - 1);

            let mut daily_map: BTreeMap<i64, (u64, u32)> = BTreeMap::new();
            let mut monthly_map: BTreeMap<String, (u64, u32)> = BTreeMap::new();

            // Pre-seed last 6 months (inclusive of current month)
            let (cur_y, cur_m, _) = unix_days_to_ymd(today_day);
            let mut month_keys: Vec<String> = Vec::with_capacity(6);
            for offset in (0..6).rev() {
                let total_months = cur_y * 12 + (cur_m as i32 - 1) - offset;
                let y = total_months.div_euclid(12);
                let m = (total_months.rem_euclid(12) + 1) as u32;
                let key = format_ym(y, m);
                monthly_map.insert(key.clone(), (0, 0));
                month_keys.push(key);
            }

            let mut watch_history = Vec::new();
            for row in &progress_rows {
                if row.last_played_at <= 0 {
                    continue;
                }
                let watch_ms = estimated_watch_ms(row);
                let day_idx = row.last_played_at / 86_400_000;
                if day_idx >= start_day && day_idx <= today_day {
                    let e = daily_map.entry(day_idx).or_insert((0, 0));
                    e.0 = e.0.saturating_add(watch_ms);
                    e.1 = e.1.saturating_add(1);
                }
                let (y, m, _) = unix_days_to_ymd(day_idx);
                let ym = format_ym(y, m);
                if let Some(bucket) = monthly_map.get_mut(&ym) {
                    bucket.0 = bucket.0.saturating_add(watch_ms);
                    bucket.1 = bucket.1.saturating_add(1);
                }

                if watch_history.len() < hist_cap {
                    let eff_dur = if row.progress_duration_ms > 0 {
                        row.progress_duration_ms
                    } else {
                        row.summary.duration_ms
                    };
                    let progress_percent = if row.summary.is_watched {
                        100.0
                    } else if eff_dur > 0 {
                        ((row.summary.position_ms as f64 / eff_dur as f64) * 100.0)
                            .clamp(0.0, 100.0) as f32
                    } else {
                        0.0
                    };
                    watch_history.push(WatchHistoryEntry {
                        item: row.summary.clone(),
                        last_played_at: row.last_played_at,
                        play_count: row.play_count,
                        progress_percent,
                    });
                }
            }

            let mut daily_activity = Vec::with_capacity(window_days as usize);
            let mut longest_streak = 0u32;
            let mut run = 0u32;
            for d in start_day..=today_day {
                let (watch_ms, items_count) = daily_map.get(&d).copied().unwrap_or((0, 0));
                if items_count > 0 {
                    run += 1;
                    if run > longest_streak {
                        longest_streak = run;
                    }
                } else {
                    run = 0;
                }
                daily_activity.push(DailyWatchActivity {
                    date: format_ymd(d),
                    watch_ms,
                    items_count,
                });
            }

            // Current streak counts backwards from today (or yesterday if today has no activity yet).
            let mut current_streak = 0u32;
            let mut cursor = if daily_map.get(&today_day).is_some_and(|v| v.1 > 0) {
                today_day
            } else {
                today_day - 1
            };
            while cursor >= start_day && daily_map.get(&cursor).is_some_and(|v| v.1 > 0) {
                current_streak += 1;
                cursor -= 1;
            }

            let monthly_watch_ms: Vec<MonthlyWatchBucket> = month_keys
                .into_iter()
                .map(|month| {
                    let (watch_ms, items_count) =
                        monthly_map.get(&month).copied().unwrap_or((0, 0));
                    MonthlyWatchBucket {
                        month,
                        watch_ms,
                        items_count,
                    }
                })
                .collect();

            Ok(DetailedViewingStats {
                profile_id: profile.as_ref().map(|p| p.id).unwrap_or(0),
                profile_name: profile
                    .as_ref()
                    .map(|p| p.name.clone())
                    .unwrap_or_else(|| "Owner".to_string()),
                summary,
                daily_activity,
                monthly_watch_ms,
                top_genres,
                decades,
                codecs,
                hdr_formats,
                watch_history,
                current_streak_days: current_streak,
                longest_streak_days: longest_streak,
            })
        })
        .await
    }

    /// 从指定家庭档案的观影历史中移除单条记录（不影响媒体库文件与其他档案）。
    pub async fn remove_watch_history_entry(
        &self,
        profile_id: Option<i64>,
        item_uid: &str,
    ) -> Result<bool> {
        let uid = item_uid.trim().to_string();
        if uid.is_empty() {
            return Ok(false);
        }
        self.write(move |conn| {
            let profile = match profile_id {
                Some(pid) => Some(load_profile_by_id(conn, pid)?),
                None => None,
            };
            let is_member = profile
                .as_ref()
                .is_some_and(|p| p.uid != DEFAULT_OWNER_PROFILE_UID);
            if is_member {
                let pid = profile.as_ref().map(|p| p.id).unwrap_or(0);
                let deleted = conn
                    .execute(
                        "DELETE FROM profile_watch_progress WHERE profile_id = ?1 AND media_uid = ?2",
                        params![pid, uid],
                    )
                    .db()?;
                return Ok(deleted > 0);
            }
            let deleted_main = conn
                .execute(
                    "DELETE FROM watch_progress WHERE item_uid = ?1",
                    params![uid],
                )
                .db()?;
            let mut deleted_prof = 0usize;
            if let Some(ref prof) = profile {
                deleted_prof = conn
                    .execute(
                        "DELETE FROM profile_watch_progress WHERE profile_id = ?1 AND media_uid = ?2",
                        params![prof.id, uid],
                    )
                    .db()?;
            }
            Ok(deleted_main > 0 || deleted_prof > 0)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::profiles::{CreateProfileInput, SaveProfileProgressInput};
    use fira_scanner::{filename::parse_video_filename, NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn viewing_stats_aggregates_library_and_watch_time() {
        let tmp = std::env::temp_dir().join(format!(
            "fira_stats_test_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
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
                nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::Movie),
                    title: Some("Arrival".into()),
                    year: Some(2016),
                    genres: vec!["Sci-Fi".into(), "Drama".into()],
                    ..Default::default()
                }),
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
        let uid = items[0].uid.0.clone();
        lib.save_watch_progress(fira_types::WatchProgress {
            item_uid: uid.clone(),
            position_ms: 7_200_000,
            duration_ms: 7_200_000,
            is_watched: true,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();

        let stats = lib.viewing_stats(10).await.unwrap();
        assert_eq!(stats.total_movies, 1);
        assert_eq!(stats.watched_count, 1);
        assert_eq!(stats.uhd_4k_count, 1);
        assert_eq!(stats.hdr_count, 1);
        assert_eq!(stats.total_watch_ms, 7_200_000);
        assert_eq!(stats.recent_watched.len(), 1);

        // Detailed stats + heatmap + profile isolation
        let owner = lib.resolve_profile("owner").await.unwrap();
        let detailed = lib
            .viewing_stats_detailed(Some(owner.id), 14, 20)
            .await
            .unwrap();
        assert_eq!(detailed.daily_activity.len(), 14);
        assert_eq!(detailed.monthly_watch_ms.len(), 6);
        assert_eq!(detailed.watch_history.len(), 1);
        assert_eq!(detailed.current_streak_days, 1);
        assert!(detailed.top_genres.iter().any(|g| g.label == "Sci-Fi"));
        assert!(detailed.codecs.iter().any(|c| c.label == "HEVC"));

        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                is_kids: true,
                max_rating: Some("PG".into()),
                ..Default::default()
            })
            .await
            .unwrap();
        let kids_stats = lib
            .viewing_stats_detailed(Some(kids.id), 14, 20)
            .await
            .unwrap();
        assert_eq!(kids_stats.summary.watched_count, 0);
        assert!(kids_stats.watch_history.is_empty());

        // Member saves own history and removes it cleanly without touching owner
        lib.save_profile_progress(
            kids.id,
            SaveProfileProgressInput {
                media_uid: uid.clone(),
                position_ms: 1_800_000,
                duration_ms: 7_200_000,
                is_watched: Some(false),
                last_played_at: Some(now_ms()),
            },
        )
        .await
        .unwrap();
        let kids_after = lib
            .viewing_stats_detailed(Some(kids.id), 14, 20)
            .await
            .unwrap();
        assert_eq!(kids_after.watch_history.len(), 1);
        assert!(lib
            .remove_watch_history_entry(Some(kids.id), &uid)
            .await
            .unwrap());
        let kids_cleared = lib
            .viewing_stats_detailed(Some(kids.id), 14, 20)
            .await
            .unwrap();
        assert!(kids_cleared.watch_history.is_empty());
        assert_eq!(lib.viewing_stats(10).await.unwrap().watched_count, 1);

        let _ = std::fs::remove_file(&tmp);
    }
}
