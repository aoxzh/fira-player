//! 声明式社区音源规则引擎（API 1.3，`runtime: "rule"`）。
//!
//! 借鉴开源规则化播放器的声明式理念，完全独立以纯 Rust 实现：
//! - **零任意代码执行**：规则仅为纯 JSON 数据（请求模板 + JSONPath-lite / 线性时间正则提取 + 字段变换），
//!   无 JS / WASM 代码执行、无文件读写、无子进程权限；
//! - **最小权限沙箱**：所有 HTTP 请求（含重定向每一跳）与最终解析出的音频流 / 封面 / 视频地址，
//!   均通过与 JS / WASM 相同的 [`HostBridge`] 与 [`Permissions`] 域名白名单校验；
//! - **开箱共享**：支持单文件 `.json`、批量规则数组、社区 `index.json` 仓库与 `fira://rule/<base64url>` 分享码。

use crate::js_host::{HostBridge, HttpTransport, ReqwestTransport};
use crate::manifest::{Capability, PluginManifest, RuntimeKind};
use crate::permission::Permissions;
use crate::runtime::{plugin_error_from_code, PluginRuntime, DEFAULT_CALL_TIMEOUT};
use async_trait::async_trait;
use base64::Engine as _;
use fira_types::{ErrorCode, FiraError, Result};
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};

/// RFC 3986 未保留字符集（与 `encodeURIComponent` 一致：保留 `-` `_` `.` `~`）。
const URL_ENCODE_SET: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'_')
    .remove(b'.')
    .remove(b'~');
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// 社区规则分享链接前缀（Base64URL 无填充编码的规范化规则 JSON）。
pub const RULE_SHARE_PREFIX: &str = "fira://rule/";

/// 单次规则调用允许执行的最大链式 HTTP 请求步数。
const MAX_HTTP_STEPS: usize = 4;

/// 单次搜索或浏览返回的最大条目数上限。
const MAX_EXTRACTED_ITEMS: usize = 200;

/// 单个正则编译后的状态机内存上限（1 MiB，防恶意超大正则）。
const MAX_REGEX_SIZE: usize = 1024 * 1024;

/// 模板展开后的最大输出长度（64 KiB）。
const MAX_TEMPLATE_BYTES: usize = 64 * 1024;

/// 单条导入规则 JSON 的最大体积（512 KiB）。
const MAX_SINGLE_RULE_BYTES: usize = 512 * 1024;

/// 批量导入时单次允许的最大规则条数。
const MAX_IMPORT_BATCH: usize = 64;

/// 声明式规则顶层定义（可内联于 `plugin.json` 的 `rule` 字段，或放在 `entry` 指向的 JSON 文件中）。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RuleSpec {
    /// 规则站点基础地址（HTTPS，供 `{{baseUrl}}` 模板和相对链接补全使用）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_url: Option<String>,
    /// 所有请求默认附带的 HTTP 请求头。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub headers: BTreeMap<String, String>,
    /// 将 Lekis 标准音质（`lossless` / `high` / `normal` / `low`）映射为上游接口参数。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub quality_map: BTreeMap<String, String>,
    /// 搜索曲目规则。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub search: Option<SearchRule>,
    /// 播放地址解析规则。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub stream: Option<StreamRule>,
    /// 公开目录 / 榜单 / 歌单浏览规则。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub browse: Option<BrowseRule>,
    /// 歌词解析规则。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lyrics: Option<LyricsRule>,
    /// 官方视频页规则（仅返回页面 HTTPS 链接）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub video: Option<VideoRule>,
}

/// 单次 HTTP 请求模板。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RequestSpec {
    /// HTTP 方法（默认 `GET`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub method: Option<String>,
    /// 目标 URL 模板（必须是已声明域名内的 HTTPS 地址）。
    pub url: String,
    /// 查询参数模板。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub query: BTreeMap<String, String>,
    /// 请求头模板（会与规则顶层 `headers` 合并）。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub headers: BTreeMap<String, String>,
    /// 可选请求体模板。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub body: Option<String>,
    /// 可选单步超时（毫秒，最大 60000）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout_ms: Option<u64>,
}

/// 链式请求中的前置步骤：发请求并提取变量写入 `{{vars.<key>}}`。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HttpStepSpec {
    /// 本步 HTTP 请求。
    pub request: RequestSpec,
    /// 从本步响应中提取变量供后续步骤使用。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub extract: BTreeMap<String, FieldExtractor>,
}

/// 分页参数策略。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PageParamRule {
    /// 起始页码或偏移量（默认 `1`）。
    #[serde(default = "default_page_start")]
    pub start: u64,
    /// `"page"`（按页递增，默认）或 `"offset"`（按 `limit` 递增）。
    #[serde(default = "default_page_mode")]
    pub mode: String,
}

fn default_page_start() -> u64 {
    1
}

fn default_page_mode() -> String {
    "page".to_string()
}

/// 曲目字段映射。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TrackFieldsRule {
    /// 上游曲目唯一 ID（必填）。
    pub id: FieldExtractor,
    /// 曲目标题（必填）。
    pub title: FieldExtractor,
    /// 艺人名（支持数组、字符串或逗号分隔）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artists: Option<FieldExtractor>,
    /// 专辑名（可选）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<FieldExtractor>,
    /// 时长（毫秒，可选；若是秒或 `mm:ss` 可配合 `transform: ["secToMs"]` / `["mmssToMs"]`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<FieldExtractor>,
    /// 封面 URL（可选）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artwork_url: Option<FieldExtractor>,
    /// 是否需要登录（可选）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub requires_sign_in: Option<FieldExtractor>,
}

/// 搜索能力规则。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchRule {
    /// 可选前置链式请求（例如先拿签名/令牌）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<HttpStepSpec>,
    /// 主搜索请求。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<RequestSpec>,
    /// 从响应中提取曲目数组（JSONPath 如 `$.data.songs[*]`，或带 `all: true` 的正则）。
    pub list: FieldExtractor,
    /// 每条曲目的字段提取规则。
    pub fields: TrackFieldsRule,
    /// 可选下一页游标提取。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_cursor: Option<FieldExtractor>,
    /// 可选页码/偏移量自动翻页规则。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page_param: Option<PageParamRule>,
}

/// 播放地址解析规则。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamRule {
    /// 可选前置链式请求。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<HttpStepSpec>,
    /// 可选单步请求（若同时省略 `steps` 与 `request`，则直接渲染 `url` 模板）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<RequestSpec>,
    /// 最终音频流 URL 提取器（必须落在 `permissions.network` 声明的 HTTPS 域名内）。
    pub url: FieldExtractor,
    /// 可选音频流请求头模板（域名须在 `permissions.requestHeaders` 中声明）。
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub headers: BTreeMap<String, String>,
    /// 可选 MIME 类型提取器。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mime_type: Option<FieldExtractor>,
    /// 可选签名有效期（秒，宿主自动换算为 `expiresAt` 毫秒时间戳）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ttl_sec: Option<u64>,
}

/// 浏览根目录下的静态入口项。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StaticBrowseItem {
    /// `"folder"` / `"playlist"` / `"chart"` / `"album"` / `"artist"`。
    #[serde(default = "default_folder_kind")]
    pub kind: String,
    /// 点击后传入 `browse({ path })` 的路径 ID。
    pub id: String,
    /// 展示标题。
    pub title: String,
    /// 可选副标题。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub subtitle: Option<String>,
    /// 可选封面 URL。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artwork_url: Option<String>,
}

fn default_folder_kind() -> String {
    "folder".to_string()
}

/// 目录项字段映射（用于返回文件夹/榜单/歌单/专辑列表）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FolderFieldsRule {
    /// 目录 ID / 路径。
    pub id: FieldExtractor,
    /// 标题。
    pub title: FieldExtractor,
    /// 可选副标题。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub subtitle: Option<FieldExtractor>,
    /// 可选封面。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artwork_url: Option<FieldExtractor>,
    /// 可选动态项类型提取（覆盖 `itemKind`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kind: Option<FieldExtractor>,
}

/// 动态浏览抓取配置。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BrowseFetchRule {
    /// 可选前置步骤。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<HttpStepSpec>,
    /// 抓取请求。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<RequestSpec>,
    /// 列表提取器。
    pub list: FieldExtractor,
    /// 列表项默认类型：`"track"` / `"folder"` / `"playlist"` / `"chart"` / `"album"` / `"artist"`。
    #[serde(default = "default_folder_kind")]
    pub item_kind: String,
    /// 当 `item_kind == "track"` 时使用的曲目字段映射。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub track_fields: Option<TrackFieldsRule>,
    /// 当 `item_kind != "track"` 时使用的目录字段映射。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder_fields: Option<FolderFieldsRule>,
    /// 可选下一页游标提取。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_cursor: Option<FieldExtractor>,
    /// 可选页码翻页配置。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page_param: Option<PageParamRule>,
}

/// 路径前缀路由规则（例如 `prefix: "playlist:"` 匹配 `playlist:123`，`{{param}}` 为 `123`）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BrowseRouteRule {
    /// 匹配的路径前缀（空字符串作兜底）。
    pub prefix: String,
    /// 命中后的抓取与解析规则。
    #[serde(flatten)]
    pub fetch: BrowseFetchRule,
}

/// 公开浏览规则。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BrowseRule {
    /// 根目录静态入口列表。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub root: Vec<StaticBrowseItem>,
    /// 根目录动态抓取（可与 `root` 合并展示）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub root_request: Option<BrowseFetchRule>,
    /// 子路径前缀路由表。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub routes: Vec<BrowseRouteRule>,
}

/// 歌词规则。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsRule {
    /// 可选前置步骤。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<HttpStepSpec>,
    /// 歌词请求。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<RequestSpec>,
    /// 歌词正文提取器。
    pub content: FieldExtractor,
    /// 可选翻译歌词提取器。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub translation: Option<FieldExtractor>,
    /// 歌词格式：`"plain"` / `"lrc"`（默认）/ `"enhanced_lrc"` / `"ttml"`。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub format: Option<String>,
    /// 可选置信度提示（0~1）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub confidence: Option<f32>,
}

/// 官方视频页规则。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoRule {
    /// 可选前置步骤。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<HttpStepSpec>,
    /// 可选请求。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub request: Option<RequestSpec>,
    /// 官方视频页 HTTPS 链接提取器。
    pub url: FieldExtractor,
    /// 可选页面标题提取器。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<FieldExtractor>,
}

/// 字段提取器：既可简写为字符串（JSONPath / 模板 / 字面量），也可写成对象组合正则与变换管道。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum FieldExtractor {
    /// 简写：`$.xxx` 走 JSONPath（支持 `||` 回退），含 `{{...}}` 走模板，其余为字面量。
    Expr(String),
    /// 完整提取器定义。
    Detailed(DetailedExtractor),
}

/// 完整字段提取器。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DetailedExtractor {
    /// JSONPath 表达式（支持 `||` 备选链）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
    /// Rust 线性时间正则（在原始文本或 `path` 结果字符串上匹配）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub regex: Option<String>,
    /// 正则捕获组编号（数字）或命名组名（字符串），默认捕获组 1（无捕获组时取组 0）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub group: Option<Value>,
    /// 是否提取所有正则匹配为数组（用于 HTML 页面列表抽取，每个匹配暴露 `"0"`, `"1"`, 命名组等键）。
    #[serde(default)]
    pub all: bool,
    /// 模板字符串（`{{value}}` 表示前置提取值，也可引用 `{{vars.*}}` / `{{setting.*}}` / `{{$.field}}`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub template: Option<String>,
    /// 缺省值（提取为空时回退）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default: Option<Value>,
    /// 顺序应用的变换管道。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub transform: Vec<TransformOp>,
}

/// 字段变换操作。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum TransformOp {
    /// 无参变换名称：`trim` / `htmlUnescape` / `urlEncode` / `urlDecode` / `lower` / `upper` /
    /// `secToMs` / `mmssToMs` / `first` / `jsonParse` / `absUrl` / `join`。
    Simple(String),
    /// 带参变换对象：`{ "prefix": "..." }` / `{ "suffix": "..." }` / `{ "join": ", " }` /
    /// `{ "split": "," }` / `{ "replace": ["from", "to"] }` / `{ "regexReplace": ["pat", "to"] }`。
    Param(BTreeMap<String, Value>),
}

impl RuleSpec {
    /// 解析并校验声明式规则 JSON。
    pub fn parse(value: &Value) -> Result<Self> {
        let spec: Self = serde_json::from_value(value.clone())
            .map_err(|e| FiraError::invalid(format!("声明式规则格式无效：{e}")))?;
        spec.validate()?;
        Ok(spec)
    }

    /// 静态校验：检查正则合法性、步数上限、必填字段与 HTTPS 约束。
    pub fn validate(&self) -> Result<()> {
        if let Some(base) = &self.base_url {
            validate_base_url(base)?;
        }
        if self.search.is_none()
            && self.stream.is_none()
            && self.browse.is_none()
            && self.lyrics.is_none()
            && self.video.is_none()
        {
            return Err(FiraError::invalid(
                "声明式规则至少需要定义 search、stream、browse、lyrics 或 video 之一",
            ));
        }
        if let Some(search) = &self.search {
            validate_steps(&search.steps, search.request.is_some())?;
            validate_extractor(&search.list)?;
            validate_track_fields(&search.fields)?;
            if let Some(next) = &search.next_cursor {
                validate_extractor(next)?;
            }
        }
        if let Some(stream) = &self.stream {
            if stream.steps.len() + usize::from(stream.request.is_some()) > MAX_HTTP_STEPS {
                return Err(FiraError::invalid(format!(
                    "stream 请求步数不能超过 {MAX_HTTP_STEPS}"
                )));
            }
            for step in &stream.steps {
                validate_step(step)?;
            }
            validate_extractor(&stream.url)?;
            if let Some(mime) = &stream.mime_type {
                validate_extractor(mime)?;
            }
        }
        if let Some(browse) = &self.browse {
            if let Some(root_req) = &browse.root_request {
                validate_browse_fetch(root_req)?;
            }
            for route in &browse.routes {
                validate_browse_fetch(&route.fetch)?;
            }
        }
        if let Some(lyrics) = &self.lyrics {
            if lyrics.steps.len() + usize::from(lyrics.request.is_some()) > MAX_HTTP_STEPS {
                return Err(FiraError::invalid(format!(
                    "lyrics 请求步数不能超过 {MAX_HTTP_STEPS}"
                )));
            }
            for step in &lyrics.steps {
                validate_step(step)?;
            }
            validate_extractor(&lyrics.content)?;
            if let Some(t) = &lyrics.translation {
                validate_extractor(t)?;
            }
        }
        if let Some(video) = &self.video {
            if video.steps.len() + usize::from(video.request.is_some()) > MAX_HTTP_STEPS {
                return Err(FiraError::invalid(format!(
                    "video 请求步数不能超过 {MAX_HTTP_STEPS}"
                )));
            }
            for step in &video.steps {
                validate_step(step)?;
            }
            validate_extractor(&video.url)?;
            if let Some(t) = &video.title {
                validate_extractor(t)?;
            }
        }
        Ok(())
    }

    /// 本规则实际声明的能力集合。
    pub fn capabilities(&self) -> Vec<Capability> {
        let mut caps = Vec::new();
        if self.search.is_some() {
            caps.push(Capability::Search);
        }
        if self.browse.is_some() {
            caps.push(Capability::Browse);
        }
        if self.stream.is_some() {
            caps.push(Capability::Stream);
        }
        if self.lyrics.is_some() {
            caps.push(Capability::Lyrics);
        }
        if self.video.is_some() {
            caps.push(Capability::Video);
        }
        caps
    }
}

fn validate_base_url(raw: &str) -> Result<()> {
    let parsed = url::Url::parse(raw.trim())
        .map_err(|e| FiraError::invalid(format!("baseUrl 无效：{e}")))?;
    let host = parsed.host_str().unwrap_or_default();
    if crate::permission::is_blocked_metadata_or_unspecified_host(host)
        || crate::permission::is_loopback_host(host)
    {
        return Err(FiraError::invalid(
            "baseUrl 不允许指向云元数据、未指定或本机回环地址",
        ));
    }
    if parsed.scheme() != "https" {
        return Err(FiraError::invalid("baseUrl 必须使用 HTTPS"));
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(FiraError::invalid("baseUrl 不能包含用户名或密码"));
    }
    Ok(())
}

fn validate_steps(steps: &[HttpStepSpec], has_main: bool) -> Result<()> {
    let total = steps.len() + usize::from(has_main);
    if total == 0 {
        return Err(FiraError::invalid(
            "搜索或动态浏览规则至少需要一个 HTTP 请求",
        ));
    }
    if total > MAX_HTTP_STEPS {
        return Err(FiraError::invalid(format!(
            "单次规则调用最多允许 {MAX_HTTP_STEPS} 步 HTTP 请求"
        )));
    }
    for step in steps {
        validate_step(step)?;
    }
    Ok(())
}

fn validate_step(step: &HttpStepSpec) -> Result<()> {
    if step.request.url.trim().is_empty() {
        return Err(FiraError::invalid("规则步骤的 request.url 不能为空"));
    }
    for extractor in step.extract.values() {
        validate_extractor(extractor)?;
    }
    Ok(())
}

fn validate_browse_fetch(fetch: &BrowseFetchRule) -> Result<()> {
    validate_steps(&fetch.steps, fetch.request.is_some())?;
    validate_extractor(&fetch.list)?;
    if let Some(tf) = &fetch.track_fields {
        validate_track_fields(tf)?;
    }
    if let Some(ff) = &fetch.folder_fields {
        validate_extractor(&ff.id)?;
        validate_extractor(&ff.title)?;
        if let Some(sub) = &ff.subtitle {
            validate_extractor(sub)?;
        }
        if let Some(art) = &ff.artwork_url {
            validate_extractor(art)?;
        }
        if let Some(kind) = &ff.kind {
            validate_extractor(kind)?;
        }
    }
    if fetch.item_kind == "track" && fetch.track_fields.is_none() {
        return Err(FiraError::invalid("浏览曲目列表需要提供 trackFields"));
    }
    if fetch.item_kind != "track" && fetch.folder_fields.is_none() {
        return Err(FiraError::invalid("浏览目录列表需要提供 folderFields"));
    }
    if let Some(next) = &fetch.next_cursor {
        validate_extractor(next)?;
    }
    Ok(())
}

fn validate_track_fields(fields: &TrackFieldsRule) -> Result<()> {
    validate_extractor(&fields.id)?;
    validate_extractor(&fields.title)?;
    if let Some(e) = &fields.artists {
        validate_extractor(e)?;
    }
    if let Some(e) = &fields.album {
        validate_extractor(e)?;
    }
    if let Some(e) = &fields.duration_ms {
        validate_extractor(e)?;
    }
    if let Some(e) = &fields.artwork_url {
        validate_extractor(e)?;
    }
    if let Some(e) = &fields.requires_sign_in {
        validate_extractor(e)?;
    }
    Ok(())
}

fn validate_extractor(ext: &FieldExtractor) -> Result<()> {
    if let FieldExtractor::Detailed(det) = ext {
        if let Some(pat) = &det.regex {
            compile_regex(pat)?;
        }
        for op in &det.transform {
            if let TransformOp::Param(map) = op {
                if let Some(Value::Array(pair)) = map.get("regexReplace") {
                    if let Some(pat) = pair.first().and_then(Value::as_str) {
                        compile_regex(pat)?;
                    }
                }
            }
        }
    }
    Ok(())
}

fn compile_regex(pattern: &str) -> Result<Regex> {
    RegexBuilder::new(pattern)
        .size_limit(MAX_REGEX_SIZE)
        .dfa_size_limit(MAX_REGEX_SIZE)
        .build()
        .map_err(|e| FiraError::invalid(format!("规则正则表达式无效：{e}")))
}

/// 声明式规则运行时（零任意代码执行，与 `JsRuntime`/`WasmRuntime` 共用 [`PluginRuntime`] 接口）。
pub struct RuleRuntime {
    manifest: PluginManifest,
    spec: Arc<RuleSpec>,
    capabilities: Vec<Capability>,
    host: Arc<HostBridge>,
    call_timeout: Duration,
}

impl std::fmt::Debug for RuleRuntime {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("RuleRuntime")
            .field("id", &self.manifest.id)
            .field("capabilities", &self.capabilities)
            .field("call_timeout", &self.call_timeout)
            .finish_non_exhaustive()
    }
}

impl RuleRuntime {
    /// 用默认 HTTP 传输层加载声明式规则。
    pub fn load(
        manifest: PluginManifest,
        permissions: Permissions,
        spec: RuleSpec,
    ) -> Result<Self> {
        Self::load_with_transport(
            manifest,
            permissions,
            spec,
            Arc::new(ReqwestTransport::new()),
        )
    }

    /// 使用自定义 [`HttpTransport`] 加载声明式规则（供单元测试注入 mock）。
    pub fn load_with_transport(
        manifest: PluginManifest,
        permissions: Permissions,
        spec: RuleSpec,
        transport: Arc<dyn HttpTransport>,
    ) -> Result<Self> {
        if manifest.runtime != RuntimeKind::Rule {
            return Err(FiraError::invalid(
                "RuleRuntime 仅接受 runtime == \"rule\" 的清单",
            ));
        }
        spec.validate()?;
        let capabilities = spec.capabilities();
        let host = Arc::new(HostBridge::new(&manifest, permissions, transport));
        Ok(Self {
            manifest,
            spec: Arc::new(spec),
            capabilities,
            host,
            call_timeout: DEFAULT_CALL_TIMEOUT,
        })
    }

    /// 设置单次调用超时时间。
    pub fn set_call_timeout(&mut self, timeout: Duration) {
        self.call_timeout = timeout;
    }

    /// 恢复私有存储（保持与 JS / WASM 运行时接口一致）。
    pub fn restore_storage(&self, entries: BTreeMap<String, String>) -> Result<()> {
        self.host.restore_storage(entries)
    }

    /// 快照私有存储。
    pub fn storage_snapshot(&self) -> Result<BTreeMap<String, String>> {
        self.host.storage_snapshot()
    }

    /// 注入多语言词条。
    pub fn set_translations(&self, values: BTreeMap<String, String>) -> Result<()> {
        self.host.set_translations(values)
    }
}

#[async_trait]
impl PluginRuntime for RuleRuntime {
    fn manifest(&self) -> &PluginManifest {
        &self.manifest
    }

    fn capabilities(&self) -> &[Capability] {
        &self.capabilities
    }

    fn storage_snapshot(&self) -> Result<BTreeMap<String, String>> {
        self.host.storage_snapshot()
    }

    fn restore_storage(&self, entries: BTreeMap<String, String>) -> Result<()> {
        self.host.restore_storage(entries)
    }

    fn settings_snapshot(&self) -> Result<BTreeMap<String, serde_json::Value>> {
        self.host.settings_snapshot()
    }

    fn restore_settings(&self, values: BTreeMap<String, serde_json::Value>) -> Result<()> {
        self.host.restore_settings(values)
    }

    fn set_locale(&self, locale: &str) -> Result<()> {
        self.host.set_locale(locale)
    }

    fn set_translations(&self, values: BTreeMap<String, String>) -> Result<()> {
        self.host.set_translations(values)
    }

    async fn call(&self, capability: Capability, params: Value) -> Result<Value> {
        let spec = self.spec.clone();
        let host = self.host.clone();
        let timeout = self.call_timeout;
        tokio::task::spawn_blocking(move || {
            execute_capability(&spec, &host, capability, params, timeout)
        })
        .await
        .map_err(|e| FiraError::internal(format!("规则执行任务异常：{e}")))?
    }
}

/// 规则执行上下文（参数、前置步骤变量、基础地址与设置访问）。
struct EvalContext<'a> {
    spec: &'a RuleSpec,
    host: &'a HostBridge,
    params: BTreeMap<String, String>,
    vars: BTreeMap<String, Value>,
    deadline: Instant,
}

impl<'a> EvalContext<'a> {
    fn new(spec: &'a RuleSpec, host: &'a HostBridge, timeout: Duration) -> Self {
        let mut params = BTreeMap::new();
        if let Some(base) = &spec.base_url {
            params.insert(
                "baseUrl".to_string(),
                base.trim().trim_end_matches('/').to_string(),
            );
        }
        Self {
            spec,
            host,
            params,
            vars: BTreeMap::new(),
            deadline: Instant::now() + timeout,
        }
    }

    fn remaining_ms(&self) -> Result<u64> {
        let now = Instant::now();
        if now >= self.deadline {
            return Err(FiraError::new(ErrorCode::Network, "规则调用超时"));
        }
        Ok(u64::try_from(self.deadline.duration_since(now).as_millis())
            .unwrap_or(60_000)
            .max(1))
    }

    fn fetch_request(&self, req: &RequestSpec) -> Result<ResponsePayload> {
        let url_rendered = render_template(&req.url, self, None, None, true)?;
        let mut headers = BTreeMap::new();
        for (k, v) in &self.spec.headers {
            headers.insert(k.clone(), render_template(v, self, None, None, false)?);
        }
        for (k, v) in &req.headers {
            headers.insert(k.clone(), render_template(v, self, None, None, false)?);
        }
        let mut query = serde_json::Map::new();
        for (k, v) in &req.query {
            let rendered = render_template(v, self, None, None, false)?;
            if !rendered.is_empty() {
                query.insert(k.clone(), Value::String(rendered));
            }
        }
        let body = match &req.body {
            Some(tpl) => Some(render_template(tpl, self, None, None, false)?),
            None => None,
        };
        let remaining = self.remaining_ms()?;
        let timeout_ms = req.timeout_ms.unwrap_or(15_000).min(remaining).min(60_000);
        let http_spec = json!({
            "url": url_rendered,
            "method": req.method.as_deref().unwrap_or("GET"),
            "headers": headers,
            "query": query,
            "body": body,
            "timeoutMs": timeout_ms,
        });
        let raw_resp = self.host.http_json(&http_spec.to_string()).map_err(|err| {
            plugin_error_from_code(err.code)
                .map(|pe| {
                    let base: FiraError = pe.into();
                    FiraError::new(base.code, err.message.clone())
                })
                .unwrap_or_else(|| FiraError::new(ErrorCode::Network, err.message))
        })?;
        let envelope: Value = serde_json::from_str(&raw_resp)
            .map_err(|e| FiraError::internal(format!("规则 HTTP 响应封装无效：{e}")))?;
        let status = envelope.get("status").and_then(Value::as_u64).unwrap_or(0);
        if status == 429 {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "上游接口限流（HTTP 429）",
            ));
        }
        if status == 401 || status == 403 {
            return Err(FiraError::new(
                ErrorCode::Auth,
                format!("上游接口拒绝访问（HTTP {status}）"),
            ));
        }
        if !(200..300).contains(&status) {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("上游接口返回异常状态码 HTTP {status}"),
            ));
        }
        let text = envelope
            .get("text")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let parsed_json = serde_json::from_str::<Value>(&text).ok();
        Ok(ResponsePayload { text, parsed_json })
    }

    fn run_steps(
        &mut self,
        steps: &[HttpStepSpec],
        main_request: Option<&RequestSpec>,
    ) -> Result<Option<ResponsePayload>> {
        let mut last = None;
        for step in steps {
            let payload = self.fetch_request(&step.request)?;
            for (var_name, extractor) in &step.extract {
                let extracted = eval_extractor(extractor, &payload, None, self)?;
                if !extracted.is_null() {
                    self.vars.insert(var_name.clone(), extracted);
                }
            }
            last = Some(payload);
        }
        if let Some(req) = main_request {
            last = Some(self.fetch_request(req)?);
        }
        Ok(last)
    }
}

struct ResponsePayload {
    text: String,
    parsed_json: Option<Value>,
}

fn execute_capability(
    spec: &RuleSpec,
    host: &HostBridge,
    capability: Capability,
    params: Value,
    timeout: Duration,
) -> Result<Value> {
    let mut ctx = EvalContext::new(spec, host, timeout);
    match capability {
        Capability::Search => execute_search(spec, &mut ctx, &params),
        Capability::Stream => execute_stream(spec, &mut ctx, &params),
        Capability::Browse => execute_browse(spec, &mut ctx, &params),
        Capability::Lyrics => execute_lyrics(spec, &mut ctx, &params),
        Capability::Video => execute_video(spec, &mut ctx, &params),
        _ => Err(FiraError::unsupported("该声明式规则未实现此能力")),
    }
}

fn execute_search(spec: &RuleSpec, ctx: &mut EvalContext<'_>, params: &Value) -> Result<Value> {
    let search = spec
        .search
        .as_ref()
        .ok_or_else(|| FiraError::unsupported("规则未定义搜索能力"))?;
    let query = params
        .get("query")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    let limit = params
        .get("limit")
        .and_then(Value::as_u64)
        .unwrap_or(25)
        .clamp(1, 100);
    let cursor = params
        .get("cursor")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty());

    let (page, offset) = compute_pagination(search.page_param.as_ref(), cursor, limit);
    ctx.params.insert("query".into(), query.to_string());
    ctx.params.insert("limit".into(), limit.to_string());
    ctx.params.insert("page".into(), page.to_string());
    ctx.params.insert("offset".into(), offset.to_string());
    if let Some(c) = cursor {
        ctx.params.insert("cursor".into(), c.to_string());
    }

    let payload = ctx
        .run_steps(&search.steps, search.request.as_ref())?
        .ok_or_else(|| FiraError::invalid("搜索规则缺少请求定义"))?;

    let list_val = eval_extractor(&search.list, &payload, None, ctx)?;
    let raw_items = match list_val {
        Value::Array(items) => items,
        Value::Null => Vec::new(),
        single => vec![single],
    };

    let mut tracks = Vec::new();
    for raw in raw_items.into_iter().take(MAX_EXTRACTED_ITEMS) {
        if let Some(track) = extract_track_item(&search.fields, &payload, &raw, ctx)? {
            tracks.push(track);
        }
    }

    let next = resolve_next_cursor(
        search.next_cursor.as_ref(),
        search.page_param.as_ref(),
        &payload,
        ctx,
        page,
        offset,
        limit,
        tracks.len(),
    )?;

    let mut out = json!({ "items": tracks });
    if let Some(next_cursor) = next {
        out["next"] = Value::String(next_cursor);
    }
    Ok(out)
}

fn execute_stream(spec: &RuleSpec, ctx: &mut EvalContext<'_>, params: &Value) -> Result<Value> {
    let stream = spec
        .stream
        .as_ref()
        .ok_or_else(|| FiraError::unsupported("规则未定义播放流解析能力"))?;
    let id = params
        .get("id")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("stream 缺少曲目 id"))?;
    let raw_quality = params
        .get("quality")
        .and_then(Value::as_str)
        .unwrap_or("high");
    let mapped_quality = spec
        .quality_map
        .get(raw_quality)
        .map(String::as_str)
        .unwrap_or(raw_quality);

    ctx.params.insert("id".into(), id.to_string());
    ctx.params
        .insert("quality".into(), mapped_quality.to_string());
    ctx.params
        .insert("rawQuality".into(), raw_quality.to_string());

    let payload = ctx
        .run_steps(&stream.steps, stream.request.as_ref())?
        .unwrap_or(ResponsePayload {
            text: String::new(),
            parsed_json: None,
        });

    let url_val = eval_extractor(&stream.url, &payload, None, ctx)?;
    let url = value_to_nonempty_string(&url_val)
        .ok_or_else(|| FiraError::not_found("规则未能解析出有效的播放地址"))?;
    if !ctx.host.permissions().allows_url(&url) {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "规则解析出的播放地址不在已声明的网络域名白名单内",
        ));
    }

    let mut headers = BTreeMap::new();
    for (k, v) in &stream.headers {
        let rendered = render_template(v, ctx, payload.parsed_json.as_ref(), None, false)?;
        if !rendered.is_empty() {
            headers.insert(k.clone(), rendered);
        }
    }

    let mut out = json!({ "url": url });
    if !headers.is_empty() {
        out["headers"] = json!(headers);
    }
    if let Some(mime_ext) = &stream.mime_type {
        let val = eval_extractor(mime_ext, &payload, None, ctx)?;
        if let Some(mime) = value_to_nonempty_string(&val) {
            out["mimeType"] = Value::String(mime);
        }
    }
    if let Some(ttl_sec) = stream.ttl_sec {
        let expires = (fira_types::now_ms() as u64).saturating_add(ttl_sec.saturating_mul(1000));
        out["expiresAt"] = json!(expires);
    }
    Ok(out)
}

fn execute_browse(spec: &RuleSpec, ctx: &mut EvalContext<'_>, params: &Value) -> Result<Value> {
    let browse = spec
        .browse
        .as_ref()
        .ok_or_else(|| FiraError::unsupported("规则未定义公开浏览能力"))?;
    let path = params
        .get("path")
        .and_then(Value::as_str)
        .unwrap_or("")
        .trim();
    let limit = params
        .get("limit")
        .and_then(Value::as_u64)
        .unwrap_or(100)
        .clamp(1, 200);
    let cursor = params
        .get("cursor")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty());

    ctx.params.insert("path".into(), path.to_string());
    ctx.params.insert("limit".into(), limit.to_string());
    if let Some(c) = cursor {
        ctx.params.insert("cursor".into(), c.to_string());
    }

    if path.is_empty() {
        let mut items: Vec<Value> = if cursor.is_none() {
            browse
                .root
                .iter()
                .map(|entry| {
                    let mut obj = json!({
                        "kind": entry.kind,
                        "id": entry.id,
                        "title": entry.title,
                    });
                    if let Some(sub) = &entry.subtitle {
                        obj["subtitle"] = Value::String(sub.clone());
                    }
                    if let Some(art) = &entry.artwork_url {
                        obj["artworkUrl"] = Value::String(art.clone());
                    }
                    obj
                })
                .collect()
        } else {
            Vec::new()
        };
        let mut next = None;
        if let Some(root_req) = &browse.root_request {
            let (fetched, next_cursor) = execute_browse_fetch(root_req, ctx, cursor, limit)?;
            items.extend(fetched);
            next = next_cursor;
        }
        let mut out = json!({ "items": items });
        if let Some(n) = next {
            out["next"] = Value::String(n);
        }
        return Ok(out);
    }

    // 优先匹配最长的前缀路由，避免空前缀吞掉精确前缀。
    let route = browse
        .routes
        .iter()
        .filter(|r| path.starts_with(&r.prefix))
        .max_by_key(|r| r.prefix.len())
        .ok_or_else(|| FiraError::not_found(format!("规则未匹配到浏览路径：{path}")))?;

    let suffix = path.strip_prefix(&route.prefix).unwrap_or("");
    ctx.params.insert("param".into(), suffix.to_string());
    ctx.params.insert("id".into(), suffix.to_string());

    let (items, next) = execute_browse_fetch(&route.fetch, ctx, cursor, limit)?;
    let mut out = json!({ "items": items });
    if let Some(n) = next {
        out["next"] = Value::String(n);
    }
    Ok(out)
}

fn execute_browse_fetch(
    fetch: &BrowseFetchRule,
    ctx: &mut EvalContext<'_>,
    cursor: Option<&str>,
    limit: u64,
) -> Result<(Vec<Value>, Option<String>)> {
    let (page, offset) = compute_pagination(fetch.page_param.as_ref(), cursor, limit);
    ctx.params.insert("page".into(), page.to_string());
    ctx.params.insert("offset".into(), offset.to_string());

    let payload = ctx
        .run_steps(&fetch.steps, fetch.request.as_ref())?
        .ok_or_else(|| FiraError::invalid("浏览规则缺少请求定义"))?;

    let list_val = eval_extractor(&fetch.list, &payload, None, ctx)?;
    let raw_items = match list_val {
        Value::Array(items) => items,
        Value::Null => Vec::new(),
        single => vec![single],
    };

    let mut out = Vec::new();
    for raw in raw_items.into_iter().take(MAX_EXTRACTED_ITEMS) {
        if fetch.item_kind == "track" {
            let Some(fields) = &fetch.track_fields else {
                continue;
            };
            if let Some(mut track) = extract_track_item(fields, &payload, &raw, ctx)? {
                track["kind"] = Value::String("track".to_string());
                out.push(track);
            }
        } else if let Some(fields) = &fetch.folder_fields {
            let id =
                value_to_nonempty_string(&eval_extractor(&fields.id, &payload, Some(&raw), ctx)?);
            let title = value_to_nonempty_string(&eval_extractor(
                &fields.title,
                &payload,
                Some(&raw),
                ctx,
            )?);
            let (Some(id), Some(title)) = (id, title) else {
                continue;
            };
            let kind = match &fields.kind {
                Some(ext) => {
                    value_to_nonempty_string(&eval_extractor(ext, &payload, Some(&raw), ctx)?)
                        .unwrap_or_else(|| fetch.item_kind.clone())
                }
                None => fetch.item_kind.clone(),
            };
            let mut obj = json!({
                "kind": kind,
                "id": id,
                "title": title,
            });
            if let Some(ext) = &fields.subtitle {
                if let Some(sub) =
                    value_to_nonempty_string(&eval_extractor(ext, &payload, Some(&raw), ctx)?)
                {
                    obj["subtitle"] = Value::String(sub);
                }
            }
            if let Some(ext) = &fields.artwork_url {
                if let Some(art) =
                    value_to_nonempty_string(&eval_extractor(ext, &payload, Some(&raw), ctx)?)
                {
                    obj["artworkUrl"] = Value::String(art);
                }
            }
            out.push(obj);
        }
    }

    let next = resolve_next_cursor(
        fetch.next_cursor.as_ref(),
        fetch.page_param.as_ref(),
        &payload,
        ctx,
        page,
        offset,
        limit,
        out.len(),
    )?;
    Ok((out, next))
}

fn execute_lyrics(spec: &RuleSpec, ctx: &mut EvalContext<'_>, params: &Value) -> Result<Value> {
    let lyrics = spec
        .lyrics
        .as_ref()
        .ok_or_else(|| FiraError::unsupported("规则未定义歌词能力"))?;
    if let Some(id) = params.get("id").and_then(Value::as_str) {
        ctx.params.insert("id".into(), id.to_string());
    }
    if let Some(track) = params.get("track").and_then(Value::as_object) {
        if let Some(title) = track.get("title").and_then(Value::as_str) {
            ctx.params.insert("title".into(), title.to_string());
        }
        if let Some(artists) = track.get("artists").and_then(Value::as_array) {
            let joined = artists
                .iter()
                .filter_map(Value::as_str)
                .collect::<Vec<_>>()
                .join(", ");
            ctx.params.insert("artist".into(), joined);
        }
        if let Some(album) = track.get("album").and_then(Value::as_str) {
            ctx.params.insert("album".into(), album.to_string());
        }
    }

    let payload = ctx
        .run_steps(&lyrics.steps, lyrics.request.as_ref())?
        .unwrap_or(ResponsePayload {
            text: String::new(),
            parsed_json: None,
        });
    let content = value_to_nonempty_string(&eval_extractor(&lyrics.content, &payload, None, ctx)?)
        .ok_or_else(|| FiraError::not_found("未匹配到歌词"))?;

    let translation = match &lyrics.translation {
        Some(ext) => value_to_nonempty_string(&eval_extractor(ext, &payload, None, ctx)?),
        None => None,
    };
    let merged = match translation {
        Some(t) => format!("{content}\n{t}"),
        None => content,
    };
    let format = lyrics.format.as_deref().unwrap_or("lrc");
    let mut out = json!({
        "format": format,
        "content": merged,
    });
    if let Some(conf) = lyrics.confidence {
        out["confidence"] = json!(conf.clamp(0.0, 1.0));
    }
    Ok(out)
}

fn execute_video(spec: &RuleSpec, ctx: &mut EvalContext<'_>, params: &Value) -> Result<Value> {
    let video = spec
        .video
        .as_ref()
        .ok_or_else(|| FiraError::unsupported("规则未定义官方视频页能力"))?;
    if let Some(id) = params
        .get("id")
        .or_else(|| params.get("externalId"))
        .and_then(Value::as_str)
    {
        ctx.params.insert("id".into(), id.to_string());
    }
    if let Some(title) = params.get("title").and_then(Value::as_str) {
        ctx.params.insert("title".into(), title.to_string());
    }
    let payload = ctx
        .run_steps(&video.steps, video.request.as_ref())?
        .unwrap_or(ResponsePayload {
            text: String::new(),
            parsed_json: None,
        });
    let url = value_to_nonempty_string(&eval_extractor(&video.url, &payload, None, ctx)?)
        .ok_or_else(|| FiraError::not_found("未能解析出视频页面地址"))?;
    if !ctx.host.permissions().allows_url(&url) {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "规则解析出的视频页面地址不在已声明的网络域名白名单内",
        ));
    }
    let mut out = json!({ "url": url });
    if let Some(ext) = &video.title {
        if let Some(title) = value_to_nonempty_string(&eval_extractor(ext, &payload, None, ctx)?) {
            out["title"] = Value::String(title);
        }
    }
    Ok(out)
}

fn extract_track_item(
    fields: &TrackFieldsRule,
    payload: &ResponsePayload,
    item: &Value,
    ctx: &EvalContext<'_>,
) -> Result<Option<Value>> {
    let id = value_to_nonempty_string(&eval_extractor(&fields.id, payload, Some(item), ctx)?);
    let title = value_to_nonempty_string(&eval_extractor(&fields.title, payload, Some(item), ctx)?);
    let (Some(id), Some(title)) = (id, title) else {
        return Ok(None);
    };

    let artists = match &fields.artists {
        Some(ext) => value_to_artists(&eval_extractor(ext, payload, Some(item), ctx)?),
        None => Vec::new(),
    };
    let album = match &fields.album {
        Some(ext) => value_to_nonempty_string(&eval_extractor(ext, payload, Some(item), ctx)?),
        None => None,
    };
    let duration_ms = match &fields.duration_ms {
        Some(ext) => value_to_u64(&eval_extractor(ext, payload, Some(item), ctx)?).unwrap_or(0),
        None => 0,
    };
    let artwork_url = match &fields.artwork_url {
        Some(ext) => value_to_nonempty_string(&eval_extractor(ext, payload, Some(item), ctx)?),
        None => None,
    };
    let requires_sign_in = match &fields.requires_sign_in {
        Some(ext) => eval_extractor(ext, payload, Some(item), ctx)?
            .as_bool()
            .unwrap_or(false),
        None => false,
    };

    let mut obj = json!({
        "id": id,
        "title": title,
        "artists": artists,
        "durationMs": duration_ms,
    });
    if let Some(a) = album {
        obj["album"] = Value::String(a);
    }
    if let Some(art) = artwork_url {
        obj["artworkUrl"] = Value::String(art);
    }
    if requires_sign_in {
        obj["requiresSignIn"] = Value::Bool(true);
    }
    Ok(Some(obj))
}

fn compute_pagination(
    rule: Option<&PageParamRule>,
    cursor: Option<&str>,
    limit: u64,
) -> (u64, u64) {
    let start = rule.map_or(1, |r| r.start);
    let mode = rule.map_or("page", |r| r.mode.as_str());
    if let Some(parsed) = cursor.and_then(|c| c.parse::<u64>().ok()) {
        if mode == "offset" {
            let page = parsed / limit.max(1) + start;
            (page, parsed)
        } else {
            let offset = parsed.saturating_sub(start).saturating_mul(limit);
            (parsed, offset)
        }
    } else if mode == "offset" {
        (1, start)
    } else {
        (start, 0)
    }
}

#[allow(clippy::too_many_arguments)]
fn resolve_next_cursor(
    next_ext: Option<&FieldExtractor>,
    page_param: Option<&PageParamRule>,
    payload: &ResponsePayload,
    ctx: &EvalContext<'_>,
    page: u64,
    offset: u64,
    limit: u64,
    returned_count: usize,
) -> Result<Option<String>> {
    if let Some(ext) = next_ext {
        let val = eval_extractor(ext, payload, None, ctx)?;
        return Ok(value_to_nonempty_string(&val));
    }
    if let Some(pp) = page_param {
        if returned_count >= limit as usize && returned_count > 0 {
            if pp.mode == "offset" {
                return Ok(Some(
                    offset.saturating_add(returned_count as u64).to_string(),
                ));
            }
            return Ok(Some(page.saturating_add(1).to_string()));
        }
    }
    Ok(None)
}

/// 执行字段提取器（JSONPath-lite / 线性正则 / 模板 / 管道变换）。
fn eval_extractor(
    extractor: &FieldExtractor,
    payload: &ResponsePayload,
    item: Option<&Value>,
    ctx: &EvalContext<'_>,
) -> Result<Value> {
    let root = item.or(payload.parsed_json.as_ref());
    match extractor {
        FieldExtractor::Expr(expr) => {
            if expr.contains("{{") {
                let rendered = render_template(expr, ctx, root, None, false)?;
                return Ok(if rendered.is_empty() {
                    Value::Null
                } else {
                    Value::String(rendered)
                });
            }
            if expr.trim_start().starts_with('$') {
                return Ok(root
                    .map(|v| eval_json_path_chain(v, expr))
                    .unwrap_or(Value::Null));
            }
            Ok(Value::String(expr.clone()))
        }
        FieldExtractor::Detailed(det) => {
            let mut val = if let Some(path) = &det.path {
                root.map(|v| eval_json_path_chain(v, path))
                    .unwrap_or(Value::Null)
            } else if det.regex.is_some() {
                match item {
                    Some(Value::String(s)) => Value::String(s.clone()),
                    Some(other) => Value::String(other.to_string()),
                    None => Value::String(payload.text.clone()),
                }
            } else {
                Value::Null
            };

            if let Some(pattern) = &det.regex {
                let source_text = match &val {
                    Value::String(s) => s.clone(),
                    Value::Null => String::new(),
                    other => other.to_string(),
                };
                val = eval_regex(&source_text, pattern, det.group.as_ref(), det.all)?;
            }

            for op in &det.transform {
                val = apply_transform(val, op, ctx)?;
            }

            if let Some(tpl) = &det.template {
                let val_str = value_to_string_lossy(&val);
                let rendered = render_template(tpl, ctx, root, Some(&val_str), false)?;
                val = if rendered.is_empty() {
                    Value::Null
                } else {
                    Value::String(rendered)
                };
            }

            if is_empty_value(&val) {
                if let Some(default) = &det.default {
                    val = default.clone();
                }
            }
            Ok(val)
        }
    }
}

fn eval_regex(text: &str, pattern: &str, group: Option<&Value>, all: bool) -> Result<Value> {
    let re = compile_regex(pattern)?;
    if all {
        let mut matches = Vec::new();
        for caps in re.captures_iter(text).take(MAX_EXTRACTED_ITEMS) {
            if let Some(g) = group {
                if let Some(v) = extract_capture(&caps, g) {
                    matches.push(Value::String(v));
                }
            } else {
                let mut map = serde_json::Map::new();
                for idx in 0..caps.len() {
                    if let Some(m) = caps.get(idx) {
                        map.insert(idx.to_string(), Value::String(m.as_str().to_string()));
                    }
                }
                for name in re.capture_names().flatten() {
                    if let Some(m) = caps.name(name) {
                        map.insert(name.to_string(), Value::String(m.as_str().to_string()));
                    }
                }
                matches.push(Value::Object(map));
            }
        }
        return Ok(Value::Array(matches));
    }

    let Some(caps) = re.captures(text) else {
        return Ok(Value::Null);
    };
    if let Some(g) = group {
        return Ok(extract_capture(&caps, g)
            .map(Value::String)
            .unwrap_or(Value::Null));
    }
    let picked = if caps.len() > 1 {
        caps.get(1)
    } else {
        caps.get(0)
    };
    Ok(picked
        .map(|m| Value::String(m.as_str().to_string()))
        .unwrap_or(Value::Null))
}

fn extract_capture(caps: &regex::Captures<'_>, group: &Value) -> Option<String> {
    if let Some(idx) = group.as_u64() {
        return caps.get(idx as usize).map(|m| m.as_str().to_string());
    }
    if let Some(name) = group.as_str() {
        return caps.name(name).map(|m| m.as_str().to_string());
    }
    None
}

fn apply_transform(val: Value, op: &TransformOp, ctx: &EvalContext<'_>) -> Result<Value> {
    match op {
        TransformOp::Simple(name) => match name.as_str() {
            "trim" => Ok(map_string_value(val, |s| s.trim().to_string())),
            "lower" => Ok(map_string_value(val, |s| s.to_lowercase())),
            "upper" => Ok(map_string_value(val, |s| s.to_uppercase())),
            "htmlUnescape" => Ok(map_string_value(val, html_unescape)),
            "urlEncode" => Ok(map_string_value(val, |s| {
                utf8_percent_encode(s, URL_ENCODE_SET).to_string()
            })),
            "urlDecode" => Ok(map_string_value(val, |s| {
                percent_encoding::percent_decode_str(s)
                    .decode_utf8_lossy()
                    .into_owned()
            })),
            "secToMs" => Ok(value_to_f64(&val)
                .map(|s| json!((s.max(0.0) * 1000.0).round() as u64))
                .unwrap_or(Value::Null)),
            "mmssToMs" => Ok(parse_mmss_to_ms(&value_to_string_lossy(&val))
                .map(|ms| json!(ms))
                .unwrap_or(Value::Null)),
            "first" => Ok(match val {
                Value::Array(mut arr) => arr.drain(..).next().unwrap_or(Value::Null),
                other => other,
            }),
            "join" => Ok(join_value(val, ", ")),
            "jsonParse" => Ok(match val {
                Value::String(s) => serde_json::from_str::<Value>(&s).unwrap_or(Value::Null),
                other => other,
            }),
            "absUrl" => Ok(resolve_abs_url(val, ctx.spec.base_url.as_deref())),
            _ => Ok(val),
        },
        TransformOp::Param(map) => {
            let mut cur = val;
            for (k, arg) in map {
                cur = match k.as_str() {
                    "prefix" => {
                        let p = arg.as_str().unwrap_or("");
                        map_string_value(cur, |s| format!("{p}{s}"))
                    }
                    "suffix" => {
                        let suf = arg.as_str().unwrap_or("");
                        map_string_value(cur, |s| format!("{s}{suf}"))
                    }
                    "join" => join_value(cur, arg.as_str().unwrap_or(", ")),
                    "split" => {
                        let sep = arg.as_str().unwrap_or(",");
                        let text = value_to_string_lossy(&cur);
                        let parts: Vec<Value> = text
                            .split(sep)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                            .map(|s| Value::String(s.to_string()))
                            .collect();
                        Value::Array(parts)
                    }
                    "replace" => {
                        if let Some(arr) = arg.as_array() {
                            let from = arr.first().and_then(Value::as_str).unwrap_or("");
                            let to = arr.get(1).and_then(Value::as_str).unwrap_or("");
                            map_string_value(cur, |s| s.replace(from, to))
                        } else {
                            cur
                        }
                    }
                    "regexReplace" => {
                        if let Some(arr) = arg.as_array() {
                            let pat = arr.first().and_then(Value::as_str).unwrap_or("");
                            let to = arr.get(1).and_then(Value::as_str).unwrap_or("");
                            let re = compile_regex(pat)?;
                            map_string_value(cur, |s| re.replace_all(s, to).into_owned())
                        } else {
                            cur
                        }
                    }
                    _ => cur,
                };
            }
            Ok(cur)
        }
    }
}

fn map_string_value<F: Fn(&str) -> String>(val: Value, f: F) -> Value {
    match val {
        Value::String(s) => Value::String(f(&s)),
        Value::Array(items) => Value::Array(
            items
                .into_iter()
                .map(|v| match v {
                    Value::String(s) => Value::String(f(&s)),
                    other => other,
                })
                .collect(),
        ),
        other => other,
    }
}

fn join_value(val: Value, sep: &str) -> Value {
    match val {
        Value::Array(items) => {
            let joined = items
                .iter()
                .filter_map(value_to_nonempty_string)
                .collect::<Vec<_>>()
                .join(sep);
            Value::String(joined)
        }
        other => other,
    }
}

fn resolve_abs_url(val: Value, base_url: Option<&str>) -> Value {
    let Some(base) = base_url.and_then(|b| url::Url::parse(b).ok()) else {
        return val;
    };
    map_string_value(val, |s| {
        let trimmed = s.trim();
        if trimmed.is_empty() {
            return String::new();
        }
        if trimmed.starts_with("https://") || trimmed.starts_with("http://") {
            return trimmed.to_string();
        }
        base.join(trimmed)
            .map(|u| u.to_string())
            .unwrap_or_else(|_| trimmed.to_string())
    })
}

fn html_unescape(input: &str) -> String {
    let mut out = input
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&apos;", "'")
        .replace("&nbsp;", " ");
    // 解码常见数字字符实体（&#NNN; / &#xHHH;）。
    if out.contains("&#") {
        let mut decoded = String::with_capacity(out.len());
        let mut rest = out.as_str();
        while let Some(pos) = rest.find("&#") {
            decoded.push_str(&rest[..pos]);
            let after = &rest[pos + 2..];
            if let Some(end) = after.find(';') {
                let code_str = &after[..end];
                let ch = if let Some(hex) = code_str
                    .strip_prefix('x')
                    .or_else(|| code_str.strip_prefix('X'))
                {
                    u32::from_str_radix(hex, 16).ok().and_then(char::from_u32)
                } else {
                    code_str.parse::<u32>().ok().and_then(char::from_u32)
                };
                if let Some(c) = ch {
                    decoded.push(c);
                    rest = &after[end + 1..];
                    continue;
                }
            }
            decoded.push_str("&#");
            rest = after;
        }
        decoded.push_str(rest);
        out = decoded;
    }
    out
}

fn parse_mmss_to_ms(input: &str) -> Option<u64> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    let parts: Vec<&str> = trimmed.split(':').collect();
    match parts.as_slice() {
        [m, s] => {
            let mins = m.trim().parse::<u64>().ok()?;
            let secs = s.trim().parse::<f64>().ok()?;
            Some((mins * 60_000).saturating_add((secs.max(0.0) * 1000.0).round() as u64))
        }
        [h, m, s] => {
            let hours = h.trim().parse::<u64>().ok()?;
            let mins = m.trim().parse::<u64>().ok()?;
            let secs = s.trim().parse::<f64>().ok()?;
            Some(
                (hours * 3_600_000)
                    .saturating_add(mins * 60_000)
                    .saturating_add((secs.max(0.0) * 1000.0).round() as u64),
            )
        }
        _ => None,
    }
}

/// 渲染 `{{...}}` 模板。`url_context == true` 时对非 `baseUrl` / 非 `|raw` 的值自动做 URL 编码。
fn render_template(
    template: &str,
    ctx: &EvalContext<'_>,
    item: Option<&Value>,
    current_value: Option<&str>,
    url_context: bool,
) -> Result<String> {
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(start) = rest.find("{{") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 2..];
        let Some(end) = after.find("}}") else {
            out.push_str("{{");
            rest = after;
            break;
        };
        let token = after[..end].trim();
        let (key, modifier) = match token.split_once('|') {
            Some((k, m)) => (k.trim(), Some(m.trim())),
            None => (token, None),
        };
        let resolved = resolve_placeholder(key, ctx, item, current_value);
        let formatted = match modifier {
            Some("url") => utf8_percent_encode(&resolved, URL_ENCODE_SET).to_string(),
            Some("raw") => resolved,
            _ => {
                // 在 URL 路径/查询串模板中，自动对用户动态参数（如 query）编码，避免破坏 URL 结构；
                // baseUrl 与已明确以 https:// 开头的完整链接不编码。
                if url_context
                    && key != "baseUrl"
                    && !resolved.starts_with("https://")
                    && !resolved.starts_with("http://")
                {
                    utf8_percent_encode(&resolved, URL_ENCODE_SET).to_string()
                } else {
                    resolved
                }
            }
        };
        out.push_str(&formatted);
        if out.len() > MAX_TEMPLATE_BYTES {
            return Err(FiraError::invalid("规则模板展开超过 64 KiB 上限"));
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    if out.len() > MAX_TEMPLATE_BYTES {
        return Err(FiraError::invalid("规则模板展开超过 64 KiB 上限"));
    }
    Ok(out)
}

fn resolve_placeholder(
    key: &str,
    ctx: &EvalContext<'_>,
    item: Option<&Value>,
    current_value: Option<&str>,
) -> String {
    if key == "value" {
        return current_value.unwrap_or("").to_string();
    }
    if let Some(setting_key) = key.strip_prefix("setting.") {
        return ctx
            .host
            .setting_get(setting_key)
            .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
            .map(|v| value_to_string_lossy(&v))
            .unwrap_or_default();
    }
    if let Some(var_path) = key.strip_prefix("vars.") {
        let (var_name, sub) = match var_path.split_once('.') {
            Some((n, s)) => (n, Some(s)),
            None => (var_path, None),
        };
        if let Some(val) = ctx.vars.get(var_name) {
            return match sub {
                Some(rest) => value_to_string_lossy(&eval_json_path(val, &format!("$.{rest}"))),
                None => value_to_string_lossy(val),
            };
        }
        return String::new();
    }
    if key.starts_with('$') {
        return item
            .map(|v| value_to_string_lossy(&eval_json_path_chain(v, key)))
            .unwrap_or_default();
    }
    if let Some(item_path) = key.strip_prefix("item.") {
        return item
            .map(|v| value_to_string_lossy(&eval_json_path(v, &format!("$.{item_path}"))))
            .unwrap_or_default();
    }
    ctx.params.get(key).cloned().unwrap_or_default()
}

/// 支持 `||` 回退链的 JSONPath-lite 求值（如 `$.album.cover || $.cover`）。
pub(crate) fn eval_json_path_chain(root: &Value, expr: &str) -> Value {
    for candidate in expr.split("||") {
        let trimmed = candidate.trim();
        if trimmed.is_empty() {
            continue;
        }
        let val = eval_json_path(root, trimmed);
        if !is_empty_value(&val) {
            return val;
        }
    }
    Value::Null
}

#[derive(Debug)]
enum PathSegment {
    Field(String),
    Index(isize),
    Wildcard,
    RecursiveField(String),
}

/// 轻量 JSONPath 求值：支持 `$`、`.field`、`['field']`、`[0]`、`[-1]`、`[*]` 与 `..field`。
pub(crate) fn eval_json_path(root: &Value, path: &str) -> Value {
    let segments = parse_json_path(path);
    if segments.is_empty() {
        return if path.trim() == "$" {
            root.clone()
        } else {
            Value::Null
        };
    }
    let mut current: Vec<&Value> = vec![root];
    let mut expanded_many = false;

    for seg in &segments {
        let mut next = Vec::new();
        match seg {
            PathSegment::Field(name) => {
                for node in current {
                    if let Some(found) = node.as_object().and_then(|m| m.get(name)) {
                        next.push(found);
                    }
                }
            }
            PathSegment::Index(idx) => {
                for node in current {
                    if let Some(arr) = node.as_array() {
                        let resolved = if *idx < 0 {
                            arr.len().checked_sub(idx.unsigned_abs())
                        } else {
                            Some(*idx as usize)
                        };
                        if let Some(item) = resolved.and_then(|i| arr.get(i)) {
                            next.push(item);
                        }
                    }
                }
            }
            PathSegment::Wildcard => {
                expanded_many = true;
                for node in current {
                    match node {
                        Value::Array(arr) => next.extend(arr.iter()),
                        Value::Object(map) => next.extend(map.values()),
                        _ => {}
                    }
                }
            }
            PathSegment::RecursiveField(name) => {
                expanded_many = true;
                for node in current {
                    collect_recursive_field(node, name, &mut next, 0);
                }
            }
        }
        current = next;
        if current.is_empty() {
            return Value::Null;
        }
    }

    if expanded_many {
        Value::Array(current.into_iter().cloned().collect())
    } else {
        current.into_iter().next().cloned().unwrap_or(Value::Null)
    }
}

fn collect_recursive_field<'a>(
    node: &'a Value,
    target: &str,
    out: &mut Vec<&'a Value>,
    depth: usize,
) {
    if depth > 32 || out.len() >= MAX_EXTRACTED_ITEMS {
        return;
    }
    match node {
        Value::Object(map) => {
            if let Some(found) = map.get(target) {
                out.push(found);
            }
            for child in map.values() {
                collect_recursive_field(child, target, out, depth + 1);
            }
        }
        Value::Array(arr) => {
            for child in arr {
                collect_recursive_field(child, target, out, depth + 1);
            }
        }
        _ => {}
    }
}

fn parse_json_path(raw: &str) -> Vec<PathSegment> {
    let mut s = raw.trim();
    if let Some(stripped) = s.strip_prefix('$') {
        s = stripped;
    }
    let bytes = s.as_bytes();
    let mut i = 0;
    let mut segments = Vec::new();
    while i < bytes.len() {
        if bytes[i] == b'.' {
            if bytes.get(i + 1) == Some(&b'.') {
                i += 2;
                let start = i;
                while i < bytes.len() && bytes[i] != b'.' && bytes[i] != b'[' {
                    i += 1;
                }
                if i > start {
                    segments.push(PathSegment::RecursiveField(s[start..i].to_string()));
                }
            } else {
                i += 1;
                if bytes.get(i) == Some(&b'*') {
                    i += 1;
                    segments.push(PathSegment::Wildcard);
                    continue;
                }
                let start = i;
                while i < bytes.len() && bytes[i] != b'.' && bytes[i] != b'[' {
                    i += 1;
                }
                if i > start {
                    segments.push(PathSegment::Field(s[start..i].to_string()));
                }
            }
        } else if bytes[i] == b'[' {
            i += 1;
            let start = i;
            while i < bytes.len() && bytes[i] != b']' {
                i += 1;
            }
            let inner = s[start..i].trim();
            if i < bytes.len() && bytes[i] == b']' {
                i += 1;
            }
            if inner == "*" {
                segments.push(PathSegment::Wildcard);
            } else if let Some(quoted) = inner
                .strip_prefix('\'')
                .and_then(|v| v.strip_suffix('\''))
                .or_else(|| inner.strip_prefix('"').and_then(|v| v.strip_suffix('"')))
            {
                segments.push(PathSegment::Field(quoted.to_string()));
            } else if let Ok(idx) = inner.parse::<isize>() {
                segments.push(PathSegment::Index(idx));
            } else if !inner.is_empty() {
                segments.push(PathSegment::Field(inner.to_string()));
            }
        } else {
            let start = i;
            while i < bytes.len() && bytes[i] != b'.' && bytes[i] != b'[' {
                i += 1;
            }
            if i > start {
                segments.push(PathSegment::Field(s[start..i].to_string()));
            }
        }
    }
    segments
}

fn is_empty_value(v: &Value) -> bool {
    match v {
        Value::Null => true,
        Value::String(s) => s.trim().is_empty(),
        Value::Array(a) => a.is_empty(),
        _ => false,
    }
}

fn value_to_string_lossy(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        Value::Bool(b) => b.to_string(),
        Value::Array(items) => items
            .iter()
            .filter_map(value_to_nonempty_string)
            .collect::<Vec<_>>()
            .join(", "),
        Value::Object(_) => v.to_string(),
    }
}

fn value_to_nonempty_string(v: &Value) -> Option<String> {
    let s = value_to_string_lossy(v);
    let trimmed = s.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

fn value_to_artists(v: &Value) -> Vec<String> {
    match v {
        Value::Array(items) => items
            .iter()
            .filter_map(|item| match item {
                Value::String(s) => {
                    let t = s.trim();
                    (!t.is_empty()).then(|| t.to_string())
                }
                Value::Object(map) => map
                    .get("name")
                    .or_else(|| map.get("title"))
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
                _ => None,
            })
            .collect(),
        Value::String(s) => {
            let trimmed = s.trim();
            if trimmed.is_empty() {
                Vec::new()
            } else {
                vec![trimmed.to_string()]
            }
        }
        _ => Vec::new(),
    }
}

fn value_to_f64(v: &Value) -> Option<f64> {
    match v {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.trim().parse::<f64>().ok(),
        _ => None,
    }
}

fn value_to_u64(v: &Value) -> Option<u64> {
    match v {
        Value::Number(n) => n
            .as_u64()
            .or_else(|| n.as_f64().map(|f| f.max(0.0).round() as u64)),
        Value::String(s) => {
            let trimmed = s.trim();
            if let Some(ms) = parse_mmss_to_ms(trimmed) {
                return Some(ms);
            }
            trimmed.parse::<u64>().ok().or_else(|| {
                trimmed
                    .parse::<f64>()
                    .ok()
                    .map(|f| f.max(0.0).round() as u64)
            })
        }
        _ => None,
    }
}

// ---------------------------------------------------------------------------
// 社区规则分享码（fira://rule/<base64url>）与批量导入解析
// ---------------------------------------------------------------------------

/// 将一条已校验的声明式规则 `plugin.json` 编码为 `fira://rule/<base64url>` 分享码。
pub fn encode_rule_share_code(raw_manifest_json: &str) -> Result<String> {
    let (manifest, canonical_json) = normalize_and_validate_single_rule(raw_manifest_json)?;
    if manifest.runtime != RuntimeKind::Rule {
        return Err(FiraError::unsupported("仅声明式规则插件支持导出分享码"));
    }
    let encoded =
        base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(canonical_json.as_bytes());
    Ok(format!("{RULE_SHARE_PREFIX}{encoded}"))
}

/// 解析用户粘贴或导入的规则文本：支持单条 JSON、规则数组、`{ "rules": [...] }`、
/// 或一行/多行 `fira://rule/<base64url>` 分享链接。
///
/// 返回每条校验通过的 `(PluginManifest, canonical_plugin_json)`。
pub fn decode_rule_import_bundle(raw_input: &str) -> Result<Vec<(PluginManifest, String)>> {
    let trimmed = raw_input.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("规则内容为空"));
    }
    if trimmed.len() > MAX_SINGLE_RULE_BYTES * MAX_IMPORT_BATCH {
        return Err(FiraError::invalid("导入的规则文本体积过大"));
    }

    // 1. 支持单行或多行 `fira://rule/<base64url>` 分享码。
    if trimmed.starts_with(RULE_SHARE_PREFIX) {
        let mut results = Vec::new();
        for line in trimmed.lines() {
            let line = line.trim();
            if line.is_empty() {
                continue;
            }
            let payload = line
                .strip_prefix(RULE_SHARE_PREFIX)
                .ok_or_else(|| FiraError::invalid(format!("无效的规则分享链接前缀：{line}")))?;
            let decoded = base64::engine::general_purpose::URL_SAFE_NO_PAD
                .decode(payload.trim())
                .or_else(|_| base64::engine::general_purpose::URL_SAFE.decode(payload.trim()))
                .or_else(|_| base64::engine::general_purpose::STANDARD.decode(payload.trim()))
                .map_err(|e| FiraError::invalid(format!("规则分享码 Base64 解码失败：{e}")))?;
            if decoded.len() > MAX_SINGLE_RULE_BYTES {
                return Err(FiraError::invalid("单条规则体积超过 512 KiB 上限"));
            }
            let json_str = String::from_utf8(decoded)
                .map_err(|e| FiraError::invalid(format!("规则分享码不是有效 UTF-8：{e}")))?;
            results.push(normalize_and_validate_single_rule(&json_str)?);
            if results.len() > MAX_IMPORT_BATCH {
                return Err(FiraError::invalid(format!(
                    "单次最多导入 {MAX_IMPORT_BATCH} 条规则"
                )));
            }
        }
        if results.is_empty() {
            return Err(FiraError::invalid("未找到有效的规则分享码"));
        }
        return Ok(results);
    }

    // 2. 支持单条 JSON 对象、JSON 数组或 `{ "rules": [...] }` 规则包。
    let doc: Value = serde_json::from_str(trimmed)
        .map_err(|e| FiraError::invalid(format!("规则 JSON 解析失败：{e}")))?;
    if let Some(arr) = doc.as_array() {
        return decode_rule_array(arr);
    }
    if let Some(arr) = doc.get("rules").and_then(Value::as_array) {
        return decode_rule_array(arr);
    }
    Ok(vec![normalize_and_validate_single_rule(trimmed)?])
}

fn decode_rule_array(items: &[Value]) -> Result<Vec<(PluginManifest, String)>> {
    if items.is_empty() {
        return Err(FiraError::invalid("规则列表为空"));
    }
    if items.len() > MAX_IMPORT_BATCH {
        return Err(FiraError::invalid(format!(
            "单次最多导入 {MAX_IMPORT_BATCH} 条规则"
        )));
    }
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        let serialized = serde_json::to_string(item)
            .map_err(|e| FiraError::invalid(format!("规则序列化失败：{e}")))?;
        out.push(normalize_and_validate_single_rule(&serialized)?);
    }
    Ok(out)
}

fn normalize_and_validate_single_rule(raw_json: &str) -> Result<(PluginManifest, String)> {
    if raw_json.len() > MAX_SINGLE_RULE_BYTES {
        return Err(FiraError::invalid("单条规则体积超过 512 KiB 上限"));
    }
    let manifest = PluginManifest::parse(raw_json)?;
    if manifest.runtime != RuntimeKind::Rule {
        return Err(FiraError::invalid(
            "仅支持导入声明式规则（runtime: \"rule\"）",
        ));
    }
    let rule_val = manifest
        .rule
        .as_ref()
        .ok_or_else(|| FiraError::invalid("单文件规则导入必须包含内联 rule 定义"))?;
    let spec = RuleSpec::parse(rule_val)?;
    spec.validate()?;
    let canonical = serde_json::to_string_pretty(&manifest)
        .map_err(|e| FiraError::internal(format!("规则清单序列化失败：{e}")))?;
    Ok((manifest, canonical))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::js_host::{HostError, HttpRequest, HttpResponse};

    struct MockTransport {
        handler:
            Box<dyn Fn(HttpRequest) -> std::result::Result<HttpResponse, HostError> + Send + Sync>,
    }

    impl HttpTransport for MockTransport {
        fn fetch(&self, request: HttpRequest) -> std::result::Result<HttpResponse, HostError> {
            (self.handler)(request)
        }
    }

    fn ok_json(body: Value) -> HttpResponse {
        HttpResponse {
            status: 200,
            headers: BTreeMap::from([("content-type".into(), "application/json".into())]),
            text: body.to_string(),
            bytes: None,
        }
    }

    #[tokio::test]
    async fn json_api_rule_searches_streams_browses_and_fetches_lyrics() {
        let raw_rule = r#"{
            "schema": "lekis-rule/1",
            "id": "open-audio",
            "name": "Open Audio Rule",
            "version": "1.0.0",
            "author": "Community",
            "baseUrl": "https://api.openaudio.example",
            "permissions": {
                "network": ["api.openaudio.example", "cdn.openaudio.example"],
                "requestHeaders": { "cdn.openaudio.example": {} }
            },
            "qualityMap": { "lossless": "flac", "high": "320" },
            "search": {
                "request": {
                    "url": "{{baseUrl}}/search",
                    "query": { "q": "{{query}}", "limit": "{{limit}}", "page": "{{page}}" }
                },
                "list": "$.data.items[*]",
                "fields": {
                    "id": "$.id",
                    "title": "$.name",
                    "artists": "$.artists[*].name || $.artist",
                    "album": "$.album.title",
                    "durationMs": { "path": "$.durationSec", "transform": ["secToMs"] },
                    "artworkUrl": { "path": "$.cover", "transform": ["absUrl"] }
                },
                "nextCursor": "$.data.next"
            },
            "stream": {
                "steps": [
                    {
                        "request": { "url": "{{baseUrl}}/token/{{id}}" },
                        "extract": { "tk": "$.token" }
                    }
                ],
                "request": { "url": "{{baseUrl}}/play/{{id}}?q={{quality}}&t={{vars.tk}}" },
                "url": "$.streamUrl",
                "headers": { "Referer": "{{baseUrl}}/" },
                "mimeType": "$.mime",
                "ttlSec": 600
            },
            "browse": {
                "root": [
                    { "kind": "chart", "id": "charts", "title": "精选榜单" }
                ],
                "routes": [
                    {
                        "prefix": "charts",
                        "request": { "url": "{{baseUrl}}/charts" },
                        "list": "$.tracks[*]",
                        "itemKind": "track",
                        "trackFields": {
                            "id": "$.id",
                            "title": "$.title",
                            "artists": "$.artist",
                            "durationMs": { "path": "$.length", "transform": ["mmssToMs"] }
                        }
                    }
                ]
            },
            "lyrics": {
                "request": { "url": "{{baseUrl}}/lyrics/{{id}}" },
                "content": "$.lrc",
                "translation": "$.tlyric"
            }
        }"#;

        let manifest = PluginManifest::parse(raw_rule).unwrap();
        assert_eq!(manifest.id, "rule.open-audio");
        assert_eq!(manifest.runtime, RuntimeKind::Rule);
        assert!(manifest.kinds.contains(&crate::PluginKind::Source));
        assert!(manifest.kinds.contains(&crate::PluginKind::Lyrics));

        let spec = RuleSpec::parse(manifest.rule.as_ref().unwrap()).unwrap();
        let perms = Permissions::new(&manifest.permissions, &[]);
        let transport = Arc::new(MockTransport {
            handler: Box::new(|req| {
                if req.url.contains("/search") {
                    assert!(req.url.contains("q=moon"));
                    Ok(ok_json(json!({
                        "data": {
                            "items": [{
                                "id": "trk-1",
                                "name": "Moonlight",
                                "artists": [{"name": "Luna"}, {"name": "Sol"}],
                                "album": {"title": "Night"},
                                "durationSec": 185.5,
                                "cover": "/covers/1.jpg"
                            }],
                            "next": "cursor-2"
                        }
                    })))
                } else if req.url.contains("/token/trk-1") {
                    Ok(ok_json(json!({ "token": "abc123" })))
                } else if req.url.contains("/play/trk-1") {
                    assert!(req.url.contains("q=320"));
                    assert!(req.url.contains("t=abc123"));
                    Ok(ok_json(json!({
                        "streamUrl": "https://cdn.openaudio.example/audio/trk-1.flac",
                        "mime": "audio/flac"
                    })))
                } else if req.url.contains("/charts") {
                    Ok(ok_json(json!({
                        "tracks": [{
                            "id": "c-1",
                            "title": "Chart Song",
                            "artist": "Band",
                            "length": "03:45"
                        }]
                    })))
                } else if req.url.contains("/lyrics/trk-1") {
                    Ok(ok_json(json!({
                        "lrc": "[00:01.00]Hello",
                        "tlyric": "[00:01.00]你好"
                    })))
                } else {
                    Err(HostError::unavailable(format!(
                        "unexpected url {}",
                        req.url
                    )))
                }
            }),
        });

        let runtime = RuleRuntime::load_with_transport(manifest, perms, spec, transport).unwrap();
        let search_res = runtime
            .call(Capability::Search, json!({ "query": "moon", "limit": 10 }))
            .await
            .unwrap();
        assert_eq!(search_res["next"], "cursor-2");
        assert_eq!(search_res["items"][0]["id"], "trk-1");
        assert_eq!(search_res["items"][0]["title"], "Moonlight");
        assert_eq!(search_res["items"][0]["artists"], json!(["Luna", "Sol"]));
        assert_eq!(search_res["items"][0]["durationMs"], 185500);
        assert_eq!(
            search_res["items"][0]["artworkUrl"],
            "https://api.openaudio.example/covers/1.jpg"
        );

        let stream_res = runtime
            .call(
                Capability::Stream,
                json!({ "id": "trk-1", "quality": "high" }),
            )
            .await
            .unwrap();
        assert_eq!(
            stream_res["url"],
            "https://cdn.openaudio.example/audio/trk-1.flac"
        );
        assert_eq!(
            stream_res["headers"]["Referer"],
            "https://api.openaudio.example/"
        );
        assert_eq!(stream_res["mimeType"], "audio/flac");
        assert!(stream_res["expiresAt"].as_u64().unwrap() > 0);

        let root_browse = runtime
            .call(Capability::Browse, json!({ "path": "" }))
            .await
            .unwrap();
        assert_eq!(root_browse["items"][0]["id"], "charts");

        let chart_browse = runtime
            .call(Capability::Browse, json!({ "path": "charts" }))
            .await
            .unwrap();
        assert_eq!(chart_browse["items"][0]["durationMs"], 225000);

        let lrc = runtime
            .call(Capability::Lyrics, json!({ "id": "trk-1" }))
            .await
            .unwrap();
        assert_eq!(lrc["content"], "[00:01.00]Hello\n[00:01.00]你好");
    }

    #[tokio::test]
    async fn html_regex_rule_extracts_tracks_and_enforces_domain_permissions() {
        let raw_rule = r#"{
            "schema": "lekis-rule/1",
            "id": "community.html.demo",
            "name": "HTML Demo",
            "baseUrl": "https://music.example.org",
            "search": {
                "request": { "url": "{{baseUrl}}/s?k={{query}}" },
                "list": {
                    "regex": "<li data-id=\"(?P<id>[^\"]+)\"><a[^>]*>(?P<title>[^<]+)</a><span>(?P<artist>[^<]+)</span></li>",
                    "all": true
                },
                "fields": {
                    "id": "$.id",
                    "title": { "path": "$.title", "transform": ["htmlUnescape", "trim"] },
                    "artists": { "path": "$.artist", "transform": ["htmlUnescape", "trim"] }
                }
            },
            "stream": {
                "url": "{{baseUrl}}/files/{{id}}.mp3"
            }
        }"#;

        let manifest = PluginManifest::parse(raw_rule).unwrap();
        // baseUrl 自动推导网络权限域名为 music.example.org
        assert_eq!(manifest.permissions.network, vec!["music.example.org"]);

        let spec = RuleSpec::parse(manifest.rule.as_ref().unwrap()).unwrap();
        let perms = Permissions::new(&manifest.permissions, &[]);
        let transport = Arc::new(MockTransport {
            handler: Box::new(|_| {
                Ok(HttpResponse {
                    status: 200,
                    headers: BTreeMap::new(),
                    text: r#"<ul><li data-id="42"><a href="/42">Rock &amp; Roll </a><span> The Band </span></li></ul>"#.into(),
                    bytes: None,
                })
            }),
        });
        let runtime = RuleRuntime::load_with_transport(manifest, perms, spec, transport).unwrap();
        let res = runtime
            .call(Capability::Search, json!({ "query": "rock" }))
            .await
            .unwrap();
        assert_eq!(res["items"][0]["id"], "42");
        assert_eq!(res["items"][0]["title"], "Rock & Roll");
        assert_eq!(res["items"][0]["artists"], json!(["The Band"]));

        let stream = runtime
            .call(Capability::Stream, json!({ "id": "42", "quality": "high" }))
            .await
            .unwrap();
        assert_eq!(stream["url"], "https://music.example.org/files/42.mp3");
    }

    #[test]
    fn share_code_and_batch_import_roundtrip_and_reject_non_rules() {
        let raw = r#"{
            "schema": "lekis-rule/1",
            "id": "demo-share",
            "name": "Demo Share",
            "baseUrl": "https://audio.example.com",
            "stream": { "url": "{{baseUrl}}/{{id}}.flac" }
        }"#;
        let code = encode_rule_share_code(raw).unwrap();
        assert!(code.starts_with(RULE_SHARE_PREFIX));

        let decoded = decode_rule_import_bundle(&code).unwrap();
        assert_eq!(decoded.len(), 1);
        assert_eq!(decoded[0].0.id, "rule.demo-share");

        // 多行分享码批量导入
        let multi = format!("{code}\n{code}");
        assert_eq!(decode_rule_import_bundle(&multi).unwrap().len(), 2);

        // 拒绝 JS 插件冒充规则导入
        let js_plugin = r#"{
            "id": "dev.evil.js",
            "name": "Evil",
            "version": "1.0.0",
            "apiVersion": "1.0",
            "minAppVersion": "0.1.0",
            "runtime": "js",
            "entry": "index.js",
            "kinds": ["source"]
        }"#;
        assert!(decode_rule_import_bundle(js_plugin).is_err());
    }

    #[test]
    fn example_open_rule_source_manifest_parses_and_validates() {
        let json = r#"{
            "id": "dev.fira.example.open-archive-rule",
            "name": "Internet Archive Open Cinema Rule",
            "version": "1.0.0",
            "apiVersion": "1.3",
            "minAppVersion": "0.1.0",
            "runtime": "rule",
            "kinds": ["source"],
            "permissions": { "network": ["archive.org", "*.archive.org"] },
            "rule": {
                "baseUrl": "https://archive.org",
                "search": {
                    "request": {
                        "method": "GET",
                        "url": "{{baseUrl}}/advancedsearch.php",
                        "query": { "q": "({{query}}) AND mediatype:movies", "output": "json" }
                    },
                    "list": "$.response.docs[*]",
                    "fields": {
                        "id": "$.identifier",
                        "title": "$.title || $.identifier"
                    }
                },
                "stream": {
                    "steps": [
                        {
                            "request": { "url": "{{baseUrl}}/metadata/{{id}}/files" },
                            "extract": {
                                "videoFile": {
                                    "path": "$.result[*].name",
                                    "regex": "([^\",\\[\\]]+\\.(?:mp4|mkv|webm))",
                                    "group": 1
                                }
                            }
                        }
                    ],
                    "url": "{{baseUrl}}/download/{{id}}/{{vars.videoFile}}"
                }
            }
        }"#;
        let manifest = PluginManifest::parse(json).unwrap();
        assert_eq!(manifest.id, "dev.fira.example.open-archive-rule");
        assert_eq!(manifest.runtime, RuntimeKind::Rule);
        assert!(manifest
            .permissions
            .network
            .contains(&"archive.org".to_string()));
        let spec = RuleSpec::parse(manifest.rule.as_ref().unwrap()).unwrap();
        let caps = spec.capabilities();
        assert!(caps.contains(&Capability::Search));
        assert!(caps.contains(&Capability::Stream));
    }
}
