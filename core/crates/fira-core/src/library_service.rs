// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Library browsing, watched/favorite state, collections, health checks, and maintenance on [`FiraCore`].

use crate::{
    media_server, sync_engine, FiraCore, CRED_AI_TRANSLATOR_API_KEY, CRED_BANGUMI_ACCESS_TOKEN,
    CRED_BANGUMI_TOKEN, CRED_DANDANPLAY_APP_ID, CRED_DANDANPLAY_APP_SECRET,
    CRED_NSFW_ENDPOINT_TOKEN, CRED_OPENSUBTITLES_API_KEY, CRED_SIMKL_ACCESS_TOKEN,
    CRED_SIMKL_CLIENT_ID, CRED_TMDB_API_KEY, CRED_TRAKT_ACCESS_TOKEN, CRED_TRAKT_CLIENT_ID,
    CRED_TRAKT_CLIENT_SECRET, CRED_TRAKT_REFRESH_TOKEN,
};
use fira_library::{
    CollectionSummary, CreditInput, DuplicateVideoGroup, GenreCount, HealthIssueItem,
    HealthIssueKind, HealthSummary, ItemCredit, LibraryFilter, LibraryHealthReport,
    ManualMetadataOverride, MediaItemDetail, MediaVersionEntry, PersonDetail, PersonSearchItem,
    ViewingStats, DEFAULT_OWNER_PROFILE_UID,
};
use fira_types::{
    CoreEvent, LibraryScope, MediaItemId, MediaItemSummary, MediaKind, Result, SourceId, SourceKind,
};
use fira_vfs::VfsPath;
use std::path::PathBuf;
use std::sync::atomic::Ordering;

impl FiraCore {
    /// 清理片库内所有孤立影视条目、悬空文件/轨道与 FTS5 幽灵索引，同步释放缩略图缓存与残留离线文件，返回清理条数。
    pub async fn purge_orphan_media(&self) -> Result<u64> {
        let report = self.library.purge_orphan_media().await?;
        self.cleanup_purged_item_artifacts(&report.removed_item_ids, &report.removed_offline_paths)
            .await;
        if report.has_changes() {
            tracing::info!(
                target: "fira_core::maintenance",
                removed_items = report.removed_item_ids.len(),
                removed_dangling_files = report.removed_dangling_files,
                removed_dangling_links = report.removed_dangling_links,
                removed_dangling_fts = report.removed_dangling_fts,
                refreshed_items = report.refreshed_items,
                "purged orphan media records"
            );
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        let count = if !report.removed_item_ids.is_empty() {
            report.removed_item_ids.len() as u64
        } else {
            report.removed_dangling_files
                + report.removed_dangling_links
                + report.removed_dangling_fts
        };
        Ok(count)
    }

    pub(crate) async fn cleanup_purged_item_artifacts(
        &self,
        removed_item_ids: &[MediaItemId],
        removed_offline_paths: &[(MediaItemId, String)],
    ) {
        if !removed_item_ids.is_empty() {
            let removed_set: std::collections::HashSet<MediaItemId> =
                removed_item_ids.iter().copied().collect();
            if let Ok(mut tc) = self.trickplay_cache.write() {
                tc.retain(|k, _| !removed_set.contains(k));
            }
            if let Ok(mut tv) = self.trickplay_vfs_cache.write() {
                tv.retain(|k, _| !removed_set.contains(k));
            }
            if let Ok(mut ts) = self.trickplay_sprite_urls.write() {
                ts.retain(|(k, _), _| !removed_set.contains(k));
            }
            for item_id in removed_item_ids {
                let _ = self.offline_remove(*item_id).await;
            }
        }
        for (_, local_path) in removed_offline_paths {
            let p = PathBuf::from(local_path);
            let _ = std::fs::remove_file(&p);
            let mut part = p.as_os_str().to_os_string();
            part.push(".part");
            let _ = std::fs::remove_file(PathBuf::from(part));
        }
    }

    /// 一键清除全部应用数据（重置）：取消全部进行中的扫描与离线下载、清空 SQLite 用户表、
    /// 清理磁盘缓存目录（海报/字幕/缩略图/离线/插件/规则/IPTV）与钥匙串凭据，并广播 `LibraryChanged`。
    pub async fn reset_all_data(&self) -> Result<()> {
        // 1. 立即取消所有进行中的扫库任务并清空内存 RPC 缓存。
        if let Ok(mut scans) = self.active_scans.write() {
            for (_, flag) in scans.drain() {
                flag.store(true, Ordering::Release);
            }
        }
        if let Ok(mut rpc) = self.rpc_results.lock() {
            rpc.clear();
        }

        // 2. 取消并清理所有离线下载任务与本地文件（含 yt-download 可选插件任务）。
        self.yt_download.clear_all();
        if let Ok(downloads) = self.library.list_offline_downloads().await {
            for dl in downloads {
                let _ = self.offline_cancel(dl.item_id).await;
                let _ = self.offline_remove(dl.item_id).await;
            }
        }

        // 3. 清理全部源凭据与已知内置集成凭据，并调用凭据存储的 `clear_all`。
        if let Some(store) = &self.credentials {
            if let Ok(sources) = self.library.list_sources().await {
                for src in sources {
                    if let Some(cref) = src
                        .config
                        .credential_ref
                        .as_deref()
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                    {
                        let _ = store.delete(cref);
                    }
                }
            }
            for known_key in [
                CRED_TMDB_API_KEY,
                CRED_BANGUMI_TOKEN,
                CRED_NSFW_ENDPOINT_TOKEN,
                CRED_TRAKT_ACCESS_TOKEN,
                CRED_TRAKT_REFRESH_TOKEN,
                CRED_TRAKT_CLIENT_ID,
                CRED_TRAKT_CLIENT_SECRET,
                CRED_BANGUMI_ACCESS_TOKEN,
                CRED_SIMKL_ACCESS_TOKEN,
                CRED_SIMKL_CLIENT_ID,
                CRED_OPENSUBTITLES_API_KEY,
                CRED_DANDANPLAY_APP_ID,
                CRED_DANDANPLAY_APP_SECRET,
                CRED_AI_TRANSLATOR_API_KEY,
                sync_engine::CRED_SYNC_HTTP_TOKEN,
            ] {
                let _ = store.delete(known_key);
            }
            let _ = store.clear_all();
        }

        // 4. 清空内存缓存（VFS / DirectMode / Trickplay / 搜索候选 / 规则 / IPTV / 插件）。
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.clear();
        }
        self.direct_cache.clear_all();
        if let Ok(mut tc) = self.trickplay_cache.write() {
            tc.clear();
        }
        if let Ok(mut tv) = self.trickplay_vfs_cache.write() {
            tv.clear();
        }
        if let Ok(mut ts) = self.trickplay_sprite_urls.write() {
            ts.clear();
        }
        if let Ok(mut dtc) = self.direct_trickplay_cache.write() {
            dtc.clear();
        }
        if let Ok(mut dtu) = self.direct_trickplay_tile_urls.write() {
            dtu.clear();
        }
        if let Ok(mut sc) = self.search_candidate_cache.write() {
            sc.clear();
        }
        if let Ok(mut sp) = self.scan_progress_state.write() {
            *sp = None;
        }
        if let Ok(mut ep) = self.enrich_progress_state.write() {
            *ep = None;
        }
        if let Ok(mut bc) = self.scan_batch_context.write() {
            *bc = None;
        }
        self.network_away.store(false, Ordering::Relaxed);

        if let Some(hub) = self.kazumi.get() {
            hub.clear_all();
        }
        if let Some(hub) = self.iptv.get() {
            hub.clear_all();
        }
        for plugin in self.plugin_list() {
            let _ = self.plugin_uninstall(&plugin.id);
        }

        // 5. 事务性清空数据库全部用户表（保留迁移表与默认 Owner 档案）。
        self.library.reset_all_data().await?;

        // 5b. 清空 L1 内存与 L2 持久化磁盘播放块缓存（包含活跃引脚目录）。
        let _ = self.proxy.clear_disk_cache(true).await;

        // 6. 清理 data_dir 下磁盘缓存目录与外围配置文件（不动已打开的 SQLite 数据库文件）。
        for sub_dir in [
            "artwork",
            "subtitles",
            "trickplay",
            "offline",
            "cache",
            "danmaku",
            "kazumi_rules",
            "iptv",
            "plugins",
            "tools",
        ] {
            let target = self.data_dir.join(sub_dir);
            if target.exists() {
                let _ = std::fs::remove_dir_all(&target);
            }
        }
        let _ = std::fs::remove_file(self.data_dir.join("connect_peers.json"));

        tracing::info!(
            target: "fira_core::maintenance",
            data_dir = %self.data_dir.display(),
            "completed full app data reset"
        );

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 获取 Jellyfin 风格的「接下来观看（Next Up）」分集列表（自动按当前激活家庭档案隔离与分级过滤）。
    pub async fn list_next_up_episodes(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_next_up_episodes_for_profile(Some(active.id), limit)
            .await
    }

    /// 获取 Jellyfin 风格的「更多类似内容（More Like This）」本地相似影视推荐（按当前激活家庭档案过滤）。
    pub async fn list_similar_items(
        &self,
        item_id: MediaItemId,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_similar_items_for_profile(item_id, Some(active.id), limit)
            .await
    }

    /// 原子批量标记整部剧集或指定季的全部单集为「已看」或「未看」（按当前激活家庭档案隔离）。
    pub async fn mark_series_or_season_watched(
        &self,
        series_id: MediaItemId,
        season_no: Option<i32>,
        watched: bool,
    ) -> Result<u32> {
        let active = self.get_active_profile().await?;
        let updated = self
            .library
            .mark_series_or_season_watched_for_profile(series_id, season_no, watched, active.id)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(updated)
    }

    // -----------------------------------------------------------------------
    // 演职员、类型标签、多维筛选与多版本聚合（LIB-08 / LIB-06 / SRC-09）
    // -----------------------------------------------------------------------

    /// 列出指定影片的全部演职员关联（`LIB-08`）。
    pub async fn list_item_credits(&self, item_id: MediaItemId) -> Result<Vec<ItemCredit>> {
        self.library.list_item_credits(item_id).await
    }

    /// 写入或覆盖指定影片的演职员关联（`LIB-08`）。
    pub async fn upsert_item_credits(
        &self,
        item_id: MediaItemId,
        credits: Vec<CreditInput>,
    ) -> Result<Vec<ItemCredit>> {
        self.library.upsert_item_credits(item_id, credits).await
    }

    /// 查询演职员完整资料及其在本地片库参演/主创的全部电影与剧集（按当前激活家庭档案分级过滤，`LIB-08`）。
    pub async fn get_person_detail(&self, person_id: i64) -> Result<PersonDetail> {
        let active = self.get_active_profile().await?;
        self.library
            .get_person_detail_for_profile(person_id, Some(active.id))
            .await
    }

    /// 按姓名规范化查找演职员主键 ID（`LIB-08`）。
    pub async fn find_person_by_name(&self, name: &str) -> Result<Option<i64>> {
        self.library.find_person_by_name(name).await
    }

    /// 按关键字模糊检索多位演职员（简繁 OpenCC 归一、原名匹配、字面转义并遵循家庭档案门禁）。
    pub async fn search_persons_for_profile(
        &self,
        query: &str,
        limit: usize,
        profile_id: Option<i64>,
    ) -> Result<Vec<PersonSearchItem>> {
        let effective_profile_id = match profile_id {
            Some(pid) => Some(pid),
            None => self.get_active_profile().await.ok().map(|p| p.id),
        };
        self.library
            .search_persons_for_profile(query, limit, effective_profile_id)
            .await
    }

    /// 列出资料库中对当前激活家庭档案可见的全部类型标签及数量（`LIB-06`）。
    pub async fn list_genres(&self) -> Result<Vec<GenreCount>> {
        let active = self.get_active_profile().await?;
        self.library.list_genres_for_profile(Some(active.id)).await
    }

    /// 写入或更新指定影片的类型标签（`LIB-06`）。
    pub async fn upsert_item_genres(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
    ) -> Result<Vec<String>> {
        self.library.upsert_item_genres(item_id, genres).await
    }

    /// 按分类（含独立番剧视图）、类型、年份、HDR、4K/分辨率、观看状态与排序条件多维筛选资料库（自动应用当前激活家庭档案，`LIB-06`）。
    pub async fn list_items_filtered(
        &self,
        filter: LibraryFilter,
    ) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_items_filtered_for_profile(filter, Some(active.id))
            .await
    }

    /// 列出同一影片跨本机 / NAS / 媒体服务器聚合的全部可用媒体版本（按当前激活家庭档案过滤，`SRC-09`）。
    pub async fn list_item_versions(&self, item_id: MediaItemId) -> Result<Vec<MediaVersionEntry>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_item_versions_for_profile(item_id, Some(active.id))
            .await
    }

    /// 按指定家庭档案列出同一影片的全部可用媒体版本（遵守档案内容分级门禁，`SRC-09`）。
    pub async fn list_item_versions_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<Vec<MediaVersionEntry>> {
        self.library
            .list_item_versions_for_profile(item_id, Some(profile_id))
            .await
    }

    /// 按本地/局域网优先或画质优先策略为多版本影片智能选择最佳播放版本（按当前激活家庭档案过滤，`SRC-09`）。
    pub async fn select_best_version(
        &self,
        item_id: MediaItemId,
        prefer_local: bool,
    ) -> Result<Option<MediaVersionEntry>> {
        let active = self.get_active_profile().await?;
        self.library
            .select_best_version_for_profile(item_id, Some(active.id), prefer_local)
            .await
    }

    // -----------------------------------------------------------------------
    // DLNA / UPnP MediaServer 浏览（SRC-07）
    // -----------------------------------------------------------------------

    /// 显式切换单部影视条目（电影、单集或整剧）的已看/未看状态（按当前激活家庭档案隔离；主档案同步回写媒体服务器）。
    pub async fn set_item_watched(&self, item_id: MediaItemId, watched: bool) -> Result<()> {
        let active = self.get_active_profile().await?;
        self.set_item_watched_for_profile(item_id, watched, active.id)
            .await
    }

    /// 按指定家庭档案显式切换单部影视条目的已看/未看状态。
    pub async fn set_item_watched_for_profile(
        &self,
        item_id: MediaItemId,
        watched: bool,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.library.get_profile(profile_id).await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile.id)
            .await?;
        self.library
            .set_item_watched_for_profile(item_id, watched, profile.id)
            .await?;

        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            let uid = detail.summary.uid.0.clone();
            if let Ok(Some((source_id, remote_item_id))) =
                self.library.find_media_file_link_by_uid(uid).await
            {
                self.spawn_sync_server_watched(source_id, remote_item_id, watched)
                    .await;
            }
        }
        if watched {
            self.maybe_auto_clean_watched_downloads().await;
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    pub(crate) async fn spawn_sync_server_watched(
        &self,
        source_id: SourceId,
        remote_item_id: String,
        watched: bool,
    ) {
        let Ok(source) = self.library.get_source(source_id).await else {
            return;
        };
        let is_away = self.is_network_away();
        let insecure_tls = source.config.allow_insecure_tls();
        let Ok(base_url) = media_server::server_base_url_for_network(&source.config, is_away)
        else {
            return;
        };
        let Some(token) = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
        else {
            return;
        };
        if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            let kind = source.config.kind;
            tokio::spawn(async move {
                let _ = media_server::jellyfin_set_watched_with_tls(
                    kind,
                    &base_url,
                    &token,
                    &remote_item_id,
                    watched,
                    insecure_tls,
                )
                .await;
            });
        } else if source.config.kind == SourceKind::Plex {
            tokio::spawn(async move {
                let _ = media_server::plex_set_watched_with_tls(
                    &base_url,
                    &token,
                    &remote_item_id,
                    watched,
                    insecure_tls,
                )
                .await;
            });
        }
    }

    /// 显式切换剧集指定季全部单集的已看/未看状态（按当前激活家庭档案隔离），返回更新分集数。
    pub async fn set_season_watched(
        &self,
        series_id: MediaItemId,
        season_number: i32,
        watched: bool,
    ) -> Result<u32> {
        let active = self.get_active_profile().await?;
        let detail = self
            .library
            .get_media_detail_for_profile(series_id, active.id)
            .await
            .ok();
        let updated = self
            .library
            .set_season_watched_for_profile(series_id, season_number, watched, active.id)
            .await?;
        if active.uid == DEFAULT_OWNER_PROFILE_UID {
            if let Some(detail) = detail {
                let mut targets: Vec<(SourceId, String)> = Vec::new();
                for ep in detail
                    .episodes
                    .iter()
                    .filter(|e| e.season_no == Some(season_number as u32))
                {
                    if let Ok(Some(link)) = self
                        .library
                        .find_media_file_link_by_uid(ep.uid.0.clone())
                        .await
                    {
                        targets.push(link);
                    }
                }
                for (source_id, remote_id) in targets {
                    self.spawn_sync_server_watched(source_id, remote_id, watched)
                        .await;
                }
            }
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(updated)
    }

    /// 切换单部影视条目的收藏状态，并在主档案且关联媒体服务器（Jellyfin/Emby/Plex）时异步回写服务端。
    pub async fn set_favorite(&self, item_id: MediaItemId, favorite: bool) -> Result<()> {
        let active = self.get_active_profile().await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, active.id)
            .await
            .ok();
        self.library.set_favorite(item_id, favorite).await?;

        if active.uid == DEFAULT_OWNER_PROFILE_UID {
            if let Some(detail) = detail {
                if let Ok(Some((source_id, remote_item_id))) = self
                    .library
                    .find_media_file_link_by_uid(detail.summary.uid.0)
                    .await
                {
                    if let Ok(source) = self.library.get_source(source_id).await {
                        let is_away = self.is_network_away();
                        let insecure_tls = source.config.allow_insecure_tls();
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby)
                            {
                                let kind = source.config.kind;
                                tokio::spawn(async move {
                                    let _ = media_server::jellyfin_set_favorite_with_tls(
                                        kind,
                                        &base_url,
                                        &token,
                                        &remote_item_id,
                                        favorite,
                                        insecure_tls,
                                    )
                                    .await;
                                });
                            } else if source.config.kind == SourceKind::Plex {
                                tokio::spawn(async move {
                                    let _ = media_server::plex_set_favorite_with_tls(
                                        &base_url,
                                        &token,
                                        &remote_item_id,
                                        favorite,
                                        insecure_tls,
                                    )
                                    .await;
                                });
                            }
                        }
                    }
                }
            }
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 清除单个条目的「继续观看」未看完续播断点（按当前激活家庭档案隔离，不将其标记为已看）。
    ///
    /// 若当前为主档案且该条目关联自 Jellyfin / Emby / Plex 且原本处于未看完进行中状态，
    /// 也会在后台尽力向服务端上报 `position_ms = 0, is_watched = false` 以同步移除继续观看。
    pub async fn clear_watch_progress(&self, item_id: MediaItemId) -> Result<()> {
        let active = self.get_active_profile().await?;
        self.clear_watch_progress_for_profile(item_id, active.id)
            .await
    }

    /// 按指定家庭档案清除单个条目的未看完续播断点。
    pub async fn clear_watch_progress_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.library.get_profile(profile_id).await?;
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile.id)
            .await?;
        let was_in_progress = !detail.summary.is_watched && detail.summary.position_ms > 0;
        let mut cleared_owner_uids: Vec<String> = Vec::new();
        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            if was_in_progress {
                cleared_owner_uids.push(detail.summary.uid.0.clone());
            }
            if detail.summary.kind == MediaKind::Series {
                for ep in &detail.episodes {
                    if !ep.is_watched && ep.position_ms > 0 {
                        cleared_owner_uids.push(ep.uid.0.clone());
                    }
                }
            }
        }
        self.library
            .clear_watch_progress_for_profile(item_id, profile.id)
            .await?;

        for cleared_uid in &cleared_owner_uids {
            let _ = self.lan_sync_record_tombstone(cleared_uid).await;
        }

        if profile.uid == DEFAULT_OWNER_PROFILE_UID && was_in_progress {
            let uid = detail.summary.uid.0.clone();
            let dur_ms = detail.summary.duration_ms;
            if let Ok(Some((source_id, remote_item_id))) =
                self.library.find_media_file_link_by_uid(uid).await
            {
                if let Ok(source) = self.library.get_source(source_id).await {
                    let is_away = self.is_network_away();
                    let insecure_tls = source.config.allow_insecure_tls();
                    if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            let kind = source.config.kind;
                            tokio::spawn(async move {
                                let _ = media_server::jellyfin_report_progress_with_tls(
                                    kind,
                                    &base_url,
                                    &token,
                                    &remote_item_id,
                                    0,
                                    false,
                                    insecure_tls,
                                )
                                .await;
                            });
                        }
                    } else if source.config.kind == SourceKind::Plex {
                        if let (Ok(base_url), Some(token)) = (
                            media_server::server_base_url_for_network(&source.config, is_away),
                            self.resolve_password(&source.config, None)
                                .filter(|t| !t.trim().is_empty()),
                        ) {
                            tokio::spawn(async move {
                                let _ = media_server::plex_report_progress_with_tls(
                                    &base_url,
                                    &token,
                                    &remote_item_id,
                                    0,
                                    dur_ms,
                                    false,
                                    insecure_tls,
                                )
                                .await;
                            });
                        }
                    }
                }
            }
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 手动覆盖单部影视条目的元数据 / `overlay_json` / 外部数据库 ID 绑定，并入队跨设备同步。
    pub async fn set_manual_metadata_override(
        &self,
        item_id: MediaItemId,
        override_data: ManualMetadataOverride,
    ) -> Result<()> {
        self.library
            .set_manual_metadata_override(item_id, override_data)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 按当前激活家庭档案获取「继续观看」列表（严格隔离进度并执行儿童/分级过滤）。
    pub async fn list_continue_watching(&self, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_continue_watching_for_profile(active.id, limit)
            .await
    }

    /// 按当前激活家庭档案执行多语言全文检索（在分页/LIMIT 前强制执行儿童模式与分级过滤）。
    pub async fn search_media(&self, query: &str, limit: u32) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .search_media_for_profile(active.id, query, limit)
            .await
    }

    /// 按当前激活家庭档案读取条目详情（强制执行内容分级门禁并返回当前档案独立观影进度）。
    pub async fn get_media_detail(&self, item_id: MediaItemId) -> Result<MediaItemDetail> {
        let active = self.get_active_profile().await?;
        self.library
            .get_media_detail_for_profile(item_id, active.id)
            .await
    }

    /// 获取观影与片库统计总览（按当前激活家庭档案隔离与分级过滤）。
    pub async fn viewing_stats(&self, recent_limit: u32) -> Result<ViewingStats> {
        let active = self.get_active_profile().await?;
        self.library
            .viewing_stats_for_profile(Some(active.id), recent_limit)
            .await
    }

    /// 列出全部自定义片单与智能片单（按当前激活家庭档案隔离与分级过滤）。
    pub async fn list_collections(&self) -> Result<Vec<CollectionSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_collections_for_profile(Some(active.id))
            .await
    }

    /// 创建自定义或智能片单。
    pub async fn create_collection(
        &self,
        name: String,
        description: String,
        is_smart: bool,
        smart_rules_json: Option<String>,
    ) -> Result<i64> {
        let id = self
            .library
            .create_collection(name, description, is_smart, smart_rules_json)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(id)
    }

    /// 更新片单信息或智能规则。
    pub async fn update_collection(
        &self,
        id: i64,
        name: String,
        description: String,
        smart_rules_json: Option<String>,
    ) -> Result<()> {
        self.library
            .update_collection(id, name, description, smart_rules_json)
            .await
    }

    /// 删除片单。
    pub async fn delete_collection(&self, id: i64) -> Result<()> {
        self.library.delete_collection(id).await
    }

    /// 向手动片单加入影片。
    pub async fn add_to_collection(&self, collection_id: i64, item_id: MediaItemId) -> Result<()> {
        self.library.add_to_collection(collection_id, item_id).await
    }

    /// 从手动片单移出影片。
    pub async fn remove_from_collection(
        &self,
        collection_id: i64,
        item_id: MediaItemId,
    ) -> Result<()> {
        self.library
            .remove_from_collection(collection_id, item_id)
            .await
    }

    /// 获取片单内的影片列表（按当前激活家庭档案隔离并排除 NSFW 与超龄内容）。
    pub async fn list_collection_items(&self, collection_id: i64) -> Result<Vec<MediaItemSummary>> {
        let active = self.get_active_profile().await?;
        self.library
            .list_collection_items_for_profile(collection_id, Some(active.id))
            .await
    }

    /// 查询某部影片所属的手动片单 ID 列表。
    pub async fn list_item_collection_ids(&self, item_id: MediaItemId) -> Result<Vec<i64>> {
        self.library.list_item_collection_ids(item_id).await
    }

    /// 获取媒体库健康总览。
    pub async fn health_summary(&self) -> Result<HealthSummary> {
        self.library.health_summary().await
    }

    /// 生成完整的媒体库健康诊断报告（总览、重复影片、失效文件、缺失海报、未匹配元数据与光盘/BDMV 条目）。
    pub async fn health_report(&self, limit: u32) -> Result<LibraryHealthReport> {
        self.library.health_report(limit).await
    }

    /// 列出重复影片分组。
    pub async fn health_duplicates(&self) -> Result<Vec<DuplicateVideoGroup>> {
        self.library.health_duplicates().await
    }

    /// 按类型列出库健康问题条目。
    pub async fn health_issues(
        &self,
        kind: HealthIssueKind,
        limit: u32,
    ) -> Result<Vec<HealthIssueItem>> {
        self.library.health_issues(kind, limit).await
    }

    /// 删除重复影片文件（可选同时从磁盘/NAS 删除源文件）。
    pub async fn health_remove_file(&self, file_id: i64, delete_from_disk: bool) -> Result<bool> {
        if delete_from_disk {
            if let Some(fref) = self.library.get_media_file_ref(file_id).await? {
                let source = self.library.get_source(fref.source_id).await?;
                if source.config.kind.is_filesystem() {
                    let vfs = self.vfs_for_source(&source.config)?;
                    if let Some(vpath) = VfsPath::parse(&fref.path) {
                        vfs.delete_file(&vpath).await?;
                    }
                }
            }
        }
        let removed = self.library.remove_media_file(file_id).await?;
        if removed {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(removed)
    }

    /// 清理所有失效的本地文件记录与孤立条目。
    pub async fn health_prune_missing(&self) -> Result<u64> {
        let removed = self.library.prune_missing_files().await?;
        if removed > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(removed)
    }
}
