//! 权限检查（PLG-05、PLG-06、API 1.4 SSRF 加固）。默认零权限，每次宿主 API 调用都要检查。

use crate::manifest::DeclaredPermissions;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

/// 一个插件实际拥有的权限（= 清单声明的 ∩ 用户授予的）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Permissions {
    hosts: Vec<String>,
    processes: Vec<String>,
    /// 是否允许网页登录。
    pub web_sign_in: bool,
    /// 存储配额（字节）。
    pub storage_bytes: u64,
    /// 是否显式允许访问本机回环地址（默认严格关闭，防止插件探测本机 Range 代理 / Connect 服务）。
    allow_loopback: bool,
}

impl Permissions {
    /// 由清单声明和用户授予的进程列表生成。网络权限在安装时一次性确认，所以直接取声明值。
    pub fn new(declared: &DeclaredPermissions, user_allowed_processes: &[String]) -> Self {
        Self {
            hosts: declared
                .network
                .iter()
                .map(|h| h.trim().to_ascii_lowercase())
                .filter(|h| !h.is_empty() && h != "*")
                .collect(),
            processes: declared
                .process
                .iter()
                .filter(|p| user_allowed_processes.contains(p))
                .cloned()
                .collect(),
            web_sign_in: declared.web_sign_in,
            storage_bytes: u64::from(declared.storage_kb.unwrap_or(1024)) * 1024,
            allow_loopback: false,
        }
    }

    /// 显式开启或关闭本地工具插件的回环地址访问权限（默认关闭）。
    #[must_use]
    pub fn with_local_loopback(mut self, allow: bool) -> Self {
        self.allow_loopback = allow;
        self
    }

    /// 返回当前是否允许访问回环地址。
    pub fn allows_loopback(&self) -> bool {
        self.allow_loopback
    }

    /// 返回已授予的桌面外部进程白名单。
    pub fn allowed_processes(&self) -> &[String] {
        &self.processes
    }

    /// 是否允许访问这个 URL。
    ///
    /// - 始终拒绝云元数据（`169.254.0.0/16`、`fd00:ec2::254`、`fe80::/10`、`metadata.google.internal`）与未指定地址（`0.0.0.0`、`::`）；
    /// - 默认拒绝本机回环地址（`localhost`、`127.0.0.0/8`、`::1`），仅在 `allow_loopback == true` 且域名位于白名单时放行；
    /// - 非回环地址严格要求 `https://`，且拒绝 URL 嵌入 `userinfo` 凭据。
    pub fn allows_url(&self, url: &str) -> bool {
        let Ok(parsed) = url::Url::parse(url.trim()) else {
            return false;
        };
        if !parsed.username().is_empty() || parsed.password().is_some() {
            return false;
        }
        let scheme = parsed.scheme();
        if scheme != "https" && scheme != "http" {
            return false;
        }
        let Some(host) = host_of(parsed.as_str()) else {
            return false;
        };
        if is_blocked_metadata_or_unspecified_host(&host) {
            return false;
        }
        let loopback = is_loopback_host(&host);
        if loopback && !self.allow_loopback {
            return false;
        }
        if scheme == "http" && !(loopback && self.allow_loopback) {
            return false;
        }
        self.hosts.iter().any(|pattern| {
            if pattern == "*" {
                return false;
            }
            match pattern.strip_prefix("*.") {
                Some(suffix) if !suffix.is_empty() && !suffix.contains('*') => {
                    host == suffix || host.ends_with(&format!(".{suffix}"))
                }
                Some(_) => false,
                None => host == *pattern,
            }
        })
    }

    /// 是否允许启动这个程序（只在桌面端调用）。
    pub fn allows_process(&self, program: &str) -> bool {
        self.processes.iter().any(|p| p == program)
    }
}

/// 判断主机名是否为云元数据地址、链路本地或未指定地址（始终禁止）。
pub fn is_blocked_metadata_or_unspecified_host(raw_host: &str) -> bool {
    let host = raw_host
        .trim()
        .trim_start_matches('[')
        .trim_end_matches(']')
        .to_ascii_lowercase();
    if host.is_empty()
        || host == "0.0.0.0"
        || host == "::"
        || host == "0:0:0:0:0:0:0:0"
        || host == "metadata"
        || host == "metadata.google.internal"
        || host == "metadata.goog"
        || host.ends_with(".metadata.google.internal")
        || host == "instance-data"
    {
        return true;
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(v4) => is_blocked_v4(v4),
            IpAddr::V6(v6) => is_blocked_v6(v6),
        };
    }
    false
}

/// 判断主机名是否为本机回环地址（`localhost` / `*.localhost` / `127.0.0.0/8` / `::1`）。
pub fn is_loopback_host(raw_host: &str) -> bool {
    let host = raw_host
        .trim()
        .trim_start_matches('[')
        .trim_end_matches(']')
        .to_ascii_lowercase();
    if host == "localhost" || host.ends_with(".localhost") {
        return true;
    }
    if let Ok(ip) = host.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(v4) => v4.is_loopback(),
            IpAddr::V6(v6) => {
                v6.is_loopback() || v6.to_ipv4_mapped().is_some_and(|v4| v4.is_loopback())
            }
        };
    }
    false
}

fn is_blocked_v4(v4: Ipv4Addr) -> bool {
    v4.is_unspecified()
        || v4.is_link_local()
        || v4.is_broadcast()
        || v4.is_multicast()
        || v4.octets()[0] == 0
}

fn is_blocked_v6(v6: Ipv6Addr) -> bool {
    let segs = v6.segments();
    let is_link_local = (segs[0] & 0xffc0) == 0xfe80;
    let is_aws_imds = segs == [0xfd00, 0x0ec2, 0, 0, 0, 0, 0, 0x0254];
    let mapped_blocked = v6.to_ipv4_mapped().is_some_and(is_blocked_v4);
    v6.is_unspecified() || v6.is_multicast() || is_link_local || is_aws_imds || mapped_blocked
}

/// 从 URL 里取出小写的主机名（不含端口和用户信息）。
fn host_of(url: &str) -> Option<String> {
    let rest = url
        .strip_prefix("https://")
        .or_else(|| url.strip_prefix("http://"))?;
    let authority = rest.split(['/', '?', '#']).next()?;
    let host_port = authority.rsplit('@').next()?;
    let host = if let Some(stripped) = host_port.strip_prefix('[') {
        stripped.split(']').next()?
    } else {
        host_port.split(':').next()?
    };
    if host.is_empty() {
        None
    } else {
        Some(host.to_ascii_lowercase())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn perms(hosts: &[&str]) -> Permissions {
        let declared = DeclaredPermissions {
            network: hosts.iter().map(|s| s.to_string()).collect(),
            ..Default::default()
        };
        Permissions::new(&declared, &[])
    }

    #[test]
    fn url_checks() {
        let p = perms(&["lrclib.net", "*.example.com"]);
        assert!(p.allows_url("https://lrclib.net/api/get?x=1"));
        assert!(p.allows_url("https://LRCLIB.net:443/"));
        assert!(p.allows_url("https://cdn.example.com/a.jpg"));
        assert!(p.allows_url("https://example.com/"));
        assert!(!p.allows_url("https://evil-lrclib.net/"));
        assert!(!p.allows_url("https://lrclib.net.evil.com/"));
        assert!(!p.allows_url("http://lrclib.net/")); // 不允许明文 http
        assert!(!p.allows_url("https://user@lrclib.net/"));
        assert!(!p.allows_url("https://user@evil.com/"));
    }

    #[test]
    fn blocks_cloud_metadata_unspecified_and_default_loopback() {
        let p = perms(&[
            "169.254.169.254",
            "169.254.10.20",
            "0.0.0.0",
            "::",
            "fd00:ec2::254",
            "metadata.google.internal",
            "localhost",
            "127.0.0.1",
            "::1",
            "*",
        ]);
        assert!(!p.allows_url("https://169.254.169.254/latest/meta-data/"));
        assert!(!p.allows_url("https://169.254.10.20/"));
        assert!(!p.allows_url("https://0.0.0.0/"));
        assert!(!p.allows_url("https://[::]/"));
        assert!(!p.allows_url("https://[fd00:ec2::254]/latest/meta-data/"));
        assert!(!p.allows_url("https://metadata.google.internal/computeMetadata/v1/"));
        assert!(!p.allows_url("http://localhost:8080/stream"));
        assert!(!p.allows_url("https://localhost:8080/stream"));
        assert!(!p.allows_url("http://127.0.0.1:8080/stream"));
        assert!(!p.allows_url("https://[::1]:8080/stream"));
        assert!(!p.allows_url("https://anything.example.org/")); // wildcard `*` rejected

        let local_ok = p.with_local_loopback(true);
        assert!(local_ok.allows_url("http://localhost:8080/api"));
        assert!(local_ok.allows_url("http://127.0.0.1:8080/api"));
        assert!(local_ok.allows_url("https://[::1]:8080/api"));
        // Even with local loopback enabled, cloud metadata remains permanently blocked.
        assert!(!local_ok.allows_url("https://169.254.169.254/latest/meta-data/"));
        assert!(!local_ok.allows_url("https://[fd00:ec2::254]/"));
    }
}
