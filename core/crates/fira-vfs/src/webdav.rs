//! WebDAV（SRC-03）：覆盖 Alist/OpenList、Nextcloud、群晖 WebDAV。
//!
//! 实现方式：基于 reqwest 自己实现，只需要 `PROPFIND`（Depth: 1 / 0）、`GET` + `Range`、
//! `PUT`、`MKCOL`、`MOVE`。
//!
//! 注意：
//! - 有些服务（Alist 的部分存储驱动）会 302 跳转到网盘直链，Range 请求要跟随跳转；
//!   reqwest 的默认跳转策略会保留 `Range` 头（只在跨主机的跳转上丢弃 `Authorization`），
//!   所以直链场景下拿到的仍然是 206 分片。
//! - 有些服务不返回 `getlastmodified`，此时 [`VfsCapabilities::reliable_dir_mtime`] 为 `false`，
//!   增量扫描退化。这里用「实际见过 getlastmodified」作为开关。
//! - XML 命名空间前缀不可信：Alist 用 `d:`、Nextcloud 用 `d:`、群晖有的版本用 `D:` 或 `lp1:`、
//!   还有不带前缀的。**解析只按本地名（local name）匹配**，见 `parse_propfind`。
//! - 认证：Basic（URL userinfo 或 `open()` 传入的密码）+ Digest（收到 401 挑战后自动切换）。
//!   凭据只放在请求头里，**不会**出现在 URL、`tracing` 输出或错误消息中。

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use futures_util::StreamExt;
use moka::sync::Cache;
use percent_encoding::{percent_decode_str, utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
use quick_xml::events::{BytesStart, Event};
use quick_xml::Reader;
use reqwest::header::{AUTHORIZATION, WWW_AUTHENTICATE};
use reqwest::{Method, RequestBuilder, Response, StatusCode};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256, Sha512_256};
use std::net::IpAddr;
use std::ops::Range;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::time::Duration;

/// PROPFIND 请求体：只问三个属性，尽量小。
const PROPFIND_BODY: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:resourcetype/>
    <d:getcontentlength/>
    <d:getlastmodified/>
  </d:prop>
</d:propfind>"#;

/// 单次 PROPFIND 最多接受多少个条目（防御性上限，避免被超大目录拖死）。
const MAX_ENTRIES: usize = 200_000;

/// 手动跟随 HTTP 跳转的最大次数。
const MAX_REDIRECTS: usize = 8;

/// 302 CDN 直链缓存上限（覆盖活跃播放文件与多集预读）。
const REDIRECT_CACHE_MAX_ENTRIES: u64 = 256;

/// 302 CDN 直链缓存绝对 TTL（2 分钟：覆盖顺序播放分片请求并低于主流网盘签名过期窗口）。
const REDIRECT_CACHE_TTL: Duration = Duration::from_secs(120);

/// 302 CDN 直链缓存空闲 TTL（60 秒无访问自动淘汰）。
const REDIRECT_CACHE_IDLE_TTL: Duration = Duration::from_secs(60);

/// 路径分段编码集合：`/` 分段后每段只放行 RFC 3986 unreserved 字符。
const PATH_SEGMENT: &AsciiSet = &NON_ALPHANUMERIC
    .remove(b'-')
    .remove(b'.')
    .remove(b'_')
    .remove(b'~');

/// Digest 认证挑战（`WWW-Authenticate: Digest ...`）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct DigestChallenge {
    realm: String,
    nonce: String,
    qop: Option<String>,
    opaque: Option<String>,
    algorithm: Option<String>,
    stale: bool,
}

/// WebDAV 源配置（支持显式放行自签名 HTTPS TLS 证书）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WebDavConfig {
    /// 源根 URL（`http(s)://[user[:pass]@]host[:port]/path`）。
    pub base_url: String,
    /// 可选密码（优先于 URL userinfo 中的密码；不参与序列化落盘）。
    #[serde(default, skip_serializing)]
    pub password: Option<String>,
    /// 是否允许自签名/无效 HTTPS TLS 证书（默认 `false`，仅用户显式开启时生效）。
    #[serde(default)]
    pub allow_insecure_tls: bool,
}

impl WebDavConfig {
    /// 以安全默认配置（严格校验 HTTPS TLS 证书）构造 WebDAV 配置。
    pub fn new(base_url: impl Into<String>, password: Option<String>) -> Self {
        Self {
            base_url: base_url.into(),
            password,
            allow_insecure_tls: false,
        }
    }
}

/// WebDAV 文件系统。
pub struct WebDavVfs {
    /// 源根 URL（已去掉结尾 `/`，**已剥掉 userinfo**）。
    base_url: String,
    /// 源根在服务器上的绝对路径（percent 解码后，无结尾 `/`）。
    base_path: String,
    /// 用户名（来自 URL userinfo）。
    user: String,
    /// 密码（来自 `open()` 的参数，其次 URL userinfo）。
    password: String,
    /// 是否有可用凭据。
    has_credentials: bool,
    /// 是否显式允许自签名/无效 HTTPS 证书。
    allow_insecure_tls: bool,
    /// HTTP 客户端（连接池 + 跳转策略）。
    client: reqwest::Client,
    /// 服务器给的 Digest 挑战；有值后所有请求都走 Digest。
    digest: tokio::sync::Mutex<Option<DigestChallenge>>,
    /// Digest 的 nonce 计数（`nc`）。
    nc: AtomicU32,
    /// Digest 的 cnonce（每个实例固定，够用）。
    cnonce: String,
    /// 是否真的从服务器拿到过 `getlastmodified`。
    saw_mtime: AtomicBool,
    /// 带 TTL 的 302/307 CDN 跳转最终 URL 缓存（`VfsPath -> final_url`）。
    ///
    /// 避免 OpenList/Alist/网盘 WebDAV 在 4K REMUX 播放时每个分块都重复追 302 跳转并触发 429 限流；
    /// 遇到 401/403/404/410 或网络错误时立即驱逐并回退原始 WebDAV URL 重新解析。
    redirect_cache: Cache<String, String>,
}

impl WebDavVfs {
    /// 以 `http(s)://[user[:pass]@]host[:port]/path` 为根创建（默认严格校验 HTTPS 证书）。
    ///
    /// 构造是同步且不发网络请求的：能力、路径解析都在本地完成。
    pub fn new(base_url: &str, password: Option<String>) -> Result<Self> {
        Self::new_with_tls(base_url, password, false)
    }

    /// 根据 [`WebDavConfig`] 创建 WebDAV 文件系统实例。
    pub fn from_config(config: &WebDavConfig) -> Result<Self> {
        Self::new_with_tls(
            &config.base_url,
            config.password.clone(),
            config.allow_insecure_tls,
        )
    }

    /// 创建 WebDAV 文件系统，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    ///
    /// 仅当 `allow_insecure_tls == true` 时才会对底层 `reqwest::Client` 启用
    /// `danger_accept_invalid_certs(true)`。
    pub fn new_with_tls(
        base_url: &str,
        password: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<Self> {
        let parsed = parse_base_url(base_url)?;
        // 必须关闭 reqwest 自动跳转：它在 301/302/303 上会把 PROPFIND 改成 GET，
        // 导致 Apache / nginx / 群晖对「目录不带结尾 `/`」的 301 跳转后拿到 HTML 而非 multistatus，
        // 子目录全部列不出来（「加了 NAS 资源也不出现」的根因之一）。跳转由 [`Self::send`] 手动跟随并保留方法。
        let mut builder = reqwest::Client::builder()
            .user_agent(concat!("FiraPlayer/", env!("CARGO_PKG_VERSION")))
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(10))
            .read_timeout(Duration::from_secs(30))
            .pool_max_idle_per_host(16)
            .pool_idle_timeout(Duration::from_secs(90))
            .tcp_nodelay(true)
            .tcp_keepalive(Duration::from_secs(30));
        if allow_insecure_tls {
            builder = builder.danger_accept_invalid_certs(true);
        }
        let client = builder
            .build()
            .map_err(|e| FiraError::internal(format!("webdav: 创建 HTTP 客户端失败: {e}")))?;
        // 钥匙串里取来的密码也算"有凭据"：地址里不带 userinfo 时同样要发 Basic 认证。
        let keychain = password.filter(|p| !p.is_empty());
        let has_credentials = parsed.has_credentials || keychain.is_some();
        let redirect_cache = Cache::builder()
            .max_capacity(REDIRECT_CACHE_MAX_ENTRIES)
            .time_to_live(REDIRECT_CACHE_TTL)
            .time_to_idle(REDIRECT_CACHE_IDLE_TTL)
            .build();
        Ok(Self {
            base_url: parsed.base_url,
            base_path: parsed.base_path,
            user: parsed.user,
            password: keychain.or(parsed.password).unwrap_or_default(),
            has_credentials,
            allow_insecure_tls,
            client,
            digest: tokio::sync::Mutex::new(None),
            nc: AtomicU32::new(1),
            cnonce: cnonce(),
            saw_mtime: AtomicBool::new(false),
            redirect_cache,
        })
    }

    /// 返回当前客户端是否显式启用了自签名/无效 HTTPS TLS 证书放行。
    pub fn allow_insecure_tls(&self) -> bool {
        self.allow_insecure_tls
    }

    /// 某个 [`VfsPath`] 对应的绝对 URL（已 percent 编码）。
    fn url_for(&self, path: &VfsPath) -> String {
        url_for_base(&self.base_url, path)
    }

    /// 发一个请求，必要时自动补认证头；收到 `401 + Digest` 挑战时切换成 Digest 再试一次。
    ///
    /// 手动跟随 301/302/303/307/308 跳转并**保留原始方法**（PROPFIND 不会被改成 GET）；
    /// 跨源跳转（如 Alist 302 到网盘 CDN 直链）时不再携带认证头。
    ///
    /// `build` 可能被调用多次，每次传入当前要请求的 URL。
    async fn send<F>(&self, method: &str, url: &str, build: F) -> Result<Response>
    where
        F: Fn(&str) -> RequestBuilder,
    {
        let mut current = url.to_string();
        for _ in 0..=MAX_REDIRECTS {
            let resp = self.send_once(method, &current, &build).await?;
            let status = resp.status();
            if !matches!(status.as_u16(), 301 | 302 | 303 | 307 | 308) {
                return Ok(resp);
            }
            let Some(location) = resp
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .map(str::to_string)
            else {
                return Ok(resp);
            };
            let next = url::Url::parse(&current)
                .and_then(|base| base.join(&location))
                .map_err(|e| {
                    FiraError::new(ErrorCode::Network, format!("webdav: 跳转地址不合法: {e}"))
                })?;
            validate_redirect_target(&self.base_url, &next)?;
            tracing::debug!(target: "vfs::webdav", status = status.as_u16(), method, "跟随 WebDAV 跳转");
            current = next.to_string();
        }
        Err(FiraError::new(ErrorCode::Network, "webdav: 跳转次数过多"))
    }

    /// 目标 URL 是否和源根同源（scheme + host + port），同源才发送凭据。
    fn same_origin(&self, url: &str) -> bool {
        match (url::Url::parse(&self.base_url), url::Url::parse(url)) {
            (Ok(a), Ok(b)) => {
                a.scheme() == b.scheme()
                    && a.host_str() == b.host_str()
                    && a.port_or_known_default() == b.port_or_known_default()
            }
            _ => false,
        }
    }

    /// 发一次（不跟随跳转的）请求，处理 Basic / Digest 认证。
    async fn send_once<F>(&self, method: &str, url: &str, build: &F) -> Result<Response>
    where
        F: Fn(&str) -> RequestBuilder,
    {
        let with_auth = self.same_origin(url);
        let challenge = if with_auth {
            self.digest.lock().await.clone()
        } else {
            None
        };
        let rb = if with_auth {
            self.apply_auth(build(url), challenge.as_ref(), method, url)
        } else {
            build(url)
        };
        let resp = rb.send().await.map_err(net_err)?;

        if resp.status() != StatusCode::UNAUTHORIZED || !with_auth || !self.has_credentials {
            return Ok(resp);
        }
        // 收到 401：检查全部 WWW-Authenticate 头（部分服务器会同时返回 Basic 与 Digest）。
        let fresh = resp
            .headers()
            .get_all(WWW_AUTHENTICATE)
            .iter()
            .filter_map(|v| v.to_str().ok())
            .find_map(parse_digest_challenge);
        let Some(fresh) = fresh else {
            if challenge.is_some() {
                *self.digest.lock().await = None;
            }
            return Ok(resp);
        };
        if let Some(prev) = challenge.as_ref() {
            // 已有缓存 Digest 挑战时，仅在服务器标记 stale=true 或下发新 nonce/realm/opaque 时轮换重试一次。
            let rotated = fresh.stale
                || fresh.nonce != prev.nonce
                || fresh.realm != prev.realm
                || fresh.opaque != prev.opaque;
            if !rotated {
                *self.digest.lock().await = None;
                return Ok(resp);
            }
            *self.digest.lock().await = None;
            self.nc.store(1, Ordering::Relaxed);
            tracing::debug!(
                target: "vfs::webdav",
                realm = %fresh.realm,
                stale = fresh.stale,
                "Digest nonce 已轮换，刷新挑战并重试一次"
            );
        } else {
            tracing::debug!(
                target: "vfs::webdav",
                realm = %fresh.realm,
                "服务器要求 Digest 认证，重试请求"
            );
        }
        let rb = self.apply_auth(build(url), Some(&fresh), method, url);
        let resp = rb.send().await.map_err(net_err)?;
        if resp.status() != StatusCode::UNAUTHORIZED {
            let mut cached = fresh;
            cached.stale = false;
            *self.digest.lock().await = Some(cached);
        } else {
            *self.digest.lock().await = None;
        }
        Ok(resp)
    }

    /// 给请求补上认证头（Digest 优先，其次 Basic）。
    fn apply_auth(
        &self,
        rb: RequestBuilder,
        challenge: Option<&DigestChallenge>,
        method: &str,
        url: &str,
    ) -> RequestBuilder {
        if let Some(ch) = challenge {
            let uri = request_uri(url);
            let nc = self.nc.fetch_add(1, Ordering::Relaxed);
            let header = digest_authorization(
                &self.user,
                &self.password,
                ch,
                method,
                &uri,
                nc,
                &self.cnonce,
            );
            return rb.header(AUTHORIZATION, header);
        }
        if self.has_credentials {
            return rb.basic_auth(&self.user, Some(&self.password));
        }
        rb
    }

    /// 记下「服务器给过 getlastmodified」这件事，供 [`VfsCapabilities`] 使用。
    fn note_mtime(&self, entries: &[DavEntry]) {
        if entries.iter().any(|e| e.mtime_ms != 0) {
            self.saw_mtime.store(true, Ordering::Relaxed);
        }
    }

    /// 发一次 PROPFIND，返回解析后的条目（含自身条目，调用方自己筛）与最终响应 URL（跟随跳转后）。
    ///
    /// `as_collection = true` 时请求 URL 带结尾 `/`（RFC 4918 集合的规范地址），
    /// 避免服务器先回 301 再跳转。
    async fn propfind(
        &self,
        path: &VfsPath,
        depth: u8,
        as_collection: bool,
    ) -> Result<(Vec<DavEntry>, String)> {
        let mut url = self.url_for(path);
        if as_collection && !url.ends_with('/') {
            url.push('/');
        }
        let method = extension_method("PROPFIND")?;
        let depth = depth.to_string();
        let resp = self
            .send("PROPFIND", &url, |target| {
                self.client
                    .request(method.clone(), target)
                    .header("Depth", depth.clone())
                    .header("Content-Type", "application/xml; charset=utf-8")
                    .body(PROPFIND_BODY)
            })
            .await?;
        if !resp.status().is_success() {
            return Err(status_err(resp.status(), "PROPFIND"));
        }
        let final_url = resp.url().to_string();
        let xml = resp.text().await.map_err(net_err)?;
        let entries = parse_propfind(&xml)?;
        self.note_mtime(&entries);
        Ok((entries, final_url))
    }
}

#[async_trait]
impl Vfs for WebDavVfs {
    fn kind(&self) -> SourceKind {
        SourceKind::WebDav
    }

    fn capabilities(&self) -> VfsCapabilities {
        VfsCapabilities {
            writable: true,
            watch: false,
            // 只有真的见过 getlastmodified 才敢说目录 mtime 可靠。
            reliable_dir_mtime: self.saw_mtime.load(Ordering::Relaxed),
            suggested_concurrency: 4,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let (entries, final_url) = self.propfind(dir, 1, true).await?;
        let mut out = Vec::with_capacity(entries.len());
        for entry in &entries {
            // Depth: 1 会把目录自己也算进来，跳过。
            let Some(path) = href_to_path(&self.base_path, &entry.href)
                .or_else(|| href_to_child_path(&final_url, dir, &entry.href))
            else {
                tracing::debug!(
                    target: "vfs::webdav",
                    href = %crate::redact_url_credentials(&entry.href),
                    "跳过无法映射到源根的 href"
                );
                continue;
            };
            if &path == dir {
                continue;
            }
            if out.len() >= MAX_ENTRIES {
                return Err(crate::too_many_entries(dir, MAX_ENTRIES));
            }
            out.push(DirEntry {
                meta: entry.meta(),
                path,
            });
        }
        Ok(out)
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        let (entries, _) = self.propfind(path, 0, path.is_root()).await?;
        // Depth: 0 只应返回一个条目；挑第一个能对上号的。
        for entry in &entries {
            if let Some(found) = href_to_path(&self.base_path, &entry.href) {
                if &found == path {
                    return Ok(entry.meta());
                }
            }
        }
        entries
            .first()
            .map(DavEntry::meta)
            .ok_or_else(|| FiraError::not_found(format!("webdav: 服务器没有返回 {path} 的属性")))
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        if range.end < range.start {
            return Err(FiraError::invalid("webdav: 读取范围 end < start"));
        }
        let want = range.end - range.start;
        if want == 0 {
            return Ok(Bytes::new());
        }
        let url = self.url_for(path);
        let method = Method::GET;
        let range_header = format!("bytes={}-{}", range.start, range.end - 1);
        let cache_key = path.as_str().to_string();

        // 1. 优先命中已解析的 302 CDN 直链缓存（跳过源站 302 往返，防止触发云盘 429）。
        if let Some(cached_url) = self.redirect_cache.get(&cache_key) {
            match self
                .send("GET", &cached_url, |target| {
                    self.client
                        .request(method.clone(), target)
                        .header("Range", range_header.clone())
                        .header("Accept-Encoding", "identity")
                })
                .await
            {
                Ok(resp)
                    if matches!(
                        resp.status(),
                        StatusCode::UNAUTHORIZED
                            | StatusCode::FORBIDDEN
                            | StatusCode::NOT_FOUND
                            | StatusCode::GONE
                    ) =>
                {
                    tracing::debug!(
                        target: "vfs::webdav",
                        status = resp.status().as_u16(),
                        "缓存 WebDAV CDN 直链已失效，驱逐并回源重新解析"
                    );
                    self.redirect_cache.invalidate(&cache_key);
                }
                Ok(resp) => {
                    return match resp.status() {
                        StatusCode::PARTIAL_CONTENT => read_body_capped(resp, want, 0).await,
                        StatusCode::OK => read_body_capped(resp, want, range.start).await,
                        StatusCode::RANGE_NOT_SATISFIABLE => Ok(Bytes::new()),
                        status => Err(status_err(status, "GET")),
                    };
                }
                Err(err) => {
                    tracing::debug!(
                        target: "vfs::webdav",
                        error = %err,
                        "缓存 WebDAV CDN 直链请求失败，驱逐并回源重试"
                    );
                    self.redirect_cache.invalidate(&cache_key);
                }
            }
        }

        // 2. 回源请求并跟随 302；若发生重定向且响应成功，将安全校验通过的最终 URL 写入 TTL 缓存。
        let resp = self
            .send("GET", &url, |target| {
                self.client
                    .request(method.clone(), target)
                    .header("Range", range_header.clone())
                    .header("Accept-Encoding", "identity")
            })
            .await?;

        let final_url = resp.url().to_string();
        match resp.status() {
            StatusCode::PARTIAL_CONTENT => {
                if final_url != url {
                    self.redirect_cache.insert(cache_key, final_url);
                }
                read_body_capped(resp, want, 0).await
            }
            // 服务器忽略 Range 直接给了整个文件：自己跳过前 start 字节。
            StatusCode::OK => {
                if final_url != url {
                    self.redirect_cache.insert(cache_key, final_url);
                }
                read_body_capped(resp, want, range.start).await
            }
            // 范围完全在文件末尾之外。
            StatusCode::RANGE_NOT_SATISFIABLE => Ok(Bytes::new()),
            status => Err(status_err(status, "GET")),
        }
    }

    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
        self.redirect_cache.invalidate(path.as_str());
        let target_dest = self.url_for(path);
        let tmp_path = VfsPath::parse(&format!("{}.fira-tmp", path.as_str()))
            .ok_or_else(|| FiraError::invalid("webdav: 临时文件路径非法"))?;
        let tmp_url = self.url_for(&tmp_path);

        let put = Method::PUT;
        let resp = self
            .send("PUT", &tmp_url, |target| {
                self.client
                    .request(put.clone(), target)
                    .header("Content-Type", "application/octet-stream")
                    .body(data.clone())
            })
            .await?;
        if !resp.status().is_success() {
            return Err(status_err(resp.status(), "PUT"));
        }

        let mv = extension_method("MOVE")?;
        let resp = self
            .send("MOVE", &tmp_url, |target| {
                self.client
                    .request(mv.clone(), target)
                    .header("Destination", target_dest.clone())
                    .header("Overwrite", "T")
            })
            .await?;
        if resp.status().is_success() {
            return Ok(());
        }
        let move_status = resp.status();
        let err = status_err(move_status, "MOVE");
        // 尽力清理临时文件，失败也不覆盖原始错误。
        let cleanup = self
            .send("DELETE", &tmp_url, |target| {
                self.client.request(Method::DELETE, target)
            })
            .await;
        match cleanup {
            Ok(r) if r.status().is_success() => {}
            other => tracing::debug!(
                target: "vfs::webdav",
                ok = other.is_ok(),
                "清理 MOVE 失败的临时文件时出错"
            ),
        }
        // 反代 / Alist / 群晖 / nginx 常见禁用或拒绝 WebDAV MOVE（403/405/501/502）：
        // 清理临时文件后回退到直接 PUT 目标路径，确保外挂字幕等小文件能持久化写入片源目录。
        if matches!(move_status.as_u16(), 403 | 405 | 501 | 502) {
            tracing::debug!(
                target: "vfs::webdav",
                status = move_status.as_u16(),
                "WebDAV MOVE 被拒绝，回退为直接 PUT 目标路径"
            );
            let direct = self
                .send("PUT", &target_dest, |target| {
                    self.client
                        .request(put.clone(), target)
                        .header("Content-Type", "application/octet-stream")
                        .body(data.clone())
                })
                .await?;
            if direct.status().is_success() {
                self.redirect_cache.invalidate(path.as_str());
                return Ok(());
            }
            return Err(status_err(direct.status(), "PUT"));
        }
        Err(err)
    }

    async fn delete_file(&self, path: &VfsPath) -> Result<()> {
        if path.is_root() {
            return Err(FiraError::invalid("webdav: 不能删除根目录"));
        }
        self.redirect_cache.invalidate(path.as_str());
        let target = self.url_for(path);
        let resp = self
            .send("DELETE", &target, |t| {
                self.client.request(Method::DELETE, t)
            })
            .await?;
        if resp.status().is_success() || resp.status() == reqwest::StatusCode::NOT_FOUND {
            Ok(())
        } else {
            Err(status_err(resp.status(), "DELETE"))
        }
    }

    async fn create_dir_all(&self, dir: &VfsPath) -> Result<()> {
        if dir.is_root() {
            return Ok(());
        }
        let mkcol = extension_method("MKCOL")?;
        let mut prefix = VfsPath::root();
        for part in dir.as_str().split('/') {
            prefix = prefix.join(part);
            let url = self.url_for(&prefix);
            let resp = self
                .send("MKCOL", &url, |t| self.client.request(mkcol.clone(), t))
                .await?;
            let status = resp.status();
            // 201 新建；405 已存在（RFC 4918 允许两种语义，都当成功）。
            if status.is_success() || status == StatusCode::METHOD_NOT_ALLOWED {
                continue;
            }
            return Err(status_err(status, "MKCOL"));
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// PROPFIND 解析
// ---------------------------------------------------------------------------

/// PROPFIND 响应里的一个 `<response>` 条目（还没换算成 [`VfsPath`]）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct DavEntry {
    /// 原始 `href` 文本（未解码）。
    href: String,
    /// 是否目录（`<resourcetype>` 里有 `<collection/>`）。
    is_dir: bool,
    /// `getcontentlength`，拿不到时为 0。
    size: u64,
    /// `getlastmodified` 换算成 Unix 毫秒，拿不到时为 0。
    mtime_ms: i64,
}

impl DavEntry {
    /// 换算成本 crate 的元数据。
    fn meta(&self) -> FileMeta {
        FileMeta {
            kind: if self.is_dir {
                EntryKind::Dir
            } else {
                EntryKind::File
            },
            size: if self.is_dir { 0 } else { self.size },
            mtime_ms: self.mtime_ms,
        }
    }
}

/// 单个 `<propstat>` 的暂存属性，等闭合时校验 `<status>` 为 2xx 再合入 `DavEntry`。
#[derive(Default)]
struct DavPropstat {
    is_dir: bool,
    size: Option<u64>,
    mtime_ms: Option<i64>,
    status_code: Option<u16>,
}

/// 解析 `<status>HTTP/1.1 200 OK</status>` 里的三位状态码。
fn parse_dav_status_code(raw: &str) -> Option<u16> {
    let mut parts = raw.split_whitespace();
    let first = parts.next()?;
    if let Some(second) = parts.next() {
        if let Ok(code) = second.parse::<u16>() {
            return Some(code);
        }
    }
    first.parse::<u16>().ok()
}

/// 解析 `multistatus` 状态机。
#[derive(Default)]
struct DavParser {
    entries: Vec<DavEntry>,
    current: Option<DavEntry>,
    /// 当前 `<response>` 内部嵌套深度（直接子元素如 `<response><href>` 深度为 1）。
    response_depth: usize,
    /// 当前 `<propstat>` 暂存块。
    propstat: Option<DavPropstat>,
    /// 当前 `<propstat>` 内部嵌套深度（直接子元素如 `<propstat><status>` 深度为 1）。
    propstat_depth: usize,
    /// 正在收集文本的元素：`(本地名, 缓冲区)`。
    capture: Option<(String, String)>,
}

impl DavParser {
    /// 遇到开始标签。
    fn on_start(&mut self, name: &str, empty: bool) {
        if name == "response" && self.current.is_none() {
            self.current = Some(DavEntry::default());
            self.response_depth = 0;
            self.propstat = None;
            self.propstat_depth = 0;
        } else if self.current.is_some() {
            self.response_depth += 1;
            if name == "propstat" && self.response_depth == 1 && self.propstat.is_none() {
                self.propstat = Some(DavPropstat::default());
                self.propstat_depth = 0;
            } else if self.propstat.is_some() {
                self.propstat_depth += 1;
                match name {
                    "collection" => {
                        if let Some(ps) = self.propstat.as_mut() {
                            ps.is_dir = true;
                        }
                    }
                    "getcontentlength" | "getlastmodified" => {
                        self.capture = Some((name.to_string(), String::new()));
                    }
                    "status" if self.propstat_depth == 1 => {
                        self.capture = Some((name.to_string(), String::new()));
                    }
                    _ => {}
                }
            } else if name == "href" && self.response_depth == 1 {
                self.capture = Some((name.to_string(), String::new()));
            }
        }
        // `<collection/>`、`<href/>` 这类自闭合标签不会再有 End 事件。
        if empty {
            self.on_end(name);
        }
    }

    /// 遇到结束标签。
    fn on_end(&mut self, name: &str) {
        if let Some((captured, text)) = self.capture.take() {
            if captured == name {
                let trimmed = text.trim();
                match name {
                    "href" => {
                        if self.response_depth == 1 {
                            if let Some(cur) = self.current.as_mut() {
                                if !trimmed.is_empty() && cur.href.is_empty() {
                                    cur.href = trimmed.to_string();
                                }
                            }
                        }
                    }
                    "getcontentlength" => {
                        if let Some(ps) = self.propstat.as_mut() {
                            if let Ok(size) = trimmed.parse::<u64>() {
                                ps.size = Some(size);
                            }
                        }
                    }
                    "getlastmodified" => {
                        if let Some(ps) = self.propstat.as_mut() {
                            let ms = parse_http_date_ms(trimmed);
                            if ms > 0 {
                                ps.mtime_ms = Some(ms);
                            }
                        }
                    }
                    "status" => {
                        if let Some(ps) = self.propstat.as_mut() {
                            ps.status_code = parse_dav_status_code(trimmed);
                        }
                    }
                    _ => {}
                }
            } else {
                // 不是我们关心的元素，放回去继续收集。
                self.capture = Some((captured, text));
            }
        }
        if self.current.is_some() {
            if self.response_depth == 0 {
                if name == "response" {
                    if let Some(cur) = self.current.take() {
                        // 多留两条（目录自己 + 1），让 list_dir 能发现超限而不是悄悄截断。
                        if !cur.href.is_empty() && self.entries.len() < MAX_ENTRIES + 2 {
                            self.entries.push(cur);
                        }
                    }
                    self.propstat = None;
                    self.propstat_depth = 0;
                }
            } else {
                if self.propstat.is_some() {
                    if self.propstat_depth == 0 && name == "propstat" {
                        if let Some(ps) = self.propstat.take() {
                            // RFC 4918: 仅 2xx propstat 生效（若服务端省略 `<status>` 则按兼容放行）。
                            let ok = ps.status_code.is_none_or(|c| (200..300).contains(&c));
                            if ok {
                                if let Some(cur) = self.current.as_mut() {
                                    if ps.is_dir {
                                        cur.is_dir = true;
                                    }
                                    if let Some(size) = ps.size {
                                        cur.size = size;
                                    }
                                    if let Some(mtime_ms) = ps.mtime_ms {
                                        cur.mtime_ms = mtime_ms;
                                    }
                                }
                            }
                        }
                    } else {
                        self.propstat_depth = self.propstat_depth.saturating_sub(1);
                    }
                }
                self.response_depth = self.response_depth.saturating_sub(1);
            }
        }
    }

    /// 遇到文本 / CDATA / 实体引用。
    fn on_text(&mut self, text: &str) {
        if let Some((_, buf)) = self.capture.as_mut() {
            buf.push_str(text);
        }
    }
}

/// 解析 PROPFIND / multistatus 响应。**只看本地名**，前缀（`d:` / `D:` / `lp1:` / 无）一律忽略。
fn parse_propfind(xml: &str) -> Result<Vec<DavEntry>> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().allow_dangling_amp = true;
    let mut parser = DavParser::default();
    loop {
        let event = reader.read_event().map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("webdav: PROPFIND 响应不是合法 XML: {e}"),
            )
        })?;
        match &event {
            Event::Start(start) => {
                let name = local_name(start);
                parser.on_start(&name, false);
            }
            Event::Empty(start) => {
                let name = local_name(start);
                parser.on_start(&name, true);
            }
            Event::End(end) => {
                let name = end.name().local_name().into_inner().to_ascii_lowercase();
                parser.on_end(&name);
            }
            Event::Text(text) => parser.on_text(&text.xml10_content()),
            Event::CData(data) => parser.on_text(data),
            Event::GeneralRef(reference) => {
                // `BytesRef` 解引用即实体名（如 `amp`、`#x4E2D`）。
                let name: &str = reference;
                if let Some(ch) = resolve_entity(name) {
                    let mut buf = [0u8; 4];
                    parser.on_text(ch.encode_utf8(&mut buf));
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    if parser.current.is_some() {
        // 服务器故意截断响应时，最后一条也能收下。
        if let Some(cur) = parser.current.take() {
            if !cur.href.is_empty() {
                parser.entries.push(cur);
            }
        }
    }
    Ok(parser.entries)
}

/// 取开始标签的本地名（小写）。XML 名字大小写敏感，但各家服务器的实际写法不统一，统一小写更稳。
fn local_name(start: &BytesStart<'_>) -> String {
    start.name().local_name().into_inner().to_ascii_lowercase()
}

/// 解析 XML 预定义实体和数字字符引用。拿不准就返回 `None`（宁缺勿错）。
fn resolve_entity(name: &str) -> Option<char> {
    match name {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        _ => {
            let rest = name.strip_prefix('#')?;
            let code = match rest.strip_prefix(['x', 'X']) {
                Some(hex) => u32::from_str_radix(hex, 16).ok()?,
                None => rest.parse::<u32>().ok()?,
            };
            char::from_u32(code)
        }
    }
}

/// `getlastmodified` 的 HTTP 日期（RFC 1123）换算成 Unix 毫秒。
fn parse_http_date_ms(text: &str) -> i64 {
    if text.is_empty() {
        return 0;
    }
    let Ok(time) = httpdate::parse_http_date(text) else {
        return 0;
    };
    match time.duration_since(std::time::UNIX_EPOCH) {
        Ok(d) => i64::try_from(d.as_millis()).unwrap_or(i64::MAX),
        // 1970 之前的时间不重要，按 0 处理。
        Err(_) => 0,
    }
}

// ---------------------------------------------------------------------------
// URL / 路径互转（纯函数，便于单测）
// ---------------------------------------------------------------------------

/// [`WebDavVfs::new`] 解析出来的东西。
#[derive(Debug, Clone, PartialEq, Eq)]
struct ParsedBase {
    /// 不含 userinfo、不含结尾 `/` 的 URL。
    base_url: String,
    /// percent 解码后、不含结尾 `/` 的绝对路径。
    base_path: String,
    /// URL userinfo 里的用户名（percent 解码后）。
    user: String,
    /// URL userinfo 里的密码（percent 解码后）。
    password: Option<String>,
    /// URL 是否带了 userinfo（带空的也算）。
    has_credentials: bool,
}

/// 解析源地址，顺便把凭据从 URL 里剥干净（凭据不能留在 URL 里被日志打出来）。
fn parse_base_url(base_url: &str) -> Result<ParsedBase> {
    if !(base_url.starts_with("http://") || base_url.starts_with("https://")) {
        return Err(FiraError::invalid(
            "WebDAV address must start with http(s)://",
        ));
    }
    let mut url = url::Url::parse(base_url)
        .map_err(|e| FiraError::invalid(format!("WebDAV 地址不合法: {e}")))?;
    let user = percent_decode_str(url.username())
        .decode_utf8_lossy()
        .to_string();
    let password = url
        .password()
        .map(|p| percent_decode_str(p).decode_utf8_lossy().to_string());
    let has_credentials = !user.is_empty() || password.is_some();
    let base_path = percent_decode_str(url.path())
        .decode_utf8_lossy()
        .trim_end_matches('/')
        .to_string();

    // 剥掉 userinfo。
    let _ = url.set_username("");
    let _ = url.set_password(None);
    let clean = url.as_str().trim_end_matches('/').to_string();

    Ok(ParsedBase {
        base_url: clean,
        base_path,
        user,
        password,
        has_credentials,
    })
}

/// [`VfsPath`] → 绝对 URL。
fn url_for_base(base_url: &str, path: &VfsPath) -> String {
    if path.is_root() {
        format!("{base_url}/")
    } else {
        let encoded: Vec<String> = path
            .as_str()
            .split('/')
            .map(|seg| utf8_percent_encode(seg, PATH_SEGMENT).to_string())
            .collect();
        format!("{base_url}/{}", encoded.join("/"))
    }
}

/// 对 WebDAV href 的路径部分转义未编码的 `#` 与 `?`，避免 `url::Url` 将文件名中的 `#`/`?` 误截为 fragment/query。
fn escape_href_path_delimiters(href: &str) -> String {
    let split_pos = if let Some(rest) = href
        .strip_prefix("http://")
        .or_else(|| href.strip_prefix("https://"))
    {
        let prefix_len = href.len() - rest.len();
        match rest.find('/') {
            Some(idx) => prefix_len + idx,
            None => return href.to_string(),
        }
    } else if let Some(rest) = href.strip_prefix("//") {
        match rest.find('/') {
            Some(idx) => 2 + idx,
            None => return href.to_string(),
        }
    } else {
        0
    };
    let (head, tail) = href.split_at(split_pos);
    if !tail.contains('#') && !tail.contains('?') {
        return href.to_string();
    }
    let mut out = String::with_capacity(href.len() + 8);
    out.push_str(head);
    for ch in tail.chars() {
        match ch {
            '#' => out.push_str("%23"),
            '?' => out.push_str("%3F"),
            _ => out.push(ch),
        }
    }
    out
}

/// 服务器返回的 `href` → [`VfsPath`]。
///
/// 服务器可能返回绝对 URL（`https://host/dav/a.mp3`）、协议相对 URL（`//host/dav/a.mp3`）、
/// 也可能只给绝对路径（`/dav/a.mp3`），三种都要能处理；路径还要 percent 解码。
fn href_to_path(base_path: &str, href: &str) -> Option<VfsPath> {
    let href = href.trim();
    if href.is_empty() {
        return None;
    }
    let safe_href = escape_href_path_delimiters(href);
    let raw_path = if safe_href.starts_with("http://") || safe_href.starts_with("https://") {
        url::Url::parse(&safe_href).ok()?.path().to_string()
    } else if let Some(rest) = safe_href.strip_prefix("//") {
        url::Url::parse(&format!("http:{rest}"))
            .ok()?
            .path()
            .to_string()
    } else {
        safe_href
    };
    let decoded = percent_decode_str(&raw_path).decode_utf8().ok()?;
    let decoded = decoded.trim_end_matches('/');
    let rest = decoded.strip_prefix(base_path)?;
    if !rest.is_empty() && !rest.starts_with('/') {
        // 只是前缀相同（`/dav` vs `/davos`），不是同一个源。
        return None;
    }
    VfsPath::parse(rest)
}

/// 当服务器把源根重定向到其他路径前缀（如 `/video` → `/webdav/video/`）或返回相对 href 时，
/// 以本次 PROPFIND 的最终响应 URL 为基准，把 href 映射为 `dir` 下的子路径。
fn href_to_child_path(final_url: &str, dir: &VfsPath, href: &str) -> Option<VfsPath> {
    let mut base = url::Url::parse(final_url).ok()?;
    if !base.path().ends_with('/') {
        let p = format!("{}/", base.path());
        base.set_path(&p);
    }
    let safe_href = escape_href_path_delimiters(href.trim());
    let resolved = base.join(&safe_href).ok()?;
    let base_dec = percent_decode_str(base.path()).decode_utf8().ok()?;
    let href_dec = percent_decode_str(resolved.path()).decode_utf8().ok()?;
    let base_trim = base_dec.trim_end_matches('/');
    let href_trim = href_dec.trim_end_matches('/');
    let rest = href_trim.strip_prefix(base_trim)?;
    if rest.is_empty() {
        return Some(dir.clone());
    }
    if !rest.starts_with('/') {
        return None;
    }
    let rel = VfsPath::parse(rest)?;
    if dir.is_root() {
        Some(rel)
    } else {
        VfsPath::parse(&format!("{}/{}", dir.as_str(), rel.as_str()))
    }
}

/// Digest 认证要用请求行里的 `uri`（path + query）。
fn request_uri(url: &str) -> String {
    match url::Url::parse(url) {
        Ok(parsed) => {
            let mut uri = parsed.path().to_string();
            if let Some(query) = parsed.query() {
                uri.push('?');
                uri.push_str(query);
            }
            uri
        }
        Err(_) => url.to_string(),
    }
}

/// 每个实例固定一个 cnonce。
fn cnonce() -> String {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{:x}", md5::compute(nanos.to_le_bytes()))
}

/// 判断 Digest 挑战指定的算法是否受本客户端支持（RFC 2617 + RFC 7616）。
fn is_supported_digest_algorithm(algorithm: Option<&str>) -> bool {
    match algorithm.map(|a| a.trim().to_ascii_uppercase()).as_deref() {
        None
        | Some("MD5")
        | Some("MD5-SESS")
        | Some("SHA-256")
        | Some("SHA-256-SESS")
        | Some("SHA-512-256")
        | Some("SHA-512-256-SESS") => true,
        Some(_) => false,
    }
}

/// 构造 `Authorization: Digest ...`（支持 RFC 2617 MD5/MD5-sess 与 RFC 7616 SHA-256/SHA-512-256）。
fn digest_authorization(
    user: &str,
    password: &str,
    challenge: &DigestChallenge,
    method: &str,
    uri: &str,
    nc: u32,
    cnonce: &str,
) -> String {
    let algorithm = challenge
        .algorithm
        .clone()
        .unwrap_or_else(|| "MD5".to_string());
    let alg_upper = algorithm.trim().to_ascii_uppercase();
    let hash_hex = |input: &str| -> String {
        match alg_upper.as_str() {
            "SHA-256" | "SHA-256-SESS" => hex::encode(Sha256::digest(input.as_bytes())),
            "SHA-512-256" | "SHA-512-256-SESS" => hex::encode(Sha512_256::digest(input.as_bytes())),
            _ => format!("{:x}", md5::compute(input.as_bytes())),
        }
    };
    let mut ha1 = hash_hex(&format!("{user}:{}:{password}", challenge.realm));
    if alg_upper.ends_with("-SESS") {
        ha1 = hash_hex(&format!("{ha1}:{}:{cnonce}", challenge.nonce));
    }
    let ha2 = hash_hex(&format!("{method}:{uri}"));
    let qop = challenge
        .qop
        .as_deref()
        .and_then(|set| set.split(',').map(str::trim).find(|q| *q == "auth"));
    let nc_hex = format!("{nc:08x}");
    let response = match qop {
        Some(_) => hash_hex(&format!(
            "{ha1}:{}:{nc_hex}:{cnonce}:auth:{ha2}",
            challenge.nonce
        )),
        None => hash_hex(&format!("{ha1}:{}:{ha2}", challenge.nonce)),
    };
    let mut header = format!(
        "Digest username=\"{user}\", realm=\"{}\", nonce=\"{}\", uri=\"{uri}\", \
         algorithm={algorithm}, response=\"{response}\"",
        challenge.realm, challenge.nonce
    );
    if qop.is_some() {
        header.push_str(&format!(", qop=auth, nc={nc_hex}, cnonce=\"{cnonce}\""));
    }
    if let Some(opaque) = &challenge.opaque {
        header.push_str(&format!(", opaque=\"{opaque}\""));
    }
    header
}

/// 解析 `WWW-Authenticate: Digest realm="..", nonce="..", qop="auth", ...`。
fn parse_digest_challenge(raw: &str) -> Option<DigestChallenge> {
    let rest = raw.trim();
    // 用字节切片比较，避免在多字节字符边界上切 `&str`（会 panic）。
    let rest = if rest.as_bytes().get(..6)?.eq_ignore_ascii_case(b"digest") {
        rest.get(6..)?
    } else {
        return None;
    };
    let mut challenge = DigestChallenge::default();
    for (key, value) in split_auth_params(rest) {
        match key.to_ascii_lowercase().as_str() {
            "realm" => challenge.realm = value,
            "nonce" => challenge.nonce = value,
            "qop" => challenge.qop = Some(value),
            "opaque" => challenge.opaque = Some(value),
            "algorithm" => challenge.algorithm = Some(value),
            "stale" => challenge.stale = value.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }
    if challenge.nonce.is_empty() || !is_supported_digest_algorithm(challenge.algorithm.as_deref())
    {
        return None;
    }
    Some(challenge)
}

/// 把 `k=v, k="v", ...` 拆成键值对（值去掉引号和转义）。
fn split_auth_params(input: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let mut chars = input.chars().peekable();
    loop {
        // 跳过逗号和空白。
        while matches!(chars.peek(), Some(c) if *c == ',' || c.is_whitespace()) {
            chars.next();
        }
        if chars.peek().is_none() {
            break;
        }
        let mut key = String::new();
        while let Some(c) = chars.peek() {
            if *c == '=' || *c == ',' {
                break;
            }
            key.push(*c);
            chars.next();
        }
        if chars.peek() == Some(&'=') {
            chars.next();
        }
        while matches!(chars.peek(), Some(c) if c.is_whitespace()) {
            chars.next();
        }
        let mut value = String::new();
        if chars.peek() == Some(&'"') {
            chars.next();
            while let Some(c) = chars.next() {
                match c {
                    '"' => break,
                    '\\' => {
                        if let Some(next) = chars.next() {
                            value.push(next);
                        }
                    }
                    _ => value.push(c),
                }
            }
        } else {
            while let Some(c) = chars.peek() {
                if *c == ',' {
                    break;
                }
                value.push(*c);
                chars.next();
            }
        }
        let key = key.trim().to_string();
        if key.is_empty() {
            break;
        }
        out.push((key, value.trim().to_string()));
    }
    out
}

// ---------------------------------------------------------------------------
// 杂项
// ---------------------------------------------------------------------------

/// 校验 WebDAV 302 跳转目标 URL 的 SSRF 安全性。
///
/// 规则：
/// 1. 仅允许 `http` / `https` 协议；
/// 2. 同源跳转（相同 scheme + host + port）放行；
/// 3. 跨源跳转禁止指向未指定地址 (`0.0.0.0` / `::`)、链路本地 / 云元数据地址 (`169.254.0.0/16` / `fe80::/10`)；
/// 4. 若源站为公网主机，禁止跨源跳转到回环 (`127.0.0.0/8` / `::1` / `localhost`) 或私网 (RFC 1918 / ULA / CGNAT)；
/// 5. 若源站为私网主机（如局域网 NAS / OpenList），仍禁止跨源跳转到本机回环地址。
fn validate_redirect_target(base_url: &str, target: &url::Url) -> Result<()> {
    if !matches!(target.scheme(), "http" | "https") {
        return Err(FiraError::new(
            ErrorCode::InvalidArgument,
            format!("webdav: 拒绝跳转到非 HTTP 协议 ({})", target.scheme()),
        ));
    }
    let Ok(base) = url::Url::parse(base_url) else {
        return Ok(());
    };
    let same_origin = base.scheme() == target.scheme()
        && base.host_str() == target.host_str()
        && base.port_or_known_default() == target.port_or_known_default();
    if same_origin {
        return Ok(());
    }

    let base_class = classify_host_scope(&base);
    let target_class = classify_host_scope(target);
    match target_class {
        HostScope::Blocked => Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "webdav: 拒绝跨源跳转到链路本地或未指定地址（SSRF 防护）",
        )),
        HostScope::Loopback if base_class != HostScope::Loopback => Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "webdav: 拒绝跨源跳转到本机回环地址（SSRF 防护）",
        )),
        HostScope::Private if base_class == HostScope::Public => Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "webdav: 拒绝从公网 WebDAV 跨源跳转到内网私网地址（SSRF 防护）",
        )),
        _ => Ok(()),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum HostScope {
    Loopback,
    Private,
    Blocked,
    Public,
}

fn classify_host_scope(url: &url::Url) -> HostScope {
    let Some(host) = url.host() else {
        return HostScope::Blocked;
    };
    match host {
        url::Host::Ipv4(v4) => classify_ip(IpAddr::V4(v4)),
        url::Host::Ipv6(v6) => classify_ip(IpAddr::V6(v6)),
        url::Host::Domain(domain) => {
            let lower = domain.trim_end_matches('.').to_ascii_lowercase();
            if lower == "localhost" || lower.ends_with(".localhost") {
                return HostScope::Loopback;
            }
            if lower == "metadata.google.internal" {
                return HostScope::Blocked;
            }
            if lower.ends_with(".local") || lower.ends_with(".lan") || lower.ends_with(".internal")
            {
                return HostScope::Private;
            }
            HostScope::Public
        }
    }
}

fn classify_ip(ip: IpAddr) -> HostScope {
    match ip {
        IpAddr::V4(v4) => {
            let octets = v4.octets();
            if v4.is_unspecified() || v4.is_link_local() || v4.is_broadcast() || v4.is_multicast() {
                HostScope::Blocked
            } else if v4.is_loopback() {
                HostScope::Loopback
            } else if v4.is_private() || (octets[0] == 100 && (64..=127).contains(&octets[1])) {
                HostScope::Private
            } else {
                HostScope::Public
            }
        }
        IpAddr::V6(v6) => {
            if let Some(mapped) = v6.to_ipv4_mapped() {
                return classify_ip(IpAddr::V4(mapped));
            }
            let seg0 = v6.segments()[0];
            if v6.is_unspecified() || v6.is_multicast() || (seg0 & 0xffc0) == 0xfe80 {
                HostScope::Blocked
            } else if v6.is_loopback() {
                HostScope::Loopback
            } else if (seg0 & 0xfe00) == 0xfc00 {
                HostScope::Private
            } else {
                HostScope::Public
            }
        }
    }
}

/// 构造扩展 HTTP 方法（PROPFIND / MKCOL / MOVE 都不在 `http::Method` 的常量里）。
fn extension_method(name: &str) -> Result<Method> {
    Method::from_bytes(name.as_bytes())
        .map_err(|_| FiraError::internal(format!("webdav: 无法构造 HTTP 方法 {name}")))
}

/// 把 HTTP 状态码翻译成错误。**不要**把 URL 拼进消息（里面虽然已经没有凭据，但没必要外泄）。
fn status_err(status: StatusCode, what: &str) -> FiraError {
    let code = match status.as_u16() {
        401 => ErrorCode::Auth,
        403 => ErrorCode::PermissionDenied,
        404 => ErrorCode::NotFound,
        409 | 422 | 423 => ErrorCode::InvalidArgument,
        429 => ErrorCode::RateLimited,
        500..=599 => ErrorCode::Network,
        400..=499 => ErrorCode::InvalidArgument,
        _ => ErrorCode::Io,
    };
    FiraError::new(
        code,
        format!("webdav: {what} 失败，HTTP {}", status.as_u16()),
    )
}

/// reqwest 错误 → [`FiraError`]。URL 里不含凭据（构造时已剥掉），可以安全带出来。
fn net_err(err: reqwest::Error) -> FiraError {
    let code = if err.is_timeout() || err.is_connect() {
        ErrorCode::Network
    } else if err.is_decode() {
        ErrorCode::Decode
    } else {
        ErrorCode::Io
    };
    let sanitized = crate::redact_url_credentials(&err.to_string());
    FiraError::new(code, format!("webdav: {sanitized}"))
}

/// 边收边裁：跳过前 `skip` 字节，最多收 `want` 字节。
///
/// 服务器忽略 `Range`（返回 200 + 整个文件）时不必把整首歌读进内存。
async fn read_body_capped(resp: Response, want: u64, skip: u64) -> Result<Bytes> {
    let mut stream = resp.bytes_stream();
    let mut to_skip = skip;
    let mut out: Vec<u8> = Vec::new();
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(net_err)?;
        let mut chunk = chunk.as_ref();
        if to_skip > 0 {
            let len = chunk.len() as u64;
            if to_skip >= len {
                to_skip -= len;
                continue;
            }
            chunk = &chunk[to_skip as usize..];
            to_skip = 0;
        }
        let remaining = want - out.len() as u64;
        let take = (chunk.len() as u64).min(remaining) as usize;
        out.extend_from_slice(&chunk[..take]);
        if out.len() as u64 >= want {
            break;
        }
    }
    Ok(Bytes::from(out))
}

#[cfg(test)]
mod tests {
    // 测试里允许 unwrap/expect/panic：失败信息比返回 Result 更直观。
    #![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

    use super::*;

    /// 四种命名空间前缀混排 + 中文文件名 + percent 编码 + 绝对 URL / 绝对路径两种 href。
    const SAMPLE: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:" xmlns:lp1="DAV:">
  <d:response>
    <d:href>/dav/Music/</d:href>
    <d:propstat>
      <d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <D:response xmlns:D="DAV:">
    <D:href>/dav/Music/%E5%91%A8%E6%9D%B0%E4%BC%A6/%E6%99%B4%E5%A4%A9.flac</D:href>
    <D:propstat>
      <D:prop>
        <D:resourcetype/>
        <D:getcontentlength>12345678</D:getcontentlength>
        <D:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</D:getlastmodified>
      </D:prop>
      <D:status>HTTP/1.1 200 OK</D:status>
    </D:propstat>
  </D:response>
  <response xmlns="DAV:">
    <href>https://example.com/dav/readme.txt</href>
    <propstat><prop><resourcetype/><getcontentlength>42</getcontentlength></prop></propstat>
  </response>
  <lp1:response xmlns:lp1="DAV:">
    <lp1:href>https://example.com/dav/Album%20A/track%201.mp3</lp1:href>
    <lp1:propstat>
      <lp1:prop>
        <lp1:resourcetype/>
        <lp1:getcontentlength>7</lp1:getcontentlength>
        <lp1:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</lp1:getlastmodified>
      </lp1:prop>
    </lp1:propstat>
  </lp1:response>
</d:multistatus>"#;

    #[test]
    fn parses_propfind_with_any_namespace_prefix() {
        let entries = parse_propfind(SAMPLE).expect("解析失败");
        assert_eq!(entries.len(), 4, "四个 response 都要解析出来: {entries:?}");
        assert_eq!(entries[0].href, "/dav/Music/");
        assert!(entries[0].is_dir);
        assert_eq!(entries[1].size, 12_345_678);
        assert!(!entries[1].is_dir);
        // 2015-10-21T07:28:00Z
        assert_eq!(entries[1].mtime_ms, 1_445_412_480_000);
        assert_eq!(entries[2].size, 42);
        assert_eq!(entries[3].size, 7);
        assert_eq!(entries[3].mtime_ms, 1_445_412_480_000);
    }

    #[test]
    fn href_absolute_url_and_path_both_work() {
        let base = "/dav";
        let cases = [
            ("/dav/Music/a.flac", "Music/a.flac"),
            ("https://example.com/dav/Music/a.flac", "Music/a.flac"),
            ("//example.com/dav/Music/a.flac", "Music/a.flac"),
            (
                "/dav/Music/%E5%91%A8%E6%9D%B0%E4%BC%A6/%E6%99%B4%E5%A4%A9.flac",
                "Music/周杰伦/晴天.flac",
            ),
            (
                "https://example.com/dav/Album%20A/track%201.mp3",
                "Album A/track 1.mp3",
            ),
            ("/dav/Music/", "Music"),
            ("/dav/", ""),
            ("/dav", ""),
        ];
        for (href, expected) in cases {
            let path = href_to_path(base, href).unwrap_or_else(|| panic!("{href} 解析失败"));
            assert_eq!(path.as_str(), expected, "href={href}");
        }
    }

    #[test]
    fn href_outside_base_is_rejected() {
        assert!(href_to_path("/dav", "/davos/x.mp3").is_none());
        assert!(href_to_path("/dav", "/other/x.mp3").is_none());
        assert!(href_to_path("/dav", "").is_none());
    }

    #[test]
    fn href_child_mapping_handles_redirected_prefix_and_relative_hrefs() {
        let dir = VfsPath::parse("Movies").expect("dir");
        // 源根 /video 被重定向到 /webdav/video/，href 使用新前缀
        let final_url = "http://nas.example.invalid:5005/webdav/video/Movies/";
        let child = href_to_child_path(
            final_url,
            &dir,
            "/webdav/video/Movies/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/",
        )
        .expect("child");
        assert_eq!(child.as_str(), "Movies/盗梦空间 (2010)");
        // 相对 href
        let rel = href_to_child_path(final_url, &dir, "Inception.2010.MKV").expect("rel");
        assert_eq!(rel.as_str(), "Movies/Inception.2010.MKV");
        // 自身条目
        let me = href_to_child_path(final_url, &dir, "/webdav/video/Movies").expect("self");
        assert_eq!(me, dir);
        // 不在本目录下
        assert!(href_to_child_path(final_url, &dir, "/other/x.mkv").is_none());
    }

    #[test]
    fn root_base_path_keeps_everything() {
        let path = href_to_path("", "/Music/周杰伦/晴天.flac").expect("应能解析");
        assert_eq!(path.as_str(), "Music/周杰伦/晴天.flac");
    }

    #[test]
    fn url_encodes_chinese_and_spaces() {
        let path = VfsPath::parse("Music/周杰伦/晴天 1.flac").expect("路径非法");
        let url = url_for_base("https://example.com/dav", &path);
        assert_eq!(
            url,
            "https://example.com/dav/Music/%E5%91%A8%E6%9D%B0%E4%BC%A6/%E6%99%B4%E5%A4%A9%201.flac"
        );
        // 能反解回 VfsPath。
        let back = href_to_path("/dav", &url).expect("应能反解");
        assert_eq!(back, path);
    }

    #[test]
    fn root_path_url_has_trailing_slash() {
        assert_eq!(
            url_for_base("https://example.com/dav", &VfsPath::root()),
            "https://example.com/dav/"
        );
    }

    #[test]
    fn base_url_strips_credentials() {
        let parsed = parse_base_url("https://bob:s3cret@example.com/dav/Music/").expect("应能解析");
        assert_eq!(parsed.base_url, "https://example.com/dav/Music");
        assert_eq!(parsed.base_path, "/dav/Music");
        assert_eq!(parsed.user, "bob");
        assert_eq!(parsed.password.as_deref(), Some("s3cret"));
        assert!(parsed.has_credentials);
        // 凭据绝不能留在 base_url 里被日志打出去。
        assert!(!parsed.base_url.contains("s3cret"));
        assert!(!parsed.base_url.contains("bob"));
    }

    #[test]
    fn base_url_decodes_userinfo() {
        let parsed = parse_base_url("http://a%40b:p%20w@host:8080/dav").expect("应能解析");
        assert_eq!(parsed.user, "a@b");
        assert_eq!(parsed.password.as_deref(), Some("p w"));
        assert_eq!(parsed.base_url, "http://host:8080/dav");
        assert_eq!(parsed.base_path, "/dav");
    }

    #[test]
    fn bad_base_url_is_invalid() {
        assert!(parse_base_url("ftp://example.com/dav").is_err());
        assert!(parse_base_url("not a url").is_err());
    }

    #[test]
    fn digest_challenge_is_parsed() {
        let challenge = parse_digest_challenge(
            r#"Digest realm="NAS", qop="auth,auth-int", nonce="abc123", opaque="xyz", algorithm=MD5"#,
        )
        .expect("应能解析");
        assert_eq!(challenge.realm, "NAS");
        assert_eq!(challenge.nonce, "abc123");
        assert_eq!(challenge.qop.as_deref(), Some("auth,auth-int"));
        assert_eq!(challenge.opaque.as_deref(), Some("xyz"));
        assert_eq!(challenge.algorithm.as_deref(), Some("MD5"));
        assert!(parse_digest_challenge(r#"Basic realm="NAS""#).is_none());
        assert!(parse_digest_challenge("Digest realm=\"x\"").is_none());
    }

    #[test]
    fn digest_authorization_matches_rfc2617_example() {
        // RFC 7616 / RFC 2617 的经典例子。
        let challenge = DigestChallenge {
            realm: "testrealm@host.com".to_string(),
            nonce: "dcd98b7102dd2f0e8b11d0f600bfb0c093".to_string(),
            qop: Some("auth".to_string()),
            opaque: Some("5ccc069c403ebaf9f0171e9517f40e41".to_string()),
            algorithm: Some("MD5".to_string()),
            stale: false,
        };
        let header = digest_authorization(
            "Mufasa",
            "Circle Of Life",
            &challenge,
            "GET",
            "/dir/index.html",
            1,
            "0a4f113b",
        );
        assert!(
            header.contains(r#"response="6629fae49393a05397450978507c4ef1""#),
            "实际: {header}"
        );
        assert!(header.contains("qop=auth"));
        assert!(header.contains("nc=00000001"));
    }

    #[test]
    fn request_uri_keeps_query() {
        assert_eq!(
            request_uri("https://example.com/dav/a.mp3?x=1"),
            "/dav/a.mp3?x=1"
        );
        assert_eq!(request_uri("https://example.com/dav/a.mp3"), "/dav/a.mp3");
    }

    #[test]
    fn entity_refs_resolve() {
        assert_eq!(resolve_entity("amp"), Some('&'));
        assert_eq!(resolve_entity("#65"), Some('A'));
        assert_eq!(resolve_entity("#x4E2D"), Some('中'));
        assert_eq!(resolve_entity("nope"), None);
    }

    #[test]
    fn href_preserves_unencoded_hash_question_spaces_and_cjk() {
        let dir = VfsPath::parse("番剧").expect("valid dir");
        let child = href_to_child_path(
            "https://nas.local/dav/%E7%95%AA%E5%89%A7/",
            &dir,
            "[ANi] 电影 #1 - Part?2 [1080p].mkv",
        )
        .expect("相对 href 中的 # 与 ? 不应被截断");
        assert_eq!(child.as_str(), "番剧/[ANi] 电影 #1 - Part?2 [1080p].mkv");

        let abs = href_to_path("/dav", "https://nas.local/dav/Media #1/Test?A%20B.mkv")
            .expect("绝对 href 中的 # 与 ? 不应被截断");
        assert_eq!(abs.as_str(), "Media #1/Test?A B.mkv");
    }

    #[test]
    fn status_codes_map_to_error_codes() {
        assert_eq!(
            status_err(StatusCode::NOT_FOUND, "GET").code,
            ErrorCode::NotFound
        );
        assert_eq!(
            status_err(StatusCode::UNAUTHORIZED, "GET").code,
            ErrorCode::Auth
        );
        assert_eq!(
            status_err(StatusCode::FORBIDDEN, "GET").code,
            ErrorCode::PermissionDenied
        );
        assert_eq!(
            status_err(StatusCode::TOO_MANY_REQUESTS, "GET").code,
            ErrorCode::RateLimited
        );
        assert_eq!(
            status_err(StatusCode::BAD_GATEWAY, "GET").code,
            ErrorCode::Network
        );
    }

    #[test]
    fn digest_challenge_parses_stale_flag() {
        let stale =
            parse_digest_challenge(r#"Digest realm="NAS", nonce="n2", qop="auth", stale=true"#)
                .expect("stale digest");
        assert!(stale.stale);
        assert_eq!(stale.nonce, "n2");

        let quoted =
            parse_digest_challenge(r#"Digest realm="NAS", nonce="n3", qop="auth", stale="TRUE""#)
                .expect("quoted stale digest");
        assert!(quoted.stale);

        let not_stale =
            parse_digest_challenge(r#"Digest realm="NAS", nonce="n4", qop="auth", stale=false"#)
                .expect("non-stale digest");
        assert!(!not_stale.stale);
    }

    #[test]
    fn webdav_config_allow_insecure_tls_defaults_false_and_wires_opt_in() {
        let cfg: WebDavConfig =
            serde_json::from_str(r#"{"base_url":"https://nas.local:5006/dav"}"#)
                .expect("legacy json without allow_insecure_tls");
        assert!(!cfg.allow_insecure_tls);
        let default_vfs = WebDavVfs::from_config(&cfg).expect("default vfs");
        assert!(!default_vfs.allow_insecure_tls());

        let opt_in: WebDavConfig = serde_json::from_str(
            r#"{"base_url":"https://nas.local:5006/dav","allow_insecure_tls":true}"#,
        )
        .expect("opt-in json");
        assert!(opt_in.allow_insecure_tls);
        let insecure_vfs = WebDavVfs::from_config(&opt_in).expect("insecure vfs");
        assert!(insecure_vfs.allow_insecure_tls());
    }

    #[tokio::test]
    async fn digest_nonce_rotation_refreshes_cached_challenge_and_retries_once() {
        use std::sync::Arc;
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        let hits = Arc::new(AtomicU32::new(0));
        let hits_srv = Arc::clone(&hits);

        let server = tokio::spawn(async move {
            // Expect 4 requests across 2 read_range calls:
            // 1) Basic -> 401 Digest nonce="nonce-1"
            // 2) Digest nonce="nonce-1" -> 206 "hello"
            // 3) Digest nonce="nonce-1" (cached, now expired on NAS) -> 401 Digest nonce="nonce-2", stale=true
            // 4) Digest nonce="nonce-2" -> 206 "world"
            for expected_step in 1..=4 {
                let (mut sock, _) = listener.accept().await.expect("accept");
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.expect("read");
                let req = String::from_utf8_lossy(&buf[..n]).into_owned();
                let step = hits_srv.fetch_add(1, Ordering::SeqCst) + 1;
                assert_eq!(step, expected_step);

                let resp = match step {
                    1 => concat!(
                        "HTTP/1.1 401 Unauthorized\r\n",
                        "WWW-Authenticate: Digest realm=\"NAS\", nonce=\"nonce-1\", qop=\"auth\"\r\n",
                        "Content-Length: 0\r\n",
                        "Connection: close\r\n\r\n"
                    )
                    .to_string(),
                    2 => {
                        assert!(
                            req.contains("nonce=\"nonce-1\""),
                            "step 2 expected nonce-1, got:\n{req}"
                        );
                        concat!(
                            "HTTP/1.1 206 Partial Content\r\n",
                            "Content-Length: 5\r\n",
                            "Connection: close\r\n\r\n",
                            "hello"
                        )
                        .to_string()
                    }
                    3 => {
                        assert!(
                            req.contains("nonce=\"nonce-1\""),
                            "step 3 expected cached nonce-1, got:\n{req}"
                        );
                        concat!(
                            "HTTP/1.1 401 Unauthorized\r\n",
                            "WWW-Authenticate: Digest realm=\"NAS\", nonce=\"nonce-2\", qop=\"auth\", stale=true\r\n",
                            "Content-Length: 0\r\n",
                            "Connection: close\r\n\r\n"
                        )
                        .to_string()
                    }
                    4 => {
                        assert!(
                            req.contains("nonce=\"nonce-2\""),
                            "step 4 expected rotated nonce-2, got:\n{req}"
                        );
                        assert!(
                            req.contains("nc=00000001"),
                            "step 4 expected nc reset to 00000001, got:\n{req}"
                        );
                        concat!(
                            "HTTP/1.1 206 Partial Content\r\n",
                            "Content-Length: 5\r\n",
                            "Connection: close\r\n\r\n",
                            "world"
                        )
                        .to_string()
                    }
                    _ => unreachable!(),
                };
                sock.write_all(resp.as_bytes()).await.expect("write");
            }
        });

        let vfs = WebDavVfs::new(&format!("http://alice:secret@{addr}/dav"), None).expect("vfs");
        let path = VfsPath::parse("movie.mkv").expect("path");

        let first = vfs.read_range(&path, 0..5).await.expect("first read");
        assert_eq!(&first[..], b"hello");

        let second = vfs.read_range(&path, 5..10).await.expect("rotated read");
        assert_eq!(&second[..], b"world");

        let cached = vfs.digest.lock().await.clone().expect("cached digest");
        assert_eq!(cached.nonce, "nonce-2");
        assert!(!cached.stale);

        server.await.expect("server join");
        assert_eq!(hits.load(Ordering::SeqCst), 4);
    }

    #[test]
    fn redirect_ssrf_validation_blocks_unsafe_cross_origin_targets() {
        let public_base = "https://dav.example.com/dav";
        // Public -> public CDN is allowed
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("https://cdn.example.net/video.mkv?sign=abc").unwrap()
        )
        .is_ok());
        // Non-HTTP schemes are rejected
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("file:///etc/passwd").unwrap()
        )
        .is_err());
        // Public -> loopback / private / metadata are rejected
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("http://127.0.0.1:8080/secret").unwrap()
        )
        .is_err());
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("http://localhost:9000/secret").unwrap()
        )
        .is_err());
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("http://169.254.169.254/latest/meta-data/").unwrap()
        )
        .is_err());
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("http://192.168.1.1/admin").unwrap()
        )
        .is_err());
        assert!(validate_redirect_target(
            public_base,
            &url::Url::parse("http://[::ffff:127.0.0.1]/secret").unwrap()
        )
        .is_err());
        // Private LAN WebDAV -> public CDN is allowed, -> cloud metadata or loopback is blocked
        let lan_base = "http://192.168.1.10:5244/dav";
        assert!(validate_redirect_target(
            lan_base,
            &url::Url::parse("https://cdn.cloud.example/file.mkv").unwrap()
        )
        .is_ok());
        assert!(validate_redirect_target(
            lan_base,
            &url::Url::parse("http://127.0.0.1:8080/internal").unwrap()
        )
        .is_err());
        assert!(validate_redirect_target(
            lan_base,
            &url::Url::parse("http://169.254.169.254/latest/meta-data/").unwrap()
        )
        .is_err());
    }

    #[tokio::test]
    async fn redirect_cache_skips_302_on_subsequent_chunks_and_evicts_on_403() {
        use std::sync::Arc;
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let origin_listener = TcpListener::bind("127.0.0.1:0").await.expect("bind origin");
        let origin_addr = origin_listener.local_addr().expect("origin addr");
        let cdn_listener = TcpListener::bind("127.0.0.1:0").await.expect("bind cdn");
        let cdn_addr = cdn_listener.local_addr().expect("cdn addr");

        let origin_hits = Arc::new(AtomicU32::new(0));
        let cdn_hits = Arc::new(AtomicU32::new(0));
        let origin_hits_srv = Arc::clone(&origin_hits);
        let cdn_hits_srv = Arc::clone(&cdn_hits);

        let origin_srv = tokio::spawn(async move {
            // Expect exactly 2 origin hits: initial 302 -> /cdn/v1, and refresh 302 -> /cdn/v2 after 403.
            for step in 1..=2 {
                let (mut sock, _) = origin_listener.accept().await.expect("accept origin");
                let mut buf = vec![0u8; 4096];
                let _ = sock.read(&mut buf).await.expect("read origin");
                origin_hits_srv.fetch_add(1, Ordering::SeqCst);
                let loc = format!("http://{cdn_addr}/cdn/v{step}");
                let resp = format!(
                    "HTTP/1.1 302 Found\r\nLocation: {loc}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                );
                sock.write_all(resp.as_bytes()).await.expect("write origin");
            }
        });

        let cdn_srv = tokio::spawn(async move {
            // 4 CDN requests:
            // 1) /cdn/v1 -> 206 "AAAAA"
            // 2) /cdn/v1 (from cache, 0 origin hits!) -> 206 "BBBBB"
            // 3) /cdn/v1 (expired token) -> 403 Forbidden (triggers eviction + origin refresh)
            // 4) /cdn/v2 -> 206 "CCCCC"
            for step in 1..=4 {
                let (mut sock, _) = cdn_listener.accept().await.expect("accept cdn");
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.expect("read cdn");
                let req = String::from_utf8_lossy(&buf[..n]).into_owned();
                cdn_hits_srv.fetch_add(1, Ordering::SeqCst);
                let resp = match step {
                    1 => {
                        assert!(req.starts_with("GET /cdn/v1 "), "step 1: {req}");
                        "HTTP/1.1 206 Partial Content\r\nContent-Length: 5\r\nConnection: close\r\n\r\nAAAAA"
                    }
                    2 => {
                        assert!(req.starts_with("GET /cdn/v1 "), "step 2: {req}");
                        "HTTP/1.1 206 Partial Content\r\nContent-Length: 5\r\nConnection: close\r\n\r\nBBBBB"
                    }
                    3 => {
                        assert!(req.starts_with("GET /cdn/v1 "), "step 3: {req}");
                        "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    }
                    4 => {
                        assert!(req.starts_with("GET /cdn/v2 "), "step 4: {req}");
                        "HTTP/1.1 206 Partial Content\r\nContent-Length: 5\r\nConnection: close\r\n\r\nCCCCC"
                    }
                    _ => unreachable!(),
                };
                sock.write_all(resp.as_bytes()).await.expect("write cdn");
            }
        });

        let vfs = WebDavVfs::new(&format!("http://{origin_addr}/dav"), None).expect("vfs");
        let path = VfsPath::parse("4k_remux.mkv").expect("path");

        assert_eq!(&vfs.read_range(&path, 0..5).await.unwrap()[..], b"AAAAA");
        assert_eq!(origin_hits.load(Ordering::SeqCst), 1);

        // Second chunk hits cached CDN URL directly without touching origin!
        assert_eq!(&vfs.read_range(&path, 5..10).await.unwrap()[..], b"BBBBB");
        assert_eq!(origin_hits.load(Ordering::SeqCst), 1);

        // Third chunk sees 403 from cached v1, evicts cache, re-chases 302 to v2, and succeeds!
        assert_eq!(&vfs.read_range(&path, 10..15).await.unwrap()[..], b"CCCCC");
        assert_eq!(origin_hits.load(Ordering::SeqCst), 2);
        assert_eq!(cdn_hits.load(Ordering::SeqCst), 4);

        origin_srv.await.expect("origin join");
        cdn_srv.await.expect("cdn join");
    }

    #[tokio::test]
    async fn write_atomic_falls_back_to_direct_put_when_move_returns_405() {
        use std::sync::Arc;
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let addr = listener.local_addr().expect("addr");
        let received_direct_body = Arc::new(tokio::sync::Mutex::new(String::new()));
        let direct_body_srv = Arc::clone(&received_direct_body);

        let srv = tokio::spawn(async move {
            // Expected sequence:
            // 1) PUT /dav/Movie/sub.zh.srt.fira-tmp -> 201 Created
            // 2) MOVE /dav/Movie/sub.zh.srt.fira-tmp -> 405 Method Not Allowed
            // 3) DELETE /dav/Movie/sub.zh.srt.fira-tmp -> 204 No Content
            // 4) PUT /dav/Movie/sub.zh.srt -> 201 Created
            for step in 1..=4 {
                let (mut sock, _) = listener.accept().await.expect("accept");
                let mut buf = vec![0u8; 4096];
                let n = sock.read(&mut buf).await.expect("read");
                let req = String::from_utf8_lossy(&buf[..n]).into_owned();
                let resp = match step {
                    1 => {
                        assert!(
                            req.starts_with("PUT /dav/Movie/sub.zh.srt.fira-tmp "),
                            "step 1: {req}"
                        );
                        "HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    }
                    2 => {
                        assert!(
                            req.starts_with("MOVE /dav/Movie/sub.zh.srt.fira-tmp "),
                            "step 2: {req}"
                        );
                        "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    }
                    3 => {
                        assert!(
                            req.starts_with("DELETE /dav/Movie/sub.zh.srt.fira-tmp "),
                            "step 3: {req}"
                        );
                        "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    }
                    4 => {
                        assert!(
                            req.starts_with("PUT /dav/Movie/sub.zh.srt "),
                            "step 4: {req}"
                        );
                        if let Some((_, body)) = req.split_once("\r\n\r\n") {
                            *direct_body_srv.lock().await = body.to_string();
                        }
                        "HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    }
                    _ => unreachable!(),
                };
                sock.write_all(resp.as_bytes()).await.expect("write");
            }
        });

        let vfs = WebDavVfs::new(&format!("http://{addr}/dav"), None).expect("vfs");
        let path = VfsPath::parse("Movie/sub.zh.srt").expect("path");
        let payload = "1\n00:00:01,000 --> 00:00:02,000\nHello\n";
        vfs.write_atomic(&path, Bytes::from(payload))
            .await
            .expect("direct PUT fallback must succeed");

        srv.await.expect("srv join");
        assert_eq!(*received_direct_body.lock().await, payload);
    }

    #[test]
    fn propfind_gates_on_2xx_propstat_and_ignores_nested_lock_href() {
        let xml = r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/Movies/BladeRunner.mkv</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength>987654321</d:getcontentlength>
        <d:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</d:getlastmodified>
        <d:lockdiscovery>
          <d:activelock>
            <d:owner><d:href>https://evil.invalid/owner</d:href></d:owner>
          </d:activelock>
        </d:lockdiscovery>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop>
        <d:resourcetype><d:collection/></d:resourcetype>
        <d:getcontentlength/>
        <d:getlastmodified/>
      </d:prop>
      <d:status>HTTP/1.1 404 Not Found</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>"#;

        let entries = parse_propfind(xml).expect("parse propfind");
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].href, "/dav/Movies/BladeRunner.mkv");
        assert!(!entries[0].is_dir, "404 propstat must not set is_dir");
        assert_eq!(
            entries[0].size, 987_654_321,
            "404 propstat must not clobber size"
        );
        assert_eq!(
            entries[0].mtime_ms, 1_445_412_480_000,
            "404 propstat must not clobber mtime"
        );
    }

    #[test]
    fn digest_authorization_matches_rfc7616_sha256_vector() {
        // RFC 7616 Section 3.9.1 SHA-256 test vector
        let challenge = DigestChallenge {
            realm: "http-auth@example.org".to_string(),
            nonce: "7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v".to_string(),
            qop: Some("auth".to_string()),
            opaque: Some("FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS".to_string()),
            algorithm: Some("SHA-256".to_string()),
            stale: false,
        };
        let header = digest_authorization(
            "Mufasa",
            "Circle of Life",
            &challenge,
            "GET",
            "/dir/index.html",
            1,
            "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ",
        );
        assert!(
            header.contains(
                r#"response="753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1""#
            ),
            "RFC 7616 SHA-256 digest mismatch: {header}"
        );
        assert!(header.contains("algorithm=SHA-256"));
    }
}
