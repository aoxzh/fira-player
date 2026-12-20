// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 核心推送给 UI 的事件流。

use crate::error::ErrorCode;
use crate::ids::*;
use serde::{Deserialize, Serialize};

/// 扫描阶段（渐进式扫描）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ScanPhase {
    /// 遍历目录树。
    Walking,
    /// 解析 NFO、文件名与轻量容器探测。
    Probing,
    /// 提取/缓存海报与剧照。
    Artwork,
    /// 写入 `.fira/index` 共享索引。
    WritingSharedIndex,
}

/// 资料库变动范围。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibraryScope {
    /// 影视条目（电影 / 剧集 / 单集）。
    Catalog,
    /// 自定义合集与想看清单。
    Collections,
    /// 观影进度、收藏与评分。
    WatchState,
    /// 媒体源列表。
    Sources,
}

/// 同步状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SyncState {
    /// 空闲（已是最新）。
    Idle,
    /// 正在同步。
    Syncing,
    /// 同步目录不可达或只读。
    Unavailable,
}

/// 核心事件。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum CoreEvent {
    /// 扫描进度更新。
    ScanProgress {
        /// 媒体源 ID。
        source_id: SourceId,
        /// 当前阶段。
        phase: ScanPhase,
        /// 已完成数量。
        done: u64,
        /// 总数量（未知时为 `None`）。
        total: Option<u64>,
    },
    /// 扫描完成。
    ScanFinished {
        /// 媒体源 ID。
        source_id: SourceId,
        /// 新增文件数。
        added: u64,
        /// 更新文件数。
        updated: u64,
        /// 移除文件数。
        removed: u64,
    },
    /// 扫描失败。
    ScanFailed {
        /// 媒体源 ID。
        source_id: SourceId,
        /// 稳定错误码。
        code: ErrorCode,
        /// 开发者详情。
        detail: String,
    },
    /// 影视库内容变化。
    LibraryChanged {
        /// 变动范围。
        scope: LibraryScope,
    },
    /// 同步状态变化。
    SyncStatus {
        /// 同步状态。
        state: SyncState,
    },
    /// 媒体源网络可达性变化。
    SourceReachability {
        /// 媒体源 ID。
        source_id: SourceId,
        /// 是否可达。
        reachable: bool,
    },
}
