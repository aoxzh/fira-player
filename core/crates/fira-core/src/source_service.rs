// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Media source CRUD, connectivity testing, browsing, discovery, and policy-aware VFS assembly on [`FiraCore`].

use crate::discovery::DiscoveredService;
use crate::local_discovery::LocalMediaFolder;
use crate::network::order_addresses_for_network;
use crate::source_browse::SourceListing;
use crate::{discovery, local_discovery, media_server, FiraCore, REMOTE_OP_TIMEOUT};
use fira_types::{
    CoreEvent, ErrorCode, FiraError, LibraryScope, Result, SourceConfig, SourceId, SourceKind,
    SourceScanMode, SCAN_MODE_OPTION_KEY,
};
use fira_vfs::{DlnaBrowsePage, DlnaMediaServer, ShareInfo, Vfs, VfsPath};
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::Duration;

impl FiraCore {
    /// 局域网自动发现 NAS（mDNS / WS-Discovery / SSDP，复用自 `moonmusic`）。
    pub async fn discover_lan(&self, timeout_ms: u64) -> Vec<DiscoveredService> {
        discovery::discover(Duration::from_millis(timeout_ms)).await
    }

    // -----------------------------------------------------------------------
    // Jellyfin 对齐能力：Next Up、相似推荐与整季/整剧批量标记已看
    // -----------------------------------------------------------------------


    /// 拉取并解析 UPnP DLNA MediaServer 设备描述 XML（提取 `ContentDirectory:1` 控制端点）。
    pub async fn inspect_dlna_media_server(
        &self,
        description_url: &str,
    ) -> Result<DlnaMediaServer> {
        let client = fira_vfs::dlna::DlnaBrowserClient::new()?;
        tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            client.fetch_device_description(description_url),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "dlna inspect timed out"))?
    }

    /// 浏览 DLNA MediaServer `ContentDirectory:1` 指定容器的子目录与视频列表（根容器通常为 `"0"`）。
    pub async fn browse_dlna_media_server(
        &self,
        control_url: &str,
        object_id: &str,
        start: u32,
        count: u32,
    ) -> Result<DlnaBrowsePage> {
        let client = fira_vfs::dlna::DlnaBrowserClient::new()?;
        tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            client.browse_children(control_url, object_id, start, count),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "dlna browse timed out"))?
    }


    /// 新增媒体源。
    pub async fn add_source(&self, config: SourceConfig) -> Result<SourceId> {
        validate_source_config(&config)?;
        let id = self.library.add_source(config).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(id)
    }

    /// 修改已保存媒体源（`config.id` 必须存在），并驱逐旧 VFS 连接缓存以便按新配置重连。
    pub async fn update_source(&self, config: SourceConfig) -> Result<()> {
        let id = config
            .id
            .ok_or_else(|| FiraError::invalid("update_source requires a source id"))?;
        validate_source_config(&config)?;
        self.library.update_source(config).await?;
        self.invalidate_vfs_cache_for_source(id);
        self.direct_cache.clear_source(id);
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(())
    }

    /// 持久化更新单个媒体源的扫描模式（`all` / `selected` / `on_demand` / `direct`，`SRC-08`）。
    pub async fn set_source_scan_mode(&self, id: SourceId, mode: SourceScanMode) -> Result<()> {
        if mode.is_direct() {
            let rec = self.library.get_source(id).await?;
            if !is_media_server(rec.config.kind) {
                return Err(FiraError::invalid(
                    "direct scan_mode is only supported for jellyfin, emby, and plex sources",
                ));
            }
        }
        self.library.set_source_scan_mode(id, mode).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(())
    }

    /// 读取单个媒体源当前的扫描模式（`all` / `selected` / `on_demand`）。
    pub async fn get_source_scan_mode(&self, id: SourceId) -> Result<SourceScanMode> {
        let rec = self.library.get_source(id).await?;
        Ok(rec.config.scan_mode())
    }


    /// 试连未保存或待编辑的媒体源配置（列出 `root_path`，带 20 秒超时）。
    ///
    /// 若提供 `ephemeral_password` 则优先使用该临时密码，否则按 `config.credential_ref`
    /// 从钥匙串读取。
    pub async fn test_source(
        &self,
        config: SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<()> {
        validate_source_addresses(&config)?;
        if is_media_server(config.kind) {
            return self.test_media_server(&config, ephemeral_password).await;
        }
        let password = self.resolve_password(&config, ephemeral_password);
        let dir = VfsPath::parse(&config.root_path).unwrap_or_else(VfsPath::root);
        let probe = async move {
            let vfs = fira_vfs::open(&config, password)?;
            vfs.list_dir(&dir).await.map(|_| ())
        };
        tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "source test timed out"))?
    }

    /// 登录 Jellyfin / Emby 并把 AccessToken 存入系统钥匙串，返回凭据引用（不向 UI 回传 token）。
    pub async fn server_login(
        &self,
        kind: SourceKind,
        address: &str,
        username: &str,
        password: &str,
    ) -> Result<String> {
        self.server_login_with_tls(kind, address, username, password, false)
            .await
    }

    /// 登录 Jellyfin / Emby（支持显式 opt-in 自签名/无效 TLS 证书），并将 AccessToken 存入系统钥匙串。
    pub async fn server_login_with_tls(
        &self,
        kind: SourceKind,
        address: &str,
        username: &str,
        password: &str,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let token = media_server::jellyfin_login_with_tls(
            kind,
            address,
            username,
            password,
            allow_insecure_tls,
        )
        .await?;
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::internal("credential store unavailable"))?;
        let cred_ref = format!("fira_server_{}", uuid::Uuid::new_v4().simple());
        store.set(&cred_ref, &token)?;
        Ok(cred_ref)
    }

    // ------------------------------------------------------------------------
    // 家庭用户档案与家长控制（NOD-05）
    // ------------------------------------------------------------------------


    async fn test_media_server(
        &self,
        config: &SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<()> {
        let base_urls = media_server::server_base_urls_for_network(config, self.is_network_away())?;
        let secret = self.resolve_password(config, ephemeral_password.clone());
        let insecure_tls = config.allow_insecure_tls();
        let probe = async {
            let mut last_err: Option<FiraError> = None;
            for base_url in &base_urls {
                let attempt = match config.kind {
                    SourceKind::Jellyfin | SourceKind::Emby => {
                        let username = config
                            .options
                            .get("username")
                            .map(String::as_str)
                            .unwrap_or("");
                        if let Some(password) =
                            ephemeral_password.as_deref().filter(|p| !p.is_empty())
                        {
                            if !username.trim().is_empty() {
                                // 明文字段按密码处理：先登录验证（返回的 token 不落盘）。
                                media_server::jellyfin_login_with_tls(
                                    config.kind,
                                    base_url,
                                    username,
                                    password,
                                    insecure_tls,
                                )
                                .await
                                .map(|_| ())
                            } else {
                                media_server::jellyfin_ping_with_tls(
                                    config.kind,
                                    base_url,
                                    password,
                                    insecure_tls,
                                )
                                .await
                            }
                        } else {
                            let token = secret.as_deref().ok_or_else(|| {
                                FiraError::new(ErrorCode::Auth, "missing Jellyfin credential")
                            })?;
                            media_server::jellyfin_ping_with_tls(
                                config.kind,
                                base_url,
                                token,
                                insecure_tls,
                            )
                            .await
                        }
                    }
                    SourceKind::Plex => {
                        let token = secret
                            .as_deref()
                            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing Plex token"))?;
                        media_server::plex_ping_with_tls(base_url, token, insecure_tls).await
                    }
                    _ => Err(FiraError::unsupported("unsupported media server kind")),
                };
                match attempt {
                    Ok(()) => return Ok(()),
                    Err(err) if err.code == ErrorCode::Network => {
                        last_err = Some(err);
                    }
                    Err(err) => return Err(err),
                }
            }
            Err(last_err.unwrap_or_else(|| {
                FiraError::new(ErrorCode::Network, "all media server URLs failed")
            }))
        };
        tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "media server test timed out"))?
    }

    /// 枚举服务器上的 SMB 共享或 NFS 导出（支持未保存配置 + 临时密码，带 20 秒超时）。
    pub async fn list_shares(
        &self,
        config: SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Result<Vec<ShareInfo>> {
        validate_source_addresses(&config)?;
        let password = self.resolve_password(&config, ephemeral_password);
        tokio::time::timeout(REMOTE_OP_TIMEOUT, fira_vfs::list_shares(&config, password))
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "listing shares timed out"))?
    }

    /// 浏览未保存媒体源配置下的指定子目录（添加 SMB / WebDAV / NFS / SFTP 时选目录用，带 20 秒超时）。
    pub async fn browse_source(
        &self,
        config: SourceConfig,
        path: &str,
        ephemeral_password: Option<String>,
    ) -> Result<SourceListing> {
        validate_source_addresses(&config)?;
        if !config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources can be browsed",
            ));
        }
        let dir = VfsPath::parse(path)
            .ok_or_else(|| FiraError::invalid("browse path must not contain .."))?;
        let password = self.resolve_password(&config, ephemeral_password);
        let probe = async move {
            let vfs = fira_vfs::open(&config, password)?;
            vfs.list_dir(&dir).await
        };
        let entries = tokio::time::timeout(REMOTE_OP_TIMEOUT, probe)
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "browse timed out"))??;
        Ok(SourceListing::from_entries(entries))
    }

    /// 浏览已保存媒体源的指定目录：复用 VFS 连接缓存并标注已入库文件与子目录（带 20 秒超时）。
    pub async fn browse_saved_source(
        &self,
        source_id: SourceId,
        path: &str,
    ) -> Result<SourceListing> {
        let record = self.library.get_source(source_id).await?;
        if !record.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources can be browsed",
            ));
        }
        let dir = VfsPath::parse(path)
            .ok_or_else(|| FiraError::invalid("browse path must not contain .."))?;
        let vfs = self.vfs_for_source(&record.config)?;
        let entries = tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.list_dir(&dir))
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "browse timed out"))??;
        let (imported_files, imported_folders) = self
            .library
            .imported_in_dir(source_id, dir.as_str())
            .await
            .unwrap_or_default();
        Ok(SourceListing::from_entries_with_imported(
            entries,
            &imported_files,
            &imported_folders,
        ))
    }

    /// 自动发现当前设备上的常见本地视频目录（VLC 风格零配置发现）。
    pub fn discover_local_media_folders(&self) -> Vec<LocalMediaFolder> {
        local_discovery::discover_local_media_folders()
    }


    /// 删除媒体源并原子级联清理其影视库条目、取消进行中的扫描/离线下载并释放 VFS、Direct Mode 与缩略图缓存。
    pub async fn delete_source(&self, id: SourceId) -> Result<()> {
        // 1. 立即通知该源任何进行中的扫描任务取消，防止后台扫库竞态回写已删源条目。
        if let Ok(mut scans) = self.active_scans.write() {
            if let Some(flag) = scans.remove(&id) {
                flag.store(true, Ordering::Release);
            }
        }
        // 2. 释放 VFS、Direct Mode 与 Trickplay 缓存。
        self.invalidate_vfs_cache_for_source(id);
        self.direct_cache.clear_source(id);
        if let Ok(mut dtc) = self.direct_trickplay_cache.write() {
            dtc.retain(|(sid, _), _| *sid != id);
        }

        // 3. 在单事务中彻底清理源、文件、独占影视条目、父剧集、FTS5 索引、观影进度、跳过区间与片单/演职员/类型关联。
        let report = self.library.delete_source_and_report(id).await?;

        // 4. 取消被移除条目关联的离线下载任务并清理磁盘缓存与缩略图缓存。
        self.cleanup_purged_item_artifacts(&report.removed_item_ids, &report.removed_offline_paths)
            .await;

        // 5. 顺带清理数据库内可能存在的历史遗留孤立条目，保证删除后片库 100% 同步。
        if let Ok(extra) = self.library.purge_orphan_media().await {
            if extra.has_changes() {
                self.cleanup_purged_item_artifacts(
                    &extra.removed_item_ids,
                    &extra.removed_offline_paths,
                )
                .await;
            }
        }

        // 6. 若该源关联的钥匙串凭据不再被其他媒体源引用，一并安全清除。
        if let (Some(cred_ref), Some(store)) = (&report.orphan_credential_ref, &self.credentials) {
            let _ = store.delete(cred_ref);
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }


    pub(crate) fn resolve_password(
        &self,
        config: &SourceConfig,
        ephemeral_password: Option<String>,
    ) -> Option<String> {
        if let Some(pwd) = ephemeral_password.filter(|p| !p.is_empty()) {
            return Some(pwd);
        }
        match (&config.credential_ref, &self.credentials) {
            (Some(cref), Some(store)) if !cref.trim().is_empty() => store.get(cref),
            _ => None,
        }
    }


    /// Invalidate all cached VFS handles (across all failover policies) for a source ID.
    pub(crate) fn invalidate_vfs_cache_for_source(&self, id: SourceId) {
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.retain(|(sid, _), _| *sid != id);
        }
    }

    /// Open (or reuse cached) VFS handle for a source using an explicit [`fira_vfs::FailoverPolicy`].
    pub(crate) fn vfs_for_source_with_policy(
        &self,
        config: &SourceConfig,
        policy: fira_vfs::FailoverPolicy,
    ) -> Result<Arc<dyn Vfs>> {
        if let Some(id) = config.id {
            if let Ok(cache) = self.vfs_cache.read() {
                if let Some(existing) = cache.get(&(id, policy.not_found)) {
                    return Ok(existing.clone());
                }
            }
        }
        let password = self.resolve_password(config, None);
        let mut effective = config.clone();
        effective.addresses =
            order_addresses_for_network(&config.addresses, self.is_network_away());
        let vfs = fira_vfs::open_with_policy(&effective, password, policy)?;
        if let Some(id) = config.id {
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.insert((id, policy.not_found), vfs.clone());
            }
        }
        Ok(vfs)
    }

    /// Open VFS handle with scan failover policy ([`fira_vfs::FailoverPolicy::for_scan`]):
    /// fast-fails on confirmed `NotFound` from a verified mirror.
    pub(crate) fn vfs_for_scan(&self, config: &SourceConfig) -> Result<Arc<dyn Vfs>> {
        self.vfs_for_source_with_policy(config, fira_vfs::FailoverPolicy::for_scan())
    }

    /// Open VFS handle with playback failover policy ([`fira_vfs::FailoverPolicy::for_playback`]):
    /// falls back to alternate mirrors on `NotFound` for async-replicated NAS / primary-backup setups.
    pub(crate) fn vfs_for_playback(&self, config: &SourceConfig) -> Result<Arc<dyn Vfs>> {
        self.vfs_for_source_with_policy(config, fira_vfs::FailoverPolicy::for_playback())
    }

    /// Open VFS handle with default scan/browse failover policy.
    pub(crate) fn vfs_for_source(&self, config: &SourceConfig) -> Result<Arc<dyn Vfs>> {
        self.vfs_for_scan(config)
    }
}

pub(crate) fn validate_source_addresses(config: &SourceConfig) -> Result<()> {
    if config.addresses.is_empty() || config.addresses.iter().all(|a| a.trim().is_empty()) {
        return Err(FiraError::invalid("source must have at least one address"));
    }
    Ok(())
}

pub(crate) fn is_media_server(kind: SourceKind) -> bool {
    matches!(
        kind,
        SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex
    )
}


pub(crate) fn validate_source_config(config: &SourceConfig) -> Result<()> {
    validate_source_addresses(config)?;
    if let Some(raw_mode) = config
        .options
        .get(SCAN_MODE_OPTION_KEY)
        .map(String::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let Some(parsed) = SourceScanMode::parse(raw_mode) else {
            return Err(FiraError::invalid(format!(
                "unsupported scan_mode '{raw_mode}' (expected all|selected|on_demand|direct)"
            )));
        };
        if parsed.is_direct() && !is_media_server(config.kind) {
            return Err(FiraError::invalid(
                "direct scan_mode is only supported for jellyfin, emby, and plex sources",
            ));
        }
    }
    for addr in &config.addresses {
        if fira_vfs::address_has_secret(addr) {
            return Err(FiraError::invalid(
                "source address must not contain inline password or secret; store it via credential_ref",
            ));
        }
    }
    if is_media_server(config.kind) {
        media_server::server_base_url(config)?;
    } else if config.kind.is_filesystem() && config.kind != SourceKind::Local {
        // 尽早校验远程源地址格式（如 SMB 缺少共享名、WebDAV/OpenList 缺少 http(s)://），
        // 避免保存无效地址后在扫描阶段才报模糊错误。
        let _ = fira_vfs::open(config, None)?;
    }
    Ok(())
}

pub(crate) fn join_local_path(base: &str, rel: &str) -> String {
    let mut path = PathBuf::from(base);
    for seg in rel
        .split(['/', '\\'])
        .filter(|s| !s.is_empty() && *s != "." && *s != "..")
    {
        path.push(seg);
    }
    path.to_string_lossy().to_string()
}

