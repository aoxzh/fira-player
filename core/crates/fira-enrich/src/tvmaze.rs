// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TVMaze 公开剧集元数据检索客户端（无需 API Key）。
//!
//! 调用 `GET /search/shows?q={query}` 获取剧集标题、首播年份、清洗后的纯文本简介、评分与海报。

use crate::bangumi::BANGUMI_USER_AGENT;
use crate::tmdb::parse_year_prefix;
use crate::{strip_html_tags, EnrichMatch};
use fira_types::{ErrorCode, FiraError, Result};
use serde::Deserialize;
use std::time::Duration;

/// 默认 TVMaze API 基地址。
pub const DEFAULT_TVMAZE_API_BASE: &str = "https://api.tvmaze.com";

/// TVMaze 客户端（零密钥公开接口，专精电视剧集）。
#[derive(Debug, Clone)]
pub struct TvMazeClient {
    api_base: String,
    enabled: bool,
    client: reqwest::Client,
}

impl TvMazeClient {
    /// 使用官方默认基地址创建 TVMaze 客户端（10 秒超时）。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build TVMaze HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_TVMAZE_API_BASE, client)
    }

    /// 使用自定义 API 基地址创建 TVMaze 客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl Into<String>, client: reqwest::Client) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TVMaze api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            enabled: true,
            client,
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_TVMAZE_API_BASE.to_string(),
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

    /// 按剧名搜索电视剧集条目。
    pub async fn search_shows(&self, query: &str) -> Result<Vec<EnrichMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let mut url = url::Url::parse(&format!("{}/search/shows", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TVMaze search URL: {e}")))?;
        url.query_pairs_mut().append_pair("q", trimmed);

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("TVMaze search request failed: {}", e.without_url()),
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
                format!("TVMaze search failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: Vec<TvMazeSearchEntry> = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse TVMaze search response: {}",
                    e.without_url()
                ),
            )
        })?;

        let mut out = Vec::with_capacity(payload.len());
        for entry in payload {
            let show = entry.show;
            let title = show.name.trim().to_string();
            if title.is_empty() {
                continue;
            }

            let year = show.premiered.as_deref().and_then(parse_year_prefix);

            let overview = show
                .summary
                .as_deref()
                .map(strip_html_tags)
                .filter(|s| !s.is_empty());

            let rating = show
                .rating
                .and_then(|r| r.average)
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));

            let poster_url = show.image.and_then(|img| {
                img.original
                    .or(img.medium)
                    .map(|u| u.trim().to_string())
                    .filter(|u| !u.is_empty())
            });

            out.push(EnrichMatch {
                provider: "tvmaze".to_string(),
                provider_id: show.id.to_string(),
                title,
                original_title: None,
                year,
                overview,
                rating,
                poster_url,
                backdrop_url: None,
            });
        }

        Ok(out)
    }

    /// 拉取指定 TVMaze 剧集的完整分集列表（含分集标题、清洗后的剧情简介、剧照与评分，无需 API Key）。
    ///
    /// 调用 `GET /shows/{show_id}/episodes?specials=1`。
    pub async fn fetch_episodes(&self, show_id: i64) -> Result<Vec<crate::EpisodeMatch>> {
        if !self.enabled || show_id <= 0 {
            return Ok(Vec::new());
        }
        let url = format!("{}/shows/{show_id}/episodes?specials=1", self.api_base);
        let resp = self
            .client
            .get(&url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("TVMaze episodes request failed: {}", e.without_url()),
                )
            })?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("TVMaze episodes failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: Vec<TvMazeEpisode> = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TVMaze episodes: {}", e.without_url()),
            )
        })?;

        let mut out = Vec::with_capacity(payload.len());
        let mut special_counter = 0u32;
        for ep in payload {
            let is_special =
                ep.ep_type.as_deref().is_some_and(|t| t != "regular") || ep.number.is_none();
            let (season_no, episode_no) = if is_special {
                special_counter += 1;
                (0u32, ep.number.unwrap_or(special_counter))
            } else {
                let s = ep.season.unwrap_or(1);
                let n = ep.number.unwrap_or(0);
                if n == 0 {
                    continue;
                }
                (s, n)
            };

            let title = ep
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let overview = ep
                .summary
                .as_deref()
                .map(strip_html_tags)
                .filter(|s| !s.is_empty());
            let still_url = ep.image.and_then(|img| {
                img.original
                    .or(img.medium)
                    .map(|u| u.trim().to_string())
                    .filter(|u| !u.is_empty())
            });
            let rating = ep
                .rating
                .and_then(|r| r.average)
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));
            let duration_ms = ep.runtime.filter(|&m| m > 0).map(|m| m * 60_000);

            out.push(crate::EpisodeMatch {
                season_no,
                episode_no,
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
}

#[derive(Debug, Deserialize)]
struct TvMazeEpisode {
    season: Option<u32>,
    number: Option<u32>,
    #[serde(rename = "type")]
    ep_type: Option<String>,
    name: Option<String>,
    summary: Option<String>,
    runtime: Option<u64>,
    rating: Option<TvMazeRating>,
    image: Option<TvMazeImage>,
}

#[derive(Debug, Deserialize)]
struct TvMazeSearchEntry {
    show: TvMazeShow,
}

#[derive(Debug, Deserialize)]
struct TvMazeShow {
    id: i64,
    #[serde(default)]
    name: String,
    premiered: Option<String>,
    summary: Option<String>,
    rating: Option<TvMazeRating>,
    image: Option<TvMazeImage>,
}

#[derive(Debug, Deserialize)]
struct TvMazeRating {
    average: Option<f64>,
}

#[derive(Debug, Deserialize)]
struct TvMazeImage {
    original: Option<String>,
    medium: Option<String>,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::Query;
    use axum::routing::get;
    use axum::{Json, Router};
    use std::collections::HashMap;

    async fn mock_tvmaze_search(
        Query(params): Query<HashMap<String, String>>,
    ) -> Json<serde_json::Value> {
        let q = params.get("q").map(String::as_str).unwrap_or("");
        if q.contains("Breaking Bad") {
            return Json(serde_json::json!([
                {
                    "score": 0.91,
                    "show": {
                        "id": 169,
                        "name": "Breaking Bad",
                        "premiered": "2008-01-20",
                        "summary": "<p><b>Breaking Bad</b> follows protagonist Walter White.<br/>A chemistry teacher &amp; father.</p>",
                        "rating": { "average": 9.2 },
                        "image": {
                            "medium": "https://static.tvmaze.com/uploads/images/medium_portrait/0/2400.jpg",
                            "original": "https://static.tvmaze.com/uploads/images/original_untouched/0/2400.jpg"
                        }
                    }
                }
            ]));
        }
        Json(serde_json::json!([]))
    }

    async fn mock_tvmaze_episodes() -> Json<serde_json::Value> {
        Json(serde_json::json!([
            {
                "season": 1,
                "number": 1,
                "type": "regular",
                "name": "Pilot",
                "summary": "<p>Walter White receives a grim diagnosis and turns to cooking meth.</p>",
                "runtime": 58,
                "rating": { "average": 8.9 },
                "image": { "original": "https://static.tvmaze.com/ep1.jpg" }
            },
            {
                "season": 1,
                "number": 2,
                "type": "regular",
                "name": "Cat's in the Bag...",
                "summary": "<p>Walt and Jesse attempt to tie up loose ends.</p>",
                "runtime": 48,
                "rating": { "average": 8.6 },
                "image": { "medium": "https://static.tvmaze.com/ep2.jpg" }
            }
        ]))
    }

    async fn spawn_mock_tvmaze() -> String {
        let app = Router::new()
            .route("/search/shows", get(mock_tvmaze_search))
            .route("/shows/{id}/episodes", get(mock_tvmaze_episodes));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        format!("http://{addr}")
    }

    #[tokio::test]
    async fn searches_series_strips_html_and_parses_rating() {
        let base = spawn_mock_tvmaze().await;
        let client = TvMazeClient::with_endpoint(base, reqwest::Client::new()).expect("client");

        let hits = client.search_shows("Breaking Bad").await.expect("search");
        assert_eq!(hits.len(), 1);
        let show = &hits[0];
        assert_eq!(show.provider, "tvmaze");
        assert_eq!(show.provider_id, "169");
        assert_eq!(show.title, "Breaking Bad");
        assert_eq!(show.year, Some(2008));
        assert_eq!(
            show.overview.as_deref(),
            Some("Breaking Bad follows protagonist Walter White.\nA chemistry teacher & father.")
        );
        assert!((show.rating.expect("rating") - 9.2).abs() < 0.01);
        assert_eq!(
            show.poster_url.as_deref(),
            Some("https://static.tvmaze.com/uploads/images/original_untouched/0/2400.jpg")
        );

        let eps = client.fetch_episodes(169).await.expect("episodes");
        assert_eq!(eps.len(), 2);
        assert_eq!(eps[0].season_no, 1);
        assert_eq!(eps[0].episode_no, 1);
        assert_eq!(eps[0].title.as_deref(), Some("Pilot"));
        assert_eq!(
            eps[0].overview.as_deref(),
            Some("Walter White receives a grim diagnosis and turns to cooking meth.")
        );
        assert_eq!(
            eps[0].still_url.as_deref(),
            Some("https://static.tvmaze.com/ep1.jpg")
        );
        assert_eq!(eps[0].duration_ms, Some(58 * 60_000));
    }
}
