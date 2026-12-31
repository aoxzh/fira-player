// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体服务器零索引直连模式（Zero-Index Direct Mode，适用于 Jellyfin / Emby / Plex）。
//!
//! 面向 10,000+ 条目超大型媒体库，无需将整库导入本地 SQLite，即可实时拉取：
//! - 服务器媒体库/分区视图（`direct_list_libraries`）；
//! - 首页聚合中心：继续观看 / 接下来观看 / 最近添加（`direct_get_home_sections`）；
//! - 分页浏览、排序、筛选与服务端实时搜索（`direct_browse_items`）；
//! - 完整条目详情、演职员、季/分集、音视频字幕轨、章节与片头片尾区间（`direct_get_item_detail`）；
//! - 零入库即时起播（直连 Range 代理或 Jellyfin HLS 协商）与播放进度/已看/收藏双向回写。
//!
//! 隐私与安全约定：
//! - 任何返回给上层（Dart UI / 日志 / `libmpv`）的海报、背景、ClearLogo、头像、字幕与视频流 URL
//!   均通过本机 `127.0.0.1` 回环代理签发一次性 128 位随机令牌访问，绝不在 URL 中拼接原始 API Key / Token；
//! - 上游鉴权请求头（`X-Emby-Token` / `X-Plex-Token`）仅驻留 Rust 内存并由回环代理在服务端注入。

use crate::media_server::{
    self, encode_segment, hdr_badge_from_range, http_client_with_tls, network_err, parse_xml,
    resolution_badge, server_base_urls_for_network, status_err, XmlElement, PLEX_PRODUCT,
};
use crate::{is_media_server, FiraCore};
use fira_types::{
    ErrorCode, ExternalSubtitleTarget, FiraError, MediaStreamInfo, Result, SourceConfig, SourceId,
    SourceKind, StreamKind,
};
use ring::digest;
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};
use std::sync::RwLock;
use std::time::{Duration, Instant};

/// 回环图片代理缓存 TTL（6 小时，严格小于 `LoopbackStreamProxy` 的 12 小时令牌 TTL）。
const IMAGE_PROXY_CACHE_TTL: Duration = Duration::from_secs(6 * 3600);
/// 故障转移后优先记住可用服务器地址的有效期（60 秒；网络环境切换或更新源时立即失效）。
const PREFERRED_URL_TTL: Duration = Duration::from_secs(60);
/// 内存图片代理 URL 缓存上限（防止超大型库长时间浏览时内存无限增长）。
const IMAGE_PROXY_CACHE_MAX_ENTRIES: usize = 4096;
/// Direct Mode 首页中心默认条数。
const DEFAULT_HOME_LIMIT: u32 = 20;
/// Direct Mode 分页浏览默认每页条数。
const DEFAULT_BROWSE_LIMIT: u32 = 50;
/// Direct Mode 单页最大条数。
const MAX_BROWSE_LIMIT: u32 = 200;
/// Jellyfin / Emby 条目查询常用字段。
const JELLYFIN_LIST_FIELDS: &str = "Overview,OriginalTitle,ProviderIds,ImageTags,\
BackdropImageTags,ParentBackdropImageTags,ParentBackdropItemId,SeriesPrimaryImageTag,\
RunTimeTicks,MediaSources,ProductionYear,CommunityRating,ParentIndexNumber,IndexNumber,\
SeriesName,SeriesId,UserData,ChildCount,RecursiveItemCount";
/// Jellyfin / Emby 详情查询完整字段。
const JELLYFIN_DETAIL_FIELDS: &str = "Overview,OriginalTitle,Genres,People,Chapters,\
ProviderIds,ImageTags,BackdropImageTags,ParentBackdropImageTags,ParentBackdropItemId,\
SeriesPrimaryImageTag,RunTimeTicks,MediaSources,ProductionYear,CommunityRating,\
ParentIndexNumber,IndexNumber,SeriesName,SeriesId,UserData,ChildCount,RecursiveItemCount";

// ---------------------------------------------------------------------------
// Direct Mode 领域模型
// ---------------------------------------------------------------------------

/// 服务器媒体库 / 分区视图（Jellyfin/Emby View 或 Plex Library Section）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirectLibraryView {
    /// 本机媒体源 ID。
    pub source_id: SourceId,
    /// 服务端媒体库 / 分区 ID（Jellyfin `Id` 或 Plex `key`）。
    pub library_id: String,
    /// 媒体库名称（如 `"Movies"`、`"番剧"`）。
    pub name: String,
    /// 归一化媒体库类型：`movies` / `tvshows` / `boxsets` / `playlists` / `mixed` 等。
    pub collection_type: String,
    /// 服务端返回的条目数量（若服务端未返回则为 `None`）。
    pub item_count: Option<u32>,
    /// 本机回环代理签发的封面图片 URL（不含任何原始凭据）。
    pub image_url: Option<String>,
}

/// Direct Mode 列表卡片条目摘要。
#[derive(Debug, Clone, PartialEq)]
pub struct DirectMediaItem {
    /// 本机媒体源 ID。
    pub source_id: SourceId,
    /// 服务端条目 ID（Jellyfin/Emby `Id` 或 Plex `ratingKey`）。
    pub remote_id: String,
    /// 条目类型：`movie` / `series` / `season` / `episode` / `boxset` / `playlist` / `other`。
    pub kind: String,
    /// 标题。
    pub title: String,
    /// 原名（可选）。
    pub original_title: Option<String>,
    /// 副标题（如单集的 `S01E02 · 葬送的芙莉莲`）。
    pub subtitle: Option<String>,
    /// 上映 / 首播年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 社区评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 总时长（毫秒）。
    pub runtime_ms: u64,
    /// 当前观看位置（毫秒）。
    pub position_ms: u64,
    /// 是否已看完。
    pub is_watched: bool,
    /// 是否已收藏。
    pub is_favorite: bool,
    /// 所属剧集服务端 ID（仅季/单集有值）。
    pub series_id: Option<String>,
    /// 所属剧集名称（仅季/单集有值）。
    pub series_name: Option<String>,
    /// 季号。
    pub season_no: Option<u32>,
    /// 集号。
    pub episode_no: Option<u32>,
    /// 子条目数（如剧集/季/合集内的条目数）。
    pub child_count: Option<u32>,
    /// 分辨率徽章（如 `4K`、`1080p`）。
    pub resolution_badge: Option<String>,
    /// HDR 徽章（如 `DV`、`HDR10`）。
    pub hdr_badge: Option<String>,
    /// 主视频编码（如 `HEVC`、`AV1`）。
    pub video_codec: Option<String>,
    /// 本机回环代理签发的海报 URL（不含原始凭据）。
    pub poster_url: Option<String>,
    /// 本机回环代理签发的背景剧照 URL（不含原始凭据）。
    pub backdrop_url: Option<String>,
}

/// Direct Mode 首页三大聚合中心（Continue Watching / Next Up / Recently Added）。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct DirectHomeSections {
    /// 正在观看（继续播放）列表。
    pub continue_watching: Vec<DirectMediaItem>,
    /// 剧集接下来观看（Next Up）列表。
    pub next_up: Vec<DirectMediaItem>,
    /// 最近添加列表。
    pub recently_added: Vec<DirectMediaItem>,
}

/// Direct Mode 浏览与服务端实时搜索查询参数。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DirectBrowseQuery {
    /// 可选媒体库 / 分区 ID。
    pub library_id: Option<String>,
    /// 可选父级条目 ID（剧集 / 季 / 合集 / 播放列表）。
    pub parent_id: Option<String>,
    /// 可选服务端搜索关键字。
    pub search_term: Option<String>,
    /// 排序：`added_desc` / `title_asc` / `title_desc` / `year_desc` / `rating_desc`。
    pub sort_by: Option<String>,
    /// 筛选：`all` / `unwatched` / `favorites`。
    pub filter: Option<String>,
    /// 分页大小（默认 50，最大 200）。
    pub limit: Option<u32>,
    /// 分页偏移（默认 0）。
    pub offset: Option<u32>,
}

/// Direct Mode 分页浏览结果。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct DirectBrowsePage {
    /// 当前页条目列表。
    pub items: Vec<DirectMediaItem>,
    /// 服务端报告的总条目数。
    pub total_count: u32,
    /// 当前偏移。
    pub offset: u32,
    /// 当前每页上限。
    pub limit: u32,
    /// 是否还有下一页。
    pub has_more: bool,
}

/// Direct Mode 演职员信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirectPerson {
    /// 姓名。
    pub name: String,
    /// 饰演角色或具体职务（可选）。
    pub role: Option<String>,
    /// 分类：`actor` / `director` / `writer` / `producer` / `other`。
    pub kind: String,
    /// 本机回环代理签发的人物头像 URL（不含原始凭据）。
    pub image_url: Option<String>,
}

/// Direct Mode 章节标记。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirectChapter {
    /// 章节标题。
    pub title: String,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒，可选）。
    pub end_ms: Option<u64>,
}

/// Direct Mode 片头/片尾跳过区间。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirectIntroSegment {
    /// 类型：`intro` / `outro` / `recap` / `preview`。
    pub kind: String,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒）。
    pub end_ms: u64,
    /// 来源（`jellyfin` / `emby` / `plex`）。
    pub source: String,
}

/// Direct Mode 剧集季度与分集分组。
#[derive(Debug, Clone, PartialEq)]
pub struct DirectSeason {
    /// 服务端季 ID。
    pub remote_id: String,
    /// 季标题（如 `"Season 1"`）。
    pub title: String,
    /// 季号（0 通常代表特别篇）。
    pub season_no: u32,
    /// 服务端标注的集数（可选）。
    pub episode_count: Option<u32>,
    /// 本机回环代理签发的季海报 URL（不含原始凭据）。
    pub poster_url: Option<String>,
    /// 该季下的分集列表（按集号升序）。
    pub episodes: Vec<DirectMediaItem>,
}

/// Direct Mode 条目完整详情。
#[derive(Debug, Clone, PartialEq)]
pub struct DirectItemDetail {
    /// 本机媒体源 ID。
    pub source_id: SourceId,
    /// 服务端条目 ID。
    pub remote_id: String,
    /// 条目类型：`movie` / `series` / `season` / `episode` / `boxset` / `playlist` / `other`。
    pub kind: String,
    /// 标题。
    pub title: String,
    /// 原名（可选）。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 类型标签列表。
    pub genres: Vec<String>,
    /// 总时长（毫秒）。
    pub runtime_ms: u64,
    /// 观看进度（毫秒）。
    pub position_ms: u64,
    /// 是否已看完。
    pub is_watched: bool,
    /// 是否已收藏。
    pub is_favorite: bool,
    /// 所属剧集服务端 ID。
    pub series_id: Option<String>,
    /// 所属剧集名称。
    pub series_name: Option<String>,
    /// 季号。
    pub season_no: Option<u32>,
    /// 集号。
    pub episode_no: Option<u32>,
    /// 容器格式（如 `mkv`、`mp4`）。
    pub container: String,
    /// 文件大小（字节；未知为 0）。
    pub file_size: u64,
    /// 分辨率徽章。
    pub resolution_badge: Option<String>,
    /// HDR 徽章。
    pub hdr_badge: Option<String>,
    /// 主视频编码。
    pub video_codec: Option<String>,
    /// 本机回环代理签发的海报 URL。
    pub poster_url: Option<String>,
    /// 本机回环代理签发的背景剧照 URL。
    pub backdrop_url: Option<String>,
    /// 本机回环代理签发的透明 ClearLogo URL。
    pub clearlogo_url: Option<String>,
    /// 音视频与字幕轨道规格。
    pub streams: Vec<MediaStreamInfo>,
    /// 演职员列表。
    pub cast_and_crew: Vec<DirectPerson>,
    /// 若为剧集，包含所有季及分集。
    pub seasons: Vec<DirectSeason>,
    /// 章节标记列表。
    pub chapters: Vec<DirectChapter>,
    /// 片头/片尾跳过区间列表。
    pub segments: Vec<DirectIntroSegment>,
}

/// Direct Mode 零入库直连播放会话（已封装本机回环 Range/HLS 代理与外挂字幕/章节）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirectPlaybackSession {
    /// 本机媒体源 ID。
    pub source_id: SourceId,
    /// 服务端条目 ID。
    pub remote_id: String,
    /// 稳定跨会话 UID（格式 `direct:<kind>:<source_id>:<remote_id>`）。
    pub item_uid: String,
    /// 标题。
    pub title: String,
    /// 副标题（如单集的 `S01E02 · 剧名`）。
    pub subtitle: Option<String>,
    /// 本机 `127.0.0.1` 回环代理播放 URL（不含原始凭据）。
    pub uri: String,
    /// 是否经由本机回环代理（Direct Mode 恒为 `true`）。
    pub via_proxy: bool,
    /// 封装格式提示（如 `mkv`、`mp4`、`m3u8`）。
    pub container: String,
    /// 文件大小（字节；HLS 或未知时为 0）。
    pub size_bytes: u64,
    /// 上次续播进度（毫秒）。
    pub resume_position_ms: u64,
    /// 总时长（毫秒）。
    pub duration_ms: u64,
    /// 传输模式：`direct_play` 或 `hls_transcode`。
    pub delivery_mode: String,
    /// Jellyfin / Emby 协商会话 ID（可选）。
    pub play_session_id: Option<String>,
    /// Jellyfin / Emby 选中的 MediaSource ID（可选）。
    pub media_source_id: Option<String>,
    /// 经由本机回环代理签发的服务端外挂字幕列表。
    pub external_subtitles: Vec<ExternalSubtitleTarget>,
    /// 章节标记列表。
    pub chapters: Vec<DirectChapter>,
    /// 片头/片尾跳过区间列表。
    pub segments: Vec<DirectIntroSegment>,
}

// ---------------------------------------------------------------------------
// Direct Mode 内存缓存（UserId 与图片回环代理 URL 去重）
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct ImageCacheKey {
    source_id: SourceId,
    token_hash: String,
    upstream_url: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct UserIdCacheKey {
    source_id: SourceId,
    base_url: String,
    token_hash: String,
}

/// Direct Mode 运行期内存缓存（绝不存储明文 token，仅存单向 SHA-256 指纹用于失效隔离）。
#[derive(Default)]
pub(crate) struct DirectModeCache {
    image_urls: RwLock<HashMap<ImageCacheKey, (String, Instant)>>,
    user_ids: RwLock<HashMap<UserIdCacheKey, String>>,
    preferred_urls: RwLock<HashMap<(SourceId, bool), (String, Instant)>>,
}

impl DirectModeCache {
    pub(crate) fn clear_source(&self, source_id: SourceId) {
        if let Ok(mut imgs) = self.image_urls.write() {
            imgs.retain(|k, _| k.source_id != source_id);
        }
        if let Ok(mut users) = self.user_ids.write() {
            users.retain(|k, _| k.source_id != source_id);
        }
        if let Ok(mut prefs) = self.preferred_urls.write() {
            prefs.retain(|(sid, _), _| *sid != source_id);
        }
    }

    pub(crate) fn clear_all(&self) {
        if let Ok(mut imgs) = self.image_urls.write() {
            imgs.clear();
        }
        if let Ok(mut users) = self.user_ids.write() {
            users.clear();
        }
        if let Ok(mut prefs) = self.preferred_urls.write() {
            prefs.clear();
        }
    }

    fn get_preferred_url(&self, source_id: SourceId, is_away: bool) -> Option<String> {
        let guard = self.preferred_urls.read().ok()?;
        let (url, ts) = guard.get(&(source_id, is_away))?;
        if ts.elapsed() < PREFERRED_URL_TTL {
            Some(url.clone())
        } else {
            None
        }
    }

    fn put_preferred_url(&self, source_id: SourceId, is_away: bool, url: String) {
        if let Ok(mut guard) = self.preferred_urls.write() {
            guard.insert((source_id, is_away), (url, Instant::now()));
        }
    }

    fn get_image(&self, key: &ImageCacheKey) -> Option<String> {
        let guard = self.image_urls.read().ok()?;
        let (url, created_at) = guard.get(key)?;
        if created_at.elapsed() < IMAGE_PROXY_CACHE_TTL {
            Some(url.clone())
        } else {
            None
        }
    }

    fn put_image(&self, key: ImageCacheKey, proxy_url: String) {
        if let Ok(mut guard) = self.image_urls.write() {
            let now = Instant::now();
            if guard.len() >= IMAGE_PROXY_CACHE_MAX_ENTRIES {
                guard.retain(|_, (_, ts)| now.duration_since(*ts) < IMAGE_PROXY_CACHE_TTL);
                if guard.len() >= IMAGE_PROXY_CACHE_MAX_ENTRIES {
                    guard.clear();
                }
            }
            guard.insert(key, (proxy_url, now));
        }
    }

    fn get_user_id(&self, key: &UserIdCacheKey) -> Option<String> {
        self.user_ids.read().ok()?.get(key).cloned()
    }

    fn put_user_id(&self, key: UserIdCacheKey, user_id: String) {
        if let Ok(mut guard) = self.user_ids.write() {
            if guard.len() > 256 {
                guard.clear();
            }
            guard.insert(key, user_id);
        }
    }
}

fn token_fingerprint(token: &str) -> String {
    let d = digest::digest(&digest::SHA256, token.as_bytes());
    hex::encode(&d.as_ref()[..8])
}

// ---------------------------------------------------------------------------
// FiraCore Direct Mode 对外入口
// ---------------------------------------------------------------------------

impl FiraCore {
    /// 列出媒体服务器上的所有媒体库 / 分区（支持 Home/Away 多地址故障转移）。
    pub async fn direct_list_libraries(
        &self,
        source_id: SourceId,
    ) -> Result<Vec<DirectLibraryView>> {
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_list_libraries(source_id, &config, &base_url, &token)
                        .await
                }
                SourceKind::Plex => {
                    self.plex_list_libraries(source_id, &config, &base_url, &token)
                        .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(v) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(v);
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 获取媒体服务器首页三大实时中心（Continue Watching / Next Up / Recently Added）。
    pub async fn direct_get_home_sections(
        &self,
        source_id: SourceId,
        limit: Option<u32>,
    ) -> Result<DirectHomeSections> {
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let eff_limit = limit.unwrap_or(DEFAULT_HOME_LIMIT).clamp(1, 100);
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_get_home_sections(source_id, &config, &base_url, &token, eff_limit)
                        .await
                }
                SourceKind::Plex => {
                    self.plex_get_home_sections(source_id, &config, &base_url, &token, eff_limit)
                        .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(v) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(v);
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 实时分页浏览任意媒体库 / 合集 / 播放列表 / 季，或执行服务端搜索、排序与筛选。
    pub async fn direct_browse_items(
        &self,
        source_id: SourceId,
        query: DirectBrowseQuery,
    ) -> Result<DirectBrowsePage> {
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_browse_items(source_id, &config, &base_url, &token, &query)
                        .await
                }
                SourceKind::Plex => {
                    self.plex_browse_items(source_id, &config, &base_url, &token, &query)
                        .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(v) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(v);
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 实时获取单个远端条目的完整元数据、媒体流规格、演职员、季/集、章节与跳过区间。
    pub async fn direct_get_item_detail(
        &self,
        source_id: SourceId,
        remote_id: &str,
    ) -> Result<DirectItemDetail> {
        let remote_id = remote_id.trim();
        if remote_id.is_empty() {
            return Err(FiraError::invalid("remote_id is empty"));
        }
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_get_item_detail(source_id, &config, &base_url, &token, remote_id)
                        .await
                }
                SourceKind::Plex => {
                    self.plex_get_item_detail(source_id, &config, &base_url, &token, remote_id)
                        .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(v) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(v);
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 零入库即时解析远端条目的本机回环播放会话（Range 直连或 Jellyfin HLS 协商 + 字幕/章节/跳过区间）。
    pub async fn direct_resolve_playback(
        &self,
        source_id: SourceId,
        remote_id: &str,
    ) -> Result<DirectPlaybackSession> {
        let remote_id = remote_id.trim();
        if remote_id.is_empty() {
            return Err(FiraError::invalid("remote_id is empty"));
        }
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_resolve_playback(source_id, &config, &base_url, &token, remote_id)
                        .await
                }
                SourceKind::Plex => {
                    self.plex_resolve_playback(source_id, &config, &base_url, &token, remote_id)
                        .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(v) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(v);
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 实时回写 Direct Mode 播放进度（播放中 / 暂停 / 停止及自动标记已看）。
    pub async fn direct_report_progress(
        &self,
        source_id: SourceId,
        remote_id: &str,
        position_ms: i64,
        duration_ms: i64,
        is_paused: bool,
        is_stopped: bool,
    ) -> Result<()> {
        let remote_id = remote_id.trim();
        if remote_id.is_empty() {
            return Err(FiraError::invalid("remote_id is empty"));
        }
        let pos_ms = u64::try_from(position_ms).unwrap_or(0);
        let dur_ms = u64::try_from(duration_ms).unwrap_or(0);
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let insecure_tls = config.allow_insecure_tls();
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    jf_report_live_progress(
                        &base_url,
                        &token,
                        remote_id,
                        pos_ms,
                        dur_ms,
                        is_paused,
                        is_stopped,
                        insecure_tls,
                    )
                    .await
                }
                SourceKind::Plex => {
                    plex_report_live_progress(
                        &base_url,
                        &token,
                        remote_id,
                        pos_ms,
                        dur_ms,
                        is_paused,
                        is_stopped,
                        insecure_tls,
                    )
                    .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(()) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(());
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 实时切换远端条目的已看 / 未看状态。
    pub async fn direct_set_watched(
        &self,
        source_id: SourceId,
        remote_id: &str,
        watched: bool,
    ) -> Result<()> {
        let remote_id = remote_id.trim();
        if remote_id.is_empty() {
            return Err(FiraError::invalid("remote_id is empty"));
        }
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_set_watched(source_id, &config, &base_url, &token, remote_id, watched)
                        .await
                }
                SourceKind::Plex => {
                    plex_set_watched(
                        &base_url,
                        &token,
                        remote_id,
                        watched,
                        config.allow_insecure_tls(),
                    )
                    .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(()) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(());
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    /// 实时切换远端条目的收藏状态（Jellyfin/Emby FavoriteItems，Plex 评分映射）。
    pub async fn direct_set_favorite(
        &self,
        source_id: SourceId,
        remote_id: &str,
        favorite: bool,
    ) -> Result<()> {
        let remote_id = remote_id.trim();
        if remote_id.is_empty() {
            return Err(FiraError::invalid("remote_id is empty"));
        }
        let (config, token, base_urls, is_away) = self.resolve_direct_source(source_id).await?;
        let mut last_err = FiraError::new(ErrorCode::Network, "all media server URLs failed");
        for base_url in base_urls {
            let attempt = match config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    self.jf_set_favorite(source_id, &config, &base_url, &token, remote_id, favorite)
                        .await
                }
                SourceKind::Plex => {
                    plex_set_favorite(
                        &base_url,
                        &token,
                        remote_id,
                        favorite,
                        config.allow_insecure_tls(),
                    )
                    .await
                }
                _ => Err(FiraError::unsupported(
                    "direct mode is only supported for jellyfin, emby, and plex sources",
                )),
            };
            match attempt {
                Ok(()) => {
                    self.direct_cache
                        .put_preferred_url(source_id, is_away, base_url);
                    return Ok(());
                }
                Err(err) if err.code == ErrorCode::Network => last_err = err,
                Err(err) => return Err(err),
            }
        }
        Err(last_err)
    }

    // -----------------------------------------------------------------------
    // 公共辅助：源解析与本机回环图片代理签发
    // -----------------------------------------------------------------------

    async fn resolve_direct_source(
        &self,
        source_id: SourceId,
    ) -> Result<(SourceConfig, String, Vec<String>, bool)> {
        let record = self.library.get_source(source_id).await?;
        if !is_media_server(record.config.kind) {
            return Err(FiraError::unsupported(
                "direct mode is only supported for jellyfin, emby, and plex sources",
            ));
        }
        let token = self
            .resolve_password(&record.config, None)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing media server credential"))?;
        let is_away = self.is_network_away();
        let mut base_urls = server_base_urls_for_network(&record.config, is_away)?;
        if let Some(preferred) = self.direct_cache.get_preferred_url(source_id, is_away) {
            if let Some(pos) = base_urls.iter().position(|u| u == &preferred) {
                if pos > 0 {
                    let chosen = base_urls.remove(pos);
                    base_urls.insert(0, chosen);
                }
            }
        }
        Ok((record.config, token, base_urls, is_away))
    }

    /// 将需要认证头的远端图片 URL 注册到独立图片池回环代理（4096 LRU），返回无凭据 `127.0.0.1` URL 并缓存去重。
    ///
    /// 由调用方直接传入 `allow_insecure_tls`，彻底消除每张图片的 N+1 SQLite `get_source` 查询。
    async fn proxy_image_url(
        &self,
        source_id: SourceId,
        upstream_url: String,
        headers: Vec<(String, String)>,
        token_hash: &str,
        file_name: &str,
        allow_insecure_tls: bool,
    ) -> Option<String> {
        let key = ImageCacheKey {
            source_id,
            token_hash: token_hash.to_string(),
            upstream_url: upstream_url.clone(),
        };
        if let Some(cached) = self.direct_cache.get_image(&key) {
            if self.proxy.is_token_live(&cached) {
                return Some(cached);
            }
        }
        let proxied = self
            .proxy
            .register_upstream_image_with_tls(
                upstream_url,
                headers,
                Some(file_name.to_string()),
                allow_insecure_tls,
            )
            .await
            .ok()?;
        self.direct_cache.put_image(key, proxied.clone());
        Some(proxied)
    }
}

// ---------------------------------------------------------------------------
// Jellyfin / Emby Direct Mode 实现
// ---------------------------------------------------------------------------

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfUserDto {
    id: String,
    name: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfItemsEnvelope {
    items: Vec<JfDirectItem>,
    total_record_count: Option<u32>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfDirectItem {
    id: String,
    name: String,
    #[serde(rename = "Type")]
    item_type: String,
    collection_type: Option<String>,
    original_title: Option<String>,
    production_year: Option<i32>,
    overview: Option<String>,
    community_rating: Option<f32>,
    run_time_ticks: Option<u64>,
    index_number: Option<u32>,
    parent_index_number: Option<u32>,
    series_id: Option<String>,
    series_name: Option<String>,
    series_primary_image_tag: Option<String>,
    child_count: Option<u32>,
    recursive_item_count: Option<u32>,
    genres: Vec<String>,
    image_tags: Option<BTreeMap<String, String>>,
    backdrop_image_tags: Vec<String>,
    parent_backdrop_item_id: Option<String>,
    parent_backdrop_image_tags: Vec<String>,
    media_sources: Vec<JfMediaSource>,
    user_data: Option<JfUserData>,
    people: Vec<JfPerson>,
    chapters: Vec<JfChapter>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfUserData {
    played: Option<bool>,
    playback_position_ticks: Option<u64>,
    is_favorite: Option<bool>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfMediaSource {
    container: Option<String>,
    size: Option<u64>,
    media_streams: Vec<JfMediaStream>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfMediaStream {
    #[serde(rename = "Type")]
    stream_type: String,
    codec: Option<String>,
    language: Option<String>,
    display_title: Option<String>,
    title: Option<String>,
    width: Option<u32>,
    height: Option<u32>,
    channels: Option<u16>,
    index: Option<i32>,
    is_default: bool,
    is_forced: bool,
    is_external: bool,
    delivery_url: Option<String>,
    video_range: Option<String>,
    video_range_type: Option<String>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfPerson {
    id: Option<String>,
    name: String,
    role: Option<String>,
    #[serde(rename = "Type")]
    person_type: Option<String>,
    primary_image_tag: Option<String>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JfChapter {
    name: Option<String>,
    start_position_ticks: Option<u64>,
}

fn jf_headers(token: &str) -> Vec<(String, String)> {
    vec![("X-Emby-Token".to_string(), token.to_string())]
}

async fn jf_get_text(
    client: &reqwest::Client,
    base_url: &str,
    token: &str,
    path: &str,
    query: &[(&str, String)],
    what: &str,
) -> Result<String> {
    let mut url = reqwest::Url::parse(&format!("{base_url}{path}"))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    if !query.is_empty() {
        let mut pairs = url.query_pairs_mut();
        for (k, v) in query {
            pairs.append_pair(k, v);
        }
    }
    let resp = client
        .get(url)
        .header("X-Emby-Token", token)
        .header("Accept", "application/json")
        .send()
        .await
        .map_err(|e| network_err(what, e))?;
    if !resp.status().is_success() {
        return Err(status_err(what, resp.status()));
    }
    resp.text().await.map_err(|e| network_err(what, e))
}

fn jf_normalize_kind(item_type: &str) -> &'static str {
    match item_type.trim().to_ascii_lowercase().as_str() {
        "movie" => "movie",
        "series" => "series",
        "season" => "season",
        "episode" => "episode",
        "boxset" => "boxset",
        "playlist" => "playlist",
        _ => "other",
    }
}

fn jf_normalize_collection_type(raw: Option<&str>) -> String {
    match raw
        .map(str::trim)
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "" => "mixed".to_string(),
        "movies" | "movie" => "movies".to_string(),
        "tvshows" | "tvshow" | "show" | "shows" => "tvshows".to_string(),
        "boxsets" | "boxset" | "collections" => "boxsets".to_string(),
        "playlists" | "playlist" => "playlists".to_string(),
        other => other.to_string(),
    }
}

fn jf_normalize_person_kind(raw: Option<&str>) -> String {
    match raw
        .map(str::trim)
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "actor" | "gueststar" => "actor".to_string(),
        "director" => "director".to_string(),
        "writer" => "writer".to_string(),
        "producer" => "producer".to_string(),
        _ => "other".to_string(),
    }
}

fn format_episode_subtitle(
    series_name: Option<&str>,
    season_no: Option<u32>,
    episode_no: Option<u32>,
) -> Option<String> {
    let code = match (season_no, episode_no) {
        (Some(s), Some(e)) => Some(format!("S{s:02}E{e:02}")),
        (None, Some(e)) => Some(format!("E{e:02}")),
        _ => None,
    };
    match (code, series_name.map(str::trim).filter(|s| !s.is_empty())) {
        (Some(c), Some(name)) => Some(format!("{c} · {name}")),
        (Some(c), None) => Some(c),
        (None, Some(name)) => Some(name.to_string()),
        (None, None) => None,
    }
}

fn extract_jf_video_specs(
    item: &JfDirectItem,
) -> (
    String,
    u64,
    Option<String>,
    Option<String>,
    Option<String>,
    Vec<MediaStreamInfo>,
) {
    let mut container = String::new();
    let mut file_size = 0u64;
    let mut resolution = None;
    let mut hdr = None;
    let mut video_codec = None;
    let mut streams = Vec::new();

    if let Some(src) = item.media_sources.first() {
        container = src
            .container
            .clone()
            .unwrap_or_default()
            .to_ascii_lowercase();
        file_size = src.size.unwrap_or(0);
        for (idx, s) in src.media_streams.iter().enumerate() {
            let kind = match s.stream_type.as_str() {
                "Video" => StreamKind::Video,
                "Audio" => StreamKind::Audio,
                "Subtitle" => StreamKind::Subtitle,
                _ => continue,
            };
            if kind == StreamKind::Video && video_codec.is_none() {
                video_codec = s.codec.clone().map(|c| c.to_ascii_uppercase());
                resolution = resolution_badge(s.width, s.height).map(str::to_string);
                hdr = s
                    .video_range_type
                    .as_deref()
                    .or(s.video_range.as_deref())
                    .and_then(hdr_badge_from_range)
                    .map(str::to_string);
            }
            let external = kind == StreamKind::Subtitle && s.is_external;
            streams.push(MediaStreamInfo {
                index: s.index.unwrap_or(idx as i32),
                kind,
                codec: s
                    .codec
                    .clone()
                    .unwrap_or_else(|| "unknown".to_string())
                    .to_ascii_lowercase(),
                language: s.language.clone(),
                title: s.display_title.clone().or_else(|| s.title.clone()),
                width: s.width,
                height: s.height,
                channels: s.channels,
                is_default: s.is_default,
                is_forced: s.is_forced,
                is_external: external,
                external_path: if external {
                    s.delivery_url.clone()
                } else {
                    None
                },
            });
        }
    }

    (container, file_size, resolution, hdr, video_codec, streams)
}

fn jf_primary_image_url(base_url: &str, item: &JfDirectItem) -> Option<String> {
    if let Some(tag) = item
        .image_tags
        .as_ref()
        .and_then(|tags| tags.get("Primary").or_else(|| tags.get("primary")))
        .filter(|t| !t.trim().is_empty())
    {
        return Some(format!(
            "{base_url}/Items/{}/Images/Primary?tag={}&maxWidth=600",
            encode_segment(&item.id),
            encode_segment(tag)
        ));
    }
    if let (Some(series_id), Some(tag)) = (
        item.series_id.as_deref().filter(|s| !s.trim().is_empty()),
        item.series_primary_image_tag
            .as_deref()
            .filter(|t| !t.trim().is_empty()),
    ) {
        return Some(format!(
            "{base_url}/Items/{}/Images/Primary?tag={}&maxWidth=600",
            encode_segment(series_id),
            encode_segment(tag)
        ));
    }
    None
}

fn jf_backdrop_image_url(base_url: &str, item: &JfDirectItem) -> Option<String> {
    if let Some(tag) = item
        .backdrop_image_tags
        .first()
        .filter(|t| !t.trim().is_empty())
    {
        return Some(format!(
            "{base_url}/Items/{}/Images/Backdrop/0?tag={}&maxWidth=1280",
            encode_segment(&item.id),
            encode_segment(tag)
        ));
    }
    if let (Some(parent_id), Some(tag)) = (
        item.parent_backdrop_item_id
            .as_deref()
            .filter(|s| !s.trim().is_empty()),
        item.parent_backdrop_image_tags
            .first()
            .filter(|t| !t.trim().is_empty()),
    ) {
        return Some(format!(
            "{base_url}/Items/{}/Images/Backdrop/0?tag={}&maxWidth=1280",
            encode_segment(parent_id),
            encode_segment(tag)
        ));
    }
    None
}

fn jf_clearlogo_image_url(base_url: &str, item: &JfDirectItem) -> Option<String> {
    let tag = item
        .image_tags
        .as_ref()
        .and_then(|tags| tags.get("Logo").or_else(|| tags.get("logo")))
        .filter(|t| !t.trim().is_empty())?;
    Some(format!(
        "{base_url}/Items/{}/Images/Logo?tag={}&maxWidth=800",
        encode_segment(&item.id),
        encode_segment(tag)
    ))
}

fn parse_jf_items_flexible(body: &str, what: &str) -> Result<(Vec<JfDirectItem>, Option<u32>)> {
    let trimmed = body.trim();
    if trimmed.starts_with('[') {
        let items: Vec<JfDirectItem> = serde_json::from_str(trimmed)
            .map_err(|e| FiraError::internal(format!("{what} array invalid: {e}")))?;
        let count = u32::try_from(items.len()).ok();
        return Ok((items, count));
    }
    let env: JfItemsEnvelope = serde_json::from_str(trimmed)
        .map_err(|e| FiraError::internal(format!("{what} response invalid: {e}")))?;
    Ok((env.items, env.total_record_count))
}

impl FiraCore {
    async fn jf_resolve_user_id(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        client: &reqwest::Client,
        base_url: &str,
        token: &str,
    ) -> Result<String> {
        if let Some(uid) = config
            .options
            .get("user_id")
            .map(String::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Ok(uid.to_string());
        }
        let token_hash = token_fingerprint(token);
        let key = UserIdCacheKey {
            source_id,
            base_url: base_url.to_string(),
            token_hash,
        };
        if let Some(cached) = self.direct_cache.get_user_id(&key) {
            return Ok(cached);
        }

        // 1. 优先尝试 /Users/Me（标准用户会话 token）
        match jf_get_text(client, base_url, token, "/Users/Me", &[], "jellyfin user").await {
            Ok(body) => {
                if let Ok(user) = serde_json::from_str::<JfUserDto>(&body) {
                    if !user.id.trim().is_empty() {
                        self.direct_cache.put_user_id(key, user.id.clone());
                        return Ok(user.id);
                    }
                }
            }
            Err(err) if err.code == ErrorCode::Network => return Err(err),
            Err(_) => {
                // Admin API Key 可能不支持 /Users/Me，回退 /Users
            }
        }

        // 2. 回退 /Users 并按配置的 username 匹配，否则取首位用户
        let body = jf_get_text(client, base_url, token, "/Users", &[], "jellyfin users").await?;
        let users: Vec<JfUserDto> = serde_json::from_str(&body)
            .map_err(|e| FiraError::internal(format!("jellyfin users response invalid: {e}")))?;
        let wanted = config
            .options
            .get("username")
            .map(String::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let picked = wanted
            .and_then(|w| {
                users
                    .iter()
                    .find(|u| u.name.as_deref().is_some_and(|n| n.eq_ignore_ascii_case(w)))
            })
            .or_else(|| users.first())
            .filter(|u| !u.id.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "no jellyfin user found for token"))?;

        self.direct_cache.put_user_id(key, picked.id.clone());
        Ok(picked.id.clone())
    }

    #[allow(clippy::too_many_arguments)]
    async fn jf_item_to_direct(
        &self,
        source_id: SourceId,
        base_url: &str,
        token: &str,
        token_hash: &str,
        allow_insecure_tls: bool,
        item: &JfDirectItem,
    ) -> DirectMediaItem {
        let (_, _, resolution_badge, hdr_badge, video_codec, _) = extract_jf_video_specs(item);
        let kind = jf_normalize_kind(&item.item_type).to_string();
        let headers = jf_headers(token);
        let poster_url = match jf_primary_image_url(base_url, item) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    token_hash,
                    "poster.jpg",
                    allow_insecure_tls,
                )
                .await
            }
            None => None,
        };
        let backdrop_url = match jf_backdrop_image_url(base_url, item) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers,
                    token_hash,
                    "backdrop.jpg",
                    allow_insecure_tls,
                )
                .await
            }
            None => None,
        };
        let subtitle = if kind == "episode" {
            format_episode_subtitle(
                item.series_name.as_deref(),
                item.parent_index_number,
                item.index_number,
            )
        } else {
            None
        };
        let user_data = item.user_data.as_ref();
        DirectMediaItem {
            source_id,
            remote_id: item.id.clone(),
            kind,
            title: item.name.clone(),
            original_title: item.original_title.clone(),
            subtitle,
            year: item.production_year,
            overview: item.overview.clone(),
            rating: item.community_rating,
            runtime_ms: item.run_time_ticks.unwrap_or(0) / 10_000,
            position_ms: user_data
                .and_then(|u| u.playback_position_ticks)
                .unwrap_or(0)
                / 10_000,
            is_watched: user_data.and_then(|u| u.played).unwrap_or(false),
            is_favorite: user_data.and_then(|u| u.is_favorite).unwrap_or(false),
            series_id: item.series_id.clone(),
            series_name: item.series_name.clone(),
            season_no: item.parent_index_number,
            episode_no: item.index_number,
            child_count: item.recursive_item_count.or(item.child_count),
            resolution_badge,
            hdr_badge,
            video_codec,
            poster_url,
            backdrop_url,
        }
    }

    async fn jf_list_libraries(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
    ) -> Result<Vec<DirectLibraryView>> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let path = format!("/Users/{}/Views", encode_segment(&user_id));
        let body = jf_get_text(&client, base_url, token, &path, &[], "jellyfin views").await?;
        let (items, _) = parse_jf_items_flexible(&body, "jellyfin views")?;
        let token_hash = token_fingerprint(token);
        let headers = jf_headers(token);

        let insecure_tls = config.allow_insecure_tls();
        let mut out = Vec::with_capacity(items.len());
        for item in items {
            let image_url = match jf_primary_image_url(base_url, &item) {
                Some(url) => {
                    self.proxy_image_url(
                        source_id,
                        url,
                        headers.clone(),
                        &token_hash,
                        "view.jpg",
                        insecure_tls,
                    )
                    .await
                }
                None => None,
            };
            out.push(DirectLibraryView {
                source_id,
                library_id: item.id,
                name: item.name,
                collection_type: jf_normalize_collection_type(item.collection_type.as_deref()),
                item_count: item.recursive_item_count.or(item.child_count),
                image_url,
            });
        }
        Ok(out)
    }

    async fn jf_get_home_sections(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        limit: u32,
    ) -> Result<DirectHomeSections> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let enc_uid = encode_segment(&user_id);
        let lim_str = limit.to_string();

        let resume_path = format!("/Users/{enc_uid}/Items/Resume");
        let resume_query = vec![
            ("Limit", lim_str.clone()),
            ("Recursive", "true".to_string()),
            ("MediaTypes", "Video".to_string()),
            ("EnableImages", "true".to_string()),
            ("Fields", JELLYFIN_LIST_FIELDS.to_string()),
        ];

        let next_up_query = vec![
            ("UserId", user_id.clone()),
            ("Limit", lim_str.clone()),
            ("EnableImages", "true".to_string()),
            ("Fields", JELLYFIN_LIST_FIELDS.to_string()),
        ];

        let latest_path = format!("/Users/{enc_uid}/Items/Latest");
        let latest_query = vec![
            ("Limit", lim_str),
            ("IncludeItemTypes", "Movie,Series,Episode".to_string()),
            ("EnableImages", "true".to_string()),
            ("Fields", JELLYFIN_LIST_FIELDS.to_string()),
        ];

        let (resume_res, next_res, latest_res) = tokio::join!(
            jf_get_text(
                &client,
                base_url,
                token,
                &resume_path,
                &resume_query,
                "jellyfin resume"
            ),
            jf_get_text(
                &client,
                base_url,
                token,
                "/Shows/NextUp",
                &next_up_query,
                "jellyfin next up"
            ),
            jf_get_text(
                &client,
                base_url,
                token,
                &latest_path,
                &latest_query,
                "jellyfin latest"
            ),
        );

        let resume_items = match resume_res {
            Ok(body) => parse_jf_items_flexible(&body, "jellyfin resume")?.0,
            Err(err) if err.code == ErrorCode::NotFound => Vec::new(),
            Err(err) => return Err(err),
        };
        let next_items = match next_res {
            Ok(body) => parse_jf_items_flexible(&body, "jellyfin next up")?.0,
            Err(err) if err.code == ErrorCode::NotFound => Vec::new(),
            Err(err) => return Err(err),
        };
        let latest_items = match latest_res {
            Ok(body) => parse_jf_items_flexible(&body, "jellyfin latest")?.0,
            Err(err) if err.code == ErrorCode::NotFound => Vec::new(),
            Err(err) => return Err(err),
        };

        let token_hash = token_fingerprint(token);
        let insecure_tls = config.allow_insecure_tls();
        let mut continue_watching = Vec::with_capacity(resume_items.len());
        for it in &resume_items {
            continue_watching.push(
                self.jf_item_to_direct(source_id, base_url, token, &token_hash, insecure_tls, it)
                    .await,
            );
        }
        let mut next_up = Vec::with_capacity(next_items.len());
        for it in &next_items {
            next_up.push(
                self.jf_item_to_direct(source_id, base_url, token, &token_hash, insecure_tls, it)
                    .await,
            );
        }
        let mut recently_added = Vec::with_capacity(latest_items.len());
        for it in &latest_items {
            recently_added.push(
                self.jf_item_to_direct(source_id, base_url, token, &token_hash, insecure_tls, it)
                    .await,
            );
        }

        Ok(DirectHomeSections {
            continue_watching,
            next_up,
            recently_added,
        })
    }

    async fn jf_browse_items(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        query: &DirectBrowseQuery,
    ) -> Result<DirectBrowsePage> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let path = format!("/Users/{}/Items", encode_segment(&user_id));

        let limit = query
            .limit
            .unwrap_or(DEFAULT_BROWSE_LIMIT)
            .clamp(1, MAX_BROWSE_LIMIT);
        let offset = query.offset.unwrap_or(0);
        let search = query
            .search_term
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let parent = query
            .parent_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let library = query
            .library_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());

        let (sort_by, sort_order) = match query
            .sort_by
            .as_deref()
            .map(str::trim)
            .unwrap_or("added_desc")
            .to_ascii_lowercase()
            .as_str()
        {
            "title_asc" => ("SortName", "Ascending"),
            "title_desc" => ("SortName", "Descending"),
            "year_desc" => ("ProductionYear,SortName", "Descending"),
            "rating_desc" => ("CommunityRating,SortName", "Descending"),
            _ => ("DateCreated,SortName", "Descending"),
        };

        let mut params: Vec<(&str, String)> = vec![
            ("StartIndex", offset.to_string()),
            ("Limit", limit.to_string()),
            ("SortBy", sort_by.to_string()),
            ("SortOrder", sort_order.to_string()),
            ("EnableImages", "true".to_string()),
            ("Fields", JELLYFIN_LIST_FIELDS.to_string()),
        ];

        if let Some(pid) = parent {
            params.push(("ParentId", pid.to_string()));
            if search.is_some() {
                params.push(("Recursive", "true".to_string()));
            } else {
                params.push(("Recursive", "false".to_string()));
            }
        } else if let Some(lid) = library {
            params.push(("ParentId", lid.to_string()));
            params.push(("Recursive", "true".to_string()));
            params.push((
                "IncludeItemTypes",
                if search.is_some() {
                    "Movie,Series,Episode,BoxSet,Playlist".to_string()
                } else {
                    "Movie,Series,BoxSet,Playlist".to_string()
                },
            ));
        } else {
            params.push(("Recursive", "true".to_string()));
            params.push((
                "IncludeItemTypes",
                if search.is_some() {
                    "Movie,Series,Episode,BoxSet,Playlist".to_string()
                } else {
                    "Movie,Series,BoxSet,Playlist".to_string()
                },
            ));
        }

        if let Some(term) = search {
            params.push(("SearchTerm", term.to_string()));
        }

        match query
            .filter
            .as_deref()
            .map(str::trim)
            .unwrap_or("all")
            .to_ascii_lowercase()
            .as_str()
        {
            "unwatched" => params.push(("Filters", "IsUnplayed".to_string())),
            "favorites" => params.push(("Filters", "IsFavorite".to_string())),
            _ => {}
        }

        let body = jf_get_text(&client, base_url, token, &path, &params, "jellyfin browse").await?;
        let (raw_items, total_opt) = parse_jf_items_flexible(&body, "jellyfin browse")?;
        let token_hash = token_fingerprint(token);
        let insecure_tls = config.allow_insecure_tls();
        let mut items = Vec::with_capacity(raw_items.len());
        for it in &raw_items {
            items.push(
                self.jf_item_to_direct(source_id, base_url, token, &token_hash, insecure_tls, it)
                    .await,
            );
        }
        let count_u32 = u32::try_from(items.len()).unwrap_or(u32::MAX);
        let total_count = total_opt.unwrap_or(offset.saturating_add(count_u32));
        let has_more = offset.saturating_add(count_u32) < total_count;

        Ok(DirectBrowsePage {
            items,
            total_count,
            offset,
            limit,
            has_more,
        })
    }

    async fn jf_get_item_detail(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
    ) -> Result<DirectItemDetail> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let path = format!(
            "/Users/{}/Items/{}",
            encode_segment(&user_id),
            encode_segment(remote_id)
        );
        let body = jf_get_text(
            &client,
            base_url,
            token,
            &path,
            &[("Fields", JELLYFIN_DETAIL_FIELDS.to_string())],
            "jellyfin item detail",
        )
        .await?;
        let item: JfDirectItem = serde_json::from_str(&body)
            .map_err(|e| FiraError::internal(format!("jellyfin item detail invalid: {e}")))?;

        let (container, file_size, resolution_badge, hdr_badge, video_codec, streams) =
            extract_jf_video_specs(&item);
        let kind = jf_normalize_kind(&item.item_type).to_string();
        let token_hash = token_fingerprint(token);
        let headers = jf_headers(token);
        let insecure_tls = config.allow_insecure_tls();

        let poster_url = match jf_primary_image_url(base_url, &item) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    &token_hash,
                    "poster.jpg",
                    insecure_tls,
                )
                .await
            }
            None => None,
        };
        let backdrop_url = match jf_backdrop_image_url(base_url, &item) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    &token_hash,
                    "backdrop.jpg",
                    insecure_tls,
                )
                .await
            }
            None => None,
        };
        let clearlogo_url = match jf_clearlogo_image_url(base_url, &item) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    &token_hash,
                    "clearlogo.png",
                    insecure_tls,
                )
                .await
            }
            None => None,
        };

        let mut cast_and_crew = Vec::with_capacity(item.people.len());
        for p in &item.people {
            if p.name.trim().is_empty() {
                continue;
            }
            let image_url = match (
                p.id.as_deref().filter(|s| !s.trim().is_empty()),
                p.primary_image_tag
                    .as_deref()
                    .filter(|s| !s.trim().is_empty()),
            ) {
                (Some(pid), Some(tag)) => {
                    let url = format!(
                        "{base_url}/Items/{}/Images/Primary?tag={}&maxWidth=300",
                        encode_segment(pid),
                        encode_segment(tag)
                    );
                    self.proxy_image_url(
                        source_id,
                        url,
                        headers.clone(),
                        &token_hash,
                        "person.jpg",
                        insecure_tls,
                    )
                    .await
                }
                _ => None,
            };
            cast_and_crew.push(DirectPerson {
                name: p.name.clone(),
                role: p.role.clone().filter(|r| !r.trim().is_empty()),
                kind: jf_normalize_person_kind(p.person_type.as_deref()),
                image_url,
            });
        }

        let runtime_ms = item.run_time_ticks.unwrap_or(0) / 10_000;
        let chapters = jf_chapters_to_direct(&item.chapters, runtime_ms);

        let segments = if matches!(kind.as_str(), "movie" | "episode") {
            media_server::jellyfin_fetch_media_segments_with_tls(
                config.kind,
                base_url,
                token,
                remote_id,
                config.allow_insecure_tls(),
            )
            .await
            .unwrap_or_default()
            .into_iter()
            .map(|s| DirectIntroSegment {
                kind: s.kind.as_str().to_string(),
                start_ms: s.start_ms,
                end_ms: s.end_ms,
                source: s.source,
            })
            .collect()
        } else {
            Vec::new()
        };

        let seasons = if kind == "series" {
            self.jf_fetch_series_seasons(
                source_id,
                &client,
                base_url,
                token,
                &token_hash,
                &user_id,
                remote_id,
                insecure_tls,
            )
            .await
            .unwrap_or_default()
        } else {
            Vec::new()
        };

        let user_data = item.user_data.as_ref();
        Ok(DirectItemDetail {
            source_id,
            remote_id: item.id,
            kind,
            title: item.name,
            original_title: item.original_title,
            year: item.production_year,
            overview: item.overview,
            rating: item.community_rating,
            genres: item.genres,
            runtime_ms,
            position_ms: user_data
                .and_then(|u| u.playback_position_ticks)
                .unwrap_or(0)
                / 10_000,
            is_watched: user_data.and_then(|u| u.played).unwrap_or(false),
            is_favorite: user_data.and_then(|u| u.is_favorite).unwrap_or(false),
            series_id: item.series_id,
            series_name: item.series_name,
            season_no: item.parent_index_number,
            episode_no: item.index_number,
            container,
            file_size,
            resolution_badge,
            hdr_badge,
            video_codec,
            poster_url,
            backdrop_url,
            clearlogo_url,
            streams,
            cast_and_crew,
            seasons,
            chapters,
            segments,
        })
    }

    #[allow(clippy::too_many_arguments)]
    async fn jf_fetch_series_seasons(
        &self,
        source_id: SourceId,
        client: &reqwest::Client,
        base_url: &str,
        token: &str,
        token_hash: &str,
        user_id: &str,
        series_id: &str,
        allow_insecure_tls: bool,
    ) -> Result<Vec<DirectSeason>> {
        let enc_series = encode_segment(series_id);
        let seasons_path = format!("/Shows/{enc_series}/Seasons");
        let episodes_path = format!("/Shows/{enc_series}/Episodes");
        let season_query = vec![
            ("UserId", user_id.to_string()),
            (
                "Fields",
                "Overview,ImageTags,UserData,ChildCount".to_string(),
            ),
        ];
        let ep_query = vec![
            ("UserId", user_id.to_string()),
            ("Fields", JELLYFIN_LIST_FIELDS.to_string()),
        ];

        let (seasons_res, episodes_res) = tokio::join!(
            jf_get_text(
                client,
                base_url,
                token,
                &seasons_path,
                &season_query,
                "jellyfin seasons"
            ),
            jf_get_text(
                client,
                base_url,
                token,
                &episodes_path,
                &ep_query,
                "jellyfin episodes"
            ),
        );

        let raw_seasons = match seasons_res {
            Ok(body) => parse_jf_items_flexible(&body, "jellyfin seasons")?.0,
            Err(_) => Vec::new(),
        };
        let raw_episodes = match episodes_res {
            Ok(body) => parse_jf_items_flexible(&body, "jellyfin episodes")?.0,
            Err(_) => Vec::new(),
        };

        let headers = jf_headers(token);
        let mut season_map: BTreeMap<u32, DirectSeason> = BTreeMap::new();
        for s in &raw_seasons {
            let s_no = s.index_number.unwrap_or(1);
            let poster_url = match jf_primary_image_url(base_url, s) {
                Some(url) => {
                    self.proxy_image_url(
                        source_id,
                        url,
                        headers.clone(),
                        token_hash,
                        "season.jpg",
                        allow_insecure_tls,
                    )
                    .await
                }
                None => None,
            };
            season_map.insert(
                s_no,
                DirectSeason {
                    remote_id: s.id.clone(),
                    title: if s.name.trim().is_empty() {
                        format!("Season {s_no}")
                    } else {
                        s.name.clone()
                    },
                    season_no: s_no,
                    episode_count: s.recursive_item_count.or(s.child_count),
                    poster_url,
                    episodes: Vec::new(),
                },
            );
        }

        for ep in &raw_episodes {
            let direct_ep = self
                .jf_item_to_direct(
                    source_id,
                    base_url,
                    token,
                    token_hash,
                    allow_insecure_tls,
                    ep,
                )
                .await;
            let s_no = direct_ep.season_no.unwrap_or(1);
            let entry = season_map.entry(s_no).or_insert_with(|| DirectSeason {
                remote_id: format!("{series_id}:s{s_no}"),
                title: format!("Season {s_no}"),
                season_no: s_no,
                episode_count: None,
                poster_url: None,
                episodes: Vec::new(),
            });
            entry.episodes.push(direct_ep);
        }

        let mut seasons: Vec<DirectSeason> = season_map.into_values().collect();
        for season in &mut seasons {
            season
                .episodes
                .sort_by_key(|ep| ep.episode_no.unwrap_or(u32::MAX));
            if season.episode_count.is_none() && !season.episodes.is_empty() {
                season.episode_count = u32::try_from(season.episodes.len()).ok();
            }
        }
        Ok(seasons)
    }

    async fn jf_resolve_playback(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
    ) -> Result<DirectPlaybackSession> {
        let insecure_tls = config.allow_insecure_tls();
        let client = http_client_with_tls(insecure_tls)?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let path = format!(
            "/Users/{}/Items/{}",
            encode_segment(&user_id),
            encode_segment(remote_id)
        );
        let body = jf_get_text(
            &client,
            base_url,
            token,
            &path,
            &[("Fields", JELLYFIN_DETAIL_FIELDS.to_string())],
            "jellyfin playback item",
        )
        .await?;
        let item: JfDirectItem = serde_json::from_str(&body)
            .map_err(|e| FiraError::internal(format!("jellyfin playback item invalid: {e}")))?;

        let (container, file_size, res_badge, hdr_badge, video_codec, streams) =
            extract_jf_video_specs(&item);
        let runtime_ms = item.run_time_ticks.unwrap_or(0) / 10_000;
        let resume_position_ms = item
            .user_data
            .as_ref()
            .and_then(|u| u.playback_position_ticks)
            .unwrap_or(0)
            / 10_000;
        let subtitle = if jf_normalize_kind(&item.item_type) == "episode" {
            format_episode_subtitle(
                item.series_name.as_deref(),
                item.parent_index_number,
                item.index_number,
            )
        } else {
            None
        };

        let direct_play = self
            .library
            .get_setting("playback.direct_play".to_string())
            .await
            .ok()
            .flatten()
            .map(|v| {
                let t = v.trim();
                !(t.eq_ignore_ascii_case("false") || t == "0")
            })
            .unwrap_or(true);
        let max_bitrate_bps = self
            .library
            .get_setting("playback.max_bitrate_bps".to_string())
            .await
            .ok()
            .flatten()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .filter(|&b| b > 0);

        let device_id = self.library.local_device_id().await.unwrap_or_default();
        let negotiated = media_server::jellyfin_negotiate_playback_stream_with_device_and_tls(
            config.kind,
            base_url,
            token,
            &device_id,
            remote_id,
            max_bitrate_bps,
            None,
            direct_play,
            insecure_tls,
        )
        .await;

        let (
            uri,
            eff_container,
            delivery_mode,
            size_bytes,
            play_session_id,
            media_source_id,
            negotiated_bitrate_bps,
        ) = match negotiated {
            Ok(neg) => {
                let is_hls = neg.mode == media_server::StreamDeliveryMode::HlsTranscode;
                let eff_c = if neg.container.trim().is_empty() {
                    if is_hls {
                        "m3u8".to_string()
                    } else if container.trim().is_empty() {
                        "mkv".to_string()
                    } else {
                        container.clone()
                    }
                } else {
                    neg.container.clone()
                };
                let stream_url = if is_hls {
                    self.proxy
                        .register_upstream_hls_with_tls(neg.url, neg.headers, insecure_tls)
                        .await?
                } else {
                    let cache_key = (file_size > 0).then(|| {
                        format!(
                            "srv:s{}:{remote_id}:{}:{file_size}",
                            source_id.0,
                            neg.media_source_id.as_deref().unwrap_or("")
                        )
                    });
                    self.proxy
                        .register_upstream_video_with_tls_cached(
                            neg.url,
                            neg.headers,
                            (file_size > 0).then_some(file_size),
                            Some(format!("video.{eff_c}")),
                            insecure_tls,
                            cache_key,
                        )
                        .await?
                };
                (
                    stream_url,
                    eff_c,
                    if is_hls {
                        "hls_transcode".to_string()
                    } else {
                        "direct_play".to_string()
                    },
                    if is_hls { 0 } else { file_size },
                    neg.play_session_id,
                    neg.media_source_id,
                    neg.bitrate_bps,
                )
            }
            Err(_) => {
                let (u, h) =
                    media_server::jellyfin_stream_source(config.kind, base_url, token, remote_id)?;
                let eff_c = if container.trim().is_empty() {
                    "mkv".to_string()
                } else {
                    container.clone()
                };
                let cache_key = (file_size > 0)
                    .then(|| format!("srv:s{}:{remote_id}::{file_size}", source_id.0));
                let stream_url = self
                    .proxy
                    .register_upstream_video_with_tls_cached(
                        u,
                        h,
                        (file_size > 0).then_some(file_size),
                        Some(format!("video.{eff_c}")),
                        insecure_tls,
                        cache_key,
                    )
                    .await?;
                (
                    stream_url,
                    eff_c,
                    "direct_play".to_string(),
                    file_size,
                    None,
                    None,
                    None,
                )
            }
        };

        let estimated_source_bitrate = if file_size > 0 && runtime_ms > 0 {
            Some(file_size.saturating_mul(8).saturating_mul(1000) / runtime_ms)
        } else {
            None
        };
        let source_bitrate_bps = if delivery_mode == "direct_play" {
            negotiated_bitrate_bps.or(estimated_source_bitrate)
        } else {
            estimated_source_bitrate
        };
        let actual_bitrate_bps = negotiated_bitrate_bps.or(source_bitrate_bps);
        let version_label = {
            let mut parts: Vec<String> = Vec::new();
            if let Some(ref res) = res_badge {
                if !res.trim().is_empty() {
                    parts.push(res.trim().to_string());
                }
            }
            if let Some(ref hdr) = hdr_badge {
                if !hdr.trim().is_empty() {
                    parts.push(hdr.trim().to_string());
                }
            }
            if let Some(ref codec) = video_codec {
                if !codec.trim().is_empty() {
                    parts.push(codec.trim().to_ascii_uppercase());
                }
            }
            if !container.trim().is_empty() {
                parts.push(container.trim().to_ascii_uppercase());
            } else if !eff_container.trim().is_empty() {
                parts.push(eff_container.trim().to_ascii_uppercase());
            }
            if !parts.is_empty() {
                Some(parts.join(" · "))
            } else {
                Some(item.name.clone())
            }
        };
        self.record_playback_stream(
            crate::PlaybackStreamInfo {
                uri: uri.clone(),
                transcodable: true,
                delivery_mode: delivery_mode.clone(),
                source_kind: config.kind.as_str().to_string(),
                container: eff_container.clone(),
                version_label: version_label.clone(),
                source_bitrate_bps,
                requested_bitrate_bps: max_bitrate_bps,
                actual_bitrate_bps,
                requested_max_height: None,
                play_session_id: play_session_id.clone(),
                media_source_id: media_source_id.clone(),
                is_legacy_uri_inferred: false,
                delivery_context: None,
            },
            Some(crate::TranscodeOrigin {
                source_id,
                remote_id: remote_id.to_string(),
                file_size,
                original_container: container.clone(),
                version_label,
                source_bitrate_bps,
            }),
        );
        if delivery_mode == "hls_transcode" || play_session_id.is_some() {
            let kind = config.kind;
            let bg_base = base_url.to_string();
            let bg_token = token.to_string();
            let bg_dev = device_id.clone();
            let bg_remote = remote_id.to_string();
            let bg_msid = media_source_id.clone();
            let bg_psid = play_session_id.clone();
            let is_transcode = delivery_mode == "hls_transcode";
            tokio::spawn(async move {
                let _ = media_server::jellyfin_report_playing_start_with_tls(
                    kind,
                    &bg_base,
                    &bg_token,
                    &bg_dev,
                    &bg_remote,
                    bg_msid.as_deref(),
                    bg_psid.as_deref(),
                    resume_position_ms,
                    is_transcode,
                    insecure_tls,
                )
                .await;
            });
        }

        let mut external_subtitles = Vec::new();
        for s in streams.iter().filter(|s| s.is_external) {
            if let Some(ref delivery) = s.external_path {
                if let Ok((surl, sh)) =
                    media_server::jellyfin_subtitle_source(config.kind, base_url, token, delivery)
                {
                    if let Ok(sub_url) = self
                        .proxy
                        .register_upstream_subtitle_with_tls(
                            surl,
                            sh,
                            Some(format!("subtitle.{}", s.codec)),
                            insecure_tls,
                        )
                        .await
                    {
                        external_subtitles.push(ExternalSubtitleTarget {
                            title: s.title.clone().unwrap_or_else(|| delivery.clone()),
                            language: s.language.clone(),
                            format: s.codec.clone(),
                            uri: sub_url,
                        });
                    }
                }
            }
        }

        let chapters = jf_chapters_to_direct(&item.chapters, runtime_ms);
        let segments = media_server::jellyfin_fetch_media_segments_with_tls(
            config.kind,
            base_url,
            token,
            remote_id,
            insecure_tls,
        )
        .await
        .unwrap_or_default()
        .into_iter()
        .map(|s| DirectIntroSegment {
            kind: s.kind.as_str().to_string(),
            start_ms: s.start_ms,
            end_ms: s.end_ms,
            source: s.source,
        })
        .collect();

        Ok(DirectPlaybackSession {
            source_id,
            remote_id: remote_id.to_string(),
            item_uid: format!(
                "direct:{}:{}:{}",
                config.kind.as_str(),
                source_id.0,
                remote_id
            ),
            title: item.name,
            subtitle,
            uri,
            via_proxy: true,
            container: eff_container,
            size_bytes,
            resume_position_ms,
            duration_ms: runtime_ms,
            delivery_mode,
            play_session_id,
            media_source_id,
            external_subtitles,
            chapters,
            segments,
        })
    }

    async fn jf_set_watched(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
        watched: bool,
    ) -> Result<()> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let url = format!(
            "{base_url}/Users/{}/PlayedItems/{}",
            encode_segment(&user_id),
            encode_segment(remote_id)
        );
        let req = if watched {
            client.post(&url)
        } else {
            client.delete(&url)
        };
        let resp = req
            .header("X-Emby-Token", token)
            .timeout(Duration::from_secs(8))
            .send()
            .await
            .map_err(|e| network_err("jellyfin set watched", e))?;
        if !resp.status().is_success() {
            return Err(status_err("jellyfin set watched", resp.status()));
        }
        Ok(())
    }

    async fn jf_set_favorite(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
        favorite: bool,
    ) -> Result<()> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let user_id = self
            .jf_resolve_user_id(source_id, config, &client, base_url, token)
            .await?;
        let url = format!(
            "{base_url}/Users/{}/FavoriteItems/{}",
            encode_segment(&user_id),
            encode_segment(remote_id)
        );
        let req = if favorite {
            client.post(&url)
        } else {
            client.delete(&url)
        };
        let resp = req
            .header("X-Emby-Token", token)
            .timeout(Duration::from_secs(8))
            .send()
            .await
            .map_err(|e| network_err("jellyfin set favorite", e))?;
        if !resp.status().is_success() {
            return Err(status_err("jellyfin set favorite", resp.status()));
        }
        Ok(())
    }
}

fn jf_chapters_to_direct(chapters: &[JfChapter], runtime_ms: u64) -> Vec<DirectChapter> {
    let mut out: Vec<DirectChapter> = chapters
        .iter()
        .enumerate()
        .filter_map(|(idx, ch)| {
            let start_ms = ch.start_position_ticks? / 10_000;
            let title = ch
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .unwrap_or_else(|| format!("Chapter {}", idx + 1));
            Some(DirectChapter {
                title,
                start_ms,
                end_ms: None,
            })
        })
        .collect();
    out.sort_by_key(|c| c.start_ms);
    for i in 0..out.len() {
        let next_start = out
            .get(i + 1)
            .map(|n| n.start_ms)
            .or_else(|| (runtime_ms > out[i].start_ms).then_some(runtime_ms));
        out[i].end_ms = next_start;
    }
    out
}

#[allow(clippy::too_many_arguments)]
async fn jf_report_live_progress(
    base_url: &str,
    token: &str,
    remote_id: &str,
    position_ms: u64,
    duration_ms: u64,
    is_paused: bool,
    is_stopped: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = http_client_with_tls(allow_insecure_tls)?;
    let ticks = position_ms.saturating_mul(10_000);
    let is_watched = duration_ms > 0 && (position_ms as f64 / duration_ms as f64) >= 0.90;
    let (url, body) = if is_stopped {
        (
            format!("{base_url}/Sessions/Playing/Stopped"),
            serde_json::json!({
                "ItemId": remote_id,
                "PositionTicks": ticks,
                "Failed": false,
                "IsPlayed": is_watched,
            }),
        )
    } else {
        (
            format!("{base_url}/Sessions/Playing/Progress"),
            serde_json::json!({
                "ItemId": remote_id,
                "PositionTicks": ticks,
                "IsPaused": is_paused,
            }),
        )
    };
    let resp = client
        .post(&url)
        .header("X-Emby-Token", token)
        .timeout(Duration::from_secs(6))
        .json(&body)
        .send()
        .await
        .map_err(|e| network_err("jellyfin report progress", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin report progress", resp.status()));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Plex Direct Mode 实现
// ---------------------------------------------------------------------------

fn plex_headers(token: &str) -> Vec<(String, String)> {
    vec![
        ("X-Plex-Token".to_string(), token.to_string()),
        ("X-Plex-Product".to_string(), PLEX_PRODUCT.to_string()),
        (
            "X-Plex-Version".to_string(),
            env!("CARGO_PKG_VERSION").to_string(),
        ),
        (
            "X-Plex-Client-Identifier".to_string(),
            "fira-player-direct".to_string(),
        ),
    ]
}

async fn plex_get_container(
    client: &reqwest::Client,
    base_url: &str,
    token: &str,
    path: &str,
    query: &[(&str, String)],
    what: &str,
) -> Result<XmlElement> {
    let mut url = reqwest::Url::parse(&format!("{base_url}{path}"))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    if !query.is_empty() {
        let mut pairs = url.query_pairs_mut();
        for (k, v) in query {
            pairs.append_pair(k, v);
        }
    }
    let mut req = client.get(url).header("Accept", "application/xml");
    for (k, v) in plex_headers(token) {
        req = req.header(&k, &v);
    }
    let resp = req.send().await.map_err(|e| network_err(what, e))?;
    if !resp.status().is_success() {
        return Err(status_err(what, resp.status()));
    }
    let body = resp.text().await.map_err(|e| network_err(what, e))?;
    let root = parse_xml(&body)?;
    if !root.local_name().eq_ignore_ascii_case("MediaContainer") {
        return Err(FiraError::internal(format!(
            "{what}: expected MediaContainer, got <{}>",
            root.local_name()
        )));
    }
    Ok(root)
}

fn plex_resolve_url(base_url: &str, raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        return Some(trimmed.to_string());
    }
    reqwest::Url::parse(base_url)
        .ok()?
        .join(trimmed)
        .ok()
        .map(|u| u.to_string())
}

fn plex_rating_key(el: &XmlElement) -> Option<String> {
    if let Some(rk) = el.attr("ratingKey").filter(|v| !v.trim().is_empty()) {
        return Some(rk.trim().to_string());
    }
    let key = el.attr("key")?.trim();
    if let Some(rest) = key.strip_prefix("/library/metadata/") {
        let id = rest.split('/').next().unwrap_or("");
        if !id.is_empty() {
            return Some(id.to_string());
        }
    }
    if let Some(rest) = key.strip_prefix("/playlists/") {
        let id = rest.split('/').next().unwrap_or("");
        if !id.is_empty() {
            return Some(id.to_string());
        }
    }
    if !key.is_empty() && key.chars().all(|c| c.is_ascii_digit()) {
        return Some(key.to_string());
    }
    None
}

fn plex_normalize_section_type(raw: Option<&str>) -> String {
    match raw
        .map(str::trim)
        .unwrap_or_default()
        .to_ascii_lowercase()
        .as_str()
    {
        "movie" | "movies" => "movies".to_string(),
        "show" | "shows" | "tvshows" => "tvshows".to_string(),
        "collection" | "collections" | "boxsets" => "boxsets".to_string(),
        "playlist" | "playlists" => "playlists".to_string(),
        "" => "mixed".to_string(),
        other => other.to_string(),
    }
}

fn plex_normalize_item_kind(el: &XmlElement) -> &'static str {
    let raw = el
        .attr("type")
        .unwrap_or_else(|| el.local_name())
        .trim()
        .to_ascii_lowercase();
    match raw.as_str() {
        "movie" => "movie",
        "show" => "series",
        "season" => "season",
        "episode" => "episode",
        "collection" => "boxset",
        "playlist" => "playlist",
        _ => "other",
    }
}

fn plex_collect_media_elements(root: &XmlElement) -> Vec<&XmlElement> {
    let mut out = Vec::new();
    for child in &root.children {
        let name = child.local_name();
        if name.eq_ignore_ascii_case("Hub") {
            for sub in &child.children {
                let sn = sub.local_name();
                if sn.eq_ignore_ascii_case("Video")
                    || sn.eq_ignore_ascii_case("Directory")
                    || sn.eq_ignore_ascii_case("Playlist")
                {
                    out.push(sub);
                }
            }
        } else if name.eq_ignore_ascii_case("Video")
            || name.eq_ignore_ascii_case("Directory")
            || name.eq_ignore_ascii_case("Playlist")
        {
            out.push(child);
        }
    }
    out
}

fn extract_plex_video_specs(
    el: &XmlElement,
) -> (
    String,
    u64,
    Option<String>,
    Option<String>,
    Option<String>,
    Vec<MediaStreamInfo>,
) {
    let mut container = String::new();
    let mut file_size = 0u64;
    let mut resolution = None;
    let mut hdr = None;
    let mut video_codec = None;
    let mut streams = Vec::new();

    if let Some(media) = el.child("Media") {
        container = media
            .attr("container")
            .unwrap_or_default()
            .to_ascii_lowercase();
        let media_w = media.attr_parse::<u32>("width");
        let media_h = media.attr_parse::<u32>("height");
        if let Some(part) = media.child("Part") {
            file_size = part.attr_parse::<u64>("size").unwrap_or(0);
            for (idx, stream) in part.children_named("Stream").enumerate() {
                let st = stream.attr("streamType").unwrap_or_default();
                let kind = match st {
                    "1" => StreamKind::Video,
                    "2" => StreamKind::Audio,
                    "3" => StreamKind::Subtitle,
                    _ => continue,
                };
                let s_index = stream.attr_parse::<i32>("index").unwrap_or(idx as i32);
                let codec = stream
                    .attr("codec")
                    .unwrap_or("unknown")
                    .to_ascii_lowercase();
                let width = stream.attr_parse::<u32>("width").or(media_w);
                let height = stream.attr_parse::<u32>("height").or(media_h);
                if kind == StreamKind::Video && video_codec.is_none() {
                    video_codec = Some(codec.to_ascii_uppercase());
                    resolution = resolution_badge(width, height).map(str::to_string);
                    hdr = stream
                        .attr("DOVIPresent")
                        .filter(|v| *v == "1" || v.eq_ignore_ascii_case("true"))
                        .map(|_| "DV".to_string())
                        .or_else(|| {
                            stream.attr("colorTrc").and_then(|trc| {
                                match trc.to_ascii_lowercase().as_str() {
                                    "smpte2084" => Some("HDR10".to_string()),
                                    "arib-std-b67" => Some("HLG".to_string()),
                                    _ => None,
                                }
                            })
                        })
                        .or_else(|| {
                            stream
                                .attr("displayTitle")
                                .and_then(hdr_badge_from_range)
                                .map(str::to_string)
                        });
                }
                let external_key = stream
                    .attr("key")
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
                let is_external = kind == StreamKind::Subtitle && external_key.is_some();
                streams.push(MediaStreamInfo {
                    index: s_index,
                    kind,
                    codec,
                    language: stream
                        .attr("language")
                        .or_else(|| stream.attr("languageCode"))
                        .map(str::to_string),
                    title: stream
                        .attr("displayTitle")
                        .or_else(|| stream.attr("extendedDisplayTitle"))
                        .map(str::to_string),
                    width,
                    height,
                    channels: stream.attr_parse::<u16>("channels"),
                    is_default: stream.attr("default").is_some_and(|v| v == "1"),
                    is_forced: stream.attr("forced").is_some_and(|v| v == "1"),
                    is_external,
                    external_path: if is_external { external_key } else { None },
                });
            }
        }
        if resolution.is_none() && (media_w.is_some() || media_h.is_some()) {
            resolution = resolution_badge(media_w, media_h).map(str::to_string);
        }
        if video_codec.is_none() {
            video_codec = media
                .attr("videoCodec")
                .map(|c| c.trim().to_ascii_uppercase())
                .filter(|c| !c.is_empty());
        }
    }

    (container, file_size, resolution, hdr, video_codec, streams)
}

fn plex_extract_chapters(el: &XmlElement) -> Vec<DirectChapter> {
    let mut out = Vec::new();
    for (idx, ch) in el.children_named("Chapter").enumerate() {
        let Some(start_ms) = ch.attr_parse::<u64>("startTimeOffset") else {
            continue;
        };
        let end_ms = ch.attr_parse::<u64>("endTimeOffset");
        let title = ch
            .attr("tag")
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .unwrap_or_else(|| format!("Chapter {}", idx + 1));
        out.push(DirectChapter {
            title,
            start_ms,
            end_ms,
        });
    }
    out.sort_by_key(|c| c.start_ms);
    out
}

fn plex_extract_markers(el: &XmlElement) -> Vec<DirectIntroSegment> {
    let mut out = Vec::new();
    for marker in el.children_named("Marker") {
        let Some(start_ms) = marker.attr_parse::<u64>("startTimeOffset") else {
            continue;
        };
        let Some(end_ms) = marker.attr_parse::<u64>("endTimeOffset") else {
            continue;
        };
        if end_ms <= start_ms {
            continue;
        }
        let kind = match marker
            .attr("type")
            .unwrap_or_default()
            .trim()
            .to_ascii_lowercase()
            .as_str()
        {
            "intro" => "intro",
            "credits" | "outro" => "outro",
            "recap" => "recap",
            "preview" => "preview",
            _ => continue,
        };
        out.push(DirectIntroSegment {
            kind: kind.to_string(),
            start_ms,
            end_ms,
            source: "plex".to_string(),
        });
    }
    out.sort_by_key(|m| m.start_ms);
    out
}

impl FiraCore {
    #[allow(clippy::too_many_arguments)]
    async fn plex_element_to_direct(
        &self,
        source_id: SourceId,
        base_url: &str,
        token: &str,
        token_hash: &str,
        allow_insecure_tls: bool,
        el: &XmlElement,
    ) -> Option<DirectMediaItem> {
        let remote_id = plex_rating_key(el)?;
        let kind = plex_normalize_item_kind(el).to_string();
        let title = el
            .attr("title")
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("Unknown")
            .to_string();
        let original_title = el
            .attr("originalTitle")
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let year = el.attr_parse::<i32>("year");
        let overview = el
            .attr("summary")
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let rating = el
            .attr_parse::<f32>("audienceRating")
            .or_else(|| el.attr_parse::<f32>("rating"));
        let runtime_ms = el.attr_parse::<u64>("duration").unwrap_or(0);
        let position_ms = el.attr_parse::<u64>("viewOffset").unwrap_or(0);
        let is_watched = el.attr_parse::<u32>("viewCount").is_some_and(|c| c > 0);
        let is_favorite = el.attr_parse::<f32>("userRating").is_some_and(|r| r >= 8.0);
        let series_id = el
            .attr("grandparentRatingKey")
            .or_else(|| {
                (kind == "season")
                    .then(|| el.attr("parentRatingKey"))
                    .flatten()
            })
            .map(str::to_string);
        let series_name = el
            .attr("grandparentTitle")
            .or_else(|| (kind == "season").then(|| el.attr("parentTitle")).flatten())
            .map(str::to_string);
        let season_no = if kind == "season" {
            el.attr_parse::<u32>("index")
        } else if kind == "episode" {
            el.attr_parse::<u32>("parentIndex")
        } else {
            None
        };
        let episode_no = if kind == "episode" {
            el.attr_parse::<u32>("index")
        } else {
            None
        };
        let subtitle = if kind == "episode" {
            format_episode_subtitle(series_name.as_deref(), season_no, episode_no)
        } else {
            None
        };
        let child_count = el
            .attr_parse::<u32>("leafCount")
            .or_else(|| el.attr_parse::<u32>("childCount"));

        let (_, _, resolution_badge, hdr_badge, video_codec, _) = extract_plex_video_specs(el);
        let headers = plex_headers(token);

        let poster_raw = el
            .attr("thumb")
            .or_else(|| el.attr("parentThumb"))
            .or_else(|| el.attr("grandparentThumb"));
        let poster_url = match poster_raw.and_then(|p| plex_resolve_url(base_url, p)) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    token_hash,
                    "poster.jpg",
                    allow_insecure_tls,
                )
                .await
            }
            None => None,
        };
        let backdrop_raw = el.attr("art").or_else(|| el.attr("grandparentArt"));
        let backdrop_url = match backdrop_raw.and_then(|p| plex_resolve_url(base_url, p)) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers,
                    token_hash,
                    "backdrop.jpg",
                    allow_insecure_tls,
                )
                .await
            }
            None => None,
        };

        Some(DirectMediaItem {
            source_id,
            remote_id,
            kind,
            title,
            original_title,
            subtitle,
            year,
            overview,
            rating,
            runtime_ms,
            position_ms,
            is_watched,
            is_favorite,
            series_id,
            series_name,
            season_no,
            episode_no,
            child_count,
            resolution_badge,
            hdr_badge,
            video_codec,
            poster_url,
            backdrop_url,
        })
    }

    async fn plex_list_libraries(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
    ) -> Result<Vec<DirectLibraryView>> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let root = plex_get_container(
            &client,
            base_url,
            token,
            "/library/sections",
            &[],
            "plex sections",
        )
        .await?;
        let token_hash = token_fingerprint(token);
        let headers = plex_headers(token);
        let insecure_tls = config.allow_insecure_tls();

        let mut out = Vec::new();
        for dir in root.children_named("Directory") {
            let Some(key) = dir.attr("key").filter(|k| !k.trim().is_empty()) else {
                continue;
            };
            let title = dir.attr("title").unwrap_or("Library").to_string();
            let collection_type = plex_normalize_section_type(dir.attr("type"));
            let item_count = dir
                .attr_parse::<u32>("count")
                .or_else(|| dir.attr_parse::<u32>("leafCount"));
            let raw_img = dir
                .attr("thumb")
                .or_else(|| dir.attr("composite"))
                .or_else(|| dir.attr("art"));
            let image_url = match raw_img.and_then(|p| plex_resolve_url(base_url, p)) {
                Some(url) => {
                    self.proxy_image_url(
                        source_id,
                        url,
                        headers.clone(),
                        &token_hash,
                        "section.jpg",
                        insecure_tls,
                    )
                    .await
                }
                None => None,
            };
            out.push(DirectLibraryView {
                source_id,
                library_id: key.to_string(),
                name: title,
                collection_type,
                item_count,
                image_url,
            });
        }
        Ok(out)
    }

    async fn plex_get_home_sections(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        limit: u32,
    ) -> Result<DirectHomeSections> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let lim_str = limit.to_string();
        let page_query = vec![
            ("X-Plex-Container-Start", "0".to_string()),
            ("X-Plex-Container-Size", lim_str),
        ];

        let (cw_res, next_res, recent_res) = tokio::join!(
            plex_get_container(
                &client,
                base_url,
                token,
                "/hubs/continueWatching",
                &page_query,
                "plex continue watching"
            ),
            plex_get_container(
                &client,
                base_url,
                token,
                "/hubs/home/onDeck",
                &page_query,
                "plex next up"
            ),
            plex_get_container(
                &client,
                base_url,
                token,
                "/library/recentlyAdded",
                &page_query,
                "plex recently added"
            ),
        );

        let token_hash = token_fingerprint(token);
        let insecure_tls = config.allow_insecure_tls();
        let mut fallback_on_deck: Option<Vec<DirectMediaItem>> = None;

        let continue_watching = match cw_res {
            Ok(root) => {
                let mut list = Vec::new();
                for el in plex_collect_media_elements(&root) {
                    if let Some(it) = self
                        .plex_element_to_direct(
                            source_id,
                            base_url,
                            token,
                            &token_hash,
                            insecure_tls,
                            el,
                        )
                        .await
                    {
                        list.push(it);
                    }
                }
                if !list.is_empty() {
                    list
                } else {
                    let deck = self
                        .plex_fetch_on_deck(
                            source_id,
                            &client,
                            base_url,
                            token,
                            &token_hash,
                            insecure_tls,
                            &page_query,
                        )
                        .await?;
                    fallback_on_deck = Some(deck.clone());
                    deck
                }
            }
            Err(err) if err.code == ErrorCode::NotFound => {
                let deck = self
                    .plex_fetch_on_deck(
                        source_id,
                        &client,
                        base_url,
                        token,
                        &token_hash,
                        insecure_tls,
                        &page_query,
                    )
                    .await?;
                fallback_on_deck = Some(deck.clone());
                deck
            }
            Err(err) => return Err(err),
        };

        let next_up = match next_res {
            Ok(root) => {
                let mut list = Vec::new();
                for el in plex_collect_media_elements(&root) {
                    if let Some(it) = self
                        .plex_element_to_direct(
                            source_id,
                            base_url,
                            token,
                            &token_hash,
                            insecure_tls,
                            el,
                        )
                        .await
                    {
                        list.push(it);
                    }
                }
                list
            }
            Err(err) if err.code == ErrorCode::NotFound => {
                if let Some(deck) = fallback_on_deck {
                    deck.into_iter()
                        .filter(|it| it.kind == "episode" && it.position_ms == 0)
                        .collect()
                } else {
                    Vec::new()
                }
            }
            Err(err) => return Err(err),
        };

        let recently_added = match recent_res {
            Ok(root) => {
                let mut list = Vec::new();
                for el in plex_collect_media_elements(&root) {
                    if let Some(it) = self
                        .plex_element_to_direct(
                            source_id,
                            base_url,
                            token,
                            &token_hash,
                            insecure_tls,
                            el,
                        )
                        .await
                    {
                        list.push(it);
                    }
                }
                list
            }
            Err(err) if err.code == ErrorCode::NotFound => Vec::new(),
            Err(err) => return Err(err),
        };

        Ok(DirectHomeSections {
            continue_watching,
            next_up,
            recently_added,
        })
    }

    #[allow(clippy::too_many_arguments)]
    async fn plex_fetch_on_deck(
        &self,
        source_id: SourceId,
        client: &reqwest::Client,
        base_url: &str,
        token: &str,
        token_hash: &str,
        allow_insecure_tls: bool,
        page_query: &[(&str, String)],
    ) -> Result<Vec<DirectMediaItem>> {
        match plex_get_container(
            client,
            base_url,
            token,
            "/library/onDeck",
            page_query,
            "plex on deck",
        )
        .await
        {
            Ok(root) => {
                let mut list = Vec::new();
                for el in plex_collect_media_elements(&root) {
                    if let Some(it) = self
                        .plex_element_to_direct(
                            source_id,
                            base_url,
                            token,
                            token_hash,
                            allow_insecure_tls,
                            el,
                        )
                        .await
                    {
                        list.push(it);
                    }
                }
                Ok(list)
            }
            Err(err) if err.code == ErrorCode::NotFound => Ok(Vec::new()),
            Err(err) => Err(err),
        }
    }

    async fn plex_browse_items(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        query: &DirectBrowseQuery,
    ) -> Result<DirectBrowsePage> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let limit = query
            .limit
            .unwrap_or(DEFAULT_BROWSE_LIMIT)
            .clamp(1, MAX_BROWSE_LIMIT);
        let offset = query.offset.unwrap_or(0);
        let search = query
            .search_term
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let parent = query
            .parent_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let library = query
            .library_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let filter_mode = query
            .filter
            .as_deref()
            .map(str::trim)
            .unwrap_or("all")
            .to_ascii_lowercase();

        let plex_sort = match query
            .sort_by
            .as_deref()
            .map(str::trim)
            .unwrap_or("added_desc")
            .to_ascii_lowercase()
            .as_str()
        {
            "title_asc" => "titleSort:asc",
            "title_desc" => "titleSort:desc",
            "year_desc" => "year:desc",
            "rating_desc" => "rating:desc",
            _ => "addedAt:desc",
        };

        let mut params = vec![
            ("X-Plex-Container-Start", offset.to_string()),
            ("X-Plex-Container-Size", limit.to_string()),
        ];

        let mut used_hubs_search = false;
        let root = if let Some(term) = search {
            if let Some(sec) = library {
                let path = format!("/library/sections/{}/all", encode_segment(sec));
                params.push(("title", term.to_string()));
                params.push(("sort", plex_sort.to_string()));
                if filter_mode == "unwatched" {
                    params.push(("unwatched", "1".to_string()));
                }
                plex_get_container(&client, base_url, token, &path, &params, "plex search").await?
            } else {
                let hub_params = vec![
                    ("query", term.to_string()),
                    ("limit", offset.saturating_add(limit).to_string()),
                ];
                match plex_get_container(
                    &client,
                    base_url,
                    token,
                    "/hubs/search",
                    &hub_params,
                    "plex hubs search",
                )
                .await
                {
                    Ok(r) => {
                        used_hubs_search = true;
                        r
                    }
                    Err(err) if err.code == ErrorCode::NotFound => {
                        params.push(("title", term.to_string()));
                        plex_get_container(
                            &client,
                            base_url,
                            token,
                            "/library/all",
                            &params,
                            "plex library search",
                        )
                        .await?
                    }
                    Err(err) => return Err(err),
                }
            }
        } else if let Some(pid) = parent {
            let children_path = format!("/library/metadata/{}/children", encode_segment(pid));
            match plex_get_container(
                &client,
                base_url,
                token,
                &children_path,
                &params,
                "plex children",
            )
            .await
            {
                Ok(r) => r,
                Err(err) if err.code == ErrorCode::NotFound => {
                    let pl_path = format!("/playlists/{}/items", encode_segment(pid));
                    plex_get_container(
                        &client,
                        base_url,
                        token,
                        &pl_path,
                        &params,
                        "plex playlist items",
                    )
                    .await?
                }
                Err(err) => return Err(err),
            }
        } else if let Some(sec) = library {
            let path = format!("/library/sections/{}/all", encode_segment(sec));
            params.push(("sort", plex_sort.to_string()));
            if filter_mode == "unwatched" {
                params.push(("unwatched", "1".to_string()));
            }
            plex_get_container(&client, base_url, token, &path, &params, "plex browse").await?
        } else {
            params.push(("sort", plex_sort.to_string()));
            if filter_mode == "unwatched" {
                params.push(("unwatched", "1".to_string()));
            }
            plex_get_container(
                &client,
                base_url,
                token,
                "/library/all",
                &params,
                "plex browse all",
            )
            .await?
        };

        let token_hash = token_fingerprint(token);
        let insecure_tls = config.allow_insecure_tls();
        let mut items = Vec::new();
        for el in plex_collect_media_elements(&root) {
            if let Some(it) = self
                .plex_element_to_direct(source_id, base_url, token, &token_hash, insecure_tls, el)
                .await
            {
                if filter_mode == "unwatched" && it.is_watched {
                    continue;
                }
                if filter_mode == "favorites" && !it.is_favorite {
                    continue;
                }
                items.push(it);
            }
        }

        let (paged_items, total_count) = if used_hubs_search || filter_mode == "favorites" {
            let total = u32::try_from(items.len()).unwrap_or(u32::MAX);
            let start = usize::try_from(offset).unwrap_or(usize::MAX);
            let take = usize::try_from(limit).unwrap_or(DEFAULT_BROWSE_LIMIT as usize);
            let slice = if start < items.len() {
                items.into_iter().skip(start).take(take).collect()
            } else {
                Vec::new()
            };
            (slice, total)
        } else {
            let count_u32 = u32::try_from(items.len()).unwrap_or(u32::MAX);
            let total = root
                .attr_parse::<u32>("totalSize")
                .or_else(|| root.attr_parse::<u32>("size"))
                .unwrap_or(offset.saturating_add(count_u32));
            (items, total)
        };

        let page_len = u32::try_from(paged_items.len()).unwrap_or(u32::MAX);
        let has_more = offset.saturating_add(page_len) < total_count;

        Ok(DirectBrowsePage {
            items: paged_items,
            total_count,
            offset,
            limit,
            has_more,
        })
    }

    async fn plex_get_item_detail(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
    ) -> Result<DirectItemDetail> {
        let client = http_client_with_tls(config.allow_insecure_tls())?;
        let path = format!("/library/metadata/{}", encode_segment(remote_id));
        let query = vec![
            ("includeChapters", "1".to_string()),
            ("includeMarkers", "1".to_string()),
        ];
        let root =
            plex_get_container(&client, base_url, token, &path, &query, "plex detail").await?;
        let el = plex_collect_media_elements(&root)
            .into_iter()
            .next()
            .ok_or_else(|| FiraError::not_found("plex item not found"))?;

        let token_hash = token_fingerprint(token);
        let headers = plex_headers(token);
        let insecure_tls = config.allow_insecure_tls();
        let base_item = self
            .plex_element_to_direct(source_id, base_url, token, &token_hash, insecure_tls, el)
            .await
            .ok_or_else(|| FiraError::not_found("plex item missing ratingKey"))?;
        let (container, file_size, resolution_badge, hdr_badge, video_codec, streams) =
            extract_plex_video_specs(el);

        let genres: Vec<String> = el
            .children_named("Genre")
            .filter_map(|g| g.attr("tag").map(str::trim).filter(|s| !s.is_empty()))
            .map(str::to_string)
            .collect();

        let clearlogo_raw = el
            .children_named("Image")
            .find(|img| {
                img.attr("type")
                    .is_some_and(|t| t.eq_ignore_ascii_case("clearLogo"))
            })
            .and_then(|img| img.attr("url"));
        let clearlogo_url = match clearlogo_raw.and_then(|p| plex_resolve_url(base_url, p)) {
            Some(url) => {
                self.proxy_image_url(
                    source_id,
                    url,
                    headers.clone(),
                    &token_hash,
                    "clearlogo.png",
                    insecure_tls,
                )
                .await
            }
            None => None,
        };

        let mut cast_and_crew = Vec::new();
        for (tag_name, kind_label) in [
            ("Director", "director"),
            ("Writer", "writer"),
            ("Producer", "producer"),
            ("Role", "actor"),
        ] {
            for person_el in el.children_named(tag_name) {
                let Some(name) = person_el
                    .attr("tag")
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                else {
                    continue;
                };
                let image_url = match person_el
                    .attr("thumb")
                    .and_then(|p| plex_resolve_url(base_url, p))
                {
                    Some(url) => {
                        self.proxy_image_url(
                            source_id,
                            url,
                            headers.clone(),
                            &token_hash,
                            "person.jpg",
                            insecure_tls,
                        )
                        .await
                    }
                    None => None,
                };
                cast_and_crew.push(DirectPerson {
                    name: name.to_string(),
                    role: person_el
                        .attr("role")
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string),
                    kind: kind_label.to_string(),
                    image_url,
                });
            }
        }

        let chapters = plex_extract_chapters(el);
        let segments = plex_extract_markers(el);

        let seasons = if base_item.kind == "series" {
            self.plex_fetch_series_seasons(
                source_id,
                &client,
                base_url,
                token,
                &token_hash,
                remote_id,
                insecure_tls,
            )
            .await
            .unwrap_or_default()
        } else {
            Vec::new()
        };

        Ok(DirectItemDetail {
            source_id,
            remote_id: base_item.remote_id,
            kind: base_item.kind,
            title: base_item.title,
            original_title: base_item.original_title,
            year: base_item.year,
            overview: base_item.overview,
            rating: base_item.rating,
            genres,
            runtime_ms: base_item.runtime_ms,
            position_ms: base_item.position_ms,
            is_watched: base_item.is_watched,
            is_favorite: base_item.is_favorite,
            series_id: base_item.series_id,
            series_name: base_item.series_name,
            season_no: base_item.season_no,
            episode_no: base_item.episode_no,
            container,
            file_size,
            resolution_badge,
            hdr_badge,
            video_codec,
            poster_url: base_item.poster_url,
            backdrop_url: base_item.backdrop_url,
            clearlogo_url,
            streams,
            cast_and_crew,
            seasons,
            chapters,
            segments,
        })
    }

    #[allow(clippy::too_many_arguments)]
    async fn plex_fetch_series_seasons(
        &self,
        source_id: SourceId,
        client: &reqwest::Client,
        base_url: &str,
        token: &str,
        token_hash: &str,
        series_id: &str,
        allow_insecure_tls: bool,
    ) -> Result<Vec<DirectSeason>> {
        let enc_id = encode_segment(series_id);
        let seasons_path = format!("/library/metadata/{enc_id}/children");
        let leaves_path = format!("/library/metadata/{enc_id}/allLeaves");

        let (seasons_res, leaves_res) = tokio::join!(
            plex_get_container(client, base_url, token, &seasons_path, &[], "plex seasons"),
            plex_get_container(client, base_url, token, &leaves_path, &[], "plex episodes"),
        );

        let headers = plex_headers(token);
        let mut season_map: BTreeMap<u32, DirectSeason> = BTreeMap::new();
        if let Ok(root) = seasons_res {
            for dir in root.children_named("Directory") {
                if !dir
                    .attr("type")
                    .is_none_or(|t| t.eq_ignore_ascii_case("season"))
                {
                    continue;
                }
                let Some(rk) = plex_rating_key(dir) else {
                    continue;
                };
                let s_no = dir.attr_parse::<u32>("index").unwrap_or(1);
                let title = dir
                    .attr("title")
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
                    .unwrap_or_else(|| format!("Season {s_no}"));
                let poster_url = match dir
                    .attr("thumb")
                    .and_then(|p| plex_resolve_url(base_url, p))
                {
                    Some(url) => {
                        self.proxy_image_url(
                            source_id,
                            url,
                            headers.clone(),
                            token_hash,
                            "season.jpg",
                            allow_insecure_tls,
                        )
                        .await
                    }
                    None => None,
                };
                season_map.insert(
                    s_no,
                    DirectSeason {
                        remote_id: rk,
                        title,
                        season_no: s_no,
                        episode_count: dir.attr_parse::<u32>("leafCount"),
                        poster_url,
                        episodes: Vec::new(),
                    },
                );
            }
        }

        if let Ok(root) = leaves_res {
            for ep_el in root.children_named("Video") {
                if let Some(ep) = self
                    .plex_element_to_direct(
                        source_id,
                        base_url,
                        token,
                        token_hash,
                        allow_insecure_tls,
                        ep_el,
                    )
                    .await
                {
                    let s_no = ep.season_no.unwrap_or(1);
                    let entry = season_map.entry(s_no).or_insert_with(|| DirectSeason {
                        remote_id: format!("{series_id}:s{s_no}"),
                        title: format!("Season {s_no}"),
                        season_no: s_no,
                        episode_count: None,
                        poster_url: None,
                        episodes: Vec::new(),
                    });
                    entry.episodes.push(ep);
                }
            }
        }

        let mut seasons: Vec<DirectSeason> = season_map.into_values().collect();
        for season in &mut seasons {
            season
                .episodes
                .sort_by_key(|ep| ep.episode_no.unwrap_or(u32::MAX));
            if season.episode_count.is_none() && !season.episodes.is_empty() {
                season.episode_count = u32::try_from(season.episodes.len()).ok();
            }
        }
        Ok(seasons)
    }

    async fn plex_resolve_playback(
        &self,
        source_id: SourceId,
        config: &SourceConfig,
        base_url: &str,
        token: &str,
        remote_id: &str,
    ) -> Result<DirectPlaybackSession> {
        let insecure_tls = config.allow_insecure_tls();
        let client = http_client_with_tls(insecure_tls)?;
        let path = format!("/library/metadata/{}", encode_segment(remote_id));
        let query = vec![
            ("includeChapters", "1".to_string()),
            ("includeMarkers", "1".to_string()),
        ];
        let root = plex_get_container(
            &client,
            base_url,
            token,
            &path,
            &query,
            "plex playback metadata",
        )
        .await?;
        let el = root
            .children
            .iter()
            .find(|c| {
                let n = c.local_name();
                n.eq_ignore_ascii_case("Video")
                    || n.eq_ignore_ascii_case("Movie")
                    || n.eq_ignore_ascii_case("Episode")
            })
            .or_else(|| root.child("Video"))
            .ok_or_else(|| FiraError::not_found("plex playable item not found"))?;

        let media = el
            .child("Media")
            .ok_or_else(|| FiraError::not_found("plex item has no media"))?;
        let part = media
            .child("Part")
            .ok_or_else(|| FiraError::not_found("plex item has no playable part"))?;
        let part_key = part
            .attr("key")
            .filter(|k| !k.trim().is_empty())
            .ok_or_else(|| FiraError::internal("plex part missing key"))?;
        let stream_upstream = plex_resolve_url(base_url, part_key)
            .ok_or_else(|| FiraError::invalid("invalid plex part url"))?;

        let (container, size_bytes, _, _, _, streams) = extract_plex_video_specs(el);
        let eff_container = if container.trim().is_empty() {
            "mkv".to_string()
        } else {
            container
        };
        let headers = plex_headers(token);
        let cache_key =
            (size_bytes > 0).then(|| format!("srv:s{}:{remote_id}::{size_bytes}", source_id.0));
        let uri = self
            .proxy
            .register_upstream_video_with_tls_cached(
                stream_upstream,
                headers.clone(),
                (size_bytes > 0).then_some(size_bytes),
                Some(format!("video.{eff_container}")),
                insecure_tls,
                cache_key,
            )
            .await?;

        let mut external_subtitles = Vec::new();
        for s in streams.iter().filter(|s| s.is_external) {
            if let Some(ref key) = s.external_path {
                if let Some(sub_upstream) = plex_resolve_url(base_url, key) {
                    if let Ok(sub_url) = self
                        .proxy
                        .register_upstream_subtitle_with_tls(
                            sub_upstream,
                            headers.clone(),
                            Some(format!("subtitle.{}", s.codec)),
                            insecure_tls,
                        )
                        .await
                    {
                        external_subtitles.push(ExternalSubtitleTarget {
                            title: s.title.clone().unwrap_or_else(|| key.clone()),
                            language: s.language.clone(),
                            format: s.codec.clone(),
                            uri: sub_url,
                        });
                    }
                }
            }
        }

        let kind = plex_normalize_item_kind(el);
        let title = el.attr("title").unwrap_or("Unknown").to_string();
        let subtitle = if kind == "episode" {
            format_episode_subtitle(
                el.attr("grandparentTitle"),
                el.attr_parse::<u32>("parentIndex"),
                el.attr_parse::<u32>("index"),
            )
        } else {
            None
        };
        let duration_ms = el.attr_parse::<u64>("duration").unwrap_or(0);
        let resume_position_ms = el.attr_parse::<u64>("viewOffset").unwrap_or(0);
        let chapters = plex_extract_chapters(el);
        let segments = plex_extract_markers(el);

        let estimated_bitrate = if size_bytes > 0 && duration_ms > 0 {
            Some(size_bytes.saturating_mul(8).saturating_mul(1000) / duration_ms)
        } else {
            None
        };
        self.record_playback_stream(
            crate::PlaybackStreamInfo {
                uri: uri.clone(),
                transcodable: false,
                delivery_mode: "direct_play".to_string(),
                source_kind: "plex".to_string(),
                container: eff_container.clone(),
                version_label: Some(format!(
                    "{} ({})",
                    title,
                    eff_container.to_ascii_uppercase()
                )),
                source_bitrate_bps: estimated_bitrate,
                requested_bitrate_bps: None,
                actual_bitrate_bps: estimated_bitrate,
                requested_max_height: None,
                play_session_id: None,
                media_source_id: None,
                is_legacy_uri_inferred: false,
                delivery_context: None,
            },
            None,
        );

        Ok(DirectPlaybackSession {
            source_id,
            remote_id: remote_id.to_string(),
            item_uid: format!("direct:plex:{}:{}", source_id.0, remote_id),
            title,
            subtitle,
            uri,
            via_proxy: true,
            container: eff_container,
            size_bytes,
            resume_position_ms,
            duration_ms,
            delivery_mode: "direct_play".to_string(),
            play_session_id: None,
            media_source_id: None,
            external_subtitles,
            chapters,
            segments,
        })
    }
}

#[allow(clippy::too_many_arguments)]
async fn plex_report_live_progress(
    base_url: &str,
    token: &str,
    remote_id: &str,
    position_ms: u64,
    duration_ms: u64,
    is_paused: bool,
    is_stopped: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = http_client_with_tls(allow_insecure_tls)?;
    let state = if is_stopped {
        "stopped"
    } else if is_paused {
        "paused"
    } else {
        "playing"
    };

    let mut timeline_url = reqwest::Url::parse(&format!("{base_url}/:/timeline"))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = timeline_url.query_pairs_mut();
        pairs.append_pair("ratingKey", remote_id);
        pairs.append_pair("key", &format!("/library/metadata/{remote_id}"));
        pairs.append_pair("state", state);
        pairs.append_pair("time", &position_ms.to_string());
        if duration_ms > 0 {
            pairs.append_pair("duration", &duration_ms.to_string());
        }
    }

    let mut req = client.get(timeline_url).timeout(Duration::from_secs(6));
    for (k, v) in plex_headers(token) {
        req = req.header(&k, &v);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| network_err("plex timeline", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex timeline", resp.status()));
    }

    if is_stopped && duration_ms > 0 && (position_ms as f64 / duration_ms as f64) >= 0.90 {
        plex_set_watched(base_url, token, remote_id, true, allow_insecure_tls).await?;
    }
    Ok(())
}

async fn plex_set_watched(
    base_url: &str,
    token: &str,
    remote_id: &str,
    watched: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = http_client_with_tls(allow_insecure_tls)?;
    let endpoint = if watched {
        "/:/scrobble"
    } else {
        "/:/unscrobble"
    };
    let mut url = reqwest::Url::parse(&format!("{base_url}{endpoint}"))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = url.query_pairs_mut();
        pairs.append_pair("identifier", "com.plexapp.plugins.library");
        pairs.append_pair("key", remote_id);
    }
    let mut req = client.get(url).timeout(Duration::from_secs(6));
    for (k, v) in plex_headers(token) {
        req = req.header(&k, &v);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| network_err("plex set watched", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex set watched", resp.status()));
    }
    Ok(())
}

async fn plex_set_favorite(
    base_url: &str,
    token: &str,
    remote_id: &str,
    favorite: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = http_client_with_tls(allow_insecure_tls)?;
    let mut url = reqwest::Url::parse(&format!("{base_url}/:/rate"))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = url.query_pairs_mut();
        pairs.append_pair("identifier", "com.plexapp.plugins.library");
        pairs.append_pair("key", remote_id);
        pairs.append_pair("rating", if favorite { "10" } else { "-1" });
    }
    let mut req = client.put(url).timeout(Duration::from_secs(6));
    for (k, v) in plex_headers(token) {
        req = req.header(&k, &v);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| network_err("plex set favorite", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex set favorite", resp.status()));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// 单元测试：覆盖 Jellyfin、Emby、Plex 全量 Direct Mode 契约、安全隐私与故障转移
// ---------------------------------------------------------------------------

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use crate::CredentialStore;
    use axum::extract::{Path as AxumPath, Query, State};
    use axum::http::{HeaderMap, StatusCode};
    use axum::routing::{get, post, put};
    use axum::{Json, Router};
    use fira_types::SourceScanMode;
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    struct MemCredentials(Mutex<HashMap<String, String>>);

    impl CredentialStore for MemCredentials {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().unwrap().get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0
                .lock()
                .unwrap()
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0.lock().unwrap().remove(key);
            Ok(())
        }
    }

    fn temp_dir(prefix: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_direct_{prefix}_{}_{}",
            std::process::id(),
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[derive(Default)]
    struct JfMockState {
        progress_calls: Mutex<Vec<serde_json::Value>>,
        stopped_calls: Mutex<Vec<serde_json::Value>>,
        watched_calls: Mutex<Vec<(String, bool)>>,
        favorite_calls: Mutex<Vec<(String, bool)>>,
        image_hits: AtomicU32,
        stream_hits: AtomicU32,
        subtitle_hits: AtomicU32,
    }

    async fn spawn_jellyfin_mock(expected_token: &'static str) -> (String, Arc<JfMockState>) {
        let st = Arc::new(JfMockState::default());
        let app = Router::new()
            .without_v07_checks()
            .route(
                "/Users/Me",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    Json(serde_json::json!({ "Id": "user-42", "Name": "alice" }))
                }),
            )
            .route(
                "/Users/{uid}/Views",
                get(move |AxumPath(uid): AxumPath<String>, headers: HeaderMap| async move {
                    assert_eq!(uid, "user-42");
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    Json(serde_json::json!({
                        "Items": [
                            {
                                "Id": "lib-movies",
                                "Name": "4K Movies",
                                "CollectionType": "movies",
                                "RecursiveItemCount": 1240,
                                "ImageTags": { "Primary": "vtag1" }
                            },
                            {
                                "Id": "lib-shows",
                                "Name": "Anime & TV",
                                "CollectionType": "tvshows",
                                "ChildCount": 310
                            }
                        ],
                        "TotalRecordCount": 2
                    }))
                }),
            )
            .route(
                "/Users/{uid}/Items/Resume",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    Json(serde_json::json!({
                        "Items": [{
                            "Id": "mov-1",
                            "Name": "Dune: Part Two",
                            "Type": "Movie",
                            "ProductionYear": 2024,
                            "CommunityRating": 8.6,
                            "RunTimeTicks": 99_600_000_000u64,
                            "ImageTags": { "Primary": "ptag1" },
                            "BackdropImageTags": ["btag1"],
                            "UserData": { "Played": false, "PlaybackPositionTicks": 15_000_000_000u64, "IsFavorite": true },
                            "MediaSources": [{
                                "Container": "mkv",
                                "Size": 1024,
                                "MediaStreams": [
                                    { "Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160, "VideoRangeType": "DOVI" }
                                ]
                            }]
                        }],
                        "TotalRecordCount": 1
                    }))
                }),
            )
            .route(
                "/Shows/NextUp",
                get(move |Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(q.get("UserId").map(String::as_str), Some("user-42"));
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    Json(serde_json::json!({
                        "Items": [{
                            "Id": "ep-102",
                            "Name": "The Journey Continues",
                            "Type": "Episode",
                            "SeriesId": "show-1",
                            "SeriesName": "Frieren",
                            "ParentIndexNumber": 1,
                            "IndexNumber": 2,
                            "RunTimeTicks": 14_400_000_000u64,
                            "SeriesPrimaryImageTag": "stag1"
                        }],
                        "TotalRecordCount": 1
                    }))
                }),
            )
            .route(
                "/Users/{uid}/Items/Latest",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    // Jellyfin /Items/Latest returns a bare JSON array
                    Json(serde_json::json!([
                        {
                            "Id": "mov-2",
                            "Name": "Arrival",
                            "Type": "Movie",
                            "ProductionYear": 2016
                        }
                    ]))
                }),
            )
            .route(
                "/Users/{uid}/Items",
                get(move |Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    if let Some(term) = q.get("SearchTerm") {
                        assert_eq!(term, "Dune");
                        return Json(serde_json::json!({
                            "Items": [{ "Id": "mov-1", "Name": "Dune: Part Two", "Type": "Movie", "ProductionYear": 2024 }],
                            "TotalRecordCount": 1
                        }));
                    }
                    let offset: usize = q.get("StartIndex").and_then(|v| v.parse().ok()).unwrap_or(0);
                    assert_eq!(q.get("ParentId").map(String::as_str), Some("lib-movies"));
                    if q.get("Filters").map(String::as_str) == Some("IsFavorite") {
                        return Json(serde_json::json!({
                            "Items": [{ "Id": "mov-1", "Name": "Dune: Part Two", "Type": "Movie", "UserData": { "IsFavorite": true } }],
                            "TotalRecordCount": 1
                        }));
                    }
                    let all = vec![
                        serde_json::json!({ "Id": "mov-1", "Name": "Dune: Part Two", "Type": "Movie", "ProductionYear": 2024 }),
                        serde_json::json!({ "Id": "mov-2", "Name": "Arrival", "Type": "Movie", "ProductionYear": 2016 }),
                        serde_json::json!({ "Id": "mov-3", "Name": "Blade Runner 2049", "Type": "Movie", "ProductionYear": 2017 }),
                    ];
                    let limit: usize = q.get("Limit").and_then(|v| v.parse().ok()).unwrap_or(10);
                    let page: Vec<_> = all.into_iter().skip(offset).take(limit).collect();
                    Json(serde_json::json!({ "Items": page, "TotalRecordCount": 3 }))
                }),
            )
            .route(
                "/Users/{uid}/Items/{id}",
                get(move |AxumPath((_, id)): AxumPath<(String, String)>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    if id == "show-1" {
                        return Json(serde_json::json!({
                            "Id": "show-1",
                            "Name": "Frieren: Beyond Journey's End",
                            "OriginalTitle": "葬送のフリーレン",
                            "Type": "Series",
                            "ProductionYear": 2023,
                            "Overview": "After a ten-year quest...",
                            "CommunityRating": 9.1,
                            "Genres": ["Fantasy", "Adventure"],
                            "ImageTags": { "Primary": "s_post", "Logo": "s_logo" },
                            "BackdropImageTags": ["s_bd"],
                            "People": [
                                { "Id": "p1", "Name": "Atsumi Tanezaki", "Role": "Frieren", "Type": "Actor", "PrimaryImageTag": "pt1" },
                                { "Id": "p2", "Name": "Keiichiro Saito", "Type": "Director" }
                            ],
                            "UserData": { "Played": false, "IsFavorite": true }
                        }));
                    }
                    Json(serde_json::json!({
                        "Id": id,
                        "Name": "Dune: Part Two",
                        "OriginalTitle": "Dune: Part Two",
                        "Type": "Movie",
                        "ProductionYear": 2024,
                        "Overview": "Paul Atreides unites with the Fremen.",
                        "CommunityRating": 8.6,
                        "Genres": ["Sci-Fi", "Adventure"],
                        "RunTimeTicks": 99_600_000_000u64,
                        "ImageTags": { "Primary": "ptag1", "Logo": "ltag1" },
                        "BackdropImageTags": ["btag1"],
                        "UserData": { "Played": false, "PlaybackPositionTicks": 12_000_000_000u64, "IsFavorite": true },
                        "Chapters": [
                            { "Name": "Prologue", "StartPositionTicks": 0 },
                            { "Name": "Arrakis", "StartPositionTicks": 3_000_000_000u64 }
                        ],
                        "MediaSources": [{
                            "Id": "ms-1",
                            "Container": "mkv",
                            "Size": 11,
                            "MediaStreams": [
                                { "Type": "Video", "Index": 0, "Codec": "hevc", "Width": 3840, "Height": 2160, "VideoRangeType": "DOVI", "IsDefault": true },
                                { "Type": "Audio", "Index": 1, "Codec": "truehd", "Language": "eng", "Channels": 8, "IsDefault": true },
                                { "Type": "Subtitle", "Index": 2, "Codec": "srt", "Language": "zho", "DisplayTitle": "Chinese", "IsExternal": true, "DeliveryUrl": "/Videos/mov-1/ms-1/Subtitles/2/Stream.srt" }
                            ]
                        }]
                    }))
                }),
            )
            .route(
                "/Shows/{sid}/Seasons",
                get(|| async {
                    Json(serde_json::json!({
                        "Items": [{
                            "Id": "sea-1",
                            "Name": "Season 1",
                            "Type": "Season",
                            "IndexNumber": 1,
                            "ChildCount": 2,
                            "ImageTags": { "Primary": "sea1_tag" }
                        }]
                    }))
                }),
            )
            .route(
                "/Shows/{sid}/Episodes",
                get(|| async {
                    Json(serde_json::json!({
                        "Items": [
                            {
                                "Id": "ep-102",
                                "Name": "Episode 2",
                                "Type": "Episode",
                                "SeriesId": "show-1",
                                "SeriesName": "Frieren",
                                "ParentIndexNumber": 1,
                                "IndexNumber": 2,
                                "RunTimeTicks": 14_400_000_000u64
                            },
                            {
                                "Id": "ep-101",
                                "Name": "Episode 1",
                                "Type": "Episode",
                                "SeriesId": "show-1",
                                "SeriesName": "Frieren",
                                "ParentIndexNumber": 1,
                                "IndexNumber": 1,
                                "RunTimeTicks": 14_400_000_000u64,
                                "UserData": { "Played": true }
                            }
                        ]
                    }))
                }),
            )
            .route(
                "/MediaSegments/{id}",
                get(|| async {
                    Json(serde_json::json!({
                        "Items": [
                            { "Type": "Intro", "StartTicks": 900_000_000i64, "EndTicks": 1_800_000_000i64 },
                            { "Type": "Outro", "StartTicks": 90_000_000_000i64, "EndTicks": 95_000_000_000i64 }
                        ]
                    }))
                }),
            )
            .route(
                "/Items/{id}/PlaybackInfo",
                post(|Json(body): Json<serde_json::Value>| async move {
                    let max_br = body["MaxStreamingBitrate"].as_u64().unwrap_or(120_000_000);
                    let direct = max_br >= 20_000_000;
                    Json(serde_json::json!({
                        "PlaySessionId": "jf-sess-99",
                        "MediaSources": [{
                            "Id": "ms-1",
                            "Container": "mkv",
                            "Bitrate": 25_000_000u64,
                            "SupportsDirectPlay": direct,
                            "TranscodingUrl": "/videos/mov-1/master.m3u8?PlaySessionId=jf-sess-99"
                        }]
                    }))
                }),
            )
            .route(
                "/Videos/{id}/stream",
                get(move |State(st): State<Arc<JfMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.stream_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, "DIRECTVIDEO")
                }),
            )
            .route(
                "/videos/{id}/master.m3u8",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    (StatusCode::OK, "#EXTM3U\n#EXT-X-VERSION:3\nseg0.ts\n")
                }),
            )
            .route(
                "/Videos/{id}/{ms}/Subtitles/{idx}/Stream.srt",
                get(move |State(st): State<Arc<JfMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.subtitle_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, "1\n00:00:01,000 --> 00:00:02,000\nHello\n")
                }),
            )
            .route(
                "/Items/{id}/Images/{*rest}",
                get(move |State(st): State<Arc<JfMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.image_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, b"\xFF\xD8\xFF\xE0FAKEJPG\xFF\xD9".as_slice())
                }),
            )
            .route(
                "/Sessions/Playing/Progress",
                post(move |State(st): State<Arc<JfMockState>>, headers: HeaderMap, Json(body): Json<serde_json::Value>| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.progress_calls.lock().unwrap().push(body);
                    StatusCode::NO_CONTENT
                }),
            )
            .route(
                "/Sessions/Playing/Stopped",
                post(move |State(st): State<Arc<JfMockState>>, headers: HeaderMap, Json(body): Json<serde_json::Value>| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.stopped_calls.lock().unwrap().push(body);
                    StatusCode::NO_CONTENT
                }),
            )
            .route(
                "/Users/{uid}/PlayedItems/{id}",
                post(move |State(st): State<Arc<JfMockState>>, AxumPath((_, id)): AxumPath<(String, String)>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.watched_calls.lock().unwrap().push((id, true));
                    StatusCode::OK
                })
                .delete(move |State(st): State<Arc<JfMockState>>, AxumPath((_, id)): AxumPath<(String, String)>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.watched_calls.lock().unwrap().push((id, false));
                    StatusCode::OK
                }),
            )
            .route(
                "/Users/{uid}/FavoriteItems/{id}",
                post(move |State(st): State<Arc<JfMockState>>, AxumPath((_, id)): AxumPath<(String, String)>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.favorite_calls.lock().unwrap().push((id, true));
                    StatusCode::OK
                })
                .delete(move |State(st): State<Arc<JfMockState>>, AxumPath((_, id)): AxumPath<(String, String)>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.favorite_calls.lock().unwrap().push((id, false));
                    StatusCode::OK
                }),
            )
            .with_state(st.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        (format!("http://{addr}"), st)
    }

    #[derive(Default)]
    struct PlexMockState {
        timeline_states: Mutex<Vec<String>>,
        scrobble_calls: Mutex<Vec<(String, bool)>>,
        rate_calls: Mutex<Vec<(String, String)>>,
        image_hits: AtomicU32,
        stream_hits: AtomicU32,
        subtitle_hits: AtomicU32,
    }

    async fn spawn_plex_mock(expected_token: &'static str) -> (String, Arc<PlexMockState>) {
        let st = Arc::new(PlexMockState::default());
        let app = Router::new()
            .without_v07_checks()
            .route(
                "/library/sections",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    r#"<MediaContainer size="2">
                        <Directory key="1" type="movie" title="Movies" count="500" thumb="/:/resources/movie.png" />
                        <Directory key="2" type="show" title="TV Shows" count="80" thumb="/:/resources/show.png" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/hubs/continueWatching",
                get(move |headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    r#"<MediaContainer size="1">
                        <Hub title="Continue Watching">
                            <Video ratingKey="101" type="movie" title="Interstellar" year="2014" duration="10140000" viewOffset="1800000" thumb="/library/metadata/101/thumb" art="/library/metadata/101/art">
                                <Media container="mkv" width="3840" height="2160" videoCodec="hevc"><Part key="/library/parts/101/file.mkv" size="10" /></Media>
                            </Video>
                        </Hub>
                    </MediaContainer>"#
                }),
            )
            .route(
                "/hubs/home/onDeck",
                get(|| async {
                    r#"<MediaContainer size="1">
                        <Video ratingKey="202" type="episode" title="Pilot Part 2" grandparentRatingKey="200" grandparentTitle="Severance" parentIndex="1" index="2" duration="3000000" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/recentlyAdded",
                get(|| async {
                    r#"<MediaContainer size="1">
                        <Video ratingKey="102" type="movie" title="Oppenheimer" year="2023" duration="10800000" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/sections/1/all",
                get(|Query(q): Query<HashMap<String, String>>| async move {
                    if q.get("title").map(String::as_str) == Some("Inter") {
                        return r#"<MediaContainer size="1" totalSize="1">
                            <Video ratingKey="101" type="movie" title="Interstellar" year="2014" userRating="10.0" />
                        </MediaContainer>"#;
                    }
                    r#"<MediaContainer size="2" totalSize="2">
                        <Video ratingKey="101" type="movie" title="Interstellar" year="2014" userRating="10.0" />
                        <Video ratingKey="102" type="movie" title="Oppenheimer" year="2023" viewCount="1" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/hubs/search",
                get(|Query(q): Query<HashMap<String, String>>| async move {
                    assert_eq!(q.get("query").map(String::as_str), Some("Severance"));
                    r#"<MediaContainer size="1">
                        <Hub type="show">
                            <Directory ratingKey="200" type="show" title="Severance" year="2022" leafCount="9" />
                        </Hub>
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/metadata/{id}",
                get(move |AxumPath(id): AxumPath<String>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    if id == "200" {
                        return r#"<MediaContainer size="1">
                            <Directory ratingKey="200" type="show" title="Severance" year="2022" summary="Work-life split." rating="8.7" thumb="/library/metadata/200/thumb" art="/library/metadata/200/art">
                                <Genre tag="Thriller" />
                                <Image type="clearLogo" url="/library/metadata/200/logo" />
                                <Role tag="Adam Scott" role="Mark Scout" thumb="/library/people/1" />
                                <Director tag="Ben Stiller" />
                            </Directory>
                        </MediaContainer>"#
                        .to_string();
                    }
                    r#"<MediaContainer size="1">
                        <Video ratingKey="101" type="movie" title="Interstellar" year="2014" summary="Space odyssey." rating="8.7" duration="10140000" viewOffset="1800000" userRating="10.0" thumb="/library/metadata/101/thumb" art="/library/metadata/101/art">
                            <Genre tag="Sci-Fi" />
                            <Image type="clearLogo" url="/library/metadata/101/logo" />
                            <Role tag="Matthew McConaughey" role="Cooper" />
                            <Chapter tag="Opening" startTimeOffset="0" endTimeOffset="600000" />
                            <Marker type="intro" startTimeOffset="60000" endTimeOffset="120000" />
                            <Marker type="credits" startTimeOffset="9800000" endTimeOffset="10140000" />
                            <Media container="mkv" width="3840" height="2160">
                                <Part key="/library/parts/101/file.mkv" size="10">
                                    <Stream index="0" streamType="1" codec="hevc" width="3840" height="2160" colorTrc="smpte2084" default="1" />
                                    <Stream index="1" streamType="2" codec="dts" language="eng" channels="6" default="1" />
                                    <Stream index="2" streamType="3" codec="srt" language="zho" displayTitle="Chinese (External)" key="/library/streams/501" />
                                </Part>
                            </Media>
                        </Video>
                    </MediaContainer>"#
                    .to_string()
                }),
            )
            .route(
                "/library/metadata/200/children",
                get(|| async {
                    r#"<MediaContainer size="1">
                        <Directory ratingKey="201" type="season" index="1" title="Season 1" leafCount="2" thumb="/library/metadata/201/thumb" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/metadata/200/allLeaves",
                get(|| async {
                    r#"<MediaContainer size="2">
                        <Video ratingKey="203" type="episode" parentIndex="1" index="2" title="Half Loop" grandparentRatingKey="200" grandparentTitle="Severance" duration="3300000" />
                        <Video ratingKey="202" type="episode" parentIndex="1" index="1" title="Good News About Hell" grandparentRatingKey="200" grandparentTitle="Severance" duration="3400000" viewCount="1" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/parts/101/file.mkv",
                get(move |State(st): State<Arc<PlexMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.stream_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, "PLEXSTREAM")
                }),
            )
            .route(
                "/library/streams/501",
                get(move |State(st): State<Arc<PlexMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.subtitle_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, "1\n00:00:00,000 --> 00:00:03,000\nPlexSub\n")
                }),
            )
            .route(
                "/library/metadata/{id}/{kind}",
                get(move |State(st): State<Arc<PlexMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.image_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, b"\x89PNGFAKEPNG".as_slice())
                }),
            )
            .route(
                "/:/resources/{name}",
                get(move |State(st): State<Arc<PlexMockState>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.image_hits.fetch_add(1, Ordering::SeqCst);
                    (StatusCode::OK, b"\x89PNGICON".as_slice())
                }),
            )
            .route(
                "/:/timeline",
                get(move |State(st): State<Arc<PlexMockState>>, Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.timeline_states
                        .lock()
                        .unwrap()
                        .push(q.get("state").cloned().unwrap_or_default());
                    StatusCode::OK
                }),
            )
            .route(
                "/:/scrobble",
                get(move |State(st): State<Arc<PlexMockState>>, Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.scrobble_calls
                        .lock()
                        .unwrap()
                        .push((q.get("key").cloned().unwrap_or_default(), true));
                    StatusCode::OK
                }),
            )
            .route(
                "/:/unscrobble",
                get(move |State(st): State<Arc<PlexMockState>>, Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.scrobble_calls
                        .lock()
                        .unwrap()
                        .push((q.get("key").cloned().unwrap_or_default(), false));
                    StatusCode::OK
                }),
            )
            .route(
                "/:/rate",
                put(move |State(st): State<Arc<PlexMockState>>, Query(q): Query<HashMap<String, String>>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                        Some(expected_token)
                    );
                    st.rate_calls.lock().unwrap().push((
                        q.get("key").cloned().unwrap_or_default(),
                        q.get("rating").cloned().unwrap_or_default(),
                    ));
                    StatusCode::OK
                }),
            )
            .with_state(st.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        (format!("http://{addr}"), st)
    }

    #[tokio::test]
    async fn jellyfin_and_emby_direct_mode_full_flow_with_failover_and_zero_token_leak() {
        const SECRET: &str = "super-secret-jf-token-999";
        let (base_url, mock) = spawn_jellyfin_mock(SECRET).await;
        let dir = temp_dir("jf");
        let creds = Arc::new(MemCredentials::default());
        creds.set("cred-jf", SECRET).unwrap();
        let core = FiraCore::open(&dir, Some(creds)).await.unwrap();

        // Add Emby/Jellyfin source in Direct Mode with an unreachable primary URL to test Home/Away failover
        let mut cfg = SourceConfig {
            id: None,
            kind: SourceKind::Jellyfin,
            name: "Home Jellyfin".into(),
            addresses: vec!["http://127.0.0.1:1".to_string(), base_url.clone()],
            root_path: String::new(),
            credential_ref: Some("cred-jf".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        cfg.set_scan_mode(SourceScanMode::Direct);
        let sid = core.add_source(cfg).await.unwrap();
        assert_eq!(
            core.get_source_scan_mode(sid).await.unwrap(),
            SourceScanMode::Direct
        );

        // Zero-index guarantee: scan_all_sources skips Direct source & scan_source imports 0 items
        let full = core.scan_all_sources(false).await.unwrap();
        assert_eq!(full.sources_scanned, 0);
        assert_eq!(full.sources_skipped_on_demand, 1);
        let direct_scan = core.scan_source(sid, false).await.unwrap();
        assert_eq!(direct_scan.added, 0);
        assert!(core
            .library()
            .list_media(None, 50, 0)
            .await
            .unwrap()
            .is_empty());

        // 1. Live libraries (tests failover from 127.0.0.1:1 -> mock server)
        let libs = core.direct_list_libraries(sid).await.unwrap();
        assert_eq!(libs.len(), 2);
        assert_eq!(libs[0].library_id, "lib-movies");
        assert_eq!(libs[0].collection_type, "movies");
        assert_eq!(libs[0].item_count, Some(1240));
        let lib_img = libs[0].image_url.as_deref().unwrap();
        assert!(lib_img.starts_with("http://127.0.0.1:"));
        assert!(!lib_img.contains(SECRET));

        // Fetch proxied image via loopback -> mock server verifies X-Emby-Token header
        let img_bytes = reqwest::get(lib_img).await.unwrap().bytes().await.unwrap();
        assert!(img_bytes.starts_with(b"\xFF\xD8\xFF\xE0"));
        assert!(mock.image_hits.load(Ordering::SeqCst) >= 1);

        // 2. Live Home sections
        let home = core.direct_get_home_sections(sid, Some(10)).await.unwrap();
        assert_eq!(home.continue_watching.len(), 1);
        assert_eq!(home.continue_watching[0].title, "Dune: Part Two");
        assert_eq!(home.continue_watching[0].position_ms, 1_500_000);
        assert_eq!(
            home.continue_watching[0].resolution_badge.as_deref(),
            Some("4K")
        );
        assert_eq!(home.continue_watching[0].hdr_badge.as_deref(), Some("DV"));
        assert_eq!(home.next_up.len(), 1);
        assert_eq!(
            home.next_up[0].subtitle.as_deref(),
            Some("S01E02 · Frieren")
        );
        assert_eq!(home.recently_added.len(), 1);
        assert_eq!(home.recently_added[0].title, "Arrival");

        // 3. Paginated browse + favorites filter + search
        let page1 = core
            .direct_browse_items(
                sid,
                DirectBrowseQuery {
                    library_id: Some("lib-movies".into()),
                    limit: Some(2),
                    offset: Some(0),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(page1.items.len(), 2);
        assert_eq!(page1.total_count, 3);
        assert!(page1.has_more);

        let favs = core
            .direct_browse_items(
                sid,
                DirectBrowseQuery {
                    library_id: Some("lib-movies".into()),
                    filter: Some("favorites".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(favs.items.len(), 1);
        assert!(favs.items[0].is_favorite);

        let search = core
            .direct_browse_items(
                sid,
                DirectBrowseQuery {
                    search_term: Some("Dune".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(search.items.len(), 1);
        assert_eq!(search.items[0].remote_id, "mov-1");

        // 4. Item detail: Movie + Series with seasons/episodes
        let movie_detail = core.direct_get_item_detail(sid, "mov-1").await.unwrap();
        assert_eq!(movie_detail.genres, vec!["Sci-Fi", "Adventure"]);
        assert_eq!(movie_detail.streams.len(), 3);
        assert_eq!(movie_detail.chapters.len(), 2);
        assert_eq!(movie_detail.segments.len(), 2);
        assert_eq!(movie_detail.segments[0].kind, "intro");
        assert!(movie_detail
            .clearlogo_url
            .as_deref()
            .is_some_and(|u| u.starts_with("http://127.0.0.1:") && !u.contains(SECRET)));

        let series_detail = core.direct_get_item_detail(sid, "show-1").await.unwrap();
        assert_eq!(series_detail.seasons.len(), 1);
        assert_eq!(series_detail.seasons[0].episodes.len(), 2);
        // Sorted ascending by episode_no (E01 before E02)
        assert_eq!(series_detail.seasons[0].episodes[0].episode_no, Some(1));
        assert_eq!(series_detail.seasons[0].episodes[1].episode_no, Some(2));
        assert_eq!(series_detail.cast_and_crew.len(), 2);

        // 5. Instant Direct Playback (zero SQLite item!)
        let session = core.direct_resolve_playback(sid, "mov-1").await.unwrap();
        assert!(session.via_proxy);
        assert_eq!(session.delivery_mode, "direct_play");
        assert_eq!(session.play_session_id.as_deref(), Some("jf-sess-99"));
        assert!(session.uri.starts_with("http://127.0.0.1:"));
        assert!(!session.uri.contains(SECRET));
        assert_eq!(session.external_subtitles.len(), 1);
        assert!(!session.external_subtitles[0].uri.contains(SECRET));
        assert_eq!(session.chapters.len(), 2);
        assert_eq!(session.segments.len(), 2);

        let video_body = reqwest::get(&session.uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert_eq!(video_body, "DIRECTVIDEO");
        assert_eq!(mock.stream_hits.load(Ordering::SeqCst), 1);

        let sub_body = reqwest::get(&session.external_subtitles[0].uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(sub_body.contains("Hello"));
        assert_eq!(mock.subtitle_hits.load(Ordering::SeqCst), 1);

        // HLS transcode negotiation when max bitrate is constrained
        core.library()
            .set_setting("playback.max_bitrate_bps".into(), "8000000".into())
            .await
            .unwrap();
        let hls_session = core.direct_resolve_playback(sid, "mov-1").await.unwrap();
        assert_eq!(hls_session.delivery_mode, "hls_transcode");
        assert_eq!(hls_session.container, "m3u8");
        let m3u8 = reqwest::get(&hls_session.uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(m3u8.contains("/hls/"));
        assert!(!m3u8.contains(SECRET));

        // 6. Live writeback: progress, stopped, watched, favorite
        core.direct_report_progress(sid, "mov-1", 60_000, 1_000_000, false, false)
            .await
            .unwrap();
        core.direct_report_progress(sid, "mov-1", 950_000, 1_000_000, true, true)
            .await
            .unwrap();
        assert_eq!(mock.progress_calls.lock().unwrap().len(), 1);
        assert_eq!(mock.stopped_calls.lock().unwrap().len(), 1);
        assert_eq!(
            mock.stopped_calls.lock().unwrap()[0]["IsPlayed"],
            serde_json::json!(true)
        );

        core.direct_set_watched(sid, "mov-1", true).await.unwrap();
        core.direct_set_watched(sid, "mov-1", false).await.unwrap();
        assert_eq!(
            *mock.watched_calls.lock().unwrap(),
            vec![("mov-1".to_string(), true), ("mov-1".to_string(), false)]
        );

        core.direct_set_favorite(sid, "mov-1", true).await.unwrap();
        core.direct_set_favorite(sid, "mov-1", false).await.unwrap();
        assert_eq!(
            *mock.favorite_calls.lock().unwrap(),
            vec![("mov-1".to_string(), true), ("mov-1".to_string(), false)]
        );

        // Emby source uses the same path seamlessly
        let mut emby_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Emby,
            name: "Home Emby".into(),
            addresses: vec![base_url],
            root_path: String::new(),
            credential_ref: Some("cred-jf".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        emby_cfg.set_scan_mode(SourceScanMode::Direct);
        let emby_sid = core.add_source(emby_cfg).await.unwrap();
        let emby_libs = core.direct_list_libraries(emby_sid).await.unwrap();
        assert_eq!(emby_libs.len(), 2);

        // Non-media-server source rejects direct scan_mode
        let mut local_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local".into(),
            addresses: vec![dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        local_cfg.set_scan_mode(SourceScanMode::Direct);
        assert!(core.add_source(local_cfg).await.is_err());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn plex_direct_mode_full_flow_and_zero_token_leak() {
        const PLEX_SECRET: &str = "plex-secret-token-xyz";
        let (base_url, mock) = spawn_plex_mock(PLEX_SECRET).await;
        let dir = temp_dir("plex");
        let creds = Arc::new(MemCredentials::default());
        creds.set("cred-plex", PLEX_SECRET).unwrap();
        let core = FiraCore::open(&dir, Some(creds)).await.unwrap();

        let mut cfg = SourceConfig {
            id: None,
            kind: SourceKind::Plex,
            name: "Home Plex".into(),
            addresses: vec![base_url],
            root_path: String::new(),
            credential_ref: Some("cred-plex".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        cfg.set_scan_mode(SourceScanMode::Direct);
        let sid = core.add_source(cfg).await.unwrap();

        // 1. Libraries
        let libs = core.direct_list_libraries(sid).await.unwrap();
        assert_eq!(libs.len(), 2);
        assert_eq!(libs[0].collection_type, "movies");
        assert_eq!(libs[0].item_count, Some(500));
        assert_eq!(libs[1].collection_type, "tvshows");
        let icon_url = libs[0].image_url.as_deref().unwrap();
        assert!(icon_url.starts_with("http://127.0.0.1:") && !icon_url.contains(PLEX_SECRET));
        let icon_bytes = reqwest::get(icon_url).await.unwrap().bytes().await.unwrap();
        assert!(icon_bytes.starts_with(b"\x89PNG"));

        // 2. Home sections
        let home = core.direct_get_home_sections(sid, Some(10)).await.unwrap();
        assert_eq!(home.continue_watching.len(), 1);
        assert_eq!(home.continue_watching[0].title, "Interstellar");
        assert_eq!(home.next_up.len(), 1);
        assert_eq!(
            home.next_up[0].subtitle.as_deref(),
            Some("S01E02 · Severance")
        );
        assert_eq!(home.recently_added.len(), 1);
        assert_eq!(home.recently_added[0].title, "Oppenheimer");

        // 3. Browse + filter + global hubs search
        let movies = core
            .direct_browse_items(
                sid,
                DirectBrowseQuery {
                    library_id: Some("1".into()),
                    filter: Some("favorites".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(movies.items.len(), 1);
        assert_eq!(movies.items[0].remote_id, "101");

        let hub_search = core
            .direct_browse_items(
                sid,
                DirectBrowseQuery {
                    search_term: Some("Severance".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(hub_search.items.len(), 1);
        assert_eq!(hub_search.items[0].kind, "series");

        // 4. Detail: Movie (with chapters, markers, streams, clearlogo) + Series (with seasons/episodes)
        let movie_detail = core.direct_get_item_detail(sid, "101").await.unwrap();
        assert_eq!(movie_detail.genres, vec!["Sci-Fi"]);
        assert_eq!(movie_detail.chapters.len(), 1);
        assert_eq!(movie_detail.segments.len(), 2);
        assert_eq!(movie_detail.segments[0].kind, "intro");
        assert_eq!(movie_detail.segments[1].kind, "outro");
        assert_eq!(movie_detail.streams.len(), 3);
        assert_eq!(movie_detail.hdr_badge.as_deref(), Some("HDR10"));
        assert!(movie_detail
            .clearlogo_url
            .as_deref()
            .is_some_and(|u| u.starts_with("http://127.0.0.1:") && !u.contains(PLEX_SECRET)));

        let show_detail = core.direct_get_item_detail(sid, "200").await.unwrap();
        assert_eq!(show_detail.seasons.len(), 1);
        assert_eq!(show_detail.seasons[0].episodes.len(), 2);
        assert_eq!(show_detail.seasons[0].episodes[0].episode_no, Some(1));
        assert_eq!(show_detail.seasons[0].episodes[1].episode_no, Some(2));

        // 5. Instant Direct Playback
        let session = core.direct_resolve_playback(sid, "101").await.unwrap();
        assert!(session.via_proxy);
        assert_eq!(session.delivery_mode, "direct_play");
        assert!(session.uri.starts_with("http://127.0.0.1:") && !session.uri.contains(PLEX_SECRET));
        assert_eq!(session.external_subtitles.len(), 1);
        assert!(!session.external_subtitles[0].uri.contains(PLEX_SECRET));
        assert_eq!(session.chapters.len(), 1);
        assert_eq!(session.segments.len(), 2);

        let stream_txt = reqwest::get(&session.uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert_eq!(stream_txt, "PLEXSTREAM");
        assert_eq!(mock.stream_hits.load(Ordering::SeqCst), 1);

        let sub_txt = reqwest::get(&session.external_subtitles[0].uri)
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        assert!(sub_txt.contains("PlexSub"));
        assert_eq!(mock.subtitle_hits.load(Ordering::SeqCst), 1);

        // 6. Live writeback: timeline (playing/paused/stopped + auto-scrobble), watched, favorite
        core.direct_report_progress(sid, "101", 100_000, 1_000_000, false, false)
            .await
            .unwrap();
        core.direct_report_progress(sid, "101", 200_000, 1_000_000, true, false)
            .await
            .unwrap();
        core.direct_report_progress(sid, "101", 920_000, 1_000_000, true, true)
            .await
            .unwrap();
        assert_eq!(
            *mock.timeline_states.lock().unwrap(),
            vec!["playing", "paused", "stopped"]
        );
        assert_eq!(
            *mock.scrobble_calls.lock().unwrap(),
            vec![("101".to_string(), true)]
        );

        core.direct_set_watched(sid, "101", false).await.unwrap();
        assert_eq!(
            mock.scrobble_calls.lock().unwrap().last(),
            Some(&("101".to_string(), false))
        );

        core.direct_set_favorite(sid, "101", true).await.unwrap();
        core.direct_set_favorite(sid, "101", false).await.unwrap();
        assert_eq!(
            *mock.rate_calls.lock().unwrap(),
            vec![
                ("101".to_string(), "10".to_string()),
                ("101".to_string(), "-1".to_string())
            ]
        );
        assert!(mock.image_hits.load(Ordering::SeqCst) >= 1);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn jellyfin_admin_key_users_fallback_and_plex_ondeck_fallback_work() {
        // 1. Jellyfin admin API key: /Users/Me -> 404, falls back to /Users matching configured username
        let jf_app = Router::new()
            .without_v07_checks()
            .route("/Users/Me", get(|| async { StatusCode::NOT_FOUND }))
            .route(
                "/Users",
                get(|| async {
                    Json(serde_json::json!([
                        { "Id": "u-admin", "Name": "admin" },
                        { "Id": "u-bob", "Name": "bob" }
                    ]))
                }),
            )
            .route(
                "/Users/{uid}/Views",
                get(|AxumPath(uid): AxumPath<String>| async move {
                    assert_eq!(uid, "u-bob");
                    Json(serde_json::json!({
                        "Items": [{ "Id": "v-box", "Name": "Collections", "CollectionType": "boxsets" }]
                    }))
                }),
            );
        let jf_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let jf_base = format!("http://{}", jf_listener.local_addr().unwrap());
        tokio::spawn(async move {
            let _ = axum::serve(jf_listener, jf_app).await;
        });

        // 2. Plex legacy server: /hubs/continueWatching & /hubs/home/onDeck -> 404, falls back to /library/onDeck;
        //    parent_id browse falls back from /library/metadata/{id}/children -> /playlists/{id}/items
        let plex_app = Router::new()
            .without_v07_checks()
            .route(
                "/hubs/continueWatching",
                get(|| async { StatusCode::NOT_FOUND }),
            )
            .route("/hubs/home/onDeck", get(|| async { StatusCode::NOT_FOUND }))
            .route(
                "/library/onDeck",
                get(|| async {
                    r#"<MediaContainer size="2">
                        <Video ratingKey="301" type="movie" title="In Progress Movie" duration="7200000" viewOffset="900000" />
                        <Video ratingKey="302" type="episode" title="Next Ep" grandparentRatingKey="300" grandparentTitle="Arcane" parentIndex="1" index="3" duration="2400000" />
                    </MediaContainer>"#
                }),
            )
            .route(
                "/library/recentlyAdded",
                get(|| async { r#"<MediaContainer size="0" />"# }),
            )
            .route(
                "/library/metadata/pl-9/children",
                get(|| async { StatusCode::NOT_FOUND }),
            )
            .route(
                "/playlists/pl-9/items",
                get(|| async {
                    r#"<MediaContainer size="1" totalSize="1">
                        <Video ratingKey="401" type="movie" title="Playlist Gem" year="2020" />
                    </MediaContainer>"#
                }),
            );
        let plex_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let plex_base = format!("http://{}", plex_listener.local_addr().unwrap());
        tokio::spawn(async move {
            let _ = axum::serve(plex_listener, plex_app).await;
        });

        let dir = temp_dir("fallbacks");
        let creds = Arc::new(MemCredentials::default());
        creds.set("c1", "admin-key-1").unwrap();
        creds.set("c2", "plex-legacy-tok").unwrap();
        let core = FiraCore::open(&dir, Some(creds)).await.unwrap();

        let mut jf_opts = BTreeMap::new();
        jf_opts.insert("username".to_string(), "Bob".to_string());
        let mut jf_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Jellyfin,
            name: "Admin JF".into(),
            addresses: vec![jf_base],
            root_path: String::new(),
            credential_ref: Some("c1".into()),
            options: jf_opts,
            enabled: true,
            allow_insecure_tls: false,
        };
        jf_cfg.set_scan_mode(SourceScanMode::Direct);
        let jf_sid = core.add_source(jf_cfg).await.unwrap();
        let views = core.direct_list_libraries(jf_sid).await.unwrap();
        assert_eq!(views.len(), 1);
        assert_eq!(views[0].collection_type, "boxsets");

        let mut px_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Plex,
            name: "Legacy Plex".into(),
            addresses: vec![plex_base],
            root_path: String::new(),
            credential_ref: Some("c2".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        px_cfg.set_scan_mode(SourceScanMode::Direct);
        let px_sid = core.add_source(px_cfg).await.unwrap();

        let home = core
            .direct_get_home_sections(px_sid, Some(10))
            .await
            .unwrap();
        assert_eq!(home.continue_watching.len(), 2);
        assert_eq!(home.next_up.len(), 1);
        assert_eq!(home.next_up[0].remote_id, "302");

        let pl_page = core
            .direct_browse_items(
                px_sid,
                DirectBrowseQuery {
                    parent_id: Some("pl-9".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(pl_page.items.len(), 1);
        assert_eq!(pl_page.items[0].title, "Playlist Gem");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
