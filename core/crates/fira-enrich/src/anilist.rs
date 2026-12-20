// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! AniList 公开 GraphQL API 番剧动画元数据检索客户端（无需 API Key）。
//!
//! 通过 `POST https://graphql.anilist.co` 检索动画条目，提供高清竖版封面（`coverImage.extraLarge`）、
//! 16:9 横幅剧照（`bannerImage`）、评分（`averageScore / 10.0`）以及日/英/别名标题。

use crate::bangumi::BANGUMI_USER_AGENT;
use crate::{contains_cjk, normalize_title, strip_html_tags, EnrichMatch};
use fira_types::{ErrorCode, FiraError, Result};
use serde::Deserialize;
use std::time::Duration;

/// 默认 AniList GraphQL API 端点。
pub const DEFAULT_ANILIST_API_BASE: &str = "https://graphql.anilist.co";

const ANILIST_SEARCH_QUERY: &str = r#"query ($search: String) {
  Page(perPage: 6) {
    media(search: $search, type: ANIME) {
      id
      title {
        native
        romaji
        english
      }
      synonyms
      seasonYear
      description(asHtml: false)
      averageScore
      coverImage {
        extraLarge
        large
      }
      bannerImage
    }
  }
}"#;

/// AniList GraphQL 客户端（零密钥公开接口）。
#[derive(Debug, Clone)]
pub struct AniListClient {
    api_base: String,
    enabled: bool,
    client: reqwest::Client,
}

impl AniListClient {
    /// 使用官方默认端点创建 AniList 客户端（10 秒超时）。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build AniList HTTP client: {e}"))
            })?;
        Self::with_endpoint(DEFAULT_ANILIST_API_BASE, client)
    }

    /// 使用自定义端点创建 AniList 客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl Into<String>, client: reqwest::Client) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid AniList api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            enabled: true,
            client,
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_ANILIST_API_BASE.to_string(),
            enabled: false,
            client: reqwest::Client::new(),
        }
    }

    /// 是否处于启用状态。
    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    /// API 端点地址。
    pub fn api_base(&self) -> &str {
        &self.api_base
    }

    /// 按关键词检索动画条目。
    pub async fn search_anime(&self, query: &str) -> Result<Vec<EnrichMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let resp = self
            .client
            .post(&self.api_base)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .json(&serde_json::json!({
                "query": ANILIST_SEARCH_QUERY,
                "variables": { "search": trimmed }
            }))
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("AniList search request failed: {}", e.without_url()),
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
                format!("AniList search failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: AniListResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse AniList search response: {}",
                    e.without_url()
                ),
            )
        })?;

        let media_list = payload
            .data
            .and_then(|d| d.page)
            .map(|p| p.media)
            .unwrap_or_default();

        let query_is_cjk = contains_cjk(trimmed);
        let norm_query = normalize_title(trimmed);

        let mut out = Vec::with_capacity(media_list.len());
        for media in media_list {
            if let Some(matched) = media_to_match(media, query_is_cjk, &norm_query) {
                out.push(matched);
            }
        }
        Ok(out)
    }
}

fn media_to_match(
    media: AniListMedia,
    query_is_cjk: bool,
    norm_query: &str,
) -> Option<EnrichMatch> {
    let title_obj = media.title.unwrap_or_default();
    let native = clean_opt(title_obj.native);
    let english = clean_opt(title_obj.english);
    let romaji = clean_opt(title_obj.romaji);

    let matched_cjk_synonym = if query_is_cjk {
        media.synonyms.iter().find_map(|s| {
            let trimmed = s.trim();
            if !trimmed.is_empty()
                && contains_cjk(trimmed)
                && normalize_title(trimmed) == norm_query
            {
                Some(trimmed.to_string())
            } else {
                None
            }
        })
    } else {
        None
    };

    let title = if query_is_cjk {
        matched_cjk_synonym
            .or_else(|| native.clone())
            .or_else(|| english.clone())
            .or_else(|| romaji.clone())
    } else {
        // 若用户按罗马音精确检索，优先保留英文标题并在原名缺省时补充罗马音
        english
            .clone()
            .or_else(|| romaji.clone())
            .or_else(|| native.clone())
    }?;

    let original_title = native.or(romaji);

    let year = media.season_year.filter(|y| (1880..=2100).contains(y));

    let overview = media
        .description
        .as_deref()
        .map(strip_html_tags)
        .filter(|s| !s.is_empty());

    let rating = media
        .average_score
        .filter(|s| *s > 0)
        .map(|s| (s as f32 / 10.0).clamp(0.0, 10.0));

    let poster_url = media
        .cover_image
        .and_then(|img| clean_opt(img.extra_large).or_else(|| clean_opt(img.large)));

    let backdrop_url = clean_opt(media.banner_image);

    Some(EnrichMatch {
        provider: "anilist".to_string(),
        provider_id: media.id.to_string(),
        title,
        original_title,
        year,
        overview,
        rating,
        poster_url,
        backdrop_url,
    })
}

fn clean_opt(opt: Option<String>) -> Option<String> {
    opt.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

#[derive(Debug, Deserialize)]
struct AniListResponse {
    data: Option<AniListData>,
}

#[derive(Debug, Deserialize)]
struct AniListData {
    #[serde(rename = "Page")]
    page: Option<AniListPage>,
}

#[derive(Debug, Deserialize)]
struct AniListPage {
    #[serde(default)]
    media: Vec<AniListMedia>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct AniListMedia {
    id: i64,
    title: Option<AniListTitle>,
    #[serde(default)]
    synonyms: Vec<String>,
    season_year: Option<i32>,
    description: Option<String>,
    average_score: Option<i32>,
    cover_image: Option<AniListCoverImage>,
    banner_image: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
struct AniListTitle {
    native: Option<String>,
    romaji: Option<String>,
    english: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct AniListCoverImage {
    extra_large: Option<String>,
    large: Option<String>,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::routing::post;
    use axum::{Json, Router};

    async fn mock_anilist_graphql(Json(body): Json<serde_json::Value>) -> Json<serde_json::Value> {
        let search = body
            .pointer("/variables/search")
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if search.contains("Frieren") || search.contains("フリーレン") || search.contains("芙莉")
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
                                "synonyms": ["葬送的芙莉莲"],
                                "seasonYear": 2023,
                                "description": "After a ten-year quest, <i>Frieren</i> begins a new journey.<br>To understand humans.",
                                "averageScore": 91,
                                "coverImage": {
                                    "extraLarge": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx154587.jpg",
                                    "large": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx154587.jpg"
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

    async fn spawn_mock_anilist() -> String {
        let app = Router::new().route("/", post(mock_anilist_graphql));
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
    async fn graphql_search_extracts_banner_backdrop_and_score() {
        let base = spawn_mock_anilist().await;
        let client = AniListClient::with_endpoint(base, reqwest::Client::new()).expect("client");

        let hits = client
            .search_anime("Frieren: Beyond Journey's End")
            .await
            .expect("search");
        assert_eq!(hits.len(), 1);
        let a = &hits[0];
        assert_eq!(a.provider, "anilist");
        assert_eq!(a.provider_id, "154587");
        assert_eq!(a.title, "Frieren: Beyond Journey's End");
        assert_eq!(a.original_title.as_deref(), Some("葬送のフリーレン"));
        assert_eq!(a.year, Some(2023));
        assert!((a.rating.expect("rating") - 9.1).abs() < 0.01);
        assert_eq!(
            a.poster_url.as_deref(),
            Some("https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx154587.jpg")
        );
        assert_eq!(
            a.backdrop_url.as_deref(),
            Some("https://s4.anilist.co/file/anilistcdn/media/anime/banner/154587.jpg")
        );
        assert_eq!(
            a.overview.as_deref(),
            Some("After a ten-year quest, Frieren begins a new journey.\nTo understand humans.")
        );
    }
}
