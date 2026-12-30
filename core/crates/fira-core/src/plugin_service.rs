// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Plugin, distribution channel, Kazumi, and IPTV lazy-hub service facade on [`FiraCore`].

use crate::{iptv, kazumi, FiraCore};
use fira_plugin_host::DistributionChannel;
use fira_types::Result;

impl FiraCore {
    /// 设置当前运行时分发渠道（若编译期已锁定 `FIRA_DISTRIBUTION_CHANNEL=app_store`，则无法降级为 `OpenSource`）。
    pub fn set_distribution_channel(&self, channel: DistributionChannel) {
        if option_env!("FIRA_DISTRIBUTION_CHANNEL").and_then(DistributionChannel::parse)
            == Some(DistributionChannel::AppStore)
        {
            return;
        }
        if let Ok(mut guard) = self.distribution_channel.write() {
            *guard = channel;
        }
    }

    /// 返回当前生效的分发渠道（编译期锁定 > 内存渠道 > 持久化设置 `app.distribution_channel`）。
    pub async fn effective_distribution_channel(&self) -> DistributionChannel {
        if option_env!("FIRA_DISTRIBUTION_CHANNEL").and_then(DistributionChannel::parse)
            == Some(DistributionChannel::AppStore)
        {
            return DistributionChannel::AppStore;
        }
        if let Ok(guard) = self.distribution_channel.read() {
            if *guard == DistributionChannel::AppStore {
                return DistributionChannel::AppStore;
            }
        }
        if let Ok(Some(raw)) = self
            .library
            .get_setting("app.distribution_channel".to_string())
            .await
        {
            if DistributionChannel::parse(&raw) == Some(DistributionChannel::AppStore) {
                return DistributionChannel::AppStore;
            }
        }
        DistributionChannel::OpenSource
    }

    /// 惰性加载并获取 Kazumi 规则中枢（首次访问时从 `<data_dir>/kazumi_rules` 读取）。
    pub(crate) fn kazumi_hub(&self) -> &kazumi::KazumiHub {
        self.kazumi
            .get_or_init(|| kazumi::KazumiHub::load_from_dir(&self.kazumi_rules_dir()))
    }

    /// 惰性加载并获取 IPTV / EPG 中枢（首次访问时从 `<data_dir>/iptv` 读取）。
    pub(crate) fn iptv_hub(&self) -> &iptv::IptvHub {
        self.iptv
            .get_or_init(|| iptv::IptvHub::load_from_dir(&self.iptv_dir()))
    }

    #[cfg(test)]
    pub(crate) fn is_kazumi_loaded(&self) -> bool {
        self.kazumi.get().is_some()
    }

    #[cfg(test)]
    pub(crate) fn is_iptv_loaded(&self) -> bool {
        self.iptv.get().is_some()
    }

    /// Dispatch a plugin domain RPC query or result read to [`crate::plugins`].
    pub(crate) async fn execute_plugin_query(&self, raw_key: &str) -> Result<Option<String>> {
        self.try_handle_plugin_query(raw_key).await
    }

    /// Dispatch a plugin domain RPC command to [`crate::plugins`].
    pub(crate) async fn execute_plugin_command(&self, key: &str, payload: &str) -> Result<()> {
        self.handle_plugin_cmd(key, payload).await
    }
}
