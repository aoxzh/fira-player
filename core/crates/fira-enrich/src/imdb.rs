// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! IMDb Suggestion 公开 CDN 检索客户端（无需 API Key）。
//!
//! 调用 `GET {api_base}/suggestion/{first_char}/{encoded_query}.json`，
//! 严格过滤仅保留 `tt` 前缀的影视条目（排除 `nm` 演职人员等非影视项），并按 `qid` 区分电影与剧集。

use crate::bangumi::BANGUMI_USER_AGENT;
use crate::EnrichMatch;
use fira_types::{ErrorCode, FiraError, MediaKind, Result};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde::Deserialize;
use std::time::Duration;

/// 默认 IMDb Suggestion CDN 基地址。
pub const DEFAULT_IMDB_API_BASE: &str = "https://v3.sg.media-imdb.com";

/// IMDb Suggestion 客户端（零密钥公开接口）。
#[derive(Debug, Clone)]
pub struct ImdbSuggestClient {
    api_base: String,
    enabled: bool,
    client: reqwest::Client,
}

impl ImdbSuggestClient {
    /// 使用官方默认基地址创建 IMDb Suggestion 客户端（10 秒超时）。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build IMDb HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_IMDB_API_BASE, client)
    }

    /// 使用自定义 API 基地址创建 IMDb Suggestion 客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl Into<String>, client: reqwest::Client) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid IMDb api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            enabled: true,
            client,
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_IMDB_API_BASE.to_string(),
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

    /// 按媒体类型（电影/剧集）检索 IMDb 条目。
    pub async fn search(&self, kind: MediaKind, query: &str) -> Result<Vec<EnrichMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let first_char = suggestion_prefix_char(trimmed);
        let lowered = trimmed.to_lowercase();
        let encoded = utf8_percent_encode(&lowered, NON_ALPHANUMERIC).to_string();
        let url = format!("{}/suggestion/{first_char}/{encoded}.json", self.api_base);

        let resp = self
            .client
            .get(&url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("IMDb suggest request failed: {}", e.without_url()),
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
                format!("IMDb suggest failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: ImdbSuggestResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse IMDb suggest response: {}", e.without_url()),
            )
        })?;

        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );

        let mut out = Vec::with_capacity(payload.d.len());
        for item in payload.d {
            if !item.id.starts_with("tt") {
                continue;
            }
            if !matches_kind(&item, is_tv) {
                continue;
            }
            let title = item.l.trim().to_string();
            if title.is_empty() {
                continue;
            }
            let year = item.y.filter(|y| (1880..=2100).contains(y));
            let poster_url = item
                .i
                .and_then(|img| img.image_url)
                .map(|u| u.trim().to_string())
                .filter(|u| !u.is_empty());

            out.push(EnrichMatch {
                provider: "imdb".to_string(),
                provider_id: item.id,
                title,
                original_title: None,
                year,
                overview: None,
                rating: None,
                poster_url,
                backdrop_url: None,
            });
        }

        Ok(out)
    }
}

fn suggestion_prefix_char(query: &str) -> char {
    match query.chars().next() {
        Some(ch) if ch.is_ascii_alphanumeric() => ch.to_ascii_lowercase(),
        _ => 'x',
    }
}

fn matches_kind(item: &ImdbSuggestItem, is_tv: bool) -> bool {
    if let Some(qid) = item.qid.as_deref() {
        let qid_lower = qid.trim().to_ascii_lowercase();
        return if is_tv {
            matches!(qid_lower.as_str(), "tvseries" | "tvminiseries")
        } else {
            matches!(qid_lower.as_str(), "movie" | "tvmovie")
        };
    }
    if let Some(q) = item.q.as_deref() {
        let q_lower = q.trim().to_ascii_lowercase();
        return if is_tv {
            matches!(q_lower.as_str(), "tv series" | "tv mini-series")
        } else {
            matches!(q_lower.as_str(), "feature" | "tv movie")
        };
    }
    false
}

#[derive(Debug, Deserialize)]
struct ImdbSuggestResponse {
    #[serde(default)]
    d: Vec<ImdbSuggestItem>,
}

#[derive(Debug, Deserialize)]
struct ImdbSuggestItem {
    id: String,
    #[serde(default)]
    l: String,
    qid: Option<String>,
    q: Option<String>,
    y: Option<i32>,
    i: Option<ImdbImage>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ImdbImage {
    image_url: Option<String>,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::Path;
    use axum::routing::get;
    use axum::{Json, Router};

    async fn mock_imdb_suggest(
        Path((first_char, _query)): Path<(String, String)>,
    ) -> Json<serde_json::Value> {
        if first_char == "i" || first_char == "x" {
            return Json(serde_json::json!({
                "d": [
                    {
                        "id": "nm0634240",
                        "l": "Christopher Nolan",
                        "s": "Writer, Inception"
                    },
                    {
                        "id": "tt1375666",
                        "l": "Inception",
                        "qid": "movie",
                        "y": 2010,
                        "i": {
                            "imageUrl": "https://m.media-amazon.com/images/M/inception.jpg"
                        }
                    },
                    {
                        "id": "tt0903747",
                        "l": "Breaking Bad",
                        "qid": "tvSeries",
                        "y": 2008,
                        "i": {
                            "imageUrl": "https://m.media-amazon.com/images/M/breaking_bad.jpg"
                        }
                    }
                ]
            }));
        }
        Json(serde_json::json!({ "d": [] }))
    }

    async fn spawn_mock_imdb() -> String {
        let app = Router::new().route("/suggestion/{first}/{query}", get(mock_imdb_suggest));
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
    async fn filters_only_matching_tt_movies_and_ignores_people() {
        let base = spawn_mock_imdb().await;
        let client =
            ImdbSuggestClient::with_endpoint(base, reqwest::Client::new()).expect("client");

        let movies = client
            .search(MediaKind::Movie, "Inception")
            .await
            .expect("movie search");
        assert_eq!(movies.len(), 1);
        assert_eq!(movies[0].provider, "imdb");
        assert_eq!(movies[0].provider_id, "tt1375666");
        assert_eq!(movies[0].title, "Inception");
        assert_eq!(movies[0].year, Some(2010));
        assert_eq!(
            movies[0].poster_url.as_deref(),
            Some("https://m.media-amazon.com/images/M/inception.jpg")
        );

        let shows = client
            .search(MediaKind::Series, "Inception")
            .await
            .expect("series search");
        assert_eq!(shows.len(), 1);
        assert_eq!(shows[0].provider_id, "tt0903747");
        assert_eq!(shows[0].title, "Breaking Bad");
    }

    #[tokio::test]
    async fn uses_x_prefix_for_non_ascii_queries() {
        assert_eq!(suggestion_prefix_char("盗梦空间"), 'x');
        assert_eq!(suggestion_prefix_char("Inception"), 'i');
        assert_eq!(suggestion_prefix_char("2001"), '2');

        let base = spawn_mock_imdb().await;
        let client =
            ImdbSuggestClient::with_endpoint(base, reqwest::Client::new()).expect("client");
        let movies = client
            .search(MediaKind::Movie, "盗梦空间")
            .await
            .expect("cjk search");
        assert_eq!(movies.len(), 1);
        assert_eq!(movies[0].provider_id, "tt1375666");
    }
}
