// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）的领域模型、强类型 ID、错误与事件。
//!
//! 规则：这个 crate 只放纯数据，不能依赖 `tokio`、`rusqlite`、`reqwest` 等任何 IO 库。

pub mod error;
pub mod event;
pub mod ids;
pub mod model;

pub use error::{ErrorCode, FiraError, Result};
pub use event::{CoreEvent, LibraryScope, ScanPhase, SyncState};
pub use ids::*;
pub use model::*;

/// 当前时间（Unix 毫秒）。数据库和同步日志里的时间统一使用这个格式。
pub fn now_ms() -> i64 {
    use std::time::{SystemTime, UNIX_EPOCH};
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}
