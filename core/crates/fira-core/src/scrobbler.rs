// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 观影进度多平台同步与 Scrobbler 装配层（`SCB-01`：Trakt.tv / Bangumi.tv / Simkl）。
//!
//! 隐私与安全约定：
//! - 所有 OAuth Token、Client Secret 与 Personal Access Token 仅通过 [`crate::CredentialStore`]
//!   保存在系统加密钥匙串中，绝不写入 `<data_dir>/scrobbler.json` 或日志；
//! - `<data_dir>/scrobbler.json` 仅保存非敏感布尔开关、Bangumi 公开用户名与自动标记已看阈值；
//! - 多个已启用的 Scrobbler 提供方相互错误隔离，单个提供方限流或网络异常不影响其余平台同步。

use crate::FiraCore;
use fira_enrich::{
    BangumiScrobblerClient, BangumiWatchingAnime, ScrobbleAction, ScrobbleMediaIds,
    ScrobbleOutcome, ScrobblerProvider, SimklClient, TraktClient, TraktDeviceCode,
    TraktDevicePollResult, TraktPlaybackItem, WatchedHistoryEntry,
};
use fira_library::{TraktPlaybackSyncInput, TraktWatchedSyncInput};
use fira_types::{
    now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, MediaItemId, MediaKind, Result,
};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// Trakt OAuth2 Token 过期时间（Unix 秒）在本地设置表中的键名（非敏感）。
pub const SETTING_TRAKT_TOKEN_EXPIRES_AT: &str = "sync.trakt_token_expires_at";

/// Trakt OAuth2 Client ID 在系统钥匙串中的引用键名。
pub const CRED_TRAKT_CLIENT_ID: &str = "scrobbler.trakt_client_id";

/// Trakt OAuth2 Client Secret 在系统钥匙串中的引用键名。
pub const CRED_TRAKT_CLIENT_SECRET: &str = "scrobbler.trakt_client_secret";

/// Trakt OAuth2 Access Token 在系统钥匙串中的引用键名。
pub const CRED_TRAKT_ACCESS_TOKEN: &str = "scrobbler.trakt_access_token";

/// Trakt OAuth2 Refresh Token 在系统钥匙串中的引用键名。
pub const CRED_TRAKT_REFRESH_TOKEN: &str = "scrobbler.trakt_refresh_token";

/// Bangumi Personal Access Token 在系统钥匙串中的引用键名。
pub const CRED_BANGUMI_ACCESS_TOKEN: &str = "scrobbler.bangumi_access_token";

/// Simkl Client ID 在系统钥匙串中的引用键名。
pub const CRED_SIMKL_CLIENT_ID: &str = "scrobbler.simkl_client_id";

/// Simkl Access Token 在系统钥匙串中的引用键名。
pub const CRED_SIMKL_ACCESS_TOKEN: &str = "scrobbler.simkl_access_token";

/// 零 FRB 变更内部查询键：拉取当前配置 Bangumi 用户的「在看」番剧列表 JSON 数组。
pub const QUERY_SCROBBLER_BANGUMI_WATCHING: &str = "__fira_query__:scrobbler:bangumi_watching";

/// 零 FRB 变更内部命令键：触发 Simkl 凭据校验与已看历史同步。
pub const CMD_SCROBBLER_SIMKL_SYNC: &str = "__fira_cmd__:scrobbler:simkl_sync";

/// `CMD_SCROBBLER_SIMKL_SYNC` 执行结果 JSON 写入键。
pub const CMD_RESULT_SCROBBLER_SIMKL_SYNC: &str = "__fira_cmd_result__:scrobbler:simkl_sync";

/// 默认自动标记已看进度百分比阈值（85%）。
pub const DEFAULT_AUTO_SCROBBLE_THRESHOLD_PERCENT: f32 = 85.0;

/// 持久化保存在 `<data_dir>/scrobbler.json` 的非敏感 Scrobbler 配置。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ScrobblerConfig {
    /// 是否启用 Trakt.tv 同步。
    #[serde(default)]
    pub trakt_enabled: bool,
    /// 是否启用 Bangumi.tv 追番进度同步。
    #[serde(default)]
    pub bangumi_enabled: bool,
    /// 是否启用 Simkl 同步。
    #[serde(default)]
    pub simkl_enabled: bool,
    /// 可选 Bangumi 公开用户名（用于拉取「在看」番剧列表）。
    #[serde(default)]
    pub bangumi_username: Option<String>,
    /// 播放停止时自动标记为已看的进度百分比阈值（`50.0..=99.0`，默认 `85.0`）。
    #[serde(default = "default_threshold")]
    pub auto_scrobble_threshold_percent: f32,
}

fn default_threshold() -> f32 {
    DEFAULT_AUTO_SCROBBLE_THRESHOLD_PERCENT
}

impl Default for ScrobblerConfig {
    fn default() -> Self {
        Self {
            trakt_enabled: false,
            bangumi_enabled: false,
            simkl_enabled: false,
            bangumi_username: None,
            auto_scrobble_threshold_percent: DEFAULT_AUTO_SCROBBLE_THRESHOLD_PERCENT,
        }
    }
}

/// Scrobbler 凭据配置状态（仅布尔值，绝不暴露任何明文密钥）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScrobblerCredentialStatus {
    /// 是否已配置 Trakt Client ID。
    pub has_trakt_client_id: bool,
    /// 是否已配置 Trakt Client Secret。
    pub has_trakt_client_secret: bool,
    /// 是否已完成 Trakt OAuth 授权（已保存 Access Token）。
    pub has_trakt_access_token: bool,
    /// 是否已配置 Bangumi Personal Access Token。
    pub has_bangumi_access_token: bool,
    /// 是否已配置 Simkl Client ID。
    pub has_simkl_client_id: bool,
    /// 是否已配置 Simkl Access Token。
    pub has_simkl_access_token: bool,
}

/// 单个 Scrobbler 提供方的上报执行报告（各提供方错误相互隔离）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ScrobbleProviderReport {
    /// 提供方名称（`"trakt"` / `"bangumi"` / `"simkl"`）。
    pub provider: String,
    /// 成功时的标准化结果。
    pub outcome: Option<ScrobbleOutcome>,
    /// 失败时的错误说明（不包含任何敏感令牌）。
    pub error: Option<String>,
}

/// Trakt 双向已看历史拉取归并统计。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TraktSyncReport {
    /// 从 Trakt 拉取的观影历史记录总数。
    pub pulled: u32,
    /// 命中本地片库条目的数量（按 TMDB / IMDb ID 匹配）。
    pub matched: u32,
    /// 本次新标记为已看（状态发生变化）的条目数。
    pub updated: u32,
}

/// Trakt `/sync/playback` 续播断点拉取与 LWW 归并统计。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TraktPlaybackSyncReport {
    /// 从 Trakt `/sync/playback` 拉取的续播记录总数。
    pub pulled: u32,
    /// 命中本地片库条目的数量（按 TMDB / IMDb ID 匹配）。
    pub matched: u32,
    /// 按 LWW 规则更新本地续播断点的条目数。
    pub updated: u32,
    /// 因本地进度更新（或时长未知/进度无效）而跳过的条目数。
    pub skipped: u32,
}

impl FiraCore {
    /// Scrobbler 非敏感配置文件路径（`<data_dir>/scrobbler.json`）。
    pub fn scrobbler_config_path(&self) -> PathBuf {
        self.data_dir.join("scrobbler.json")
    }

    /// 读取当前 Scrobbler 配置（文件不存在时返回默认值）。
    pub fn get_scrobbler_config(&self) -> Result<ScrobblerConfig> {
        let path = self.scrobbler_config_path();
        if !path.exists() {
            return Ok(ScrobblerConfig::default());
        }
        let raw = std::fs::read_to_string(&path)?;
        let mut cfg: ScrobblerConfig = serde_json::from_str(&raw).map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse scrobbler.json: {e}"),
            )
        })?;
        cfg.auto_scrobble_threshold_percent =
            sanitize_threshold(cfg.auto_scrobble_threshold_percent);
        cfg.bangumi_username = cfg
            .bangumi_username
            .map(|u| u.trim().to_string())
            .filter(|u| !u.is_empty());
        Ok(cfg)
    }

    /// 原子持久化 Scrobbler 配置到 `<data_dir>/scrobbler.json`。
    pub fn save_scrobbler_config(&self, mut config: ScrobblerConfig) -> Result<ScrobblerConfig> {
        config.auto_scrobble_threshold_percent =
            sanitize_threshold(config.auto_scrobble_threshold_percent);
        config.bangumi_username = config
            .bangumi_username
            .map(|u| u.trim().to_string())
            .filter(|u| !u.is_empty());
        write_scrobbler_json_atomic(&self.scrobbler_config_path(), &config)?;
        Ok(config)
    }

    /// 查询各 Scrobbler 平台凭据是否已配置（绝不返回任何密钥原文）。
    pub fn scrobbler_credential_status(&self) -> ScrobblerCredentialStatus {
        ScrobblerCredentialStatus {
            has_trakt_client_id: self.read_scrobbler_secret(CRED_TRAKT_CLIENT_ID).is_some(),
            has_trakt_client_secret: self
                .read_scrobbler_secret(CRED_TRAKT_CLIENT_SECRET)
                .is_some(),
            has_trakt_access_token: self
                .read_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN)
                .is_some(),
            has_bangumi_access_token: self
                .read_scrobbler_secret(CRED_BANGUMI_ACCESS_TOKEN)
                .is_some(),
            has_simkl_client_id: self.read_scrobbler_secret(CRED_SIMKL_CLIENT_ID).is_some(),
            has_simkl_access_token: self
                .read_scrobbler_secret(CRED_SIMKL_ACCESS_TOKEN)
                .is_some(),
        }
    }

    /// 写入或清除 Trakt.tv 凭据（仅写入系统加密钥匙串）。
    ///
    /// - 全部参数为 `None` 时清除所有 Trakt 凭据；
    /// - 任意参数为 `Some(...)` 时仅更新对应键，保留其它 `None` 字段已存密钥（防止保存 Client ID 时误清 OAuth Token）。
    pub fn set_trakt_credentials(
        &self,
        client_id: Option<&str>,
        client_secret: Option<&str>,
        access_token: Option<&str>,
    ) -> Result<()> {
        if client_id.is_none() && client_secret.is_none() && access_token.is_none() {
            self.write_scrobbler_secret(CRED_TRAKT_CLIENT_ID, None)?;
            self.write_scrobbler_secret(CRED_TRAKT_CLIENT_SECRET, None)?;
            self.write_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN, None)?;
            self.write_scrobbler_secret(CRED_TRAKT_REFRESH_TOKEN, None)?;
            let _ = self
                .library
                .delete_setting_sync(SETTING_TRAKT_TOKEN_EXPIRES_AT.to_string());
            return Ok(());
        }
        if let Some(cid) = client_id {
            self.write_scrobbler_secret(CRED_TRAKT_CLIENT_ID, Some(cid))?;
        }
        if let Some(csec) = client_secret {
            self.write_scrobbler_secret(CRED_TRAKT_CLIENT_SECRET, Some(csec))?;
        }
        if let Some(tok) = access_token {
            self.write_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN, Some(tok))?;
        }
        Ok(())
    }

    /// 写入或清除 Bangumi.tv Personal Access Token（仅写入系统加密钥匙串）。
    pub fn set_bangumi_scrobbler_token(&self, access_token: Option<&str>) -> Result<()> {
        self.write_scrobbler_secret(CRED_BANGUMI_ACCESS_TOKEN, access_token)
    }

    /// 写入或清除 Simkl 凭据（仅写入系统加密钥匙串）。
    ///
    /// - 全部参数为 `None` 时清除所有 Simkl 凭据；
    /// - 任意参数为 `Some(...)` 时仅更新对应键，保留另一个 `None` 字段已存密钥。
    pub fn set_simkl_credentials(
        &self,
        client_id: Option<&str>,
        access_token: Option<&str>,
    ) -> Result<()> {
        if client_id.is_none() && access_token.is_none() {
            self.write_scrobbler_secret(CRED_SIMKL_CLIENT_ID, None)?;
            return self.write_scrobbler_secret(CRED_SIMKL_ACCESS_TOKEN, None);
        }
        if let Some(cid) = client_id {
            self.write_scrobbler_secret(CRED_SIMKL_CLIENT_ID, Some(cid))?;
        }
        if let Some(tok) = access_token {
            self.write_scrobbler_secret(CRED_SIMKL_ACCESS_TOKEN, Some(tok))?;
        }
        Ok(())
    }

    fn read_scrobbler_secret(&self, key: &str) -> Option<String> {
        self.credentials
            .as_ref()
            .and_then(|s| s.get(key))
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
    }

    fn write_scrobbler_secret(&self, key: &str, value: Option<&str>) -> Result<()> {
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::invalid("credential store unavailable"))?;
        match value.map(str::trim).filter(|v| !v.is_empty()) {
            Some(secret) => store.set(key, secret),
            None => store.delete(key),
        }
    }

    fn build_trakt_client(&self) -> Result<TraktClient> {
        let client_id = self
            .read_scrobbler_secret(CRED_TRAKT_CLIENT_ID)
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "Trakt client_id is not configured"))?;
        let client_secret = self.read_scrobbler_secret(CRED_TRAKT_CLIENT_SECRET);
        let access_token = self.read_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN);
        TraktClient::new(client_id, client_secret, access_token)
    }

    fn build_bangumi_scrobbler_client(&self) -> Result<BangumiScrobblerClient> {
        let token = self
            .read_scrobbler_secret(CRED_BANGUMI_ACCESS_TOKEN)
            .or_else(|| self.read_scrobbler_secret(crate::CRED_BANGUMI_TOKEN))
            .ok_or_else(|| {
                FiraError::new(
                    ErrorCode::Auth,
                    "Bangumi Personal Access Token is not configured",
                )
            })?;
        let username = self.get_scrobbler_config()?.bangumi_username;
        BangumiScrobblerClient::new(token, username)
    }

    fn build_simkl_client(&self) -> Result<SimklClient> {
        let client_id = self
            .read_scrobbler_secret(CRED_SIMKL_CLIENT_ID)
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "Simkl client_id is not configured"))?;
        let access_token = self
            .read_scrobbler_secret(CRED_SIMKL_ACCESS_TOKEN)
            .ok_or_else(|| {
                FiraError::new(ErrorCode::Auth, "Simkl access_token is not configured")
            })?;
        SimklClient::new(client_id, access_token)
    }

    /// 发起 Trakt.tv OAuth2 Device Code 授权流程（返回供用户在浏览器输入的 `user_code` 与激活地址）。
    pub async fn trakt_request_device_code(&self) -> Result<TraktDeviceCode> {
        let client = self.build_trakt_client()?;
        self.trakt_request_device_code_with_client(&client).await
    }

    /// 使用自定义 [`TraktClient`] 发起 Device Code 流程（便于离线单测）。
    pub async fn trakt_request_device_code_with_client(
        &self,
        client: &TraktClient,
    ) -> Result<TraktDeviceCode> {
        client.request_device_code().await
    }

    /// 轮询 Trakt.tv Device Code 授权状态；一旦返回 `Authorized` 立即将 Token 加密写入系统钥匙串。
    pub async fn trakt_poll_device_token(
        &self,
        device_code: &str,
    ) -> Result<TraktDevicePollResult> {
        let client = self.build_trakt_client()?;
        self.trakt_poll_device_token_with_client(&client, device_code)
            .await
    }

    /// 使用自定义 [`TraktClient`] 轮询授权并在授权成功时持久化 Token 到钥匙串。
    pub async fn trakt_poll_device_token_with_client(
        &self,
        client: &TraktClient,
        device_code: &str,
    ) -> Result<TraktDevicePollResult> {
        let res = client.poll_device_token(device_code).await?;
        if let TraktDevicePollResult::Authorized(ref token) = res {
            self.persist_trakt_token(token).await?;
        }
        Ok(res)
    }

    async fn persist_trakt_token(&self, token: &fira_enrich::TraktTokenResponse) -> Result<()> {
        self.write_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN, Some(&token.access_token))?;
        if !token.refresh_token.trim().is_empty() {
            self.write_scrobbler_secret(CRED_TRAKT_REFRESH_TOKEN, Some(&token.refresh_token))?;
        }
        if token.expires_in > 0 {
            let issued = if token.created_at > 0 {
                token.created_at
            } else {
                (now_ms() / 1000).max(0) as u64
            };
            let expires_at = issued.saturating_add(token.expires_in);
            let _ = self
                .library
                .set_setting(
                    SETTING_TRAKT_TOKEN_EXPIRES_AT.to_string(),
                    expires_at.to_string(),
                )
                .await;
        }
        Ok(())
    }

    /// 检查并在过期前（或强制刷新时）使用 `refresh_token` 轮换 Trakt OAuth2 令牌。
    ///
    /// 返回 `Ok(true)` 表示已成功轮换新令牌，`Ok(false)` 表示当前令牌仍在有效期内无需刷新。
    pub async fn trakt_refresh_token_if_needed(&self, force: bool) -> Result<bool> {
        let client = self.build_trakt_client()?;
        self.trakt_refresh_token_if_needed_with_client(&client, force)
            .await
    }

    /// 使用自定义 [`TraktClient`] 执行令牌轮换（便于离线单测）。
    pub async fn trakt_refresh_token_if_needed_with_client(
        &self,
        client: &TraktClient,
        force: bool,
    ) -> Result<bool> {
        if !force {
            let now_secs = (now_ms() / 1000).max(0) as u64;
            let expires_at = self
                .library
                .get_setting(SETTING_TRAKT_TOKEN_EXPIRES_AT.to_string())
                .await
                .ok()
                .flatten()
                .and_then(|v| v.trim().parse::<u64>().ok());
            // 未记录过期时间或距离过期超过 5 分钟时暂不主动刷新
            if expires_at.is_none_or(|exp| now_secs.saturating_add(300) < exp) {
                return Ok(false);
            }
        }
        let refresh_token = self
            .read_scrobbler_secret(CRED_TRAKT_REFRESH_TOKEN)
            .ok_or_else(|| {
                FiraError::new(ErrorCode::Auth, "Trakt refresh_token is not configured")
            })?;
        let rotated = client.refresh_access_token(&refresh_token).await?;
        self.persist_trakt_token(&rotated).await?;
        Ok(true)
    }

    /// 将指定影视条目的播放状态（`Start` / `Pause` / `Stop`）同步到所有已启用的 Scrobbler 平台。
    ///
    /// 自动从资料库组装 `ScrobbleMediaIds`（含父剧集的 TMDB / IMDb / Bangumi ID），各平台错误相互隔离。
    pub async fn scrobble_item_playback(
        &self,
        item_id: MediaItemId,
        action: ScrobbleAction,
        progress_percent: f32,
    ) -> Result<Vec<ScrobbleProviderReport>> {
        let cfg = self.get_scrobbler_config()?;
        let mut providers: Vec<Arc<dyn ScrobblerProvider>> = Vec::new();
        let mut reports = Vec::new();

        if cfg.trakt_enabled {
            let _ = self.trakt_refresh_token_if_needed(false).await;
            match self.build_trakt_client() {
                Ok(c) => {
                    let media = self.build_scrobble_media_ids(item_id).await?;
                    let clamped = if progress_percent.is_finite() {
                        progress_percent.clamp(0.0, 100.0)
                    } else {
                        0.0
                    };
                    let threshold = sanitize_threshold(cfg.auto_scrobble_threshold_percent);
                    let eff_progress = if action == ScrobbleAction::Stop && clamped < threshold {
                        clamped.min(79.0)
                    } else {
                        clamped
                    };
                    match c.scrobble(action, &media, eff_progress).await {
                        Ok(outcome) => reports.push(ScrobbleProviderReport {
                            provider: "trakt".to_string(),
                            outcome: Some(outcome),
                            error: None,
                        }),
                        Err(err) if err.code == ErrorCode::Auth => {
                            // 401 令牌过期时自动尝试一次 refresh_token 轮换并重试
                            if self
                                .trakt_refresh_token_if_needed(true)
                                .await
                                .unwrap_or(false)
                            {
                                match self.build_trakt_client() {
                                    Ok(refreshed) => {
                                        match refreshed.scrobble(action, &media, eff_progress).await
                                        {
                                            Ok(outcome) => reports.push(ScrobbleProviderReport {
                                                provider: "trakt".to_string(),
                                                outcome: Some(outcome),
                                                error: None,
                                            }),
                                            Err(retry_err) => {
                                                reports.push(ScrobbleProviderReport {
                                                    provider: "trakt".to_string(),
                                                    outcome: None,
                                                    error: Some(retry_err.message),
                                                })
                                            }
                                        }
                                    }
                                    Err(e) => reports.push(ScrobbleProviderReport {
                                        provider: "trakt".to_string(),
                                        outcome: None,
                                        error: Some(e.message),
                                    }),
                                }
                            } else {
                                reports.push(ScrobbleProviderReport {
                                    provider: "trakt".to_string(),
                                    outcome: None,
                                    error: Some(err.message),
                                });
                            }
                        }
                        Err(err) => reports.push(ScrobbleProviderReport {
                            provider: "trakt".to_string(),
                            outcome: None,
                            error: Some(err.message),
                        }),
                    }
                }
                Err(e) => reports.push(ScrobbleProviderReport {
                    provider: "trakt".to_string(),
                    outcome: None,
                    error: Some(e.message),
                }),
            }
        }
        if cfg.bangumi_enabled {
            match self.build_bangumi_scrobbler_client() {
                Ok(c) => providers.push(Arc::new(c)),
                Err(e) => reports.push(ScrobbleProviderReport {
                    provider: "bangumi".to_string(),
                    outcome: None,
                    error: Some(e.message),
                }),
            }
        }
        if cfg.simkl_enabled {
            match self.build_simkl_client() {
                Ok(c) => providers.push(Arc::new(c)),
                Err(e) => reports.push(ScrobbleProviderReport {
                    provider: "simkl".to_string(),
                    outcome: None,
                    error: Some(e.message),
                }),
            }
        }

        let mut dispatched = self
            .scrobble_item_playback_with_providers(
                item_id,
                action,
                progress_percent,
                cfg.auto_scrobble_threshold_percent,
                &providers,
            )
            .await?;
        reports.append(&mut dispatched);
        Ok(reports)
    }

    /// 使用显式注入的提供方列表执行条目 Scrobble（便于离线/回环单测）。
    pub async fn scrobble_item_playback_with_providers(
        &self,
        item_id: MediaItemId,
        action: ScrobbleAction,
        progress_percent: f32,
        threshold_percent: f32,
        providers: &[Arc<dyn ScrobblerProvider>],
    ) -> Result<Vec<ScrobbleProviderReport>> {
        if providers.is_empty() {
            return Ok(Vec::new());
        }
        let media = self.build_scrobble_media_ids(item_id).await?;
        let clamped_progress = if progress_percent.is_finite() {
            progress_percent.clamp(0.0, 100.0)
        } else {
            0.0
        };
        let threshold = sanitize_threshold(threshold_percent);
        // 若用户调高了阈值且尚未达到，则在 Stop 时向提供方上报略低于 80% 的进度避免误标已看
        let effective_progress = if action == ScrobbleAction::Stop && clamped_progress < threshold {
            clamped_progress.min(79.0)
        } else {
            clamped_progress
        };

        let mut reports = Vec::with_capacity(providers.len());
        for provider in providers {
            let name = provider.provider_name().to_string();
            match provider.scrobble(action, &media, effective_progress).await {
                Ok(outcome) => reports.push(ScrobbleProviderReport {
                    provider: name,
                    outcome: Some(outcome),
                    error: None,
                }),
                Err(err) => reports.push(ScrobbleProviderReport {
                    provider: name,
                    outcome: None,
                    error: Some(err.message),
                }),
            }
        }
        Ok(reports)
    }

    /// 拉取当前配置 Bangumi 用户的「在看」番剧列表。
    pub async fn bangumi_fetch_watching_anime(&self) -> Result<Vec<BangumiWatchingAnime>> {
        let cfg = self.get_scrobbler_config()?;
        let username = cfg.bangumi_username.ok_or_else(|| {
            FiraError::invalid("Bangumi username must be configured in scrobbler settings")
        })?;
        let client = self.build_bangumi_scrobbler_client()?;
        self.bangumi_fetch_watching_anime_with_client(&client, &username)
            .await
    }

    /// 使用自定义 [`BangumiScrobblerClient`] 拉取「在看」番剧列表。
    pub async fn bangumi_fetch_watching_anime_with_client(
        &self,
        client: &BangumiScrobblerClient,
        username: &str,
    ) -> Result<Vec<BangumiWatchingAnime>> {
        client.fetch_watching_anime(username).await
    }

    /// 校验 Simkl 凭据并拉取已看历史归并到本地资料库，返回同步摘要 JSON 并写入 `CMD_RESULT_SCROBBLER_SIMKL_SYNC`。
    pub async fn simkl_sync_watched_history(&self, limit: u32) -> Result<serde_json::Value> {
        let client = match self.build_simkl_client() {
            Ok(c) => c,
            Err(err) => {
                let err_json = serde_json::json!({
                    "ok": false,
                    "pulled": 0,
                    "matched": 0,
                    "updated": 0,
                    "pushed": 0,
                    "error": err.message,
                })
                .to_string();
                let _ = self
                    .library
                    .set_setting(CMD_RESULT_SCROBBLER_SIMKL_SYNC.to_string(), err_json)
                    .await;
                return Err(err);
            }
        };
        self.simkl_sync_watched_history_with_client(&client, limit)
            .await
    }

    /// 使用自定义 [`SimklClient`] 执行 Simkl 已看历史同步（便于离线单测）。
    pub async fn simkl_sync_watched_history_with_client(
        &self,
        client: &SimklClient,
        limit: u32,
    ) -> Result<serde_json::Value> {
        let effective_limit = if limit == 0 { 100 } else { limit.clamp(1, 200) };
        let entries = match client.pull_watched_history(effective_limit).await {
            Ok(list) => list,
            Err(err) => {
                let err_json = serde_json::json!({
                    "ok": false,
                    "pulled": 0,
                    "matched": 0,
                    "updated": 0,
                    "pushed": 0,
                    "error": err.message,
                })
                .to_string();
                let _ = self
                    .library
                    .set_setting(CMD_RESULT_SCROBBLER_SIMKL_SYNC.to_string(), err_json)
                    .await;
                return Err(err);
            }
        };
        let pulled = entries.len() as u64;
        let inputs: Vec<TraktWatchedSyncInput> = entries
            .into_iter()
            .map(|e| TraktWatchedSyncInput {
                tmdb_id: e.ids.tmdb_id.and_then(|v| i64::try_from(v).ok()),
                imdb_id: e.ids.imdb_id,
                season: e.ids.season,
                episode: e.ids.episode,
                watched_at_ms: crate::media_server::parse_iso8601_utc_ms(&e.watched_at),
            })
            .collect();
        let (matched, updated) = self.library.reconcile_trakt_watched_history(inputs).await?;
        if updated > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        let summary = serde_json::json!({
            "ok": true,
            "pulled": pulled,
            "matched": matched,
            "updated": updated,
            "pushed": 0u64,
            "error": serde_json::Value::Null,
        });
        let _ = self
            .library
            .set_setting(
                CMD_RESULT_SCROBBLER_SIMKL_SYNC.to_string(),
                summary.to_string(),
            )
            .await;
        Ok(summary)
    }

    /// 经 `get_setting` 分发 `__fira_query__:scrobbler:*`。
    pub(crate) async fn try_handle_scrobbler_query(&self, key: &str) -> Result<Option<String>> {
        if key == QUERY_SCROBBLER_BANGUMI_WATCHING {
            let items = self.bangumi_fetch_watching_anime().await?;
            let json = serde_json::to_string(&items)
                .map_err(|e| FiraError::internal(format!("encode bangumi watching: {e}")))?;
            return Ok(Some(json));
        }
        Ok(None)
    }

    /// 经 `set_setting` 分发 `__fira_cmd__:scrobbler:*`。
    pub(crate) async fn handle_scrobbler_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key == CMD_SCROBBLER_SIMKL_SYNC {
            let limit = serde_json::from_str::<serde_json::Value>(value.trim())
                .ok()
                .and_then(|v| v.get("limit").and_then(|n| n.as_u64()))
                .and_then(|n| u32::try_from(n).ok())
                .unwrap_or(100);
            let _ = self.simkl_sync_watched_history(limit).await?;
            return Ok(());
        }
        Err(FiraError::invalid(format!("unknown scrobbler cmd: {key}")))
    }

    /// 拉取当前 Trakt 账号的最近观影历史记录（自动处理过期或 401 令牌轮换）。
    pub async fn trakt_pull_watched_history(&self, limit: u32) -> Result<Vec<WatchedHistoryEntry>> {
        let _ = self.trakt_refresh_token_if_needed(false).await;
        let client = self.build_trakt_client()?;
        self.trakt_pull_watched_history_with_client(&client, limit)
            .await
    }

    /// 使用自定义 [`TraktClient`] 拉取观影历史（收到 401 时自动使用 `refresh_token` 轮换并重试一次）。
    pub async fn trakt_pull_watched_history_with_client(
        &self,
        client: &TraktClient,
        limit: u32,
    ) -> Result<Vec<WatchedHistoryEntry>> {
        match client.pull_watched_history(limit).await {
            Ok(entries) => Ok(entries),
            Err(err) if err.code == ErrorCode::Auth => {
                if self
                    .trakt_refresh_token_if_needed_with_client(client, true)
                    .await
                    .unwrap_or(false)
                {
                    if let Some(new_token) = self.read_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN) {
                        let refreshed = client.with_access_token(new_token);
                        return refreshed.pull_watched_history(limit).await;
                    }
                }
                Err(err)
            }
            Err(err) => Err(err),
        }
    }

    /// 拉取 Trakt 观影历史并按 TMDB / IMDb ID 双向归并到本地 SQLite 资料库，返回同步统计。
    pub async fn trakt_sync_watched_history(&self, limit: u32) -> Result<TraktSyncReport> {
        let _ = self.trakt_refresh_token_if_needed(false).await;
        let client = self.build_trakt_client()?;
        self.trakt_sync_watched_history_with_client(&client, limit)
            .await
    }

    /// 使用自定义 [`TraktClient`] 拉取并归并 Trakt 已看历史（便于离线单测）。
    pub async fn trakt_sync_watched_history_with_client(
        &self,
        client: &TraktClient,
        limit: u32,
    ) -> Result<TraktSyncReport> {
        let effective_limit = if limit == 0 { 100 } else { limit.clamp(1, 200) };
        let entries = self
            .trakt_pull_watched_history_with_client(client, effective_limit)
            .await?;
        let pulled = entries.len() as u32;
        let inputs: Vec<TraktWatchedSyncInput> = entries
            .into_iter()
            .map(|e| TraktWatchedSyncInput {
                tmdb_id: e.ids.tmdb_id.and_then(|v| i64::try_from(v).ok()),
                imdb_id: e.ids.imdb_id,
                season: e.ids.season,
                episode: e.ids.episode,
                watched_at_ms: crate::media_server::parse_iso8601_utc_ms(&e.watched_at),
            })
            .collect();

        let (matched, updated) = self.library.reconcile_trakt_watched_history(inputs).await?;
        if updated > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(TraktSyncReport {
            pulled,
            matched,
            updated,
        })
    }

    /// 拉取当前 Trakt 账号的 `/sync/playback` 暂停续播记录（自动处理过期或 401 令牌轮换）。
    pub async fn trakt_pull_playback_progress(
        &self,
        limit: Option<u32>,
    ) -> Result<Vec<TraktPlaybackItem>> {
        let _ = self.trakt_refresh_token_if_needed(false).await;
        let client = self.build_trakt_client()?;
        self.trakt_pull_playback_progress_with_client(&client, limit)
            .await
    }

    /// 使用自定义 [`TraktClient`] 拉取 `/sync/playback`（收到 401 时自动刷新令牌并重试一次）。
    pub async fn trakt_pull_playback_progress_with_client(
        &self,
        client: &TraktClient,
        limit: Option<u32>,
    ) -> Result<Vec<TraktPlaybackItem>> {
        match client.pull_playback_progress(limit).await {
            Ok(items) => Ok(items),
            Err(err) if err.code == ErrorCode::Auth => {
                if self
                    .trakt_refresh_token_if_needed_with_client(client, true)
                    .await
                    .unwrap_or(false)
                {
                    if let Some(new_token) = self.read_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN) {
                        let refreshed = client.with_access_token(new_token);
                        return refreshed.pull_playback_progress(limit).await;
                    }
                }
                Err(err)
            }
            Err(err) => Err(err),
        }
    }

    /// 删除 Trakt 上指定 `playback_id` 的续播进度记录（`DELETE /sync/playback/{id}`）。
    pub async fn trakt_delete_playback_progress(&self, playback_id: u64) -> Result<()> {
        let _ = self.trakt_refresh_token_if_needed(false).await;
        let client = self.build_trakt_client()?;
        self.trakt_delete_playback_progress_with_client(&client, playback_id)
            .await
    }

    /// 使用自定义 [`TraktClient`] 删除 `/sync/playback/{id}`（收到 401 时自动刷新令牌并重试一次）。
    pub async fn trakt_delete_playback_progress_with_client(
        &self,
        client: &TraktClient,
        playback_id: u64,
    ) -> Result<()> {
        match client.delete_playback_progress(playback_id).await {
            Ok(()) => Ok(()),
            Err(err) if err.code == ErrorCode::Auth => {
                if self
                    .trakt_refresh_token_if_needed_with_client(client, true)
                    .await
                    .unwrap_or(false)
                {
                    if let Some(new_token) = self.read_scrobbler_secret(CRED_TRAKT_ACCESS_TOKEN) {
                        let refreshed = client.with_access_token(new_token);
                        return refreshed.delete_playback_progress(playback_id).await;
                    }
                }
                Err(err)
            }
            Err(err) => Err(err),
        }
    }

    /// 拉取 Trakt `/sync/playback` 续播断点并按 LWW 规则归并到本地资料库，返回同步统计。
    pub async fn trakt_sync_playback_progress(
        &self,
        limit: Option<u32>,
    ) -> Result<TraktPlaybackSyncReport> {
        let _ = self.trakt_refresh_token_if_needed(false).await;
        let client = self.build_trakt_client()?;
        self.trakt_sync_playback_progress_with_client(&client, limit)
            .await
    }

    /// 使用自定义 [`TraktClient`] 拉取并按 LWW 规则归并 Trakt 续播断点（便于离线单测）。
    pub async fn trakt_sync_playback_progress_with_client(
        &self,
        client: &TraktClient,
        limit: Option<u32>,
    ) -> Result<TraktPlaybackSyncReport> {
        let entries = self
            .trakt_pull_playback_progress_with_client(client, limit)
            .await?;
        let pulled = entries.len() as u32;
        let inputs: Vec<TraktPlaybackSyncInput> = entries
            .into_iter()
            .map(|e| TraktPlaybackSyncInput {
                playback_id: e.id,
                tmdb_id: e.ids.tmdb_id.and_then(|v| i64::try_from(v).ok()),
                imdb_id: e.ids.imdb_id,
                season: e.ids.season,
                episode: e.ids.episode,
                progress_percent: e.progress,
                paused_at_ms: crate::media_server::parse_iso8601_utc_ms(&e.paused_at),
            })
            .collect();

        let (matched, updated, skipped) = self
            .library
            .reconcile_trakt_playback_progress(inputs)
            .await?;
        if updated > 0 {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(TraktPlaybackSyncReport {
            pulled,
            matched,
            updated,
            skipped,
        })
    }

    /// 解析并缓存 Bangumi `subject_id` 对应的全局 `bangumi_episode_id`（优先读取内存缓存，未命中时调用 `BangumiClient::fetch_bangumi_episodes`）。
    pub(crate) async fn resolve_bangumi_episode_id_with_client(
        &self,
        client: &fira_enrich::BangumiClient,
        subject_id: u64,
        season: Option<u32>,
        episode: u32,
    ) -> Option<u64> {
        if subject_id == 0 || episode == 0 {
            return None;
        }
        let cached = self
            .bangumi_episode_cache
            .read()
            .ok()
            .and_then(|map| map.get(&subject_id).cloned());
        let episodes = match cached {
            Some(list) => list,
            None => {
                let fetched = client.fetch_bangumi_episodes(subject_id).await.ok()?;
                if let Ok(mut map) = self.bangumi_episode_cache.write() {
                    if map.len() >= 128 {
                        map.clear();
                    }
                    map.insert(subject_id, fetched.clone());
                }
                fetched
            }
        };
        let want_season = match season {
            Some(0) => 0u32,
            _ => 1u32,
        };
        episodes
            .iter()
            .find(|ep| ep.season_no == want_season && ep.episode_no == episode)
            .or_else(|| {
                episodes
                    .iter()
                    .find(|ep| ep.season_no == want_season && ep.sort == Some(episode))
            })
            .or_else(|| episodes.iter().find(|ep| ep.episode_no == episode))
            .map(|ep| ep.id)
    }

    async fn build_scrobble_media_ids(&self, item_id: MediaItemId) -> Result<ScrobbleMediaIds> {
        let detail = self.library.get_media_detail(item_id).await?;
        let mut ids = ScrobbleMediaIds {
            title: detail.summary.title.clone(),
            year: detail.summary.year,
            season: detail.summary.season_no,
            episode: detail.summary.episode_no,
            ..Default::default()
        };
        apply_uid_to_scrobble_ids(&detail.summary.uid.0, &mut ids);

        // 对所有条目（含电影与单集）均读取数据库保存的外部 ID，避免电影丢弃 IMDb / TMDB / Bangumi ID。
        if let Ok((tmdb_opt, imdb_opt, bgm_opt)) = self.library.get_item_external_ids(item_id).await
        {
            if ids.tmdb_id.is_none() {
                ids.tmdb_id = tmdb_opt.filter(|&v| v > 0).map(|v| v as u64);
            }
            if ids.imdb_id.is_none() {
                ids.imdb_id = imdb_opt
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty());
            }
            if ids.bangumi_id.is_none() {
                ids.bangumi_id = bgm_opt.filter(|&v| v > 0).map(|v| v as u64);
            }
        }

        // 单集条目回溯父剧集以补全剧名、年份及 TMDB / Bangumi / IMDb ID
        if detail.summary.kind == MediaKind::Episode {
            if let Some(parent_id) = detail.summary.parent_id {
                if let Ok(parent_detail) = self.library.get_media_detail(parent_id).await {
                    if !parent_detail.summary.title.trim().is_empty() {
                        ids.title = parent_detail.summary.title.clone();
                    }
                    if ids.year.is_none() {
                        ids.year = parent_detail.summary.year;
                    }
                    apply_uid_to_scrobble_ids(&parent_detail.summary.uid.0, &mut ids);
                }
                if let Ok((tmdb_opt, imdb_opt, bgm_opt)) =
                    self.library.get_item_external_ids(parent_id).await
                {
                    if ids.tmdb_id.is_none() {
                        ids.tmdb_id = tmdb_opt.filter(|&v| v > 0).map(|v| v as u64);
                    }
                    if ids.imdb_id.is_none() {
                        ids.imdb_id = imdb_opt
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty());
                    }
                    if ids.bangumi_id.is_none() {
                        ids.bangumi_id = bgm_opt.filter(|&v| v > 0).map(|v| v as u64);
                    }
                }
                if let Ok(provider_ids) = self.library.get_series_provider_ids(parent_id).await {
                    if ids.tmdb_id.is_none() {
                        ids.tmdb_id = provider_ids.tmdb_id.filter(|&v| v > 0).map(|v| v as u64);
                    }
                    if ids.bangumi_id.is_none() {
                        ids.bangumi_id =
                            provider_ids.bangumi_id.filter(|&v| v > 0).map(|v| v as u64);
                    }
                }
            }
        }

        if ids.bangumi_id.is_some() {
            ids.is_anime = true;
        }

        // Bangumi E2E: 若已具备 subject_id 与集号但缺少 bangumi_episode_id，自动通过 BangumiClient 拉取并缓存解析。
        if let (Some(subject_id), Some(ep_no), None) =
            (ids.bangumi_id, ids.episode, ids.bangumi_episode_id)
        {
            let bgm_token = self
                .read_scrobbler_secret(CRED_BANGUMI_ACCESS_TOKEN)
                .or_else(|| self.read_scrobbler_secret(crate::enrich::CRED_BANGUMI_TOKEN));
            if let Ok(bgm_client) = fira_enrich::BangumiClient::new(bgm_token) {
                ids.bangumi_episode_id = self
                    .resolve_bangumi_episode_id_with_client(
                        &bgm_client,
                        subject_id,
                        ids.season,
                        ep_no,
                    )
                    .await;
            }
        }

        Ok(ids)
    }
}

fn apply_uid_to_scrobble_ids(uid: &str, ids: &mut ScrobbleMediaIds) {
    if let Some(rest) = uid.strip_prefix("tmdb:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() >= 2 && ids.tmdb_id.is_none() {
            if let Ok(val) = parts[1].parse::<u64>() {
                ids.tmdb_id = Some(val);
            }
        }
    } else if let Some(rest) = uid.strip_prefix("imdb:") {
        let trimmed = rest.trim();
        if !trimmed.is_empty() && ids.imdb_id.is_none() {
            ids.imdb_id = Some(trimmed.to_string());
        }
    } else if let Some(rest) = uid.strip_prefix("bangumi:") {
        if ids.bangumi_id.is_none() {
            if let Ok(val) = rest.trim().parse::<u64>() {
                ids.bangumi_id = Some(val);
            }
        }
    }
}

fn sanitize_threshold(raw: f32) -> f32 {
    if raw.is_finite() {
        raw.clamp(50.0, 99.0)
    } else {
        DEFAULT_AUTO_SCROBBLE_THRESHOLD_PERCENT
    }
}

fn write_scrobbler_json_atomic<T: Serialize>(path: &Path, value: &T) -> Result<()> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(parent)?;
    let tmp = parent.join(format!(".scrobbler.{}.tmp", std::process::id()));
    let json = serde_json::to_string_pretty(value)
        .map_err(|e| FiraError::internal(format!("serialize scrobbler config: {e}")))?;
    std::fs::write(&tmp, json)?;
    if let Err(err) = std::fs::rename(&tmp, path) {
        let _ = std::fs::remove_file(&tmp);
        return Err(FiraError::from(err));
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::CredentialStore;
    use axum::extract::Path as AxumPath;
    use axum::http::StatusCode;
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use fira_types::{now_ms, SourceConfig, SourceKind};
    use std::collections::{BTreeMap, HashMap};
    use std::sync::Mutex;

    #[derive(Default)]
    struct MemoryKeychain {
        inner: Mutex<HashMap<String, String>>,
    }

    impl CredentialStore for MemoryKeychain {
        fn get(&self, key: &str) -> Option<String> {
            self.inner.lock().unwrap().get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.inner
                .lock()
                .unwrap()
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.inner.lock().unwrap().remove(key);
            Ok(())
        }
    }

    fn temp_scrobbler_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_scrobbler_{tag}_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[tokio::test]
    async fn scrobbler_config_keychain_trakt_device_flow_and_playback_dispatch() {
        let dir = temp_scrobbler_dir("flow");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Interstellar.2014.mkv"), b"movie").unwrap();

        let keychain = Arc::new(MemoryKeychain::default());
        let core = FiraCore::open(dir.join("data"), Some(keychain.clone()))
            .await
            .unwrap();

        // 1. 保存配置与凭据：确认明文密钥绝不落入 scrobbler.json
        core.set_trakt_credentials(Some("trakt-cid"), Some("trakt-sec"), None)
            .unwrap();
        core.set_bangumi_scrobbler_token(Some("bgm-pat-secret"))
            .unwrap();
        core.set_simkl_credentials(Some("simkl-cid"), Some("simkl-tok"))
            .unwrap();

        let saved_cfg = core
            .save_scrobbler_config(ScrobblerConfig {
                trakt_enabled: true,
                bangumi_enabled: true,
                simkl_enabled: true,
                bangumi_username: Some("  fira_tester  ".to_string()),
                auto_scrobble_threshold_percent: 88.0,
            })
            .unwrap();
        assert_eq!(saved_cfg.bangumi_username.as_deref(), Some("fira_tester"));
        assert!((saved_cfg.auto_scrobble_threshold_percent - 88.0).abs() < 1e-4);

        let raw_json = std::fs::read_to_string(core.scrobbler_config_path()).unwrap();
        assert!(!raw_json.contains("trakt-sec"));
        assert!(!raw_json.contains("bgm-pat-secret"));
        assert!(!raw_json.contains("simkl-tok"));

        let status = core.scrobbler_credential_status();
        assert!(status.has_trakt_client_id);
        assert!(status.has_trakt_client_secret);
        assert!(!status.has_trakt_access_token);
        assert!(status.has_bangumi_access_token);
        assert!(status.has_simkl_access_token);

        // 2. 启动本地 Mock HTTP 服务验证 Trakt Device Code -> Token 持久化 -> Scrobble + 历史拉取 + Bangumi 在看
        let app = Router::new()
            .route(
                "/oauth/device/code",
                post(|| async {
                    Json(serde_json::json!({
                        "device_code": "dev-code-1",
                        "user_code": "FIRA-8888",
                        "verification_url": "https://trakt.tv/activate",
                        "expires_in": 600,
                        "interval": 5
                    }))
                }),
            )
            .route(
                "/oauth/device/token",
                post(|| async {
                    Json(serde_json::json!({
                        "access_token": "issued-trakt-access",
                        "token_type": "bearer",
                        "expires_in": 7776000,
                        "refresh_token": "issued-trakt-refresh",
                        "scope": "public",
                        "created_at": 1700000000
                    }))
                }),
            )
            .route(
                "/scrobble/stop",
                post(|| async {
                    (
                        StatusCode::CREATED,
                        Json(serde_json::json!({ "id": 999, "action": "scrobble" })),
                    )
                }),
            )
            .route(
                "/sync/history",
                get(|| async {
                    Json(serde_json::json!([
                        {
                            "watched_at": "2026-12-23T10:00:00Z",
                            "type": "movie",
                            "movie": {
                                "title": "Interstellar",
                                "year": 2014,
                                "ids": { "tmdb": 157336, "imdb": "tt0816692" }
                            }
                        }
                    ]))
                }),
            )
            .route(
                "/v0/users/{user}/collections",
                get(|AxumPath(user): AxumPath<String>| async move {
                    assert_eq!(user, "fira_tester");
                    Json(serde_json::json!({
                        "data": [
                            {
                                "subject_id": 400602,
                                "ep_status": 5,
                                "updated_at": "2026-12-23T11:00:00Z",
                                "subject": {
                                    "name": "Sousou no Frieren",
                                    "name_cn": "葬送的芙莉莲",
                                    "eps": 28
                                }
                            }
                        ]
                    }))
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let trakt_unauthed = TraktClient::with_endpoint(
            &base,
            "trakt-cid",
            Some("trakt-sec".to_string()),
            None,
            reqwest::Client::new(),
        )
        .unwrap();
        let dc = core
            .trakt_request_device_code_with_client(&trakt_unauthed)
            .await
            .unwrap();
        assert_eq!(dc.user_code, "FIRA-8888");

        let poll = core
            .trakt_poll_device_token_with_client(&trakt_unauthed, &dc.device_code)
            .await
            .unwrap();
        assert!(matches!(poll, TraktDevicePollResult::Authorized(_)));
        // 授权成功后自动落入系统钥匙串
        assert_eq!(
            keychain.get(CRED_TRAKT_ACCESS_TOKEN).as_deref(),
            Some("issued-trakt-access")
        );
        assert_eq!(
            keychain.get(CRED_TRAKT_REFRESH_TOKEN).as_deref(),
            Some("issued-trakt-refresh")
        );

        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let item_id = core.library().list_media(None, 10, 0).await.unwrap()[0].id;

        let trakt_authed = TraktClient::with_endpoint(
            &base,
            "trakt-cid",
            Some("trakt-sec".to_string()),
            keychain.get(CRED_TRAKT_ACCESS_TOKEN),
            reqwest::Client::new(),
        )
        .unwrap();
        let bgm_client = BangumiScrobblerClient::with_endpoint(
            &base,
            "bgm-pat-secret",
            Some("fira_tester".to_string()),
            reqwest::Client::new(),
        )
        .unwrap();

        // 多提供方分发：Trakt 成功 + Bangumi（电影无 bangumi_episode_id 报错）相互隔离不崩溃
        let providers: Vec<Arc<dyn ScrobblerProvider>> =
            vec![Arc::new(trakt_authed.clone()), Arc::new(bgm_client.clone())];
        let reports = core
            .scrobble_item_playback_with_providers(
                item_id,
                ScrobbleAction::Stop,
                92.0,
                85.0,
                &providers,
            )
            .await
            .unwrap();
        assert_eq!(reports.len(), 2);
        assert!(reports[0].error.is_none());
        assert!(reports[0].outcome.as_ref().unwrap().marked_watched);
        assert_eq!(reports[1].provider, "bangumi");
        assert!(reports[1].error.is_some());

        let history = core
            .trakt_pull_watched_history_with_client(&trakt_authed, 20)
            .await
            .unwrap();
        assert_eq!(history.len(), 1);
        assert_eq!(history[0].ids.title, "Interstellar");

        let watching = core
            .bangumi_fetch_watching_anime_with_client(&bgm_client, "fira_tester")
            .await
            .unwrap();
        assert_eq!(watching.len(), 1);
        assert_eq!(watching[0].subject_id, 400602);
        assert_eq!(watching[0].ep_status, 5);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn partial_scrobbler_credential_updates_preserve_sibling_secrets() {
        let dir = temp_scrobbler_dir("partial_creds");
        let keychain = Arc::new(MemoryKeychain::default());
        let core = FiraCore::open(dir.join("data"), Some(keychain.clone()))
            .await
            .unwrap();

        // 1. Seed full Trakt & Simkl credentials.
        core.set_trakt_credentials(
            Some("trakt-cid-1"),
            Some("trakt-sec-1"),
            Some("trakt-tok-1"),
        )
        .unwrap();
        core.set_simkl_credentials(Some("simkl-cid-1"), Some("simkl-tok-1"))
            .unwrap();

        // 2. Partial Trakt update (only client_id) must preserve client_secret & access_token.
        core.set_trakt_credentials(Some("trakt-cid-2"), None, None)
            .unwrap();
        assert_eq!(
            keychain.get(CRED_TRAKT_CLIENT_ID).as_deref(),
            Some("trakt-cid-2")
        );
        assert_eq!(
            keychain.get(CRED_TRAKT_CLIENT_SECRET).as_deref(),
            Some("trakt-sec-1")
        );
        assert_eq!(
            keychain.get(CRED_TRAKT_ACCESS_TOKEN).as_deref(),
            Some("trakt-tok-1")
        );

        // 3. Partial Simkl update (only access_token) must preserve client_id.
        core.set_simkl_credentials(None, Some("simkl-tok-2"))
            .unwrap();
        assert_eq!(
            keychain.get(CRED_SIMKL_CLIENT_ID).as_deref(),
            Some("simkl-cid-1")
        );
        assert_eq!(
            keychain.get(CRED_SIMKL_ACCESS_TOKEN).as_deref(),
            Some("simkl-tok-2")
        );

        // 4. Passing all None clears all keys for each provider.
        core.set_trakt_credentials(None, None, None).unwrap();
        core.set_simkl_credentials(None, None).unwrap();
        let status = core.scrobbler_credential_status();
        assert!(!status.has_trakt_client_id);
        assert!(!status.has_trakt_client_secret);
        assert!(!status.has_trakt_access_token);
        assert!(!status.has_simkl_client_id);
        assert!(!status.has_simkl_access_token);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn trakt_sync_watched_history_refreshes_401_token_and_reconciles_sqlite() {
        let dir = temp_scrobbler_dir("trakt_2way");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Interstellar.2014.mkv"), b"movie").unwrap();

        let keychain = Arc::new(MemoryKeychain::default());
        let core = FiraCore::open(dir.join("data"), Some(keychain.clone()))
            .await
            .unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let item_id = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()[0]
            .id;

        // Bind TMDB ID 157336 on local movie
        core.set_manual_metadata_override(
            item_id,
            fira_library::ManualMetadataOverride {
                tmdb_id: Some(Some(157336)),
                ..Default::default()
            },
        )
        .await
        .unwrap();

        // Seed expired access_token + valid refresh_token
        keychain.set(CRED_TRAKT_CLIENT_ID, "cid").unwrap();
        keychain.set(CRED_TRAKT_CLIENT_SECRET, "csec").unwrap();
        keychain
            .set(CRED_TRAKT_ACCESS_TOKEN, "expired-tok")
            .unwrap();
        keychain.set(CRED_TRAKT_REFRESH_TOKEN, "ref-tok-1").unwrap();

        let app = Router::new()
            .route(
                "/oauth/token",
                post(|| async {
                    Json(serde_json::json!({
                        "access_token": "fresh-tok-2",
                        "token_type": "bearer",
                        "expires_in": 7776000,
                        "refresh_token": "ref-tok-2",
                        "scope": "public",
                        "created_at": 1760000000
                    }))
                }),
            )
            .route(
                "/sync/history",
                get(|headers: axum::http::HeaderMap| async move {
                    let auth = headers
                        .get(axum::http::header::AUTHORIZATION)
                        .and_then(|v| v.to_str().ok())
                        .unwrap_or("");
                    if auth == "Bearer fresh-tok-2" {
                        (
                            StatusCode::OK,
                            Json(serde_json::json!([
                                {
                                    "id": 1,
                                    "watched_at": "2026-07-01T10:00:00Z",
                                    "type": "movie",
                                    "movie": {
                                        "title": "Interstellar",
                                        "year": 2014,
                                        "ids": { "tmdb": 157336, "imdb": "tt0816692" }
                                    }
                                }
                            ])),
                        )
                    } else {
                        (StatusCode::UNAUTHORIZED, Json(serde_json::json!({})))
                    }
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let client = TraktClient::with_endpoint(
            format!("http://{addr}"),
            "cid",
            Some("csec".to_string()),
            Some("expired-tok".to_string()),
            reqwest::Client::new(),
        )
        .unwrap();

        let report = core
            .trakt_sync_watched_history_with_client(&client, 50)
            .await
            .unwrap();
        assert_eq!(report.pulled, 1);
        assert_eq!(report.matched, 1);
        assert_eq!(report.updated, 1);

        // Verify token rotation persisted to keychain
        assert_eq!(
            keychain.get(CRED_TRAKT_ACCESS_TOKEN).as_deref(),
            Some("fresh-tok-2")
        );
        assert_eq!(
            keychain.get(CRED_TRAKT_REFRESH_TOKEN).as_deref(),
            Some("ref-tok-2")
        );

        // Verify local movie is now marked watched
        let detail = core.library().get_media_detail(item_id).await.unwrap();
        assert!(detail.summary.is_watched);

        // Second sync is idempotent (matched=1, updated=0)
        let client2 = client.with_access_token("fresh-tok-2");
        let report2 = core
            .trakt_sync_watched_history_with_client(&client2, 50)
            .await
            .unwrap();
        assert_eq!(report2.matched, 1);
        assert_eq!(report2.updated, 0);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn trakt_sync_playback_lww_resume_merge_and_delete() {
        use axum::{
            extract::Path as AxumPath,
            http::{HeaderMap, StatusCode},
            routing::{delete, get},
            Json, Router,
        };
        use fira_types::{SourceConfig, SourceKind, WatchProgress};
        use std::collections::BTreeMap;
        use std::sync::atomic::{AtomicU64, Ordering};

        let dir = std::env::temp_dir().join(format!(
            "fira_trakt_playback_lww_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let keychain = Arc::new(MemoryKeychain::default());
        let core = FiraCore::open(&dir, Some(keychain.clone())).await.unwrap();
        core.set_trakt_credentials(Some("cid"), Some("csec"), Some("tok-ok"))
            .unwrap();

        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // Ingest two movies with known durations (7,200,000 ms = 2 hours)
        let m1_path = fira_vfs::VfsPath::parse("Interstellar (2014) {tmdb-157336}.mkv").unwrap();
        let m2_path = fira_vfs::VfsPath::parse("Dune (2021) {tmdb-438631}.mkv").unwrap();
        let probe_2h = fira_types::VideoProbeInfo {
            duration_ms: 7_200_000,
            ..Default::default()
        };
        core.library()
            .ingest_scanned_videos(
                sid,
                vec![
                    fira_scanner::ScannedVideo {
                        path: m1_path.clone(),
                        size: 5_000_000,
                        mtime_ms: 1000,
                        parsed: fira_scanner::parse_path_smart(&m1_path, None),
                        nfo: None,
                        series_nfo: None,
                        probe: Some(probe_2h.clone()),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                    fira_scanner::ScannedVideo {
                        path: m2_path.clone(),
                        size: 5_000_000,
                        mtime_ms: 1000,
                        parsed: fira_scanner::parse_path_smart(&m2_path, None),
                        nfo: None,
                        series_nfo: None,
                        probe: Some(probe_2h),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                ],
            )
            .await
            .unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let interstellar = movies.iter().find(|m| m.title == "Interstellar").unwrap();
        let dune = movies.iter().find(|m| m.title == "Dune").unwrap();

        // Interstellar has an OLDER local resume (ts = 2026-07-01T08:00:00Z) -> remote (10:00Z) MUST win
        let t_08 = crate::media_server::parse_iso8601_utc_ms("2026-07-01T08:00:00Z").unwrap();
        core.library()
            .save_watch_progress(WatchProgress {
                item_uid: interstellar.uid.0.clone(),
                position_ms: 600_000,
                duration_ms: 7_200_000,
                is_watched: false,
                play_count: 1,
                last_played_at: t_08,
                ..Default::default()
            })
            .await
            .unwrap();

        // Dune has a NEWER local resume (ts = 2026-07-01T14:00:00Z) -> local MUST win over remote (10:00Z)
        let t_14 = crate::media_server::parse_iso8601_utc_ms("2026-07-01T14:00:00Z").unwrap();
        core.library()
            .save_watch_progress(WatchProgress {
                item_uid: dune.uid.0.clone(),
                position_ms: 5_400_000,
                duration_ms: 7_200_000,
                is_watched: false,
                play_count: 1,
                last_played_at: t_14,
                ..Default::default()
            })
            .await
            .unwrap();

        let deleted_id = Arc::new(AtomicU64::new(0));
        let deleted_srv = Arc::clone(&deleted_id);
        let app = Router::new()
            .route(
                "/sync/playback",
                get(|headers: HeaderMap| async move {
                    assert_eq!(headers.get("authorization").unwrap(), "Bearer tok-ok");
                    Json(serde_json::json!([
                        {
                            "id": 77,
                            "progress": 50.0,
                            "paused_at": "2026-07-01T10:00:00Z",
                            "type": "movie",
                            "movie": {
                                "title": "Interstellar",
                                "year": 2014,
                                "ids": { "tmdb": 157336, "imdb": "tt0816692" }
                            }
                        },
                        {
                            "id": 88,
                            "progress": 25.0,
                            "paused_at": "2026-07-01T10:00:00Z",
                            "type": "movie",
                            "movie": {
                                "title": "Dune",
                                "year": 2021,
                                "ids": { "tmdb": 438631 }
                            }
                        }
                    ]))
                }),
            )
            .route(
                "/sync/playback/{id}",
                delete(move |AxumPath(id): AxumPath<u64>| {
                    let del = Arc::clone(&deleted_srv);
                    async move {
                        del.store(id, Ordering::SeqCst);
                        StatusCode::NO_CONTENT
                    }
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let client = TraktClient::with_endpoint(
            format!("http://{addr}"),
            "cid",
            Some("csec".to_string()),
            Some("tok-ok".to_string()),
            reqwest::Client::new(),
        )
        .unwrap();

        let report = core
            .trakt_sync_playback_progress_with_client(&client, Some(50))
            .await
            .unwrap();
        assert_eq!(report.pulled, 2);
        assert_eq!(report.matched, 2);
        assert_eq!(report.updated, 1);
        assert_eq!(report.skipped, 1);

        // Interstellar updated to 50% of 7,200,000 ms = 3,600,000 ms
        let inter_prog = core
            .library()
            .watch_progress(interstellar.uid.0.clone())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(inter_prog.position_ms, 3_600_000);
        assert!(!inter_prog.is_watched);

        // Dune retained newer local resume of 5,400,000 ms
        let dune_prog = core
            .library()
            .watch_progress(dune.uid.0.clone())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(dune_prog.position_ms, 5_400_000);

        // Deleting a playback record hits DELETE /sync/playback/{id}
        core.trakt_delete_playback_progress_with_client(&client, 77)
            .await
            .unwrap();
        assert_eq!(deleted_id.load(Ordering::SeqCst), 77);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn simkl_sync_result_bangumi_episode_cache_and_movie_external_ids_work() {
        let dir = temp_scrobbler_dir("v056_scrobbler");
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Spirited.Away.2001.mkv"), b"movie").unwrap();

        let keychain = Arc::new(MemoryKeychain::default());
        let core = FiraCore::open(dir.join("data"), Some(keychain))
            .await
            .unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();
        let movie = core.library().list_media(None, 10, 0).await.unwrap()[0].clone();

        // Populate DB external IDs (while UID remains local/non-tmdb)
        core.library()
            .set_manual_metadata_override(
                movie.id,
                fira_library::ManualMetadataOverride {
                    tmdb_id: Some(Some(129)),
                    imdb_id: Some(Some("tt0245429".into())),
                    bangumi_id: Some(Some(311)),
                    ..Default::default()
                },
            )
            .await
            .unwrap();

        // 1. Movie build_scrobble_media_ids must load get_item_external_ids from SQLite!
        let media_ids = core.build_scrobble_media_ids(movie.id).await.unwrap();
        assert_eq!(media_ids.tmdb_id, Some(129));
        assert_eq!(media_ids.imdb_id.as_deref(), Some("tt0245429"));
        assert_eq!(media_ids.bangumi_id, Some(311));
        assert!(media_ids.is_anime);

        // 2. __fira_query__:media:external_ids:<id> returns aligned JSON payload!
        let ext_raw = core
            .get_setting(format!(
                "{}{}",
                crate::QUERY_MEDIA_EXTERNAL_IDS_PREFIX,
                movie.id.0
            ))
            .await
            .unwrap()
            .expect("external_ids json");
        let ext_val: serde_json::Value = serde_json::from_str(&ext_raw).unwrap();
        assert_eq!(ext_val["tmdb_id"], 129);
        assert_eq!(ext_val["imdb_id"], "tt0245429");
        assert_eq!(ext_val["bangumi_id"], 311);
        assert!(ext_val["tvdb_id"].is_null());

        // 3. Bangumi episode_id resolution caches /v0/episodes calls
        let ep_hits = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let ep_hits_route = ep_hits.clone();
        let app = Router::new()
            .route(
                "/v0/episodes",
                get(move || {
                    let h = ep_hits_route.clone();
                    async move {
                        h.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                        Json(serde_json::json!({
                            "total": 2,
                            "data": [
                                { "id": 90001, "type": 0, "ep": 1.0, "sort": 1.0 },
                                { "id": 90002, "type": 0, "ep": 2.0, "sort": 2.0 }
                            ]
                        }))
                    }
                }),
            )
            .route(
                "/sync/history",
                get(|| async {
                    Json(serde_json::json!({
                        "movies": [{
                            "last_watched_at": "2026-01-01T00:00:00Z",
                            "movie": {
                                "title": "Spirited Away",
                                "year": 2001,
                                "ids": { "tmdb": "129", "imdb": "tt0245429" }
                            }
                        }]
                    }))
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let bgm_client = fira_enrich::BangumiClient::with_endpoint(
            format!("http://{addr}"),
            None,
            reqwest::Client::new(),
        )
        .unwrap();
        let ep1 = core
            .resolve_bangumi_episode_id_with_client(&bgm_client, 400602, Some(1), 1)
            .await;
        let ep2 = core
            .resolve_bangumi_episode_id_with_client(&bgm_client, 400602, Some(1), 2)
            .await;
        assert_eq!(ep1, Some(90001));
        assert_eq!(ep2, Some(90002));
        assert_eq!(
            ep_hits.load(std::sync::atomic::Ordering::SeqCst),
            1,
            "Bangumi episode list must be cached per subject_id"
        );

        // 4. Simkl sync writes structured JSON to __fira_cmd_result__:scrobbler:simkl_sync
        let simkl_client = SimklClient::with_endpoint(
            format!("http://{addr}"),
            "cid",
            "tok",
            reqwest::Client::new(),
        )
        .unwrap();
        let summary = core
            .simkl_sync_watched_history_with_client(&simkl_client, 50)
            .await
            .unwrap();
        assert_eq!(summary["ok"], true);
        assert_eq!(summary["pulled"], 1);
        assert_eq!(summary["matched"], 1);
        assert_eq!(summary["updated"], 1);
        let stored_res = core
            .get_setting(CMD_RESULT_SCROBBLER_SIMKL_SYNC.to_string())
            .await
            .unwrap()
            .expect("simkl sync result key");
        let parsed: serde_json::Value = serde_json::from_str(&stored_res).unwrap();
        assert_eq!(parsed["ok"], true);
        assert_eq!(parsed["updated"], 1);

        // 5. Missing Bangumi creds/username on __fira_query__:scrobbler:bangumi_watching hits wired route
        let bgm_err = core
            .get_setting(QUERY_SCROBBLER_BANGUMI_WATCHING.to_string())
            .await
            .unwrap_err();
        assert!(matches!(
            bgm_err.code,
            ErrorCode::Auth | ErrorCode::InvalidArgument
        ));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
