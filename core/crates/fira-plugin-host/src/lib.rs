//! 插件宿主。
//!
//! - 清单格式的唯一定义：`plugin-sdk/schema/plugin.schema.json`，[`manifest::PluginManifest`] 必须和它一致；
//! - 能力即导出函数：调用插件就是"调用某个导出函数，传一个 JSON 对象，拿回一个 JSON 对象"；
//! - 宿主 API（`host.http`、`host.storage`……）由运行时注入，每次调用都经过 [`permission::Permissions`] 检查。

pub mod js_host;
pub mod manifest;
mod mygo;
pub mod native;
pub mod permission;
pub mod rule;
pub mod runtime;
pub mod signing;
pub mod wasm;

pub use js_host::{HostBridge, HttpRequest, HttpResponse, HttpTransport, ReqwestTransport};
pub use manifest::{
    AndroidNativeSpec, Capability, Compatibility, NativeSpec, PluginKind, PluginManifest,
    RuntimeKind,
};
pub use permission::Permissions;
pub use rule::{
    decode_rule_import_bundle, encode_rule_share_code, RuleRuntime, RuleSpec, RULE_SHARE_PREFIX,
};
pub use runtime::{JsPoolConfig, JsRuntime, PluginError, PluginRuntime};
pub use signing::{
    canonical_manifest_bytes, find_available_updates, is_newer_semver, parse_semver,
    verify_manifest_signature, CatalogPluginEntry, PluginUpdateInfo,
};
pub use wasm::{WasmRuntime, DEFAULT_FUEL_LIMIT};

/// 当前宿主实现的插件 API 版本。插件清单的 `apiVersion` 主版本号必须相同。
pub const PLUGIN_API_VERSION: (u32, u32) = (1, 3);

pub use native::{register_native_plugin_executor, NativePluginExecutor, NativePluginRequest};
