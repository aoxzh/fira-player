// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Flutter Rust Bridge 对外 API 与 DTO 装配门面。
//!
//! 所有领域实现拆分至 `api/{playback,library,source,profile,offline,connect,cast,subtitle,bluray,plugin}.rs`，
//! 本模块统一 `pub use` 导出全部 FRB 符号以保持与 `frb_generated.rs` 及 Dart 侧 100% 兼容。

pub mod bluray;
pub mod cast;
pub mod connect;
pub mod library;
pub mod offline;
pub mod playback;
pub mod plugin;
pub mod profile;
pub mod source;
pub mod subtitle;

#[cfg(test)]
mod tests;

pub use bluray::*;
pub use cast::*;
pub use connect::*;
pub use library::*;
pub use offline::*;
pub use playback::*;
pub use plugin::*;
pub use profile::*;
pub use source::*;
pub use subtitle::*;

use crate::credentials::FileCredentials;
use crate::{state, AppState, STATE};
use fira_core::{CredentialStore, FiraCore};
use flutter_rust_bridge::frb;
use std::path::PathBuf;
use std::sync::Arc;

/// 初始化核心（幂等）：打开 SQLite、初始化持久化轮转文件日志器、启动本机 `127.0.0.1` 回环 Range 代理。
#[frb]
pub fn init_core(data_dir: String) -> std::result::Result<u16, String> {
    if let Some(existing) = STATE.get() {
        return Ok(existing.core.proxy().local_addr().port());
    }
    let dir = PathBuf::from(&data_dir);
    let _ = std::fs::create_dir_all(&dir);
    let log_dir = crate::logger::init_file_logger(&dir);
    let creds = Arc::new(FileCredentials::open(&dir));
    let creds_store: Arc<dyn CredentialStore> = creds.clone();

    let runtime = crate::build_core_runtime().map_err(|e| e.to_string())?;

    let core = runtime
        .block_on(FiraCore::open(&dir, Some(creds_store)))
        .map_err(|e| e.to_string())?;
    let port = core.proxy().local_addr().port();

    tracing::info!(
        target: "fira_bridge",
        port,
        log_dir = %log_dir.display(),
        "FiraCore initialized"
    );

    let _ = STATE.set(Arc::new(AppState {
        runtime,
        core,
        credentials: creds,
    }));
    Ok(port)
}


/// 返回持久化核心诊断日志目录路径（`<data_dir>/logs`，含 `fira-core.log`）。
#[frb]
pub fn get_log_dir() -> std::result::Result<String, String> {
    if let Some(dir) = crate::logger::current_log_dir() {
        return Ok(dir.to_string_lossy().to_string());
    }
    Err("FiraCore is not initialized; call init_core first".to_string())
}


/// 写入加密凭据（密码/Token 仅进系统钥匙串，永不回传 Dart）。
#[frb]
pub fn set_credential(credential_ref: String, secret: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .set(&credential_ref, &secret)
        .map_err(|e| e.to_string())
}


/// 删除凭据。
#[frb]
pub fn delete_credential(credential_ref: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.credentials
        .delete(&credential_ref)
        .map_err(|e| e.to_string())
}


/// 读取应用设置。
#[frb]
pub fn get_setting(key: String) -> std::result::Result<Option<String>, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.get_setting(key))
        .map_err(|e| e.to_string())
}


/// 写入应用设置（同时支持内部维护命令路由）。
#[frb]
pub fn set_setting(key: String, value: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_setting(key, value))
        .map_err(|e| e.to_string())
}


/// 通用键值条目 DTO（用于 HTTP 请求头与 `#KODIPROP:` 属性列表）。
#[derive(Debug, Clone)]
pub struct KeyValueDto {
    pub key: String,
    pub value: String,
}

