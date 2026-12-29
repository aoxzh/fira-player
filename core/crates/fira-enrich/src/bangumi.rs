// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Bangumi（番组计划）番剧元数据检索客户端。
//!
//! 优先调用 `POST /v0/search/subjects`（限定动画条目 `type = [2]`），
//! 当服务端不支持 v0 端点时回退至 `GET /search/subject/{keyword}?type=2&responseGroup=large`。

use crate::tmdb::parse_year_prefix;
use crate::EnrichMatch;
use fira_types::{ErrorCode, FiraError, Result};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde::Deserialize;
use std::fmt;
use std::time::Duration;

/// 默认 Bangumi API 基地址。
pub const DEFAULT_BANGUMI_API_BASE: &str = "https://api.bgm.tv";

/// 发送给 Bangumi 等公开 API 的标准 `User-Agent`。
pub const BANGUMI_USER_AGENT: &str = "FiraPlayer/0.1 (https://github.com/aoxzh/fira-player)";

/// Bangumi 分集记录（含官方分集 `id`，用于 E2E 同步分集已看状态）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BangumiEpisode {
    /// Bangumi 分集唯一 ID（用于 Bangumi v0 分集进度同步接口）。
    pub id: u64,
    /// Bangumi 分集类型（`0` = 本篇正片，`1` = SP 特别篇）。
    pub ep_type: u8,
    /// 归一化季号（本篇 `1`，SP `0`）。
    pub season_no: u32,
    /// 归一化集号（取 `ep` 或 `sort`）。
    pub episode_no: u32,
    /// 原始排序号（`sort` 取整）。
    pub sort: Option<u32>,
}

/// Bangumi 客户端。
#[derive(Clone)]
pub struct BangumiClient {
    api_base: String,
    access_token: Option<String>,
    enabled: bool,
    client: reqwest::Client,
}

impl fmt::Debug for BangumiClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BangumiClient")
            .field("api_base", &self.api_base)
            .field("enabled", &self.enabled)
            .field(
                "access_token",
                &self.access_token.as_ref().map(|_| "[REDACTED]"),
            )
            .finish()
    }
}

impl BangumiClient {
    /// 使用官方默认基地址创建 Bangumi 客户端。
    pub fn new(access_token: Option<String>) -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(12))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build Bangumi HTTP client: {e}"))
            })?;
        Self::with_endpoint(DEFAULT_BANGUMI_API_BASE, access_token, client)
    }

    /// 使用自定义 API 基地址创建 Bangumi 客户端（便于代理与离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        access_token: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid Bangumi api_base: {e}")))?;
        let cleaned_token = access_token
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty());

        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            access_token: cleaned_token,
            enabled: true,
            client,
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_BANGUMI_API_BASE.to_string(),
            access_token: None,
            enabled: false,
            client: reqwest::Client::new(),
        }
    }

    /// 是否处于启用状态。
    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    /// API 基地址。
    pub fn api_base(&self) -> &str {
        &self.api_base
    }

    /// 搜索番剧 / 动画条目（`type = [2]`）。
    pub async fn search_anime(&self, keyword: &str, limit: usize) -> Result<Vec<EnrichMatch>> {
        self.search_subjects(keyword, &[2], limit).await
    }

    /// 按是否包含三次元真人影视检索条目（`include_live_action = true` 时检索 `type = [2, 6]`，否则 `[2]`）。
    pub async fn search(
        &self,
        keyword: &str,
        include_live_action: bool,
        limit: usize,
    ) -> Result<Vec<EnrichMatch>> {
        if include_live_action {
            self.search_subjects(keyword, &[2, 6], limit).await
        } else {
            self.search_subjects(keyword, &[2], limit).await
        }
    }

    /// 按指定 Bangumi 条目类型集合检索（如 `[2]` 为动画、`[6]` 为三次元真人电影/剧集、`[2, 6]` 为动画+真人）。
    pub async fn search_subjects(
        &self,
        keyword: &str,
        subject_types: &[u8],
        limit: usize,
    ) -> Result<Vec<EnrichMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed = keyword.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let capped_limit = limit.clamp(1, 20);
        let types: &[u8] = if subject_types.is_empty() {
            &[2]
        } else {
            subject_types
        };

        match self.search_v0(trimmed, types, capped_limit).await {
            Ok(Some(items)) => Ok(items),
            Ok(None) => self.search_legacy(trimmed, types, capped_limit).await,
            Err(err) => Err(err),
        }
    }

    async fn search_v0(
        &self,
        keyword: &str,
        subject_types: &[u8],
        limit: usize,
    ) -> Result<Option<Vec<EnrichMatch>>> {
        let url = format!("{}/v0/search/subjects?limit={limit}", self.api_base);
        let mut req = self
            .client
            .post(&url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .json(&serde_json::json!({
                "keyword": keyword,
                "filter": {
                    "type": subject_types
                }
            }));

        if let Some(token) = self.access_token.as_deref() {
            req = req.bearer_auth(token);
        }

        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("Bangumi v0 search failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status().as_u16();
        if matches!(status, 404 | 405 | 501) {
            return Ok(None);
        }
        if !resp.status().is_success() {
            return Err(map_bangumi_status(status));
        }

        let body: BgmV0Response = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse Bangumi v0 response: {}", e.without_url()),
            )
        })?;

        let items: Vec<EnrichMatch> = body.data.into_iter().filter_map(subject_to_match).collect();
        Ok(Some(items))
    }

    async fn search_legacy(
        &self,
        keyword: &str,
        subject_types: &[u8],
        limit: usize,
    ) -> Result<Vec<EnrichMatch>> {
        let encoded = utf8_percent_encode(keyword, NON_ALPHANUMERIC).to_string();
        let url = if subject_types.len() == 1 {
            format!(
                "{}/search/subject/{encoded}?type={}&responseGroup=large&max_results={limit}",
                self.api_base, subject_types[0]
            )
        } else {
            format!(
                "{}/search/subject/{encoded}?responseGroup=large&max_results={limit}",
                self.api_base
            )
        };
        let mut req = self
            .client
            .get(&url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT);
        if let Some(token) = self.access_token.as_deref() {
            req = req.bearer_auth(token);
        }

        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("Bangumi legacy search failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status().as_u16();
        if status == 404 {
            return Ok(Vec::new());
        }
        if !resp.status().is_success() {
            return Err(map_bangumi_status(status));
        }

        let body: BgmLegacyResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse Bangumi legacy response: {}",
                    e.without_url()
                ),
            )
        })?;

        Ok(body.list.into_iter().filter_map(subject_to_match).collect())
    }

    /// 按 Bangumi 条目 ID 直接拉取条目元数据（`GET /v0/subjects/{subject_id}`，回退 `/subject/{subject_id}`）。
    pub async fn fetch_subject(&self, subject_id: i64) -> Result<Option<EnrichMatch>> {
        if !self.enabled || subject_id <= 0 {
            return Ok(None);
        }
        let v0_url = format!("{}/v0/subjects/{subject_id}", self.api_base);
        let mut req = self
            .client
            .get(&v0_url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT);
        if let Some(token) = self.access_token.as_deref() {
            req = req.bearer_auth(token);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("Bangumi subject request failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status().as_u16();
        if status == 404 {
            return Ok(None);
        }
        if matches!(status, 405 | 501) {
            let legacy_url = format!("{}/subject/{subject_id}?responseGroup=large", self.api_base);
            let mut lreq = self
                .client
                .get(&legacy_url)
                .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT);
            if let Some(token) = self.access_token.as_deref() {
                lreq = lreq.bearer_auth(token);
            }
            let lresp = lreq.send().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("Bangumi legacy subject request failed: {}", e.without_url()),
                )
            })?;
            if lresp.status().as_u16() == 404 {
                return Ok(None);
            }
            if !lresp.status().is_success() {
                return Err(map_bangumi_status(lresp.status().as_u16()));
            }
            let subject: BgmSubject = lresp.json().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Decode,
                    format!(
                        "failed to parse Bangumi legacy subject: {}",
                        e.without_url()
                    ),
                )
            })?;
            return Ok(subject_to_match(subject));
        }
        if !resp.status().is_success() {
            return Err(map_bangumi_status(status));
        }
        let subject: BgmSubject = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse Bangumi v0 subject: {}", e.without_url()),
            )
        })?;
        Ok(subject_to_match(subject))
    }

    /// 拉取指定 Bangumi 条目的分集列表（含中文分集标题、原名与分集剧情简介 `desc`，无需 API Key）。
    ///
    /// 调用 `GET /v0/episodes?subject_id={subject_id}&limit=100`；`type = 0` 映射为第 1 季正片，
    /// `type = 1`（SP）映射为第 0 季特别篇。
    pub async fn fetch_episodes(&self, subject_id: i64) -> Result<Vec<crate::EpisodeMatch>> {
        if !self.enabled || subject_id <= 0 {
            return Ok(Vec::new());
        }
        let mut all = Vec::new();
        for page in 0..2usize {
            let offset = page * 100;
            let url = format!(
                "{}/v0/episodes?subject_id={subject_id}&limit=100&offset={offset}",
                self.api_base
            );
            let mut req = self
                .client
                .get(&url)
                .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT);
            if let Some(token) = self.access_token.as_deref() {
                req = req.bearer_auth(token);
            }
            let resp = req.send().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("Bangumi episodes request failed: {}", e.without_url()),
                )
            })?;
            let status = resp.status().as_u16();
            if status == 404 {
                break;
            }
            if !resp.status().is_success() {
                return Err(map_bangumi_status(status));
            }
            let body: BgmEpisodesResponse = resp.json().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Decode,
                    format!(
                        "failed to parse Bangumi episodes response: {}",
                        e.without_url()
                    ),
                )
            })?;
            let batch_len = body.data.len();
            for ep in body.data {
                let season_no = match ep.ep_type {
                    0 => 1u32,
                    1 => 0u32,
                    _ => continue,
                };
                let raw_no = ep.ep.or(ep.sort).unwrap_or(0.0);
                if raw_no <= 0.0 {
                    continue;
                }
                let episode_no = raw_no.round() as u32;
                let name_cn = ep
                    .name_cn
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToString::to_string);
                let name_orig = ep
                    .name
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToString::to_string);
                let title = name_cn.clone().or_else(|| name_orig.clone());
                let overview = ep
                    .desc
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToString::to_string);
                let duration_ms = ep.duration_seconds.filter(|&s| s > 0).map(|s| s * 1000);
                all.push(crate::EpisodeMatch {
                    season_no,
                    episode_no,
                    title,
                    original_title: name_orig,
                    overview,
                    still_url: None,
                    rating: None,
                    duration_ms,
                });
            }
            if batch_len < 100 || all.len() >= body.total {
                break;
            }
        }
        Ok(all)
    }

    /// 拉取指定 Bangumi 条目的原始分集列表（含官方 `episode_id`，供 Scrobbler 映射 `bangumi_episode_id`）。
    pub async fn fetch_bangumi_episodes(&self, subject_id: u64) -> Result<Vec<BangumiEpisode>> {
        if !self.enabled || subject_id == 0 {
            return Ok(Vec::new());
        }
        let mut all = Vec::new();
        let mut seen = 0usize;
        for page in 0..10usize {
            let offset = page * 100;
            let url = format!(
                "{}/v0/episodes?subject_id={subject_id}&limit=100&offset={offset}",
                self.api_base
            );
            let mut req = self
                .client
                .get(&url)
                .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT);
            if let Some(token) = self.access_token.as_deref() {
                req = req.bearer_auth(token);
            }
            let resp = req.send().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("Bangumi episodes request failed: {}", e.without_url()),
                )
            })?;
            let status = resp.status().as_u16();
            if status == 404 {
                break;
            }
            if !resp.status().is_success() {
                return Err(map_bangumi_status(status));
            }
            let body: BgmEpisodesResponse = resp.json().await.map_err(|e| {
                FiraError::new(
                    ErrorCode::Decode,
                    format!(
                        "failed to parse Bangumi episodes response: {}",
                        e.without_url()
                    ),
                )
            })?;
            let batch_len = body.data.len();
            seen += batch_len;
            for ep in body.data {
                if ep.id == 0 {
                    continue;
                }
                let season_no = match ep.ep_type {
                    0 => 1u32,
                    1 => 0u32,
                    _ => continue,
                };
                let raw_no = ep.ep.or(ep.sort).unwrap_or(0.0);
                if raw_no <= 0.0 {
                    continue;
                }
                let episode_no = raw_no.round() as u32;
                let sort = ep
                    .sort
                    .filter(|v| v.is_finite() && *v > 0.0)
                    .map(|v| v.round() as u32);
                all.push(BangumiEpisode {
                    id: ep.id,
                    ep_type: ep.ep_type,
                    season_no,
                    episode_no,
                    sort,
                });
            }
            if batch_len < 100 || (body.total > 0 && seen >= body.total) {
                break;
            }
        }
        Ok(all)
    }
}

#[derive(Debug, Deserialize)]
struct BgmEpisodesResponse {
    #[serde(default)]
    total: usize,
    #[serde(default)]
    data: Vec<BgmEpisodeItem>,
}

#[derive(Debug, Deserialize)]
struct BgmEpisodeItem {
    #[serde(default)]
    id: u64,
    #[serde(rename = "type", default)]
    ep_type: u8,
    ep: Option<f64>,
    sort: Option<f64>,
    name: Option<String>,
    name_cn: Option<String>,
    desc: Option<String>,
    duration_seconds: Option<u64>,
}

fn map_bangumi_status(status: u16) -> FiraError {
    let code = match status {
        401 | 403 => ErrorCode::Auth,
        429 | 503 => ErrorCode::RateLimited,
        500..=599 => ErrorCode::Network,
        _ => ErrorCode::Internal,
    };
    FiraError::new(code, format!("Bangumi search failed with HTTP {status}"))
}

fn subject_to_match(item: BgmSubject) -> Option<EnrichMatch> {
    let name = item.name.trim().to_string();
    let name_cn = item
        .name_cn
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);

    let (title, original_title) = match name_cn {
        Some(cn) => {
            let orig = if !name.is_empty() && name != cn {
                Some(name)
            } else {
                None
            };
            (cn, orig)
        }
        None => {
            if name.is_empty() {
                return None;
            }
            (name, None)
        }
    };

    let year = item
        .date
        .as_deref()
        .or(item.air_date.as_deref())
        .and_then(parse_year_prefix);

    let overview = item
        .summary
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);

    let rating = item
        .rating
        .and_then(|r| r.score)
        .filter(|s| s.is_finite() && *s > 0.0)
        .map(|s| (s as f32).clamp(0.0, 10.0));

    let poster_url = item.images.and_then(|imgs| {
        imgs.large
            .or(imgs.common)
            .or(imgs.medium)
            .map(|u| u.trim().to_string())
            .filter(|u| !u.is_empty())
    });

    Some(EnrichMatch {
        provider: "bangumi".to_string(),
        provider_id: item.id.to_string(),
        title,
        original_title,
        year,
        overview,
        rating,
        poster_url,
        backdrop_url: None,
    })
}

#[derive(Debug, Deserialize)]
struct BgmV0Response {
    #[serde(default)]
    data: Vec<BgmSubject>,
}

#[derive(Debug, Deserialize)]
struct BgmLegacyResponse {
    #[serde(default)]
    list: Vec<BgmSubject>,
}

#[derive(Debug, Deserialize)]
struct BgmSubject {
    id: i64,
    #[serde(default)]
    name: String,
    name_cn: Option<String>,
    summary: Option<String>,
    date: Option<String>,
    air_date: Option<String>,
    rating: Option<BgmRating>,
    images: Option<BgmImages>,
}

#[derive(Debug, Deserialize)]
struct BgmRating {
    score: Option<f64>,
}

#[derive(Debug, Deserialize)]
struct BgmImages {
    large: Option<String>,
    common: Option<String>,
    medium: Option<String>,
}
