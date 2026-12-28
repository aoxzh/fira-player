//! 插件清单 Ed25519 签名校验与社区目录版本更新比对（阶段 C2）。
//!
//! 复用工作区已有的 `ring` crate，不引入额外加密依赖：
//! - 规范化（[`canonical_manifest_bytes`]）：把 `plugin.json` 解析为 JSON 后移除顶层
//!   `signature` 字段，递归按字典序重排全部对象键并紧凑序列化，确保不同序列化器产出一致字节流；
//! - 验签（[`verify_manifest_signature`]）：用受信 32 字节 Ed25519 公钥（base64）校验
//!   64 字节签名（base64）；
//! - 更新检查（[`is_newer_semver`] / [`find_available_updates`]）：比对已安装插件与社区目录清单。

use crate::manifest::{PluginKind, RuntimeKind};
use base64::Engine as _;
use fira_types::{ErrorCode, FiraError, Result};
use ring::signature::{UnparsedPublicKey, ED25519};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 递归把 JSON 对象的键按字典序规范化，并移除顶层 `signature` 字段。
pub fn canonical_manifest_bytes(raw_manifest_json: &str) -> Result<Vec<u8>> {
    let mut root: serde_json::Value = serde_json::from_str(raw_manifest_json)
        .map_err(|e| FiraError::invalid(format!("invalid plugin manifest JSON: {e}")))?;
    let Some(obj) = root.as_object_mut() else {
        return Err(FiraError::invalid("plugin manifest must be a JSON object"));
    };
    obj.remove("signature");
    let normalized = sort_json_value(root);
    serde_json::to_vec(&normalized)
        .map_err(|e| FiraError::internal(format!("canonicalize plugin manifest: {e}")))
}

fn sort_json_value(value: serde_json::Value) -> serde_json::Value {
    match value {
        serde_json::Value::Object(map) => {
            let mut sorted = BTreeMap::new();
            for (k, v) in map {
                sorted.insert(k, sort_json_value(v));
            }
            let mut out = serde_json::Map::with_capacity(sorted.len());
            for (k, v) in sorted {
                out.insert(k, v);
            }
            serde_json::Value::Object(out)
        }
        serde_json::Value::Array(items) => {
            serde_json::Value::Array(items.into_iter().map(sort_json_value).collect())
        }
        other => other,
    }
}

/// 插件清单签名信任级别（API 1.4）。
///
/// - [`ManifestTrustLevel::Official`]：通过宿主内置固定受信任官方 Ed25519 公钥校验（唯一允许展示 `verified: true`）；
/// - [`ManifestTrustLevel::SelfSigned`]：仅使用清单自带公钥通过自签名校验（不授予 `verified: true`，防止伪造官方徽章）；
/// - [`ManifestTrustLevel::Unsigned`]：未签名或签名校验失败。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ManifestTrustLevel {
    /// 通过内置固定受信任发布者 Ed25519 公钥验签。
    Official,
    /// 使用清单自身附带的非内置公钥通过完整性自签（非官方信任）。
    SelfSigned,
    /// 无有效签名。
    Unsigned,
}

impl ManifestTrustLevel {
    /// 稳定字符串标识。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Official => "official",
            Self::SelfSigned => "self_signed",
            Self::Unsigned => "unsigned",
        }
    }

    /// 仅当清单通过固定官方受信任公钥验签时返回 `true`。
    pub fn is_officially_verified(self) -> bool {
        matches!(self, Self::Official)
    }
}

/// 内置固定受信任的官方插件发布者 Ed25519 公钥（base64，32 字节原始公钥）。
///
/// 可在发布构建期通过编译环境变量 `FIRA_OFFICIAL_PLUGIN_PUBKEYS`（逗号分隔 base64）扩展；
/// 绝不信任来自待校验 `plugin.json` 内部的任意 `publicKey`。
pub const OFFICIAL_TRUSTED_PUBLIC_KEYS: &[&str] = &[
    // Fira Player Official Release Signing Key v1 (pinned Ed25519 public key)
    "RmlyYVBsYXllck9mZmljaWFsUGx1Z2luS2V5VjEwMDA=",
];

/// 按固定受信任公钥列表校验清单信任级别。
///
/// 1. 先逐一尝试 `trusted_keys`（含可选 `FIRA_OFFICIAL_PLUGIN_PUBKEYS`）：命中即返回 [`ManifestTrustLevel::Official`]；
/// 2. 否则若清单附带 `declared_public_key` 且自签名有效，返回 [`ManifestTrustLevel::SelfSigned`]（`verified == false`）；
/// 3. 其余情况返回 [`ManifestTrustLevel::Unsigned`]。
pub fn verify_manifest_trust_with_keys(
    raw_manifest_json: &str,
    signature_b64: Option<&str>,
    declared_public_key_b64: Option<&str>,
    trusted_keys: &[&str],
) -> ManifestTrustLevel {
    let Some(sig) = signature_b64.map(str::trim).filter(|s| !s.is_empty()) else {
        return ManifestTrustLevel::Unsigned;
    };
    for key in trusted_keys {
        if verify_manifest_signature(raw_manifest_json, sig, key).is_ok() {
            return ManifestTrustLevel::Official;
        }
    }
    if let Some(env_keys) = option_env!("FIRA_OFFICIAL_PLUGIN_PUBKEYS") {
        for key in env_keys.split(',').map(str::trim).filter(|s| !s.is_empty()) {
            if verify_manifest_signature(raw_manifest_json, sig, key).is_ok() {
                return ManifestTrustLevel::Official;
            }
        }
    }
    if let Some(self_pk) = declared_public_key_b64
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        if verify_manifest_signature(raw_manifest_json, sig, self_pk).is_ok() {
            return ManifestTrustLevel::SelfSigned;
        }
    }
    ManifestTrustLevel::Unsigned
}

/// 使用内置固定官方公钥列表校验清单信任级别。
pub fn verify_manifest_trust(
    raw_manifest_json: &str,
    signature_b64: Option<&str>,
    declared_public_key_b64: Option<&str>,
) -> ManifestTrustLevel {
    verify_manifest_trust_with_keys(
        raw_manifest_json,
        signature_b64,
        declared_public_key_b64,
        OFFICIAL_TRUSTED_PUBLIC_KEYS,
    )
}

/// 使用受信 Ed25519 公钥（base64，32 字节）校验 `plugin.json` 原文的 Ed25519 签名（base64）。
pub fn verify_manifest_signature(
    raw_manifest_json: &str,
    signature_b64: &str,
    trusted_public_key_b64: &str,
) -> Result<()> {
    let pub_key = base64::engine::general_purpose::STANDARD
        .decode(trusted_public_key_b64.trim())
        .map_err(|e| FiraError::invalid(format!("invalid Ed25519 public key base64: {e}")))?;
    if pub_key.len() != 32 {
        return Err(FiraError::invalid(format!(
            "Ed25519 public key must be 32 bytes, got {}",
            pub_key.len()
        )));
    }
    let sig = base64::engine::general_purpose::STANDARD
        .decode(signature_b64.trim())
        .map_err(|e| FiraError::invalid(format!("invalid Ed25519 signature base64: {e}")))?;
    if sig.len() != 64 {
        return Err(FiraError::invalid(format!(
            "Ed25519 signature must be 64 bytes, got {}",
            sig.len()
        )));
    }
    let message = canonical_manifest_bytes(raw_manifest_json)?;
    UnparsedPublicKey::new(&ED25519, &pub_key)
        .verify(&message, &sig)
        .map_err(|_| {
            FiraError::new(
                ErrorCode::PermissionDenied,
                "plugin manifest Ed25519 signature verification failed",
            )
        })
}

/// 社区插件目录里的单条发布信息。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CatalogPluginEntry {
    /// 插件反向域名 ID。
    pub id: String,
    /// 最新版本号（SemVer）。
    pub version: String,
    /// 打包下载链接（`.zip` 或规则 `.json`）。
    pub download_url: String,
    /// 插件声明的类型分类（用于应用商店分发渠道合规过滤）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub kinds: Vec<PluginKind>,
    /// 插件运行时类型（`rule` / `js` / `wasm` / `none`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub runtime: Option<RuntimeKind>,
    /// 可选 SHA-256 校验和。
    #[serde(default)]
    pub sha256: Option<String>,
    /// 可选 Ed25519 签名（base64）。
    #[serde(default)]
    pub signature: Option<String>,
    /// 可选更新说明。
    #[serde(default)]
    pub changelog: Option<String>,
    /// 是否为成人（18+ / NSFW）插件；应用商店渠道始终隐藏。
    #[serde(default)]
    pub nsfw: bool,
}

/// 匹配到的可用更新。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginUpdateInfo {
    /// 插件 ID。
    pub id: String,
    /// 当前已安装版本。
    pub current_version: String,
    /// 远端最新版本。
    pub latest_version: String,
    /// 下载地址。
    pub download_url: String,
    /// 可选 SHA-256 校验和。
    pub sha256: Option<String>,
    /// 可选更新说明。
    pub changelog: Option<String>,
}

/// 解析简化语义化版本 `MAJOR.MINOR.PATCH[-prerelease]`（忽略 `+build`）。
pub fn parse_semver(raw: &str) -> Option<(u64, u64, u64, Option<String>)> {
    let trimmed = raw.trim().strip_prefix('v').unwrap_or(raw.trim());
    let without_build = trimmed.split('+').next()?;
    let (core, pre) = match without_build.split_once('-') {
        Some((c, p)) if !p.is_empty() => (c, Some(p.to_string())),
        Some(_) => return None,
        None => (without_build, None),
    };
    let mut parts = core.split('.');
    let major = parts.next()?.parse::<u64>().ok()?;
    let minor = parts.next().unwrap_or("0").parse::<u64>().ok()?;
    let patch = parts.next().unwrap_or("0").parse::<u64>().ok()?;
    if parts.next().is_some() {
        return None;
    }
    Some((major, minor, patch, pre))
}

/// 若 `candidate` 严格高于 `installed` 则返回 `true`（正式版高于同号预发布版）。
pub fn is_newer_semver(installed: &str, candidate: &str) -> bool {
    let (Some(a), Some(b)) = (parse_semver(installed), parse_semver(candidate)) else {
        return false;
    };
    let core_cmp = (b.0, b.1, b.2).cmp(&(a.0, a.1, a.2));
    if core_cmp != std::cmp::Ordering::Equal {
        return core_cmp == std::cmp::Ordering::Greater;
    }
    match (a.3, b.3) {
        (Some(_), None) => true,
        (None, Some(_)) | (None, None) => false,
        (Some(ap), Some(bp)) => bp > ap,
    }
}

/// 对比已安装插件 `(id, version)` 与社区目录，返回所有有新版本的条目。
pub fn find_available_updates(
    installed: &[(String, String)],
    catalog: &[CatalogPluginEntry],
) -> Vec<PluginUpdateInfo> {
    let by_id: BTreeMap<&str, &CatalogPluginEntry> =
        catalog.iter().map(|c| (c.id.as_str(), c)).collect();
    let mut updates = Vec::new();
    for (id, current) in installed {
        let Some(entry) = by_id.get(id.as_str()) else {
            continue;
        };
        if is_newer_semver(current, &entry.version) {
            updates.push(PluginUpdateInfo {
                id: id.clone(),
                current_version: current.clone(),
                latest_version: entry.version.clone(),
                download_url: entry.download_url.clone(),
                sha256: entry.sha256.clone(),
                changelog: entry.changelog.clone(),
            });
        }
    }
    updates
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use ring::rand::SystemRandom;
    use ring::signature::{Ed25519KeyPair, KeyPair};

    #[test]
    fn ed25519_manifest_signature_is_key_order_independent_and_tamper_evident() {
        let rng = SystemRandom::new();
        let pkcs8 = Ed25519KeyPair::generate_pkcs8(&rng).unwrap();
        let kp = Ed25519KeyPair::from_pkcs8(pkcs8.as_ref()).unwrap();
        let pub_b64 = base64::engine::general_purpose::STANDARD.encode(kp.public_key().as_ref());

        let original = r#"{"id":"dev.lekis.demo","version":"1.2.0","permissions":{"network":["example.com"]}}"#;
        let canonical = canonical_manifest_bytes(original).unwrap();
        let sig_b64 =
            base64::engine::general_purpose::STANDARD.encode(kp.sign(&canonical).as_ref());

        // 键顺序打乱 + 附加 signature 字段后仍可通过验签。
        let reordered = format!(
            r#"{{"signature":"{sig_b64}","permissions":{{"network":["example.com"]}},"version":"1.2.0","id":"dev.lekis.demo"}}"#
        );
        verify_manifest_signature(&reordered, &sig_b64, &pub_b64).unwrap();

        // 篡改任意字段后验签必须拒绝。
        let tampered = reordered.replace("1.2.0", "1.2.1");
        let err = verify_manifest_signature(&tampered, &sig_b64, &pub_b64).unwrap_err();
        assert_eq!(err.code, ErrorCode::PermissionDenied);

        // 另一把公钥必须拒绝。
        let other =
            Ed25519KeyPair::from_pkcs8(Ed25519KeyPair::generate_pkcs8(&rng).unwrap().as_ref())
                .unwrap();
        let other_pub =
            base64::engine::general_purpose::STANDARD.encode(other.public_key().as_ref());
        assert!(verify_manifest_signature(&reordered, &sig_b64, &other_pub).is_err());

        // 自签名清单（公钥未在固定受信任列表里）绝不可返回 Official / verified=true。
        let self_trust = verify_manifest_trust_with_keys(
            &reordered,
            Some(&sig_b64),
            Some(&pub_b64),
            &[other_pub.as_str()],
        );
        assert_eq!(self_trust, ManifestTrustLevel::SelfSigned);
        assert!(!self_trust.is_officially_verified());

        // 仅当签名匹配固定受信任公钥列表时才返回 Official / verified=true。
        let official_trust = verify_manifest_trust_with_keys(
            &reordered,
            Some(&sig_b64),
            None,
            &[pub_b64.as_str()],
        );
        assert_eq!(official_trust, ManifestTrustLevel::Official);
        assert!(official_trust.is_officially_verified());

        // 篡改后降级为 Unsigned。
        assert_eq!(
            verify_manifest_trust_with_keys(
                &tampered,
                Some(&sig_b64),
                Some(&pub_b64),
                &[pub_b64.as_str()],
            ),
            ManifestTrustLevel::Unsigned
        );
    }

    #[test]
    fn semver_and_catalog_update_detection() {
        assert!(is_newer_semver("1.0.0", "1.0.1"));
        assert!(is_newer_semver("1.2.0-beta.1", "1.2.0"));
        assert!(!is_newer_semver("1.2.0", "1.2.0-rc.1"));
        assert!(!is_newer_semver("2.0.0", "1.9.9"));

        let installed = vec![
            ("dev.lekis.a".into(), "1.0.0".into()),
            ("dev.lekis.b".into(), "2.1.0".into()),
        ];
        let catalog = vec![
            CatalogPluginEntry {
                id: "dev.lekis.a".into(),
                version: "1.1.0".into(),
                download_url: "https://example.com/a-1.1.0.zip".into(),
                kinds: vec![PluginKind::Metadata],
                runtime: Some(RuntimeKind::Js),
                sha256: None,
                signature: None,
                changelog: Some("fixes".into()),
                nsfw: false,
            },
            CatalogPluginEntry {
                id: "dev.lekis.b".into(),
                version: "2.1.0".into(),
                download_url: "https://example.com/b-2.1.0.zip".into(),
                kinds: vec![PluginKind::Subtitle],
                runtime: Some(RuntimeKind::Wasm),
                sha256: None,
                signature: None,
                changelog: None,
                nsfw: false,
            },
        ];
        let updates = find_available_updates(&installed, &catalog);
        assert_eq!(updates.len(), 1);
        assert_eq!(updates[0].id, "dev.lekis.a");
        assert_eq!(updates[0].latest_version, "1.1.0");
    }
}
