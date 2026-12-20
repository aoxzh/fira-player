// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Apple iTunes / Apple TV 公开搜索 API 元数据检索客户端（无需 API Key）。
//!
//! 支持电影（`media=movie&entity=movie`）与剧集（`media=tvShow&entity=tvSeason`），
//! 优先请求中国区中文元数据（`country=cn&lang=zh_cn`），并在空结果或英文标题时自动补充美国区结果，
//! 同时将 `100x100bb` 缩略图升级为高分辨率 `600x900bb` 海报。

use crate::bangumi::BANGUMI_USER_AGENT;
use crate::tmdb::parse_year_prefix;
use crate::{contains_cjk, EnrichMatch};
use fira_types::{ErrorCode, FiraError, MediaKind, Result};
use serde::Deserialize;
use std::collections::HashMap;
use std::time::Duration;

/// 默认 iTunes Search API 基地址。
pub const DEFAULT_ITUNES_API_BASE: &str = "https://itunes.apple.com";

/// iTunes Search API 客户端（零密钥公开接口）。
#[derive(Debug, Clone)]
pub struct ItunesClient {
    api_base: String,
    enabled: bool,
    client: reqwest::Client,
}

impl ItunesClient {
    /// 使用官方默认基地址创建 iTunes 客户端（10 秒超时）。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build iTunes HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_ITUNES_API_BASE, client)
    }

    /// 使用自定义 API 基地址创建 iTunes 客户端（便于代理与离线单测）。
    pub fn with_endpoint(api_base: impl Into<String>, client: reqwest::Client) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid iTunes api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            enabled: true,
            client,
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_ITUNES_API_BASE.to_string(),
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

    /// 检索电影或剧集元数据。
    ///
    /// 优先请求 `country=cn&lang=zh_cn` 获取中文标题与简介；若结果为空，或查询为非 CJK 标题，
    /// 再请求 `country=us&lang=en_us` 补充并按 `provider_id` 去重合并。
    pub async fn search(&self, kind: MediaKind, query: &str) -> Result<Vec<EnrichMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let cn_hits = self
            .search_storefront(is_tv, trimmed, "cn", "zh_cn")
            .await?;

        let need_us = cn_hits.is_empty() || !contains_cjk(trimmed);
        if !need_us {
            return Ok(cn_hits);
        }

        let us_hits = match self.search_storefront(is_tv, trimmed, "us", "en_us").await {
            Ok(hits) => hits,
            Err(err) => {
                if !cn_hits.is_empty() {
                    return Ok(cn_hits);
                }
                return Err(err);
            }
        };

        Ok(merge_storefront_hits(cn_hits, us_hits))
    }

    async fn search_storefront(
        &self,
        is_tv: bool,
        term: &str,
        country: &str,
        lang: &str,
    ) -> Result<Vec<EnrichMatch>> {
        let mut url = url::Url::parse(&format!("{}/search", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid iTunes search URL: {e}")))?;

        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("term", term);
            pairs.append_pair("country", country);
            pairs.append_pair("lang", lang);
            pairs.append_pair("limit", "8");
            if is_tv {
                pairs.append_pair("media", "tvShow");
                pairs.append_pair("entity", "tvSeason");
            } else {
                pairs.append_pair("media", "movie");
                pairs.append_pair("entity", "movie");
            }
        }

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("iTunes search request failed: {}", e.without_url()),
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
                format!("iTunes search failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: ItunesSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse iTunes search response: {}",
                    e.without_url()
                ),
            )
        })?;

        let mut out = Vec::with_capacity(payload.results.len());
        for item in payload.results {
            if let Some(matched) = item_to_match(item, is_tv) {
                out.push(matched);
            }
        }
        Ok(out)
    }
}

fn merge_storefront_hits(
    mut cn_hits: Vec<EnrichMatch>,
    us_hits: Vec<EnrichMatch>,
) -> Vec<EnrichMatch> {
    if cn_hits.is_empty() {
        return us_hits;
    }
    let mut index_by_id: HashMap<String, usize> = HashMap::with_capacity(cn_hits.len());
    for (idx, item) in cn_hits.iter().enumerate() {
        index_by_id.insert(item.provider_id.clone(), idx);
    }

    for us_item in us_hits {
        if let Some(&idx) = index_by_id.get(&us_item.provider_id) {
            if let Some(existing) = cn_hits.get_mut(idx) {
                if existing.original_title.is_none() && existing.title != us_item.title {
                    existing.original_title = Some(us_item.title);
                }
                if existing.overview.is_none() {
                    existing.overview = us_item.overview;
                }
                if existing.poster_url.is_none() {
                    existing.poster_url = us_item.poster_url;
                }
                if existing.year.is_none() {
                    existing.year = us_item.year;
                }
            }
        } else {
            index_by_id.insert(us_item.provider_id.clone(), cn_hits.len());
            cn_hits.push(us_item);
        }
    }
    cn_hits
}

fn item_to_match(item: ItunesItem, is_tv: bool) -> Option<EnrichMatch> {
    let provider_id = if is_tv {
        item.collection_id.or(item.track_id)
    } else {
        item.track_id.or(item.collection_id)
    }?
    .to_string();

    let raw_title = if is_tv {
        item.collection_name
            .or(item.artist_name)
            .or(item.track_name)
    } else {
        item.track_name.or(item.collection_name)
    }?;

    let cleaned_title = if is_tv {
        strip_season_suffix(&raw_title)
    } else {
        raw_title.trim().to_string()
    };
    if cleaned_title.is_empty() {
        return None;
    }

    let year = item.release_date.as_deref().and_then(parse_year_prefix);

    let overview = item
        .long_description
        .or(item.short_description)
        .or(item.description)
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    let poster_url = item
        .artwork_url_100
        .or(item.artwork_url_60)
        .as_deref()
        .map(str::trim)
        .filter(|u| !u.is_empty())
        .map(upgrade_artwork_url);

    Some(EnrichMatch {
        provider: "itunes".to_string(),
        provider_id,
        title: cleaned_title,
        original_title: None,
        year,
        overview,
        rating: None,
        poster_url,
        backdrop_url: None,
    })
}

/// 将 iTunes 返回的低清封面 URL（如 `100x100bb`）升级为 `600x900bb` 高清海报。
pub fn upgrade_artwork_url(url: &str) -> String {
    if url.contains("100x100bb") {
        url.replace("100x100bb", "600x900bb")
    } else if url.contains("60x60bb") {
        url.replace("60x60bb", "600x900bb")
    } else if url.contains("100x100") {
        url.replace("100x100", "600x900")
    } else {
        url.to_string()
    }
}

/// 剥离剧集标题尾部的季数后缀（如 `", Season 1"` / `" Season 2"` / `" 第1季"` / `" 第一季"`）。
pub fn strip_season_suffix(title: &str) -> String {
    let trimmed = title.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    // 1. 处理英文后缀：`, Season 1` / ` - Season 2` / `: Season 1` / ` (Season 1)` / ` Season 1`
    let lower = trimmed.to_ascii_lowercase();
    for marker in [
        ", season ",
        " - season ",
        ": season ",
        " (season ",
        " season ",
        ", the complete series",
        ", complete series",
        ": the complete series",
    ] {
        if let Some(pos) = lower.rfind(marker) {
            let prefix = trimmed.get(..pos).unwrap_or(trimmed).trim();
            if !prefix.is_empty() {
                return prefix
                    .trim_end_matches([',', '-', ':', '：', ' '])
                    .to_string();
            }
        }
    }

    // 2. 处理中文后缀：`第1季` / `第 1 季` / `第一季` / `（第1季）` / `(第一季)`
    if let Some(pos) = find_cn_season_suffix(trimmed) {
        let prefix = trimmed.get(..pos).unwrap_or(trimmed).trim();
        if !prefix.is_empty() {
            return prefix
                .trim_end_matches([',', '，', '-', ':', '：', '(', '（', ' '])
                .to_string();
        }
    }

    trimmed.to_string()
}

fn find_cn_season_suffix(s: &str) -> Option<usize> {
    let trimmed = s.trim_end_matches([')', '）', ' ']);
    let before_ji = trimmed.strip_suffix('季')?;
    let di_pos = before_ji.rfind('第')?;
    let between = before_ji.get(di_pos + '第'.len_utf8()..)?.trim();
    if between.is_empty() {
        return None;
    }
    let valid_num = between.chars().all(|c| {
        c.is_ascii_digit()
            || matches!(
                c,
                '零' | '一' | '二' | '三' | '四' | '五' | '六' | '七' | '八' | '九' | '十' | '百'
            )
    });
    if !valid_num {
        return None;
    }
    Some(di_pos)
}

#[derive(Debug, Deserialize)]
struct ItunesSearchResponse {
    #[serde(default)]
    results: Vec<ItunesItem>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ItunesItem {
    track_id: Option<i64>,
    collection_id: Option<i64>,
    track_name: Option<String>,
    collection_name: Option<String>,
    artist_name: Option<String>,
    release_date: Option<String>,
    long_description: Option<String>,
    short_description: Option<String>,
    description: Option<String>,
    artwork_url_100: Option<String>,
    artwork_url_60: Option<String>,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::Query;
    use axum::routing::get;
    use axum::{Json, Router};

    async fn mock_itunes_search(
        Query(params): Query<HashMap<String, String>>,
    ) -> Json<serde_json::Value> {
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
                        "longDescription": "保罗·厄崔迪与弗雷曼人携手踏上复仇之路。",
                        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/Video/100x100bb.jpg"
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
                        "longDescription": "A high school chemistry teacher turns to manufacturing meth.",
                        "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/TV/100x100bb.jpg"
                    }
                ]
            }));
        }

        Json(serde_json::json!({ "resultCount": 0, "results": [] }))
    }

    async fn spawn_mock_itunes() -> String {
        let app = Router::new().route("/search", get(mock_itunes_search));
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
    async fn searches_chinese_movie_and_upgrades_poster_url() {
        let base = spawn_mock_itunes().await;
        let client = ItunesClient::with_endpoint(base, reqwest::Client::new()).expect("client");

        let hits = client
            .search(MediaKind::Movie, "沙丘2")
            .await
            .expect("search movie");
        assert_eq!(hits.len(), 1);
        let m = &hits[0];
        assert_eq!(m.provider, "itunes");
        assert_eq!(m.provider_id, "1732567890");
        assert_eq!(m.title, "沙丘：第二部");
        assert_eq!(m.year, Some(2024));
        assert!(m.overview.as_deref().is_some_and(|s| s.contains("厄崔迪")));
        assert_eq!(
            m.poster_url.as_deref(),
            Some("https://is1-ssl.mzstatic.com/image/thumb/Video/600x900bb.jpg")
        );
    }

    #[tokio::test]
    async fn falls_back_to_us_storefront_for_tv_shows_and_strips_season_suffix() {
        let base = spawn_mock_itunes().await;
        let client = ItunesClient::with_endpoint(base, reqwest::Client::new()).expect("client");

        let hits = client
            .search(MediaKind::Series, "Breaking Bad")
            .await
            .expect("search tv");
        assert_eq!(hits.len(), 1);
        let s = &hits[0];
        assert_eq!(s.provider, "itunes");
        assert_eq!(s.provider_id, "271383858");
        assert_eq!(s.title, "Breaking Bad");
        assert_eq!(s.year, Some(2008));
        assert_eq!(
            s.poster_url.as_deref(),
            Some("https://is1-ssl.mzstatic.com/image/thumb/TV/600x900bb.jpg")
        );
    }

    #[test]
    fn strips_english_and_chinese_season_suffixes() {
        assert_eq!(
            strip_season_suffix("Breaking Bad, Season 1"),
            "Breaking Bad"
        );
        assert_eq!(strip_season_suffix("Severance - Season 2"), "Severance");
        assert_eq!(strip_season_suffix("三体 第1季"), "三体");
        assert_eq!(strip_season_suffix("庆余年（第二季）"), "庆余年");
        assert_eq!(
            upgrade_artwork_url("https://example.com/100x100bb.jpg"),
            "https://example.com/600x900bb.jpg"
        );
    }
}
