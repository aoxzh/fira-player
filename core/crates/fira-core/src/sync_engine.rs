// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 跨设备同步引擎（.fira/sync NAS 目录通道 + HTTP 节点通道）。
//!
//! 职责很窄：
//! 1. 推送：把 sync_outbox 里攒下的本机操作追加到自己设备的日志里；
//! 2. 拉取并物化：读其他设备的日志，按字段级 LWW 合并后写回本地 SQLite。
//!
//! 通道是 NAS / 本地共享目录上的 .fira/sync/<device_id>/（[NasFolderChannel]），
//! 或对接节点的 HTTP 通道（[HttpSyncChannel]）。哪台设备写哪一份日志由协议保证
//! （只写自己目录），合并顺序与输入顺序无关（见 fira_sync::merge）。

use crate::FiraCore;
use fira_library::Library;
use fira_sync::{Hlc, HttpSyncChannel, NasFolderChannel, SyncChannel};
use fira_types::{
    now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, Result, SourceId, SyncState,
};
use std::sync::Arc;

/// 本机同步设置键（均以 sync. 开头，仅保留在本机不参与跨设备同步）。
pub const SETTING_ENABLED: &str = "sync.enabled";
/// 通道类型：nas（共享目录）或 http（同步节点）。
pub const SETTING_CHANNEL: &str = "sync.channel";
/// NAS 通道所用的已保存媒体源 ID。
pub const SETTING_SOURCE_ID: &str = "sync.source_id";
/// HTTP 通道节点地址。
pub const SETTING_HTTP_URL: &str = "sync.http_url";
/// 最近一次成功同步时间（Unix 毫秒）。
pub const SETTING_LAST_SYNC_AT: &str = "sync.last_sync_at";
/// 最近一次推送操作数。
pub const SETTING_LAST_PUSHED: &str = "sync.last_pushed";
/// 最近一次拉取操作数。
pub const SETTING_LAST_PULLED: &str = "sync.last_pulled";
/// 最近一次物化应用数。
pub const SETTING_LAST_APPLIED: &str = "sync.last_applied";
/// 最近一次待匹配暂存数。
pub const SETTING_LAST_PENDING_MATCH: &str = "sync.last_pending_match";
/// 最近一次同步错误信息（成功后清空）。
pub const SETTING_LAST_ERROR: &str = "sync.last_error";

/// 经 `set_setting` 路由的零 FRB 命令键：显式重试回放扫库前暂存的待匹配同步字段。
pub const CMD_SYNC_REPLAY_PENDING: &str = "__fira_cmd__:sync:replay_pending";
/// `CMD_SYNC_REPLAY_PENDING` 执行结果 JSON 写入键。
pub const CMD_RESULT_SYNC_REPLAY_PENDING: &str = "__fira_cmd_result__:sync:replay_pending";
/// 经 `get_setting` 路由的零 FRB 查询键：读取实时待匹配条数与最近一次待匹配数。
pub const QUERY_SYNC_PENDING_STATS: &str = "__fira_query__:sync:pending_stats";

/// 系统钥匙串中保存 HTTP 同步节点 Bearer Token 的固定引用。
pub const CRED_SYNC_HTTP_TOKEN: &str = "sync_http_token";

/// 一次同步的结果。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SyncReport {
    /// 推送出去的操作数。
    pub pushed: u64,
    /// 从其他设备读到的操作数。
    pub pulled: u64,
    /// 实际改动了本地状态的字段/行数。
    pub applied: u64,
    /// 目标媒体/片单尚未入库、暂存等待扫库匹配的操作数。
    pub pending_match: u64,
    /// 物化的观影进度条目数。
    pub watch_progress: u64,
    /// 更新的收藏状态条数。
    pub favorites: u64,
    /// 更新的设置项条数。
    pub settings: u64,
    /// 物化的自定义片单与片单条目变更数。
    pub collections: u64,
    /// 物化的手动元数据覆盖与外部 ID 绑定变更数。
    pub metadata_overrides: u64,
}

/// 当前同步配置视图（敏感 token 仅以布尔值暴露）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncConfig {
    /// 是否启用同步。
    pub enabled: bool,
    /// 通道类型：nas / http。
    pub channel: String,
    /// NAS 通道所用媒体源 ID。
    pub source_id: Option<i64>,
    /// NAS 通道所用媒体源名称。
    pub source_name: Option<String>,
    /// HTTP 同步节点地址。
    pub http_url: String,
    /// 是否已保存 HTTP 节点 Token（存于系统钥匙串）。
    pub http_token_saved: bool,
    /// 本机同步设备 ID。
    pub device_id: String,
    /// 最近一次成功同步时间。
    pub last_sync_at: Option<i64>,
    /// 最近一次推送操作数。
    pub last_pushed: u64,
    /// 最近一次拉取操作数。
    pub last_pulled: u64,
    /// 最近一次物化应用数。
    pub last_applied: u64,
    /// 最近一次同步待匹配操作数。
    pub last_pending_match: u64,
    /// 当前 SQLite 中尚未匹配的暂存同步字段总数。
    pub pending_match_count: u64,
    /// 最近一次同步错误。
    pub last_error: Option<String>,
}

/// 修改同步配置的输入。
#[derive(Debug, Clone, Default)]
pub struct SyncConfigureInput {
    /// 是否启用同步。
    pub enabled: bool,
    /// 通道类型：nas / http。
    pub channel: String,
    /// NAS 通道媒体源 ID。
    pub source_id: Option<i64>,
    /// HTTP 节点地址。
    pub http_url: Option<String>,
    /// 新写入钥匙串的 HTTP Token（为空表示保持不变，除非 clear）。
    pub http_token: Option<String>,
    /// 清除已保存的 HTTP Token。
    pub clear_http_token: bool,
}

/// 推送本机待发操作到通道并确认删除队列前缀。
pub async fn push_ops(channel: &dyn SyncChannel, library: &Library, limit: u32) -> Result<u64> {
    let ops = library.list_pending_sync_ops(limit).await?;
    if ops.is_empty() {
        return Ok(0);
    }
    let hlcs: Vec<String> = ops.iter().map(|op| op.hlc.to_string()).collect();
    channel.push(&ops).await?;
    library.ack_pending_sync_ops(hlcs).await?;
    Ok(ops.len() as u64)
}

/// 拉取其他设备的操作并按字段级 LWW 合并物化到本地库。
pub async fn pull_and_apply(
    channel: &dyn SyncChannel,
    library: &Library,
    device_id: &str,
) -> Result<SyncReport> {
    let remote_devices: Vec<String> = channel
        .devices()
        .await?
        .into_iter()
        .filter(|d| d != device_id)
        .collect();
    let stored = library.sync_cursors(channel.name().to_string()).await?;
    let mut since: Vec<(String, Hlc)> = Vec::new();
    for (device, raw) in stored {
        if !remote_devices.is_empty() && !remote_devices.iter().any(|d| d == &device) {
            continue;
        }
        if let Some(hlc) = Hlc::parse(&raw) {
            since.push((device, hlc));
        }
    }
    let ops = channel.pull(&since).await?;
    if ops.is_empty() {
        let replay = library.replay_pending_sync_ops().await?;
        return Ok(SyncReport {
            pushed: 0,
            pulled: 0,
            applied: replay.applied,
            pending_match: replay.pending_match,
            watch_progress: replay.watch_progress,
            favorites: replay.favorites,
            settings: replay.settings,
            collections: replay.collections,
            metadata_overrides: replay.metadata_overrides,
        });
    }
    let summary = library
        .apply_remote_sync_ops(channel.name().to_string(), ops)
        .await?;
    Ok(SyncReport {
        pushed: 0,
        pulled: summary.received,
        applied: summary.applied,
        pending_match: summary.pending_match,
        watch_progress: summary.watch_progress,
        favorites: summary.favorites,
        settings: summary.settings,
        collections: summary.collections,
        metadata_overrides: summary.metadata_overrides,
    })
}

/// 完整同步一轮（先推送本机操作，再拉取并物化远端操作）。
pub async fn sync_once(channel: &dyn SyncChannel, library: &Library) -> Result<SyncReport> {
    let device_id = library.local_device_id().await?;
    let pushed = push_ops(channel, library, 1000).await?;
    let mut report = pull_and_apply(channel, library, &device_id).await?;
    report.pushed = pushed;
    Ok(report)
}

async fn get_setting_or(library: &Library, key: &str, default: &str) -> String {
    library
        .get_setting(key.to_string())
        .await
        .ok()
        .flatten()
        .unwrap_or_else(|| default.to_string())
}

async fn get_setting_opt(library: &Library, key: &str) -> Option<String> {
    library
        .get_setting(key.to_string())
        .await
        .ok()
        .flatten()
        .filter(|v| !v.trim().is_empty())
}

impl FiraCore {
    /// 读取当前同步配置（不回传任何明文令牌）。
    pub async fn sync_config(&self) -> Result<SyncConfig> {
        let device_id = self.library.local_device_id().await?;
        let enabled = get_setting_or(&self.library, SETTING_ENABLED, "false").await == "true";
        let channel = get_setting_or(&self.library, SETTING_CHANNEL, "nas").await;
        let source_id = get_setting_opt(&self.library, SETTING_SOURCE_ID)
            .await
            .and_then(|s| s.parse::<i64>().ok());
        let source_name = if let Some(id) = source_id {
            self.library
                .get_source(SourceId(id))
                .await
                .ok()
                .map(|s| s.config.name)
        } else {
            None
        };
        let http_url = get_setting_or(&self.library, SETTING_HTTP_URL, "").await;
        let http_token_saved = self
            .credentials
            .as_ref()
            .and_then(|c| c.get(CRED_SYNC_HTTP_TOKEN))
            .is_some_and(|v| !v.trim().is_empty());
        let last_sync_at = get_setting_opt(&self.library, SETTING_LAST_SYNC_AT)
            .await
            .and_then(|s| s.parse::<i64>().ok());
        let last_pushed = get_setting_or(&self.library, SETTING_LAST_PUSHED, "0")
            .await
            .parse::<u64>()
            .unwrap_or(0);
        let last_pulled = get_setting_or(&self.library, SETTING_LAST_PULLED, "0")
            .await
            .parse::<u64>()
            .unwrap_or(0);
        let last_applied = get_setting_or(&self.library, SETTING_LAST_APPLIED, "0")
            .await
            .parse::<u64>()
            .unwrap_or(0);
        let last_pending_match = get_setting_or(&self.library, SETTING_LAST_PENDING_MATCH, "0")
            .await
            .parse::<u64>()
            .unwrap_or(0);
        let pending_match_count = self.library.pending_sync_match_count().await?;
        let last_error = get_setting_opt(&self.library, SETTING_LAST_ERROR).await;
        Ok(SyncConfig {
            enabled,
            channel,
            source_id,
            source_name,
            http_url,
            http_token_saved,
            device_id,
            last_sync_at,
            last_pushed,
            last_pulled,
            last_applied,
            last_pending_match,
            pending_match_count,
            last_error,
        })
    }

    /// 更新同步配置：校验 NAS 媒体源 / HTTP 节点地址，Token 只写入系统钥匙串。
    pub async fn configure_sync(&self, input: SyncConfigureInput) -> Result<SyncConfig> {
        let channel = match input.channel.trim() {
            "nas" | "" => "nas",
            "http" => "http",
            other => {
                return Err(FiraError::invalid(format!(
                    "unsupported sync channel: {other}"
                )))
            }
        };
        let mut source_id_value: Option<i64> = None;
        let mut http_url_value: Option<String> = None;
        if channel == "nas" {
            let sid = input
                .source_id
                .ok_or_else(|| FiraError::invalid("NAS sync requires a media source"))?;
            let record = self.library.get_source(SourceId(sid)).await?;
            if !record.config.kind.is_filesystem() {
                return Err(FiraError::invalid(
                    "NAS sync source must be a filesystem source (local / SMB / WebDAV / NFS / SFTP)",
                ));
            }
            source_id_value = Some(sid);
        } else {
            let raw = input.http_url.unwrap_or_default();
            let url = raw.trim().trim_end_matches('/').to_string();
            if !(url.starts_with("http://") || url.starts_with("https://")) {
                return Err(FiraError::invalid(
                    "sync server URL must start with http:// or https://",
                ));
            }
            if fira_vfs::address_has_secret(&url) {
                return Err(FiraError::invalid(
                    "sync server URL must not contain inline credentials",
                ));
            }
            http_url_value = Some(url);
        }

        // 先处理钥匙串 Token，校验失败则不落任何设置。
        if input.clear_http_token {
            if let Some(store) = &self.credentials {
                store.delete(CRED_SYNC_HTTP_TOKEN)?;
            }
        } else if let Some(token) = input.http_token.filter(|t| !t.trim().is_empty()) {
            let store = self
                .credentials
                .as_ref()
                .ok_or_else(|| FiraError::internal("credential store unavailable"))?;
            store.set(CRED_SYNC_HTTP_TOKEN, token.trim())?;
        }

        self.library
            .set_setting(
                SETTING_ENABLED.to_string(),
                if input.enabled { "true" } else { "false" }.to_string(),
            )
            .await?;
        self.library
            .set_setting(SETTING_CHANNEL.to_string(), channel.to_string())
            .await?;
        match source_id_value {
            Some(sid) => {
                self.library
                    .set_setting(SETTING_SOURCE_ID.to_string(), sid.to_string())
                    .await?;
            }
            None => {
                self.library
                    .set_setting(SETTING_SOURCE_ID.to_string(), String::new())
                    .await?;
            }
        }
        if let Some(url) = http_url_value {
            self.library
                .set_setting(SETTING_HTTP_URL.to_string(), url)
                .await?;
        }
        self.library
            .set_setting(SETTING_LAST_ERROR.to_string(), String::new())
            .await?;
        self.sync_config().await
    }

    async fn build_sync_channel(&self, config: &SyncConfig) -> Result<Arc<dyn SyncChannel>> {
        let device_id = self.library.local_device_id().await?;
        if config.channel == "http" {
            let token = self
                .credentials
                .as_ref()
                .and_then(|c| c.get(CRED_SYNC_HTTP_TOKEN))
                .unwrap_or_default();
            let channel = HttpSyncChannel::new(config.http_url.clone(), token, device_id)?;
            return Ok(Arc::new(channel));
        }
        let sid = config
            .source_id
            .ok_or_else(|| FiraError::invalid("NAS sync source is not configured"))?;
        let record = self.library.get_source(SourceId(sid)).await?;
        if !record.config.kind.is_filesystem() {
            return Err(FiraError::invalid(
                "NAS sync source must be a filesystem source",
            ));
        }
        let vfs = self.vfs_for_source(&record.config)?;
        let channel = NasFolderChannel::new(vfs, device_id);
        Ok(Arc::new(channel))
    }

    /// 立即执行一轮跨设备同步：推送本机观影进度/收藏/设置并拉取合并远端改动。
    pub async fn sync_now(&self) -> Result<SyncReport> {
        let config = self.sync_config().await?;
        if !config.enabled {
            return Err(FiraError::invalid("sync is disabled"));
        }
        let _ = self.events.send(CoreEvent::SyncStatus {
            state: SyncState::Syncing,
        });
        let channel = match self.build_sync_channel(&config).await {
            Ok(ch) => ch,
            Err(err) => {
                self.record_sync_error(&err).await;
                let _ = self.events.send(CoreEvent::SyncStatus {
                    state: SyncState::Unavailable,
                });
                return Err(err);
            }
        };
        let result = tokio::time::timeout(
            std::time::Duration::from_secs(60),
            sync_once(channel.as_ref(), &self.library),
        )
        .await
        .unwrap_or_else(|_| Err(FiraError::new(ErrorCode::Network, "sync timed out")));
        match result {
            Ok(report) => {
                self.library
                    .set_setting(SETTING_LAST_SYNC_AT.to_string(), now_ms().to_string())
                    .await?;
                self.library
                    .set_setting(SETTING_LAST_PUSHED.to_string(), report.pushed.to_string())
                    .await?;
                self.library
                    .set_setting(SETTING_LAST_PULLED.to_string(), report.pulled.to_string())
                    .await?;
                self.library
                    .set_setting(SETTING_LAST_APPLIED.to_string(), report.applied.to_string())
                    .await?;
                self.library
                    .set_setting(
                        SETTING_LAST_PENDING_MATCH.to_string(),
                        report.pending_match.to_string(),
                    )
                    .await?;
                self.library
                    .set_setting(SETTING_LAST_ERROR.to_string(), String::new())
                    .await?;
                let _ = self.events.send(CoreEvent::SyncStatus {
                    state: SyncState::Idle,
                });
                if report.applied > 0 {
                    let _ = self.events.send(CoreEvent::LibraryChanged {
                        scope: LibraryScope::WatchState,
                    });
                }
                if report.collections > 0 || report.metadata_overrides > 0 {
                    let _ = self.events.send(CoreEvent::LibraryChanged {
                        scope: LibraryScope::Catalog,
                    });
                }
                Ok(report)
            }
            Err(err) => {
                self.record_sync_error(&err).await;
                let _ = self.events.send(CoreEvent::SyncStatus {
                    state: SyncState::Unavailable,
                });
                Err(err)
            }
        }
    }

    async fn record_sync_error(&self, err: &FiraError) {
        let _ = self
            .library
            .set_setting(SETTING_LAST_ERROR.to_string(), err.message.clone())
            .await;
    }

    /// 显式重试回放所有尚在 SQLite 中暂存、等待扫库或重关联匹配的同步字段。
    pub async fn replay_pending_sync_ops(&self) -> Result<fira_library::SyncApplySummary> {
        let summary = self.library.replay_pending_sync_ops().await?;
        if summary.applied > 0 {
            let prev_applied = get_setting_or(&self.library, SETTING_LAST_APPLIED, "0")
                .await
                .parse::<u64>()
                .unwrap_or(0);
            let _ = self
                .library
                .set_setting(
                    SETTING_LAST_APPLIED.to_string(),
                    prev_applied.saturating_add(summary.applied).to_string(),
                )
                .await;
        }
        let _ = self
            .library
            .set_setting(
                SETTING_LAST_PENDING_MATCH.to_string(),
                summary.pending_match.to_string(),
            )
            .await;
        if summary.applied > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::WatchState,
            });
        }
        if summary.collections > 0 || summary.metadata_overrides > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(summary)
    }

    pub(crate) async fn handle_sync_query(&self, key: &str) -> Result<Option<String>> {
        if key == QUERY_SYNC_PENDING_STATS {
            let pending_match_count = self.library.pending_sync_match_count().await?;
            let last_pending_match = get_setting_or(&self.library, SETTING_LAST_PENDING_MATCH, "0")
                .await
                .parse::<u64>()
                .unwrap_or(0);
            let payload = serde_json::json!({
                "pending_match_count": pending_match_count,
                "last_pending_match": last_pending_match,
            })
            .to_string();
            return Ok(Some(payload));
        }
        Ok(None)
    }

    pub(crate) async fn handle_sync_cmd(&self, key: &str, _value: &str) -> Result<()> {
        if key == CMD_SYNC_REPLAY_PENDING {
            let summary = self.replay_pending_sync_ops().await?;
            let payload = serde_json::json!({
                "received": summary.received,
                "applied": summary.applied,
                "pending_match": summary.pending_match,
                "favorites": summary.favorites,
                "collections": summary.collections,
                "metadata_overrides": summary.metadata_overrides,
            })
            .to_string();
            self.library
                .set_setting(CMD_RESULT_SYNC_REPLAY_PENDING.to_string(), payload)
                .await?;
            return Ok(());
        }
        Err(FiraError::invalid(format!("unknown sync command: {key}")))
    }
}

#[cfg(test)]
use fira_types::WatchProgress;

#[cfg(test)]
fn sample_progress(uid: &str, pos: u64) -> WatchProgress {
    WatchProgress {
        item_uid: uid.to_string(),
        position_ms: pos,
        duration_ms: 100_000,
        ..Default::default()
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use fira_types::SourceConfig;
    use fira_vfs::Vfs;

    fn temp_dir(name: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira-core-sync-{name}-{}-{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        dir
    }

    fn open_lib(dir: &std::path::Path) -> Library {
        Library::open(&dir.join("library.sqlite")).expect("open library")
    }

    fn local_vfs(dir: &std::path::Path) -> Arc<dyn Vfs> {
        let config = SourceConfig {
            id: Some(SourceId(1)),
            kind: fira_types::SourceKind::Local,
            name: "share".into(),
            addresses: vec![dir.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: Default::default(),
            enabled: true,
            allow_insecure_tls: false,
        };
        fira_vfs::open(&config, None).expect("open vfs")
    }

    #[tokio::test]
    async fn watch_progress_syncs_between_two_devices() {
        let share = temp_dir("share");
        let dir_a = temp_dir("a");
        let dir_b = temp_dir("b");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let dev_a = lib_a.local_device_id().await.unwrap();
        let dev_b = lib_b.local_device_id().await.unwrap();
        let ch_a = NasFolderChannel::new(share_vfs.clone(), dev_a);
        let ch_b = NasFolderChannel::new(share_vfs, dev_b);

        lib_a
            .save_watch_progress(sample_progress("tmdb:movie:438631", 42_000))
            .await
            .unwrap();
        let r1 = sync_once(&ch_a, &lib_a).await.unwrap();
        assert_eq!(r1.pushed, 7);

        let r2 = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(r2.pulled, 7);
        assert_eq!(r2.watch_progress, 1);
        let stored = lib_b
            .watch_progress("tmdb:movie:438631".to_string())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(stored.position_ms, 42_000);

        let r3 = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(r3.pulled, 0);

        let r4 = sync_once(&ch_a, &lib_a).await.unwrap();
        assert_eq!(r4.pulled, 0);
    }

    #[tokio::test]
    async fn later_write_wins_regardless_of_arrival_order() {
        let share = temp_dir("share-order");
        let dir_b = temp_dir("b-order");
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");
        let mk = |wall: i64, value: &str| fira_sync::SyncOp {
            hlc: Hlc {
                wall_ms: wall,
                counter: 0,
                device: "dev-a".into(),
            },
            entity: fira_sync::EntityKind::Setting,
            entity_id: "ui.theme".into(),
            field: "value".into(),
            value: Some(serde_json::json!(value)),
        };
        ch_a.push(&[mk(1_000, "light"), mk(2_000, "dark")])
            .await
            .unwrap();
        let report = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(report.pulled, 2);
        assert_eq!(report.settings, 2);
        assert_eq!(
            lib_b
                .get_setting("ui.theme".to_string())
                .await
                .unwrap()
                .as_deref(),
            Some("dark")
        );
    }

    #[tokio::test]
    async fn local_only_settings_are_not_synced() {
        let share = temp_dir("share-settings");
        let dir_a = temp_dir("a-settings");
        let dir_b = temp_dir("b-settings");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");

        lib_a
            .set_setting("sync.channel".to_string(), "nas".to_string())
            .await
            .unwrap();
        lib_a
            .set_setting("ui.theme".to_string(), "light".to_string())
            .await
            .unwrap();
        let r1 = sync_once(&ch_a, &lib_a).await.unwrap();
        assert_eq!(r1.pushed, 1);
        let r2 = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(r2.settings, 1);
        assert_eq!(
            lib_b.get_setting("sync.channel".to_string()).await.unwrap(),
            None
        );
        assert_eq!(
            lib_b
                .get_setting("ui.theme".to_string())
                .await
                .unwrap()
                .as_deref(),
            Some("light")
        );
    }

    async fn seed_movie(lib: &Library, filename: &str) -> fira_types::MediaItemId {
        let src_id = lib
            .add_source(SourceConfig {
                id: None,
                kind: fira_types::SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/tmp".into()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let video = fira_scanner::ScannedVideo {
            path: fira_vfs::VfsPath::parse(filename).unwrap(),
            size: 1024,
            mtime_ms: 1000,
            parsed: fira_scanner::filename::parse_video_filename(filename, None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(src_id, vec![video])
            .await
            .unwrap();
        let all = lib.list_media(None, 20, 0).await.unwrap();
        all[0].id
    }

    #[tokio::test]
    async fn collections_and_watchlist_sync_between_two_devices() {
        let share = temp_dir("share-collections");
        let dir_a = temp_dir("a-collections");
        let dir_b = temp_dir("b-collections");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");

        let movie_a = seed_movie(&lib_a, "Dune (2021) 2160p HDR10.mkv").await;
        let _movie_b = seed_movie(&lib_b, "Dune (2021) 2160p HDR10.mkv").await;

        // 1. 设备 A 创建手动片单并加入影片，同时创建一个智能片单
        let col_a = lib_a
            .create_collection("Watchlist".into(), "Tonight".into(), false, None)
            .await
            .unwrap();
        lib_a.add_to_collection(col_a, movie_a).await.unwrap();
        let rules = serde_json::to_string(&fira_library::SmartCollectionRules {
            unwatched_only: true,
            ..Default::default()
        })
        .unwrap();
        let _smart_a = lib_a
            .create_collection("Unwatched Smart".into(), String::new(), true, Some(rules))
            .await
            .unwrap();

        let pushed = sync_once(&ch_a, &lib_a).await.unwrap();
        assert!(pushed.pushed > 0);

        let pulled = sync_once(&ch_b, &lib_b).await.unwrap();
        assert!(pulled.collections >= 3);
        let cols_b = lib_b.list_collections().await.unwrap();
        assert_eq!(cols_b.len(), 2);
        let manual_b = cols_b.iter().find(|c| !c.is_smart).unwrap();
        assert_eq!(manual_b.name, "Watchlist");
        assert_eq!(manual_b.description, "Tonight");
        assert_eq!(manual_b.item_count, 1);
        let smart_b = cols_b.iter().find(|c| c.is_smart).unwrap();
        assert_eq!(smart_b.name, "Unwatched Smart");
        assert_eq!(smart_b.item_count, 1);

        // 2. 设备 A 重命名片单并移除影片，设备 B 增量同步应收敛
        lib_a
            .update_collection(col_a, "Weekend Watchlist".into(), "Updated".into(), None)
            .await
            .unwrap();
        lib_a.remove_from_collection(col_a, movie_a).await.unwrap();

        sync_once(&ch_a, &lib_a).await.unwrap();
        sync_once(&ch_b, &lib_b).await.unwrap();
        let cols_b2 = lib_b.list_collections().await.unwrap();
        let manual_b2 = cols_b2.iter().find(|c| !c.is_smart).unwrap();
        assert_eq!(manual_b2.name, "Weekend Watchlist");
        assert_eq!(manual_b2.description, "Updated");
        assert_eq!(manual_b2.item_count, 0);

        // 3. 设备 A 删除手动片单，设备 B 同步后也删除
        lib_a.delete_collection(col_a).await.unwrap();
        sync_once(&ch_a, &lib_a).await.unwrap();
        sync_once(&ch_b, &lib_b).await.unwrap();
        let cols_b3 = lib_b.list_collections().await.unwrap();
        assert_eq!(cols_b3.len(), 1);
        assert!(cols_b3[0].is_smart);
    }

    #[tokio::test]
    async fn manual_metadata_overrides_sync_between_two_devices() {
        let share = temp_dir("share-overlay");
        let dir_a = temp_dir("a-overlay");
        let dir_b = temp_dir("b-overlay");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");

        let movie_a = seed_movie(&lib_a, "Frieren Movie (2024).mkv").await;
        let movie_b = seed_movie(&lib_b, "Frieren Movie (2024).mkv").await;

        lib_a
            .set_manual_metadata_override(
                movie_a,
                fira_library::ManualMetadataOverride {
                    title: Some("葬送的芙莉莲 剧场版".into()),
                    original_title: Some("Sousou no Frieren".into()),
                    year: Some(2024),
                    overview: Some("手动修正后的简介".into()),
                    rating: Some(9.2),
                    tmdb_id: Some(Some(123456)),
                    bangumi_id: Some(Some(400602)),
                    imdb_id: Some(Some("tt9876543".into())),
                    overlay_json: Some(serde_json::json!({
                        "custom_tag": "anime_collection",
                        "manual_lock": true
                    })),
                },
            )
            .await
            .unwrap();

        let r1 = sync_once(&ch_a, &lib_a).await.unwrap();
        assert!(r1.pushed >= 9);

        let r2 = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(r2.metadata_overrides, 1);

        let detail_b = lib_b.get_media_detail(movie_b).await.unwrap();
        assert_eq!(detail_b.summary.title, "葬送的芙莉莲 剧场版");
        assert_eq!(
            detail_b.summary.original_title.as_deref(),
            Some("Sousou no Frieren")
        );
        assert_eq!(detail_b.summary.year, Some(2024));
        assert_eq!(
            detail_b.summary.overview.as_deref(),
            Some("手动修正后的简介")
        );
        let (tmdb_id, imdb_id, bangumi_id) = lib_b.get_item_external_ids(movie_b).await.unwrap();
        assert_eq!(tmdb_id, Some(123456));
        assert_eq!(imdb_id.as_deref(), Some("tt9876543"));
        assert_eq!(bangumi_id, Some(400602));
        let overlay_b = lib_b.get_item_overlay_json(movie_b).await.unwrap();
        assert_eq!(overlay_b["custom_tag"], "anime_collection");
        assert_eq!(overlay_b["manual_lock"], true);

        // FTS5 搜索索引也已同步刷新，可按新中文标题前缀与原名直接检出
        let search_hits = lib_b.search_media("葬送", 10).await.unwrap();
        assert_eq!(search_hits.len(), 1);
        assert_eq!(search_hits[0].id, movie_b);
        let orig_hits = lib_b.search_media("Sousou", 10).await.unwrap();
        assert_eq!(orig_hits.len(), 1);
        assert_eq!(orig_hits[0].id, movie_b);
    }

    #[tokio::test]
    async fn position_only_collection_item_op_does_not_resurrect_deleted_item_and_applied_exact() {
        use fira_sync::{EntityKind, Hlc, SyncChannel, SyncOp};

        let share = temp_dir("share-no-resurrect");
        let dir_a = temp_dir("a-no-resurrect");
        let dir_b = temp_dir("b-no-resurrect");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");

        let movie_a = seed_movie(&lib_a, "Blade Runner (1982).mkv").await;
        let movie_b = seed_movie(&lib_b, "Blade Runner (1982).mkv").await;
        let item_uid = lib_a.get_media_detail(movie_a).await.unwrap().summary.uid.0;

        let col_a = lib_a
            .create_collection("Sci-Fi".into(), String::new(), false, None)
            .await
            .unwrap();
        let col_uid = lib_a
            .list_collections()
            .await
            .unwrap()
            .into_iter()
            .find(|c| c.id == col_a)
            .unwrap()
            .uid;
        lib_a.add_to_collection(col_a, movie_a).await.unwrap();

        let pushed = sync_once(&ch_a, &lib_a).await.unwrap();
        let pulled = sync_once(&ch_b, &lib_b).await.unwrap();
        // applied counts each winning op exactly once (no double-counting with materialized entity counts).
        assert_eq!(pulled.pulled, pushed.pushed);
        assert_eq!(pulled.applied, pulled.pulled);

        // Remove movie from collection on A and sync deletion to B.
        lib_a.remove_from_collection(col_a, movie_a).await.unwrap();
        sync_once(&ch_a, &lib_a).await.unwrap();
        sync_once(&ch_b, &lib_b).await.unwrap();

        let col_b = lib_b.list_collections().await.unwrap()[0].id;
        assert!(lib_b.list_collection_items(col_b).await.unwrap().is_empty());

        // Inject a position-only op (no present=true) with a newer HLC — must NOT resurrect the deleted item.
        let pos_only_op = SyncOp {
            hlc: Hlc {
                wall_ms: fira_types::now_ms() + 60_000,
                counter: 0,
                device: "dev-a".into(),
            },
            entity: EntityKind::CollectionItem,
            entity_id: format!("{col_uid}/{item_uid}"),
            field: "position".into(),
            value: Some(serde_json::json!(42)),
        };
        ch_a.push(&[pos_only_op]).await.unwrap();

        let r_stale = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(r_stale.collections, 0);
        assert!(lib_b.list_collection_items(col_b).await.unwrap().is_empty());
        assert_eq!(
            lib_b.list_item_collection_ids(movie_b).await.unwrap().len(),
            0
        );
    }

    async fn seed_movie_with_tmdb(
        lib: &Library,
        filename: &str,
        tmdb_id: Option<i64>,
    ) -> fira_types::MediaItemId {
        let sources = lib.list_sources().await.unwrap();
        let src_id = if let Some(existing) = sources.first().and_then(|s| s.config.id) {
            existing
        } else {
            lib.add_source(SourceConfig {
                id: None,
                kind: fira_types::SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/tmp".into()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap()
        };
        let nfo = tmdb_id.map(|tid| fira_scanner::ParsedNfo {
            tmdb_id: Some(tid),
            ..Default::default()
        });
        let video = fira_scanner::ScannedVideo {
            path: fira_vfs::VfsPath::parse(filename).unwrap(),
            size: 1024,
            mtime_ms: 1000,
            parsed: fira_scanner::filename::parse_video_filename(filename, None),
            nfo,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(src_id, vec![video])
            .await
            .unwrap();
        let all = lib.list_media(None, 20, 0).await.unwrap();
        all[0].id
    }

    #[tokio::test]
    async fn issue4_nas_dual_db_all_three_orders_scan_then_sync_sync_then_scan_and_restart() {
        #[derive(Clone, Copy)]
        enum Order {
            ScanThenSync,
            SyncThenScan,
            RestartMidway,
        }

        for (label, order) in [
            ("scan_then_sync", Order::ScanThenSync),
            ("sync_then_scan", Order::SyncThenScan),
            ("restart_midway", Order::RestartMidway),
        ] {
            let share = temp_dir(&format!("issue4-share-{label}"));
            let dir_a = temp_dir(&format!("issue4-a-{label}"));
            let dir_b = temp_dir(&format!("issue4-b-{label}"));
            let lib_a = open_lib(&dir_a);
            let mut lib_b = open_lib(&dir_b);
            let share_vfs = local_vfs(&share);
            let dev_a = lib_a.local_device_id().await.unwrap();
            let dev_b = lib_b.local_device_id().await.unwrap();
            let ch_a = NasFolderChannel::new(share_vfs.clone(), dev_a);
            let ch_b = NasFolderChannel::new(share_vfs, dev_b.clone());

            let movie_a =
                seed_movie_with_tmdb(&lib_a, "Interstellar (2014).mkv", Some(157336)).await;
            if matches!(order, Order::ScanThenSync) {
                let _ = seed_movie_with_tmdb(&lib_b, "Interstellar (2014).mkv", Some(157336)).await;
            }

            lib_a.set_favorite(movie_a, true).await.unwrap();
            let col_a = lib_a
                .create_collection("Nolan".into(), "Favorites".into(), false, None)
                .await
                .unwrap();
            lib_a.add_to_collection(col_a, movie_a).await.unwrap();
            lib_a
                .set_manual_metadata_override(
                    movie_a,
                    fira_library::ManualMetadataOverride {
                        title: Some("星际穿越 4K 典藏".into()),
                        overview: Some("跨设备手动标题与简介".into()),
                        ..Default::default()
                    },
                )
                .await
                .unwrap();

            let r_push = sync_once(&ch_a, &lib_a).await.unwrap();
            assert!(r_push.pushed >= 10);

            let r_pull = sync_once(&ch_b, &lib_b).await.unwrap();
            assert_eq!(r_pull.pulled, r_push.pushed);

            match order {
                Order::ScanThenSync => {
                    assert_eq!(r_pull.pending_match, 0);
                    assert_eq!(r_pull.applied, r_pull.pulled);
                    assert_eq!(r_pull.favorites, 1);
                    assert_eq!(r_pull.metadata_overrides, 1);
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
                }
                Order::SyncThenScan => {
                    // 1 favorite + 3 collection_item fields + 3 overlay fields (title, overview, overlay_json) = 7 pending
                    assert_eq!(r_pull.pending_match, 7);
                    assert_eq!(r_pull.applied + r_pull.pending_match, r_pull.pulled);
                    assert_eq!(r_pull.favorites, 0);
                    assert_eq!(r_pull.metadata_overrides, 0);
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);

                    // 再次同步（仍未扫库）：游标已推进，待匹配记录依然保留
                    let r_again = sync_once(&ch_b, &lib_b).await.unwrap();
                    assert_eq!(r_again.pulled, 0);
                    assert_eq!(r_again.applied, 0);
                    assert_eq!(r_again.pending_match, 7);

                    // 扫库入库后自动回放待匹配字段
                    let _ =
                        seed_movie_with_tmdb(&lib_b, "Interstellar (2014).mkv", Some(157336)).await;
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
                }
                Order::RestartMidway => {
                    assert_eq!(r_pull.pending_match, 7);
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);

                    // 中途重启 B（关闭并重新打开 SQLite）
                    drop(lib_b);
                    lib_b = open_lib(&dir_b);
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);

                    let _ =
                        seed_movie_with_tmdb(&lib_b, "Interstellar (2014).mkv", Some(157336)).await;
                    assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
                }
            }

            let media_b = lib_b.list_media(None, 20, 0).await.unwrap();
            assert_eq!(media_b.len(), 1, "order={label}");
            let detail_b = lib_b.get_media_detail(media_b[0].id).await.unwrap();
            assert!(detail_b.summary.is_favorite, "order={label}");
            assert_eq!(detail_b.summary.title, "星际穿越 4K 典藏", "order={label}");
            assert_eq!(
                detail_b.summary.overview.as_deref(),
                Some("跨设备手动标题与简介"),
                "order={label}"
            );
            let cols_b = lib_b.list_collections().await.unwrap();
            assert_eq!(cols_b.len(), 1, "order={label}");
            assert_eq!(cols_b[0].name, "Nolan", "order={label}");
            assert_eq!(cols_b[0].item_count, 1, "order={label}");
            let hits = lib_b.search_media("星际穿越", 10).await.unwrap();
            assert_eq!(hits.len(), 1, "order={label}");

            // 显式回放幂等无副作用
            let replay = lib_b.replay_pending_sync_ops().await.unwrap();
            assert_eq!(replay.applied, 0);
            assert_eq!(replay.pending_match, 0);

            drop(lib_a);
            drop(lib_b);
            let _ = std::fs::remove_dir_all(&share);
            let _ = std::fs::remove_dir_all(&dir_a);
            let _ = std::fs::remove_dir_all(&dir_b);
        }
    }

    #[tokio::test]
    async fn issue4_reassociation_via_tmdb_id_replays_pending_fields() {
        let share = temp_dir("issue4-reassoc-share");
        let dir_a = temp_dir("issue4-reassoc-a");
        let dir_b = temp_dir("issue4-reassoc-b");
        let lib_a = open_lib(&dir_a);
        let lib_b = open_lib(&dir_b);
        let share_vfs = local_vfs(&share);
        let ch_a = NasFolderChannel::new(share_vfs.clone(), "dev-a");
        let ch_b = NasFolderChannel::new(share_vfs, "dev-b");

        // A 带 NFO 扫入，生成 tmdb:movie:438631
        let movie_a = seed_movie_with_tmdb(&lib_a, "Dune (2021).mkv", Some(438631)).await;
        lib_a.set_favorite(movie_a, true).await.unwrap();
        let col_a = lib_a
            .create_collection("Reassoc".into(), String::new(), false, None)
            .await
            .unwrap();
        lib_a.add_to_collection(col_a, movie_a).await.unwrap();

        // B 不带 NFO 扫入（仅本地文件名哈希 UID，尚未关联 tmdb_id）
        let movie_b = seed_movie_with_tmdb(&lib_b, "Dune (2021).mkv", None).await;

        sync_once(&ch_a, &lib_a).await.unwrap();
        let pulled = sync_once(&ch_b, &lib_b).await.unwrap();
        assert_eq!(pulled.pending_match, 4); // 1 favorite + 3 collection_item fields
        assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 4);

        // B 经刮削/Fix Match 绑定 tmdb_id = 438631 后自动回放待匹配收藏与片单成员
        lib_b
            .apply_enrich_metadata(
                movie_b,
                fira_library::EnrichApplyPayload {
                    tmdb_id: Some(438631),
                    title: Some("Dune".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();

        assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
        let detail_b = lib_b.get_media_detail(movie_b).await.unwrap();
        assert!(detail_b.summary.is_favorite);
        let cols_b = lib_b.list_collections().await.unwrap();
        assert_eq!(cols_b.len(), 1);
        assert_eq!(cols_b[0].item_count, 1);

        drop(lib_a);
        drop(lib_b);
        let _ = std::fs::remove_dir_all(&share);
        let _ = std::fs::remove_dir_all(&dir_a);
        let _ = std::fs::remove_dir_all(&dir_b);
    }

    #[tokio::test]
    async fn issue5_offline_rename_vs_delete_converges_both_orders_3_rounds_and_duplicates() {
        for a_first in [true, false] {
            let label = if a_first { "a_to_b" } else { "b_to_a" };
            let share = temp_dir(&format!("issue5-share-{label}"));
            let dir_a = temp_dir(&format!("issue5-a-{label}"));
            let dir_b = temp_dir(&format!("issue5-b-{label}"));
            let lib_a = open_lib(&dir_a);
            let lib_b = open_lib(&dir_b);
            let share_vfs = local_vfs(&share);
            let dev_a = lib_a.local_device_id().await.unwrap();
            let dev_b = lib_b.local_device_id().await.unwrap();
            let ch_a = NasFolderChannel::new(share_vfs.clone(), dev_a.clone());
            let ch_b = NasFolderChannel::new(share_vfs, dev_b.clone());

            // 初始同步：两台设备拥有同一个片单
            let col_a = lib_a
                .create_collection("Watchlist".into(), "Initial".into(), false, None)
                .await
                .unwrap();
            sync_once(&ch_a, &lib_a).await.unwrap();
            sync_once(&ch_b, &lib_b).await.unwrap();
            let cols_b_init = lib_b.list_collections().await.unwrap();
            assert_eq!(cols_b_init.len(), 1);
            let col_b = cols_b_init[0].id;
            let col_uid = cols_b_init[0].uid.clone();

            // 离线冲突：A 先重命名，约 35ms 后 B 删除同一片单
            lib_a
                .update_collection(col_a, "Renamed Offline A".into(), "Edited".into(), None)
                .await
                .unwrap();
            let a_rename_ops = lib_a.list_pending_sync_ops(100).await.unwrap();
            tokio::time::sleep(std::time::Duration::from_millis(35)).await;
            lib_b.delete_collection(col_b).await.unwrap();
            let b_delete_ops = lib_b.list_pending_sync_ops(100).await.unwrap();

            // 3 轮双向同步（分别覆盖 A->B 与 B->A 顺序）
            for _round in 0..3 {
                if a_first {
                    sync_once(&ch_a, &lib_a).await.unwrap();
                    sync_once(&ch_b, &lib_b).await.unwrap();
                } else {
                    sync_once(&ch_b, &lib_b).await.unwrap();
                    sync_once(&ch_a, &lib_a).await.unwrap();
                }
            }

            // 额外模拟重复投递（含旧版客户端可能附带的旧 deleted=false）
            let mut dup_a_ops = a_rename_ops.clone();
            if let Some(first) = a_rename_ops.first() {
                dup_a_ops.push(fira_sync::SyncOp {
                    hlc: Hlc {
                        wall_ms: first.hlc.wall_ms,
                        counter: first.hlc.counter + 10,
                        device: dev_a.clone(),
                    },
                    entity: fira_sync::EntityKind::Collection,
                    entity_id: col_uid.clone(),
                    field: "deleted".into(),
                    value: Some(serde_json::json!(false)),
                });
            }
            lib_b
                .apply_remote_sync_ops(ch_b.name().to_string(), dup_a_ops)
                .await
                .unwrap();
            lib_a
                .apply_remote_sync_ops(ch_a.name().to_string(), b_delete_ops)
                .await
                .unwrap();

            let final_a = lib_a.list_collections().await.unwrap();
            let final_b = lib_b.list_collections().await.unwrap();
            assert!(
                final_a.is_empty(),
                "order={label}: expected A deleted, got {final_a:?}"
            );
            assert!(
                final_b.is_empty(),
                "order={label}: expected B deleted, got {final_b:?}"
            );
            assert_eq!(final_a, final_b);

            drop(lib_a);
            drop(lib_b);
            let _ = std::fs::remove_dir_all(&share);
            let _ = std::fs::remove_dir_all(&dir_a);
            let _ = std::fs::remove_dir_all(&dir_b);
        }
    }
}
