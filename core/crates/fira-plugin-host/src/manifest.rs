//! `plugin.json` 清单。字段说明见 `plugin-sdk/schema/plugin.schema.json`。

use fira_types::{FiraError, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 插件类型（PLG-01 / PRD 4.8 Fira Plugin API 1.0）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PluginKind {
    /// 媒体源 / 网盘连接器 / 公开归档源。
    Source,
    /// 声明式社区 JSON 规则（零任意代码执行）。
    Rule,
    /// 歌词提供方。
    Lyrics,
    /// 在线字幕搜索与下载提供方（PRD 4.8）。
    Subtitle,
    /// 弹幕搜索与拉取提供方（PRD 4.8）。
    Danmaku,
    /// 封面提供方。
    Artwork,
    /// 标签 / 影视元数据刮削提供方。
    Metadata,
    /// 观影 / 听歌记录上报（Trakt / Simkl / Bangumi 等）。
    Scrobbler,
    /// 歌单导入器。
    PlaylistImporter,
    /// 主题（只包含设计 Token，不执行代码）。
    Theme,
    /// GLSL 着色器包（Anime4K / FSRCNNX 等，不执行脚本代码，PRD 4.8）。
    Shader,
    /// 歌词样式。
    LyricsStyle,
    /// 可视化。
    Visualizer,
    /// 官方视频页（媒体源插件的可选能力）。
    Video,
}

impl PluginKind {
    /// 稳定的字符串形式（和清单 JSON 里的值一致）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Source => "source",
            Self::Rule => "rule",
            Self::Lyrics => "lyrics",
            Self::Subtitle => "subtitle",
            Self::Danmaku => "danmaku",
            Self::Artwork => "artwork",
            Self::Metadata => "metadata",
            Self::Scrobbler => "scrobbler",
            Self::PlaylistImporter => "playlist_importer",
            Self::Theme => "theme",
            Self::Shader => "shader",
            Self::LyricsStyle => "lyrics_style",
            Self::Visualizer => "visualizer",
            Self::Video => "video",
        }
    }

    /// 从清单 JSON 字符串解析插件类型。
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "source" => Some(Self::Source),
            "rule" => Some(Self::Rule),
            "lyrics" => Some(Self::Lyrics),
            "subtitle" => Some(Self::Subtitle),
            "danmaku" => Some(Self::Danmaku),
            "artwork" => Some(Self::Artwork),
            "metadata" => Some(Self::Metadata),
            "scrobbler" => Some(Self::Scrobbler),
            "playlist_importer" => Some(Self::PlaylistImporter),
            "theme" => Some(Self::Theme),
            "shader" => Some(Self::Shader),
            "lyrics_style" => Some(Self::LyricsStyle),
            "visualizer" => Some(Self::Visualizer),
            "video" => Some(Self::Video),
            _ => None,
        }
    }

    /// 是否属于应用商店渠道需隐藏的内容源 / 规则类别（`source` / `rule`）。
    pub fn is_content_source_kind(self) -> bool {
        matches!(self, Self::Source | Self::Rule)
    }
}

/// 能力（= 插件导出的函数名）。新增能力只能往后加。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Capability {
    /// 搜索。
    Search,
    /// 浏览（分类、歌单广场……）。
    Browse,
    /// 解析播放地址。
    Stream,
    /// 歌词。
    Lyrics,
    /// 封面。
    Artwork,
    /// 歌单详情。
    Playlist,
    /// 专辑详情。
    Album,
    /// 艺人详情。
    Artist,
    /// 上报播放。
    Scrobble,
    /// 导入歌单。
    ImportPlaylist,
    /// 官方视频页。
    Video,
    /// 在线字幕搜索与下载（API 1.4）。
    Subtitle,
    /// 弹幕搜索与拉取（API 1.4）。
    Danmaku,
    /// 影视元数据检索与刮削（API 1.4）。
    Metadata,
}

/// 运行时类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RuntimeKind {
    /// JS / TS（QuickJS）。
    Js,
    /// WebAssembly 组件（1.x）。
    Wasm,
    /// 声明式 JSON 社区规则（零任意代码执行，API 1.3）。
    Rule,
    /// 不执行代码（主题）。
    None,
}

impl RuntimeKind {
    /// 稳定的字符串形式（和清单 JSON 里的值一致）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Js => "js",
            Self::Wasm => "wasm",
            Self::Rule => "rule",
            Self::None => "none",
        }
    }
}

/// 播放方式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PlaybackMode {
    /// 插件返回音频地址，由本机播放引擎播放。
    #[default]
    Stream,
    /// 插件遥控外部播放器 / 设备，本机不出声。
    Remote,
}

/// 清单里声明的权限。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeclaredPermissions {
    /// 可以访问的域名（支持 `*.example.com`）。
    #[serde(default)]
    pub network: Vec<String>,
    /// 给图片和音频请求附加的请求头（例如 Referer），按域名区分。
    #[serde(default)]
    pub request_headers: BTreeMap<String, BTreeMap<String, String>>,
    /// 可以启动的外部程序（只在桌面端有效，且需要用户在设置里逐个允许）。
    #[serde(default)]
    pub process: Vec<String>,
    /// 是否需要网页登录（`host.webSignIn`）。
    #[serde(default)]
    pub web_sign_in: bool,
    /// 存储配额（KB），默认 1024。
    #[serde(default)]
    pub storage_kb: Option<u32>,
}

/// 设置项类型。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SettingType {
    /// 文本。
    String,
    /// 密码（存系统钥匙串）。
    Password,
    /// 开关。
    Boolean,
    /// 下拉选择。
    Select,
}

impl SettingType {
    /// 稳定的字符串形式（和清单 JSON 里的值一致）。
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::String => "string",
            Self::Password => "password",
            Self::Boolean => "boolean",
            Self::Select => "select",
        }
    }
}

/// 一个设置项（宿主据此自动生成设置界面）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SettingSpec {
    /// 键。
    pub key: String,
    /// 类型。
    #[serde(rename = "type")]
    pub kind: SettingType,
    /// 标签（可以是 `locales` 里的键）。
    pub label: String,
    /// 帮助文本（可选，可以是 `locales` 里的键）。
    #[serde(default)]
    pub help: Option<String>,
    /// 默认值。
    #[serde(default)]
    pub default: Option<serde_json::Value>,
    /// 下拉选项。
    #[serde(default)]
    pub options: Vec<String>,
}

/// Foreign plugin contract interpreted by the host.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Compatibility {
    /// Documented MyGO source-plugin contract (stream playback subset).
    Mygo,
}

impl Compatibility {
    /// Stable identifier for settings and runtime cache keys.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Mygo => "mygo",
        }
    }
}

/// Optional native extensions. Each platform requires its own user grant.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NativeSpec {
    /// Android DEX extension, invoked by the registered Android executor.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub android: Option<AndroidNativeSpec>,
}

/// Android native entry. The class must implement the runner's JSON contract.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidNativeSpec {
    /// Plugin-relative .dex file or multi-DEX .jar container; absolute paths, parent traversal and symlinks are rejected.
    pub entry: String,
    /// Fully qualified Java class name.
    pub class_name: String,
}

/// `plugin.json`。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginManifest {
    /// Native code runs with full application privileges and is disabled by default.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub native: Option<NativeSpec>,
    /// Optional public-contract compatibility adapter.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub compatibility: Option<Compatibility>,
    /// 反向域名 ID。
    pub id: String,
    /// 名称。
    pub name: String,
    /// 插件版本（语义化版本）。
    pub version: String,
    /// 插件 API 版本，例如 `1.0`。
    pub api_version: String,
    /// 最低 App 版本。
    pub min_app_version: String,
    /// 运行时。
    pub runtime: RuntimeKind,
    /// 入口文件（相对插件目录）。
    #[serde(default)]
    pub entry: Option<String>,
    /// 插件类型。
    pub kinds: Vec<PluginKind>,
    /// 播放方式。
    #[serde(default)]
    pub playback: PlaybackMode,
    /// 权限。
    #[serde(default)]
    pub permissions: DeclaredPermissions,
    /// 设置项。
    #[serde(default)]
    pub settings: Vec<SettingSpec>,
    /// 多语言资源目录。
    #[serde(default)]
    pub locales: Option<String>,
    /// 作者。
    #[serde(default)]
    pub author: Option<String>,
    /// 主页 / 仓库。
    #[serde(default)]
    pub homepage: Option<String>,
    /// 更新检查地址。
    #[serde(default)]
    pub update_url: Option<String>,
    /// 可选 Ed25519 清单签名（base64，签在规范化后的 `plugin.json`（不含本字段）上）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub signature: Option<String>,
    /// 可选发布者 Ed25519 公钥（base64，32 字节原始公钥）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub public_key: Option<String>,
    /// 声明式社区规则定义（`runtime == "rule"` 时可内联，也可省略并通过 `entry` 指向 JSON 文件）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rule: Option<serde_json::Value>,
    /// 着色器插件声明的相对 `.glsl` 文件列表（`kinds` 含 `shader` 且 `runtime == "none"`）。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub shaders: Vec<String>,
    /// 是否为成人（18+ / NSFW）元数据插件；应用商店渠道（`DistributionChannel::AppStore`）始终禁止加载或展示。
    #[serde(default)]
    pub nsfw: bool,
}

impl PluginManifest {
    /// 解析并校验。
    pub fn parse(json: &str) -> Result<Self> {
        let mut value: serde_json::Value = serde_json::from_str(json)
            .map_err(|e| FiraError::invalid(format!("invalid plugin.json: {e}")))?;
        if value.get("apiVersion").is_none() && value.get("main").is_some() {
            normalize_mygo(&mut value)?;
        } else if is_standalone_rule_json(&value) {
            normalize_standalone_rule(&mut value)?;
        }
        let m: Self = serde_json::from_value(value)
            .map_err(|e| FiraError::invalid(format!("invalid plugin.json: {e}")))?;
        m.validate()?;
        Ok(m)
    }

    /// 校验字段之间的约束（JSON Schema 表达不了的部分）。
    pub fn validate(&self) -> Result<()> {
        if self.compatibility == Some(Compatibility::Mygo) && self.playback != PlaybackMode::Stream
        {
            return Err(FiraError::unsupported(
                "MyGO remote playback is not supported",
            ));
        }
        if let Some(android) = self
            .native
            .as_ref()
            .and_then(|native| native.android.as_ref())
        {
            let path = std::path::Path::new(&android.entry);
            if android.entry.is_empty()
                || android.entry.contains('\\')
                || path
                    .components()
                    .any(|part| !matches!(part, std::path::Component::Normal(_)))
            {
                return Err(FiraError::invalid(
                    "Native entry must be a plugin-relative path",
                ));
            }
            if android.class_name.split('.').count() < 2
                || !android.class_name.split('.').all(|part| {
                    let mut chars = part.chars();
                    chars
                        .next()
                        .is_some_and(|c| c.is_ascii_alphabetic() || c == '_' || c == '$')
                        && chars.all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '$')
                })
            {
                return Err(FiraError::invalid(
                    "Android native className must be a fully qualified Java class name",
                ));
            }
        }
        let id_ok = self.id.split('.').count() >= 2
            && self.id.split('.').all(|p| {
                !p.is_empty()
                    && p.chars()
                        .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
            });
        if !id_ok {
            return Err(FiraError::invalid(
                "plugin id must be reverse-domain, e.g. com.example.lyrics",
            ));
        }
        let major = self
            .api_version
            .split('.')
            .next()
            .and_then(|s| s.parse::<u32>().ok());
        if major != Some(crate::PLUGIN_API_VERSION.0) {
            return Err(FiraError::unsupported(format!(
                "plugin api version {} is not supported (host is {}.{})",
                self.api_version,
                crate::PLUGIN_API_VERSION.0,
                crate::PLUGIN_API_VERSION.1
            )));
        }
        match self.runtime {
            RuntimeKind::Js | RuntimeKind::Wasm => {
                if self.entry.is_none() {
                    return Err(FiraError::invalid("plugins with code must declare `entry`"));
                }
            }
            RuntimeKind::Rule => {
                if self.rule.is_none() && self.entry.is_none() {
                    return Err(FiraError::invalid(
                        "rule plugins must declare inline `rule` or an `entry` JSON file",
                    ));
                }
                if self.native.is_some() || !self.permissions.process.is_empty() {
                    return Err(FiraError::unsupported(
                        "declarative rule plugins cannot request process or native code permissions",
                    ));
                }
                if self.permissions.network.iter().any(|h| h.trim() == "*") {
                    return Err(FiraError::unsupported(
                        "declarative rule plugins must declare explicit network domains, not `*`",
                    ));
                }
            }
            RuntimeKind::None => {}
        }
        if self.kinds.is_empty() {
            return Err(FiraError::invalid("`kinds` must not be empty"));
        }
        Ok(())
    }
}

fn is_standalone_rule_json(value: &serde_json::Value) -> bool {
    let Some(obj) = value.as_object() else {
        return false;
    };
    if obj.get("main").is_some() {
        return false;
    }
    if let Some(rt) = obj.get("runtime").and_then(serde_json::Value::as_str) {
        return rt == "rule" && obj.get("apiVersion").is_none();
    }
    if obj
        .get("schema")
        .and_then(serde_json::Value::as_str)
        .is_some_and(|s| s.starts_with("lekis-rule/") || s.starts_with("fira-rule/"))
    {
        return true;
    }
    obj.get("rule").is_some()
        || (obj.get("baseUrl").is_some()
            && (obj.get("search").is_some()
                || obj.get("stream").is_some()
                || obj.get("browse").is_some()
                || obj.get("lyrics").is_some()
                || obj.get("video").is_some()))
}

/// 将 Kazumi 风格的简洁单文件社区规则 JSON 规范化为标准 `PluginManifest`（`runtime: "rule"`）。
fn normalize_standalone_rule(value: &mut serde_json::Value) -> Result<()> {
    use serde_json::{json, Value};
    let object = value
        .as_object_mut()
        .ok_or_else(|| FiraError::invalid("rule manifest must be a JSON object"))?;

    // 允许单段 slug ID（如 `open-audio`），自动补齐反向域名前缀 `rule.<slug>`。
    let raw_id = object
        .get("id")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| FiraError::invalid("rule manifest requires `id`"))?
        .to_ascii_lowercase();
    let normalized_id = if raw_id.contains('.') {
        raw_id
    } else {
        format!("rule.{raw_id}")
    };
    object.insert("id".into(), json!(normalized_id));
    object.entry("version").or_insert(json!("1.0.0"));
    object.entry("apiVersion").or_insert(json!("1.3"));
    object.entry("minAppVersion").or_insert(json!("0.11.4"));
    object.insert("runtime".into(), json!("rule"));

    // 收集顶层简写字段进 `rule` 对象（若未显式嵌套在 `rule` 里）。
    if !object.contains_key("rule") {
        let mut rule_map = serde_json::Map::new();
        for key in [
            "baseUrl",
            "headers",
            "qualityMap",
            "search",
            "stream",
            "browse",
            "lyrics",
            "video",
        ] {
            if let Some(v) = object.remove(key) {
                rule_map.insert(key.to_string(), v);
            }
        }
        object.insert("rule".into(), Value::Object(rule_map));
    }

    // 根据规则能力自动推导 `kinds`（如果未显式声明）。
    if !object.contains_key("kinds") {
        let mut kinds = Vec::new();
        if let Some(rule_obj) = object.get("rule").and_then(Value::as_object) {
            if rule_obj.contains_key("search")
                || rule_obj.contains_key("stream")
                || rule_obj.contains_key("browse")
            {
                kinds.push("source");
            }
            if rule_obj.contains_key("lyrics") {
                kinds.push("lyrics");
            }
            if rule_obj.contains_key("video") {
                kinds.push("video");
            }
        }
        if kinds.is_empty() {
            kinds.push("source");
        }
        object.insert("kinds".into(), json!(kinds));
    }

    // 合并 concise `allowedHosts` 或 `baseUrl` 主机名到 `permissions.network`（仅限显式域名，绝不放通 `*`）。
    let base_host = object
        .get("rule")
        .and_then(|r| r.get("baseUrl"))
        .and_then(Value::as_str)
        .and_then(|raw| url::Url::parse(raw.trim()).ok())
        .filter(|u| u.scheme() == "https")
        .and_then(|u| u.host_str().map(|h| h.to_ascii_lowercase()))
        .filter(|h| {
            !crate::permission::is_blocked_metadata_or_unspecified_host(h)
                && !crate::permission::is_loopback_host(h)
        });

    let extra_hosts: Vec<String> = object
        .remove("allowedHosts")
        .and_then(|v| serde_json::from_value::<Vec<String>>(v).ok())
        .unwrap_or_default();

    let has_stream_headers = object
        .get("rule")
        .and_then(|r| r.get("stream"))
        .and_then(|s| s.get("headers"))
        .and_then(Value::as_object)
        .is_some_and(|m| !m.is_empty());

    let permissions = object.entry("permissions").or_insert(json!({}));
    let permissions = permissions
        .as_object_mut()
        .ok_or_else(|| FiraError::invalid("permissions must be an object"))?;

    let mut network: Vec<String> = permissions
        .get("network")
        .cloned()
        .map(serde_json::from_value)
        .transpose()
        .map_err(|_| FiraError::invalid("permissions.network must be string array"))?
        .unwrap_or_default();
    if let Some(host) = base_host {
        if !network.iter().any(|h| h.eq_ignore_ascii_case(&host)) {
            network.push(host);
        }
    }
    for host in extra_hosts {
        let trimmed = host.trim().to_ascii_lowercase();
        if !trimmed.is_empty() && !network.iter().any(|h| h.eq_ignore_ascii_case(&trimmed)) {
            network.push(trimmed);
        }
    }
    permissions.insert("network".into(), json!(network));

    if has_stream_headers && !permissions.contains_key("requestHeaders") {
        let header_hosts: BTreeMap<String, BTreeMap<String, String>> = network
            .iter()
            .map(|h| (h.clone(), BTreeMap::new()))
            .collect();
        permissions.insert("requestHeaders".into(), json!(header_hosts));
    }

    object.remove("schema");
    Ok(())
}

/// Normalize metadata only; the JavaScript adapter is independently implemented
/// from MyGO's README contracts. No MyGO application code is embedded here.
fn normalize_mygo(value: &mut serde_json::Value) -> Result<()> {
    use serde_json::{json, Value};
    let object = value
        .as_object_mut()
        .ok_or_else(|| FiraError::invalid("manifest must be an object"))?;
    let id = object
        .get("id")
        .and_then(Value::as_str)
        .ok_or_else(|| FiraError::invalid("MyGO manifest requires an id"))?;
    object.insert("id".into(), json!(format!("dev.mygo.{id}")));
    object.insert("compatibility".into(), json!("mygo"));
    object.insert("apiVersion".into(), json!("1.1"));
    // MyGO's minAppVersion names its own app, not a Lekis requirement.
    object.insert("minAppVersion".into(), json!("0.1.0"));
    object.insert("runtime".into(), json!("js"));
    object.insert(
        "entry".into(),
        object.get("main").cloned().unwrap_or(Value::Null),
    );
    object.insert("kinds".into(), json!(["source"]));
    object.entry("locales").or_insert(json!("locales"));
    if let Some(settings) = object.get_mut("settings").and_then(Value::as_array_mut) {
        for setting in settings {
            let Some(setting) = setting.as_object_mut() else {
                continue;
            };
            let kind = match setting.get("type").and_then(Value::as_str) {
                Some("password") => "password",
                Some("boolean") => "boolean",
                Some("select") => "select",
                _ => "string",
            };
            setting.insert("type".into(), json!(kind));
            if let Some(options) = setting.get_mut("options").and_then(Value::as_array_mut) {
                for option in options {
                    if let Some(v) = option.get("value").and_then(Value::as_str) {
                        *option = json!(v);
                    }
                }
            }
        }
    }
    let permissions = object.entry("permissions").or_insert(json!({}));
    let permissions = permissions
        .as_object_mut()
        .ok_or_else(|| FiraError::invalid("permissions must be an object"))?;
    let network: Vec<String> = permissions
        .get("network")
        .cloned()
        .map(serde_json::from_value)
        .transpose()
        .map_err(|_| FiraError::invalid("MyGO network permissions must be domain strings"))?
        .unwrap_or_default();
    if network.iter().any(|host| host == "*" || host.contains('{')) {
        return Err(FiraError::unsupported("MyGO wildcard-all and dynamic network permissions are not supported; declare explicit domains"));
    }
    if let Some(process) = permissions.get("process") {
        if !process.is_array()
            || process.as_array().is_some_and(|items| {
                items
                    .iter()
                    .any(|p| p.as_str().is_none_or(|p| p.contains('*')))
            })
        {
            return Err(FiraError::unsupported(
                "MyGO process permissions must name exact programs",
            ));
        }
    }
    // Network permission also authorizes stream-returned headers in MyGO.
    let mut headers: BTreeMap<String, BTreeMap<String, String>> = network
        .iter()
        .map(|h| (h.clone(), BTreeMap::new()))
        .collect();
    if let Some(rules) = permissions.get("requestHeaders") {
        let rules = rules
            .as_array()
            .ok_or_else(|| FiraError::invalid("MyGO requestHeaders must be an array"))?;
        for rule in rules {
            if rule.get("kinds").is_some() {
                return Err(FiraError::unsupported("MyGO requestHeaders kinds require separate image/audio policies and are not supported"));
            }
            let hosts: Vec<String> =
                serde_json::from_value(rule.get("hosts").cloned().unwrap_or(Value::Null))
                    .map_err(|_| FiraError::invalid("MyGO requestHeaders requires hosts"))?;
            let values: BTreeMap<String, String> =
                serde_json::from_value(rule.get("headers").cloned().unwrap_or(Value::Null))
                    .map_err(|_| {
                        FiraError::invalid("MyGO requestHeaders requires string headers")
                    })?;
            if hosts.iter().any(|h| !network.contains(h))
                || values
                    .values()
                    .any(|v| v.contains("{setting:") || v.contains("{storage:"))
            {
                return Err(FiraError::unsupported("MyGO dynamic requestHeaders are not supported; use literal headers and declared hosts"));
            }
            for host in hosts {
                headers.entry(host).or_default().extend(values.clone());
            }
        }
    }
    permissions.insert("requestHeaders".into(), json!(headers));
    Ok(())
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
    use super::*;

    #[test]
    fn normalizes_mygo_metadata_and_rejects_unimplemented_permissions() {
        let m = PluginManifest::parse(r#"{"id":"example","name":"Example","version":"1.0.0","main":"index.js","minAppVersion":"99.0.0","permissions":{"network":["api.example.com"]},"settings":[{"key":"key","label":"Key"}]}"#).unwrap();
        assert_eq!(m.id, "dev.mygo.example");
        assert_eq!(m.compatibility, Some(Compatibility::Mygo));
        assert_eq!(m.min_app_version, "0.1.0");
        assert_eq!(m.entry.as_deref(), Some("index.js"));
        assert_eq!(m.settings[0].kind, SettingType::String);
        assert!(m
            .permissions
            .request_headers
            .contains_key("api.example.com"));
        for extra in [
            r#""playback":"remote""#,
            r#""permissions":{"network":["*"]}"#,
            r#""permissions":{"process":true}"#,
            r#""permissions":{"network":["api.example.com"],"requestHeaders":[{"hosts":["api.example.com"],"headers":{"cookie":"{storage:token}"}}]}"#,
        ] {
            let json = format!(
                r#"{{"id":"example","name":"Example","version":"1.0.0","main":"index.js",{extra}}}"#
            );
            assert_eq!(
                PluginManifest::parse(&json).unwrap_err().code,
                fira_types::ErrorCode::Unsupported
            );
        }
    }

    const SAMPLE_MANIFEST_JSON: &str = r#"{
        "id": "dev.fira.example.opensubtitles",
        "name": "OpenSubtitles Example",
        "version": "1.0.0",
        "apiVersion": "1.0",
        "minAppVersion": "0.1.0",
        "runtime": "js",
        "entry": "index.js",
        "kinds": ["metadata"],
        "permissions": { "network": ["api.opensubtitles.com"] }
    }"#;

    #[test]
    fn native_manifest_requires_safe_entry_and_java_class_name() {
        let mut value: serde_json::Value = serde_json::from_str(SAMPLE_MANIFEST_JSON).unwrap();
        value["native"] = serde_json::json!({"android":{"entry":"android/classes.dex","className":"dev.example.NativePlugin"}});
        assert_eq!(
            PluginManifest::parse(&value.to_string())
                .unwrap()
                .native
                .unwrap()
                .android
                .unwrap()
                .class_name,
            "dev.example.NativePlugin"
        );
        for (entry, class_name) in [
            ("../classes.dex", "dev.example.Plugin"),
            ("/tmp/classes.dex", "dev.example.Plugin"),
            ("android/classes.dex", "Bad Class"),
            ("android/classes.dex", "dev..Plugin"),
        ] {
            value["native"]["android"]["entry"] = serde_json::json!(entry);
            value["native"]["android"]["className"] = serde_json::json!(class_name);
            assert!(PluginManifest::parse(&value.to_string()).is_err());
        }
    }

    #[test]
    fn parses_example_manifest() -> Result<()> {
        let m = PluginManifest::parse(SAMPLE_MANIFEST_JSON)?;
        assert_eq!(m.id, "dev.fira.example.opensubtitles");
        assert_eq!(m.kinds, vec![PluginKind::Metadata]);
        assert_eq!(
            m.permissions.network,
            vec!["api.opensubtitles.com".to_string()]
        );
        Ok(())
    }

    #[test]
    fn rejects_bad_id() {
        let json = r#"{"id":"Bad Id","name":"x","version":"1.0.0","apiVersion":"1.0",
            "minAppVersion":"0.1.0","runtime":"js","entry":"index.ts","kinds":["lyrics"]}"#;
        assert!(PluginManifest::parse(json).is_err());
    }

    #[test]
    fn rejects_code_plugin_without_entry() {
        let json = r#"{"id":"dev.lekis.example.no-entry","name":"x","version":"1.0.0",
            "apiVersion":"1.0","minAppVersion":"0.1.0","runtime":"js","kinds":["lyrics"]}"#;
        let error = PluginManifest::parse(json).unwrap_err();
        assert_eq!(error.code, fira_types::ErrorCode::InvalidArgument);
    }

    #[test]
    fn rejects_unsupported_api_major() {
        let json = r#"{"id":"dev.lekis.example.api2","name":"x","version":"1.0.0",
            "apiVersion":"2.0","minAppVersion":"0.1.0","runtime":"js","entry":"index.js",
            "kinds":["lyrics"]}"#;
        let error = PluginManifest::parse(json).unwrap_err();
        assert_eq!(error.code, fira_types::ErrorCode::Unsupported);
    }

    #[test]
    fn rejects_empty_kinds() {
        let json = r#"{"id":"dev.lekis.example.empty","name":"x","version":"1.0.0",
            "apiVersion":"1.0","minAppVersion":"0.1.0","runtime":"none","kinds":[]}"#;
        assert!(PluginManifest::parse(json).is_err());
    }

    #[test]
    fn accepts_theme_without_entry() {
        let json = r#"{"id":"dev.lekis.example.theme","name":"x","version":"1.0.0",
            "apiVersion":"1.0","minAppVersion":"0.1.0","runtime":"none","kinds":["theme"]}"#;
        let manifest = PluginManifest::parse(json).unwrap();
        assert_eq!(manifest.runtime, RuntimeKind::None);
        assert_eq!(manifest.kinds, vec![PluginKind::Theme]);
    }
}
