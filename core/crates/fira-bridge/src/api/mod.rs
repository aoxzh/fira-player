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
use crate::global_hotkeys;
use crate::{state, AppState, STATE};
use fira_core::{CredentialStore, FiraCore, CMD_SETTING_DELETE};
use flutter_rust_bridge::frb;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::sync::Arc;

/// Persisted SQLite setting key storing customized desktop global hotkey bindings JSON.
const SETTING_DESKTOP_GLOBAL_HOTKEYS: &str = "desktop.global_hotkeys";
/// Zero-FRB query returning active global hotkey bindings JSON.
const QUERY_HOTKEYS_GET: &str = "__fira_query__:hotkeys:get";
/// Zero-FRB query draining pending fired global hotkey action names JSON.
const QUERY_HOTKEYS_POLL: &str = "__fira_query__:hotkeys:poll";
/// Zero-FRB command validating, hot-reloading, and persisting global hotkey bindings JSON.
const CMD_HOTKEYS_SET: &str = "__fira_cmd__:hotkeys:set";
/// Zero-FRB command resetting global hotkey bindings to platform defaults.
const CMD_HOTKEYS_RESET: &str = "__fira_cmd__:hotkeys:reset";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct HotkeyBindingDto {
    action: String,
    spec: String,
}

fn bindings_to_json(bindings: Vec<(String, String)>) -> std::result::Result<String, String> {
    let dtos: Vec<HotkeyBindingDto> = bindings
        .into_iter()
        .map(|(action, spec)| HotkeyBindingDto { action, spec })
        .collect();
    serde_json::to_string(&dtos).map_err(|e| format!("encode global hotkeys json: {e}"))
}

fn parse_hotkey_dtos(raw: &str) -> std::result::Result<Vec<(String, String)>, String> {
    let dtos: Vec<HotkeyBindingDto> =
        serde_json::from_str(raw.trim()).map_err(|e| format!("invalid hotkeys json: {e}"))?;
    Ok(dtos.into_iter().map(|d| (d.action, d.spec)).collect())
}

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
    if let Some(st) = STATE.get() {
        if let Ok(Some(saved)) = st.runtime.block_on(
            st.core
                .get_setting(SETTING_DESKTOP_GLOBAL_HOTKEYS.to_string()),
        ) {
            match parse_hotkey_dtos(&saved) {
                Ok(parsed) => {
                    if let Err(err) = global_hotkeys::set_bindings(&parsed) {
                        tracing::warn!(
                            target: "fira_bridge::global_hotkeys",
                            error = %err,
                            "ignoring invalid persisted global hotkey bindings"
                        );
                    }
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_bridge::global_hotkeys",
                        error = %err,
                        "ignoring corrupt persisted global hotkey bindings JSON"
                    );
                }
            }
        }
        global_hotkeys::start();
    }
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

/// 读取应用设置（含零 FRB 全局热键查询拦截）。
#[frb]
pub fn get_setting(key: String) -> std::result::Result<Option<String>, String> {
    if key == QUERY_HOTKEYS_GET {
        return bindings_to_json(global_hotkeys::current_bindings()).map(Some);
    }
    if key == QUERY_HOTKEYS_POLL {
        let actions = global_hotkeys::drain_pending_actions();
        return serde_json::to_string(&actions)
            .map(Some)
            .map_err(|e| format!("encode hotkey actions json: {e}"));
    }
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.get_setting(key))
        .map_err(|e| e.to_string())
}

/// 写入应用设置（同时支持内部维护命令与零 FRB 全局热键配置拦截）。
#[frb]
pub fn set_setting(key: String, value: String) -> std::result::Result<(), String> {
    if key == CMD_HOTKEYS_SET {
        let bindings = parse_hotkey_dtos(&value)?;
        global_hotkeys::set_bindings(&bindings)?;
        let normalized = bindings_to_json(global_hotkeys::current_bindings())?;
        if let Ok(st) = state() {
            st.runtime
                .block_on(
                    st.core
                        .set_setting(SETTING_DESKTOP_GLOBAL_HOTKEYS.to_string(), normalized),
                )
                .map_err(|e| e.to_string())?;
        }
        return Ok(());
    }
    if key == CMD_HOTKEYS_RESET {
        global_hotkeys::reset_bindings();
        if let Ok(st) = state() {
            st.runtime
                .block_on(st.core.set_setting(
                    CMD_SETTING_DELETE.to_string(),
                    SETTING_DESKTOP_GLOBAL_HOTKEYS.to_string(),
                ))
                .map_err(|e| e.to_string())?;
        }
        return Ok(());
    }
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

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod hotkeys_wire_tests {
    use super::*;

    #[test]
    fn hotkey_wire_json_roundtrip_and_zero_frb_handlers() {
        let _guard = global_hotkeys::TEST_HOTKEYS_LOCK
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let default_json = get_setting(QUERY_HOTKEYS_GET.to_string()).unwrap().unwrap();
        let parsed: Vec<HotkeyBindingDto> = serde_json::from_str(&default_json).unwrap();
        assert_eq!(parsed.len(), 6);
        assert_eq!(parsed[0].action, "play_pause");

        let custom = r#"[{"action":"play_pause","spec":"Ctrl+Shift+Space"},{"action":"toggle_mute","spec":"Ctrl+Shift+M"}]"#;
        set_setting(CMD_HOTKEYS_SET.to_string(), custom.to_string()).unwrap();
        let updated_json = get_setting(QUERY_HOTKEYS_GET.to_string()).unwrap().unwrap();
        let updated: Vec<HotkeyBindingDto> = serde_json::from_str(&updated_json).unwrap();
        assert_eq!(updated.len(), 2);
        assert_eq!(updated[0].spec, "Ctrl+Shift+Space");

        // Duplicate hotkey rejected without mutating state.
        let dup = r#"[{"action":"play_pause","spec":"Ctrl+Alt+P"},{"action":"toggle_mute","spec":"control+option+p"}]"#;
        assert!(set_setting(CMD_HOTKEYS_SET.to_string(), dup.to_string()).is_err());

        let poll_json = get_setting(QUERY_HOTKEYS_POLL.to_string())
            .unwrap()
            .unwrap();
        assert_eq!(poll_json, "[]");

        set_setting(CMD_HOTKEYS_RESET.to_string(), String::new()).unwrap();
        let reset_json = get_setting(QUERY_HOTKEYS_GET.to_string()).unwrap().unwrap();
        assert_eq!(reset_json, default_json);
    }
}
