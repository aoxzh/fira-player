// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fanart.tv API v3 客户端（可选用户 API Key）。
//!
//! 专用于为电影与剧集补全高清透明台标（`hdmovielogo` / `hdtvlogo`）、16:9 横幅剧照
//! （`moviethumb` / `tvthumb`）及分季海报（`seasonposter`）。语言优先级：`zh > en > 00 > 其他`。

use fira_types::{ErrorCode, FiraError, Result};
use serde::Deserialize;
use std::collections::BTreeMap;
use std::fmt;
use std::time::Duration;

/// 默认 Fanart.tv API v3 基地址。
pub const DEFAULT_FANART_API_BASE: &str = "https://webservice.fanart.tv/v3";

/// Fanart.tv 提取的标准化增强艺术图。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct FanartArtwork {
    /// 最佳高清透明台标 ClearLogo URL（`.png`）。
    pub clearlogo_url: Option<String>,
    /// 最佳 16:9 横幅剧照 URL（`moviethumb` / `tvthumb`）。
    pub thumb_url: Option<String>,
    /// 按季号索引的分季竖版海报 URL（仅 TV）。
    pub season_posters: BTreeMap<u32, String>,
}

/// Fanart.tv v3 客户端。
#[derive(Clone)]
pub struct FanartClient {
    api_base: String,
    api_key: Option<String>,
    client: reqwest::Client,
}

impl fmt::Debug for FanartClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("FanartClient")
            .field("api_base", &self.api_base)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .finish()
    }
}

impl FanartClient {
    /// 使用官方默认基地址创建 Fanart.tv 客户端。
    pub fn new(api_key: Option<String>) -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build Fanart HTTP client: {e}")))?;
        Self::with_endpoint(DEFAULT_FANART_API_BASE, api_key, client)
    }

    /// 使用自定义 API 基地址创建 Fanart.tv 客户端（便于代理与离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid Fanart api_base: {e}")))?;
        let cleaned = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            api_key: cleaned,
            client,
        })
    }

    /// 是否已配置用户 API Key。
    pub fn is_configured(&self) -> bool {
        self.api_key.is_some()
    }

    /// 按 TMDB ID 或 IMDb ID 拉取电影艺术图。
    pub async fn fetch_movie(&self, tmdb_or_imdb_id: &str) -> Result<Option<FanartArtwork>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let id = tmdb_or_imdb_id.trim();
        if id.is_empty() {
            return Ok(None);
        }
        let mut url = url::Url::parse(&format!("{}/movies/{id}", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid Fanart movie URL: {e}")))?;
        url.query_pairs_mut().append_pair("api_key", key);
        let Some(payload) = self.get_json(url).await? else {
            return Ok(None);
        };
        Ok(Some(parse_movie_fanart(&payload)))
    }

    /// 按 TVDB ID 拉取剧集艺术图。
    pub async fn fetch_tv(&self, tvdb_id: &str) -> Result<Option<FanartArtwork>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let id = tvdb_id.trim();
        if id.is_empty() {
            return Ok(None);
        }
        let mut url = url::Url::parse(&format!("{}/tv/{id}", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid Fanart TV URL: {e}")))?;
        url.query_pairs_mut().append_pair("api_key", key);
        let Some(payload) = self.get_json(url).await? else {
            return Ok(None);
        };
        Ok(Some(parse_tv_fanart(&payload)))
    }

    async fn get_json(&self, url: url::Url) -> Result<Option<serde_json::Value>> {
        let resp = self.client.get(url).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("Fanart request failed: {}", e.without_url()),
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
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("Fanart HTTP {}", status.as_u16()),
            ));
        }
        let val = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("Fanart JSON decode failed: {}", e.without_url()),
            )
        })?;
        Ok(Some(val))
    }
}

/// 解析 Fanart.tv `/movies/{id}` JSON。
pub fn parse_movie_fanart(val: &serde_json::Value) -> FanartArtwork {
    let logo_candidates = [
        val.get("hdmovielogo"),
        val.get("movielogo"),
        val.get("clearlogo"),
    ];
    let clearlogo_url = pick_best_from_arrays(&logo_candidates, None);
    let thumb_url = pick_best_from_arrays(&[val.get("moviethumb")], None);
    FanartArtwork {
        clearlogo_url,
        thumb_url,
        season_posters: BTreeMap::new(),
    }
}

/// 解析 Fanart.tv `/tv/{id}` JSON。
pub fn parse_tv_fanart(val: &serde_json::Value) -> FanartArtwork {
    let logo_candidates = [val.get("hdtvlogo"), val.get("clearlogo")];
    let clearlogo_url = pick_best_from_arrays(&logo_candidates, None);
    let thumb_url = pick_best_from_arrays(&[val.get("tvthumb")], None);

    let mut season_buckets: BTreeMap<u32, Vec<FanartImage>> = BTreeMap::new();
    if let Some(arr) = val.get("seasonposter").and_then(|v| v.as_array()) {
        for item in arr {
            if let Ok(img) = serde_json::from_value::<FanartImage>(item.clone()) {
                if let Some(s) = img.season.as_deref().and_then(|s| s.parse::<u32>().ok()) {
                    if !img.url.trim().is_empty() {
                        season_buckets.entry(s).or_default().push(img);
                    }
                }
            }
        }
    }

    let season_posters = season_buckets
        .into_iter()
        .filter_map(|(season, imgs)| pick_best_image(imgs).map(|url| (season, url)))
        .collect();

    FanartArtwork {
        clearlogo_url,
        thumb_url,
        season_posters,
    }
}

#[derive(Debug, Clone, Deserialize)]
struct FanartImage {
    #[serde(default)]
    url: String,
    #[serde(default)]
    lang: String,
    #[serde(default)]
    likes: String,
    #[serde(default)]
    season: Option<String>,
}

fn lang_rank(lang: &str) -> u8 {
    match lang.trim().to_ascii_lowercase().as_str() {
        "zh-cn" | "zh-hans" | "zh" | "cn" => 0,
        "zh-tw" | "zh-hk" | "zh-hant" => 1,
        "en" => 2,
        "00" | "" => 3,
        _ => 4,
    }
}

fn parse_likes(likes: &str) -> u64 {
    likes.trim().parse::<u64>().unwrap_or(0)
}

fn pick_best_from_arrays(
    arrays: &[Option<&serde_json::Value>],
    season: Option<&str>,
) -> Option<String> {
    for arr_opt in arrays {
        let Some(arr) = arr_opt.and_then(|v| v.as_array()) else {
            continue;
        };
        let imgs: Vec<FanartImage> = arr
            .iter()
            .filter_map(|v| serde_json::from_value::<FanartImage>(v.clone()).ok())
            .filter(|img| !img.url.trim().is_empty())
            .filter(|img| match season {
                Some(s) => img.season.as_deref() == Some(s),
                None => true,
            })
            .collect();
        if let Some(best) = pick_best_image(imgs) {
            return Some(best);
        }
    }
    None
}

fn pick_best_image(mut imgs: Vec<FanartImage>) -> Option<String> {
    imgs.sort_by(|a, b| {
        lang_rank(&a.lang)
            .cmp(&lang_rank(&b.lang))
            .then_with(|| parse_likes(&b.likes).cmp(&parse_likes(&a.likes)))
    });
    imgs.into_iter().next().map(|i| i.url.trim().to_string())
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn prefers_zh_then_en_then_00_and_likes_for_clearlogo() {
        let payload = json!({
            "hdmovielogo": [
                { "url": "https://assets.fanart.tv/en_low.png", "lang": "en", "likes": "2" },
                { "url": "https://assets.fanart.tv/zh_hi.png", "lang": "zh", "likes": "5" },
                { "url": "https://assets.fanart.tv/00.png", "lang": "00", "likes": "99" },
                { "url": "https://assets.fanart.tv/zh_low.png", "lang": "zh", "likes": "1" }
            ],
            "moviethumb": [
                { "url": "https://assets.fanart.tv/thumb_en.jpg", "lang": "en", "likes": "10" },
                { "url": "https://assets.fanart.tv/thumb_00.jpg", "lang": "00", "likes": "50" }
            ]
        });

        let art = parse_movie_fanart(&payload);
        assert_eq!(
            art.clearlogo_url.as_deref(),
            Some("https://assets.fanart.tv/zh_hi.png")
        );
        assert_eq!(
            art.thumb_url.as_deref(),
            Some("https://assets.fanart.tv/thumb_en.jpg")
        );
    }

    #[test]
    fn tv_fanart_extracts_season_posters_and_falls_back_to_clearlogo() {
        let payload = json!({
            "clearlogo": [
                { "url": "https://assets.fanart.tv/tv_logo_en.png", "lang": "en", "likes": "7" }
            ],
            "tvthumb": [
                { "url": "https://assets.fanart.tv/tv_thumb_00.jpg", "lang": "00", "likes": "4" }
            ],
            "seasonposter": [
                { "url": "https://assets.fanart.tv/s1_en.jpg", "lang": "en", "likes": "1", "season": "1" },
                { "url": "https://assets.fanart.tv/s1_zh.jpg", "lang": "zh", "likes": "2", "season": "1" },
                { "url": "https://assets.fanart.tv/s2_en.jpg", "lang": "en", "likes": "5", "season": "2" }
            ]
        });

        let art = parse_tv_fanart(&payload);
        assert_eq!(
            art.clearlogo_url.as_deref(),
            Some("https://assets.fanart.tv/tv_logo_en.png")
        );
        assert_eq!(
            art.thumb_url.as_deref(),
            Some("https://assets.fanart.tv/tv_thumb_00.jpg")
        );
        assert_eq!(
            art.season_posters.get(&1).map(String::as_str),
            Some("https://assets.fanart.tv/s1_zh.jpg")
        );
        assert_eq!(
            art.season_posters.get(&2).map(String::as_str),
            Some("https://assets.fanart.tv/s2_en.jpg")
        );
    }
}
