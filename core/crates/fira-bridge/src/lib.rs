// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player Flutter Rust Bridge 入口。

#[cfg(target_os = "android")]
pub(crate) mod android_context;
pub mod api;
pub(crate) mod credentials;
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod frb_generated;
pub(crate) mod logger;

use fira_core::FiraCore;
use fira_types::{FiraError, Result};
use std::sync::{Arc, OnceLock};
use tokio::runtime::Runtime;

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
