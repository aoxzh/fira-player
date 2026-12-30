// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Media source CRUD, network failover status, discovery, browsing, Plex, and DLNA FRB APIs.

use crate::state;
use fira_core::{CredentialStore, DiscoveredKind, DiscoveryProtocol, SourceListing};
use fira_types::*;
use flutter_rust_bridge::frb;
use std::collections::BTreeMap;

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
    pub scan_mode: String,
    pub allow_insecure_tls: bool,
    pub last_scanned_at: Option<i64>,
    pub last_scan_error: Option<String>,
}


/// 媒体源测速报告 DTO。
#[derive(Debug, Clone)]
pub struct SourceSpeedTestDto {
    pub source_id: i64,
    pub tested_path: String,
    pub bytes_read: u64,
    pub latency_ms: u64,
    pub elapsed_ms: u64,
    pub mbps: f64,
    pub mb_per_sec: f64,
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


/// Home / Away 网络故障转移状态。
#[derive(Debug, Clone)]
pub struct NetworkStatusDto {
    pub is_away: bool,
    pub manual_away: bool,
    pub current_ssid: Option<String>,
    pub home_ssids: String,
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


/// 扫描结果统计 DTO。
#[derive(Debug, Clone)]
pub struct ScanStatsDto {
    pub added: u64,
    pub updated: u64,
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


/// 本机自动发现的常见媒体文件夹 DTO（VLC 风格零配置扫描）。
#[derive(Debug, Clone)]
pub struct LocalMediaFolderDto {
    pub path: String,
    pub label: String,
    pub video_count: u32,
}


/// 自动发现当前设备上的常见视频目录（`Videos` / `Movies` / `Downloads` / Android 媒体目录）
/// 并返回有界快速统计的视频数量（深度 ≤ 2，耗时 < 200ms）。
#[frb]
pub fn discover_local_media_folders() -> std::result::Result<Vec<LocalMediaFolderDto>, String> {
    let folders = fira_core::local_discovery::discover_local_media_folders();
    Ok(folders
        .into_iter()
        .map(|f| LocalMediaFolderDto {
            path: f.path,
            label: f.label,
            video_count: f.video_count,
        })
        .collect())
}


/// 读取 Home / Away 网络故障转移状态。
#[frb]
pub fn network_status() -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.network_status())
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
}


/// 更新平台网络环境（蜂窝/SSID/计费/低电量）并重新判定 Home/Away。
#[frb]
pub fn network_set_environment(
    away: bool,
    metered: bool,
    low_battery: bool,
    current_ssid: Option<String>,
) -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(
            st.core
                .set_network_environment(fira_core::NetworkEnvironment {
                    away,
                    metered,
                    low_battery,
                    connection_type: if away && metered {
                        fira_core::NetworkConnectionType::Cellular
                    } else if current_ssid.is_some() {
                        fira_core::NetworkConnectionType::Wifi
                    } else {
                        fira_core::NetworkConnectionType::Unknown
                    },
                    current_ssid,
                }),
        )
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
}


/// 保存家庭 Wi-Fi SSID 列表与手动外出模式开关。
#[frb]
pub fn network_set_preferences(
    home_ssids: String,
    manual_away: bool,
) -> std::result::Result<NetworkStatusDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let status = st
        .runtime
        .block_on(st.core.set_network_preferences(home_ssids, manual_away))
        .map_err(|e| e.to_string())?;
    Ok(NetworkStatusDto {
        is_away: status.is_away,
        manual_away: status.manual_away,
        current_ssid: status.current_ssid,
        home_ssids: status.home_ssids,
    })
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
        .map(|r| {
            let scan_mode = r.config.scan_mode().as_str().to_string();
            let allow_insecure_tls = r.config.allow_insecure_tls();
            SourceDto {
                id: r.config.id.map(|i| i.0).unwrap_or(0),
                kind: r.config.kind.as_str().to_string(),
                name: r.config.name,
                addresses: r.config.addresses,
                root_path: r.config.root_path,
                username: r.config.options.get("username").cloned(),
                credential_ref: r.config.credential_ref,
                enabled: r.config.enabled,
                scan_mode,
                allow_insecure_tls,
                last_scanned_at: r.last_scanned_at,
                last_scan_error: r.last_scan_error,
            }
        })
        .collect())
}


/// 设置指定媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`）。
#[frb]
pub fn set_source_scan_mode(source_id: i64, scan_mode: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = SourceScanMode::parse(&scan_mode).ok_or_else(|| {
        format!("unsupported scan_mode '{scan_mode}' (expected all|selected|on_demand|direct)")
    })?;
    st.runtime
        .block_on(st.core.set_source_scan_mode(SourceId(source_id), parsed))
        .map_err(|e| e.to_string())
}


/// 读取指定媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`）。
#[frb]
pub fn get_source_scan_mode(source_id: i64) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let mode = st
        .runtime
        .block_on(st.core.get_source_scan_mode(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    Ok(mode.as_str().to_string())
}


/// 对指定媒体源执行内置顺序读取测速（默认 8 MiB，上限 32 MiB）。
#[frb]
pub fn benchmark_source_speed(
    source_id: i64,
    sample_bytes: Option<u64>,
) -> std::result::Result<SourceSpeedTestDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(
            st.core
                .benchmark_source_speed(SourceId(source_id), sample_bytes),
        )
        .map_err(|e| e.to_string())?;
    Ok(SourceSpeedTestDto {
        source_id: report.source_id.0,
        tested_path: report.tested_path,
        bytes_read: report.bytes_read,
        latency_ms: report.latency_ms,
        elapsed_ms: report.elapsed_ms,
        mbps: report.mbps,
        mb_per_sec: report.mb_per_sec,
    })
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported server kind: {kind}"))?;
    if !matches!(parsed_kind, SourceKind::Jellyfin | SourceKind::Emby) {
        return Err(format!("unsupported server kind: {kind}"));
    }
    st.runtime
        .block_on(st.core.server_login_with_tls(
            parsed_kind,
            &address,
            &username,
            &password,
            allow_insecure_tls.unwrap_or(false),
        ))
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<i64, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let mut config = SourceConfig {
        id: None,
        kind: parsed_kind,
        name,
        addresses: vec![address],
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(allow_insecure_tls.unwrap_or(false));
    let id = st
        .runtime
        .block_on(st.core.add_source(config))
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
    allow_insecure_tls: Option<bool>,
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
    let mut config = SourceConfig {
        id: None,
        kind: parsed_kind,
        name,
        addresses: cleaned_addresses,
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(allow_insecure_tls.unwrap_or(false));
    let id = st
        .runtime
        .block_on(st.core.add_source(config))
        .map_err(|e| e.to_string())?;
    Ok(id.0)
}


/// 修改已保存媒体源的配置并刷新其 VFS 连接缓存。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn update_source(
    source_id: i64,
    kind: String,
    name: String,
    addresses: Vec<String>,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind =
        SourceKind::parse(&kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let existing = st
        .runtime
        .block_on(st.core.library().get_source(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    let effective_insecure_tls =
        allow_insecure_tls.unwrap_or_else(|| existing.config.allow_insecure_tls());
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
    let mut config = SourceConfig {
        id: Some(SourceId(source_id)),
        kind: parsed_kind,
        name,
        addresses: cleaned_addresses,
        root_path,
        credential_ref,
        options,
        enabled: existing.config.enabled,
        allow_insecure_tls: false,
    };
    config.set_allow_insecure_tls(effective_insecure_tls);
    st.runtime
        .block_on(st.core.update_source(config))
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(
        &kind,
        address,
        root_path,
        username,
        credential_ref,
        allow_insecure_tls.unwrap_or(false),
    )?;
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
    let config = build_temp_source_config(
        &kind,
        address,
        String::new(),
        username,
        credential_ref,
        false,
    )?;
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
    allow_insecure_tls: Option<bool>,
) -> std::result::Result<SourceListingDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let config = build_temp_source_config(
        &kind,
        address,
        String::new(),
        username,
        credential_ref,
        allow_insecure_tls.unwrap_or(false),
    )?;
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


fn build_temp_source_config(
    kind: &str,
    address: String,
    root_path: String,
    username: Option<String>,
    credential_ref: Option<String>,
    allow_insecure_tls: bool,
) -> std::result::Result<SourceConfig, String> {
    let parsed_kind =
        SourceKind::parse(kind).ok_or_else(|| format!("unsupported source kind: {kind}"))?;
    let mut options = BTreeMap::new();
    if let Some(u) = username.filter(|u| !u.trim().is_empty()) {
        options.insert("username".to_string(), u);
    }
    let mut cfg = SourceConfig {
        id: None,
        kind: parsed_kind,
        name: String::new(),
        addresses: vec![address.trim().to_string()],
        root_path,
        credential_ref,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    cfg.set_allow_insecure_tls(allow_insecure_tls);
    Ok(cfg)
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


/// DLNA MediaServer 设备信息 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaMediaServerDto {
    pub udn: String,
    pub friendly_name: String,
    pub manufacturer: Option<String>,
    pub model_name: Option<String>,
    pub base_url: String,
    pub content_directory_control_url: String,
}


/// DLNA `ContentDirectory:1` 浏览条目 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaBrowseItemDto {
    pub object_id: String,
    pub parent_id: String,
    pub title: String,
    pub is_container: bool,
    pub child_count: Option<u64>,
    pub upnp_class: Option<String>,
    pub stream_url: Option<String>,
    pub mime_type: Option<String>,
    pub size_bytes: Option<u64>,
    pub duration_ms: Option<u64>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub album_art_url: Option<String>,
}


/// DLNA `ContentDirectory:1` 浏览分页 DTO（SRC-07）。
#[derive(Debug, Clone)]
pub struct DlnaBrowsePageDto {
    pub items: Vec<DlnaBrowseItemDto>,
    pub number_returned: u64,
    pub total_matches: u64,
    pub update_id: Option<String>,
}


/// 解析 UPnP DLNA MediaServer 设备描述 XML 并提取 `ContentDirectory:1` 控制端点（SRC-07）。
#[frb]
pub fn inspect_dlna_media_server(
    description_url: String,
) -> std::result::Result<DlnaMediaServerDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let server = s
        .runtime
        .block_on(s.core.inspect_dlna_media_server(&description_url))
        .map_err(|e| e.to_string())?;
    Ok(DlnaMediaServerDto {
        udn: server.udn,
        friendly_name: server.friendly_name,
        manufacturer: server.manufacturer,
        model_name: server.model_name,
        base_url: server.base_url,
        content_directory_control_url: server.content_directory_control_url,
    })
}


/// 浏览 DLNA MediaServer `ContentDirectory:1` 指定容器的子目录与视频列表（SRC-07）。
#[frb]
pub fn browse_dlna_media_server(
    control_url: String,
    object_id: String,
    start: u32,
    count: u32,
) -> std::result::Result<DlnaBrowsePageDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let page = s
        .runtime
        .block_on(
            s.core
                .browse_dlna_media_server(&control_url, &object_id, start, count),
        )
        .map_err(|e| e.to_string())?;
    Ok(DlnaBrowsePageDto {
        items: page
            .items
            .into_iter()
            .map(|it| DlnaBrowseItemDto {
                object_id: it.object_id,
                parent_id: it.parent_id,
                title: it.title,
                is_container: it.is_container,
                child_count: it.child_count,
                upnp_class: it.upnp_class,
                stream_url: it.stream_url,
                mime_type: it.mime_type,
                size_bytes: it.size_bytes,
                duration_ms: it.duration_ms,
                width: it.resolution.map(|(w, _)| w),
                height: it.resolution.map(|(_, h)| h),
                album_art_url: it.album_art_url,
            })
            .collect(),
        number_returned: page.number_returned,
        total_matches: page.total_matches,
        update_id: page.update_id,
    })
}

