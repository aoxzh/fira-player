// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 插件运行时宿主管理层（Plugin API 1.4：声明式 JSON 规则 / QuickJS / wasmi WASM + 固定官方公钥验签 + 持久化存储/设置 + 字幕/弹幕/元数据提供方接入 + GLSL 着色器包管理）。

use crate::enrich::SearchEnrichCandidate;
use crate::subtitles_danmaku::DanmakuFetchResult;
use crate::{CredentialStore, FiraCore};
use fira_enrich::{
    DanmakuComment, DanmakuMode, DownloadedSubtitle, SubtitleSearchQuery, SubtitleSearchResult,
    MAX_SUBTITLE_DOWNLOAD_BYTES,
};
use fira_plugin_host::manifest::SettingType;
use fira_plugin_host::native::validate_plugin_entry;
use fira_plugin_host::{
    builtin_plugin_bundle, decode_rule_import_bundle, encode_rule_share_code,
    internet_archive_public_domain_rule_json, is_manifest_allowed_in_channel,
    list_builtin_plugin_gallery, verify_manifest_trust, BuiltinPluginGalleryEntry, Capability,
    DistributionChannel, JsRuntime, ManifestTrustLevel, Permissions, PluginKind, PluginManifest,
    PluginRuntime, RuleRuntime, RuleSpec, RuntimeKind, WasmRuntime,
};
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, MediaKind, Result};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::{Component, Path, PathBuf};
use std::sync::{Arc, RwLock};
use std::time::Duration;

/// 单个 GLSL 着色器文件体积硬上限（512 KiB）。
pub const MAX_SHADER_FILE_BYTES: usize = 512 * 1024;

/// 单个着色器包最多包含的 `.glsl` 文件数。
const MAX_SHADER_FILES_PER_PACK: usize = 32;

/// 单个本地化 JSON 文件体积上限（256 KiB）。
const MAX_LOCALE_FILE_BYTES: usize = 256 * 1024;

/// 单个插件最多复制的本地化文件数。
const MAX_LOCALE_FILES: usize = 16;

/// Zero-FRB 查询前缀：列出内置第一方插件画廊（按渠道过滤）。
pub const QUERY_PLUGIN_GALLERY_PREFIX: &str = "__fira_query__:plugin:gallery:";

/// Zero-FRB 查询前缀：读取插件设置项、权限与信任级别。
pub const QUERY_PLUGIN_SETTINGS_GET_PREFIX: &str = "__fira_query__:plugin:settings:get:";

/// Zero-FRB 查询前缀：列出已安装的 GLSL 着色器包。
pub const QUERY_PLUGIN_SHADER_PACKS_PREFIX: &str = "__fira_query__:plugin:shader_packs:";

/// Zero-FRB 查询键：读取受钥匙串保护的 NSFW 在线源凭据字典（仅在启用时供本机会话加载）。
pub const QUERY_PLUGIN_NSFW_SECRETS_GET: &str = "__fira_query__:plugin:nsfw_secrets:get";

/// Zero-FRB 变更命令：更新插件设置（密码类字段自动路由系统加密钥匙串）。
pub const CMD_PLUGIN_SETTINGS_SET_PREFIX: &str = "__fira_cmd__:plugin:settings:set:";

/// Zero-FRB 变更命令：授予或撤销桌面外部进程权限。
pub const CMD_PLUGIN_PROCESS_GRANT_PREFIX: &str = "__fira_cmd__:plugin:process_grant:";

/// Zero-FRB 变更命令：安装用户导入的 GLSL 着色器包。
pub const CMD_PLUGIN_SHADER_INSTALL_PREFIX: &str = "__fira_cmd__:plugin:shader_install:";

/// Zero-FRB 变更命令：从第一方画廊按渠道合规安装指定内置插件。
pub const CMD_PLUGIN_INSTALL_BUILTIN_PREFIX: &str = "__fira_cmd__:plugin:install_builtin:";

/// Zero-FRB 变更命令：将 NSFW 在线源凭据写入或清空系统加密钥匙串。
pub const CMD_PLUGIN_NSFW_SECRETS_SET: &str = "__fira_cmd__:plugin:nsfw_secrets:set";

/// Zero-FRB 命令结果读取前缀（读取即弹出）。
pub const CMD_RESULT_PLUGIN_PREFIX: &str = "__fira_cmd_result__:plugin:";

/// 系统钥匙串键：NSFW 在线源凭据安全存储。
const CRED_NSFW_ONLINE_SOURCE_SECRETS: &str = "nsfw.online_source_secrets";

/// 已安装插件摘要（暴露给 UI / FFI）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledPluginInfo {
    /// 反向域名插件 ID（如 `com.example.video-rule`）。
    pub id: String,
    /// 显示名称。
    pub name: String,
    /// 版本号。
    pub version: String,
    /// 作者。
    pub author: String,
    /// 主页 / 说明链接。
    pub homepage: Option<String>,
    /// 插件类别（如 `source`、`metadata`、`video`）。
    pub kinds: Vec<String>,
    /// 运行时类型：`rule` | `js` | `wasm` | `none`。
    pub runtime: String,
    /// 当前是否已启用。
    pub enabled: bool,
    /// 插件支持的能力名列表（如 `search`、`browse`、`stream`、`subtitle`、`danmaku`、`metadata`）。
    pub capabilities: Vec<String>,
    /// 声明的网络域名白名单。
    pub domains: Vec<String>,
    /// 是否通过内置固定受信任官方 Ed25519 公钥验签（自签名永不为 `true`）。
    pub verified: bool,
    /// 安装时间戳（Unix 毫秒）。
    pub installed_at: i64,
    /// 若加载失败，记录错误信息（不影响其余插件和 App 启动）。
    pub load_error: Option<String>,
}

/// 插件设置字段与权限详情视图（用于 UI 动态设置与权限抽屉）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginSettingFieldView {
    /// 设置项键名。
    pub key: String,
    /// 设置项类型（`string` | `password` | `boolean` | `select`）。
    #[serde(rename = "type")]
    pub kind: String,
    /// 展示标签。
    pub label: String,
    /// 帮助提示（可选）。
    pub help: Option<String>,
    /// 默认值（密码项恒为 `None`）。
    pub default: Option<Value>,
    /// 下拉可选项（`select` 类型）。
    pub options: Vec<String>,
    /// 非密码项返回当前生效值；密码项始终返回 `None`，仅用 `has_secret` 指示是否已配置。
    pub value: Option<Value>,
    /// 密码项是否已在系统钥匙串中保存密文。
    pub has_secret: bool,
}

/// 插件设置与权限完整快照（供 `__fira_query__:plugin:settings:get:` 返回）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginSettingsSnapshot {
    /// 反向域名插件 ID。
    pub plugin_id: String,
    /// 插件名称。
    pub name: String,
    /// 插件版本号。
    pub version: String,
    /// 运行时类型。
    pub runtime: String,
    /// 签名信任等级（`official` | `self_signed` | `unsigned`）。
    pub trust_level: String,
    /// 是否通过内置固定官方公钥校验。
    pub verified: bool,
    /// 声明的网络域名白名单。
    pub domains: Vec<String>,
    /// 清单声明的桌面外部进程列表。
    pub declared_processes: Vec<String>,
    /// 用户显式授予的桌面外部进程列表。
    pub granted_processes: Vec<String>,
    /// 是否允许访问本机回环地址。
    pub allow_loopback: bool,
    /// 全部设置项视图列表。
    pub settings: Vec<PluginSettingFieldView>,
}

/// 单个 GLSL 着色器文件元数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledShaderFile {
    /// 文件名（`.glsl`）。
    pub name: String,
    /// 本机绝对路径（供 `libmpv` `glsl-shaders` 加载）。
    pub path: String,
    /// 从 `//!DESC` 解析出的说明（可选）。
    pub desc: Option<String>,
    /// 从 `//!HOOK` 解析出的管线挂钩点列表。
    pub hooks: Vec<String>,
    /// 文件字节大小。
    pub size_bytes: u64,
}

/// 已安装的 GLSL 着色器包摘要。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledShaderPack {
    /// 插件 ID。
    pub plugin_id: String,
    /// 着色器包显示名称。
    pub name: String,
    /// 版本号。
    pub version: String,
    /// 当前是否启用。
    pub enabled: bool,
    /// 包内 `.glsl` 着色器文件列表。
    pub files: Vec<InstalledShaderFile>,
}

/// 画廊条目附加本机安装状态（供 UI 一键安装/已安装状态展示）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GalleryPluginView {
    /// 第一方画廊条目描述。
    #[serde(flatten)]
    pub entry: BuiltinPluginGalleryEntry,
    /// 本机是否已安装该插件。
    pub installed: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PluginMeta {
    enabled: bool,
    installed_at: i64,
    #[serde(default)]
    process_grants: Vec<String>,
    #[serde(default)]
    allow_loopback: bool,
    #[serde(default)]
    capabilities: Vec<String>,
}

struct LoadedPlugin {
    info: InstalledPluginInfo,
    trust_level: ManifestTrustLevel,
    manifest: PluginManifest,
    dir: PathBuf,
    raw_manifest_json: String,
    meta: PluginMeta,
    runtime: Option<Arc<dyn PluginRuntime>>,
}

#[derive(Default)]
pub(crate) struct PluginHub {
    plugins: RwLock<BTreeMap<String, LoadedPlugin>>,
}

impl PluginHub {
    pub(crate) fn load_from_dir_with_context(
        plugins_dir: &Path,
        credentials: Option<&Arc<dyn CredentialStore>>,
        locale: &str,
    ) -> Self {
        let hub = Self::default();
        if let Ok(entries) = std::fs::read_dir(plugins_dir) {
            for entry in entries.flatten() {
                let dir = entry.path();
                if !dir.is_dir() || !dir.join("plugin.json").exists() {
                    continue;
                }
                match load_installed_plugin(&dir, credentials, locale) {
                    Ok(loaded) => {
                        if let Ok(mut map) = hub.plugins.write() {
                            map.insert(loaded.info.id.clone(), loaded);
                        }
                    }
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core::plugins",
                            dir = %dir.display(),
                            error = %err,
                            "skipping unreadable plugin directory"
                        );
                    }
                }
            }
        }
        hub
    }
}

fn sanitize_plugin_dir_name(id: &str) -> String {
    let mut out = String::with_capacity(id.len());
    for ch in id.chars() {
        if ch.is_ascii_alphanumeric() || matches!(ch, '.' | '-' | '_') {
            out.push(ch);
        } else {
            out.push('_');
        }
    }
    if out.is_empty() || out == "." || out == ".." {
        "plugin".to_string()
    } else {
        out
    }
}

fn sanitize_shader_filename(raw: &str) -> Result<String> {
    let base = Path::new(raw.trim())
        .file_name()
        .and_then(|s| s.to_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("shader file name cannot be empty"))?;
    let mut clean = String::with_capacity(base.len());
    for ch in base.chars() {
        if ch.is_ascii_alphanumeric() || matches!(ch, '.' | '-' | '_') {
            clean.push(ch);
        } else {
            clean.push('_');
        }
    }
    if !clean.to_ascii_lowercase().ends_with(".glsl") {
        return Err(FiraError::invalid(format!(
            "shader file must have .glsl extension: {raw}"
        )));
    }
    if clean.starts_with('.') || clean.contains("..") {
        return Err(FiraError::invalid(format!(
            "invalid shader filename: {raw}"
        )));
    }
    Ok(clean)
}

fn plugin_secret_cred_key(plugin_id: &str, setting_key: &str) -> String {
    format!("plugin.{plugin_id}.{setting_key}")
}

fn capability_name(cap: Capability) -> &'static str {
    match cap {
        Capability::Search => "search",
        Capability::Browse => "browse",
        Capability::Stream => "stream",
        Capability::Lyrics => "lyrics",
        Capability::Artwork => "artwork",
        Capability::Playlist => "playlist",
        Capability::Album => "album",
        Capability::Artist => "artist",
        Capability::Scrobble => "scrobble",
        Capability::ImportPlaylist => "importPlaylist",
        Capability::Video => "video",
        Capability::Subtitle => "subtitle",
        Capability::Danmaku => "danmaku",
        Capability::Metadata => "metadata",
    }
}

fn parse_capability(raw: &str) -> Result<Capability> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "search" => Ok(Capability::Search),
        "browse" => Ok(Capability::Browse),
        "stream" => Ok(Capability::Stream),
        "lyrics" => Ok(Capability::Lyrics),
        "artwork" => Ok(Capability::Artwork),
        "playlist" => Ok(Capability::Playlist),
        "album" => Ok(Capability::Album),
        "artist" => Ok(Capability::Artist),
        "scrobble" => Ok(Capability::Scrobble),
        "importplaylist" | "import_playlist" => Ok(Capability::ImportPlaylist),
        "video" => Ok(Capability::Video),
        "subtitle" => Ok(Capability::Subtitle),
        "danmaku" => Ok(Capability::Danmaku),
        "metadata" => Ok(Capability::Metadata),
        other => Err(FiraError::invalid(format!(
            "unknown plugin capability: {other}"
        ))),
    }
}

fn read_json_map<T: for<'de> Deserialize<'de>>(path: &Path) -> BTreeMap<String, T> {
    std::fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<BTreeMap<String, T>>(&raw).ok())
        .unwrap_or_default()
}

fn write_json_atomic<T: Serialize>(path: &Path, value: &T) -> Result<()> {
    let bytes = serde_json::to_vec_pretty(value)
        .map_err(|e| FiraError::internal(format!("serialize json: {e}")))?;
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, bytes)?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

fn load_plugin_translations(
    dir: &Path,
    manifest: &PluginManifest,
    locale: &str,
) -> BTreeMap<String, String> {
    let Some(rel_locales) = manifest
        .locales
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    else {
        return BTreeMap::new();
    };
    let mut candidates = Vec::new();
    let norm = locale.trim().replace('_', "-");
    if !norm.is_empty() {
        candidates.push(format!("{rel_locales}/{norm}.json"));
        if let Some((lang, _)) = norm.split_once('-') {
            candidates.push(format!("{rel_locales}/{lang}.json"));
        }
    }
    candidates.push(format!("{rel_locales}/en.json"));
    for rel in candidates {
        if let Ok(canonical) = validate_plugin_entry(dir, &rel) {
            if let Ok(meta) = std::fs::metadata(&canonical) {
                if meta.len() <= MAX_LOCALE_FILE_BYTES as u64 {
                    let map: BTreeMap<String, String> = read_json_map(&canonical);
                    if !map.is_empty() {
                        return map;
                    }
                }
            }
        }
    }
    BTreeMap::new()
}

fn build_runtime(
    manifest: &PluginManifest,
    dir: &Path,
    meta: &PluginMeta,
    credentials: Option<&Arc<dyn CredentialStore>>,
    locale: &str,
) -> Result<Option<Arc<dyn PluginRuntime>>> {
    let perms = Permissions::new(&manifest.permissions, &meta.process_grants)
        .with_local_loopback(meta.allow_loopback);
    let runtime: Option<Arc<dyn PluginRuntime>> = match manifest.runtime {
        RuntimeKind::None => None,
        RuntimeKind::Rule => {
            let rule_value = if let Some(inline) = &manifest.rule {
                inline.clone()
            } else if let Some(entry) = &manifest.entry {
                let safe_path = validate_plugin_entry(dir, entry)?;
                let raw = std::fs::read_to_string(safe_path)?;
                serde_json::from_str(&raw)
                    .map_err(|e| FiraError::invalid(format!("invalid rule entry JSON: {e}")))?
            } else {
                return Err(FiraError::invalid(
                    "rule plugin must include inline rule or entry file",
                ));
            };
            let spec: RuleSpec = serde_json::from_value(rule_value)
                .map_err(|e| FiraError::invalid(format!("invalid RuleSpec: {e}")))?;
            let rt = RuleRuntime::load(manifest.clone(), perms, spec)?;
            Some(Arc::new(rt))
        }
        RuntimeKind::Js => {
            let entry = manifest
                .entry
                .as_deref()
                .ok_or_else(|| FiraError::invalid("JS plugin missing entry file"))?;
            let safe_path = validate_plugin_entry(dir, entry)?;
            let source = std::fs::read_to_string(safe_path)?;
            let rt = JsRuntime::load(manifest.clone(), perms, &source)?;
            Some(Arc::new(rt))
        }
        RuntimeKind::Wasm => {
            let entry = manifest
                .entry
                .as_deref()
                .ok_or_else(|| FiraError::invalid("WASM plugin missing entry file"))?;
            let safe_path = validate_plugin_entry(dir, entry)?;
            let bytes = std::fs::read(safe_path)?;
            let rt = WasmRuntime::load(manifest.clone(), perms, &bytes)?;
            Some(Arc::new(rt))
        }
    };

    if let Some(ref rt) = runtime {
        // Restore persistent KV storage (`storage.json`).
        let persisted_storage: BTreeMap<String, String> = read_json_map(&dir.join("storage.json"));
        if !persisted_storage.is_empty() {
            let _ = rt.restore_storage(persisted_storage);
        }

        // Restore persistent non-secret settings (`settings.json`) + OS keychain password secrets.
        let mut merged_settings: BTreeMap<String, Value> =
            read_json_map(&dir.join("settings.json"));
        if let Some(store) = credentials {
            for spec in &manifest.settings {
                if spec.kind == SettingType::Password {
                    let cred_key = plugin_secret_cred_key(&manifest.id, &spec.key);
                    if let Some(secret) = store.get(&cred_key) {
                        merged_settings.insert(spec.key.clone(), Value::String(secret));
                    }
                }
            }
        }
        if !merged_settings.is_empty() {
            let _ = rt.restore_settings(merged_settings);
        }

        // Apply active UI locale and plugin translations.
        let _ = rt.set_locale(locale);
        let translations = load_plugin_translations(dir, manifest, locale);
        if !translations.is_empty() {
            let _ = rt.set_translations(translations);
        }
    }

    Ok(runtime)
}

fn infer_fallback_capabilities(manifest: &PluginManifest) -> Vec<String> {
    if manifest.runtime == RuntimeKind::Rule {
        if let Some(raw) = &manifest.rule {
            if let Ok(spec) = RuleSpec::parse(raw) {
                return spec
                    .capabilities()
                    .into_iter()
                    .map(|c| capability_name(c).to_string())
                    .collect();
            }
        }
    }
    let mut out = Vec::new();
    for kind in &manifest.kinds {
        let cap = match kind {
            PluginKind::Subtitle => Some("subtitle"),
            PluginKind::Danmaku => Some("danmaku"),
            PluginKind::Metadata => Some("metadata"),
            PluginKind::Scrobbler => Some("scrobble"),
            PluginKind::Lyrics => Some("lyrics"),
            PluginKind::Video => Some("video"),
            _ => None,
        };
        if let Some(c) = cap {
            if !out.iter().any(|existing| existing == c) {
                out.push(c.to_string());
            }
        }
    }
    out
}

fn check_manifest_trust(raw_manifest_json: &str, manifest: &PluginManifest) -> ManifestTrustLevel {
    verify_manifest_trust(
        raw_manifest_json,
        manifest.signature.as_deref(),
        manifest.public_key.as_deref(),
    )
}

fn load_installed_plugin(
    dir: &Path,
    credentials: Option<&Arc<dyn CredentialStore>>,
    locale: &str,
) -> Result<LoadedPlugin> {
    let raw_manifest_json = std::fs::read_to_string(dir.join("plugin.json"))?;
    let manifest = PluginManifest::parse(&raw_manifest_json)?;
    let mut meta: PluginMeta = std::fs::read_to_string(dir.join("meta.json"))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(PluginMeta {
            enabled: true,
            installed_at: now_ms(),
            process_grants: Vec::new(),
            allow_loopback: false,
            capabilities: Vec::new(),
        });

    let trust_level = check_manifest_trust(&raw_manifest_json, &manifest);
    let verified = trust_level.is_officially_verified();
    let (runtime, capabilities, load_error) = if meta.enabled {
        match build_runtime(&manifest, dir, &meta, credentials, locale) {
            Ok(Some(rt)) => {
                let caps: Vec<String> = rt
                    .capabilities()
                    .iter()
                    .map(|c| capability_name(*c).to_string())
                    .collect();
                if meta.capabilities != caps {
                    meta.capabilities.clone_from(&caps);
                    let _ = write_json_atomic(&dir.join("meta.json"), &meta);
                }
                (Some(rt), caps, None)
            }
            Ok(None) => (None, meta.capabilities.clone(), None),
            Err(err) => (None, meta.capabilities.clone(), Some(err.to_string())),
        }
    } else {
        // Preserve known capabilities while disabled so UI & inspect views remain informative.
        let preserved = if !meta.capabilities.is_empty() {
            meta.capabilities.clone()
        } else {
            infer_fallback_capabilities(&manifest)
        };
        (None, preserved, None)
    };

    let info = InstalledPluginInfo {
        id: manifest.id.clone(),
        name: manifest.name.clone(),
        version: manifest.version.clone(),
        author: manifest.author.clone().unwrap_or_default(),
        homepage: manifest.homepage.clone(),
        kinds: manifest
            .kinds
            .iter()
            .map(|k| k.as_str().to_string())
            .collect(),
        runtime: manifest.runtime.as_str().to_string(),
        enabled: meta.enabled && load_error.is_none(),
        capabilities,
        domains: manifest.permissions.network.clone(),
        verified,
        installed_at: meta.installed_at,
        load_error,
    };

    Ok(LoadedPlugin {
        info,
        trust_level,
        manifest,
        dir: dir.to_path_buf(),
        raw_manifest_json,
        meta,
        runtime,
    })
}

fn copy_entry_if_present(src_dir: &Path, dst_dir: &Path, entry: Option<&str>) -> Result<()> {
    let Some(rel) = entry.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(());
    };
    let canonical_src = validate_plugin_entry(src_dir, rel)?;
    let dst = dst_dir.join(rel);
    if let Some(parent) = dst.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::copy(canonical_src, dst)?;
    Ok(())
}

fn copy_locales_if_present(src_dir: &Path, dst_dir: &Path, locales: Option<&str>) -> Result<()> {
    let Some(rel) = locales.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(());
    };
    let rel_path = Path::new(rel);
    if rel.contains('\\')
        || rel_path
            .components()
            .any(|part| !matches!(part, Component::Normal(_)))
    {
        return Err(FiraError::invalid(
            "plugin locales path must be a relative directory inside the plugin folder",
        ));
    }
    let src_locales = src_dir.join(rel_path);
    if !src_locales.exists() {
        return Ok(());
    }
    if std::fs::symlink_metadata(&src_locales)?
        .file_type()
        .is_symlink()
        || !src_locales.is_dir()
    {
        return Err(FiraError::invalid(
            "plugin locales path cannot be a symbolic link or file",
        ));
    }
    let dst_locales = dst_dir.join(rel_path);
    std::fs::create_dir_all(&dst_locales)?;
    let mut copied = 0usize;
    for entry in std::fs::read_dir(&src_locales)?.flatten() {
        if copied >= MAX_LOCALE_FILES {
            break;
        }
        let path = entry.path();
        let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if !fname.to_ascii_lowercase().ends_with(".json") {
            continue;
        }
        let rel_file = format!("{rel}/{fname}");
        let canonical = validate_plugin_entry(src_dir, &rel_file)?;
        if std::fs::metadata(&canonical)?.len() > MAX_LOCALE_FILE_BYTES as u64 {
            return Err(FiraError::invalid(format!(
                "locale file exceeds 256 KiB limit: {fname}"
            )));
        }
        std::fs::copy(canonical, dst_locales.join(fname))?;
        copied += 1;
    }
    Ok(())
}

fn copy_shader_assets_if_present(
    src_dir: &Path,
    dst_dir: &Path,
    manifest: &PluginManifest,
) -> Result<()> {
    let mut rel_files: Vec<String> = manifest.shaders.clone();
    // If a `shader` plugin didn't enumerate `shaders`, discover top-level `*.glsl` files safely.
    if rel_files.is_empty() && manifest.kinds.contains(&PluginKind::Shader) {
        if let Ok(entries) = std::fs::read_dir(src_dir) {
            for entry in entries.flatten() {
                if let Some(name) = entry.file_name().to_str() {
                    if name.to_ascii_lowercase().ends_with(".glsl") {
                        rel_files.push(name.to_string());
                    }
                }
            }
        }
        rel_files.sort();
    }
    if rel_files.len() > MAX_SHADER_FILES_PER_PACK {
        return Err(FiraError::invalid(format!(
            "shader pack exceeds maximum of {MAX_SHADER_FILES_PER_PACK} files"
        )));
    }
    for rel in rel_files {
        let trimmed = rel.trim();
        if !trimmed.to_ascii_lowercase().ends_with(".glsl") {
            return Err(FiraError::invalid(format!(
                "shader asset must use .glsl extension: {trimmed}"
            )));
        }
        let canonical = validate_plugin_entry(src_dir, trimmed)?;
        let len = std::fs::metadata(&canonical)?.len();
        if len > MAX_SHADER_FILE_BYTES as u64 {
            return Err(FiraError::invalid(format!(
                "shader file {trimmed} exceeds 512 KiB limit"
            )));
        }
        let content = std::fs::read_to_string(&canonical).map_err(|_| {
            FiraError::invalid(format!("shader file {trimmed} must be valid UTF-8 text"))
        })?;
        let dst = dst_dir.join(trimmed);
        if let Some(parent) = dst.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::write(dst, content)?;
    }
    Ok(())
}

/// 解析 `.glsl` 文件头部的 `//!DESC` 与 `//!HOOK` 注释元数据。
pub fn parse_glsl_metadata(content: &str) -> (Option<String>, Vec<String>) {
    let mut desc = None;
    let mut hooks = Vec::new();
    for line in content.lines().take(64) {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("//!DESC") {
            let val = rest.trim();
            if !val.is_empty() && desc.is_none() {
                desc = Some(val.to_string());
            }
        } else if let Some(rest) = trimmed.strip_prefix("//!HOOK") {
            let val = rest.trim();
            if !val.is_empty() && !hooks.iter().any(|h| h == val) {
                hooks.push(val.to_string());
            }
        }
    }
    (desc, hooks)
}

fn collect_shader_files_in_dir(dir: &Path, manifest: &PluginManifest) -> Vec<InstalledShaderFile> {
    let mut rels = manifest.shaders.clone();
    if rels.is_empty() {
        if let Ok(entries) = std::fs::read_dir(dir) {
            for entry in entries.flatten() {
                if let Some(name) = entry.file_name().to_str() {
                    if name.to_ascii_lowercase().ends_with(".glsl") {
                        rels.push(name.to_string());
                    }
                }
            }
        }
        rels.sort();
    }
    let mut out = Vec::new();
    for rel in rels {
        let Ok(canonical) = validate_plugin_entry(dir, &rel) else {
            continue;
        };
        let Ok(meta) = std::fs::metadata(&canonical) else {
            continue;
        };
        if meta.len() > MAX_SHADER_FILE_BYTES as u64 {
            continue;
        }
        let content = std::fs::read_to_string(&canonical).unwrap_or_default();
        let (desc, hooks) = parse_glsl_metadata(&content);
        let name = canonical
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(&rel)
            .to_string();
        out.push(InstalledShaderFile {
            name,
            path: canonical.to_string_lossy().to_string(),
            desc,
            hooks,
            size_bytes: meta.len(),
        });
    }
    out
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PluginSettingsSetCmd {
    #[serde(default)]
    req_id: Option<String>,
    plugin_id: String,
    #[serde(default)]
    values: BTreeMap<String, Value>,
    #[serde(default)]
    clear_keys: Vec<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PluginProcessGrantCmd {
    #[serde(default)]
    req_id: Option<String>,
    plugin_id: String,
    program: String,
    granted: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ShaderFileInput {
    name: String,
    content: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ShaderInstallCmd {
    #[serde(default)]
    req_id: Option<String>,
    #[serde(default)]
    id: Option<String>,
    name: String,
    files: Vec<ShaderFileInput>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct InstallBuiltinCmd {
    #[serde(default)]
    req_id: Option<String>,
    plugin_id: String,
    #[serde(default)]
    channel: Option<String>,
}

impl FiraCore {
    /// 插件安装根目录（`<data_dir>/plugins`）。
    pub fn plugins_dir(&self) -> PathBuf {
        self.data_dir.join("plugins")
    }

    async fn active_plugin_locale(&self) -> String {
        for key in ["app.locale", "ui.language", "locale"] {
            if let Ok(Some(val)) = self.library.get_setting(key.to_string()).await {
                let trimmed = val.trim();
                if !trimmed.is_empty() && trimmed != "system" {
                    return trimmed.to_string();
                }
            }
        }
        "en".to_string()
    }

    /// 列出全部已安装插件（按名称排序）。
    pub fn plugin_list(&self) -> Vec<InstalledPluginInfo> {
        let mut list: Vec<InstalledPluginInfo> = self
            .plugins
            .plugins
            .read()
            .map(|m| m.values().map(|p| p.info.clone()).collect())
            .unwrap_or_default();
        list.sort_by_key(|p| p.name.to_lowercase());
        list
    }

    /// 按分发渠道（开源直装 / 应用商店合规渠道）过滤列出可见的已安装插件（PRD 4.8）。
    ///
    /// 在 [`DistributionChannel::AppStore`] 模式下自动隐藏 `nsfw: true`、`source`/`rule` 类插件及
    /// `runtime == "rule"` 条目，保留 `metadata`/`subtitle`/`danmaku`/`scrobbler`/`theme`/`shader`。
    pub fn list_plugins_for_channel(
        &self,
        channel: DistributionChannel,
    ) -> Vec<InstalledPluginInfo> {
        let mut list: Vec<InstalledPluginInfo> = self
            .plugins
            .plugins
            .read()
            .map(|m| {
                m.values()
                    .filter(|loaded| is_manifest_allowed_in_channel(&loaded.manifest, channel))
                    .map(|p| p.info.clone())
                    .collect()
            })
            .unwrap_or_default();
        list.sort_by_key(|p| p.name.to_lowercase());
        list
    }

    /// 列出指定渠道下可见的全部插件（包含默认关闭的官方 NSFW 元数据插件，应用商店渠道始终排除）。
    pub async fn list_plugins_for_channel_with_official(
        &self,
        channel: DistributionChannel,
    ) -> Vec<InstalledPluginInfo> {
        let mut list = self.list_plugins_for_channel(channel);
        let official_manifest = crate::nsfw_plugin::official_nsfw_plugin_manifest();
        if is_manifest_allowed_in_channel(&official_manifest, channel)
            && !list.iter().any(|p| p.id == official_manifest.id)
        {
            let enabled = self.is_official_nsfw_enabled().await;
            list.push(crate::nsfw_plugin::official_nsfw_plugin_info(enabled));
            list.sort_by_key(|p| p.name.to_lowercase());
        }
        list
    }

    /// 列出第一方内置插件画廊（按渠道过滤，并标记哪些已安装）。
    pub fn plugin_gallery_for_channel(
        &self,
        channel: DistributionChannel,
    ) -> Vec<GalleryPluginView> {
        let installed_ids: std::collections::HashSet<String> = self
            .plugins
            .plugins
            .read()
            .map(|m| m.keys().cloned().collect())
            .unwrap_or_default();
        list_builtin_plugin_gallery(channel)
            .into_iter()
            .map(|entry| {
                let installed = installed_ids.contains(&entry.id);
                GalleryPluginView { entry, installed }
            })
            .collect()
    }

    /// 从第一方插件画廊按渠道合规要求安装内置插件（默认未预装，仅用户主动触发）。
    pub fn plugin_install_builtin(
        &self,
        plugin_id: &str,
        channel: DistributionChannel,
    ) -> Result<InstalledPluginInfo> {
        let bundle = builtin_plugin_bundle(plugin_id)
            .ok_or_else(|| FiraError::not_found(format!("unknown gallery plugin: {plugin_id}")))?;
        let manifest = PluginManifest::parse(&bundle.manifest_json)?;
        if !is_manifest_allowed_in_channel(&manifest, channel)
            || (channel == DistributionChannel::AppStore
                && !manifest.permissions.process.is_empty())
        {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                format!("plugin {plugin_id} is not permitted in {channel} distribution channel"),
            ));
        }

        let target_dir = self
            .plugins_dir()
            .join(sanitize_plugin_dir_name(&manifest.id));
        if target_dir.exists() {
            std::fs::remove_dir_all(&target_dir)?;
        }
        std::fs::create_dir_all(&target_dir)?;
        std::fs::write(target_dir.join("plugin.json"), &bundle.manifest_json)?;
        if let (Some(fname), Some(source)) = (&bundle.entry_filename, &bundle.entry_source) {
            let safe_rel = Path::new(fname);
            if safe_rel
                .components()
                .any(|c| !matches!(c, Component::Normal(_)))
            {
                let _ = std::fs::remove_dir_all(&target_dir);
                return Err(FiraError::invalid("invalid builtin entry path"));
            }
            std::fs::write(target_dir.join(safe_rel), source)?;
        }
        let meta = PluginMeta {
            enabled: true,
            installed_at: now_ms(),
            process_grants: Vec::new(),
            allow_loopback: false,
            capabilities: Vec::new(),
        };
        write_json_atomic(&target_dir.join("meta.json"), &meta)?;

        let loaded = load_installed_plugin(&target_dir, self.credentials.as_ref(), "en")?;
        if let Some(err) = &loaded.info.load_error {
            let _ = std::fs::remove_dir_all(&target_dir);
            return Err(FiraError::invalid(format!("plugin load failed: {err}")));
        }
        let info = loaded.info.clone();
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(info.id.clone(), loaded);
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(info)
    }

    /// 返回内置 100% 合规的公有领域示例规则 JSON（Internet Archive 公版经典电影，PRD 4.8）。
    pub fn builtin_public_domain_rule_json(&self) -> &'static str {
        internet_archive_public_domain_rule_json()
    }

    /// 从本地目录安装插件（需包含 `plugin.json` 及声明的入口文件，严格校验符号链接与目录逃逸）。
    pub fn plugin_install_dir(&self, source_dir: &Path) -> Result<InstalledPluginInfo> {
        let manifest_path = validate_plugin_entry(source_dir, "plugin.json")?;
        let raw_manifest = std::fs::read_to_string(&manifest_path)
            .map_err(|_| FiraError::not_found("plugin.json not found in selected folder"))?;
        let manifest = PluginManifest::parse(&raw_manifest)?;

        let target_dir = self
            .plugins_dir()
            .join(sanitize_plugin_dir_name(&manifest.id));
        if target_dir.exists() {
            std::fs::remove_dir_all(&target_dir)?;
        }
        std::fs::create_dir_all(&target_dir)?;
        std::fs::write(target_dir.join("plugin.json"), &raw_manifest)?;

        let copy_res = (|| -> Result<()> {
            copy_entry_if_present(source_dir, &target_dir, manifest.entry.as_deref())?;
            copy_locales_if_present(source_dir, &target_dir, manifest.locales.as_deref())?;
            copy_shader_assets_if_present(source_dir, &target_dir, &manifest)?;
            Ok(())
        })();
        if let Err(err) = copy_res {
            let _ = std::fs::remove_dir_all(&target_dir);
            return Err(err);
        }

        let meta = PluginMeta {
            enabled: true,
            installed_at: now_ms(),
            process_grants: Vec::new(),
            allow_loopback: false,
            capabilities: Vec::new(),
        };
        write_json_atomic(&target_dir.join("meta.json"), &meta)?;

        let loaded = load_installed_plugin(&target_dir, self.credentials.as_ref(), "en")?;
        if let Some(err) = &loaded.info.load_error {
            let _ = std::fs::remove_dir_all(&target_dir);
            return Err(FiraError::invalid(format!("plugin load failed: {err}")));
        }
        let info = loaded.info.clone();
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(info.id.clone(), loaded);
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(info)
    }

    /// 导入声明式 JSON 规则或 `fira://rule/<base64url>` 分享码（支持单条或批量；加载失败自动回滚清理目录）。
    pub fn plugin_import_rule(&self, raw_input: &str) -> Result<Vec<InstalledPluginInfo>> {
        let bundle = decode_rule_import_bundle(raw_input)?;
        let mut installed = Vec::with_capacity(bundle.len());
        for (manifest, canonical_json) in bundle {
            let target_dir = self
                .plugins_dir()
                .join(sanitize_plugin_dir_name(&manifest.id));
            if target_dir.exists() {
                std::fs::remove_dir_all(&target_dir)?;
            }
            std::fs::create_dir_all(&target_dir)?;
            std::fs::write(target_dir.join("plugin.json"), &canonical_json)?;
            let meta = PluginMeta {
                enabled: true,
                installed_at: now_ms(),
                process_grants: Vec::new(),
                allow_loopback: false,
                capabilities: Vec::new(),
            };
            write_json_atomic(&target_dir.join("meta.json"), &meta)?;
            let loaded = load_installed_plugin(&target_dir, self.credentials.as_ref(), "en")?;
            if let Some(err) = &loaded.info.load_error {
                let _ = std::fs::remove_dir_all(&target_dir);
                return Err(FiraError::invalid(format!(
                    "rule plugin load failed: {err}"
                )));
            }
            let info = loaded.info.clone();
            if let Ok(mut map) = self.plugins.plugins.write() {
                map.insert(info.id.clone(), loaded);
            }
            installed.push(info);
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(installed)
    }

    /// 导出声明式规则插件的 `fira://rule/...` 分享码。
    pub fn plugin_export_rule_share_code(&self, plugin_id: &str) -> Result<String> {
        let raw = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).map(|p| p.raw_manifest_json.clone()))
            .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
        encode_rule_share_code(&raw)
    }

    /// 启用或禁用指定插件（禁用时保留已知能力与进程授权）。
    pub fn plugin_set_enabled(
        &self,
        plugin_id: &str,
        enabled: bool,
    ) -> Result<InstalledPluginInfo> {
        let (dir, mut meta) = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).map(|p| (p.dir.clone(), p.meta.clone())))
            .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
        meta.enabled = enabled;
        write_json_atomic(&dir.join("meta.json"), &meta)?;
        let loaded = load_installed_plugin(&dir, self.credentials.as_ref(), "en")?;
        let info = loaded.info.clone();
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(info.id.clone(), loaded);
        }
        Ok(info)
    }

    /// 卸载插件并删除磁盘目录与钥匙串中的关联密码设置项。
    pub fn plugin_uninstall(&self, plugin_id: &str) -> Result<()> {
        let removed = self
            .plugins
            .plugins
            .write()
            .ok()
            .and_then(|mut m| m.remove(plugin_id));
        if let Some(plugin) = removed {
            if let Some(store) = self.credentials.as_ref() {
                for spec in &plugin.manifest.settings {
                    if spec.kind == SettingType::Password {
                        let _ =
                            store.delete(&plugin_secret_cred_key(&plugin.manifest.id, &spec.key));
                    }
                }
            }
            let _ = std::fs::remove_dir_all(&plugin.dir);
        }
        Ok(())
    }

    /// 读取插件设置项视图、声明权限与信任级别（密码字段绝不回传明文）。
    pub fn plugin_get_settings(&self, plugin_id: &str) -> Result<PluginSettingsSnapshot> {
        let map = self
            .plugins
            .plugins
            .read()
            .map_err(|_| FiraError::internal("plugin hub lock poisoned"))?;
        let loaded = map
            .get(plugin_id)
            .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
        let stored_non_secret: BTreeMap<String, Value> =
            read_json_map(&loaded.dir.join("settings.json"));
        let mut fields = Vec::with_capacity(loaded.manifest.settings.len());
        for spec in &loaded.manifest.settings {
            let is_password = spec.kind == SettingType::Password;
            let has_secret = if is_password {
                self.credentials
                    .as_ref()
                    .and_then(|s| s.get(&plugin_secret_cred_key(&loaded.manifest.id, &spec.key)))
                    .is_some_and(|v| !v.trim().is_empty())
            } else {
                false
            };
            let value = if is_password {
                None
            } else {
                stored_non_secret
                    .get(&spec.key)
                    .cloned()
                    .or_else(|| spec.default.clone())
            };
            fields.push(PluginSettingFieldView {
                key: spec.key.clone(),
                kind: spec.kind.as_str().to_string(),
                label: spec.label.clone(),
                help: spec.help.clone(),
                default: if is_password {
                    None
                } else {
                    spec.default.clone()
                },
                options: spec.options.clone(),
                value,
                has_secret,
            });
        }

        Ok(PluginSettingsSnapshot {
            plugin_id: loaded.manifest.id.clone(),
            name: loaded.manifest.name.clone(),
            version: loaded.manifest.version.clone(),
            runtime: loaded.manifest.runtime.as_str().to_string(),
            trust_level: loaded.trust_level.as_str().to_string(),
            verified: loaded.info.verified,
            domains: loaded.manifest.permissions.network.clone(),
            declared_processes: loaded.manifest.permissions.process.clone(),
            granted_processes: loaded.meta.process_grants.clone(),
            allow_loopback: loaded.meta.allow_loopback,
            settings: fields,
        })
    }

    /// 持久化更新插件设置项（非密码写 `settings.json`，密码写 OS 加密钥匙串，并热同步至运行时）。
    pub fn plugin_update_settings(
        &self,
        plugin_id: &str,
        values: BTreeMap<String, Value>,
        clear_keys: &[String],
    ) -> Result<PluginSettingsSnapshot> {
        let (dir, manifest, runtime) = {
            let map = self
                .plugins
                .plugins
                .read()
                .map_err(|_| FiraError::internal("plugin hub lock poisoned"))?;
            let loaded = map
                .get(plugin_id)
                .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
            (
                loaded.dir.clone(),
                loaded.manifest.clone(),
                loaded.runtime.clone(),
            )
        };

        let spec_by_key: BTreeMap<&str, &fira_plugin_host::manifest::SettingSpec> = manifest
            .settings
            .iter()
            .map(|s| (s.key.as_str(), s))
            .collect();

        let mut non_secret: BTreeMap<String, Value> = read_json_map(&dir.join("settings.json"));
        let mut live_updates: BTreeMap<String, Value> = BTreeMap::new();

        for clear_key in clear_keys {
            if let Some(spec) = spec_by_key.get(clear_key.as_str()) {
                if spec.kind == SettingType::Password {
                    if let Some(store) = self.credentials.as_ref() {
                        let _ = store.delete(&plugin_secret_cred_key(&manifest.id, clear_key));
                    }
                    live_updates.insert(clear_key.clone(), Value::String(String::new()));
                } else {
                    non_secret.remove(clear_key);
                    if let Some(def) = &spec.default {
                        live_updates.insert(clear_key.clone(), def.clone());
                    }
                }
            }
        }

        for (k, v) in values {
            let Some(spec) = spec_by_key.get(k.as_str()) else {
                continue;
            };
            if spec.kind == SettingType::Password {
                let secret = v.as_str().map(str::trim).unwrap_or("");
                if secret.is_empty() {
                    continue;
                }
                let store = self
                    .credentials
                    .as_ref()
                    .ok_or_else(|| FiraError::invalid("OS credential store unavailable"))?;
                store.set(&plugin_secret_cred_key(&manifest.id, &k), secret)?;
                live_updates.insert(k, Value::String(secret.to_string()));
            } else {
                non_secret.insert(k.clone(), v.clone());
                live_updates.insert(k, v);
            }
        }

        write_json_atomic(&dir.join("settings.json"), &non_secret)?;
        if let Some(rt) = runtime {
            if !live_updates.is_empty() {
                let _ = rt.restore_settings(live_updates);
            }
        }
        self.plugin_get_settings(plugin_id)
    }

    /// 授予或撤销插件清单中声明的桌面外部进程权限（如 `yt-dlp`），并立即重建沙箱权限生效。
    pub fn plugin_set_process_grant(
        &self,
        plugin_id: &str,
        program: &str,
        granted: bool,
    ) -> Result<PluginSettingsSnapshot> {
        let prog = program.trim();
        if prog.is_empty() {
            return Err(FiraError::invalid("process program name cannot be empty"));
        }
        let (dir, mut meta, declared) = {
            let map = self
                .plugins
                .plugins
                .read()
                .map_err(|_| FiraError::internal("plugin hub lock poisoned"))?;
            let loaded = map
                .get(plugin_id)
                .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
            (
                loaded.dir.clone(),
                loaded.meta.clone(),
                loaded.manifest.permissions.process.clone(),
            )
        };
        if !declared.iter().any(|p| p == prog) {
            return Err(FiraError::invalid(format!(
                "program `{prog}` is not declared in plugin {plugin_id} manifest"
            )));
        }
        if granted {
            if !meta.process_grants.iter().any(|p| p == prog) {
                meta.process_grants.push(prog.to_string());
            }
        } else {
            meta.process_grants.retain(|p| p != prog);
        }
        write_json_atomic(&dir.join("meta.json"), &meta)?;
        let reloaded = load_installed_plugin(&dir, self.credentials.as_ref(), "en")?;
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(reloaded.info.id.clone(), reloaded);
        }
        self.plugin_get_settings(plugin_id)
    }

    /// 列出所有已安装的自定义 GLSL 着色器包（`PluginKind::Shader`）。
    pub fn plugin_list_shader_packs(&self) -> Vec<InstalledShaderPack> {
        let Ok(map) = self.plugins.plugins.read() else {
            return Vec::new();
        };
        let mut packs: Vec<InstalledShaderPack> = map
            .values()
            .filter(|loaded| loaded.manifest.kinds.contains(&PluginKind::Shader))
            .map(|loaded| InstalledShaderPack {
                plugin_id: loaded.manifest.id.clone(),
                name: loaded.manifest.name.clone(),
                version: loaded.manifest.version.clone(),
                enabled: loaded.info.enabled,
                files: collect_shader_files_in_dir(&loaded.dir, &loaded.manifest),
            })
            .collect();
        packs.sort_by_key(|p| p.name.to_lowercase());
        packs
    }

    /// 将用户导入的一个或多个 `.glsl` 着色器文件安装为合规的 `PluginKind::Shader`（`runtime: "none"`）插件包。
    pub fn plugin_install_shader_pack(
        &self,
        explicit_id: Option<&str>,
        name: &str,
        files: &[(String, String)],
    ) -> Result<InstalledShaderPack> {
        let trimmed_name = name.trim();
        if trimmed_name.is_empty() {
            return Err(FiraError::invalid("shader pack name cannot be empty"));
        }
        if files.is_empty() || files.len() > MAX_SHADER_FILES_PER_PACK {
            return Err(FiraError::invalid(format!(
                "shader pack must contain 1..={MAX_SHADER_FILES_PER_PACK} .glsl files"
            )));
        }

        let mut sanitized_files = Vec::with_capacity(files.len());
        for (raw_name, content) in files {
            let safe_name = sanitize_shader_filename(raw_name)?;
            if content.len() > MAX_SHADER_FILE_BYTES {
                return Err(FiraError::invalid(format!(
                    "shader file {safe_name} exceeds 512 KiB limit"
                )));
            }
            if content.trim().is_empty() {
                return Err(FiraError::invalid(format!(
                    "shader file {safe_name} is empty"
                )));
            }
            sanitized_files.push((safe_name, content.clone()));
        }

        let slug: String = trimmed_name
            .chars()
            .map(|c| {
                if c.is_ascii_alphanumeric() {
                    c.to_ascii_lowercase()
                } else {
                    '-'
                }
            })
            .collect::<String>()
            .trim_matches('-')
            .to_string();
        let slug = if slug.is_empty() {
            format!("pack-{}", now_ms())
        } else {
            slug
        };
        let plugin_id = explicit_id
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| format!("local.shader.{slug}"));

        let shader_names: Vec<String> = sanitized_files.iter().map(|(n, _)| n.clone()).collect();
        let manifest_json = serde_json::to_string_pretty(&json!({
            "id": plugin_id,
            "name": trimmed_name,
            "version": "1.0.0",
            "apiVersion": "1.4",
            "minAppVersion": "0.4.2",
            "runtime": "none",
            "kinds": ["shader"],
            "author": "User",
            "shaders": shader_names,
            "permissions": {}
        }))
        .map_err(|e| FiraError::internal(format!("encode shader manifest: {e}")))?;
        let manifest = PluginManifest::parse(&manifest_json)?;

        let target_dir = self
            .plugins_dir()
            .join(sanitize_plugin_dir_name(&manifest.id));
        if target_dir.exists() {
            std::fs::remove_dir_all(&target_dir)?;
        }
        std::fs::create_dir_all(&target_dir)?;
        std::fs::write(target_dir.join("plugin.json"), &manifest_json)?;
        for (fname, content) in &sanitized_files {
            std::fs::write(target_dir.join(fname), content)?;
        }
        let meta = PluginMeta {
            enabled: true,
            installed_at: now_ms(),
            process_grants: Vec::new(),
            allow_loopback: false,
            capabilities: Vec::new(),
        };
        write_json_atomic(&target_dir.join("meta.json"), &meta)?;

        let loaded = load_installed_plugin(&target_dir, self.credentials.as_ref(), "en")?;
        let pack = InstalledShaderPack {
            plugin_id: loaded.manifest.id.clone(),
            name: loaded.manifest.name.clone(),
            version: loaded.manifest.version.clone(),
            enabled: loaded.info.enabled,
            files: collect_shader_files_in_dir(&loaded.dir, &loaded.manifest),
        };
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(loaded.info.id.clone(), loaded);
        }
        Ok(pack)
    }

    /// 调用已启用插件的指定能力（支持 `search`/`browse`/`stream`/`video`/`subtitle`/`danmaku`/`metadata`），并自动持久化 KV 存储。
    pub async fn plugin_invoke(
        &self,
        plugin_id: &str,
        capability: &str,
        params_json: &str,
    ) -> Result<String> {
        if plugin_id == crate::nsfw_plugin::OFFICIAL_NSFW_PLUGIN_ID
            && !self.is_official_nsfw_enabled().await
        {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "official NSFW plugin is disabled",
            ));
        }
        let (is_nsfw_plugin, dir, rt, manifest) = {
            let map = self
                .plugins
                .plugins
                .read()
                .map_err(|_| FiraError::internal("plugin hub lock poisoned"))?;
            let loaded = map.get(plugin_id).ok_or_else(|| {
                FiraError::not_found(format!("plugin not found or disabled: {plugin_id}"))
            })?;
            let rt = loaded.runtime.clone().ok_or_else(|| {
                FiraError::not_found(format!("plugin not found or disabled: {plugin_id}"))
            })?;
            (
                loaded.manifest.nsfw,
                loaded.dir.clone(),
                rt,
                loaded.manifest.clone(),
            )
        };
        if is_nsfw_plugin && !self.is_official_nsfw_enabled().await {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "NSFW plugin invocation blocked while official NSFW plugin is disabled",
            ));
        }

        let cap = parse_capability(capability)?;
        let params: Value = if params_json.trim().is_empty() {
            json!({})
        } else {
            serde_json::from_str(params_json)
                .map_err(|e| FiraError::invalid(format!("invalid params JSON: {e}")))?
        };

        let locale = self.active_plugin_locale().await;
        let _ = rt.set_locale(&locale);

        let out = rt.call(cap, params).await?;

        // Persist mutated KV storage (`storage.json`) and non-password settings (`settings.json`).
        if let Ok(storage) = rt.storage_snapshot() {
            let storage_path = dir.join("storage.json");
            if !storage.is_empty() || storage_path.exists() {
                let _ = write_json_atomic(&storage_path, &storage);
            }
        }
        if let Ok(settings) = rt.settings_snapshot() {
            let password_keys: std::collections::HashSet<&str> = manifest
                .settings
                .iter()
                .filter(|s| s.kind == SettingType::Password)
                .map(|s| s.key.as_str())
                .collect();
            let non_secret: BTreeMap<String, Value> = settings
                .into_iter()
                .filter(|(k, _)| !password_keys.contains(k.as_str()))
                .collect();
            if !non_secret.is_empty() {
                let _ = write_json_atomic(&dir.join("settings.json"), &non_secret);
            }
        }

        serde_json::to_string_pretty(&out)
            .map_err(|e| FiraError::internal(format!("format plugin output: {e}")))
    }

    fn enabled_runtimes_with_capability(
        &self,
        cap: Capability,
        include_nsfw: bool,
    ) -> Vec<(String, Arc<dyn PluginRuntime>, PathBuf)> {
        let Ok(map) = self.plugins.plugins.read() else {
            return Vec::new();
        };
        map.values()
            .filter(|loaded| {
                loaded.info.enabled
                    && (include_nsfw || !loaded.manifest.nsfw)
                    && loaded
                        .runtime
                        .as_ref()
                        .is_some_and(|rt| rt.capabilities().contains(&cap))
            })
            .filter_map(|loaded| {
                loaded
                    .runtime
                    .clone()
                    .map(|rt| (loaded.manifest.id.clone(), rt, loaded.dir.clone()))
            })
            .collect()
    }

    /// 扇出调用所有已启用的 `Capability::Subtitle` 字幕插件（单插件异常隔离）。
    pub(crate) async fn invoke_subtitle_plugins_search(
        &self,
        query: &SubtitleSearchQuery,
    ) -> Vec<SubtitleSearchResult> {
        let include_nsfw = self.is_official_nsfw_enabled().await;
        let runtimes = self.enabled_runtimes_with_capability(Capability::Subtitle, include_nsfw);
        if runtimes.is_empty() {
            return Vec::new();
        }
        let params = json!({
            "action": "search",
            "query": query.title.as_deref().or(query.original_title.as_deref()).or(query.file_name.as_deref()).unwrap_or(""),
            "title": query.title,
            "originalTitle": query.original_title,
            "year": query.year,
            "fileName": query.file_name,
            "imdbId": query.imdb_id,
            "tmdbId": query.tmdb_id,
            "season": query.season,
            "episode": query.episode,
            "fileHash": query.file_hash,
            "languages": query.languages,
        });

        let mut merged = Vec::new();
        for (plugin_id, rt, _) in runtimes {
            match rt.call(Capability::Subtitle, params.clone()).await {
                Ok(val) => {
                    let items = val
                        .get("items")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default();
                    for item in items.into_iter().take(20) {
                        let id = item
                            .get("id")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .unwrap_or("")
                            .to_string();
                        let title = item
                            .get("title")
                            .or_else(|| item.get("fileName"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .unwrap_or("")
                            .to_string();
                        if id.is_empty() || title.is_empty() {
                            continue;
                        }
                        let format = item
                            .get("format")
                            .and_then(Value::as_str)
                            .map(|s| s.trim().to_ascii_lowercase())
                            .filter(|s| !s.is_empty())
                            .unwrap_or_else(|| "srt".to_string());
                        let language = item
                            .get("language")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .unwrap_or("und")
                            .to_string();
                        let file_id = item
                            .get("downloadUrl")
                            .or_else(|| item.get("fileId"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(ToString::to_string)
                            .unwrap_or_else(|| id.clone());
                        merged.push(SubtitleSearchResult {
                            provider: format!("plugin:{plugin_id}"),
                            id,
                            file_id,
                            file_name: title,
                            language,
                            format,
                            rating: item
                                .get("rating")
                                .and_then(Value::as_f64)
                                .map(|r| (r as f32).clamp(0.0, 10.0)),
                            download_count: item
                                .get("downloadCount")
                                .and_then(Value::as_u64)
                                .unwrap_or(0),
                            hearing_impaired: item
                                .get("hearingImpaired")
                                .and_then(Value::as_bool)
                                .unwrap_or(false),
                            release: item
                                .get("release")
                                .and_then(Value::as_str)
                                .map(ToString::to_string),
                            fps: item.get("fps").and_then(Value::as_f64).map(|f| f as f32),
                            moviehash_match: false,
                            from_trusted: false,
                        });
                    }
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::plugins",
                        plugin_id = %plugin_id,
                        error = %err,
                        "subtitle plugin search failed (isolated)"
                    );
                }
            }
        }
        merged
    }

    /// 通过 `plugin:<id>` 字幕插件下载候选字幕（支持插件直接返回 `content` 文本或受限 HTTPS `downloadUrl`）。
    pub(crate) async fn invoke_subtitle_plugin_download(
        &self,
        result: &SubtitleSearchResult,
    ) -> Result<DownloadedSubtitle> {
        let plugin_id = result
            .provider
            .strip_prefix("plugin:")
            .ok_or_else(|| FiraError::invalid("not a plugin subtitle result"))?;
        let raw = self
            .plugin_invoke(
                plugin_id,
                "subtitle",
                &json!({
                    "action": "download",
                    "id": result.id,
                    "fileId": result.file_id,
                    "fileName": result.file_name,
                    "language": result.language,
                    "format": result.format,
                })
                .to_string(),
            )
            .await?;
        let val: Value = serde_json::from_str(&raw)
            .map_err(|e| FiraError::internal(format!("decode subtitle plugin output: {e}")))?;
        let file_name = val
            .get("fileName")
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&result.file_name)
            .to_string();
        let format = val
            .get("format")
            .and_then(Value::as_str)
            .filter(|s| !s.trim().is_empty())
            .unwrap_or(&result.format)
            .to_ascii_lowercase();

        if let Some(text) = val.get("content").and_then(Value::as_str) {
            return Ok(DownloadedSubtitle {
                provider: result.provider.clone(),
                file_id: result.file_id.clone(),
                file_name,
                format,
                content: text.as_bytes().to_vec(),
                remaining_downloads: None,
            });
        }

        let download_url = val
            .get("downloadUrl")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| {
                FiraError::not_found("subtitle plugin returned neither content nor downloadUrl")
            })?;
        let parsed = url::Url::parse(download_url)
            .map_err(|e| FiraError::invalid(format!("invalid plugin subtitle URL: {e}")))?;
        let host = parsed.host_str().unwrap_or_default();
        if parsed.scheme() != "https"
            || fira_plugin_host::is_blocked_metadata_or_unspecified_host(host)
            || fira_plugin_host::is_loopback_host(host)
        {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "plugin subtitle downloadUrl must be a public https:// URL",
            ));
        }

        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(20))
            .build()
            .map_err(|e| FiraError::internal(format!("build subtitle download client: {e}")))?;
        let mut resp = client.get(parsed).send().await.map_err(|e| {
            FiraError::new(ErrorCode::Network, format!("subtitle fetch failed: {e}"))
        })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("subtitle fetch returned HTTP {}", resp.status().as_u16()),
            ));
        }
        let mut bytes = Vec::new();
        while let Some(chunk) = resp
            .chunk()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("subtitle read failed: {e}")))?
        {
            if bytes.len().saturating_add(chunk.len()) > MAX_SUBTITLE_DOWNLOAD_BYTES {
                return Err(FiraError::invalid(
                    "plugin subtitle download exceeds 16 MiB",
                ));
            }
            bytes.extend_from_slice(&chunk);
        }

        Ok(DownloadedSubtitle {
            provider: result.provider.clone(),
            file_id: result.file_id.clone(),
            file_name,
            format,
            content: bytes,
            remaining_downloads: None,
        })
    }

    /// 扇出调用已启用的 `Capability::Danmaku` 弹幕插件（返回首个命中弹幕结果）。
    pub(crate) async fn invoke_danmaku_plugins(
        &self,
        title: &str,
        file_name: &str,
        episode_no: Option<u32>,
        file_hash: Option<&str>,
    ) -> Option<DanmakuFetchResult> {
        let include_nsfw = self.is_official_nsfw_enabled().await;
        let runtimes = self.enabled_runtimes_with_capability(Capability::Danmaku, include_nsfw);
        if runtimes.is_empty() {
            return None;
        }
        let params = json!({
            "title": title,
            "fileName": file_name,
            "episodeNo": episode_no,
            "fileHash": file_hash,
        });

        for (plugin_id, rt, _) in runtimes {
            match rt.call(Capability::Danmaku, params.clone()).await {
                Ok(val) => {
                    let raw_list = val
                        .get("comments")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default();
                    if raw_list.is_empty() {
                        continue;
                    }
                    let source = format!("plugin:{plugin_id}");
                    let mut comments = Vec::with_capacity(raw_list.len().min(5000));
                    for item in raw_list.into_iter().take(5000) {
                        let text = item
                            .get("text")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .unwrap_or("");
                        let time_sec = item.get("timeSec").and_then(Value::as_f64).unwrap_or(-1.0);
                        if text.is_empty() || !time_sec.is_finite() || time_sec < 0.0 {
                            continue;
                        }
                        let mode_code =
                            item.get("mode").and_then(Value::as_u64).unwrap_or(1) as u32;
                        let color = item
                            .get("color")
                            .and_then(Value::as_u64)
                            .unwrap_or(0x00FF_FFFF) as u32;
                        comments.push(DanmakuComment::new(
                            time_sec,
                            DanmakuMode::from_bilibili_code(mode_code),
                            color,
                            text.to_string(),
                            source.clone(),
                        ));
                    }
                    if !comments.is_empty() {
                        comments.sort_by(|a, b| a.time_sec.total_cmp(&b.time_sec));
                        return Some(DanmakuFetchResult {
                            comments,
                            source,
                            matched_episode_id: val.get("matchedEpisodeId").and_then(Value::as_u64),
                            shift_sec: val
                                .get("shiftSec")
                                .and_then(Value::as_f64)
                                .filter(|v| v.is_finite())
                                .unwrap_or(0.0),
                        });
                    }
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::plugins",
                        plugin_id = %plugin_id,
                        error = %err,
                        "danmaku plugin failed (isolated)"
                    );
                }
            }
        }
        None
    }

    /// 扇出调用已启用的 `Capability::Metadata` 元数据插件，供 Fix Match 候选列表聚合。
    pub(crate) async fn invoke_metadata_plugins(
        &self,
        query: &str,
        year: Option<i32>,
        kind: MediaKind,
    ) -> Vec<SearchEnrichCandidate> {
        let include_nsfw = self.is_official_nsfw_enabled().await;
        let runtimes = self.enabled_runtimes_with_capability(Capability::Metadata, include_nsfw);
        if runtimes.is_empty() {
            return Vec::new();
        }
        let kind_str = match kind {
            MediaKind::Series | MediaKind::Season | MediaKind::Episode => "series",
            _ => "movie",
        };
        let params = json!({
            "query": query,
            "year": year,
            "mediaKind": kind_str,
        });

        let mut merged = Vec::new();
        for (plugin_id, rt, _) in runtimes {
            match rt.call(Capability::Metadata, params.clone()).await {
                Ok(val) => {
                    let items = val
                        .get("items")
                        .and_then(Value::as_array)
                        .cloned()
                        .unwrap_or_default();
                    for item in items.into_iter().take(15) {
                        let provider_id = item
                            .get("providerId")
                            .or_else(|| item.get("id"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .unwrap_or("")
                            .to_string();
                        let title = item
                            .get("title")
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .unwrap_or("")
                            .to_string();
                        if provider_id.is_empty() || title.is_empty() {
                            continue;
                        }
                        let item_kind = match item
                            .get("mediaKind")
                            .and_then(Value::as_str)
                            .map(|s| s.to_ascii_lowercase())
                            .as_deref()
                        {
                            Some("series" | "tv") => MediaKind::Series,
                            Some("movie") => MediaKind::Movie,
                            _ => kind,
                        };
                        merged.push(SearchEnrichCandidate {
                            provider: format!("plugin:{plugin_id}"),
                            provider_id,
                            media_kind: item_kind,
                            title,
                            original_title: item
                                .get("originalTitle")
                                .and_then(Value::as_str)
                                .map(ToString::to_string),
                            year: item.get("year").and_then(Value::as_i64).map(|y| y as i32),
                            overview: item
                                .get("overview")
                                .and_then(Value::as_str)
                                .map(ToString::to_string),
                            rating: item
                                .get("rating")
                                .and_then(Value::as_f64)
                                .map(|r| (r as f32).clamp(0.0, 10.0)),
                            poster_url: item
                                .get("posterUrl")
                                .and_then(Value::as_str)
                                .map(ToString::to_string),
                            backdrop_url: item
                                .get("backdropUrl")
                                .and_then(Value::as_str)
                                .map(ToString::to_string),
                            confidence: item
                                .get("confidence")
                                .and_then(Value::as_f64)
                                .map(|c| (c as f32).clamp(0.0, 1.0))
                                .unwrap_or(0.65),
                        });
                    }
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::plugins",
                        plugin_id = %plugin_id,
                        error = %err,
                        "metadata plugin search failed (isolated)"
                    );
                }
            }
        }
        merged
    }

    /// Zero-FRB `get_setting` 查询分发：`__fira_query__:plugin:*` 与 `__fira_cmd_result__:plugin:*`。
    pub(crate) async fn try_handle_plugin_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(req_id) = key.strip_prefix(CMD_RESULT_PLUGIN_PREFIX) {
            return Ok(self.take_rpc_result(req_id));
        }
        if let Some(raw_channel) = key.strip_prefix(QUERY_PLUGIN_GALLERY_PREFIX) {
            let channel = DistributionChannel::parse(raw_channel).unwrap_or_default();
            let list = self.plugin_gallery_for_channel(channel);
            return Ok(Some(serde_json::to_string(&list).map_err(|e| {
                FiraError::internal(format!("encode plugin gallery: {e}"))
            })?));
        }
        if let Some(plugin_id) = key.strip_prefix(QUERY_PLUGIN_SETTINGS_GET_PREFIX) {
            let snap = self.plugin_get_settings(plugin_id.trim())?;
            return Ok(Some(serde_json::to_string(&snap).map_err(|e| {
                FiraError::internal(format!("encode plugin settings: {e}"))
            })?));
        }
        if key == "__fira_query__:plugin:shader_packs"
            || key.starts_with(QUERY_PLUGIN_SHADER_PACKS_PREFIX)
        {
            let packs = self.plugin_list_shader_packs();
            return Ok(Some(serde_json::to_string(&packs).map_err(|e| {
                FiraError::internal(format!("encode shader packs: {e}"))
            })?));
        }
        if key == QUERY_PLUGIN_NSFW_SECRETS_GET {
            if !self.is_official_nsfw_enabled().await {
                return Ok(Some("{}".to_string()));
            }
            let payload = self
                .credentials
                .as_ref()
                .and_then(|s| s.get(CRED_NSFW_ONLINE_SOURCE_SECRETS))
                .unwrap_or_else(|| "{}".to_string());
            return Ok(Some(payload));
        }
        Ok(None)
    }

    /// Zero-FRB `set_setting` 命令分发：`__fira_cmd__:plugin:*`。
    pub(crate) async fn handle_plugin_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key == "__fira_cmd__:plugin:settings:set"
            || key.starts_with(CMD_PLUGIN_SETTINGS_SET_PREFIX)
        {
            let cmd: PluginSettingsSetCmd = serde_json::from_str(value).map_err(|e| {
                FiraError::invalid(format!("invalid plugin:settings:set payload: {e}"))
            })?;
            let snap = self.plugin_update_settings(&cmd.plugin_id, cmd.values, &cmd.clear_keys)?;
            let payload = serde_json::to_string(&snap)
                .map_err(|e| FiraError::internal(format!("encode settings snapshot: {e}")))?;
            self.store_rpc_result(cmd.req_id.as_deref(), payload);
            return Ok(());
        }
        if key == "__fira_cmd__:plugin:process_grant"
            || key.starts_with(CMD_PLUGIN_PROCESS_GRANT_PREFIX)
        {
            let cmd: PluginProcessGrantCmd = serde_json::from_str(value).map_err(|e| {
                FiraError::invalid(format!("invalid plugin:process_grant payload: {e}"))
            })?;
            let snap = self.plugin_set_process_grant(&cmd.plugin_id, &cmd.program, cmd.granted)?;
            let payload = serde_json::to_string(&snap)
                .map_err(|e| FiraError::internal(format!("encode process grant snapshot: {e}")))?;
            self.store_rpc_result(cmd.req_id.as_deref(), payload);
            return Ok(());
        }
        if key == "__fira_cmd__:plugin:shader_install"
            || key.starts_with(CMD_PLUGIN_SHADER_INSTALL_PREFIX)
        {
            let cmd: ShaderInstallCmd = serde_json::from_str(value).map_err(|e| {
                FiraError::invalid(format!("invalid plugin:shader_install payload: {e}"))
            })?;
            let pairs: Vec<(String, String)> =
                cmd.files.into_iter().map(|f| (f.name, f.content)).collect();
            let pack = self.plugin_install_shader_pack(cmd.id.as_deref(), &cmd.name, &pairs)?;
            let payload = serde_json::to_string(&pack)
                .map_err(|e| FiraError::internal(format!("encode shader pack: {e}")))?;
            self.store_rpc_result(cmd.req_id.as_deref(), payload);
            return Ok(());
        }
        if key == "__fira_cmd__:plugin:install_builtin"
            || key.starts_with(CMD_PLUGIN_INSTALL_BUILTIN_PREFIX)
        {
            let cmd: InstallBuiltinCmd = serde_json::from_str(value).map_err(|e| {
                FiraError::invalid(format!("invalid plugin:install_builtin payload: {e}"))
            })?;
            let channel = cmd
                .channel
                .as_deref()
                .and_then(DistributionChannel::parse)
                .unwrap_or_default();
            let info = self.plugin_install_builtin(&cmd.plugin_id, channel)?;
            let payload = serde_json::to_string(&info)
                .map_err(|e| FiraError::internal(format!("encode installed plugin: {e}")))?;
            self.store_rpc_result(cmd.req_id.as_deref(), payload);
            return Ok(());
        }
        if key == CMD_PLUGIN_NSFW_SECRETS_SET {
            let store = self
                .credentials
                .as_ref()
                .ok_or_else(|| FiraError::invalid("OS credential store unavailable"))?;
            let trimmed = value.trim();
            if trimmed.is_empty() || trimmed == "{}" {
                let _ = store.delete(CRED_NSFW_ONLINE_SOURCE_SECRETS);
            } else {
                store.set(CRED_NSFW_ONLINE_SOURCE_SECRETS, trimmed)?;
            }
            return Ok(());
        }
        Err(FiraError::invalid(format!("unknown plugin command: {key}")))
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use ring::rand::SystemRandom;
    use ring::signature::{Ed25519KeyPair, KeyPair};
    use std::sync::Mutex;

    fn encode_b64_standard(bytes: &[u8]) -> String {
        const TABLE: &[u8; 64] =
            b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
        for chunk in bytes.chunks(3) {
            let b0 = chunk[0] as u32;
            let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
            let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
            let n = (b0 << 16) | (b1 << 8) | b2;
            out.push(TABLE[((n >> 18) & 63) as usize] as char);
            out.push(TABLE[((n >> 12) & 63) as usize] as char);
            out.push(if chunk.len() > 1 {
                TABLE[((n >> 6) & 63) as usize] as char
            } else {
                '='
            });
            out.push(if chunk.len() > 2 {
                TABLE[(n & 63) as usize] as char
            } else {
                '='
            });
        }
        out
    }

    #[derive(Default)]
    struct MemoryCredStore {
        map: Mutex<BTreeMap<String, String>>,
    }

    impl CredentialStore for MemoryCredStore {
        fn get(&self, key: &str) -> Option<String> {
            self.map.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.map
                .lock()
                .map_err(|_| FiraError::internal("cred lock"))?
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.map
                .lock()
                .map_err(|_| FiraError::internal("cred lock"))?
                .remove(key);
            Ok(())
        }
    }

    #[tokio::test]
    async fn installs_invokes_toggles_and_uninstalls_js_plugin() {
        let dir = std::env::temp_dir().join(format!("fira_plugin_js_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let src_dir = dir.join("sample_js");
        std::fs::create_dir_all(&src_dir).unwrap();
        std::fs::write(
            src_dir.join("plugin.json"),
            r#"{
                "id": "org.fira.test.echo",
                "name": "Echo Video",
                "version": "1.0.0",
                "apiVersion": "1.4",
                "minAppVersion": "0.1.0",
                "runtime": "js",
                "entry": "index.js",
                "kinds": ["video"],
                "author": "Fira"
            }"#,
        )
        .unwrap();
        std::fs::write(
            src_dir.join("index.js"),
            r#"export function search(params) { return { items: [{ title: "Match:" + params.query }] }; }"#,
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let info = core.plugin_install_dir(&src_dir).unwrap();
        assert_eq!(info.id, "org.fira.test.echo");
        assert_eq!(info.runtime, "js");
        assert!(info.capabilities.contains(&"search".to_string()));

        let res = core
            .plugin_invoke("org.fira.test.echo", "search", r#"{"query":"Dune"}"#)
            .await
            .unwrap();
        assert!(res.contains("Match:Dune"), "{res}");

        let disabled = core
            .plugin_set_enabled("org.fira.test.echo", false)
            .unwrap();
        assert!(!disabled.enabled);
        // Preserves known capabilities while disabled.
        assert!(disabled.capabilities.contains(&"search".to_string()));
        assert!(core
            .plugin_invoke("org.fira.test.echo", "search", r#"{"query":"Dune"}"#)
            .await
            .is_err());

        core.plugin_uninstall("org.fira.test.echo").unwrap();
        assert!(core.plugin_list().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn rejects_path_traversal_and_self_signed_verified_spoof() {
        let dir = std::env::temp_dir().join(format!("fira_plugin_sec_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // 1. Path traversal in `entry` must be rejected during install.
        let outside = dir.join("secret.js");
        std::fs::write(&outside, "export function search() { return {}; }").unwrap();
        let bad_dir = dir.join("traversal");
        std::fs::create_dir_all(&bad_dir).unwrap();
        std::fs::write(
            bad_dir.join("plugin.json"),
            r#"{
                "id": "org.evil.traversal",
                "name": "Bad",
                "version": "1.0.0",
                "apiVersion": "1.4",
                "minAppVersion": "0.1.0",
                "runtime": "js",
                "entry": "../secret.js",
                "kinds": ["video"]
            }"#,
        )
        .unwrap();
        assert!(core.plugin_install_dir(&bad_dir).is_err());

        // 2. Self-signed Ed25519 manifest must NEVER get verified=true.
        let rng = SystemRandom::new();
        let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).unwrap();
        let kp = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).unwrap();
        let pub_b64 = encode_b64_standard(kp.public_key().as_ref());
        let unsigned = format!(
            r#"{{"id":"org.selfsigned.demo","name":"SelfSigned","version":"1.0.0","apiVersion":"1.4","minAppVersion":"0.1.0","runtime":"js","entry":"index.js","kinds":["metadata"],"publicKey":"{pub_b64}"}}"#
        );
        let canonical = fira_plugin_host::canonical_manifest_bytes(&unsigned).unwrap();
        let sig_b64 = encode_b64_standard(kp.sign(&canonical).as_ref());
        let signed = format!(
            r#"{{"id":"org.selfsigned.demo","name":"SelfSigned","version":"1.0.0","apiVersion":"1.4","minAppVersion":"0.1.0","runtime":"js","entry":"index.js","kinds":["metadata"],"publicKey":"{pub_b64}","signature":"{sig_b64}"}}"#
        );
        let self_dir = dir.join("selfsigned");
        std::fs::create_dir_all(&self_dir).unwrap();
        std::fs::write(self_dir.join("plugin.json"), signed).unwrap();
        std::fs::write(
            self_dir.join("index.js"),
            "export function metadata() { return { items: [] }; }",
        )
        .unwrap();
        let installed = core.plugin_install_dir(&self_dir).unwrap();
        assert!(!installed.verified);
        let snap = core.plugin_get_settings(&installed.id).unwrap();
        assert_eq!(snap.trust_level, "self_signed");
        assert!(!snap.verified);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn persists_storage_and_keychain_settings_and_fans_out_providers() {
        let dir = std::env::temp_dir().join(format!("fira_plugin_persist_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let creds: Arc<dyn CredentialStore> = Arc::new(MemoryCredStore::default());
        let src_dir = dir.join("all_providers");
        std::fs::create_dir_all(src_dir.join("locales")).unwrap();
        std::fs::write(
            src_dir.join("locales/en.json"),
            r#"{"hello":"Hello from locale"}"#,
        )
        .unwrap();
        std::fs::write(
            src_dir.join("plugin.json"),
            r#"{
                "id": "org.fira.test.providers",
                "name": "All Cinema Providers",
                "version": "1.0.0",
                "apiVersion": "1.4",
                "minAppVersion": "0.4.2",
                "runtime": "js",
                "entry": "index.js",
                "locales": "locales",
                "kinds": ["metadata", "subtitle", "danmaku"],
                "settings": [
                    {"key":"apiKey","type":"password","label":"API Key"},
                    {"key":"region","type":"string","label":"Region","default":"US"}
                ]
            }"#,
        )
        .unwrap();
        std::fs::write(
            src_dir.join("index.js"),
            r#"
            export async function metadata(params) {
              const count = Number((await host.storage.get("hits")) || "0") + 1;
              await host.storage.set("hits", String(count));
              return {
                items: [{
                  providerId: "m-" + count,
                  title: params.query + " [" + host.setting("apiKey") + "/" + host.setting("region") + "/" + host.t("hello") + "]",
                  year: 2024,
                  mediaKind: "movie"
                }]
              };
            }
            export async function subtitle(params) {
              if (params.action === "download") {
                return { fileName: "demo.srt", format: "srt", content: "1\n00:00:01,000 --> 00:00:02,000\nHi\n" };
              }
              return { items: [{ id: "s1", title: "Demo Sub " + params.query, language: "en", format: "srt" }] };
            }
            export async function danmaku(params) {
              return { comments: [{ timeSec: 12.5, mode: 1, color: 16777215, text: "Nice " + params.title }] };
            }
            "#,
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), Some(creds.clone()))
            .await
            .unwrap();
        let info = core.plugin_install_dir(&src_dir).unwrap();
        assert!(info.capabilities.contains(&"metadata".to_string()));
        assert!(info.capabilities.contains(&"subtitle".to_string()));
        assert!(info.capabilities.contains(&"danmaku".to_string()));

        // Save password setting -> stored ONLY in CredentialStore, NEVER in settings.json or snapshot.
        let snap = core
            .plugin_update_settings(
                &info.id,
                BTreeMap::from([
                    ("apiKey".into(), json!("super-secret-key")),
                    ("region".into(), json!("JP")),
                ]),
                &[],
            )
            .unwrap();
        let key_field = snap.settings.iter().find(|s| s.key == "apiKey").unwrap();
        assert!(key_field.has_secret);
        assert!(key_field.value.is_none());
        let settings_on_disk =
            std::fs::read_to_string(core.plugins_dir().join(&info.id).join("settings.json"))
                .unwrap();
        assert!(!settings_on_disk.contains("super-secret-key"));

        // Invoke once via metadata provider fan-out and verify locale + keychain + storage write.
        let meta_hits = core
            .invoke_metadata_plugins("Dune", Some(2024), MediaKind::Movie)
            .await;
        assert_eq!(meta_hits.len(), 1);
        assert!(meta_hits[0]
            .title
            .contains("super-secret-key/JP/Hello from locale"));
        assert_eq!(meta_hits[0].provider, format!("plugin:{}", info.id));

        // Invoke subtitle & danmaku fan-out.
        let sub_hits = core
            .invoke_subtitle_plugins_search(&SubtitleSearchQuery::new().with_title("Dune"))
            .await;
        assert_eq!(sub_hits.len(), 1);
        let dl = core
            .invoke_subtitle_plugin_download(&sub_hits[0])
            .await
            .unwrap();
        assert!(dl.to_utf8_lossy().contains("Hi"));

        let dm = core
            .invoke_danmaku_plugins("Dune", "dune.mkv", None, None)
            .await
            .unwrap();
        assert_eq!(dm.comments.len(), 1);
        assert_eq!(dm.comments[0].text, "Nice Dune");

        // Re-open FiraCore with same data_dir + credentials -> storage & keychain settings survive restart!
        let _ = core
            .plugin_invoke(&info.id, "metadata", r#"{"query":"Check"}"#)
            .await
            .unwrap();
        drop(core);
        let core2 = FiraCore::open(dir.join("data"), Some(creds)).await.unwrap();
        let after_restart = core2
            .plugin_invoke(&info.id, "metadata", r#"{"query":"After"}"#)
            .await
            .unwrap();
        assert!(
            after_restart.contains("super-secret-key/JP"),
            "{after_restart}"
        );
        assert!(
            after_restart.contains("\"providerId\": \"m-2\"")
                || after_restart.contains("\"providerId\": \"m-3\""),
            "{after_restart}"
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn gallery_channel_gate_and_shader_pack_install() {
        let dir = std::env::temp_dir().join(format!("fira_plugin_gallery_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // AppStore channel blocks source/rule & desktop process gallery plugins.
        assert!(core
            .plugin_install_builtin(
                "org.firaplayer.example.internet-archive",
                DistributionChannel::AppStore
            )
            .is_err());
        assert!(core
            .plugin_install_builtin(
                "org.firaplayer.utility.ytdlp-companion",
                DistributionChannel::AppStore
            )
            .is_err());
        // AppStore allows utility metadata plugin.
        let omdb = core
            .plugin_install_builtin(
                "org.firaplayer.utility.omdb-metadata",
                DistributionChannel::AppStore,
            )
            .unwrap();
        assert_eq!(omdb.id, "org.firaplayer.utility.omdb-metadata");

        // Shader pack install parses //!DESC & //!HOOK and enforces .glsl size limit.
        let glsl = "//!DESC My Cinema Deband\n//!HOOK MAIN\n//!HOOK POSTKERNEL\nvec4 hook() { return HOOKED_tex(HOOKED_pos); }\n";
        let pack = core
            .plugin_install_shader_pack(
                None,
                "Cinema Deband Pack",
                &[("deband.glsl".into(), glsl.into())],
            )
            .unwrap();
        assert_eq!(pack.files.len(), 1);
        assert_eq!(pack.files[0].desc.as_deref(), Some("My Cinema Deband"));
        assert_eq!(pack.files[0].hooks, vec!["MAIN", "POSTKERNEL"]);
        assert_eq!(core.plugin_list_shader_packs().len(), 1);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn imports_and_exports_declarative_rule_plugin() {
        let dir = std::env::temp_dir().join(format!("fira_plugin_rule_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let rule_json = r#"{
            "id": "org.fira.rule.demo",
            "name": "Demo Rule",
            "version": "1.0.0",
            "apiVersion": "1.4",
            "minAppVersion": "0.1.0",
            "runtime": "rule",
            "kinds": ["source"],
            "permissions": { "network": ["api.example.com"] },
            "rule": {
                "baseUrl": "https://api.example.com",
                "search": {
                    "request": { "url": "https://api.example.com/search?q={{query}}" },
                    "list": "items",
                    "fields": { "id": "id", "title": "title" }
                }
            }
        }"#;
        let list = core.plugin_import_rule(rule_json).unwrap();
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].runtime, "rule");
        let code = core
            .plugin_export_rule_share_code("org.fira.rule.demo")
            .unwrap();
        assert!(code.starts_with(fira_plugin_host::RULE_SHARE_PREFIX));

        core.plugin_uninstall("org.fira.rule.demo").unwrap();
        assert!(core.plugin_list().is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
