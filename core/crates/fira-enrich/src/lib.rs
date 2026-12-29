// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）在线元数据刮削引擎。
//!
//! 整合 TMDB（可选凭据）、Bangumi（动画与真人影视）、Apple iTunes Search、TVMaze、
//! AniList GraphQL 与 IMDb Suggestion 等零密钥公开元数据提供方，结合提供方级熔断器、
//! 确定性置信度打分器、跨提供方字段补全与本地 WebP 艺术图缓存，供 `fira-core` 开箱即用。

pub mod anilist;
pub mod artwork;
pub mod bangumi;
pub mod circuit;
pub mod danmaku;
pub mod fanart;
pub mod imdb;
pub mod itunes;
pub mod omdb;
pub mod scrobbler;
pub mod subtitle_search;
pub mod subtitle_translate;
pub mod tmdb;
pub mod tvdb;
pub mod tvmaze;
pub mod wikidata;

pub use anilist::{AniListClient, DEFAULT_ANILIST_API_BASE};
pub use artwork::{
    crop_right_half_to_webp, read_image_dimensions, sha256_hex, transcode_for_kind,
    transcode_to_jpeg_sized, transcode_to_webp, transcode_to_webp_rgba, ArtworkCache, ArtworkKind,
    CachedArtwork, ACTOR_AVATAR_MAX_WIDTH, BACKDROP_MAX_WIDTH, CLEARLOGO_MAX_WIDTH,
    DEFAULT_JPEG_QUALITY, DEFAULT_RIGHT_CROP_RATIO, EPISODE_STILL_MAX_WIDTH,
    LANDSCAPE_CROP_MIN_ASPECT, MAX_IMAGE_BYTES, POSTER_MAX_WIDTH, SEASON_POSTER_MAX_WIDTH,
};
pub use bangumi::{BangumiClient, BangumiEpisode, BANGUMI_USER_AGENT, DEFAULT_BANGUMI_API_BASE};
pub use circuit::{CircuitBreaker, CircuitState, DEFAULT_COOLDOWN, DEFAULT_FAILURE_THRESHOLD};
pub use danmaku::{
    compute_dandanplay_file_hash, compute_dandanplay_file_hash_from_reader, parse_bilibili_xml,
    parse_bilibili_xml_with_source, parse_danmaku_auto, parse_danmaku_json,
    parse_danmaku_json_with_source, sanitize_file_basename, serialize_bilibili_xml,
    serialize_danmaku_json, DandanplayClient, DandanplayCredentials, DanmakuComment,
    DanmakuEpisodeMatch, DanmakuMatchQuery, DanmakuMode, DanmakuProvider,
    DANDANPLAY_HASH_WINDOW_BYTES, DEFAULT_DANDANPLAY_API_BASE,
};
pub use fanart::{
    parse_movie_fanart, parse_tv_fanart, FanartArtwork, FanartClient, DEFAULT_FANART_API_BASE,
};
pub use imdb::{ImdbSuggestClient, DEFAULT_IMDB_API_BASE};
pub use itunes::{ItunesClient, DEFAULT_ITUNES_API_BASE};
pub use omdb::{parse_omdb_json, OmdbClient, OmdbMetadata, DEFAULT_OMDB_API_BASE};
pub use scrobbler::{
    BangumiScrobblerClient, BangumiWatchingAnime, ScrobbleAction, ScrobbleMediaIds,
    ScrobbleOutcome, ScrobblerProvider, SimklClient, TraktClient, TraktDeviceCode,
    TraktDevicePollResult, TraktPlaybackItem, TraktTokenResponse, WatchedHistoryEntry,
    DEFAULT_SCROBBLE_WATCHED_THRESHOLD, DEFAULT_SIMKL_API_BASE, DEFAULT_TRAKT_API_BASE,
};
pub use subtitle_search::{
    compute_opensubtitles_hash, compute_opensubtitles_hash_from_path,
    compute_opensubtitles_hash_from_reader, opensubtitles_hash_ranges, sanitize_query_text,
    DownloadedSubtitle, OpenSubtitlesClient, SubtitleProvider, SubtitleSearchHub,
    SubtitleSearchQuery, SubtitleSearchResult, DEFAULT_OPENSUBTITLES_API_BASE,
    MAX_SUBTITLE_DOWNLOAD_BYTES, OPENSUBTITLES_HASH_CHUNK_SIZE, OPENSUBTITLES_USER_AGENT,
};
pub use subtitle_translate::{
    compute_subtitle_source_hash, compute_translation_cache_key, decode_subtitle_bytes,
    extract_ass_plain_text, parse_ass, parse_srt, parse_vtt, plan_prioritized_batches,
    render_bilingual_ass, render_bilingual_srt, serialize_ass, serialize_srt, serialize_vtt,
    AssBilingualOptions, AssDialogueEvent, AssDocument, AssLine, BilingualMode, SubtitleCue,
    SubtitleDocument, SubtitleFormat, SubtitleTranslator, SubtitleTranslatorConfig,
    TranslatedBatchChunk, TranslationCacheKey, VttCue, DEFAULT_TRANSLATE_BATCH_SIZE,
    DEFAULT_TRANSLATE_CONCURRENCY,
};
pub use tmdb::{
    bayesian_image_score, extract_content_rating, parse_tmdb_detail_response, select_best_backdrop,
    select_best_clearlogo, select_best_poster, TmdbClient, TmdbDetail, TmdbDiscoverItem,
    TmdbExternalIds, TmdbImageCandidate, TmdbR18ProbeResult, TmdbVideoItem, DEFAULT_TMDB_API_BASE,
    DEFAULT_TMDB_IMAGE_BASE, FALLBACK_TMDB_API_BASE, FALLBACK_TMDB_IMAGE_BASE,
};
pub use tvdb::{
    parse_tvdb_search, parse_tvdb_series_extended, TvdbClient, TvdbSeriesDetail,
    DEFAULT_TVDB_API_BASE,
};
pub use tvmaze::{TvMazeClient, DEFAULT_TVMAZE_API_BASE};
pub use wikidata::{
    parse_sparql_qid, parse_wikidata_entity, WikidataClient, WikidataEntity,
    DEFAULT_WIKIDATA_API_BASE, DEFAULT_WIKIDATA_SPARQL_ENDPOINT,
};

use ferrous_opencc::config::BuiltinConfig;
use ferrous_opencc::OpenCC;
use fira_types::{ErrorCode, FiraError, MediaItemId, MediaKind, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::{Arc, OnceLock};
use tokio::sync::Semaphore;

/// 自动应用置信度阈值（`confidence >= 0.85` 自动写库）。
pub const AUTO_APPLY_THRESHOLD: f32 = 0.85;

/// 待人工确认队列最低置信度阈值（`0.50 <= confidence < 0.85`）。
pub const REVIEW_THRESHOLD: f32 = 0.50;

/// 跨提供方字段补全所需的最低置信度阈值。
pub const CROSS_PROVIDER_ENRICH_THRESHOLD: f32 = 0.75;

/// 进入待人工确认队列的最大候选数。
pub const MAX_REVIEW_CANDIDATES: usize = 5;

/// 批量刮削默认并发度上限。
pub const DEFAULT_CONCURRENCY: usize = 4;

/// 将本地已缓存图片（WebP / PNG / JPEG）转码为标准 JPEG 字节（供 TMM 侧车 `poster.jpg` / `fanart.jpg` 导出）。
pub fn transcode_to_jpeg(raw: &[u8]) -> Result<Vec<u8>> {
    if raw.len() >= 3 && raw[0] == 0xFF && raw[1] == 0xD8 && raw[2] == 0xFF {
        return Ok(raw.to_vec());
    }
    let img = image::load_from_memory(raw)
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("decode artwork for jpeg: {e}")))?;
    let rgb = img.to_rgb8();
    let mut out = std::io::Cursor::new(Vec::with_capacity(64 * 1024));
    rgb.write_to(&mut out, image::ImageFormat::Jpeg)
        .map_err(|e| FiraError::internal(format!("encode jpeg sidecar: {e}")))?;
    Ok(out.into_inner())
}

/// 发起元数据刮削时的本地条目查询参数。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EnrichQuery {
    /// 本机影视条目 ID。
    pub item_id: MediaItemId,
    /// 条目类型（通常为电影或剧集）。
    pub kind: MediaKind,
    /// 本地解析出的主标题。
    pub title: String,
    /// 可选原名 / 副标题。
    pub original_title: Option<String>,
    /// 可选发行/首播年份。
    pub year: Option<i32>,
    /// 是否优先检索 Bangumi（番剧库或含动漫特征时置为 `true`）。
    pub prefer_anime: bool,
    /// 嵌入式 TMDB ID（来自文件名/父目录 `{tmdb-...}` 或 NFO）。
    #[serde(default)]
    pub embedded_tmdb_id: Option<i64>,
    /// 嵌入式 IMDb ID（来自文件名/父目录 `[tt...]` 或 NFO）。
    #[serde(default)]
    pub embedded_imdb_id: Option<String>,
    /// 嵌入式 Bangumi ID（来自文件名/父目录 `{bgm-...}` 或 NFO）。
    #[serde(default)]
    pub embedded_bangumi_id: Option<i64>,
    /// 祖先目录融合出的备选片名提示。
    #[serde(default)]
    pub folder_title_hint: Option<String>,
    /// 季号提示（如有）。
    #[serde(default)]
    pub season_hint: Option<u32>,
}

impl Default for EnrichQuery {
    fn default() -> Self {
        Self {
            item_id: MediaItemId(0),
            kind: MediaKind::Movie,
            title: String::new(),
            original_title: None,
            year: None,
            prefer_anime: false,
            embedded_tmdb_id: None,
            embedded_imdb_id: None,
            embedded_bangumi_id: None,
            folder_title_hint: None,
            season_hint: None,
        }
    }
}

/// 单个提供方返回的未打分标准化候选。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichMatch {
    /// 提供方标识（`tmdb` / `bangumi` / `itunes` / `tvmaze` / `anilist` / `imdb`）。
    pub provider: String,
    /// 提供方内部唯一 ID。
    pub provider_id: String,
    /// 标准化主标题（优先中文译名）。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 远端海报图片 URL。
    pub poster_url: Option<String>,
    /// 远端横幅剧照 URL。
    pub backdrop_url: Option<String>,
}

/// 经置信度打分后的刮削候选。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichCandidate {
    /// 提供方标识（`tmdb` / `bangumi` / `itunes` / `tvmaze` / `anilist` / `imdb`）。
    pub provider: String,
    /// 提供方内部唯一 ID。
    pub provider_id: String,
    /// 标准化主标题。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 远端海报图片 URL。
    pub poster_url: Option<String>,
    /// 远端横幅剧照 URL。
    pub backdrop_url: Option<String>,
    /// 匹配置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

impl EnrichCandidate {
    /// 由原始 [`EnrichMatch`] 与置信度构造候选。
    pub fn from_match(matched: EnrichMatch, confidence: f32) -> Self {
        Self {
            provider: matched.provider,
            provider_id: matched.provider_id,
            title: matched.title,
            original_title: matched.original_title,
            year: matched.year,
            overview: matched.overview,
            rating: matched.rating,
            poster_url: matched.poster_url,
            backdrop_url: matched.backdrop_url,
            confidence: confidence.clamp(0.0, 1.0),
        }
    }
}

/// 单条刮削任务的最终决策结果。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum EnrichOutcome {
    /// 高置信度（`>= 0.85`），可直接自动应用。
    AutoApplied(EnrichCandidate),
    /// 中等置信度（`0.50..0.85`），写入待人工确认队列（最多 5 条）。
    PendingReview(Vec<EnrichCandidate>),
    /// 无达到阈值的候选结果。
    NoMatch,
}

/// 单集元数据（分集标题、分集剧情简介、剧照 URL、评分与时长）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EpisodeMatch {
    /// 季号（0 表示特别篇 / Specials）。
    pub season_no: u32,
    /// 集号（从 1 开始）。
    pub episode_no: u32,
    /// 分集标题（优先中文）。
    pub title: Option<String>,
    /// 分集原名（可选）。
    pub original_title: Option<String>,
    /// 分集具体剧情简介。
    pub overview: Option<String>,
    /// 分集 16:9 剧照 URL。
    pub still_url: Option<String>,
    /// 分集评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 分集参考时长（毫秒）。
    pub duration_ms: Option<u64>,
}

/// 本地艺术图下载缓存结果（含真实像素宽高，供客户端自适应裁剪）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadedArtwork {
    /// 已缓存的本地海报路径。
    pub poster_path: Option<PathBuf>,
    /// 已缓存海报宽度（像素）。
    #[serde(default)]
    pub poster_width: Option<u32>,
    /// 已缓存海报高度（像素）。
    #[serde(default)]
    pub poster_height: Option<u32>,
    /// 已缓存的本地横幅剧照路径。
    pub backdrop_path: Option<PathBuf>,
}

/// 批量刮削中单个条目的输出。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BatchEnrichItem {
    /// 对应条目 ID。
    pub item_id: MediaItemId,
    /// 刮削决策结果。
    pub outcome: EnrichOutcome,
}

/// 元数据刮削统一服务（可廉价克隆并在异步任务间共享）。
#[derive(Clone)]
pub struct EnrichService {
    inner: Arc<EnrichServiceInner>,
}

struct EnrichServiceInner {
    tmdb: TmdbClient,
    bangumi: BangumiClient,
    itunes: ItunesClient,
    tvmaze: TvMazeClient,
    anilist: AniListClient,
    imdb: ImdbSuggestClient,
    tmdb_breaker: Arc<CircuitBreaker>,
    bangumi_breaker: Arc<CircuitBreaker>,
    itunes_breaker: Arc<CircuitBreaker>,
    tvmaze_breaker: Arc<CircuitBreaker>,
    anilist_breaker: Arc<CircuitBreaker>,
    imdb_breaker: Arc<CircuitBreaker>,
    artwork: ArtworkCache,
    semaphore: Semaphore,
    max_concurrency: usize,
}

impl std::fmt::Debug for EnrichService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("EnrichService")
            .field("tmdb", &self.inner.tmdb)
            .field("bangumi", &self.inner.bangumi)
            .field("itunes", &self.inner.itunes)
            .field("tvmaze", &self.inner.tvmaze)
            .field("anilist", &self.inner.anilist)
            .field("imdb", &self.inner.imdb)
            .field("tmdb_state", &self.inner.tmdb_breaker.state())
            .field("bangumi_state", &self.inner.bangumi_breaker.state())
            .field("itunes_state", &self.inner.itunes_breaker.state())
            .field("tvmaze_state", &self.inner.tvmaze_breaker.state())
            .field("anilist_state", &self.inner.anilist_breaker.state())
            .field("imdb_state", &self.inner.imdb_breaker.state())
            .field("artwork_root", &self.inner.artwork.root())
            .finish()
    }
}

fn default_itunes_client() -> ItunesClient {
    match ItunesClient::new() {
        Ok(client) => client,
        Err(_) => ItunesClient::disabled(),
    }
}

fn default_tvmaze_client() -> TvMazeClient {
    match TvMazeClient::new() {
        Ok(client) => client,
        Err(_) => TvMazeClient::disabled(),
    }
}

fn default_anilist_client() -> AniListClient {
    match AniListClient::new() {
        Ok(client) => client,
        Err(_) => AniListClient::disabled(),
    }
}

fn default_imdb_client() -> ImdbSuggestClient {
    match ImdbSuggestClient::new() {
        Ok(client) => client,
        Err(_) => ImdbSuggestClient::disabled(),
    }
}

impl EnrichService {
    /// 使用默认熔断器（阈值 3、冷却 60 秒）与默认并发上限（4）创建服务。
    ///
    /// 自动启用内置的 4 个零密钥公开元数据提供方（iTunes、TVMaze、AniList、IMDb Suggestion），
    /// 无需任何 API Key 即可开箱即用。
    pub fn new(tmdb: TmdbClient, bangumi: BangumiClient, artwork: ArtworkCache) -> Self {
        Self::with_breakers(
            tmdb,
            bangumi,
            CircuitBreaker::with_defaults("tmdb"),
            CircuitBreaker::with_defaults("bangumi"),
            artwork,
            DEFAULT_CONCURRENCY,
        )
    }

    /// 使用自定义熔断策略与并发上限创建服务（同时自动初始化内置零密钥提供方）。
    pub fn with_breakers(
        tmdb: TmdbClient,
        bangumi: BangumiClient,
        tmdb_breaker: CircuitBreaker,
        bangumi_breaker: CircuitBreaker,
        artwork: ArtworkCache,
        max_concurrency: usize,
    ) -> Self {
        let concurrency = max_concurrency.max(1);
        Self {
            inner: Arc::new(EnrichServiceInner {
                tmdb,
                bangumi,
                itunes: default_itunes_client(),
                tvmaze: default_tvmaze_client(),
                anilist: default_anilist_client(),
                imdb: default_imdb_client(),
                tmdb_breaker: Arc::new(tmdb_breaker),
                bangumi_breaker: Arc::new(bangumi_breaker),
                itunes_breaker: Arc::new(CircuitBreaker::with_defaults("itunes")),
                tvmaze_breaker: Arc::new(CircuitBreaker::with_defaults("tvmaze")),
                anilist_breaker: Arc::new(CircuitBreaker::with_defaults("anilist")),
                imdb_breaker: Arc::new(CircuitBreaker::with_defaults("imdb")),
                artwork,
                semaphore: Semaphore::new(concurrency),
                max_concurrency: concurrency,
            }),
        }
    }

    /// 显式指定全部 6 个元数据提供方客户端并创建服务（便于离线测试与自定义端点）。
    pub fn with_all_clients(
        tmdb: TmdbClient,
        bangumi: BangumiClient,
        itunes: ItunesClient,
        tvmaze: TvMazeClient,
        anilist: AniListClient,
        imdb: ImdbSuggestClient,
        artwork: ArtworkCache,
    ) -> Self {
        Self {
            inner: Arc::new(EnrichServiceInner {
                tmdb,
                bangumi,
                itunes,
                tvmaze,
                anilist,
                imdb,
                tmdb_breaker: Arc::new(CircuitBreaker::with_defaults("tmdb")),
                bangumi_breaker: Arc::new(CircuitBreaker::with_defaults("bangumi")),
                itunes_breaker: Arc::new(CircuitBreaker::with_defaults("itunes")),
                tvmaze_breaker: Arc::new(CircuitBreaker::with_defaults("tvmaze")),
                anilist_breaker: Arc::new(CircuitBreaker::with_defaults("anilist")),
                imdb_breaker: Arc::new(CircuitBreaker::with_defaults("imdb")),
                artwork,
                semaphore: Semaphore::new(DEFAULT_CONCURRENCY),
                max_concurrency: DEFAULT_CONCURRENCY,
            }),
        }
    }

    /// 替换 iTunes 客户端（链式构造，便于离线测试或禁用）。
    pub fn with_itunes(self, itunes: ItunesClient) -> Self {
        self.rebuild_with(|inner| inner.itunes = itunes)
    }

    /// 替换 TVMaze 客户端（链式构造，便于离线测试或禁用）。
    pub fn with_tvmaze(self, tvmaze: TvMazeClient) -> Self {
        self.rebuild_with(|inner| inner.tvmaze = tvmaze)
    }

    /// 替换 AniList 客户端（链式构造，便于离线测试或禁用）。
    pub fn with_anilist(self, anilist: AniListClient) -> Self {
        self.rebuild_with(|inner| inner.anilist = anilist)
    }

    /// 替换 IMDb Suggestion 客户端（链式构造，便于离线测试或禁用）。
    pub fn with_imdb(self, imdb: ImdbSuggestClient) -> Self {
        self.rebuild_with(|inner| inner.imdb = imdb)
    }

    /// 禁用所有内置零密钥附加提供方（iTunes / TVMaze / AniList / IMDb），仅保留 TMDB 与 Bangumi。
    pub fn without_keyless_providers(self) -> Self {
        self.rebuild_with(|inner| {
            inner.itunes = ItunesClient::disabled();
            inner.tvmaze = TvMazeClient::disabled();
            inner.anilist = AniListClient::disabled();
            inner.imdb = ImdbSuggestClient::disabled();
        })
    }

    fn rebuild_with(self, mutate: impl FnOnce(&mut EnrichServiceInner)) -> Self {
        let mut next = EnrichServiceInner {
            tmdb: self.inner.tmdb.clone(),
            bangumi: self.inner.bangumi.clone(),
            itunes: self.inner.itunes.clone(),
            tvmaze: self.inner.tvmaze.clone(),
            anilist: self.inner.anilist.clone(),
            imdb: self.inner.imdb.clone(),
            tmdb_breaker: Arc::clone(&self.inner.tmdb_breaker),
            bangumi_breaker: Arc::clone(&self.inner.bangumi_breaker),
            itunes_breaker: Arc::clone(&self.inner.itunes_breaker),
            tvmaze_breaker: Arc::clone(&self.inner.tvmaze_breaker),
            anilist_breaker: Arc::clone(&self.inner.anilist_breaker),
            imdb_breaker: Arc::clone(&self.inner.imdb_breaker),
            artwork: self.inner.artwork.clone(),
            semaphore: Semaphore::new(self.inner.max_concurrency),
            max_concurrency: self.inner.max_concurrency,
        };
        mutate(&mut next);
        Self {
            inner: Arc::new(next),
        }
    }

    /// 获取 TMDB 熔断器引用。
    pub fn tmdb_breaker(&self) -> &CircuitBreaker {
        &self.inner.tmdb_breaker
    }

    /// 获取 Bangumi 熔断器引用。
    pub fn bangumi_breaker(&self) -> &CircuitBreaker {
        &self.inner.bangumi_breaker
    }

    /// 获取 iTunes 熔断器引用。
    pub fn itunes_breaker(&self) -> &CircuitBreaker {
        &self.inner.itunes_breaker
    }

    /// 获取 TVMaze 熔断器引用。
    pub fn tvmaze_breaker(&self) -> &CircuitBreaker {
        &self.inner.tvmaze_breaker
    }

    /// 获取 AniList 熔断器引用。
    pub fn anilist_breaker(&self) -> &CircuitBreaker {
        &self.inner.anilist_breaker
    }

    /// 获取 IMDb 熔断器引用。
    pub fn imdb_breaker(&self) -> &CircuitBreaker {
        &self.inner.imdb_breaker
    }

    /// 获取本地艺术图缓存引用。
    pub fn artwork(&self) -> &ArtworkCache {
        &self.inner.artwork
    }

    /// 获取 TMDB 客户端引用。
    pub fn tmdb(&self) -> &TmdbClient {
        &self.inner.tmdb
    }

    /// 获取 Bangumi 客户端引用。
    pub fn bangumi(&self) -> &BangumiClient {
        &self.inner.bangumi
    }

    /// 获取 iTunes 客户端引用。
    pub fn itunes(&self) -> &ItunesClient {
        &self.inner.itunes
    }

    /// 获取 TVMaze 客户端引用。
    pub fn tvmaze(&self) -> &TvMazeClient {
        &self.inner.tvmaze
    }

    /// 获取 AniList 客户端引用。
    pub fn anilist(&self) -> &AniListClient {
        &self.inner.anilist
    }

    /// 获取 IMDb Suggestion 客户端引用。
    pub fn imdb(&self) -> &ImdbSuggestClient {
        &self.inner.imdb
    }

    /// 按显式指定的外部提供方与 ID（`tmdb` / `bangumi` / `imdb` / `tvmaze` / `itunes` / `anilist`）直接精确拉取元数据。
    pub async fn lookup_by_provider_id(
        &self,
        kind: MediaKind,
        provider: &str,
        provider_id: &str,
    ) -> Result<Option<EnrichMatch>> {
        let _permit = self
            .inner
            .semaphore
            .acquire()
            .await
            .map_err(|_| FiraError::internal("enrich concurrency semaphore closed"))?;
        self.lookup_by_provider_id_inner(kind, provider, provider_id)
            .await
    }

    async fn lookup_by_provider_id_inner(
        &self,
        kind: MediaKind,
        provider: &str,
        provider_id: &str,
    ) -> Result<Option<EnrichMatch>> {
        let prov = provider.trim().to_ascii_lowercase();
        let pid = provider_id.trim();
        if pid.is_empty() {
            return Ok(None);
        }

        match prov.as_str() {
            "tmdb" => {
                let id = pid.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid TMDB ID '{pid}': expected numeric ID"))
                })?;
                if !self.inner.tmdb.is_configured() {
                    return Err(FiraError::new(
                        ErrorCode::Auth,
                        "TMDB API key is not configured",
                    ));
                }
                self.inner.tmdb.fetch_by_id(kind, id).await
            }
            "bangumi" | "bgm" => {
                let id = pid.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid Bangumi ID '{pid}': expected numeric ID"))
                })?;
                self.inner.bangumi.fetch_subject(id).await
            }
            "imdb" => {
                let normalized = if pid.to_ascii_lowercase().starts_with("tt") {
                    pid.to_ascii_lowercase()
                } else {
                    return Err(FiraError::invalid(format!(
                        "invalid IMDb ID '{pid}': expected tt... format"
                    )));
                };
                if self.inner.tmdb.is_configured() {
                    if let Ok(Some(found)) =
                        self.inner.tmdb.find_by_imdb_id(kind, &normalized).await
                    {
                        return Ok(Some(found));
                    }
                }
                if self.inner.imdb.is_enabled() {
                    let hits = self.inner.imdb.search(kind, &normalized).await?;
                    if let Some(exact) = hits
                        .into_iter()
                        .find(|m| m.provider_id.eq_ignore_ascii_case(&normalized))
                    {
                        return Ok(Some(exact));
                    }
                    // Try opposite kind in case IMDb qid differs (e.g. tvMiniSeries / tvMovie)
                    let alt_kind = if matches!(kind, MediaKind::Series) {
                        MediaKind::Movie
                    } else {
                        MediaKind::Series
                    };
                    let alt_hits = self.inner.imdb.search(alt_kind, &normalized).await?;
                    if let Some(exact) = alt_hits
                        .into_iter()
                        .find(|m| m.provider_id.eq_ignore_ascii_case(&normalized))
                    {
                        return Ok(Some(exact));
                    }
                }
                Ok(None)
            }
            "tvmaze" => {
                let id = pid.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid TVMaze ID '{pid}': expected numeric ID"))
                })?;
                lookup_tvmaze_by_id(id).await
            }
            "itunes" => {
                let id = pid.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid iTunes ID '{pid}': expected numeric ID"))
                })?;
                lookup_itunes_by_id(id).await
            }
            "anilist" => {
                let id = pid.parse::<i64>().map_err(|_| {
                    FiraError::invalid(format!("invalid AniList ID '{pid}': expected numeric ID"))
                })?;
                lookup_anilist_by_id(id).await
            }
            other => Err(FiraError::invalid(format!(
                "unsupported manual match provider '{other}' (expected tmdb|imdb|bangumi|tvmaze|itunes|anilist)"
            ))),
        }
    }

    /// 实时只读多提供方候选检索（供 Fix Match / Match Workbench 使用，绝不写入数据库且保留低置信度候选）。
    ///
    /// `provider`: `None` / `Some("all")` 并发检索当前类型全部已启用提供方；
    /// 指定 `"tmdb"` / `"bangumi"` / `"itunes"` / `"tvmaze"` / `"anilist"` / `"imdb"` 时仅查询该提供方。
    pub async fn search_candidates(
        &self,
        query: &str,
        year: Option<i32>,
        kind: MediaKind,
        provider: Option<&str>,
        limit: usize,
    ) -> Result<Vec<EnrichCandidate>> {
        let _permit = self
            .inner
            .semaphore
            .acquire()
            .await
            .map_err(|_| FiraError::internal("enrich concurrency semaphore closed"))?;

        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let (primary_title, secondary_title) = split_bilingual_query(trimmed);
        let is_series = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let enrich_query = EnrichQuery {
            item_id: MediaItemId(0),
            kind,
            title: primary_title,
            original_title: secondary_title,
            year,
            prefer_anime: contains_kana(trimmed),
            ..Default::default()
        };

        let prov = provider
            .map(|p| p.trim().to_ascii_lowercase())
            .filter(|p| !p.is_empty() && p != "all");

        let mut raw_matches: Vec<EnrichMatch> = Vec::new();
        match prov.as_deref() {
            Some("tmdb") => {
                if self.inner.tmdb.is_configured() {
                    raw_matches.extend(self.fetch_tmdb(&enrich_query).await);
                }
            }
            Some("bangumi") | Some("bgm") => {
                raw_matches.extend(self.fetch_bangumi(&enrich_query, &[2, 6]).await);
            }
            Some("itunes") => {
                raw_matches.extend(self.fetch_itunes(&enrich_query).await);
            }
            Some("tvmaze") => {
                raw_matches.extend(self.fetch_tvmaze(&enrich_query).await);
            }
            Some("anilist") => {
                raw_matches.extend(self.fetch_anilist(&enrich_query).await);
            }
            Some("imdb") => {
                raw_matches.extend(self.fetch_imdb(&enrich_query).await);
            }
            Some(other) => {
                return Err(FiraError::invalid(format!(
                    "unsupported search provider '{other}' (expected all|tmdb|bangumi|itunes|tvmaze|anilist|imdb)"
                )));
            }
            None => {
                let has_cjk = contains_cjk(&enrich_query.title)
                    || enrich_query
                        .original_title
                        .as_deref()
                        .is_some_and(contains_cjk);
                let (tmdb_hits, bgm_hits, itunes_hits, tvmaze_hits, ani_hits, imdb_hits) = tokio::join!(
                    async {
                        if self.inner.tmdb.is_configured() {
                            self.fetch_tmdb(&enrich_query).await
                        } else {
                            Vec::new()
                        }
                    },
                    self.fetch_bangumi(&enrich_query, &[2, 6]),
                    self.fetch_itunes(&enrich_query),
                    async {
                        if is_series {
                            self.fetch_tvmaze(&enrich_query).await
                        } else {
                            Vec::new()
                        }
                    },
                    async {
                        if is_series || has_cjk {
                            self.fetch_anilist(&enrich_query).await
                        } else {
                            Vec::new()
                        }
                    },
                    self.fetch_imdb(&enrich_query)
                );
                raw_matches.extend(tmdb_hits);
                raw_matches.extend(bgm_hits);
                raw_matches.extend(itunes_hits);
                raw_matches.extend(tvmaze_hits);
                raw_matches.extend(ani_hits);
                raw_matches.extend(imdb_hits);
            }
        }

        let max_items = limit.clamp(1, 50);
        let mut seen: HashSet<(String, String)> = HashSet::new();
        let mut scored: Vec<EnrichCandidate> = Vec::new();
        for m in raw_matches {
            if !seen.insert((m.provider.clone(), m.provider_id.clone())) {
                continue;
            }
            let conf = score_candidate(&enrich_query, &m);
            scored.push(EnrichCandidate::from_match(m, conf));
        }

        sort_scored_candidates(&enrich_query, &mut scored);
        scored.truncate(max_items);
        Ok(scored)
    }

    /// 对单个影视条目执行多阶段多提供方并发刮削、置信度决策与跨提供方字段补全。
    ///
    /// 多阶段回退链：
    /// 1. 嵌入式精确外部 ID（TMDB / Bangumi / IMDb）；
    /// 2. 主标题 + 次标题并发检索（TMDB 电影未命中时自动回退零密钥 iTunes / IMDb / Bangumi）；
    /// 3. 祖先目录名 `folder_title_hint` 回退检索；
    /// 4. 去副标题（截断 `：` / `:` 后缀）模糊回退检索。
    pub async fn enrich_one(&self, query: &EnrichQuery) -> Result<EnrichOutcome> {
        let _permit = self
            .inner
            .semaphore
            .acquire()
            .await
            .map_err(|_| FiraError::internal("enrich concurrency semaphore closed"))?;

        // Stage 1: 嵌入式外部 ID 精确命中（confidence = 1.0）
        if let Some(tid) = query.embedded_tmdb_id.filter(|&id| id > 0) {
            if self.inner.tmdb.is_configured() {
                if let Ok(Some(matched)) = self.inner.tmdb.fetch_by_id(query.kind, tid).await {
                    return Ok(EnrichOutcome::AutoApplied(EnrichCandidate::from_match(
                        matched, 1.0,
                    )));
                }
            }
        }
        if let Some(bid) = query.embedded_bangumi_id.filter(|&id| id > 0) {
            if self.inner.bangumi.is_enabled() {
                if let Ok(Some(matched)) = self.inner.bangumi.fetch_subject(bid).await {
                    return Ok(EnrichOutcome::AutoApplied(EnrichCandidate::from_match(
                        matched, 1.0,
                    )));
                }
            }
        }
        if let Some(ref iid) = query.embedded_imdb_id {
            if !iid.trim().is_empty() {
                if let Ok(Some(matched)) = self
                    .lookup_by_provider_id_inner(query.kind, "imdb", iid)
                    .await
                {
                    return Ok(EnrichOutcome::AutoApplied(EnrichCandidate::from_match(
                        matched, 1.0,
                    )));
                }
            }
        }

        let search_title = query.title.trim();
        if search_title.is_empty() {
            return Ok(EnrichOutcome::NoMatch);
        }

        // Stage 2: 主标题 + 次标题并发检索
        let mut raw_matches = self.query_providers_for(query).await;

        // Stage 3: 若未达到自动应用阈值且存在不同的目录名提示，用目录名补查一轮
        if best_score(query, &raw_matches) < AUTO_APPLY_THRESHOLD {
            if let Some(folder_hint) =
                query
                    .folder_title_hint
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| {
                        !s.is_empty()
                            && !s.eq_ignore_ascii_case(search_title)
                            && !query
                                .original_title
                                .as_deref()
                                .is_some_and(|o| o.trim().eq_ignore_ascii_case(s))
                    })
            {
                let mut folder_query = query.clone();
                folder_query.title = folder_hint.to_string();
                raw_matches.extend(self.query_providers_for(&folder_query).await);
            }
        }

        // Stage 4: 若仍未达到自动应用阈值且片名含副标题分隔符（`：`/`:`/` - `），截断副标题补查
        if best_score(query, &raw_matches) < AUTO_APPLY_THRESHOLD {
            if let Some(base_title) = strip_colon_subtitle(search_title) {
                let mut stripped_query = query.clone();
                stripped_query.title = base_title;
                raw_matches.extend(self.query_providers_for(&stripped_query).await);
            }
        }

        let outcome = classify_matches(query, raw_matches.clone());

        // 若中文番剧已由 Bangumi 命中但尚缺 16:9 横幅剧照，用发现的原名（如日文名）补查一次 AniList。
        if let EnrichOutcome::AutoApplied(ref winner) = outcome {
            if winner.backdrop_url.is_none()
                && self.inner.anilist.is_enabled()
                && (query.prefer_anime || winner.provider == "bangumi")
            {
                if let Some(orig) = winner
                    .original_title
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    let already_searched_orig = orig.eq_ignore_ascii_case(search_title)
                        || query
                            .original_title
                            .as_deref()
                            .is_some_and(|q_orig| q_orig.trim().eq_ignore_ascii_case(orig));
                    if !already_searched_orig {
                        let extra = self.fetch_anilist_keyword(orig).await;
                        if !extra.is_empty() {
                            raw_matches.extend(extra);
                            return Ok(classify_matches(query, raw_matches));
                        }
                    }
                }
            }
        }

        Ok(outcome)
    }

    async fn query_providers_for(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        let search_title = query.title.trim();
        let is_series = matches!(
            query.kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let has_cjk_or_anime_signal = query.prefer_anime
            || contains_cjk(search_title)
            || query.original_title.as_deref().is_some_and(contains_cjk);

        let mut raw_matches: Vec<EnrichMatch> = Vec::new();

        if self.inner.tmdb.is_configured() {
            if query.prefer_anime && !is_series {
                let (bgm_hits, ani_hits) =
                    tokio::join!(self.fetch_bangumi(query, &[2]), self.fetch_anilist(query));
                raw_matches.extend(bgm_hits);
                raw_matches.extend(ani_hits);
                if best_score(query, &raw_matches) < AUTO_APPLY_THRESHOLD {
                    raw_matches.extend(self.fetch_tmdb(query).await);
                }
            } else if is_series {
                let (tmdb_hits, bgm_hits) =
                    tokio::join!(self.fetch_tmdb(query), self.fetch_bangumi(query, &[2, 6]));
                raw_matches.extend(tmdb_hits);
                raw_matches.extend(bgm_hits);

                let best = best_score(query, &raw_matches);
                let missing_backdrop = raw_matches.iter().all(|m| m.backdrop_url.is_none());
                if best < AUTO_APPLY_THRESHOLD || (query.prefer_anime && missing_backdrop) {
                    let (tvmaze_hits, ani_hits, itunes_hits) = tokio::join!(
                        self.fetch_tvmaze(query),
                        self.fetch_anilist(query),
                        self.fetch_itunes(query)
                    );
                    raw_matches.extend(tvmaze_hits);
                    raw_matches.extend(ani_hits);
                    raw_matches.extend(itunes_hits);
                }
            } else {
                raw_matches.extend(self.fetch_tmdb(query).await);
                // 修复：电影在已配置 TMDB 但未达自动匹配阈值（或空结果）时，自动回退至零密钥提供方
                if best_score(query, &raw_matches) < AUTO_APPLY_THRESHOLD {
                    let (itunes_hits, imdb_hits, bgm_hits, ani_hits) = tokio::join!(
                        self.fetch_itunes(query),
                        self.fetch_imdb(query),
                        self.fetch_bangumi(query, &[2, 6]),
                        async {
                            if has_cjk_or_anime_signal {
                                self.fetch_anilist(query).await
                            } else {
                                Vec::new()
                            }
                        }
                    );
                    raw_matches.extend(itunes_hits);
                    raw_matches.extend(imdb_hits);
                    raw_matches.extend(bgm_hits);
                    raw_matches.extend(ani_hits);
                }
            }
        } else if is_series {
            let (tvmaze_hits, itunes_hits, bgm_hits, ani_hits, imdb_hits) = tokio::join!(
                self.fetch_tvmaze(query),
                self.fetch_itunes(query),
                self.fetch_bangumi(query, &[2, 6]),
                self.fetch_anilist(query),
                self.fetch_imdb(query)
            );
            raw_matches.extend(tvmaze_hits);
            raw_matches.extend(itunes_hits);
            raw_matches.extend(bgm_hits);
            raw_matches.extend(ani_hits);
            raw_matches.extend(imdb_hits);
        } else {
            let (itunes_hits, imdb_hits, bgm_hits, ani_hits) = tokio::join!(
                self.fetch_itunes(query),
                self.fetch_imdb(query),
                self.fetch_bangumi(query, &[2, 6]),
                async {
                    if has_cjk_or_anime_signal {
                        self.fetch_anilist(query).await
                    } else {
                        Vec::new()
                    }
                }
            );
            raw_matches.extend(itunes_hits);
            raw_matches.extend(imdb_hits);
            raw_matches.extend(bgm_hits);
            raw_matches.extend(ani_hits);
        }

        raw_matches
    }

    /// 批量并发刮削（受内部 `Semaphore` 并发度控制，返回顺序与输入一致）。
    pub async fn enrich_batch(&self, queries: Vec<EnrichQuery>) -> Vec<BatchEnrichItem> {
        let total = queries.len();
        let mut results: Vec<Option<BatchEnrichItem>> = vec![None; total];
        let mut set = tokio::task::JoinSet::new();

        for (idx, query) in queries.into_iter().enumerate() {
            let svc = self.clone();
            set.spawn(async move {
                let item_id = query.item_id;
                let outcome = match svc.enrich_one(&query).await {
                    Ok(out) => out,
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_enrich",
                            item_id = %item_id,
                            error = %err,
                            "enrich_one failed in batch"
                        );
                        EnrichOutcome::NoMatch
                    }
                };
                (idx, BatchEnrichItem { item_id, outcome })
            });
        }

        while let Some(joined) = set.join_next().await {
            if let Ok((idx, item)) = joined {
                if let Some(slot) = results.get_mut(idx) {
                    *slot = Some(item);
                }
            }
        }

        results.into_iter().flatten().collect()
    }

    /// 为指定剧集拉取全部单集标题、分集剧情简介（overview）与剧照 URL。
    ///
    /// 级联策略：TMDB（若已配置 Key 且有 `tmdb_id`）→ Bangumi（零 Key 中文番剧/剧集分集简介）→
    /// TVMaze（零 Key 全剧集分集剧情与 16:9 剧照），并自动跨源补齐缺失字段。
    #[allow(clippy::too_many_arguments)]
    pub async fn fetch_series_episodes(
        &self,
        tmdb_id: Option<i64>,
        bangumi_id: Option<i64>,
        tvmaze_id: Option<i64>,
        series_title: &str,
        original_title: Option<&str>,
        seasons: &[u32],
        prefer_anime: bool,
    ) -> Vec<EpisodeMatch> {
        use std::collections::BTreeMap;
        let mut by_key: BTreeMap<(u32, u32), EpisodeMatch> = BTreeMap::new();

        let merge_list = |map: &mut BTreeMap<(u32, u32), EpisodeMatch>, list: Vec<EpisodeMatch>| {
            for ep in list {
                let key = (ep.season_no, ep.episode_no);
                map.entry(key)
                    .and_modify(|existing| {
                        if existing.title.as_deref().is_none_or(str::is_empty) {
                            existing.title = ep.title.clone();
                        }
                        if existing.original_title.as_deref().is_none_or(str::is_empty) {
                            existing.original_title = ep.original_title.clone();
                        }
                        if existing.overview.as_deref().is_none_or(str::is_empty) {
                            existing.overview = ep.overview.clone();
                        }
                        if existing.still_url.as_deref().is_none_or(str::is_empty) {
                            existing.still_url = ep.still_url.clone();
                        }
                        if existing.rating.is_none() {
                            existing.rating = ep.rating;
                        }
                        if existing.duration_ms.is_none() {
                            existing.duration_ms = ep.duration_ms;
                        }
                    })
                    .or_insert(ep);
            }
        };

        // 1. TMDB（若有 Key：优先用已知 tmdb_id，否则按剧名反查 TMDB TV ID 后按季拉取完整中文分集剧情与剧照）
        if self.inner.tmdb.is_configured() {
            let mut resolved_tmdb_id = tmdb_id.filter(|&id| id > 0);
            if resolved_tmdb_id.is_none() {
                for kw in [Some(series_title), original_title].into_iter().flatten() {
                    let kw = kw.trim();
                    if kw.is_empty() {
                        continue;
                    }
                    if let Ok(hits) = self.inner.tmdb.search(MediaKind::Series, kw, None).await {
                        if let Some(first) = hits.first() {
                            resolved_tmdb_id = first.provider_id.parse::<i64>().ok();
                            if resolved_tmdb_id.is_some() {
                                break;
                            }
                        }
                    }
                }
            }
            if let Some(tid) = resolved_tmdb_id {
                let mut uniq_seasons: Vec<u32> = if seasons.is_empty() {
                    vec![1]
                } else {
                    seasons.to_vec()
                };
                uniq_seasons.sort_unstable();
                uniq_seasons.dedup();
                for s in uniq_seasons.into_iter().take(12) {
                    if let Ok(eps) = self.inner.tmdb.fetch_season_episodes(tid, s).await {
                        merge_list(&mut by_key, eps);
                    }
                }
            }
        }

        // 2. Bangumi（免 Key，提供中文番剧/亚洲剧集分集标题与详细剧情 desc）
        let mut resolved_bgm_id = bangumi_id.filter(|&id| id > 0);
        if resolved_bgm_id.is_none()
            && by_key.is_empty()
            && prefer_anime
            && self.inner.bangumi.is_enabled()
        {
            if let Ok(hits) = self.inner.bangumi.search(series_title, true, 3).await {
                if let Some(first) = hits.first() {
                    resolved_bgm_id = first.provider_id.parse::<i64>().ok();
                }
            }
        }
        if let Some(bid) = resolved_bgm_id {
            if self.inner.bangumi.is_enabled() {
                if let Ok(eps) = self.inner.bangumi.fetch_episodes(bid).await {
                    merge_list(&mut by_key, eps);
                }
            }
        }

        // 3. TVMaze（免 Key，补全欧美/多季剧集分集剧情与 16:9 剧照）
        let need_tvmaze = by_key.is_empty()
            || by_key.values().all(|e| e.overview.is_none())
            || by_key.values().all(|e| e.still_url.is_none());
        if need_tvmaze && self.inner.tvmaze.is_enabled() {
            let mut resolved_tvmaze_id = tvmaze_id.filter(|&id| id > 0);
            if resolved_tvmaze_id.is_none() {
                let candidates = [original_title, Some(series_title)];
                for kw in candidates.into_iter().flatten() {
                    let kw = kw.trim();
                    if kw.is_empty() {
                        continue;
                    }
                    if let Ok(hits) = self.inner.tvmaze.search_shows(kw).await {
                        if let Some(first) = hits.first() {
                            resolved_tvmaze_id = first.provider_id.parse::<i64>().ok();
                            if resolved_tvmaze_id.is_some() {
                                break;
                            }
                        }
                    }
                }
            }
            if let Some(show_id) = resolved_tvmaze_id {
                if let Ok(eps) = self.inner.tvmaze.fetch_episodes(show_id).await {
                    merge_list(&mut by_key, eps);
                }
            }
        }

        by_key.into_values().collect()
    }

    /// 并发下载单张剧照并缓存到本地（JPEG Q84，宽度上限 780px，供分集 16:9 剧照使用）。
    pub async fn download_episode_still(&self, still_url: &str) -> Option<PathBuf> {
        let trimmed = still_url.trim();
        if trimmed.is_empty() {
            return None;
        }
        self.inner
            .artwork
            .fetch_and_cache(ArtworkKind::EpisodeStill, trimmed)
            .await
            .ok()
    }

    /// 下载并缓存透明台标 ClearLogo（无损 RGBA WebP，保留 Alpha 通道，宽度上限 500px）。
    pub async fn download_clearlogo(&self, logo_url: &str) -> Option<PathBuf> {
        let trimmed = logo_url.trim();
        if trimmed.is_empty() {
            return None;
        }
        self.inner
            .artwork
            .fetch_and_cache(ArtworkKind::ClearLogo, trimmed)
            .await
            .ok()
    }

    /// 并发下载海报与横幅剧照并按类型转码写入本地缓存（同时返回海报真实像素尺寸）。
    pub async fn download_artwork(
        &self,
        poster_url: Option<&str>,
        backdrop_url: Option<&str>,
    ) -> DownloadedArtwork {
        let poster_fut = async {
            let url = poster_url?.trim();
            if url.is_empty() {
                return None;
            }
            match self
                .inner
                .artwork
                .fetch_and_cache_with_dimensions(ArtworkKind::Poster, url)
                .await
            {
                Ok(cached) => Some(cached),
                Err(err) => {
                    tracing::warn!(
                        target: "fira_enrich::artwork",
                        error = %err,
                        "poster download/transcode failed"
                    );
                    None
                }
            }
        };

        let backdrop_fut = async {
            let url = backdrop_url?.trim();
            if url.is_empty() {
                return None;
            }
            match self
                .inner
                .artwork
                .fetch_and_cache(ArtworkKind::Backdrop, url)
                .await
            {
                Ok(path) => Some(path),
                Err(err) => {
                    tracing::warn!(
                        target: "fira_enrich::artwork",
                        error = %err,
                        "backdrop download/transcode failed"
                    );
                    None
                }
            }
        };

        let (poster, backdrop_path) = tokio::join!(poster_fut, backdrop_fut);
        DownloadedArtwork {
            poster_path: poster.as_ref().map(|c| c.path.clone()),
            poster_width: poster.as_ref().map(|c| c.width).filter(|&w| w > 0),
            poster_height: poster.as_ref().map(|c| c.height).filter(|&h| h > 0),
            backdrop_path,
        }
    }

    async fn fetch_tmdb(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        if !self.inner.tmdb_breaker.allow_request() {
            tracing::debug!(
                target: "fira_enrich",
                "skipping TMDB query because circuit breaker is open"
            );
            return Vec::new();
        }
        let primary = query.title.trim();
        match self
            .inner
            .tmdb
            .search(query.kind, primary, query.year)
            .await
        {
            Ok(mut hits) => {
                self.inner.tmdb_breaker.record_success();
                // 1. 若带年份未命中，再做一次不带年份的宽泛检索（覆盖 ±1 年上映/流媒体误差）。
                if hits.is_empty() && query.year.is_some() {
                    if let Ok(fallback_hits) =
                        self.inner.tmdb.search(query.kind, primary, None).await
                    {
                        hits = fallback_hits;
                    }
                }
                // 2. 若主标题仍未命中，用 original_title / secondary_title（含年份与无年份）补查。
                if hits.is_empty() {
                    if let Some(alt) = fallback_title(query, primary) {
                        if let Ok(alt_hits) =
                            self.inner.tmdb.search(query.kind, alt, query.year).await
                        {
                            hits = alt_hits;
                        }
                        if hits.is_empty() && query.year.is_some() {
                            if let Ok(alt_no_year) =
                                self.inner.tmdb.search(query.kind, alt, None).await
                            {
                                hits = alt_no_year;
                            }
                        }
                    }
                }
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.tmdb_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "TMDB search failed"
                );
                Vec::new()
            }
        }
    }

    async fn fetch_bangumi(&self, query: &EnrichQuery, types: &[u8]) -> Vec<EnrichMatch> {
        if !self.inner.bangumi.is_enabled() || !self.inner.bangumi_breaker.allow_request() {
            return Vec::new();
        }
        let primary = query.title.trim();
        match self.inner.bangumi.search_subjects(primary, types, 8).await {
            Ok(mut hits) => {
                self.inner.bangumi_breaker.record_success();
                if hits.is_empty() {
                    if let Some(alt) = fallback_title(query, primary) {
                        if let Ok(alt_hits) =
                            self.inner.bangumi.search_subjects(alt, types, 8).await
                        {
                            hits = alt_hits;
                        }
                    }
                }
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.bangumi_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "Bangumi search failed"
                );
                Vec::new()
            }
        }
    }

    async fn fetch_itunes(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        if !self.inner.itunes.is_enabled() || !self.inner.itunes_breaker.allow_request() {
            return Vec::new();
        }
        let primary = query.title.trim();
        match self.inner.itunes.search(query.kind, primary).await {
            Ok(mut hits) => {
                self.inner.itunes_breaker.record_success();
                if hits.is_empty() {
                    if let Some(alt) = fallback_title(query, primary) {
                        if let Ok(alt_hits) = self.inner.itunes.search(query.kind, alt).await {
                            hits = alt_hits;
                        }
                    }
                }
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.itunes_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "iTunes search failed"
                );
                Vec::new()
            }
        }
    }

    async fn fetch_tvmaze(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        if !self.inner.tvmaze.is_enabled() || !self.inner.tvmaze_breaker.allow_request() {
            return Vec::new();
        }
        // TVMaze 以英文剧名为主：当主标题含 CJK 且存在非 CJK 原名时优先查原名。
        let primary = query.title.trim();
        let preferred = match query.original_title.as_deref().map(str::trim) {
            Some(orig) if !orig.is_empty() && contains_cjk(primary) && !contains_cjk(orig) => orig,
            _ => primary,
        };
        match self.inner.tvmaze.search_shows(preferred).await {
            Ok(mut hits) => {
                self.inner.tvmaze_breaker.record_success();
                if hits.is_empty() {
                    let secondary = if preferred == primary {
                        fallback_title(query, primary)
                    } else {
                        Some(primary)
                    };
                    if let Some(alt) = secondary {
                        if let Ok(alt_hits) = self.inner.tvmaze.search_shows(alt).await {
                            hits = alt_hits;
                        }
                    }
                }
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.tvmaze_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "TVMaze search failed"
                );
                Vec::new()
            }
        }
    }

    async fn fetch_anilist(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        if !self.inner.anilist.is_enabled() || !self.inner.anilist_breaker.allow_request() {
            return Vec::new();
        }
        let primary = query.title.trim();
        let mut hits = self.fetch_anilist_keyword(primary).await;
        if hits.is_empty() {
            if let Some(alt) = fallback_title(query, primary) {
                hits = self.fetch_anilist_keyword(alt).await;
            }
        }
        hits
    }

    async fn fetch_anilist_keyword(&self, keyword: &str) -> Vec<EnrichMatch> {
        if !self.inner.anilist.is_enabled() || !self.inner.anilist_breaker.allow_request() {
            return Vec::new();
        }
        match self.inner.anilist.search_anime(keyword).await {
            Ok(hits) => {
                self.inner.anilist_breaker.record_success();
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.anilist_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "AniList search failed"
                );
                Vec::new()
            }
        }
    }

    async fn fetch_imdb(&self, query: &EnrichQuery) -> Vec<EnrichMatch> {
        if !self.inner.imdb.is_enabled() || !self.inner.imdb_breaker.allow_request() {
            return Vec::new();
        }
        let primary = query.title.trim();
        match self.inner.imdb.search(query.kind, primary).await {
            Ok(mut hits) => {
                self.inner.imdb_breaker.record_success();
                if hits.is_empty() {
                    if let Some(alt) = fallback_title(query, primary) {
                        if let Ok(alt_hits) = self.inner.imdb.search(query.kind, alt).await {
                            hits = alt_hits;
                        }
                    }
                }
                hits
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.imdb_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "IMDb suggest search failed"
                );
                Vec::new()
            }
        }
    }
}

fn fallback_title<'a>(query: &'a EnrichQuery, already_tried: &str) -> Option<&'a str> {
    query
        .original_title
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case(already_tried))
}

fn best_score(query: &EnrichQuery, matches: &[EnrichMatch]) -> f32 {
    matches
        .iter()
        .map(|m| score_candidate(query, m))
        .fold(0.0_f32, f32::max)
}

fn should_trip_circuit(err: &FiraError) -> bool {
    matches!(
        err.code,
        ErrorCode::Network | ErrorCode::RateLimited | ErrorCode::Internal
    )
}

/// 将原始提供方候选列表按置信度打分、去重、跨提供方补全缺失字段并归类为 [`EnrichOutcome`]。
pub fn classify_matches(query: &EnrichQuery, matches: Vec<EnrichMatch>) -> EnrichOutcome {
    let mut seen: HashSet<(String, String)> = HashSet::new();
    let mut scored: Vec<EnrichCandidate> = Vec::new();

    for m in matches {
        if !seen.insert((m.provider.clone(), m.provider_id.clone())) {
            continue;
        }
        let confidence = score_candidate(query, &m);
        scored.push(EnrichCandidate::from_match(m, confidence));
    }

    sort_scored_candidates(query, &mut scored);

    let Some(best) = scored.first() else {
        return EnrichOutcome::NoMatch;
    };

    if best.confidence >= AUTO_APPLY_THRESHOLD {
        let mut iter = scored.into_iter();
        if let Some(mut winner) = iter.next() {
            let donors: Vec<EnrichCandidate> = iter.collect();
            enrich_missing_fields_from_donors(&mut winner, &donors);
            return EnrichOutcome::AutoApplied(winner);
        }
        return EnrichOutcome::NoMatch;
    }

    let review: Vec<EnrichCandidate> = scored
        .into_iter()
        .filter(|c| c.confidence >= REVIEW_THRESHOLD)
        .take(MAX_REVIEW_CANDIDATES)
        .collect();

    if review.is_empty() {
        EnrichOutcome::NoMatch
    } else {
        EnrichOutcome::PendingReview(review)
    }
}

fn metadata_richness(query: &EnrichQuery, c: &EnrichCandidate) -> u8 {
    let mut score = 0_u8;
    if c.overview.is_some() {
        score += 2;
    }
    if c.poster_url.is_some() {
        score += 2;
    }
    if c.backdrop_url.is_some() {
        score += 1;
    }
    if c.rating.is_some() {
        score += 1;
    }
    if contains_cjk(&query.title) && contains_cjk(&c.title) {
        score += 1;
    }
    score
}

fn provider_priority(query: &EnrichQuery, provider: &str) -> u8 {
    let query_is_cjk = contains_cjk(&query.title);
    let is_series = matches!(
        query.kind,
        MediaKind::Series | MediaKind::Season | MediaKind::Episode
    );
    match provider {
        "tmdb" => 0,
        "bangumi" => {
            if query.prefer_anime || query_is_cjk {
                1
            } else {
                4
            }
        }
        "itunes" => {
            if !is_series || query_is_cjk {
                2
            } else {
                3
            }
        }
        "tvmaze" => {
            if is_series && !query_is_cjk {
                1
            } else if is_series {
                3
            } else {
                6
            }
        }
        "anilist" => {
            if query.prefer_anime {
                3
            } else {
                5
            }
        }
        "imdb" => 5,
        _ => 10,
    }
}

/// 当胜出候选缺失剧照、简介、评分或海报时，从其他提供方的高置信度匹配项中借用缺失字段。
fn enrich_missing_fields_from_donors(winner: &mut EnrichCandidate, donors: &[EnrichCandidate]) {
    for donor in donors {
        if donor.provider == winner.provider && donor.provider_id == winner.provider_id {
            continue;
        }
        if !years_compatible(winner.year, donor.year) {
            continue;
        }
        let is_same_work = donor.confidence >= CROSS_PROVIDER_ENRICH_THRESHOLD
            || candidate_title_match_score(winner, donor) >= AUTO_APPLY_THRESHOLD;
        if !is_same_work {
            continue;
        }

        if winner.backdrop_url.is_none() && donor.backdrop_url.is_some() {
            winner.backdrop_url.clone_from(&donor.backdrop_url);
        }
        if winner.overview.is_none() && donor.overview.is_some() {
            winner.overview.clone_from(&donor.overview);
        }
        if winner.rating.is_none() && donor.rating.is_some() {
            winner.rating = donor.rating;
        }
        if winner.poster_url.is_none() && donor.poster_url.is_some() {
            winner.poster_url.clone_from(&donor.poster_url);
        }
        if winner.original_title.is_none() {
            if let Some(ref orig) = donor.original_title {
                if !orig.trim().is_empty() && orig != &winner.title {
                    winner.original_title = Some(orig.clone());
                }
            } else if donor.title != winner.title {
                winner.original_title = Some(donor.title.clone());
            }
        }
        if winner.year.is_none() && donor.year.is_some() {
            winner.year = donor.year;
        }

        if winner.backdrop_url.is_some()
            && winner.overview.is_some()
            && winner.rating.is_some()
            && winner.poster_url.is_some()
            && winner.original_title.is_some()
            && winner.year.is_some()
        {
            break;
        }
    }
}

fn years_compatible(a: Option<i32>, b: Option<i32>) -> bool {
    match (a, b) {
        (Some(ya), Some(yb)) => ya.abs_diff(yb) <= 1,
        _ => true,
    }
}

fn candidate_title_match_score(a: &EnrichCandidate, b: &EnrichCandidate) -> f32 {
    let synthetic_query = EnrichQuery {
        item_id: MediaItemId(0),
        kind: MediaKind::Movie,
        title: a.title.clone(),
        original_title: a.original_title.clone(),
        year: a.year,
        prefer_anime: false,
        ..Default::default()
    };
    let synthetic_match = EnrichMatch {
        provider: b.provider.clone(),
        provider_id: b.provider_id.clone(),
        title: b.title.clone(),
        original_title: b.original_title.clone(),
        year: b.year,
        overview: None,
        rating: None,
        poster_url: None,
        backdrop_url: None,
    };
    score_candidate(&synthetic_query, &synthetic_match)
}

/// 确定性置信度打分器（`0.0..=1.0`）。
///
/// 规则：
/// - 同时比较规范化（简繁归一、全半角归一、小写、去中英文标点空白）与续作编号归一后的 `title` 及 `original_title`；
/// - 完全匹配标题 + 相同年份：`>= 0.92`（字面精确 `0.96`，续作等价如 `"沙丘2"` vs `"沙丘：第二部"` 为 `0.92`）；
/// - 完全匹配标题 + 缺少年份：`~0.85..0.86`；
/// - 子串包含 / 模糊拼写：`~0.60..0.84`（进入待确认队列，不会误自动应用）；
/// - 年份偏差 `>= 2` 年给予显著惩罚，防止同名翻拍误自动套用。
pub fn score_candidate(query: &EnrichQuery, candidate: &EnrichMatch) -> f32 {
    let query_forms = collect_title_forms(
        &query.title,
        query.original_title.as_deref(),
        query.folder_title_hint.as_deref(),
    );
    let cand_forms =
        collect_title_forms(&candidate.title, candidate.original_title.as_deref(), None);

    if query_forms.is_empty() || cand_forms.is_empty() {
        return 0.0;
    }

    let mut best_title_sim = 0.0_f32;
    let mut exact_title = false;
    let mut canonical_exact = false;

    for q in &query_forms {
        for c in &cand_forms {
            if q.normalized == c.normalized {
                best_title_sim = 1.0;
                exact_title = true;
            } else if !q.canonical.is_empty() && q.canonical == c.canonical {
                best_title_sim = best_title_sim.max(0.95);
                canonical_exact = true;
            } else {
                let sim_norm = fuzzy_title_similarity(&q.normalized, &c.normalized);
                let sim_canon = fuzzy_title_similarity(&q.canonical, &c.canonical);
                let sim = sim_norm.max(sim_canon);
                if sim > best_title_sim {
                    best_title_sim = sim;
                }
            }
        }
    }

    let score = match (query.year, candidate.year) {
        (Some(qy), Some(cy)) => {
            let diff = qy.abs_diff(cy);
            match diff {
                0 => {
                    if exact_title {
                        0.96
                    } else if canonical_exact {
                        0.92
                    } else {
                        (best_title_sim * 0.85 + 0.12).min(0.84)
                    }
                }
                1 => {
                    if exact_title {
                        0.90
                    } else if canonical_exact {
                        0.86
                    } else {
                        (best_title_sim * 0.85 + 0.04).min(0.82)
                    }
                }
                2 => (best_title_sim * 0.82 - 0.08).max(0.0),
                _ => (best_title_sim * 0.72 - 0.18).max(0.0),
            }
        }
        _ => {
            if exact_title {
                0.86
            } else if canonical_exact {
                0.85
            } else {
                (best_title_sim * 0.85).clamp(0.0, 0.82)
            }
        }
    };

    score.clamp(0.0, 1.0)
}

struct TitleForm {
    normalized: String,
    canonical: String,
}

fn collect_title_forms(
    title: &str,
    original_title: Option<&str>,
    folder_hint: Option<&str>,
) -> Vec<TitleForm> {
    let mut forms = Vec::with_capacity(3);
    for candidate_str in [Some(title), original_title, folder_hint]
        .into_iter()
        .flatten()
    {
        let norm = normalize_title(candidate_str);
        if !norm.is_empty() && !forms.iter().any(|f: &TitleForm| f.normalized == norm) {
            forms.push(TitleForm {
                canonical: canonicalize_sequel_title(candidate_str),
                normalized: norm,
            });
        }
    }
    forms
}

fn opencc_t2s() -> Option<&'static OpenCC> {
    static CONVERTER: OnceLock<Option<OpenCC>> = OnceLock::new();
    CONVERTER
        .get_or_init(|| OpenCC::from_config(BuiltinConfig::T2s).ok())
        .as_ref()
}

fn to_simplified_halfwidth(raw: &str) -> String {
    let simplified = if raw.is_ascii() {
        raw.to_string()
    } else if let Some(cc) = opencc_t2s() {
        cc.convert(raw)
    } else {
        raw.to_string()
    };

    let mut out = String::with_capacity(simplified.len());
    for ch in simplified.chars() {
        // 将全角 ASCII（如 `２`、`Ａ`、`：`）折叠为半角 ASCII。
        let folded = match ch {
            '\u{FF01}'..='\u{FF5E}' => char::from_u32(ch as u32 - 0xFEE0).unwrap_or(ch),
            '\u{3000}' => ' ',
            _ => ch,
        };
        out.push(folded);
    }
    out
}

pub(crate) fn normalize_title(raw: &str) -> String {
    let folded = to_simplified_halfwidth(raw);
    let mut out = String::with_capacity(folded.len());
    for ch in folded.chars() {
        if ch.is_alphanumeric() {
            for lower in ch.to_lowercase() {
                out.push(lower);
            }
        }
    }
    out
}

/// 将续作编号表达（如 `第二部` / `第2季` / `Part Two` / `Part II` / 尾部罗马数字 / Unicode `Ⅱ` `Ⅲ`）统一为阿拉伯数字形式。
fn canonicalize_sequel_title(raw: &str) -> String {
    let folded = normalize_unicode_roman_numerals(&to_simplified_halfwidth(raw)).to_lowercase();

    // 1. 统一中文续作标记（如 `第二部` -> `2`、`第2季` -> `2`）
    let cn_replaced = replace_cn_sequel_markers(&folded);

    // 2. 按非字母数字分词并规范化英文 `part two` / `part ii` 及尾部独立罗马数字
    let mut tokens: Vec<String> = Vec::new();
    let mut current = String::new();
    for ch in cn_replaced.chars() {
        if ch.is_alphanumeric() {
            current.push(ch);
        } else if !current.is_empty() {
            tokens.push(std::mem::take(&mut current));
        }
    }
    if !current.is_empty() {
        tokens.push(current);
    }

    let mut normalized_tokens: Vec<String> = Vec::with_capacity(tokens.len());
    let mut i = 0;
    while i < tokens.len() {
        if tokens[i] == "part" {
            if let Some(next_tok) = tokens.get(i + 1) {
                if let Some(digit) = english_sequel_number(next_tok) {
                    normalized_tokens.push(digit.to_string());
                    i += 2;
                    continue;
                }
            }
        }
        normalized_tokens.push(tokens[i].clone());
        i += 1;
    }

    if normalized_tokens.len() >= 2 {
        if let Some(last) = normalized_tokens.last_mut() {
            if let Some(digit) = roman_sequel_number(last) {
                *last = digit.to_string();
            }
        }
    }

    normalized_tokens.concat()
}

fn replace_cn_sequel_markers(s: &str) -> String {
    let mut out = s.to_string();
    const CN_MAP: &[(&str, &str)] = &[
        ("第一部", "1"),
        ("第1部", "1"),
        ("第一季", "1"),
        ("第1季", "1"),
        ("第二部", "2"),
        ("第2部", "2"),
        ("第二季", "2"),
        ("第2季", "2"),
        ("第三部", "3"),
        ("第3部", "3"),
        ("第三季", "3"),
        ("第3季", "3"),
        ("第四部", "4"),
        ("第4部", "4"),
        ("第四季", "4"),
        ("第4季", "4"),
        ("第五部", "5"),
        ("第5部", "5"),
        ("第五季", "5"),
        ("第5季", "5"),
        ("第六部", "6"),
        ("第6部", "6"),
        ("第七部", "7"),
        ("第7部", "7"),
        ("第八部", "8"),
        ("第8部", "8"),
        ("第九部", "9"),
        ("第9部", "9"),
        ("第十部", "10"),
        ("第10部", "10"),
    ];
    for (pat, rep) in CN_MAP {
        if out.contains(pat) {
            out = out.replace(pat, rep);
        }
    }
    out
}

fn english_sequel_number(token: &str) -> Option<&'static str> {
    match token {
        "1" | "i" | "one" => Some("1"),
        "2" | "ii" | "two" => Some("2"),
        "3" | "iii" | "three" => Some("3"),
        "4" | "iv" | "four" => Some("4"),
        "5" | "v" | "five" => Some("5"),
        "6" | "vi" | "six" => Some("6"),
        "7" | "vii" | "seven" => Some("7"),
        "8" | "viii" | "eight" => Some("8"),
        "9" | "ix" | "nine" => Some("9"),
        "10" | "x" | "ten" => Some("10"),
        _ => None,
    }
}

fn roman_sequel_number(token: &str) -> Option<&'static str> {
    match token {
        "ii" => Some("2"),
        "iii" => Some("3"),
        "iv" => Some("4"),
        "vi" => Some("6"),
        "vii" => Some("7"),
        "viii" => Some("8"),
        _ => None,
    }
}

/// 判断字符串中是否包含中日韩表意文字或假名/谚文。
pub(crate) fn contains_cjk(s: &str) -> bool {
    s.chars().any(|c| {
        ('\u{3040}'..='\u{30FF}').contains(&c)
            || ('\u{3400}'..='\u{4DBF}').contains(&c)
            || ('\u{4E00}'..='\u{9FFF}').contains(&c)
            || ('\u{AC00}'..='\u{D7AF}').contains(&c)
    })
}

fn contains_kana(s: &str) -> bool {
    s.chars()
        .any(|c| ('\u{3040}'..='\u{309F}').contains(&c) || ('\u{30A0}'..='\u{30FF}').contains(&c))
}

fn normalize_unicode_roman_numerals(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '\u{2160}' | '\u{2170}' => out.push_str(" 1 "),
            '\u{2161}' | '\u{2171}' => out.push_str(" 2 "),
            '\u{2162}' | '\u{2172}' => out.push_str(" 3 "),
            '\u{2163}' | '\u{2173}' => out.push_str(" 4 "),
            '\u{2164}' | '\u{2174}' => out.push_str(" 5 "),
            '\u{2165}' | '\u{2175}' => out.push_str(" 6 "),
            '\u{2166}' | '\u{2176}' => out.push_str(" 7 "),
            '\u{2167}' | '\u{2177}' => out.push_str(" 8 "),
            '\u{2168}' | '\u{2178}' => out.push_str(" 9 "),
            '\u{2169}' | '\u{2179}' => out.push_str(" 10 "),
            _ => out.push(ch),
        }
    }
    out
}

fn sort_scored_candidates(query: &EnrichQuery, scored: &mut [EnrichCandidate]) {
    scored.sort_by(|a, b| {
        let a_high = a.confidence >= 0.90;
        let b_high = b.confidence >= 0.90;
        b_high
            .cmp(&a_high)
            .then_with(|| {
                if a_high && b_high {
                    metadata_richness(query, b)
                        .cmp(&metadata_richness(query, a))
                        .then_with(|| {
                            provider_priority(query, &a.provider)
                                .cmp(&provider_priority(query, &b.provider))
                        })
                        .then_with(|| b.confidence.total_cmp(&a.confidence))
                } else {
                    b.confidence
                        .total_cmp(&a.confidence)
                        .then_with(|| metadata_richness(query, b).cmp(&metadata_richness(query, a)))
                        .then_with(|| {
                            provider_priority(query, &a.provider)
                                .cmp(&provider_priority(query, &b.provider))
                        })
                }
            })
            .then_with(|| a.provider.cmp(&b.provider))
            .then_with(|| a.provider_id.cmp(&b.provider_id))
    });
}

fn strip_colon_subtitle(title: &str) -> Option<String> {
    for sep in ['：', ':'] {
        if let Some((head, _)) = title.split_once(sep) {
            let trimmed = head.trim();
            if trimmed.chars().count() >= 2 && trimmed.len() < title.len() {
                return Some(trimmed.to_string());
            }
        }
    }
    None
}

fn split_bilingual_query(query: &str) -> (String, Option<String>) {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return (String::new(), None);
    }
    let has_cjk = contains_cjk(trimmed);
    let has_ascii = trimmed.chars().any(|c| c.is_ascii_alphabetic());
    if !has_cjk || !has_ascii {
        return (trimmed.to_string(), None);
    }
    let tokens: Vec<&str> = trimmed.split_whitespace().collect();
    if tokens.len() < 2 {
        return (trimmed.to_string(), None);
    }
    let first_cjk = contains_cjk(tokens[0]);
    let last_cjk = contains_cjk(tokens[tokens.len() - 1]);
    if first_cjk && !last_cjk {
        if let Some(idx) = tokens
            .iter()
            .position(|t| !contains_cjk(t) && t.chars().any(|c| c.is_ascii_alphabetic()))
        {
            if idx > 0 && tokens[idx..].iter().all(|t| !contains_cjk(t)) {
                let cjk = tokens[..idx].join(" ");
                let latin = tokens[idx..].join(" ");
                if latin.chars().filter(|c| c.is_ascii_alphabetic()).count() >= 3 {
                    return (cjk, Some(latin));
                }
            }
        }
    } else if !first_cjk && last_cjk {
        if let Some(idx) = tokens.iter().position(|t| contains_cjk(t)) {
            if idx > 0 && tokens[..idx].iter().all(|t| !contains_cjk(t)) {
                let latin = tokens[..idx].join(" ");
                let cjk = tokens[idx..].join(" ");
                if latin.chars().filter(|c| c.is_ascii_alphabetic()).count() >= 3 {
                    return (cjk, Some(latin));
                }
            }
        }
    }
    (trimmed.to_string(), None)
}

async fn lookup_tvmaze_by_id(show_id: i64) -> Result<Option<EnrichMatch>> {
    let client = reqwest::Client::builder()
        .user_agent(BANGUMI_USER_AGENT)
        .timeout(std::time::Duration::from_secs(8))
        .build()
        .map_err(|e| FiraError::internal(format!("tvmaze lookup client: {e}")))?;
    let url = format!("{DEFAULT_TVMAZE_API_BASE}/shows/{show_id}");
    let resp = client
        .get(&url)
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.without_url().to_string()))?;
    if resp.status().as_u16() == 404 {
        return Ok(None);
    }
    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("tvmaze lookup HTTP {}", resp.status().as_u16()),
        ));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Decode, e.without_url().to_string()))?;
    let title = val
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .trim()
        .to_string();
    if title.is_empty() {
        return Ok(None);
    }
    let year = val
        .get("premiered")
        .and_then(|v| v.as_str())
        .and_then(|s| s.get(..4))
        .and_then(|y| y.parse::<i32>().ok());
    let rating = val
        .get("rating")
        .and_then(|r| r.get("average"))
        .and_then(|v| v.as_f64())
        .map(|v| v as f32);
    let poster_url = val
        .get("image")
        .and_then(|i| i.get("original").or_else(|| i.get("medium")))
        .and_then(|v| v.as_str())
        .map(str::to_string);
    let overview = val
        .get("summary")
        .and_then(|v| v.as_str())
        .map(strip_simple_html_tags)
        .filter(|s| !s.is_empty());

    Ok(Some(EnrichMatch {
        provider: "tvmaze".to_string(),
        provider_id: show_id.to_string(),
        title,
        original_title: None,
        year,
        overview,
        rating,
        poster_url,
        backdrop_url: None,
    }))
}

async fn lookup_itunes_by_id(track_id: i64) -> Result<Option<EnrichMatch>> {
    let client = reqwest::Client::builder()
        .user_agent(BANGUMI_USER_AGENT)
        .timeout(std::time::Duration::from_secs(8))
        .build()
        .map_err(|e| FiraError::internal(format!("itunes lookup client: {e}")))?;
    for country in ["cn", "us"] {
        let url = format!("https://itunes.apple.com/lookup?id={track_id}&country={country}");
        let resp = match client.get(&url).send().await {
            Ok(r) if r.status().is_success() => r,
            _ => continue,
        };
        let Ok(val) = resp.json::<serde_json::Value>().await else {
            continue;
        };
        let Some(first) = val
            .get("results")
            .and_then(|v| v.as_array())
            .and_then(|arr| arr.first())
        else {
            continue;
        };
        let title = first
            .get("trackName")
            .or_else(|| first.get("collectionName"))
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .trim()
            .to_string();
        if title.is_empty() {
            continue;
        }
        let year = first
            .get("releaseDate")
            .and_then(|v| v.as_str())
            .and_then(|s| s.get(..4))
            .and_then(|y| y.parse::<i32>().ok());
        let overview = first
            .get("longDescription")
            .or_else(|| first.get("shortDescription"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let poster_url = first
            .get("artworkUrl100")
            .and_then(|v| v.as_str())
            .map(|u| u.replace("100x100bb", "600x900bb"));
        return Ok(Some(EnrichMatch {
            provider: "itunes".to_string(),
            provider_id: track_id.to_string(),
            title,
            original_title: None,
            year,
            overview,
            rating: None,
            poster_url,
            backdrop_url: None,
        }));
    }
    Ok(None)
}

async fn lookup_anilist_by_id(media_id: i64) -> Result<Option<EnrichMatch>> {
    let client = reqwest::Client::builder()
        .user_agent(BANGUMI_USER_AGENT)
        .timeout(std::time::Duration::from_secs(8))
        .build()
        .map_err(|e| FiraError::internal(format!("anilist lookup client: {e}")))?;
    let body = serde_json::json!({
        "query": "query ($id: Int) { Media(id: $id, type: ANIME) { id title { romaji english native } seasonYear description averageScore coverImage { extraLarge large } bannerImage } }",
        "variables": { "id": media_id }
    });
    let resp = client
        .post(DEFAULT_ANILIST_API_BASE)
        .json(&body)
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.without_url().to_string()))?;
    if !resp.status().is_success() {
        return Ok(None);
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Decode, e.without_url().to_string()))?;
    let Some(media) = val.get("data").and_then(|d| d.get("Media")) else {
        return Ok(None);
    };
    let title_obj = media.get("title");
    let title = title_obj
        .and_then(|t| {
            t.get("english")
                .or_else(|| t.get("romaji"))
                .or_else(|| t.get("native"))
        })
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .trim()
        .to_string();
    if title.is_empty() {
        return Ok(None);
    }
    let original_title = title_obj
        .and_then(|t| t.get("native"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let year = media
        .get("seasonYear")
        .and_then(|v| v.as_i64())
        .map(|y| y as i32);
    let overview = media
        .get("description")
        .and_then(|v| v.as_str())
        .map(strip_simple_html_tags)
        .filter(|s| !s.is_empty());
    let rating = media
        .get("averageScore")
        .and_then(|v| v.as_f64())
        .map(|v| (v as f32) / 10.0);
    let poster_url = media
        .get("coverImage")
        .and_then(|c| c.get("extraLarge").or_else(|| c.get("large")))
        .and_then(|v| v.as_str())
        .map(str::to_string);
    let backdrop_url = media
        .get("bannerImage")
        .and_then(|v| v.as_str())
        .map(str::to_string);

    Ok(Some(EnrichMatch {
        provider: "anilist".to_string(),
        provider_id: media_id.to_string(),
        title,
        original_title,
        year,
        overview,
        rating,
        poster_url,
        backdrop_url,
    }))
}

fn strip_simple_html_tags(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut in_tag = false;
    for ch in raw.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// 清洗简介文本中的 HTML 标签（如 `<p>`、`<b>`、`<br/>`）及常见 HTML 实体，无正则依赖、永不 panic。
pub(crate) fn strip_html_tags(raw: &str) -> String {
    let mut text = String::with_capacity(raw.len());
    let mut rest = raw;

    while let Some(lt_idx) = rest.find('<') {
        if let Some(before) = rest.get(..lt_idx) {
            text.push_str(before);
        }
        let after_lt = rest.get(lt_idx + 1..).unwrap_or("");
        let looks_like_tag = after_lt
            .chars()
            .next()
            .is_some_and(|c| c.is_ascii_alphabetic() || c == '/' || c == '!');

        if looks_like_tag {
            if let Some(gt_idx) = after_lt.find('>') {
                let tag_body = after_lt.get(..gt_idx).unwrap_or("").trim();
                let tag_lower = tag_body.to_ascii_lowercase();
                let is_block_break = tag_lower.starts_with("br")
                    || tag_lower == "/p"
                    || tag_lower == "/div"
                    || tag_lower == "/li";
                if is_block_break && !text.ends_with('\n') && !text.is_empty() {
                    text.push('\n');
                }
                rest = after_lt.get(gt_idx + 1..).unwrap_or("");
                continue;
            }
        }

        text.push('<');
        rest = after_lt;
    }
    text.push_str(rest);

    let decoded = decode_html_entities(&text);

    // 整理每行首尾空白并压缩连续空行
    let mut cleaned = String::with_capacity(decoded.len());
    for line in decoded.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if !cleaned.is_empty() {
            cleaned.push('\n');
        }
        let mut prev_space = false;
        for ch in trimmed.chars() {
            if ch.is_whitespace() {
                if !prev_space {
                    cleaned.push(' ');
                    prev_space = true;
                }
            } else {
                cleaned.push(ch);
                prev_space = false;
            }
        }
    }
    cleaned
}

fn decode_html_entities(s: &str) -> String {
    s.replace("&nbsp;", " ")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&#x27;", "'")
        .replace("&apos;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&mdash;", "—")
        .replace("&ndash;", "–")
        .replace("&hellip;", "…")
        .replace("&amp;", "&")
}

fn fuzzy_title_similarity(a: &str, b: &str) -> f32 {
    let a_chars: Vec<char> = a.chars().collect();
    let b_chars: Vec<char> = b.chars().collect();
    let len_a = a_chars.len();
    let len_b = b_chars.len();
    let max_len = len_a.max(len_b);
    let min_len = len_a.min(len_b);
    if max_len == 0 {
        return 0.0;
    }

    let dist = levenshtein(&a_chars, &b_chars);
    let lev_sim = (1.0 - (dist as f32 / max_len as f32)).clamp(0.0, 0.84);

    if min_len >= 2 && (a.contains(b) || b.contains(a)) {
        let ratio = min_len as f32 / max_len as f32;
        let sub_sim = (0.64 + 0.20 * ratio).min(0.84);
        return lev_sim.max(sub_sim);
    }

    lev_sim
}

fn levenshtein(a: &[char], b: &[char]) -> usize {
    if a.is_empty() {
        return b.len();
    }
    if b.is_empty() {
        return a.len();
    }
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    let mut curr: Vec<usize> = vec![0; b.len() + 1];

    for (i, ca) in a.iter().enumerate() {
        curr[0] = i + 1;
        for (j, cb) in b.iter().enumerate() {
            let cost = usize::from(ca != cb);
            let del = prev[j + 1] + 1;
            let ins = curr[j] + 1;
            let sub = prev[j] + cost;
            curr[j + 1] = del.min(ins).min(sub);
        }
        std::mem::swap(&mut prev, &mut curr);
    }
    prev[b.len()]
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]
mod tests {
    use super::*;
    use axum::extract::{Path, Query, State};
    use axum::http::{HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use std::collections::HashMap;
    use std::io::Cursor;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Duration;

    #[derive(Clone, Default)]
    struct MockState {
        tmdb_hits: Arc<AtomicUsize>,
        tmdb_fail_mode: Arc<std::sync::atomic::AtomicBool>,
        bangumi_hits: Arc<AtomicUsize>,
        itunes_hits: Arc<AtomicUsize>,
        tvmaze_hits: Arc<AtomicUsize>,
        anilist_hits: Arc<AtomicUsize>,
        imdb_hits: Arc<AtomicUsize>,
        image_hits: Arc<AtomicUsize>,
        saw_bearer: Arc<std::sync::atomic::AtomicBool>,
        saw_api_key_query: Arc<std::sync::atomic::AtomicBool>,
        saw_bangumi_ua: Arc<std::sync::atomic::AtomicBool>,
        poster_png: Arc<Vec<u8>>,
        backdrop_png: Arc<Vec<u8>>,
    }

    fn make_png(width: u32, height: u32) -> Vec<u8> {
        let img = image::RgbImage::from_fn(width, height, |x, y| {
            image::Rgb([(x % 251) as u8, (y % 251) as u8, 200])
        });
        let mut buf = Vec::new();
        image::DynamicImage::ImageRgb8(img)
            .write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Png)
            .expect("png encode");
        buf
    }

    async fn mock_tmdb_movie(
        State(state): State<MockState>,
        headers: HeaderMap,
        Query(params): Query<HashMap<String, String>>,
    ) -> impl IntoResponse {
        state.tmdb_hits.fetch_add(1, Ordering::SeqCst);
        if headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.starts_with("Bearer eyJ"))
        {
            state.saw_bearer.store(true, Ordering::SeqCst);
        }
        if params.contains_key("api_key") {
            state.saw_api_key_query.store(true, Ordering::SeqCst);
        }
        if state.tmdb_fail_mode.load(Ordering::SeqCst) {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "status_message": "upstream 500" })),
            );
        }

        let q = params.get("query").map(String::as_str).unwrap_or("");
        if q.contains("Inception") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "results": [
                        {
                            "id": 27205,
                            "title": "盗梦空间",
                            "original_title": "Inception",
                            "release_date": "2010-07-16",
                            "overview": "在潜意识梦境中窃取秘密的盗贼。",
                            "vote_average": 8.4,
                            "poster_path": "/inception_poster.png",
                            "backdrop_path": "/inception_backdrop.png"
                        }
                    ]
                })),
            )
        } else if q.contains("Dune") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "results": [
                        {
                            "id": 693134,
                            "title": "Dune: Part Two",
                            "original_title": "Dune: Part Two",
                            "release_date": "2024-02-27",
                            "overview": "保罗·厄崔迪与弗雷曼人联手。",
                            "vote_average": 8.2,
                            "poster_path": "/dune2_poster.png",
                            "backdrop_path": "/dune2_backdrop.png"
                        }
                    ]
                })),
            )
        } else {
            (StatusCode::OK, Json(serde_json::json!({ "results": [] })))
        }
    }

    async fn mock_bangumi_v0(
        State(state): State<MockState>,
        headers: HeaderMap,
        Json(body): Json<serde_json::Value>,
    ) -> impl IntoResponse {
        state.bangumi_hits.fetch_add(1, Ordering::SeqCst);
        if headers
            .get(axum::http::header::USER_AGENT)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|ua| ua == BANGUMI_USER_AGENT)
        {
            state.saw_bangumi_ua.store(true, Ordering::SeqCst);
        }
        let kw = body.get("keyword").and_then(|v| v.as_str()).unwrap_or("");
        if kw.contains("芙莉") || kw.contains("Frieren") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "data": [
                        {
                            "id": 400602,
                            "name": "葬送のフリーレン",
                            "name_cn": "葬送的芙莉莲",
                            "summary": "打倒魔王之后的精灵魔法使之旅。",
                            "date": "2023-09-29",
                            "rating": { "score": 8.8 },
                            "images": {
                                "large": "http://127.0.0.1/placeholder.png"
                            }
                        }
                    ]
                })),
            )
        } else {
            (StatusCode::OK, Json(serde_json::json!({ "data": [] })))
        }
    }

    async fn mock_itunes_search(
        State(state): State<MockState>,
        Query(params): Query<HashMap<String, String>>,
    ) -> impl IntoResponse {
        state.itunes_hits.fetch_add(1, Ordering::SeqCst);
        let term = params.get("term").map(String::as_str).unwrap_or("");
        let country = params.get("country").map(String::as_str).unwrap_or("");
        let media = params.get("media").map(String::as_str).unwrap_or("");

        if media == "movie" && country == "cn" && term.contains("沙丘") {
            return Json(serde_json::json!({
                "resultCount": 1,
                "results": [
                    {
                        "trackId": 1732567890,
                        "trackName": "沙丘：第二部",
                        "releaseDate": "2024-03-08T08:00:00Z",
                        "longDescription": "保罗·厄崔迪与弗雷曼人联手，对毁灭他家族的阴谋者展开复仇。",
                        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Dune2/100x100bb.jpg"
                    }
                ]
            }));
        }

        if media == "tvShow" && country == "us" && term.contains("Breaking Bad") {
            return Json(serde_json::json!({
                "resultCount": 1,
                "results": [
                    {
                        "collectionId": 271383858,
                        "collectionName": "Breaking Bad, Season 1",
                        "artistName": "Breaking Bad",
                        "releaseDate": "2008-01-20T08:00:00Z",
                        "longDescription": "Walter White turns to chemistry crime to secure his family's future.",
                        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/BB/100x100bb.jpg"
                    }
                ]
            }));
        }

        Json(serde_json::json!({ "resultCount": 0, "results": [] }))
    }

    async fn mock_tvmaze_search(
        State(state): State<MockState>,
        Query(params): Query<HashMap<String, String>>,
    ) -> impl IntoResponse {
        state.tvmaze_hits.fetch_add(1, Ordering::SeqCst);
        let q = params.get("q").map(String::as_str).unwrap_or("");
        if q.contains("Breaking Bad") {
            return Json(serde_json::json!([
                {
                    "score": 0.95,
                    "show": {
                        "id": 169,
                        "name": "Breaking Bad",
                        "premiered": "2008-01-20",
                        "summary": "<p><b>Breaking Bad</b> follows Walter White, a struggling chemistry teacher.</p>",
                        "rating": { "average": 9.3 },
                        "image": {
                            "original": "https://static.tvmaze.com/uploads/images/original_untouched/0/2400.jpg"
                        }
                    }
                }
            ]));
        }
        Json(serde_json::json!([]))
    }

    async fn mock_anilist_graphql(
        State(state): State<MockState>,
        Json(body): Json<serde_json::Value>,
    ) -> impl IntoResponse {
        state.anilist_hits.fetch_add(1, Ordering::SeqCst);
        let search = body
            .pointer("/variables/search")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if search.contains("フリーレン") || search.contains("Frieren") || search.contains("芙莉")
        {
            return Json(serde_json::json!({
                "data": {
                    "Page": {
                        "media": [
                            {
                                "id": 154587,
                                "title": {
                                    "native": "葬送のフリーレン",
                                    "romaji": "Sousou no Frieren",
                                    "english": "Frieren: Beyond Journey's End"
                                },
                                "synonyms": [],
                                "seasonYear": 2023,
                                "description": "After defeating the Demon King, <i>Frieren</i> sets out on a new journey.",
                                "averageScore": 91,
                                "coverImage": {
                                    "extraLarge": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx154587.jpg"
                                },
                                "bannerImage": "https://s4.anilist.co/file/anilistcdn/media/anime/banner/154587.jpg"
                            }
                        ]
                    }
                }
            }));
        }
        Json(serde_json::json!({ "data": { "Page": { "media": [] } } }))
    }

    async fn mock_imdb_suggest(
        State(state): State<MockState>,
        Path((_first_char, query)): Path<(String, String)>,
    ) -> impl IntoResponse {
        state.imdb_hits.fetch_add(1, Ordering::SeqCst);
        let lower = query.to_lowercase();
        if lower.contains("dune") || lower.contains("%e6%b2%99%e4%b8%98") || lower.contains("沙丘")
        {
            return Json(serde_json::json!({
                "d": [
                    {
                        "id": "nm0898288",
                        "l": "Denis Villeneuve"
                    },
                    {
                        "id": "tt15239678",
                        "l": "Dune: Part Two",
                        "qid": "movie",
                        "y": 2024,
                        "i": {
                            "imageUrl": "https://m.media-amazon.com/images/M/dune2.jpg"
                        }
                    }
                ]
            }));
        }
        Json(serde_json::json!({ "d": [] }))
    }

    async fn mock_poster(State(state): State<MockState>) -> impl IntoResponse {
        state.image_hits.fetch_add(1, Ordering::SeqCst);
        (
            [(axum::http::header::CONTENT_TYPE, "image/png")],
            (*state.poster_png).clone(),
        )
    }

    async fn mock_backdrop(State(state): State<MockState>) -> impl IntoResponse {
        state.image_hits.fetch_add(1, Ordering::SeqCst);
        (
            [(axum::http::header::CONTENT_TYPE, "image/png")],
            (*state.backdrop_png).clone(),
        )
    }

    async fn spawn_mock_server(state: MockState) -> String {
        let app = Router::new()
            .route("/3/search/movie", get(mock_tmdb_movie))
            .route("/v0/search/subjects", post(mock_bangumi_v0))
            .route("/itunes/search", get(mock_itunes_search))
            .route("/tvmaze/search/shows", get(mock_tvmaze_search))
            .route("/anilist", post(mock_anilist_graphql))
            .route("/imdb/suggestion/{first}/{query}", get(mock_imdb_suggest))
            .route("/t/p/w500/inception_poster.png", get(mock_poster))
            .route("/t/p/w1280/inception_backdrop.png", get(mock_backdrop))
            .with_state(state);

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind mock server");
        let addr = listener.local_addr().expect("local addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        format!("http://{addr}")
    }

    fn temp_cache_dir(suffix: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_enrich_test_{}_{}",
            std::process::id(),
            suffix
        ));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    #[tokio::test]
    async fn tmdb_v4_bearer_auto_apply_and_pending_review() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("tmdb_v4");

        let v4_token = "eyJhbGciOiJIUzI1NiJ9.mock_tmdb_read_access_token_payload.sig";
        let client = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some(v4_token.to_string()),
            client.clone(),
        )
        .expect("tmdb client");
        assert!(tmdb.uses_bearer_auth());

        let service = EnrichService::new(
            tmdb,
            BangumiClient::disabled(),
            ArtworkCache::with_client(&cache_dir, client),
        )
        .without_keyless_providers();

        // 1. 精确标题 + 精确年份 -> AutoApplied (>= 0.92)
        let exact_query = EnrichQuery {
            item_id: MediaItemId(1),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
            ..Default::default()
        };
        let outcome = service
            .enrich_one(&exact_query)
            .await
            .expect("enrich exact");
        assert!(state.saw_bearer.load(Ordering::SeqCst));
        assert!(!state.saw_api_key_query.load(Ordering::SeqCst));
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "tmdb");
                assert_eq!(cand.provider_id, "27205");
                assert_eq!(cand.title, "盗梦空间");
                assert!(cand.confidence >= 0.92, "confidence = {}", cand.confidence);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        // 2. 子串匹配 ("Dune" vs "Dune: Part Two") 无年份 -> PendingReview
        let fuzzy_query = EnrichQuery {
            item_id: MediaItemId(2),
            kind: MediaKind::Movie,
            title: "Dune".into(),
            original_title: None,
            year: None,
            prefer_anime: false,
            ..Default::default()
        };
        let outcome2 = service
            .enrich_one(&fuzzy_query)
            .await
            .expect("enrich fuzzy");
        match outcome2 {
            EnrichOutcome::PendingReview(cands) => {
                assert_eq!(cands.len(), 1);
                assert_eq!(cands[0].provider_id, "693134");
                assert!(
                    cands[0].confidence >= REVIEW_THRESHOLD
                        && cands[0].confidence < AUTO_APPLY_THRESHOLD,
                    "confidence = {}",
                    cands[0].confidence
                );
            }
            other => panic!("expected PendingReview, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn bangumi_anime_search_prefers_name_cn() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("bangumi");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            None,
            client.clone(),
        )
        .expect("tmdb");
        let bgm = BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm");
        let service = EnrichService::new(tmdb, bgm, ArtworkCache::with_client(&cache_dir, client))
            .without_keyless_providers();

        let query = EnrichQuery {
            item_id: MediaItemId(10),
            kind: MediaKind::Series,
            title: "葬送的芙莉蓮".into(), // 繁体也能经 OpenCC 与简体精确匹配
            original_title: None,
            year: Some(2023),
            prefer_anime: true,
            ..Default::default()
        };
        let outcome = service.enrich_one(&query).await.expect("enrich anime");
        assert!(state.saw_bangumi_ua.load(Ordering::SeqCst));
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "bangumi");
                assert_eq!(cand.provider_id, "400602");
                assert_eq!(cand.title, "葬送的芙莉莲");
                assert_eq!(cand.original_title.as_deref(), Some("葬送のフリーレン"));
                assert_eq!(cand.year, Some(2023));
                assert!(cand.confidence >= 0.92);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn circuit_breaker_trips_after_three_500s_and_blocks_subsequent_calls() {
        let state = MockState::default();
        state.tmdb_fail_mode.store(true, Ordering::SeqCst);
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("circuit");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some("v3_short_key_12345".into()),
            client.clone(),
        )
        .expect("tmdb");

        let service = EnrichService::with_breakers(
            tmdb,
            BangumiClient::disabled(),
            CircuitBreaker::new("tmdb", 3, Duration::from_secs(30)),
            CircuitBreaker::with_defaults("bangumi"),
            ArtworkCache::with_client(&cache_dir, client),
            4,
        )
        .without_keyless_providers();

        let query = EnrichQuery {
            item_id: MediaItemId(99),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
            ..Default::default()
        };

        for _ in 0..3 {
            let res = service.enrich_one(&query).await.expect("graceful nomatch");
            assert_eq!(res, EnrichOutcome::NoMatch);
        }
        assert_eq!(state.tmdb_hits.load(Ordering::SeqCst), 3);
        assert_eq!(service.tmdb_breaker().state(), CircuitState::Open);

        // 第 4、5 次调用在冷却期内必须被熔断器拦下，服务端不再收到请求
        for _ in 0..2 {
            let res = service
                .enrich_one(&query)
                .await
                .expect("blocked by circuit");
            assert_eq!(res, EnrichOutcome::NoMatch);
        }
        assert_eq!(state.tmdb_hits.load(Ordering::SeqCst), 3);

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn zero_key_movie_auto_applies_via_itunes_and_imdb_with_chinese_overview() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("zero_key_movie");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::new(None).expect("tmdb without key");
        assert!(!tmdb.is_configured());

        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm"),
            ItunesClient::with_endpoint(format!("{base}/itunes"), client.clone()).expect("itunes"),
            TvMazeClient::with_endpoint(format!("{base}/tvmaze"), client.clone()).expect("tvmaze"),
            AniListClient::with_endpoint(format!("{base}/anilist"), client.clone())
                .expect("anilist"),
            ImdbSuggestClient::with_endpoint(format!("{base}/imdb"), client.clone()).expect("imdb"),
            ArtworkCache::with_client(&cache_dir, client),
        );

        let query = EnrichQuery {
            item_id: MediaItemId(201),
            kind: MediaKind::Movie,
            title: "沙丘2".into(),
            original_title: Some("Dune: Part Two".into()),
            year: Some(2024),
            prefer_anime: false,
            ..Default::default()
        };

        let outcome = service.enrich_one(&query).await.expect("zero-key movie");
        assert!(state.itunes_hits.load(Ordering::SeqCst) >= 1);
        assert!(state.imdb_hits.load(Ordering::SeqCst) >= 1);
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "itunes");
                assert_eq!(cand.title, "沙丘：第二部");
                assert_eq!(cand.original_title.as_deref(), Some("Dune: Part Two"));
                assert_eq!(cand.year, Some(2024));
                assert!(cand
                    .overview
                    .as_deref()
                    .is_some_and(|s| s.contains("厄崔迪")));
                assert_eq!(
                    cand.poster_url.as_deref(),
                    Some("https://is1-ssl.mzstatic.com/image/thumb/Dune2/600x900bb.jpg")
                );
                assert!(cand.confidence >= AUTO_APPLY_THRESHOLD);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn zero_key_series_auto_applies_via_tvmaze_and_itunes() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("zero_key_series");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::new(None).expect("tmdb without key");
        assert!(!tmdb.is_configured());

        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm"),
            ItunesClient::with_endpoint(format!("{base}/itunes"), client.clone()).expect("itunes"),
            TvMazeClient::with_endpoint(format!("{base}/tvmaze"), client.clone()).expect("tvmaze"),
            AniListClient::with_endpoint(format!("{base}/anilist"), client.clone())
                .expect("anilist"),
            ImdbSuggestClient::with_endpoint(format!("{base}/imdb"), client.clone()).expect("imdb"),
            ArtworkCache::with_client(&cache_dir, client),
        );

        let query = EnrichQuery {
            item_id: MediaItemId(202),
            kind: MediaKind::Series,
            title: "Breaking Bad".into(),
            original_title: None,
            year: Some(2008),
            prefer_anime: false,
            ..Default::default()
        };

        let outcome = service.enrich_one(&query).await.expect("zero-key series");
        assert!(state.tvmaze_hits.load(Ordering::SeqCst) >= 1);
        assert!(state.itunes_hits.load(Ordering::SeqCst) >= 1);
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "tvmaze");
                assert_eq!(cand.title, "Breaking Bad");
                assert_eq!(cand.year, Some(2008));
                assert!((cand.rating.expect("rating") - 9.3).abs() < 0.01);
                assert!(cand
                    .overview
                    .as_deref()
                    .is_some_and(|s| s.contains("Walter White") && !s.contains("<p>")));
                assert!(cand.poster_url.is_some());
                assert!(cand.confidence >= 0.92);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn zero_key_anime_merges_anilist_backdrop_into_bangumi_winner() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("zero_key_anime");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::new(None).expect("tmdb without key");
        assert!(!tmdb.is_configured());

        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm"),
            ItunesClient::with_endpoint(format!("{base}/itunes"), client.clone()).expect("itunes"),
            TvMazeClient::with_endpoint(format!("{base}/tvmaze"), client.clone()).expect("tvmaze"),
            AniListClient::with_endpoint(format!("{base}/anilist"), client.clone())
                .expect("anilist"),
            ImdbSuggestClient::with_endpoint(format!("{base}/imdb"), client.clone()).expect("imdb"),
            ArtworkCache::with_client(&cache_dir, client),
        );

        let query = EnrichQuery {
            item_id: MediaItemId(203),
            kind: MediaKind::Series,
            title: "葬送的芙莉莲".into(),
            original_title: None,
            year: Some(2023),
            prefer_anime: true,
            ..Default::default()
        };

        let outcome = service.enrich_one(&query).await.expect("zero-key anime");
        assert!(state.bangumi_hits.load(Ordering::SeqCst) >= 1);
        assert!(state.anilist_hits.load(Ordering::SeqCst) >= 1);
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "bangumi");
                assert_eq!(cand.provider_id, "400602");
                assert_eq!(cand.title, "葬送的芙莉莲");
                assert_eq!(cand.original_title.as_deref(), Some("葬送のフリーレン"));
                assert_eq!(
                    cand.backdrop_url.as_deref(),
                    Some("https://s4.anilist.co/file/anilistcdn/media/anime/banner/154587.jpg")
                );
                assert!(cand.rating.is_some());
                assert!(cand.poster_url.is_some());
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn artwork_download_transcodes_to_webp_and_deduplicates_on_second_call() {
        let state = MockState {
            poster_png: Arc::new(make_png(1200, 1800)),
            backdrop_png: Arc::new(make_png(1920, 1080)),
            ..Default::default()
        };
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("artwork");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            None,
            client.clone(),
        )
        .expect("tmdb");
        let service = EnrichService::new(
            tmdb,
            BangumiClient::disabled(),
            ArtworkCache::with_client(&cache_dir, client),
        )
        .without_keyless_providers();

        let poster_url = format!("{base}/t/p/w500/inception_poster.png");
        let backdrop_url = format!("{base}/t/p/w1280/inception_backdrop.png");

        // 首次下载：命中远端 2 次并转码缩放为 WebP
        let first = service
            .download_artwork(Some(&poster_url), Some(&backdrop_url))
            .await;
        assert_eq!(state.image_hits.load(Ordering::SeqCst), 2);

        let poster_path = first.poster_path.expect("poster cached");
        let backdrop_path = first.backdrop_path.expect("backdrop cached");
        assert!(poster_path.to_string_lossy().ends_with(".jpg"));
        assert!(backdrop_path.to_string_lossy().ends_with(".jpg"));

        let poster_img = image::open(&poster_path).expect("open cached poster");
        assert_eq!(poster_img.width(), 600);
        assert_eq!(poster_img.height(), 900);

        let backdrop_img = image::open(&backdrop_path).expect("open cached backdrop");
        assert_eq!(backdrop_img.width(), 1280);
        assert_eq!(backdrop_img.height(), 720);

        // 二次请求相同 URL：命中本地去重缓存，远端请求数不变
        let second = service
            .download_artwork(Some(&poster_url), Some(&backdrop_url))
            .await;
        assert_eq!(second.poster_path.as_ref(), Some(&poster_path));
        assert_eq!(second.backdrop_path.as_ref(), Some(&backdrop_path));
        assert_eq!(state.image_hits.load(Ordering::SeqCst), 2);

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[test]
    fn confidence_scoring_curves_and_sequel_normalization_are_deterministic() {
        let base_query = EnrichQuery {
            item_id: MediaItemId(1),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
            ..Default::default()
        };
        let exact_match = EnrichMatch {
            provider: "tmdb".into(),
            provider_id: "27205".into(),
            title: "盗梦空间".into(),
            original_title: Some("Inception".into()),
            year: Some(2010),
            overview: None,
            rating: Some(8.4),
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&base_query, &exact_match) >= 0.92);

        let mut no_year_query = base_query.clone();
        no_year_query.year = None;
        let no_year_score = score_candidate(&no_year_query, &exact_match);
        assert!(
            (0.85..=0.88).contains(&no_year_score),
            "no_year_score = {no_year_score}"
        );

        let mut wrong_year_match = exact_match.clone();
        wrong_year_match.year = Some(2024);
        let wrong_year_score = score_candidate(&base_query, &wrong_year_match);
        assert!(
            wrong_year_score < AUTO_APPLY_THRESHOLD,
            "mismatched year must be penalized: {wrong_year_score}"
        );

        let unrelated = EnrichMatch {
            provider: "tmdb".into(),
            provider_id: "1".into(),
            title: "Totally Different Film".into(),
            original_title: None,
            year: Some(1999),
            overview: None,
            rating: None,
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&base_query, &unrelated) < REVIEW_THRESHOLD);

        // 续作中英文标点与编号归一："沙丘2" vs "沙丘：第二部" / "Dune 2" vs "Dune: Part Two"
        let dune_cn_query = EnrichQuery {
            item_id: MediaItemId(2),
            kind: MediaKind::Movie,
            title: "沙丘2".into(),
            original_title: None,
            year: Some(2024),
            prefer_anime: false,
            ..Default::default()
        };
        let dune_cn_match = EnrichMatch {
            provider: "itunes".into(),
            provider_id: "1".into(),
            title: "沙丘：第二部".into(),
            original_title: Some("Dune: Part Two".into()),
            year: Some(2024),
            overview: None,
            rating: None,
            poster_url: None,
            backdrop_url: None,
        };
        let dune_score = score_candidate(&dune_cn_query, &dune_cn_match);
        assert!(
            dune_score >= AUTO_APPLY_THRESHOLD,
            "dune_score = {dune_score}"
        );

        let dune_en_query = EnrichQuery {
            item_id: MediaItemId(3),
            kind: MediaKind::Movie,
            title: "Dune 2".into(),
            original_title: None,
            year: Some(2024),
            prefer_anime: false,
            ..Default::default()
        };
        assert!(score_candidate(&dune_en_query, &dune_cn_match) >= AUTO_APPLY_THRESHOLD);

        // Unicode 罗马数字 `Ⅱ` / `Ⅲ` 续作归一
        let roman_query = EnrichQuery {
            item_id: MediaItemId(4),
            kind: MediaKind::Movie,
            title: "流浪地球Ⅱ".into(),
            year: Some(2023),
            ..Default::default()
        };
        let roman_match = EnrichMatch {
            provider: "tmdb".into(),
            provider_id: "842675".into(),
            title: "流浪地球2".into(),
            original_title: Some("The Wandering Earth II".into()),
            year: Some(2023),
            overview: None,
            rating: None,
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&roman_query, &roman_match) >= AUTO_APPLY_THRESHOLD);

        // 第一部（2021）不可误匹配到第二部（2024）
        let dune1_match = EnrichMatch {
            provider: "itunes".into(),
            provider_id: "2".into(),
            title: "沙丘".into(),
            original_title: Some("Dune".into()),
            year: Some(2021),
            overview: None,
            rating: None,
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&dune_cn_query, &dune1_match) < REVIEW_THRESHOLD);
    }

    #[test]
    fn enrich_service_new_initializes_all_keyless_providers_by_default() {
        let cache_dir = temp_cache_dir("defaults");
        let service = EnrichService::new(
            TmdbClient::new(None).expect("tmdb"),
            BangumiClient::new(None).expect("bgm"),
            ArtworkCache::new(&cache_dir).expect("artwork"),
        );
        assert!(service.itunes().is_enabled());
        assert!(service.tvmaze().is_enabled());
        assert!(service.anilist().is_enabled());
        assert!(service.imdb().is_enabled());
        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn search_candidates_is_read_only_and_returns_low_confidence_hits() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("search_candidates");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some("eyJhbGciOiJIUzI1NiJ9.mock_bearer_token_for_search_candidates".into()),
            client.clone(),
        )
        .expect("tmdb");
        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm"),
            ItunesClient::with_endpoint(format!("{base}/itunes"), client.clone()).expect("itunes"),
            TvMazeClient::with_endpoint(format!("{base}/tvmaze"), client.clone()).expect("tvmaze"),
            AniListClient::with_endpoint(format!("{base}/anilist"), client.clone())
                .expect("anilist"),
            ImdbSuggestClient::with_endpoint(format!("{base}/imdb"), client.clone()).expect("imdb"),
            ArtworkCache::with_client(&cache_dir, client),
        );

        let hits = service
            .search_candidates("Dune", None, MediaKind::Movie, Some("tmdb"), 10)
            .await
            .expect("search tmdb");
        assert!(!hits.is_empty());
        assert_eq!(hits[0].provider, "tmdb");
        assert_eq!(hits[0].provider_id, "693134");

        // All providers combined search on bilingual query
        let all_hits = service
            .search_candidates(
                "沙丘2 Dune: Part Two",
                Some(2024),
                MediaKind::Movie,
                None,
                10,
            )
            .await
            .expect("search all");
        assert!(all_hits.iter().any(|c| c.provider == "itunes"));
        assert!(all_hits.iter().any(|c| c.provider == "tmdb"));

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn movie_with_tmdb_configured_falls_back_to_keyless_when_tmdb_empty() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("tmdb_fallback_keyless");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some("eyJhbGciOiJIUzI1NiJ9.mock_bearer_token_for_fallback_test".into()),
            client.clone(),
        )
        .expect("tmdb");
        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm"),
            ItunesClient::with_endpoint(format!("{base}/itunes"), client.clone()).expect("itunes"),
            TvMazeClient::with_endpoint(format!("{base}/tvmaze"), client.clone()).expect("tvmaze"),
            AniListClient::with_endpoint(format!("{base}/anilist"), client.clone())
                .expect("anilist"),
            ImdbSuggestClient::with_endpoint(format!("{base}/imdb"), client.clone()).expect("imdb"),
            ArtworkCache::with_client(&cache_dir, client),
        );

        // Mock TMDB doesn't have "沙丘2" (only Inception / Dune), so it returns empty and must fall back to iTunes!
        let query = EnrichQuery {
            item_id: MediaItemId(301),
            kind: MediaKind::Movie,
            title: "沙丘2".into(),
            original_title: None,
            year: Some(2024),
            prefer_anime: false,
            ..Default::default()
        };
        let outcome = service.enrich_one(&query).await.expect("fallback enrich");
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "itunes");
                assert_eq!(cand.title, "沙丘：第二部");
            }
            other => panic!("expected keyless AutoApplied fallback, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }
}
