// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Flutter Rust Bridge 对外 API 与 DTO。

use crate::credentials::FileCredentials;
use crate::{state, AppState, STATE};
use fira_core::{CredentialStore, DiscoveredKind, DiscoveryProtocol, FiraCore, SourceListing};
use fira_types::*;
use flutter_rust_bridge::frb;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;

/// 媒体源 DTO。
#[derive(Debug, Clone)]
pub struct SourceDto {
    pub id: i64,
    pub kind: String,
    pub name: String,
    pub addresses: Vec<String>,
    pub root_path: String,
    pub username: Option<String>,
    pub credential_ref: Option<String>,
    pub enabled: bool,
    pub last_scanned_at: Option<i64>,
    pub last_scan_error: Option<String>,
}

/// 服务器共享 / 导出 DTO（SMB 共享或 NFS 导出）。
#[derive(Debug, Clone)]
pub struct SourceShareDto {
    pub name: String,
    pub comment: String,
}

/// 远端文件浏览器中的单条视频文件 DTO。
#[derive(Debug, Clone)]
pub struct RemoteVideoEntryDto {
    pub name: String,
    pub path: String,
    pub size: u64,
    pub mtime_ms: i64,
    pub imported: bool,
}

/// 远端目录浏览结果 DTO。
#[derive(Debug, Clone)]
pub struct SourceListingDto {
    pub folders: Vec<String>,
    pub video_files: u32,
    pub files: Vec<RemoteVideoEntryDto>,
    pub imported_folders: Vec<String>,
}

/// 局域网发现结果 DTO。
#[derive(Debug, Clone)]
pub struct DiscoveredServiceDto {
    pub kind: String,
    pub name: String,
    pub host: String,
    pub hostname: Option<String>,
    pub port: u16,
    pub path: Option<String>,
    pub via: String,
}

/// 影视条目摘要 DTO。
#[derive(Debug, Clone)]
pub struct MediaItemDto {
    pub id: i64,
    pub uid: String,
    pub kind: String,
    pub parent_id: Option<i64>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub duration_ms: u64,
    pub poster_path: Option<String>,
    pub backdrop_path: Option<String>,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub child_count: u32,
}

/// 媒体流轨道 DTO。
#[derive(Debug, Clone)]
pub struct MediaStreamDto {
    pub index: i32,
    pub kind: String,
    pub codec: String,
    pub language: Option<String>,
    pub title: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub channels: Option<u16>,
    pub is_default: bool,
    pub is_forced: bool,
    pub is_external: bool,
}

/// 条目详情 DTO。
#[derive(Debug, Clone)]
pub struct MediaDetailDto {
    pub summary: MediaItemDto,
    pub episodes: Vec<MediaItemDto>,
    pub container: String,
    pub file_size: u64,
    pub streams: Vec<MediaStreamDto>,
}

/// 外挂字幕播放目标 DTO。
#[derive(Debug, Clone)]
pub struct ExternalSubtitleDto {
    pub title: String,
    pub language: Option<String>,
    pub format: String,
    pub uri: String,
}

/// 最终播放目标 DTO（本机路径或 `127.0.0.1` 回环 Range 代理 URL）。
#[derive(Debug, Clone)]
pub struct PlaybackTargetDto {
    pub item_id: i64,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub uri: String,
    pub via_proxy: bool,
    pub container: String,
    pub size_bytes: u64,
    pub resume_position_ms: u64,
    pub duration_ms: u64,
    pub external_subtitles: Vec<ExternalSubtitleDto>,
}

/// 扫描结果统计 DTO。
#[derive(Debug, Clone)]
pub struct ScanStatsDto {
    pub added: u64,
    pub updated: u64,
}

/// 刮削凭据状态 DTO（仅布尔值，不回传明文密钥）。
#[derive(Debug, Clone)]
pub struct EnrichConfigStatusDto {
    pub has_tmdb_key: bool,
    pub has_bangumi_token: bool,
}

/// 刮削执行结果统计 DTO。
#[derive(Debug, Clone)]
pub struct EnrichStatsDto {
    pub processed: u32,
    pub auto_applied: u32,
    pub pending_review: u32,
    pub no_match: u32,
}

/// 刮削待人工确认候选条目 DTO。
#[derive(Debug, Clone)]
pub struct EnrichCandidateDto {
    pub id: i64,
    pub media_item_id: i64,
    pub media_title: String,
    pub media_kind: String,
    pub provider: String,
    pub provider_id: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub confidence: f32,
    pub status: String,
}

/// 跨设备同步配置 DTO（HTTP 令牌只返回保存状态，不回传明文）。
#[derive(Debug, Clone)]
pub struct SyncConfigDto {
    pub enabled: bool,
    pub channel: String,
    pub source_id: Option<i64>,
    pub source_name: Option<String>,
    pub http_url: String,
    pub http_token_saved: bool,
    pub device_id: String,
    pub last_sync_at: Option<i64>,
    pub last_pushed: u64,
    pub last_pulled: u64,
    pub last_applied: u64,
    pub last_error: Option<String>,
}

/// 一次跨设备同步结果 DTO。
#[derive(Debug, Clone)]
pub struct SyncReportDto {
    pub pushed: u64,
    pub pulled: u64,
    pub applied: u64,
    pub watch_progress: u64,
    pub favorites: u64,
    pub settings: u64,
}

/// Plex PIN 授权信息 DTO。
#[derive(Debug, Clone)]
pub struct PlexPinDto {
    pub id: i64,
    pub code: String,
    pub client_identifier: String,
    pub auth_url: String,
    pub expires_in: i64,
}

/// Plex PIN 轮询结果 DTO（不回传明文 token，仅返回钥匙串引用）。
#[derive(Debug, Clone)]
pub struct PlexPollDto {
    pub authorized: bool,
    pub expires_in: i64,
    pub credential_ref: Option<String>,
}

/// plex.tv 发现的 Plex Media Server DTO（token 仅存钥匙串，不回传 Dart）。
#[derive(Debug, Clone)]
pub struct PlexResourceDto {
    pub name: String,
    pub client_identifier: String,
    pub owned: bool,
    pub connections: Vec<String>,
    pub credential_ref: String,
}

/// 初始化核心（幂等）：打开 SQLite、启动本机 `127.0.0.1` 回环 Range 代理。
#[frb]
pub fn init_core(data_dir: String) -> std::result::Result<u16, String> {
    if let Some(existing) = STATE.get() {
        return Ok(existing.core.proxy().local_addr().port());
    }
    let dir = PathBuf::from(&data_dir);
    let _ = std::fs::create_dir_all(&dir);
    let creds = Arc::new(FileCredentials::open(&dir));
    let creds_store: Arc<dyn CredentialStore> = creds.clone();

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .thread_name("fira-core")
        .build()
        .map_err(|e| e.to_string())?;

    let core = runtime
        .block_on(FiraCore::open(&dir, Some(creds_store)))
        .map_err(|e| e.to_string())?;
    let port = core.proxy().local_addr().port();

    let _ = STATE.set(Arc::new(AppState {
        runtime,
        core,
        credentials: creds,
    }));
    Ok(port)
}

/// 写入加密凭据（密码/Token 仅进系统钥匙串，永不回传 Dart）。
#[frb]
pub fn set_credential(credential_ref: String, secret: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .set(&credential_ref, &secret)
        .map_err(|e| e.to_string())
}

/// 删除凭据。
#[frb]
pub fn delete_credential(credential_ref: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .delete(&credential_ref)
        .map_err(|e| e.to_string())
}

/// 局域网自动发现 NAS（SMB / WebDAV / DLNA）。
#[frb]
pub fn discover_lan(timeout_ms: u64) -> std::result::Result<Vec<DiscoveredServiceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let found = st.runtime.block_on(st.core.discover_lan(timeout_ms));
    Ok(found
        .into_iter()
        .map(|s| DiscoveredServiceDto {
            kind: match s.kind {
                DiscoveredKind::Smb => "smb",
                DiscoveredKind::WebDav => "webdav",
                DiscoveredKind::WebDavs => "webdavs",
                DiscoveredKind::MediaServer => "dlna",
            }
            .to_string(),
            name: s.name,
            host: s.host,
            hostname: s.hostname,
            port: s.port,
            path: s.path,
            via: match s.via {
                DiscoveryProtocol::Mdns => "mdns",
                DiscoveryProtocol::WsDiscovery => "ws_discovery",
                DiscoveryProtocol::Ssdp => "ssdp",
            }
            .to_string(),
        })
        .collect())
}

/// 列出全部媒体源。
#[frb]
pub fn list_sources() -> std::result::Result<Vec<SourceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.library().list_sources())
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|r| SourceDto {
            id: r.config.id.map(|i| i.0).unwrap_or(0),
            kind: r.config.kind.as_str().to_string(),
            name: r.config.name,
            addresses: r.config.addresses,
            root_path: r.config.root_path,
            username: r.config.options.get("username").cloned(),
            credential_ref: r.config.credential_ref,
            enabled: r.config.enabled,
            last_scanned_at: r.last_scanned_at,
            last_scan_error: r.last_scan_error,
        })
        .collect())
}

/// 向 plex.tv 申请新的 PIN 授权码（Lekis 风格网页 / 扫码登录）。
#[frb]
pub fn plex_create_pin() -> std::result::Result<PlexPinDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let pin = st
        .runtime
        .block_on(fira_core::media_server::plex_create_pin())
        .map_err(|e| e.to_string())?;
    Ok(PlexPinDto {
        id: pin.id,
        code: pin.code,
        client_identifier: pin.client_identifier,
        auth_url: pin.auth_url,
        expires_in: pin.expires_in,
    })
}

/// 轮询 Plex PIN 授权状态；授权成功后将 token 加密写入系统钥匙串并返回引用。
#[frb]
pub fn plex_poll_pin(
    pin_id: i64,
    client_identifier: String,
) -> std::result::Result<PlexPollDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(fira_core::media_server::plex_poll_pin(
            pin_id,
            &client_identifier,
        ))
        .map_err(|e| e.to_string())?;
    let credential_ref = if status.authorized {
        if let Some(token) = status.auth_token.as_deref() {
            let cred_ref = format!("plex_account_{client_identifier}");
            st.credentials
                .set(&cred_ref, token)
                .map_err(|e| e.to_string())?;
            Some(cred_ref)
        } else {
            None
        }
    } else {
        None
    };
    Ok(PlexPollDto {
        authorized: status.authorized,
        expires_in: status.expires_in,
        credential_ref,
    })
}

/// 用已授权的 Plex 凭据引用列出用户账号下的 Plex Media Server（每台服务器的访问
/// token 分别加密存入钥匙串，仅返回凭据引用）。
#[frb]
pub fn plex_discover_resources(
    credential_ref: String,
    client_identifier: String,
) -> std::result::Result<Vec<PlexResourceDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let token = st
        .credentials
        .get(&credential_ref)
        .ok_or_else(|| "plex credential not found".to_string())?;
    let servers = st
        .runtime
        .block_on(fira_core::media_server::plex_discover_resources(
            &token,
            &client_identifier,
        ))
        .map_err(|e| e.to_string())?;
    let mut out = Vec::with_capacity(servers.len());
    for server in servers {
        let ref_for_server = if let Some(access) = server.access_token.as_deref() {
            let safe_id: String = server
                .client_identifier
                .chars()
                .map(|c| {
                    if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                        c
                    } else {
                        '_'
                    }
                })
                .collect();
            let cred_ref = format!("plex_server_{safe_id}");
            st.credentials
                .set(&cred_ref, access)
                .map_err(|e| e.to_string())?;
            cred_ref
        } else {
            credential_ref.clone()
        };
        out.push(PlexResourceDto {
            name: server.name,
            client_identifier: server.client_identifier,
            owned: server.owned,
            connections: server.connections,
            credential_ref: ref_for_server,
        });
    }
    Ok(out)
}

/// 登录 Jellyfin / Emby 并将 AccessToken 加密保存到系统钥匙串，返回凭据引用。
#[frb]
pub fn server_login(
    kind: String,
    address: String,
    username: String,
    password: String,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported server kind: {kind}"))?;
    if !matches!(parsed_kind, SourceKind::Jellyfin | SourceKind::Emby) {
        return Err(format!("unsupported server kind: {kind}"));
    }
    st.runtime
        .block_on(
            st.core
                .server_login(parsed_kind, &address, &username, &password),
        )
        .map_err(|e| e.to_string())
}

/// 添加媒体源（支持 local / smb / webdav / nfs / sftp）。
#[frb]
pub fn add_source(
    kind: String,
    name: String,
    address: String,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let id = st
        .runtime
        .block_on(st.core.add_source(SourceConfig {
            id: None,
            kind: parsed_kind,
            name,
            addresses: vec![address],
            root_path,
            credential_ref,
            options,
            enabled: true,
        }))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}

/// 添加媒体源（支持多地址故障转移，如局域网 + 外网/Tailscale）。
#[frb]
pub fn add_source_with_addresses(
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let cleaned_addresses: Vec<String> = addresses
        .into_iter()
        .map(|a| a.trim().to_string())
        .filter(|a| !a.is_empty())
        .collect();
    let id = st
        .runtime
        .block_on(st.core.add_source(SourceConfig {
            id: None,
            kind: parsed_kind,
            name,
            addresses: cleaned_addresses,
            root_path,
            credential_ref,
            options,
            enabled: true,
        }))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}

/// 修改已保存媒体源的配置并刷新其 VFS 连接缓存。
#[frb]
pub fn update_source(
    source_id: i64,
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let existing = st
        .runtime
        .block_on(st.core.library().get_source(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    let mut options = existing.config.options;
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    } else {
        options.remove("username");
    }
    let cleaned_addresses: Vec<String> = addresses
        .into_iter()
        .map(|a| a.trim().to_string())
        .filter(|a| !a.is_empty())
        .collect();
    st.runtime
        .block_on(st.core.update_source(SourceConfig {
            id: Some(SourceId(source_id)),
            kind: parsed_kind,
            name,
            addresses: cleaned_addresses,
            root_path,
            credential_ref,
            options,
            enabled: existing.config.enabled,
        }))
        .map_err(|e| e.to_string())
}

/// 试连媒体源（支持未保存配置与临时密码，20 秒超时）。
#[frb]
pub fn test_source(
    kind: String,
    address: String,
    root_path: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, root_path, username, credential_ref)?;
    st.runtime
        .block_on(st.core.test_source(config, password))
        .map_err(|e| e.to_string())
}

/// 列出服务器上的 SMB 共享 / NFS 导出（支持未保存配置与临时密码，20 秒超时）。
#[frb]
pub fn list_shares(
    kind: String,
    address: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<Vec<SourceShareDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, String::new(), username, credential_ref)?;
    let shares = st
        .runtime
        .block_on(st.core.list_shares(config, password))
        .map_err(|e| e.to_string())?;
    Ok(shares
        .into_iter()
        .map(|s| SourceShareDto {
            name: s.name,
            comment: s.comment,
        })
        .collect())
}

/// 浏览未保存媒体源指定目录下的子文件夹与视频文件（20 秒超时）。
#[frb]
pub fn browse_source(
    kind: String,
    address: String,
    path: String,
    username: Option<String>,
    password: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(&kind, address, String::new(), username, credential_ref)?;
    let listing = st
        .runtime
        .block_on(st.core.browse_source(config, &path, password))
        .map_err(|e| e.to_string())?;
    Ok(to_source_listing_dto(listing))
}

/// 浏览已保存媒体源的指定目录（复用 VFS 缓存并标注已入库状态）。
#[frb]
pub fn browse_saved_source(
    source_id: i64,
    path: String,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let listing = st
        .runtime
        .block_on(st.core.browse_saved_source(SourceId(source_id), &path))
        .map_err(|e| e.to_string())?;
    Ok(to_source_listing_dto(listing))
}

/// 删除媒体源。
#[frb]
pub fn delete_source(source_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_source(SourceId(source_id)))
        .map_err(|e| e.to_string())
}

/// 扫描指定媒体源并更新本地资料库。
#[frb]
pub fn scan_source(
    source_id: i64,
    probe_headers: bool,
) -> std::result::Result<ScanStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.scan_source(SourceId(source_id), probe_headers))
        .map_err(|e| e.to_string())?;
    Ok(ScanStatsDto {
        added: stats.added,
        updated: stats.updated,
    })
}

/// 获取「继续观看」列表。
#[frb]
pub fn list_continue_watching(limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.library().list_continue_watching(limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 按类型列出片库条目（`kind` 为空时返回全部顶层电影与剧集）。
#[frb]
pub fn list_media(
    kind: Option<String>,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = kind.as_deref().and_then(MediaKind::parse);
    let items = st
        .runtime
        .block_on(st.core.library().list_media(parsed_kind, limit, offset))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 获取影视详情（含分集、容器与轨道）。
#[frb]
pub fn get_media_detail(item_id: i64) -> std::result::Result<MediaDetailDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let detail = st
        .runtime
        .block_on(st.core.library().get_media_detail(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(MediaDetailDto {
        summary: to_media_dto(detail.summary),
        episodes: detail.episodes.into_iter().map(to_media_dto).collect(),
        container: detail.container,
        file_size: detail.file_size,
        streams: detail
            .streams
            .into_iter()
            .map(|s| MediaStreamDto {
                index: s.index,
                kind: s.kind.as_str().to_string(),
                codec: s.codec,
                language: s.language,
                title: s.title,
                width: s.width,
                height: s.height,
                channels: s.channels,
                is_default: s.is_default,
                is_forced: s.is_forced,
                is_external: s.is_external,
            })
            .collect(),
    })
}

/// 多语言全文搜索（拼音 / 简繁 / 假名 / 原名）。
#[frb]
pub fn search_media(query: String, limit: u32) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.library().search_media(&query, limit))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}

/// 解析播放目标（本机直传路径，网络源自动签发 `127.0.0.1` 回环 Range 代理 URL）。
#[frb]
pub fn resolve_playback(item_id: i64) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(st.core.resolve_playback(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 直接解析已保存媒体源中任意视频文件的播放目标（远端文件浏览器即时串流）。
#[frb]
pub fn resolve_remote_file_playback(
    source_id: i64,
    rel_path: String,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_remote_file_playback(SourceId(source_id), &rel_path),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}

/// 保存观影进度。
#[frb]
pub fn save_watch_progress(
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().save_watch_progress(WatchProgress {
            item_uid,
            position_ms,
            duration_ms,
            ..Default::default()
        }))
        .map_err(|e| e.to_string())
}

/// 切换收藏状态。
#[frb]
pub fn set_favorite(item_id: i64, favorite: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .library()
                .set_favorite(MediaItemId(item_id), favorite),
        )
        .map_err(|e| e.to_string())
}

/// 读取应用设置。
#[frb]
pub fn get_setting(key: String) -> std::result::Result<Option<String>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().get_setting(key))
        .map_err(|e| e.to_string())
}

/// 写入应用设置。
#[frb]
pub fn set_setting(key: String, value: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.library().set_setting(key, value))
        .map_err(|e| e.to_string())
}

/// 读取当前跨设备同步配置。
#[frb]
pub fn get_sync_config() -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.sync_config())
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}

/// 更新跨设备同步配置（NAS 媒体源或 HTTP 节点；令牌仅写入系统钥匙串）。
#[frb]
pub fn configure_sync(
    enabled: bool,
    channel: String,
    source_id: Option<i64>,
    http_url: Option<String>,
    http_token: Option<String>,
    clear_http_token: bool,
) -> std::result::Result<SyncConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.configure_sync(fira_core::SyncConfigureInput {
            enabled,
            channel,
            source_id,
            http_url,
            http_token,
            clear_http_token,
        }))
        .map_err(|e| e.to_string())?;
    Ok(to_sync_config_dto(cfg))
}

/// 立即执行一轮跨设备同步（推送本机操作并拉取合并远端改动）。
#[frb]
pub fn sync_now() -> std::result::Result<SyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.sync_now())
        .map_err(|e| e.to_string())?;
    Ok(SyncReportDto {
        pushed: report.pushed,
        pulled: report.pulled,
        applied: report.applied,
        watch_progress: report.watch_progress,
        favorites: report.favorites,
        settings: report.settings,
    })
}

/// 查询刮削凭据配置状态（仅返回是否已配置，绝不回传密钥原文）。
#[frb]
pub fn get_enrich_config_status() -> std::result::Result<EnrichConfigStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st.core.enrich_config_status();
    Ok(EnrichConfigStatusDto {
        has_tmdb_key: status.has_tmdb_key,
        has_bangumi_token: status.has_bangumi_token,
    })
}

/// 写入或清除 TMDB API Key（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_tmdb_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_tmdb_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}

/// 写入或清除 Bangumi Token（仅加密保存于系统钥匙串）。
#[frb]
pub fn set_bangumi_token(token: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_bangumi_token(token.as_deref())
        .map_err(|e| e.to_string())
}

/// 刮削单个影视条目元数据与海报。
#[frb]
pub fn enrich_media_item(item_id: i64) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_media_item(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}

/// 批量刮削片库中缺失元数据或海报的条目。
#[frb]
pub fn enrich_library(limit: u32) -> std::result::Result<EnrichStatsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let stats = st
        .runtime
        .block_on(st.core.enrich_library(limit))
        .map_err(|e| e.to_string())?;
    Ok(EnrichStatsDto {
        processed: stats.processed,
        auto_applied: stats.auto_applied,
        pending_review: stats.pending_review,
        no_match: stats.no_match,
    })
}

/// 列出待人工确认的刮削候选条目。
#[frb]
pub fn list_enrich_candidates(limit: u32) -> std::result::Result<Vec<EnrichCandidateDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(
            st.core
                .library()
                .list_enrich_candidates(Some("pending"), limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(list
        .into_iter()
        .map(|c| EnrichCandidateDto {
            id: c.id,
            media_item_id: c.media_item_id.0,
            media_title: c.media_title,
            media_kind: c.media_kind.as_str().to_string(),
            provider: c.provider,
            provider_id: c.provider_id,
            title: c.title,
            original_title: c.original_title,
            year: c.year,
            overview: c.overview,
            rating: c.rating,
            poster_url: c.poster_url,
            backdrop_url: c.backdrop_url,
            confidence: c.confidence,
            status: c.status,
        })
        .collect())
}

/// 确认采用或忽略某条待确认候选元数据。
#[frb]
pub fn resolve_enrich_candidate(
    candidate_id: i64,
    accept: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.resolve_enrich_candidate(candidate_id, accept))
        .map_err(|e| e.to_string())
}

fn build_temp_source_config(
    kind: &str,
    address: String,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
) -> std::result::Result<SourceConfig, String> {
    let parsed_kind =
        SourceKind::parse(kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    Ok(SourceConfig {
        id: None,
        kind: parsed_kind,
        name: String::new(),
        addresses: vec![address.trim().to_string()],
        root_path,
        credential_ref,
        options,
        enabled: true,
    })
}

fn to_source_listing_dto(listing: SourceListing) -> SourceListingDto {
    SourceListingDto {
        folders: listing.folders,
        video_files: listing.video_files,
        files: listing
            .files
            .into_iter()
            .map(|f| RemoteVideoEntryDto {
                name: f.name,
                path: f.path,
                size: f.size,
                mtime_ms: f.mtime_ms,
                imported: f.imported,
            })
            .collect(),
        imported_folders: listing.imported_folders,
    }
}

fn to_sync_config_dto(cfg: fira_core::SyncConfig) -> SyncConfigDto {
    SyncConfigDto {
        enabled: cfg.enabled,
        channel: cfg.channel,
        source_id: cfg.source_id,
        source_name: cfg.source_name,
        http_url: cfg.http_url,
        http_token_saved: cfg.http_token_saved,
        device_id: cfg.device_id,
        last_sync_at: cfg.last_sync_at,
        last_pushed: cfg.last_pushed,
        last_pulled: cfg.last_pulled,
        last_applied: cfg.last_applied,
        last_error: cfg.last_error,
    }
}

fn to_playback_target_dto(t: PlaybackTarget) -> PlaybackTargetDto {
    PlaybackTargetDto {
        item_id: t.item_id.0,
        item_uid: t.item_uid,
        title: t.title,
        subtitle: t.subtitle,
        uri: t.uri,
        via_proxy: t.via_proxy,
        container: t.container,
        size_bytes: t.size_bytes,
        resume_position_ms: t.resume_position_ms,
        duration_ms: t.duration_ms,
        external_subtitles: t
            .external_subtitles
            .into_iter()
            .map(|s| ExternalSubtitleDto {
                title: s.title,
                language: s.language,
                format: s.format,
                uri: s.uri,
            })
            .collect(),
    }
}

fn to_media_dto(m: MediaItemSummary) -> MediaItemDto {
    MediaItemDto {
        id: m.id.0,
        uid: m.uid.0,
        kind: m.kind.as_str().to_string(),
        parent_id: m.parent_id.map(|i| i.0),
        season_no: m.season_no,
        episode_no: m.episode_no,
        title: m.title,
        original_title: m.original_title,
        year: m.year,
        overview: m.overview,
        rating: m.rating,
        duration_ms: m.duration_ms,
        poster_path: m.poster_path,
        backdrop_path: m.backdrop_path,
        resolution_badge: m.resolution_badge,
        hdr_badge: m.hdr_badge,
        video_codec: m.video_codec,
        position_ms: m.position_ms,
        is_watched: m.is_watched,
        is_favorite: m.is_favorite,
        child_count: m.child_count,
    }
}
