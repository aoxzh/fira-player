// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player Flutter Rust Bridge 入口。

#[cfg(target_os = "windows")]
#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;

#[cfg(target_os = "android")]
pub(crate) mod android_context;
pub mod api;
pub(crate) mod credentials;
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod frb_generated;
#[cfg(not(target_family = "wasm"))]
pub(crate) mod frb_handler;
pub(crate) mod global_hotkeys;
pub(crate) mod logger;

use fira_core::FiraCore;
use fira_types::{FiraError, Result};
use std::sync::{Arc, OnceLock};
use tokio::runtime::Runtime;

/// `FiraCore` 共享 Tokio 运行时工作线程上限（全桌面与移动端统一收敛，避免高核数主机线程爆炸）。
pub(crate) const CORE_TOKIO_WORKER_THREADS: usize = 4;
/// `FiraCore` 共享 Tokio 运行时阻塞线程池上限。
pub(crate) const CORE_TOKIO_MAX_BLOCKING_THREADS: usize = 16;

pub(crate) fn build_core_runtime() -> std::io::Result<Runtime> {
    tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .thread_name("fira-core")
        .worker_threads(CORE_TOKIO_WORKER_THREADS)
        .max_blocking_threads(CORE_TOKIO_MAX_BLOCKING_THREADS)
        .build()
}

pub(crate) struct AppState {
    pub(crate) runtime: Runtime,
    pub(crate) core: FiraCore,
    pub(crate) credentials: Arc<credentials::FileCredentials>,
}

static STATE: OnceLock<Arc<AppState>> = OnceLock::new();

pub(crate) fn state() -> Result<Arc<AppState>> {
    STATE
        .get()
        .cloned()
        .ok_or_else(|| FiraError::invalid("FiraCore is not initialized; call init_core first"))
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn core_runtime_uses_capped_worker_threads_on_all_platforms() {
        let rt = build_core_runtime().expect("build core runtime");
        assert_eq!(rt.metrics().num_workers(), CORE_TOKIO_WORKER_THREADS);
        let value = rt.block_on(async { 21 + 21 });
        assert_eq!(value, 42);
    }
}
