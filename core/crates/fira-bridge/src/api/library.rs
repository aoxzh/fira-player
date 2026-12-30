// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Media catalog, collections, health, enrichment, NFO, sync, credits, versions, and intro FRB APIs.

use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 手动元数据覆盖与外部 ID 绑定 DTO（用于编辑片名/年份/简介/评分与 TMDB/Bangumi/IMDb 绑定）。
#[derive(Debug, Clone)]
pub struct ManualMetadataOverrideDto {
    pub title: Option<String>,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub tmdb_id: Option<i64>,
    pub clear_tmdb_id: bool,
    pub bangumi_id: Option<i64>,
    pub clear_bangumi_id: bool,
    pub imdb_id: Option<String>,
    pub clear_imdb_id: bool,
    pub overlay_json: Option<String>,
}


/// 观影统计总览 DTO。
#[derive(Debug, Clone)]
pub struct ViewingStatsDto {
    pub total_movies: u64,
    pub total_series: u64,
    pub total_episodes: u64,
    pub watched_count: u64,
    pub favorite_count: u64,
    pub total_watch_ms: u64,
    pub total_library_bytes: u64,
    pub uhd_4k_count: u64,
    pub hdr_count: u64,
    pub recent_watched: Vec<MediaItemDto>,
}


/// 片单（自定义 / 智能）概览 DTO。
#[derive(Debug, Clone)]
pub struct CollectionSummaryDto {
    pub id: i64,
    pub uid: String,
    pub name: String,
    pub description: String,
    pub is_smart: bool,
    pub smart_rules_json: Option<String>,
    pub item_count: u64,
    pub cover_poster_path: Option<String>,
    pub updated_at: i64,
}


/// 媒体库健康总览 DTO。
#[derive(Debug, Clone)]
pub struct HealthSummaryDto {
    pub total_items: u64,
    pub duplicate_group_count: u64,
    pub missing_poster_count: u64,
    pub unmatched_metadata_count: u64,
    pub missing_file_count: u64,
}


/// 重复影片版本 DTO。
#[derive(Debug, Clone)]
pub struct DuplicateVideoEntryDto {
    pub item_id: i64,
    pub file_id: i64,
    pub source_id: i64,
    pub source_name: String,
    pub title: String,
    pub path: String,
    pub container: String,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub size_bytes: u64,
    pub duration_ms: u64,
    pub quality_score: i64,
    pub suggested_keep: bool,
}


/// 重复影片分组 DTO。
#[derive(Debug, Clone)]
pub struct DuplicateVideoGroupDto {
    pub key: String,
    pub title: String,
    pub year: Option<i32>,
    pub keep_file_id: i64,
    pub entries: Vec<DuplicateVideoEntryDto>,
}


/// 媒体库健康问题条目 DTO。
#[derive(Debug, Clone)]
pub struct HealthIssueItemDto {
    pub kind: String,
    pub item_id: i64,
    pub file_id: Option<i64>,
    pub source_id: Option<i64>,
    pub title: String,
    pub year: Option<i32>,
    pub path: String,
    pub detail: String,
}


/// 影视条目摘要 DTO。
#[derive(Debug, Clone)]
pub struct MediaItemDto {
    pub id: i64,
    pub uid: String,
    pub kind: String,
    pub parent_id: Option<i64>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub duration_ms: u64,
    pub poster_path: Option<String>,
    pub backdrop_path: Option<String>,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub child_count: u32,
}


/// 媒体流轨道 DTO。
#[derive(Debug, Clone)]
pub struct MediaStreamDto {
    pub index: i32,
    pub kind: String,
    pub codec: String,
    pub language: Option<String>,
    pub title: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub channels: Option<u16>,
    pub is_default: bool,
    pub is_forced: bool,
    pub is_external: bool,
}


/// 条目详情 DTO。
#[derive(Debug, Clone)]
pub struct MediaDetailDto {
    pub summary: MediaItemDto,
    pub episodes: Vec<MediaItemDto>,
    pub container: String,
    pub file_size: u64,
    pub streams: Vec<MediaStreamDto>,
}


/// 刮削凭据状态 DTO（仅布尔值，不回传明文密钥）。
#[derive(Debug, Clone)]
pub struct EnrichConfigStatusDto {
    pub has_tmdb_key: bool,
    pub has_bangumi_token: bool,
}


/// 刮削执行结果统计 DTO。
#[derive(Debug, Clone)]
pub struct EnrichStatsDto {
    pub processed: u32,
    pub auto_applied: u32,
    pub pending_review: u32,
    pub no_match: u32,
}


/// 刮削待人工确认候选条目 DTO。
#[derive(Debug, Clone)]
pub struct EnrichCandidateDto {
    pub id: i64,
    pub media_item_id: i64,
    pub media_title: String,
    pub media_kind: String,
    pub provider: String,
    pub provider_id: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub confidence: f32,
    pub status: String,
}


/// 实时只读检索返回的单个刮削候选 DTO（TMM/fnOS Fix Match）。
#[derive(Debug, Clone)]
pub struct SearchEnrichCandidateDto {
    pub provider: String,
    pub provider_id: String,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub confidence: f32,
}


/// 手动应用选中刮削候选的回写结果 DTO。
#[derive(Debug, Clone)]
pub struct ApplyEnrichResultDto {
    pub item_id: i64,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub episodes_updated: u32,
    pub nfo_written: bool,
    pub nfo_path: Option<String>,
}


/// 影片识别工作台（Match Workbench）条目 DTO。
#[derive(Debug, Clone)]
pub struct MatchWorkbenchItemDto {
    pub item_id: i64,
    pub media_kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub poster_path: Option<String>,
    pub source_id: Option<i64>,
    pub source_name: Option<String>,
    pub file_path: Option<String>,
    pub status: String,
    pub parsed_title_guess: String,
    pub parsed_secondary_title: Option<String>,
    pub parsed_year_guess: Option<i32>,
    pub parsed_season: Option<u32>,
    pub parsed_episode: Option<u32>,
    pub parse_confidence: f32,
    pub top_candidate: Option<EnrichCandidateDto>,
}


/// 批量一键智能刮削未识别条目的汇总结果 DTO。
#[derive(Debug, Clone)]
pub struct BatchScrapeResultDto {
    pub processed: u32,
    pub auto_applied: u32,
    pub pending_review: u32,
    pub no_match: u32,
    pub nfo_written: u32,
}


/// 单个条目 TMM `.nfo` + 侧车艺术图导出报告 DTO。
#[derive(Debug, Clone)]
pub struct NfoBundleReportDto {
    pub main_nfo_path: String,
    pub main_outcome: String,
    pub episodes_written: u32,
    pub episodes_skipped: u32,
    pub artwork_written: u32,
    pub artwork_skipped: u32,
}


/// 批量 TMM `.nfo` 导出报告 DTO。
#[derive(Debug, Clone)]
pub struct BatchNfoExportReportDto {
    pub written: u32,
    pub skipped: u32,
    pub failed: u32,
    pub episodes_written: u32,
    pub artwork_written: u32,
    pub errors: Vec<String>,
}


/// 跨设备同步配置 DTO（HTTP 令牌只返回保存状态，不回传明文）。
#[derive(Debug, Clone)]
pub struct SyncConfigDto {
    pub enabled: bool,
    pub channel: String,
    pub source_id: Option<i64>,
    pub source_name: Option<String>,
    pub http_url: String,
    pub http_token_saved: bool,
    pub device_id: String,
    pub last_sync_at: Option<i64>,
    pub last_pushed: u64,
    pub last_pulled: u64,
    pub last_applied: u64,
    pub last_error: Option<String>,
}


/// 一次跨设备同步结果 DTO。
#[derive(Debug, Clone)]
pub struct SyncReportDto {
    pub pushed: u64,
    pub pulled: u64,
    pub applied: u64,
    pub watch_progress: u64,
    pub favorites: u64,
    pub settings: u64,
}


/// 获取观影与片库统计总览。
#[frb]
pub fn viewing_stats(recent_limit: u32) -> std::result::Result<ViewingStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.viewing_stats(recent_limit))
        .map_err(|e| e.to_string())?;
    Ok(ViewingStatsDto {
        total_movies: s.total_movies,
        total_series: s.total_series,
        total_episodes: s.total_episodes,
        watched_count: s.watched_count,
        favorite_count: s.favorite_count,
        total_watch_ms: s.total_watch_ms,
        total_library_bytes: s.total_library_bytes,
        uhd_4k_count: s.uhd_4k_count,
        hdr_count: s.hdr_count,
        recent_watched: s.recent_watched.into_iter().map(to_media_dto).collect(),
    })
}


/// 列出全部片单（自定义与智能）。
#[frb]
pub fn list_collections() -> std::result::Result<Vec<CollectionSummaryDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_collections())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| CollectionSummaryDto {
            id: c.id,
            uid: c.uid,
            name: c.name,
            description: c.description,
            is_smart: c.is_smart,
            smart_rules_json: c.smart_rules_json,
            item_count: c.item_count,
            cover_poster_path: c.cover_poster_path,
            updated_at: c.updated_at,
        })
        .collect())
}


/// 创建片单（is_smart=true 时 smart_rules_json 为筛选规则 JSON）。
#[frb]
pub fn create_collection(
    name: String,
    description: String,
    is_smart: bool,
    smart_rules_json: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .create_collection(name, description, is_smart, smart_rules_json),
        )
        .map_err(|e| e.to_string())
}


/// 更新片单名称、描述或智能规则。
#[frb]
pub fn update_collection(
    id: i64,
    name: String,
    description: String,
    smart_rules_json: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .update_collection(id, name, description, smart_rules_json),
        )
        .map_err(|e| e.to_string())
}


/// 删除片单。
#[frb]
pub fn delete_collection(id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_collection(id))
        .map_err(|e| e.to_string())
}


/// 向手动片单加入影片。
#[frb]
pub fn add_to_collection(collection_id: i64, item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .add_to_collection(collection_id, MediaItemId(item_id)),
        )
        .map_err(|e| e.to_string())
}


/// 从手动片单移除影片。
#[frb]
pub fn remove_from_collection(collection_id: i64, item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .remove_from_collection(collection_id, MediaItemId(item_id)),
        )
        .map_err(|e| e.to_string())
}


/// 列出片单内影片（智能片单实时求值）。
#[frb]
pub fn list_collection_items(collection_id: i64) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_collection_items(collection_id))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 查询某部影片所属的全部手动片单 ID。
#[frb]
pub fn list_item_collection_ids(item_id: i64) -> std::result::Result<Vec<i64>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.list_item_collection_ids(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}


/// 获取媒体库健康总览。
#[frb]
pub fn health_summary() -> std::result::Result<HealthSummaryDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.health_summary())
        .map_err(|e| e.to_string())?;
    Ok(HealthSummaryDto {
        total_items: s.total_items,
        duplicate_group_count: s.duplicate_group_count,
        missing_poster_count: s.missing_poster_count,
        unmatched_metadata_count: s.unmatched_metadata_count,
        missing_file_count: s.missing_file_count,
    })
}


/// 列出重复影片分组。
#[frb]
pub fn health_duplicates() -> std::result::Result<Vec<DuplicateVideoGroupDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let groups = st
        .runtime
        .block_on(st.core.health_duplicates())
        .map_err(|e| e.to_string())?;
    Ok(groups
        .into_iter()
        .map(|g| DuplicateVideoGroupDto {
            key: g.key,
            title: g.title,
            year: g.year,
            keep_file_id: g.keep_file_id,
            entries: g
                .entries
                .into_iter()
                .map(|e| DuplicateVideoEntryDto {
                    item_id: e.item_id.0,
                    file_id: e.file_id,
                    source_id: e.source_id.0,
                    source_name: e.source_name,
                    title: e.title,
                    path: e.path,
                    container: e.container,
                    resolution_badge: e.resolution_badge,
                    hdr_badge: e.hdr_badge,
                    video_codec: e.video_codec,
                    size_bytes: e.size_bytes,
                    duration_ms: e.duration_ms,
                    quality_score: e.quality_score,
                    suggested_keep: e.suggested_keep,
                })
                .collect(),
        })
        .collect())
}


/// 按类型列出库健康问题（missing_poster / unmatched_metadata / missing_file / optical_disc）。
#[frb]
pub fn health_issues(
    kind: String,
    limit: u32,
) -> std::result::Result<Vec<HealthIssueItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = match kind.trim().to_ascii_lowercase().as_str() {
        "missing_poster" => fira_core::HealthIssueKind::MissingPoster,
        "unmatched_metadata" => fira_core::HealthIssueKind::UnmatchedMetadata,
        "missing_file" => fira_core::HealthIssueKind::MissingFile,
        "optical_disc" | "bdmv" | "disc" => fira_core::HealthIssueKind::OpticalDisc,
        other => return Err(format!("unknown health issue kind: {other}")),
    };
    let items = st
        .runtime
        .block_on(st.core.health_issues(parsed, limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|i| HealthIssueItemDto {
            kind: match i.kind {
                fira_core::HealthIssueKind::MissingPoster => "missing_poster",
                fira_core::HealthIssueKind::UnmatchedMetadata => "unmatched_metadata",
                fira_core::HealthIssueKind::MissingFile => "missing_file",
                fira_core::HealthIssueKind::OpticalDisc => "optical_disc",
            }
            .to_string(),
            item_id: i.item_id.0,
            file_id: i.file_id,
            source_id: i.source_id.map(|s| s.0),
            title: i.title,
            year: i.year,
            path: i.path,
            detail: i.detail,
        })
        .collect())
}


/// 从资料库移除指定文件记录（可选同步删除磁盘/NAS 文件）。
#[frb]
pub fn health_remove_file(
    file_id: i64,
    delete_from_disk: bool,
) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.health_remove_file(file_id, delete_from_disk))
        .map_err(|e| e.to_string())
}


/// 清理所有失效本地文件记录与孤立条目。
#[frb]
pub fn health_prune_missing() -> std::result::Result<u64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.health_prune_missing())
        .map_err(|e| e.to_string())
}


/// 获取「继续观看」列表（自动按当前激活家庭档案隔离与分级过滤）。
#[frb]
pub fn list_continue_watching(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_continue_watching(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 获取 Jellyfin 风格的「接下来观看（Next Up）」下一集正片列表。
#[frb]
pub fn list_next_up_episodes(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_next_up_episodes(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 获取 Jellyfin 风格的「更多类似内容（More Like This）」本地相似影视推荐。
#[frb]
pub fn list_similar_items(
    item_id: i64,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_similar_items(MediaItemId(item_id), limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」，并写入 HLC 跨设备同步操作。
#[frb]
pub fn mark_series_or_season_watched(
    series_id: i64,
    season_no: Option<i32>,
    watched: bool,
) -> std::result::Result<u32, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .mark_series_or_season_watched(MediaItemId(series_id), season_no, watched),
        )
        .map_err(|e| e.to_string())
}


/// 显式切换单个条目（电影、单集或整剧）的已看/未看状态（可靠取消已看并清零断点）。
#[frb]
pub fn set_item_watched(item_id: i64, watched: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_item_watched(MediaItemId(item_id), watched))
        .map_err(|e| e.to_string())
}


/// 显式切换剧集指定季全部单集的已看/未看状态，返回更新分集数。
#[frb]
pub fn set_season_watched(
    series_id: i64,
    season_number: i32,
    watched: bool,
) -> std::result::Result<u32, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .set_season_watched(MediaItemId(series_id), season_number, watched),
        )
        .map_err(|e| e.to_string())
}


/// 手动覆盖单部影视条目的元数据（标题/原名/年份/简介/评分/外部 ID 与 overlay_json）并写入跨设备同步队列。
#[frb]
pub fn apply_manual_metadata_override(
    item_id: i64,
    override_data: ManualMetadataOverrideDto,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let overlay_json = match override_data.overlay_json {
        Some(raw) if !raw.trim().is_empty() => Some(
            serde_json::from_str::<serde_json::Value>(&raw)
                .map_err(|e| format!("invalid overlay_json: {e}"))?,
        ),
        _ => None,
    };
    let payload = fira_core::ManualMetadataOverride {
        title: override_data.title,
        original_title: override_data.original_title,
        year: override_data.year,
        overview: override_data.overview,
        rating: override_data.rating,
        tmdb_id: if override_data.clear_tmdb_id {
            Some(None)
        } else {
            override_data.tmdb_id.map(Some)
        },
        bangumi_id: if override_data.clear_bangumi_id {
            Some(None)
        } else {
            override_data.bangumi_id.map(Some)
        },
        imdb_id: if override_data.clear_imdb_id {
            Some(None)
        } else {
            override_data.imdb_id.map(Some)
        },
        overlay_json,
    };
    st.runtime
        .block_on(
            st.core
                .set_manual_metadata_override(MediaItemId(item_id), payload),
        )
        .map_err(|e| e.to_string())
}


/// 按类型列出片库条目（`kind` 为空时返回全部顶层电影与剧集）。
#[frb]
pub fn list_media(
    kind: Option<String>,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = kind.as_deref().and_then(MediaKind::parse);
    let items = st
        .runtime
        .block_on(st.core.library().list_media(parsed_kind, limit, offset))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 获取影视详情（含分集、容器与轨道）。
#[frb]
pub fn get_media_detail(item_id: i64) -> std::result::Result<MediaDetailDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let detail = st
        .runtime
        .block_on(st.core.get_media_detail(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(MediaDetailDto {
        summary: to_media_dto(detail.summary),
        episodes: detail.episodes.into_iter().map(to_media_dto).collect(),
        container: detail.container,
        file_size: detail.file_size,
        streams: detail
            .streams
            .into_iter()
            .map(|s| MediaStreamDto {
                index: s.index,
                kind: s.kind.as_str().to_string(),
                codec: s.codec,
                language: s.language,
                title: s.title,
                width: s.width,
                height: s.height,
                channels: s.channels,
                is_default: s.is_default,
                is_forced: s.is_forced,
                is_external: s.is_external,
            })
            .collect(),
    })
}


/// 多语言全文搜索（拼音 / 简繁 / 假名 / 原名），自动按当前激活家庭档案执行内容分级过滤。
#[frb]
pub fn search_media(query: String, limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.search_media(&query, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 按指定家庭档案执行多语言全文搜索（在分页/LIMIT 前强制执行儿童模式与内容分级规则）。
#[frb]
pub fn search_media_for_profile(
    profile_id: i64,
    query: String,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.search_media_for_profile(profile_id, &query, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 切换收藏状态。
#[frb]
pub fn set_favorite(item_id: i64, favorite: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_favorite(MediaItemId(item_id), favorite))
        .map_err(|e| e.to_string())
}


/// 读取当前跨设备同步配置。
#[frb]
pub fn get_sync_config() -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.sync_config())
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}


/// 更新跨设备同步配置（NAS 媒体源或 HTTP 节点；令牌仅写入系统钥匙串）。
#[frb]
pub fn configure_sync(
    enabled: bool,
    channel: String,
    source_id: Option<i64>,
    http_url: Option<String>,
    http_token: Option<String>,
    clear_http_token: bool,
) -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.configure_sync(fira_core::SyncConfigureInput {
            enabled,
            channel,
            source_id,
            http_url,
            http_token,
            clear_http_token,
        }))
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}


/// 立即执行一轮跨设备同步（推送本机操作并拉取合并远端改动）。
#[frb]
pub fn sync_now() -> std::result::Result<SyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.sync_now())
        .map_err(|e| e.to_string())?;
    Ok(SyncReportDto {
        pushed: report.pushed,
        pulled: report.pulled,
        applied: report.applied,
        watch_progress: report.watch_progress,
        favorites: report.favorites,
        settings: report.settings,
    })
}


/// 查询刮削凭据配置状态（仅返回是否已配置，绝不回传密钥原文）。
#[frb]
pub fn get_enrich_config_status() -> std::result::Result<EnrichConfigStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st.core.enrich_config_status();
    Ok(EnrichConfigStatusDto {
        has_tmdb_key: status.has_tmdb_key,
        has_bangumi_token: status.has_bangumi_token,
    })
}


/// 写入或清除 TMDB API Key（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_tmdb_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_tmdb_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}


/// 写入或清除 Bangumi Token（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_bangumi_token(token: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_bangumi_token(token.as_deref())
        .map_err(|e| e.to_string())
}


/// 刮削单个影视条目元数据与海报。
#[frb]
pub fn enrich_media_item(item_id: i64) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_media_item(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}


/// 批量刮削片库中缺失元数据或海报的条目。
#[frb]
pub fn enrich_library(limit: u32) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_library(limit))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}


/// 列出待人工确认的刮削候选条目。
#[frb]
pub fn list_enrich_candidates(limit: u32) -> std::result::Result<Vec<EnrichCandidateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(
            st.core
                .library()
                .list_enrich_candidates(Some("pending"), limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| EnrichCandidateDto {
            id: c.id,
            media_item_id: c.media_item_id.0,
            media_title: c.media_title,
            media_kind: c.media_kind.as_str().to_string(),
            provider: c.provider,
            provider_id: c.provider_id,
            title: c.title,
            original_title: c.original_title,
            year: c.year,
            overview: c.overview,
            rating: c.rating,
            poster_url: c.poster_url,
            backdrop_url: c.backdrop_url,
            confidence: c.confidence,
            status: c.status,
        })
        .collect())
}


/// 确认采用或忽略某条待确认候选元数据。
#[frb]
pub fn resolve_enrich_candidate(
    candidate_id: i64,
    accept: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.resolve_enrich_candidate(candidate_id, accept))
        .map_err(|e| e.to_string())
}


/// 实时只读多提供方刮削候选搜索（不修改数据库，供 Fix Match 界面实时挑选）。
#[frb]
pub fn search_enrich_candidates(
    query: String,
    year: Option<i32>,
    kind: String,
    provider: Option<String>,
    limit: u32,
) -> std::result::Result<Vec<SearchEnrichCandidateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = MediaKind::parse(&kind).unwrap_or(MediaKind::Movie);
    let hits = st
        .runtime
        .block_on(st.core.search_enrich_candidates(
            &query,
            year,
            parsed_kind,
            provider.as_deref(),
            limit,
        ))
        .map_err(|e| e.to_string())?;
    Ok(hits
        .into_iter()
        .map(|c| SearchEnrichCandidateDto {
            provider: c.provider,
            provider_id: c.provider_id,
            media_kind: c.media_kind.as_str().to_string(),
            title: c.title,
            original_title: c.original_title,
            year: c.year,
            overview: c.overview,
            rating: c.rating,
            poster_url: c.poster_url,
            backdrop_url: c.backdrop_url,
            confidence: c.confidence,
        })
        .collect())
}


/// 手动将用户选中的外部提供方候选绑定至影视条目（支持 Movie <-> Series 重分类、全季分集匹配与 `.nfo` 导出）。
#[frb]
pub fn apply_enrich_candidate(
    item_id: i64,
    provider: String,
    external_id: String,
    target_kind: Option<String>,
    apply_to_series: bool,
    write_nfo: bool,
) -> std::result::Result<ApplyEnrichResultDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_target_kind = target_kind
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .and_then(MediaKind::parse);
    let res = st
        .runtime
        .block_on(st.core.apply_enrich_candidate(
            MediaItemId(item_id),
            &provider,
            &external_id,
            parsed_target_kind,
            apply_to_series,
            write_nfo,
        ))
        .map_err(|e| e.to_string())?;
    Ok(ApplyEnrichResultDto {
        item_id: res.item_id.0,
        media_kind: res.media_kind.as_str().to_string(),
        title: res.title,
        original_title: res.original_title,
        year: res.year,
        episodes_updated: res.episodes_updated,
        nfo_written: res.nfo_written,
        nfo_path: res.nfo_path,
    })
}


/// 列出未识别、待确认或缺失海报的影视条目，并附带 `smart_parser` 实时预测（供 Match Workbench 使用）。
#[frb]
pub fn list_unmatched_or_low_confidence_items(
    source_id: Option<i64>,
    filter: String,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MatchWorkbenchItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_unmatched_or_low_confidence_items(
            source_id.map(SourceId),
            &filter,
            limit,
            offset,
        ))
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|item| MatchWorkbenchItemDto {
            item_id: item.item_id.0,
            media_kind: item.media_kind.as_str().to_string(),
            title: item.title,
            original_title: item.original_title,
            year: item.year,
            poster_path: item.poster_path,
            source_id: item.source_id.map(|s| s.0),
            source_name: item.source_name,
            file_path: item.file_path,
            status: item.status,
            parsed_title_guess: item.parsed_title_guess,
            parsed_secondary_title: item.parsed_secondary_title,
            parsed_year_guess: item.parsed_year_guess,
            parsed_season: item.parsed_season,
            parsed_episode: item.parsed_episode,
            parse_confidence: item.parse_confidence,
            top_candidate: item.top_candidate.map(|c| EnrichCandidateDto {
                id: c.id,
                media_item_id: c.media_item_id.0,
                media_title: c.media_title,
                media_kind: c.media_kind.as_str().to_string(),
                provider: c.provider,
                provider_id: c.provider_id,
                title: c.title,
                original_title: c.original_title,
                year: c.year,
                overview: c.overview,
                rating: c.rating,
                poster_url: c.poster_url,
                backdrop_url: c.backdrop_url,
                confidence: c.confidence,
                status: c.status,
            }),
        })
        .collect())
}


/// 一键批量智能刮削未识别条目（自动重解析原始 NAS/网盘路径，可选同步写出 TMM `.nfo`）。
#[frb]
pub fn batch_auto_scrape_unmatched(
    source_id: Option<i64>,
    write_nfo: bool,
    limit: u32,
) -> std::result::Result<BatchScrapeResultDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let res = st
        .runtime
        .block_on(
            st.core
                .batch_auto_scrape_unmatched(source_id.map(SourceId), write_nfo, limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(BatchScrapeResultDto {
        processed: res.processed,
        auto_applied: res.auto_applied,
        pending_review: res.pending_review,
        no_match: res.no_match,
        nfo_written: res.nfo_written,
    })
}


/// 导出单个条目的 TMM/Kodi/fnOS 兼容 `.nfo` 完整包（主 NFO + 可选全集 NFO + 可选侧车 `poster.jpg`/`fanart.jpg`）。
#[frb]
pub fn write_nfo_bundle_for_item(
    item_id: i64,
    overwrite: bool,
    include_episodes: bool,
    include_artwork: bool,
) -> std::result::Result<NfoBundleReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rep = st
        .runtime
        .block_on(st.core.write_nfo_bundle_for_item(
            MediaItemId(item_id),
            overwrite,
            include_episodes,
            include_artwork,
        ))
        .map_err(|e| e.to_string())?;
    Ok(NfoBundleReportDto {
        main_nfo_path: rep.main_nfo_path,
        main_outcome: match rep.main_outcome {
            fira_scanner::NfoWriteOutcome::Written => "written".to_string(),
            fira_scanner::NfoWriteOutcome::SkippedExisting => "skipped_existing".to_string(),
        },
        episodes_written: rep.episodes_written,
        episodes_skipped: rep.episodes_skipped,
        artwork_written: rep.artwork_written,
        artwork_skipped: rep.artwork_skipped,
    })
}


/// 批量导出 TMM `.nfo` 与侧车艺术图（`item_ids` 为空时按 `source_id` 或全库导出）。
#[frb]
pub fn batch_write_nfo(
    item_ids: Vec<i64>,
    source_id: Option<i64>,
    overwrite: bool,
    include_episodes: bool,
    include_artwork: bool,
) -> std::result::Result<BatchNfoExportReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let ids = item_ids.into_iter().map(MediaItemId).collect();
    let rep = st
        .runtime
        .block_on(st.core.batch_write_nfo(
            ids,
            source_id.map(SourceId),
            overwrite,
            include_episodes,
            include_artwork,
        ))
        .map_err(|e| e.to_string())?;
    Ok(BatchNfoExportReportDto {
        written: rep.written,
        skipped: rep.skipped,
        failed: rep.failed,
        episodes_written: rep.episodes_written,
        artwork_written: rep.artwork_written,
        errors: rep.errors,
    })
}


fn to_sync_config_dto(cfg: fira_core::SyncConfig) -> SyncConfigDto {
    SyncConfigDto {
        enabled: cfg.enabled,
        channel: cfg.channel,
        source_id: cfg.source_id,
        source_name: cfg.source_name,
        http_url: cfg.http_url,
        http_token_saved: cfg.http_token_saved,
        device_id: cfg.device_id,
        last_sync_at: cfg.last_sync_at,
        last_pushed: cfg.last_pushed,
        last_pulled: cfg.last_pulled,
        last_applied: cfg.last_applied,
        last_error: cfg.last_error,
    }
}


pub(super) fn to_media_dto(m: MediaItemSummary) -> MediaItemDto {
    MediaItemDto {
        id: m.id.0,
        uid: m.uid.0,
        kind: m.kind.as_str().to_string(),
        parent_id: m.parent_id.map(|i| i.0),
        season_no: m.season_no,
        episode_no: m.episode_no,
        title: m.title,
        original_title: m.original_title,
        year: m.year,
        overview: m.overview,
        rating: m.rating,
        duration_ms: m.duration_ms,
        poster_path: m.poster_path,
        backdrop_path: m.backdrop_path,
        resolution_badge: m.resolution_badge,
        hdr_badge: m.hdr_badge,
        video_codec: m.video_codec,
        position_ms: m.position_ms,
        is_watched: m.is_watched,
        is_favorite: m.is_favorite,
        child_count: m.child_count,
    }
}

// ---------------------------------------------------------------------------
// PRD Phase 2/3 Extended Bridge DTOs & APIs (ENR-03/05/06/07/08, LIB-06/08,
// SRC-07/09, OFF-02, Plugin Store Channel)
// ---------------------------------------------------------------------------


/// NFO 侧车写回报告 DTO（ENR-03）。
#[derive(Debug, Clone)]
pub struct NfoWriteReportDto {
    pub path: String,
    /// `"written"` | `"skipped_existing"`。
    pub outcome: String,
}


/// 片头/片尾/前情提要/预告跳过区间 DTO（ENR-08）。
#[derive(Debug, Clone)]
pub struct IntroSegmentDto {
    pub id: i64,
    pub item_stable_id: String,
    /// `"intro"` | `"outro"` | `"recap"` | `"preview"`。
    pub kind: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub source: String,
    pub confidence: f32,
    pub updated_at: i64,
}


/// 单部影片演职员条目 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct ItemCreditDto {
    pub person_id: i64,
    pub name: String,
    pub original_name: Option<String>,
    pub tmdb_id: Option<i64>,
    pub profile_image_path: Option<String>,
    pub role: String,
    pub character_name: Option<String>,
    pub position: u32,
}


/// 演职员详情页单条本地关联作品 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct PersonCreditItemDto {
    pub item: MediaItemDto,
    pub role: String,
    pub character_name: Option<String>,
}


/// 演职员详情 DTO（LIB-08）。
#[derive(Debug, Clone)]
pub struct PersonDetailDto {
    pub id: i64,
    pub name: String,
    pub original_name: Option<String>,
    pub tmdb_id: Option<i64>,
    pub biography: Option<String>,
    pub profile_image_path: Option<String>,
    pub roles: Vec<String>,
    pub credits: Vec<PersonCreditItemDto>,
}


/// 类型标签及关联作品计数 DTO（LIB-06）。
#[derive(Debug, Clone)]
pub struct GenreCountDto {
    pub id: i64,
    pub name: String,
    pub item_count: u64,
}


/// 资料库多维筛选条件 DTO（LIB-06）。
#[derive(Debug, Clone)]
pub struct LibraryFilterDto {
    /// `"all"` | `"movie"` | `"series"` | `"anime"` | `"other"`。
    pub kind: String,
    pub genre: Option<String>,
    pub year_min: Option<i32>,
    pub year_max: Option<i32>,
    pub hdr_only: bool,
    pub min_resolution_height: Option<u32>,
    /// `"all"` | `"unwatched"` | `"in_progress"` | `"watched"`。
    pub watched_state: String,
    pub favorites_only: bool,
    /// `"added_desc"` | `"title_asc"` | `"title_desc"` | `"year_desc"` | `"year_asc"` | `"rating_desc"`。
    pub sort_by: String,
    pub limit: u32,
    pub offset: u32,
}


/// 多版本影片单版本 DTO（SRC-09）。
#[derive(Debug, Clone)]
pub struct MediaVersionDto {
    pub item_id: i64,
    pub file_id: i64,
    pub source_id: i64,
    pub source_name: String,
    pub source_kind: String,
    pub is_local: bool,
    pub is_lan_direct: bool,
    pub path: String,
    pub version_label: String,
    pub quality_score: i64,
    pub container: String,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub resolution: Option<String>,
    pub hdr_type: String,
    pub video_codec: Option<String>,
    pub size_bytes: u64,
    pub duration_ms: u64,
    pub bitrate_bps: Option<u64>,
    pub dv_profile: Option<u8>,
    pub dv_compat_id: Option<u8>,
}


/// 显式写回标准 Kodi / Jellyfin / TMM `.nfo` 侧车文件（`overwrite = false` 保护已有文件，ENR-03）。
#[frb]
pub fn write_nfo_for_item(
    item_id: i64,
    overwrite: bool,
) -> std::result::Result<NfoWriteReportDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let report = s
        .runtime
        .block_on(s.core.write_nfo_for_item(MediaItemId(item_id), overwrite))
        .map_err(|e| e.to_string())?;
    Ok(NfoWriteReportDto {
        path: report.path,
        outcome: match report.outcome {
            fira_scanner::NfoWriteOutcome::Written => "written".to_string(),
            fira_scanner::NfoWriteOutcome::SkippedExisting => "skipped_existing".to_string(),
        },
    })
}


/// 获取指定条目的有效片头/片尾/前情提要/预告跳过区间（ENR-08）。
#[frb]
pub fn get_intro_segments_for_item(
    item_id: i64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.get_intro_segments_for_item(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_intro_segment_dto).collect())
}


/// 手动保存单条跳过区间（`source = "manual"`，ENR-08）。
#[frb]
pub fn save_manual_intro_segment(
    item_id: i64,
    kind: String,
    start_ms: u64,
    end_ms: u64,
) -> std::result::Result<IntroSegmentDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_kind = fira_core::IntroSegmentKind::parse(&kind)
        .ok_or_else(|| format!("invalid intro segment kind: {kind}"))?;
    let rec = s
        .runtime
        .block_on(s.core.save_manual_intro_segment(
            MediaItemId(item_id),
            parsed_kind,
            start_ms,
            end_ms,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_intro_segment_dto(rec))
}


/// 将手动标记的 OP/ED 应用并传播到同剧集同季兄弟单集（ENR-08）。
#[frb]
pub fn apply_season_intro_segment(
    item_id: i64,
    kind: String,
    start_ms: u64,
    end_ms: u64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_kind = fira_core::IntroSegmentKind::parse(&kind)
        .ok_or_else(|| format!("invalid intro segment kind: {kind}"))?;
    let recs = s
        .runtime
        .block_on(s.core.apply_season_intro_segment(
            MediaItemId(item_id),
            parsed_kind,
            start_ms,
            end_ms,
        ))
        .map_err(|e| e.to_string())?;
    Ok(recs.into_iter().map(to_intro_segment_dto).collect())
}


/// 从 Jellyfin / Emby 媒体服务器同步 `MediaSegments` 跳过区间到本地数据库（ENR-08）。
#[frb]
pub fn sync_server_intro_segments(
    item_id: i64,
) -> std::result::Result<Vec<IntroSegmentDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let recs = s
        .runtime
        .block_on(s.core.sync_server_intro_segments(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(recs.into_iter().map(to_intro_segment_dto).collect())
}


/// 查询指定影片的演职员列表（LIB-08）。
#[frb]
pub fn list_item_credits(item_id: i64) -> std::result::Result<Vec<ItemCreditDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_item_credits(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| ItemCreditDto {
            person_id: c.person_id,
            name: c.name,
            original_name: c.original_name,
            tmdb_id: c.tmdb_id,
            profile_image_path: c.profile_image_path,
            role: c.role.as_str().to_string(),
            character_name: c.character_name,
            position: c.position,
        })
        .collect())
}


/// 查询演职员详情及其在本机资料库中的全部参演/主创作品（LIB-08）。
#[frb]
pub fn get_person_detail(person_id: i64) -> std::result::Result<PersonDetailDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let detail = s
        .runtime
        .block_on(s.core.get_person_detail(person_id))
        .map_err(|e| e.to_string())?;
    Ok(PersonDetailDto {
        id: detail.id,
        name: detail.name,
        original_name: detail.original_name,
        tmdb_id: detail.tmdb_id,
        biography: detail.biography,
        profile_image_path: detail.profile_image_path,
        roles: detail
            .roles
            .into_iter()
            .map(|r| r.as_str().to_string())
            .collect(),
        credits: detail
            .credits
            .into_iter()
            .map(|c| PersonCreditItemDto {
                item: to_media_dto(c.item),
                role: c.role.as_str().to_string(),
                character_name: c.character_name,
            })
            .collect(),
    })
}


/// 按姓名查找演职员主键 ID（LIB-08）。
#[frb]
pub fn find_person_by_name(name: String) -> std::result::Result<Option<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.runtime
        .block_on(s.core.find_person_by_name(&name))
        .map_err(|e| e.to_string())
}


/// 列出资料库全部类型标签及关联作品数（LIB-06）。
#[frb]
pub fn list_genres() -> std::result::Result<Vec<GenreCountDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_genres())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|g| GenreCountDto {
            id: g.id,
            name: g.name,
            item_count: g.item_count,
        })
        .collect())
}


/// 多维筛选与排序查询资料库（含独立番剧、类型、年份、HDR、4K、观看状态，LIB-06）。
#[frb]
pub fn list_items_filtered(
    filter: LibraryFilterDto,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let core_filter = from_library_filter_dto(filter);
    let items = s
        .runtime
        .block_on(s.core.list_items_filtered(core_filter))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 列出同一影视条目聚合的全部可用文件版本（SRC-09）。
#[frb]
pub fn list_item_versions(item_id: i64) -> std::result::Result<Vec<MediaVersionDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let list = s
        .runtime
        .block_on(s.core.list_item_versions(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_media_version_dto).collect())
}


/// 按本地/局域网优先或画质优先策略为多版本影片智能选择最佳版本（SRC-09）。
#[frb]
pub fn select_best_version(
    item_id: i64,
    prefer_local: bool,
) -> std::result::Result<Option<MediaVersionDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let best = s
        .runtime
        .block_on(
            s.core
                .select_best_version(MediaItemId(item_id), prefer_local),
        )
        .map_err(|e| e.to_string())?;
    Ok(best.map(to_media_version_dto))
}


fn to_intro_segment_dto(rec: fira_core::IntroSegmentRecord) -> IntroSegmentDto {
    IntroSegmentDto {
        id: rec.id,
        item_stable_id: rec.item_stable_id,
        kind: rec.kind.as_str().to_string(),
        start_ms: rec.start_ms,
        end_ms: rec.end_ms,
        source: rec.source,
        confidence: rec.confidence,
        updated_at: rec.updated_at,
    }
}


fn to_media_version_dto(v: fira_core::MediaVersionEntry) -> MediaVersionDto {
    MediaVersionDto {
        item_id: v.item_id.0,
        file_id: v.file_id,
        source_id: v.source_id.0,
        source_name: v.source_name,
        source_kind: v.source_kind.as_str().to_string(),
        is_local: v.is_local,
        is_lan_direct: v.is_lan_direct,
        path: v.path,
        version_label: v.version_label,
        quality_score: v.quality_score,
        container: v.container,
        width: v.width,
        height: v.height,
        resolution: v.resolution,
        hdr_type: v.hdr_type.as_str().to_string(),
        video_codec: v.video_codec,
        size_bytes: v.size_bytes,
        duration_ms: v.duration_ms,
        bitrate_bps: v.bitrate_bps,
        dv_profile: v.dv_profile,
        dv_compat_id: v.dv_compat_id,
    }
}


fn from_library_filter_dto(dto: LibraryFilterDto) -> fira_core::LibraryFilter {
    let kind = match dto.kind.trim().to_ascii_lowercase().as_str() {
        "movie" => fira_core::LibraryKindFilter::Movie,
        "series" => fira_core::LibraryKindFilter::Series,
        "anime" => fira_core::LibraryKindFilter::Anime,
        "other" => fira_core::LibraryKindFilter::Other,
        _ => fira_core::LibraryKindFilter::All,
    };
    let watched_state = match dto.watched_state.trim().to_ascii_lowercase().as_str() {
        "unwatched" => fira_core::WatchedStateFilter::Unwatched,
        "in_progress" => fira_core::WatchedStateFilter::InProgress,
        "watched" => fira_core::WatchedStateFilter::Watched,
        _ => fira_core::WatchedStateFilter::All,
    };
    let sort_by = match dto.sort_by.trim().to_ascii_lowercase().as_str() {
        "added_asc" => fira_core::LibrarySortBy::AddedAsc,
        "title_asc" => fira_core::LibrarySortBy::TitleAsc,
        "title_desc" => fira_core::LibrarySortBy::TitleDesc,
        "year_desc" => fira_core::LibrarySortBy::YearDesc,
        "year_asc" => fira_core::LibrarySortBy::YearAsc,
        "rating_desc" => fira_core::LibrarySortBy::RatingDesc,
        "rating_asc" => fira_core::LibrarySortBy::RatingAsc,
        _ => fira_core::LibrarySortBy::AddedDesc,
    };
    fira_core::LibraryFilter {
        kind,
        genre: dto.genre,
        year_min: dto.year_min,
        year_max: dto.year_max,
        hdr_only: dto.hdr_only,
        min_resolution_height: dto.min_resolution_height,
        watched_state,
        favorites_only: dto.favorites_only,
        sort_by,
        limit: dto.limit,
        offset: dto.offset,
        ..Default::default()
    }
}

// ---------------------------------------------------------------------------
// Wave 4 Bridge DTOs & APIs: Blu-ray Disc Menu & .strm, IPTV Live TV & EPG,
// and Watch Sync / Scrobbler (SCB-01)
// ---------------------------------------------------------------------------

