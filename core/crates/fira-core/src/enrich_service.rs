// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Metadata enrichment progress tracking and RPC service facade on [`FiraCore`].

use crate::{current_unix_ms, FiraCore, SETTING_PROGRESS_ENRICH};
use fira_types::Result;
use tokio::sync::broadcast;

/// 实时元数据刮削进度快照（广播给订阅者并写入 `SETTING_PROGRESS_ENRICH`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct EnrichProgressSnapshot {
    /// 当前是否仍在刮削中。
    pub active: bool,
    /// 本次刮削任务是否已结束。
    pub finished: bool,
    /// 已处理条目数。
    pub done: u32,
    /// 本批计划刮削总条目数。
    pub total: u32,
    /// 当前正在刮削的影片标题。
    pub current_title: String,
    /// 自动匹配并落库的条目数。
    pub matched: u32,
    /// 进入待人工确认队列的条目数。
    pub pending_review: u32,
    /// 未命中或刮削失败的条目数。
    pub failed: u32,
    /// 失败时的错误摘要。
    pub error: Option<String>,
    /// 快照最后更新时间戳（毫秒）。
    pub updated_at_ms: i64,
}

impl FiraCore {
    /// 订阅元数据刮削实时进度事件流。
    pub fn subscribe_enrich_progress(&self) -> broadcast::Receiver<EnrichProgressSnapshot> {
        self.enrich_progress.subscribe()
    }

    /// 获取最近一次元数据刮削进度快照（支持 UI 晚于任务启动时立即同步当前状态）。
    pub fn current_enrich_progress(&self) -> Option<EnrichProgressSnapshot> {
        self.enrich_progress_state
            .read()
            .ok()
            .and_then(|g| g.clone())
    }

    pub(crate) async fn publish_enrich_progress(&self, mut snapshot: EnrichProgressSnapshot) {
        snapshot.updated_at_ms = current_unix_ms();
        if let Ok(mut guard) = self.enrich_progress_state.write() {
            *guard = Some(snapshot.clone());
        }
        let _ = self.enrich_progress.send(snapshot.clone());
        if let Ok(payload) = serde_json::to_string(&snapshot) {
            let _ = self
                .library
                .set_setting(SETTING_PROGRESS_ENRICH.to_string(), payload)
                .await;
        }
    }

    /// Dispatch an enrich domain RPC command (`__fira_cmd__:enrich:*`) to [`crate::enrich`].
    pub(crate) async fn execute_enrich_command(&self, key: &str, payload: &str) -> Result<()> {
        self.handle_enrich_cmd(key, payload).await
    }
}
