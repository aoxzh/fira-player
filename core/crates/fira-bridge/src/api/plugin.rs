// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Plugin management, Kazumi declarative rules, and NSFW vault FRB APIs.

use super::library::{to_media_dto, MediaItemDto};
use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 已安装插件 DTO（声明式规则 / QuickJS / WASM）。
#[derive(Debug, Clone)]
pub struct InstalledPluginDto {
    pub id: String,
    pub name: String,
    pub version: String,
    pub author: String,
    pub homepage: Option<String>,
    pub kinds: Vec<String>,
    pub runtime: String,
    pub enabled: bool,
    pub capabilities: Vec<String>,
    pub domains: Vec<String>,
    pub verified: bool,
    pub installed_at: i64,
    pub load_error: Option<String>,
}


/// 列出全部已安装插件。
#[frb]
pub fn plugin_list() -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    Ok(st
        .core
        .plugin_list()
        .into_iter()
        .map(to_plugin_dto)
        .collect())
}


/// 从本地文件夹安装插件（需含 plugin.json）。
#[frb]
pub fn plugin_install_dir(dir_path: String) -> std::result::Result<InstalledPluginDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let info = st
        .core
        .plugin_install_dir(std::path::Path::new(&dir_path))
        .map_err(|e| e.to_string())?;
    Ok(to_plugin_dto(info))
}


/// 导入声明式规则 JSON 或 fira://rule/... 分享码。
#[frb]
pub fn plugin_import_rule(
    raw_text: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .core
        .plugin_import_rule(&raw_text)
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_plugin_dto).collect())
}


/// 导出声明式规则分享码。
#[frb]
pub fn plugin_export_rule_share_code(plugin_id: String) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .plugin_export_rule_share_code(&plugin_id)
        .map_err(|e| e.to_string())
}


/// 启用或禁用插件。
#[frb]
pub fn plugin_set_enabled(
    plugin_id: String,
    enabled: bool,
) -> std::result::Result<InstalledPluginDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let info = st
        .core
        .plugin_set_enabled(&plugin_id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(to_plugin_dto(info))
}


/// 卸载插件。
#[frb]
pub fn plugin_uninstall(plugin_id: String) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .plugin_uninstall(&plugin_id)
        .map_err(|e| e.to_string())
}


/// 调用已启用插件的指定能力（返回 JSON 字符串）。
#[frb]
pub fn plugin_invoke(
    plugin_id: String,
    capability: String,
    params_json: String,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.plugin_invoke(&plugin_id, &capability, &params_json))
        .map_err(|e| e.to_string())
}


pub(super) fn to_plugin_dto(p: fira_core::InstalledPluginInfo) -> InstalledPluginDto {
    InstalledPluginDto {
        id: p.id,
        name: p.name,
        version: p.version,
        author: p.author,
        homepage: p.homepage,
        kinds: p.kinds,
        runtime: p.runtime,
        enabled: p.enabled,
        capabilities: p.capabilities,
        domains: p.domains,
        verified: p.verified,
        installed_at: p.installed_at,
        load_error: p.load_error,
    }
}


/// 按分发渠道（`"open_source"` / `"app_store"`）过滤列出可见的已安装插件（PRD 4.8）。
#[frb]
pub fn list_plugins_for_channel(
    channel: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed = parse_distribution_channel(&channel);
    Ok(s.core
        .list_plugins_for_channel(parsed)
        .into_iter()
        .map(to_plugin_dto)
        .collect())
}


/// 返回内置 100% 合规的公有领域示例规则 JSON（Internet Archive 公版经典电影，PRD 4.8）。
#[frb]
pub fn builtin_public_domain_rule_json() -> String {
    fira_core::internet_archive_public_domain_rule_json().to_string()
}

// ---------------------------------------------------------------------------
// Kazumi Rule Compatibility & Proxied Playback Bridge DTOs & APIs
// ---------------------------------------------------------------------------


/// 已导入的 Kazumi 规则摘要 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRuleDto {
    pub id: String,
    pub enabled: bool,
    pub installed_at: i64,
    pub source_url: Option<String>,
    pub api: String,
    pub kind: String,
    pub name: String,
    pub version: String,
    pub multi_sources: bool,
    pub use_webview: bool,
    pub use_native_player: bool,
    pub use_post: bool,
    pub base_url: String,
    pub search_url: String,
    pub referer: Option<String>,
    pub user_agent: Option<String>,
}


/// Kazumi 搜索命中的单条番剧/视频 DTO。
#[derive(Debug, Clone)]
pub struct KazumiSearchItemDto {
    pub name: String,
    pub url: String,
}


/// 多规则并发搜索中按规则分组的检索结果 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRuleSearchGroupDto {
    pub rule_id: String,
    pub rule_name: String,
    pub items: Vec<KazumiSearchItemDto>,
    pub error: Option<String>,
}


/// Kazumi 线路中的单集 DTO。
#[derive(Debug, Clone)]
pub struct KazumiEpisodeDto {
    pub name: String,
    pub url: String,
}


/// Kazumi 详情页单条播放线路 DTO。
#[derive(Debug, Clone)]
pub struct KazumiRoadDto {
    pub name: String,
    pub episodes: Vec<KazumiEpisodeDto>,
}


/// Kazumi 单集播放流解析与本机防盗链代理装配结果 DTO。
#[derive(Debug, Clone)]
pub struct KazumiPlaybackResolutionDto {
    pub rule_id: String,
    pub proxied_stream_url: Option<String>,
    pub raw_stream_url: Option<String>,
    pub referer: Option<String>,
    pub user_agent: Option<String>,
    pub needs_webview_sniff: bool,
    pub page_url: String,
}


/// 列出全部已导入的 Kazumi 规则。
#[frb]
pub fn kazumi_list_rules() -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .kazumi_list_rules()
        .into_iter()
        .map(to_kazumi_rule_dto)
        .collect())
}


/// 按分发渠道（`"open_source"` / `"app_store"`）列出可见的 Kazumi 规则（商店渠道严格返回空列表）。
#[frb]
pub fn kazumi_list_rules_for_channel(
    channel: String,
) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed = parse_distribution_channel(&channel);
    Ok(s.core
        .kazumi_list_rules_for_channel(parsed)
        .into_iter()
        .map(to_kazumi_rule_dto)
        .collect())
}


/// 导入单条或数组形式的 Kazumi JSON 规则文本并持久化。
#[frb]
pub fn kazumi_import_rule_json(
    json_str: String,
) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let imported = s
        .core
        .kazumi_import_rule_json(&json_str)
        .map_err(|e| e.to_string())?;
    Ok(imported.into_iter().map(to_kazumi_rule_dto).collect())
}


/// 从用户输入的 HTTP/HTTPS URL 导入单条 Kazumi 规则或仓库 `index.json`。
#[frb]
pub fn kazumi_import_from_url(url: String) -> std::result::Result<Vec<KazumiRuleDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let imported = s
        .runtime
        .block_on(s.core.kazumi_import_from_url(&url))
        .map_err(|e| e.to_string())?;
    Ok(imported.into_iter().map(to_kazumi_rule_dto).collect())
}


/// 切换指定 Kazumi 规则的启用状态并持久化。
#[frb]
pub fn kazumi_set_rule_enabled(
    rule_id: String,
    enabled: bool,
) -> std::result::Result<KazumiRuleDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let updated = s
        .core
        .kazumi_set_rule_enabled(&rule_id, enabled)
        .map_err(|e| e.to_string())?;
    Ok(to_kazumi_rule_dto(updated))
}


/// 删除指定已导入的 Kazumi 规则及其本地文件。
#[frb]
pub fn kazumi_delete_rule(rule_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .kazumi_delete_rule(&rule_id)
        .map_err(|e| e.to_string())
}


/// 导出指定 Kazumi 规则的标准 JSON 文本。
#[frb]
pub fn kazumi_export_rule_json(rule_id: String) -> std::result::Result<String, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .kazumi_export_rule_json(&rule_id)
        .map_err(|e| e.to_string())
}


/// 使用单条 Kazumi 规则按关键词搜索。
#[frb]
pub fn kazumi_search_rule(
    rule_id: String,
    keyword: String,
) -> std::result::Result<Vec<KazumiSearchItemDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let items = s
        .runtime
        .block_on(s.core.kazumi_search_rule(&rule_id, &keyword))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|it| KazumiSearchItemDto {
            name: it.name,
            url: it.url,
        })
        .collect())
}


/// 并发搜索全部已启用的 Kazumi 规则（按规则分组返回）。
#[frb]
pub fn kazumi_search_all(
    keyword: String,
) -> std::result::Result<Vec<KazumiRuleSearchGroupDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let groups = s
        .runtime
        .block_on(s.core.kazumi_search_all(&keyword))
        .map_err(|e| e.to_string())?;
    Ok(groups
        .into_iter()
        .map(|g| KazumiRuleSearchGroupDto {
            rule_id: g.rule_id,
            rule_name: g.rule_name,
            items: g
                .items
                .into_iter()
                .map(|it| KazumiSearchItemDto {
                    name: it.name,
                    url: it.url,
                })
                .collect(),
            error: g.error,
        })
        .collect())
}


/// 解析番剧详情页的多线路分集列表。
#[frb]
pub fn kazumi_fetch_roads(
    rule_id: String,
    detail_url: String,
) -> std::result::Result<Vec<KazumiRoadDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let roads = s
        .runtime
        .block_on(s.core.kazumi_fetch_roads(&rule_id, &detail_url))
        .map_err(|e| e.to_string())?;
    Ok(roads
        .into_iter()
        .map(|r| KazumiRoadDto {
            name: r.name,
            episodes: r
                .episodes
                .into_iter()
                .map(|e| KazumiEpisodeDto {
                    name: e.name,
                    url: e.url,
                })
                .collect(),
        })
        .collect())
}


/// 解析单集播放流并自动通过本机回环代理注入 `Referer`/`User-Agent`（或回落 WebView 嗅探）。
#[frb]
pub fn resolve_kazumi_playback(
    rule_id: String,
    episode_url: String,
) -> std::result::Result<KazumiPlaybackResolutionDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let res = s
        .runtime
        .block_on(s.core.resolve_kazumi_playback(&rule_id, &episode_url))
        .map_err(|e| e.to_string())?;
    let referer = res
        .headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("referer"))
        .map(|(_, v)| v.clone());
    let user_agent = res
        .headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("user-agent"))
        .map(|(_, v)| v.clone());
    Ok(KazumiPlaybackResolutionDto {
        rule_id: res.rule_id,
        proxied_stream_url: res.proxy_stream_url,
        raw_stream_url: res.direct_stream_url,
        referer,
        user_agent,
        needs_webview_sniff: res.needs_webview_sniff,
        page_url: res.page_url,
    })
}


fn to_kazumi_rule_dto(stored: fira_core::StoredKazumiRule) -> KazumiRuleDto {
    let referer = (!stored.rule.referer.trim().is_empty()).then_some(stored.rule.referer);
    let user_agent = (!stored.rule.user_agent.trim().is_empty()).then_some(stored.rule.user_agent);
    KazumiRuleDto {
        id: stored.id,
        enabled: stored.enabled,
        installed_at: stored.installed_at,
        source_url: stored.source_url,
        api: stored.rule.api,
        kind: stored.rule.kind,
        name: stored.rule.name,
        version: stored.rule.version,
        multi_sources: stored.rule.multi_sources,
        use_webview: stored.rule.use_webview,
        use_native_player: stored.rule.use_native_player,
        use_post: stored.rule.use_post,
        base_url: stored.rule.base_url,
        search_url: stored.rule.search_url,
        referer,
        user_agent,
    }
}


pub(super) fn parse_distribution_channel(raw: &str) -> fira_core::DistributionChannel {
    match raw.trim().to_ascii_lowercase().as_str() {
        "app_store" | "appstore" | "store" => fira_core::DistributionChannel::AppStore,
        _ => fira_core::DistributionChannel::OpenSource,
    }
}


/// 官方 NSFW 元数据插件配置状态 DTO（默认全部关闭）。
#[derive(Debug, Clone)]
pub struct NsfwPluginConfigDto {
    pub plugin_id: String,
    pub enabled: bool,
    pub disclaimer_accepted_version: Option<String>,
    pub disclaimer_accepted_at: Option<i64>,
    pub tmdb_r18_enabled: bool,
    pub custom_endpoint_url: Option<String>,
    pub has_custom_endpoint_token: bool,
    pub auto_crop_poster: bool,
    pub blur_thumbnails: bool,
    pub has_vault_pin: bool,
}


/// 私有 NSFW 资料库筛选条件 DTO。
#[derive(Debug, Clone)]
pub struct NsfwLibraryFilterDto {
    pub query: Option<String>,
    pub actor: Option<String>,
    pub studio: Option<String>,
    pub series: Option<String>,
    pub subtitled_only: bool,
    pub uncensored_only: bool,
    pub kind: Option<String>,
    pub sort_by: String,
    pub limit: u32,
    pub offset: u32,
}


/// 私有 NSFW 资料库单个分面计数 DTO。
#[derive(Debug, Clone)]
pub struct NsfwFacetCountDto {
    pub name: String,
    pub count: u64,
}


/// 私有 NSFW 资料库全部分面统计 DTO。
#[derive(Debug, Clone)]
pub struct NsfwFacetsDto {
    pub total_items: u64,
    pub actors: Vec<NsfwFacetCountDto>,
    pub studios: Vec<NsfwFacetCountDto>,
    pub series: Vec<NsfwFacetCountDto>,
    pub subtitled_count: u64,
    pub uncensored_count: u64,
    pub ova_count: u64,
}


/// 单条媒体条目的 NSFW 扩展元数据 DTO。
#[derive(Debug, Clone)]
pub struct NsfwItemMetadataDto {
    pub item_id: i64,
    pub is_nsfw: bool,
    pub release_code: Option<String>,
    pub studio_name: Option<String>,
    pub series_name: Option<String>,
    pub subkind: String,
    pub subtitled_c: bool,
    pub uncensored_u: bool,
    pub vr: bool,
    pub four_k: bool,
    pub leak: bool,
    pub part_index: Option<u32>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub extra_tags: Vec<String>,
    pub actors: Vec<String>,
}


/// 私有 NSFW 资料库条目 DTO（基础媒体摘要 + 番号/制片商/系列/标签/出演者）。
#[derive(Debug, Clone)]
pub struct NsfwMediaItemDto {
    pub item: MediaItemDto,
    pub release_code: Option<String>,
    pub studio_name: Option<String>,
    pub series_name: Option<String>,
    pub subkind: String,
    pub subtitled_c: bool,
    pub uncensored_u: bool,
    pub vr: bool,
    pub four_k: bool,
    pub leak: bool,
    pub part_index: Option<u32>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub extra_tags: Vec<String>,
    pub actors: Vec<String>,
}


/// 用户自建 MetaTube / MHTI 兼容元数据后端单条检索结果 DTO。
#[derive(Debug, Clone)]
pub struct CustomNsfwMetadataMatchDto {
    pub provider: String,
    pub number: String,
    pub title: String,
    pub original_title: Option<String>,
    pub summary: Option<String>,
    pub release_date: Option<String>,
    pub year: Option<i32>,
    pub rating: Option<f32>,
    pub studio: Option<String>,
    pub maker: Option<String>,
    pub label: Option<String>,
    pub series: Option<String>,
    pub actors: Vec<String>,
    pub genres: Vec<String>,
    pub thumb_url: Option<String>,
    pub cover_url: Option<String>,
}


/// TMDB R18（`include_adult=true`）可见性诊断结果 DTO。
#[derive(Debug, Clone)]
pub struct TmdbR18ProbeDto {
    pub ok: bool,
    pub adult_results_visible: bool,
    pub result_count: u32,
    pub message: String,
}


fn to_nsfw_plugin_config_dto(c: fira_core::NsfwPluginConfig) -> NsfwPluginConfigDto {
    NsfwPluginConfigDto {
        plugin_id: c.plugin_id,
        enabled: c.enabled,
        disclaimer_accepted_version: c.disclaimer_accepted_version,
        disclaimer_accepted_at: c.disclaimer_accepted_at,
        tmdb_r18_enabled: c.tmdb_r18_enabled,
        custom_endpoint_url: c.custom_endpoint_url,
        has_custom_endpoint_token: c.has_custom_endpoint_token,
        auto_crop_poster: c.auto_crop_poster,
        blur_thumbnails: c.blur_thumbnails,
        has_vault_pin: c.has_vault_pin,
    }
}


fn to_nsfw_media_item_dto(m: fira_core::NsfwMediaItem) -> NsfwMediaItemDto {
    NsfwMediaItemDto {
        item: to_media_dto(m.summary),
        release_code: m.release_code,
        studio_name: m.studio_name,
        series_name: m.series_name,
        subkind: m.tags.subkind.as_str().to_string(),
        subtitled_c: m.tags.subtitled_c,
        uncensored_u: m.tags.uncensored_u,
        vr: m.tags.vr,
        four_k: m.tags.four_k,
        leak: m.tags.leak,
        part_index: m.tags.part_index,
        maker: m.tags.maker,
        label: m.tags.label,
        extra_tags: m.tags.extra_tags,
        actors: m.actors,
    }
}


fn to_nsfw_item_metadata_dto(m: fira_core::NsfwItemMetadata) -> NsfwItemMetadataDto {
    NsfwItemMetadataDto {
        item_id: m.item_id.0,
        is_nsfw: m.is_nsfw,
        release_code: m.release_code,
        studio_name: m.studio_name,
        series_name: m.series_name,
        subkind: m.tags.subkind.as_str().to_string(),
        subtitled_c: m.tags.subtitled_c,
        uncensored_u: m.tags.uncensored_u,
        vr: m.tags.vr,
        four_k: m.tags.four_k,
        leak: m.tags.leak,
        part_index: m.tags.part_index,
        maker: m.tags.maker,
        label: m.tags.label,
        extra_tags: m.tags.extra_tags,
        actors: m.actors,
    }
}


/// 读取官方 NSFW 元数据插件当前配置与启用状态。
#[frb]
pub fn get_nsfw_plugin_config() -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.get_nsfw_plugin_config())
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}


/// 启用或禁用官方 NSFW 元数据插件（启用时强制校验非空 `disclaimer_accepted_version`）。
#[frb]
pub fn set_nsfw_plugin_enabled(
    enabled: bool,
    disclaimer_accepted_version: Option<String>,
) -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(
            st.core
                .set_nsfw_plugin_enabled(enabled, disclaimer_accepted_version),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}


/// 更新官方 NSFW 插件设置（TMDB R18、自定义后端 URL、自动右侧裁剪海报、隐私模糊缩略图）。
#[frb]
pub fn update_nsfw_plugin_config(
    tmdb_r18: bool,
    custom_endpoint_url: Option<String>,
    auto_crop_poster: bool,
    blur_thumbnails: bool,
) -> std::result::Result<NsfwPluginConfigDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let cfg = st
        .runtime
        .block_on(st.core.update_nsfw_plugin_config(
            tmdb_r18,
            custom_endpoint_url,
            auto_crop_poster,
            blur_thumbnails,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_nsfw_plugin_config_dto(cfg))
}


/// 设置或清除自定义 NSFW 元数据后端的可选 Bearer Token（仅保存于系统加密钥匙串）。
#[frb]
pub fn set_nsfw_custom_endpoint_token(token: Option<String>) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.core
        .set_nsfw_custom_endpoint_token(token.as_deref())
        .map_err(|e| e.to_string())
}


/// 设置或清除私有库 PIN 码（加盐 SHA-256 持久化），返回设置后是否启用 PIN。
#[frb]
pub fn set_nsfw_vault_pin(pin: Option<String>) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_nsfw_vault_pin(pin))
        .map_err(|e| e.to_string())
}


/// 校验私有库 PIN 码。
#[frb]
pub fn verify_nsfw_vault_pin(pin: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.verify_nsfw_vault_pin(&pin))
        .map_err(|e| e.to_string())
}


/// 查询私有 NSFW 资料库（插件关闭时严格返回空列表）。
#[frb]
pub fn list_nsfw_media(
    filter: NsfwLibraryFilterDto,
) -> std::result::Result<Vec<NsfwMediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let core_filter = fira_core::NsfwLibraryFilter {
        query: filter.query,
        actor: filter.actor,
        studio: filter.studio,
        series: filter.series,
        subtitled_only: filter.subtitled_only,
        uncensored_only: filter.uncensored_only,
        kind: filter.kind,
        sort_by: fira_core::NsfwSortBy::parse(&filter.sort_by),
        limit: filter.limit,
        offset: filter.offset,
    };
    let items = st
        .runtime
        .block_on(st.core.list_nsfw_media(core_filter))
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_nsfw_media_item_dto).collect())
}


/// 获取私有 NSFW 资料库演员 / 制片商 / 系列分面与统计计数（插件关闭时严格返回空统计）。
#[frb]
pub fn list_nsfw_facets() -> std::result::Result<NsfwFacetsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let facets = st
        .runtime
        .block_on(st.core.list_nsfw_facets())
        .map_err(|e| e.to_string())?;
    Ok(NsfwFacetsDto {
        total_items: facets.total_items,
        actors: facets
            .actors
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        studios: facets
            .studios
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        series: facets
            .series
            .into_iter()
            .map(|c| NsfwFacetCountDto {
                name: c.name,
                count: c.count,
            })
            .collect(),
        subtitled_count: facets.subtitled_count,
        uncensored_count: facets.uncensored_count,
        ova_count: facets.ova_count,
    })
}


/// 读取单条媒体条目的 NSFW 扩展元数据（插件关闭时返回 `None`）。
#[frb]
pub fn get_nsfw_item_metadata(
    item_id: i64,
) -> std::result::Result<Option<NsfwItemMetadataDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let meta = st
        .runtime
        .block_on(st.core.get_nsfw_item_metadata(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(meta.map(to_nsfw_item_metadata_dto))
}


/// 将单条媒体条目移入或移出私有 NSFW 资料库。
#[frb]
pub fn set_item_nsfw(item_id: i64, is_nsfw: bool) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_item_nsfw(MediaItemId(item_id), is_nsfw))
        .map_err(|e| e.to_string())
}


/// 将整个媒体源及其下条目移入或移出私有 NSFW 资料库，返回受影响条目数。
#[frb]
pub fn set_source_nsfw(source_id: i64, is_nsfw: bool) -> std::result::Result<u64, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.set_source_nsfw(SourceId(source_id), is_nsfw))
        .map_err(|e| e.to_string())
}


/// 读取媒体源是否已标记为私有 NSFW 资料库源。
#[frb]
pub fn get_source_nsfw(source_id: i64) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.get_source_nsfw(SourceId(source_id)))
        .map_err(|e| e.to_string())
}


/// 从条目的本地横版剧照 / `fanart.jpg` 裁剪右侧 47.2% 竖版海报并返回缓存 WebP 路径。
#[frb]
pub fn crop_nsfw_poster_from_fanart(
    item_id: i64,
    width_ratio: Option<f32>,
) -> std::result::Result<String, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .crop_nsfw_poster_from_fanart(MediaItemId(item_id), width_ratio),
        )
        .map_err(|e| e.to_string())
}


/// 诊断 TMDB 凭据的 R18（`include_adult=true`）可见性（要求官方 NSFW 插件与 TMDB R18 双开启）。
#[frb]
pub fn test_tmdb_r18_visibility() -> std::result::Result<TmdbR18ProbeDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let res = st
        .runtime
        .block_on(st.core.test_tmdb_r18_visibility())
        .map_err(|e| e.to_string())?;
    Ok(TmdbR18ProbeDto {
        ok: res.ok,
        adult_results_visible: res.adult_results_visible,
        result_count: res.result_count as u32,
        message: res.message,
    })
}


/// 向用户配置的自建 MetaTube / MHTI 兼容 HTTP 元数据后端检索指定番号或标题。
#[frb]
pub fn fetch_custom_nsfw_metadata(
    code: String,
) -> std::result::Result<Vec<CustomNsfwMetadataMatchDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let matches = st
        .runtime
        .block_on(st.core.fetch_custom_nsfw_metadata(&code))
        .map_err(|e| e.to_string())?;
    Ok(matches
        .into_iter()
        .map(|m| CustomNsfwMetadataMatchDto {
            provider: m.provider,
            number: m.number,
            title: m.title,
            original_title: m.original_title,
            summary: m.summary,
            release_date: m.release_date,
            year: m.year,
            rating: m.rating,
            studio: m.studio,
            maker: m.maker,
            label: m.label,
            series: m.series,
            actors: m.actors,
            genres: m.genres,
            thumb_url: m.thumb_url,
            cover_url: m.cover_url,
        })
        .collect())
}


/// 列出指定渠道下可见的全部插件（包含默认关闭的官方 NSFW 插件；`app_store` 渠道始终隐藏）。
#[frb]
pub fn list_plugins_for_channel_with_official(
    channel: String,
) -> std::result::Result<Vec<InstalledPluginDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed = fira_core::DistributionChannel::parse(&channel)
        .ok_or_else(|| format!("unknown distribution channel: {channel}"))?;
    let plugins = st
        .runtime
        .block_on(st.core.list_plugins_for_channel_with_official(parsed));
    Ok(plugins
        .into_iter()
        .map(|p| InstalledPluginDto {
            id: p.id,
            name: p.name,
            version: p.version,
            author: p.author,
            homepage: p.homepage,
            kinds: p.kinds,
            runtime: p.runtime,
            enabled: p.enabled,
            capabilities: p.capabilities,
            domains: p.domains,
            verified: p.verified,
            installed_at: p.installed_at,
            load_error: p.load_error,
        })
        .collect())
}

