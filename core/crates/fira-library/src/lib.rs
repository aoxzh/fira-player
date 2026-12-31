// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player 影视资料库（SQLite WAL + FTS5 多语言搜索 + 观影进度）。

pub mod batch_actions;
pub mod bookmarks;
pub mod collections;
pub mod credits;
pub mod custom_libraries;
pub mod db;
pub mod enrich;
pub mod intro_segments;
pub mod jellyfin_parity;
pub mod library_health;
pub mod migrations;
pub mod normalize;
pub mod nsfw;
pub mod offline;
pub mod profiles;
pub mod server_ingest;
pub mod stats;
pub mod subtitle_cache;
pub mod sync_store;
pub mod versions;

pub use batch_actions::{
    BatchLibraryActionKind, BatchLibraryActionReport, BatchLibraryActionRequest,
    MAX_BATCH_ACTION_ITEMS,
};
pub use bookmarks::{VideoBookmark, VideoBookmarkWithMedia};
pub use collections::{CollectionSummary, SmartCollectionRules};
pub use credits::{
    CreditInput, CreditRole, GenreCount, ItemCredit, LibraryFilter, LibraryKindFilter,
    LibrarySortBy, PersonCreditItem, PersonDetail, PersonSearchItem, WatchedStateFilter,
};
pub use custom_libraries::{
    normalize_folder_path, CustomLibraryFolder, CustomLibraryFolderInput, CustomLibraryInput,
    CustomLibrarySummary,
};
pub use db::Library;
/// [`Library`] 的兼容别名（对应 PRD / 资料库访问句柄命名）。
pub type LibraryDb = Library;
pub use enrich::*;
pub use fira_scanner::intro_detect::{
    IntroSegmentKind, SOURCE_CHAPTER, SOURCE_EMBY, SOURCE_JELLYFIN, SOURCE_MANUAL,
    SOURCE_SEASON_PROPAGATED,
};
pub use intro_segments::{IntroSegmentInput, IntroSegmentRecord};
pub use library_health::{
    DuplicateVideoEntry, DuplicateVideoGroup, HealthIssueItem, HealthIssueKind, HealthSummary,
    LibraryHealthReport, MediaFileRef,
};
pub use nsfw::{
    NsfwFacetCount, NsfwFacets, NsfwItemMetadata, NsfwLibraryFilter, NsfwMediaItem,
    NsfwMetadataUpdate, NsfwSortBy,
};
pub use offline::{OfflineDownloadRecord, OfflineStatus};
pub use profiles::{
    hash_profile_pin, item_allowed_for_profile, normalize_avatar_color,
    normalize_blocked_source_ids, normalize_rating_ceiling, verify_profile_pin_hash,
    ContentRatingTier, CreateProfileInput, ProfileWatchProgress, SaveProfileProgressInput,
    UpdateProfileInput, UserProfile, DEFAULT_AVATAR_COLOR, DEFAULT_OWNER_PROFILE_UID,
};
pub use server_ingest::ServerMediaEntry;
pub use stats::{
    DailyWatchActivity, DetailedViewingStats, MonthlyWatchBucket, StatBreakdownBucket,
    ViewingStats, WatchHistoryEntry,
};
pub use subtitle_cache::CachedSubtitleTranslation;
pub use sync_store::{is_local_only_setting, SyncApplySummary};
pub use versions::{pick_best_version, pick_best_version_for_network, MediaVersionEntry};

use crate::db::DbResultExt;
use crate::normalize::{fts_query, search_keys, sort_key};
use crate::sync_store::enqueue_local_op;
use fira_scanner::ScannedVideo;
use fira_sync::EntityKind;
use fira_types::*;
use rusqlite::{params, OptionalExtension};
use serde_json::json;
use std::collections::{BTreeMap, HashMap, HashSet};

/// 自动标记已看的默认进度百分比阈值（92%），本地 SQLite 与远端媒体服务器回写统一复用。
pub const WATCHED_THRESHOLD_PERCENT: u64 = 92;

/// 根据显式已看标记、当前播放位置与总时长统一计算有效已看状态（使用 `u128` 防止大时长乘法溢出）。
pub fn compute_is_watched(explicit_watched: bool, position_ms: u64, duration_ms: u64) -> bool {
    explicit_watched
        || (duration_ms > 0
            && u128::from(position_ms) * 100
                >= u128::from(duration_ms) * u128::from(WATCHED_THRESHOLD_PERCENT))
}

/// `watch_progress` 表的原始列读取元组。
pub(crate) type WatchProgressRow = (
    i64,
    i64,
    i32,
    i64,
    i64,
    Option<String>,
    Option<String>,
    i64,
    i64,
);

/// 媒体源存储信息（含扫描状态）。
#[derive(Debug, Clone, PartialEq)]
pub struct SourceRecord {
    /// 源配置。
    pub config: SourceConfig,
    /// 最近扫描时间（Unix 毫秒）。
    pub last_scanned_at: Option<i64>,
    /// 最近扫描错误。
    pub last_scan_error: Option<String>,
}

/// 影视条目的文件与轨道解析详情（供播放解析与详情页使用）。
#[derive(Debug, Clone, PartialEq)]
pub struct MediaItemDetail {
    /// 基础摘要。
    pub summary: MediaItemSummary,
    /// 子集列表（仅 `MediaKind::Series` 时返回按季集排序的单集列表）。
    pub episodes: Vec<MediaItemSummary>,
    /// 关联的源 ID。
    pub source_id: Option<SourceId>,
    /// 源内相对路径。
    pub file_path: Option<String>,
    /// 文件大小。
    pub file_size: u64,
    /// 容器格式。
    pub container: String,
    /// Dolby Vision profile identifier probed from container metadata, if available.
    pub dv_profile: Option<u8>,
    /// Dolby Vision base-layer signal compatibility ID probed from container metadata, if available.
    pub dv_compat_id: Option<u8>,
    /// 内封及外挂轨道清单。
    pub streams: Vec<MediaStreamInfo>,
}

/// 入库统计。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct IngestStats {
    /// 新增文件数。
    pub added: u64,
    /// 更新文件数。
    pub updated: u64,
    /// 本次干净全量扫描清理的已删除/重命名失效文件数。
    pub removed: u64,
}

/// 孤立影视条目与失效文件清理报告（用于启动自愈、扫库联动与手动维护）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OrphanPurgeReport {
    /// 清理的失效 `media_file` 行数（其 `source_id` 所属媒体源已不存在）。
    pub removed_dangling_files: u64,
    /// 清理的悬空 `media_item_file` 行数（指向不存在的 `file_id` 或 `item_id`）。
    pub removed_dangling_links: u64,
    /// 清理的孤立影视条目 ID（含电影、单集、剧集、NSFW 与其他）。
    pub removed_item_ids: Vec<MediaItemId>,
    /// 清理的残留 FTS5 `search_index` 行数（指向不存在的 `media_item`）。
    pub removed_dangling_fts: u64,
    /// 本次移除的离线缓存本地文件路径列表（用于核心层清理磁盘残留）。
    pub removed_offline_paths: Vec<(MediaItemId, String)>,
    /// 悬空文件被移除后仍有其他版本存活并已刷新画质徽章的条目数量。
    pub refreshed_items: u64,
}

impl OrphanPurgeReport {
    /// 本次清理是否实际移除了任何悬空/孤立记录。
    pub fn has_changes(&self) -> bool {
        self.removed_dangling_files > 0
            || self.removed_dangling_links > 0
            || !self.removed_item_ids.is_empty()
            || self.removed_dangling_fts > 0
    }
}

/// 删除媒体源后的级联清理报告（供核心层同步释放缓存、离线任务与孤立凭据）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DeletedSourceReport {
    /// 是否实际删除了源记录。
    pub source_deleted: bool,
    /// 本次被清理的媒体文件数量。
    pub removed_files: u64,
    /// 本次因无剩余关联文件而被彻底移除的影视条目 ID（含电影、单集、剧集与其他）。
    pub removed_item_ids: Vec<MediaItemId>,
    /// 本次移除的离线缓存本地文件路径列表（用于清理磁盘残留 `.part` / 视频文件）。
    pub removed_offline_paths: Vec<(MediaItemId, String)>,
    /// 若该源持有独立凭据且无其他剩余媒体源引用，则返回待清理的凭据引用键。
    pub orphan_credential_ref: Option<String>,
}

/// 单次数据库连接中打包返回的起播解析上下文（将原先 8 次串行 DB 往返合并为 1 次）。
#[derive(Debug, Clone)]
pub struct PlaybackResolutionBundle {
    /// 生效的用户档案。
    pub profile: UserProfile,
    /// 已解析到可播放实体（若入参为剧集已自动选定续播/下一集正片）的条目详情。
    pub detail: MediaItemDetail,
    /// `detail.streams` 对应的主文件 ID（当选路命中同一文件时直接复用，无需二次查轨）。
    pub primary_file_id: Option<i64>,
    /// 该条目的本地离线缓存记录（若有）。
    pub offline_download: Option<OfflineDownloadRecord>,
    /// 该条目所有已启用源的文件版本列表。
    pub versions: Vec<MediaVersionEntry>,
    /// 本次起播涉及的全部媒体源记录映射（含 `detail.source_id` 与所有 `versions` 引用的源）。
    pub sources: HashMap<SourceId, SourceRecord>,
}

type SourceRowTuple = (
    SourceId,
    String,
    String,
    String,
    String,
    Option<String>,
    String,
    bool,
    Option<String>,
    bool,
    Option<i64>,
    Option<String>,
);

fn map_source_row_tuple(row: &rusqlite::Row<'_>) -> rusqlite::Result<SourceRowTuple> {
    let id = SourceId(row.get(0)?);
    let kind_str: String = row.get(1)?;
    let name: String = row.get(2)?;
    let addresses_json: String = row.get(3)?;
    let root_path: String = row.get(4)?;
    let credential_ref: Option<String> = row.get(5)?;
    let options_json: String = row.get(6)?;
    let enabled: i32 = row.get(7)?;
    let scan_mode_raw: Option<String> = row.get(8)?;
    let is_nsfw: i32 = row.get(9)?;
    let last_scanned_at: Option<i64> = row.get(10)?;
    let last_scan_error: Option<String> = row.get(11)?;
    Ok((
        id,
        kind_str,
        name,
        addresses_json,
        root_path,
        credential_ref,
        options_json,
        enabled != 0,
        scan_mode_raw,
        is_nsfw != 0,
        last_scanned_at,
        last_scan_error,
    ))
}

fn build_source_record(t: SourceRowTuple) -> SourceRecord {
    let (
        id,
        kind_str,
        name,
        addresses_json,
        root_path,
        credential_ref,
        options_json,
        enabled,
        scan_mode_raw,
        is_nsfw,
        last_scanned_at,
        last_scan_error,
    ) = t;
    let kind = SourceKind::parse(&kind_str).unwrap_or(SourceKind::Local);
    let addresses: Vec<String> = serde_json::from_str(&addresses_json).unwrap_or_default();
    let mut options: BTreeMap<String, String> =
        serde_json::from_str(&options_json).unwrap_or_default();
    let mode = scan_mode_raw
        .as_deref()
        .and_then(SourceScanMode::parse)
        .or_else(|| {
            options
                .get(SCAN_MODE_OPTION_KEY)
                .and_then(|raw| SourceScanMode::parse(raw))
        })
        .unwrap_or(SourceScanMode::All);
    options.insert(SCAN_MODE_OPTION_KEY.to_string(), mode.as_str().to_string());
    if is_nsfw {
        options.insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
    } else {
        options.remove(IS_NSFW_OPTION_KEY);
    }
    let allow_insecure_tls = options
        .get(ALLOW_INSECURE_TLS_OPTION_KEY)
        .is_some_and(|v| v.trim().eq_ignore_ascii_case("true") || v.trim() == "1");
    SourceRecord {
        config: SourceConfig {
            id: Some(id),
            kind,
            name,
            addresses,
            root_path,
            credential_ref,
            options,
            enabled,
            allow_insecure_tls,
        },
        last_scanned_at,
        last_scan_error,
    }
}

fn load_source_by_id_in_db(
    conn: &rusqlite::Connection,
    id: SourceId,
) -> Result<Option<SourceRecord>> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, kind, name, addresses_json, root_path, credential_ref, options_json, enabled, scan_mode, COALESCE(is_nsfw, 0), last_scanned_at, last_scan_error
             FROM source WHERE id = ?1",
        )
        .db()?;
    let row = stmt
        .query_row(params![id.0], map_source_row_tuple)
        .optional()
        .db()?;
    Ok(row.map(build_source_record))
}

fn load_file_streams_in_db(
    conn: &rusqlite::Connection,
    file_id: i64,
) -> Result<Vec<MediaStreamInfo>> {
    let mut st = conn
        .prepare_cached(
            "SELECT stream_index, kind, codec, language, title, width, height, channels, is_default, is_forced, is_external, external_path
             FROM media_stream WHERE file_id = ?1 ORDER BY is_external ASC, stream_index ASC",
        )
        .db()?;
    let mapped = st
        .query_map(params![file_id], |r| {
            let kind_str: String = r.get(1)?;
            Ok(MediaStreamInfo {
                index: r.get(0)?,
                kind: StreamKind::parse(&kind_str).unwrap_or(StreamKind::Video),
                codec: r.get(2)?,
                language: r.get(3)?,
                title: r.get(4)?,
                width: r.get::<_, Option<i64>>(5)?.map(|v| v as u32),
                height: r.get::<_, Option<i64>>(6)?.map(|v| v as u32),
                channels: r.get::<_, Option<i64>>(7)?.map(|v| v as u16),
                is_default: r.get::<_, i32>(8)? != 0,
                is_forced: r.get::<_, i32>(9)? != 0,
                is_external: r.get::<_, i32>(10)? != 0,
                external_path: r.get(11)?,
            })
        })
        .db()?;
    let mut streams = Vec::new();
    for item in mapped {
        streams.push(item.db()?);
    }
    Ok(streams)
}

fn load_media_detail_for_profile_in_db(
    conn: &rusqlite::Connection,
    id: MediaItemId,
    profile: &UserProfile,
) -> Result<(MediaItemDetail, Option<i64>)> {
    let is_owner = profile.uid == DEFAULT_OWNER_PROFILE_UID;
    let profile_id = profile.id;

    let summary_sql = if is_owner {
        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                CASE
                  WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                  THEN p.position_ms
                  ELSE COALESCE(w.position_ms, 0)
                END,
                CASE
                  WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                  THEN p.is_watched
                  ELSE COALESCE(w.is_watched, 0)
                END,
                m.is_favorite,
                (SELECT COUNT(*) FROM media_item c WHERE c.parent_id = m.id AND c.kind = 'episode'),
                COALESCE(m.overlay_json, '')
         FROM media_item m
         LEFT JOIN profile_watch_progress p
           ON p.media_uid = m.uid AND p.profile_id = ?2
         LEFT JOIN watch_progress w
           ON w.item_uid = m.uid
         WHERE m.id = ?1"
    } else {
        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                COALESCE(p.position_ms, 0), COALESCE(p.is_watched, 0), m.is_favorite,
                (SELECT COUNT(*) FROM media_item c WHERE c.parent_id = m.id AND c.kind = 'episode'),
                COALESCE(m.overlay_json, '')
         FROM media_item m
         LEFT JOIN profile_watch_progress p
           ON p.media_uid = m.uid AND p.profile_id = ?2
         WHERE m.id = ?1"
    };

    let mut stmt = conn.prepare_cached(summary_sql).db()?;
    let mut candidates =
        profiles::collect_profile_candidates(&mut stmt, params![id.0, profile_id])?;
    let cand = candidates
        .pop()
        .ok_or_else(|| FiraError::not_found(format!("media item {id} not found")))?;

    if !profiles::item_allowed_for_profile_in_db(
        conn,
        profile,
        cand.summary.id.0,
        cand.summary.parent_id.map(|p| p.0),
        &cand.overlay_json,
    )? {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            format!(
                "media item {id} is restricted for profile '{}'",
                profile.name
            ),
        ));
    }
    let summary = cand.summary;

    let ep_sql = if is_owner {
        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                CASE
                  WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                  THEN p.position_ms
                  ELSE COALESCE(w.position_ms, 0)
                END,
                CASE
                  WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                  THEN p.is_watched
                  ELSE COALESCE(w.is_watched, 0)
                END,
                m.is_favorite,
                0,
                COALESCE(m.overlay_json, '')
         FROM media_item m
         LEFT JOIN profile_watch_progress p
           ON p.media_uid = m.uid AND p.profile_id = ?2
         LEFT JOIN watch_progress w
           ON w.item_uid = m.uid
         WHERE m.parent_id = ?1
         ORDER BY CASE WHEN m.kind = 'other' THEN 1 ELSE 0 END ASC,
                  COALESCE(m.season_no, 0) ASC,
                  COALESCE(m.episode_no, 0) ASC,
                  m.sort_title ASC"
    } else {
        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                COALESCE(p.position_ms, 0), COALESCE(p.is_watched, 0), m.is_favorite,
                0,
                COALESCE(m.overlay_json, '')
         FROM media_item m
         LEFT JOIN profile_watch_progress p
           ON p.media_uid = m.uid AND p.profile_id = ?2
         WHERE m.parent_id = ?1
         ORDER BY CASE WHEN m.kind = 'other' THEN 1 ELSE 0 END ASC,
                  COALESCE(m.season_no, 0) ASC,
                  COALESCE(m.episode_no, 0) ASC,
                  m.sort_title ASC"
    };

    let mut ep_stmt = conn.prepare_cached(ep_sql).db()?;
    let ep_candidates =
        profiles::collect_profile_candidates(&mut ep_stmt, params![id.0, profile_id])?;
    let needs_filter = profile.has_item_restrictions();
    let mut episodes = Vec::with_capacity(ep_candidates.len());
    for ep_cand in ep_candidates {
        if needs_filter
            && !profiles::item_allowed_for_profile_in_db(
                conn,
                profile,
                ep_cand.summary.id.0,
                ep_cand.summary.parent_id.map(|p| p.0),
                &ep_cand.overlay_json,
            )?
        {
            continue;
        }
        episodes.push(ep_cand.summary);
    }

    let blocked_sources = profile.effective_blocked_source_ids();
    let mut file_stmt = conn
        .prepare_cached(
            "SELECT mf.id, mf.source_id, mf.path, mf.size, mf.container, mf.dv_profile, mf.dv_compat_id, s.enabled
             FROM media_item_file mif
             INNER JOIN media_file mf ON mf.id = mif.file_id
             INNER JOIN source s ON s.id = mf.source_id
             WHERE mif.item_id = ?1
             ORDER BY mif.quality_score DESC, mf.size DESC, mf.id ASC",
        )
        .db()?;
    #[allow(clippy::type_complexity)]
    let file_rows = file_stmt
        .query_map(params![id.0], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, Option<i64>>(5)?,
                r.get::<_, Option<i64>>(6)?,
                r.get::<_, i32>(7)? != 0,
            ))
        })
        .db()?;

    #[allow(clippy::type_complexity)]
    let mut selected_file: Option<(i64, i64, String, i64, String, Option<i64>, Option<i64>)> = None;
    let mut has_blocked_file = false;
    for row in file_rows {
        let (fid, sid, path, size, container, dvp, dvc, enabled) = row.db()?;
        if blocked_sources.contains(&sid) {
            has_blocked_file = true;
            continue;
        }
        if !enabled {
            continue;
        }
        if selected_file.is_none() {
            selected_file = Some((fid, sid, path, size, container, dvp, dvc));
            break;
        }
    }
    if selected_file.is_none() && has_blocked_file {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            format!(
                "media item {id} is restricted for profile '{}'",
                profile.name
            ),
        ));
    }

    let (
        primary_file_id,
        source_id,
        file_path,
        file_size,
        container,
        dv_profile,
        dv_compat_id,
        streams,
    ) = if let Some((fid, sid, path, size, container, dvp, dvc)) = selected_file {
        let streams = load_file_streams_in_db(conn, fid)?;
        (
            Some(fid),
            Some(SourceId(sid)),
            Some(path),
            size.max(0) as u64,
            container,
            dvp.and_then(|v| u8::try_from(v).ok()),
            dvc.and_then(|v| u8::try_from(v).ok()),
            streams,
        )
    } else {
        (None, None, None, 0, String::new(), None, None, Vec::new())
    };

    Ok((
        MediaItemDetail {
            summary,
            episodes,
            source_id,
            file_path,
            file_size,
            container,
            dv_profile,
            dv_compat_id,
            streams,
        },
        primary_file_id,
    ))
}

/// 为剧集自动选定起播正片单集（跳过特典，优先常规季续播中 → 最高已看下一集 → 首个未看 → 第 1 集）。
pub fn pick_series_playback_episode(episodes: &[MediaItemSummary]) -> Option<&MediaItemSummary> {
    let all_eps: Vec<&MediaItemSummary> = episodes
        .iter()
        .filter(|e| e.kind == MediaKind::Episode)
        .collect();
    if all_eps.is_empty() {
        return None;
    }
    let regular: Vec<&MediaItemSummary> = all_eps
        .iter()
        .copied()
        .filter(|e| e.season_no.unwrap_or(1) > 0)
        .collect();
    let pool = if !regular.is_empty() {
        &regular
    } else {
        &all_eps
    };

    if let Some(&in_progress) = pool.iter().find(|e| e.position_ms > 0 && !e.is_watched) {
        return Some(in_progress);
    }
    if let Some(highest_watched_idx) = pool.iter().rposition(|e| e.is_watched) {
        if let Some(&next_after_watched) = pool[highest_watched_idx + 1..]
            .iter()
            .find(|e| !e.is_watched)
        {
            return Some(next_after_watched);
        }
    }
    if let Some(&first_unwatched) = pool.iter().find(|e| !e.is_watched) {
        return Some(first_unwatched);
    }
    pool.first().copied()
}

impl Library {
    /// 新增媒体源并返回自增 [`SourceId`]。
    pub async fn add_source(&self, mut config: SourceConfig) -> Result<SourceId> {
        let scan_mode = config.scan_mode();
        config.set_scan_mode(scan_mode);
        let is_nsfw = config.is_nsfw();
        let allow_insecure_tls = config.allow_insecure_tls();
        config.set_allow_insecure_tls(allow_insecure_tls);
        self.write(move |conn| {
            let addresses = serde_json::to_string(&config.addresses)
                .map_err(|e| FiraError::invalid(e.to_string()))?;
            let options = serde_json::to_string(&config.options)
                .map_err(|e| FiraError::invalid(e.to_string()))?;
            conn.execute(
                "INSERT INTO source (kind, name, addresses_json, root_path, credential_ref, options_json, enabled, scan_mode, is_nsfw, created_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                params![
                    config.kind.as_str(),
                    config.name,
                    addresses,
                    config.root_path,
                    config.credential_ref,
                    options,
                    i32::from(config.enabled),
                    scan_mode.as_str(),
                    i32::from(is_nsfw),
                    now_ms(),
                ],
            )
            .db()?;
            Ok(SourceId(conn.last_insert_rowid()))
        })
        .await
    }

    /// 列出全部媒体源。
    pub async fn list_sources(&self) -> Result<Vec<SourceRecord>> {
        self.read(|conn| {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, kind, name, addresses_json, root_path, credential_ref, options_json, enabled, scan_mode, COALESCE(is_nsfw, 0), last_scanned_at, last_scan_error
                     FROM source ORDER BY id ASC",
                )
                .db()?;
            let rows = stmt.query_map([], map_source_row_tuple).db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(build_source_record(row.db()?));
            }
            Ok(out)
        })
        .await
    }

    /// 按主键直接读取单个媒体源（走主键索引，避免全表反序列化）。
    pub async fn get_source(&self, id: SourceId) -> Result<SourceRecord> {
        self.read(move |conn| {
            load_source_by_id_in_db(conn, id)?
                .ok_or_else(|| FiraError::not_found(format!("source {id} not found")))
        })
        .await
    }

    /// 读取指定媒体源内相对路径文件的修改时间（Unix 毫秒，未入库时返回 `None`）。
    pub async fn get_file_mtime_ms(&self, source_id: SourceId, path: &str) -> Result<Option<i64>> {
        let owned = path.to_string();
        self.read(move |conn| {
            conn.query_row(
                "SELECT mtime_ms FROM media_file WHERE source_id = ?1 AND path = ?2 LIMIT 1",
                params![source_id.0, owned],
                |r| r.get(0),
            )
            .optional()
            .db()
        })
        .await
    }

    /// 在单次只读数据库连接内解析当前激活档案（若未配置或已删除则回退 `"owner"`）。
    pub async fn get_active_or_owner_profile(
        &self,
        active_profile_setting_key: &str,
    ) -> Result<UserProfile> {
        let key = active_profile_setting_key.to_string();
        self.read(move |conn| profiles::load_active_profile_in_db(conn, &key))
            .await
    }

    /// 单次只读数据库连接内打包加载起播所需的档案、条目详情、离线缓存记录、版本与媒体源。
    pub async fn load_playback_resolution_bundle(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
        active_profile_setting_key: &str,
        include_offline_check: bool,
    ) -> Result<PlaybackResolutionBundle> {
        let key = active_profile_setting_key.to_string();
        self.read(move |conn| {
            let profile = match profile_id {
                Some(pid) => profiles::load_profile_by_id(conn, pid)?,
                None => profiles::load_active_profile_in_db(conn, &key)?,
            };
            let (mut detail, mut primary_file_id) =
                load_media_detail_for_profile_in_db(conn, item_id, &profile)?;
            if detail.summary.kind == MediaKind::Series {
                if let Some(next_ep) = pick_series_playback_episode(&detail.episodes) {
                    let (ep_detail, ep_fid) =
                        load_media_detail_for_profile_in_db(conn, next_ep.id, &profile)?;
                    detail = ep_detail;
                    primary_file_id = ep_fid;
                } else {
                    return Err(FiraError::not_found("series has no playable episodes"));
                }
            }
            let offline_download = if include_offline_check {
                offline::load_offline_download_in_db(conn, detail.summary.id)
                    .ok()
                    .flatten()
            } else {
                None
            };
            let mut versions =
                versions::list_item_versions_in_db(conn, detail.summary.id).unwrap_or_default();
            let blocked_sources = profile.effective_blocked_source_ids();
            if !blocked_sources.is_empty() {
                versions.retain(|v| !blocked_sources.contains(&v.source_id.0));
                if detail
                    .source_id
                    .is_some_and(|sid| blocked_sources.contains(&sid.0))
                {
                    if let Some(first_allowed) = versions.first() {
                        detail.source_id = Some(first_allowed.source_id);
                        detail.file_path = Some(first_allowed.path.clone());
                        detail.file_size = first_allowed.size_bytes;
                        detail.container = first_allowed.container.clone();
                        detail.dv_profile = first_allowed.dv_profile;
                        detail.dv_compat_id = first_allowed.dv_compat_id;
                        detail.streams = load_file_streams_in_db(conn, first_allowed.file_id)
                            .unwrap_or_default();
                        primary_file_id = Some(first_allowed.file_id);
                    } else {
                        return Err(FiraError::new(
                            ErrorCode::PermissionDenied,
                            format!(
                                "media item {item_id} is restricted for profile '{}'",
                                profile.name
                            ),
                        ));
                    }
                }
            }
            let mut sources: HashMap<SourceId, SourceRecord> = HashMap::new();
            for v in &versions {
                if let std::collections::hash_map::Entry::Vacant(slot) = sources.entry(v.source_id)
                {
                    if let Ok(Some(rec)) = load_source_by_id_in_db(conn, v.source_id) {
                        slot.insert(rec);
                    }
                }
            }
            if let Some(sid) = detail.source_id {
                if let std::collections::hash_map::Entry::Vacant(slot) = sources.entry(sid) {
                    if let Ok(Some(rec)) = load_source_by_id_in_db(conn, sid) {
                        slot.insert(rec);
                    }
                }
            }
            Ok(PlaybackResolutionBundle {
                profile,
                detail,
                primary_file_id,
                offline_download,
                versions,
                sources,
            })
        })
        .await
    }

    /// 更新已保存媒体源的名称、地址、根路径、凭据引用、选项、扫描模式与启用状态。
    pub async fn update_source(&self, mut config: SourceConfig) -> Result<()> {
        let id = config
            .id
            .ok_or_else(|| FiraError::invalid("update_source requires a source id"))?;
        let scan_mode = config.scan_mode();
        config.set_scan_mode(scan_mode);
        let is_nsfw = config.is_nsfw();
        let allow_insecure_tls = config.allow_insecure_tls();
        config.set_allow_insecure_tls(allow_insecure_tls);
        self.write(move |conn| {
            let addresses = serde_json::to_string(&config.addresses)
                .map_err(|e| FiraError::invalid(e.to_string()))?;
            let options = serde_json::to_string(&config.options)
                .map_err(|e| FiraError::invalid(e.to_string()))?;
            let changed = conn
                .execute(
                    "UPDATE source
                     SET kind = ?1, name = ?2, addresses_json = ?3, root_path = ?4,
                         credential_ref = ?5, options_json = ?6, enabled = ?7, scan_mode = ?8, is_nsfw = ?9
                     WHERE id = ?10",
                    params![
                        config.kind.as_str(),
                        config.name,
                        addresses,
                        config.root_path,
                        config.credential_ref,
                        options,
                        i32::from(config.enabled),
                        scan_mode.as_str(),
                        i32::from(is_nsfw),
                        id.0,
                    ],
                )
                .db()?;
            if changed == 0 {
                return Err(FiraError::not_found(format!("source {id} not found")));
            }
            Ok(())
        })
        .await
    }

    /// 持久化更新单个媒体源的扫描模式（`all` / `selected` / `on_demand`，`SRC-08`）。
    pub async fn set_source_scan_mode(&self, id: SourceId, mode: SourceScanMode) -> Result<()> {
        self.write(move |conn| {
            let options_json: Option<String> = conn
                .query_row(
                    "SELECT options_json FROM source WHERE id = ?1",
                    params![id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(options_json) = options_json else {
                return Err(FiraError::not_found(format!("source {id} not found")));
            };
            let mut options: BTreeMap<String, String> =
                serde_json::from_str(&options_json).unwrap_or_default();
            options.insert(SCAN_MODE_OPTION_KEY.to_string(), mode.as_str().to_string());
            let updated_options =
                serde_json::to_string(&options).map_err(|e| FiraError::invalid(e.to_string()))?;
            conn.execute(
                "UPDATE source SET scan_mode = ?1, options_json = ?2 WHERE id = ?3",
                params![mode.as_str(), updated_options, id.0],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 查询指定媒体源在某个相对目录下已入库的直属视频文件路径与直属子文件夹名称集合。
    ///
    /// - 返回 `(imported_files, imported_folders)`；
    /// - `imported_files` 元素为 `media_file.path` 完整相对路径；
    /// - `imported_folders` 元素为该目录下的直属子目录名（不包含父前缀）。
    pub async fn imported_in_dir(
        &self,
        source_id: SourceId,
        dir: &str,
    ) -> Result<(HashSet<String>, HashSet<String>)> {
        let norm_dir = dir.replace('\\', "/");
        let norm_dir = norm_dir.trim_matches('/').to_string();
        self.read(move |conn| {
            let mut imported_files = HashSet::new();
            let mut imported_folders = HashSet::new();

            if norm_dir.is_empty() {
                let mut stmt = conn
                    .prepare("SELECT path FROM media_file WHERE source_id = ?1")
                    .db()?;
                let rows = stmt
                    .query_map(params![source_id.0], |r| r.get::<_, String>(0))
                    .db()?;
                for row in rows {
                    let path = row.db()?;
                    if path.is_empty() {
                        continue;
                    }
                    if let Some((folder, _)) = path.split_once('/') {
                        if !folder.is_empty() {
                            imported_folders.insert(folder.to_string());
                        }
                    } else {
                        imported_files.insert(path);
                    }
                }
            } else {
                let prefix = format!("{norm_dir}/");
                // ASCII '/' (0x2F) 的下一个字节为 '0' (0x30)，在 BINARY 排序下可精确命中前缀范围并复用索引。
                let upper = format!("{norm_dir}0");
                let mut stmt = conn
                    .prepare(
                        "SELECT path FROM media_file
                         WHERE source_id = ?1 AND path >= ?2 AND path < ?3",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![source_id.0, &prefix, &upper], |r| {
                        r.get::<_, String>(0)
                    })
                    .db()?;
                for row in rows {
                    let path = row.db()?;
                    let Some(rest) = path.strip_prefix(&prefix) else {
                        continue;
                    };
                    if rest.is_empty() {
                        continue;
                    }
                    if let Some((folder, _)) = rest.split_once('/') {
                        if !folder.is_empty() {
                            imported_folders.insert(folder.to_string());
                        }
                    } else {
                        imported_files.insert(path);
                    }
                }
            }

            Ok((imported_files, imported_folders))
        })
        .await
    }

    /// 删除媒体源并原子事务级联清理其独占的影视条目、父剧集、FTS5 索引、进度、跳过区间、片单关联、演职员/类型与离线任务。
    ///
    /// 若某部影片或剧集同时存在来自其他媒体源的文件版本（多版本聚合），则仅解绑已删源的文件并保留条目及其元数据和观影进度。
    pub async fn delete_source(&self, id: SourceId) -> Result<()> {
        self.delete_source_and_report(id).await.map(|_| ())
    }

    /// 删除媒体源并返回详细的级联清理报告（供 `FiraCore` 同步释放缓存、取消离线任务与清理孤立凭据）。
    pub async fn delete_source_and_report(&self, id: SourceId) -> Result<DeletedSourceReport> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut report = DeletedSourceReport::default();

            let credential_ref: Option<String> = tx
                .query_row(
                    "SELECT credential_ref FROM source WHERE id = ?1",
                    params![id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?
                .flatten();

            let source_exists: bool = tx
                .query_row("SELECT 1 FROM source WHERE id = ?1", params![id.0], |_| {
                    Ok(())
                })
                .optional()
                .db()?
                .is_some();

            if !source_exists {
                tx.commit().db()?;
                return Ok(report);
            }

            // 1. 收集该源所有关联文件与受影响的影视条目（以及它们的父剧集 ID）。
            let mut affected_items: HashSet<i64> = HashSet::new();
            let mut affected_parents: HashSet<i64> = HashSet::new();
            {
                let mut stmt = tx
                    .prepare(
                        "SELECT DISTINCT mif.item_id, mi.parent_id
                         FROM media_item_file mif
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         LEFT JOIN media_item mi ON mi.id = mif.item_id
                         WHERE mf.source_id = ?1",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![id.0], |r| {
                        Ok((r.get::<_, i64>(0)?, r.get::<_, Option<i64>>(1)?))
                    })
                    .db()?;
                for row in rows {
                    let (item_id, parent_id) = row.db()?;
                    affected_items.insert(item_id);
                    if let Some(pid) = parent_id {
                        affected_parents.insert(pid);
                    }
                }
            }

            // 2. 显式清理该源的关联映射、音视频流、文件与源记录（即使未启用 FK 也能保证彻底清理）。
            tx.execute(
                "DELETE FROM media_item_file
                 WHERE file_id IN (SELECT id FROM media_file WHERE source_id = ?1)",
                params![id.0],
            )
            .db()?;
            tx.execute(
                "DELETE FROM media_stream
                 WHERE file_id IN (SELECT id FROM media_file WHERE source_id = ?1)",
                params![id.0],
            )
            .db()?;
            let removed_files = tx
                .execute("DELETE FROM media_file WHERE source_id = ?1", params![id.0])
                .db()?;
            let deleted_sources = tx
                .execute("DELETE FROM source WHERE id = ?1", params![id.0])
                .db()?;
            report.source_deleted = deleted_sources > 0;
            report.removed_files = removed_files as u64;

            let fp_key = format!("scanner.nfo_fingerprints.{}", id.0);
            tx.execute("DELETE FROM setting WHERE key = ?1", params![fp_key])
                .db()?;

            if let Some(cred_ref) = credential_ref
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
            {
                let still_used: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM source WHERE credential_ref = ?1",
                        params![cred_ref],
                        |r| r.get(0),
                    )
                    .db()?;
                if still_used == 0 {
                    report.orphan_credential_ref = Some(cred_ref);
                }
            }

            // 3. 清理已无任何剩余文件与子项的受影响影视条目；对跨源多版本保留条目刷新画质徽章。
            let mut deleted_item_ids: HashSet<i64> = HashSet::new();
            let mut deleted_uids: HashSet<String> = HashSet::new();
            let mut affected_person_ids: HashSet<i64> = HashSet::new();
            let mut affected_genre_ids: HashSet<i64> = HashSet::new();

            for item_id in affected_items {
                let remaining_files: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![item_id],
                        |r| r.get(0),
                    )
                    .db()?;
                let remaining_children: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                        params![item_id],
                        |r| r.get(0),
                    )
                    .db()?;

                if remaining_files == 0 && remaining_children == 0 {
                    purge_media_item_tx(
                        &tx,
                        item_id,
                        &mut deleted_item_ids,
                        &mut deleted_uids,
                        &mut affected_parents,
                        &mut affected_person_ids,
                        &mut affected_genre_ids,
                        &mut report.removed_offline_paths,
                    )?;
                } else if remaining_files > 0 {
                    refresh_surviving_item_badges_tx(&tx, item_id)?;
                }
            }

            // 4. 自底向上清理已无任何子集与直接文件的孤立父剧集/季条目。
            let mut pending_parents: Vec<i64> = affected_parents.into_iter().collect();
            let mut checked_parents: HashSet<i64> = HashSet::new();
            while let Some(parent_id) = pending_parents.pop() {
                if deleted_item_ids.contains(&parent_id) || !checked_parents.insert(parent_id) {
                    continue;
                }
                let remaining_children: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                let remaining_files: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                if remaining_children == 0 && remaining_files == 0 {
                    let mut next_parents = HashSet::new();
                    purge_media_item_tx(
                        &tx,
                        parent_id,
                        &mut deleted_item_ids,
                        &mut deleted_uids,
                        &mut next_parents,
                        &mut affected_person_ids,
                        &mut affected_genre_ids,
                        &mut report.removed_offline_paths,
                    )?;
                    for gp in next_parents {
                        if !deleted_item_ids.contains(&gp) {
                            checked_parents.remove(&gp);
                            pending_parents.push(gp);
                        }
                    }
                }
            }

            // 5-6. 清理被移除条目对应的按 UID 关联表与孤立演职员/类型标签行。
            finalize_purged_items_tx(
                &tx,
                &deleted_uids,
                &affected_person_ids,
                &affected_genre_ids,
            )?;

            let mut sorted_ids: Vec<MediaItemId> =
                deleted_item_ids.into_iter().map(MediaItemId).collect();
            sorted_ids.sort_by_key(|m| m.0);
            report.removed_item_ids = sorted_ids;

            tx.commit().db()?;
            Ok(report)
        })
        .await
    }

    /// 事务性地扫描并清理数据库内所有悬空文件记录、孤立影视条目（含电影/单集/空剧集/NSFW）、
    /// 残留 FTS5 索引与无引用的演职员/类型/观影进度记录，并对多版本存活条目刷新画质徽章。
    pub async fn purge_orphan_media(&self) -> Result<OrphanPurgeReport> {
        self.write(purge_orphan_media_conn).await
    }

    /// 事务性地清空全部用户数据表（媒体源、影片、文件、轨道、FTS5、观影进度、片单、离线任务、
    /// 演职员/类型、同步队列、设置与非 Owner 档案），同时完整保留 `_schema_migrations` 与默认
    /// `owner` 档案，确保运行中的应用无需重启即可立即重新添加源与扫库。
    pub async fn reset_all_data(&self) -> Result<()> {
        self.write(|conn| {
            let tx = conn.transaction().db()?;
            tx.execute_batch(
                "DELETE FROM media_item_file;
                 DELETE FROM media_stream;
                 DELETE FROM media_file;
                 DELETE FROM collection_item;
                 DELETE FROM collection;
                 DELETE FROM enrich_candidate;
                 DELETE FROM media_credit;
                 DELETE FROM person;
                 DELETE FROM media_genre;
                 DELETE FROM genre;
                 DELETE FROM offline_download;
                 DELETE FROM search_index;
                 DELETE FROM media_item;
                 DELETE FROM custom_library_profile;
                 DELETE FROM custom_library_folder;
                 DELETE FROM custom_library;
                 DELETE FROM source;
                 DELETE FROM watch_progress;
                 DELETE FROM profile_watch_progress;
                 DELETE FROM intro_segment;
                 DELETE FROM video_bookmark;
                 DELETE FROM subtitle_translation_cache;
                 DELETE FROM sync_outbox;
                 DELETE FROM sync_field_state;
                 DELETE FROM sync_cursor;
                 DELETE FROM sync_pending_field;
                 DELETE FROM sync_collection_tombstone;
                 DELETE FROM setting;
                 DELETE FROM user_profile WHERE uid != 'owner';
                 UPDATE user_profile
                    SET name = 'Owner',
                        avatar_color = '#FF6B1A',
                        is_kids = 0,
                        max_rating = NULL,
                        pin_hash = NULL,
                        updated_at = 0
                  WHERE uid = 'owner';
                 INSERT OR IGNORE INTO user_profile (
                     uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at
                 ) VALUES (
                     'owner', 'Owner', '#FF6B1A', 0, NULL, NULL, 0, 0
                 );",
            )
            .db()?;
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 更新源的扫描状态。
    pub async fn mark_source_scanned(&self, id: SourceId, error: Option<String>) -> Result<()> {
        self.write(move |conn| {
            conn.execute(
                "UPDATE source SET last_scanned_at = ?1, last_scan_error = ?2 WHERE id = ?3",
                params![now_ms(), error, id.0],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 批量将扫描出的视频文件入库（自动归组电影与剧集/单集，更新 FTS5 索引）。
    pub async fn ingest_scanned_videos(
        &self,
        source_id: SourceId,
        videos: Vec<ScannedVideo>,
    ) -> Result<IngestStats> {
        self.ingest_scanned_videos_with_artwork(source_id, videos, HashMap::new())
            .await
    }

    /// 批量将扫描出的视频文件入库，并按映射表将侧车海报/剧照 VFS 相对路径替换为本地可读取路径。
    pub async fn ingest_scanned_videos_with_artwork(
        &self,
        source_id: SourceId,
        videos: Vec<ScannedVideo>,
        resolved_artwork: HashMap<String, String>,
    ) -> Result<IngestStats> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let now = now_ms();
            let mut stats = IngestStats::default();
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

            // 先入库电影与剧集正片单集，再入库 Jellyfin / 动漫二级目录特典，
            // 确保同批次内父影片 / 父剧集已建立并可供特典精确挂载。
            let (regular_videos, extra_videos): (Vec<ScannedVideo>, Vec<ScannedVideo>) =
                videos.into_iter().partition(|v| !v.is_extra());
            let mut ordered_videos = regular_videos;
            ordered_videos.extend(extra_videos);
            let mut newly_ingested_parents: Vec<(i64, Option<String>, String)> = Vec::new();

            for video in ordered_videos {
                let mut container = video
                    .probe
                    .as_ref()
                    .map(|p| p.container.clone())
                    .filter(|c| !c.is_empty())
                    .unwrap_or_else(|| {
                        video
                            .path
                            .as_str()
                            .rsplit_once('.')
                            .map(|(_, e)| e.to_ascii_lowercase())
                            .unwrap_or_default()
                    });
                let mut duration_ms = video.probe.as_ref().map(|p| p.duration_ms).unwrap_or(0);
                let mut video_codec = video
                    .probe
                    .as_ref()
                    .and_then(|p| p.video_codec.clone())
                    .or_else(|| video.parsed.video_codec.clone());
                let mut width = video.probe.as_ref().and_then(|p| p.width);
                let mut height = video.probe.as_ref().and_then(|p| p.height);
                let mut hdr = video
                    .probe
                    .as_ref()
                    .map(|p| p.hdr)
                    .filter(|h| *h != HdrFormat::Sdr)
                    .unwrap_or(video.parsed.hdr);
                let mut bitrate_bps = video.probe.as_ref().and_then(|p| p.bitrate_bps);
                let mut dv_profile = video.probe.as_ref().and_then(|p| p.dv_profile);
                let mut dv_compat_id = video.probe.as_ref().and_then(|p| p.dv_compat_id);
                let mut res_badge = video
                    .probe
                    .as_ref()
                    .and_then(|p| p.resolution_badge().map(str::to_string))
                    .or_else(|| video.parsed.resolution.clone());
                let mut hdr_badge = hdr.badge().map(str::to_string);

                #[allow(clippy::type_complexity)]
                let existing_file: Option<(
                    i64,
                    i64,
                    i64,
                    String,
                    i64,
                    Option<String>,
                    Option<i64>,
                    Option<i64>,
                    String,
                    Option<i64>,
                    Option<i64>,
                    Option<i64>,
                )> = tx
                    .query_row(
                        "SELECT id, size, mtime_ms, container, duration_ms, video_codec, width, height, hdr_type, bitrate_bps, dv_profile, dv_compat_id
                         FROM media_file WHERE source_id = ?1 AND path = ?2",
                        params![source_id.0, video.path.as_str()],
                        |r| {
                            Ok((
                                r.get(0)?,
                                r.get(1)?,
                                r.get(2)?,
                                r.get(3)?,
                                r.get(4)?,
                                r.get(5)?,
                                r.get(6)?,
                                r.get(7)?,
                                r.get(8)?,
                                r.get(9)?,
                                r.get(10)?,
                                r.get(11)?,
                            ))
                        },
                    )
                    .optional()
                    .db()?;

                let mut preserve_existing_embedded_streams = false;
                let file_id = if let Some((
                    fid,
                    ex_size,
                    ex_mtime,
                    ex_container,
                    ex_duration_ms,
                    ex_video_codec,
                    ex_width,
                    ex_height,
                    ex_hdr_type,
                    ex_bitrate_bps,
                    ex_dv_profile,
                    ex_dv_compat_id,
                )) = existing_file
                {
                    // 当视频文件 `(size, mtime_ms)` 未变更且本次未重探（如仅 NFO 变更触发增量刷新）时，
                    // 完整复用数据库已有的视频容器探针字段与内封轨道，避免覆盖为 None/0。
                    if video.probe.is_none()
                        && ex_size == video.size as i64
                        && ex_mtime == video.mtime_ms
                    {
                        preserve_existing_embedded_streams = true;
                        if !ex_container.is_empty() {
                            container = ex_container;
                        }
                        if ex_duration_ms > 0 {
                            duration_ms = ex_duration_ms as u64;
                        }
                        if ex_video_codec.is_some() {
                            video_codec = ex_video_codec;
                        }
                        if let Some(w) = ex_width.filter(|&v| v > 0) {
                            width = Some(w as u32);
                        }
                        if let Some(h) = ex_height.filter(|&v| v > 0) {
                            height = Some(h as u32);
                        }
                        let ex_hdr = HdrFormat::parse(&ex_hdr_type);
                        if ex_hdr != HdrFormat::Sdr {
                            hdr = ex_hdr;
                        }
                        if let Some(bps) = ex_bitrate_bps.filter(|&v| v > 0) {
                            bitrate_bps = Some(bps as u64);
                        }
                        if let Some(p) = ex_dv_profile.and_then(|v| u8::try_from(v).ok()) {
                            dv_profile = Some(p);
                        }
                        if let Some(c) = ex_dv_compat_id.and_then(|v| u8::try_from(v).ok()) {
                            dv_compat_id = Some(c);
                        }
                        let synth_probe = VideoProbeInfo {
                            width,
                            height,
                            hdr,
                            dv_profile,
                            dv_compat_id,
                            ..Default::default()
                        };
                        res_badge = synth_probe
                            .resolution_badge()
                            .map(str::to_string)
                            .or(res_badge);
                        hdr_badge = hdr.badge().map(str::to_string);
                    }
                    tx.execute(
                        "UPDATE media_file
                         SET size = ?1, mtime_ms = ?2, container = ?3, duration_ms = ?4,
                             video_codec = ?5, width = ?6, height = ?7, hdr_type = ?8,
                             bitrate_bps = ?9, dv_profile = ?10, dv_compat_id = ?11, last_seen_at = ?12
                         WHERE id = ?13",
                        params![
                            video.size as i64,
                            video.mtime_ms,
                            container,
                            duration_ms as i64,
                            video_codec,
                            width.map(i64::from),
                            height.map(i64::from),
                            hdr.as_str(),
                            bitrate_bps.map(|b| b as i64),
                            dv_profile.map(i64::from),
                            dv_compat_id.map(i64::from),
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
                         (source_id, path, size, mtime_ms, container, duration_ms, video_codec, width, height, hdr_type, bitrate_bps, dv_profile, dv_compat_id, last_seen_at)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
                        params![
                            source_id.0,
                            video.path.as_str(),
                            video.size as i64,
                            video.mtime_ms,
                            container,
                            duration_ms as i64,
                            video_codec,
                            width.map(i64::from),
                            height.map(i64::from),
                            hdr.as_str(),
                            bitrate_bps.map(|b| b as i64),
                            dv_profile.map(i64::from),
                            dv_compat_id.map(i64::from),
                            now,
                        ],
                    )
                    .db()?;
                    stats.added += 1;
                    tx.last_insert_rowid()
                };

                // 刷新该文件的内封与外挂流（仅 NFO 刷新复用旧探针时保留内封轨，仅刷新外挂字幕）
                if preserve_existing_embedded_streams {
                    tx.execute(
                        "DELETE FROM media_stream WHERE file_id = ?1 AND is_external != 0",
                        params![file_id],
                    )
                    .db()?;
                } else {
                    tx.execute("DELETE FROM media_stream WHERE file_id = ?1", params![file_id])
                        .db()?;
                    if let Some(probe) = &video.probe {
                        for s in &probe.streams {
                            insert_stream(&tx, file_id, s)?;
                        }
                    }
                }
                for s in &video.external_subtitles {
                    insert_stream(&tx, file_id, s)?;
                }

                let poster_path = video.sidecar_poster.as_ref().map(|p| {
                    resolved_artwork
                        .get(p.as_str())
                        .cloned()
                        .unwrap_or_else(|| p.as_str().to_string())
                });
                let backdrop_path = video.sidecar_backdrop.as_ref().map(|p| {
                    resolved_artwork
                        .get(p.as_str())
                        .cloned()
                        .unwrap_or_else(|| p.as_str().to_string())
                });
                let clearlogo_path = video.sidecar_clearlogo.as_ref().map(|p| {
                    resolved_artwork
                        .get(p.as_str())
                        .cloned()
                        .unwrap_or_else(|| p.as_str().to_string())
                });
                let season_poster_path = video.sidecar_season_poster.as_ref().map(|p| {
                    resolved_artwork
                        .get(p.as_str())
                        .cloned()
                        .unwrap_or_else(|| p.as_str().to_string())
                });
                let nfo_duration_ms = video
                    .nfo
                    .as_ref()
                    .and_then(|n| n.runtime_minutes)
                    .map(|m| u64::from(m) * 60_000)
                    .unwrap_or(0);
                let effective_duration_ms = if duration_ms > 0 {
                    duration_ms
                } else {
                    nfo_duration_ms
                };

                // 记录该文件此前挂载的旧条目 ID（用于重扫/NFO 升级外部 ID 时干净迁移关联，绝不残留重复卡片）
                let prev_item_ids = list_item_ids_for_file_tx(&tx, file_id)?;

                // 严格以本地 `.nfo` / Emby `.xml` 声明的媒体类型优先，覆盖文件名启发式猜测
                let nfo_kind = video.nfo.as_ref().and_then(|n| n.kind);
                let effective_is_extra = video.is_extra()
                    && !matches!(
                        nfo_kind,
                        Some(fira_scanner::NfoKind::Episode | fira_scanner::NfoKind::Movie)
                    );
                let effective_is_episode = match nfo_kind {
                    Some(fira_scanner::NfoKind::Episode) => true,
                    Some(fira_scanner::NfoKind::Movie) => false,
                    _ => {
                        !effective_is_extra
                            && (video.parsed.kind == MediaKind::Episode
                                || video.series_nfo.is_some())
                    }
                };

                // 区分特典 vs 剧集/番剧单集 vs 电影
                if effective_is_extra {
                    let extra_kind = video
                        .extra_kind()
                        .unwrap_or("bonus")
                        .trim()
                        .to_ascii_lowercase();
                    let extra_kind = if extra_kind.is_empty() {
                        "bonus".to_string()
                    } else {
                        extra_kind
                    };

                    let parent_id = resolve_extra_parent_id_tx(
                        &tx,
                        source_id.0,
                        file_id,
                        video.extra_parent_dir(),
                        video.extra_parent_title(),
                        video.parsed.year,
                        video.series_nfo.as_ref(),
                    )?;

                    let extra_title = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.title.clone())
                        .filter(|t| !t.trim().is_empty())
                        .unwrap_or_else(|| video.parsed.title.clone());
                    let extra_uid = build_extra_uid(source_id.0, video.path.as_str(), &extra_kind);
                    let extra_thumb_path = video
                        .sidecar_episode_thumb
                        .as_ref()
                        .map(|p| {
                            resolved_artwork
                                .get(p.as_str())
                                .cloned()
                                .unwrap_or_else(|| p.as_str().to_string())
                        })
                        .or_else(|| backdrop_path.clone())
                        .or_else(|| poster_path.clone());

                    let extra_id = upsert_media_item(
                        &tx,
                        &extra_uid,
                        MediaKind::Other,
                        parent_id,
                        Some(0),
                        None,
                        &extra_title,
                        video.nfo.as_ref().and_then(|n| n.original_title.as_deref()),
                        video.parsed.year,
                        video.nfo.as_ref().and_then(|n| n.overview.as_deref()),
                        video.nfo.as_ref().and_then(|n| n.rating),
                        duration_ms,
                        None,
                        None,
                        None,
                        extra_thumb_path.as_deref(),
                        extra_thumb_path.as_deref(),
                        res_badge.as_deref(),
                        hdr_badge.as_deref(),
                        video_codec.as_deref(),
                        now,
                    )?;

                    tx.execute(
                        "UPDATE media_item
                         SET kind = 'other',
                             parent_id = ?1,
                             season_no = 0,
                             extra_type = ?2,
                             updated_at = ?3
                         WHERE id = ?4",
                        params![parent_id, &extra_kind, now, extra_id],
                    )
                    .db()?;
                    // 特典不进入全局顶层 FTS5 搜索索引，避免污染电影/剧集搜索结果
                    tx.execute(
                        "DELETE FROM search_index WHERE item_id = ?1",
                        params![extra_id],
                    )
                    .db()?;

                    link_item_file(
                        &tx,
                        extra_id,
                        file_id,
                        res_badge.as_deref().unwrap_or(""),
                    )?;
                    if source_is_nsfw {
                        apply_ingested_nsfw_fields(&tx, extra_id, video.nfo.as_ref(), now)?;
                    }

                    // 清理该文件此前误归类产生的孤立独立电影/剧集条目
                    reclassify_stale_links_for_file_tx(&tx, file_id, extra_id, &prev_item_ids)?;
                } else if effective_is_episode {
                    let series_title = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.title.clone())
                        .or_else(|| video.nfo.as_ref().and_then(|n| n.show_title.clone()))
                        .unwrap_or_else(|| video.parsed.title.clone());
                    let series_orig = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.original_title.clone())
                        .or_else(|| video.parsed.secondary_title.clone());
                    let mut series_year = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.year)
                        .or(video.parsed.year);
                    let series_tmdb = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.tmdb_id)
                        .or(video.parsed.embedded_tmdb_id);
                    let series_imdb = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.imdb_id.clone())
                        .or_else(|| video.parsed.embedded_imdb_id.clone());
                    let series_bgm = video
                        .series_nfo
                        .as_ref()
                        .and_then(|n| n.bangumi_id)
                        .or(video.parsed.embedded_bangumi_id);
                    let series_uid = if let Some(tid) = series_tmdb {
                        MediaUid::from_tmdb("tv", tid)
                    } else if let Some(bid) = series_bgm {
                        MediaUid::from_bangumi(bid, None)
                    } else {
                        // BUG-NAS-2: 防止同一部剧集因某集带年份、某集无年份而分裂成多张剧集卡片。
                        let normalized_sort = sort_key(&series_title);
                        let matched_existing: Option<(String, Option<i32>)> = tx
                            .query_row(
                                "SELECT uid, year FROM media_item
                                 WHERE kind = 'series'
                                   AND tmdb_id IS NULL
                                   AND bangumi_id IS NULL
                                   AND sort_title = ?1
                                   AND (?2 IS NULL OR year IS NULL OR year = ?2)
                                 ORDER BY CASE WHEN year IS NOT NULL THEN 0 ELSE 1 END, id ASC
                                 LIMIT 1",
                                params![normalized_sort, series_year],
                                |r| Ok((r.get(0)?, r.get(1)?)),
                            )
                            .optional()
                            .db()?;
                        if let Some((existing_uid, existing_year)) = matched_existing {
                            if series_year.is_none() {
                                series_year = existing_year;
                            }
                            MediaUid(existing_uid)
                        } else {
                            MediaUid::from_metadata(
                                "series",
                                &series_title,
                                series_year,
                                None,
                                None,
                            )
                        }
                    };

                    let series_id = upsert_media_item_with_sort(
                        &tx,
                        &series_uid.0,
                        MediaKind::Series,
                        None,
                        None,
                        None,
                        &series_title,
                        series_orig.as_deref(),
                        video
                            .series_nfo
                            .as_ref()
                            .and_then(|n| n.sort_title.as_deref()),
                        series_year,
                        video.series_nfo.as_ref().and_then(|n| n.overview.as_deref()),
                        video.series_nfo.as_ref().and_then(|n| n.rating),
                        0,
                        series_tmdb,
                        series_imdb.as_deref(),
                        series_bgm,
                        poster_path.as_deref(),
                        backdrop_path.as_deref(),
                        res_badge.as_deref(),
                        hdr_badge.as_deref(),
                        video_codec.as_deref(),
                        now,
                    )?;
                    let season_no = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.season)
                        .or_else(|| video.season_nfo.as_ref().and_then(|n| n.season))
                        .or(video.parsed.season)
                        .unwrap_or(1);
                    merge_local_nfo_provenance_tx(
                        &tx,
                        series_id,
                        video.series_nfo.as_ref(),
                        poster_path.is_some(),
                        backdrop_path.is_some(),
                        clearlogo_path.as_deref(),
                        season_poster_path
                            .as_deref()
                            .map(|p| (season_no, p)),
                        video
                            .season_nfo
                            .as_ref()
                            .map(|sn| (season_no, sn)),
                        now,
                    )?;
                    if let Some(ref snfo) = video.series_nfo {
                        seed_nfo_credits_and_genres(&tx, series_id, snfo, &resolved_artwork, now)?;
                    }
                    if source_is_nsfw {
                        apply_ingested_nsfw_fields(&tx, series_id, video.series_nfo.as_ref(), now)?;
                    }

                    let episode_no = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.episode)
                        .or(video.parsed.episode)
                        .unwrap_or(1);
                    let ep_title = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.title.clone())
                        .unwrap_or_else(|| format!("S{season_no:02}E{episode_no:02} · {series_title}"));
                    let ep_uid = if let Some(tid) = series_tmdb {
                        MediaUid::from_tmdb_episode(tid, season_no, episode_no)
                    } else if let Some(bid) = series_bgm {
                        MediaUid::from_bangumi_episode(bid, season_no, episode_no)
                    } else {
                        let existing_ep_uid: Option<String> = tx
                            .query_row(
                                "SELECT uid FROM media_item
                                 WHERE kind = 'episode'
                                   AND parent_id = ?1
                                   AND season_no = ?2
                                   AND episode_no = ?3
                                 LIMIT 1",
                                params![series_id, i64::from(season_no), i64::from(episode_no)],
                                |r| r.get(0),
                            )
                            .optional()
                            .db()?;
                        if let Some(uid) = existing_ep_uid {
                            MediaUid(uid)
                        } else {
                            MediaUid::from_metadata(
                                "episode",
                                &series_title,
                                series_year,
                                Some(season_no),
                                Some(episode_no),
                            )
                        }
                    };

                    let ep_thumb_path = video
                        .sidecar_episode_thumb
                        .as_ref()
                        .map(|p| {
                            resolved_artwork
                                .get(p.as_str())
                                .cloned()
                                .unwrap_or_else(|| p.as_str().to_string())
                        })
                        .or_else(|| {
                            video.nfo.as_ref().and_then(|n| {
                                n.thumbs.iter().find_map(|t| {
                                    let trimmed = t.trim();
                                    if trimmed.is_empty() {
                                        return None;
                                    }
                                    if let Some(local) = resolved_artwork.get(trimmed) {
                                        return Some(local.clone());
                                    }
                                    if trimmed.starts_with("http://")
                                        || trimmed.starts_with("https://")
                                    {
                                        return Some(trimmed.to_string());
                                    }
                                    None
                                })
                            })
                        });

                    let ep_has_local_thumb = ep_thumb_path.as_deref().is_some_and(|p| {
                        let t = p.trim();
                        !t.is_empty()
                            && !t.starts_with("http://")
                            && !t.starts_with("https://")
                    });
                    let ep_id = upsert_media_item_with_sort(
                        &tx,
                        &ep_uid.0,
                        MediaKind::Episode,
                        Some(series_id),
                        Some(season_no),
                        Some(episode_no),
                        &ep_title,
                        video.nfo.as_ref().and_then(|n| n.original_title.as_deref()),
                        video.nfo.as_ref().and_then(|n| n.sort_title.as_deref()),
                        series_year,
                        video.nfo.as_ref().and_then(|n| n.overview.as_deref()),
                        video.nfo.as_ref().and_then(|n| n.rating),
                        effective_duration_ms,
                        video.nfo.as_ref().and_then(|n| n.tmdb_id),
                        video.nfo.as_ref().and_then(|n| n.imdb_id.as_deref()),
                        video.nfo.as_ref().and_then(|n| n.bangumi_id),
                        ep_thumb_path.as_deref(),
                        ep_thumb_path.as_deref(),
                        res_badge.as_deref(),
                        hdr_badge.as_deref(),
                        video_codec.as_deref(),
                        now,
                    )?;
                    merge_local_nfo_provenance_tx(
                        &tx,
                        ep_id,
                        video.nfo.as_ref(),
                        ep_has_local_thumb,
                        ep_has_local_thumb,
                        None,
                        None,
                        None,
                        now,
                    )?;
                    if let Some(ref enfo) = video.nfo {
                        seed_nfo_credits_and_genres(&tx, ep_id, enfo, &resolved_artwork, now)?;
                    }

                    link_item_file(&tx, ep_id, file_id, res_badge.as_deref().unwrap_or(""))?;
                    reclassify_stale_links_for_file_tx(&tx, file_id, ep_id, &prev_item_ids)?;
                    if source_is_nsfw {
                        apply_ingested_nsfw_fields(&tx, ep_id, video.nfo.as_ref(), now)?;
                    }
                    let parent_dir_hint = infer_parent_dir_for_regular_file(video.path.as_str());
                    newly_ingested_parents.push((
                        series_id,
                        parent_dir_hint,
                        sort_key(&series_title),
                    ));
                } else {
                    let title = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.title.clone())
                        .unwrap_or_else(|| video.parsed.title.clone());
                    let orig = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.original_title.clone())
                        .or_else(|| video.parsed.secondary_title.clone());
                    let year = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.year)
                        .or(video.parsed.year);
                    let tmdb_id = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.tmdb_id)
                        .or(video.parsed.embedded_tmdb_id);
                    let imdb_id = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.imdb_id.clone())
                        .or_else(|| video.parsed.embedded_imdb_id.clone());
                    let bangumi_id = video
                        .nfo
                        .as_ref()
                        .and_then(|n| n.bangumi_id)
                        .or(video.parsed.embedded_bangumi_id);
                    let uid = if let Some(tid) = tmdb_id {
                        MediaUid::from_tmdb("movie", tid)
                    } else if let Some(bid) = bangumi_id {
                        MediaUid::from_bangumi(bid, None)
                    } else if let Some(ref iid) = imdb_id {
                        MediaUid::from_imdb(iid)
                    } else {
                        MediaUid::from_metadata("movie", &title, year, None, None)
                    };

                    let movie_id = upsert_media_item_with_sort(
                        &tx,
                        &uid.0,
                        MediaKind::Movie,
                        None,
                        None,
                        None,
                        &title,
                        orig.as_deref(),
                        video.nfo.as_ref().and_then(|n| n.sort_title.as_deref()),
                        year,
                        video.nfo.as_ref().and_then(|n| n.overview.as_deref()),
                        video.nfo.as_ref().and_then(|n| n.rating),
                        effective_duration_ms,
                        tmdb_id,
                        imdb_id.as_deref(),
                        bangumi_id,
                        poster_path.as_deref(),
                        backdrop_path.as_deref(),
                        res_badge.as_deref(),
                        hdr_badge.as_deref(),
                        video_codec.as_deref(),
                        now,
                    )?;
                    merge_local_nfo_provenance_tx(
                        &tx,
                        movie_id,
                        video.nfo.as_ref(),
                        poster_path.is_some(),
                        backdrop_path.is_some(),
                        clearlogo_path.as_deref(),
                        None,
                        None,
                        now,
                    )?;
                    link_item_file(&tx, movie_id, file_id, res_badge.as_deref().unwrap_or(""))?;
                    reclassify_stale_links_for_file_tx(&tx, file_id, movie_id, &prev_item_ids)?;
                    if let Some(ref mnfo) = video.nfo {
                        seed_nfo_credits_and_genres(&tx, movie_id, mnfo, &resolved_artwork, now)?;
                    }
                    if source_is_nsfw {
                        apply_ingested_nsfw_fields(&tx, movie_id, video.nfo.as_ref(), now)?;
                    }
                    let parent_dir_hint = infer_parent_dir_for_regular_file(video.path.as_str());
                    newly_ingested_parents.push((
                        movie_id,
                        parent_dir_hint,
                        sort_key(&title),
                    ));
                }
            }

            // 若此前流式批次中已有未挂载父条目的特典（先扫到特典、后扫到正片），在此自动补挂
            if !newly_ingested_parents.is_empty() {
                reattach_unlinked_extras_tx(&tx, source_id.0, &newly_ingested_parents, now)?;
            }

            tx.commit().db()?;
            Ok(stats)
        })
        .await
    }

    /// 清理指定媒体源在一次干净全量扫描中已消失（被删除或重命名）的文件记录与孤立条目（`BUG-NAS-3`）。
    ///
    /// **断网/未挂载 NAS 安全护栏**：
    /// - 若该源原有文件数 `> 0` 且本次 `seen_paths` 为空（例如 `/mnt/nas` 未挂载为空目录），
    ///   立即拒绝清理并返回 `0`，绝不清空用户的影视库；
    /// - 删除孤立 `media_item` 时绝不删除 `watch_progress`（按 `item_uid` 独立保存，文件恢复后自动续播）。
    pub async fn prune_missing_source_paths(
        &self,
        source_id: SourceId,
        seen_paths: std::collections::HashSet<String>,
    ) -> Result<u64> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let source_exists: bool = tx
                .query_row(
                    "SELECT 1 FROM source WHERE id = ?1",
                    params![source_id.0],
                    |_| Ok(()),
                )
                .optional()
                .db()?
                .is_some();
            if !source_exists {
                return Err(FiraError::not_found(format!(
                    "source {source_id} not found"
                )));
            }
            let existing_files: Vec<(i64, String)> = {
                let mut stmt = tx
                    .prepare("SELECT id, path FROM media_file WHERE source_id = ?1")
                    .db()?;
                let rows = stmt
                    .query_map(params![source_id.0], |r| Ok((r.get(0)?, r.get(1)?)))
                    .db()?;
                let mut out = Vec::new();
                for r in rows {
                    out.push(r.db()?);
                }
                out
            };

            // 关键安全护栏：原有库非空但全量扫描返回 0 个文件时，视为未挂载/临时空目录，禁止清库。
            if !existing_files.is_empty() && seen_paths.is_empty() {
                return Ok(0);
            }

            let stale_ids: Vec<i64> = existing_files
                .into_iter()
                .filter_map(|(id, path)| (!seen_paths.contains(&path)).then_some(id))
                .collect();
            if stale_ids.is_empty() {
                return Ok(0);
            }

            let mut affected_items: std::collections::HashSet<i64> =
                std::collections::HashSet::new();
            for fid in &stale_ids {
                let mut stmt = tx
                    .prepare("SELECT item_id FROM media_item_file WHERE file_id = ?1")
                    .db()?;
                let rows = stmt.query_map(params![fid], |r| r.get::<_, i64>(0)).db()?;
                for r in rows {
                    affected_items.insert(r.db()?);
                }
                tx.execute(
                    "DELETE FROM media_item_file WHERE file_id = ?1",
                    params![fid],
                )
                .db()?;
                tx.execute("DELETE FROM media_stream WHERE file_id = ?1", params![fid])
                    .db()?;
                tx.execute("DELETE FROM media_file WHERE id = ?1", params![fid])
                    .db()?;
            }

            let mut affected_parents: std::collections::HashSet<i64> =
                std::collections::HashSet::new();
            for item_id in affected_items {
                let remaining: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![item_id],
                        |r| r.get(0),
                    )
                    .db()?;
                if remaining == 0 {
                    let parent_id: Option<i64> = tx
                        .query_row(
                            "SELECT parent_id FROM media_item WHERE id = ?1",
                            params![item_id],
                            |r| r.get(0),
                        )
                        .optional()
                        .db()?
                        .flatten();
                    if let Some(pid) = parent_id {
                        affected_parents.insert(pid);
                    }
                    tx.execute(
                        "DELETE FROM search_index WHERE item_id = ?1",
                        params![item_id],
                    )
                    .db()?;
                    tx.execute(
                        "DELETE FROM media_item WHERE id = ?1 AND kind IN ('movie', 'episode', 'other')",
                        params![item_id],
                    )
                    .db()?;
                }
            }

            for parent_id in affected_parents {
                let remaining_children: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                let remaining_files: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                if remaining_children == 0 && remaining_files == 0 {
                    tx.execute(
                        "DELETE FROM search_index WHERE item_id = ?1",
                        params![parent_id],
                    )
                    .db()?;
                    tx.execute(
                        "DELETE FROM media_item WHERE id = ?1 AND kind = 'series'",
                        params![parent_id],
                    )
                    .db()?;
                }
            }

            tx.commit().db()?;
            Ok(stale_ids.len() as u64)
        })
        .await
    }

    /// 预加载指定媒体源已入库的文件快照 `(path -> (size, mtime_ms))`，供增量扫库跳过未变更文件的探针与 NFO 读。
    pub async fn list_known_source_files(
        &self,
        source_id: SourceId,
    ) -> Result<HashMap<String, (u64, i64)>> {
        self.list_known_source_files_for_scan(source_id, false)
            .await
    }

    /// 预加载指定媒体源已入库的文件快照；当 `exclude_unprobed_dv == true`（开启容器头尾探测的增量扫描）时，
    /// 排除 `hdr_type = 'dolby_vision' AND dv_profile IS NULL` 的历史 v18 存量记录，使其在一次增量扫描中自动补齐 DV Profile。
    pub async fn list_known_source_files_for_scan(
        &self,
        source_id: SourceId,
        exclude_unprobed_dv: bool,
    ) -> Result<HashMap<String, (u64, i64)>> {
        self.read(move |conn| {
            let sql = if exclude_unprobed_dv {
                "SELECT path, size, mtime_ms FROM media_file
                 WHERE source_id = ?1
                   AND NOT (hdr_type = 'dolby_vision' AND dv_profile IS NULL)"
            } else {
                "SELECT path, size, mtime_ms FROM media_file WHERE source_id = ?1"
            };
            let mut stmt = conn.prepare(sql).db()?;
            let rows = stmt
                .query_map(params![source_id.0], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, i64>(1)?.max(0) as u64,
                        r.get::<_, i64>(2)?,
                    ))
                })
                .db()?;
            let mut map = HashMap::new();
            for row in rows {
                let (path, size, mtime_ms) = row.db()?;
                map.insert(path, (size, mtime_ms));
            }
            Ok(map)
        })
        .await
    }

    /// 预加载指定媒体源已入库的文件探测快照 `(path -> VideoProbeInfo)`，供增量扫库在仅 NFO 变更时直接复用旧探测与内封轨。
    pub async fn list_known_source_probes(
        &self,
        source_id: SourceId,
    ) -> Result<HashMap<String, VideoProbeInfo>> {
        self.list_known_source_probes_for_scan(source_id, false)
            .await
    }

    /// 预加载指定媒体源已入库的文件探测快照；当 `exclude_unprobed_dv == true` 时，
    /// 排除 `hdr_type = 'dolby_vision' AND dv_profile IS NULL` 的历史存量记录，避免 NFO 刷新或增量扫描继续复用缺失 DV Profile 的旧缓存。
    pub async fn list_known_source_probes_for_scan(
        &self,
        source_id: SourceId,
        exclude_unprobed_dv: bool,
    ) -> Result<HashMap<String, VideoProbeInfo>> {
        self.read(move |conn| {
            let file_sql = if exclude_unprobed_dv {
                "SELECT id, path, container, duration_ms, video_codec, width, height, hdr_type, bitrate_bps, dv_profile, dv_compat_id
                 FROM media_file
                 WHERE source_id = ?1
                   AND NOT (hdr_type = 'dolby_vision' AND dv_profile IS NULL)"
            } else {
                "SELECT id, path, container, duration_ms, video_codec, width, height, hdr_type, bitrate_bps, dv_profile, dv_compat_id
                 FROM media_file WHERE source_id = ?1"
            };
            let mut file_stmt = conn.prepare(file_sql).db()?;
            let mut by_file_id: HashMap<i64, (String, VideoProbeInfo)> = HashMap::new();
            let file_rows = file_stmt
                .query_map(params![source_id.0], |r| {
                    let file_id: i64 = r.get(0)?;
                    let path: String = r.get(1)?;
                    let container: String = r.get::<_, Option<String>>(2)?.unwrap_or_default();
                    let duration_ms = r.get::<_, i64>(3)?.max(0) as u64;
                    let video_codec: Option<String> = r.get(4)?;
                    let width = r.get::<_, Option<i64>>(5)?.map(|v| v.max(0) as u32);
                    let height = r.get::<_, Option<i64>>(6)?.map(|v| v.max(0) as u32);
                    let hdr_raw: String = r.get::<_, Option<String>>(7)?.unwrap_or_default();
                    let bitrate_bps = r.get::<_, Option<i64>>(8)?.map(|v| v.max(0) as u64);
                    let dv_profile = r.get::<_, Option<i64>>(9)?.and_then(|v| u8::try_from(v).ok());
                    let dv_compat_id = r
                        .get::<_, Option<i64>>(10)?
                        .and_then(|v| u8::try_from(v).ok());
                    Ok((
                        file_id,
                        path,
                        VideoProbeInfo {
                            container,
                            duration_ms,
                            video_codec,
                            width,
                            height,
                            hdr: HdrFormat::parse(&hdr_raw),
                            bitrate_bps,
                            dv_profile,
                            dv_compat_id,
                            streams: Vec::new(),
                            chapters: Vec::new(),
                        },
                    ))
                })
                .db()?;
            for row in file_rows {
                let (file_id, path, probe) = row.db()?;
                by_file_id.insert(file_id, (path, probe));
            }
            if by_file_id.is_empty() {
                return Ok(HashMap::new());
            }

            let mut stream_stmt = conn
                .prepare(
                    "SELECT ms.file_id, ms.stream_index, ms.kind, ms.codec, ms.language, ms.title,
                            ms.width, ms.height, ms.channels, ms.is_default, ms.is_forced,
                            ms.is_external, ms.external_path
                     FROM media_stream ms
                     INNER JOIN media_file mf ON mf.id = ms.file_id
                     WHERE mf.source_id = ?1 AND ms.is_external = 0
                     ORDER BY ms.file_id ASC, ms.stream_index ASC",
                )
                .db()?;
            let stream_rows = stream_stmt
                .query_map(params![source_id.0], |r| {
                    let file_id: i64 = r.get(0)?;
                    let kind_str: String = r.get(2)?;
                    Ok((
                        file_id,
                        MediaStreamInfo {
                            index: r.get(1)?,
                            kind: StreamKind::parse(&kind_str).unwrap_or(StreamKind::Video),
                            codec: r.get(3)?,
                            language: r.get(4)?,
                            title: r.get(5)?,
                            width: r.get::<_, Option<i64>>(6)?.map(|v| v.max(0) as u32),
                            height: r.get::<_, Option<i64>>(7)?.map(|v| v.max(0) as u32),
                            channels: r.get::<_, Option<i64>>(8)?.map(|v| v.max(0) as u16),
                            is_default: r.get::<_, i32>(9)? != 0,
                            is_forced: r.get::<_, i32>(10)? != 0,
                            is_external: r.get::<_, i32>(11)? != 0,
                            external_path: r.get(12)?,
                        },
                    ))
                })
                .db()?;
            for row in stream_rows {
                let (file_id, stream) = row.db()?;
                if let Some((_, probe)) = by_file_id.get_mut(&file_id) {
                    probe.streams.push(stream);
                }
            }

            let mut out = HashMap::with_capacity(by_file_id.len());
            for (_, (path, probe)) in by_file_id {
                let has_probe_data = !probe.container.is_empty()
                    || probe.duration_ms > 0
                    || probe.video_codec.is_some()
                    || !probe.streams.is_empty();
                if has_probe_data {
                    out.insert(path, probe);
                }
            }
            Ok(out)
        })
        .await
    }

    /// 一次性批量加载主档案的全部观影进度（消除 LAN Sync 的 N+1 SQLite 查询）。
    pub async fn list_all_watch_progress(&self) -> Result<HashMap<String, WatchProgress>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                            selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms
                     FROM watch_progress",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    let item_uid: String = r.get(0)?;
                    let position_ms: i64 = r.get(1)?;
                    let duration_ms: i64 = r.get(2)?;
                    let is_watched: i32 = r.get(3)?;
                    let play_count: i64 = r.get(4)?;
                    let last_played_at: i64 = r.get(5)?;
                    let selected_audio_lang: Option<String> = r.get(6)?;
                    let selected_sub_lang: Option<String> = r.get(7)?;
                    let sub_offset_ms: i64 = r.get(8)?;
                    let audio_offset_ms: i64 = r.get(9)?;
                    Ok((
                        item_uid.clone(),
                        WatchProgress {
                            item_uid,
                            position_ms: position_ms.max(0) as u64,
                            duration_ms: duration_ms.max(0) as u64,
                            is_watched: is_watched != 0,
                            play_count: play_count.max(0) as u32,
                            last_played_at,
                            selected_audio_lang,
                            selected_sub_lang,
                            sub_offset_ms: sub_offset_ms as i32,
                            audio_offset_ms: audio_offset_ms as i32,
                        },
                    ))
                })
                .db()?;
            let mut map = HashMap::new();
            for row in rows {
                let (uid, wp) = row.db()?;
                map.insert(uid, wp);
            }
            Ok(map)
        })
        .await
    }

    /// 获取「继续观看」列表（有进度且未看完，按最近播放倒序；分集缺失剧照时回退父剧集海报/背景图）。
    pub async fn list_continue_watching(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), p.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), p.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0
                     FROM media_item m
                     LEFT JOIN media_item p ON p.id = m.parent_id
                     INNER JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE w.position_ms > 0 AND w.is_watched = 0
                       AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                       AND m.is_nsfw = 0
                     ORDER BY w.last_played_at DESC
                     LIMIT ?1",
                )
                .db()?;
            let mut items = collect_summaries(&mut stmt, params![i64::from(limit)])?;
            populate_episode_counts(conn, &mut items)?;
            Ok(items)
        })
        .await
    }

    /// 列出影视条目（按类型过滤，默认仅顶层电影与剧集，严格排除挂载特典）。
    pub async fn list_media(
        &self,
        kind: Option<MediaKind>,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let mut items = if let Some(k) = kind {
                let sql = match k {
                    MediaKind::Movie | MediaKind::Series => {
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                                0
                         FROM media_item m
                         LEFT JOIN watch_progress w ON w.item_uid = m.uid
                         WHERE m.kind = ?1
                           AND m.parent_id IS NULL
                           AND m.is_nsfw = 0
                         ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC
                         LIMIT ?2 OFFSET ?3"
                    }
                    MediaKind::Other => {
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                                0
                         FROM media_item m
                         LEFT JOIN watch_progress w ON w.item_uid = m.uid
                         WHERE m.kind = ?1
                           AND m.parent_id IS NULL
                           AND COALESCE(m.extra_type, '') = ''
                           AND m.is_nsfw = 0
                         ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC
                         LIMIT ?2 OFFSET ?3"
                    }
                    MediaKind::Season | MediaKind::Episode => {
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                                0
                         FROM media_item m
                         LEFT JOIN watch_progress w ON w.item_uid = m.uid
                         WHERE m.kind = ?1
                           AND m.is_nsfw = 0
                         ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC
                         LIMIT ?2 OFFSET ?3"
                    }
                };
                let mut stmt = conn.prepare_cached(sql).db()?;
                collect_summaries(&mut stmt, params![k.as_str(), i64::from(limit), i64::from(offset)])?
            } else {
                let mut stmt = conn
                    .prepare_cached(
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                                0
                         FROM media_item m
                         LEFT JOIN watch_progress w ON w.item_uid = m.uid
                         WHERE m.kind IN ('movie', 'series', 'other')
                           AND m.parent_id IS NULL
                           AND COALESCE(m.extra_type, '') = ''
                           AND m.is_nsfw = 0
                         ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC
                         LIMIT ?1 OFFSET ?2",
                    )
                    .db()?;
                collect_summaries(&mut stmt, params![i64::from(limit), i64::from(offset)])?
            };
            populate_episode_counts(conn, &mut items)?;
            Ok(items)
        })
        .await
    }

    /// 按跨设备稳定 ID 查找本机条目。
    pub async fn find_media_id_by_uid(&self, uid: String) -> Result<Option<MediaItemId>> {
        self.read(move |conn| {
            use rusqlite::OptionalExtension as _;
            let id: Option<i64> = conn
                .query_row(
                    "SELECT id FROM media_item WHERE uid = ?1 LIMIT 1",
                    params![uid],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            Ok(id.map(MediaItemId))
        })
        .await
    }

    /// 获取条目详情（剧集返回分集与特典列表，电影返回主文件、音字幕轨道及挂载特典列表）。
    pub async fn get_media_detail(&self, id: MediaItemId) -> Result<MediaItemDetail> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            (SELECT COUNT(*) FROM media_item c WHERE c.parent_id = m.id AND c.kind = 'episode')
                     FROM media_item m
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE m.id = ?1",
                )
                .db()?;
            let mut items = collect_summaries(&mut stmt, params![id.0])?;
            let summary = items
                .pop()
                .ok_or_else(|| FiraError::not_found(format!("media item {id} not found")))?;

            let mut ep_stmt = conn
                .prepare(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year, m.overview, m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0
                     FROM media_item m
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE m.parent_id = ?1
                     ORDER BY CASE WHEN m.kind = 'other' THEN 1 ELSE 0 END ASC,
                              COALESCE(m.season_no, 0) ASC,
                              COALESCE(m.episode_no, 0) ASC,
                              m.sort_title ASC",
                )
                .db()?;
            let episodes = collect_summaries(&mut ep_stmt, params![id.0])?;

            #[allow(clippy::type_complexity)]
            let file_row: Option<(i64, i64, String, i64, String, Option<i64>, Option<i64>)> = conn
                .query_row(
                    "SELECT mf.id, mf.source_id, mf.path, mf.size, mf.container, mf.dv_profile, mf.dv_compat_id
                     FROM media_item_file mif
                     INNER JOIN media_file mf ON mf.id = mif.file_id
                     WHERE mif.item_id = ?1
                     ORDER BY mif.quality_score DESC, mf.size DESC
                     LIMIT 1",
                    params![id.0],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                            r.get(6)?,
                        ))
                    },
                )
                .optional()
                .db()?;

            let (source_id, file_path, file_size, container, dv_profile, dv_compat_id, streams) =
                if let Some((fid, sid, path, size, container, dvp, dvc)) = file_row {
                    let mut st = conn
                        .prepare(
                            "SELECT stream_index, kind, codec, language, title, width, height, channels, is_default, is_forced, is_external, external_path
                             FROM media_stream WHERE file_id = ?1 ORDER BY is_external ASC, stream_index ASC",
                        )
                        .db()?;
                    let mapped = st
                        .query_map(params![fid], |r| {
                            let kind_str: String = r.get(1)?;
                            Ok(MediaStreamInfo {
                                index: r.get(0)?,
                                kind: StreamKind::parse(&kind_str).unwrap_or(StreamKind::Video),
                                codec: r.get(2)?,
                                language: r.get(3)?,
                                title: r.get(4)?,
                                width: r.get::<_, Option<i64>>(5)?.map(|v| v as u32),
                                height: r.get::<_, Option<i64>>(6)?.map(|v| v as u32),
                                channels: r.get::<_, Option<i64>>(7)?.map(|v| v as u16),
                                is_default: r.get::<_, i32>(8)? != 0,
                                is_forced: r.get::<_, i32>(9)? != 0,
                                is_external: r.get::<_, i32>(10)? != 0,
                                external_path: r.get(11)?,
                            })
                        })
                        .db()?;
                    let mut streams = Vec::new();
                    for item in mapped {
                        streams.push(item.db()?);
                    }
                    (
                        Some(SourceId(sid)),
                        Some(path),
                        size.max(0) as u64,
                        container,
                        dvp.and_then(|v| u8::try_from(v).ok()),
                        dvc.and_then(|v| u8::try_from(v).ok()),
                        streams,
                    )
                } else {
                    (None, None, 0, String::new(), None, None, Vec::new())
                };

            Ok(MediaItemDetail {
                summary,
                episodes,
                source_id,
                file_path,
                file_size,
                container,
                dv_profile,
                dv_compat_id,
                streams,
            })
        })
        .await
    }

    /// 按家庭档案获取条目详情：强制校验儿童/内容分级访问限制，并仅关联该档案自身的观影进度
    /// （默认 `"owner"` 主档案归属单用户 `watch_progress`）。
    pub async fn get_media_detail_for_profile(
        &self,
        id: MediaItemId,
        profile_id: i64,
    ) -> Result<MediaItemDetail> {
        self.read(move |conn| {
            let profile = profiles::load_profile_by_id(conn, profile_id)?;
            load_media_detail_for_profile_in_db(conn, id, &profile).map(|(detail, _)| detail)
        })
        .await
    }

    /// 按家庭档案执行全文检索（在分页/LIMIT 前强制执行儿童模式与内容分级过滤，并绑定分档案进度）。
    pub async fn search_media_for_profile(
        &self,
        profile_id: i64,
        query: &str,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.list_media_for_profile(profile_id, None, Some(query.to_string()), limit, 0)
            .await
    }

    /// 全文检索（支持拼音全拼、首字母、简繁互通与日文假名/罗马字）。
    pub async fn search_media(&self, query: &str, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let Some(fts) = fts_query(query) else {
            return Ok(Vec::new());
        };
        self.read(move |conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(w.position_ms, 0), COALESCE(w.is_watched, 0), m.is_favorite,
                            0
                     FROM search_index s
                     INNER JOIN media_item m ON m.id = s.item_id
                     LEFT JOIN watch_progress w ON w.item_uid = m.uid
                     WHERE search_index MATCH ?1
                       AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                       AND m.is_nsfw = 0
                     ORDER BY bm25(search_index) ASC
                     LIMIT ?2",
                )
                .db()?;
            let mut items = collect_summaries(&mut stmt, params![fts, i64::from(limit)])?;
            populate_episode_counts(conn, &mut items)?;
            Ok(items)
        })
        .await
    }

    /// 保存观影进度（播放超过 92% 自动标为已看；`position_ms == 0` 且未标已看时绝不抹除已有的断点或已看状态）。
    pub async fn save_watch_progress(&self, mut progress: WatchProgress) -> Result<()> {
        progress.is_watched = compute_is_watched(
            progress.is_watched,
            progress.position_ms,
            progress.duration_ms,
        );
        if progress.last_played_at <= 0 {
            progress.last_played_at = now_ms();
        }
        self.write(move |conn| {
            let uid = progress.item_uid.clone();
            conn.execute(
                "INSERT INTO watch_progress
                 (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                  selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms)
                 VALUES (?1, ?2, ?3, ?4, MAX(1, ?5), ?6, ?7, ?8, ?9, ?10)
                 ON CONFLICT(item_uid) DO UPDATE SET
                   position_ms = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (watch_progress.position_ms > 0 OR watch_progress.is_watched = 1)
                     THEN watch_progress.position_ms
                     ELSE excluded.position_ms
                   END,
                   duration_ms = CASE WHEN excluded.duration_ms > 0 THEN excluded.duration_ms ELSE watch_progress.duration_ms END,
                   is_watched = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (watch_progress.position_ms > 0 OR watch_progress.is_watched = 1)
                     THEN watch_progress.is_watched
                     ELSE excluded.is_watched
                   END,
                   play_count = CASE WHEN excluded.is_watched = 1 AND watch_progress.is_watched = 0 THEN watch_progress.play_count + 1 ELSE watch_progress.play_count END,
                   last_played_at = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (watch_progress.position_ms > 0 OR watch_progress.is_watched = 1)
                     THEN watch_progress.last_played_at
                     ELSE excluded.last_played_at
                   END,
                   selected_audio_lang = COALESCE(excluded.selected_audio_lang, watch_progress.selected_audio_lang),
                   selected_sub_lang = COALESCE(excluded.selected_sub_lang, watch_progress.selected_sub_lang),
                   sub_offset_ms = excluded.sub_offset_ms,
                   audio_offset_ms = excluded.audio_offset_ms",
                params![
                    progress.item_uid,
                    progress.position_ms as i64,
                    progress.duration_ms as i64,
                    i32::from(progress.is_watched),
                    i64::from(progress.play_count),
                    progress.last_played_at,
                    progress.selected_audio_lang,
                    progress.selected_sub_lang,
                    i64::from(progress.sub_offset_ms),
                    i64::from(progress.audio_offset_ms),
                ],
            )
            .db()?;

            // 读取最终生效行并追加跨设备同步操作（字段级 LWW）。
            let row: Option<WatchProgressRow> = conn
                .query_row(
                    "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at,
                            selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms
                     FROM watch_progress WHERE item_uid = ?1",
                    params![uid],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                            r.get(6)?,
                            r.get(7)?,
                            r.get(8)?,
                        ))
                    },
                )
                .optional()
                .db()?;
            if let Some((pos, dur, watched, plays, last, audio, sub, sub_off, audio_off)) = row {
                let uid = progress.item_uid;
                for (field, value) in [
                    ("position_ms", json!(pos)),
                    ("duration_ms", json!(dur)),
                    ("is_watched", json!(watched != 0)),
                    ("play_count", json!(plays)),
                    ("last_played_at", json!(last)),
                    ("sub_offset_ms", json!(sub_off)),
                    ("audio_offset_ms", json!(audio_off)),
                ] {
                    enqueue_local_op(
                        conn,
                        EntityKind::WatchProgress,
                        &uid,
                        field,
                        Some(value),
                    )?;
                }
                if let Some(v) = audio {
                    enqueue_local_op(
                        conn,
                        EntityKind::WatchProgress,
                        &uid,
                        "selected_audio_lang",
                        Some(json!(v)),
                    )?;
                }
            if let Some(v) = sub {
                enqueue_local_op(
                    conn,
                    EntityKind::WatchProgress,
                    &uid,
                    "selected_sub_lang",
                    Some(json!(v)),
                )?;
            }
            }
            Ok(())
        })
        .await
    }

    /// 显式切换单个条目（电影、单集或整部剧集）的已看/未看状态，并追加跨设备同步操作。
    ///
    /// - 与 `save_watch_progress` 的零进度保护不同，本方法专门响应用户显式的「标记已看/未看」操作：
    ///   - `watched == true`：`is_watched = 1`，保留既有 `duration_ms`（若存在）并将 `position_ms` 置为 `duration_ms`，递增 `play_count`；
    ///   - `watched == false`：`is_watched = 0`、`position_ms = 0`（可靠清除已看与断点）。
    /// - 若目标条目为 `Series`，同时同步更新其所有子单集及剧集本身的状态。
    pub async fn set_item_watched(&self, item_id: MediaItemId, watched: bool) -> Result<()> {
        let info: Option<(String, MediaKind, i64)> = self
            .read(move |conn| {
                conn.query_row(
                    "SELECT uid, kind, duration_ms FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        let kind_str: String = r.get(1)?;
                        Ok((
                            r.get::<_, String>(0)?,
                            MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                            r.get::<_, i64>(2)?.max(0),
                        ))
                    },
                )
                .optional()
                .db()
            })
            .await?;

        let Some((uid, kind, duration_ms)) = info else {
            return Err(FiraError::not_found(format!(
                "media item {item_id} not found"
            )));
        };

        if kind == MediaKind::Series {
            let _ = self
                .mark_series_or_season_watched(item_id, None, watched)
                .await?;
        }

        let now = now_ms();
        self.write(move |conn| {
            if watched {
                conn.execute(
                    "INSERT INTO watch_progress
                     (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                      sub_offset_ms, audio_offset_ms)
                     VALUES (?1, ?2, ?2, 1, 1, ?3, 0, 0)
                     ON CONFLICT(item_uid) DO UPDATE SET
                       duration_ms = CASE
                         WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                         ELSE excluded.duration_ms
                       END,
                       position_ms = CASE
                         WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                         ELSE excluded.position_ms
                       END,
                       is_watched = 1,
                       play_count = CASE
                         WHEN watch_progress.is_watched = 0 THEN MAX(watch_progress.play_count, 0) + 1
                         ELSE MAX(watch_progress.play_count, 1)
                       END,
                       last_played_at = excluded.last_played_at",
                    params![uid, duration_ms, now],
                )
                .db()?;
            } else {
                conn.execute(
                    "INSERT INTO watch_progress
                     (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                      sub_offset_ms, audio_offset_ms)
                     VALUES (?1, 0, ?2, 0, 0, ?3, 0, 0)
                     ON CONFLICT(item_uid) DO UPDATE SET
                       position_ms = 0,
                       is_watched = 0,
                       last_played_at = excluded.last_played_at",
                    params![uid, duration_ms, now],
                )
                .db()?;
            }

            let eff: Option<(i64, i64, i32, i64, i64)> = conn
                .query_row(
                    "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at
                     FROM watch_progress WHERE item_uid = ?1",
                    params![uid],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                )
                .optional()
                .db()?;
            if let Some((pos, dur, is_w, plays, last)) = eff {
                for (field, value) in [
                    ("position_ms", json!(pos)),
                    ("duration_ms", json!(dur)),
                    ("is_watched", json!(is_w != 0)),
                    ("play_count", json!(plays)),
                    ("last_played_at", json!(last)),
                ] {
                    enqueue_local_op(conn, EntityKind::WatchProgress, &uid, field, Some(value))?;
                }
            }
            Ok(())
        })
        .await
    }

    /// 显式切换剧集指定季全部单集的已看/未看状态，返回更新的分集数量。
    pub async fn set_season_watched(
        &self,
        series_id: MediaItemId,
        season_number: i32,
        watched: bool,
    ) -> Result<u32> {
        self.mark_series_or_season_watched(series_id, Some(season_number), watched)
            .await
    }

    /// 清除单个条目的「继续观看」未看完续播断点（不将其标记为已看，也不改动已看条目的已看状态）。
    ///
    /// - 对进行中的条目（`is_watched = 0 && position_ms > 0`）：将 `position_ms` 归零、保持 `is_watched = 0`，
    ///   并追加跨设备 LWW 同步操作，使其立即从「继续观看」列表移除；
    /// - 对已看条目（`is_watched = 1`）：保持原样不误改为未看；
    /// - 对 `Series` 条目：同步清除该剧集自身及所有未看完进行中子单集的续播断点。
    pub async fn clear_watch_progress(&self, item_id: MediaItemId) -> Result<()> {
        let info: Option<(String, MediaKind)> = self
            .read(move |conn| {
                conn.query_row(
                    "SELECT uid, kind FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        let kind_str: String = r.get(1)?;
                        Ok((
                            r.get::<_, String>(0)?,
                            MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        ))
                    },
                )
                .optional()
                .db()
            })
            .await?;

        let Some((uid, kind)) = info else {
            return Err(FiraError::not_found(format!(
                "media item {item_id} not found"
            )));
        };

        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut target_uids = vec![uid];
            if kind == MediaKind::Series {
                let mut stmt = tx
                    .prepare("SELECT uid FROM media_item WHERE parent_id = ?1 AND kind = 'episode'")
                    .db()?;
                let ep_rows = stmt
                    .query_map(params![item_id.0], |r| r.get::<_, String>(0))
                    .db()?;
                for row in ep_rows {
                    target_uids.push(row.db()?);
                }
            }

            for target_uid in target_uids {
                let existing: Option<(i64, i32)> = tx
                    .query_row(
                        "SELECT position_ms, is_watched FROM watch_progress WHERE item_uid = ?1",
                        params![target_uid],
                        |r| Ok((r.get(0)?, r.get(1)?)),
                    )
                    .optional()
                    .db()?;

                let Some((pos_ms, is_watched)) = existing else {
                    continue;
                };
                if is_watched != 0 || pos_ms <= 0 {
                    continue;
                }

                tx.execute(
                    "UPDATE watch_progress
                     SET position_ms = 0, is_watched = 0, last_played_at = ?2
                     WHERE item_uid = ?1 AND is_watched = 0",
                    params![target_uid, now],
                )
                .db()?;

                for (field, value) in [
                    ("position_ms", json!(0)),
                    ("is_watched", json!(false)),
                    ("last_played_at", json!(now)),
                ] {
                    enqueue_local_op(
                        &tx,
                        EntityKind::WatchProgress,
                        &target_uid,
                        field,
                        Some(value),
                    )?;
                }
            }

            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 查找指定媒体源中用于测速的代表性文件（优先选择非 `.strm` 的最大文件）。
    pub async fn find_representative_file_for_source(
        &self,
        source_id: SourceId,
    ) -> Result<Option<(String, u64)>> {
        self.read(move |conn| {
            conn.query_row(
                "SELECT path, size FROM media_file
                 WHERE source_id = ?1 AND LOWER(path) NOT LIKE '%.strm'
                 ORDER BY size DESC, id ASC
                 LIMIT 1",
                params![source_id.0],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0) as u64)),
            )
            .optional()
            .db()
        })
        .await
    }

    /// 将从 Trakt 拉取的已看历史按 TMDB / IMDb ID 归并到本地资料库，返回 `(matched, updated)`。
    pub async fn reconcile_trakt_watched_history(
        &self,
        entries: Vec<TraktWatchedSyncInput>,
    ) -> Result<(u32, u32)> {
        if entries.is_empty() {
            return Ok((0, 0));
        }
        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut matched = 0u32;
            let mut updated = 0u32;

            for entry in entries {
                let target: Option<(String, i64)> =
                    if let (Some(season), Some(episode)) = (entry.season, entry.episode) {
                        find_episode_for_trakt(
                            &tx,
                            entry.tmdb_id,
                            entry.imdb_id.as_deref(),
                            season,
                            episode,
                        )?
                    } else {
                        find_movie_for_trakt(&tx, entry.tmdb_id, entry.imdb_id.as_deref())?
                    };

                let Some((uid, duration_ms)) = target else {
                    continue;
                };
                matched += 1;

                let existing_watched: Option<(i32, i64, i64)> = tx
                    .query_row(
                        "SELECT is_watched, duration_ms, last_played_at
                         FROM watch_progress WHERE item_uid = ?1",
                        params![uid],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                    )
                    .optional()
                    .db()?;

                if existing_watched.is_some_and(|(w, _, _)| w != 0) {
                    continue;
                }

                let eff_ts = entry.watched_at_ms.filter(|&t| t > 0).unwrap_or(now);
                let eff_dur = existing_watched
                    .map(|(_, d, _)| d.max(duration_ms))
                    .unwrap_or(duration_ms);

                tx.execute(
                    "INSERT INTO watch_progress
                     (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                      sub_offset_ms, audio_offset_ms)
                     VALUES (?1, ?2, ?2, 1, 1, ?3, 0, 0)
                     ON CONFLICT(item_uid) DO UPDATE SET
                       duration_ms = CASE
                         WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                         ELSE excluded.duration_ms
                       END,
                       position_ms = CASE
                         WHEN watch_progress.duration_ms > 0 THEN watch_progress.duration_ms
                         ELSE excluded.position_ms
                       END,
                       is_watched = 1,
                       play_count = MAX(watch_progress.play_count, 1),
                       last_played_at = MAX(watch_progress.last_played_at, excluded.last_played_at)",
                    params![uid, eff_dur, eff_ts],
                )
                .db()?;

                for (field, value) in [
                    ("position_ms", json!(eff_dur)),
                    ("duration_ms", json!(eff_dur)),
                    ("is_watched", json!(true)),
                    ("play_count", json!(1)),
                    ("last_played_at", json!(eff_ts)),
                ] {
                    enqueue_local_op(&tx, EntityKind::WatchProgress, &uid, field, Some(value))?;
                }
                updated += 1;
            }

            tx.commit().db()?;
            Ok((matched, updated))
        })
        .await
    }

    /// 将从 Trakt `/sync/playback` 拉取的续播断点按 LWW（最近时间戳优先）归并到本地资料库，
    /// 返回 `(matched, updated, skipped)`。
    pub async fn reconcile_trakt_playback_progress(
        &self,
        mut entries: Vec<TraktPlaybackSyncInput>,
    ) -> Result<(u32, u32, u32)> {
        if entries.is_empty() {
            return Ok((0, 0, 0));
        }
        // 按暂停时间升序处理，保证同一条目存在多条记录时最新时间戳最终胜出。
        entries.sort_by_key(|e| e.paused_at_ms.unwrap_or(0));
        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut matched = 0u32;
            let mut updated = 0u32;
            let mut skipped = 0u32;

            for entry in entries {
                let target: Option<(String, i64)> =
                    if let (Some(season), Some(episode)) = (entry.season, entry.episode) {
                        find_episode_for_trakt(
                            &tx,
                            entry.tmdb_id,
                            entry.imdb_id.as_deref(),
                            season,
                            episode,
                        )?
                    } else {
                        find_movie_for_trakt(&tx, entry.tmdb_id, entry.imdb_id.as_deref())?
                    };

                let Some((uid, item_dur_ms)) = target else {
                    continue;
                };
                matched += 1;

                if !entry.progress_percent.is_finite() || entry.progress_percent <= 0.0 {
                    skipped += 1;
                    continue;
                }
                let clamped_pct = entry.progress_percent.clamp(0.0, 100.0);

                let existing: Option<(i64, i64, i32, i64)> = tx
                    .query_row(
                        "SELECT position_ms, duration_ms, is_watched, last_played_at
                         FROM watch_progress WHERE item_uid = ?1",
                        params![uid],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                    )
                    .optional()
                    .db()?;

                let eff_dur = existing
                    .map(|(_, d, _, _)| d.max(item_dur_ms))
                    .unwrap_or(item_dur_ms);
                if eff_dur <= 0 {
                    skipped += 1;
                    continue;
                }

                let remote_pos_ms = (((eff_dur as f64) * (f64::from(clamped_pct) / 100.0)).round()
                    as i64)
                    .clamp(0, eff_dur);
                if remote_pos_ms <= 0 {
                    skipped += 1;
                    continue;
                }
                let remote_is_watched = clamped_pct >= WATCHED_THRESHOLD_PERCENT as f32;
                let remote_ts = entry.paused_at_ms.filter(|&t| t > 0).unwrap_or(0);

                if let Some((local_pos, _local_dur, local_watched, local_ts)) = existing {
                    // LWW 裁决：仅当远端 paused_at 严格晚于本地 last_played_at 时才覆盖本地断点。
                    if remote_ts <= local_ts {
                        skipped += 1;
                        continue;
                    }
                    if local_pos == remote_pos_ms && (local_watched != 0) == remote_is_watched {
                        skipped += 1;
                        continue;
                    }
                }

                let eff_ts = if remote_ts > 0 { remote_ts } else { now };
                tx.execute(
                    "INSERT INTO watch_progress
                     (item_uid, position_ms, duration_ms, is_watched, play_count, last_played_at,
                      sub_offset_ms, audio_offset_ms)
                     VALUES (?1, ?2, ?3, ?4, 1, ?5, 0, 0)
                     ON CONFLICT(item_uid) DO UPDATE SET
                       position_ms = excluded.position_ms,
                       duration_ms = MAX(watch_progress.duration_ms, excluded.duration_ms),
                       is_watched = excluded.is_watched,
                       play_count = MAX(watch_progress.play_count, 1),
                       last_played_at = excluded.last_played_at",
                    params![
                        uid,
                        remote_pos_ms,
                        eff_dur,
                        i32::from(remote_is_watched),
                        eff_ts
                    ],
                )
                .db()?;

                for (field, value) in [
                    ("position_ms", json!(remote_pos_ms)),
                    ("duration_ms", json!(eff_dur)),
                    ("is_watched", json!(remote_is_watched)),
                    ("last_played_at", json!(eff_ts)),
                ] {
                    enqueue_local_op(&tx, EntityKind::WatchProgress, &uid, field, Some(value))?;
                }
                updated += 1;
            }

            tx.commit().db()?;
            Ok((matched, updated, skipped))
        })
        .await
    }

    /// 读取指定条目的本地观影进度（不存在时返回 `None`）。
    pub async fn watch_progress(&self, item_uid: String) -> Result<Option<WatchProgress>> {
        self.read(move |conn| {
            let row: Option<WatchProgressRow> = conn
                .query_row(
                    "SELECT position_ms, duration_ms, is_watched, play_count, last_played_at,
                            selected_audio_lang, selected_sub_lang, sub_offset_ms, audio_offset_ms
                     FROM watch_progress WHERE item_uid = ?1",
                    params![item_uid],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                            r.get(6)?,
                            r.get(7)?,
                            r.get(8)?,
                        ))
                    },
                )
                .optional()
                .db()?;
            Ok(row.map(
                |(
                    position_ms,
                    duration_ms,
                    is_watched,
                    play_count,
                    last_played_at,
                    selected_audio_lang,
                    selected_sub_lang,
                    sub_offset_ms,
                    audio_offset_ms,
                )| WatchProgress {
                    item_uid,
                    position_ms: position_ms as u64,
                    duration_ms: duration_ms as u64,
                    is_watched: is_watched != 0,
                    play_count: play_count as u32,
                    last_played_at,
                    selected_audio_lang,
                    selected_sub_lang,
                    sub_offset_ms: sub_offset_ms as i32,
                    audio_offset_ms: audio_offset_ms as i32,
                },
            ))
        })
        .await
    }

    /// 查询指定媒体文件记录的全部内封及外挂音视频/字幕轨道。
    pub async fn list_file_streams(&self, file_id: i64) -> Result<Vec<MediaStreamInfo>> {
        self.read(move |conn| load_file_streams_in_db(conn, file_id))
            .await
    }

    /// 立即向 SQLite `media_stream` 注册一条新保存的外挂字幕（去重幂等），
    /// 让 `resolve_playback` 与影片详情页免全量重扫即可立即可见。返回是否为新增记录。
    #[allow(clippy::too_many_arguments)]
    pub async fn upsert_external_subtitle_stream(
        &self,
        item_id: MediaItemId,
        source_id: SourceId,
        video_rel_path: &str,
        subtitle_rel_path: &str,
        codec: &str,
        language: Option<String>,
        title: Option<String>,
    ) -> Result<bool> {
        let video_rel = video_rel_path.to_string();
        let sub_rel = subtitle_rel_path.to_string();
        let codec_owned = codec.trim().to_ascii_lowercase();
        let codec_clean = if codec_owned.is_empty() {
            "srt".to_string()
        } else {
            codec_owned
        };
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut file_id: Option<i64> = tx
                .query_row(
                    "SELECT id FROM media_file WHERE source_id = ?1 AND path = ?2 LIMIT 1",
                    params![source_id.0, &video_rel],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            if file_id.is_none() && item_id.0 > 0 {
                file_id = tx
                    .query_row(
                        "SELECT mf.id
                         FROM media_item_file mif
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         WHERE mif.item_id = ?1 AND mf.source_id = ?2
                         ORDER BY mif.quality_score DESC, mf.size DESC
                         LIMIT 1",
                        params![item_id.0, source_id.0],
                        |r| r.get(0),
                    )
                    .optional()
                    .db()?;
            }
            let Some(fid) = file_id else {
                tx.commit().db()?;
                return Ok(false);
            };

            let existing_id: Option<i64> = tx
                .query_row(
                    "SELECT id FROM media_stream
                     WHERE file_id = ?1 AND is_external = 1 AND LOWER(external_path) = LOWER(?2)
                     LIMIT 1",
                    params![fid, &sub_rel],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            if let Some(sid) = existing_id {
                tx.execute(
                    "UPDATE media_stream
                     SET codec = ?1, language = COALESCE(?2, language), title = COALESCE(?3, title), external_path = ?4
                     WHERE id = ?5",
                    params![&codec_clean, &language, &title, &sub_rel, sid],
                )
                .db()?;
                tx.commit().db()?;
                return Ok(false);
            }

            let min_idx: i32 = tx
                .query_row(
                    "SELECT COALESCE(MIN(stream_index), 0) FROM media_stream WHERE file_id = ?1",
                    params![fid],
                    |r| r.get(0),
                )
                .db()?;
            let next_idx = if min_idx < 0 { min_idx - 1 } else { -1 };
            let stream = MediaStreamInfo {
                index: next_idx,
                kind: StreamKind::Subtitle,
                codec: codec_clean,
                language,
                title,
                width: None,
                height: None,
                channels: None,
                is_default: false,
                is_forced: false,
                is_external: true,
                external_path: Some(sub_rel),
            };
            insert_stream(&tx, fid, &stream)?;
            tx.commit().db()?;
            Ok(true)
        })
        .await
    }

    /// 查询单部影视条目的外部元数据 ID（`(tmdb_id, imdb_id, bangumi_id)`）。
    pub async fn get_item_external_ids(
        &self,
        item_id: MediaItemId,
    ) -> Result<(Option<i64>, Option<String>, Option<i64>)> {
        self.read(move |conn| {
            let row = conn
                .query_row(
                    "SELECT tmdb_id, imdb_id, bangumi_id FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()
                .db()?;
            Ok(row.unwrap_or((None, None, None)))
        })
        .await
    }

    /// 根据稳定 `item_uid` 查找关联的媒体源 ID 与远端路径（用于向 Jellyfin/Emby/Plex 回写进度，优先媒体服务器源）。
    pub async fn find_media_file_link_by_uid(
        &self,
        item_uid: String,
    ) -> Result<Option<(SourceId, String)>> {
        self.read(move |conn| {
            let row = conn
                .query_row(
                    "SELECT mf.source_id, mf.path
                     FROM media_item mi
                     INNER JOIN media_item_file mif ON mif.item_id = mi.id
                     INNER JOIN media_file mf ON mf.id = mif.file_id
                     INNER JOIN source s ON s.id = mf.source_id
                     WHERE mi.uid = ?1
                     ORDER BY CASE WHEN s.kind IN ('jellyfin', 'emby', 'plex') THEN 0 ELSE 1 END ASC, mf.id ASC
                     LIMIT 1",
                    params![item_uid],
                    |r| Ok((SourceId(r.get(0)?), r.get::<_, String>(1)?)),
                )
                .optional()
                .db()?;
            Ok(row)
        })
        .await
    }

    /// 切换收藏状态。
    pub async fn set_favorite(&self, id: MediaItemId, favorite: bool) -> Result<()> {
        self.write(move |conn| {
            let uid: Option<String> = conn
                .query_row(
                    "SELECT uid FROM media_item WHERE id = ?1",
                    params![id.0],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            conn.execute(
                "UPDATE media_item SET is_favorite = ?1, updated_at = ?2 WHERE id = ?3",
                params![i32::from(favorite), now_ms(), id.0],
            )
            .db()?;
            if let Some(uid) = uid {
                enqueue_local_op(
                    conn,
                    EntityKind::TrackState,
                    &uid,
                    "favorite",
                    Some(json!(favorite)),
                )?;
            }
            Ok(())
        })
        .await
    }

    /// 读取设置项。
    pub async fn get_setting(&self, key: String) -> Result<Option<String>> {
        self.read(move |conn| {
            conn.query_row(
                "SELECT value FROM setting WHERE key = ?1",
                params![key],
                |r| r.get(0),
            )
            .optional()
            .db()
        })
        .await
    }

    /// 写入设置项。
    pub async fn set_setting(&self, key: String, value: String) -> Result<()> {
        self.write(move |conn| {
            conn.execute(
                "INSERT INTO setting(key, value) VALUES (?1, ?2)
                 ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                params![key, value],
            )
            .db()?;
            if !is_local_only_setting(&key) {
                enqueue_local_op(conn, EntityKind::Setting, &key, "value", Some(json!(value)))?;
            }
            Ok(())
        })
        .await
    }

    /// 删除设置项（不触发跨设备同步，用于清理临时本机状态如 Fix Match 覆写）。
    pub async fn delete_setting(&self, key: String) -> Result<()> {
        self.write(move |conn| {
            conn.execute("DELETE FROM setting WHERE key = ?1", params![key])
                .db()?;
            Ok(())
        })
        .await
    }

    /// 同步删除设置项（供非 async 入口使用，避免嵌套 `block_on`）。
    pub fn delete_setting_sync(&self, key: String) -> Result<()> {
        self.write_blocking(move |conn| {
            conn.execute("DELETE FROM setting WHERE key = ?1", params![key])
                .db()?;
            Ok(())
        })
    }

    /// 按前缀列出设置键名（供设置备份自动发现 `series_skip.*` / `collections.item_order.*` 等动态键）。
    pub async fn list_setting_keys_by_prefix(&self, prefix: String) -> Result<Vec<String>> {
        self.read(move |conn| {
            let escaped = prefix
                .replace('\\', "\\\\")
                .replace('%', "\\%")
                .replace('_', "\\_");
            let pattern = format!("{escaped}%");
            let mut stmt = conn
                .prepare("SELECT key FROM setting WHERE key LIKE ?1 ESCAPE '\\' ORDER BY key ASC")
                .db()?;
            let rows = stmt
                .query_map(params![pattern], |r| r.get::<_, String>(0))
                .db()?;
            let mut keys = Vec::new();
            for row in rows {
                keys.push(row.db()?);
            }
            Ok(keys)
        })
        .await
    }
}

/// Trakt 观影历史同步入库单条输入。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TraktWatchedSyncInput {
    /// TMDB 电影或剧集 ID。
    pub tmdb_id: Option<i64>,
    /// IMDb 电影或剧集 ID（如 `tt0816692`）。
    pub imdb_id: Option<String>,
    /// 季号（仅单集）。
    pub season: Option<u32>,
    /// 集号（仅单集）。
    pub episode: Option<u32>,
    /// 观看时间（Unix 毫秒，可选）。
    pub watched_at_ms: Option<i64>,
}

/// Trakt `/sync/playback` 续播断点 LWW 归并单条输入。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TraktPlaybackSyncInput {
    /// Trakt 续播记录 ID。
    pub playback_id: u64,
    /// TMDB 电影或剧集 ID。
    pub tmdb_id: Option<i64>,
    /// IMDb 电影或剧集 ID（如 `tt0816692`）。
    pub imdb_id: Option<String>,
    /// 季号（仅单集）。
    pub season: Option<u32>,
    /// 集号（仅单集）。
    pub episode: Option<u32>,
    /// 播放进度百分比（`0.0..=100.0`）。
    pub progress_percent: f32,
    /// 暂停时间（Unix 毫秒，用于 LWW 冲突裁决）。
    pub paused_at_ms: Option<i64>,
}

fn find_movie_for_trakt(
    conn: &rusqlite::Connection,
    tmdb_id: Option<i64>,
    imdb_id: Option<&str>,
) -> Result<Option<(String, i64)>> {
    if let Some(tid) = tmdb_id.filter(|&id| id > 0) {
        let uid_key = format!("tmdb:movie:{tid}");
        if let Some(found) = conn
            .query_row(
                "SELECT uid, duration_ms FROM media_item
                 WHERE kind = 'movie' AND (tmdb_id = ?1 OR uid = ?2)
                 LIMIT 1",
                params![tid, uid_key],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
            )
            .optional()
            .db()?
        {
            return Ok(Some(found));
        }
    }
    if let Some(imdb) = imdb_id.map(str::trim).filter(|s| !s.is_empty()) {
        let uid_key = format!("imdb:{imdb}");
        if let Some(found) = conn
            .query_row(
                "SELECT uid, duration_ms FROM media_item
                 WHERE kind = 'movie' AND (LOWER(imdb_id) = LOWER(?1) OR LOWER(uid) = LOWER(?2))
                 LIMIT 1",
                params![imdb, uid_key],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
            )
            .optional()
            .db()?
        {
            return Ok(Some(found));
        }
    }
    Ok(None)
}

fn find_episode_for_trakt(
    conn: &rusqlite::Connection,
    tmdb_id: Option<i64>,
    imdb_id: Option<&str>,
    season: u32,
    episode: u32,
) -> Result<Option<(String, i64)>> {
    if let Some(tid) = tmdb_id.filter(|&id| id > 0) {
        let ep_uid = format!("tmdb:episode:{tid}:{season}:{episode}");
        if let Some(found) = conn
            .query_row(
                "SELECT uid, duration_ms FROM media_item
                 WHERE kind = 'episode' AND uid = ?1
                 LIMIT 1",
                params![ep_uid],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
            )
            .optional()
            .db()?
        {
            return Ok(Some(found));
        }
        let tv_uid = format!("tmdb:tv:{tid}");
        if let Some(found) = conn
            .query_row(
                "SELECT ep.uid, ep.duration_ms
                 FROM media_item ep
                 INNER JOIN media_item s ON s.id = ep.parent_id
                 WHERE ep.kind = 'episode'
                   AND COALESCE(ep.season_no, 0) = ?1
                   AND COALESCE(ep.episode_no, 0) = ?2
                   AND (s.tmdb_id = ?3 OR s.uid = ?4)
                 LIMIT 1",
                params![i64::from(season), i64::from(episode), tid, tv_uid],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
            )
            .optional()
            .db()?
        {
            return Ok(Some(found));
        }
    }
    if let Some(imdb) = imdb_id.map(str::trim).filter(|s| !s.is_empty()) {
        let tv_uid = format!("imdb:{imdb}");
        if let Some(found) = conn
            .query_row(
                "SELECT ep.uid, ep.duration_ms
                 FROM media_item ep
                 INNER JOIN media_item s ON s.id = ep.parent_id
                 WHERE ep.kind = 'episode'
                   AND COALESCE(ep.season_no, 0) = ?1
                   AND COALESCE(ep.episode_no, 0) = ?2
                   AND (LOWER(s.imdb_id) = LOWER(?3) OR LOWER(s.uid) = LOWER(?4))
                 LIMIT 1",
                params![i64::from(season), i64::from(episode), imdb, tv_uid],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0))),
            )
            .optional()
            .db()?
        {
            return Ok(Some(found));
        }
    }
    Ok(None)
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn upsert_media_item(
    tx: &rusqlite::Transaction<'_>,
    uid: &str,
    kind: MediaKind,
    parent_id: Option<i64>,
    season_no: Option<u32>,
    episode_no: Option<u32>,
    title: &str,
    original_title: Option<&str>,
    year: Option<i32>,
    overview: Option<&str>,
    rating: Option<f32>,
    duration_ms: u64,
    tmdb_id: Option<i64>,
    imdb_id: Option<&str>,
    bangumi_id: Option<i64>,
    poster_path: Option<&str>,
    backdrop_path: Option<&str>,
    resolution_badge: Option<&str>,
    hdr_badge: Option<&str>,
    video_codec: Option<&str>,
    now: i64,
) -> Result<i64> {
    upsert_media_item_with_sort(
        tx,
        uid,
        kind,
        parent_id,
        season_no,
        episode_no,
        title,
        original_title,
        None,
        year,
        overview,
        rating,
        duration_ms,
        tmdb_id,
        imdb_id,
        bangumi_id,
        poster_path,
        backdrop_path,
        resolution_badge,
        hdr_badge,
        video_codec,
        now,
    )
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn upsert_media_item_with_sort(
    tx: &rusqlite::Transaction<'_>,
    uid: &str,
    kind: MediaKind,
    parent_id: Option<i64>,
    season_no: Option<u32>,
    episode_no: Option<u32>,
    title: &str,
    original_title: Option<&str>,
    custom_sort_title: Option<&str>,
    year: Option<i32>,
    overview: Option<&str>,
    rating: Option<f32>,
    duration_ms: u64,
    tmdb_id: Option<i64>,
    imdb_id: Option<&str>,
    bangumi_id: Option<i64>,
    poster_path: Option<&str>,
    backdrop_path: Option<&str>,
    resolution_badge: Option<&str>,
    hdr_badge: Option<&str>,
    video_codec: Option<&str>,
    now: i64,
) -> Result<i64> {
    let sort = custom_sort_title
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(sort_key)
        .unwrap_or_else(|| sort_key(title));
    let existing: Option<(i64, String, String, Option<String>)> = tx
        .query_row(
            "SELECT id, overlay_json, title, original_title FROM media_item WHERE uid = ?1",
            params![uid],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .optional()
        .db()?;

    let (item_id, fts_title, fts_orig) = if let Some((id, overlay_raw, ex_title, ex_orig)) =
        existing
    {
        let overlay_parsed = serde_json::from_str::<serde_json::Value>(&overlay_raw).ok();
        let manual_overwrite = overlay_parsed
            .as_ref()
            .and_then(|v| v.get("manual_overwrite").and_then(|b| b.as_bool()))
            .unwrap_or(false);

        if manual_overwrite {
            // 用户已显式手动覆写过该条目：重扫仅更新技术轨道与严格空缺且未被用户显式编辑/清空的字段，绝不静默回退用户选择。
            let manual_fields: HashSet<&str> = overlay_parsed
                .as_ref()
                .and_then(|v| v.get("manual_fields").and_then(|a| a.as_array()))
                .map(|arr| arr.iter().filter_map(|v| v.as_str()).collect())
                .unwrap_or_default();
            let fill_original = (!manual_fields.contains("original_title"))
                .then_some(original_title)
                .flatten();
            let fill_year = (!manual_fields.contains("year")).then_some(year).flatten();
            let fill_overview = (!manual_fields.contains("overview"))
                .then_some(overview)
                .flatten();
            let fill_rating = (!manual_fields.contains("rating"))
                .then_some(rating)
                .flatten();
            let fill_tmdb = (!manual_fields.contains("tmdb_id"))
                .then_some(tmdb_id)
                .flatten();
            let fill_imdb = (!manual_fields.contains("imdb_id"))
                .then_some(imdb_id)
                .flatten();
            let fill_bangumi = (!manual_fields.contains("bangumi_id"))
                .then_some(bangumi_id)
                .flatten();
            tx.execute(
                "UPDATE media_item SET
                    title = CASE WHEN title IS NULL OR TRIM(title) = '' THEN ?1 ELSE title END,
                    original_title = COALESCE(NULLIF(TRIM(original_title), ''), ?2),
                    sort_title = CASE WHEN sort_title IS NULL OR TRIM(sort_title) = '' THEN ?3 ELSE sort_title END,
                    year = COALESCE(year, ?4),
                    overview = COALESCE(NULLIF(TRIM(overview), ''), ?5),
                    rating = COALESCE(rating, ?6),
                    duration_ms = CASE WHEN ?7 > 0 THEN ?7 ELSE duration_ms END,
                    tmdb_id = COALESCE(tmdb_id, ?8),
                    imdb_id = COALESCE(NULLIF(TRIM(imdb_id), ''), ?9),
                    bangumi_id = COALESCE(bangumi_id, ?10),
                    poster_path = COALESCE(NULLIF(TRIM(poster_path), ''), ?11),
                    backdrop_path = COALESCE(NULLIF(TRIM(backdrop_path), ''), ?12),
                    resolution_badge = COALESCE(?13, resolution_badge),
                    hdr_badge = COALESCE(?14, hdr_badge),
                    video_codec = COALESCE(?15, video_codec),
                    updated_at = ?16
                 WHERE id = ?17",
                params![
                    title,
                    fill_original,
                    sort,
                    fill_year,
                    fill_overview,
                    fill_rating.map(f64::from),
                    duration_ms as i64,
                    fill_tmdb,
                    fill_imdb,
                    fill_bangumi,
                    poster_path,
                    backdrop_path,
                    resolution_badge,
                    hdr_badge,
                    video_codec,
                    now,
                    id,
                ],
            )
            .db()?;
            let kept_title = if ex_title.trim().is_empty() {
                title.to_string()
            } else {
                ex_title
            };
            let kept_orig = ex_orig
                .filter(|s| !s.trim().is_empty())
                .or_else(|| fill_original.map(str::to_string));
            (id, kept_title, kept_orig)
        } else {
            tx.execute(
                "UPDATE media_item SET
                    title = ?1,
                    original_title = COALESCE(?2, original_title),
                    sort_title = ?3,
                    year = COALESCE(?4, year),
                    overview = COALESCE(?5, overview),
                    rating = COALESCE(?6, rating),
                    duration_ms = CASE WHEN ?7 > 0 THEN ?7 ELSE duration_ms END,
                    tmdb_id = COALESCE(?8, tmdb_id),
                    imdb_id = COALESCE(?9, imdb_id),
                    bangumi_id = COALESCE(?10, bangumi_id),
                    poster_path = COALESCE(?11, poster_path),
                    backdrop_path = COALESCE(?12, backdrop_path),
                    resolution_badge = COALESCE(?13, resolution_badge),
                    hdr_badge = COALESCE(?14, hdr_badge),
                    video_codec = COALESCE(?15, video_codec),
                    updated_at = ?16
                 WHERE id = ?17",
                params![
                    title,
                    original_title,
                    sort,
                    year,
                    overview,
                    rating.map(f64::from),
                    duration_ms as i64,
                    tmdb_id,
                    imdb_id,
                    bangumi_id,
                    poster_path,
                    backdrop_path,
                    resolution_badge,
                    hdr_badge,
                    video_codec,
                    now,
                    id,
                ],
            )
            .db()?;
            (
                id,
                title.to_string(),
                original_title.map(str::to_string).or(ex_orig),
            )
        }
    } else {
        tx.execute(
            "INSERT INTO media_item
             (uid, kind, parent_id, season_no, episode_no, title, original_title, sort_title,
              year, overview, rating, duration_ms, tmdb_id, imdb_id, bangumi_id,
              poster_path, backdrop_path, resolution_badge, hdr_badge, video_codec, added_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22)",
            params![
                uid,
                kind.as_str(),
                parent_id,
                season_no.map(i64::from),
                episode_no.map(i64::from),
                title,
                original_title,
                sort,
                year,
                overview,
                rating.map(f64::from),
                duration_ms as i64,
                tmdb_id,
                imdb_id,
                bangumi_id,
                poster_path,
                backdrop_path,
                resolution_badge,
                hdr_badge,
                video_codec,
                now,
                now,
            ],
        )
        .db()?;
        (
            tx.last_insert_rowid(),
            title.to_string(),
            original_title.map(str::to_string),
        )
    };

    // 刷新 FTS5 索引行
    tx.execute(
        "DELETE FROM search_index WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    let mut parts: Vec<&str> = vec![fts_title.as_str()];
    if let Some(ref o) = fts_orig {
        parts.push(o.as_str());
    }
    let keys = search_keys(&parts);
    tx.execute(
        "INSERT INTO search_index(item_id, title, keys) VALUES (?1, ?2, ?3)",
        params![item_id, fts_title, keys],
    )
    .db()?;

    // 若此前同步在扫库前已暂存该条目的待匹配收藏/片单成员/手动元数据，入库或关联更新后立即幂等回放。
    let _ = crate::sync_store::replay_pending_for_media_id_tx(tx, item_id, now)?;

    Ok(item_id)
}

#[allow(clippy::too_many_arguments)]
fn merge_local_nfo_provenance_tx(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
    nfo: Option<&fira_scanner::ParsedNfo>,
    has_local_poster: bool,
    has_local_backdrop: bool,
    local_clearlogo: Option<&str>,
    season_poster: Option<(u32, &str)>,
    season_nfo: Option<(u32, &fira_scanner::ParsedNfo)>,
    now: i64,
) -> Result<()> {
    if nfo.is_none()
        && !has_local_poster
        && !has_local_backdrop
        && local_clearlogo.is_none()
        && season_poster.is_none()
        && season_nfo.is_none()
    {
        return Ok(());
    }

    let existing_raw: String = tx
        .query_row(
            "SELECT overlay_json FROM media_item WHERE id = ?1",
            params![item_id],
            |r| r.get(0),
        )
        .optional()
        .db()?
        .unwrap_or_else(|| "{}".to_string());

    let mut obj = serde_json::from_str::<serde_json::Value>(&existing_raw)
        .ok()
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default();

    let manual_overwrite = obj
        .get("manual_overwrite")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    if let Some(n) = nfo {
        obj.insert("local_nfo".to_string(), json!(true));
        let mut fields: std::collections::BTreeSet<String> = obj
            .get("local_fields")
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| v.as_str().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default();

        if n.title.as_deref().is_some_and(|s| !s.trim().is_empty()) {
            fields.insert("title".to_string());
        }
        if n.original_title
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty())
        {
            fields.insert("original_title".to_string());
        }
        if let Some(ref st) = n.sort_title {
            if !st.trim().is_empty() {
                fields.insert("sort_title".to_string());
                if !manual_overwrite {
                    obj.insert("sort_title".to_string(), json!(st));
                }
            }
        }
        if n.year.is_some() {
            fields.insert("year".to_string());
        }
        if n.overview.as_deref().is_some_and(|s| !s.trim().is_empty()) {
            fields.insert("overview".to_string());
        }
        if n.rating.is_some() {
            fields.insert("rating".to_string());
        }
        if n.tmdb_id.is_some() {
            fields.insert("tmdb_id".to_string());
        }
        if n.imdb_id.as_deref().is_some_and(|s| !s.trim().is_empty()) {
            fields.insert("imdb_id".to_string());
        }
        if n.bangumi_id.is_some() {
            fields.insert("bangumi_id".to_string());
        }
        if let Some(ref p) = n.premiered {
            if !p.trim().is_empty() {
                fields.insert("premiered".to_string());
                if !manual_overwrite {
                    obj.insert("premiered".to_string(), json!(p));
                }
            }
        }
        if let Some(ref mpaa) = n.mpaa {
            if !mpaa.trim().is_empty() {
                fields.insert("mpaa".to_string());
                if !manual_overwrite {
                    obj.insert("mpaa".to_string(), json!(mpaa));
                }
            }
        }
        if let Some(ref tagline) = n.tagline {
            if !tagline.trim().is_empty() {
                fields.insert("tagline".to_string());
                if !manual_overwrite {
                    obj.insert("tagline".to_string(), json!(tagline));
                }
            }
        }
        if let Some(mins) = n.runtime_minutes {
            fields.insert("runtime".to_string());
            if !manual_overwrite {
                obj.insert("runtime_minutes".to_string(), json!(mins));
            }
        }
        if !n.studios.is_empty() {
            fields.insert("studios".to_string());
            if !manual_overwrite {
                obj.insert("studios".to_string(), json!(n.studios));
            }
        }
        if !n.tags.is_empty() {
            fields.insert("tags".to_string());
            if !manual_overwrite {
                obj.insert("tags".to_string(), json!(n.tags));
            }
        }
        if let Some(ref set_name) = n.series {
            if !set_name.trim().is_empty() {
                fields.insert("set_name".to_string());
                if !manual_overwrite {
                    obj.insert("set_name".to_string(), json!(set_name));
                }
            }
        }
        if let Some(ref cid) = n.collection_id {
            if !cid.trim().is_empty() {
                fields.insert("collection_id".to_string());
                if !manual_overwrite {
                    obj.insert("collection_id".to_string(), json!(cid));
                }
            }
        }
        if n.lock_data {
            obj.insert("lock_data".to_string(), json!(true));
        }
        if !manual_overwrite {
            if let Some(url) = n
                .thumbs
                .iter()
                .map(|s| s.trim())
                .find(|s| s.starts_with("http://") || s.starts_with("https://"))
            {
                obj.insert("nfo_poster_url".to_string(), json!(url));
            }
            if let Some(url) = n
                .fanarts
                .iter()
                .map(|s| s.trim())
                .find(|s| s.starts_with("http://") || s.starts_with("https://"))
            {
                obj.insert("nfo_backdrop_url".to_string(), json!(url));
            }
        }
        if !n.genres.is_empty() {
            fields.insert("genres".to_string());
        }
        if !n.directors.is_empty() || !n.writers.is_empty() || !n.actors.is_empty() {
            fields.insert("credits".to_string());
        }

        obj.insert(
            "local_fields".to_string(),
            json!(fields.into_iter().collect::<Vec<_>>()),
        );
    }

    if has_local_poster {
        obj.insert("local_poster".to_string(), json!(true));
    }
    if has_local_backdrop {
        obj.insert("local_backdrop".to_string(), json!(true));
    }
    if let Some(logo) = local_clearlogo {
        if !logo.trim().is_empty() {
            obj.insert("local_clearlogo".to_string(), json!(logo));
        }
    }
    if let Some((sno, sp)) = season_poster {
        if !sp.trim().is_empty() {
            let mut sp_map = obj
                .get("season_posters")
                .and_then(|v| v.as_object().cloned())
                .unwrap_or_default();
            sp_map.insert(sno.to_string(), json!(sp));
            obj.insert(
                "season_posters".to_string(),
                serde_json::Value::Object(sp_map),
            );
        }
    }
    if let Some((sno, snfo)) = season_nfo {
        let mut seasons_map = obj
            .get("seasons")
            .and_then(|v| v.as_object().cloned())
            .unwrap_or_default();
        let mut entry = serde_json::Map::new();
        if let Some(ref t) = snfo.title {
            entry.insert("title".to_string(), json!(t));
        }
        if let Some(ref st) = snfo.sort_title {
            entry.insert("sort_title".to_string(), json!(st));
        }
        if let Some(ref ov) = snfo.overview {
            entry.insert("overview".to_string(), json!(ov));
        }
        if let Some(ref pr) = snfo.premiered {
            entry.insert("premiered".to_string(), json!(pr));
        }
        if let Some(y) = snfo.year {
            entry.insert("year".to_string(), json!(y));
        }
        if !entry.is_empty() {
            seasons_map.insert(sno.to_string(), serde_json::Value::Object(entry));
            obj.insert(
                "seasons".to_string(),
                serde_json::Value::Object(seasons_map),
            );
        }
    }

    let encoded = serde_json::to_string(&serde_json::Value::Object(obj))
        .map_err(|e| FiraError::internal(format!("encode overlay_json: {e}")))?;
    tx.execute(
        "UPDATE media_item SET overlay_json = ?1, updated_at = ?2 WHERE id = ?3",
        params![encoded, now, item_id],
    )
    .db()?;
    Ok(())
}

fn resolve_nfo_actor_thumb(
    actor_name: &str,
    raw_thumb: Option<&str>,
    resolved_artwork: &HashMap<String, String>,
) -> Option<String> {
    if let Some(raw) = raw_thumb.map(str::trim).filter(|s| !s.is_empty()) {
        if let Some(mapped) = resolved_artwork.get(raw) {
            return Some(mapped.clone());
        }
        if raw.starts_with("http://") || raw.starts_with("https://") {
            return Some(raw.to_string());
        }
        let path = std::path::Path::new(raw);
        if path.is_absolute() && path.is_file() {
            return Some(raw.to_string());
        }
    }
    let actor_key = format!("__actor_thumb__:{}", actor_name.trim().to_ascii_lowercase());
    resolved_artwork.get(&actor_key).cloned()
}

fn seed_nfo_credits_and_genres(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
    nfo: &fira_scanner::ParsedNfo,
    resolved_artwork: &HashMap<String, String>,
    now: i64,
) -> Result<()> {
    let manual_overwrite = tx
        .query_row(
            "SELECT overlay_json FROM media_item WHERE id = ?1",
            params![item_id],
            |r| r.get::<_, String>(0),
        )
        .optional()
        .db()?
        .and_then(|raw| serde_json::from_str::<serde_json::Value>(&raw).ok())
        .and_then(|v| v.get("manual_overwrite").and_then(|b| b.as_bool()))
        .unwrap_or(false);

    if !nfo.genres.is_empty() {
        let existing_genres: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_genre WHERE item_id = ?1",
                params![item_id],
                |r| r.get(0),
            )
            .db()?;
        if existing_genres == 0 || !manual_overwrite {
            crate::credits::upsert_item_genres_tx(tx, item_id, &nfo.genres)?;
        }
    }

    if !nfo.directors.is_empty() || !nfo.writers.is_empty() || !nfo.actors.is_empty() {
        let existing_credits: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_credit WHERE item_id = ?1",
                params![item_id],
                |r| r.get(0),
            )
            .db()?;
        if existing_credits == 0 || !manual_overwrite {
            let mut inputs =
                Vec::with_capacity(nfo.directors.len() + nfo.writers.len() + nfo.actors.len());
            let mut pos: u32 = 0;
            for dir in &nfo.directors {
                inputs.push(CreditInput {
                    name: dir.clone(),
                    original_name: None,
                    tmdb_id: None,
                    biography: None,
                    profile_image_path: None,
                    role: CreditRole::Director,
                    character_name: None,
                    position: pos,
                });
                pos += 1;
            }
            for writer in &nfo.writers {
                inputs.push(CreditInput {
                    name: writer.clone(),
                    original_name: None,
                    tmdb_id: None,
                    biography: None,
                    profile_image_path: None,
                    role: CreditRole::Writer,
                    character_name: None,
                    position: pos,
                });
                pos += 1;
            }
            if !nfo.actor_details.is_empty() {
                for actor in &nfo.actor_details {
                    let profile_image_path = resolve_nfo_actor_thumb(
                        &actor.name,
                        actor.thumb.as_deref(),
                        resolved_artwork,
                    );
                    inputs.push(CreditInput {
                        name: actor.name.clone(),
                        original_name: None,
                        tmdb_id: None,
                        biography: None,
                        profile_image_path,
                        role: CreditRole::Actor,
                        character_name: actor.role.clone(),
                        position: pos,
                    });
                    pos += 1;
                }
            } else {
                for actor in &nfo.actors {
                    let profile_image_path = resolve_nfo_actor_thumb(actor, None, resolved_artwork);
                    inputs.push(CreditInput {
                        name: actor.clone(),
                        original_name: None,
                        tmdb_id: None,
                        biography: None,
                        profile_image_path,
                        role: CreditRole::Actor,
                        character_name: None,
                        position: pos,
                    });
                    pos += 1;
                }
            }
            crate::credits::upsert_item_credits_tx(tx, item_id, &inputs, now)?;
        }
    }

    Ok(())
}

fn apply_ingested_nsfw_fields(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
    nfo: Option<&fira_scanner::ParsedNfo>,
    now: i64,
) -> Result<()> {
    let release_code = nfo.and_then(|n| n.num.clone());
    let studio_name = nfo
        .and_then(|n| n.studios.first().cloned())
        .or_else(|| nfo.and_then(|n| n.maker.clone()));
    let series_name = nfo.and_then(|n| n.series.clone());
    let tags_json = nfo.and_then(|n| {
        if n.maker.is_none() && n.label.is_none() && n.tags.is_empty() {
            return None;
        }
        let tags = NsfwTags {
            maker: n.maker.clone(),
            label: n.label.clone(),
            extra_tags: n.tags.clone(),
            ..NsfwTags::default()
        };
        serde_json::to_string(&tags).ok()
    });
    tx.execute(
        "UPDATE media_item
         SET is_nsfw = 1,
             release_code = COALESCE(?1, release_code),
             studio_name = COALESCE(?2, studio_name),
             series_name = COALESCE(?3, series_name),
             nsfw_tags_json = COALESCE(?4, nsfw_tags_json),
             updated_at = ?5
         WHERE id = ?6",
        params![
            release_code,
            studio_name,
            series_name,
            tags_json,
            now,
            item_id
        ],
    )
    .db()?;
    Ok(())
}

fn fnv1a_64_extra(s: &str) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for b in s.as_bytes() {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    hash
}

fn build_extra_uid(source_id: i64, rel_path: &str, extra_kind: &str) -> String {
    let norm = rel_path.replace('\\', "/");
    let key = format!("{source_id}:{norm}");
    format!("extra:{extra_kind}:{:016x}", fnv1a_64_extra(&key))
}

fn list_item_ids_for_file_tx(tx: &rusqlite::Transaction<'_>, file_id: i64) -> Result<Vec<i64>> {
    let mut stmt = tx
        .prepare("SELECT item_id FROM media_item_file WHERE file_id = ?1")
        .db()?;
    let rows = stmt
        .query_map(params![file_id], |r| r.get::<_, i64>(0))
        .db()?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row.db()?);
    }
    Ok(out)
}

fn path_has_extra_subfolder_under(path: &str, parent_dir: &str) -> bool {
    let norm_path = path.replace('\\', "/");
    let norm_parent = parent_dir.trim_matches('/');
    let rest = norm_path
        .strip_prefix(norm_parent)
        .and_then(|s| s.strip_prefix('/'))
        .unwrap_or(&norm_path);
    let mut segments: Vec<&str> = rest.split('/').collect();
    if !segments.is_empty() {
        segments.pop(); // drop filename
    }
    segments
        .iter()
        .any(|seg| fira_scanner::classify_extra_dir_name(seg).is_some())
}

fn infer_parent_dir_for_regular_file(rel_path: &str) -> Option<String> {
    let norm = rel_path.replace('\\', "/");
    let parts: Vec<&str> = norm
        .trim_matches('/')
        .split('/')
        .filter(|s| !s.is_empty())
        .collect();
    if parts.len() <= 1 {
        return None;
    }
    let dir_segments = &parts[..parts.len() - 1];
    for idx in (0..dir_segments.len()).rev() {
        let seg = dir_segments[idx].trim();
        if seg.is_empty()
            || fira_scanner::classify_extra_dir_name(seg).is_some()
            || fira_scanner::smart_parser::parse_pure_season_dir(seg).is_some()
            || fira_scanner::smart_parser::is_generic_wrapper_dir(seg)
        {
            continue;
        }
        return Some(dir_segments[..=idx].join("/"));
    }
    None
}

fn resolve_extra_parent_id_tx(
    tx: &rusqlite::Transaction<'_>,
    source_id: i64,
    current_file_id: i64,
    extra_parent_dir: Option<&str>,
    extra_parent_title: Option<&str>,
    extra_year: Option<i32>,
    series_nfo: Option<&fira_scanner::ParsedNfo>,
) -> Result<Option<i64>> {
    // 1. 优先按继承到的 tvshow.nfo 外部 ID 精准命中父剧集
    if let Some(snfo) = series_nfo {
        if let Some(tid) = snfo.tmdb_id {
            if let Some(id) = tx
                .query_row(
                    "SELECT id FROM media_item WHERE kind = 'series' AND tmdb_id = ?1 LIMIT 1",
                    params![tid],
                    |r| r.get::<_, i64>(0),
                )
                .optional()
                .db()?
            {
                return Ok(Some(id));
            }
        }
        if let Some(bid) = snfo.bangumi_id {
            if let Some(id) = tx
                .query_row(
                    "SELECT id FROM media_item WHERE kind = 'series' AND bangumi_id = ?1 LIMIT 1",
                    params![bid],
                    |r| r.get::<_, i64>(0),
                )
                .optional()
                .db()?
            {
                return Ok(Some(id));
            }
        }
    }

    // 2. 按同媒体源内父目录前缀匹配正片电影或正片单集对应的父剧集
    if let Some(raw_dir) = extra_parent_dir {
        let norm_dir = raw_dir.replace('\\', "/");
        let norm_dir = norm_dir.trim_matches('/');
        if !norm_dir.is_empty() {
            let prefix = format!("{norm_dir}/");
            let upper = format!("{norm_dir}0");
            let mut stmt = tx
                .prepare(
                    "SELECT mf.path, mi.id, mi.kind, mi.parent_id
                     FROM media_file mf
                     INNER JOIN media_item_file mif ON mif.file_id = mf.id
                     INNER JOIN media_item mi ON mi.id = mif.item_id
                     WHERE mf.source_id = ?1
                       AND mf.id != ?2
                       AND mf.path >= ?3
                       AND mf.path < ?4
                       AND mi.kind IN ('movie', 'episode')
                     ORDER BY CASE WHEN mi.kind = 'movie' THEN 0 ELSE 1 END ASC, mi.id ASC",
                )
                .db()?;
            let rows = stmt
                .query_map(params![source_id, current_file_id, &prefix, &upper], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, i64>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, Option<i64>>(3)?,
                    ))
                })
                .db()?;
            for row in rows {
                let (path, item_id, kind, ep_parent_id) = row.db()?;
                if path_has_extra_subfolder_under(&path, norm_dir) {
                    continue;
                }
                if kind == "movie" {
                    return Ok(Some(item_id));
                }
                if kind == "episode" {
                    if let Some(pid) = ep_parent_id {
                        return Ok(Some(pid));
                    }
                }
            }
        }
    }

    // 3. 回退按规范化父片名 + 年份匹配（优先同源条目）
    let title_candidate = series_nfo
        .and_then(|n| n.title.as_deref())
        .filter(|s| !s.trim().is_empty())
        .or(extra_parent_title)
        .map(str::trim)
        .filter(|s| !s.is_empty());

    if let Some(parent_title) = title_candidate {
        let key = sort_key(parent_title);
        if !key.is_empty() {
            let matched: Option<i64> = tx
                .query_row(
                    "SELECT m.id
                     FROM media_item m
                     WHERE m.kind IN ('movie', 'series')
                       AND m.parent_id IS NULL
                       AND m.sort_title = ?1
                       AND (?2 IS NULL OR m.year IS NULL OR m.year = ?2)
                     ORDER BY
                       CASE WHEN EXISTS (
                         SELECT 1 FROM media_item_file mif
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         WHERE mif.item_id = m.id AND mf.source_id = ?3
                       ) OR EXISTS (
                         SELECT 1 FROM media_item ep
                         INNER JOIN media_item_file mif ON mif.item_id = ep.id
                         INNER JOIN media_file mf ON mf.id = mif.file_id
                         WHERE ep.parent_id = m.id AND ep.kind = 'episode' AND mf.source_id = ?3
                       ) THEN 0 ELSE 1 END ASC,
                       CASE WHEN m.year = ?2 THEN 0 ELSE 1 END ASC,
                       m.id ASC
                     LIMIT 1",
                    params![key, extra_year, source_id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            if matched.is_some() {
                return Ok(matched);
            }
        }
    }

    Ok(None)
}

fn reclassify_stale_links_for_file_tx(
    tx: &rusqlite::Transaction<'_>,
    file_id: i64,
    new_item_id: i64,
    prev_item_ids: &[i64],
) -> Result<()> {
    let new_item_info: Option<(String, Option<i64>)> = tx
        .query_row(
            "SELECT uid, parent_id FROM media_item WHERE id = ?1",
            params![new_item_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .db()?;
    let new_uid = new_item_info.as_ref().map(|(u, _)| u.clone());
    let new_parent_id = new_item_info.as_ref().and_then(|(_, p)| *p);
    let mut candidate_parents: HashSet<i64> = HashSet::new();
    for &old_id in prev_item_ids {
        if old_id == new_item_id {
            continue;
        }
        // 当文件因本地 NFO 提供了 `tmdbid`/`bangumiid`/`imdb_id` 而升级到新 UID 时，平滑迁移观影进度与片单归属。
        if let Some(ref target_uid) = new_uid {
            if let Some(old_uid) = tx
                .query_row(
                    "SELECT uid FROM media_item WHERE id = ?1",
                    params![old_id],
                    |r| r.get::<_, String>(0),
                )
                .optional()
                .db()?
            {
                if old_uid != *target_uid {
                    let _ = tx.execute(
                        "UPDATE OR IGNORE watch_progress SET item_uid = ?1 WHERE item_uid = ?2",
                        params![target_uid, old_uid],
                    );
                    let _ = tx.execute(
                        "UPDATE OR IGNORE profile_watch_progress SET item_uid = ?1 WHERE item_uid = ?2",
                        params![target_uid, old_uid],
                    );
                    let _ = tx.execute(
                        "UPDATE OR IGNORE collection_item SET item_id = ?1 WHERE item_id = ?2",
                        params![new_item_id, old_id],
                    );
                }
            }
        }
        tx.execute(
            "DELETE FROM media_item_file WHERE item_id = ?1 AND file_id = ?2",
            params![old_id, file_id],
        )
        .db()?;

        let remaining_files: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                params![old_id],
                |r| r.get(0),
            )
            .db()?;
        let remaining_children: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                params![old_id],
                |r| r.get(0),
            )
            .db()?;
        if remaining_files == 0 && remaining_children == 0 {
            if let Some(old_parent) = tx
                .query_row(
                    "SELECT parent_id FROM media_item WHERE id = ?1",
                    params![old_id],
                    |r| r.get::<_, Option<i64>>(0),
                )
                .optional()
                .db()?
                .flatten()
            {
                candidate_parents.insert(old_parent);
            }
            tx.execute(
                "DELETE FROM search_index WHERE item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute(
                "DELETE FROM collection_item WHERE item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute(
                "DELETE FROM enrich_candidate WHERE media_item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute(
                "DELETE FROM media_credit WHERE item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute(
                "DELETE FROM media_genre WHERE item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute(
                "DELETE FROM offline_download WHERE item_id = ?1",
                params![old_id],
            )
            .db()?;
            tx.execute("DELETE FROM media_item WHERE id = ?1", params![old_id])
                .db()?;
        }
    }

    for pid in candidate_parents {
        let remaining_children: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                params![pid],
                |r| r.get(0),
            )
            .db()?;
        let remaining_files: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                params![pid],
                |r| r.get(0),
            )
            .db()?;
        if remaining_children == 0 && remaining_files == 0 {
            if let Some(target_pid) = new_parent_id.filter(|&np| np != pid) {
                let _ = tx.execute(
                    "UPDATE OR IGNORE collection_item SET item_id = ?1 WHERE item_id = ?2",
                    params![target_pid, pid],
                );
            }
            tx.execute("DELETE FROM search_index WHERE item_id = ?1", params![pid])
                .db()?;
            tx.execute(
                "DELETE FROM collection_item WHERE item_id = ?1",
                params![pid],
            )
            .db()?;
            tx.execute(
                "DELETE FROM enrich_candidate WHERE media_item_id = ?1",
                params![pid],
            )
            .db()?;
            tx.execute("DELETE FROM media_credit WHERE item_id = ?1", params![pid])
                .db()?;
            tx.execute("DELETE FROM media_genre WHERE item_id = ?1", params![pid])
                .db()?;
            tx.execute(
                "DELETE FROM offline_download WHERE item_id = ?1",
                params![pid],
            )
            .db()?;
            tx.execute(
                "DELETE FROM media_item WHERE id = ?1 AND kind = 'series'",
                params![pid],
            )
            .db()?;
        }
    }

    Ok(())
}

fn reattach_unlinked_extras_tx(
    tx: &rusqlite::Transaction<'_>,
    source_id: i64,
    newly_ingested_parents: &[(i64, Option<String>, String)],
    now: i64,
) -> Result<()> {
    let mut stmt = tx
        .prepare(
            "SELECT mi.id, mf.path
             FROM media_item mi
             INNER JOIN media_item_file mif ON mif.item_id = mi.id
             INNER JOIN media_file mf ON mf.id = mif.file_id
             WHERE mf.source_id = ?1
               AND mi.kind = 'other'
               AND mi.parent_id IS NULL
               AND COALESCE(mi.extra_type, '') != ''",
        )
        .db()?;
    let orphan_extras: Vec<(i64, String)> = stmt
        .query_map(params![source_id], |r| Ok((r.get(0)?, r.get(1)?)))
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    drop(stmt);

    for (extra_id, extra_path) in orphan_extras {
        let file_name = extra_path.rsplit('/').next().unwrap_or(&extra_path);
        let Some(detected) = fira_scanner::detect_jellyfin_extra(&extra_path, file_name) else {
            continue;
        };
        let detected_dir = detected
            .parent_dir
            .as_deref()
            .map(|d| d.replace('\\', "/").trim_matches('/').to_string());
        let detected_title_key = detected.parent_title.as_deref().map(sort_key);

        let matched_parent = newly_ingested_parents
            .iter()
            .find(|(_, pdir, ptitle_key)| {
                let dir_match = match (detected_dir.as_deref(), pdir.as_deref()) {
                    (Some(a), Some(b)) if !a.is_empty() && !b.is_empty() => a == b,
                    _ => false,
                };
                let title_match = detected_title_key
                    .as_deref()
                    .is_some_and(|tk| !tk.is_empty() && tk == ptitle_key.as_str());
                dir_match || title_match
            })
            .map(|(pid, _, _)| *pid);

        if let Some(pid) = matched_parent {
            tx.execute(
                "UPDATE media_item SET parent_id = ?1, updated_at = ?2 WHERE id = ?3",
                params![pid, now, extra_id],
            )
            .db()?;
        }
    }

    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn purge_media_item_tx(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
    deleted_item_ids: &mut HashSet<i64>,
    deleted_uids: &mut HashSet<String>,
    affected_parents: &mut HashSet<i64>,
    affected_person_ids: &mut HashSet<i64>,
    affected_genre_ids: &mut HashSet<i64>,
    removed_offline_paths: &mut Vec<(MediaItemId, String)>,
) -> Result<()> {
    let row: Option<(String, Option<i64>)> = tx
        .query_row(
            "SELECT uid, parent_id FROM media_item WHERE id = ?1",
            params![item_id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .db()?;
    let Some((uid, parent_id)) = row else {
        return Ok(());
    };

    if let Some(pid) = parent_id {
        affected_parents.insert(pid);
    }

    {
        let mut stmt = tx
            .prepare("SELECT person_id FROM media_credit WHERE item_id = ?1")
            .db()?;
        let rows = stmt
            .query_map(params![item_id], |r| r.get::<_, i64>(0))
            .db()?;
        for r in rows {
            affected_person_ids.insert(r.db()?);
        }
    }
    {
        let mut stmt = tx
            .prepare("SELECT genre_id FROM media_genre WHERE item_id = ?1")
            .db()?;
        let rows = stmt
            .query_map(params![item_id], |r| r.get::<_, i64>(0))
            .db()?;
        for r in rows {
            affected_genre_ids.insert(r.db()?);
        }
    }
    if let Some(local_path) = tx
        .query_row(
            "SELECT local_path FROM offline_download WHERE item_id = ?1",
            params![item_id],
            |r| r.get::<_, String>(0),
        )
        .optional()
        .db()?
    {
        if !local_path.trim().is_empty() {
            removed_offline_paths.push((MediaItemId(item_id), local_path));
        }
    }

    tx.execute(
        "DELETE FROM search_index WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute(
        "DELETE FROM collection_item WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute(
        "DELETE FROM enrich_candidate WHERE media_item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute(
        "DELETE FROM media_credit WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute(
        "DELETE FROM media_genre WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute(
        "DELETE FROM offline_download WHERE item_id = ?1",
        params![item_id],
    )
    .db()?;
    tx.execute("DELETE FROM media_item WHERE id = ?1", params![item_id])
        .db()?;

    deleted_item_ids.insert(item_id);
    deleted_uids.insert(uid);
    Ok(())
}

/// 清理已移除条目对应的非外键 UID 表（观影进度、分档案进度、片头片尾区间）以及失去全部引用的演职员/类型行。
fn finalize_purged_items_tx(
    tx: &rusqlite::Transaction<'_>,
    deleted_uids: &HashSet<String>,
    affected_person_ids: &HashSet<i64>,
    affected_genre_ids: &HashSet<i64>,
) -> Result<()> {
    for uid in deleted_uids {
        let still_exists: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item WHERE uid = ?1",
                params![uid],
                |r| r.get(0),
            )
            .db()?;
        if still_exists == 0 {
            tx.execute(
                "DELETE FROM watch_progress WHERE item_uid = ?1",
                params![uid],
            )
            .db()?;
            tx.execute(
                "DELETE FROM profile_watch_progress WHERE media_uid = ?1",
                params![uid],
            )
            .db()?;
            tx.execute(
                "DELETE FROM intro_segment WHERE item_stable_id = ?1",
                params![uid],
            )
            .db()?;
            tx.execute(
                "DELETE FROM video_bookmark WHERE item_uid = ?1",
                params![uid],
            )
            .db()?;
        }
    }

    for person_id in affected_person_ids {
        let refs: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_credit WHERE person_id = ?1",
                params![person_id],
                |r| r.get(0),
            )
            .db()?;
        if refs == 0 {
            tx.execute("DELETE FROM person WHERE id = ?1", params![person_id])
                .db()?;
        }
    }
    for genre_id in affected_genre_ids {
        let refs: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_genre WHERE genre_id = ?1",
                params![genre_id],
                |r| r.get(0),
            )
            .db()?;
        if refs == 0 {
            tx.execute("DELETE FROM genre WHERE id = ?1", params![genre_id])
                .db()?;
        }
    }
    Ok(())
}

/// 在给定连接上事务性执行孤立影视条目与悬空文件清理（供 `Library::open` 启动自愈与 `Library::purge_orphan_media` 复用）。
pub(crate) fn purge_orphan_media_conn(
    conn: &mut rusqlite::Connection,
) -> Result<OrphanPurgeReport> {
    let tx = conn.transaction().db()?;
    let mut report = OrphanPurgeReport::default();
    let mut items_with_removed_files: HashSet<i64> = HashSet::new();

    // 1. 删除所属媒体源已不存在的悬空 media_file，并先记录受影响的影视条目以便刷新多版本画质徽章。
    {
        let mut stmt = tx
            .prepare(
                "SELECT DISTINCT mif.item_id
                 FROM media_item_file mif
                 INNER JOIN media_file mf ON mf.id = mif.file_id
                 WHERE mf.source_id NOT IN (SELECT id FROM source)",
            )
            .db()?;
        let rows = stmt.query_map([], |r| r.get::<_, i64>(0)).db()?;
        for r in rows {
            items_with_removed_files.insert(r.db()?);
        }
    }
    tx.execute(
        "DELETE FROM media_item_file
         WHERE file_id IN (SELECT id FROM media_file WHERE source_id NOT IN (SELECT id FROM source))",
        [],
    )
    .db()?;
    tx.execute(
        "DELETE FROM media_stream
         WHERE file_id IN (SELECT id FROM media_file WHERE source_id NOT IN (SELECT id FROM source))",
        [],
    )
    .db()?;
    let removed_files = tx
        .execute(
            "DELETE FROM media_file WHERE source_id NOT IN (SELECT id FROM source)",
            [],
        )
        .db()?;
    report.removed_dangling_files = removed_files as u64;
    // 顺带清理指向不存在 media_file 的孤立 media_stream。
    tx.execute(
        "DELETE FROM media_stream WHERE file_id NOT IN (SELECT id FROM media_file)",
        [],
    )
    .db()?;

    // 2. 删除指向不存在 file_id 或 item_id 的悬空 media_item_file 映射行。
    {
        let mut stmt = tx
            .prepare(
                "SELECT DISTINCT item_id
                 FROM media_item_file
                 WHERE file_id NOT IN (SELECT id FROM media_file)
                   AND item_id IN (SELECT id FROM media_item)",
            )
            .db()?;
        let rows = stmt.query_map([], |r| r.get::<_, i64>(0)).db()?;
        for r in rows {
            items_with_removed_files.insert(r.db()?);
        }
    }
    let removed_links = tx
        .execute(
            "DELETE FROM media_item_file
             WHERE file_id NOT IN (SELECT id FROM media_file)
                OR item_id NOT IN (SELECT id FROM media_item)",
            [],
        )
        .db()?;
    report.removed_dangling_links = removed_links as u64;

    // 3. 收集并彻底清理所有非 series 且零剩余关联文件的孤立 media_item，随后自底向上清理零子集零文件的 series。
    let mut deleted_item_ids: HashSet<i64> = HashSet::new();
    let mut deleted_uids: HashSet<String> = HashSet::new();
    let mut affected_parents: HashSet<i64> = HashSet::new();
    let mut affected_person_ids: HashSet<i64> = HashSet::new();
    let mut affected_genre_ids: HashSet<i64> = HashSet::new();

    let orphan_non_series: Vec<i64> = {
        let mut stmt = tx
            .prepare(
                "SELECT mi.id
                 FROM media_item mi
                 WHERE mi.kind != 'series'
                   AND NOT EXISTS (SELECT 1 FROM media_item_file mif WHERE mif.item_id = mi.id)
                   AND NOT EXISTS (SELECT 1 FROM media_item child WHERE child.parent_id = mi.id)",
            )
            .db()?;
        let rows = stmt.query_map([], |r| r.get::<_, i64>(0)).db()?;
        let mut ids = Vec::new();
        for r in rows {
            ids.push(r.db()?);
        }
        ids
    };
    for item_id in orphan_non_series {
        purge_media_item_tx(
            &tx,
            item_id,
            &mut deleted_item_ids,
            &mut deleted_uids,
            &mut affected_parents,
            &mut affected_person_ids,
            &mut affected_genre_ids,
            &mut report.removed_offline_paths,
        )?;
    }

    // 自底向上迭代清理所有无剩余子集且无直接文件的 series 条目（支持多层嵌套）。
    loop {
        let empty_series: Vec<i64> = {
            let mut stmt = tx
                .prepare(
                    "SELECT mi.id
                     FROM media_item mi
                     WHERE mi.kind = 'series'
                       AND NOT EXISTS (SELECT 1 FROM media_item child WHERE child.parent_id = mi.id)
                       AND NOT EXISTS (SELECT 1 FROM media_item_file mif WHERE mif.item_id = mi.id)",
                )
                .db()?;
            let rows = stmt.query_map([], |r| r.get::<_, i64>(0)).db()?;
            let mut ids = Vec::new();
            for r in rows {
                ids.push(r.db()?);
            }
            ids
        };
        if empty_series.is_empty() {
            break;
        }
        for series_id in empty_series {
            purge_media_item_tx(
                &tx,
                series_id,
                &mut deleted_item_ids,
                &mut deleted_uids,
                &mut affected_parents,
                &mut affected_person_ids,
                &mut affected_genre_ids,
                &mut report.removed_offline_paths,
            )?;
        }
    }

    // 4. 清理 FTS5 search_index 中指向已不存在 media_item 的幽灵检索行。
    let removed_fts = tx
        .execute(
            "DELETE FROM search_index WHERE item_id NOT IN (SELECT id FROM media_item)",
            [],
        )
        .db()?;
    report.removed_dangling_fts = removed_fts as u64;

    // 5. 复用统一逻辑清理非外键 UID 表（进度/分档案进度/跳过区间）与孤立演职员/类型标签。
    finalize_purged_items_tx(
        &tx,
        &deleted_uids,
        &affected_person_ids,
        &affected_genre_ids,
    )?;

    // 6. 对因删除悬空文件而受影响但仍有其他来源文件存活的多版本条目刷新分辨率/HDR/编码徽章。
    for item_id in items_with_removed_files {
        if deleted_item_ids.contains(&item_id) {
            continue;
        }
        let remaining_files: i64 = tx
            .query_row(
                "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                params![item_id],
                |r| r.get(0),
            )
            .db()?;
        if remaining_files > 0 {
            refresh_surviving_item_badges_tx(&tx, item_id)?;
            report.refreshed_items += 1;
        }
    }

    let mut sorted_ids: Vec<MediaItemId> = deleted_item_ids.into_iter().map(MediaItemId).collect();
    sorted_ids.sort_by_key(|m| m.0);
    report.removed_item_ids = sorted_ids;

    tx.commit().db()?;
    Ok(report)
}

struct SurvivingFileBadgeRow {
    version_label: String,
    width: Option<i64>,
    height: Option<i64>,
    hdr_type: String,
    video_codec: Option<String>,
    duration_ms: i64,
}

pub(crate) fn refresh_surviving_item_badges_tx(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
) -> Result<()> {
    let best: Option<SurvivingFileBadgeRow> = tx
        .query_row(
            "SELECT mif.version_label, mf.width, mf.height, mf.hdr_type, mf.video_codec, mf.duration_ms
             FROM media_item_file mif
             INNER JOIN media_file mf ON mf.id = mif.file_id
             WHERE mif.item_id = ?1
             ORDER BY mif.quality_score DESC, mf.size DESC, mf.id ASC
             LIMIT 1",
            params![item_id],
            |r| {
                Ok(SurvivingFileBadgeRow {
                    version_label: r.get(0)?,
                    width: r.get(1)?,
                    height: r.get(2)?,
                    hdr_type: r.get(3)?,
                    video_codec: r.get(4)?,
                    duration_ms: r.get(5)?,
                })
            },
        )
        .optional()
        .db()?;

    let Some(SurvivingFileBadgeRow {
        version_label,
        width,
        height,
        hdr_type,
        video_codec,
        duration_ms,
    }) = best
    else {
        return Ok(());
    };

    let res_badge = height
        .or_else(|| width.map(|w| w * 9 / 16))
        .and_then(|h| {
            if h >= 4000 {
                Some("8K".to_string())
            } else if h >= 2000 {
                Some("4K".to_string())
            } else if h >= 1350 {
                Some("2K".to_string())
            } else if h >= 1000 {
                Some("1080p".to_string())
            } else if h >= 680 {
                Some("720p".to_string())
            } else if h > 0 {
                Some(format!("{h}p"))
            } else {
                None
            }
        })
        .or_else(|| {
            let trimmed = version_label.trim();
            (!trimmed.is_empty()).then(|| trimmed.to_string())
        });
    let hdr_badge = HdrFormat::parse(&hdr_type).badge().map(str::to_string);

    tx.execute(
        "UPDATE media_item
         SET resolution_badge = COALESCE(?1, resolution_badge),
             hdr_badge = ?2,
             video_codec = COALESCE(?3, video_codec),
             duration_ms = CASE WHEN ?4 > 0 THEN ?4 ELSE duration_ms END,
             updated_at = ?5
         WHERE id = ?6",
        params![
            res_badge,
            hdr_badge,
            video_codec,
            duration_ms,
            now_ms(),
            item_id,
        ],
    )
    .db()?;
    Ok(())
}

pub(crate) fn link_item_file(
    tx: &rusqlite::Transaction<'_>,
    item_id: i64,
    file_id: i64,
    version_label: &str,
) -> Result<()> {
    let score: i64 = match version_label {
        "4K" => 400,
        "2K" => 300,
        "1080p" => 200,
        "720p" => 100,
        _ => 50,
    };
    tx.execute(
        "INSERT INTO media_item_file(item_id, file_id, version_label, quality_score)
         VALUES (?1, ?2, ?3, ?4)
         ON CONFLICT(item_id, file_id) DO UPDATE SET
           version_label = excluded.version_label,
           quality_score = excluded.quality_score",
        params![item_id, file_id, version_label, score],
    )
    .db()?;
    Ok(())
}

pub(crate) fn insert_stream(
    tx: &rusqlite::Transaction<'_>,
    file_id: i64,
    s: &MediaStreamInfo,
) -> Result<()> {
    tx.execute(
        "INSERT INTO media_stream
         (file_id, stream_index, kind, codec, language, title, width, height, channels, is_default, is_forced, is_external, external_path)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
        params![
            file_id,
            s.index,
            s.kind.as_str(),
            s.codec,
            s.language,
            s.title,
            s.width.map(i64::from),
            s.height.map(i64::from),
            s.channels.map(i64::from),
            i32::from(s.is_default),
            i32::from(s.is_forced),
            i32::from(s.is_external),
            s.external_path,
        ],
    )
    .db()?;
    Ok(())
}

/// 批量为分页结果中的剧集条目填充子分集数量，消除逐行关联子查询开销（P1-2）。
pub(crate) fn populate_episode_counts(
    conn: &rusqlite::Connection,
    items: &mut [MediaItemSummary],
) -> Result<()> {
    let mut series_ids: Vec<i64> = items
        .iter()
        .filter(|it| it.kind == MediaKind::Series)
        .map(|it| it.id.0)
        .collect();
    if series_ids.is_empty() {
        return Ok(());
    }
    series_ids.sort_unstable();
    series_ids.dedup();

    let mut counts: HashMap<i64, u32> = HashMap::with_capacity(series_ids.len());
    for chunk in series_ids.chunks(500) {
        let placeholders = (1..=chunk.len())
            .map(|i| format!("?{i}"))
            .collect::<Vec<_>>()
            .join(", ");
        let sql = format!(
            "SELECT parent_id, COUNT(*)
             FROM media_item
             WHERE kind = 'episode' AND parent_id IN ({placeholders})
             GROUP BY parent_id"
        );
        let mut stmt = conn.prepare(&sql).db()?;
        let params: Vec<rusqlite::types::Value> = chunk
            .iter()
            .copied()
            .map(rusqlite::types::Value::Integer)
            .collect();
        let rows = stmt
            .query_map(rusqlite::params_from_iter(params.iter()), |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, i64>(1)?.max(0) as u32))
            })
            .db()?;
        for row in rows {
            let (pid, cnt) = row.db()?;
            counts.insert(pid, cnt);
        }
    }

    for item in items.iter_mut() {
        if item.kind == MediaKind::Series {
            item.child_count = counts.get(&item.id.0).copied().unwrap_or(0);
        }
    }
    Ok(())
}

fn collect_summaries(
    stmt: &mut rusqlite::Statement<'_>,
    params: impl rusqlite::Params,
) -> Result<Vec<MediaItemSummary>> {
    let rows = stmt
        .query_map(params, |r| {
            let kind_str: String = r.get(2)?;
            Ok(MediaItemSummary {
                id: MediaItemId(r.get(0)?),
                uid: MediaUid(r.get(1)?),
                kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                parent_id: r.get::<_, Option<i64>>(3)?.map(MediaItemId),
                season_no: r.get::<_, Option<i64>>(4)?.map(|v| v as u32),
                episode_no: r.get::<_, Option<i64>>(5)?.map(|v| v as u32),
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

    let mut out = Vec::new();
    for item in rows {
        out.push(item.db()?);
    }
    Ok(out)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_scanner::filename::parse_video_filename;
    use fira_vfs::VfsPath;

    #[tokio::test]
    async fn ingests_anime_episodes_searches_pinyin_and_saves_progress() {
        let db_path =
            std::env::temp_dir().join(format!("fira_lib_test_{}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Anime".into(),
                addresses: vec!["C:\\Anime".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let scanned = vec![ScannedVideo {
            path: VfsPath::parse("Frieren/[ANi] 葬送的芙莉莲 - 01 [1080P].mp4").expect("path"),
            size: 500_000_000,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename("[ANi] 葬送的芙莉莲 - 01 [1080P].mp4", Some("Frieren")),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        }];

        let stats = lib
            .ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");
        assert_eq!(stats.added, 1);

        // 拼音首字母搜索命中
        let hits = lib.search_media("zsdfll", 10).await.expect("search");
        assert!(!hits.is_empty());
        assert!(hits.iter().any(|m| m.title.contains("葬送的芙莉莲")));

        // 详情页看到剧集下挂载了单集
        let series = hits
            .iter()
            .find(|m| m.kind == MediaKind::Series)
            .expect("series created");
        let detail = lib.get_media_detail(series.id).await.expect("detail");
        assert_eq!(detail.episodes.len(), 1);

        // 保存单集进度并出现在继续观看里
        let ep = &detail.episodes[0];
        lib.save_watch_progress(WatchProgress {
            item_uid: ep.uid.0.clone(),
            position_ms: 600_000,
            duration_ms: 1_440_000,
            ..Default::default()
        })
        .await
        .expect("save progress");

        let cw = lib.list_continue_watching(10).await.expect("cw");
        assert_eq!(cw.len(), 1);
        assert_eq!(cw[0].position_ms, 600_000);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn updates_source_and_reports_imported_in_dir() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_lib_source_browse_{}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Smb,
                name: "NAS Old".into(),
                addresses: vec!["smb://192.168.1.10/Media".into()],
                root_path: String::new(),
                credential_ref: Some("cred-old".into()),
                options: BTreeMap::from([("username".into(), "guest".into())]),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        lib.update_source(SourceConfig {
            id: Some(sid),
            kind: SourceKind::Smb,
            name: "NAS LivingRoom".into(),
            addresses: vec![
                "smb://192.168.1.10/Media".into(),
                "smb://100.64.0.10/Media".into(),
            ],
            root_path: "Movies".into(),
            credential_ref: Some("cred-new".into()),
            options: BTreeMap::from([("username".into(), "ao".into())]),
            enabled: false,
            allow_insecure_tls: false,
        })
        .await
        .expect("update source");

        let updated = lib.get_source(sid).await.expect("get source");
        assert_eq!(updated.config.name, "NAS LivingRoom");
        assert_eq!(updated.config.addresses.len(), 2);
        assert_eq!(updated.config.root_path, "Movies");
        assert_eq!(updated.config.credential_ref.as_deref(), Some("cred-new"));
        assert_eq!(
            updated.config.options.get("username").map(String::as_str),
            Some("ao")
        );
        assert!(!updated.config.enabled);

        let scanned = vec![
            ScannedVideo {
                path: VfsPath::parse("RootFilm.2024.mkv").expect("path"),
                size: 1_000,
                mtime_ms: 100,
                parsed: parse_video_filename("RootFilm.2024.mkv", None),
                nfo: None,
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Movies/Dune.2021.mkv").expect("path"),
                size: 2_000,
                mtime_ms: 100,
                parsed: parse_video_filename("Dune.2021.mkv", Some("Movies")),
                nfo: None,
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Movies/SciFi/Arrival.2016.mkv").expect("path"),
                size: 3_000,
                mtime_ms: 100,
                parsed: parse_video_filename("Arrival.2016.mkv", Some("SciFi")),
                nfo: None,
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
        ];
        lib.ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");

        let (root_files, root_folders) = lib.imported_in_dir(sid, "").await.expect("root imported");
        assert!(root_files.contains("RootFilm.2024.mkv"));
        assert_eq!(root_files.len(), 1);
        assert!(root_folders.contains("Movies"));
        assert_eq!(root_folders.len(), 1);

        let (sub_files, sub_folders) = lib
            .imported_in_dir(sid, "/Movies/")
            .await
            .expect("sub imported");
        assert!(sub_files.contains("Movies/Dune.2021.mkv"));
        assert_eq!(sub_files.len(), 1);
        assert!(sub_folders.contains("SciFi"));
        assert_eq!(sub_folders.len(), 1);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn set_item_watched_toggles_reliably_and_preserves_duration() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_set_item_watched_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Test".into(),
                addresses: vec!["/tmp".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let scanned = vec![
            ScannedVideo {
                path: VfsPath::parse("Dune.2021.mkv").expect("path"),
                size: 1_000,
                mtime_ms: 100,
                parsed: parse_video_filename("Dune.2021.mkv", None),
                nfo: None,
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 9_300_000,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Andor/Andor.S01E01.mkv").expect("path"),
                size: 500,
                mtime_ms: 100,
                parsed: parse_video_filename("Andor.S01E01.mkv", Some("Andor")),
                nfo: None,
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
            ScannedVideo {
                path: VfsPath::parse("Andor/Andor.S01E02.mkv").expect("path"),
                size: 500,
                mtime_ms: 100,
                parsed: parse_video_filename("Andor.S01E02.mkv", Some("Andor")),
                nfo: None,
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            },
        ];
        lib.ingest_scanned_videos(sid, scanned)
            .await
            .expect("ingest");

        let movies = lib.list_media(Some(MediaKind::Movie), 10, 0).await.unwrap();
        let movie_id = movies[0].id;
        let movie_uid = movies[0].uid.0.clone();

        // Mark watched
        lib.set_item_watched(movie_id, true).await.unwrap();
        let wp1 = lib
            .watch_progress(movie_uid.clone())
            .await
            .unwrap()
            .unwrap();
        assert!(wp1.is_watched);
        assert_eq!(wp1.duration_ms, 9_300_000);
        assert_eq!(wp1.position_ms, 9_300_000);

        // Unmark watched (must reliably clear is_watched=false & position_ms=0!)
        lib.set_item_watched(movie_id, false).await.unwrap();
        let wp2 = lib
            .watch_progress(movie_uid.clone())
            .await
            .unwrap()
            .unwrap();
        assert!(!wp2.is_watched);
        assert_eq!(wp2.position_ms, 0);
        assert_eq!(wp2.duration_ms, 9_300_000);

        // Re-mark watched preserves duration
        lib.set_item_watched(movie_id, true).await.unwrap();
        let wp3 = lib.watch_progress(movie_uid).await.unwrap().unwrap();
        assert!(wp3.is_watched);
        assert_eq!(wp3.duration_ms, 9_300_000);
        assert_eq!(wp3.position_ms, 9_300_000);

        // Season toggle
        let series = lib
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap();
        let series_id = series[0].id;
        let marked = lib.set_season_watched(series_id, 1, true).await.unwrap();
        assert_eq!(marked, 2);
        let detail = lib.get_media_detail(series_id).await.unwrap();
        assert!(detail.episodes.iter().all(|e| e.is_watched));

        let unmarked = lib.set_season_watched(series_id, 1, false).await.unwrap();
        assert_eq!(unmarked, 2);
        let detail2 = lib.get_media_detail(series_id).await.unwrap();
        assert!(detail2
            .episodes
            .iter()
            .all(|e| !e.is_watched && e.position_ms == 0));

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn delete_source_purges_all_exclusive_media_and_preserves_other_sources() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_delete_source_full_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        // Source A: SMB NAS (to be deleted)
        let src_a = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Smb,
                name: "NAS A".into(),
                addresses: vec!["smb://nas-a/media".into()],
                root_path: String::new(),
                credential_ref: Some("cred-nas-a".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add src_a");

        // Source B: Local (must remain untouched)
        let src_b = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local B".into(),
                addresses: vec!["/mnt/local-b".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add src_b");

        // Source C: NSFW Vault source
        let mut nsfw_opts = BTreeMap::new();
        nsfw_opts.insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
        let src_c = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Private Vault".into(),
                addresses: vec!["/mnt/vault".into()],
                root_path: String::new(),
                credential_ref: None,
                options: nsfw_opts,
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add src_c");

        let make_video =
            |rel: &str, parent: Option<&str>, height: Option<u32>, hdr: HdrFormat, codec: &str| {
                ScannedVideo {
                    path: VfsPath::parse(rel).expect("path"),
                    size: 4_000_000_000,
                    mtime_ms: 1000,
                    parsed: parse_video_filename(rel.rsplit('/').next().unwrap_or(rel), parent),
                    nfo: None,
                    series_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 7_200_000,
                        width: height.map(|h| h * 16 / 9),
                        height,
                        hdr,
                        video_codec: Some(codec.into()),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                }
            };

        // Ingest Source A:
        // - Exclusive movie: Blade Runner 2049
        // - Exclusive TV series: Severance (S01E01, S01E02)
        // - Multi-version movie (shared with B): Dune 4K HDR10
        // - Multi-source series (shared with B): Andor S01E01
        lib.ingest_scanned_videos(
            src_a,
            vec![
                make_video(
                    "Movies/Blade.Runner.2049.2017.2160p.mkv",
                    Some("Movies"),
                    Some(2160),
                    HdrFormat::Hdr10,
                    "hevc",
                ),
                make_video(
                    "TV/Severance/Severance.S01E01.mkv",
                    Some("Severance"),
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
                make_video(
                    "TV/Severance/Severance.S01E02.mkv",
                    Some("Severance"),
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
                make_video(
                    "Movies/Dune.2021.2160p.HDR10.mkv",
                    Some("Movies"),
                    Some(2160),
                    HdrFormat::Hdr10,
                    "hevc",
                ),
                make_video(
                    "TV/Andor/Andor.S01E01.mkv",
                    Some("Andor"),
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
            ],
        )
        .await
        .expect("ingest src_a");

        // Ingest Source B:
        // - Exclusive movie: Arrival
        // - Shared multi-version movie: Dune 1080p SDR
        // - Shared series episode: Andor S01E02
        lib.ingest_scanned_videos(
            src_b,
            vec![
                make_video(
                    "Arrival.2016.1080p.mkv",
                    None,
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
                make_video(
                    "Dune.2021.1080p.mkv",
                    None,
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
                make_video(
                    "Andor/Andor.S01E02.mkv",
                    Some("Andor"),
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                ),
            ],
        )
        .await
        .expect("ingest src_b");

        // Ingest Source C (NSFW)
        let mut nsfw_video = make_video("SSIS-123-C.mkv", None, Some(1080), HdrFormat::Sdr, "h264");
        nsfw_video.nfo = Some(fira_scanner::ParsedNfo {
            title: Some("Vault Title SSIS-123".into()),
            num: Some("SSIS-123".into()),
            studios: vec!["S1".into()],
            series: Some("Vault Series".into()),
            actors: vec!["Vault Actress".into()],
            ..Default::default()
        });
        lib.ingest_scanned_videos(src_c, vec![nsfw_video])
            .await
            .expect("ingest src_c");

        let all_before = lib.list_media(None, 50, 0).await.expect("list before");
        let blade = all_before
            .iter()
            .find(|m| m.title.contains("Blade Runner"))
            .expect("blade runner")
            .clone();
        let severance = all_before
            .iter()
            .find(|m| m.title.contains("Severance"))
            .expect("severance")
            .clone();
        let dune = all_before
            .iter()
            .find(|m| m.title.contains("Dune"))
            .expect("dune")
            .clone();
        let arrival = all_before
            .iter()
            .find(|m| m.title.contains("Arrival"))
            .expect("arrival")
            .clone();
        let andor = all_before
            .iter()
            .find(|m| m.title.contains("Andor"))
            .expect("andor")
            .clone();

        let sev_detail = lib
            .get_media_detail(severance.id)
            .await
            .expect("sev detail");
        assert_eq!(sev_detail.episodes.len(), 2);
        let sev_ep1 = sev_detail.episodes[0].clone();

        // Attach credits, genres, collection membership, watch progress, profile progress, intro segment, offline download, enrich candidate
        lib.upsert_item_credits(
            blade.id,
            vec![CreditInput {
                name: "Ryan Gosling".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Actor,
                character_name: Some("K".into()),
                position: 0,
            }],
        )
        .await
        .expect("blade credits");
        lib.upsert_item_credits(
            dune.id,
            vec![CreditInput {
                name: "Denis Villeneuve".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Director,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .expect("dune credits");
        lib.upsert_item_genres(blade.id, vec!["Cyberpunk".into(), "Sci-Fi".into()])
            .await
            .expect("blade genres");
        lib.upsert_item_genres(dune.id, vec!["Sci-Fi".into()])
            .await
            .expect("dune genres");

        let col_id = lib
            .create_collection("Favorites Mix".into(), "Test".into(), false, None)
            .await
            .expect("create collection");
        lib.add_to_collection(col_id, blade.id)
            .await
            .expect("add blade to col");
        lib.add_to_collection(col_id, severance.id)
            .await
            .expect("add severance to col");
        lib.add_to_collection(col_id, dune.id)
            .await
            .expect("add dune to col");

        // Watch progress & profile watch progress
        lib.save_watch_progress(WatchProgress {
            item_uid: blade.uid.0.clone(),
            position_ms: 1_800_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            selected_audio_lang: None,
            selected_sub_lang: None,
            sub_offset_ms: 0,
            audio_offset_ms: 0,
        })
        .await
        .expect("blade wp");
        lib.set_item_watched(sev_ep1.id, true)
            .await
            .expect("sev ep1 watched");
        lib.save_watch_progress(WatchProgress {
            item_uid: dune.uid.0.clone(),
            position_ms: 900_000,
            duration_ms: 7_200_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            selected_audio_lang: None,
            selected_sub_lang: None,
            sub_offset_ms: 0,
            audio_offset_ms: 0,
        })
        .await
        .expect("dune wp");
        lib.set_item_watched(arrival.id, true)
            .await
            .expect("arrival watched");

        let owner_profile = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .expect("owner profile");
        lib.save_profile_progress(
            owner_profile.id,
            SaveProfileProgressInput {
                media_uid: blade.uid.0.clone(),
                position_ms: 1_800_000,
                duration_ms: 7_200_000,
                is_watched: Some(false),
                last_played_at: Some(now_ms()),
            },
        )
        .await
        .expect("profile wp blade");
        lib.save_profile_progress(
            owner_profile.id,
            SaveProfileProgressInput {
                media_uid: dune.uid.0.clone(),
                position_ms: 900_000,
                duration_ms: 7_200_000,
                is_watched: Some(false),
                last_played_at: Some(now_ms()),
            },
        )
        .await
        .expect("profile wp dune");

        // Intro segments
        lib.upsert_intro_segment(IntroSegmentInput {
            item_stable_id: sev_ep1.uid.0.clone(),
            kind: IntroSegmentKind::Intro,
            start_ms: 5_000,
            end_ms: 90_000,
            source: SOURCE_MANUAL.into(),
            confidence: 1.0,
        })
        .await
        .expect("sev intro");

        // Offline download & enrich candidate on blade
        lib.upsert_offline_download(OfflineDownloadRecord {
            item_id: blade.id,
            item_uid: blade.uid.0.clone(),
            title: blade.title.clone(),
            subtitle: None,
            container: "mkv".into(),
            poster_path: None,
            local_path: "/tmp/blade.mkv".into(),
            status: OfflineStatus::Completed,
            bytes_done: 100,
            bytes_total: 100,
            error: None,
            updated_at: now_ms(),
            file_id: None,
            source_fingerprint: None,
            reserved_bytes: 0,
        })
        .await
        .expect("offline blade");
        lib.save_enrich_candidates(
            blade.id,
            vec![EnrichCandidateInput {
                provider: "tmdb".into(),
                provider_id: "335984".into(),
                title: "Blade Runner 2049".into(),
                original_title: None,
                year: Some(2017),
                overview: None,
                rating: Some(8.0),
                poster_url: None,
                backdrop_url: None,
                confidence: 0.9,
            }],
        )
        .await
        .expect("enrich candidate");

        // Sanity checks before deleting Source A
        assert_eq!(lib.search_media("Blade", 10).await.unwrap().len(), 1);
        assert!(!lib.search_media("Severance", 10).await.unwrap().is_empty());
        assert_eq!(lib.list_item_versions(dune.id).await.unwrap().len(), 2);
        assert_eq!(lib.list_next_up_episodes(10).await.unwrap().len(), 1);

        // DELETE Source A!
        let report = lib
            .delete_source_and_report(src_a)
            .await
            .expect("delete src_a");
        assert!(report.source_deleted);
        assert_eq!(report.removed_files, 5);
        assert_eq!(report.orphan_credential_ref.as_deref(), Some("cred-nas-a"));
        assert!(report.removed_item_ids.contains(&blade.id));
        assert!(report.removed_item_ids.contains(&severance.id));
        assert!(report.removed_item_ids.contains(&sev_ep1.id));
        assert!(!report.removed_item_ids.contains(&dune.id));
        assert!(!report.removed_item_ids.contains(&andor.id));
        assert!(!report.removed_item_ids.contains(&arrival.id));
        assert_eq!(report.removed_offline_paths.len(), 1);
        assert_eq!(report.removed_offline_paths[0].0, blade.id);

        // 1. Source A exclusive items are COMPLETELY GONE from library, search, continue watching, next up, collections, stats, offline, enrich, credits, genres, progress, intros
        let remaining_media = lib.list_media(None, 50, 0).await.unwrap();
        let remaining_titles: Vec<&str> =
            remaining_media.iter().map(|m| m.title.as_str()).collect();
        assert!(!remaining_titles.iter().any(|t| t.contains("Blade")));
        assert!(!remaining_titles.iter().any(|t| t.contains("Severance")));
        assert!(remaining_titles.iter().any(|t| t.contains("Arrival")));
        assert!(remaining_titles.iter().any(|t| t.contains("Dune")));
        assert!(remaining_titles.iter().any(|t| t.contains("Andor")));
        assert_eq!(remaining_media.len(), 3);

        assert!(lib.search_media("Blade", 10).await.unwrap().is_empty());
        assert!(lib.search_media("Severance", 10).await.unwrap().is_empty());
        assert_eq!(lib.search_media("Arrival", 10).await.unwrap().len(), 1);
        assert_eq!(lib.search_media("Dune", 10).await.unwrap().len(), 1);

        assert!(lib
            .watch_progress(blade.uid.0.clone())
            .await
            .unwrap()
            .is_none());
        assert!(lib
            .watch_progress(sev_ep1.uid.0.clone())
            .await
            .unwrap()
            .is_none());
        assert!(lib
            .watch_progress(dune.uid.0.clone())
            .await
            .unwrap()
            .is_some());
        assert!(lib
            .watch_progress(arrival.uid.0.clone())
            .await
            .unwrap()
            .is_some());

        assert!(lib
            .get_profile_progress(owner_profile.id, blade.uid.0.clone())
            .await
            .unwrap()
            .is_none());
        assert!(lib
            .get_profile_progress(owner_profile.id, dune.uid.0.clone())
            .await
            .unwrap()
            .is_some());

        assert!(lib
            .get_intro_segments(&sev_ep1.uid.0)
            .await
            .unwrap()
            .is_empty());
        assert!(lib.list_next_up_episodes(10).await.unwrap().is_empty());
        assert!(lib.list_offline_downloads().await.unwrap().is_empty());
        assert!(lib
            .list_enrich_candidates(Some("pending"), 50)
            .await
            .unwrap()
            .is_empty());

        let cw = lib.list_continue_watching(10).await.unwrap();
        assert_eq!(cw.len(), 1);
        assert_eq!(cw[0].id, dune.id);

        let col_items = lib.list_collection_items(col_id).await.unwrap();
        assert_eq!(col_items.len(), 1);
        assert_eq!(col_items[0].id, dune.id);

        // Orphaned person & genre cleaned up, shared ones preserved
        assert!(lib
            .find_person_by_name("Ryan Gosling")
            .await
            .unwrap()
            .is_none());
        assert!(lib
            .find_person_by_name("Denis Villeneuve")
            .await
            .unwrap()
            .is_some());
        let genres = lib.list_genres().await.unwrap();
        assert!(!genres.iter().any(|g| g.name == "Cyberpunk"));
        assert!(genres.iter().any(|g| g.name == "Sci-Fi"));

        // 2. Multi-version Dune survives with Source B's 1080p SDR file and refreshed badges
        let dune_versions = lib.list_item_versions(dune.id).await.unwrap();
        assert_eq!(dune_versions.len(), 1);
        assert_eq!(dune_versions[0].source_id, src_b);
        let dune_detail = lib.get_media_detail(dune.id).await.unwrap();
        assert_eq!(
            dune_detail.summary.resolution_badge.as_deref(),
            Some("1080p")
        );
        assert_eq!(dune_detail.summary.hdr_badge, None);

        // 3. Multi-source Andor survives with only Source B's S01E02
        let andor_detail = lib.get_media_detail(andor.id).await.unwrap();
        assert_eq!(andor_detail.episodes.len(), 1);
        assert_eq!(andor_detail.episodes[0].episode_no, Some(2));

        // 4. Viewing stats reflect ONLY Source B
        let stats = lib.viewing_stats(10).await.unwrap();
        assert_eq!(stats.total_movies, 2); // Arrival + Dune
        assert_eq!(stats.total_series, 1); // Andor
        assert_eq!(stats.total_episodes, 1); // Andor S01E02
        assert_eq!(stats.watched_count, 1); // Arrival only (sev_ep1 was deleted!)

        // 5. Source C (NSFW) is still completely intact before deleting it
        assert_eq!(
            lib.list_nsfw_media(NsfwLibraryFilter::default())
                .await
                .unwrap()
                .len(),
            1
        );
        assert_eq!(lib.list_nsfw_facets().await.unwrap().total_items, 1);

        // DELETE Source C (NSFW)!
        lib.delete_source(src_c).await.expect("delete src_c");
        assert!(lib
            .list_nsfw_media(NsfwLibraryFilter::default())
            .await
            .unwrap()
            .is_empty());
        let facets_after = lib.list_nsfw_facets().await.unwrap();
        assert_eq!(facets_after.total_items, 0);
        assert!(facets_after.actors.is_empty());
        assert!(facets_after.studios.is_empty());
        assert!(facets_after.series.is_empty());
        assert!(lib
            .find_person_by_name("Vault Actress")
            .await
            .unwrap()
            .is_none());

        // 6. Post-delete ingest guard: late scan batches for deleted source MUST fail with NotFound and insert nothing
        let late_ingest = lib
            .ingest_scanned_videos(
                src_a,
                vec![make_video(
                    "Ghost.2026.mkv",
                    None,
                    Some(1080),
                    HdrFormat::Sdr,
                    "h264",
                )],
            )
            .await;
        assert!(matches!(
            late_ingest,
            Err(ref e) if e.code == ErrorCode::NotFound
        ));
        assert!(lib.search_media("Ghost", 10).await.unwrap().is_empty());
        assert_eq!(lib.list_media(None, 50, 0).await.unwrap().len(), 3);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn delete_source_purges_media_server_ingested_entries_and_blocks_late_ingest() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_delete_server_source_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        let jf_source = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "Home Jellyfin".into(),
                addresses: vec!["http://192.168.1.10:8096".into()],
                root_path: String::new(),
                credential_ref: Some("cred-jf".into()),
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add jellyfin");

        lib.ingest_server_entries(
            jf_source,
            vec![
                ServerMediaEntry {
                    uid: "tmdb:movie:603".into(),
                    kind: MediaKind::Movie,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "The Matrix".into(),
                    original_title: None,
                    year: Some(1999),
                    overview: Some("Red pill".into()),
                    rating: Some(8.7),
                    duration_ms: 8_160_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("4K".into()),
                    hdr_badge: Some("DV".into()),
                    video_codec: Some("hevc".into()),
                    external_id: "jf-item-matrix".into(),
                    container: "mkv".into(),
                    size_bytes: 20_000_000_000,
                    streams: vec![],
                    played: Some(true),
                    playback_position_ms: Some(8_160_000),
                    last_played_at_ms: Some(now_ms()),
                    is_favorite: Some(true),
                },
                ServerMediaEntry {
                    uid: "tmdb:tv:1399".into(),
                    kind: MediaKind::Series,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Game of Thrones".into(),
                    original_title: None,
                    year: Some(2011),
                    overview: None,
                    rating: Some(8.4),
                    duration_ms: 0,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: None,
                    hdr_badge: None,
                    video_codec: None,
                    external_id: String::new(),
                    container: String::new(),
                    size_bytes: 0,
                    streams: vec![],
                    played: None,
                    playback_position_ms: None,
                    last_played_at_ms: None,
                    is_favorite: None,
                },
                ServerMediaEntry {
                    uid: "tmdb:episode:1399:1:1".into(),
                    kind: MediaKind::Episode,
                    parent_uid: Some("tmdb:tv:1399".into()),
                    parent_title: Some("Game of Thrones".into()),
                    parent_year: Some(2011),
                    season_no: Some(1),
                    episode_no: Some(1),
                    title: "Winter Is Coming".into(),
                    original_title: None,
                    year: Some(2011),
                    overview: None,
                    rating: None,
                    duration_ms: 3_700_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("1080p".into()),
                    hdr_badge: None,
                    video_codec: Some("h264".into()),
                    external_id: "jf-item-got-s1e1".into(),
                    container: "mkv".into(),
                    size_bytes: 3_000_000_000,
                    streams: vec![],
                    played: Some(false),
                    playback_position_ms: Some(600_000),
                    last_played_at_ms: Some(now_ms()),
                    is_favorite: None,
                },
            ],
        )
        .await
        .expect("ingest server entries");

        assert_eq!(lib.list_media(None, 20, 0).await.unwrap().len(), 2);
        assert_eq!(lib.search_media("Matrix", 10).await.unwrap().len(), 1);
        assert_eq!(lib.search_media("Thrones", 10).await.unwrap().len(), 1);
        assert_eq!(lib.list_continue_watching(10).await.unwrap().len(), 1);

        lib.delete_source(jf_source)
            .await
            .expect("delete jellyfin source");

        assert!(lib.list_media(None, 20, 0).await.unwrap().is_empty());
        assert!(lib.search_media("Matrix", 10).await.unwrap().is_empty());
        assert!(lib.search_media("Thrones", 10).await.unwrap().is_empty());
        assert!(lib.list_continue_watching(10).await.unwrap().is_empty());
        assert!(lib
            .watch_progress("tmdb:movie:603".into())
            .await
            .unwrap()
            .is_none());
        let stats = lib.viewing_stats(10).await.unwrap();
        assert_eq!(stats.total_movies, 0);
        assert_eq!(stats.total_series, 0);
        assert_eq!(stats.total_episodes, 0);
        assert_eq!(stats.watched_count, 0);

        // Late server ingest after delete must be rejected cleanly with zero rows inserted
        let late = lib
            .ingest_server_entries(
                jf_source,
                vec![ServerMediaEntry {
                    uid: "tmdb:tv:99999".into(),
                    kind: MediaKind::Series,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Ghost Show".into(),
                    original_title: None,
                    year: Some(2025),
                    overview: None,
                    rating: None,
                    duration_ms: 0,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: None,
                    hdr_badge: None,
                    video_codec: None,
                    external_id: String::new(),
                    container: String::new(),
                    size_bytes: 0,
                    streams: vec![],
                    played: None,
                    playback_position_ms: None,
                    last_played_at_ms: None,
                    is_favorite: None,
                }],
            )
            .await;
        assert!(matches!(late, Err(ref e) if e.code == ErrorCode::NotFound));
        assert!(lib.list_media(None, 20, 0).await.unwrap().is_empty());

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn startup_open_auto_purges_legacy_orphans_while_preserving_intact_sources() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_startup_orphan_purge_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&db_path);

        let intact_source_id;
        let shared_movie_id;
        {
            let lib = Library::open(&db_path).expect("open initial db");
            let deleted_source = lib
                .add_source(SourceConfig {
                    id: None,
                    kind: SourceKind::Smb,
                    name: "Old NAS".into(),
                    addresses: vec!["smb://192.168.1.99/movies".into()],
                    root_path: String::new(),
                    credential_ref: None,
                    options: BTreeMap::new(),
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();
            let deleted_nsfw_source = lib
                .add_source(SourceConfig {
                    id: None,
                    kind: SourceKind::Local,
                    name: "Old NSFW".into(),
                    addresses: vec!["/old/nsfw".into()],
                    root_path: String::new(),
                    credential_ref: None,
                    options: BTreeMap::from([(IS_NSFW_OPTION_KEY.to_string(), "true".to_string())]),
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();
            intact_source_id = lib
                .add_source(SourceConfig {
                    id: None,
                    kind: SourceKind::Local,
                    name: "Keep Local".into(),
                    addresses: vec!["/keep/media".into()],
                    root_path: String::new(),
                    credential_ref: None,
                    options: BTreeMap::new(),
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();

            // 1. Deleted NAS has: an exclusive movie, an exclusive series+episode, and a 4K HDR copy of a shared movie.
            lib.ingest_scanned_videos(
                deleted_source,
                vec![
                    ScannedVideo {
                        path: fira_vfs::VfsPath::parse("Ghost.Movie.2022.mkv").unwrap(),
                        size: 2048,
                        mtime_ms: 100,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Ghost.Movie.2022.mkv",
                            None,
                        ),
                        probe: None,
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    },
                    ScannedVideo {
                        path: fira_vfs::VfsPath::parse("GhostShow/GhostShow.S01E01.mkv").unwrap(),
                        size: 2048,
                        mtime_ms: 100,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "GhostShow.S01E01.mkv",
                            Some("GhostShow"),
                        ),
                        probe: None,
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    },
                    ScannedVideo {
                        path: fira_vfs::VfsPath::parse("Dune.2021.2160p.HDR10.HEVC.mkv").unwrap(),
                        size: 9_000_000,
                        mtime_ms: 100,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Dune.2021.2160p.HDR10.HEVC.mkv",
                            None,
                        ),
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 9_000_000,
                            video_codec: Some("hevc".into()),
                            width: Some(3840),
                            height: Some(2160),
                            hdr: HdrFormat::Hdr10,
                            bitrate_bps: Some(40_000_000),
                            dv_profile: None,
                            dv_compat_id: None,
                            streams: vec![],
                            chapters: vec![],
                        }),
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    },
                ],
            )
            .await
            .unwrap();

            // 2. Deleted NSFW source has a private vault item.
            lib.ingest_scanned_videos(
                deleted_nsfw_source,
                vec![ScannedVideo {
                    path: fira_vfs::VfsPath::parse("ABC-123.mp4").unwrap(),
                    size: 1024,
                    mtime_ms: 100,
                    parsed: fira_scanner::filename::parse_video_filename("ABC-123.mp4", None),
                    probe: None,
                    nfo: None,
                    series_nfo: None,
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    external_subtitles: vec![],
                }],
            )
            .await
            .unwrap();

            // 3. Intact source has a 1080p copy of Dune AND its own movie Arrival.
            lib.ingest_scanned_videos(
                intact_source_id,
                vec![
                    ScannedVideo {
                        path: fira_vfs::VfsPath::parse("Dune.2021.1080p.h264.mkv").unwrap(),
                        size: 2_000_000,
                        mtime_ms: 200,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Dune.2021.1080p.h264.mkv",
                            None,
                        ),
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 9_000_000,
                            video_codec: Some("h264".into()),
                            width: Some(1920),
                            height: Some(1080),
                            hdr: HdrFormat::Sdr,
                            bitrate_bps: Some(8_000_000),
                            dv_profile: None,
                            dv_compat_id: None,
                            streams: vec![],
                            chapters: vec![],
                        }),
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    },
                    ScannedVideo {
                        path: fira_vfs::VfsPath::parse("Arrival.2016.mkv").unwrap(),
                        size: 2_000_000,
                        mtime_ms: 200,
                        parsed: fira_scanner::filename::parse_video_filename(
                            "Arrival.2016.mkv",
                            None,
                        ),
                        probe: None,
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    },
                ],
            )
            .await
            .unwrap();

            let items = lib.list_media(None, 50, 0).await.unwrap();
            let ghost_movie = items.iter().find(|m| m.title == "Ghost Movie").unwrap();
            let dune = items.iter().find(|m| m.title == "Dune").unwrap();
            shared_movie_id = dune.id;

            // Attach watch_progress, credits, genres, collection, intro_segment, and enrich_candidate to Ghost Movie
            lib.save_watch_progress(WatchProgress {
                item_uid: ghost_movie.uid.0.clone(),
                position_ms: 50_000,
                duration_ms: 100_000,
                is_watched: false,
                play_count: 1,
                last_played_at: 1000,
                selected_audio_lang: None,
                selected_sub_lang: None,
                sub_offset_ms: 0,
                audio_offset_ms: 0,
            })
            .await
            .unwrap();
            lib.upsert_item_credits(
                ghost_movie.id,
                vec![CreditInput {
                    name: "Orphan Actor".into(),
                    original_name: None,
                    tmdb_id: None,
                    biography: None,
                    profile_image_path: None,
                    role: CreditRole::Actor,
                    character_name: None,
                    position: 0,
                }],
            )
            .await
            .unwrap();
            lib.upsert_item_genres(ghost_movie.id, vec!["OrphanGenre".into()])
                .await
                .unwrap();
            let col = lib
                .create_collection("Test Col".into(), String::new(), false, None)
                .await
                .unwrap();
            lib.add_to_collection(col, ghost_movie.id).await.unwrap();

            // Simulate pre-v0.3.1 bug: delete sources with PRAGMA foreign_keys = OFF, leaving dangling media_file & orphaned media_item + dangling FTS!
            let raw = rusqlite::Connection::open(&db_path).unwrap();
            raw.execute_batch(&format!(
                "PRAGMA foreign_keys = OFF;
                 DELETE FROM source WHERE id IN ({}, {});
                 INSERT INTO search_index(item_id, title, keys) VALUES (999999, 'Phantom Ghost', 'phantom ghost');",
                deleted_source.0, deleted_nsfw_source.0
            ))
            .unwrap();
        }

        // Library::open is non-blocking on cold start; running post-boot purge_orphan_media MUST heal 100% of legacy orphans!
        let healed = Library::open(&db_path).expect("reopen non-blocking");
        let report = healed.purge_orphan_media().await.expect("post-boot purge");
        assert!(report.has_changes());

        let remaining = healed.list_media(None, 50, 0).await.unwrap();
        let titles: Vec<&str> = remaining.iter().map(|m| m.title.as_str()).collect();
        assert_eq!(titles.len(), 2, "only Dune and Arrival should survive");
        assert!(titles.contains(&"Dune"));
        assert!(titles.contains(&"Arrival"));

        // Ghost movie, GhostShow series+episode, NSFW item, and Phantom FTS are 100% gone
        assert!(healed.search_media("Ghost", 10).await.unwrap().is_empty());
        assert!(healed.search_media("Phantom", 10).await.unwrap().is_empty());
        assert!(healed.search_media("ABC-123", 10).await.unwrap().is_empty());
        assert!(healed
            .list_nsfw_media(NsfwLibraryFilter::default())
            .await
            .unwrap()
            .is_empty());
        assert!(healed
            .find_person_by_name("Orphan Actor")
            .await
            .unwrap()
            .is_none());
        assert!(healed.list_genres().await.unwrap().is_empty());

        // Surviving multi-file Dune had its badge refreshed from 4K HDR10 -> 1080p SDR (no HDR badge)
        let dune_detail = healed.get_media_detail(shared_movie_id).await.unwrap();
        assert_eq!(
            dune_detail.summary.resolution_badge.as_deref(),
            Some("1080p")
        );
        assert_eq!(dune_detail.summary.hdr_badge, None);
        assert_eq!(dune_detail.summary.video_codec.as_deref(), Some("h264"));

        // Intact source still present
        let sources = healed.list_sources().await.unwrap();
        assert_eq!(sources.len(), 1);
        assert_eq!(sources[0].config.id, Some(intact_source_id));

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn delete_source_cleans_every_source_kind_with_foreign_keys_enabled() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_all_kinds_delete_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        // Verify PRAGMA foreign_keys = ON on both writer and reader connections
        let writer_fk: i64 = lib
            .write(|c| c.query_row("PRAGMA foreign_keys;", [], |r| r.get(0)).db())
            .await
            .unwrap();
        let reader_fk: i64 = lib
            .read(|c| c.query_row("PRAGMA foreign_keys;", [], |r| r.get(0)).db())
            .await
            .unwrap();
        assert_eq!(writer_fk, 1);
        assert_eq!(reader_fk, 1);

        let all_kinds = [
            (SourceKind::Local, false),
            (SourceKind::Smb, false),
            (SourceKind::WebDav, false),
            (SourceKind::Nfs, false),
            (SourceKind::Sftp, false),
            (SourceKind::OpenList, false),
            (SourceKind::Dlna, false),
            (SourceKind::Jellyfin, false),
            (SourceKind::Emby, false),
            (SourceKind::Plex, false),
            (SourceKind::Local, true), // NSFW source
        ];

        for (idx, (kind, is_nsfw)) in all_kinds.into_iter().enumerate() {
            let mut options = BTreeMap::new();
            if is_nsfw {
                options.insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
            }
            let sid = lib
                .add_source(SourceConfig {
                    id: None,
                    kind,
                    name: format!("src-{idx}-{}", kind.as_str()),
                    addresses: vec![format!("http://example.invalid/{idx}")],
                    root_path: String::new(),
                    credential_ref: None,
                    options,
                    enabled: true,
                    allow_insecure_tls: false,
                })
                .await
                .unwrap();

            if matches!(
                kind,
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex
            ) {
                lib.ingest_server_entries(
                    sid,
                    vec![ServerMediaEntry {
                        uid: format!("srv:{idx}:movie"),
                        kind: MediaKind::Movie,
                        parent_uid: None,
                        parent_title: None,
                        parent_year: None,
                        season_no: None,
                        episode_no: None,
                        title: format!("Server Movie {idx}"),
                        original_title: None,
                        year: Some(2024),
                        overview: None,
                        rating: None,
                        duration_ms: 1000,
                        poster_path: None,
                        backdrop_path: None,
                        resolution_badge: None,
                        hdr_badge: None,
                        video_codec: None,
                        external_id: format!("ext-{idx}"),
                        container: "mkv".into(),
                        size_bytes: 1000,
                        streams: vec![],
                        played: None,
                        playback_position_ms: None,
                        last_played_at_ms: None,
                        is_favorite: None,
                    }],
                )
                .await
                .unwrap();
            } else {
                let filename = format!("KindMovie{idx}.2024.mkv");
                lib.ingest_scanned_videos(
                    sid,
                    vec![ScannedVideo {
                        path: fira_vfs::VfsPath::parse(&filename).unwrap(),
                        size: 1000,
                        mtime_ms: 100,
                        parsed: fira_scanner::filename::parse_video_filename(&filename, None),
                        probe: None,
                        nfo: None,
                        series_nfo: None,
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                        external_subtitles: vec![],
                    }],
                )
                .await
                .unwrap();
            }

            let report = lib.delete_source_and_report(sid).await.unwrap();
            assert!(report.source_deleted, "failed deleting {:?}", kind);
            assert_eq!(
                report.removed_files, 1,
                "failed removing file for {:?}",
                kind
            );
            assert_eq!(
                report.removed_item_ids.len(),
                1,
                "failed removing item for {:?}",
                kind
            );
        }

        assert!(lib.list_sources().await.unwrap().is_empty());
        assert!(lib.list_media(None, 50, 0).await.unwrap().is_empty());
        assert!(lib
            .list_nsfw_media(NsfwLibraryFilter::default())
            .await
            .unwrap()
            .is_empty());

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn reset_all_data_wipes_user_tables_and_keeps_schema_and_owner_profile() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_reset_all_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/movies".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        lib.ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: fira_vfs::VfsPath::parse("ResetTest.2024.mkv").unwrap(),
                size: 1234,
                mtime_ms: 100,
                parsed: fira_scanner::filename::parse_video_filename("ResetTest.2024.mkv", None),
                probe: None,
                nfo: None,
                series_nfo: None,
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                external_subtitles: vec![],
            }],
        )
        .await
        .unwrap();
        lib.set_setting("ui.custom".into(), "42".into())
            .await
            .unwrap();
        lib.create_collection("Favs".into(), String::new(), false, None)
            .await
            .unwrap();

        lib.reset_all_data().await.expect("reset_all_data");

        assert!(lib.list_sources().await.unwrap().is_empty());
        assert!(lib.list_media(None, 50, 0).await.unwrap().is_empty());
        assert!(lib.search_media("ResetTest", 10).await.unwrap().is_empty());
        assert!(lib.list_collections().await.unwrap().is_empty());
        assert_eq!(lib.get_setting("ui.custom".into()).await.unwrap(), None);

        // Schema migrations and default owner profile remain intact
        let (migration_count, owner_count): (i64, i64) = lib
            .read(|c| {
                let m = c
                    .query_row("SELECT COUNT(*) FROM _schema_migrations", [], |r| r.get(0))
                    .db()?;
                let o = c
                    .query_row(
                        "SELECT COUNT(*) FROM user_profile WHERE uid = 'owner'",
                        [],
                        |r| r.get(0),
                    )
                    .db()?;
                Ok((m, o))
            })
            .await
            .unwrap();
        assert!(migration_count >= 11);
        assert_eq!(owner_count, 1);

        // Immediate fresh add_source + ingest works without reopening
        let fresh_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Fresh".into(),
                addresses: vec!["/fresh".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        lib.ingest_scanned_videos(
            fresh_sid,
            vec![ScannedVideo {
                path: fira_vfs::VfsPath::parse("FreshStart.2025.mkv").unwrap(),
                size: 999,
                mtime_ms: 200,
                parsed: fira_scanner::filename::parse_video_filename("FreshStart.2025.mkv", None),
                probe: None,
                nfo: None,
                series_nfo: None,
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                external_subtitles: vec![],
            }],
        )
        .await
        .unwrap();
        assert_eq!(lib.list_media(None, 10, 0).await.unwrap().len(), 1);

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn jellyfin_extras_attach_to_parent_movie_and_series_without_polluting_top_level() {
        let dir = std::env::temp_dir().join(format!(
            "fira_jellyfin_extras_lib_fs_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let db_path = std::env::temp_dir().join(format!(
            "fira_jellyfin_extras_lib_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);

        // Movie: Dune (2021) + 3 extras (Extras/, Trailers/, 特典/)
        std::fs::create_dir_all(dir.join("Dune (2021)/Extras")).unwrap();
        std::fs::create_dir_all(dir.join("Dune (2021)/Trailers")).unwrap();
        std::fs::create_dir_all(dir.join("Dune (2021)/特典")).unwrap();
        std::fs::write(dir.join("Dune (2021)/Dune.2021.mkv"), b"dune-main").unwrap();
        std::fs::write(
            dir.join("Dune (2021)/Extras/Behind the Scenes.mkv"),
            b"dune-bts",
        )
        .unwrap();
        std::fs::write(
            dir.join("Dune (2021)/Trailers/Official-trailer.mkv"),
            b"dune-trailer",
        )
        .unwrap();
        std::fs::write(dir.join("Dune (2021)/特典/Making Of.mkv"), b"dune-making").unwrap();

        // Series: Frieren + Season 1 + Extras/NCOP01 + 特典/PV01
        std::fs::create_dir_all(dir.join("Frieren/Season 1")).unwrap();
        std::fs::create_dir_all(dir.join("Frieren/Extras")).unwrap();
        std::fs::create_dir_all(dir.join("Frieren/特典")).unwrap();
        std::fs::write(
            dir.join("Frieren/Season 1/Frieren S01E01.mkv"),
            b"frieren-ep1",
        )
        .unwrap();
        std::fs::write(dir.join("Frieren/Extras/NCOP01.mkv"), b"frieren-ncop").unwrap();
        std::fs::write(dir.join("Frieren/特典/PV01.mkv"), b"frieren-pv").unwrap();

        let vfs = fira_vfs::LocalVfs::new(&dir).unwrap();
        let scanned = fira_scanner::scan_directory(
            &vfs,
            &fira_vfs::VfsPath::root(),
            &fira_scanner::ScanOptions {
                probe_headers: false,
                use_shared_index: false,
                ..Default::default()
            },
        )
        .await
        .unwrap();

        let lib = Library::open(&db_path).unwrap();
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "ExtrasTest".into(),
                addresses: vec![dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        lib.ingest_scanned_videos(sid, scanned).await.unwrap();

        // Top-level library must have ONLY 2 items: Dune (Movie) and Frieren (Series)
        let top_all = lib.list_media(None, 50, 0).await.unwrap();
        assert_eq!(
            top_all.len(),
            2,
            "expected only Dune and Frieren at top level, got: {:?}",
            top_all
                .iter()
                .map(|m| (&m.title, m.kind, m.parent_id))
                .collect::<Vec<_>>()
        );
        let top_movies = lib.list_media(Some(MediaKind::Movie), 50, 0).await.unwrap();
        assert_eq!(top_movies.len(), 1);
        assert_eq!(top_movies[0].title, "Dune");
        assert_eq!(top_movies[0].child_count, 0);

        let top_series = lib
            .list_media(Some(MediaKind::Series), 50, 0)
            .await
            .unwrap();
        assert_eq!(top_series.len(), 1);
        assert_eq!(top_series[0].title, "Frieren");
        assert_eq!(top_series[0].child_count, 1);

        // Filtered queries & search must NOT leak extras
        let filtered_all = lib
            .list_items_filtered(LibraryFilter::default())
            .await
            .unwrap();
        assert_eq!(filtered_all.len(), 2);
        let filtered_other = lib
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Other,
                ..Default::default()
            })
            .await
            .unwrap();
        assert!(filtered_other.is_empty());
        assert!(lib.search_media("NCOP01", 20).await.unwrap().is_empty());
        assert!(lib.search_media("Making Of", 20).await.unwrap().is_empty());

        // Movie detail must return all 3 attached extras with correct parent_id
        let dune_detail = lib.get_media_detail(top_movies[0].id).await.unwrap();
        assert_eq!(dune_detail.episodes.len(), 3);
        for extra in &dune_detail.episodes {
            assert_eq!(extra.kind, MediaKind::Other);
            assert_eq!(extra.parent_id, Some(top_movies[0].id));
            assert!(extra.uid.0.starts_with("extra:"));
        }
        assert!(dune_detail
            .episodes
            .iter()
            .any(|e| e.uid.0.starts_with("extra:trailer:")));
        assert!(dune_detail
            .episodes
            .iter()
            .any(|e| e.title == "Behind the Scenes"));
        assert!(dune_detail.episodes.iter().any(|e| e.title == "Making Of"));

        // Watching an extra must NOT leak into Continue Watching top-level shelf
        lib.save_watch_progress(WatchProgress {
            item_uid: dune_detail.episodes[0].uid.0.clone(),
            position_ms: 30_000,
            duration_ms: 120_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();
        assert!(lib.list_continue_watching(20).await.unwrap().is_empty());

        // Series detail must return 1 episode + 2 attached extras
        let frieren_detail = lib.get_media_detail(top_series[0].id).await.unwrap();
        let regular_eps: Vec<_> = frieren_detail
            .episodes
            .iter()
            .filter(|e| e.kind == MediaKind::Episode)
            .collect();
        let series_extras: Vec<_> = frieren_detail
            .episodes
            .iter()
            .filter(|e| e.kind == MediaKind::Other)
            .collect();
        assert_eq!(regular_eps.len(), 1);
        assert_eq!(regular_eps[0].season_no, Some(1));
        assert_eq!(regular_eps[0].episode_no, Some(1));
        assert_eq!(series_extras.len(), 2);
        assert!(series_extras
            .iter()
            .all(|e| e.parent_id == Some(top_series[0].id)));
        assert!(series_extras
            .iter()
            .any(|e| e.uid.0.starts_with("extra:ncop_nced:") && e.title == "NCOP01"));
        assert!(series_extras
            .iter()
            .any(|e| e.uid.0.starts_with("extra:trailer:") && e.title == "PV01"));

        let _ = std::fs::remove_dir_all(&dir);
        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn rescan_reparents_previously_misclassified_extra_movies_and_handles_out_of_order_batches(
    ) {
        let db_path = std::env::temp_dir().join(format!(
            "fira_jellyfin_extras_rescan_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).unwrap();
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "RescanExtras".into(),
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // 1. Simulate legacy scan that misclassified `Dune (2021)/Extras/Behind the Scenes.mkv` as a standalone Movie
        let legacy_extra_parsed = fira_scanner::filename::ParsedFilename {
            title: "Behind the Scenes".to_string(),
            kind: MediaKind::Movie,
            ..Default::default()
        };
        let dune_path = fira_vfs::VfsPath::parse("Dune (2021)/Dune.2021.mkv").unwrap();
        let bts_path =
            fira_vfs::VfsPath::parse("Dune (2021)/Extras/Behind the Scenes.mkv").unwrap();
        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: dune_path.clone(),
                    size: 4_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::parse_path_smart(&dune_path, None),
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
                ScannedVideo {
                    path: bts_path.clone(),
                    size: 500_000,
                    mtime_ms: 100,
                    parsed: legacy_extra_parsed,
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
            ],
        )
        .await
        .unwrap();
        assert_eq!(lib.list_media(None, 20, 0).await.unwrap().len(), 2);

        // 2. Rescan with Jellyfin extra detection -> bogus standalone movie is purged and re-parented to Dune!
        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: dune_path.clone(),
                    size: 4_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::parse_path_smart(&dune_path, None),
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
                ScannedVideo {
                    path: bts_path.clone(),
                    size: 500_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::parse_path_smart(&bts_path, None),
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
            ],
        )
        .await
        .unwrap();

        let top_after = lib.list_media(None, 20, 0).await.unwrap();
        assert_eq!(top_after.len(), 1);
        assert_eq!(top_after[0].title, "Dune");
        let dune_detail = lib.get_media_detail(top_after[0].id).await.unwrap();
        assert_eq!(dune_detail.episodes.len(), 1);
        assert_eq!(dune_detail.episodes[0].title, "Behind the Scenes");
        assert_eq!(dune_detail.episodes[0].parent_id, Some(top_after[0].id));

        // 3. Out-of-order streaming batches: Extra arrives in batch 1 BEFORE Series episode arrives in batch 2
        let ncop_path = fira_vfs::VfsPath::parse("Frieren/Extras/NCOP01.mkv").unwrap();
        let ep1_path = fira_vfs::VfsPath::parse("Frieren/Season 1/Frieren S01E01.mkv").unwrap();
        lib.ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: ncop_path.clone(),
                size: 200_000,
                mtime_ms: 200,
                parsed: fira_scanner::parse_path_smart(&ncop_path, None),
                nfo: None,
                series_nfo: None,
                probe: None,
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
        // Unattached extra must STILL stay hidden from top-level library
        assert_eq!(lib.list_media(None, 20, 0).await.unwrap().len(), 1);

        lib.ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: ep1_path.clone(),
                size: 1_500_000,
                mtime_ms: 200,
                parsed: fira_scanner::parse_path_smart(&ep1_path, None),
                nfo: None,
                series_nfo: None,
                probe: None,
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

        let series = lib
            .list_media(Some(MediaKind::Series), 20, 0)
            .await
            .unwrap();
        assert_eq!(series.len(), 1);
        assert_eq!(series[0].title, "Frieren");
        let frieren_detail = lib.get_media_detail(series[0].id).await.unwrap();
        assert_eq!(frieren_detail.episodes.len(), 2);
        assert!(frieren_detail
            .episodes
            .iter()
            .any(|e| e.kind == MediaKind::Other
                && e.title == "NCOP01"
                && e.parent_id == Some(series[0].id)));

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn clear_watch_progress_removes_continue_watching_without_marking_watched() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_clear_progress_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let lib = Library::open(&db_path).expect("open");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::WebDav,
                name: "SelfSignedNAS".into(),
                addresses: vec!["https://nas.local:5006/dav".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: true,
            })
            .await
            .expect("add source");

        // Verify allow_insecure_tls round-trips via SQLite source persistence
        let stored_src = lib.get_source(sid).await.expect("get source");
        assert!(stored_src.config.allow_insecure_tls);
        assert!(stored_src.config.allow_insecure_tls());

        let m1_path = fira_vfs::VfsPath::parse("Movies/Arrival (2016).mkv").unwrap();
        let m2_path = fira_vfs::VfsPath::parse("Movies/Blade Runner (1982).mkv").unwrap();
        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: m1_path.clone(),
                    size: 1_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::parse_path_smart(&m1_path, None),
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
                ScannedVideo {
                    path: m2_path.clone(),
                    size: 1_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::parse_path_smart(&m2_path, None),
                    nfo: None,
                    series_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    season_nfo: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
            ],
        )
        .await
        .unwrap();

        let movies = lib.list_media(Some(MediaKind::Movie), 20, 0).await.unwrap();
        let arrival = movies.iter().find(|m| m.title == "Arrival").unwrap();
        let br = movies.iter().find(|m| m.title == "Blade Runner").unwrap();

        // Arrival: in-progress (30%), Blade Runner: watched (100%)
        lib.save_watch_progress(WatchProgress {
            item_uid: arrival.uid.0.clone(),
            position_ms: 2_100_000,
            duration_ms: 7_000_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 1_000_000,
            ..Default::default()
        })
        .await
        .unwrap();
        lib.set_item_watched(br.id, true).await.unwrap();

        let cw_before = lib.list_continue_watching(10).await.unwrap();
        assert_eq!(cw_before.len(), 1);
        assert_eq!(cw_before[0].id, arrival.id);

        // Clear Arrival's resume entry -> removed from Continue Watching and NOT marked Watched
        lib.clear_watch_progress(arrival.id).await.unwrap();
        let cw_after = lib.list_continue_watching(10).await.unwrap();
        assert!(cw_after.is_empty());

        let detail = lib.get_media_detail(arrival.id).await.unwrap();
        assert_eq!(detail.summary.position_ms, 0);
        assert!(!detail.summary.is_watched);

        let prog = lib
            .watch_progress(arrival.uid.0.clone())
            .await
            .unwrap()
            .expect("row preserved with zeroed position");
        assert_eq!(prog.position_ms, 0);
        assert!(!prog.is_watched);

        // Calling clear_watch_progress on an already-watched item must NOT unwatch it
        lib.clear_watch_progress(br.id).await.unwrap();
        let br_detail = lib.get_media_detail(br.id).await.unwrap();
        assert!(br_detail.summary.is_watched);

        // Non-existent item returns NotFound
        let missing = lib
            .clear_watch_progress(MediaItemId(999_999))
            .await
            .unwrap_err();
        assert_eq!(missing.code, ErrorCode::NotFound);

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn bangumi_multi_season_and_special_episodes_keep_distinct_uids_and_cw_inherits_parent_art(
    ) {
        let db_path = std::env::temp_dir().join(format!(
            "fira_bgm_cw_art_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                name: "Anime".into(),
                kind: SourceKind::Local,
                addresses: vec!["/anime".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let series_nfo = fira_scanner::ParsedNfo {
            kind: Some(fira_scanner::NfoKind::TvShow),
            title: Some("Starlight".into()),
            bangumi_id: Some(400602),
            ..Default::default()
        };
        let make_ep = |rel: &str, season: u32, ep: u32, title: &str| {
            let p = VfsPath::parse(rel).unwrap();
            let mut parsed = fira_scanner::parse_path_smart(&p, None);
            parsed.kind = MediaKind::Episode;
            parsed.season = Some(season);
            parsed.episode = Some(ep);
            ScannedVideo {
                path: p,
                size: 1_000,
                mtime_ms: 100,
                parsed,
                nfo: Some(fira_scanner::ParsedNfo {
                    kind: Some(fira_scanner::NfoKind::Episode),
                    title: Some(title.into()),
                    season: Some(season),
                    episode: Some(ep),
                    ..Default::default()
                }),
                series_nfo: Some(series_nfo.clone()),
                season_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: Some(VfsPath::parse("Starlight/poster.jpg").unwrap()),
                sidecar_backdrop: Some(VfsPath::parse("Starlight/fanart.jpg").unwrap()),
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }
        };

        let mut resolved = HashMap::new();
        resolved.insert(
            "Starlight/poster.jpg".into(),
            "/anime/Starlight/poster.jpg".into(),
        );
        resolved.insert(
            "Starlight/fanart.jpg".into(),
            "/anime/Starlight/fanart.jpg".into(),
        );

        lib.ingest_scanned_videos_with_artwork(
            sid,
            vec![
                make_ep("Starlight/Season 01/Starlight.S01E01.mkv", 1, 1, "Pilot"),
                make_ep("Starlight/Specials/Starlight.S00E01.mkv", 0, 1, "OVA 1"),
                make_ep("Starlight/Season 02/Starlight.S02E01.mkv", 2, 1, "Return"),
            ],
            resolved,
        )
        .await
        .expect("ingest bangumi episodes");

        let series = lib
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .expect("list series")
            .into_iter()
            .next()
            .expect("series exists");
        let detail = lib.get_media_detail(series.id).await.expect("detail");
        assert_eq!(
            detail.episodes.len(),
            3,
            "S00E01, S01E01, and S02E01 with bangumi_id MUST NOT collide"
        );
        let uids: Vec<&str> = detail.episodes.iter().map(|e| e.uid.0.as_str()).collect();
        assert!(uids.contains(&"bangumi:400602:e1"));
        assert!(uids.contains(&"bangumi:400602:s0:e1"));
        assert!(uids.contains(&"bangumi:400602:s2:e1"));

        // Episode without sidecar thumb gets NULL own artwork; Continue Watching MUST fall back to parent series artwork!
        let ep1 = detail
            .episodes
            .iter()
            .find(|e| e.season_no == Some(1) && e.episode_no == Some(1))
            .expect("s01e01");
        assert!(ep1.poster_path.is_none());
        assert!(ep1.backdrop_path.is_none());
        lib.save_watch_progress(WatchProgress {
            item_uid: ep1.uid.0.clone(),
            position_ms: 120_000,
            duration_ms: 1_440_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            ..Default::default()
        })
        .await
        .expect("save progress");

        let cw = lib.list_continue_watching(10).await.expect("cw");
        assert_eq!(cw.len(), 1);
        assert_eq!(
            cw[0].poster_path.as_deref(),
            Some("/anime/Starlight/poster.jpg")
        );
        assert_eq!(
            cw[0].backdrop_path.as_deref(),
            Some("/anime/Starlight/fanart.jpg")
        );

        let owner = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .unwrap();
        let cw_prof = lib
            .list_continue_watching_for_profile(owner.id, 10)
            .await
            .expect("cw for profile");
        assert_eq!(cw_prof.len(), 1);
        assert_eq!(
            cw_prof[0].poster_path.as_deref(),
            Some("/anime/Starlight/poster.jpg")
        );
        assert_eq!(
            cw_prof[0].backdrop_path.as_deref(),
            Some("/anime/Starlight/fanart.jpg")
        );

        // Verify scanner.nfo_fingerprints.<sid> is local-only (not enqueued to sync_outbox) and cleaned on delete_source.
        let fp_key = format!("scanner.nfo_fingerprints.{}", sid.0);
        lib.set_setting(fp_key.clone(), "{\"a\":1}".into())
            .await
            .unwrap();
        let pending = lib.list_pending_sync_ops(100).await.unwrap();
        assert!(
            pending
                .iter()
                .all(|op| !op.entity_id.starts_with("scanner.")),
            "scanner.* settings MUST NOT enter sync_outbox"
        );
        lib.delete_source(sid).await.unwrap();
        assert_eq!(lib.get_setting(fp_key).await.unwrap(), None);

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn known_source_files_and_probes_for_scan_exclude_unprobed_v18_dv_rows() {
        let db_path = std::env::temp_dir().join(format!(
            "fira_lib_dv_backfill_known_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db_path);
        let lib = Library::open(&db_path).expect("open db");
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let make_video =
            |name: &str, hdr: HdrFormat, dv_profile: Option<u8>, dv_compat: Option<u8>| {
                ScannedVideo {
                    path: VfsPath::parse(name).unwrap(),
                    size: 5_000_000,
                    mtime_ms: 1_700_000_000_000,
                    parsed: fira_scanner::filename::parse_video_filename(name, None),
                    nfo: None,
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mp4".into(),
                        duration_ms: 60_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr,
                        dv_profile,
                        dv_compat_id: dv_compat,
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }
            };

        lib.ingest_scanned_videos(
            sid,
            vec![
                make_video("LegacyV18.DV.mp4", HdrFormat::DolbyVision, None, None),
                make_video("ProbedP81.DV.mp4", HdrFormat::DolbyVision, Some(8), Some(1)),
                make_video("RegularHDR10.mp4", HdrFormat::Hdr10, None, None),
            ],
        )
        .await
        .unwrap();

        // probe_headers == false -> all 3 files/probes remain cached.
        let files_no_probe = lib
            .list_known_source_files_for_scan(sid, false)
            .await
            .unwrap();
        let probes_no_probe = lib
            .list_known_source_probes_for_scan(sid, false)
            .await
            .unwrap();
        assert_eq!(files_no_probe.len(), 3);
        assert_eq!(probes_no_probe.len(), 3);

        // probe_headers == true -> ONLY LegacyV18.DV.mp4 (hdr_type='dolby_vision' AND dv_profile IS NULL)
        // is excluded so incremental scan lazily backfills it.
        let files_probe = lib
            .list_known_source_files_for_scan(sid, true)
            .await
            .unwrap();
        let probes_probe = lib
            .list_known_source_probes_for_scan(sid, true)
            .await
            .unwrap();
        assert!(!files_probe.contains_key("LegacyV18.DV.mp4"));
        assert!(files_probe.contains_key("ProbedP81.DV.mp4"));
        assert!(files_probe.contains_key("RegularHDR10.mp4"));
        assert!(!probes_probe.contains_key("LegacyV18.DV.mp4"));
        assert!(probes_probe.contains_key("ProbedP81.DV.mp4"));
        assert!(probes_probe.contains_key("RegularHDR10.mp4"));

        let _ = std::fs::remove_file(&db_path);
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db_path.with_extension("sqlite-shm"));
    }
}
