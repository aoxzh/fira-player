// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Clean-room MPL-2.0 Kazumi JSON rule compatibility engine.
//!
//! Parses Kazumi's public JSON rule format and rule-repository `index.json` format,
//! converts rules into Fira [`PluginManifest`]s (subject to [`crate::DistributionChannel`]
//! store filtering), and executes search / episode-road / direct-media resolution
//! using the clean-room HTML XPath evaluator in [`crate::xpath`].
//!
//! Compliance: zero GPL code, zero bundled unofficial media sources.

use crate::manifest::{DeclaredPermissions, PlaybackMode, PluginKind, PluginManifest, RuntimeKind};
use crate::xpath::{normalize_space, resolve_relative_url, HtmlDocument, NodeId};
use fira_types::{ErrorCode, FiraError, Result};
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use regex::Regex;
use ring::digest::{digest, SHA256};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashSet;
use std::sync::OnceLock;
use std::time::Duration;
use url::Url;

const DEFAULT_USER_AGENT: &str =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

const QUERY_ENCODE_SET: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');

fn default_api() -> String {
    "1".to_string()
}

fn default_type() -> String {
    "anime".to_string()
}

fn default_version() -> String {
    "1.0".to_string()
}

fn default_true() -> bool {
    true
}

/// Public Kazumi JSON rule schema.
///
/// Supports Kazumi's historical `"muliSources"` spelling as well as `"multiSources"`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiRule {
    /// Rule schema API version (e.g. `"1"`).
    #[serde(default = "default_api")]
    pub api: String,
    /// Content category (typically `"anime"`).
    #[serde(default = "default_type", rename = "type")]
    pub kind: String,
    /// Human-readable rule name.
    pub name: String,
    /// Rule version string (e.g. `"1.0"` or `"1.2.0"`).
    #[serde(default = "default_version")]
    pub version: String,
    /// Whether the source exposes multiple episode routes/roads.
    #[serde(default, rename = "muliSources", alias = "multiSources")]
    pub multi_sources: bool,
    /// Whether episode stream resolution prefers WebView sniffing fallback.
    #[serde(default, rename = "useWebview")]
    pub use_webview: bool,
    /// Whether resolved streams can be played directly in a native player (`libmpv`).
    #[serde(default = "default_true", rename = "useNativePlayer")]
    pub use_native_player: bool,
    /// Whether search uses HTTP POST (`application/x-www-form-urlencoded`) instead of GET.
    #[serde(default, rename = "usePost")]
    pub use_post: bool,
    /// Whether legacy parser heuristics are requested.
    #[serde(default, rename = "useLegacyParser")]
    pub use_legacy_parser: bool,
    /// Whether ad-blocker filtering is requested for WebView fallback.
    #[serde(default, rename = "adBlocker")]
    pub ad_blocker: bool,
    /// Optional custom `User-Agent` header.
    #[serde(default, rename = "userAgent")]
    pub user_agent: String,
    /// Base site origin/URL (`http://` or `https://`).
    #[serde(rename = "baseURL", alias = "baseUrl")]
    pub base_url: String,
    /// Search URL template containing `@keyword`.
    #[serde(rename = "searchURL", alias = "searchUrl")]
    pub search_url: String,
    /// XPath selecting each search result item container.
    #[serde(rename = "searchList")]
    pub search_list: String,
    /// Relative XPath selecting the item title from a `searchList` node.
    #[serde(rename = "searchName")]
    pub search_name: String,
    /// Relative XPath selecting the detail page URL from a `searchList` node.
    #[serde(rename = "searchResult")]
    pub search_result: String,
    /// XPath selecting each playback route/road container on the detail page.
    #[serde(rename = "chapterRoads")]
    pub chapter_roads: String,
    /// Relative XPath selecting each episode entry within a `chapterRoads` node.
    #[serde(rename = "chapterResult")]
    pub chapter_result: String,
    /// Optional explicit `Referer` header sent for page & stream requests.
    #[serde(default)]
    pub referer: String,
}

/// Entry inside a Kazumi rule-repository `index.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiRuleIndexEntry {
    /// Rule display name (or filename stem when parsed from a raw URL list).
    pub name: String,
    /// Rule version string.
    #[serde(default = "default_version")]
    pub version: String,
    /// Whether the rule supports native player playback.
    #[serde(default = "default_true", rename = "useNativePlayer")]
    pub use_native_player: bool,
    /// Optional rule author.
    #[serde(default)]
    pub author: Option<String>,
    /// Optional last-update timestamp (Unix seconds or ms).
    #[serde(default, rename = "lastUpdate")]
    pub last_update: Option<u64>,
    /// Optional direct rule JSON URL (when listed in a custom index).
    #[serde(default, alias = "url", alias = "ruleUrl")]
    pub rule_url: Option<String>,
}

/// Single anime/video match returned by [`KazumiRuleEngine::search`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiSearchItem {
    /// Extracted title.
    pub name: String,
    /// Resolved absolute detail page URL (`http://` or `https://`).
    pub url: String,
}

/// Single playable episode entry inside a [`KazumiRoad`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiEpisode {
    /// Episode label (e.g. `"第01集"` / `"EP 01"`).
    pub name: String,
    /// Resolved absolute episode page URL.
    pub url: String,
}

/// A playback route/source road containing ordered episodes.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiRoad {
    /// Route label (e.g. `"线路 1"`).
    pub name: String,
    /// Episodes available on this route.
    pub episodes: Vec<KazumiEpisode>,
}

/// Result of resolving an episode page for playback.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiResolvedStream {
    /// Direct playable media stream URL (`.m3u8` / `.mp4` / `<video src>`) if extracted.
    pub stream_url: Option<String>,
    /// Recommended `Referer` header for stream playback.
    pub referer: Option<String>,
    /// Recommended `User-Agent` header for stream playback.
    pub user_agent: Option<String>,
    /// `true` when the client should fall back to WebView sniffing on `page_url`.
    pub needs_webview_sniff: bool,
    /// Canonical episode page URL.
    pub page_url: String,
}

/// Parse and validate a single Kazumi JSON rule.
pub fn parse_kazumi_rule(json: &str) -> Result<KazumiRule> {
    let rule: KazumiRule = serde_json::from_str(json)
        .map_err(|e| FiraError::invalid(format!("invalid Kazumi rule JSON: {e}")))?;
    validate_kazumi_rule(&rule)?;
    Ok(rule)
}

/// Parse either a single Kazumi rule object or an array of Kazumi rules.
pub fn parse_kazumi_rules_bundle(json: &str) -> Result<Vec<KazumiRule>> {
    let val: Value = serde_json::from_str(json)
        .map_err(|e| FiraError::invalid(format!("invalid Kazumi rules JSON: {e}")))?;
    match val {
        Value::Object(_) => Ok(vec![parse_kazumi_rule(json)?]),
        Value::Array(items) => {
            if items.is_empty() {
                return Err(FiraError::invalid("Kazumi rule bundle is empty"));
            }
            let mut out = Vec::with_capacity(items.len());
            for item in items {
                let rule: KazumiRule = serde_json::from_value(item)
                    .map_err(|e| FiraError::invalid(format!("invalid Kazumi rule entry: {e}")))?;
                validate_kazumi_rule(&rule)?;
                out.push(rule);
            }
            Ok(out)
        }
        _ => Err(FiraError::invalid(
            "Kazumi rule JSON must be an object or array of objects",
        )),
    }
}

/// Parse a Kazumi rule-repository `index.json`.
///
/// Accepts:
/// - Standard array of `{ name, version, useNativePlayer, author, lastUpdate, ... }`
/// - Array of raw rule URL strings (`["https://.../demo.json"]`)
/// - Wrapper object containing `"rules"` or `"plugins"` array
pub fn parse_kazumi_rule_index(json: &str) -> Result<Vec<KazumiRuleIndexEntry>> {
    let val: Value = serde_json::from_str(json)
        .map_err(|e| FiraError::invalid(format!("invalid Kazumi index JSON: {e}")))?;

    let items = match val {
        Value::Array(arr) => arr,
        Value::Object(mut obj) => {
            if let Some(Value::Array(arr)) = obj.remove("rules") {
                arr
            } else if let Some(Value::Array(arr)) = obj.remove("plugins") {
                arr
            } else {
                return Err(FiraError::invalid(
                    "Kazumi index JSON must be an array or object with `rules`/`plugins`",
                ));
            }
        }
        _ => {
            return Err(FiraError::invalid(
                "Kazumi index JSON must be a JSON array or object",
            ));
        }
    };

    let mut out = Vec::with_capacity(items.len());
    for item in items {
        match item {
            Value::String(raw_url) => {
                let parsed = validate_http_url(&raw_url, "index rule URL")?;
                let name = parsed
                    .path_segments()
                    .and_then(|mut s| s.next_back())
                    .map(|seg| seg.trim_end_matches(".json"))
                    .filter(|s| !s.is_empty())
                    .unwrap_or("rule")
                    .to_string();
                out.push(KazumiRuleIndexEntry {
                    name,
                    version: default_version(),
                    use_native_player: true,
                    author: None,
                    last_update: None,
                    rule_url: Some(parsed.to_string()),
                });
            }
            Value::Object(_) => {
                let entry: KazumiRuleIndexEntry = serde_json::from_value(item)
                    .map_err(|e| FiraError::invalid(format!("invalid Kazumi index entry: {e}")))?;
                if entry.name.trim().is_empty() {
                    return Err(FiraError::invalid("Kazumi index entry has empty `name`"));
                }
                if let Some(ref url) = entry.rule_url {
                    validate_http_url(url, "index rule_url")?;
                }
                out.push(entry);
            }
            _ => {
                return Err(FiraError::invalid(
                    "Kazumi index items must be rule objects or URL strings",
                ));
            }
        }
    }

    Ok(out)
}

/// Validate a [`KazumiRule`] for required fields and safe `http(s)` URL schemes.
pub fn validate_kazumi_rule(rule: &KazumiRule) -> Result<()> {
    let required = [
        ("name", rule.name.as_str()),
        ("baseURL", rule.base_url.as_str()),
        ("searchURL", rule.search_url.as_str()),
        ("searchList", rule.search_list.as_str()),
        ("searchName", rule.search_name.as_str()),
        ("searchResult", rule.search_result.as_str()),
        ("chapterRoads", rule.chapter_roads.as_str()),
        ("chapterResult", rule.chapter_result.as_str()),
    ];
    for (field, value) in required {
        if value.trim().is_empty() {
            return Err(FiraError::invalid(format!(
                "Kazumi rule missing required field `{field}`"
            )));
        }
    }

    validate_http_url(&rule.base_url, "baseURL")?;
    let sample_search = rule.search_url.replace("@keyword", "test");
    validate_http_url(&sample_search, "searchURL")?;

    if !rule.referer.trim().is_empty() {
        validate_http_url(&rule.referer, "referer")?;
    }

    Ok(())
}

/// Convert a validated [`KazumiRule`] into a Fira [`PluginManifest`].
///
/// The resulting manifest uses `runtime: RuntimeKind::Rule` and `kinds: [PluginKind::Rule, PluginKind::Source]`,
/// derives an explicit domain allowlist from `baseURL`/`searchURL`/`referer`, and is automatically
/// hidden under [`crate::DistributionChannel::AppStore`].
pub fn kazumi_rule_to_fira_manifest(rule: &KazumiRule) -> Result<PluginManifest> {
    validate_kazumi_rule(rule)?;

    let mut hosts = Vec::new();
    for raw in [
        rule.base_url.as_str(),
        &rule.search_url.replace("@keyword", "test"),
        rule.referer.as_str(),
    ] {
        if raw.trim().is_empty() {
            continue;
        }
        if let Ok(parsed) = Url::parse(raw.trim()) {
            if let Some(host) = parsed.host_str() {
                let lower = host.to_ascii_lowercase();
                if !hosts.iter().any(|h| h == &lower) {
                    hosts.push(lower);
                }
            }
        }
    }

    let slug = make_safe_slug(&rule.name);
    let version = if rule.version.trim().is_empty() {
        "1.0.0".to_string()
    } else {
        rule.version.trim().to_string()
    };

    let manifest = PluginManifest {
        native: None,
        compatibility: None,
        id: format!("rule.kazumi.{slug}"),
        name: rule.name.trim().to_string(),
        version,
        api_version: "1.3".to_string(),
        min_app_version: "0.1.0".to_string(),
        runtime: RuntimeKind::Rule,
        entry: None,
        kinds: vec![PluginKind::Rule, PluginKind::Source],
        playback: PlaybackMode::Stream,
        permissions: DeclaredPermissions {
            network: hosts,
            ..Default::default()
        },
        settings: Vec::new(),
        locales: None,
        author: None,
        homepage: Some(rule.base_url.trim().to_string()),
        update_url: None,
        signature: None,
        public_key: None,
        rule: Some(
            serde_json::to_value(rule)
                .map_err(|e| FiraError::internal(format!("serialize kazumi rule: {e}")))?,
        ),
        shaders: Vec::new(),
        nsfw: false,
    };

    manifest.validate()?;
    Ok(manifest)
}

/// Clean-room execution engine for [`KazumiRule`] search, road listing, and direct stream extraction.
#[derive(Debug, Clone)]
pub struct KazumiRuleEngine {
    client: reqwest::Client,
}

impl KazumiRuleEngine {
    /// Construct an engine with a default rustls `reqwest::Client` (15s timeout).
    pub fn new() -> Result<Self> {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::limited(5))
            .build()
            .map_err(|e| FiraError::internal(format!("build Kazumi HTTP client: {e}")))?;
        Ok(Self { client })
    }

    /// Construct an engine using a caller-supplied `reqwest::Client`.
    pub fn with_client(client: reqwest::Client) -> Self {
        Self { client }
    }

    /// Execute a Kazumi search rule for `keyword`.
    pub async fn search(&self, rule: &KazumiRule, keyword: &str) -> Result<Vec<KazumiSearchItem>> {
        validate_kazumi_rule(rule)?;
        let kw = keyword.trim();
        if kw.is_empty() {
            return Err(FiraError::invalid("search keyword must not be empty"));
        }

        let encoded = utf8_percent_encode(kw, QUERY_ENCODE_SET).to_string();
        let rendered_url = rule.search_url.replace("@keyword", &encoded);
        let parsed = validate_http_url(&rendered_url, "rendered searchURL")?;

        let (final_url, html) = if rule.use_post {
            let (action_url, form_body) = split_post_url(&parsed);
            self.fetch_html_post(rule, &action_url, &form_body).await?
        } else {
            self.fetch_html_get(rule, parsed.as_str()).await?
        };

        extract_search_items(rule, &final_url, &html)
    }

    /// Fetch detail page HTML and extract playback routes (`chapterRoads` + `chapterResult`).
    pub async fn fetch_roads(
        &self,
        rule: &KazumiRule,
        detail_url: &str,
    ) -> Result<Vec<KazumiRoad>> {
        validate_kazumi_rule(rule)?;
        let parsed = validate_http_url(detail_url, "detail_url")?;
        let (final_url, html) = self.fetch_html_get(rule, parsed.as_str()).await?;
        extract_roads(rule, &final_url, &html)
    }

    /// Fetch an episode page and attempt direct media extraction (`.m3u8`/`.mp4`/`<video>` + 1-hop same-origin iframe).
    ///
    /// When no direct media URL is found, returns `stream_url: None` and `needs_webview_sniff: true`
    /// so the client can fall back to WebView sniffing.
    pub async fn resolve_episode(
        &self,
        rule: &KazumiRule,
        episode_url: &str,
    ) -> Result<KazumiResolvedStream> {
        validate_kazumi_rule(rule)?;
        let parsed = validate_http_url(episode_url, "episode_url")?;
        let (final_url, html) = self.fetch_html_get(rule, parsed.as_str()).await?;

        let referer = effective_referer(rule);
        let user_agent = effective_user_agent(rule);

        let doc = HtmlDocument::parse(&html);
        if let Some(stream_url) = extract_direct_media_url(&doc, &html, &final_url) {
            return Ok(KazumiResolvedStream {
                stream_url: Some(stream_url),
                referer,
                user_agent,
                needs_webview_sniff: false,
                page_url: final_url,
            });
        }

        // 1-hop iframe follow restricted strictly to allowed origins (same host as rule baseURL or episode page).
        let allowed_hosts = allowed_origin_hosts(rule, &final_url);
        for iframe_url in extract_iframe_urls(&doc, &final_url) {
            if is_host_allowed(&iframe_url, &allowed_hosts) {
                if let Ok((iframe_final, iframe_html)) =
                    self.fetch_html_get(rule, &iframe_url).await
                {
                    let iframe_doc = HtmlDocument::parse(&iframe_html);
                    if let Some(stream_url) =
                        extract_direct_media_url(&iframe_doc, &iframe_html, &iframe_final)
                    {
                        return Ok(KazumiResolvedStream {
                            stream_url: Some(stream_url),
                            referer: Some(iframe_final),
                            user_agent,
                            needs_webview_sniff: false,
                            page_url: final_url,
                        });
                    }
                }
            }
        }

        Ok(KazumiResolvedStream {
            stream_url: None,
            referer,
            user_agent,
            needs_webview_sniff: true,
            page_url: final_url,
        })
    }

    async fn fetch_html_get(&self, rule: &KazumiRule, url: &str) -> Result<(String, String)> {
        let mut req = self.client.get(url);
        req = apply_rule_headers(req, rule);
        send_and_read_html(req, url).await
    }

    async fn fetch_html_post(
        &self,
        rule: &KazumiRule,
        url: &str,
        form_body: &str,
    ) -> Result<(String, String)> {
        let mut req = self
            .client
            .post(url)
            .header(
                reqwest::header::CONTENT_TYPE,
                "application/x-www-form-urlencoded",
            )
            .body(form_body.to_string());
        req = apply_rule_headers(req, rule);
        send_and_read_html(req, url).await
    }
}

/// Pure HTML search extraction helper (testable without network IO).
pub fn extract_search_items(
    rule: &KazumiRule,
    page_url: &str,
    html: &str,
) -> Result<Vec<KazumiSearchItem>> {
    let doc = HtmlDocument::parse(html);
    let nodes = doc.select_nodes(None, &rule.search_list)?;
    let resolve_base = if page_url.trim().is_empty() {
        rule.base_url.as_str()
    } else {
        page_url
    };

    let mut out = Vec::new();
    let mut seen_urls = HashSet::new();

    for node in nodes {
        let name = eval_relative_text(&doc, node, &rule.search_name)?;
        let raw_href = eval_relative_href(&doc, node, &rule.search_result)?;
        let (Some(name), Some(raw_href)) = (name, raw_href) else {
            continue;
        };
        let clean_name = normalize_space(&name);
        if clean_name.is_empty() {
            continue;
        }
        let Some(url) = resolve_relative_url(resolve_base, &raw_href)
            .or_else(|| resolve_relative_url(&rule.base_url, &raw_href))
        else {
            continue;
        };
        if seen_urls.insert(url.clone()) {
            out.push(KazumiSearchItem {
                name: clean_name,
                url,
            });
        }
    }

    Ok(out)
}

/// Pure HTML road & episode extraction helper (testable without network IO).
pub fn extract_roads(rule: &KazumiRule, page_url: &str, html: &str) -> Result<Vec<KazumiRoad>> {
    let doc = HtmlDocument::parse(html);
    let road_nodes = doc.select_nodes(None, &rule.chapter_roads)?;
    let resolve_base = if page_url.trim().is_empty() {
        rule.base_url.as_str()
    } else {
        page_url
    };

    let mut roads = Vec::new();
    for (idx, road_node) in road_nodes.into_iter().enumerate() {
        let ep_xpath = normalize_relative_xpath(&rule.chapter_result);
        let ep_nodes = doc.select_nodes(Some(road_node), &ep_xpath)?;
        let mut episodes = Vec::new();

        for ep_node in ep_nodes {
            let raw_href = doc.attr(ep_node, "href").map(str::to_string).or_else(|| {
                doc.select_first_string(Some(ep_node), ".//a/@href")
                    .ok()
                    .flatten()
            });
            let Some(raw_href) = raw_href else {
                continue;
            };
            let Some(url) = resolve_relative_url(resolve_base, &raw_href)
                .or_else(|| resolve_relative_url(&rule.base_url, &raw_href))
            else {
                continue;
            };

            let raw_name = normalize_space(&doc.node_text(ep_node));
            let name = if !raw_name.is_empty() {
                raw_name
            } else if let Some(title) = doc.attr(ep_node, "title").map(normalize_space) {
                title
            } else {
                format!("EP {}", episodes.len() + 1)
            };

            episodes.push(KazumiEpisode { name, url });
        }

        if !episodes.is_empty() {
            roads.push(KazumiRoad {
                name: format!("线路 {}", idx + 1),
                episodes,
            });
        }
    }

    Ok(roads)
}

/// Pure direct media URL extractor scanning `<video>`, `<source>`, and inline `.m3u8`/`.mp4` URLs.
pub fn extract_direct_media_url(
    doc: &HtmlDocument,
    raw_html: &str,
    page_url: &str,
) -> Option<String> {
    // 1. `<video src>` and `<video><source src>`.
    for xpath in ["//video/@src", "//video//source/@src", "//source/@src"] {
        if let Ok(candidates) = doc.select_strings(None, xpath) {
            for candidate in candidates {
                if let Some(resolved) = resolve_relative_url(page_url, &candidate) {
                    return Some(resolved);
                }
            }
        }
    }

    // 2. Direct or JSON-escaped `.m3u8` / `.mp4` URLs in HTML/script configs.
    let unescaped = raw_html
        .replace("\\/", "/")
        .replace("\\u002F", "/")
        .replace("\\u002f", "/");

    static MEDIA_URL_RE: OnceLock<Option<Regex>> = OnceLock::new();
    let re = MEDIA_URL_RE.get_or_init(|| {
        Regex::new(r#"(?i)https?://[^\s"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?"#).ok()
    });
    if let Some(re) = re {
        if let Some(m) = re.find(&unescaped) {
            let candidate = m.as_str().trim_end_matches([',', ';', ')', ']']);
            if let Ok(parsed) = Url::parse(candidate) {
                if matches!(parsed.scheme(), "http" | "https") {
                    return Some(parsed.to_string());
                }
            }
        }
    }

    None
}

fn extract_iframe_urls(doc: &HtmlDocument, page_url: &str) -> Vec<String> {
    let mut out = Vec::new();
    if let Ok(srcs) = doc.select_strings(None, "//iframe/@src") {
        for src in srcs {
            if let Some(resolved) = resolve_relative_url(page_url, &src) {
                if !out.contains(&resolved) {
                    out.push(resolved);
                }
            }
        }
    }
    out
}

fn allowed_origin_hosts(rule: &KazumiRule, page_url: &str) -> Vec<String> {
    let mut hosts = Vec::new();
    for raw in [rule.base_url.as_str(), page_url, rule.referer.as_str()] {
        if let Ok(u) = Url::parse(raw.trim()) {
            if let Some(h) = u.host_str() {
                let lower = h.to_ascii_lowercase();
                if !hosts.contains(&lower) {
                    hosts.push(lower);
                }
            }
        }
    }
    hosts
}

fn is_host_allowed(url_str: &str, allowed_hosts: &[String]) -> bool {
    let Ok(u) = Url::parse(url_str) else {
        return false;
    };
    let Some(host) = u.host_str().map(str::to_ascii_lowercase) else {
        return false;
    };
    allowed_hosts
        .iter()
        .any(|allowed| host == *allowed || host.ends_with(&format!(".{allowed}")))
}

fn eval_relative_text(doc: &HtmlDocument, node: NodeId, expr: &str) -> Result<Option<String>> {
    let rel = normalize_relative_xpath(expr);
    doc.select_first_string(Some(node), &rel)
}

fn eval_relative_href(doc: &HtmlDocument, node: NodeId, expr: &str) -> Result<Option<String>> {
    let rel = normalize_relative_xpath(expr);
    if rel.contains("/@") || rel.starts_with('@') {
        return doc.select_first_string(Some(node), &rel);
    }
    let matched = doc.select_nodes(Some(node), &rel)?;
    for m in matched {
        if let Some(href) = doc.attr(m, "href") {
            return Ok(Some(href.to_string()));
        }
        if let Some(href) = doc.select_first_string(Some(m), ".//a/@href")? {
            return Ok(Some(href));
        }
    }
    doc.select_first_string(Some(node), &rel)
}

/// Kazumi rules often write relative child selectors with a leading `/` or `//` (e.g. `//a[1]/@href`).
/// Rewriting leading `/` -> `./` and leading `//` -> `.//` keeps evaluation scoped to the context node.
fn normalize_relative_xpath(expr: &str) -> String {
    let trimmed = expr.trim();
    if let Some(rest) = trimmed.strip_prefix("//") {
        format!(".//{rest}")
    } else if let Some(rest) = trimmed.strip_prefix('/') {
        format!("./{rest}")
    } else {
        trimmed.to_string()
    }
}

fn effective_referer(rule: &KazumiRule) -> Option<String> {
    let r = rule.referer.trim();
    if !r.is_empty() {
        Some(r.to_string())
    } else if !rule.base_url.trim().is_empty() {
        Some(rule.base_url.trim().to_string())
    } else {
        None
    }
}

fn effective_user_agent(rule: &KazumiRule) -> Option<String> {
    let ua = rule.user_agent.trim();
    if ua.is_empty() {
        None
    } else {
        Some(ua.to_string())
    }
}

fn apply_rule_headers(
    mut req: reqwest::RequestBuilder,
    rule: &KazumiRule,
) -> reqwest::RequestBuilder {
    let ua = if rule.user_agent.trim().is_empty() {
        DEFAULT_USER_AGENT
    } else {
        rule.user_agent.trim()
    };
    req = req.header(reqwest::header::USER_AGENT, ua);
    if let Some(referer) = effective_referer(rule) {
        req = req.header(reqwest::header::REFERER, referer);
    }
    req
}

async fn send_and_read_html(
    req: reqwest::RequestBuilder,
    fallback_url: &str,
) -> Result<(String, String)> {
    let resp = req
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("Kazumi HTTP error: {e}")))?;
    let status = resp.status();
    let final_url = resp.url().to_string();
    if !status.is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("Kazumi rule fetch failed with HTTP {}", status.as_u16()),
        ));
    }
    let body = resp
        .text()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("Kazumi HTTP read error: {e}")))?;
    let url = if final_url.is_empty() {
        fallback_url.to_string()
    } else {
        final_url
    };
    Ok((url, body))
}

fn split_post_url(url: &Url) -> (String, String) {
    let body = url.query().unwrap_or("").to_string();
    let mut action = url.clone();
    action.set_query(None);
    (action.to_string(), body)
}

fn validate_http_url(raw: &str, label: &str) -> Result<Url> {
    let parsed = Url::parse(raw.trim())
        .map_err(|e| FiraError::invalid(format!("invalid {label} URL: {e}")))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err(FiraError::invalid(format!(
            "{label} must use http:// or https:// scheme"
        )));
    }
    if parsed.host_str().is_none() {
        return Err(FiraError::invalid(format!("{label} must have a host")));
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(FiraError::invalid(format!(
            "{label} must not embed credentials"
        )));
    }
    Ok(parsed)
}

fn make_safe_slug(name: &str) -> String {
    let mut slug = String::new();
    let mut prev_dash = false;
    for ch in name.chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !prev_dash && !slug.is_empty() {
            slug.push('-');
            prev_dash = true;
        }
    }
    let trimmed = slug.trim_matches('-').to_string();
    if trimmed.is_empty() {
        let hash = digest(&SHA256, name.as_bytes());
        let mut hex = String::with_capacity(12);
        for b in &hash.as_ref()[..6] {
            use std::fmt::Write as _;
            let _ = write!(&mut hex, "{b:02x}");
        }
        format!("r-{hex}")
    } else {
        trimmed.chars().take(48).collect()
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::catalog::{is_manifest_allowed_in_channel, DistributionChannel};
    use std::io::{Read as _, Write as _};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};

    fn sample_rule_json(base: &str, use_post: bool) -> String {
        serde_json::json!({
            "api": "1",
            "type": "anime",
            "name": "Synthetic Demo Rule",
            "version": "1.2",
            "muliSources": true,
            "useWebview": true,
            "useNativePlayer": true,
            "usePost": use_post,
            "useLegacyParser": false,
            "adBlocker": true,
            "userAgent": "FiraTestAgent/1.0",
            "baseURL": base,
            "searchURL": format!("{base}/search?wd=@keyword"),
            "searchList": "//ul[@class='results']/li",
            "searchName": ".//a/@title",
            "searchResult": ".//a/@href",
            "chapterRoads": "//div[@class='road']/ul",
            "chapterResult": ".//li/a",
            "referer": format!("{base}/")
        })
        .to_string()
    }

    #[test]
    fn parses_kazumi_rule_muli_sources_alias_and_index_json() {
        let raw = sample_rule_json("https://anime.example.invalid", false);
        let rule = parse_kazumi_rule(&raw).unwrap();
        assert_eq!(rule.name, "Synthetic Demo Rule");
        assert!(rule.multi_sources);
        assert!(rule.use_webview);
        assert!(rule.use_native_player);
        assert!(rule.ad_blocker);

        // Also accepts corrected `multiSources` spelling.
        let fixed_spelling = raw.replace("muliSources", "multiSources");
        let rule2 = parse_kazumi_rule(&fixed_spelling).unwrap();
        assert!(rule2.multi_sources);

        // Converts to Fira PluginManifest with explicit domain allowlist & AppStore hiding.
        let manifest = kazumi_rule_to_fira_manifest(&rule).unwrap();
        assert_eq!(manifest.id, "rule.kazumi.synthetic-demo-rule");
        assert_eq!(manifest.runtime, RuntimeKind::Rule);
        assert_eq!(manifest.kinds, vec![PluginKind::Rule, PluginKind::Source]);
        assert_eq!(manifest.permissions.network, vec!["anime.example.invalid"]);
        assert!(is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::OpenSource
        ));
        assert!(!is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::AppStore
        ));

        // Parses Kazumi repository `index.json` object array format.
        let idx_json = r#"[
            {
                "name": "Public Archive Demo",
                "version": "1.1",
                "useNativePlayer": true,
                "author": "Community",
                "lastUpdate": 1735000000
            }
        ]"#;
        let idx = parse_kazumi_rule_index(idx_json).unwrap();
        assert_eq!(idx.len(), 1);
        assert_eq!(idx[0].name, "Public Archive Demo");
        assert_eq!(idx[0].last_update, Some(1_735_000_000));

        // Parses raw URL array format.
        let url_idx = parse_kazumi_rule_index(
            r#"["https://rules.example.invalid/catalog/demo-source.json"]"#,
        )
        .unwrap();
        assert_eq!(url_idx[0].name, "demo-source");
        assert_eq!(
            url_idx[0].rule_url.as_deref(),
            Some("https://rules.example.invalid/catalog/demo-source.json")
        );
    }

    #[test]
    fn rejects_invalid_schemes_and_missing_fields() {
        let bad_scheme = sample_rule_json("file:///etc", false);
        assert!(parse_kazumi_rule(&bad_scheme).is_err());

        let js_scheme = sample_rule_json("javascript:alert(1)", false);
        assert!(parse_kazumi_rule(&js_scheme).is_err());

        let empty_name = sample_rule_json("https://anime.example.invalid", false)
            .replace("Synthetic Demo Rule", "   ");
        assert!(parse_kazumi_rule(&empty_name).is_err());
    }

    fn spawn_mock_http_server(
        routes: Vec<(String, String)>,
        recorded: Arc<Mutex<Vec<String>>>,
    ) -> String {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        std::thread::spawn(move || {
            for stream in listener.incoming().take(12).flatten() {
                let mut stream = stream;
                let mut buf = [0u8; 4096];
                let n = stream.read(&mut buf).unwrap_or(0);
                let req_text = String::from_utf8_lossy(&buf[..n]).to_string();
                if let Ok(mut rec) = recorded.lock() {
                    rec.push(req_text.clone());
                }
                let req_line = req_text.lines().next().unwrap_or("");
                let target = req_line.split_whitespace().nth(1).unwrap_or("/");
                let body = routes
                    .iter()
                    .find(|(prefix, _)| target.starts_with(prefix))
                    .map(|(_, b)| b.as_str())
                    .unwrap_or("<html><body>not found</body></html>");
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    body.len(),
                    body
                );
                let _ = stream.write_all(resp.as_bytes());
            }
        });
        format!("http://{addr}")
    }

    #[tokio::test]
    async fn end_to_end_search_roads_direct_m3u8_iframe_and_webview_fallback() {
        let recorded = Arc::new(Mutex::new(Vec::new()));
        let base = spawn_mock_http_server(
            vec![
                (
                    "/search".into(),
                    r#"<html><body>
                        <ul class="results">
                            <li><a href="/detail/42" title="Starlight Odyssey">Starlight Odyssey</a></li>
                            <li><a href="/detail/99" title="Sky Tales">Sky Tales</a></li>
                        </ul>
                    </body></html>"#
                        .into(),
                ),
                (
                    "/detail/42".into(),
                    r#"<html><body>
                        <div class="road">
                            <ul>
                                <li><a href="/ep/42-1">第01集</a></li>
                                <li><a href="/ep/42-2">第02集</a></li>
                            </ul>
                        </div>
                        <div class="road">
                            <ul>
                                <li><a href="/ep/42-iframe">备用01</a></li>
                                <li><a href="/ep/42-js-only">JS嗅探02</a></li>
                            </ul>
                        </div>
                    </body></html>"#
                        .into(),
                ),
                (
                    "/ep/42-1".into(),
                    r#"<html><body>
                        <script>var player_aaaa={"url":"https:\/\/cdn.example.invalid\/hls\/42-1\/index.m3u8?token=ok"};</script>
                    </body></html>"#
                        .into(),
                ),
                (
                    "/ep/42-iframe".into(),
                    r#"<html><body><iframe src="/embed/player-42"></iframe></body></html>"#.into(),
                ),
                (
                    "/embed/player-42".into(),
                    r#"<html><body><video><source src="https://cdn.example.invalid/v/42.mp4" /></video></body></html>"#
                        .into(),
                ),
                (
                    "/ep/42-js-only".into(),
                    r#"<html><body><div id="player">Loading dynamically via JS...</div></body></html>"#
                        .into(),
                ),
            ],
            Arc::clone(&recorded),
        );

        let rule = parse_kazumi_rule(&sample_rule_json(&base, false)).unwrap();
        let engine = KazumiRuleEngine::new().unwrap();

        // 1. Search
        let items = engine.search(&rule, "Starlight").await.unwrap();
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].name, "Starlight Odyssey");
        assert_eq!(items[0].url, format!("{base}/detail/42"));

        // 2. Fetch roads & episodes
        let roads = engine.fetch_roads(&rule, &items[0].url).await.unwrap();
        assert_eq!(roads.len(), 2);
        assert_eq!(roads[0].name, "线路 1");
        assert_eq!(roads[0].episodes.len(), 2);
        assert_eq!(roads[0].episodes[0].name, "第01集");

        // 3a. Resolve direct JSON-escaped .m3u8 stream
        let direct = engine
            .resolve_episode(&rule, &roads[0].episodes[0].url)
            .await
            .unwrap();
        assert_eq!(
            direct.stream_url.as_deref(),
            Some("https://cdn.example.invalid/hls/42-1/index.m3u8?token=ok")
        );
        assert!(!direct.needs_webview_sniff);
        assert_eq!(direct.user_agent.as_deref(), Some("FiraTestAgent/1.0"));
        assert_eq!(direct.referer.as_deref(), Some(format!("{base}/").as_str()));

        // 3b. Resolve 1-hop same-origin iframe <video><source>
        let via_iframe = engine
            .resolve_episode(&rule, &roads[1].episodes[0].url)
            .await
            .unwrap();
        assert_eq!(
            via_iframe.stream_url.as_deref(),
            Some("https://cdn.example.invalid/v/42.mp4")
        );
        assert!(!via_iframe.needs_webview_sniff);

        // 3c. Fallback to WebView sniffing when page only loads stream via JS
        let sniff = engine
            .resolve_episode(&rule, &roads[1].episodes[1].url)
            .await
            .unwrap();
        assert!(sniff.stream_url.is_none());
        assert!(sniff.needs_webview_sniff);
        assert_eq!(sniff.page_url, format!("{base}/ep/42-js-only"));

        // Verify custom User-Agent & Referer headers were sent.
        let reqs = recorded.lock().unwrap();
        assert!(reqs.iter().any(|r| r
            .to_ascii_lowercase()
            .contains("user-agent: firatestagent/1.0")));
    }

    #[tokio::test]
    async fn post_search_sends_form_body() {
        let recorded = Arc::new(Mutex::new(Vec::new()));
        let base = spawn_mock_http_server(
            vec![(
                "/search".into(),
                r#"<html><body><ul class="results"><li><a href="/show/7" title="Post Result">Post Result</a></li></ul></body></html>"#
                    .into(),
            )],
            Arc::clone(&recorded),
        );

        let rule = parse_kazumi_rule(&sample_rule_json(&base, true)).unwrap();
        let engine = KazumiRuleEngine::new().unwrap();
        let items = engine.search(&rule, "Mecha").await.unwrap();
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].name, "Post Result");

        let reqs = recorded.lock().unwrap();
        assert!(reqs[0].starts_with("POST /search "));
        assert!(reqs[0].contains("wd=Mecha"));
    }
}
