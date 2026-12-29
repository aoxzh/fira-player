// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Wikidata 实体 API 客户端（零密钥 CC0 合法数据源）。
//!
//! 通过 IMDb ID（`P345`）、TMDB 电影 ID（`P4947`）或 TMDB 剧集 ID（`P4983`）
//! 进行跨库 ID 桥接与中繁简标题（`zh-hans` / `zh-hant` / `en`）补全。

use fira_types::{ErrorCode, FiraError, Result};
use std::time::Duration;

/// 默认 Wikidata MediaWiki API 基地址。
pub const DEFAULT_WIKIDATA_API_BASE: &str = "https://www.wikidata.org";

/// 默认 Wikidata SPARQL Endpoint。
pub const DEFAULT_WIKIDATA_SPARQL_ENDPOINT: &str = "https://query.wikidata.org/sparql";

/// Wikidata 实体中提取的跨 ID 与多语言标题。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct WikidataEntity {
    /// Wikidata QID（如 `"Q25188"`）。
    pub qid: String,
    /// 简体中文标题（`zh-hans` / `zh-cn` / `zh`）。
    pub zh_hans_title: Option<String>,
    /// 繁体中文标题（`zh-hant` / `zh-tw` / `zh-hk`）。
    pub zh_hant_title: Option<String>,
    /// 英文标题（`en`）。
    pub en_title: Option<String>,
    /// IMDb ID（`P345`）。
    pub imdb_id: Option<String>,
    /// TMDB 电影 ID（`P4947`）。
    pub tmdb_movie_id: Option<i64>,
    /// TMDB 剧集 ID（`P4983`）。
    pub tmdb_tv_id: Option<i64>,
}

/// Wikidata 客户端（零密钥 CC0）。
#[derive(Debug, Clone)]
pub struct WikidataClient {
    api_base: String,
    sparql_endpoint: String,
    client: reqwest::Client,
}

impl WikidataClient {
    /// 使用官方默认端点创建 Wikidata 客户端。
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build Wikidata HTTP client: {e}"))
            })?;
        Self::with_endpoints(
            DEFAULT_WIKIDATA_API_BASE,
            DEFAULT_WIKIDATA_SPARQL_ENDPOINT,
            client,
        )
    }

    /// 使用自定义端点创建 Wikidata 客户端（便于离线单测）。
    pub fn with_endpoints(
        api_base: impl Into<String>,
        sparql_endpoint: impl Into<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let api = api_base.into();
        let sparql = sparql_endpoint.into();
        url::Url::parse(api.trim())
            .map_err(|e| FiraError::invalid(format!("invalid Wikidata api_base: {e}")))?;
        url::Url::parse(sparql.trim())
            .map_err(|e| FiraError::invalid(format!("invalid Wikidata sparql_endpoint: {e}")))?;
        Ok(Self {
            api_base: api.trim().trim_end_matches('/').to_string(),
            sparql_endpoint: sparql.trim().to_string(),
            client,
        })
    }

    /// 按 IMDb ID（`P345`）反查 Wikidata 实体并提取中文标题与 TMDB ID。
    pub async fn lookup_by_imdb_id(&self, imdb_id: &str) -> Result<Option<WikidataEntity>> {
        let cleaned = imdb_id.trim().to_ascii_lowercase();
        if !cleaned.starts_with("tt") || !cleaned[2..].chars().all(|c| c.is_ascii_digit()) {
            return Ok(None);
        }
        let query = format!(r#"SELECT ?item WHERE {{ ?item wdt:P345 "{cleaned}" . }} LIMIT 1"#);
        let Some(qid) = self.query_single_qid(&query).await? else {
            return Ok(None);
        };
        self.fetch_entity_by_qid(&qid).await
    }

    /// 按 TMDB ID（电影 `P4947` / 剧集 `P4983`）反查 Wikidata 实体并提取中文标题与 IMDb ID。
    pub async fn lookup_by_tmdb_id(
        &self,
        tmdb_id: i64,
        is_tv: bool,
    ) -> Result<Option<WikidataEntity>> {
        if tmdb_id <= 0 {
            return Ok(None);
        }
        let prop = if is_tv { "P4983" } else { "P4947" };
        let query = format!(r#"SELECT ?item WHERE {{ ?item wdt:{prop} "{tmdb_id}" . }} LIMIT 1"#);
        let Some(qid) = self.query_single_qid(&query).await? else {
            return Ok(None);
        };
        self.fetch_entity_by_qid(&qid).await
    }

    /// 按 Wikidata QID 直接获取实体标签与跨库 ID 声明。
    pub async fn fetch_entity_by_qid(&self, qid: &str) -> Result<Option<WikidataEntity>> {
        let cleaned = qid.trim().to_ascii_uppercase();
        if !cleaned.starts_with('Q') || !cleaned[1..].chars().all(|c| c.is_ascii_digit()) {
            return Ok(None);
        }
        let mut url = url::Url::parse(&format!("{}/w/api.php", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid Wikidata API URL: {e}")))?;
        url.query_pairs_mut()
            .append_pair("action", "wbgetentities")
            .append_pair("ids", &cleaned)
            .append_pair("props", "labels|claims")
            .append_pair("languages", "zh-hans|zh-cn|zh-hant|zh-tw|zh-hk|zh|en")
            .append_pair("format", "json");

        let resp = self.client.get(url).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("Wikidata entity request failed: {}", e.without_url()),
            )
        })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("Wikidata entity HTTP {}", resp.status().as_u16()),
            ));
        }
        let val: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("Wikidata entity decode failed: {}", e.without_url()),
            )
        })?;
        let entity = val.get("entities").and_then(|e| e.get(&cleaned));
        Ok(entity.and_then(|e| parse_wikidata_entity(&cleaned, e)))
    }

    async fn query_single_qid(&self, sparql: &str) -> Result<Option<String>> {
        let mut url = url::Url::parse(&self.sparql_endpoint)
            .map_err(|e| FiraError::invalid(format!("invalid Wikidata SPARQL URL: {e}")))?;
        url.query_pairs_mut()
            .append_pair("query", sparql)
            .append_pair("format", "json");

        let resp = self
            .client
            .get(url)
            .header(reqwest::header::ACCEPT, "application/sparql-results+json")
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("Wikidata SPARQL failed: {}", e.without_url()),
                )
            })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("Wikidata SPARQL HTTP {}", resp.status().as_u16()),
            ));
        }
        let val: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("Wikidata SPARQL decode failed: {}", e.without_url()),
            )
        })?;
        Ok(parse_sparql_qid(&val))
    }
}

/// 从 SPARQL JSON 结果中提取首个 `Q...` 实体编号。
pub fn parse_sparql_qid(val: &serde_json::Value) -> Option<String> {
    let uri = val
        .get("results")
        .and_then(|r| r.get("bindings"))
        .and_then(|b| b.as_array())
        .and_then(|arr| arr.first())
        .and_then(|row| row.get("item"))
        .and_then(|item| item.get("value"))
        .and_then(|v| v.as_str())?;
    let qid = uri.rsplit('/').next()?.trim().to_ascii_uppercase();
    if qid.starts_with('Q') && qid[1..].chars().all(|c| c.is_ascii_digit()) {
        Some(qid)
    } else {
        None
    }
}

/// 解析单个 Wikidata 实体 JSON（提取 `zh-hans`/`zh-hant`/`en` 标签与 `P345`/`P4947`/`P4983`）。
pub fn parse_wikidata_entity(qid: &str, entity: &serde_json::Value) -> Option<WikidataEntity> {
    if entity.get("missing").is_some() {
        return None;
    }
    let labels = entity.get("labels");
    let label_for = |lang: &str| -> Option<String> {
        labels
            .and_then(|l| l.get(lang))
            .and_then(|entry| entry.get("value"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
    };
    let zh_hans_title = label_for("zh-hans")
        .or_else(|| label_for("zh-cn"))
        .or_else(|| label_for("zh"));
    let zh_hant_title = label_for("zh-hant")
        .or_else(|| label_for("zh-tw"))
        .or_else(|| label_for("zh-hk"));
    let en_title = label_for("en");

    let claim_str = |prop: &str| -> Option<String> {
        entity
            .get("claims")
            .and_then(|c| c.get(prop))
            .and_then(|arr| arr.as_array())
            .and_then(|arr| arr.first())
            .and_then(|stmt| stmt.get("mainsnak"))
            .and_then(|ms| ms.get("datavalue"))
            .and_then(|dv| dv.get("value"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
    };

    let imdb_id = claim_str("P345").map(|s| s.to_ascii_lowercase());
    let tmdb_movie_id = claim_str("P4947").and_then(|s| s.parse::<i64>().ok());
    let tmdb_tv_id = claim_str("P4983").and_then(|s| s.parse::<i64>().ok());

    Some(WikidataEntity {
        qid: qid.to_string(),
        zh_hans_title,
        zh_hant_title,
        en_title,
        imdb_id,
        tmdb_movie_id,
        tmdb_tv_id,
    })
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn parses_sparql_qid_and_entity_labels_and_cross_ids() {
        let sparql = json!({
            "results": {
                "bindings": [
                    { "item": { "type": "uri", "value": "http://www.wikidata.org/entity/Q25188" } }
                ]
            }
        });
        assert_eq!(parse_sparql_qid(&sparql).as_deref(), Some("Q25188"));

        let entity_json = json!({
            "labels": {
                "zh-hans": { "value": "盗梦空间" },
                "zh-hant": { "value": "全面啟動" },
                "en": { "value": "Inception" }
            },
            "claims": {
                "P345": [{ "mainsnak": { "datavalue": { "value": "tt1375666" } } }],
                "P4947": [{ "mainsnak": { "datavalue": { "value": "27205" } } }]
            }
        });

        let entity = parse_wikidata_entity("Q25188", &entity_json).unwrap();
        assert_eq!(entity.zh_hans_title.as_deref(), Some("盗梦空间"));
        assert_eq!(entity.zh_hant_title.as_deref(), Some("全面啟動"));
        assert_eq!(entity.en_title.as_deref(), Some("Inception"));
        assert_eq!(entity.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(entity.tmdb_movie_id, Some(27205));
        assert_eq!(entity.tmdb_tv_id, None);
    }
}
