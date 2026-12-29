// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Official NSFW Metadata Plugin (`dev.fira.plugin.official-nsfw-metadata`) — Peach-Mitao + MHTI.
//!
//! **Strict Compliance & Default-OFF Rules**:
//! - Zero bundled streaming, piracy, or adult-website URLs.
//! - Disabled by default (`plugins.official_nsfw_enabled != "true"`).
//! - Enabling requires an explicit non-empty `disclaimer_accepted_version`.
//! - Always blocked in [`fira_plugin_host::DistributionChannel::AppStore`].
//! - Online NSFW lookups (TMDB R18 `include_adult=true`, custom MetaTube/MHTI endpoint) and vault
//!   queries are strictly gated behind `plugins.official_nsfw_enabled == "true"`.
//! - Local fanart right-half 47.2% poster cropping works smoothly on user's own local/NAS artwork.

use crate::enrich::CRED_TMDB_API_KEY;
use crate::plugins::InstalledPluginInfo;
use crate::FiraCore;
use fira_enrich::{
    ArtworkCache, EnrichMatch, TmdbClient, TmdbR18ProbeResult, DEFAULT_RIGHT_CROP_RATIO,
};
use fira_library::{
    hash_profile_pin, verify_profile_pin_hash, NsfwFacets, NsfwItemMetadata, NsfwLibraryFilter,
    NsfwMediaItem, NsfwMetadataUpdate,
};
use fira_plugin_host::manifest::{
    DeclaredPermissions, PlaybackMode, PluginKind, PluginManifest, RuntimeKind,
};
use fira_scanner::{parse_nsfw_filename_if_enabled, ParsedNsfwFilename};
use fira_types::{
    now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, MediaItemId, MediaKind, Result, SourceId,
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::net::IpAddr;
use std::path::Path;
use std::time::Duration;

/// 官方 NSFW 元数据插件的稳定反向域名 ID。
pub const OFFICIAL_NSFW_PLUGIN_ID: &str = "dev.fira.plugin.official-nsfw-metadata";

/// 官方 NSFW 插件总开关设置键（严格默认 `"false"`）。
pub const SETTING_NSFW_ENABLED: &str = "plugins.official_nsfw_enabled";

/// 用户已确认的 18+ 合规免责声明版本号设置键。
pub const SETTING_NSFW_DISCLAIMER_VERSION: &str = "plugins.official_nsfw_disclaimer_version";

/// 用户确认免责声明的时间戳（Unix 毫秒）。
pub const SETTING_NSFW_DISCLAIMER_ACCEPTED_AT: &str =
    "plugins.official_nsfw_disclaimer_accepted_at";

/// 可选 TMDB R18（`include_adult=true`）开关设置键（严格默认 `"false"`）。
pub const SETTING_NSFW_TMDB_R18: &str = "plugins.official_nsfw_tmdb_r18";

/// 可选用户自建 MetaTube / MHTI / Peach 兼容元数据后端基地址（默认空，无任何内置域名）。
pub const SETTING_NSFW_CUSTOM_ENDPOINT: &str = "plugins.official_nsfw_custom_endpoint";

/// 横版封面自动裁剪右侧 47.2% 竖版海报开关（默认 `"true"`）。
pub const SETTING_NSFW_AUTO_CROP_POSTER: &str = "plugins.official_nsfw_poster_crop";

/// 隐私模糊缩略图开关（默认 `"true"`）。
pub const SETTING_NSFW_BLUR_THUMBNAILS: &str = "plugins.official_nsfw_blur_locked";

/// 可选私有库 PIN 码加盐 SHA-256 哈希设置键（复用 `hash_profile_pin`）。
pub const SETTING_NSFW_PIN_HASH: &str = "plugins.official_nsfw_pin_hash";

/// 自定义元数据后端可选 Bearer Token 的系统钥匙串引用键（绝不落明文到 SQLite）。
pub const CRED_NSFW_ENDPOINT_TOKEN: &str = "enrich.nsfw_endpoint_token";

/// 官方 NSFW 插件的完整配置与状态快照。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwPluginConfig {
    /// 官方插件固定 ID（`dev.fira.plugin.official-nsfw-metadata`）。
    pub plugin_id: String,
    /// 插件总开关（严格默认 `false`）。
    pub enabled: bool,
    /// 已确认的免责声明版本（未确认时为 `None`）。
    pub disclaimer_accepted_version: Option<String>,
    /// 免责声明确认时间（Unix 毫秒）。
    pub disclaimer_accepted_at: Option<i64>,
    /// 是否启用 TMDB R18（`include_adult=true`，仅在插件启用时生效）。
    pub tmdb_r18_enabled: bool,
    /// 用户自定义的 MetaTube / MHTI 兼容 HTTP 元数据后端 URL（无内置地址）。
    pub custom_endpoint_url: Option<String>,
    /// 系统钥匙串中是否已配置自定义后端 Token（仅布尔值，不暴露明文）。
    pub has_custom_endpoint_token: bool,
    /// 是否默认启用右侧 47.2% 竖版海报裁剪。
    pub auto_crop_poster: bool,
    /// 是否启用隐私缩略图模糊模式。
    pub blur_thumbnails: bool,
    /// 是否已设置私有库访问 PIN 码。
    pub has_vault_pin: bool,
}

/// 来自用户自建 MetaTube / MHTI 兼容元数据后端的单条检索匹配结果。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct CustomNsfwMetadataMatch {
    /// 数据来源提供方标识（如 `custom` / `metatube` / `mhti`）。
    pub provider: String,
    /// 发行番号或条目编号。
    pub number: String,
    /// 作品主标题。
    pub title: String,
    /// 原标题（可选）。
    pub original_title: Option<String>,
    /// 剧情简介（可选）。
    pub summary: Option<String>,
    /// 发行日期（`YYYY-MM-DD`，可选）。
    pub release_date: Option<String>,
    /// 发行年份（可选）。
    pub year: Option<i32>,
    /// 评分（0–10，可选）。
    pub rating: Option<f32>,
    /// 工作室 / 发行商（可选）。
    pub studio: Option<String>,
    /// 制片商（可选）。
    pub maker: Option<String>,
    /// 厂牌（可选）。
    pub label: Option<String>,
    /// 所属系列（可选）。
    pub series: Option<String>,
    /// 出演者列表。
    pub actors: Vec<String>,
    /// 类型 / 标签列表。
    pub genres: Vec<String>,
    /// 竖版海报 / 缩略图 URL（可选）。
    pub thumb_url: Option<String>,
    /// 横版封面 / 背景图 URL（可选）。
    pub cover_url: Option<String>,
}

/// 构造官方 NSFW 元数据插件的标准清单描述符（`nsfw: true`，零内置网络域名）。
pub fn official_nsfw_plugin_manifest() -> PluginManifest {
    PluginManifest {
        native: None,
        compatibility: None,
        id: OFFICIAL_NSFW_PLUGIN_ID.to_string(),
        name: "Official NSFW Metadata (Peach + MHTI)".to_string(),
        version: "1.0.0".to_string(),
        api_version: "1.3".to_string(),
        min_app_version: "0.3.0".to_string(),
        runtime: RuntimeKind::None,
        entry: None,
        kinds: vec![PluginKind::Metadata, PluginKind::Artwork],
        playback: PlaybackMode::Stream,
        permissions: DeclaredPermissions::default(),
        settings: Vec::new(),
        locales: None,
        author: Some("Fira Player".to_string()),
        homepage: None,
        update_url: None,
        signature: None,
        public_key: None,
        rule: None,
        shaders: Vec::new(),
        nsfw: true,
    }
}

/// 构造面向 UI / 插件页展示的官方 NSFW 插件摘要信息。
pub fn official_nsfw_plugin_info(enabled: bool) -> InstalledPluginInfo {
    let manifest = official_nsfw_plugin_manifest();
    InstalledPluginInfo {
        id: manifest.id,
        name: manifest.name,
        version: manifest.version,
        author: manifest.author.unwrap_or_default(),
        homepage: manifest.homepage,
        kinds: manifest
            .kinds
            .into_iter()
            .map(|k| k.as_str().to_string())
            .collect(),
        runtime: manifest.runtime.as_str().to_string(),
        enabled,
        capabilities: vec!["metadata".to_string(), "artwork".to_string()],
        domains: Vec::new(),
        verified: true,
        installed_at: 0,
        load_error: None,
    }
}

/// 校验用户自建 MetaTube / MHTI 兼容 HTTP 元数据后端地址（SSRF 防护 + 协议约束）。
///
/// - 仅允许 `http://` 或 `https://`；
/// - 允许本机回环（`127.0.0.1` / `::1` / `localhost`）与局域网 NAS / 自建 HTTPS 服务；
/// - 拒绝云元数据链路本地地址（`169.254.0.0/16`、`fe80::/10`）、未指定地址（`0.0.0.0`/`::`）及嵌入 URL 用户名密码。
pub fn validate_custom_nsfw_endpoint_url(raw: &str) -> Result<url::Url> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("custom NSFW endpoint URL is empty"));
    }
    let parsed = url::Url::parse(trimmed)
        .map_err(|e| FiraError::invalid(format!("invalid custom endpoint URL: {e}")))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err(FiraError::invalid(
            "custom NSFW endpoint URL must use http:// or https://",
        ));
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(FiraError::invalid(
            "custom NSFW endpoint URL must not embed credentials; use the token field instead",
        ));
    }
    let Some(host) = parsed.host() else {
        return Err(FiraError::invalid("custom NSFW endpoint URL missing host"));
    };
    match host {
        url::Host::Ipv4(ip) => {
            if ip.is_unspecified() || ip.is_link_local() || ip.is_broadcast() || ip.is_multicast() {
                return Err(FiraError::invalid(format!(
                    "disallowed IPv4 target for custom NSFW endpoint: {ip}"
                )));
            }
        }
        url::Host::Ipv6(ip) => {
            if ip.is_unspecified() || ip.is_multicast() || is_ipv6_link_local(ip) {
                return Err(FiraError::invalid(format!(
                    "disallowed IPv6 target for custom NSFW endpoint: {ip}"
                )));
            }
        }
        url::Host::Domain(domain) => {
            let lower = domain.to_ascii_lowercase();
            if lower == "metadata.google.internal"
                || lower == "metadata"
                || lower.ends_with(".metadata.google.internal")
            {
                return Err(FiraError::invalid(
                    "cloud metadata hostnames are not permitted",
                ));
            }
            if let Ok(ip) = lower.parse::<IpAddr>() {
                match ip {
                    IpAddr::V4(v4) if v4.is_link_local() || v4.is_unspecified() => {
                        return Err(FiraError::invalid("disallowed IPv4 host"));
                    }
                    IpAddr::V6(v6) if v6.is_unspecified() || is_ipv6_link_local(v6) => {
                        return Err(FiraError::invalid("disallowed IPv6 host"));
                    }
                    _ => {}
                }
            }
        }
    }
    Ok(parsed)
}

fn is_ipv6_link_local(ip: std::net::Ipv6Addr) -> bool {
    (ip.segments()[0] & 0xffc0) == 0xfe80
}

impl FiraCore {
    /// 返回官方 NSFW 元数据插件当前是否已显式启用（严格默认 `false`，且在 `AppStore` 渠道下始终为 `false`）。
    pub async fn is_official_nsfw_enabled(&self) -> bool {
        if self.effective_distribution_channel().await
            == fira_plugin_host::DistributionChannel::AppStore
        {
            return false;
        }
        self.library
            .get_setting(SETTING_NSFW_ENABLED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("true"))
    }

    /// 返回当前是否允许 TMDB R18（必须同时启用官方 NSFW 插件与 TMDB R18 子开关）。
    pub async fn is_tmdb_r18_allowed(&self) -> bool {
        if !self.is_official_nsfw_enabled().await {
            return false;
        }
        self.library
            .get_setting(SETTING_NSFW_TMDB_R18.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("true"))
    }

    /// 读取官方 NSFW 插件的完整配置快照。
    pub async fn get_nsfw_plugin_config(&self) -> Result<NsfwPluginConfig> {
        let enabled = self.is_official_nsfw_enabled().await;
        let disclaimer_accepted_version = self
            .library
            .get_setting(SETTING_NSFW_DISCLAIMER_VERSION.to_string())
            .await?
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let disclaimer_accepted_at = self
            .library
            .get_setting(SETTING_NSFW_DISCLAIMER_ACCEPTED_AT.to_string())
            .await?
            .and_then(|s| s.trim().parse::<i64>().ok())
            .filter(|&ts| ts > 0);
        let tmdb_r18_enabled = self
            .library
            .get_setting(SETTING_NSFW_TMDB_R18.to_string())
            .await?
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("true"));
        let custom_endpoint_url = self
            .library
            .get_setting(SETTING_NSFW_CUSTOM_ENDPOINT.to_string())
            .await?
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let auto_crop_poster = self
            .library
            .get_setting(SETTING_NSFW_AUTO_CROP_POSTER.to_string())
            .await?
            .is_none_or(|v| !v.trim().eq_ignore_ascii_case("false"));
        let blur_thumbnails = self
            .library
            .get_setting(SETTING_NSFW_BLUR_THUMBNAILS.to_string())
            .await?
            .is_none_or(|v| !v.trim().eq_ignore_ascii_case("false"));
        let has_vault_pin = self
            .library
            .get_setting(SETTING_NSFW_PIN_HASH.to_string())
            .await?
            .is_some_and(|v| !v.trim().is_empty());
        let has_custom_endpoint_token = self
            .credentials
            .as_ref()
            .and_then(|c| c.get(CRED_NSFW_ENDPOINT_TOKEN))
            .is_some_and(|v| !v.trim().is_empty());

        Ok(NsfwPluginConfig {
            plugin_id: OFFICIAL_NSFW_PLUGIN_ID.to_string(),
            enabled,
            disclaimer_accepted_version,
            disclaimer_accepted_at,
            tmdb_r18_enabled,
            custom_endpoint_url,
            has_custom_endpoint_token,
            auto_crop_poster,
            blur_thumbnails,
            has_vault_pin,
        })
    }

    /// 启用或禁用官方 NSFW 元数据插件。
    ///
    /// **严格合规门禁**：
    /// - 在 [`fira_plugin_host::DistributionChannel::AppStore`] 渠道下强制拒绝启用；
    /// - 启用（`enabled == true`）时必须传入非空 `disclaimer_accepted_version`，
    ///   否则直接拒绝并保持关闭状态。
    pub async fn set_nsfw_plugin_enabled(
        &self,
        enabled: bool,
        disclaimer_accepted_version: Option<String>,
    ) -> Result<NsfwPluginConfig> {
        let channel = self.effective_distribution_channel().await;
        self.set_nsfw_plugin_enabled_for_channel(enabled, disclaimer_accepted_version, channel)
            .await
    }

    /// 显式按给定分发渠道启用或禁用官方 NSFW 元数据插件（`AppStore` 渠道永远禁止启用）。
    pub async fn set_nsfw_plugin_enabled_for_channel(
        &self,
        enabled: bool,
        disclaimer_accepted_version: Option<String>,
        channel: fira_plugin_host::DistributionChannel,
    ) -> Result<NsfwPluginConfig> {
        if enabled {
            if channel == fira_plugin_host::DistributionChannel::AppStore {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "official NSFW plugin cannot be enabled in App Store distribution channel",
                ));
            }
            let version = disclaimer_accepted_version
                .as_deref()
                .map(str::trim)
                .filter(|v| !v.is_empty())
                .ok_or_else(|| {
                    FiraError::invalid(
                        "enabling the official NSFW plugin requires explicit acceptance of the 18+ compliance disclaimer",
                    )
                })?;
            self.library
                .set_setting(
                    SETTING_NSFW_DISCLAIMER_VERSION.to_string(),
                    version.to_string(),
                )
                .await?;
            self.library
                .set_setting(
                    SETTING_NSFW_DISCLAIMER_ACCEPTED_AT.to_string(),
                    now_ms().to_string(),
                )
                .await?;
            self.library
                .set_setting(SETTING_NSFW_ENABLED.to_string(), "true".to_string())
                .await?;
        } else {
            self.library
                .set_setting(SETTING_NSFW_ENABLED.to_string(), "false".to_string())
                .await?;
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        self.get_nsfw_plugin_config().await
    }

    /// 更新官方 NSFW 插件的子配置（TMDB R18、自定义后端 URL、自动右侧裁剪海报、隐私模糊开关）。
    pub async fn update_nsfw_plugin_config(
        &self,
        tmdb_r18: bool,
        custom_endpoint_url: Option<String>,
        auto_crop_poster: bool,
        blur_thumbnails: bool,
    ) -> Result<NsfwPluginConfig> {
        let cleaned_url = match custom_endpoint_url
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(raw) => {
                let parsed = validate_custom_nsfw_endpoint_url(raw)?;
                Some(parsed.to_string().trim_end_matches('/').to_string())
            }
            None => None,
        };

        self.library
            .set_setting(
                SETTING_NSFW_TMDB_R18.to_string(),
                if tmdb_r18 { "true" } else { "false" }.to_string(),
            )
            .await?;
        match cleaned_url {
            Some(url) => {
                self.library
                    .set_setting(SETTING_NSFW_CUSTOM_ENDPOINT.to_string(), url)
                    .await?;
            }
            None => {
                self.library
                    .delete_setting(SETTING_NSFW_CUSTOM_ENDPOINT.to_string())
                    .await?;
            }
        }
        self.library
            .set_setting(
                SETTING_NSFW_AUTO_CROP_POSTER.to_string(),
                if auto_crop_poster { "true" } else { "false" }.to_string(),
            )
            .await?;
        self.library
            .set_setting(
                SETTING_NSFW_BLUR_THUMBNAILS.to_string(),
                if blur_thumbnails { "true" } else { "false" }.to_string(),
            )
            .await?;

        self.get_nsfw_plugin_config().await
    }

    /// 设置或清除自定义 NSFW 元数据后端的可选 Bearer Token（仅保存在系统加密钥匙串）。
    pub fn set_nsfw_custom_endpoint_token(&self, token: Option<&str>) -> Result<()> {
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::invalid("credential store unavailable"))?;
        match token.map(str::trim).filter(|s| !s.is_empty()) {
            Some(secret) => store.set(CRED_NSFW_ENDPOINT_TOKEN, secret),
            None => store.delete(CRED_NSFW_ENDPOINT_TOKEN),
        }
    }

    /// 设置或清除私有库 PIN 码（复用 `fira_library::hash_profile_pin` 加盐 SHA-256）；返回设置后是否已启用 PIN。
    pub async fn set_nsfw_vault_pin(&self, pin: Option<String>) -> Result<bool> {
        let cleaned = pin
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        match cleaned {
            Some(raw_pin) => {
                let hash = hash_profile_pin(&raw_pin)?;
                self.library
                    .set_setting(SETTING_NSFW_PIN_HASH.to_string(), hash)
                    .await?;
                Ok(true)
            }
            None => {
                self.library
                    .delete_setting(SETTING_NSFW_PIN_HASH.to_string())
                    .await?;
                Ok(false)
            }
        }
    }

    /// 校验私有库 PIN 码；若未设置 PIN 则返回 `true`。
    pub async fn verify_nsfw_vault_pin(&self, pin: &str) -> Result<bool> {
        let stored = self
            .library
            .get_setting(SETTING_NSFW_PIN_HASH.to_string())
            .await?
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let Some(hash) = stored else {
            return Ok(true);
        };
        Ok(verify_profile_pin_hash(pin.trim(), &hash))
    }

    /// 按官方 NSFW 插件开关门禁查询私有 NSFW 资料库；插件关闭时严格返回空列表。
    pub async fn list_nsfw_media(&self, filter: NsfwLibraryFilter) -> Result<Vec<NsfwMediaItem>> {
        if !self.is_official_nsfw_enabled().await {
            return Ok(Vec::new());
        }
        self.library.list_nsfw_media(filter).await
    }

    /// 按官方 NSFW 插件开关门禁读取私有库分面统计；插件关闭时严格返回空统计。
    pub async fn list_nsfw_facets(&self) -> Result<NsfwFacets> {
        if !self.is_official_nsfw_enabled().await {
            return Ok(NsfwFacets::default());
        }
        self.library.list_nsfw_facets().await
    }

    /// 读取单条媒体的 NSFW 元数据；插件关闭时返回 `None`。
    pub async fn get_nsfw_item_metadata(
        &self,
        item_id: MediaItemId,
    ) -> Result<Option<NsfwItemMetadata>> {
        if !self.is_official_nsfw_enabled().await {
            return Ok(None);
        }
        let meta = self.library.get_nsfw_item_metadata(item_id).await?;
        Ok(Some(meta))
    }

    /// 将单条媒体条目移入或移出私有 NSFW 资料库。
    pub async fn set_item_nsfw(&self, item_id: MediaItemId, is_nsfw: bool) -> Result<()> {
        self.library.set_item_nsfw(item_id, is_nsfw).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 将整个媒体源及其下已入库条目移入或移出私有 NSFW 资料库，返回受影响的媒体条目数量。
    pub async fn set_source_nsfw(&self, source_id: SourceId, is_nsfw: bool) -> Result<u64> {
        let affected = self.library.set_source_nsfw(source_id, is_nsfw).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(affected)
    }

    /// 读取媒体源是否标记为私有 NSFW 源。
    pub async fn get_source_nsfw(&self, source_id: SourceId) -> Result<bool> {
        self.library.get_source_nsfw(source_id).await
    }

    /// 严格受插件开关保护的 Peach / MHTI 文件名解析辅助方法（插件关闭时返回 `None`）。
    pub async fn parse_nsfw_filename_for_plugin(
        &self,
        filename: &str,
        parent_dir: Option<&str>,
    ) -> Option<ParsedNsfwFilename> {
        let enabled = self.is_official_nsfw_enabled().await;
        parse_nsfw_filename_if_enabled(enabled, filename, parent_dir)
    }

    /// 从条目的本地横版剧照 / `fanart.jpg` 裁剪右侧 47.2% 竖版海报，写入 WebP 缓存并更新 `poster_path`。
    ///
    /// 属于用户本机/NAS 个人文件的常规本地元数据与封面处理能力。
    pub async fn crop_nsfw_poster_from_fanart(
        &self,
        item_id: MediaItemId,
        width_ratio: Option<f32>,
    ) -> Result<String> {
        let detail = self.library.get_media_detail(item_id).await?;
        let ratio = width_ratio.unwrap_or(DEFAULT_RIGHT_CROP_RATIO);
        let cache = ArtworkCache::new(self.data_dir.join("artwork"))?;

        let raw_bytes = self
            .load_fanart_bytes_for_crop(&detail)
            .await?
            .ok_or_else(|| {
                FiraError::not_found("no local backdrop/fanart image available to crop poster")
            })?;

        let cropped_path = cache.store_right_crop_bytes(raw_bytes, ratio).await?;
        let cropped_str = cropped_path.to_string_lossy().to_string();
        self.library
            .update_item_poster_path(item_id, cropped_str.clone())
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(cropped_str)
    }

    async fn load_fanart_bytes_for_crop(
        &self,
        detail: &fira_library::MediaItemDetail,
    ) -> Result<Option<Vec<u8>>> {
        // 1. 优先尝试已有本地缓存或本地路径的 backdrop_path / poster_path
        for candidate in [
            detail.summary.backdrop_path.as_deref(),
            detail.summary.poster_path.as_deref(),
        ]
        .into_iter()
        .flatten()
        {
            let trimmed = candidate.trim();
            if trimmed.is_empty() {
                continue;
            }
            if Path::new(trimmed).is_file() {
                let bytes = tokio::fs::read(trimmed).await?;
                if !bytes.is_empty() {
                    return Ok(Some(bytes));
                }
            }
            if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
                if let Ok(parsed) = crate::ssrf::validate_outbound_url(
                    trimmed,
                    crate::ssrf::OutboundUrlPolicy::PublicHttpOrHttps,
                ) {
                    let client = crate::ssrf::build_no_redirect_client(
                        Duration::from_secs(12),
                        Duration::from_secs(5),
                        None,
                    )?;
                    let (status, bytes) = crate::ssrf::fetch_bytes_guarded(
                        &client,
                        &parsed,
                        crate::ssrf::OutboundUrlPolicy::PublicHttpOrHttps,
                        &[],
                        crate::MAX_SIDECAR_ARTWORK_BYTES as usize,
                        Duration::from_secs(12),
                    )
                    .await?;
                    if status.is_success() && !bytes.is_empty() {
                        return Ok(Some(bytes));
                    }
                }
            }
        }

        // 2. 回退：若条目关联了文件系统媒体源，尝试读取同目录 `fanart.jpg` / `backdrop.jpg`
        if let (Some(source_id), Some(file_path)) = (detail.source_id, detail.file_path.as_deref())
        {
            if let Ok(source) = self.library.get_source(source_id).await {
                if source.config.kind.is_filesystem() {
                    if let Ok(vfs) = self.vfs_for_source(&source.config) {
                        let parent = file_path.rsplit_once('/').map(|(dir, _)| dir).unwrap_or("");
                        for name in ["fanart.jpg", "fanart.png", "fanart.webp", "backdrop.jpg"] {
                            let rel = if parent.is_empty() {
                                name.to_string()
                            } else {
                                format!("{parent}/{name}")
                            };
                            if let Some(vp) = fira_vfs::VfsPath::parse(&rel) {
                                if let Ok(bytes) = vfs
                                    .read_range(&vp, 0..crate::MAX_SIDECAR_ARTWORK_BYTES)
                                    .await
                                {
                                    if !bytes.is_empty() {
                                        return Ok(Some(bytes.to_vec()));
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Ok(None)
    }

    /// 诊断当前 TMDB 凭据的 R18（`include_adult=true`）可见性（严格要求插件与 TMDB R18 双开启）。
    pub async fn test_tmdb_r18_visibility(&self) -> Result<TmdbR18ProbeResult> {
        if !self.is_tmdb_r18_allowed().await {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "Official NSFW plugin and TMDB R18 mode must both be enabled",
            ));
        }
        let tmdb_key = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(CRED_TMDB_API_KEY))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let client = TmdbClient::new(tmdb_key)?;
        client.test_r18_visibility().await
    }

    /// 使用 TMDB `include_adult=true` 检索 R18 条目（严格要求插件与 TMDB R18 双开启）。
    pub async fn search_tmdb_r18(
        &self,
        kind: MediaKind,
        query: &str,
        year: Option<i32>,
    ) -> Result<Vec<EnrichMatch>> {
        if !self.is_tmdb_r18_allowed().await {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "Official NSFW plugin and TMDB R18 mode must both be enabled",
            ));
        }
        let tmdb_key = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(CRED_TMDB_API_KEY))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let client = TmdbClient::new(tmdb_key)?;
        client.search_with_options(kind, query, year, true).await
    }

    /// 向用户自建 MetaTube / MHTI / Peach 兼容元数据后端检索指定番号或关键词。
    ///
    /// - 严格受 `plugins.official_nsfw_enabled == "true"` 门禁保护；
    /// - 绝不内置任何外部域名；仅请求用户配置的 `custom_endpoint_url`。
    pub async fn fetch_custom_nsfw_metadata(
        &self,
        code: &str,
    ) -> Result<Vec<CustomNsfwMetadataMatch>> {
        if !self.is_official_nsfw_enabled().await {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "Official NSFW plugin is disabled",
            ));
        }
        let query = code.trim();
        if query.is_empty() {
            return Ok(Vec::new());
        }
        let endpoint = self
            .library
            .get_setting(SETTING_NSFW_CUSTOM_ENDPOINT.to_string())
            .await?
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .ok_or_else(|| {
                FiraError::invalid(
                    "custom NSFW metadata endpoint URL is not configured in plugin settings",
                )
            })?;
        let base_url = validate_custom_nsfw_endpoint_url(&endpoint)?;
        let base_str = base_url.as_str().trim_end_matches('/');
        let mut search_url = url::Url::parse(&format!("{base_str}/v1/movies/search"))
            .map_err(|e| FiraError::invalid(format!("invalid custom search URL: {e}")))?;
        search_url.query_pairs_mut().append_pair("q", query);

        let client = crate::ssrf::build_no_redirect_client(
            Duration::from_secs(10),
            Duration::from_secs(5),
            None,
        )?;

        let mut headers = Vec::new();
        if let Some(token) = self
            .credentials
            .as_ref()
            .and_then(|c| c.get(CRED_NSFW_ENDPOINT_TOKEN))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
        {
            headers.push(("Authorization".to_string(), format!("Bearer {token}")));
        }

        let (status, body_bytes) = crate::ssrf::fetch_bytes_guarded(
            &client,
            &search_url,
            crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
            &headers,
            4 * 1024 * 1024,
            Duration::from_secs(10),
        )
        .await?;
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let err_code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                err_code,
                format!(
                    "custom NSFW metadata endpoint returned HTTP {}",
                    status.as_u16()
                ),
            ));
        }

        let payload: Value = serde_json::from_slice(&body_bytes).map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to decode custom NSFW metadata JSON: {e}"),
            )
        })?;
        Ok(parse_custom_endpoint_payload(&payload, query))
    }

    /// 扫描 NSFW 源后的辅助解析：仅当官方 NSFW 插件已启用时，对刚入库的私有库条目补全 Peach 番号与 MHTI/OVA 标签。
    pub(crate) async fn apply_nsfw_filename_parsing_for_source(&self, source_id: SourceId) {
        if !self.is_official_nsfw_enabled().await {
            return;
        }
        let Ok(true) = self.library.get_source_nsfw(source_id).await else {
            return;
        };
        let Ok(items) = self
            .library
            .list_nsfw_media(NsfwLibraryFilter {
                limit: 1000,
                ..NsfwLibraryFilter::default()
            })
            .await
        else {
            return;
        };

        for item in items {
            let Ok(detail) = self.library.get_media_detail(item.summary.id).await else {
                continue;
            };
            if detail.source_id != Some(source_id) {
                continue;
            }
            let Some(ref path) = detail.file_path else {
                continue;
            };
            let (parent_dir, file_name) = match path.rsplit_once('/') {
                Some((dir, name)) => (dir.rsplit('/').next(), name),
                None => (None, path.as_str()),
            };
            let Some(parsed) = parse_nsfw_filename_if_enabled(true, file_name, parent_dir) else {
                continue;
            };
            let mut merged_tags = item.tags.clone();
            merged_tags.subtitled_c |= parsed.tags.subtitled_c;
            merged_tags.uncensored_u |= parsed.tags.uncensored_u;
            merged_tags.vr |= parsed.tags.vr;
            merged_tags.four_k |= parsed.tags.four_k;
            merged_tags.leak |= parsed.tags.leak;
            if merged_tags.part_index.is_none() {
                merged_tags.part_index = parsed.tags.part_index;
            }
            if merged_tags.subkind == fira_types::NsfwSubKind::Other {
                merged_tags.subkind = parsed.subkind;
            }
            let _ = self
                .library
                .upsert_nsfw_item_metadata(
                    item.summary.id,
                    NsfwMetadataUpdate {
                        is_nsfw: Some(true),
                        release_code: item.release_code.or(parsed.release_code),
                        studio_name: item.studio_name,
                        series_name: item.series_name,
                        tags: Some(merged_tags),
                    },
                )
                .await;
        }
    }
}

fn parse_custom_endpoint_payload(
    payload: &Value,
    fallback_code: &str,
) -> Vec<CustomNsfwMetadataMatch> {
    let list_opt = payload
        .as_array()
        .or_else(|| payload.get("data").and_then(Value::as_array))
        .or_else(|| payload.get("results").and_then(Value::as_array))
        .or_else(|| payload.get("items").and_then(Value::as_array));

    let entries: Vec<&Value> = if let Some(arr) = list_opt {
        arr.iter().collect()
    } else if payload.is_object()
        && (payload.get("title").is_some() || payload.get("number").is_some())
    {
        vec![payload]
    } else if let Some(obj) = payload.get("data").filter(|v| v.is_object()) {
        vec![obj]
    } else {
        return Vec::new();
    };

    let mut out = Vec::with_capacity(entries.len());
    for entry in entries {
        let Some(obj) = entry.as_object() else {
            continue;
        };
        let number = json_str(obj, &["number", "num", "code", "id"])
            .unwrap_or_else(|| fallback_code.to_string());
        let title = json_str(obj, &["title", "name"]).unwrap_or_else(|| number.clone());
        let release_date = json_str(obj, &["release_date", "premiered", "date"]);
        let year = obj
            .get("year")
            .and_then(Value::as_i64)
            .map(|y| y as i32)
            .or_else(|| {
                release_date
                    .as_deref()
                    .and_then(|d| d.get(0..4))
                    .and_then(|y| y.parse::<i32>().ok())
            });
        let rating = obj
            .get("score")
            .or_else(|| obj.get("rating"))
            .and_then(Value::as_f64)
            .filter(|v| v.is_finite() && *v > 0.0)
            .map(|v| (v as f32).clamp(0.0, 10.0));

        out.push(CustomNsfwMetadataMatch {
            provider: json_str(obj, &["provider", "source"]).unwrap_or_else(|| "custom".into()),
            number,
            title,
            original_title: json_str(obj, &["original_title", "originaltitle"]),
            summary: json_str(obj, &["summary", "plot", "overview"]),
            release_date,
            year,
            rating,
            studio: json_str(obj, &["studio", "publisher"]),
            maker: json_str(obj, &["maker"]),
            label: json_str(obj, &["label"]),
            series: json_str(obj, &["series", "set"]),
            actors: json_str_list(obj, &["actors", "actresses", "performers"]),
            genres: json_str_list(obj, &["genres", "tags"]),
            thumb_url: json_str(obj, &["thumb_url", "poster_url", "thumb", "poster"]),
            cover_url: json_str(obj, &["cover_url", "big_cover_url", "fanart_url", "cover"]),
        });
    }
    out
}

fn json_str(obj: &serde_json::Map<String, Value>, keys: &[&str]) -> Option<String> {
    for key in keys {
        if let Some(s) = obj
            .get(*key)
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            return Some(s.to_string());
        }
    }
    None
}

fn json_str_list(obj: &serde_json::Map<String, Value>, keys: &[&str]) -> Vec<String> {
    for key in keys {
        if let Some(arr) = obj.get(*key).and_then(Value::as_array) {
            let mut out = Vec::new();
            for v in arr {
                if let Some(s) = v.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                    out.push(s.to_string());
                } else if let Some(s) = v
                    .get("name")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    out.push(s.to_string());
                }
            }
            if !out.is_empty() {
                return out;
            }
        }
    }
    Vec::new()
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_plugin_host::{is_manifest_allowed_in_channel, DistributionChannel};
    use fira_types::{SourceConfig, SourceKind};
    use std::collections::BTreeMap;
    use std::sync::atomic::{AtomicU64, Ordering};

    /// Pure-Rust valid uncompressed PNG builder (zero extra dev-dependency in fira-core).
    fn sample_landscape_png(width: u32, height: u32) -> Vec<u8> {
        fn crc32(bytes: &[u8]) -> u32 {
            let mut crc: u32 = 0xFFFF_FFFF;
            for &b in bytes {
                crc ^= u32::from(b);
                for _ in 0..8 {
                    let mask = (crc & 1).wrapping_neg();
                    crc = (crc >> 1) ^ (0xEDB8_8320 & mask);
                }
            }
            !crc
        }
        fn adler32(bytes: &[u8]) -> u32 {
            const MOD: u32 = 65_521;
            let (mut s1, mut s2) = (1u32, 0u32);
            for &b in bytes {
                s1 = (s1 + u32::from(b)) % MOD;
                s2 = (s2 + s1) % MOD;
            }
            (s2 << 16) | s1
        }
        fn push_chunk(out: &mut Vec<u8>, tag: &[u8; 4], data: &[u8]) {
            out.extend_from_slice(&(data.len() as u32).to_be_bytes());
            let start = out.len();
            out.extend_from_slice(tag);
            out.extend_from_slice(data);
            let crc = crc32(&out[start..]);
            out.extend_from_slice(&crc.to_be_bytes());
        }

        let mut raw = Vec::with_capacity((height * (1 + width * 3)) as usize);
        for _y in 0..height {
            raw.push(0); // filter type None
            for x in 0..width {
                if x < 422 {
                    raw.extend_from_slice(&[220, 20, 20]);
                } else {
                    raw.extend_from_slice(&[20, 200, 40]);
                }
            }
        }
        let mut zlib = Vec::with_capacity(raw.len() + 64);
        zlib.extend_from_slice(&[0x78, 0x01]);
        let chunks: Vec<&[u8]> = raw.chunks(65_535).collect();
        for (idx, chunk) in chunks.iter().enumerate() {
            let is_last = idx + 1 == chunks.len();
            zlib.push(if is_last { 0x01 } else { 0x00 });
            let len = chunk.len() as u16;
            zlib.extend_from_slice(&len.to_le_bytes());
            zlib.extend_from_slice(&(!len).to_le_bytes());
            zlib.extend_from_slice(chunk);
        }
        zlib.extend_from_slice(&adler32(&raw).to_be_bytes());

        let mut png = Vec::new();
        png.extend_from_slice(&[137, 80, 78, 71, 13, 10, 26, 10]);
        let mut ihdr = Vec::with_capacity(13);
        ihdr.extend_from_slice(&width.to_be_bytes());
        ihdr.extend_from_slice(&height.to_be_bytes());
        ihdr.extend_from_slice(&[8, 2, 0, 0, 0]); // 8-bit RGB
        push_chunk(&mut png, b"IHDR", &ihdr);
        push_chunk(&mut png, b"IDAT", &zlib);
        push_chunk(&mut png, b"IEND", &[]);
        png
    }

    fn read_vp8l_dimensions(webp: &[u8]) -> Option<(u32, u32)> {
        if webp.len() < 25 || &webp[0..4] != b"RIFF" || &webp[8..12] != b"WEBP" {
            return None;
        }
        if &webp[12..16] != b"VP8L" || webp[20] != 0x2F {
            return None;
        }
        let bits = u32::from_le_bytes([webp[21], webp[22], webp[23], webp[24]]);
        let w = (bits & 0x3FFF) + 1;
        let h = ((bits >> 14) & 0x3FFF) + 1;
        Some((w, h))
    }

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        static SEQ: AtomicU64 = AtomicU64::new(0);
        let n = SEQ.fetch_add(1, Ordering::Relaxed);
        std::env::temp_dir().join(format!("fira_nsfw_plugin_{tag}_{}_{n}", std::process::id()))
    }

    #[tokio::test]
    async fn default_off_disclaimer_gate_pin_and_appstore_rejection() {
        let dir = temp_dir("gate");
        let _ = std::fs::remove_dir_all(&dir);
        let core = FiraCore::open(&dir, None).await.expect("open core");

        // 1. Default OFF
        let cfg = core.get_nsfw_plugin_config().await.expect("get cfg");
        assert!(!cfg.enabled);
        assert!(!cfg.tmdb_r18_enabled);
        assert!(!cfg.has_vault_pin);
        assert!(cfg.custom_endpoint_url.is_none());
        assert!(core
            .parse_nsfw_filename_for_plugin("SSIS-123-UC.mp4", None)
            .await
            .is_none());
        assert!(core.fetch_custom_nsfw_metadata("SSIS-123").await.is_err());
        assert!(core.test_tmdb_r18_visibility().await.is_err());

        // 2. AppStore channel ALWAYS rejects official NSFW manifest
        let manifest = official_nsfw_plugin_manifest();
        assert!(manifest.nsfw);
        assert!(!is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::AppStore
        ));
        assert!(is_manifest_allowed_in_channel(
            &manifest,
            DistributionChannel::OpenSource
        ));
        let appstore_plugins = core
            .list_plugins_for_channel_with_official(DistributionChannel::AppStore)
            .await;
        assert!(!appstore_plugins
            .iter()
            .any(|p| p.id == OFFICIAL_NSFW_PLUGIN_ID));
        let oss_plugins = core
            .list_plugins_for_channel_with_official(DistributionChannel::OpenSource)
            .await;
        assert!(oss_plugins
            .iter()
            .any(|p| p.id == OFFICIAL_NSFW_PLUGIN_ID && !p.enabled));

        // 3. Disclaimer acceptance gate rejects missing/empty version
        assert!(core.set_nsfw_plugin_enabled(true, None).await.is_err());
        assert!(core
            .set_nsfw_plugin_enabled(true, Some("   ".into()))
            .await
            .is_err());
        assert!(!core.is_official_nsfw_enabled().await);

        // 4. Enabling with valid disclaimer version succeeds
        let enabled_cfg = core
            .set_nsfw_plugin_enabled(true, Some("1.0".into()))
            .await
            .expect("enable with disclaimer");
        assert!(enabled_cfg.enabled);
        assert_eq!(
            enabled_cfg.disclaimer_accepted_version.as_deref(),
            Some("1.0")
        );
        assert!(enabled_cfg.disclaimer_accepted_at.is_some());
        assert!(core
            .parse_nsfw_filename_for_plugin("SSIS-123-UC.mp4", None)
            .await
            .is_some());

        // 5. PIN hash & verify
        assert!(core.verify_nsfw_vault_pin("").await.expect("no pin yet"));
        assert!(core
            .set_nsfw_vault_pin(Some("2468".into()))
            .await
            .expect("set pin"));
        assert!(core.verify_nsfw_vault_pin("2468").await.expect("right pin"));
        assert!(!core.verify_nsfw_vault_pin("9999").await.expect("wrong pin"));
        assert!(!core.set_nsfw_vault_pin(None).await.expect("clear pin"));
        assert!(core.verify_nsfw_vault_pin("any").await.expect("cleared"));

        // 6. SSRF validation rejects link-local/file URLs, allows LAN/localhost
        assert!(validate_custom_nsfw_endpoint_url("file:///etc/passwd").is_err());
        assert!(validate_custom_nsfw_endpoint_url("http://169.254.169.254/latest").is_err());
        assert!(validate_custom_nsfw_endpoint_url("http://user:pass@127.0.0.1:8080").is_err());
        assert!(validate_custom_nsfw_endpoint_url("http://127.0.0.1:8080").is_ok());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn custom_endpoint_mock_and_fanart_poster_crop_work() {
        let dir = temp_dir("endpoint_crop");
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).expect("mkdir media");
        std::fs::write(media_dir.join("SSIS-123-UC.mp4"), b"dummy-video").expect("write video");

        // Create an 800x538 landscape fanart.jpg (PNG bytes, auto-detected by magic header)
        let png = sample_landscape_png(800, 538);
        std::fs::write(media_dir.join("fanart.jpg"), &png).expect("write fanart");

        let core = FiraCore::open(dir.join("data"), None)
            .await
            .expect("open core");
        core.set_nsfw_plugin_enabled(true, Some("1.0".into()))
            .await
            .expect("enable");

        let mut opts = BTreeMap::new();
        opts.insert(
            fira_types::IS_NSFW_OPTION_KEY.to_string(),
            "true".to_string(),
        );
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Vault".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: opts,
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        core.scan_source(sid, false).await.expect("scan nsfw");
        // Must NOT appear in main library
        assert!(core
            .library
            .list_media(None, 20, 0)
            .await
            .expect("sfw")
            .is_empty());

        let vault = core
            .list_nsfw_media(NsfwLibraryFilter::default())
            .await
            .expect("vault");
        assert_eq!(vault.len(), 1);
        assert_eq!(vault[0].release_code.as_deref(), Some("SSIS-123"));
        assert!(vault[0].tags.subtitled_c);
        assert!(vault[0].tags.uncensored_u);

        // Crop right-47.2% poster from fanart
        let cropped = core
            .crop_nsfw_poster_from_fanart(vault[0].summary.id, None)
            .await
            .expect("crop poster");
        assert!(Path::new(&cropped).is_file());
        let webp_bytes = std::fs::read(&cropped).expect("read cropped webp");
        assert_eq!(read_vp8l_dimensions(&webp_bytes), Some((378, 538)));

        // Local mock MetaTube-compatible HTTP endpoint
        let listener = std::net::TcpListener::bind("127.0.0.1:0").expect("bind mock");
        let addr = listener.local_addr().expect("addr");
        let handle = std::thread::spawn(move || {
            use std::io::{Read, Write};
            if let Ok((mut sock, _)) = listener.accept() {
                let mut buf = [0u8; 2048];
                let n = sock.read(&mut buf).unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..n]);
                assert!(req.contains("/v1/movies/search?q=SSIS-123"), "req={req}");
                let body = r#"{
                    "data": [{
                        "provider": "metatube",
                        "number": "SSIS-123",
                        "title": "Sample Local Match",
                        "release_date": "2025-03-01",
                        "score": 8.6,
                        "maker": "Studio One",
                        "series": "Demo Series",
                        "actors": ["Performer A"],
                        "genres": ["4K", "Subtitled"],
                        "cover_url": "http://127.0.0.1/cover.jpg"
                    }]
                }"#;
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                );
                let _ = sock.write_all(resp.as_bytes());
            }
        });

        core.update_nsfw_plugin_config(false, Some(format!("http://{addr}")), true, true)
            .await
            .expect("update cfg");
        let matches = core
            .fetch_custom_nsfw_metadata("SSIS-123")
            .await
            .expect("fetch custom");
        let _ = handle.join();
        assert_eq!(matches.len(), 1);
        assert_eq!(matches[0].number, "SSIS-123");
        assert_eq!(matches[0].title, "Sample Local Match");
        assert_eq!(matches[0].year, Some(2025));
        assert_eq!(matches[0].actors, vec!["Performer A"]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn app_store_distribution_channel_blocks_official_nsfw_plugin() {
        let dir = std::env::temp_dir().join(format!(
            "fira_nsfw_appstore_test_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let core = FiraCore::open(&dir, None).await.unwrap();

        // Explicit channel check rejects AppStore even on an OpenSource core.
        let err = core
            .set_nsfw_plugin_enabled_for_channel(
                true,
                Some("v1".into()),
                DistributionChannel::AppStore,
            )
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::PermissionDenied);

        // First enable under OpenSource, then switch channel to AppStore: must fail closed.
        core.set_nsfw_plugin_enabled(true, Some("v1".into()))
            .await
            .unwrap();
        assert!(core.is_official_nsfw_enabled().await);

        core.set_distribution_channel(DistributionChannel::AppStore);
        assert!(!core.is_official_nsfw_enabled().await);
        let err2 = core
            .set_nsfw_plugin_enabled(true, Some("v1".into()))
            .await
            .unwrap_err();
        assert_eq!(err2.code, ErrorCode::PermissionDenied);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
