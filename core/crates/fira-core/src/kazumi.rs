// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Kazumi 规则持久化管理、多源并发搜索与本机回环防盗链代理播放（`FiraCore` 装配层）。
//!
//! 严格合规红线：
//! - 100% Clean-room MPL-2.0 实现，绝不内置、硬编码或分发任何第三方影视/动漫站点规则；
//! - 规则仅由用户主动导入（粘贴 JSON、导入本地 `.json` 或输入自定义规则仓库 URL）并保存在
//!   `<data_dir>/kazumi_rules/`；
//! - 应用商店渠道（[`DistributionChannel::AppStore`]）自动隐藏所有 Kazumi 规则；
//! - 解析得到的受防盗链保护直链（`.mp4` / `.m3u8`）经本机 `127.0.0.1` [`crate::LoopbackStreamProxy`]
//!   在服务端注入 `Referer` / `User-Agent` / `Origin` 请求头，杜绝 403 与头信息泄露。

use crate::{FiraCore, REMOTE_OP_TIMEOUT};
use fira_plugin_host::{
    parse_kazumi_rule_index, parse_kazumi_rules_bundle, validate_kazumi_rule, DistributionChannel,
    KazumiEpisode, KazumiRoad, KazumiRule, KazumiRuleEngine, KazumiSearchItem,
};
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, Result};
use ring::digest::{digest, SHA256};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};
use std::time::Duration;
use tokio::sync::Semaphore;

/// 单次从远端导入规则或索引允许读取的最大字节数（4 MiB）。
const MAX_REMOTE_RULE_BYTES: usize = 4 * 1024 * 1024;

/// 从规则仓库 `index.json` 批量导入时的最大规则数上限，防止恶意超大索引耗尽资源。
const MAX_INDEX_IMPORT_RULES: usize = 64;

/// 多规则并发搜索时的最大并发度。
const KAZUMI_SEARCH_CONCURRENCY: usize = 6;

/// 持久化保存在 `<data_dir>/kazumi_rules/` 中的单条用户导入 Kazumi 规则。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StoredKazumiRule {
    /// 规则唯一标识（由规则名与基地址摘要生成的安全文件名 slug）。
    pub id: String,
    /// 当前是否启用参与多源搜索。
    pub enabled: bool,
    /// 导入时间戳（Unix 毫秒）。
    pub installed_at: i64,
    /// 可选导入来源 URL（仅记录用户主动输入的规则 URL）。
    #[serde(default)]
    pub source_url: Option<String>,
    /// 标准 Kazumi 规则定义。
    pub rule: KazumiRule,
}

/// 多规则并发搜索中单个规则的分组返回结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiRuleSearchGroup {
    /// 规则 ID。
    pub rule_id: String,
    /// 规则显示名称。
    pub rule_name: String,
    /// 命中的番剧/视频条目列表。
    pub items: Vec<KazumiSearchItem>,
    /// 若该规则本次请求失败，记录错误信息（不影响其他规则结果）。
    pub error: Option<String>,
}

/// 单集播放流解析与本机回环代理装配结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct KazumiPlaybackResolution {
    /// 所属规则 ID。
    pub rule_id: String,
    /// 剧集播放页规范 URL（供 WebView 嗅探回落使用）。
    pub page_url: String,
    /// 本机回环代理地址（`http://127.0.0.1:<port>/stream/...`，已内置 `Referer`/`User-Agent` 注入）。
    pub proxy_stream_url: Option<String>,
    /// 原始直链媒体 URL（`.m3u8` / `.mp4`）。
    pub direct_stream_url: Option<String>,
    /// 播放该流建议携带的 HTTP 请求头（`Referer`、`User-Agent`、`Origin`）。
    pub headers: Vec<(String, String)>,
    /// 当未能提取直链或规则要求 WebView 嗅探时为 `true`。
    pub needs_webview_sniff: bool,
}

#[derive(Default)]
pub(crate) struct KazumiHub {
    rules: RwLock<BTreeMap<String, StoredKazumiRule>>,
}

impl KazumiHub {
    pub(crate) fn load_from_dir(rules_dir: &Path) -> Self {
        let hub = Self::default();
        let Ok(entries) = std::fs::read_dir(rules_dir) else {
            return hub;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_file() {
                continue;
            }
            if path
                .extension()
                .and_then(|s| s.to_str())
                .is_none_or(|e| !e.eq_ignore_ascii_case("json"))
            {
                continue;
            }
            let Ok(raw) = std::fs::read_to_string(&path) else {
                continue;
            };
            match serde_json::from_str::<StoredKazumiRule>(&raw) {
                Ok(stored) => {
                    if validate_kazumi_rule(&stored.rule).is_ok() {
                        if let Ok(mut map) = hub.rules.write() {
                            map.insert(stored.id.clone(), stored);
                        }
                    }
                }
                Err(err) => {
                    tracing::warn!(
                        target: "fira_core::kazumi",
                        file = %path.display(),
                        error = %err,
                        "skipping unreadable Kazumi rule file"
                    );
                }
            }
        }
        hub
    }

    pub(crate) fn clear_all(&self) {
        if let Ok(mut map) = self.rules.write() {
            map.clear();
        }
    }
}

impl FiraCore {
    /// 用户导入 Kazumi 规则的持久化存储目录（`<data_dir>/kazumi_rules`）。
    pub fn kazumi_rules_dir(&self) -> PathBuf {
        self.data_dir.join("kazumi_rules")
    }

    /// 列出全部已导入的 Kazumi 规则（按规则名称排序）。
    pub fn kazumi_list_rules(&self) -> Vec<StoredKazumiRule> {
        let mut list: Vec<StoredKazumiRule> = self
            .kazumi_hub()
            .rules
            .read()
            .map(|m| m.values().cloned().collect())
            .unwrap_or_default();
        list.sort_by_key(|r| r.rule.name.to_lowercase());
        list
    }

    /// 按分发渠道列出可见的 Kazumi 规则：[`DistributionChannel::AppStore`] 严格返回空列表（PRD 4.8）。
    pub fn kazumi_list_rules_for_channel(
        &self,
        channel: DistributionChannel,
    ) -> Vec<StoredKazumiRule> {
        match channel {
            DistributionChannel::OpenSource => self.kazumi_list_rules(),
            DistributionChannel::AppStore => Vec::new(),
        }
    }

    /// 获取单条已导入的 Kazumi 规则。
    pub fn kazumi_get_rule(&self, rule_id: &str) -> Result<StoredKazumiRule> {
        self.kazumi_hub()
            .rules
            .read()
            .ok()
            .and_then(|m| m.get(rule_id).cloned())
            .ok_or_else(|| FiraError::not_found(format!("Kazumi rule not found: {rule_id}")))
    }

    /// 从用户粘贴或读取的 JSON 文本导入单条或多条 Kazumi 规则并持久化到 `<data_dir>/kazumi_rules/`。
    pub fn kazumi_import_rule_json(&self, raw_json: &str) -> Result<Vec<StoredKazumiRule>> {
        self.kazumi_import_rule_json_with_source(raw_json, None)
    }

    fn kazumi_import_rule_json_with_source(
        &self,
        raw_json: &str,
        source_url: Option<String>,
    ) -> Result<Vec<StoredKazumiRule>> {
        let rules = parse_kazumi_rules_bundle(raw_json)?;
        let dir = self.kazumi_rules_dir();
        std::fs::create_dir_all(&dir)?;

        let mut stored_list = Vec::with_capacity(rules.len());
        for rule in rules {
            let id = make_rule_id(&rule);
            let existing_enabled = self
                .kazumi_hub()
                .rules
                .read()
                .ok()
                .and_then(|m| m.get(&id).map(|r| r.enabled))
                .unwrap_or(true);
            let stored = StoredKazumiRule {
                id: id.clone(),
                enabled: existing_enabled,
                installed_at: now_ms(),
                source_url: source_url.clone(),
                rule,
            };
            persist_stored_rule(&dir, &stored)?;
            if let Ok(mut map) = self.kazumi_hub().rules.write() {
                map.insert(id, stored.clone());
            }
            stored_list.push(stored);
        }

        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(stored_list)
    }

    /// 从用户主动输入的 HTTP/HTTPS URL 导入单条 Kazumi 规则、规则数组或规则仓库 `index.json`。
    ///
    /// 生产路径强制使用 [`crate::ssrf::OutboundUrlPolicy::PublicHttpOrHttps`] 逐跳校验重定向，
    /// 拒绝 `127.0.0.1`、内网私网与云元数据地址。
    pub async fn kazumi_import_from_url(&self, url: &str) -> Result<Vec<StoredKazumiRule>> {
        self.kazumi_import_from_url_with_policy(
            url,
            crate::ssrf::OutboundUrlPolicy::PublicHttpOrHttps,
        )
        .await
    }

    async fn kazumi_import_from_url_with_policy(
        &self,
        url: &str,
        policy: crate::ssrf::OutboundUrlPolicy,
    ) -> Result<Vec<StoredKazumiRule>> {
        let parsed = crate::ssrf::validate_outbound_url(url, policy)?;

        let client = crate::ssrf::build_no_redirect_client(
            REMOTE_OP_TIMEOUT,
            Duration::from_secs(8),
            Some(fira_enrich::BANGUMI_USER_AGENT),
        )?;

        let body = fetch_bounded_text(&client, &parsed, policy).await?;

        // 1. 优先尝试作为单条 Kazumi 规则或规则数组导入
        if let Ok(stored) =
            self.kazumi_import_rule_json_with_source(&body, Some(parsed.to_string()))
        {
            return Ok(stored);
        }

        // 2. 否则尝试作为 Kazumi 规则仓库 `index.json` 解析并并发拉取各条规则
        let index_entries = parse_kazumi_rule_index(&body)?;
        let sem = Arc::new(Semaphore::new(6));
        let mut join_set = tokio::task::JoinSet::new();

        for entry in index_entries.into_iter().take(MAX_INDEX_IMPORT_RULES) {
            let rule_url = if let Some(explicit) = entry
                .rule_url
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                match parsed.join(explicit) {
                    Ok(u) if crate::ssrf::validate_redirect_hop(&parsed, &u, policy).is_ok() => u,
                    _ => continue,
                }
            } else {
                let encoded_name = percent_encoding::utf8_percent_encode(
                    entry.name.trim(),
                    percent_encoding::NON_ALPHANUMERIC,
                );
                let rel = format!("{encoded_name}.json");
                match parsed.join(&rel) {
                    Ok(u) if crate::ssrf::validate_redirect_hop(&parsed, &u, policy).is_ok() => u,
                    _ => continue,
                }
            };

            let c = client.clone();
            let s = sem.clone();
            join_set.spawn(async move {
                let Ok(_permit) = s.acquire_owned().await else {
                    return None;
                };
                let text = fetch_bounded_text(&c, &rule_url, policy).await.ok()?;
                Some((rule_url.to_string(), text))
            });
        }

        let mut imported = Vec::new();
        while let Some(res) = join_set.join_next().await {
            if let Ok(Some((src_url, text))) = res {
                if let Ok(mut batch) =
                    self.kazumi_import_rule_json_with_source(&text, Some(src_url))
                {
                    imported.append(&mut batch);
                }
            }
        }

        if imported.is_empty() {
            return Err(FiraError::invalid(
                "no valid Kazumi rules could be imported from the provided URL",
            ));
        }
        Ok(imported)
    }

    /// 切换指定 Kazumi 规则的启用状态并持久化。
    pub fn kazumi_set_rule_enabled(
        &self,
        rule_id: &str,
        enabled: bool,
    ) -> Result<StoredKazumiRule> {
        let mut stored = self.kazumi_get_rule(rule_id)?;
        stored.enabled = enabled;
        let dir = self.kazumi_rules_dir();
        std::fs::create_dir_all(&dir)?;
        persist_stored_rule(&dir, &stored)?;
        if let Ok(mut map) = self.kazumi_hub().rules.write() {
            map.insert(stored.id.clone(), stored.clone());
        }
        Ok(stored)
    }

    /// 删除指定已导入的 Kazumi 规则及其本地持久化文件。
    pub fn kazumi_delete_rule(&self, rule_id: &str) -> Result<bool> {
        let removed = self
            .kazumi_hub()
            .rules
            .write()
            .ok()
            .and_then(|mut m| m.remove(rule_id))
            .is_some();
        let file = rule_file_path(&self.kazumi_rules_dir(), rule_id);
        if file.exists() {
            let _ = std::fs::remove_file(file);
        }
        if removed {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Sources,
            });
        }
        Ok(removed)
    }

    /// 导出指定规则的标准 Kazumi JSON 文本。
    pub fn kazumi_export_rule_json(&self, rule_id: &str) -> Result<String> {
        let stored = self.kazumi_get_rule(rule_id)?;
        serde_json::to_string_pretty(&stored.rule)
            .map_err(|e| FiraError::internal(format!("serialize Kazumi rule: {e}")))
    }

    /// 使用单条已导入的 Kazumi 规则按关键词搜索番剧。
    pub async fn kazumi_search_rule(
        &self,
        rule_id: &str,
        keyword: &str,
    ) -> Result<Vec<KazumiSearchItem>> {
        let stored = self.kazumi_get_rule(rule_id)?;
        let engine = KazumiRuleEngine::new()?;
        tokio::time::timeout(REMOTE_OP_TIMEOUT, engine.search(&stored.rule, keyword))
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "Kazumi rule search timed out"))?
    }

    /// 并发搜索全部已启用的 Kazumi 规则，返回按规则分组的检索结果（单源异常不阻塞其余源）。
    pub async fn kazumi_search_all(&self, keyword: &str) -> Result<Vec<KazumiRuleSearchGroup>> {
        let trimmed = keyword.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }
        let enabled_rules: Vec<StoredKazumiRule> = self
            .kazumi_list_rules()
            .into_iter()
            .filter(|r| r.enabled)
            .collect();
        if enabled_rules.is_empty() {
            return Ok(Vec::new());
        }

        let engine = Arc::new(KazumiRuleEngine::new()?);
        let sem = Arc::new(Semaphore::new(KAZUMI_SEARCH_CONCURRENCY));
        let mut join_set = tokio::task::JoinSet::new();

        for stored in enabled_rules {
            let kw = trimmed.to_string();
            let eng = engine.clone();
            let s = sem.clone();
            join_set.spawn(async move {
                let _permit = s.acquire_owned().await;
                let res =
                    tokio::time::timeout(REMOTE_OP_TIMEOUT, eng.search(&stored.rule, &kw)).await;
                match res {
                    Ok(Ok(items)) => KazumiRuleSearchGroup {
                        rule_id: stored.id,
                        rule_name: stored.rule.name,
                        items,
                        error: None,
                    },
                    Ok(Err(err)) => KazumiRuleSearchGroup {
                        rule_id: stored.id,
                        rule_name: stored.rule.name,
                        items: Vec::new(),
                        error: Some(err.message),
                    },
                    Err(_) => KazumiRuleSearchGroup {
                        rule_id: stored.id,
                        rule_name: stored.rule.name,
                        items: Vec::new(),
                        error: Some("search timed out".to_string()),
                    },
                }
            });
        }

        let mut groups = Vec::new();
        while let Some(joined) = join_set.join_next().await {
            if let Ok(group) = joined {
                groups.push(group);
            }
        }
        groups.sort_by_key(|g| g.rule_name.to_lowercase());
        Ok(groups)
    }

    /// 使用指定 Kazumi 规则解析番剧详情页的多线路分集列表。
    pub async fn kazumi_fetch_roads(
        &self,
        rule_id: &str,
        detail_url: &str,
    ) -> Result<Vec<KazumiRoad>> {
        let stored = self.kazumi_get_rule(rule_id)?;
        let engine = KazumiRuleEngine::new()?;
        tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            engine.fetch_roads(&stored.rule, detail_url),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "Kazumi fetch_roads timed out"))?
    }

    /// 解析单集播放流，并在成功提取直链（`.m3u8` / `.mp4`）时自动通过本机回环 [`crate::LoopbackStreamProxy`]
    /// 签发带 `Referer` / `User-Agent` / `Origin` 服务端头注入的 `127.0.0.1` 播放地址。
    pub async fn resolve_kazumi_playback(
        &self,
        rule_id: &str,
        episode_url: &str,
    ) -> Result<KazumiPlaybackResolution> {
        self.resolve_kazumi_playback_with_policy(
            rule_id,
            episode_url,
            crate::ssrf::OutboundUrlPolicy::PublicHttpOrHttps,
        )
        .await
    }

    async fn resolve_kazumi_playback_with_policy(
        &self,
        rule_id: &str,
        episode_url: &str,
        policy: crate::ssrf::OutboundUrlPolicy,
    ) -> Result<KazumiPlaybackResolution> {
        let _ = crate::ssrf::validate_outbound_url(episode_url, policy)?;
        let stored = self.kazumi_get_rule(rule_id)?;
        let engine = KazumiRuleEngine::new()?;
        let resolved = tokio::time::timeout(
            REMOTE_OP_TIMEOUT,
            engine.resolve_episode(&stored.rule, episode_url),
        )
        .await
        .map_err(|_| FiraError::new(ErrorCode::Network, "Kazumi resolve_episode timed out"))??;

        let mut headers = Vec::new();
        if let Some(ref referer) = resolved.referer {
            let trimmed = referer.trim();
            if !trimmed.is_empty() {
                headers.push(("Referer".to_string(), trimmed.to_string()));
                if let Ok(ref_url) = reqwest::Url::parse(trimmed) {
                    let origin = ref_url.origin().ascii_serialization();
                    if origin != "null" {
                        headers.push(("Origin".to_string(), origin));
                    }
                }
            }
        }
        if let Some(ref ua) = resolved.user_agent {
            let trimmed = ua.trim();
            if !trimmed.is_empty() {
                headers.push(("User-Agent".to_string(), trimmed.to_string()));
            }
        }

        let proxy_stream_url = if let Some(ref direct) = resolved.stream_url {
            let validated = crate::ssrf::validate_outbound_url(direct, policy)?;
            Some(
                self.proxy
                    .register_remote_http_stream(validated.to_string(), headers.clone())
                    .await?,
            )
        } else {
            None
        };

        Ok(KazumiPlaybackResolution {
            rule_id: stored.id,
            page_url: resolved.page_url,
            proxy_stream_url,
            direct_stream_url: resolved.stream_url,
            headers,
            needs_webview_sniff: resolved.needs_webview_sniff,
        })
    }
}

fn make_rule_id(rule: &KazumiRule) -> String {
    let mut slug = String::new();
    for ch in rule.name.chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch.to_ascii_lowercase());
        } else if matches!(ch, '-' | '_' | ' ') && !slug.ends_with('-') {
            slug.push('-');
        }
        if slug.len() >= 24 {
            break;
        }
    }
    let slug = slug.trim_matches('-');
    let key = format!("{}|{}", rule.name.trim(), rule.base_url.trim());
    let hash = hex::encode(&digest(&SHA256, key.as_bytes()).as_ref()[..6]);
    if slug.is_empty() {
        format!("rule-{hash}")
    } else {
        format!("{slug}-{hash}")
    }
}

fn rule_file_path(dir: &Path, rule_id: &str) -> PathBuf {
    let safe: String = rule_id
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.') {
                c
            } else {
                '_'
            }
        })
        .collect();
    dir.join(format!("{safe}.json"))
}

fn persist_stored_rule(dir: &Path, stored: &StoredKazumiRule) -> Result<()> {
    let final_path = rule_file_path(dir, &stored.id);
    let tmp_path = dir.join(format!(".{}.{}.tmp", stored.id, std::process::id()));
    let json = serde_json::to_string_pretty(stored)
        .map_err(|e| FiraError::internal(format!("serialize stored Kazumi rule: {e}")))?;
    std::fs::write(&tmp_path, json)?;
    if let Err(err) = std::fs::rename(&tmp_path, &final_path) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(FiraError::from(err));
    }
    Ok(())
}

async fn fetch_bounded_text(
    client: &reqwest::Client,
    url: &url::Url,
    policy: crate::ssrf::OutboundUrlPolicy,
) -> Result<String> {
    let (status, bytes) = crate::ssrf::fetch_bytes_guarded(
        client,
        url,
        policy,
        &[],
        MAX_REMOTE_RULE_BYTES,
        REMOTE_OP_TIMEOUT,
    )
    .await?;
    if !status.is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("fetch rule URL returned HTTP {}", status.as_u16()),
        ));
    }
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

// Re-export type alias helper to keep docs/tests ergonomic.
#[allow(dead_code)]
fn _assert_types(_: &KazumiEpisode) {}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::extract::Query;
    use axum::http::{header, HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::get;
    use axum::Router;
    use std::collections::HashMap;

    fn temp_kazumi_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_kazumi_{tag}_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn make_mock_rule_json(base: &str, name: &str, use_webview: bool) -> String {
        serde_json::json!({
            "api": "1",
            "type": "anime",
            "name": name,
            "version": "1.0",
            "muliSources": true,
            "useWebview": use_webview,
            "useNativePlayer": true,
            "usePost": false,
            "userAgent": "FiraKazumiTestUA/1.0",
            "baseURL": base,
            "searchURL": format!("{base}/search?q=@keyword"),
            "searchList": "//div[@class='card']",
            "searchName": ".//a[@class='title']/text()",
            "searchResult": ".//a[@class='title']/@href",
            "chapterRoads": "//ul[@class='road']",
            "chapterResult": ".//a",
            "referer": format!("{base}/")
        })
        .to_string()
    }

    #[tokio::test]
    async fn kazumi_persistence_toggle_store_filter_and_delete_work() {
        let dir = temp_kazumi_dir("persist");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        assert!(core.kazumi_list_rules().is_empty());

        let json = make_mock_rule_json("https://mock.example.invalid", "Public Test Source", false);
        let imported = core.kazumi_import_rule_json(&json).unwrap();
        assert_eq!(imported.len(), 1);
        let rule_id = imported[0].id.clone();

        // Store channel redline: AppStore hides all Kazumi rules
        assert_eq!(
            core.kazumi_list_rules_for_channel(DistributionChannel::OpenSource)
                .len(),
            1
        );
        assert!(core
            .kazumi_list_rules_for_channel(DistributionChannel::AppStore)
            .is_empty());

        // Toggle disabled & verify persistence across fresh FiraCore::open
        let toggled = core.kazumi_set_rule_enabled(&rule_id, false).unwrap();
        assert!(!toggled.enabled);

        let reopened = FiraCore::open(dir.join("data"), None).await.unwrap();
        let reloaded = reopened.kazumi_get_rule(&rule_id).unwrap();
        assert!(!reloaded.enabled);
        assert_eq!(reloaded.rule.name, "Public Test Source");

        // Export & delete
        let exported = reopened.kazumi_export_rule_json(&rule_id).unwrap();
        assert!(exported.contains("Public Test Source"));
        assert!(reopened.kazumi_delete_rule(&rule_id).unwrap());
        assert!(reopened.kazumi_list_rules().is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn kazumi_end_to_end_import_url_search_roads_and_proxied_hls_playback() {
        let base_holder = Arc::new(tokio::sync::Mutex::new(String::new()));
        let base_for_index = base_holder.clone();
        let base_for_rule = base_holder.clone();
        let base_for_ep = base_holder.clone();

        let app = Router::new()
            .route(
                "/repo/index.json",
                get(move || {
                    let b = base_for_index.clone();
                    async move {
                        let base = b.lock().await.clone();
                        axum::Json(serde_json::json!([
                            {
                                "name": "MockAnime",
                                "version": "1.0",
                                "useNativePlayer": true,
                                "ruleUrl": format!("{base}/repo/mock.json")
                            }
                        ]))
                    }
                }),
            )
            .route(
                "/repo/mock.json",
                get(move || {
                    let b = base_for_rule.clone();
                    async move {
                        let base = b.lock().await.clone();
                        make_mock_rule_json(&base, "MockAnime", false)
                    }
                }),
            )
            .route(
                "/search",
                get(|Query(q): Query<HashMap<String, String>>| async move {
                    let kw = q.get("q").cloned().unwrap_or_default();
                    format!(
                        r#"<html><body><div class="card"><a class="title" href="/anime/42">Starlight {kw}</a></div></body></html>"#
                    )
                }),
            )
            .route(
                "/anime/42",
                get(|| async {
                    r#"<html><body>
                        <ul class="road">
                            <li><a href="/watch/42/1">EP 01</a></li>
                            <li><a href="/watch/42/2">EP 02 (WebView Only)</a></li>
                        </ul>
                    </body></html>"#
                }),
            )
            .route(
                "/watch/42/1",
                get(move || {
                    let b = base_for_ep.clone();
                    async move {
                        let base = b.lock().await.clone();
                        format!(
                            r#"<html><body><video src="{base}/cdn/ep1.m3u8"></video></body></html>"#
                        )
                    }
                }),
            )
            .route(
                "/watch/42/2",
                get(|| async { r#"<html><body><div id="player">JS player only</div></body></html>"# }),
            )
            .route(
                "/cdn/ep1.m3u8",
                get(|headers: HeaderMap| async move {
                    let ua_ok = headers
                        .get(header::USER_AGENT)
                        .and_then(|v| v.to_str().ok())
                        == Some("FiraKazumiTestUA/1.0");
                    let ref_ok = headers.get(header::REFERER).is_some();
                    if !(ua_ok && ref_ok) {
                        return (StatusCode::FORBIDDEN, "missing headers").into_response();
                    }
                    (
                        StatusCode::OK,
                        "#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:5.0,\nchunk1.ts\n#EXT-X-ENDLIST\n",
                    )
                        .into_response()
                }),
            )
            .route(
                "/cdn/chunk1.ts",
                get(|headers: HeaderMap| async move {
                    let ua_ok = headers
                        .get(header::USER_AGENT)
                        .and_then(|v| v.to_str().ok())
                        == Some("FiraKazumiTestUA/1.0");
                    let ref_ok = headers.get(header::REFERER).is_some();
                    if !(ua_ok && ref_ok) {
                        return (StatusCode::FORBIDDEN, "missing headers").into_response();
                    }
                    (StatusCode::OK, b"KAZUMI-PROXIED-TS-DATA".to_vec()).into_response()
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base = format!("http://{addr}");
        *base_holder.lock().await = base.clone();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let dir = temp_kazumi_dir("e2e");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // 1. 生产默认策略严格拒绝本机回环 / 云元数据 URL
        let blocked = core
            .kazumi_import_from_url(&format!("{base}/repo/index.json"))
            .await
            .expect_err("public Kazumi import must reject 127.0.0.1");
        assert_eq!(blocked.code, ErrorCode::PermissionDenied);

        // 1b. 使用显式测试策略从本机 mock index.json 仓库 URL 导入规则
        let imported = core
            .kazumi_import_from_url_with_policy(
                &format!("{base}/repo/index.json"),
                crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
            )
            .await
            .unwrap();
        assert_eq!(imported.len(), 1);
        let rule_id = imported[0].id.clone();

        // 2. 零本地媒体源下多规则并发搜索
        let groups = core.kazumi_search_all("Voyager").await.unwrap();
        assert_eq!(groups.len(), 1);
        assert!(groups[0].error.is_none());
        assert_eq!(groups[0].items.len(), 1);
        assert_eq!(groups[0].items[0].name, "Starlight Voyager");

        // 3. 解析线路与剧集列表
        let roads = core
            .kazumi_fetch_roads(&rule_id, &groups[0].items[0].url)
            .await
            .unwrap();
        assert_eq!(roads.len(), 1);
        assert_eq!(roads[0].episodes.len(), 2);

        // 4. 生产默认策略拒绝本机回环流解析；使用显式测试策略通过 127.0.0.1 回环代理播放受防盗链保护的 HLS 流
        let blocked_ep = core
            .resolve_kazumi_playback(&rule_id, &roads[0].episodes[0].url)
            .await
            .expect_err("public Kazumi resolve_episode must reject 127.0.0.1");
        assert_eq!(blocked_ep.code, ErrorCode::PermissionDenied);

        let playback = core
            .resolve_kazumi_playback_with_policy(
                &rule_id,
                &roads[0].episodes[0].url,
                crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
            )
            .await
            .unwrap();
        assert!(!playback.needs_webview_sniff);
        let proxy_url = playback.proxy_stream_url.expect("proxy stream URL");
        assert!(proxy_url.starts_with("http://127.0.0.1:"));

        let http = reqwest::Client::new();
        let m3u8 = http
            .get(&proxy_url)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        let ts_rel = m3u8
            .lines()
            .find(|l| l.starts_with("/hls/") && l.ends_with(".ts"))
            .expect("rewritten ts segment");
        let ts_url = format!("http://{}{ts_rel}", core.proxy().local_addr());
        let ts_resp = http.get(&ts_url).send().await.unwrap();
        assert_eq!(ts_resp.status(), StatusCode::OK);
        assert_eq!(
            ts_resp.bytes().await.unwrap().as_ref(),
            b"KAZUMI-PROXIED-TS-DATA"
        );

        // 5. 第 2 集无直链时返回 needs_webview_sniff = true
        let webview_res = core
            .resolve_kazumi_playback_with_policy(
                &rule_id,
                &roads[0].episodes[1].url,
                crate::ssrf::OutboundUrlPolicy::AllowExplicitLanOrLoopback,
            )
            .await
            .unwrap();
        assert!(webview_res.needs_webview_sniff);
        assert!(webview_res.proxy_stream_url.is_none());

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
