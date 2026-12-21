// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体服务器直连客户端：Jellyfin / Emby（JSON API）与 Plex（XML API + plex.tv PIN 授权）。
//!
//! 隐私约定：
//! - `AccessToken` / `X-Plex-Token` 只出现在 HTTP 请求头里，绝不拼进 URL 或写入日志；
//! - 扫描到的海报/剧照直接经认证头下载并转码进本地 `ArtworkCache`，播放时由
//!   `LoopbackStreamProxy` 在服务端注入认证头，`libmpv` 永远只访问 `127.0.0.1`。

use crate::{MAX_SIDECAR_ARTWORK_BYTES, REMOTE_OP_TIMEOUT};
use fira_enrich::{ArtworkCache, ArtworkKind};
use fira_library::ServerMediaEntry;
use fira_types::{
    ErrorCode, FiraError, MediaKind, MediaStreamInfo, MediaUid, Result, SourceConfig, SourceKind,
    StreamKind,
};
use quick_xml::events::Event;
use quick_xml::{Reader, XmlVersion};
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};
use std::time::Duration;

const APP_NAME: &str = "Fira Player";
const DEVICE_NAME: &str = "Fira";
const PLEX_PRODUCT: &str = "FiraPlayer";
const MAX_PAGE: usize = 500;
const MAX_PAGES: usize = 200;

/// Plex PIN 授权信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlexPin {
    /// PIN ID（轮询状态用）。
    pub id: i64,
    /// 4 位授权短码。
    pub code: String,
    /// 本次授权绑定的客户端标识。
    pub client_identifier: String,
    /// 浏览器授权页 URL。
    pub auth_url: String,
    /// 有效秒数。
    pub expires_in: i64,
}

/// Plex PIN 轮询结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlexPinStatus {
    /// 是否已授权。
    pub authorized: bool,
    /// 授权成功后下发的 token（仅在核心内部流转，不直接回传 UI）。
    pub auth_token: Option<String>,
    /// 剩余有效秒数。
    pub expires_in: i64,
}

/// 通过 plex.tv 发现的一台 Plex Media Server。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlexServerResource {
    /// 服务器名称。
    pub name: String,
    /// 客户端标识（机器 ID）。
    pub client_identifier: String,
    /// 是否自有。
    pub owned: bool,
    /// 连接地址（局域网优先）。
    pub connections: Vec<String>,
    /// 该服务器专属 token。
    pub access_token: Option<String>,
}

fn network_err(what: &str, err: impl std::fmt::Display) -> FiraError {
    FiraError::new(ErrorCode::Network, format!("{what}: {err}"))
}

fn status_err(what: &str, status: reqwest::StatusCode) -> FiraError {
    if status == reqwest::StatusCode::UNAUTHORIZED || status == reqwest::StatusCode::FORBIDDEN {
        FiraError::new(
            ErrorCode::Auth,
            format!("{what}: authentication failed ({status})"),
        )
    } else if status == reqwest::StatusCode::NOT_FOUND {
        FiraError::not_found(format!("{what}: not found"))
    } else {
        FiraError::new(
            ErrorCode::Network,
            format!("{what}: server returned {status}"),
        )
    }
}

fn http_client() -> Result<reqwest::Client> {
    reqwest::Client::builder()
        .user_agent(format!("{APP_NAME}/{}", env!("CARGO_PKG_VERSION")))
        .connect_timeout(Duration::from_secs(6))
        .timeout(Duration::from_secs(20))
        .redirect(reqwest::redirect::Policy::none())
        .pool_max_idle_per_host(4)
        .build()
        .map_err(|e| FiraError::internal(format!("build HTTP client: {e}")))
}

fn normalize_base_url(address: &str) -> Result<String> {
    let trimmed = address.trim().trim_end_matches('/');
    if !(trimmed.starts_with("http://") || trimmed.starts_with("https://")) {
        return Err(FiraError::invalid(
            "media server address must start with http:// or https://",
        ));
    }
    if fira_vfs::address_has_secret(trimmed) {
        return Err(FiraError::invalid(
            "media server address must not contain inline credentials",
        ));
    }
    Ok(trimmed.to_string())
}

fn encode_segment(segment: &str) -> String {
    const SET: &percent_encoding::AsciiSet = &percent_encoding::NON_ALPHANUMERIC
        .remove(b'-')
        .remove(b'_')
        .remove(b'.')
        .remove(b'~');
    percent_encoding::utf8_percent_encode(segment, SET).to_string()
}

// ---------------------------------------------------------------------------
// Jellyfin / Emby
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
struct JellyfinClient {
    kind: SourceKind,
    base_url: String,
    token: String,
    client: reqwest::Client,
}

impl JellyfinClient {
    fn new(kind: SourceKind, base_url: &str, token: String) -> Result<Self> {
        if !matches!(kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Err(FiraError::invalid("not a jellyfin/emby source"));
        }
        let base_url = normalize_base_url(base_url)?;
        if token.trim().is_empty() {
            return Err(FiraError::new(ErrorCode::Auth, "jellyfin token is empty"));
        }
        Ok(Self {
            kind,
            base_url,
            token,
            client: http_client()?,
        })
    }

    fn auth_header(&self) -> &'static str {
        let _ = self.kind;
        "X-Emby-Token"
    }

    async fn get_text(&self, path: &str, query: &[(&str, String)], what: &str) -> Result<String> {
        let mut url = reqwest::Url::parse(&format!("{}{}", self.base_url, path))
            .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
        if !query.is_empty() {
            let mut pairs = url.query_pairs_mut();
            for (k, v) in query {
                pairs.append_pair(k, v);
            }
        }
        let resp = self
            .client
            .get(url)
            .header(self.auth_header(), &self.token)
            .send()
            .await
            .map_err(|e| network_err(what, e))?;
        if !resp.status().is_success() {
            return Err(status_err(what, resp.status()));
        }
        resp.text().await.map_err(|e| network_err(what, e))
    }

    async fn ping(&self) -> Result<()> {
        let _ = self.get_text("/System/Info", &[], "jellyfin ping").await?;
        Ok(())
    }

    async fn list_entries(&self, cache: &ArtworkCache) -> Result<Vec<ServerMediaEntry>> {
        let mut items: Vec<JellyfinItem> = Vec::new();
        let mut start = 0usize;
        for _ in 0..MAX_PAGES {
            let query: Vec<(&str, String)> = vec![
                ("IncludeItemTypes", "Movie,Series,Episode".to_string()),
                ("Recursive", "true".to_string()),
                ("StartIndex", start.to_string()),
                ("Limit", MAX_PAGE.to_string()),
                (
                    "Fields",
                    "Overview,ProviderIds,ImageTags,BackdropImageTags,RunTimeTicks,MediaSources,\
                     ProductionYear,CommunityRating,ParentIndexNumber,IndexNumber,SeriesName,\
                     OriginalTitle"
                        .to_string(),
                ),
                ("SortBy", "SortName".to_string()),
                ("SortOrder", "Ascending".to_string()),
                ("EnableImages", "true".to_string()),
            ];
            let body = self.get_text("/Items", &query, "jellyfin items").await?;
            let parsed: JellyfinItemsResponse = serde_json::from_str(&body).map_err(|e| {
                FiraError::internal(format!("jellyfin items response invalid: {e}"))
            })?;
            let got = parsed.items.len();
            let total = parsed.total_record_count.unwrap_or(0) as usize;
            start += got;
            items.extend(parsed.items);
            if got == 0 || (total > 0 && start >= total) {
                break;
            }
        }

        let mut uid_map: HashMap<String, (String, Option<i64>)> = HashMap::new();
        for item in &items {
            if item.item_type.eq_ignore_ascii_case("Series") {
                let uid = jellyfin_uid(item, &item.name, item.production_year, None, None, true);
                let tmdb = jellyfin_tmdb(item);
                uid_map.insert(item.id.clone(), (uid, tmdb));
            }
        }

        let mut entries = Vec::with_capacity(items.len());
        for item in &items {
            let kind = match item.item_type.as_str() {
                t if t.eq_ignore_ascii_case("Movie") => MediaKind::Movie,
                t if t.eq_ignore_ascii_case("Series") => MediaKind::Series,
                t if t.eq_ignore_ascii_case("Episode") => MediaKind::Episode,
                _ => continue,
            };
            let mut entry = ServerMediaEntry {
                uid: String::new(),
                kind,
                parent_uid: None,
                parent_title: None,
                parent_year: None,
                season_no: None,
                episode_no: None,
                title: item.name.clone(),
                original_title: item.original_title.clone(),
                year: item.production_year,
                overview: item.overview.clone(),
                rating: item.community_rating,
                duration_ms: item.run_time_ticks.unwrap_or(0) / 10_000,
                poster_path: None,
                backdrop_path: None,
                resolution_badge: None,
                hdr_badge: None,
                video_codec: None,
                external_id: item.id.clone(),
                container: String::new(),
                size_bytes: 0,
                streams: Vec::new(),
            };

            match kind {
                MediaKind::Movie => {
                    entry.uid =
                        jellyfin_uid(item, &item.name, item.production_year, None, None, false);
                }
                MediaKind::Series => {
                    entry.uid = uid_map
                        .get(&item.id)
                        .map(|(uid, _)| uid.clone())
                        .unwrap_or_else(|| {
                            jellyfin_uid(item, &item.name, item.production_year, None, None, true)
                        });
                }
                MediaKind::Episode => {
                    let season = item.parent_index_number;
                    let episode = item.index_number;
                    let series_name = item
                        .series_name
                        .clone()
                        .unwrap_or_else(|| item.name.clone());
                    entry.season_no = season;
                    entry.episode_no = episode;
                    entry.title = item.name.clone();
                    entry.parent_title = Some(series_name.clone());
                    let (parent_uid, series_tmdb) = item
                        .series_id
                        .as_deref()
                        .and_then(|sid| uid_map.get(sid))
                        .cloned()
                        .unwrap_or_else(|| {
                            (
                                MediaUid::from_metadata("tv", &series_name, None, None, None).0,
                                None,
                            )
                        });
                    entry.parent_uid = Some(parent_uid);
                    entry.uid = match (series_tmdb, season, episode) {
                        (Some(tid), Some(s), Some(e)) => MediaUid::from_tmdb_episode(tid, s, e).0,
                        _ => {
                            MediaUid::from_metadata(
                                "episode",
                                &format!("{series_name} {}", item.name),
                                item.production_year,
                                season,
                                episode,
                            )
                            .0
                        }
                    };
                }
                _ => continue,
            }

            if let Some(src) = item.media_sources.first() {
                entry.container = src
                    .container
                    .clone()
                    .unwrap_or_default()
                    .to_ascii_lowercase();
                entry.size_bytes = src.size.unwrap_or(0);
                for (idx, s) in src.media_streams.iter().enumerate() {
                    let kind = match s.stream_type.as_str() {
                        "Video" => StreamKind::Video,
                        "Audio" => StreamKind::Audio,
                        "Subtitle" => StreamKind::Subtitle,
                        _ => continue,
                    };
                    if kind == StreamKind::Video && entry.video_codec.is_none() {
                        entry.video_codec = s.codec.clone().map(|c| c.to_ascii_uppercase());
                        entry.resolution_badge =
                            resolution_badge(s.width, s.height).map(str::to_string);
                        entry.hdr_badge = s
                            .video_range_type
                            .as_deref()
                            .or(s.video_range.as_deref())
                            .and_then(hdr_badge_from_range)
                            .map(str::to_string);
                    }
                    let external = kind == StreamKind::Subtitle && s.is_external;
                    entry.streams.push(MediaStreamInfo {
                        index: s.index.unwrap_or(idx as i32),
                        kind,
                        codec: s
                            .codec
                            .clone()
                            .unwrap_or_else(|| "unknown".to_string())
                            .to_ascii_lowercase(),
                        language: s.language.clone(),
                        title: s.display_title.clone().or_else(|| s.title.clone()),
                        width: s.width,
                        height: s.height,
                        channels: s.channels,
                        is_default: s.is_default,
                        is_forced: s.is_forced,
                        is_external: external,
                        external_path: if external {
                            s.delivery_url.clone()
                        } else {
                            None
                        },
                    });
                }
            }

            // 封面与背景图下载进本地缓存（经认证头，URL 不带 token）。
            if let Some(tags) = &item.image_tags {
                if let Some(tag) = tags.get("Primary").or_else(|| tags.get("primary")) {
                    let url = format!(
                        "{}/Items/{}/Images/Primary?tag={}",
                        self.base_url,
                        encode_segment(&item.id),
                        encode_segment(tag)
                    );
                    entry.poster_path = cache_artwork(
                        cache,
                        ArtworkKind::Poster,
                        &self.client,
                        &url,
                        self.auth_header(),
                        &self.token,
                    )
                    .await;
                }
            }
            if let Some(tag) = item.backdrop_image_tags.first() {
                let url = format!(
                    "{}/Items/{}/Images/Backdrop?tag={}",
                    self.base_url,
                    encode_segment(&item.id),
                    encode_segment(tag)
                );
                entry.backdrop_path = cache_artwork(
                    cache,
                    ArtworkKind::Backdrop,
                    &self.client,
                    &url,
                    self.auth_header(),
                    &self.token,
                )
                .await;
            }
            entries.push(entry);
        }
        Ok(entries)
    }

    fn stream_url(&self, external_id: &str) -> Result<String> {
        let url = format!(
            "{}/Videos/{}/stream?static=true",
            self.base_url,
            encode_segment(external_id)
        );
        Ok(url)
    }
}

fn jellyfin_tmdb(item: &JellyfinItem) -> Option<i64> {
    item.provider_ids
        .as_ref()
        .and_then(|ids| ids.get("Tmdb").or_else(|| ids.get("tmdb")))
        .and_then(|v| v.trim().parse::<i64>().ok())
}

fn jellyfin_uid(
    item: &JellyfinItem,
    title: &str,
    year: Option<i32>,
    season: Option<u32>,
    episode: Option<u32>,
    is_series: bool,
) -> String {
    if let Some(tid) = jellyfin_tmdb(item) {
        return if is_series {
            MediaUid::from_tmdb("tv", tid).0
        } else if let (Some(s), Some(e)) = (season, episode) {
            MediaUid::from_tmdb_episode(tid, s, e).0
        } else {
            MediaUid::from_tmdb("movie", tid).0
        };
    }
    if let Some(imdb) = item
        .provider_ids
        .as_ref()
        .and_then(|ids| ids.get("Imdb").or_else(|| ids.get("imdb")))
        .filter(|v| !v.trim().is_empty())
    {
        return MediaUid::from_imdb(imdb).0;
    }
    MediaUid::from_metadata(
        if is_series { "tv" } else { "movie" },
        title,
        year,
        season,
        episode,
    )
    .0
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinItemsResponse {
    items: Vec<JellyfinItem>,
    total_record_count: Option<u32>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinItem {
    id: String,
    name: String,
    #[serde(rename = "Type")]
    item_type: String,
    production_year: Option<i32>,
    overview: Option<String>,
    community_rating: Option<f32>,
    run_time_ticks: Option<u64>,
    index_number: Option<u32>,
    parent_index_number: Option<u32>,
    series_id: Option<String>,
    series_name: Option<String>,
    original_title: Option<String>,
    provider_ids: Option<BTreeMap<String, String>>,
    image_tags: Option<BTreeMap<String, String>>,
    backdrop_image_tags: Vec<String>,
    media_sources: Vec<JellyfinMediaSource>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinMediaSource {
    container: Option<String>,
    size: Option<u64>,
    media_streams: Vec<JellyfinMediaStream>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinMediaStream {
    #[serde(rename = "Type")]
    stream_type: String,
    codec: Option<String>,
    language: Option<String>,
    display_title: Option<String>,
    title: Option<String>,
    width: Option<u32>,
    height: Option<u32>,
    channels: Option<u16>,
    index: Option<i32>,
    is_default: bool,
    is_forced: bool,
    is_external: bool,
    delivery_url: Option<String>,
    video_range: Option<String>,
    video_range_type: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinAuthResponse {
    access_token: String,
}

/// 使用 Jellyfin / Emby 用户名密码登录并返回 AccessToken（password 不落盘、不进日志）。
pub async fn jellyfin_login(
    kind: SourceKind,
    base_url: &str,
    username: &str,
    password: &str,
) -> Result<String> {
    let client = http_client()?;
    let base_url = normalize_base_url(base_url)?;
    let url = format!("{base_url}/Users/AuthenticateByName");
    let device_id = uuid::Uuid::new_v4().simple().to_string();
    let auth = format!(
        "MediaBrowser Client=\"{APP_NAME}\", Device=\"{DEVICE_NAME}\", DeviceId=\"{device_id}\", Version=\"{}\"",
        env!("CARGO_PKG_VERSION")
    );
    let body = serde_json::json!({ "Username": username, "Pw": password });
    let resp = client
        .post(&url)
        .header("Authorization", auth)
        .header("Accept", "application/json")
        .json(&body)
        .send()
        .await
        .map_err(|e| network_err("jellyfin login", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin login", resp.status()));
    }
    let parsed: JellyfinAuthResponse = resp
        .json()
        .await
        .map_err(|e| FiraError::internal(format!("jellyfin login response invalid: {e}")))?;
    if parsed.access_token.trim().is_empty() {
        return Err(FiraError::new(
            ErrorCode::Auth,
            "jellyfin login returned an empty token",
        ));
    }
    let _ = kind;
    Ok(parsed.access_token)
}

/// 校验 Jellyfin / Emby 服务器连通性与 token 有效性。
pub async fn jellyfin_ping(kind: SourceKind, base_url: &str, token: &str) -> Result<()> {
    JellyfinClient::new(kind, base_url, token.to_string())?
        .ping()
        .await
}

/// 扫描 Jellyfin / Emby 影视库并返回入库条目（含本地缓存的海报路径）。
pub async fn jellyfin_scan(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    cache: &ArtworkCache,
) -> Result<Vec<ServerMediaEntry>> {
    let client = JellyfinClient::new(kind, base_url, token.to_string())?;
    let scan = client.list_entries(cache);
    tokio::time::timeout(Duration::from_secs(120), scan)
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "jellyfin scan timed out"))?
}

/// 为 Jellyfin / Emby 条目构造上游播放地址与认证头。
pub fn jellyfin_stream_source(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    external_id: &str,
) -> Result<(String, Vec<(String, String)>)> {
    let client = JellyfinClient::new(kind, base_url, token.to_string())?;
    let url = client.stream_url(external_id)?;
    Ok((
        url,
        vec![(client.auth_header().to_string(), client.token.clone())],
    ))
}

/// 为 Jellyfin / Emby 外挂字幕构造上游地址与认证头（`external_path` 为 DeliveryUrl）。
pub fn jellyfin_subtitle_source(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    delivery_url: &str,
) -> Result<(String, Vec<(String, String)>)> {
    let client = JellyfinClient::new(kind, base_url, token.to_string())?;
    let url = if delivery_url.starts_with("http://") || delivery_url.starts_with("https://") {
        delivery_url.to_string()
    } else {
        reqwest::Url::parse(&client.base_url)
            .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?
            .join(delivery_url)
            .map_err(|e| FiraError::invalid(format!("invalid subtitle url: {e}")))?
            .to_string()
    };
    Ok((
        url,
        vec![(client.auth_header().to_string(), client.token.clone())],
    ))
}

// ---------------------------------------------------------------------------
// Plex
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
struct PlexClient {
    base_url: String,
    token: String,
    client: reqwest::Client,
    client_id: String,
}

impl PlexClient {
    fn new(base_url: &str, token: String) -> Result<Self> {
        let base_url = normalize_base_url(base_url)?;
        if token.trim().is_empty() {
            return Err(FiraError::new(ErrorCode::Auth, "plex token is empty"));
        }
        Ok(Self {
            base_url,
            token,
            client: http_client()?,
            client_id: uuid::Uuid::new_v4().simple().to_string(),
        })
    }

    fn apply_headers(&self, mut req: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        req = req
            .header("X-Plex-Token", &self.token)
            .header("Accept", "application/xml")
            .header("X-Plex-Product", PLEX_PRODUCT)
            .header("X-Plex-Version", env!("CARGO_PKG_VERSION"))
            .header("X-Plex-Client-Identifier", &self.client_id);
        req
    }

    async fn container(
        &self,
        path: &str,
        query: &[(&str, String)],
        what: &str,
    ) -> Result<XmlElement> {
        let mut url = reqwest::Url::parse(&format!("{}{}", self.base_url, path))
            .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
        if !query.is_empty() {
            let mut pairs = url.query_pairs_mut();
            for (k, v) in query {
                pairs.append_pair(k, v);
            }
        }
        let req = self.apply_headers(self.client.get(url));
        let resp = req.send().await.map_err(|e| network_err(what, e))?;
        if !resp.status().is_success() {
            return Err(status_err(what, resp.status()));
        }
        let body = resp.text().await.map_err(|e| network_err(what, e))?;
        let root = parse_xml(&body)?;
        if !root.local_name().eq_ignore_ascii_case("MediaContainer") {
            return Err(FiraError::internal(format!(
                "{what}: expected MediaContainer, got <{}>",
                root.local_name()
            )));
        }
        Ok(root)
    }

    async fn ping(&self) -> Result<()> {
        match self.container("/identity", &[], "plex ping").await {
            Ok(_) => Ok(()),
            Err(err) if err.code == ErrorCode::NotFound => {
                self.container("/", &[], "plex ping").await.map(|_| ())
            }
            Err(err) => Err(err),
        }
    }

    async fn list_entries(&self, cache: &ArtworkCache) -> Result<Vec<ServerMediaEntry>> {
        let sections = self
            .container("/library/sections", &[], "plex sections")
            .await?;
        let mut entries = Vec::new();
        for section in sections.children_named("Directory") {
            let Some(section_key) = section.attr("key") else {
                continue;
            };
            let section_type = section
                .attr("type")
                .unwrap_or_default()
                .to_ascii_lowercase();
            match section_type.as_str() {
                "movie" => {
                    let videos = self
                        .paged_children(section_key, "1", "Video", "plex movies")
                        .await?;
                    for video in videos {
                        if let Some(entry) = self
                            .video_element_to_entry(&video, MediaKind::Movie, cache)
                            .await
                        {
                            entries.push(entry);
                        }
                    }
                }
                "show" => {
                    let shows = self
                        .paged_children(section_key, "2", "Directory", "plex shows")
                        .await?;
                    let mut show_map: HashMap<String, (String, Option<i64>, String, Option<i32>)> =
                        HashMap::new();
                    for show in shows {
                        let Some(entry) = self
                            .video_element_to_entry(&show, MediaKind::Series, cache)
                            .await
                        else {
                            continue;
                        };
                        if let Some(rating_key) = element_rating_key(&show) {
                            show_map.insert(
                                rating_key,
                                (
                                    entry.uid.clone(),
                                    extract_tmdb_id(&show),
                                    entry.title.clone(),
                                    entry.year,
                                ),
                            );
                        }
                        entries.push(entry);
                    }
                    let episodes = self
                        .paged_children(section_key, "4", "Video", "plex episodes")
                        .await?;
                    for video in episodes {
                        let parent_key = video.attr("grandparentRatingKey").unwrap_or_default();
                        let parent = show_map.get(parent_key);
                        if let Some(entry) = self
                            .video_element_to_entry_with_parent(
                                &video,
                                MediaKind::Episode,
                                parent.map(|(uid, _, _, _)| uid.as_str()),
                                parent.and_then(|(_, tmdb, _, _)| *tmdb),
                                cache,
                            )
                            .await
                        {
                            entries.push(entry);
                        }
                    }
                }
                _ => {}
            }
        }
        Ok(entries)
    }

    async fn paged_children(
        &self,
        section_key: &str,
        media_type: &str,
        child_name: &str,
        what: &str,
    ) -> Result<Vec<XmlElement>> {
        let mut out = Vec::new();
        let path = format!("/library/sections/{}/all", encode_segment(section_key));
        for page in 0..MAX_PAGES {
            let start = page * MAX_PAGE;
            let query = vec![
                ("type", media_type.to_string()),
                ("X-Plex-Container-Start", start.to_string()),
                ("X-Plex-Container-Size", MAX_PAGE.to_string()),
            ];
            let root = self.container(&path, &query, what).await?;
            let mut count = 0usize;
            for child in root.children_named(child_name) {
                count += 1;
                out.push(child.clone());
            }
            let declared = root.attr_parse::<usize>("totalSize").unwrap_or(0);
            if count < MAX_PAGE || (declared > 0 && out.len() >= declared) {
                break;
            }
        }
        Ok(out)
    }

    async fn video_element_to_entry(
        &self,
        element: &XmlElement,
        kind: MediaKind,
        cache: &ArtworkCache,
    ) -> Option<ServerMediaEntry> {
        self.video_element_to_entry_with_parent(element, kind, None, None, cache)
            .await
    }

    async fn video_element_to_entry_with_parent(
        &self,
        element: &XmlElement,
        kind: MediaKind,
        parent_uid: Option<&str>,
        parent_tmdb: Option<i64>,
        cache: &ArtworkCache,
    ) -> Option<ServerMediaEntry> {
        let rating_key = element_rating_key(element)?;
        let title = element
            .attr("title")
            .or_else(|| element.child("title").map(|e| e.text.as_str()))
            .unwrap_or("Unknown")
            .to_string();
        let original_title = element.attr("originalTitle").map(str::to_string);
        let year = element.attr_parse::<i32>("year");
        let duration_ms = element.attr_parse::<u64>("duration").unwrap_or(0);
        let overview = element
            .attr("summary")
            .or_else(|| element.child("summary").map(|e| e.text.as_str()))
            .map(str::to_string);
        let rating = element.attr_parse::<f32>("rating");
        let season = element.attr_parse::<u32>("parentIndex");
        let episode = element.attr_parse::<u32>("index");

        let (uid, parent_title, parent_year) = match kind {
            MediaKind::Movie => (plex_uid(element, false, None, None), None, None),
            MediaKind::Series => (plex_uid(element, true, None, None), None, None),
            MediaKind::Episode => {
                let series_name = element
                    .attr("grandparentTitle")
                    .unwrap_or("Unknown Series")
                    .to_string();
                let uid = match (parent_tmdb, season, episode) {
                    (Some(tid), Some(s), Some(e)) => MediaUid::from_tmdb_episode(tid, s, e).0,
                    _ => {
                        MediaUid::from_metadata(
                            "episode",
                            &format!("{series_name} {title}"),
                            year,
                            season,
                            episode,
                        )
                        .0
                    }
                };
                (uid, Some(series_name), None)
            }
            _ => return None,
        };

        let mut entry = ServerMediaEntry {
            uid,
            kind,
            parent_uid: if kind == MediaKind::Episode {
                Some(parent_uid.map(str::to_string).unwrap_or_else(|| {
                    let series_name = element.attr("grandparentTitle").unwrap_or("Unknown Series");
                    MediaUid::from_metadata("tv", series_name, None, None, None).0
                }))
            } else {
                None
            },
            parent_title,
            parent_year,
            season_no: if kind == MediaKind::Episode {
                season
            } else {
                None
            },
            episode_no: if kind == MediaKind::Episode {
                episode
            } else {
                None
            },
            title,
            original_title,
            year,
            overview,
            rating,
            duration_ms,
            poster_path: None,
            backdrop_path: None,
            resolution_badge: None,
            hdr_badge: None,
            video_codec: None,
            external_id: rating_key.to_string(),
            container: String::new(),
            size_bytes: 0,
            streams: Vec::new(),
        };

        if let Some(media) = element.child("Media") {
            entry.container = media
                .attr("container")
                .unwrap_or_default()
                .to_ascii_lowercase();
            if let Some(part) = media.child("Part") {
                entry.size_bytes = part.attr_parse::<u64>("size").unwrap_or(0);
                for (idx, stream) in part.children_named("Stream").enumerate() {
                    let stream_type = stream.attr("streamType").unwrap_or_default();
                    let kind = match stream_type {
                        "1" => StreamKind::Video,
                        "2" => StreamKind::Audio,
                        "3" => StreamKind::Subtitle,
                        _ => continue,
                    };
                    let s_index = stream.attr_parse::<i32>("index").unwrap_or(idx as i32);
                    let codec = stream
                        .attr("codec")
                        .unwrap_or("unknown")
                        .to_ascii_lowercase();
                    let width = stream.attr_parse::<u32>("width");
                    let height = stream.attr_parse::<u32>("height");
                    if kind == StreamKind::Video && entry.video_codec.is_none() {
                        entry.video_codec = Some(codec.to_ascii_uppercase());
                        entry.resolution_badge =
                            resolution_badge(width, height).map(str::to_string);
                    }
                    entry.streams.push(MediaStreamInfo {
                        index: s_index,
                        kind,
                        codec,
                        language: stream
                            .attr("language")
                            .or_else(|| stream.attr("languageCode"))
                            .map(str::to_string),
                        title: stream
                            .attr("displayTitle")
                            .or_else(|| stream.attr("extendedDisplayTitle"))
                            .map(str::to_string),
                        width,
                        height,
                        channels: stream.attr_parse::<u16>("channels"),
                        is_default: stream.attr("default").is_some_and(|v| v == "1"),
                        is_forced: stream.attr("forced").is_some_and(|v| v == "1"),
                        is_external: false,
                        external_path: None,
                    });
                }
            }
        }

        let thumb_path = element
            .attr("thumb")
            .or_else(|| element.attr("parentThumb"))
            .or_else(|| element.attr("grandparentThumb"));
        if let Some(thumb) = thumb_path.filter(|t| !t.is_empty()) {
            let url = if thumb.starts_with("http://") || thumb.starts_with("https://") {
                thumb.to_string()
            } else {
                format!("{}{}", self.base_url, thumb)
            };
            entry.poster_path = cache_artwork(
                cache,
                ArtworkKind::Poster,
                &self.client,
                &url,
                "X-Plex-Token",
                &self.token,
            )
            .await;
        }
        let art_path = element
            .attr("art")
            .or_else(|| element.attr("grandparentArt"));
        if let Some(art) = art_path.filter(|a| !a.is_empty()) {
            let url = if art.starts_with("http://") || art.starts_with("https://") {
                art.to_string()
            } else {
                format!("{}{}", self.base_url, art)
            };
            entry.backdrop_path = cache_artwork(
                cache,
                ArtworkKind::Backdrop,
                &self.client,
                &url,
                "X-Plex-Token",
                &self.token,
            )
            .await;
        }

        Some(entry)
    }

    async fn part_info(&self, rating_key: &str) -> Result<(String, String, u64)> {
        let root = self
            .container(
                &format!("/library/metadata/{}", encode_segment(rating_key)),
                &[],
                "plex metadata",
            )
            .await?;
        let item = root
            .children
            .iter()
            .find(|c| {
                let n = c.local_name();
                n.eq_ignore_ascii_case("Video")
                    || n.eq_ignore_ascii_case("Movie")
                    || n.eq_ignore_ascii_case("Episode")
                    || n.eq_ignore_ascii_case("Track")
            })
            .or_else(|| root.child("Video"))
            .ok_or_else(|| FiraError::not_found("plex item not found in server metadata"))?;
        let media = item
            .child("Media")
            .ok_or_else(|| FiraError::not_found("plex item has no media"))?;
        let part = media
            .child("Part")
            .ok_or_else(|| FiraError::not_found("plex item has no playable part"))?;
        let key = part
            .attr("key")
            .filter(|k| !k.is_empty())
            .ok_or_else(|| FiraError::internal("plex part missing key"))?;
        let container = media
            .attr("container")
            .unwrap_or_default()
            .to_ascii_lowercase();
        let size = part.attr_parse::<u64>("size").unwrap_or(0);
        Ok((key.to_string(), container, size))
    }
}

fn element_rating_key(element: &XmlElement) -> Option<String> {
    if let Some(rk) = element.attr("ratingKey").filter(|v| !v.trim().is_empty()) {
        return Some(rk.trim().to_string());
    }
    let key = element.attr("key")?.trim();
    if let Some(rest) = key.strip_prefix("/library/metadata/") {
        let id = rest.split('/').next().unwrap_or("");
        if !id.is_empty() {
            return Some(id.to_string());
        }
    }
    if !key.is_empty() && key.chars().all(|c| c.is_ascii_digit()) {
        return Some(key.to_string());
    }
    None
}

fn extract_tmdb_id(element: &XmlElement) -> Option<i64> {
    fn parse_guid(guid: &str) -> Option<i64> {
        guid.trim()
            .strip_prefix("tmdb://")
            .and_then(|v| v.parse::<i64>().ok())
    }
    if let Some(id) = element.attr("guid").and_then(parse_guid).or_else(|| {
        element
            .children_named("Guid")
            .find_map(|g| g.attr("id").and_then(parse_guid))
    }) {
        return Some(id);
    }
    None
}

fn extract_imdb_id(element: &XmlElement) -> Option<String> {
    fn parse_guid(guid: &str) -> Option<String> {
        let v = guid.trim().strip_prefix("imdb://")?;
        if v.is_empty() {
            None
        } else {
            Some(v.to_string())
        }
    }
    element.attr("guid").and_then(parse_guid).or_else(|| {
        element
            .children_named("Guid")
            .find_map(|g| g.attr("id").and_then(parse_guid))
    })
}

fn plex_uid(
    element: &XmlElement,
    is_series: bool,
    season: Option<u32>,
    episode: Option<u32>,
) -> String {
    if let Some(tid) = extract_tmdb_id(element) {
        return if is_series {
            MediaUid::from_tmdb("tv", tid).0
        } else if let (Some(s), Some(e)) = (season, episode) {
            MediaUid::from_tmdb_episode(tid, s, e).0
        } else {
            MediaUid::from_tmdb("movie", tid).0
        };
    }
    if let Some(imdb) = extract_imdb_id(element) {
        return MediaUid::from_imdb(&imdb).0;
    }
    let title = element.attr("title").unwrap_or("Unknown");
    MediaUid::from_metadata(
        if is_series { "tv" } else { "movie" },
        title,
        element.attr_parse::<i32>("year"),
        season,
        episode,
    )
    .0
}

/// 校验 Plex 服务器连通性与 token 有效性。
pub async fn plex_ping(base_url: &str, token: &str) -> Result<()> {
    PlexClient::new(base_url, token.to_string())?.ping().await
}

/// 扫描 Plex 影视库并返回入库条目（含本地缓存的海报路径）。
pub async fn plex_scan(
    base_url: &str,
    token: &str,
    cache: &ArtworkCache,
) -> Result<Vec<ServerMediaEntry>> {
    let client = PlexClient::new(base_url, token.to_string())?;
    let scan = client.list_entries(cache);
    tokio::time::timeout(Duration::from_secs(120), scan)
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "plex scan timed out"))?
}

/// 解析 Plex 条目的直连播放地址（Part key）与认证头。
pub async fn plex_stream_source(
    base_url: &str,
    token: &str,
    rating_key: &str,
) -> Result<(String, Vec<(String, String)>, String, u64)> {
    let client = PlexClient::new(base_url, token.to_string())?;
    let (part_key, container, size) = client.part_info(rating_key).await?;
    let base = reqwest::Url::parse(&client.base_url)
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    let url = base
        .join(&part_key)
        .map_err(|e| FiraError::invalid(format!("invalid plex part url: {e}")))?
        .to_string();
    let headers = vec![
        ("X-Plex-Token".to_string(), client.token.clone()),
        ("X-Plex-Product".to_string(), PLEX_PRODUCT.to_string()),
        (
            "X-Plex-Client-Identifier".to_string(),
            client.client_id.clone(),
        ),
    ];
    Ok((url, headers, container, size))
}

fn plex_tv_headers(client_id: &str) -> [(&'static str, String); 4] {
    [
        ("Accept", "application/json".to_string()),
        ("X-Plex-Product", PLEX_PRODUCT.to_string()),
        ("X-Plex-Version", env!("CARGO_PKG_VERSION").to_string()),
        ("X-Plex-Client-Identifier", client_id.to_string()),
    ]
}

/// 向 plex.tv 申请新的 PIN 授权码。
pub async fn plex_create_pin() -> Result<PlexPin> {
    plex_create_pin_at("https://plex.tv").await
}

/// 在指定 plex.tv 主机上申请 PIN（便于本地测试）。
pub async fn plex_create_pin_at(host: &str) -> Result<PlexPin> {
    let client = http_client()?;
    let client_id = uuid::Uuid::new_v4().simple().to_string();
    let url = format!("{}/api/v2/pins?strong=true", host.trim_end_matches('/'));
    let mut req = client.post(&url);
    for (k, v) in plex_tv_headers(&client_id) {
        req = req.header(k, v);
    }
    let resp = req
        .timeout(REMOTE_OP_TIMEOUT)
        .send()
        .await
        .map_err(|e| network_err("plex create pin", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex create pin", resp.status()));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| network_err("plex create pin", e))?;
    let id = val
        .get("id")
        .and_then(|v| v.as_i64())
        .ok_or_else(|| FiraError::internal("plex pin response missing id"))?;
    let code = val
        .get("code")
        .and_then(|v| v.as_str())
        .ok_or_else(|| FiraError::internal("plex pin response missing code"))?
        .to_string();
    let expires_in = val
        .get("expiresIn")
        .and_then(|v| v.as_i64())
        .unwrap_or(1800);
    let auth_url = format!(
        "https://app.plex.tv/auth#?clientID={client_id}&code={code}&context%5Bdevice%5D%5Bproduct%5D={PLEX_PRODUCT}"
    );
    Ok(PlexPin {
        id,
        code,
        client_identifier: client_id,
        auth_url,
        expires_in,
    })
}

/// 轮询 PIN 授权状态。
pub async fn plex_poll_pin(pin_id: i64, client_identifier: &str) -> Result<PlexPinStatus> {
    plex_poll_pin_at("https://plex.tv", pin_id, client_identifier).await
}

/// 在指定 plex.tv 主机上轮询 PIN 状态。
pub async fn plex_poll_pin_at(
    host: &str,
    pin_id: i64,
    client_identifier: &str,
) -> Result<PlexPinStatus> {
    let client = http_client()?;
    let url = format!("{}/api/v2/pins/{pin_id}", host.trim_end_matches('/'));
    let mut req = client.get(&url);
    for (k, v) in plex_tv_headers(client_identifier) {
        req = req.header(k, v);
    }
    let resp = req
        .timeout(REMOTE_OP_TIMEOUT)
        .send()
        .await
        .map_err(|e| network_err("plex poll pin", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex poll pin", resp.status()));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| network_err("plex poll pin", e))?;
    let auth_token = val
        .get("authToken")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let expires_in = val.get("expiresIn").and_then(|v| v.as_i64()).unwrap_or(0);
    Ok(PlexPinStatus {
        authorized: auth_token.is_some(),
        auth_token,
        expires_in,
    })
}

/// 用已授权的 token 列出用户可用的 Plex Media Server。
pub async fn plex_discover_resources(
    auth_token: &str,
    client_identifier: &str,
) -> Result<Vec<PlexServerResource>> {
    plex_discover_resources_at("https://plex.tv", auth_token, client_identifier).await
}

/// 在指定 plex.tv 主机上发现 Plex 服务器（便于本地测试）。
pub async fn plex_discover_resources_at(
    host: &str,
    auth_token: &str,
    client_identifier: &str,
) -> Result<Vec<PlexServerResource>> {
    if auth_token.trim().is_empty() {
        return Err(FiraError::new(ErrorCode::Auth, "plex auth token is empty"));
    }
    let client = http_client()?;
    let url = format!(
        "{}/api/v2/resources?includeHttps=1&includeRelay=1",
        host.trim_end_matches('/')
    );
    let mut req = client.get(&url).header("X-Plex-Token", auth_token.trim());
    for (k, v) in plex_tv_headers(client_identifier) {
        req = req.header(k, v);
    }
    let resp = req
        .timeout(REMOTE_OP_TIMEOUT)
        .send()
        .await
        .map_err(|e| network_err("plex resources", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex resources", resp.status()));
    }
    let arr: Vec<serde_json::Value> = resp
        .json()
        .await
        .map_err(|e| network_err("plex resources", e))?;
    let mut out = Vec::new();
    for item in arr {
        let provides = item
            .get("provides")
            .and_then(|v| v.as_str())
            .unwrap_or_default();
        if !provides.split(',').any(|p| p.trim() == "server") {
            continue;
        }
        let name = item
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("Plex Server")
            .to_string();
        let resource_id = item
            .get("clientIdentifier")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string();
        let owned = item.get("owned").and_then(|v| v.as_bool()).unwrap_or(false);
        let access_token = item
            .get("accessToken")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let mut local_urls = Vec::new();
        let mut remote_urls = Vec::new();
        if let Some(conns) = item.get("connections").and_then(|v| v.as_array()) {
            for conn in conns {
                let Some(uri) = conn
                    .get("uri")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| s.starts_with("http://") || s.starts_with("https://"))
                else {
                    continue;
                };
                let is_local = conn.get("local").and_then(|v| v.as_bool()).unwrap_or(false);
                if is_local {
                    local_urls.push(uri.to_string());
                } else {
                    remote_urls.push(uri.to_string());
                }
            }
        }
        let mut connections = local_urls;
        connections.extend(remote_urls);
        if !connections.is_empty() {
            out.push(PlexServerResource {
                name,
                client_identifier: resource_id,
                owned,
                connections,
                access_token,
            });
        }
    }
    Ok(out)
}

/// 从源配置中提取基础地址与凭据（由调用方解析钥匙串）。
pub fn server_base_url(config: &SourceConfig) -> Result<String> {
    let addr = config
        .addresses
        .iter()
        .find(|a| !a.trim().is_empty())
        .ok_or_else(|| FiraError::invalid("media server address is empty"))?;
    normalize_base_url(addr)
}

// ---------------------------------------------------------------------------
// 公共辅助：尺寸 / 徽章 / 海报下载 / XML
// ---------------------------------------------------------------------------

fn resolution_badge(width: Option<u32>, height: Option<u32>) -> Option<&'static str> {
    let w = width.unwrap_or(0);
    let h = height.unwrap_or(0);
    if w >= 3600 || h >= 2000 {
        Some("4K")
    } else if w >= 2400 || h >= 1350 {
        Some("2K")
    } else if w >= 1800 || h >= 1000 {
        Some("1080p")
    } else if w >= 1200 || h >= 680 {
        Some("720p")
    } else if w > 0 || h > 0 {
        Some("SD")
    } else {
        None
    }
}

fn hdr_badge_from_range(raw: &str) -> Option<&'static str> {
    let upper = raw.to_ascii_uppercase();
    if upper.contains("DOVI") || upper.contains("DOLBY") {
        Some("DV")
    } else if upper.contains("HDR10+") || upper.contains("HDR10PLUS") {
        Some("HDR10+")
    } else if upper.contains("HDR") {
        Some("HDR10")
    } else if upper.contains("HLG") {
        Some("HLG")
    } else {
        None
    }
}

async fn cache_artwork(
    cache: &ArtworkCache,
    kind: ArtworkKind,
    client: &reqwest::Client,
    url: &str,
    header_name: &str,
    token: &str,
) -> Option<String> {
    let resp = client
        .get(url)
        .header(header_name, token)
        .timeout(REMOTE_OP_TIMEOUT)
        .send()
        .await
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    if resp
        .content_length()
        .is_some_and(|len| len > MAX_SIDECAR_ARTWORK_BYTES)
    {
        return None;
    }
    let bytes = resp.bytes().await.ok()?;
    if bytes.is_empty() || bytes.len() as u64 > MAX_SIDECAR_ARTWORK_BYTES {
        return None;
    }
    cache
        .store_bytes(kind, bytes.to_vec())
        .await
        .ok()
        .map(|p| p.to_string_lossy().to_string())
}

/// 极简 XML 树解析器（Plex 专用）。
#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct XmlElement {
    pub name: String,
    pub attributes: Vec<(String, String)>,
    pub text: String,
    pub children: Vec<XmlElement>,
}

impl XmlElement {
    pub(crate) fn attr(&self, name: &str) -> Option<&str> {
        self.attributes
            .iter()
            .find(|(key, _)| key.eq_ignore_ascii_case(name))
            .map(|(_, value)| value.as_str())
    }

    pub(crate) fn attr_parse<T: std::str::FromStr>(&self, name: &str) -> Option<T> {
        self.attr(name).and_then(|value| value.trim().parse().ok())
    }

    pub(crate) fn local_name(&self) -> &str {
        match self.name.split_once(':') {
            Some((_, local)) => local,
            None => &self.name,
        }
    }

    pub(crate) fn child(&self, name: &str) -> Option<&XmlElement> {
        self.children
            .iter()
            .find(|child| child.local_name().eq_ignore_ascii_case(name))
    }

    pub(crate) fn children_named<'a>(
        &'a self,
        name: &'a str,
    ) -> impl Iterator<Item = &'a XmlElement> {
        self.children
            .iter()
            .filter(move |child| child.local_name().eq_ignore_ascii_case(name))
    }
}

pub(crate) fn parse_xml(xml: &str) -> Result<XmlElement> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(true);
    let mut stack: Vec<XmlElement> = Vec::new();
    let mut root: Option<XmlElement> = None;
    loop {
        let event = reader
            .read_event()
            .map_err(|e| FiraError::invalid(format!("XML parse failed: {e}")))?;
        match event {
            Event::Start(start) => stack.push(xml_element_from_tag(&start)?),
            Event::Empty(empty) => {
                let element = xml_element_from_tag(&empty)?;
                xml_attach(&mut stack, &mut root, element);
            }
            Event::End(_) => {
                if let Some(element) = stack.pop() {
                    xml_attach(&mut stack, &mut root, element);
                }
            }
            Event::Text(text) => {
                let raw = text.into_inner();
                let decoded = quick_xml::escape::unescape(&raw)
                    .map(|cow| cow.into_owned())
                    .unwrap_or_else(|_| raw.into_owned());
                if let Some(top) = stack.last_mut() {
                    top.text.push_str(&decoded);
                }
            }
            Event::CData(cdata) => {
                if let Some(top) = stack.last_mut() {
                    top.text.push_str(&cdata.into_inner());
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    if stack.is_empty() {
        root.ok_or_else(|| FiraError::invalid("XML contains no root element"))
    } else {
        Err(FiraError::invalid("XML contains unclosed elements"))
    }
}

fn xml_element_from_tag(tag: &quick_xml::events::BytesStart<'_>) -> Result<XmlElement> {
    let mut element = XmlElement {
        name: tag.name().as_ref().to_string(),
        ..XmlElement::default()
    };
    for attribute in tag.attributes().with_checks(false) {
        let attribute =
            attribute.map_err(|e| FiraError::invalid(format!("XML attribute error: {e}")))?;
        let key = attribute.key.as_ref().to_string();
        let value = attribute
            .normalized_value(XmlVersion::Implicit1_0)
            .map_err(|e| FiraError::invalid(format!("XML attribute normalize error: {e}")))?
            .into_owned();
        element.attributes.push((key, value));
    }
    Ok(element)
}

fn xml_attach(stack: &mut [XmlElement], root: &mut Option<XmlElement>, element: XmlElement) {
    match stack.last_mut() {
        Some(parent) => parent.children.push(element),
        None => {
            if root.is_none() {
                *root = Some(element);
            }
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    #[test]
    fn parses_plex_xml_and_entities() {
        let xml = r#"<?xml version="1.0"?>
        <MediaContainer size="1" title="Movies &amp; Shows">
          <Video ratingKey="42" title="Dune" year="2021" guid="tmdb://438631">
            <Media container="mkv"><Part key="/library/parts/1/file.mkv" size="1234" /></Media>
          </Video>
        </MediaContainer>"#;
        let root = parse_xml(xml).unwrap();
        assert_eq!(root.local_name(), "MediaContainer");
        assert_eq!(root.attr("title"), Some("Movies & Shows"));
        let video = root.child("Video").unwrap();
        assert_eq!(extract_tmdb_id(video), Some(438631));
        assert_eq!(plex_uid(video, false, None, None), "tmdb:movie:438631");
        let part = video.child("Media").unwrap().child("Part").unwrap();
        assert_eq!(part.attr_parse::<u64>("size"), Some(1234));
        assert!(parse_xml("<a><b></a>").is_err());
    }

    #[test]
    fn parses_jellyfin_items_json() {
        let body = r#"{
          "Items": [{
            "Id": "abc", "Name": "Dune", "Type": "Movie",
            "ProductionYear": 2021, "RunTimeTicks": 15500000000,
            "ProviderIds": {"Tmdb": "438631", "Imdb": "tt1160419"},
            "ImageTags": {"Primary": "tag1"},
            "BackdropImageTags": ["bd1"],
            "MediaSources": [{
              "Container": "mkv", "Size": 4096,
              "MediaStreams": [
                {"Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 2160, "VideoRangeType": "HDR10"},
                {"Type": "Audio", "Codec": "aac", "Channels": 6, "Language": "jpn"},
                {"Type": "Subtitle", "Codec": "srt", "IsExternal": true, "DeliveryUrl": "/Videos/abc/1/Subtitles/0/Stream.srt"}
              ]
            }]
          }],
          "TotalRecordCount": 1
        }"#;
        let parsed: JellyfinItemsResponse = serde_json::from_str(body).unwrap();
        let item = &parsed.items[0];
        assert_eq!(item.item_type, "Movie");
        assert_eq!(jellyfin_tmdb(item), Some(438631));
        assert_eq!(item.run_time_ticks.unwrap() / 10_000, 1_550_000);
        let streams = &item.media_sources[0].media_streams;
        assert_eq!(streams.len(), 3);
        assert!(streams[2].is_external);
        assert_eq!(
            hdr_badge_from_range(streams[0].video_range_type.as_deref().unwrap()),
            Some("HDR10")
        );
        assert_eq!(resolution_badge(Some(3840), Some(2160)), Some("4K"));
    }

    #[tokio::test]
    async fn plex_pin_create_poll_and_discover_roundtrip() {
        use std::io::{Read, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let responses = [
            r#"{"id":991,"code":"WXYZ","expiresIn":1800}"#.to_string(),
            r#"{"id":991,"code":"WXYZ","authToken":"tok-abc","expiresIn":1700}"#.to_string(),
            r#"[{"name":"Home NAS","clientIdentifier":"srv-1","provides":"server","owned":true,"accessToken":"srv-tok","connections":[{"uri":"https://remote.example:32400","local":false},{"uri":"http://192.168.1.50:32400","local":true}]}]"#.to_string(),
        ];
        let server = std::thread::spawn(move || {
            for body in responses {
                let (mut stream, _) = listener.accept().unwrap();
                let mut buf = [0u8; 4096];
                let _ = stream.read(&mut buf).unwrap();
                write!(
                    stream,
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                )
                .unwrap();
            }
        });
        let host = format!("http://{addr}");
        let pin = plex_create_pin_at(&host).await.unwrap();
        assert_eq!(pin.id, 991);
        assert_eq!(pin.code, "WXYZ");
        assert!(pin.auth_url.contains("WXYZ"));
        let status = plex_poll_pin_at(&host, pin.id, &pin.client_identifier)
            .await
            .unwrap();
        assert!(status.authorized);
        assert_eq!(status.auth_token.as_deref(), Some("tok-abc"));
        let servers = plex_discover_resources_at(&host, "tok-abc", &pin.client_identifier)
            .await
            .unwrap();
        assert_eq!(servers.len(), 1);
        assert_eq!(servers[0].name, "Home NAS");
        assert_eq!(servers[0].connections[0], "http://192.168.1.50:32400");
        server.join().unwrap();
    }
}
