// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Store-build distribution channel filtering and compliant built-in public-domain rule example
//! (PRD 4.8).
//!
//! - **App Store compliance redline**: [`DistributionChannel::AppStore`] hides `source` and `rule`
//!   community catalog categories (as well as `runtime: "rule"` entries), while preserving
//!   `metadata`, `subtitle`, `danmaku`, `scrobbler`, `theme`, `shader`, and other non-source
//!   utility plugins.
//! - **Built-in public-domain example**: [`internet_archive_public_domain_rule_json`] provides a
//!   strictly compliant declarative JSON rule targeting Internet Archive (`archive.org`) public
//!   domain classic films (`collection:feature_films`), restricted to `archive.org` only.

use crate::manifest::{PluginKind, PluginManifest, RuntimeKind};
use crate::signing::CatalogPluginEntry;
use serde::{Deserialize, Serialize};
use std::fmt;

/// Application distribution channel governing which plugin catalog categories are visible.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DistributionChannel {
    /// Direct / GitHub Releases / self-hosted open-source distribution (all categories visible).
    #[default]
    OpenSource,
    /// App Store / Google Play / Microsoft Store distribution (hides `source` and `rule`).
    AppStore,
}

impl DistributionChannel {
    /// Stable lowercase identifier.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::OpenSource => "open_source",
            Self::AppStore => "app_store",
        }
    }

    /// Parse a channel identifier (`open_source` / `oss` / `direct` vs `app_store` / `store`).
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "open_source" | "opensource" | "oss" | "direct" => Some(Self::OpenSource),
            "app_store" | "appstore" | "store" => Some(Self::AppStore),
            _ => None,
        }
    }
}

impl fmt::Display for DistributionChannel {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Returns whether a single [`PluginKind`] is permitted in the given [`DistributionChannel`].
///
/// Under [`DistributionChannel::AppStore`], `source` and `rule` categories are hidden, while
/// `metadata`, `subtitle`, `danmaku`, `scrobbler`, `theme`, `shader`, and other non-source
/// utility kinds remain enabled.
pub fn is_kind_allowed_in_channel(kind: PluginKind, channel: DistributionChannel) -> bool {
    match channel {
        DistributionChannel::OpenSource => true,
        DistributionChannel::AppStore => !kind.is_content_source_kind(),
    }
}

/// Returns whether a [`PluginManifest`] is visible/allowed in the given [`DistributionChannel`].
///
/// Under [`DistributionChannel::AppStore`], any manifest marked `nsfw: true` is ALWAYS rejected,
/// even if its `kinds` are `metadata`/`artwork` and `runtime` is `none`.
pub fn is_manifest_allowed_in_channel(
    manifest: &PluginManifest,
    channel: DistributionChannel,
) -> bool {
    match channel {
        DistributionChannel::OpenSource => true,
        DistributionChannel::AppStore => {
            !manifest.nsfw
                && manifest.runtime != RuntimeKind::Rule
                && manifest
                    .kinds
                    .iter()
                    .all(|kind| is_kind_allowed_in_channel(*kind, channel))
        }
    }
}

/// Filter community catalog entries according to the active [`DistributionChannel`].
///
/// Under [`DistributionChannel::AppStore`], any entry marked `nsfw: true`, declaring `source` or
/// `rule` kinds, or using `RuntimeKind::Rule` is removed.
pub fn filter_catalog_for_channel(
    entries: &[CatalogPluginEntry],
    channel: DistributionChannel,
) -> Vec<CatalogPluginEntry> {
    match channel {
        DistributionChannel::OpenSource => entries.to_vec(),
        DistributionChannel::AppStore => entries
            .iter()
            .filter(|entry| {
                !entry.nsfw
                    && entry.runtime != Some(RuntimeKind::Rule)
                    && entry
                        .kinds
                        .iter()
                        .all(|kind| is_kind_allowed_in_channel(*kind, channel))
            })
            .cloned()
            .collect(),
    }
}

/// Filter parsed plugin manifests according to the active [`DistributionChannel`].
pub fn filter_manifests_for_channel(
    manifests: &[PluginManifest],
    channel: DistributionChannel,
) -> Vec<PluginManifest> {
    manifests
        .iter()
        .filter(|manifest| is_manifest_allowed_in_channel(manifest, channel))
        .cloned()
        .collect()
}

/// Compliant built-in declarative JSON rule example targeting Internet Archive (`archive.org`)
/// public-domain classic feature films (`collection:feature_films`).
///
/// - Zero arbitrary code execution (`runtime: "rule"`).
/// - Strict domain allowlist: `["archive.org"]` only.
/// - Public-domain classic film catalog only (PRD 4.8 compliance).
pub fn internet_archive_public_domain_rule_json() -> &'static str {
    r#"{
  "schema": "fira-rule/1",
  "id": "org.firaplayer.example.internet-archive",
  "name": "Internet Archive Public Domain Films",
  "version": "1.0.0",
  "author": "Fira Player",
  "homepage": "https://archive.org/details/feature_films",
  "kinds": ["source", "rule"],
  "baseUrl": "https://archive.org",
  "permissions": {
    "network": ["archive.org"]
  },
  "search": {
    "request": {
      "url": "{{baseUrl}}/advancedsearch.php",
      "query": {
        "q": "({{query}}) AND mediatype:movies AND collection:feature_films",
        "fl[]": "identifier,title,creator,year",
        "rows": "{{limit}}",
        "output": "json"
      }
    },
    "list": "$.response.docs[*]",
    "fields": {
      "id": "$.identifier",
      "title": {
        "path": "$.title",
        "transform": ["trim"]
      },
      "artists": "$.creator",
      "artworkUrl": {
        "path": "$.identifier",
        "template": "https://archive.org/services/img/{{value}}"
      }
    }
  },
  "browse": {
    "root": [
      {
        "kind": "folder",
        "id": "feature_films",
        "title": "Public Domain Classic Films",
        "subtitle": "Internet Archive (archive.org)"
      }
    ],
    "routes": [
      {
        "prefix": "feature_films",
        "request": {
          "url": "{{baseUrl}}/advancedsearch.php",
          "query": {
            "q": "mediatype:movies AND collection:feature_films",
            "fl[]": "identifier,title,creator",
            "rows": "20",
            "output": "json"
          }
        },
        "list": "$.response.docs[*]",
        "itemKind": "track",
        "trackFields": {
          "id": "$.identifier",
          "title": {
            "path": "$.title",
            "transform": ["trim"]
          },
          "artists": "$.creator",
          "artworkUrl": {
            "path": "$.identifier",
            "template": "https://archive.org/services/img/{{value}}"
          }
        }
      }
    ]
  },
  "stream": {
    "steps": [
      {
        "request": {
          "url": "{{baseUrl}}/metadata/{{id}}"
        },
        "extract": {
          "mp4Name": {
            "regex": "\"name\"\\s*:\\s*\"([^\"]+\\.mp4)\"",
            "group": 1
          }
        }
      }
    ],
    "url": "https://archive.org/download/{{id}}/{{vars.mp4Name}}",
    "mimeType": "video/mp4",
    "ttlSec": 3600
  },
  "video": {
    "url": "https://archive.org/details/{{id}}",
    "title": "{{id}}"
  }
}"#
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::js_host::{HostError, HttpRequest, HttpResponse, HttpTransport};
    use crate::manifest::Capability;
    use crate::permission::Permissions;
    use crate::rule::{RuleRuntime, RuleSpec};
    use crate::runtime::PluginRuntime;
    use fira_types::ErrorCode;
    use serde_json::json;
    use std::collections::BTreeMap;
    use std::sync::Arc;

    type MockHandler =
        Box<dyn Fn(&HttpRequest) -> std::result::Result<HttpResponse, HostError> + Send + Sync>;

    struct MockTransport {
        handler: MockHandler,
    }

    impl HttpTransport for MockTransport {
        fn fetch(&self, req: HttpRequest) -> std::result::Result<HttpResponse, HostError> {
            (self.handler)(&req)
        }
    }

    fn json_response(body: serde_json::Value) -> HttpResponse {
        HttpResponse {
            status: 200,
            headers: BTreeMap::from([("content-type".to_string(), "application/json".to_string())]),
            text: body.to_string(),
        }
    }

    #[test]
    fn supports_all_prd_4_8_video_plugin_kinds() {
        let expected = [
            ("metadata", PluginKind::Metadata),
            ("subtitle", PluginKind::Subtitle),
            ("danmaku", PluginKind::Danmaku),
            ("source", PluginKind::Source),
            ("rule", PluginKind::Rule),
            ("scrobbler", PluginKind::Scrobbler),
            ("theme", PluginKind::Theme),
            ("shader", PluginKind::Shader),
        ];

        for (wire, kind) in expected {
            assert_eq!(kind.as_str(), wire);
            assert_eq!(PluginKind::parse(wire), Some(kind));
            let decoded: PluginKind = serde_json::from_str(&format!("\"{wire}\"")).unwrap();
            assert_eq!(decoded, kind);
        }

        // Non-script shader pack manifest validates cleanly with runtime: "none".
        let shader_manifest = PluginManifest::parse(
            r#"{
                "id": "org.firaplayer.shader.anime4k",
                "name": "Anime4K GLSL Shaders",
                "version": "1.0.0",
                "apiVersion": "1.0",
                "minAppVersion": "0.1.0",
                "runtime": "none",
                "kinds": ["shader"]
            }"#,
        )
        .unwrap();
        assert_eq!(shader_manifest.kinds, vec![PluginKind::Shader]);
        assert!(is_manifest_allowed_in_channel(
            &shader_manifest,
            DistributionChannel::AppStore
        ));
    }

    #[test]
    fn store_channel_hides_source_and_rule_while_preserving_utility_kinds() {
        let allowed_in_store = [
            PluginKind::Metadata,
            PluginKind::Subtitle,
            PluginKind::Danmaku,
            PluginKind::Scrobbler,
            PluginKind::Theme,
            PluginKind::Shader,
        ];
        for kind in allowed_in_store {
            assert!(is_kind_allowed_in_channel(
                kind,
                DistributionChannel::OpenSource
            ));
            assert!(is_kind_allowed_in_channel(
                kind,
                DistributionChannel::AppStore
            ));
        }

        for blocked in [PluginKind::Source, PluginKind::Rule] {
            assert!(is_kind_allowed_in_channel(
                blocked,
                DistributionChannel::OpenSource
            ));
            assert!(!is_kind_allowed_in_channel(
                blocked,
                DistributionChannel::AppStore
            ));
        }

        let catalog = vec![
            CatalogPluginEntry {
                id: "org.firaplayer.meta.tmdb-extra".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/meta.zip".into(),
                kinds: vec![PluginKind::Metadata],
                runtime: Some(RuntimeKind::Js),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "org.firaplayer.sub.community".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/sub.zip".into(),
                kinds: vec![PluginKind::Subtitle],
                runtime: Some(RuntimeKind::Wasm),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "org.firaplayer.danmaku.community".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/danmaku.zip".into(),
                kinds: vec![PluginKind::Danmaku],
                runtime: Some(RuntimeKind::Js),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "org.firaplayer.shader.pack".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/shader.zip".into(),
                kinds: vec![PluginKind::Shader],
                runtime: Some(RuntimeKind::None),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "org.firaplayer.example.internet-archive".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/ia.json".into(),
                kinds: vec![PluginKind::Source, PluginKind::Rule],
                runtime: Some(RuntimeKind::Rule),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "org.community.rule-only".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/rule.json".into(),
                kinds: vec![PluginKind::Metadata],
                runtime: Some(RuntimeKind::Rule),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "dev.fira.plugin.official-nsfw-metadata".into(),
                version: "1.0.0".into(),
                download_url: "https://example.org/nsfw-meta.json".into(),
                kinds: vec![PluginKind::Metadata, PluginKind::Artwork],
                runtime: Some(RuntimeKind::None),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: true,
            },
        ];

        let oss = filter_catalog_for_channel(&catalog, DistributionChannel::OpenSource);
        assert_eq!(oss.len(), 7);

        let store = filter_catalog_for_channel(&catalog, DistributionChannel::AppStore);
        let store_ids: Vec<&str> = store.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(
            store_ids,
            vec![
                "org.firaplayer.meta.tmdb-extra",
                "org.firaplayer.sub.community",
                "org.firaplayer.danmaku.community",
                "org.firaplayer.shader.pack",
            ]
        );
    }

    #[test]
    fn app_store_channel_always_rejects_nsfw_manifests() {
        let raw = r#"{
            "id": "dev.fira.plugin.official-nsfw-metadata",
            "name": "Official NSFW Metadata",
            "version": "1.0.0",
            "apiVersion": "1.0",
            "minAppVersion": "0.1.0",
            "runtime": "none",
            "kinds": ["metadata", "artwork"],
            "nsfw": true
        }"#;
        let manifest = PluginManifest::parse(raw).expect("parse nsfw manifest");
        assert!(manifest.nsfw);
        assert!(is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::OpenSource
        ));
        assert!(!is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::AppStore
        ));
    }

    #[tokio::test]
    async fn internet_archive_example_rule_parses_scopes_domain_and_executes_against_mocks() {
        let raw = internet_archive_public_domain_rule_json();
        let manifest = PluginManifest::parse(raw).unwrap();

        assert_eq!(manifest.id, "org.firaplayer.example.internet-archive");
        assert_eq!(manifest.runtime, RuntimeKind::Rule);
        assert_eq!(manifest.kinds, vec![PluginKind::Source, PluginKind::Rule]);
        assert_eq!(manifest.permissions.network, vec!["archive.org"]);
        assert!(is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::OpenSource
        ));
        assert!(!is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::AppStore
        ));

        let perms = Permissions::new(&manifest.permissions, &[]);
        assert!(perms.allows_url("https://archive.org/advancedsearch.php"));
        assert!(!perms.allows_url("https://evil.example.com/movie.mp4"));

        let spec = RuleSpec::parse(manifest.rule.as_ref().unwrap()).unwrap();
        let transport = Arc::new(MockTransport {
            handler: Box::new(|req| {
                assert!(
                    req.url.starts_with("https://archive.org/"),
                    "unexpected host in request: {}",
                    req.url
                );
                if req.url.contains("/advancedsearch.php") {
                    Ok(json_response(json!({
                        "response": {
                            "docs": [
                                {
                                    "identifier": "night_of_the_living_dead",
                                    "title": "  Night of the Living Dead (1968) ",
                                    "creator": "George A. Romero",
                                    "year": "1968"
                                }
                            ]
                        }
                    })))
                } else if req.url.contains("/metadata/night_of_the_living_dead") {
                    Ok(json_response(json!({
                        "files": [
                            { "name": "night_of_the_living_dead.mp4", "format": "MPEG4" },
                            { "name": "night_of_the_living_dead_meta.xml", "format": "Metadata" }
                        ]
                    })))
                } else {
                    Err(HostError::unavailable(format!(
                        "unexpected url: {}",
                        req.url
                    )))
                }
            }),
        });

        let runtime = RuleRuntime::load_with_transport(manifest, perms, spec, transport).unwrap();

        // Search public domain classic films.
        let search = runtime
            .call(
                Capability::Search,
                json!({ "query": "living dead", "limit": 10 }),
            )
            .await
            .unwrap();
        assert_eq!(search["items"][0]["id"], "night_of_the_living_dead");
        assert_eq!(
            search["items"][0]["title"],
            "Night of the Living Dead (1968)"
        );
        assert_eq!(
            search["items"][0]["artworkUrl"],
            "https://archive.org/services/img/night_of_the_living_dead"
        );

        // Browse root & collection route.
        let root = runtime
            .call(Capability::Browse, json!({ "path": "" }))
            .await
            .unwrap();
        assert_eq!(root["items"][0]["id"], "feature_films");

        let classics = runtime
            .call(Capability::Browse, json!({ "path": "feature_films" }))
            .await
            .unwrap();
        assert_eq!(classics["items"][0]["id"], "night_of_the_living_dead");

        // Resolve MP4 stream strictly on archive.org.
        let stream = runtime
            .call(
                Capability::Stream,
                json!({ "id": "night_of_the_living_dead", "quality": "high" }),
            )
            .await
            .unwrap();
        assert_eq!(
            stream["url"],
            "https://archive.org/download/night_of_the_living_dead/night_of_the_living_dead.mp4"
        );
        assert_eq!(stream["mimeType"], "video/mp4");

        // Resolve canonical archive.org details page.
        let video = runtime
            .call(
                Capability::Video,
                json!({ "id": "night_of_the_living_dead" }),
            )
            .await
            .unwrap();
        assert_eq!(
            video["url"],
            "https://archive.org/details/night_of_the_living_dead"
        );
    }

    #[tokio::test]
    async fn declarative_html_rule_blocks_disallowed_domain_escape() {
        let html_rule = r#"{
            "schema": "fira-rule/1",
            "id": "org.firaplayer.example.html-archive",
            "name": "Archive HTML Fixture",
            "kinds": ["source", "rule"],
            "baseUrl": "https://archive.org",
            "permissions": { "network": ["archive.org"] },
            "search": {
                "request": { "url": "{{baseUrl}}/search?query={{query}}" },
                "list": {
                    "regex": "<article data-id=\"(?P<id>[^\"]+)\"><h3>(?P<title>[^<]+)</h3></article>",
                    "all": true
                },
                "fields": {
                    "id": "$.id",
                    "title": { "path": "$.title", "transform": ["htmlUnescape", "trim"] }
                }
            },
            "stream": {
                "request": { "url": "{{baseUrl}}/details/{{id}}" },
                "url": { "regex": "data-stream=\"([^\"]+)\"", "group": 1 }
            }
        }"#;

        let manifest = PluginManifest::parse(html_rule).unwrap();
        let spec = RuleSpec::parse(manifest.rule.as_ref().unwrap()).unwrap();
        let perms = Permissions::new(&manifest.permissions, &[]);

        let transport = Arc::new(MockTransport {
            handler: Box::new(|req| {
                if req.url.contains("/search") {
                    Ok(HttpResponse {
                        status: 200,
                        headers: BTreeMap::new(),
                        text: r#"<article data-id="charade_1963"><h3>Charade &amp; Classics</h3></article>"#.into(),
                    })
                } else {
                    Ok(HttpResponse {
                        status: 200,
                        headers: BTreeMap::new(),
                        text:
                            r#"<div data-stream="https://untrusted.example.net/hijack.mp4"></div>"#
                                .into(),
                    })
                }
            }),
        });

        let runtime = RuleRuntime::load_with_transport(manifest, perms, spec, transport).unwrap();
        let search = runtime
            .call(Capability::Search, json!({ "query": "charade" }))
            .await
            .unwrap();
        assert_eq!(search["items"][0]["id"], "charade_1963");
        assert_eq!(search["items"][0]["title"], "Charade & Classics");

        // Stream URL pointing outside `archive.org` must be denied by Permissions.
        let err = runtime
            .call(Capability::Stream, json!({ "id": "charade_1963" }))
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::PermissionDenied);
    }
}
