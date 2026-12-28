// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TMDB（The Movie Database）元数据检索客户端。
//!
//! 同时兼容 TMDB v3 API Key（`api_key` 查询参数）与 v4 Read Access Token
//! （当凭据以 `eyJ` 开头或长度超过 64 字符时自动切换为 `Authorization: Bearer` 请求头）。
//! 日志与错误信息中绝不输出凭据原文。

use crate::EnrichMatch;
use fira_types::{ErrorCode, FiraError, MediaKind, Result};
use serde::Deserialize;
use std::fmt;
use std::time::Duration;

/// 默认 TMDB API 基地址。
pub const DEFAULT_TMDB_API_BASE: &str = "https://api.themoviedb.org/3";

/// 默认 TMDB 图片基地址。
pub const DEFAULT_TMDB_IMAGE_BASE: &str = "https://image.tmdb.org/t/p";

/// TMDB 发现页（热门 / 即将上映）条目（严格 `include_adult=false`）。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TmdbDiscoverItem {
    /// TMDB 数字 ID。
    pub tmdb_id: i64,
    /// `"movie"` 或 `"tv"`。
    pub media_type: String,
    /// 主标题。
    pub title: String,
    /// 原标题（可选）。
    pub original_title: Option<String>,
    /// 发行或首播年份。
    pub year: Option<i32>,
    /// 发行或首播日期（`YYYY-MM-DD`）。
    pub release_date: Option<String>,
    /// 简介（可选）。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 竖版海报 URL。
    pub poster_url: Option<String>,
    /// 横版背景剧照 URL。
    pub backdrop_url: Option<String>,
    /// TMDB 类型 ID 列表。
    #[serde(default)]
    pub genre_ids: Vec<i32>,
}

/// TMDB 官方预告片 / 花絮条目（仅元数据与官方页面链接，绝不含盗版正片流）。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TmdbVideoItem {
    /// TMDB 视频条目标识。
    pub id: String,
    /// 站点视频键（如 YouTube video id）。
    pub key: String,
    /// 预告片名称。
    pub name: String,
    /// 托管站点（如 `"YouTube"` / `"Vimeo"`）。
    pub site: String,
    /// 类型（如 `"Trailer"` / `"Teaser"` / `"Clip"`）。
    pub video_type: String,
    /// 是否官方发布。
    pub official: bool,
    /// 发布时间（可选）。
    pub published_at: Option<String>,
    /// 规范官方播放页 URL（如 `https://www.youtube.com/watch?v=...`）。
    pub url: Option<String>,
}

/// TMDB R18（`include_adult=true`）可见性诊断结果（MHTI 风格自检）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TmdbR18ProbeResult {
    /// API 凭据请求是否成功。
    pub ok: bool,
    /// 返回结果中是否检测到 `adult == true` 的 R18 条目。
    pub adult_results_visible: bool,
    /// 本次诊断返回的条目总数。
    pub result_count: usize,
    /// 面向用户的诊断说明。
    pub message: String,
}

/// TMDB 客户端。
#[derive(Clone)]
pub struct TmdbClient {
    api_base: String,
    image_base: String,
    api_key: Option<String>,
    client: reqwest::Client,
}

impl fmt::Debug for TmdbClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TmdbClient")
            .field("api_base", &self.api_base)
            .field("image_base", &self.image_base)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .finish()
    }
}

impl TmdbClient {
    /// 使用官方默认基地址创建 TMDB 客户端。
    ///
    /// 当未传入用户凭据时，自动检查编译期可选环境变量 `FIRA_TMDB_API_KEY`（开源开发构建默认为空）。
    pub fn new(api_key: Option<String>) -> Result<Self> {
        let effective_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty())
            .or_else(|| {
                option_env!("FIRA_TMDB_API_KEY")
                    .map(str::trim)
                    .filter(|k| !k.is_empty())
                    .map(str::to_string)
            });
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(12))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build TMDB HTTP client: {e}")))?;
        Self::with_endpoints(
            DEFAULT_TMDB_API_BASE,
            DEFAULT_TMDB_IMAGE_BASE,
            effective_key,
            client,
        )
    }

    /// 使用自定义 API 与图片基地址创建 TMDB 客户端（便于代理与离线单测）。
    pub fn with_endpoints(
        api_base: impl Into<String>,
        image_base: impl Into<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let api_base_str = api_base.into();
        let image_base_str = image_base.into();
        url::Url::parse(api_base_str.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TMDB api_base: {e}")))?;
        url::Url::parse(image_base_str.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TMDB image_base: {e}")))?;

        let cleaned_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());

        Ok(Self {
            api_base: api_base_str.trim().trim_end_matches('/').to_string(),
            image_base: image_base_str.trim().trim_end_matches('/').to_string(),
            api_key: cleaned_key,
            client,
        })
    }

    /// 是否已配置有效的 TMDB 凭据。
    pub fn is_configured(&self) -> bool {
        self.api_key.is_some()
    }

    /// 当前凭据是否按 v4 Read Access Token（Bearer）模式发送。
    pub fn uses_bearer_auth(&self) -> bool {
        self.api_key.as_deref().is_some_and(is_bearer_token)
    }

    /// API 基地址。
    pub fn api_base(&self) -> &str {
        &self.api_base
    }

    /// 图片基地址。
    pub fn image_base(&self) -> &str {
        &self.image_base
    }

    /// 检索电影或剧集元数据（严格默认 `include_adult=false`）。
    pub async fn search(
        &self,
        kind: MediaKind,
        query: &str,
        year: Option<i32>,
    ) -> Result<Vec<EnrichMatch>> {
        self.search_with_options(kind, query, year, false).await
    }

    /// 检索电影或剧集元数据（显式控制 `include_adult`；仅当官方 NSFW 插件与 TMDB R18 开关同时启用时才可传 `true`）。
    pub async fn search_with_options(
        &self,
        kind: MediaKind,
        query: &str,
        year: Option<i32>,
        include_adult: bool,
    ) -> Result<Vec<EnrichMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };

        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let endpoint = if is_tv { "/search/tv" } else { "/search/movie" };
        let mut url = url::Url::parse(&format!("{}{}", self.api_base, endpoint))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB search URL: {e}")))?;

        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("query", trimmed);
            pairs.append_pair("language", "zh-CN");
            pairs.append_pair(
                "include_adult",
                if include_adult { "true" } else { "false" },
            );
            if let Some(y) = year {
                let param = if is_tv { "first_air_date_year" } else { "year" };
                pairs.append_pair(param, &y.to_string());
            }
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }

        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }

        let resp = req.send().await.map_err(|e| {
            // 使用 without_url() 确保不会泄露包含 api_key 的查询串。
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB search request failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB search failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB search response: {}", e.without_url()),
            )
        })?;

        let mut out = Vec::with_capacity(payload.results.len());
        for item in payload.results {
            if let Some(m) = self.item_to_match(item, is_tv) {
                out.push(m);
            }
        }
        Ok(out)
    }

    /// 按 TMDB 数字 ID 直接获取单部电影或剧集元数据（用于 Fix Match 手动绑定）。
    pub async fn fetch_by_id(&self, kind: MediaKind, tmdb_id: i64) -> Result<Option<EnrichMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        if tmdb_id <= 0 {
            return Ok(None);
        }
        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let endpoint = if is_tv {
            format!("/tv/{tmdb_id}")
        } else {
            format!("/movie/{tmdb_id}")
        };
        let mut url = url::Url::parse(&format!("{}{}", self.api_base, endpoint))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB detail URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("language", "zh-CN");
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }
        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB detail request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(None);
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB detail failed with HTTP {}", status.as_u16()),
            ));
        }
        let item: TmdbResultItem = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB detail response: {}", e.without_url()),
            )
        })?;
        Ok(self.item_to_match(item, is_tv))
    }

    /// 通过 TMDB `/find/{imdb_id}?external_source=imdb_id` 按 IMDb ID 反查元数据。
    pub async fn find_by_imdb_id(
        &self,
        kind: MediaKind,
        imdb_id: &str,
    ) -> Result<Option<EnrichMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let cleaned = imdb_id.trim();
        if cleaned.is_empty() {
            return Ok(None);
        }
        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let mut url = url::Url::parse(&format!("{}/find/{cleaned}", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB find URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("external_source", "imdb_id");
            pairs.append_pair("language", "zh-CN");
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }
        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB find request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(None);
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB find failed with HTTP {}", status.as_u16()),
            ));
        }
        let payload: TmdbFindResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB find response: {}", e.without_url()),
            )
        })?;
        if is_tv {
            if let Some(item) = payload.tv_results.into_iter().next() {
                return Ok(self.item_to_match(item, true));
            }
            if let Some(item) = payload.movie_results.into_iter().next() {
                return Ok(self.item_to_match(item, false));
            }
        } else {
            if let Some(item) = payload.movie_results.into_iter().next() {
                return Ok(self.item_to_match(item, false));
            }
            if let Some(item) = payload.tv_results.into_iter().next() {
                return Ok(self.item_to_match(item, true));
            }
        }
        Ok(None)
    }

    fn item_to_match(&self, item: TmdbResultItem, is_tv: bool) -> Option<EnrichMatch> {
        let title = if is_tv {
            item.name.or(item.title)
        } else {
            item.title.or(item.name)
        };
        let title = title
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())?;

        let original_title = if is_tv {
            item.original_name.or(item.original_title)
        } else {
            item.original_title.or(item.original_name)
        }
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

        let date_str = if is_tv {
            item.first_air_date.or(item.release_date)
        } else {
            item.release_date.or(item.first_air_date)
        };
        let parsed_year = date_str.as_deref().and_then(parse_year_prefix);

        let overview = item
            .overview
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());

        let rating = item
            .vote_average
            .filter(|v| v.is_finite() && *v > 0.0)
            .map(|v| (v as f32).clamp(0.0, 10.0));

        let poster_url = item
            .poster_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
            .map(|p| format!("{}/w500{}", self.image_base, ensure_leading_slash(p)));

        let backdrop_url = item
            .backdrop_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
            .map(|p| format!("{}/w1280{}", self.image_base, ensure_leading_slash(p)));

        Some(EnrichMatch {
            provider: "tmdb".to_string(),
            provider_id: item.id.to_string(),
            title,
            original_title,
            year: parsed_year,
            overview,
            rating,
            poster_url,
            backdrop_url,
        })
    }

    /// 拉取指定 TMDB 剧集某一季的全部单集元数据（中文标题、分集剧情简介、剧照与评分）。
    ///
    /// 调用 `GET /tv/{tv_id}/season/{season_no}?language=zh-CN`。
    pub async fn fetch_season_episodes(
        &self,
        tv_id: i64,
        season_no: u32,
    ) -> Result<Vec<crate::EpisodeMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(Vec::new());
        };
        if tv_id <= 0 {
            return Ok(Vec::new());
        }
        let mut url = url::Url::parse(&format!("{}/tv/{tv_id}/season/{season_no}", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB season URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("language", "zh-CN");
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }
        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB season request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("TMDB season failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSeasonResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB season response: {}", e.without_url()),
            )
        })?;

        let mut out = Vec::with_capacity(payload.episodes.len());
        for ep in payload.episodes {
            if ep.episode_number == 0 {
                continue;
            }
            let title = ep
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let overview = ep
                .overview
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let still_url = ep
                .still_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w500{}", self.image_base, ensure_leading_slash(p)));
            let rating = ep
                .vote_average
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));
            let duration_ms = ep.runtime.filter(|&m| m > 0).map(|m| m * 60_000);

            out.push(crate::EpisodeMatch {
                season_no: ep.season_number.unwrap_or(season_no),
                episode_no: ep.episode_number,
                title,
                original_title: None,
                overview,
                still_url,
                rating,
                duration_ms,
            });
        }
        Ok(out)
    }

    /// 拉取 TMDB 热门电影/剧集（`/trending/{media_type}/{time_window}`，严格 `include_adult=false`）。
    pub async fn trending(
        &self,
        media_type: &str,
        time_window: &str,
        page: u32,
        language: Option<&str>,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        let norm_media = match media_type.trim().to_ascii_lowercase().as_str() {
            "movie" => "movie",
            "tv" | "series" => "tv",
            _ => "all",
        };
        let norm_window = match time_window.trim().to_ascii_lowercase().as_str() {
            "day" => "day",
            _ => "week",
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");
        let safe_page = page.clamp(1, 50);

        let mut url = url::Url::parse(&format!(
            "{}/trending/{}/{}",
            self.api_base, norm_media, norm_window
        ))
        .map_err(|e| FiraError::invalid(format!("invalid TMDB trending URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("language", lang);
            pairs.append_pair("include_adult", "false");
            pairs.append_pair("page", &safe_page.to_string());
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }
        self.fetch_discover_list(url, key, norm_media).await
    }

    /// 拉取 TMDB 即将上映电影（`/movie/upcoming`，严格 `include_adult=false`）。
    pub async fn upcoming_movies(
        &self,
        page: u32,
        language: Option<&str>,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");
        let safe_page = page.clamp(1, 50);

        let mut url = url::Url::parse(&format!("{}/movie/upcoming", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB upcoming URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("language", lang);
            pairs.append_pair("include_adult", "false");
            pairs.append_pair("page", &safe_page.to_string());
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }
        self.fetch_discover_list(url, key, "movie").await
    }

    /// 拉取指定影片/剧集的官方预告片列表（`/{movie|tv}/{id}/videos`）。
    pub async fn videos(
        &self,
        media_type: &str,
        tmdb_id: i64,
        language: Option<&str>,
    ) -> Result<Vec<TmdbVideoItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        if tmdb_id <= 0 {
            return Ok(Vec::new());
        }
        let segment = match media_type.trim().to_ascii_lowercase().as_str() {
            "tv" | "series" => "tv",
            _ => "movie",
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");

        let mut url = url::Url::parse(&format!("{}/{}/{}/videos", self.api_base, segment, tmdb_id))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB videos URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("language", lang);
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }

        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB videos request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB videos failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbVideosResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB videos response: {}", e.without_url()),
            )
        })?;

        let mut out: Vec<TmdbVideoItem> = payload
            .results
            .into_iter()
            .filter_map(|v| {
                let key_str = v.key.trim().to_string();
                let name = v.name.trim().to_string();
                if key_str.is_empty() || name.is_empty() {
                    return None;
                }
                let site = v.site.trim().to_string();
                let canonical_url = match site.to_ascii_lowercase().as_str() {
                    "youtube" => Some(format!("https://www.youtube.com/watch?v={key_str}")),
                    "vimeo" => Some(format!("https://vimeo.com/{key_str}")),
                    _ => None,
                };
                Some(TmdbVideoItem {
                    id: v.id,
                    key: key_str,
                    name,
                    site,
                    video_type: v.video_type,
                    official: v.official,
                    published_at: v.published_at,
                    url: canonical_url,
                })
            })
            .collect();

        // Sort official trailers first.
        out.sort_by_key(|v| {
            let type_rank = match v.video_type.to_ascii_lowercase().as_str() {
                "trailer" => 0,
                "teaser" => 1,
                "clip" => 2,
                _ => 3,
            };
            (!v.official, type_rank)
        });
        Ok(out)
    }

    async fn fetch_discover_list(
        &self,
        url: url::Url,
        key: &str,
        fallback_media_type: &str,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB discover request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB discover failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse TMDB discover response: {}",
                    e.without_url()
                ),
            )
        })?;

        let mut out = Vec::with_capacity(payload.results.len());
        for item in payload.results {
            // Strictly reject adult items in the Cinema Discovery Hub.
            if item.adult == Some(true) {
                continue;
            }
            let item_media = item
                .media_type
                .as_deref()
                .map(|m| m.trim().to_ascii_lowercase())
                .filter(|m| matches!(m.as_str(), "movie" | "tv"))
                .unwrap_or_else(|| {
                    if fallback_media_type == "tv" || (item.name.is_some() && item.title.is_none())
                    {
                        "tv".to_string()
                    } else {
                        "movie".to_string()
                    }
                });
            let is_tv = item_media == "tv";
            let title = if is_tv {
                item.name.or(item.title)
            } else {
                item.title.or(item.name)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let Some(title) = title else {
                continue;
            };
            let original_title = if is_tv {
                item.original_name.or(item.original_title)
            } else {
                item.original_title.or(item.original_name)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let release_date = if is_tv {
                item.first_air_date.or(item.release_date)
            } else {
                item.release_date.or(item.first_air_date)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let year = release_date.as_deref().and_then(parse_year_prefix);
            let overview = item
                .overview
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let rating = item
                .vote_average
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));
            let poster_url = item
                .poster_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w500{}", self.image_base, ensure_leading_slash(p)));
            let backdrop_url = item
                .backdrop_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w780{}", self.image_base, ensure_leading_slash(p)));

            out.push(TmdbDiscoverItem {
                tmdb_id: item.id,
                media_type: item_media,
                title,
                original_title,
                year,
                release_date,
                overview,
                rating,
                poster_url,
                backdrop_url,
                genre_ids: item.genre_ids,
            });
        }
        Ok(out)
    }

    /// 诊断当前 TMDB API Key / Bearer Token 是否已开启成人内容可见性（`include_adult=true`）。
    pub async fn test_r18_visibility(&self) -> Result<TmdbR18ProbeResult> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(TmdbR18ProbeResult {
                ok: false,
                adult_results_visible: false,
                result_count: 0,
                message: "TMDB API key is not configured".to_string(),
            });
        };

        let mut url = url::Url::parse(&format!("{}/search/movie", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TMDB R18 probe URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("query", "adult");
            pairs.append_pair("language", "en-US");
            pairs.append_pair("include_adult", "true");
            pairs.append_pair("page", "1");
            if !is_bearer_token(key) {
                pairs.append_pair("api_key", key);
            }
        }

        let mut req = self.client.get(url);
        if is_bearer_token(key) {
            req = req.bearer_auth(key);
        }

        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB R18 probe request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if !status.is_success() {
            return Ok(TmdbR18ProbeResult {
                ok: false,
                adult_results_visible: false,
                result_count: 0,
                message: format!("TMDB returned HTTP {}", status.as_u16()),
            });
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse TMDB R18 probe response: {}",
                    e.without_url()
                ),
            )
        })?;
        let result_count = payload.results.len();
        let adult_results_visible = payload.results.iter().any(|item| item.adult == Some(true));
        let message = if adult_results_visible {
            format!("TMDB R18 visibility confirmed ({result_count} results)")
        } else {
            format!(
                "TMDB API reachable ({result_count} results), but no adult-flagged entries were returned; check TMDB account adult content preference"
            )
        };
        Ok(TmdbR18ProbeResult {
            ok: true,
            adult_results_visible,
            result_count,
            message,
        })
    }

    /// 通过内置 HTTP 客户端拉取指定图片 URL 的原始字节。
    pub async fn fetch_image_bytes(&self, url: &str) -> Result<Vec<u8>> {
        let parsed = url::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TMDB image URL: {e}")))?;
        let resp = self.client.get(parsed).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB image fetch failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if !status.is_success() {
            let code = match status.as_u16() {
                404 => ErrorCode::NotFound,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB image fetch returned HTTP {}", status.as_u16()),
            ));
        }
        let bytes = resp.bytes().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("TMDB image body read failed: {}", e.without_url()),
            )
        })?;
        Ok(bytes.to_vec())
    }
}

fn is_bearer_token(key: &str) -> bool {
    key.starts_with("eyJ") || key.len() > 64
}

fn ensure_leading_slash(path: &str) -> String {
    if path.starts_with('/') {
        path.to_string()
    } else {
        format!("/{path}")
    }
}

pub(crate) fn parse_year_prefix(date: &str) -> Option<i32> {
    let trimmed = date.trim();
    if trimmed.len() < 4 {
        return None;
    }
    let prefix = trimmed.get(0..4)?;
    prefix
        .parse::<i32>()
        .ok()
        .filter(|y| (1880..=2100).contains(y))
}

#[derive(Debug, Deserialize)]
struct TmdbSeasonResponse {
    #[serde(default)]
    episodes: Vec<TmdbEpisodeItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbEpisodeItem {
    season_number: Option<u32>,
    episode_number: u32,
    name: Option<String>,
    overview: Option<String>,
    still_path: Option<String>,
    vote_average: Option<f64>,
    runtime: Option<u64>,
}

#[derive(Debug, Deserialize)]
struct TmdbSearchResponse {
    #[serde(default)]
    results: Vec<TmdbResultItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbFindResponse {
    #[serde(default)]
    movie_results: Vec<TmdbResultItem>,
    #[serde(default)]
    tv_results: Vec<TmdbResultItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbVideosResponse {
    #[serde(default)]
    results: Vec<TmdbRawVideoItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbRawVideoItem {
    #[serde(default)]
    id: String,
    #[serde(default)]
    key: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    site: String,
    #[serde(default, rename = "type")]
    video_type: String,
    #[serde(default)]
    official: bool,
    #[serde(default)]
    published_at: Option<String>,
}

#[derive(Debug, Deserialize)]
struct TmdbResultItem {
    id: i64,
    #[serde(default)]
    media_type: Option<String>,
    title: Option<String>,
    original_title: Option<String>,
    name: Option<String>,
    original_name: Option<String>,
    release_date: Option<String>,
    first_air_date: Option<String>,
    overview: Option<String>,
    vote_average: Option<f64>,
    poster_path: Option<String>,
    backdrop_path: Option<String>,
    #[serde(default)]
    genre_ids: Vec<i32>,
    #[serde(default)]
    adult: Option<bool>,
}
