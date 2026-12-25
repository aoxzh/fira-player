// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 插件运行时宿主管理层（接入 `fira-plugin-host`：声明式 JSON 规则 / QuickJS / wasmi WASM + Ed25519 验签）。

use crate::FiraCore;
use fira_plugin_host::{
    decode_rule_import_bundle, encode_rule_share_code, internet_archive_public_domain_rule_json,
    is_kind_allowed_in_channel, is_manifest_allowed_in_channel, verify_manifest_signature,
    Capability, DistributionChannel, JsRuntime, Permissions, PluginKind, PluginManifest,
    PluginRuntime, RuleRuntime, RuleSpec, RuntimeKind, WasmRuntime,
};
use fira_types::{now_ms, CoreEvent, FiraError, LibraryScope, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};

/// 已安装插件摘要（暴露给 UI / FFI）。
#[derive(Debug, Clone, PartialEq, Eq)]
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
    /// 插件支持的能力名列表（如 `search`、`browse`、`stream`、`video`）。
    pub capabilities: Vec<String>,
    /// 声明的网络域名白名单。
    pub domains: Vec<String>,
    /// 是否携带且通过 Ed25519 清单签名校验。
    pub verified: bool,
    /// 安装时间戳（Unix 毫秒）。
    pub installed_at: i64,
    /// 若加载失败，记录错误信息（不影响其余插件和 App 启动）。
    pub load_error: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PluginMeta {
    enabled: bool,
    installed_at: i64,
}

struct LoadedPlugin {
    info: InstalledPluginInfo,
    dir: PathBuf,
    raw_manifest_json: String,
    runtime: Option<Arc<dyn PluginRuntime>>,
}

#[derive(Default)]
pub(crate) struct PluginHub {
    plugins: RwLock<BTreeMap<String, LoadedPlugin>>,
}

impl PluginHub {
    pub(crate) fn load_from_dir(plugins_dir: &Path) -> Self {
        let hub = Self::default();
        if let Ok(entries) = std::fs::read_dir(plugins_dir) {
            for entry in entries.flatten() {
                let dir = entry.path();
                if !dir.is_dir() || !dir.join("plugin.json").exists() {
                    continue;
                }
                match load_installed_plugin(&dir) {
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
        other => Err(FiraError::invalid(format!(
            "unknown plugin capability: {other}"
        ))),
    }
}

fn build_runtime(manifest: &PluginManifest, dir: &Path) -> Result<Option<Arc<dyn PluginRuntime>>> {
    let perms = Permissions::new(&manifest.permissions, &[]);
    match manifest.runtime {
        RuntimeKind::None => Ok(None),
        RuntimeKind::Rule => {
            let rule_value = if let Some(inline) = &manifest.rule {
                inline.clone()
            } else if let Some(entry) = &manifest.entry {
                let raw = std::fs::read_to_string(dir.join(entry))?;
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
            Ok(Some(Arc::new(rt)))
        }
        RuntimeKind::Js => {
            let entry = manifest
                .entry
                .as_deref()
                .ok_or_else(|| FiraError::invalid("JS plugin missing entry file"))?;
            let source = std::fs::read_to_string(dir.join(entry))?;
            let rt = JsRuntime::load(manifest.clone(), perms, &source)?;
            Ok(Some(Arc::new(rt)))
        }
        RuntimeKind::Wasm => {
            let entry = manifest
                .entry
                .as_deref()
                .ok_or_else(|| FiraError::invalid("WASM plugin missing entry file"))?;
            let bytes = std::fs::read(dir.join(entry))?;
            let rt = WasmRuntime::load(manifest.clone(), perms, &bytes)?;
            Ok(Some(Arc::new(rt)))
        }
    }
}

fn check_signature(raw_manifest_json: &str, manifest: &PluginManifest) -> bool {
    match (&manifest.signature, &manifest.public_key) {
        (Some(sig), Some(pk)) if !sig.trim().is_empty() && !pk.trim().is_empty() => {
            verify_manifest_signature(raw_manifest_json, sig, pk).is_ok()
        }
        _ => false,
    }
}

fn load_installed_plugin(dir: &Path) -> Result<LoadedPlugin> {
    let raw_manifest_json = std::fs::read_to_string(dir.join("plugin.json"))?;
    let manifest = PluginManifest::parse(&raw_manifest_json)?;
    let meta: PluginMeta = std::fs::read_to_string(dir.join("meta.json"))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(PluginMeta {
            enabled: true,
            installed_at: now_ms(),
        });

    let verified = check_signature(&raw_manifest_json, &manifest);
    let (runtime, capabilities, load_error) = if meta.enabled {
        match build_runtime(&manifest, dir) {
            Ok(Some(rt)) => {
                let caps = rt
                    .capabilities()
                    .iter()
                    .map(|c| capability_name(*c).to_string())
                    .collect();
                (Some(rt), caps, None)
            }
            Ok(None) => (None, Vec::new(), None),
            Err(err) => (None, Vec::new(), Some(err.to_string())),
        }
    } else {
        (None, Vec::new(), None)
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
        dir: dir.to_path_buf(),
        raw_manifest_json,
        runtime,
    })
}

fn copy_entry_if_present(src_dir: &Path, dst_dir: &Path, entry: Option<&str>) -> Result<()> {
    let Some(rel) = entry.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(());
    };
    if rel.contains("..") || Path::new(rel).is_absolute() {
        return Err(FiraError::invalid("plugin entry path must be relative"));
    }
    let src = src_dir.join(rel);
    if !src.exists() {
        return Err(FiraError::not_found(format!(
            "plugin entry file missing: {rel}"
        )));
    }
    let dst = dst_dir.join(rel);
    if let Some(parent) = dst.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::copy(src, dst)?;
    Ok(())
}

impl FiraCore {
    /// 插件安装根目录（`<data_dir>/plugins`）。
    pub fn plugins_dir(&self) -> PathBuf {
        self.data_dir.join("plugins")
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
                    .filter(
                        |loaded| match PluginManifest::parse(&loaded.raw_manifest_json) {
                            Ok(manifest) => is_manifest_allowed_in_channel(&manifest, channel),
                            Err(_) => match channel {
                                DistributionChannel::OpenSource => true,
                                DistributionChannel::AppStore => {
                                    loaded.info.runtime != "rule"
                                        && loaded.info.kinds.iter().all(|k| {
                                            PluginKind::parse(k).is_none_or(|pk| {
                                                is_kind_allowed_in_channel(pk, channel)
                                            })
                                        })
                                }
                            },
                        },
                    )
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

    /// 返回内置 100% 合规的公有领域示例规则 JSON（Internet Archive 公版经典电影，PRD 4.8）。
    pub fn builtin_public_domain_rule_json(&self) -> &'static str {
        internet_archive_public_domain_rule_json()
    }

    /// 从本地目录安装插件（需包含 `plugin.json` 及声明的入口文件）。
    pub fn plugin_install_dir(&self, source_dir: &Path) -> Result<InstalledPluginInfo> {
        let manifest_path = source_dir.join("plugin.json");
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
        copy_entry_if_present(source_dir, &target_dir, manifest.entry.as_deref())?;
        let meta = PluginMeta {
            enabled: true,
            installed_at: now_ms(),
        };
        std::fs::write(
            target_dir.join("meta.json"),
            serde_json::to_string_pretty(&meta)
                .map_err(|e| FiraError::internal(format!("serialize plugin meta: {e}")))?,
        )?;

        let loaded = load_installed_plugin(&target_dir)?;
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

    /// 导入声明式 JSON 规则或 `fira://rule/<base64url>` 分享码（支持单条或批量）。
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
            };
            std::fs::write(
                target_dir.join("meta.json"),
                serde_json::to_string_pretty(&meta)
                    .map_err(|e| FiraError::internal(format!("serialize plugin meta: {e}")))?,
            )?;
            let loaded = load_installed_plugin(&target_dir)?;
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

    /// 启用或禁用指定插件。
    pub fn plugin_set_enabled(
        &self,
        plugin_id: &str,
        enabled: bool,
    ) -> Result<InstalledPluginInfo> {
        let dir = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).map(|p| p.dir.clone()))
            .ok_or_else(|| FiraError::not_found(format!("plugin not found: {plugin_id}")))?;
        let installed_at = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).map(|p| p.info.installed_at))
            .unwrap_or_else(now_ms);
        let meta = PluginMeta {
            enabled,
            installed_at,
        };
        std::fs::write(
            dir.join("meta.json"),
            serde_json::to_string_pretty(&meta)
                .map_err(|e| FiraError::internal(format!("serialize plugin meta: {e}")))?,
        )?;
        let loaded = load_installed_plugin(&dir)?;
        let info = loaded.info.clone();
        if let Ok(mut map) = self.plugins.plugins.write() {
            map.insert(info.id.clone(), loaded);
        }
        Ok(info)
    }

    /// 卸载插件并删除磁盘目录。
    pub fn plugin_uninstall(&self, plugin_id: &str) -> Result<()> {
        let removed = self
            .plugins
            .plugins
            .write()
            .ok()
            .and_then(|mut m| m.remove(plugin_id));
        if let Some(plugin) = removed {
            let _ = std::fs::remove_dir_all(&plugin.dir);
        }
        Ok(())
    }

    /// 调用已启用插件的指定能力（如 `search` / `browse` / `stream` / `video`），返回 JSON 字符串。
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
                fira_types::ErrorCode::PermissionDenied,
                "official NSFW plugin is disabled",
            ));
        }
        let is_nsfw_plugin = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).map(|p| p.raw_manifest_json.clone()))
            .and_then(|raw| PluginManifest::parse(&raw).ok())
            .is_some_and(|manifest| manifest.nsfw);
        if is_nsfw_plugin && !self.is_official_nsfw_enabled().await {
            return Err(FiraError::new(
                fira_types::ErrorCode::PermissionDenied,
                "NSFW plugin invocation blocked while official NSFW plugin is disabled",
            ));
        }
        let cap = parse_capability(capability)?;
        let params: serde_json::Value = if params_json.trim().is_empty() {
            serde_json::json!({})
        } else {
            serde_json::from_str(params_json)
                .map_err(|e| FiraError::invalid(format!("invalid params JSON: {e}")))?
        };
        let rt = self
            .plugins
            .plugins
            .read()
            .ok()
            .and_then(|m| m.get(plugin_id).and_then(|p| p.runtime.clone()))
            .ok_or_else(|| {
                FiraError::not_found(format!("plugin not found or disabled: {plugin_id}"))
            })?;
        let out = rt.call(cap, params).await?;
        serde_json::to_string_pretty(&out)
            .map_err(|e| FiraError::internal(format!("format plugin output: {e}")))
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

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
                "apiVersion": "1.3",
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
        assert!(core
            .plugin_invoke("org.fira.test.echo", "search", r#"{"query":"Dune"}"#)
            .await
            .is_err());

        core.plugin_uninstall("org.fira.test.echo").unwrap();
        assert!(core.plugin_list().is_empty());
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
            "apiVersion": "1.3",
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
        let _ = std::fs::remove_dir_all(&dir);
    }
}
