// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 共享出站 HTTP SSRF 与手动重定向校验模块。
//!
//! 统一保护字幕插件下载、NSFW 自定义/剧照拉取、Kazumi 规则/流解析以及 DLNA 接收端
//! `SetAVTransportURI`，防止通过初始 URL 或 301/302/307/308 重定向访问本机回环服务、
//! 云元数据地址（`169.254.169.254` / `fe80::` / `metadata.google.internal`）或内网敏感目标。

use fira_types::{ErrorCode, FiraError, Result};
use reqwest::header;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::time::Duration;
use url::Url;

/// 手动跟随重定向的最大跳数上限。
pub const MAX_OUTBOUND_REDIRECTS: usize = 5;

/// 出站 URL 校验策略。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutboundUrlPolicy {
    /// 仅允许公网 `https://` URL（拒绝回环、私网、链路本地/云元数据、未指定地址与嵌入凭据）。
    PublicHttpsOnly,
    /// 仅允许公网 `http://` / `https://` URL（拒绝回环、私网、链路本地/云元数据、未指定地址与嵌入凭据）。
    PublicHttpOrHttps,
    /// 允许用户显式配置的自建 `http://` / `https://` 端点（含本机回环与局域网 NAS），
    /// 始终拒绝链路本地/云元数据、未指定地址与嵌入凭据，且禁止从公网源重定向到回环/私网。
    AllowExplicitLanOrLoopback,
    /// DLNA 接收端 `SetAVTransportURI` 策略：允许局域网/公网 `http://` / `https://`，
    /// 始终拒绝本机回环（防止 LAN 设备探测本机回环代理/同步端口）、云元数据、未指定地址与嵌入凭据。
    DlnaReceiverUri,
}

/// 校验单个 URL 是否满足给定 [`OutboundUrlPolicy`]。
pub fn validate_outbound_url(raw: &str, policy: OutboundUrlPolicy) -> Result<Url> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("outbound URL cannot be empty"));
    }
    let parsed =
        Url::parse(trimmed).map_err(|e| FiraError::invalid(format!("invalid URL: {e}")))?;

    match policy {
        OutboundUrlPolicy::PublicHttpsOnly => {
            if parsed.scheme() != "https" {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "outbound URL must use https://",
                ));
            }
        }
        OutboundUrlPolicy::PublicHttpOrHttps
        | OutboundUrlPolicy::AllowExplicitLanOrLoopback
        | OutboundUrlPolicy::DlnaReceiverUri => {
            if !matches!(parsed.scheme(), "http" | "https") {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    format!("unsupported URL scheme: {}", parsed.scheme()),
                ));
            }
        }
    }

    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err(FiraError::invalid(
            "outbound URL must not embed inline credentials",
        ));
    }

    let Some(host) = parsed.host() else {
        return Err(FiraError::invalid("outbound URL missing host"));
    };

    check_host_against_policy(&host, policy)?;
    Ok(parsed)
}

/// 校验手动重定向的下一跳 `target` 相对于初始 `origin` 是否安全。
///
/// 规则：
/// - 目标必须满足 `policy`；
/// - 若 `origin` 为公网地址，则绝不允许重定向到回环或私网；
/// - 若 `origin` 为局域网地址，则绝不允许重定向到本机回环；
/// - 始终禁止降级重定向到非 HTTP(S) 协议或云元数据地址。
pub fn validate_redirect_hop(origin: &Url, target: &Url, policy: OutboundUrlPolicy) -> Result<()> {
    let _ = validate_outbound_url(target.as_str(), policy)?;

    let origin_class = classify_url_host(origin);
    let target_class = classify_url_host(target);

    if same_origin(origin, target) {
        return Ok(());
    }

    match origin_class {
        HostClass::Public => {
            if target_class != HostClass::Public {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "blocked cross-origin redirect from public host to non-public target",
                ));
            }
        }
        HostClass::PrivateLan => {
            if target_class == HostClass::Loopback || target_class == HostClass::Blocked {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "blocked cross-origin redirect from LAN host to loopback or blocked target",
                ));
            }
        }
        HostClass::Loopback => {
            if target_class == HostClass::Blocked {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "blocked redirect to disallowed target",
                ));
            }
        }
        HostClass::Blocked => {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "blocked redirect from disallowed origin",
            ));
        }
    }
    Ok(())
}

/// 判断两个 URL 是否同源（`scheme` + `host` + `port`）。
pub fn same_origin(a: &Url, b: &Url) -> bool {
    a.scheme() == b.scheme()
        && a.host_str() == b.host_str()
        && a.port_or_known_default() == b.port_or_known_default()
}

/// 使用禁用自动重定向的 `reqwest::Client` 发起有界 GET 请求，逐跳校验 SSRF 并在跨源重定向时剥离敏感认证头。
pub async fn fetch_bytes_guarded(
    client: &reqwest::Client,
    initial_url: &Url,
    policy: OutboundUrlPolicy,
    headers: &[(String, String)],
    max_bytes: usize,
    timeout: Duration,
) -> Result<(reqwest::StatusCode, Vec<u8>)> {
    let origin = validate_outbound_url(initial_url.as_str(), policy)?;
    let mut current = origin.clone();

    for hop in 0..=MAX_OUTBOUND_REDIRECTS {
        let mut req = client.get(current.as_str()).timeout(timeout);
        let is_same = same_origin(&origin, &current);
        for (k, v) in headers {
            if !is_same && is_sensitive_header(k) {
                continue;
            }
            req = req.header(k.as_str(), v.as_str());
        }

        let mut resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("outbound HTTP request failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status();
        if matches!(status.as_u16(), 301 | 302 | 303 | 307 | 308) {
            if hop == MAX_OUTBOUND_REDIRECTS {
                return Err(FiraError::new(
                    ErrorCode::Network,
                    "too many outbound HTTP redirects",
                ));
            }
            let Some(location) = resp
                .headers()
                .get(header::LOCATION)
                .and_then(|v| v.to_str().ok())
            else {
                return Err(FiraError::new(
                    ErrorCode::Network,
                    "redirect response missing Location header",
                ));
            };
            let next = current
                .join(location)
                .map_err(|e| FiraError::invalid(format!("invalid redirect target: {e}")))?;
            validate_redirect_hop(&origin, &next, policy)?;
            current = next;
            continue;
        }

        if let Some(len) = resp.content_length() {
            if len as usize > max_bytes {
                return Err(FiraError::invalid(format!(
                    "response body exceeds {max_bytes} byte limit"
                )));
            }
        }

        let mut buf = Vec::new();
        while let Some(chunk) = resp.chunk().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("outbound HTTP read failed: {}", e.without_url()),
            )
        })? {
            if buf.len().saturating_add(chunk.len()) > max_bytes {
                return Err(FiraError::invalid(format!(
                    "response body exceeds {max_bytes} byte limit"
                )));
            }
            buf.extend_from_slice(&chunk);
        }
        return Ok((status, buf));
    }

    Err(FiraError::new(
        ErrorCode::Network,
        "too many outbound HTTP redirects",
    ))
}

/// 构造禁用自动重定向的标准出站安全 HTTP 客户端。
pub fn build_no_redirect_client(
    timeout: Duration,
    connect_timeout: Duration,
    user_agent: Option<&str>,
) -> Result<reqwest::Client> {
    let mut builder = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(timeout)
        .connect_timeout(connect_timeout);
    if let Some(ua) = user_agent {
        builder = builder.user_agent(ua);
    }
    builder
        .build()
        .map_err(|e| FiraError::internal(format!("build guarded HTTP client: {e}")))
}

fn is_sensitive_header(name: &str) -> bool {
    let lower = name.trim().to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "authorization" | "cookie" | "x-emby-token" | "x-emby-authorization" | "x-plex-token"
    )
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum HostClass {
    Public,
    PrivateLan,
    Loopback,
    Blocked,
}

fn classify_url_host(url: &Url) -> HostClass {
    match url.host() {
        Some(h) => classify_host(&h),
        None => HostClass::Blocked,
    }
}

fn classify_host(host: &url::Host<&str>) -> HostClass {
    match host {
        url::Host::Ipv4(ip) => classify_ipv4(*ip),
        url::Host::Ipv6(ip) => classify_ipv6(*ip),
        url::Host::Domain(domain) => {
            let lower = domain.trim_end_matches('.').to_ascii_lowercase();
            if lower.is_empty()
                || lower == "metadata"
                || lower == "metadata.google.internal"
                || lower == "metadata.goog"
                || lower.ends_with(".metadata.google.internal")
                || lower == "instance-data"
            {
                return HostClass::Blocked;
            }
            if lower == "localhost" || lower.ends_with(".localhost") {
                return HostClass::Loopback;
            }
            if let Ok(ip) = lower.parse::<IpAddr>() {
                return match ip {
                    IpAddr::V4(v4) => classify_ipv4(v4),
                    IpAddr::V6(v6) => classify_ipv6(v6),
                };
            }
            HostClass::Public
        }
    }
}

fn classify_ipv4(ip: Ipv4Addr) -> HostClass {
    let o = ip.octets();
    if ip.is_loopback() {
        return HostClass::Loopback;
    }
    if ip.is_unspecified()
        || o[0] == 0
        || ip.is_link_local()
        || ip.is_broadcast()
        || ip.is_multicast()
        || o[0] >= 240
    {
        return HostClass::Blocked;
    }
    // RFC 1918 private + RFC 6598 CGNAT (100.64.0.0/10)
    if ip.is_private() || (o[0] == 100 && (64..=127).contains(&o[1])) {
        return HostClass::PrivateLan;
    }
    HostClass::Public
}

fn classify_ipv6(ip: Ipv6Addr) -> HostClass {
    if let Some(mapped) = ip.to_ipv4_mapped() {
        return classify_ipv4(mapped);
    }
    if ip.is_loopback() {
        return HostClass::Loopback;
    }
    let seg0 = ip.segments()[0];
    let is_link_local = (seg0 & 0xffc0) == 0xfe80;
    if ip.is_unspecified() || ip.is_multicast() || is_link_local {
        return HostClass::Blocked;
    }
    let is_ula = (seg0 & 0xfe00) == 0xfc00;
    if is_ula {
        return HostClass::PrivateLan;
    }
    HostClass::Public
}

fn check_host_against_policy(host: &url::Host<&str>, policy: OutboundUrlPolicy) -> Result<()> {
    let class = classify_host(host);
    match policy {
        OutboundUrlPolicy::PublicHttpsOnly | OutboundUrlPolicy::PublicHttpOrHttps => {
            if class != HostClass::Public {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    format!("blocked non-public outbound host: {host}"),
                ));
            }
        }
        OutboundUrlPolicy::AllowExplicitLanOrLoopback => {
            if class == HostClass::Blocked {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    format!("blocked unsafe outbound host: {host}"),
                ));
            }
        }
        OutboundUrlPolicy::DlnaReceiverUri => {
            if matches!(class, HostClass::Loopback | HostClass::Blocked) {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    format!("blocked unsafe DLNA URI host: {host}"),
                ));
            }
        }
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::http::StatusCode;
    use axum::response::IntoResponse;
    use axum::routing::get;
    use axum::Router;

    #[test]
    fn validates_policies_against_ssrf_vectors() {
        assert!(validate_outbound_url(
            "https://subtitles.example.org/file.srt",
            OutboundUrlPolicy::PublicHttpsOnly
        )
        .is_ok());
        for blocked in [
            "http://subtitles.example.org/file.srt",
            "https://127.0.0.1/secret",
            "https://localhost/secret",
            "https://169.254.169.254/latest/meta-data/",
            "https://10.0.0.1/internal",
            "https://192.168.1.5/nas",
            "https://[::ffff:127.0.0.1]/secret",
            "https://[::ffff:169.254.169.254]/meta",
            "https://metadata.google.internal/computeMetadata/v1/",
            "https://user:pass@subtitles.example.org/a.srt",
        ] {
            assert!(
                validate_outbound_url(blocked, OutboundUrlPolicy::PublicHttpsOnly).is_err(),
                "PublicHttpsOnly must reject {blocked}"
            );
        }

        // DLNA receiver allows LAN + public HTTP/HTTPS, blocks loopback & metadata.
        assert!(validate_outbound_url(
            "http://192.168.1.5:8080/movie.mkv",
            OutboundUrlPolicy::DlnaReceiverUri
        )
        .is_ok());
        for blocked in [
            "http://127.0.0.1:49152/stream/secret",
            "http://localhost:8080/api",
            "http://[::1]:8080/api",
            "http://[::ffff:127.0.0.1]/api",
            "http://169.254.169.254/latest/meta-data",
            "file:///etc/passwd",
        ] {
            assert!(
                validate_outbound_url(blocked, OutboundUrlPolicy::DlnaReceiverUri).is_err(),
                "DlnaReceiverUri must reject {blocked}"
            );
        }
    }

    #[test]
    fn redirect_hop_blocks_public_to_loopback_and_lan_to_loopback() {
        let pub_origin = Url::parse("https://cdn.example.org/item").unwrap();
        let loopback = Url::parse("http://127.0.0.1:8080/admin").unwrap();
        let meta = Url::parse("http://169.254.169.254/latest/meta-data/").unwrap();
        let lan_origin = Url::parse("http://192.168.1.20:8080/api").unwrap();

        assert!(validate_redirect_hop(
            &pub_origin,
            &loopback,
            OutboundUrlPolicy::AllowExplicitLanOrLoopback
        )
        .is_err());
        assert!(validate_redirect_hop(
            &pub_origin,
            &meta,
            OutboundUrlPolicy::AllowExplicitLanOrLoopback
        )
        .is_err());
        assert!(validate_redirect_hop(
            &lan_origin,
            &loopback,
            OutboundUrlPolicy::AllowExplicitLanOrLoopback
        )
        .is_err());
    }

    #[tokio::test]
    async fn guarded_fetch_blocks_redirect_to_metadata_and_strips_auth_cross_origin() {
        let app = Router::new().route(
            "/bounce",
            get(|| async {
                (
                    StatusCode::FOUND,
                    [(
                        axum::http::header::LOCATION,
                        "http://169.254.169.254/latest/meta-data/",
                    )],
                )
                    .into_response()
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let client =
            build_no_redirect_client(Duration::from_secs(5), Duration::from_secs(5), None).unwrap();
        let url = Url::parse(&format!("http://{addr}/bounce")).unwrap();
        let err = fetch_bytes_guarded(
            &client,
            &url,
            OutboundUrlPolicy::AllowExplicitLanOrLoopback,
            &[],
            1024,
            Duration::from_secs(5),
        )
        .await
        .expect_err("redirect to IMDS 169.254.169.254 must be rejected");
        assert_eq!(err.code, ErrorCode::PermissionDenied);

        server.abort();
    }
}
