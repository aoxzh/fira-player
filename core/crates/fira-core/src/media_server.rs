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
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::sync::OnceLock;
use std::time::Duration;

const APP_NAME: &str = "Fira Player";
const DEVICE_NAME: &str = "Fira";
pub(crate) const PLEX_PRODUCT: &str = "FiraPlayer";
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

pub(crate) fn network_err(what: &str, err: impl std::fmt::Display) -> FiraError {
    FiraError::new(ErrorCode::Network, format!("{what}: {err}"))
}

pub(crate) fn status_err(what: &str, status: reqwest::StatusCode) -> FiraError {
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

/// 媒体服务器直连配置（支持 Jellyfin / Emby / Plex 与显式自签名 HTTPS 放行）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaServerConfig {
    /// 媒体服务器类型（`Jellyfin` / `Emby` / `Plex`）。
    pub kind: SourceKind,
    /// 服务器基础地址（`http(s)://host[:port]`）。
    pub base_url: String,
    /// 是否允许自签名/无效 HTTPS TLS 证书（默认 `false`，仅用户显式开启时生效）。
    #[serde(default)]
    pub allow_insecure_tls: bool,
}

impl MediaServerConfig {
    /// 以安全默认配置（严格校验 HTTPS TLS 证书）构造媒体服务器配置。
    pub fn new(kind: SourceKind, base_url: impl Into<String>) -> Self {
        Self {
            kind,
            base_url: base_url.into(),
            allow_insecure_tls: false,
        }
    }

    /// 从通用 [`SourceConfig`] 提取媒体服务器连接配置（含 `allow_insecure_tls` 标志）。
    pub fn from_source_config(config: &SourceConfig, base_url: impl Into<String>) -> Self {
        Self {
            kind: config.kind,
            base_url: base_url.into(),
            allow_insecure_tls: config.allow_insecure_tls(),
        }
    }
}

static POOLED_STRICT_CLIENT: OnceLock<reqwest::Client> = OnceLock::new();
static POOLED_INSECURE_CLIENT: OnceLock<reqwest::Client> = OnceLock::new();

fn build_media_server_client(allow_insecure_tls: bool) -> Result<reqwest::Client> {
    let mut builder = reqwest::Client::builder()
        .user_agent(format!("{APP_NAME}/{}", env!("CARGO_PKG_VERSION")))
        .connect_timeout(Duration::from_secs(6))
        .timeout(Duration::from_secs(20))
        .redirect(reqwest::redirect::Policy::none())
        .pool_max_idle_per_host(8)
        .pool_idle_timeout(Duration::from_secs(90))
        .tcp_nodelay(true)
        .tcp_keepalive(Duration::from_secs(30));
    if allow_insecure_tls {
        builder = builder.danger_accept_invalid_certs(true);
    }
    builder
        .build()
        .map_err(|e| FiraError::internal(format!("build HTTP client: {e}")))
}

pub(crate) fn http_client() -> Result<reqwest::Client> {
    http_client_with_tls(false)
}

pub(crate) fn http_client_with_tls(allow_insecure_tls: bool) -> Result<reqwest::Client> {
    let slot = if allow_insecure_tls {
        &POOLED_INSECURE_CLIENT
    } else {
        &POOLED_STRICT_CLIENT
    };
    if let Some(existing) = slot.get() {
        return Ok(existing.clone());
    }
    let built = build_media_server_client(allow_insecure_tls)?;
    Ok(slot.get_or_init(|| built).clone())
}

pub(crate) fn normalize_base_url(address: &str) -> Result<String> {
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

pub(crate) fn encode_segment(segment: &str) -> String {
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

#[derive(Clone)]
struct JellyfinClient {
    kind: SourceKind,
    base_url: String,
    token: String,
    client: reqwest::Client,
}

impl std::fmt::Debug for JellyfinClient {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("JellyfinClient")
            .field("kind", &self.kind)
            .field("base_url", &self.base_url)
            .field("token", &"[REDACTED]")
            .finish_non_exhaustive()
    }
}

impl JellyfinClient {
    fn new(kind: SourceKind, base_url: &str, token: String) -> Result<Self> {
        Self::new_with_tls(kind, base_url, token, false)
    }

    fn new_with_tls(
        kind: SourceKind,
        base_url: &str,
        token: String,
        allow_insecure_tls: bool,
    ) -> Result<Self> {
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
            client: http_client_with_tls(allow_insecure_tls)?,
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
                     OriginalTitle,UserData"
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
                played: item.user_data.as_ref().and_then(|u| u.played),
                playback_position_ms: item
                    .user_data
                    .as_ref()
                    .and_then(|u| u.playback_position_ticks)
                    .map(|t| t / 10_000),
                last_played_at_ms: item
                    .user_data
                    .as_ref()
                    .and_then(|u| u.last_played_date.as_deref())
                    .and_then(parse_iso8601_utc_ms),
                is_favorite: item.user_data.as_ref().and_then(|u| u.is_favorite),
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
    user_data: Option<JellyfinUserData>,
}

#[derive(Debug, Default, Clone, Deserialize)]
#[serde(rename_all = "PascalCase", default)]
struct JellyfinUserData {
    played: Option<bool>,
    playback_position_ticks: Option<u64>,
    is_favorite: Option<bool>,
    last_played_date: Option<String>,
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
    jellyfin_login_with_tls(kind, base_url, username, password, false).await
}

/// 使用 Jellyfin / Emby 用户名密码登录，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
pub async fn jellyfin_login_with_tls(
    kind: SourceKind,
    base_url: &str,
    username: &str,
    password: &str,
    allow_insecure_tls: bool,
) -> Result<String> {
    let client = http_client_with_tls(allow_insecure_tls)?;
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
    jellyfin_ping_with_tls(kind, base_url, token, false).await
}

/// 校验 Jellyfin / Emby 服务器连通性与 token 有效性，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn jellyfin_ping_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    allow_insecure_tls: bool,
) -> Result<()> {
    JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?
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
    jellyfin_scan_with_tls(kind, base_url, token, cache, false).await
}

/// 扫描 Jellyfin / Emby 影视库，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn jellyfin_scan_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    cache: &ArtworkCache,
    allow_insecure_tls: bool,
) -> Result<Vec<ServerMediaEntry>> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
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

/// 将本机观影进度双向回写至 Jellyfin / Emby 服务端（`POST /Sessions/Playing/Stopped`）。
///
/// 凭据仅通过 `X-Emby-Token` 请求头传递，超时 6 秒且不阻塞本机退出播放。
pub async fn jellyfin_report_progress(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    position_ms: u64,
    is_watched: bool,
) -> Result<()> {
    jellyfin_report_progress_with_tls(
        kind,
        base_url,
        token,
        item_id,
        position_ms,
        is_watched,
        false,
    )
    .await
}

/// 构造 Jellyfin / Emby 标准 `X-Emby-Authorization` 头，携带稳定 `DeviceId` 以便服务端关联转码与播放会话。
pub fn jellyfin_emby_authorization(device_id: &str, token: &str) -> String {
    let clean_device: String = device_id
        .trim()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'))
        .take(64)
        .collect();
    let effective_device = if clean_device.is_empty() {
        "fira-player-device"
    } else {
        clean_device.as_str()
    };
    let clean_token = token.replace('"', "");
    format!(
        r#"MediaBrowser Client="{APP_NAME}", Device="{DEVICE_NAME}", DeviceId="{effective_device}", Version="{}", Token="{clean_token}""#,
        env!("CARGO_PKG_VERSION")
    )
}

/// 解析 Jellyfin / Emby 当前 Token 对应的用户 ID（先查 `/Users/Me`，失败回退 `/Users` 首用户）。
async fn jellyfin_resolve_user_id(client: &JellyfinClient) -> Result<String> {
    #[derive(Deserialize)]
    #[serde(rename_all = "PascalCase")]
    struct JfUser {
        #[serde(default)]
        id: String,
    }
    if let Ok(body) = client.get_text("/Users/Me", &[], "jellyfin user me").await {
        if let Ok(u) = serde_json::from_str::<JfUser>(&body) {
            if !u.id.trim().is_empty() {
                return Ok(u.id);
            }
        }
    }
    let body = client.get_text("/Users", &[], "jellyfin users").await?;
    let users: Vec<JfUser> = serde_json::from_str(&body)
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("jellyfin users decode: {e}")))?;
    users
        .into_iter()
        .find(|u| !u.id.trim().is_empty())
        .map(|u| u.id)
        .ok_or_else(|| FiraError::new(ErrorCode::Auth, "no jellyfin user found for token"))
}

/// 通过标准 `/Users/{uid}/PlayedItems/{item_id}` (POST/DELETE) 同步 Jellyfin / Emby 的已看/未看状态。
pub async fn jellyfin_set_watched_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    watched: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let user_id = jellyfin_resolve_user_id(&client).await?;
    let url = format!(
        "{}/Users/{}/PlayedItems/{}",
        client.base_url,
        encode_segment(&user_id),
        encode_segment(item_id)
    );
    let req = if watched {
        client.client.post(&url)
    } else {
        client.client.delete(&url)
    };
    let resp = req
        .header(client.auth_header(), &client.token)
        .timeout(Duration::from_secs(8))
        .send()
        .await
        .map_err(|e| network_err("jellyfin set watched", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin set watched", resp.status()));
    }
    Ok(())
}

/// 通过标准 `/Users/{uid}/FavoriteItems/{item_id}` (POST/DELETE) 同步 Jellyfin / Emby 的收藏状态。
pub async fn jellyfin_set_favorite_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    favorite: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let user_id = jellyfin_resolve_user_id(&client).await?;
    let url = format!(
        "{}/Users/{}/FavoriteItems/{}",
        client.base_url,
        encode_segment(&user_id),
        encode_segment(item_id)
    );
    let req = if favorite {
        client.client.post(&url)
    } else {
        client.client.delete(&url)
    };
    let resp = req
        .header(client.auth_header(), &client.token)
        .timeout(Duration::from_secs(8))
        .send()
        .await
        .map_err(|e| network_err("jellyfin set favorite", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin set favorite", resp.status()));
    }
    Ok(())
}

/// 上报 Jellyfin / Emby 播放开始事件（`POST /Sessions/Playing`），关联 `PlaySessionId` 与 `MediaSourceId`。
#[allow(clippy::too_many_arguments)]
pub async fn jellyfin_report_playing_start_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    device_id: &str,
    item_id: &str,
    media_source_id: Option<&str>,
    play_session_id: Option<&str>,
    position_ms: u64,
    is_transcode: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let url = format!("{}/Sessions/Playing", client.base_url);
    let mut body = serde_json::json!({
        "ItemId": item_id,
        "PositionTicks": position_ms.saturating_mul(10_000),
        "PlayMethod": if is_transcode { "Transcode" } else { "DirectPlay" },
        "CanSeek": true,
        "IsPaused": false,
    });
    if let Some(obj) = body.as_object_mut() {
        if let Some(msid) = media_source_id.map(str::trim).filter(|s| !s.is_empty()) {
            obj.insert("MediaSourceId".to_string(), serde_json::json!(msid));
        }
        if let Some(psid) = play_session_id.map(str::trim).filter(|s| !s.is_empty()) {
            obj.insert("PlaySessionId".to_string(), serde_json::json!(psid));
        }
    }
    let resp = client
        .client
        .post(&url)
        .header(client.auth_header(), &client.token)
        .header(
            "X-Emby-Authorization",
            jellyfin_emby_authorization(device_id, &client.token),
        )
        .timeout(Duration::from_secs(6))
        .json(&body)
        .send()
        .await
        .map_err(|e| network_err("jellyfin report playing start", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin report playing start", resp.status()));
    }
    Ok(())
}

/// 停止 Jellyfin / Emby 服务端孤儿转码进程（`DELETE /Videos/ActiveEncodings`）并上报 `POST /Sessions/Playing/Stopped`。
#[allow(clippy::too_many_arguments)]
pub async fn jellyfin_stop_transcode_session_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    device_id: &str,
    item_id: Option<&str>,
    media_source_id: Option<&str>,
    play_session_id: Option<&str>,
    position_ms: Option<u64>,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let emby_auth = jellyfin_emby_authorization(device_id, &client.token);

    // 1. 若已知 item_id，先上报 Sessions/Playing/Stopped 带 PlaySessionId/MediaSourceId。
    if let Some(iid) = item_id.map(str::trim).filter(|s| !s.is_empty()) {
        let stop_url = format!("{}/Sessions/Playing/Stopped", client.base_url);
        let mut body = serde_json::json!({
            "ItemId": iid,
            "Failed": false,
        });
        if let Some(obj) = body.as_object_mut() {
            if let Some(pos) = position_ms {
                obj.insert(
                    "PositionTicks".to_string(),
                    serde_json::json!(pos.saturating_mul(10_000)),
                );
            }
            if let Some(msid) = media_source_id.map(str::trim).filter(|s| !s.is_empty()) {
                obj.insert("MediaSourceId".to_string(), serde_json::json!(msid));
            }
            if let Some(psid) = play_session_id.map(str::trim).filter(|s| !s.is_empty()) {
                obj.insert("PlaySessionId".to_string(), serde_json::json!(psid));
            }
        }
        let _ = client
            .client
            .post(&stop_url)
            .header(client.auth_header(), &client.token)
            .header("X-Emby-Authorization", &emby_auth)
            .timeout(Duration::from_secs(6))
            .json(&body)
            .send()
            .await;
    }

    // 2. 主动回收服务端 FFmpeg 转码任务（DELETE /Videos/ActiveEncodings）。
    let mut del_url = reqwest::Url::parse(&format!("{}/Videos/ActiveEncodings", client.base_url))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = del_url.query_pairs_mut();
        let clean_dev = device_id.trim();
        pairs.append_pair(
            "deviceId",
            if clean_dev.is_empty() {
                "fira-player-device"
            } else {
                clean_dev
            },
        );
        if let Some(psid) = play_session_id.map(str::trim).filter(|s| !s.is_empty()) {
            pairs.append_pair("playSessionId", psid);
        }
    }
    let resp = client
        .client
        .delete(del_url)
        .header(client.auth_header(), &client.token)
        .header("X-Emby-Authorization", &emby_auth)
        .timeout(Duration::from_secs(6))
        .send()
        .await
        .map_err(|e| network_err("jellyfin stop active encodings", e))?;
    if !resp.status().is_success() && resp.status() != reqwest::StatusCode::NOT_FOUND {
        return Err(status_err("jellyfin stop active encodings", resp.status()));
    }
    Ok(())
}

/// 将本机观影进度双向回写至 Jellyfin / Emby 服务端，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn jellyfin_report_progress_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    position_ms: u64,
    is_watched: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let ticks = position_ms.saturating_mul(10_000);
    let url = format!("{}/Sessions/Playing/Stopped", client.base_url);
    let body = serde_json::json!({
        "ItemId": item_id,
        "PositionTicks": ticks,
        "Failed": false,
        "IsPlayed": is_watched,
    });
    let resp = client
        .client
        .post(&url)
        .header(client.auth_header(), &client.token)
        .timeout(Duration::from_secs(6))
        .json(&body)
        .send()
        .await
        .map_err(|e| network_err("jellyfin report progress", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin report progress", resp.status()));
    }
    Ok(())
}

/// Jellyfin / Emby 协商后的播放传输方式。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StreamDeliveryMode {
    /// 原始封装直连播放（无转码）。
    DirectPlay,
    /// 服务端 HLS 实时转码流。
    HlsTranscode,
}

/// Jellyfin / Emby `PlaybackInfo` 播放流协商结果。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NegotiatedPlaybackStream {
    /// 最终上游播放地址（直连流或 HLS `master.m3u8`）。
    pub url: String,
    /// 需由本机回环代理注入的上游认证请求头（凭据不拼进 URL）。
    pub headers: Vec<(String, String)>,
    /// 协商选中的播放模式（直连 / HLS 转码）。
    pub mode: StreamDeliveryMode,
    /// 封装格式提示（如 `mkv`、`mp4`、`m3u8`）。
    pub container: String,
    /// 选中的 `MediaSourceId`。
    pub media_source_id: Option<String>,
    /// 服务端分配的 `PlaySessionId`。
    pub play_session_id: Option<String>,
    /// 估算码率（bps）。
    pub bitrate_bps: Option<u64>,
}

/// 从 Jellyfin / Emby 拉取条目的片头/片尾跳过区间（优先标准 `/MediaSegments/{id}`，
/// 不支持时自动回落 Intro Skipper 插件端点 `/Episode/{id}/IntroSkipperSegments` 与 `/IntroTimestamps`）。
pub async fn jellyfin_fetch_media_segments(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
) -> Result<Vec<fira_scanner::intro_detect::IntroSegment>> {
    jellyfin_fetch_media_segments_with_tls(kind, base_url, token, item_id, false).await
}

/// 从 Jellyfin / Emby 拉取条目的片头/片尾跳过区间，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn jellyfin_fetch_media_segments_with_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    allow_insecure_tls: bool,
) -> Result<Vec<fira_scanner::intro_detect::IntroSegment>> {
    use fira_scanner::intro_detect::{
        normalize_media_segments, MediaSegmentPayload, MediaSegmentsResponse, SOURCE_EMBY,
        SOURCE_JELLYFIN,
    };

    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let source_name = if kind == SourceKind::Emby {
        SOURCE_EMBY
    } else {
        SOURCE_JELLYFIN
    };
    let encoded_id = encode_segment(item_id);

    // 1. 标准 Jellyfin 10.10+ / Emby MediaSegments API
    let std_url = format!("{}/MediaSegments/{encoded_id}", client.base_url);
    let std_resp = client
        .client
        .get(&std_url)
        .header(client.auth_header(), &client.token)
        .timeout(Duration::from_secs(8))
        .send()
        .await
        .map_err(|e| network_err("jellyfin media segments", e))?;

    if std_resp.status().is_success() {
        let text = std_resp
            .text()
            .await
            .map_err(|e| network_err("jellyfin media segments body", e))?;
        let payloads = parse_media_segment_payloads(&text);
        return Ok(normalize_media_segments(&payloads, source_name));
    }

    if !matches!(std_resp.status().as_u16(), 404 | 405 | 501) {
        return Err(status_err("jellyfin media segments", std_resp.status()));
    }

    // 2. 回落 Intro Skipper 插件端点（兼容新版 map 格式与旧版 IntroTimestamps）
    for fallback_path in [
        format!("/Episode/{encoded_id}/IntroSkipperSegments"),
        format!("/Episode/{encoded_id}/IntroTimestamps"),
    ] {
        let url = format!("{}{fallback_path}", client.base_url);
        let Ok(resp) = client
            .client
            .get(&url)
            .header(client.auth_header(), &client.token)
            .timeout(Duration::from_secs(6))
            .send()
            .await
        else {
            continue;
        };
        if !resp.status().is_success() {
            continue;
        }
        let Ok(text) = resp.text().await else {
            continue;
        };
        let payloads = parse_intro_skipper_fallback(&text);
        let normalized = normalize_media_segments(&payloads, source_name);
        if !normalized.is_empty() {
            return Ok(normalized);
        }
    }

    let _ = std::marker::PhantomData::<(MediaSegmentsResponse, MediaSegmentPayload)>;
    Ok(Vec::new())
}

fn parse_media_segment_payloads(raw: &str) -> Vec<fira_scanner::intro_detect::MediaSegmentPayload> {
    use fira_scanner::intro_detect::{MediaSegmentPayload, MediaSegmentsResponse};
    if let Ok(wrapped) = serde_json::from_str::<MediaSegmentsResponse>(raw) {
        if !wrapped.items.is_empty() {
            return wrapped.items;
        }
    }
    serde_json::from_str::<Vec<MediaSegmentPayload>>(raw).unwrap_or_default()
}

fn parse_intro_skipper_fallback(raw: &str) -> Vec<fira_scanner::intro_detect::MediaSegmentPayload> {
    use fira_scanner::intro_detect::MediaSegmentPayload;
    let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    if let Some(obj) = val.as_object() {
        // 旧版 IntroTimestamps: {"IntroStart": 85.0, "IntroEnd": 175.0, "Valid": true}
        if obj.contains_key("IntroStart") || obj.contains_key("introStart") {
            let start = obj
                .get("IntroStart")
                .or_else(|| obj.get("introStart"))
                .and_then(|v| v.as_f64());
            let end = obj
                .get("IntroEnd")
                .or_else(|| obj.get("introEnd"))
                .and_then(|v| v.as_f64());
            if let (Some(s), Some(e)) = (start, end) {
                out.push(MediaSegmentPayload {
                    segment_type: "Intro".to_string(),
                    start_seconds: Some(s),
                    end_seconds: Some(e),
                    ..Default::default()
                });
            }
            return out;
        }

        // 新版 IntroSkipperSegments: {"Introduction": {"IntroStart": ...}, "Credits": {...}}
        for (key, seg) in obj {
            let Some(seg_obj) = seg.as_object() else {
                continue;
            };
            let kind = match key.to_ascii_lowercase().as_str() {
                "introduction" | "intro" => "Intro",
                "credits" | "outro" | "ending" => "Outro",
                "recap" => "Recap",
                "preview" => "Preview",
                _ => continue,
            };
            let start = seg_obj
                .get("IntroStart")
                .or_else(|| seg_obj.get("Start"))
                .or_else(|| seg_obj.get("start"))
                .and_then(|v| v.as_f64());
            let end = seg_obj
                .get("IntroEnd")
                .or_else(|| seg_obj.get("End"))
                .or_else(|| seg_obj.get("end"))
                .and_then(|v| v.as_f64());
            if let (Some(s), Some(e)) = (start, end) {
                out.push(MediaSegmentPayload {
                    segment_type: kind.to_string(),
                    start_seconds: Some(s),
                    end_seconds: Some(e),
                    ..Default::default()
                });
            }
        }
    }
    out
}

/// 调用 Jellyfin / Emby `POST /Items/{id}/PlaybackInfo` 按最大码率协商 DirectPlay 或 HLS 转码流。
pub async fn jellyfin_negotiate_playback_stream(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    max_bitrate_bps: Option<u64>,
) -> Result<NegotiatedPlaybackStream> {
    jellyfin_negotiate_playback_stream_with_options(
        kind,
        base_url,
        token,
        item_id,
        max_bitrate_bps,
        true,
    )
    .await
}

/// 调用 Jellyfin / Emby `POST /Items/{id}/PlaybackInfo`，支持显式控制是否允许 DirectPlay。
pub async fn jellyfin_negotiate_playback_stream_with_options(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    max_bitrate_bps: Option<u64>,
    allow_direct_play: bool,
) -> Result<NegotiatedPlaybackStream> {
    jellyfin_negotiate_playback_stream_with_options_and_tls(
        kind,
        base_url,
        token,
        item_id,
        max_bitrate_bps,
        allow_direct_play,
        false,
    )
    .await
}

/// 调用 Jellyfin / Emby `POST /Items/{id}/PlaybackInfo`，支持显式控制 DirectPlay 与自签名 HTTPS 证书放行。
pub async fn jellyfin_negotiate_playback_stream_with_options_and_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    max_bitrate_bps: Option<u64>,
    allow_direct_play: bool,
    allow_insecure_tls: bool,
) -> Result<NegotiatedPlaybackStream> {
    jellyfin_negotiate_playback_stream_with_quality_and_tls(
        kind,
        base_url,
        token,
        item_id,
        max_bitrate_bps,
        None,
        allow_direct_play,
        allow_insecure_tls,
    )
    .await
}

/// 调用 Jellyfin / Emby `POST /Items/{id}/PlaybackInfo`，支持显式指定最大码率、最大高度、
/// DirectPlay 开关与自签名 HTTPS 证书放行（用于初始播放协商与播放器内画质切换重新协商）。
#[allow(clippy::too_many_arguments)]
pub async fn jellyfin_negotiate_playback_stream_with_quality_and_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    item_id: &str,
    max_bitrate_bps: Option<u64>,
    max_height: Option<u32>,
    allow_direct_play: bool,
    allow_insecure_tls: bool,
) -> Result<NegotiatedPlaybackStream> {
    jellyfin_negotiate_playback_stream_with_device_and_tls(
        kind,
        base_url,
        token,
        "fira-player-device",
        item_id,
        max_bitrate_bps,
        max_height,
        allow_direct_play,
        allow_insecure_tls,
    )
    .await
}

/// 带稳定 `DeviceId` (`X-Emby-Authorization`) 的 Jellyfin / Emby `PlaybackInfo` 播放流协商。
#[allow(clippy::too_many_arguments)]
pub async fn jellyfin_negotiate_playback_stream_with_device_and_tls(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    device_id: &str,
    item_id: &str,
    max_bitrate_bps: Option<u64>,
    max_height: Option<u32>,
    allow_direct_play: bool,
    allow_insecure_tls: bool,
) -> Result<NegotiatedPlaybackStream> {
    #[derive(Deserialize)]
    #[serde(rename_all = "PascalCase")]
    struct PlaybackInfoResponse {
        #[serde(default)]
        media_sources: Vec<PlaybackMediaSource>,
        #[serde(default)]
        play_session_id: Option<String>,
    }

    #[derive(Deserialize)]
    #[serde(rename_all = "PascalCase")]
    struct PlaybackMediaSource {
        #[serde(default)]
        id: Option<String>,
        #[serde(default)]
        container: Option<String>,
        #[serde(default)]
        bitrate: Option<u64>,
        #[serde(default)]
        supports_direct_play: bool,
        #[serde(default)]
        transcoding_url: Option<String>,
    }

    let client =
        JellyfinClient::new_with_tls(kind, base_url, token.to_string(), allow_insecure_tls)?;
    let encoded_id = encode_segment(item_id);
    let url = format!("{}/Items/{encoded_id}/PlaybackInfo", client.base_url);
    let max_br = max_bitrate_bps.unwrap_or(120_000_000);
    let direct_play_profiles = if allow_direct_play {
        serde_json::json!([
            { "Type": "Video", "Container": "mkv,mp4,webm,mov,ts" }
        ])
    } else {
        serde_json::json!([])
    };
    let mut device_profile = serde_json::json!({
        "Name": APP_NAME,
        "MaxStreamingBitrate": max_br,
        "DirectPlayProfiles": direct_play_profiles,
        "TranscodingProfiles": [
            {
                "Type": "Video",
                "Container": "ts",
                "Protocol": "hls",
                "VideoCodec": "h264,hevc",
                "AudioCodec": "aac,mp3"
            }
        ]
    });
    if let Some(h) = max_height.filter(|&h| h > 0) {
        if let Some(obj) = device_profile.as_object_mut() {
            obj.insert(
                "CodecProfiles".to_string(),
                serde_json::json!([
                    {
                        "Type": "Video",
                        "Conditions": [
                            {
                                "Condition": "LessThanEqual",
                                "Property": "Height",
                                "Value": h.to_string(),
                                "IsRequired": false
                            }
                        ]
                    }
                ]),
            );
        }
    }
    let mut body = serde_json::json!({
        "MaxStreamingBitrate": max_br,
        "EnableDirectPlay": allow_direct_play,
        "EnableDirectStream": allow_direct_play,
        "EnableTranscoding": true,
        "AutoOpenLiveStream": true,
        "DeviceProfile": device_profile
    });
    if let Some(h) = max_height.filter(|&h| h > 0) {
        if let Some(obj) = body.as_object_mut() {
            obj.insert("MaxHeight".to_string(), serde_json::json!(h));
        }
    }

    let emby_auth = jellyfin_emby_authorization(device_id, &client.token);
    let resp = client
        .client
        .post(&url)
        .header(client.auth_header(), &client.token)
        .header("X-Emby-Authorization", &emby_auth)
        .timeout(Duration::from_secs(10))
        .json(&body)
        .send()
        .await
        .map_err(|e| network_err("jellyfin playback info", e))?;
    if !resp.status().is_success() {
        return Err(status_err("jellyfin playback info", resp.status()));
    }

    let info: PlaybackInfoResponse = resp
        .json()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("playback info decode: {e}")))?;

    let headers = vec![
        (client.auth_header().to_string(), client.token.clone()),
        ("X-Emby-Authorization".to_string(), emby_auth),
    ];
    let primary = info.media_sources.into_iter().next();

    if let Some(src) = primary {
        let within_bitrate = match (max_bitrate_bps, src.bitrate) {
            (Some(cap), Some(br)) => br <= cap,
            _ => true,
        };
        if allow_direct_play && max_height.is_none() && src.supports_direct_play && within_bitrate {
            let mut stream_url = client.stream_url(item_id)?;
            if let Some(ref msid) = src.id {
                stream_url.push_str("&mediaSourceId=");
                stream_url.push_str(&encode_segment(msid));
            }
            return Ok(NegotiatedPlaybackStream {
                url: stream_url,
                headers,
                mode: StreamDeliveryMode::DirectPlay,
                container: src
                    .container
                    .unwrap_or_else(|| "mkv".to_string())
                    .to_ascii_lowercase(),
                media_source_id: src.id,
                play_session_id: info.play_session_id,
                bitrate_bps: src.bitrate,
            });
        }

        if let Some(transcoding_rel) = src
            .transcoding_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            let resolved = if transcoding_rel.starts_with("http://")
                || transcoding_rel.starts_with("https://")
            {
                transcoding_rel.to_string()
            } else {
                reqwest::Url::parse(&client.base_url)
                    .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?
                    .join(transcoding_rel)
                    .map_err(|e| FiraError::invalid(format!("invalid transcoding url: {e}")))?
                    .to_string()
            };
            return Ok(NegotiatedPlaybackStream {
                url: resolved,
                headers,
                mode: StreamDeliveryMode::HlsTranscode,
                container: "m3u8".to_string(),
                media_source_id: src.id,
                play_session_id: info.play_session_id,
                bitrate_bps: max_bitrate_bps.or(src.bitrate),
            });
        }
    }

    // 回退直连流
    Ok(NegotiatedPlaybackStream {
        url: client.stream_url(item_id)?,
        headers,
        mode: StreamDeliveryMode::DirectPlay,
        container: "mkv".to_string(),
        media_source_id: None,
        play_session_id: info.play_session_id,
        bitrate_bps: None,
    })
}

// ---------------------------------------------------------------------------
// Plex
// ---------------------------------------------------------------------------

#[derive(Clone)]
struct PlexClient {
    base_url: String,
    token: String,
    client: reqwest::Client,
    client_id: String,
}

impl std::fmt::Debug for PlexClient {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PlexClient")
            .field("base_url", &self.base_url)
            .field("token", &"[REDACTED]")
            .field("client_id", &self.client_id)
            .finish_non_exhaustive()
    }
}

impl PlexClient {
    fn new_with_tls(base_url: &str, token: String, allow_insecure_tls: bool) -> Result<Self> {
        let base_url = normalize_base_url(base_url)?;
        if token.trim().is_empty() {
            return Err(FiraError::new(ErrorCode::Auth, "plex token is empty"));
        }
        Ok(Self {
            base_url,
            token,
            client: http_client_with_tls(allow_insecure_tls)?,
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
            played: {
                let view_count = element.attr_parse::<u32>("viewCount");
                let view_offset = element.attr_parse::<u64>("viewOffset");
                if view_count.is_some_and(|c| c > 0) {
                    Some(true)
                } else if view_offset.is_some_and(|v| v > 0) {
                    Some(false)
                } else {
                    None
                }
            },
            playback_position_ms: element.attr_parse::<u64>("viewOffset"),
            last_played_at_ms: element
                .attr_parse::<i64>("lastViewedAt")
                .filter(|&s| s > 0)
                .map(|s| s.saturating_mul(1000)),
            is_favorite: None,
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
                    let external_key = stream
                        .attr("key")
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(str::to_string);
                    let is_external = kind == StreamKind::Subtitle && external_key.is_some();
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
                        is_external,
                        external_path: if is_external { external_key } else { None },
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
    plex_ping_with_tls(base_url, token, false).await
}

/// 校验 Plex 服务器连通性与 token 有效性，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn plex_ping_with_tls(
    base_url: &str,
    token: &str,
    allow_insecure_tls: bool,
) -> Result<()> {
    PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?
        .ping()
        .await
}

/// 扫描 Plex 影视库并返回入库条目（含本地缓存的海报路径）。
pub async fn plex_scan(
    base_url: &str,
    token: &str,
    cache: &ArtworkCache,
) -> Result<Vec<ServerMediaEntry>> {
    plex_scan_with_tls(base_url, token, cache, false).await
}

/// 扫描 Plex 影视库，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn plex_scan_with_tls(
    base_url: &str,
    token: &str,
    cache: &ArtworkCache,
    allow_insecure_tls: bool,
) -> Result<Vec<ServerMediaEntry>> {
    let client = PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?;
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
    plex_stream_source_with_tls(base_url, token, rating_key, false).await
}

/// 解析 Plex 条目的直连播放地址（Part key）与认证头，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn plex_stream_source_with_tls(
    base_url: &str,
    token: &str,
    rating_key: &str,
    allow_insecure_tls: bool,
) -> Result<(String, Vec<(String, String)>, String, u64)> {
    let client = PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?;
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

/// 构造 Plex 外挂字幕的上游下载 URL 与认证头（与 `direct_mode` 保持一致）。
pub fn plex_subtitle_source(
    base_url: &str,
    token: &str,
    stream_key: &str,
) -> Result<(String, Vec<(String, String)>)> {
    let base_url = normalize_base_url(base_url)?;
    if token.trim().is_empty() {
        return Err(FiraError::new(ErrorCode::Auth, "plex token is empty"));
    }
    let key = stream_key.trim();
    if key.is_empty() {
        return Err(FiraError::invalid("plex subtitle key is empty"));
    }
    let url = if key.starts_with("http://") || key.starts_with("https://") {
        key.to_string()
    } else {
        let base = reqwest::Url::parse(&base_url)
            .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
        base.join(key)
            .map_err(|e| FiraError::invalid(format!("invalid plex subtitle url: {e}")))?
            .to_string()
    };
    let headers = vec![
        ("X-Plex-Token".to_string(), token.to_string()),
        ("X-Plex-Product".to_string(), PLEX_PRODUCT.to_string()),
        (
            "X-Plex-Version".to_string(),
            env!("CARGO_PKG_VERSION").to_string(),
        ),
        (
            "X-Plex-Client-Identifier".to_string(),
            "fira-player-indexed".to_string(),
        ),
    ];
    Ok((url, headers))
}

/// 显式切换 Plex 条目的已看/未看状态（`/:/scrobble` 与 `/:/unscrobble`）。
pub async fn plex_set_watched_with_tls(
    base_url: &str,
    token: &str,
    rating_key: &str,
    watched: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?;
    let rk = rating_key.trim();
    if rk.is_empty() {
        return Err(FiraError::invalid("plex rating_key is empty"));
    }
    let endpoint = if watched {
        "/:/scrobble"
    } else {
        "/:/unscrobble"
    };
    let mut url = reqwest::Url::parse(&format!("{}{endpoint}", client.base_url))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = url.query_pairs_mut();
        pairs.append_pair("identifier", "com.plexapp.plugins.library");
        pairs.append_pair("key", rk);
    }
    let resp = client
        .apply_headers(client.client.get(url))
        .timeout(Duration::from_secs(6))
        .send()
        .await
        .map_err(|e| network_err("plex set watched", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex set watched", resp.status()));
    }
    Ok(())
}

/// 显式切换 Plex 条目的收藏（评分 10 / 取消 -1）状态（`PUT /:/rate`）。
pub async fn plex_set_favorite_with_tls(
    base_url: &str,
    token: &str,
    rating_key: &str,
    favorite: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?;
    let rk = rating_key.trim();
    if rk.is_empty() {
        return Err(FiraError::invalid("plex rating_key is empty"));
    }
    let mut url = reqwest::Url::parse(&format!("{}/:/rate", client.base_url))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = url.query_pairs_mut();
        pairs.append_pair("identifier", "com.plexapp.plugins.library");
        pairs.append_pair("key", rk);
        pairs.append_pair("rating", if favorite { "10" } else { "-1" });
    }
    let resp = client
        .apply_headers(client.client.put(url))
        .timeout(Duration::from_secs(6))
        .send()
        .await
        .map_err(|e| network_err("plex set favorite", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex set favorite", resp.status()));
    }
    Ok(())
}

/// 将本机观影进度双向回写至 Plex 服务端（`GET /:/timeline`，当进度 >= 90% 或已看完时追加 `GET /:/scrobble`）。
///
/// 凭据仅通过 `X-Plex-Token` 请求头传递，不写入 URL 或日志。
pub async fn plex_report_progress(
    base_url: &str,
    token: &str,
    rating_key: &str,
    position_ms: u64,
    duration_ms: u64,
    is_watched: bool,
) -> Result<()> {
    plex_report_progress_with_tls(
        base_url,
        token,
        rating_key,
        position_ms,
        duration_ms,
        is_watched,
        false,
    )
    .await
}

/// 将本机观影进度双向回写至 Plex 服务端，并显式控制是否允许自签名/无效 HTTPS 证书。
pub async fn plex_report_progress_with_tls(
    base_url: &str,
    token: &str,
    rating_key: &str,
    position_ms: u64,
    duration_ms: u64,
    is_watched: bool,
    allow_insecure_tls: bool,
) -> Result<()> {
    let client = PlexClient::new_with_tls(base_url, token.to_string(), allow_insecure_tls)?;
    let rk = rating_key.trim();
    if rk.is_empty() {
        return Err(FiraError::invalid("plex rating_key is empty"));
    }

    let mut timeline_url = reqwest::Url::parse(&format!("{}/:/timeline", client.base_url))
        .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
    {
        let mut pairs = timeline_url.query_pairs_mut();
        pairs.append_pair("ratingKey", rk);
        pairs.append_pair("key", &format!("/library/metadata/{rk}"));
        pairs.append_pair("state", "stopped");
        pairs.append_pair("time", &position_ms.to_string());
        if duration_ms > 0 {
            pairs.append_pair("duration", &duration_ms.to_string());
        }
    }

    let resp = client
        .apply_headers(client.client.get(timeline_url))
        .timeout(Duration::from_secs(6))
        .send()
        .await
        .map_err(|e| network_err("plex timeline", e))?;
    if !resp.status().is_success() {
        return Err(status_err("plex timeline", resp.status()));
    }

    let should_scrobble = fira_library::compute_is_watched(is_watched, position_ms, duration_ms);
    if should_scrobble {
        let mut scrobble_url = reqwest::Url::parse(&format!("{}/:/scrobble", client.base_url))
            .map_err(|e| FiraError::invalid(format!("invalid server url: {e}")))?;
        {
            let mut pairs = scrobble_url.query_pairs_mut();
            pairs.append_pair("identifier", "com.plexapp.plugins.library");
            pairs.append_pair("key", rk);
        }
        let scrobble_resp = client
            .apply_headers(client.client.get(scrobble_url))
            .timeout(Duration::from_secs(6))
            .send()
            .await
            .map_err(|e| network_err("plex scrobble", e))?;
        if !scrobble_resp.status().is_success() {
            return Err(status_err("plex scrobble", scrobble_resp.status()));
        }
    }

    Ok(())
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

/// 从源配置中提取基础地址列表，按 Home/Away 网络环境重排（在外优先公网/Tailscale，在家保持内网优先）。
pub fn server_base_urls_for_network(config: &SourceConfig, is_away: bool) -> Result<Vec<String>> {
    let ordered = crate::network::order_addresses_for_network(&config.addresses, is_away);
    let mut urls = Vec::with_capacity(ordered.len());
    for addr in ordered {
        if addr.trim().is_empty() {
            continue;
        }
        urls.push(normalize_base_url(&addr)?);
    }
    if urls.is_empty() {
        return Err(FiraError::invalid("media server address is empty"));
    }
    Ok(urls)
}

/// 按 Home/Away 网络环境从源配置中提取首选基础地址。
pub fn server_base_url_for_network(config: &SourceConfig, is_away: bool) -> Result<String> {
    let mut urls = server_base_urls_for_network(config, is_away)?;
    Ok(urls.remove(0))
}

/// 从源配置中提取基础地址（默认在家模式；推荐在 `FiraCore` 内部调用 [`server_base_url_for_network`]）。
pub fn server_base_url(config: &SourceConfig) -> Result<String> {
    server_base_url_for_network(config, false)
}

/// 解析 ISO-8601 UTC 时间戳（如 `"2026-01-02T03:04:05.1234567Z"`）为 Unix 毫秒。
pub(crate) fn parse_iso8601_utc_ms(raw: &str) -> Option<i64> {
    let s = raw.trim();
    if s.len() < 19 {
        return None;
    }
    let bytes = s.as_bytes();
    if bytes.get(4) != Some(&b'-')
        || bytes.get(7) != Some(&b'-')
        || !matches!(bytes.get(10), Some(b'T' | b't' | b' '))
        || bytes.get(13) != Some(&b':')
        || bytes.get(16) != Some(&b':')
    {
        return None;
    }
    let year: i64 = s.get(0..4)?.parse().ok()?;
    let month: i64 = s.get(5..7)?.parse().ok()?;
    let day: i64 = s.get(8..10)?.parse().ok()?;
    let hour: i64 = s.get(11..13)?.parse().ok()?;
    let minute: i64 = s.get(14..16)?.parse().ok()?;
    let second: i64 = s.get(17..19)?.parse().ok()?;
    if !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || hour > 23
        || minute > 59
        || second > 60
    {
        return None;
    }
    // Howard Hinnant's days_from_civil algorithm (UTC)
    let y = year - i64::from(month <= 2);
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let m = month + if month > 2 { -3 } else { 9 };
    let doy = (153 * m + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    let secs = days * 86_400 + hour * 3_600 + minute * 60 + second;
    Some(secs.saturating_mul(1000))
}

// ---------------------------------------------------------------------------
// 公共辅助：尺寸 / 徽章 / 海报下载 / XML
// ---------------------------------------------------------------------------

pub(crate) fn resolution_badge(width: Option<u32>, height: Option<u32>) -> Option<&'static str> {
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

pub(crate) fn hdr_badge_from_range(raw: &str) -> Option<&'static str> {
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

    #[tokio::test]
    async fn jellyfin_media_segments_playback_info_and_plex_progress_work() {
        use axum::extract::{Path as AxumPath, Query, State};
        use axum::http::{HeaderMap, StatusCode};
        use axum::routing::{get, post};
        use axum::{Json, Router};
        use std::sync::atomic::{AtomicU32, Ordering};
        use std::sync::Arc;

        let scrobble_hits = Arc::new(AtomicU32::new(0));
        let timeline_hits = Arc::new(AtomicU32::new(0));

        let app = Router::new()
            .without_v07_checks()
            .route(
                "/MediaSegments/{id}",
                get(|AxumPath(id): AxumPath<String>, headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("x-emby-token").and_then(|v| v.to_str().ok()),
                        Some("jf-tok")
                    );
                    if id == "legacy-ep" {
                        return (StatusCode::NOT_FOUND, Json(serde_json::json!({})));
                    }
                    (
                        StatusCode::OK,
                        Json(serde_json::json!({
                            "Items": [
                                { "Type": "Intro", "StartTicks": 900_000_000i64, "EndTicks": 1_800_000_000i64 },
                                { "Type": "Outro", "StartTicks": 13_200_000_000i64, "EndTicks": 14_100_000_000i64 }
                            ]
                        })),
                    )
                }),
            )
            .route(
                "/Episode/legacy-ep/IntroSkipperSegments",
                get(|| async {
                    Json(serde_json::json!({
                        "Introduction": { "IntroStart": 60.0, "IntroEnd": 150.0 }
                    }))
                }),
            )
            .route(
                "/Items/{id}/PlaybackInfo",
                post(|AxumPath(_id): AxumPath<String>, Json(body): Json<serde_json::Value>| async move {
                    let max_br = body["MaxStreamingBitrate"].as_u64().unwrap_or(0);
                    let direct = max_br >= 20_000_000;
                    Json(serde_json::json!({
                        "PlaySessionId": "sess-123",
                        "MediaSources": [{
                            "Id": "ms-1",
                            "Container": "mkv",
                            "Bitrate": 25_000_000u64,
                            "SupportsDirectPlay": direct,
                            "TranscodingUrl": "/videos/item1/master.m3u8?PlaySessionId=sess-123"
                        }]
                    }))
                }),
            )
            .route(
                "/:/timeline",
                get(
                    |State((tl, _)): State<(Arc<AtomicU32>, Arc<AtomicU32>)>,
                     headers: HeaderMap,
                     Query(q): Query<HashMap<String, String>>| async move {
                        assert_eq!(
                            headers.get("x-plex-token").and_then(|v| v.to_str().ok()),
                            Some("plex-tok")
                        );
                        assert_eq!(q.get("ratingKey").map(String::as_str), Some("88"));
                        assert_eq!(q.get("state").map(String::as_str), Some("stopped"));
                        tl.fetch_add(1, Ordering::SeqCst);
                        StatusCode::OK
                    },
                ),
            )
            .route(
                "/:/scrobble",
                get(
                    |State((_, sc)): State<(Arc<AtomicU32>, Arc<AtomicU32>)>,
                     Query(q): Query<HashMap<String, String>>| async move {
                        assert_eq!(q.get("key").map(String::as_str), Some("88"));
                        sc.fetch_add(1, Ordering::SeqCst);
                        StatusCode::OK
                    },
                ),
            )
            .with_state((timeline_hits.clone(), scrobble_hits.clone()));

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        let base = format!("http://{addr}");

        // 1. Jellyfin 标准 MediaSegments
        let segs = jellyfin_fetch_media_segments(SourceKind::Jellyfin, &base, "jf-tok", "ep-1")
            .await
            .unwrap();
        assert_eq!(segs.len(), 2);
        assert_eq!(segs[0].start_ms, 90_000);
        assert_eq!(segs[0].end_ms, 180_000);

        // 2. Intro Skipper 插件回落
        let legacy_segs =
            jellyfin_fetch_media_segments(SourceKind::Jellyfin, &base, "jf-tok", "legacy-ep")
                .await
                .unwrap();
        assert_eq!(legacy_segs.len(), 1);
        assert_eq!(legacy_segs[0].start_ms, 60_000);
        assert_eq!(legacy_segs[0].end_ms, 150_000);

        // 3. PlaybackInfo: 高码率 DirectPlay vs 限速 HLS Transcode
        let direct = jellyfin_negotiate_playback_stream(
            SourceKind::Jellyfin,
            &base,
            "jf-tok",
            "item1",
            Some(40_000_000),
        )
        .await
        .unwrap();
        assert_eq!(direct.mode, StreamDeliveryMode::DirectPlay);
        assert!(direct.url.contains("mediaSourceId=ms-1"));

        let hls = jellyfin_negotiate_playback_stream(
            SourceKind::Jellyfin,
            &base,
            "jf-tok",
            "item1",
            Some(8_000_000),
        )
        .await
        .unwrap();
        assert_eq!(hls.mode, StreamDeliveryMode::HlsTranscode);
        assert!(hls
            .url
            .ends_with("/videos/item1/master.m3u8?PlaySessionId=sess-123"));
        assert_eq!(hls.container, "m3u8");

        // 4. Plex timeline + >=90% scrobble
        plex_report_progress(&base, "plex-tok", "88", 500_000, 1_000_000, false)
            .await
            .unwrap();
        assert_eq!(timeline_hits.load(Ordering::SeqCst), 1);
        assert_eq!(scrobble_hits.load(Ordering::SeqCst), 0);

        plex_report_progress(&base, "plex-tok", "88", 920_000, 1_000_000, false)
            .await
            .unwrap();
        assert_eq!(timeline_hits.load(Ordering::SeqCst), 2);
        assert_eq!(scrobble_hits.load(Ordering::SeqCst), 1);

        server.abort();
    }

    #[test]
    fn server_base_url_for_network_reorders_lan_and_remote() {
        let cfg = SourceConfig {
            id: Some(fira_types::SourceId(1)),
            kind: SourceKind::Jellyfin,
            name: "JF".into(),
            addresses: vec![
                "http://192.168.1.50:8096".to_string(),
                "https://jf.example.com".to_string(),
            ],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        assert_eq!(
            server_base_url_for_network(&cfg, false).unwrap(),
            "http://192.168.1.50:8096"
        );
        assert_eq!(
            server_base_url_for_network(&cfg, true).unwrap(),
            "https://jf.example.com"
        );
        assert_eq!(
            server_base_urls_for_network(&cfg, true).unwrap(),
            vec![
                "https://jf.example.com".to_string(),
                "http://192.168.1.50:8096".to_string(),
            ]
        );
    }

    #[tokio::test]
    async fn jellyfin_and_plex_two_way_pull_sync_reconciles_user_data_respecting_newer_local() {
        use axum::routing::get;
        use axum::{Json, Router};

        let dir = std::env::temp_dir().join(format!(
            "fira_ms_2way_sync_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let app = Router::new()
            .route(
                "/Items",
                get(|| async {
                    Json(serde_json::json!({
                        "TotalRecordCount": 1,
                        "Items": [{
                            "Id": "jf-m1",
                            "Name": "Blade Runner 2049",
                            "Type": "Movie",
                            "ProductionYear": 2017,
                            "RunTimeTicks": 98_400_000_000u64,
                            "ProviderIds": { "Tmdb": "335984" },
                            "MediaSources": [{ "Container": "mkv", "Size": 1000, "MediaStreams": [] }],
                            "UserData": {
                                "Played": false,
                                "PlaybackPositionTicks": 12_000_000_000u64,
                                "IsFavorite": true,
                                "LastPlayedDate": "2026-06-01T12:00:00.0000000Z"
                            }
                        }]
                    }))
                }),
            )
            .route(
                "/library/sections",
                get(|| async {
                    r#"<MediaContainer><Directory key="1" type="movie" title="Movies"/></MediaContainer>"#
                }),
            )
            .route(
                "/library/sections/1/all",
                get(|| async {
                    r#"<MediaContainer totalSize="1">
                        <Video ratingKey="px-1" title="Arrival" year="2016" duration="6960000" viewCount="1" viewOffset="0" lastViewedAt="1780000000">
                            <Media container="mkv"><Part size="2000"/></Media>
                        </Video>
                    </MediaContainer>"#
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let cache = ArtworkCache::new(dir.join("artwork")).unwrap();
        let lib = fira_library::Library::open(&dir.join("lib.sqlite")).unwrap();

        let jf_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "JF".into(),
                addresses: vec![base.clone()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let jf_entries = jellyfin_scan(SourceKind::Jellyfin, &base, "tok", &cache)
            .await
            .unwrap();
        assert_eq!(jf_entries[0].playback_position_ms, Some(1_200_000));
        assert_eq!(jf_entries[0].is_favorite, Some(true));
        lib.ingest_server_entries(jf_sid, jf_entries.clone())
            .await
            .unwrap();

        let movies = lib.list_media(Some(MediaKind::Movie), 10, 0).await.unwrap();
        assert_eq!(movies[0].position_ms, 1_200_000);
        assert!(movies[0].is_favorite);
        assert!(!movies[0].is_watched);

        // Local user marks movie watched (newer HLC/timestamp) -> subsequent scan of older remote state must NOT revert it
        lib.set_item_watched(movies[0].id, true).await.unwrap();
        lib.ingest_server_entries(jf_sid, jf_entries).await.unwrap();
        let after_rescan = lib.get_media_detail(movies[0].id).await.unwrap();
        assert!(after_rescan.summary.is_watched);

        // Plex scan reconciles viewCount=1 as watched
        let px_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Plex,
                name: "Plex".into(),
                addresses: vec![base.clone()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let px_entries = plex_scan(&base, "px-tok", &cache).await.unwrap();
        assert_eq!(px_entries[0].played, Some(true));
        lib.ingest_server_entries(px_sid, px_entries).await.unwrap();
        let all_movies = lib.list_media(Some(MediaKind::Movie), 10, 0).await.unwrap();
        let arrival = all_movies
            .iter()
            .find(|m| m.title == "Arrival")
            .expect("arrival ingested");
        assert!(arrival.is_watched);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn media_server_config_allow_insecure_tls_defaults_false_and_builds_clients() {
        let legacy: MediaServerConfig =
            serde_json::from_str(r#"{"kind":"jellyfin","base_url":"https://nas.local:8920"}"#)
                .expect("legacy MediaServerConfig without allow_insecure_tls");
        assert!(!legacy.allow_insecure_tls);
        assert!(http_client_with_tls(false).is_ok());

        let opt_in: MediaServerConfig = serde_json::from_str(
            r#"{"kind":"emby","base_url":"https://nas.local:8920","allow_insecure_tls":true}"#,
        )
        .expect("opt-in MediaServerConfig");
        assert!(opt_in.allow_insecure_tls);
        assert!(http_client_with_tls(true).is_ok());

        let src = SourceConfig {
            id: None,
            kind: SourceKind::Plex,
            name: "HomePlex".into(),
            addresses: vec!["https://192.168.1.5:32400".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: true,
        };
        let from_src = MediaServerConfig::from_source_config(&src, "https://192.168.1.5:32400");
        assert!(from_src.allow_insecure_tls);
        assert_eq!(from_src.kind, SourceKind::Plex);
    }
}
