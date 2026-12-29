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

/// Metadata entry for the opt-in First-Party Plugin API 1.0 Utility Gallery (all NOT pre-installed).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BuiltinPluginGalleryEntry {
    /// Stable reverse-domain plugin ID.
    pub id: String,
    /// Human-readable plugin name.
    pub name: String,
    /// SemVer version.
    pub version: String,
    /// Short description of what the plugin does.
    pub description: String,
    /// Runtime kind (`"rule"` | `"js"` | `"wasm"` | `"none"`).
    pub runtime: String,
    /// Declared plugin kinds.
    pub kinds: Vec<String>,
    /// Exported capability names.
    pub capabilities: Vec<String>,
    /// Declared network domain allowlist.
    pub domains: Vec<String>,
    /// Declared desktop process names (require explicit per-program user grant).
    pub processes: Vec<String>,
    /// True when the plugin only operates on desktop platforms (e.g. `yt-dlp` companion).
    pub desktop_only: bool,
    /// True when allowed under `DistributionChannel::AppStore`.
    pub app_store_safe: bool,
    /// True when the manifest defines configurable settings.
    pub has_settings: bool,
    /// Author display string.
    pub author: String,
    /// Optional homepage URL.
    pub homepage: Option<String>,
}

/// Installable payload for a first-party gallery plugin (manifest + optional script file).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuiltinPluginBundle {
    /// Gallery descriptor.
    pub entry: BuiltinPluginGalleryEntry,
    /// Raw `plugin.json` manifest string.
    pub manifest_json: String,
    /// Optional entry filename (e.g. `index.js`) relative to plugin dir.
    pub entry_filename: Option<String>,
    /// Optional entry file contents.
    pub entry_source: Option<String>,
}

/// Compliant built-in declarative JSON rule targeting Wikimedia Commons public-domain & CC open films.
pub fn wikimedia_commons_open_films_rule_json() -> &'static str {
    r#"{
  "schema": "fira-rule/1",
  "id": "org.firaplayer.example.wikimedia-commons",
  "name": "Wikimedia Commons Open Films",
  "version": "1.0.0",
  "author": "Fira Player",
  "homepage": "https://commons.wikimedia.org/wiki/Category:Video",
  "kinds": ["source", "rule"],
  "baseUrl": "https://commons.wikimedia.org",
  "permissions": {
    "network": ["commons.wikimedia.org", "upload.wikimedia.org"]
  },
  "search": {
    "request": {
      "url": "{{baseUrl}}/w/api.php",
      "query": {
        "action": "query",
        "list": "search",
        "srnamespace": "6",
        "srsearch": "{{query}} filetype:video",
        "srlimit": "{{limit}}",
        "format": "json"
      }
    },
    "list": "$.query.search[*]",
    "fields": {
      "id": "$.title",
      "title": {
        "path": "$.title",
        "transform": [{"replace": ["File:", ""]}, "trim"]
      }
    }
  },
  "browse": {
    "root": [
      {
        "kind": "folder",
        "id": "open_films",
        "title": "Public Domain & CC Open Films",
        "subtitle": "Wikimedia Commons (commons.wikimedia.org)"
      }
    ],
    "routes": [
      {
        "prefix": "open_films",
        "request": {
          "url": "{{baseUrl}}/w/api.php",
          "query": {
            "action": "query",
            "list": "search",
            "srnamespace": "6",
            "srsearch": "public domain film filetype:video",
            "srlimit": "20",
            "format": "json"
          }
        },
        "list": "$.query.search[*]",
        "itemKind": "track",
        "trackFields": {
          "id": "$.title",
          "title": {
            "path": "$.title",
            "transform": [{"replace": ["File:", ""]}, "trim"]
          }
        }
      }
    ]
  },
  "stream": {
    "steps": [
      {
        "request": {
          "url": "{{baseUrl}}/w/api.php",
          "query": {
            "action": "query",
            "titles": "{{id}}",
            "prop": "imageinfo",
            "iiprop": "url|mime",
            "format": "json"
          }
        },
        "extract": {
          "mediaUrl": {
            "regex": "\"url\"\\s*:\\s*\"(https://upload\\.wikimedia\\.org/[^\"]+)\"",
            "group": 1
          },
          "mediaMime": {
            "regex": "\"mime\"\\s*:\\s*\"([^\"]+)\"",
            "group": 1
          }
        }
      }
    ],
    "url": "{{vars.mediaUrl}}",
    "mimeType": "{{vars.mediaMime}}",
    "ttlSec": 3600
  },
  "video": {
    "url": "https://commons.wikimedia.org/wiki/{{id}}",
    "title": "{{id}}"
  }
}"#
}

const OMDB_METADATA_MANIFEST_JSON: &str = r#"{
  "id": "org.firaplayer.utility.omdb-metadata",
  "name": "OMDb Metadata Provider",
  "version": "1.0.0",
  "apiVersion": "1.4",
  "minAppVersion": "0.4.2",
  "runtime": "js",
  "entry": "index.js",
  "kinds": ["metadata"],
  "author": "Fira Player",
  "homepage": "https://www.omdbapi.com/",
  "permissions": {
    "network": ["www.omdbapi.com"],
    "storageKb": 256
  },
  "settings": [
    {
      "key": "apiKey",
      "type": "password",
      "label": "OMDb API Key",
      "help": "Personal OMDb API key (stored encrypted in OS keychain)."
    }
  ]
}"#;

const OMDB_METADATA_JS: &str = r#"export async function metadata(params) {
  const apiKey = String(host.setting("apiKey") || "").trim();
  if (!apiKey) {
    throw new PluginError("setup", "Configure your OMDb API Key in Plugin Settings first.");
  }
  const query = String((params && params.query) || "").trim();
  if (!query) {
    return { items: [] };
  }
  const q = { apikey: apiKey, s: query };
  if (params && params.year) {
    q.y = String(params.year);
  }
  if (params && params.mediaKind) {
    const k = String(params.mediaKind).toLowerCase();
    if (k === "movie") q.type = "movie";
    else if (k === "series" || k === "tv") q.type = "series";
  }
  const resp = await host.http.get("https://www.omdbapi.com/", { query: q });
  if (resp.status === 401 || resp.status === 403) {
    throw new PluginError("signIn", "OMDb rejected the configured API key.");
  }
  if (resp.status === 429) {
    throw new PluginError("rateLimited", "OMDb rate limit reached.");
  }
  const data = await resp.json();
  if (!data || data.Response === "False" || !Array.isArray(data.Search)) {
    return { items: [] };
  }
  const items = data.Search.slice(0, 15).map((entry) => {
    const yearMatch = String(entry.Year || "").match(/\d{4}/);
    const poster = entry.Poster && entry.Poster !== "N/A" ? String(entry.Poster) : null;
    return {
      providerId: String(entry.imdbID || ""),
      title: String(entry.Title || ""),
      year: yearMatch ? Number(yearMatch[0]) : null,
      mediaKind: entry.Type === "series" ? "series" : "movie",
      posterUrl: poster,
      confidence: 0.72
    };
  }).filter((item) => item.providerId && item.title);
  return { items };
}
"#;

const CUSTOM_SUBTITLE_MANIFEST_JSON: &str = r#"{
  "id": "org.firaplayer.utility.custom-subtitle",
  "name": "Assrt / Custom Subtitle Provider",
  "version": "1.0.0",
  "apiVersion": "1.4",
  "minAppVersion": "0.4.2",
  "runtime": "js",
  "entry": "index.js",
  "kinds": ["subtitle"],
  "author": "Fira Player",
  "homepage": "https://assrt.net/api/doc",
  "permissions": {
    "network": ["api.assrt.net"],
    "storageKb": 256
  },
  "settings": [
    {
      "key": "apiToken",
      "type": "password",
      "label": "Assrt API Token",
      "help": "Personal Assrt API token (stored encrypted in OS keychain)."
    },
    {
      "key": "defaultLang",
      "type": "select",
      "label": "Preferred Language",
      "default": "zh-Hans",
      "options": ["zh-Hans", "zh-Hant", "en", "ja"]
    }
  ]
}"#;

const CUSTOM_SUBTITLE_JS: &str = r#"export async function subtitle(params) {
  const token = String(host.setting("apiToken") || "").trim();
  if (!token) {
    throw new PluginError("setup", "Configure your Assrt API token in Plugin Settings first.");
  }
  const action = String((params && params.action) || "search").toLowerCase();
  if (action === "download") {
    const id = String((params && params.id) || "").trim();
    if (!id) {
      throw new PluginError("setup", "Missing subtitle id for download.");
    }
    const detailResp = await host.http.get("https://api.assrt.net/v1/sub/detail", {
      query: { token, id }
    });
    const detail = await detailResp.json();
    const subs = detail && detail.sub && Array.isArray(detail.sub.subs) ? detail.sub.subs : [];
    const first = subs[0];
    if (!first || !first.url) {
      throw new PluginError("unavailable", "No downloadable subtitle file found.");
    }
    return {
      downloadUrl: String(first.url),
      fileName: String(first.filename || (id + ".srt")),
      format: String(first.subtype || "srt").toLowerCase()
    };
  }
  const query = String((params && (params.query || params.title || params.fileName)) || "").trim();
  if (!query) {
    return { items: [] };
  }
  const resp = await host.http.get("https://api.assrt.net/v1/sub/search", {
    query: { token, q: query, cnt: "10" }
  });
  if (resp.status === 401 || resp.status === 403) {
    throw new PluginError("signIn", "Subtitle provider rejected your API token.");
  }
  if (resp.status === 429) {
    throw new PluginError("rateLimited", "Subtitle provider rate limit reached.");
  }
  const data = await resp.json();
  const list = data && data.sub && Array.isArray(data.sub.subs) ? data.sub.subs : [];
  const defaultLang = String(host.setting("defaultLang") || "zh-Hans");
  const items = list.map((s) => ({
    id: String(s.id || ""),
    title: String(s.native_name || s.videoname || ""),
    language: String((s.lang && s.lang.desc) || defaultLang),
    format: String(s.subtype || "srt").toLowerCase(),
    rating: typeof s.vote_score === "number" ? s.vote_score : null
  })).filter((it) => it.id && it.title);
  return { items };
}
"#;

const CUSTOM_DANMAKU_MANIFEST_JSON: &str = r#"{
  "id": "org.firaplayer.utility.custom-danmaku",
  "name": "Custom Danmaku Provider",
  "version": "1.0.0",
  "apiVersion": "1.4",
  "minAppVersion": "0.4.2",
  "runtime": "js",
  "entry": "index.js",
  "kinds": ["danmaku"],
  "author": "Fira Player",
  "homepage": "https://api.dandanplay.net/swagger/index.html",
  "permissions": {
    "network": ["api.dandanplay.net"],
    "storageKb": 256
  },
  "settings": [
    {
      "key": "appId",
      "type": "string",
      "label": "Dandanplay App ID",
      "help": "Optional open-platform App ID for extended danmaku queries."
    },
    {
      "key": "appSecret",
      "type": "password",
      "label": "Dandanplay App Secret",
      "help": "Stored encrypted in OS keychain."
    },
    {
      "key": "withRelated",
      "type": "boolean",
      "label": "Include Related Sources",
      "default": true
    }
  ]
}"#;

const CUSTOM_DANMAKU_JS: &str = r#"export async function danmaku(params) {
  const title = String((params && (params.title || params.fileName)) || "").trim();
  const episodeId = params && params.episodeId ? String(params.episodeId).trim() : "";
  const withRelated = host.setting("withRelated") !== false;
  if (!title && !episodeId) {
    return { comments: [], source: "custom-danmaku" };
  }
  let targetEpisodeId = episodeId;
  if (!targetEpisodeId) {
    const q = { anime: title };
    if (params && params.episodeNo) {
      q.episode = String(params.episodeNo);
    }
    const searchResp = await host.http.get("https://api.dandanplay.net/api/v2/search/episodes", { query: q });
    if (searchResp.status === 429) {
      throw new PluginError("rateLimited", "Danmaku API rate limited.");
    }
    if (searchResp.status >= 400) {
      return { comments: [], source: "custom-danmaku" };
    }
    const searchJson = await searchResp.json();
    const animes = Array.isArray(searchJson && searchJson.animes) ? searchJson.animes : [];
    for (const a of animes) {
      if (Array.isArray(a.episodes) && a.episodes.length > 0 && a.episodes[0].episodeId) {
        targetEpisodeId = String(a.episodes[0].episodeId);
        break;
      }
    }
  }
  if (!targetEpisodeId) {
    return { comments: [], source: "custom-danmaku" };
  }
  const cResp = await host.http.get(
    "https://api.dandanplay.net/api/v2/comment/" + encodeURIComponent(targetEpisodeId),
    { query: { withRelated: withRelated ? "true" : "false" } }
  );
  if (cResp.status >= 400) {
    return { comments: [], source: "custom-danmaku" };
  }
  const cJson = await cResp.json();
  const raw = Array.isArray(cJson && cJson.comments) ? cJson.comments : [];
  const comments = [];
  for (const row of raw.slice(0, 3000)) {
    const p = String(row.p || "").split(",");
    const timeSec = Number(p[0] || 0);
    const mode = Number(p[1] || 1);
    const color = Number(p[2] || 16777215);
    const text = String(row.m || "").trim();
    if (text && Number.isFinite(timeSec) && timeSec >= 0) {
      comments.push({ timeSec, mode, color, text });
    }
  }
  return { comments, matchedEpisodeId: Number(targetEpisodeId) || null, source: "custom-danmaku" };
}
"#;

const YTDLP_COMPANION_MANIFEST_JSON: &str = r#"{
  "id": "org.firaplayer.utility.ytdlp-companion",
  "name": "Desktop yt-dlp Stream Companion",
  "version": "1.0.0",
  "apiVersion": "1.4",
  "minAppVersion": "0.4.2",
  "runtime": "js",
  "entry": "index.js",
  "kinds": ["source", "video"],
  "author": "Fira Player",
  "homepage": "https://github.com/yt-dlp/yt-dlp",
  "permissions": {
    "network": [],
    "process": ["yt-dlp"],
    "storageKb": 128
  },
  "settings": [
    {
      "key": "preferredFormat",
      "type": "select",
      "label": "Preferred Format Selector",
      "default": "best[ext=mp4]/best",
      "options": ["best[ext=mp4]/best", "bestvideo+bestaudio/best", "best[height<=1080]/best"]
    }
  ]
}"#;

const YTDLP_COMPANION_JS: &str = r#"async function resolveUrl(params) {
  if (host.app.platform === "android" || host.app.platform === "ios") {
    throw new PluginError("unsupported", "yt-dlp companion is available on Desktop only.");
  }
  const rawUrl = String((params && (params.url || params.id)) || "").trim();
  if (!rawUrl || (!rawUrl.startsWith("https://") && !rawUrl.startsWith("http://"))) {
    throw new PluginError("setup", "Provide a valid http(s) URL to resolve.");
  }
  const fmt = String(host.setting("preferredFormat") || "best[ext=mp4]/best");
  const proc = await host.spawn("yt-dlp", [
    "--no-playlist",
    "--no-warnings",
    "--dump-single-json",
    "-f",
    fmt,
    "--",
    rawUrl
  ]);
  if (proc.code !== 0) {
    throw new PluginError("unavailable", String(proc.stderr || "yt-dlp failed to resolve URL").trim());
  }
  const info = JSON.parse(proc.stdout || "{}");
  let streamUrl = info.url || "";
  let headers = info.http_headers || {};
  if (!streamUrl && Array.isArray(info.requested_formats) && info.requested_formats.length > 0) {
    streamUrl = info.requested_formats[0].url || "";
    headers = info.requested_formats[0].http_headers || headers;
  }
  if (!streamUrl) {
    throw new PluginError("unavailable", "yt-dlp did not return a playable stream URL.");
  }
  return {
    url: String(streamUrl),
    title: String(info.title || rawUrl),
    mimeType: info.ext === "webm" ? "video/webm" : "video/mp4",
    headers
  };
}

export async function stream(params) {
  return resolveUrl(params);
}

export async function video(params) {
  return resolveUrl(params);
}
"#;

fn all_builtin_bundles() -> Vec<BuiltinPluginBundle> {
    vec![
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.utility.omdb-metadata".to_string(),
                name: "OMDb Metadata Provider".to_string(),
                version: "1.0.0".to_string(),
                description: "Search IMDb/OMDb movie & TV metadata using your own OMDb API key."
                    .to_string(),
                runtime: "js".to_string(),
                kinds: vec!["metadata".to_string()],
                capabilities: vec!["metadata".to_string()],
                domains: vec!["www.omdbapi.com".to_string()],
                processes: Vec::new(),
                desktop_only: false,
                app_store_safe: true,
                has_settings: true,
                author: "Fira Player".to_string(),
                homepage: Some("https://www.omdbapi.com/".to_string()),
            },
            manifest_json: OMDB_METADATA_MANIFEST_JSON.to_string(),
            entry_filename: Some("index.js".to_string()),
            entry_source: Some(OMDB_METADATA_JS.to_string()),
        },
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.utility.custom-subtitle".to_string(),
                name: "Assrt / Custom Subtitle Provider".to_string(),
                version: "1.0.0".to_string(),
                description:
                    "Adds Assrt online subtitle search & download via your own API token."
                        .to_string(),
                runtime: "js".to_string(),
                kinds: vec!["subtitle".to_string()],
                capabilities: vec!["subtitle".to_string()],
                domains: vec!["api.assrt.net".to_string()],
                processes: Vec::new(),
                desktop_only: false,
                app_store_safe: true,
                has_settings: true,
                author: "Fira Player".to_string(),
                homepage: Some("https://assrt.net/api/doc".to_string()),
            },
            manifest_json: CUSTOM_SUBTITLE_MANIFEST_JSON.to_string(),
            entry_filename: Some("index.js".to_string()),
            entry_source: Some(CUSTOM_SUBTITLE_JS.to_string()),
        },
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.utility.custom-danmaku".to_string(),
                name: "Custom Danmaku Provider".to_string(),
                version: "1.0.0".to_string(),
                description:
                    "Extensible JS danmaku provider plugin compatible with Dandanplay comments."
                        .to_string(),
                runtime: "js".to_string(),
                kinds: vec!["danmaku".to_string()],
                capabilities: vec!["danmaku".to_string()],
                domains: vec!["api.dandanplay.net".to_string()],
                processes: Vec::new(),
                desktop_only: false,
                app_store_safe: true,
                has_settings: true,
                author: "Fira Player".to_string(),
                homepage: Some("https://api.dandanplay.net/swagger/index.html".to_string()),
            },
            manifest_json: CUSTOM_DANMAKU_MANIFEST_JSON.to_string(),
            entry_filename: Some("index.js".to_string()),
            entry_source: Some(CUSTOM_DANMAKU_JS.to_string()),
        },
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.example.internet-archive".to_string(),
                name: "Internet Archive Public Domain Films".to_string(),
                version: "1.0.0".to_string(),
                description:
                    "Browse & stream public-domain classic films directly from archive.org."
                        .to_string(),
                runtime: "rule".to_string(),
                kinds: vec!["source".to_string(), "rule".to_string()],
                capabilities: vec![
                    "search".to_string(),
                    "browse".to_string(),
                    "stream".to_string(),
                    "video".to_string(),
                ],
                domains: vec!["archive.org".to_string()],
                processes: Vec::new(),
                desktop_only: false,
                app_store_safe: false,
                has_settings: false,
                author: "Fira Player".to_string(),
                homepage: Some("https://archive.org/details/feature_films".to_string()),
            },
            manifest_json: internet_archive_public_domain_rule_json().to_string(),
            entry_filename: None,
            entry_source: None,
        },
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.example.wikimedia-commons".to_string(),
                name: "Wikimedia Commons Open Films".to_string(),
                version: "1.0.0".to_string(),
                description:
                    "Search & play Creative Commons and public-domain videos on Wikimedia Commons."
                        .to_string(),
                runtime: "rule".to_string(),
                kinds: vec!["source".to_string(), "rule".to_string()],
                capabilities: vec![
                    "search".to_string(),
                    "browse".to_string(),
                    "stream".to_string(),
                    "video".to_string(),
                ],
                domains: vec![
                    "commons.wikimedia.org".to_string(),
                    "upload.wikimedia.org".to_string(),
                ],
                processes: Vec::new(),
                desktop_only: false,
                app_store_safe: false,
                has_settings: false,
                author: "Fira Player".to_string(),
                homepage: Some("https://commons.wikimedia.org/wiki/Category:Video".to_string()),
            },
            manifest_json: wikimedia_commons_open_films_rule_json().to_string(),
            entry_filename: None,
            entry_source: None,
        },
        BuiltinPluginBundle {
            entry: BuiltinPluginGalleryEntry {
                id: "org.firaplayer.utility.ytdlp-companion".to_string(),
                name: "Desktop yt-dlp Stream Companion".to_string(),
                version: "1.0.0".to_string(),
                description:
                    "Resolves user-pasted web URLs via user-installed yt-dlp (Desktop only, requires explicit process grant)."
                        .to_string(),
                runtime: "js".to_string(),
                kinds: vec!["source".to_string(), "video".to_string()],
                capabilities: vec!["stream".to_string(), "video".to_string()],
                domains: Vec::new(),
                processes: vec!["yt-dlp".to_string()],
                desktop_only: true,
                app_store_safe: false,
                has_settings: true,
                author: "Fira Player".to_string(),
                homepage: Some("https://github.com/yt-dlp/yt-dlp".to_string()),
            },
            manifest_json: YTDLP_COMPANION_MANIFEST_JSON.to_string(),
            entry_filename: Some("index.js".to_string()),
            entry_source: Some(YTDLP_COMPANION_JS.to_string()),
        },
    ]
}

/// Lists curated first-party opt-in plugins filtered strictly by [`DistributionChannel`].
///
/// Under [`DistributionChannel::AppStore`], all `source`, `rule`, `nsfw`, and external-process
/// companions are excluded.
pub fn list_builtin_plugin_gallery(channel: DistributionChannel) -> Vec<BuiltinPluginGalleryEntry> {
    all_builtin_bundles()
        .into_iter()
        .filter(|bundle| {
            let Ok(manifest) = PluginManifest::parse(&bundle.manifest_json) else {
                return false;
            };
            let process_allowed = match channel {
                DistributionChannel::OpenSource => true,
                DistributionChannel::AppStore => manifest.permissions.process.is_empty(),
            };
            is_manifest_allowed_in_channel(&manifest, channel) && process_allowed
        })
        .map(|bundle| bundle.entry)
        .collect()
}

/// Looks up an installable first-party gallery bundle by reverse-domain plugin ID.
pub fn builtin_plugin_bundle(plugin_id: &str) -> Option<BuiltinPluginBundle> {
    let target = plugin_id.trim();
    all_builtin_bundles()
        .into_iter()
        .find(|bundle| bundle.entry.id == target)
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
            bytes: None,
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
                        bytes: None,
                    })
                } else {
                    Ok(HttpResponse {
                        status: 200,
                        headers: BTreeMap::new(),
                        text:
                            r#"<div data-stream="https://untrusted.example.net/hijack.mp4"></div>"#
                                .into(),
                        bytes: None,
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

    #[tokio::test]
    async fn builtin_gallery_channel_filtering_and_omdb_js_execution() {
        let store = list_builtin_plugin_gallery(DistributionChannel::AppStore);
        let oss = list_builtin_plugin_gallery(DistributionChannel::OpenSource);
        assert_eq!(oss.len(), 6);
        assert_eq!(store.len(), 3);
        assert!(store.iter().all(|e| e.app_store_safe));
        assert!(store
            .iter()
            .all(|e| !e.kinds.contains(&"source".to_string())
                && !e.kinds.contains(&"rule".to_string())));

        // Verify every gallery bundle parses cleanly and OMDb JS plugin runs `Capability::Metadata`.
        let omdb = builtin_plugin_bundle("org.firaplayer.utility.omdb-metadata").unwrap();
        let manifest = PluginManifest::parse(&omdb.manifest_json).unwrap();
        let perms = Permissions::new(&manifest.permissions, &[]);
        let transport = Arc::new(MockTransport {
            handler: Box::new(|req| {
                assert!(req.url.starts_with("https://www.omdbapi.com/"));
                Ok(json_response(json!({
                    "Response": "True",
                    "Search": [{
                        "Title": "Interstellar",
                        "Year": "2014",
                        "imdbID": "tt0816692",
                        "Type": "movie",
                        "Poster": "https://img.omdbapi.com/tt0816692.jpg"
                    }]
                })))
            }),
        });
        let rt = crate::JsRuntime::load_with_transport(
            manifest,
            perms,
            omdb.entry_source.as_deref().unwrap(),
            transport,
        )
        .unwrap();
        assert_eq!(rt.capabilities(), &[Capability::Metadata]);
        rt.restore_settings(BTreeMap::from([("apiKey".to_string(), json!("demo-key"))]))
            .unwrap();
        let out = rt
            .call(
                Capability::Metadata,
                json!({ "query": "Interstellar", "year": 2014, "mediaKind": "movie" }),
            )
            .await
            .unwrap();
        assert_eq!(out["items"][0]["providerId"], "tt0816692");
        assert_eq!(out["items"][0]["title"], "Interstellar");
        assert_eq!(out["items"][0]["year"], 2014);
    }
}
