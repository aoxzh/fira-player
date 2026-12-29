// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! OMDb API 客户端（可选 BYOK 用户 API Key）。
//!
//! 补全 IMDb / 烂番茄（Rotten Tomatoes）/ Metacritic 多源评分、分级（`Rated`）与 IMDb ID 兜底。

use fira_types::{ErrorCode, FiraError, Result};
use std::fmt;
use std::time::Duration;

/// 默认 OMDb API 基地址。
pub const DEFAULT_OMDB_API_BASE: &str = "https://www.omdbapi.com";

/// OMDb 返回的标准化评分与分级信息。
#[derive(Debug, Clone, Default, PartialEq)]
pub struct OmdbMetadata {
    /// IMDb ID（如 `"tt1375666"`）。
    pub imdb_id: Option<String>,
    /// 标题。
    pub title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 内容分级（如 `"PG-13"`, `"R"`, `"TV-MA"`）。
    pub rated: Option<String>,
    /// 剧情简介。
    pub plot: Option<String>,
    /// 海报 URL。
    pub poster_url: Option<String>,
    /// IMDb 评分（0.0..=10.0）。
    pub imdb_rating: Option<f32>,
    /// 烂番茄新鲜度（0..=100）。
    pub rotten_tomatoes_score: Option<u8>,
    /// Metacritic 评分（0..=100）。
    pub metacritic_score: Option<u8>,
}

/// OMDb 客户端。
#[derive(Clone)]
pub struct OmdbClient {
    api_base: String,
    api_key: Option<String>,
    client: reqwest::Client,
}

impl fmt::Debug for OmdbClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("OmdbClient")
            .field("api_base", &self.api_base)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .finish()
    }
}

impl OmdbClient {
    /// 使用官方默认基地址创建 OMDb 客户端。
    pub fn new(api_key: Option<String>) -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build OMDb HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_OMDB_API_BASE, api_key, client)
    }

    /// 使用自定义 API 基地址创建 OMDb 客户端（便于离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid OMDb api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            api_key: api_key
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty()),
            client,
        })
    }

    /// 是否已配置用户 API Key。
    pub fn is_configured(&self) -> bool {
        self.api_key.is_some()
    }

    /// 按 IMDb ID 查询评分与分级。
    pub async fn fetch_by_imdb_id(&self, imdb_id: &str) -> Result<Option<OmdbMetadata>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let cleaned = imdb_id.trim();
        if cleaned.is_empty() {
            return Ok(None);
        }
        let mut url = url::Url::parse(&self.api_base)
            .map_err(|e| FiraError::invalid(format!("invalid OMDb URL: {e}")))?;
        url.query_pairs_mut()
            .append_pair("apikey", key)
            .append_pair("i", cleaned);
        self.fetch_url(url).await
    }

    /// 按标题（与可选年份/类型）查询评分与分级。
    pub async fn fetch_by_title(
        &self,
        title: &str,
        year: Option<i32>,
        is_series: bool,
    ) -> Result<Option<OmdbMetadata>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let cleaned = title.trim();
        if cleaned.is_empty() {
            return Ok(None);
        }
        let mut url = url::Url::parse(&self.api_base)
            .map_err(|e| FiraError::invalid(format!("invalid OMDb URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("apikey", key);
            pairs.append_pair("t", cleaned);
            pairs.append_pair("type", if is_series { "series" } else { "movie" });
            if let Some(y) = year {
                pairs.append_pair("y", &y.to_string());
            }
        }
        self.fetch_url(url).await
    }

    async fn fetch_url(&self, url: url::Url) -> Result<Option<OmdbMetadata>> {
        let resp = self.client.get(url).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("OMDb request failed: {}", e.without_url()),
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
                format!("OMDb HTTP {}", status.as_u16()),
            ));
        }
        let val: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("OMDb JSON decode failed: {}", e.without_url()),
            )
        })?;
        Ok(parse_omdb_json(&val))
    }
}

/// 解析 OMDb 响应 JSON（自动过滤 `"N/A"` 占位与 `"Response": "False"`）。
pub fn parse_omdb_json(val: &serde_json::Value) -> Option<OmdbMetadata> {
    if val
        .get("Response")
        .and_then(|v| v.as_str())
        .is_some_and(|s| s.eq_ignore_ascii_case("false"))
    {
        return None;
    }

    let non_na = |key: &str| -> Option<String> {
        val.get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("N/A"))
            .map(ToString::to_string)
    };

    let imdb_rating = non_na("imdbRating")
        .and_then(|s| s.parse::<f32>().ok())
        .filter(|v| v.is_finite() && *v > 0.0)
        .map(|v| v.clamp(0.0, 10.0));
    let metascore = non_na("Metascore")
        .and_then(|s| s.parse::<u8>().ok())
        .filter(|&v| v <= 100);
    let mut rotten_tomatoes_score = None;
    if let Some(ratings) = val.get("Ratings").and_then(|v| v.as_array()) {
        for r in ratings {
            let source = r.get("Source").and_then(|v| v.as_str()).unwrap_or_default();
            let value = r.get("Value").and_then(|v| v.as_str()).unwrap_or_default();
            if source.eq_ignore_ascii_case("Rotten Tomatoes") {
                if let Some(pct) = value.trim().strip_suffix('%') {
                    if let Ok(score) = pct.trim().parse::<u8>() {
                        if score <= 100 {
                            rotten_tomatoes_score = Some(score);
                        }
                    }
                }
            }
        }
    }

    let year = non_na("Year").and_then(|s| crate::tmdb::parse_year_prefix(&s));
    Some(OmdbMetadata {
        imdb_id: non_na("imdbID").map(|s| s.to_ascii_lowercase()),
        title: non_na("Title"),
        year,
        rated: non_na("Rated"),
        plot: non_na("Plot"),
        poster_url: non_na("Poster"),
        imdb_rating,
        rotten_tomatoes_score,
        metacritic_score: metascore,
    })
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn parses_ratings_and_certification() {
        let payload = json!({
            "Title": "Inception",
            "Year": "2010",
            "Rated": "PG-13",
            "Plot": "A thief steals corporate secrets.",
            "Poster": "https://m.media-amazon.com/images/inception.jpg",
            "imdbRating": "8.8",
            "Metascore": "74",
            "imdbID": "tt1375666",
            "Ratings": [
                { "Source": "Internet Movie Database", "Value": "8.8/10" },
                { "Source": "Rotten Tomatoes", "Value": "87%" },
                { "Source": "Metacritic", "Value": "74/100" }
            ],
            "Response": "True"
        });

        let meta = parse_omdb_json(&payload).unwrap();
        assert_eq!(meta.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(meta.rated.as_deref(), Some("PG-13"));
        assert_eq!(meta.imdb_rating, Some(8.8));
        assert_eq!(meta.rotten_tomatoes_score, Some(87));
        assert_eq!(meta.metacritic_score, Some(74));
        assert_eq!(meta.year, Some(2010));
    }

    #[test]
    fn ignores_false_response_and_na_placeholders() {
        assert!(
            parse_omdb_json(&json!({ "Response": "False", "Error": "Movie not found!" })).is_none()
        );
        let sparse = parse_omdb_json(&json!({
            "Response": "True",
            "Title": "Obscure Film",
            "Rated": "N/A",
            "imdbRating": "N/A",
            "Metascore": "N/A"
        }))
        .unwrap();
        assert_eq!(sparse.rated, None);
        assert_eq!(sparse.imdb_rating, None);
        assert_eq!(sparse.metacritic_score, None);
    }
}
