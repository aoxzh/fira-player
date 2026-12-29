// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! OpenList / Alist 原生 REST API v3 虚拟文件系统后端。
//!
//! 相比经 WebDAV 代理中转，原生调用 OpenList / Alist v3 API（`/api/auth/login`、`/api/fs/list`、
//! `/api/fs/get`）可直接解析云盘/网盘的 CDN `raw_url` 与必需请求头（`Referer`/`User-Agent`），
//! 并通过 `Range` 分片直连拉流，且在 CDN 签名链接返回 `401`/`403` 时自动刷新直链重试。

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::{Bytes, BytesMut};
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use futures_util::StreamExt;
use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use reqwest::header::{HeaderName, HeaderValue, AUTHORIZATION, RANGE};
use reqwest::StatusCode;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fmt;
use std::ops::Range;
use std::time::{Duration, Instant};
use tokio::sync::{Mutex, RwLock};
use url::Url;

/// 默认单页目录枚举条数。
pub const DEFAULT_OPENLIST_PER_PAGE: u32 = 200;
/// 缓存直链默认有效期（10 分钟）。
const DIRECT_LINK_CACHE_TTL: Duration = Duration::from_secs(600);
/// 直链缓存最大容量。
const DIRECT_LINK_CACHE_CAP: usize = 256;
/// 分页防御性上限。
const MAX_LIST_PAGES: u32 = 1000;

const PATH_ENCODE_SET: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'.')
    .remove(b'_')
    .remove(b'~')
    .remove(b'/');

/// OpenList / Alist 认证方式。
#[derive(Clone, PartialEq, Eq)]
pub enum OpenListAuth {
    /// 匿名访问（公开站点）。
    Anonymous,
    /// 使用预先签发的 JWT Token。
    Token(String),
    /// 使用用户名与密码调用 `POST /api/auth/login` 自动获取并刷新 JWT Token。
    Credentials {
        /// 登录用户名。
        username: String,
        /// 登录密码（绝不输出到日志或 Debug）。
        password: String,
    },
}

impl fmt::Debug for OpenListAuth {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Anonymous => write!(f, "OpenListAuth::Anonymous"),
            Self::Token(_) => write!(f, "OpenListAuth::Token([REDACTED])"),
            Self::Credentials { username, .. } => f
                .debug_struct("OpenListAuth::Credentials")
                .field("username", username)
                .field("password", &"[REDACTED]")
                .finish(),
        }
    }
}

/// OpenList / Alist 原生 VFS 配置。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenListConfig {
    /// 服务基地址（如 `https://pan.example.invalid` 或 `http://192.168.1.10:5244`）。
    pub base_url: String,
    /// 可选根路径前缀（例如 `"/Movies"`，空串或 `"/"` 表示根目录）。
    pub root_path: String,
    /// 认证方式。
    pub auth: OpenListAuth,
    /// 可选目录访问密码（对应 `fs/list` 与 `fs/get` 的 `password` 字段）。
    pub folder_password: Option<String>,
    /// 每页拉取条数（默认 200）。
    pub per_page: u32,
    /// 列目录时是否强制远端刷新缓存。
    pub refresh: bool,
    /// 是否显式允许自签名/无效 HTTPS TLS 证书（默认 `false`）。
    pub allow_insecure_tls: bool,
}

impl OpenListConfig {
    /// 创建匿名访问配置。
    pub fn new(base_url: impl Into<String>) -> Self {
        Self {
            base_url: base_url.into(),
            root_path: String::new(),
            auth: OpenListAuth::Anonymous,
            folder_password: None,
            per_page: DEFAULT_OPENLIST_PER_PAGE,
            refresh: false,
            allow_insecure_tls: false,
        }
    }

    /// 设置根目录前缀。
    pub fn with_root_path(mut self, root_path: impl Into<String>) -> Self {
        self.root_path = root_path.into();
        self
    }

    /// 设置预签发 Token。
    pub fn with_token(mut self, token: impl Into<String>) -> Self {
        self.auth = OpenListAuth::Token(token.into());
        self
    }

    /// 设置用户名与密码登录凭据。
    pub fn with_credentials(
        mut self,
        username: impl Into<String>,
        password: impl Into<String>,
    ) -> Self {
        self.auth = OpenListAuth::Credentials {
            username: username.into(),
            password: password.into(),
        };
        self
    }

    /// 设置目录加密访问密码。
    pub fn with_folder_password(mut self, password: impl Into<String>) -> Self {
        let p = password.into();
        self.folder_password = (!p.is_empty()).then_some(p);
        self
    }

    /// 设置是否显式放行自签名/无效 HTTPS TLS 证书。
    pub fn with_allow_insecure_tls(mut self, allow: bool) -> Self {
        self.allow_insecure_tls = allow;
        self
    }
}

/// OpenList `/api/fs/list` 返回的单条目录项。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenListEntry {
    /// 条目文件名或目录名。
    pub name: String,
    /// 文件大小（字节；目录为 0）。
    pub size: u64,
    /// 是否为目录。
    pub is_dir: bool,
    /// 修改时间（Unix 毫秒）。
    pub mtime_ms: i64,
    /// 缩略图 URL（如有）。
    pub thumb: Option<String>,
    /// 签名字符串（如有）。
    pub sign: Option<String>,
}

/// OpenList `/api/fs/get` 解析得到的直连媒体流信息。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OpenListDirectLink {
    /// 可直接播放或 Range 读取的 CDN / 源站 URL。
    pub url: String,
    /// 播放该直链时必须携带的 HTTP 请求头（如 `Referer`、`User-Agent`）。
    pub headers: Vec<(String, String)>,
    /// 文件大小（字节）。
    pub size: u64,
    /// 修改时间（Unix 毫秒）。
    pub mtime_ms: i64,
    /// 签名参数（如有）。
    pub sign: Option<String>,
    /// 缩略图 URL（如有）。
    pub thumb: Option<String>,
}

#[derive(Clone)]
struct CachedDirectLink {
    link: OpenListDirectLink,
    fetched_at: Instant,
}

/// OpenList / Alist REST API v3 原生 VFS 实现。
pub struct OpenListVfs {
    base_url: String,
    root_path: String,
    auth: OpenListAuth,
    folder_password: String,
    per_page: u32,
    refresh: bool,
    allow_insecure_tls: bool,
    client: reqwest::Client,
    token: Mutex<Option<String>>,
    direct_cache: RwLock<HashMap<String, CachedDirectLink>>,
}

impl OpenListVfs {
    /// 根据 [`OpenListConfig`] 创建客户端实例。
    pub fn new(config: OpenListConfig) -> Result<Self> {
        let mut builder = reqwest::Client::builder()
            .user_agent(concat!("FiraPlayer/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(10))
            .read_timeout(Duration::from_secs(30))
            .pool_max_idle_per_host(16)
            .pool_idle_timeout(Duration::from_secs(90))
            .tcp_nodelay(true)
            .tcp_keepalive(Duration::from_secs(30));
        if config.allow_insecure_tls {
            builder = builder.danger_accept_invalid_certs(true);
        }
        let client = builder
            .build()
            .map_err(|e| FiraError::internal(format!("openlist: build HTTP client failed: {e}")))?;
        Self::with_client(config, client)
    }

    /// 返回当前客户端是否显式启用了自签名/无效 HTTPS TLS 证书放行。
    pub fn allow_insecure_tls(&self) -> bool {
        self.allow_insecure_tls
    }

    /// 使用自定义 `reqwest::Client` 创建实例（便于代理或测试注入）。
    pub fn with_client(config: OpenListConfig, client: reqwest::Client) -> Result<Self> {
        let parsed = Url::parse(config.base_url.trim())
            .map_err(|e| FiraError::invalid(format!("openlist: invalid base_url: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "openlist: base_url must use http or https scheme",
            ));
        }

        // 剥离任何可能意外混入的 URL userinfo，避免凭据泄露
        let mut clean_url = parsed;
        let _ = clean_url.set_username("");
        let _ = clean_url.set_password(None);
        let base_url = clean_url.as_str().trim_end_matches('/').to_string();

        let root_path = normalize_remote_root(&config.root_path);
        let initial_token = match &config.auth {
            OpenListAuth::Token(t) if !t.trim().is_empty() => Some(t.trim().to_string()),
            _ => None,
        };

        Ok(Self {
            base_url,
            root_path,
            auth: config.auth,
            folder_password: config.folder_password.unwrap_or_default(),
            per_page: config.per_page.clamp(1, 1000),
            refresh: config.refresh,
            allow_insecure_tls: config.allow_insecure_tls,
            client,
            token: Mutex::new(initial_token),
            direct_cache: RwLock::new(HashMap::new()),
        })
    }

    /// 显式执行 `POST /api/auth/login` 登录并缓存 JWT Token。
    pub async fn login(&self) -> Result<String> {
        let (username, password) = match &self.auth {
            OpenListAuth::Credentials { username, password } => {
                (username.as_str(), password.as_str())
            }
            OpenListAuth::Token(t) => return Ok(t.clone()),
            OpenListAuth::Anonymous => {
                return Err(FiraError::new(
                    ErrorCode::Auth,
                    "openlist: cannot login without credentials",
                ));
            }
        };

        let url = format!("{}/api/auth/login", self.base_url);
        let resp = self
            .client
            .post(&url)
            .json(&json!({
                "username": username,
                "password": password,
            }))
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "openlist login failed: {}",
                        crate::redact_url_credentials(&e.to_string())
                    ),
                )
            })?;

        let status = resp.status();
        let body: Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "openlist login decode: {}",
                    crate::redact_url_credentials(&e.to_string())
                ),
            )
        })?;

        let data = unwrap_api_envelope(status, &body)?;
        let token = data
            .get("token")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| {
                FiraError::new(ErrorCode::Auth, "openlist: login response missing token")
            })?
            .to_string();

        let mut guard = self.token.lock().await;
        *guard = Some(token.clone());
        Ok(token)
    }

    /// 列出指定 VFS 目录下的所有原始 [`OpenListEntry`]（自动翻页拉取完整列表）。
    pub async fn list_entries(&self, dir: &VfsPath) -> Result<Vec<OpenListEntry>> {
        let remote_path = self.remote_path(dir);
        let mut all = Vec::new();
        let mut seen_raw: u64 = 0;
        let mut page: u32 = 1;

        while page <= MAX_LIST_PAGES {
            let payload = json!({
                "path": remote_path,
                "password": self.folder_password,
                "page": page,
                "per_page": self.per_page,
                "refresh": self.refresh,
            });
            let data = self.post_api("/api/fs/list", &payload).await?;
            // 部分存储驱动会省略 `total` 或固定返回 `0`：此时只能依赖页大小与空页判断末尾，
            // 绝不能在 `total == 0` 时把第一页就误判为 `all.len() >= total` 而提前终止。
            let total = data.get("total").and_then(Value::as_u64).filter(|&t| t > 0);
            let Some(content) = data.get("content").and_then(Value::as_array) else {
                break;
            };
            if content.is_empty() {
                break;
            }
            seen_raw = seen_raw.saturating_add(content.len() as u64);
            for item in content {
                let name = item
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or_default()
                    .trim()
                    .to_string();
                if name.is_empty()
                    || name == "."
                    || name == ".."
                    || name.contains('/')
                    || name.contains('\\')
                    || name.contains('\0')
                {
                    continue;
                }
                let is_dir = item.get("is_dir").and_then(Value::as_bool).unwrap_or(false);
                let size = if is_dir {
                    0
                } else {
                    item.get("size").and_then(Value::as_u64).unwrap_or(0)
                };
                let mtime_ms = item
                    .get("modified")
                    .and_then(Value::as_str)
                    .and_then(parse_iso8601_ms)
                    .unwrap_or(0);
                let thumb = item
                    .get("thumb")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
                let sign = item
                    .get("sign")
                    .and_then(Value::as_str)
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);

                all.push(OpenListEntry {
                    name,
                    size,
                    is_dir,
                    mtime_ms,
                    thumb,
                    sign,
                });
            }

            if total.is_some_and(|t| seen_raw >= t) || (content.len() as u32) < self.per_page {
                break;
            }
            page += 1;
        }

        Ok(all)
    }

    /// 调用 `POST /api/fs/get` 解析直连 CDN URL 与所需 HTTP 请求头（不经过 WebDAV 代理瓶颈）。
    pub async fn resolve_direct_stream(&self, path: &VfsPath) -> Result<OpenListDirectLink> {
        let remote_path = self.remote_path(path);
        let payload = json!({
            "path": remote_path,
            "password": self.folder_password,
        });
        let data = self.post_api("/api/fs/get", &payload).await?;

        let is_dir = data.get("is_dir").and_then(Value::as_bool).unwrap_or(false);
        if is_dir {
            return Err(FiraError::invalid(format!(
                "openlist: '{}' is a directory, not a streamable file",
                path.as_str()
            )));
        }

        let size = data.get("size").and_then(Value::as_u64).unwrap_or(0);
        let mtime_ms = data
            .get("modified")
            .and_then(Value::as_str)
            .and_then(parse_iso8601_ms)
            .unwrap_or(0);
        let sign = data
            .get("sign")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);
        let thumb = data
            .get("thumb")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);

        let raw_url = data
            .get("raw_url")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty());

        let url = match raw_url {
            Some(u) => resolve_raw_url(&self.base_url, u)?,
            None => build_fallback_download_url(&self.base_url, &remote_path, sign.as_deref()),
        };

        let headers = parse_openlist_headers(data.get("header"));
        let link = OpenListDirectLink {
            url,
            headers,
            size,
            mtime_ms,
            sign,
            thumb,
        };

        self.cache_direct_link(path.as_str(), link.clone()).await;
        Ok(link)
    }

    async fn get_or_resolve_direct_link(&self, path: &VfsPath) -> Result<OpenListDirectLink> {
        {
            let guard = self.direct_cache.read().await;
            if let Some(cached) = guard.get(path.as_str()) {
                if cached.fetched_at.elapsed() < DIRECT_LINK_CACHE_TTL {
                    return Ok(cached.link.clone());
                }
            }
        }
        self.resolve_direct_stream(path).await
    }

    async fn cache_direct_link(&self, key: &str, link: OpenListDirectLink) {
        let mut guard = self.direct_cache.write().await;
        if guard.len() >= DIRECT_LINK_CACHE_CAP && !guard.contains_key(key) {
            guard.retain(|_, v| v.fetched_at.elapsed() < DIRECT_LINK_CACHE_TTL);
            if guard.len() >= DIRECT_LINK_CACHE_CAP {
                if let Some(oldest_key) = guard
                    .iter()
                    .min_by_key(|(_, v)| v.fetched_at)
                    .map(|(k, _)| k.clone())
                {
                    guard.remove(&oldest_key);
                }
            }
        }
        guard.insert(
            key.to_string(),
            CachedDirectLink {
                link,
                fetched_at: Instant::now(),
            },
        );
    }

    async fn evict_direct_link(&self, key: &str) {
        let mut guard = self.direct_cache.write().await;
        guard.remove(key);
    }

    async fn current_token(&self) -> Result<Option<String>> {
        {
            let guard = self.token.lock().await;
            if let Some(ref t) = *guard {
                return Ok(Some(t.clone()));
            }
        }
        match &self.auth {
            OpenListAuth::Credentials { .. } => Ok(Some(self.login().await?)),
            OpenListAuth::Token(t) if !t.trim().is_empty() => Ok(Some(t.trim().to_string())),
            _ => Ok(None),
        }
    }

    async fn post_api(&self, endpoint: &str, payload: &Value) -> Result<Value> {
        let token = self.current_token().await?;
        let first = self
            .post_api_once(endpoint, payload, token.as_deref())
            .await;
        match first {
            Ok(data) => Ok(data),
            Err(err)
                if err.code == ErrorCode::Auth
                    && matches!(self.auth, OpenListAuth::Credentials { .. }) =>
            {
                let refreshed = self.login().await?;
                self.post_api_once(endpoint, payload, Some(&refreshed))
                    .await
            }
            Err(err) => Err(err),
        }
    }

    async fn post_api_once(
        &self,
        endpoint: &str,
        payload: &Value,
        token: Option<&str>,
    ) -> Result<Value> {
        let url = format!("{}{endpoint}", self.base_url);
        let mut req = self.client.post(&url).json(payload);
        if let Some(tok) = token {
            req = req.header(AUTHORIZATION, tok);
        }
        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!(
                    "openlist {endpoint}: {}",
                    crate::redact_url_credentials(&e.to_string())
                ),
            )
        })?;
        let status = resp.status();
        let body: Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "openlist {endpoint}: {}",
                    crate::redact_url_credentials(&e.to_string())
                ),
            )
        })?;
        unwrap_api_envelope(status, &body)
    }

    async fn fetch_range_once(
        &self,
        link: &OpenListDirectLink,
        range: &Range<u64>,
    ) -> std::result::Result<Bytes, (StatusCode, FiraError)> {
        let range_header = format!("bytes={}-{}", range.start, range.end - 1);
        let mut req = self.client.get(&link.url).header(RANGE, range_header);
        for (k, v) in &link.headers {
            if let (Ok(name), Ok(val)) = (
                HeaderName::from_bytes(k.as_bytes()),
                HeaderValue::from_str(v),
            ) {
                req = req.header(name, val);
            }
        }
        let resp = req.send().await.map_err(|e| {
            (
                StatusCode::BAD_GATEWAY,
                FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "openlist range GET failed: {}",
                        crate::redact_url_credentials(&e.to_string())
                    ),
                ),
            )
        })?;
        let status = resp.status();
        if status == StatusCode::RANGE_NOT_SATISFIABLE {
            return Ok(Bytes::new());
        }
        if !status.is_success() {
            return Err((
                status,
                FiraError::new(
                    if status == StatusCode::UNAUTHORIZED || status == StatusCode::FORBIDDEN {
                        ErrorCode::Auth
                    } else if status == StatusCode::NOT_FOUND {
                        ErrorCode::NotFound
                    } else {
                        ErrorCode::Network
                    },
                    format!("openlist range GET returned HTTP {status}"),
                ),
            ));
        }

        let want = range.end.saturating_sub(range.start);
        let skip = if status == StatusCode::OK {
            range.start
        } else {
            0
        };
        read_openlist_body_capped(resp, want, skip)
            .await
            .map_err(|e| (status, e))
    }

    fn remote_path(&self, path: &VfsPath) -> String {
        let rel = path.as_str().trim_matches('/');
        if self.root_path == "/" {
            if rel.is_empty() {
                "/".to_string()
            } else {
                format!("/{rel}")
            }
        } else if rel.is_empty() {
            self.root_path.clone()
        } else {
            format!("{}/{rel}", self.root_path)
        }
    }
}

#[async_trait]
impl Vfs for OpenListVfs {
    fn kind(&self) -> SourceKind {
        SourceKind::OpenList
    }

    fn capabilities(&self) -> VfsCapabilities {
        VfsCapabilities {
            writable: false,
            watch: false,
            reliable_dir_mtime: true,
            suggested_concurrency: 6,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let entries = self.list_entries(dir).await?;
        let mut out = Vec::with_capacity(entries.len());
        for entry in entries {
            out.push(DirEntry {
                path: dir.join(&entry.name),
                meta: FileMeta {
                    kind: if entry.is_dir {
                        EntryKind::Dir
                    } else {
                        EntryKind::File
                    },
                    size: entry.size,
                    mtime_ms: entry.mtime_ms,
                },
            });
        }
        Ok(out)
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        let remote_path = self.remote_path(path);
        let payload = json!({
            "path": remote_path,
            "password": self.folder_password,
        });
        let data = self.post_api("/api/fs/get", &payload).await?;
        let is_dir = data.get("is_dir").and_then(Value::as_bool).unwrap_or(false);
        let size = if is_dir {
            0
        } else {
            data.get("size").and_then(Value::as_u64).unwrap_or(0)
        };
        let mtime_ms = data
            .get("modified")
            .and_then(Value::as_str)
            .and_then(parse_iso8601_ms)
            .unwrap_or(0);
        Ok(FileMeta {
            kind: if is_dir {
                EntryKind::Dir
            } else {
                EntryKind::File
            },
            size,
            mtime_ms,
        })
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        if range.end < range.start {
            return Err(FiraError::invalid("openlist: range end < start"));
        }
        if range.start == range.end {
            return Ok(Bytes::new());
        }
        let link = self.get_or_resolve_direct_link(path).await?;
        match self.fetch_range_once(&link, &range).await {
            Ok(bytes) => Ok(bytes),
            Err((StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN | StatusCode::GONE, _)) => {
                // 直链签名过期：清除缓存、重新调用 `/api/fs/get` 刷新直链并重试一次
                self.evict_direct_link(path.as_str()).await;
                let fresh = self.resolve_direct_stream(path).await?;
                self.fetch_range_once(&fresh, &range)
                    .await
                    .map_err(|(_, e)| e)
            }
            Err((_, err)) => Err(err),
        }
    }

    async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
        Err(FiraError::unsupported(
            "OpenList native VFS backend is read-only",
        ))
    }

    async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
        Err(FiraError::unsupported(
            "OpenList native VFS backend is read-only",
        ))
    }
}

async fn read_openlist_body_capped(resp: reqwest::Response, want: u64, skip: u64) -> Result<Bytes> {
    let cap = usize::try_from(want)
        .map_err(|_| FiraError::invalid("openlist: requested range exceeds memory limit"))?;
    let mut out = BytesMut::with_capacity(cap.min(2 * 1024 * 1024));
    let mut to_skip = skip;
    let mut stream = resp.bytes_stream();
    while let Some(chunk_res) = stream.next().await {
        let chunk = chunk_res.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!(
                    "openlist read body failed: {}",
                    crate::redact_url_credentials(&e.to_string())
                ),
            )
        })?;
        let slice = if to_skip > 0 {
            let len = chunk.len() as u64;
            if len <= to_skip {
                to_skip -= len;
                continue;
            }
            let offset = to_skip as usize;
            to_skip = 0;
            &chunk[offset..]
        } else {
            &chunk[..]
        };
        let need = cap.saturating_sub(out.len());
        if need == 0 {
            break;
        }
        let take = slice.len().min(need);
        out.extend_from_slice(&slice[..take]);
        if out.len() >= cap {
            break;
        }
    }
    Ok(out.freeze())
}

fn unwrap_api_envelope(http_status: StatusCode, body: &Value) -> Result<Value> {
    if http_status == StatusCode::UNAUTHORIZED {
        return Err(FiraError::new(
            ErrorCode::Auth,
            "openlist: HTTP 401 unauthorized",
        ));
    }
    if http_status == StatusCode::FORBIDDEN {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "openlist: HTTP 403 forbidden",
        ));
    }
    if http_status == StatusCode::NOT_FOUND {
        return Err(FiraError::not_found("openlist: HTTP 404 not found"));
    }
    if !http_status.is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("openlist: HTTP {http_status}"),
        ));
    }

    let code = body.get("code").and_then(Value::as_i64).unwrap_or(200);
    let message = body
        .get("message")
        .and_then(Value::as_str)
        .unwrap_or("unknown error");
    match code {
        200 => Ok(body.get("data").cloned().unwrap_or(Value::Null)),
        401 => Err(FiraError::new(
            ErrorCode::Auth,
            format!("openlist auth error ({code}): {message}"),
        )),
        403 => Err(FiraError::new(
            ErrorCode::PermissionDenied,
            format!("openlist forbidden ({code}): {message}"),
        )),
        404 => Err(FiraError::not_found(format!(
            "openlist not found ({code}): {message}"
        ))),
        _ => Err(FiraError::new(
            ErrorCode::Network,
            format!("openlist API error ({code}): {message}"),
        )),
    }
}

fn normalize_remote_root(raw: &str) -> String {
    let trimmed = raw.trim().replace('\\', "/");
    let stripped = trimmed.trim_matches('/');
    if stripped.is_empty() {
        "/".to_string()
    } else {
        format!("/{stripped}")
    }
}

fn resolve_raw_url(base_url: &str, raw_url: &str) -> Result<String> {
    if raw_url.starts_with("http://") || raw_url.starts_with("https://") {
        let parsed = Url::parse(raw_url)
            .map_err(|e| FiraError::invalid(format!("openlist: invalid raw_url: {e}")))?;
        return Ok(parsed.to_string());
    }
    let base = Url::parse(base_url)
        .map_err(|e| FiraError::invalid(format!("openlist: invalid base_url: {e}")))?;
    let joined = base
        .join(raw_url)
        .map_err(|e| FiraError::invalid(format!("openlist: failed to join raw_url: {e}")))?;
    if !matches!(joined.scheme(), "http" | "https") {
        return Err(FiraError::invalid(
            "openlist: resolved raw_url must use http or https",
        ));
    }
    Ok(joined.to_string())
}

fn build_fallback_download_url(base_url: &str, remote_path: &str, sign: Option<&str>) -> String {
    let encoded = utf8_percent_encode(remote_path, PATH_ENCODE_SET);
    match sign {
        Some(s) if !s.is_empty() => format!("{base_url}/d{encoded}?sign={s}"),
        _ => format!("{base_url}/d{encoded}"),
    }
}

/// 解析 OpenList/Alist `/api/fs/get` 返回的 `header` 字段（支持 JSON 对象或 JSON 字符串形式）。
pub fn parse_openlist_headers(value: Option<&Value>) -> Vec<(String, String)> {
    let Some(val) = value else {
        return Vec::new();
    };
    let parsed_owned;
    let obj = match val {
        Value::Object(map) => map,
        Value::String(s) if !s.trim().is_empty() => {
            let Ok(Value::Object(map)) = serde_json::from_str::<Value>(s) else {
                return Vec::new();
            };
            parsed_owned = map;
            &parsed_owned
        }
        _ => return Vec::new(),
    };

    let mut out = Vec::new();
    for (k, v) in obj {
        let key = k.trim();
        if key.is_empty() {
            continue;
        }
        match v {
            Value::String(s) if !s.trim().is_empty() => {
                out.push((key.to_string(), s.trim().to_string()));
            }
            Value::Array(arr) => {
                if let Some(first) = arr
                    .iter()
                    .find_map(|item| item.as_str().map(str::trim).filter(|s| !s.is_empty()))
                {
                    out.push((key.to_string(), first.to_string()));
                }
            }
            _ => {}
        }
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    out
}

/// 纯 Rust 解析 RFC 3339 / ISO 8601 时间戳（如 `2024-05-01T12:34:56Z` 或 `+08:00`）为 Unix 毫秒。
pub fn parse_iso8601_ms(raw: &str) -> Option<i64> {
    let s = raw.trim();
    if s.len() < 19 {
        return None;
    }
    let year: i64 = s.get(0..4)?.parse().ok()?;
    let month: i64 = s.get(5..7)?.parse().ok()?;
    let day: i64 = s.get(8..10)?.parse().ok()?;
    let hour: i64 = s.get(11..13)?.parse().ok()?;
    let minute: i64 = s.get(14..16)?.parse().ok()?;
    let second: i64 = s.get(17..19)?.parse().ok()?;
    if !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || !(0..=23).contains(&hour)
        || !(0..=59).contains(&minute)
        || !(0..=60).contains(&second)
    {
        return None;
    }

    let mut rest = &s[19..];
    let mut millis: i64 = 0;
    if let Some(after_dot) = rest.strip_prefix('.') {
        let frac_len = after_dot.bytes().take_while(|b| b.is_ascii_digit()).count();
        let frac_str = &after_dot[..frac_len];
        millis = match frac_len {
            0 => 0,
            1 => frac_str.parse::<i64>().ok()? * 100,
            2 => frac_str.parse::<i64>().ok()? * 10,
            _ => frac_str[..3].parse::<i64>().ok()?,
        };
        rest = &after_dot[frac_len..];
    }

    let tz_offset_secs: i64 = if rest.is_empty() || rest == "Z" || rest == "z" {
        0
    } else if rest.len() >= 6 && (rest.starts_with('+') || rest.starts_with('-')) {
        let sign: i64 = if rest.starts_with('+') { 1 } else { -1 };
        let tz_h: i64 = rest.get(1..3)?.parse().ok()?;
        let tz_m: i64 = rest.get(4..6)?.parse().ok()?;
        sign * (tz_h * 3600 + tz_m * 60)
    } else {
        0
    };

    let days = days_from_civil(year, month, day);
    let secs = days * 86_400 + hour * 3600 + minute * 60 + second - tz_offset_secs;
    Some(secs * 1000 + millis)
}

/// Howard Hinnant 算法：将公历年月日换算为距 1970-01-01 的天数。
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let m = month + if month > 2 { -3 } else { 9 };
    let doy = (153 * m + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    #[test]
    fn parses_iso8601_and_openlist_headers() {
        assert_eq!(parse_iso8601_ms("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(
            parse_iso8601_ms("2024-05-01T08:00:00.250+08:00"),
            parse_iso8601_ms("2024-05-01T00:00:00.250Z")
        );

        let str_header = Value::String(
            r#"{"Referer":["https://pan.example.invalid/"],"User-Agent":"OpenListTest"}"#.into(),
        );
        let parsed = parse_openlist_headers(Some(&str_header));
        assert_eq!(
            parsed,
            vec![
                ("Referer".into(), "https://pan.example.invalid/".into()),
                ("User-Agent".into(), "OpenListTest".into()),
            ]
        );
    }

    #[tokio::test]
    async fn openlist_vfs_login_paginated_list_direct_get_and_range_refresh() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        let cdn_hits = Arc::new(AtomicUsize::new(0));
        let cdn_hits_srv = cdn_hits.clone();

        let server = tokio::spawn(async move {
            let media_payload = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
            for _ in 0..8 {
                let Ok((mut sock, _)) = listener.accept().await else {
                    break;
                };
                let mut buf = vec![0u8; 8192];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    continue;
                }
                let req = String::from_utf8_lossy(&buf[..n]);
                let first_line = req.lines().next().unwrap_or_default();
                let body_part = req.split("\r\n\r\n").nth(1).unwrap_or_default();

                if first_line.starts_with("POST /api/auth/login") {
                    let json_body =
                        r#"{"code":200,"message":"success","data":{"token":"jwt-secret-123"}}"#;
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        json_body.len(),
                        json_body
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("POST /api/fs/list") {
                    assert!(
                        req.contains("authorization: jwt-secret-123")
                            || req.contains("Authorization: jwt-secret-123")
                    );
                    let v: Value = serde_json::from_str(body_part).unwrap_or(Value::Null);
                    let page = v.get("page").and_then(Value::as_u64).unwrap_or(1);
                    let json_body = if page == 1 {
                        r#"{"code":200,"message":"success","data":{"total":2,"content":[{"name":"FilmA.mkv","size":36,"is_dir":false,"modified":"2024-05-01T00:00:00Z","sign":"s1","thumb":""}]}}"#
                    } else {
                        r#"{"code":200,"message":"success","data":{"total":2,"content":[{"name":"SubDir","size":0,"is_dir":true,"modified":"2024-05-02T00:00:00Z","sign":"","thumb":""}]}}"#
                    };
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        json_body.len(),
                        json_body
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("POST /api/fs/get") {
                    let hit = cdn_hits_srv.load(Ordering::SeqCst);
                    let cdn_path = if hit == 0 {
                        "/cdn/v1/film.mkv"
                    } else {
                        "/cdn/v2/film.mkv"
                    };
                    let json_body = format!(
                        r#"{{"code":200,"message":"success","data":{{"name":"FilmA.mkv","size":36,"is_dir":false,"modified":"2024-05-01T00:00:00Z","sign":"sig1","thumb":"","raw_url":"http://{addr}{cdn_path}","header":{{"Referer":["https://pan.example.invalid/"],"User-Agent":["OpenListUA"]}}}}}}"#
                    );
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        json_body.len(),
                        json_body
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("GET /cdn/v1/film.mkv") {
                    // 模拟首次签名过期返回 403，触发自动重新 `/api/fs/get` 刷新直链
                    cdn_hits_srv.fetch_add(1, Ordering::SeqCst);
                    let resp = "HTTP/1.1 403 Forbidden\r\nContent-Length: 7\r\nConnection: close\r\n\r\nexpired";
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("GET /cdn/v2/film.mkv") {
                    let lower = req.to_ascii_lowercase();
                    assert!(lower.contains("referer: https://pan.example.invalid/"));
                    assert!(lower.contains("user-agent: openlistua"));
                    assert!(lower.contains("range: bytes=10-19"));
                    let slice = &media_payload[10..20];
                    let resp = format!(
                        "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 10-19/36\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        slice.len()
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                    let _ = sock.write_all(slice).await;
                }
            }
        });

        let mut cfg = OpenListConfig::new(format!("http://{addr}"))
            .with_root_path("/Cinema")
            .with_credentials("alice", "pass123");
        cfg.per_page = 1; // 强制触发分页

        let vfs = OpenListVfs::new(cfg).expect("openlist vfs");
        let entries = vfs.list_dir(&VfsPath::root()).await.expect("list_dir");
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].path.as_str(), "FilmA.mkv");
        assert_eq!(entries[0].meta.kind, EntryKind::File);
        assert_eq!(entries[0].meta.size, 36);
        assert_eq!(entries[1].path.as_str(), "SubDir");
        assert_eq!(entries[1].meta.kind, EntryKind::Dir);

        let film_path = VfsPath::parse("FilmA.mkv").expect("path");
        let direct = vfs
            .resolve_direct_stream(&film_path)
            .await
            .expect("resolve direct");
        assert!(direct.url.contains("/cdn/v1/film.mkv"));
        assert!(direct
            .headers
            .iter()
            .any(|(k, v)| k == "Referer" && v == "https://pan.example.invalid/"));

        // 首次 Range 命中的 v1 返回 403 -> 自动刷新为 v2 并成功读取 bytes 10..20
        let chunk = vfs
            .read_range(&film_path, 10..20)
            .await
            .expect("read_range");
        assert_eq!(chunk.as_ref(), b"ABCDEFGHIJ");
        assert_eq!(cdn_hits.load(Ordering::SeqCst), 1);

        server.abort();
    }

    #[test]
    fn openlist_config_propagates_allow_insecure_tls_flag() {
        let strict = OpenListVfs::new(OpenListConfig::new("https://pan.example.invalid"))
            .expect("strict openlist vfs");
        assert!(!strict.allow_insecure_tls());

        let insecure = OpenListVfs::new(
            OpenListConfig::new("https://pan.example.invalid").with_allow_insecure_tls(true),
        )
        .expect("insecure openlist vfs");
        assert!(insecure.allow_insecure_tls());
    }

    #[tokio::test]
    async fn openlist_filters_traversal_names_and_caps_200_ok_range_reads() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");

        let server = tokio::spawn(async move {
            for _ in 0..4 {
                let Ok((mut sock, _)) = listener.accept().await else {
                    break;
                };
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    continue;
                }
                let req = String::from_utf8_lossy(&buf[..n]);
                let first_line = req.lines().next().unwrap_or_default();
                if first_line.starts_with("POST /api/fs/list") {
                    let json_body = r#"{"code":200,"message":"success","data":{"total":3,"content":[{"name":"../escape.mkv","size":10,"is_dir":false},{"name":"a\\b.mkv","size":10,"is_dir":false},{"name":"safe.mkv","size":100,"is_dir":false}]}}"#;
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        json_body.len(),
                        json_body
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("POST /api/fs/get") {
                    let json_body = format!(
                        r#"{{"code":200,"message":"success","data":{{"name":"safe.mkv","size":100,"is_dir":false,"raw_url":"http://{addr}/full-200"}}}}"#
                    );
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        json_body.len(),
                        json_body
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                } else if first_line.starts_with("GET /full-200") {
                    // Server ignores Range header and returns a larger 200 OK payload.
                    let payload: Vec<u8> = (0..100u8).collect();
                    let resp = format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        payload.len()
                    );
                    let _ = sock.write_all(resp.as_bytes()).await;
                    let _ = sock.write_all(&payload).await;
                }
            }
        });

        let vfs =
            OpenListVfs::new(OpenListConfig::new(format!("http://{addr}"))).expect("openlist vfs");
        let entries = vfs.list_dir(&VfsPath::root()).await.expect("list_dir");
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].path.as_str(), "safe.mkv");

        let safe_path = VfsPath::parse("safe.mkv").expect("path");
        #[allow(clippy::reversed_empty_ranges)]
        let invalid_range = 20..10;
        assert!(vfs.read_range(&safe_path, invalid_range).await.is_err());

        let slice = vfs
            .read_range(&safe_path, 15..25)
            .await
            .expect("capped 200 OK read");
        assert_eq!(slice.as_ref(), &(15u8..25u8).collect::<Vec<u8>>()[..]);

        server.abort();
    }

    #[tokio::test]
    async fn openlist_paginates_past_page_one_when_total_is_zero_or_missing() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");

        let server = tokio::spawn(async move {
            for _ in 0..4 {
                let Ok((mut sock, _)) = listener.accept().await else {
                    break;
                };
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                if n == 0 {
                    continue;
                }
                let req = String::from_utf8_lossy(&buf[..n]);
                let body_part = req.split("\r\n\r\n").nth(1).unwrap_or("");
                let v: Value = serde_json::from_str(body_part).unwrap_or(Value::Null);
                let page = v.get("page").and_then(Value::as_u64).unwrap_or(1);
                // 第 1 页 total=0（2 条，等于 per_page），第 2 页省略 total（1 条 < per_page -> 终止）。
                let json_body = if page == 1 {
                    r#"{"code":200,"message":"success","data":{"total":0,"content":[{"name":"Ep01.mkv","size":100,"is_dir":false},{"name":"Ep02.mkv","size":100,"is_dir":false}]}}"#
                } else {
                    r#"{"code":200,"message":"success","data":{"content":[{"name":"Ep03.mkv","size":100,"is_dir":false}]}}"#
                };
                let resp = format!(
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                    json_body.len(),
                    json_body
                );
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        let mut cfg = OpenListConfig::new(format!("http://{addr}"));
        cfg.per_page = 2;
        let vfs = OpenListVfs::new(cfg).expect("openlist vfs");
        let entries = vfs.list_dir(&VfsPath::root()).await.expect("list_dir");
        let names: Vec<&str> = entries.iter().map(|e| e.path.as_str()).collect();
        assert_eq!(names, vec!["Ep01.mkv", "Ep02.mkv", "Ep03.mkv"]);

        server.abort();
    }
}
