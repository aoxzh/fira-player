// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 弹幕模型、本地 B 站 XML / JSON 解析序列化与弹弹play API v2 提供方（PRD `ENR-07`）。
//!
//! - 统一 [`DanmakuComment`] 数据模型（与 Flutter 端 `DanmakuOverlay` 无缝对齐）；
//! - 容错高效的本地 B 站标准 `.xml`（`<d p="time,mode,size,color,...">text</d>`）与 `.json`
//!   解析器与序列化器，容忍未转义 `&` 与残缺实体；
//! - 内置弹弹play API v2 客户端（前 16 MiB 纯 Rust MD5 哈希匹配 `/match`、剧集搜索
//!   `/search/episodes`、关联弹幕拉取 `/comment/{episode_id}?withRelated=true`），带限流与熔断器，
//!   绝不硬编码任何私有密钥，亦不向远端泄露本地目录路径；
//! - 开放 [`DanmakuProvider`] Trait 便于社区插件扩展弹幕源。

use crate::bangumi::BANGUMI_USER_AGENT;
use crate::circuit::CircuitBreaker;
use async_trait::async_trait;
use base64::Engine as _;
use fira_types::{ErrorCode, FiraError, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fmt;
use std::io::Read;
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::Mutex;

/// 默认弹弹play OpenAPI v2 基地址。
pub const DEFAULT_DANDANPLAY_API_BASE: &str = "https://api.dandanplay.net/api/v2";

/// 弹弹play 文件哈希计算读取前缀长度（前 16 MiB）。
pub const DANDANPLAY_HASH_WINDOW_BYTES: usize = 16 * 1024 * 1024;

/// 弹弹play 客户端默认最小请求间隔（毫秒）。
pub const DEFAULT_DANDANPLAY_MIN_INTERVAL: Duration = Duration::from_millis(250);

/// 弹幕运动模式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DanmakuMode {
    /// 滚动弹幕（B 站模式码 `1` / `2` / `3` / `6`）。
    #[default]
    Scroll,
    /// 顶部固定弹幕（B 站模式码 `5`）。
    Top,
    /// 底部固定弹幕（B 站模式码 `4`）。
    Bottom,
}

impl DanmakuMode {
    /// 从 B 站 / 弹弹play 整数模式码映射为 [`DanmakuMode`]。
    pub fn from_bilibili_code(code: u32) -> Self {
        match code {
            5 => Self::Top,
            4 => Self::Bottom,
            _ => Self::Scroll,
        }
    }

    /// 转换为标准 B 站 / 弹弹play 整数模式码（滚动=1、底部=4、顶部=5）。
    pub fn to_bilibili_code(self) -> u8 {
        match self {
            Self::Scroll => 1,
            Self::Bottom => 4,
            Self::Top => 5,
        }
    }
}

/// 单条标准化弹幕数据。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DanmakuComment {
    /// 弹幕出现时间（秒）。
    pub time_sec: f64,
    /// 弹幕运动模式（滚动 / 顶部 / 底部）。
    pub mode: DanmakuMode,
    /// 24 位 RGB 颜色值（如白色 `0x00FF_FFFF`）。
    pub color_rgb: u32,
    /// 弹幕正文。
    pub text: String,
    /// 弹幕来源标识（如 `"bilibili_xml"`、`"json"`、`"dandanplay"`）。
    pub source: String,
}

impl DanmakuComment {
    /// 构造一条弹幕条目（自动将 `color_rgb` 限制为 24 位 RGB）。
    pub fn new(
        time_sec: f64,
        mode: DanmakuMode,
        color_rgb: u32,
        text: impl Into<String>,
        source: impl Into<String>,
    ) -> Self {
        Self {
            time_sec,
            mode,
            color_rgb: color_rgb & 0x00FF_FFFF,
            text: text.into(),
            source: source.into(),
        }
    }
}

/// 解析本地 B 站标准 `.xml` 弹幕（`<d p="time,mode,size,color,...">text</d>`），按时间升序排列。
///
/// 采用容错流式扫描器，能够正确处理：
/// - 任意顺序的属性与单/双引号；
/// - `<![CDATA[...]]>` 段落；
/// - 标准 XML 实体、十进制/十六进制数字实体（`&#123;` / `&#x1F600;`）；
/// - 常见第三方弹幕文件中未转义的裸 `&` 或残缺实体。
pub fn parse_bilibili_xml(xml: &str) -> Vec<DanmakuComment> {
    parse_bilibili_xml_with_source(xml, "bilibili_xml")
}

/// 使用自定义来源标识解析 B 站标准 `.xml` 弹幕。
pub fn parse_bilibili_xml_with_source(xml: &str, source: &str) -> Vec<DanmakuComment> {
    let bytes = xml.as_bytes();
    let mut pos = 0usize;
    let mut out = Vec::new();

    while pos < bytes.len() {
        let Some(rel_lt) = xml[pos..].find('<') else {
            break;
        };
        let tag_start = pos + rel_lt;
        let next = tag_start + 1;
        if next >= bytes.len() {
            break;
        }

        // 匹配 `<d ` / `<d\t` / `<d\n` / `<D `
        let tag_char = bytes[next];
        let is_d_tag = (tag_char == b'd' || tag_char == b'D')
            && next + 1 < bytes.len()
            && bytes[next + 1].is_ascii_whitespace();
        if !is_d_tag {
            pos = next;
            continue;
        }

        let Some(open_end) = find_tag_close(xml, next + 1) else {
            break;
        };
        let attrs = &xml[next + 1..open_end];
        let content_start = open_end + 1;

        let Some(close_start) = find_closing_d_tag(xml, content_start) else {
            break;
        };
        let raw_inner = &xml[content_start..close_start];
        pos = close_start + 4; // skip `</d>`

        let Some(p_attr) = extract_p_attribute(attrs) else {
            continue;
        };
        let mut p_parts = p_attr.split(',');
        let Some(time_sec) = p_parts
            .next()
            .and_then(|s| s.trim().parse::<f64>().ok())
            .filter(|t| t.is_finite() && *t >= 0.0)
        else {
            continue;
        };
        let mode_code = p_parts
            .next()
            .and_then(|s| s.trim().parse::<u32>().ok())
            .unwrap_or(1);
        let _size = p_parts.next();
        let color_rgb = p_parts
            .next()
            .and_then(|s| s.trim().parse::<u32>().ok())
            .unwrap_or(0x00FF_FFFF);

        let text = decode_xml_text_resilient(raw_inner).trim().to_string();
        if text.is_empty() {
            continue;
        }

        out.push(DanmakuComment::new(
            time_sec,
            DanmakuMode::from_bilibili_code(mode_code),
            color_rgb,
            text,
            source,
        ));
    }

    sort_danmaku(&mut out);
    out
}

/// 将弹幕列表序列化为标准 B 站 `.xml` 文件内容（可无损往返解析）。
pub fn serialize_bilibili_xml(comments: &[DanmakuComment]) -> String {
    let mut out = String::with_capacity(comments.len() * 64 + 64);
    out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<i>\n");
    for c in comments {
        let time = if c.time_sec.is_finite() && c.time_sec >= 0.0 {
            c.time_sec
        } else {
            0.0
        };
        let mode = c.mode.to_bilibili_code();
        let color = c.color_rgb & 0x00FF_FFFF;
        let escaped = escape_xml_text(&c.text);
        out.push_str(&format!(
            "  <d p=\"{time:.3},{mode},25,{color},0,0,0,0\">{escaped}</d>\n"
        ));
    }
    out.push_str("</i>\n");
    out
}

/// 解析 JSON 弹幕（兼容弹弹play `{"comments": [{"p": "t,m,c", "m": "..."}]}`、数组格式及
/// 标准化 [`DanmakuComment`] 列表格式），按时间升序排列。
pub fn parse_danmaku_json(raw: &str) -> Result<Vec<DanmakuComment>> {
    parse_danmaku_json_with_source(raw, "json")
}

/// 使用自定义默认来源标识解析 JSON 弹幕。
pub fn parse_danmaku_json_with_source(
    raw: &str,
    default_source: &str,
) -> Result<Vec<DanmakuComment>> {
    let stripped = raw.strip_prefix('\u{FEFF}').unwrap_or(raw);
    let value: serde_json::Value = serde_json::from_str(stripped)
        .map_err(|e| FiraError::new(ErrorCode::Decode, format!("invalid danmaku JSON: {e}")))?;

    let list = if let Some(arr) = value.as_array() {
        arr.as_slice()
    } else if let Some(arr) = value.get("comments").and_then(|v| v.as_array()) {
        arr.as_slice()
    } else {
        return Ok(Vec::new());
    };

    let mut out = Vec::with_capacity(list.len());
    for entry in list {
        let Some(obj) = entry.as_object() else {
            continue;
        };
        let text = obj
            .get("m")
            .or_else(|| obj.get("text"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .unwrap_or("");
        if text.is_empty() {
            continue;
        }

        let source = obj
            .get("source")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(default_source);

        if let Some(p_str) = obj.get("p").and_then(|v| v.as_str()) {
            let mut parts = p_str.split(',');
            let Some(time_sec) = parts
                .next()
                .and_then(|s| s.trim().parse::<f64>().ok())
                .filter(|t| t.is_finite() && *t >= 0.0)
            else {
                continue;
            };
            let mode = parts
                .next()
                .and_then(|s| s.trim().parse::<u32>().ok())
                .map(DanmakuMode::from_bilibili_code)
                .unwrap_or(DanmakuMode::Scroll);
            let color_rgb = parts
                .next()
                .and_then(|s| s.trim().parse::<u32>().ok())
                .unwrap_or(0x00FF_FFFF);
            out.push(DanmakuComment::new(time_sec, mode, color_rgb, text, source));
            continue;
        }

        let time_opt = obj
            .get("time_sec")
            .or_else(|| obj.get("time"))
            .and_then(|v| v.as_f64())
            .filter(|t| t.is_finite() && *t >= 0.0);
        let Some(time_sec) = time_opt else {
            continue;
        };

        let mode = match obj.get("mode") {
            Some(serde_json::Value::String(s)) => match s.to_ascii_lowercase().as_str() {
                "top" => DanmakuMode::Top,
                "bottom" => DanmakuMode::Bottom,
                _ => DanmakuMode::Scroll,
            },
            Some(serde_json::Value::Number(n)) => n
                .as_u64()
                .map(|c| DanmakuMode::from_bilibili_code(c as u32))
                .unwrap_or(DanmakuMode::Scroll),
            _ => DanmakuMode::Scroll,
        };
        let color_rgb = obj
            .get("color_rgb")
            .or_else(|| obj.get("color"))
            .and_then(|v| v.as_u64())
            .map(|c| c as u32)
            .unwrap_or(0x00FF_FFFF);

        out.push(DanmakuComment::new(time_sec, mode, color_rgb, text, source));
    }

    sort_danmaku(&mut out);
    Ok(out)
}

/// 将弹幕列表序列化为弹弹play 兼容 JSON 格式（`{"count": N, "comments": [...]}`）。
pub fn serialize_danmaku_json(comments: &[DanmakuComment]) -> Result<String> {
    #[derive(Serialize)]
    struct DandanJsonItem<'a> {
        p: String,
        m: &'a str,
    }
    #[derive(Serialize)]
    struct DandanJsonEnvelope<'a> {
        count: usize,
        comments: Vec<DandanJsonItem<'a>>,
    }

    let items: Vec<DandanJsonItem<'_>> = comments
        .iter()
        .map(|c| {
            let time = if c.time_sec.is_finite() && c.time_sec >= 0.0 {
                c.time_sec
            } else {
                0.0
            };
            DandanJsonItem {
                p: format!(
                    "{time:.3},{},{}",
                    c.mode.to_bilibili_code(),
                    c.color_rgb & 0x00FF_FFFF
                ),
                m: &c.text,
            }
        })
        .collect();

    let envelope = DandanJsonEnvelope {
        count: items.len(),
        comments: items,
    };
    serde_json::to_string(&envelope)
        .map_err(|e| FiraError::internal(format!("failed to serialize danmaku JSON: {e}")))
}

/// 自动识别本地 `.xml` / `.json` 弹幕内容并解析。
pub fn parse_danmaku_auto(raw: &str, extension_hint: Option<&str>) -> Result<Vec<DanmakuComment>> {
    let is_json = extension_hint
        .map(|e| {
            e.trim()
                .trim_start_matches('.')
                .eq_ignore_ascii_case("json")
        })
        .unwrap_or(false)
        || {
            let trimmed = raw.strip_prefix('\u{FEFF}').unwrap_or(raw).trim_start();
            trimmed.starts_with('{') || trimmed.starts_with('[')
        };
    if is_json {
        parse_danmaku_json(raw)
    } else {
        Ok(parse_bilibili_xml(raw))
    }
}

/// 计算弹弹play 视频文件前 16 MiB 的标准 MD5 十六进制哈希（纯 Rust 实现，兼容 `Vfs::read_range`）。
pub fn compute_dandanplay_file_hash(head_bytes: &[u8]) -> String {
    let slice = if head_bytes.len() > DANDANPLAY_HASH_WINDOW_BYTES {
        &head_bytes[..DANDANPLAY_HASH_WINDOW_BYTES]
    } else {
        head_bytes
    };
    let mut md5 = Md5Hasher::new();
    md5.update(slice);
    hex::encode(md5.finalize())
}

/// 以流式固定缓冲从 `Read` 计算前 16 MiB MD5 哈希（O(1) 内存，不读取超出 16 MiB 的尾部内容）。
pub fn compute_dandanplay_file_hash_from_reader<R: Read>(reader: &mut R) -> Result<String> {
    let mut md5 = Md5Hasher::new();
    let mut buf = [0u8; 64 * 1024];
    let mut remaining = DANDANPLAY_HASH_WINDOW_BYTES;

    while remaining > 0 {
        let to_read = remaining.min(buf.len());
        let n = reader.read(&mut buf[..to_read])?;
        if n == 0 {
            break;
        }
        md5.update(&buf[..n]);
        remaining -= n;
    }

    Ok(hex::encode(md5.finalize()))
}

/// 弹幕剧集指纹匹配请求参数。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DanmakuMatchQuery {
    /// 视频文件名（发送前自动剥离目录路径，仅发送纯文件名以保护隐私）。
    pub file_name: String,
    /// 文件前 16 MiB 的 32 位小写十六进制 MD5 哈希（可选）。
    pub file_hash: Option<String>,
    /// 视频文件总字节数（可选）。
    pub file_size: Option<u64>,
    /// 视频时长（秒，可选）。
    pub video_duration_sec: Option<u64>,
    /// 匹配模式（如 `"hashAndFileName"`、`"fileNameOnly"`、`"hashOnly"`）。
    pub match_mode: Option<String>,
}

/// 在线弹幕剧集匹配候选。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DanmakuEpisodeMatch {
    /// 提供方内部的剧集 ID（如弹弹play `episodeId`）。
    pub episode_id: u64,
    /// 可选作品/番剧 ID。
    pub anime_id: Option<u64>,
    /// 作品/番剧标题。
    pub anime_title: String,
    /// 分集标题。
    pub episode_title: String,
    /// 建议弹幕时间偏移（秒）。
    pub shift_sec: f64,
    /// 是否由文件哈希精确命中。
    pub is_exact_match: bool,
}

/// 可选弹弹play 开放平台应用凭据（通过用户配置或运行时环境变量传入，绝不硬编码私钥）。
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DandanplayCredentials {
    /// 弹弹play 开放平台 `AppId`。
    pub app_id: String,
    /// 弹弹play 开放平台 `AppSecret`。
    pub app_secret: String,
}

impl fmt::Debug for DandanplayCredentials {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DandanplayCredentials")
            .field("app_id", &self.app_id)
            .field("app_secret", &"[REDACTED]")
            .finish()
    }
}

impl DandanplayCredentials {
    /// 创建应用凭据（若任一字段为空则返回 `None`）。
    pub fn new(app_id: impl Into<String>, app_secret: impl Into<String>) -> Option<Self> {
        let id = app_id.into().trim().to_string();
        let secret = app_secret.into().trim().to_string();
        if id.is_empty() || secret.is_empty() {
            None
        } else {
            Some(Self {
                app_id: id,
                app_secret: secret,
            })
        }
    }

    /// 尝试从运行时环境变量 `FIRA_DANDANPLAY_APP_ID` / `FIRA_DANDANPLAY_APP_SECRET` 读取凭据。
    pub fn from_env() -> Option<Self> {
        let id = std::env::var("FIRA_DANDANPLAY_APP_ID").ok()?;
        let secret = std::env::var("FIRA_DANDANPLAY_APP_SECRET").ok()?;
        Self::new(id, secret)
    }

    /// 计算弹弹play OpenAPI v2 签名：`Base64(SHA256(appId + timestamp + path + appSecret))`。
    pub fn sign_request(&self, api_path: &str, timestamp_secs: u64) -> String {
        let payload = format!(
            "{}{}{}{}",
            self.app_id, timestamp_secs, api_path, self.app_secret
        );
        let digest = Sha256::digest(payload.as_bytes());
        base64::engine::general_purpose::STANDARD.encode(digest)
    }
}

/// 可扩展在线弹幕提供方抽象接口（内置弹弹play，便于社区插件接入其他弹幕源）。
#[async_trait]
pub trait DanmakuProvider: Send + Sync {
    /// 提供方唯一标识（如 `"dandanplay"`）。
    fn provider_id(&self) -> &str;

    /// 提供方是否启用。
    fn is_enabled(&self) -> bool {
        true
    }

    /// 通过视频文件名/前 16 MiB MD5 哈希匹配对应剧集。
    async fn match_episode(&self, query: &DanmakuMatchQuery) -> Result<Vec<DanmakuEpisodeMatch>>;

    /// 通过番剧关键词与可选分集筛选检索剧集列表。
    async fn search_episodes(
        &self,
        anime: &str,
        episode: Option<&str>,
    ) -> Result<Vec<DanmakuEpisodeMatch>>;

    /// 拉取指定剧集的全部弹幕（可选包含第三方关联源弹幕）。
    async fn fetch_comments(
        &self,
        episode_id: u64,
        with_related: bool,
    ) -> Result<Vec<DanmakuComment>>;
}

/// 弹弹play API v2 在线弹幕客户端。
#[derive(Clone)]
pub struct DandanplayClient {
    api_base: String,
    credentials: Option<DandanplayCredentials>,
    enabled: bool,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
    min_interval: Duration,
    last_request: Arc<Mutex<Option<Instant>>>,
}

impl fmt::Debug for DandanplayClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DandanplayClient")
            .field("api_base", &self.api_base)
            .field("credentials", &self.credentials)
            .field("enabled", &self.enabled)
            .field("circuit_state", &self.breaker.state())
            .finish()
    }
}

impl DandanplayClient {
    /// 使用官方默认基地址创建弹弹play 客户端（未提供凭据时尝试从运行时环境变量读取）。
    pub fn new(credentials: Option<DandanplayCredentials>) -> Result<Self> {
        let effective_creds = credentials.or_else(DandanplayCredentials::from_env);
        let client = reqwest::Client::builder()
            .user_agent(BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(12))
            .connect_timeout(Duration::from_secs(6))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build Dandanplay HTTP client: {e}"))
            })?;
        Self::with_endpoint(DEFAULT_DANDANPLAY_API_BASE, effective_creds, client)
    }

    /// 使用自定义 API 基地址创建弹弹play 客户端（便于代理与离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        credentials: Option<DandanplayCredentials>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid Dandanplay api_base: {e}")))?;
        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            credentials,
            enabled: true,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("dandanplay")),
            min_interval: DEFAULT_DANDANPLAY_MIN_INTERVAL,
            last_request: Arc::new(Mutex::new(None)),
        })
    }

    /// 创建禁用状态的客户端。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_DANDANPLAY_API_BASE.to_string(),
            credentials: None,
            enabled: false,
            client: reqwest::Client::new(),
            breaker: Arc::new(CircuitBreaker::with_defaults("dandanplay")),
            min_interval: DEFAULT_DANDANPLAY_MIN_INTERVAL,
            last_request: Arc::new(Mutex::new(None)),
        }
    }

    /// 自定义请求最小间隔。
    pub fn with_min_interval(mut self, interval: Duration) -> Self {
        self.min_interval = interval;
        self
    }

    /// 自定义提供方熔断器。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = breaker;
        self
    }

    /// 调用 `POST /match` 按文件前 16 MiB MD5 哈希、大小与纯文件名匹配剧集。
    pub async fn match_video(&self, query: &DanmakuMatchQuery) -> Result<Vec<DanmakuEpisodeMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let safe_file_name = sanitize_file_basename(&query.file_name);
        let safe_hash = query
            .file_hash
            .as_deref()
            .map(|h| h.trim().to_ascii_lowercase())
            .filter(|h| h.len() == 32 && h.chars().all(|c| c.is_ascii_hexdigit()));

        if safe_file_name.is_empty() && safe_hash.is_none() {
            return Ok(Vec::new());
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Dandanplay provider circuit breaker is open",
            ));
        }

        self.pace_request().await;

        let url = format!("{}/match", self.api_base);
        let body = serde_json::json!({
            "fileName": safe_file_name,
            "fileHash": safe_hash.unwrap_or_default(),
            "fileSize": query.file_size.unwrap_or(0),
            "videoDuration": query.video_duration_sec.unwrap_or(0),
            "matchMode": query.match_mode.as_deref().unwrap_or("hashAndFileName"),
        });

        let req = self.apply_headers(self.client.post(&url).json(&body), "/api/v2/match");
        let resp = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                self.breaker.record_failure();
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!("Dandanplay match request failed: {}", err.without_url()),
                ));
            }
        };

        if !resp.status().is_success() {
            return Err(self.handle_http_error(resp.status().as_u16()));
        }

        let payload: DandanMatchResponse = resp.json().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode Dandanplay match response: {}",
                    e.without_url()
                ),
            )
        })?;

        self.breaker.record_success();

        let exact = payload.is_matched;
        Ok(payload
            .matches
            .into_iter()
            .map(|m| DanmakuEpisodeMatch {
                episode_id: m.episode_id,
                anime_id: m.anime_id,
                anime_title: m.anime_title,
                episode_title: m.episode_title,
                shift_sec: m.shift,
                is_exact_match: exact,
            })
            .collect())
    }

    /// 调用 `GET /search/episodes` 搜索番剧与分集列表。
    pub async fn search_episodes_api(
        &self,
        anime: &str,
        episode: Option<&str>,
    ) -> Result<Vec<DanmakuEpisodeMatch>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        let trimmed_anime = anime.trim();
        if trimmed_anime.is_empty() {
            return Ok(Vec::new());
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Dandanplay provider circuit breaker is open",
            ));
        }

        self.pace_request().await;

        let mut url = url::Url::parse(&format!("{}/search/episodes", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid Dandanplay search URL: {e}")))?;
        {
            let mut pairs = url.query_pairs_mut();
            pairs.append_pair("anime", trimmed_anime);
            if let Some(ep) = episode.map(str::trim).filter(|s| !s.is_empty()) {
                pairs.append_pair("episode", ep);
            }
        }

        let req = self.apply_headers(self.client.get(url), "/api/v2/search/episodes");
        let resp = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                self.breaker.record_failure();
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!("Dandanplay search request failed: {}", err.without_url()),
                ));
            }
        };

        if !resp.status().is_success() {
            return Err(self.handle_http_error(resp.status().as_u16()));
        }

        let payload: DandanSearchResponse = resp.json().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode Dandanplay search response: {}",
                    e.without_url()
                ),
            )
        })?;

        self.breaker.record_success();

        let mut out = Vec::new();
        for anime_entry in payload.animes {
            for ep in anime_entry.episodes {
                out.push(DanmakuEpisodeMatch {
                    episode_id: ep.episode_id,
                    anime_id: anime_entry.anime_id,
                    anime_title: anime_entry.anime_title.clone(),
                    episode_title: ep.episode_title,
                    shift_sec: 0.0,
                    is_exact_match: false,
                });
            }
        }
        Ok(out)
    }

    /// 调用 `GET /comment/{episode_id}?withRelated=true|false` 拉取剧集弹幕。
    pub async fn fetch_episode_comments(
        &self,
        episode_id: u64,
        with_related: bool,
    ) -> Result<Vec<DanmakuComment>> {
        if !self.enabled {
            return Ok(Vec::new());
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Dandanplay provider circuit breaker is open",
            ));
        }

        self.pace_request().await;

        let sign_path = format!("/api/v2/comment/{episode_id}");
        let url = format!(
            "{}/comment/{episode_id}?withRelated={}",
            self.api_base,
            if with_related { "true" } else { "false" }
        );
        let req = self.apply_headers(self.client.get(&url), &sign_path);
        let resp = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                self.breaker.record_failure();
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!("Dandanplay comment request failed: {}", err.without_url()),
                ));
            }
        };

        if !resp.status().is_success() {
            return Err(self.handle_http_error(resp.status().as_u16()));
        }

        let body = resp.text().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!(
                    "failed to read Dandanplay comments body: {}",
                    e.without_url()
                ),
            )
        })?;

        let comments = parse_danmaku_json_with_source(&body, "dandanplay")?;
        self.breaker.record_success();
        Ok(comments)
    }

    fn apply_headers(
        &self,
        mut req: reqwest::RequestBuilder,
        sign_path: &str,
    ) -> reqwest::RequestBuilder {
        req = req
            .header(reqwest::header::USER_AGENT, BANGUMI_USER_AGENT)
            .header(reqwest::header::ACCEPT, "application/json");
        if let Some(creds) = self.credentials.as_ref() {
            let ts = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.as_secs())
                .unwrap_or(0);
            let sig = creds.sign_request(sign_path, ts);
            req = req
                .header("X-AppId", &creds.app_id)
                .header("X-Timestamp", ts.to_string())
                .header("X-Signature", sig);
        }
        req
    }

    async fn pace_request(&self) {
        if self.min_interval.is_zero() {
            return;
        }
        let sleep_for = {
            let mut guard = self.last_request.lock().await;
            let now = Instant::now();
            let wait = guard
                .and_then(|prev| {
                    self.min_interval
                        .checked_sub(now.saturating_duration_since(prev))
                })
                .unwrap_or(Duration::ZERO);
            *guard = Some(now + wait);
            wait
        };
        if !sleep_for.is_zero() {
            tokio::time::sleep(sleep_for).await;
        }
    }

    fn handle_http_error(&self, status: u16) -> FiraError {
        match status {
            401 | 403 => FiraError::new(
                ErrorCode::Auth,
                format!("Dandanplay authentication rejected (HTTP {status})"),
            ),
            404 => FiraError::not_found("Dandanplay episode or comments not found"),
            429 => {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::RateLimited,
                    "Dandanplay rate limit exceeded (HTTP 429)",
                )
            }
            s if s >= 500 => {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("Dandanplay server error (HTTP {s})"),
                )
            }
            s => FiraError::new(
                ErrorCode::Network,
                format!("Dandanplay unexpected HTTP status {s}"),
            ),
        }
    }
}

#[async_trait]
impl DanmakuProvider for DandanplayClient {
    fn provider_id(&self) -> &str {
        "dandanplay"
    }

    fn is_enabled(&self) -> bool {
        self.enabled
    }

    async fn match_episode(&self, query: &DanmakuMatchQuery) -> Result<Vec<DanmakuEpisodeMatch>> {
        self.match_video(query).await
    }

    async fn search_episodes(
        &self,
        anime: &str,
        episode: Option<&str>,
    ) -> Result<Vec<DanmakuEpisodeMatch>> {
        self.search_episodes_api(anime, episode).await
    }

    async fn fetch_comments(
        &self,
        episode_id: u64,
        with_related: bool,
    ) -> Result<Vec<DanmakuComment>> {
        self.fetch_episode_comments(episode_id, with_related).await
    }
}

/// 仅保留纯文件名，剥离所有本地目录前缀（防止目录与用户名隐私泄露给远端 API）。
pub fn sanitize_file_basename(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    trimmed
        .rsplit(['/', '\\'])
        .find(|seg| !seg.is_empty())
        .unwrap_or("")
        .trim()
        .to_string()
}

fn sort_danmaku(comments: &mut [DanmakuComment]) {
    comments.sort_by(|a, b| a.time_sec.total_cmp(&b.time_sec));
}

fn find_tag_close(xml: &str, start: usize) -> Option<usize> {
    let bytes = xml.as_bytes();
    let mut quote: Option<u8> = None;
    let mut i = start;
    while i < bytes.len() {
        let b = bytes[i];
        match quote {
            Some(q) if b == q => quote = None,
            Some(_) => {}
            None if b == b'"' || b == b'\'' => quote = Some(b),
            None if b == b'>' => return Some(i),
            None => {}
        }
        i += 1;
    }
    None
}

fn find_closing_d_tag(xml: &str, start: usize) -> Option<usize> {
    let bytes = xml.as_bytes();
    let mut i = start;
    while i + 3 < bytes.len() {
        if bytes[i] == b'<'
            && bytes[i + 1] == b'/'
            && (bytes[i + 2] == b'd' || bytes[i + 2] == b'D')
            && bytes[i + 3] == b'>'
        {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn extract_p_attribute(attrs: &str) -> Option<&str> {
    let bytes = attrs.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let name_start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' {
            i += 1;
        }
        let name = &attrs[name_start..i];
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() || bytes[i] != b'=' {
            continue;
        }
        i += 1; // '='
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let (val, next_i) = if bytes[i] == b'"' || bytes[i] == b'\'' {
            let q = bytes[i];
            let v_start = i + 1;
            let rel_end = attrs[v_start..].find(q as char)?;
            (&attrs[v_start..v_start + rel_end], v_start + rel_end + 1)
        } else {
            let v_start = i;
            let mut end = i;
            while end < bytes.len() && !bytes[end].is_ascii_whitespace() {
                end += 1;
            }
            (&attrs[v_start..end], end)
        };
        if name.eq_ignore_ascii_case("p") {
            return Some(val);
        }
        i = next_i;
    }
    None
}

fn decode_xml_text_resilient(raw: &str) -> String {
    let trimmed = raw.trim();
    if let Some(inner) = trimmed
        .strip_prefix("<![CDATA[")
        .and_then(|s| s.strip_suffix("]]>"))
    {
        return inner.to_string();
    }

    let mut out = String::with_capacity(raw.len());
    let mut rest = raw;
    while let Some(amp_idx) = rest.find('&') {
        out.push_str(&rest[..amp_idx]);
        let after_amp = &rest[amp_idx + 1..];
        if let Some(semi_idx) = after_amp.find(';') {
            // 仅把长度合理且不含空白的片段视为 XML 实体，其余按裸 `&` 容错保留。
            let entity = &after_amp[..semi_idx];
            if !entity.is_empty() && entity.len() <= 16 && !entity.contains(char::is_whitespace) {
                if let Some(decoded) = decode_xml_entity(entity) {
                    out.push(decoded);
                    rest = &after_amp[semi_idx + 1..];
                    continue;
                }
            }
        }
        out.push('&');
        rest = after_amp;
    }
    out.push_str(rest);
    out
}

fn decode_xml_entity(entity: &str) -> Option<char> {
    match entity {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        _ if entity.starts_with("#x") || entity.starts_with("#X") => {
            let code = u32::from_str_radix(&entity[2..], 16).ok()?;
            char::from_u32(code)
        }
        _ if entity.starts_with('#') => {
            let code = entity[1..].parse::<u32>().ok()?;
            char::from_u32(code)
        }
        _ => None,
    }
}

fn escape_xml_text(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            _ => out.push(ch),
        }
    }
    out
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DandanMatchResponse {
    #[serde(default)]
    is_matched: bool,
    #[serde(default)]
    matches: Vec<DandanMatchEntry>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DandanMatchEntry {
    episode_id: u64,
    #[serde(default)]
    anime_id: Option<u64>,
    #[serde(default)]
    anime_title: String,
    #[serde(default)]
    episode_title: String,
    #[serde(default)]
    shift: f64,
}

#[derive(Debug, Deserialize)]
struct DandanSearchResponse {
    #[serde(default)]
    animes: Vec<DandanSearchAnime>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DandanSearchAnime {
    #[serde(default)]
    anime_id: Option<u64>,
    #[serde(default)]
    anime_title: String,
    #[serde(default)]
    episodes: Vec<DandanSearchEpisode>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DandanSearchEpisode {
    episode_id: u64,
    #[serde(default)]
    episode_title: String,
}

/// 纯 Rust RFC 1321 MD5 摘要器（仅用于弹弹play 文件前 16 MiB 指纹兼容，不用于安全加密）。
struct Md5Hasher {
    state: [u32; 4],
    total_len: u64,
    buffer: [u8; 64],
    buf_len: usize,
}

impl Md5Hasher {
    const SHIFT: [u32; 64] = [
        7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 5, 9, 14, 20, 5, 9, 14, 20, 5,
        9, 14, 20, 5, 9, 14, 20, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 6, 10,
        15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];

    const K: [u32; 64] = [
        0xd76a_a478,
        0xe8c7_b756,
        0x2420_70db,
        0xc1bd_ceee,
        0xf57c_0faf,
        0x4787_c62a,
        0xa830_4613,
        0xfd46_9501,
        0x6980_98d8,
        0x8b44_f7af,
        0xffff_5bb1,
        0x895c_d7be,
        0x6b90_1122,
        0xfd98_7193,
        0xa679_438e,
        0x49b4_0821,
        0xf61e_2562,
        0xc040_b340,
        0x265e_5a51,
        0xe9b6_c7aa,
        0xd62f_105d,
        0x0244_1453,
        0xd8a1_e681,
        0xe7d3_fbc8,
        0x21e1_cde6,
        0xc337_07d6,
        0xf4d5_0d87,
        0x455a_14ed,
        0xa9e3_e905,
        0xfcef_a3f8,
        0x676f_02d9,
        0x8d2a_4c8a,
        0xfffa_3942,
        0x8771_f681,
        0x6d9d_6122,
        0xfde5_380c,
        0xa4be_ea44,
        0x4bde_cfa9,
        0xf6bb_4b60,
        0xbebf_bc70,
        0x289b_7ec6,
        0xeaa1_27fa,
        0xd4ef_3085,
        0x0488_1d05,
        0xd9d4_d039,
        0xe6db_99e5,
        0x1fa2_7cf8,
        0xc4ac_5665,
        0xf429_2244,
        0x432a_ff97,
        0xab94_23a7,
        0xfc93_a039,
        0x655b_59c3,
        0x8f0c_cc92,
        0xffef_f47d,
        0x8584_5dd1,
        0x6fa8_7e4f,
        0xfe2c_e6e0,
        0xa301_4314,
        0x4e08_11a1,
        0xf753_7e82,
        0xbd3a_f235,
        0x2ad7_d2bb,
        0xeb86_d391,
    ];

    fn new() -> Self {
        Self {
            state: [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476],
            total_len: 0,
            buffer: [0u8; 64],
            buf_len: 0,
        }
    }

    fn update(&mut self, mut input: &[u8]) {
        self.total_len = self.total_len.wrapping_add(input.len() as u64);
        if self.buf_len > 0 {
            let need = 64 - self.buf_len;
            let take = need.min(input.len());
            self.buffer[self.buf_len..self.buf_len + take].copy_from_slice(&input[..take]);
            self.buf_len += take;
            input = &input[take..];
            if self.buf_len == 64 {
                let block = self.buffer;
                self.compress(&block);
                self.buf_len = 0;
            }
        }
        let mut chunks = input.chunks_exact(64);
        for chunk in &mut chunks {
            let mut block = [0u8; 64];
            block.copy_from_slice(chunk);
            self.compress(&block);
        }
        let rem = chunks.remainder();
        if !rem.is_empty() {
            self.buffer[..rem.len()].copy_from_slice(rem);
            self.buf_len = rem.len();
        }
    }

    fn finalize(mut self) -> [u8; 16] {
        let bit_len = self.total_len.wrapping_mul(8);
        self.update(&[0x80]);
        let pad_zeros = if self.buf_len <= 56 {
            56 - self.buf_len
        } else {
            120 - self.buf_len
        };
        let zeros = [0u8; 64];
        let mut remaining = pad_zeros;
        while remaining > 0 {
            let take = remaining.min(64);
            self.update(&zeros[..take]);
            remaining -= take;
        }
        self.update(&bit_len.to_le_bytes());

        let mut digest = [0u8; 16];
        for (i, word) in self.state.iter().enumerate() {
            digest[i * 4..(i + 1) * 4].copy_from_slice(&word.to_le_bytes());
        }
        digest
    }

    fn compress(&mut self, block: &[u8; 64]) {
        let mut m = [0u32; 16];
        for (i, word) in m.iter_mut().enumerate() {
            *word = u32::from_le_bytes([
                block[i * 4],
                block[i * 4 + 1],
                block[i * 4 + 2],
                block[i * 4 + 3],
            ]);
        }

        let [mut a, mut b, mut c, mut d] = self.state;
        for i in 0..64 {
            let (f, g) = match i {
                0..=15 => ((b & c) | ((!b) & d), i),
                16..=31 => ((d & b) | ((!d) & c), (5 * i + 1) % 16),
                32..=47 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | (!d)), (7 * i) % 16),
            };
            let temp = d;
            d = c;
            c = b;
            let sum = a
                .wrapping_add(f)
                .wrapping_add(Self::K[i])
                .wrapping_add(m[g]);
            b = b.wrapping_add(sum.rotate_left(Self::SHIFT[i]));
            a = temp;
        }

        self.state[0] = self.state[0].wrapping_add(a);
        self.state[1] = self.state[1].wrapping_add(b);
        self.state[2] = self.state[2].wrapping_add(c);
        self.state[3] = self.state[3].wrapping_add(d);
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::{Path as AxumPath, Query};
    use axum::http::HeaderMap;
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use std::collections::HashMap;
    use std::io::Cursor;

    #[test]
    fn md5_matches_rfc1321_test_vectors() {
        assert_eq!(
            compute_dandanplay_file_hash(b""),
            "d41d8cd98f00b204e9800998ecf8427e"
        );
        assert_eq!(
            compute_dandanplay_file_hash(b"a"),
            "0cc175b9c0f1b6a831c399e269772661"
        );
        assert_eq!(
            compute_dandanplay_file_hash(b"abc"),
            "900150983cd24fb0d6963f7d28e17f72"
        );
        assert_eq!(
            compute_dandanplay_file_hash(b"message digest"),
            "f96b697d7cb7938d525a2f31aaf161d0"
        );
        assert_eq!(
            compute_dandanplay_file_hash(b"abcdefghijklmnopqrstuvwxyz"),
            "c3fcd3d76192e4007dfb496cca67e13b"
        );

        let mut cursor = Cursor::new(b"message digest".to_vec());
        assert_eq!(
            compute_dandanplay_file_hash_from_reader(&mut cursor).unwrap(),
            "f96b697d7cb7938d525a2f31aaf161d0"
        );
    }

    #[test]
    fn bilibili_xml_resilient_parse_and_round_trip() {
        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<i>
  <d p="12.500,5,25,16711680,0,0,0,0">Top &amp; Red &#x1F525;</d>
  <d p='3.200,1,25,16777215,0,0,0,0'>Bare & ampersand &broken; stays intact</d>
  <d p="8.0,4,25,65280,0,0,0,0"><![CDATA[Bottom <green> & raw]]></d>
  <d p="-1.0,1,25,16777215">Negative ignored</d>
</i>"#;

        let parsed = parse_bilibili_xml(xml);
        assert_eq!(parsed.len(), 3);
        // 按时间升序排列
        assert!((parsed[0].time_sec - 3.2).abs() < 1e-6);
        assert_eq!(parsed[0].mode, DanmakuMode::Scroll);
        assert_eq!(parsed[0].text, "Bare & ampersand &broken; stays intact");

        assert!((parsed[1].time_sec - 8.0).abs() < 1e-6);
        assert_eq!(parsed[1].mode, DanmakuMode::Bottom);
        assert_eq!(parsed[1].color_rgb, 0x00FF00);
        assert_eq!(parsed[1].text, "Bottom <green> & raw");

        assert!((parsed[2].time_sec - 12.5).abs() < 1e-6);
        assert_eq!(parsed[2].mode, DanmakuMode::Top);
        assert_eq!(parsed[2].color_rgb, 0xFF0000);
        assert_eq!(parsed[2].text, "Top & Red 🔥");

        // 序列化后再解析无损一致
        let serialized = serialize_bilibili_xml(&parsed);
        let reparsed = parse_bilibili_xml(&serialized);
        assert_eq!(reparsed, parsed);
    }

    #[test]
    fn danmaku_json_parse_serialize_and_auto_detect() {
        let json = r#"{
            "count": 2,
            "comments": [
                {"cid": 1, "p": "20.5,5,16776960,userA", "m": "Yellow Top"},
                {"cid": 2, "p": "5.25,1,16777215,userB", "m": "First Scroll"}
            ]
        }"#;
        let parsed = parse_danmaku_auto(json, None).unwrap();
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].text, "First Scroll");
        assert_eq!(parsed[0].mode, DanmakuMode::Scroll);
        assert_eq!(parsed[1].text, "Yellow Top");
        assert_eq!(parsed[1].mode, DanmakuMode::Top);
        assert_eq!(parsed[1].color_rgb, 0xFFFF00);

        let serialized = serialize_danmaku_json(&parsed).unwrap();
        let reparsed = parse_danmaku_json(&serialized).unwrap();
        assert_eq!(reparsed, parsed);
    }

    #[tokio::test]
    async fn dandanplay_client_match_search_comments_and_privacy_sanitization() {
        let app = Router::new()
            .route(
                "/api/v2/match",
                post(
                    |headers: HeaderMap, Json(body): Json<serde_json::Value>| async move {
                        // 验证凭据签名头存在且文件名已剥离路径前缀
                        assert_eq!(
                            headers.get("x-appid").and_then(|v| v.to_str().ok()),
                            Some("demo-app")
                        );
                        assert!(headers.get("x-signature").is_some());
                        assert_eq!(body["fileName"], "Frieren - 01.mkv");
                        assert_eq!(body["fileHash"], "d41d8cd98f00b204e9800998ecf8427e");
                        Json(serde_json::json!({
                            "isMatched": true,
                            "matches": [{
                                "episodeId": 10001,
                                "animeId": 500,
                                "animeTitle": "葬送的芙莉莲",
                                "episodeTitle": "第1话 冒险的终点",
                                "shift": 0.5
                            }]
                        }))
                    },
                ),
            )
            .route(
                "/api/v2/search/episodes",
                get(|Query(params): Query<HashMap<String, String>>| async move {
                    assert_eq!(params.get("anime").map(String::as_str), Some("芙莉莲"));
                    Json(serde_json::json!({
                        "animes": [{
                            "animeId": 500,
                            "animeTitle": "葬送的芙莉莲",
                            "episodes": [{
                                "episodeId": 10001,
                                "episodeTitle": "第1话 冒险的终点"
                            }]
                        }]
                    }))
                }),
            )
            .route(
                "/api/v2/comment/{episode_id}",
                get(
                    |AxumPath(ep_id): AxumPath<u64>,
                     Query(params): Query<HashMap<String, String>>| async move {
                        assert_eq!(ep_id, 10001);
                        assert_eq!(params.get("withRelated").map(String::as_str), Some("true"));
                        Json(serde_json::json!({
                            "count": 2,
                            "comments": [
                                {"p": "42.0,1,16777215,u1", "m": "神作开播！"},
                                {"p": "10.5,5,16711680,u2", "m": "OP 神曲"}
                            ]
                        }))
                    },
                ),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let creds = DandanplayCredentials::new("demo-app", "super-secret-value").unwrap();
        assert!(!format!("{creds:?}").contains("super-secret-value"));

        let client = DandanplayClient::with_endpoint(
            format!("http://{addr}/api/v2"),
            Some(creds),
            reqwest::Client::new(),
        )
        .unwrap()
        .with_min_interval(Duration::ZERO);

        let matches = client
            .match_episode(&DanmakuMatchQuery {
                file_name: r"D:\Media\Anime\Frieren - 01.mkv".to_string(),
                file_hash: Some("d41d8cd98f00b204e9800998ecf8427e".to_string()),
                file_size: Some(1_048_576),
                video_duration_sec: Some(1440),
                match_mode: None,
            })
            .await
            .unwrap();
        assert_eq!(matches.len(), 1);
        assert_eq!(matches[0].episode_id, 10001);
        assert!(matches[0].is_exact_match);
        assert!((matches[0].shift_sec - 0.5).abs() < 1e-6);

        let searched = client.search_episodes("芙莉莲", None).await.unwrap();
        assert_eq!(searched.len(), 1);
        assert_eq!(searched[0].anime_title, "葬送的芙莉莲");

        let comments = client.fetch_comments(10001, true).await.unwrap();
        assert_eq!(comments.len(), 2);
        assert_eq!(comments[0].text, "OP 神曲");
        assert_eq!(comments[0].source, "dandanplay");
        assert_eq!(comments[1].text, "神作开播！");

        server.abort();
    }
}
