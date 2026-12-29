// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TheTVDB API v4 客户端（可选用户 API Key + 可选订阅 PIN）。
//!
//! 内部自动执行 `/login` 并缓存 JWT Token（有效期内复用，过期自动重新换取）。
//! 日志与错误信息绝不输出 API Key、PIN 或 JWT 原文。

use crate::EnrichMatch;
use fira_types::{ErrorCode, FiraError, Result};
use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::RwLock;

/// 默认 TheTVDB API v4 基地址。
pub const DEFAULT_TVDB_API_BASE: &str = "https://api4.thetvdb.com/v4";

/// JWT 缓存默认有效期（TVDB JWT 实际有效期约 30 天，本地 conservative 缓存 24 小时）。
const TOKEN_TTL: Duration = Duration::from_secs(24 * 60 * 60);

#[derive(Debug, Clone)]
struct CachedToken {
    token: String,
    expires_at: Instant,
}

/// TheTVDB v4 剧集详情与多槽位艺术图。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TvdbSeriesDetail {
    /// 基础匹配信息。
    pub tvdb_id: i64,
    /// 主标题。
    pub title: String,
    /// 简介。
    pub overview: Option<String>,
    /// 首播年份。
    pub year: Option<i32>,
    /// 竖版海报 URL。
    pub poster_url: Option<String>,
    /// 横幅背景剧照 URL。
    pub backdrop_url: Option<String>,
    /// 透明台标 ClearLogo URL。
    pub clearlogo_url: Option<String>,
    /// 分季海报 URL（按季号索引）。
    pub season_posters: BTreeMap<u32, String>,
    /// 关联 IMDb ID。
    pub imdb_id: Option<String>,
    /// 关联 TMDB ID。
    pub tmdb_id: Option<i64>,
}

/// TheTVDB v4 客户端（内置 JWT 内存缓存）。
#[derive(Clone)]
pub struct TvdbClient {
    api_base: String,
    api_key: Option<String>,
    pin: Option<String>,
    token_cache: Arc<RwLock<Option<CachedToken>>>,
    client: reqwest::Client,
}

impl fmt::Debug for TvdbClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TvdbClient")
            .field("api_base", &self.api_base)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .field("has_pin", &self.pin.is_some())
            .finish()
    }
}

impl TvdbClient {
    /// 使用官方默认基地址创建 TheTVDB v4 客户端。
    pub fn new(api_key: Option<String>, pin: Option<String>) -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(12))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build TVDB HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_TVDB_API_BASE, api_key, pin, client)
    }

    /// 使用自定义 API 基地址创建 TheTVDB v4 客户端（便于离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        api_key: Option<String>,
        pin: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TVDB api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            api_key: api_key
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty()),
            pin: pin.map(|s| s.trim().to_string()).filter(|s| !s.is_empty()),
            token_cache: Arc::new(RwLock::new(None)),
            client,
        })
    }

    /// 是否已配置用户 API Key。
    pub fn is_configured(&self) -> bool {
        self.api_key.is_some()
    }

    /// 获取或刷新缓存的 JWT Bearer Token。
    pub async fn bearer_token(&self) -> Result<String> {
        {
            let guard = self.token_cache.read().await;
            if let Some(cached) = guard.as_ref() {
                if Instant::now() < cached.expires_at {
                    return Ok(cached.token.clone());
                }
            }
        }
        let Some(api_key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TVDB API key is not configured",
            ));
        };
        let mut body = serde_json::json!({ "apikey": api_key });
        if let Some(pin) = self.pin.as_deref() {
            body["pin"] = serde_json::Value::String(pin.to_string());
        }
        let resp = self
            .client
            .post(format!("{}/login", self.api_base))
            .json(&body)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("TVDB login failed: {}", e.without_url()),
                )
            })?;
        let status = resp.status();
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TVDB login HTTP {}", status.as_u16()),
            ));
        }
        let login: TvdbLoginResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("TVDB login JSON decode failed: {}", e.without_url()),
            )
        })?;
        let token = login
            .data
            .map(|d| d.token)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "TVDB login returned empty token"))?;
        let mut guard = self.token_cache.write().await;
        *guard = Some(CachedToken {
            token: token.clone(),
            expires_at: Instant::now() + TOKEN_TTL,
        });
        Ok(token)
    }

    /// 搜索剧集。
    pub async fn search_series(&self, query: &str) -> Result<Vec<EnrichMatch>> {
        if !self.is_configured() {
            return Ok(Vec::new());
        }
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let token = self.bearer_token().await?;
        let mut url = url::Url::parse(&format!("{}/search", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid TVDB search URL: {e}")))?;
        url.query_pairs_mut()
            .append_pair("query", trimmed)
            .append_pair("type", "series");

        let resp = self
            .client
            .get(url)
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("TVDB search failed: {}", e.without_url()),
                )
            })?;
        if resp.status().as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("TVDB search HTTP {}", resp.status().as_u16()),
            ));
        }
        let val: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("TVDB search decode failed: {}", e.without_url()),
            )
        })?;
        Ok(parse_tvdb_search(&val))
    }

    /// 拉取剧集扩展详情（包含分季海报、背景图、ClearLogo 与外部 ID 映射）。
    pub async fn fetch_series_extended(&self, tvdb_id: i64) -> Result<Option<TvdbSeriesDetail>> {
        if !self.is_configured() || tvdb_id <= 0 {
            return Ok(None);
        }
        let token = self.bearer_token().await?;
        let url = format!(
            "{}/series/{tvdb_id}/extended?meta=translations&short=false",
            self.api_base
        );
        let resp = self
            .client
            .get(url)
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("TVDB extended request failed: {}", e.without_url()),
                )
            })?;
        if resp.status().as_u16() == 404 {
            return Ok(None);
        }
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("TVDB extended HTTP {}", resp.status().as_u16()),
            ));
        }
        let val: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("TVDB extended decode failed: {}", e.without_url()),
            )
        })?;
        Ok(parse_tvdb_series_extended(&val))
    }
}

/// 解析 TheTVDB v4 `/search` 响应 JSON。
pub fn parse_tvdb_search(val: &serde_json::Value) -> Vec<EnrichMatch> {
    let Some(arr) = val.get("data").and_then(|v| v.as_array()) else {
        return Vec::new();
    };
    let mut out = Vec::with_capacity(arr.len());
    for item in arr {
        let Some(raw_id) = item
            .get("tvdb_id")
            .and_then(|v| {
                v.as_str()
                    .map(str::to_string)
                    .or_else(|| v.as_i64().map(|n| n.to_string()))
            })
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let title = item
            .get("name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty());
        let Some(title) = title else { continue };
        let year = item
            .get("year")
            .and_then(|v| {
                v.as_str()
                    .and_then(|s| s.parse::<i32>().ok())
                    .or_else(|| v.as_i64().map(|n| n as i32))
            })
            .or_else(|| {
                item.get("first_air_time")
                    .and_then(|v| v.as_str())
                    .and_then(crate::tmdb::parse_year_prefix)
            });
        out.push(EnrichMatch {
            provider: "tvdb".to_string(),
            provider_id: raw_id,
            title: title.to_string(),
            original_title: item
                .get("name")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string),
            year,
            overview: item
                .get("overview")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string),
            rating: None,
            poster_url: item
                .get("image_url")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string),
            backdrop_url: None,
        });
    }
    out
}

/// 解析 TheTVDB v4 `/series/{id}/extended` 响应 JSON。
pub fn parse_tvdb_series_extended(val: &serde_json::Value) -> Option<TvdbSeriesDetail> {
    let data = val.get("data")?;
    let tvdb_id = data.get("id").and_then(|v| v.as_i64())?;
    let title = data
        .get("name")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_string();
    let overview = data
        .get("overview")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);
    let year = data
        .get("year")
        .and_then(|v| {
            v.as_str()
                .and_then(|s| s.parse::<i32>().ok())
                .or_else(|| v.as_i64().map(|n| n as i32))
        })
        .or_else(|| {
            data.get("firstAired")
                .and_then(|v| v.as_str())
                .and_then(crate::tmdb::parse_year_prefix)
        });
    let poster_url = data
        .get("image")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);

    let mut backdrop_url = None;
    let mut clearlogo_url = None;
    if let Some(artworks) = data.get("artworks").and_then(|v| v.as_array()) {
        // TVDB artwork types: 2 = poster, 3 = background, 23 = clearlogo
        for art in artworks {
            let art_type = art.get("type").and_then(|v| v.as_u64()).unwrap_or(0);
            let url = art
                .get("image")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let Some(url) = url else { continue };
            if art_type == 3 && backdrop_url.is_none() {
                backdrop_url = Some(url.to_string());
            } else if art_type == 23 && clearlogo_url.is_none() {
                clearlogo_url = Some(url.to_string());
            }
        }
    }

    let mut season_posters = BTreeMap::new();
    if let Some(seasons) = data.get("seasons").and_then(|v| v.as_array()) {
        for s in seasons {
            let is_official_order = s
                .get("type")
                .and_then(|t| t.get("id"))
                .and_then(|v| v.as_u64())
                .unwrap_or(1)
                == 1;
            if !is_official_order {
                continue;
            }
            if let (Some(num), Some(img)) = (
                s.get("number").and_then(|v| v.as_u64()).map(|n| n as u32),
                s.get("image")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty()),
            ) {
                season_posters.entry(num).or_insert_with(|| img.to_string());
            }
        }
    }

    let mut imdb_id = None;
    let mut tmdb_id = None;
    if let Some(remote_ids) = data.get("remoteIds").and_then(|v| v.as_array()) {
        for r in remote_ids {
            let source = r
                .get("sourceName")
                .and_then(|v| v.as_str())
                .unwrap_or_default();
            let id_val = r
                .get("id")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty());
            let Some(id_val) = id_val else { continue };
            if source.eq_ignore_ascii_case("IMDB") && imdb_id.is_none() {
                imdb_id = Some(id_val.to_ascii_lowercase());
            } else if source.eq_ignore_ascii_case("TheMovieDB.com") && tmdb_id.is_none() {
                tmdb_id = id_val.parse::<i64>().ok();
            }
        }
    }

    Some(TvdbSeriesDetail {
        tvdb_id,
        title,
        overview,
        year,
        poster_url,
        backdrop_url,
        clearlogo_url,
        season_posters,
        imdb_id,
        tmdb_id,
    })
}

#[derive(Debug, Deserialize)]
struct TvdbLoginResponse {
    data: Option<TvdbLoginData>,
}

#[derive(Debug, Deserialize)]
struct TvdbLoginData {
    #[serde(default)]
    token: String,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::{
        routing::{get, post},
        Json, Router,
    };
    use serde_json::json;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[tokio::test]
    async fn caches_jwt_across_calls_and_parses_extended_series() {
        let login_hits = Arc::new(AtomicUsize::new(0));
        let hits_clone = Arc::clone(&login_hits);

        let app = Router::new()
            .route(
                "/v4/login",
                post(move || {
                    let h = Arc::clone(&hits_clone);
                    async move {
                        h.fetch_add(1, Ordering::SeqCst);
                        Json(json!({ "status": "success", "data": { "token": "jwt-abc-123" } }))
                    }
                }),
            )
            .route(
                "/v4/series/81189/extended",
                get(|| async {
                    Json(json!({
                        "data": {
                            "id": 81189,
                            "name": "Breaking Bad",
                            "overview": "A chemistry teacher turns to cooking meth.",
                            "year": "2008",
                            "image": "https://artworks.thetvdb.com/poster.jpg",
                            "artworks": [
                                { "type": 3, "image": "https://artworks.thetvdb.com/bg.jpg" },
                                { "type": 23, "image": "https://artworks.thetvdb.com/logo.png" }
                            ],
                            "seasons": [
                                { "number": 1, "image": "https://artworks.thetvdb.com/s1.jpg", "type": { "id": 1 } },
                                { "number": 2, "image": "https://artworks.thetvdb.com/s2.jpg", "type": { "id": 1 } }
                            ],
                            "remoteIds": [
                                { "sourceName": "IMDB", "id": "tt0903747" },
                                { "sourceName": "TheMovieDB.com", "id": "1396" }
                            ]
                        }
                    }))
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });

        let client = TvdbClient::with_endpoint(
            format!("http://{addr}/v4"),
            Some("test-key".to_string()),
            Some("1234".to_string()),
            reqwest::Client::new(),
        )
        .unwrap();

        let d1 = client.fetch_series_extended(81189).await.unwrap().unwrap();
        let d2 = client.fetch_series_extended(81189).await.unwrap().unwrap();
        assert_eq!(login_hits.load(Ordering::SeqCst), 1, "JWT must be cached");
        assert_eq!(d1.title, "Breaking Bad");
        assert_eq!(d1.year, Some(2008));
        assert_eq!(d1.imdb_id.as_deref(), Some("tt0903747"));
        assert_eq!(d1.tmdb_id, Some(1396));
        assert_eq!(
            d1.clearlogo_url.as_deref(),
            Some("https://artworks.thetvdb.com/logo.png")
        );
        assert_eq!(
            d1.season_posters.get(&1).map(String::as_str),
            Some("https://artworks.thetvdb.com/s1.jpg")
        );
        assert_eq!(d1, d2);

        srv.abort();
    }
}
