// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Network environment, Home/Away failover awareness, and offline download RPC facade on [`FiraCore`].

use crate::network::{
    evaluate_network_away, NetworkEnvironment, NetworkStatus, SETTING_HOME_SSIDS,
    SETTING_MANUAL_AWAY,
};
use crate::rpc_registry::{OfflineCommand, OfflineQuery};
use crate::{offline, FiraCore, SETTING_NETWORK_METERED};
use fira_types::Result;
use std::sync::atomic::Ordering;

impl FiraCore {
    /// 当前是否处于「外出网络」状态（影响多地址故障转移优先级）。
    pub fn is_network_away(&self) -> bool {
        self.network_away.load(Ordering::Relaxed)
    }

    /// 读取 Home / Away 网络故障转移状态。
    pub async fn network_status(&self) -> Result<NetworkStatus> {
        let home_ssids = self
            .library
            .get_setting(SETTING_HOME_SSIDS.to_string())
            .await?
            .unwrap_or_default();
        let manual_away = self
            .library
            .get_setting(SETTING_MANUAL_AWAY.to_string())
            .await?
            .is_some_and(|v| v == "true");
        let env = self
            .network_env
            .read()
            .map(|g| g.clone())
            .unwrap_or_default();
        let is_away = manual_away || evaluate_network_away(&env, Some(&home_ssids));
        self.apply_network_away(is_away);
        Ok(NetworkStatus {
            is_away,
            manual_away,
            current_ssid: env.current_ssid,
            home_ssids,
        })
    }

    /// 更新平台注入的网络环境（蜂窝 / Wi-Fi / 有线 / 计费 / SSID / 电量），刷新故障转移顺序并实时重评估离线下载策略。
    pub async fn set_network_environment(&self, env: NetworkEnvironment) -> Result<NetworkStatus> {
        if let Ok(mut guard) = self.network_env.write() {
            *guard = env;
        }
        let status = self.network_status().await?;
        self.sync_proxy_metered_from_env_and_setting().await;
        self.reconcile_offline_downloads_for_network().await;
        Ok(status)
    }

    pub(crate) async fn sync_proxy_metered_from_env_and_setting(&self) {
        let env_metered = self
            .network_env
            .read()
            .map(|e| e.is_cellular_or_metered())
            .unwrap_or(false);
        let setting_metered = self
            .library
            .get_setting(SETTING_NETWORK_METERED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| {
                let trimmed = v.trim();
                trimmed.eq_ignore_ascii_case("true") || trimmed == "1"
            });
        self.proxy
            .set_disk_cache_metered(env_metered || setting_metered, false);
    }

    /// 更新家庭 Wi-Fi SSID 列表与手动外出模式开关。
    pub async fn set_network_preferences(
        &self,
        home_ssids: String,
        manual_away: bool,
    ) -> Result<NetworkStatus> {
        self.library
            .set_setting(
                SETTING_HOME_SSIDS.to_string(),
                home_ssids.trim().to_string(),
            )
            .await?;
        self.library
            .set_setting(
                SETTING_MANUAL_AWAY.to_string(),
                if manual_away { "true" } else { "false" }.to_string(),
            )
            .await?;
        self.network_status().await
    }

    pub(crate) fn apply_network_away(&self, away: bool) {
        let prev = self.network_away.swap(away, Ordering::Relaxed);
        if prev != away {
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.clear();
            }
            self.direct_cache.clear_all();
        }
    }

    /// Dispatch a typed [`OfflineQuery`] to [`crate::offline`].
    pub(crate) async fn execute_offline_query(
        &self,
        query: OfflineQuery,
    ) -> Result<Option<String>> {
        match query {
            OfflineQuery::Storage => {
                self.try_handle_offline_query(offline::QUERY_OFFLINE_STORAGE)
                    .await
            }
            OfflineQuery::EnqueueForFile { raw_key }
            | OfflineQuery::SetNetworkEnvironment { raw_key } => {
                self.try_handle_offline_query(&raw_key).await
            }
        }
    }

    /// Dispatch a typed [`OfflineCommand`] to [`crate::offline`].
    pub(crate) async fn execute_offline_command(&self, command: OfflineCommand) -> Result<()> {
        match command {
            OfflineCommand::ReconcileNetwork => {
                self.reconcile_offline_downloads_for_network().await;
                Ok(())
            }
        }
    }
}
