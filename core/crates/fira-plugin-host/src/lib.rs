//! 插件宿主。
//!
//! - 清单格式的唯一定义：`plugin-sdk/schema/plugin.schema.json`，[`manifest::PluginManifest`] 必须和它一致；
//! - 能力即导出函数：调用插件就是"调用某个导出函数，传一个 JSON 对象，拿回一个 JSON 对象"；
//! - 宿主 API（`host.http`、`host.storage`……）由运行时注入，每次调用都经过 [`permission::Permissions`] 检查。

pub mod catalog;
pub mod js_host;
pub mod kazumi;
pub mod manifest;
mod mygo;
pub mod native;
pub mod permission;
pub mod rule;
pub mod runtime;
pub mod signing;
pub mod wasm;
pub mod xpath;

pub use catalog::{
    builtin_plugin_bundle, filter_catalog_for_channel, filter_manifests_for_channel,
    internet_archive_public_domain_rule_json, is_kind_allowed_in_channel,
    is_manifest_allowed_in_channel, list_builtin_plugin_gallery, BuiltinPluginBundle,
    BuiltinPluginGalleryEntry, DistributionChannel,
};
pub use js_host::{HostBridge, HttpRequest, HttpResponse, HttpTransport, ReqwestTransport};
pub use kazumi::{
    extract_direct_media_url, extract_roads, extract_search_items, kazumi_rule_to_fira_manifest,
    parse_kazumi_rule, parse_kazumi_rule_index, parse_kazumi_rules_bundle, validate_kazumi_rule,
    KazumiEpisode, KazumiResolvedStream, KazumiRoad, KazumiRule, KazumiRuleEngine,
    KazumiRuleIndexEntry, KazumiSearchItem,
};
pub use manifest::{
    AndroidNativeSpec, Capability, Compatibility, NativeSpec, PluginKind, PluginManifest,
    RuntimeKind,
};
pub use permission::{
    is_blocked_metadata_or_unspecified_host, is_loopback_host, Permissions,
};
pub use rule::{
    decode_rule_import_bundle, encode_rule_share_code, RuleRuntime, RuleSpec, RULE_SHARE_PREFIX,
};
pub use runtime::{JsPoolConfig, JsRuntime, PluginError, PluginRuntime};
pub use signing::{
    canonical_manifest_bytes, find_available_updates, is_newer_semver, parse_semver,
    verify_manifest_signature, verify_manifest_trust, verify_manifest_trust_with_keys,
    CatalogPluginEntry, ManifestTrustLevel, PluginUpdateInfo, OFFICIAL_TRUSTED_PUBLIC_KEYS,
};
pub use wasm::{WasmRuntime, DEFAULT_FUEL_LIMIT};
pub use xpath::{
    normalize_space, resolve_relative_url, HtmlDocument, HtmlNode, HtmlNodeKind, XPathValue,
};

/// 当前宿主实现的插件 API 版本。插件清单的 `apiVersion` 主版本号必须相同。
pub const PLUGIN_API_VERSION: (u32, u32) = (1, 4);

pub use native::{register_native_plugin_executor, NativePluginExecutor, NativePluginRequest};
