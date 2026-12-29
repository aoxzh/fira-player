// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Manual IP/URL DLNA/UPnP device description prober, strict RFC1918 SSRF guard,
//! subnet-matched LAN IPv4 selector, and `quick-xml` AVTransport XML parser.

use super::{CastDevice, CastKind};
use fira_types::{ErrorCode, FiraError, Result};
use futures_util::stream::{self, StreamExt};
use quick_xml::events::Event;
use quick_xml::Reader;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::time::Duration;
use url::Url;

/// Common UPnP/DLNA MediaRenderer HTTP ports probed when the user supplies a bare IPv4 address.
pub const COMMON_DLNA_PORTS: &[u16] = &[49152, 8200, 1400, 38400, 55000, 9197];

/// Common UPnP device description XML paths tried for each candidate host:port.
pub const COMMON_DESCRIPTION_PATHS: &[&str] = &[
    "/description.xml",
    "/device.xml",
    "/DeviceDescription.xml",
    "/dmr/description.xml",
    "/upnp/desc.xml",
    "/MediaRenderer/desc.xml",
    "/xml/device_description.xml",
];

/// Maximum UPnP device description XML response body accepted from a LAN host (256 KiB).
pub const MAX_DEVICE_XML_BYTES: usize = 256 * 1024;

/// Maximum concurrent HTTP description probes issued for a single manual IP lookup.
const MAX_CONCURRENT_PROBES: usize = 6;

/// Validated manual DLNA probe target guaranteed to point strictly to an RFC1918 private IPv4 host.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProbeTarget {
    /// Target private LAN IPv4 address.
    pub ip: Ipv4Addr,
    /// Optional explicit port specified by the user.
    pub port: Option<u16>,
    /// Candidate HTTP description XML URLs to try in priority order.
    pub candidate_urls: Vec<String>,
}

/// Network interface candidate scored when selecting a LAN IPv4 address for casting.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LanInterfaceCandidate {
    /// Operating system interface name (e.g. `wlan0`, `en0`, `utun3`, `docker0`).
    pub name: String,
    /// Assigned IPv4 address.
    pub ip: Ipv4Addr,
    /// IPv4 CIDR prefix length (`0..=32`).
    pub prefix_len: u8,
}

/// Returns `true` strictly for RFC1918 private LAN IPv4 addresses:
/// `10.0.0.0/8`, `172.16.0.0/12`, and `192.168.0.0/16`.
///
/// Rejects loopback (`127.0.0.0/8`), unspecified (`0.0.0.0/8`), link-local and cloud
/// metadata (`169.254.0.0/16`), CGNAT (`100.64.0.0/10`), multicast (`224.0.0.0/4`),
/// reserved/broadcast (`240.0.0.0/4`), and all public IPv4 addresses.
pub fn is_private_lan_ipv4(ip: Ipv4Addr) -> bool {
    let octets = ip.octets();
    matches!(
        octets,
        [10, _, _, _] | [172, 16..=31, _, _] | [192, 168, _, _]
    )
}

/// Validates a manual DLNA probe target (bare IPv4, `ip:port`, or full `http://ip:port/path.xml`)
/// and expands it into ordered, SSRF-safe candidate URLs.
///
/// Rejects hostnames, IPv6 literals, non-`http` schemes, embedded userinfo, port `0`,
/// and any non-RFC1918 IPv4 address.
pub fn validate_probe_target(raw: &str) -> Result<ProbeTarget> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("DLNA probe target cannot be empty"));
    }

    if trimmed.contains("://") {
        let parsed = Url::parse(trimmed)
            .map_err(|e| FiraError::invalid(format!("invalid DLNA probe URL: {e}")))?;
        if parsed.scheme() != "http" {
            return Err(FiraError::invalid(
                "DLNA probe URL must use http:// on a private LAN IPv4 address",
            ));
        }
        if !parsed.username().is_empty() || parsed.password().is_some() {
            return Err(FiraError::invalid(
                "DLNA probe URL must not contain userinfo credentials",
            ));
        }
        let host = parsed
            .host_str()
            .ok_or_else(|| FiraError::invalid("DLNA probe URL is missing host"))?;
        let ip = parse_private_ipv4_literal(host)?;
        let port = parsed.port_or_known_default().unwrap_or(80);
        if port == 0 {
            return Err(FiraError::invalid("DLNA probe port must be 1..=65535"));
        }

        let mut urls = Vec::with_capacity(1 + COMMON_DESCRIPTION_PATHS.len());
        urls.push(parsed.to_string());
        for path in COMMON_DESCRIPTION_PATHS {
            let candidate = format!("http://{ip}:{port}{path}");
            if !urls.iter().any(|u| u == &candidate) {
                urls.push(candidate);
            }
        }
        return Ok(ProbeTarget {
            ip,
            port: Some(port),
            candidate_urls: urls,
        });
    }

    // Reject IPv6 bracket notation or bare IPv6 literals explicitly.
    if trimmed.starts_with('[') || trimmed.matches(':').count() > 1 {
        return Err(FiraError::invalid(
            "DLNA probe target must be a private LAN IPv4 address",
        ));
    }

    if let Some((host_part, port_part)) = trimmed.split_once(':') {
        if port_part.contains('/') {
            let (port_str, path) = port_part.split_once('/').unwrap_or((port_part, ""));
            let ip = parse_private_ipv4_literal(host_part)?;
            let port: u16 = port_str
                .parse()
                .map_err(|_| FiraError::invalid("invalid DLNA probe port"))?;
            if port == 0 {
                return Err(FiraError::invalid("DLNA probe port must be 1..=65535"));
            }
            let normalized = format!("http://{ip}:{port}/{path}");
            return validate_probe_target(&normalized);
        }
        let ip = parse_private_ipv4_literal(host_part)?;
        let port: u16 = port_part
            .parse()
            .map_err(|_| FiraError::invalid("invalid DLNA probe port"))?;
        if port == 0 {
            return Err(FiraError::invalid("DLNA probe port must be 1..=65535"));
        }
        let urls = COMMON_DESCRIPTION_PATHS
            .iter()
            .map(|p| format!("http://{ip}:{port}{p}"))
            .collect();
        return Ok(ProbeTarget {
            ip,
            port: Some(port),
            candidate_urls: urls,
        });
    }

    if let Some((host_part, path)) = trimmed.split_once('/') {
        let ip = parse_private_ipv4_literal(host_part)?;
        let normalized = format!("http://{ip}/{path}");
        return validate_probe_target(&normalized);
    }

    let ip = parse_private_ipv4_literal(trimmed)?;
    let mut urls = Vec::with_capacity(COMMON_DLNA_PORTS.len() * COMMON_DESCRIPTION_PATHS.len());
    for port in COMMON_DLNA_PORTS {
        for path in COMMON_DESCRIPTION_PATHS {
            urls.push(format!("http://{ip}:{port}{path}"));
        }
    }
    Ok(ProbeTarget {
        ip,
        port: None,
        candidate_urls: urls,
    })
}

fn parse_private_ipv4_literal(raw_host: &str) -> Result<Ipv4Addr> {
    let host = raw_host.trim();
    let ip: Ipv4Addr = host.parse().map_err(|_| {
        FiraError::invalid(format!(
            "DLNA probe target '{host}' must be a literal private LAN IPv4 address"
        ))
    })?;
    if !is_private_lan_ipv4(ip) {
        return Err(FiraError::invalid(format!(
            "DLNA probe target '{ip}' is blocked: only private LAN IPv4 addresses are allowed"
        )));
    }
    Ok(ip)
}

/// Returns `true` for VPN, tunnel, container bridge, or virtual interface names that
/// should be penalized when choosing a LAN IPv4 address for casting.
pub fn is_virtual_or_vpn_interface(name: &str) -> bool {
    let lower = name.trim().to_ascii_lowercase();
    const PENALIZED_PREFIXES: &[&str] = &[
        "tun",
        "tap",
        "utun",
        "ppp",
        "wg",
        "wireguard",
        "tailscale",
        "zerotier",
        "zt",
        "docker",
        "br-",
        "veth",
        "virbr",
        "vmnet",
        "vboxnet",
        "cni",
        "flannel",
        "podman",
        "wsl",
        "vethernet",
        "hyper-v",
        "lo",
    ];
    PENALIZED_PREFIXES.iter().any(|p| lower.starts_with(p))
        || lower.contains("vpn")
        || lower.contains("wireguard")
        || lower.contains("tailscale")
        || lower.contains("zerotier")
        || lower.contains("docker")
        || lower.contains("loopback")
        || lower.contains("vethernet")
        || lower.contains("hyper-v")
        || lower.contains("virtualbox")
        || lower.contains("vmware")
        || lower.contains("wsl")
}

fn is_common_physical_interface(name: &str) -> bool {
    let lower = name.trim().to_ascii_lowercase();
    const PHYSICAL_PREFIXES: &[&str] = &[
        "en", "eth", "wlan", "wlp", "enp", "ens", "wi-fi", "wifi", "ethernet",
    ];
    PHYSICAL_PREFIXES.iter().any(|p| lower.starts_with(p))
}

fn same_subnet(a: Ipv4Addr, b: Ipv4Addr, prefix_len: u8) -> bool {
    let bits = prefix_len.min(32);
    if bits == 0 {
        return false;
    }
    let mask = if bits == 32 {
        u32::MAX
    } else {
        u32::MAX << (32 - bits)
    };
    (u32::from(a) & mask) == (u32::from(b) & mask)
}

/// Scores a candidate LAN IPv4 interface for reaching `target`.
/// Higher scores indicate better candidates; negative scores indicate penalized or unusable interfaces.
pub fn score_lan_interface(candidate: &LanInterfaceCandidate, target: Ipv4Addr) -> i32 {
    if !is_private_lan_ipv4(candidate.ip) {
        return -10_000;
    }

    let mut score = 100;

    if same_subnet(candidate.ip, target, candidate.prefix_len) {
        score += 1_000;
        // Prefer more specific subnet matches when overlapping routes exist.
        score += i32::from(candidate.prefix_len.min(32));
    } else if same_subnet(candidate.ip, target, 24) {
        score += 500;
    } else if same_subnet(candidate.ip, target, 16) {
        score += 120;
    }

    if is_virtual_or_vpn_interface(&candidate.name) {
        score -= 700;
    } else if is_common_physical_interface(&candidate.name) {
        score += 80;
    }

    // Mild tie-breaker favoring home-router 192.168.x.x subnets over 10/8 or 172.16/12.
    match candidate.ip.octets() {
        [192, 168, _, _] => score += 20,
        [10, _, _, _] => score += 10,
        _ => {}
    }

    score
}

/// Enumerates local RFC1918 private LAN IPv4 interfaces from the operating system.
pub fn enumerate_lan_ipv4_interfaces() -> Vec<LanInterfaceCandidate> {
    let Ok(ifaces) = if_addrs::get_if_addrs() else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for iface in ifaces {
        if iface.is_loopback() {
            continue;
        }
        if let if_addrs::IfAddr::V4(v4) = iface.addr {
            if is_private_lan_ipv4(v4.ip) {
                let prefix_len = u32::from(v4.netmask).count_ones() as u8;
                out.push(LanInterfaceCandidate {
                    name: iface.name,
                    ip: v4.ip,
                    prefix_len,
                });
            }
        }
    }
    out
}

/// Scores a candidate LAN IPv4 interface for general local LAN hosting (when no
/// specific target peer IP is known), preferring physical RFC1918 NICs over VPN,
/// container, or virtual adapters and using `default_route_hint` only as a tie-breaker.
pub fn score_local_lan_interface(
    candidate: &LanInterfaceCandidate,
    default_route_hint: Option<Ipv4Addr>,
) -> i32 {
    if !is_private_lan_ipv4(candidate.ip) {
        return -10_000;
    }

    let mut score = 100;

    if is_virtual_or_vpn_interface(&candidate.name) {
        score -= 700;
    } else if is_common_physical_interface(&candidate.name) {
        score += 80;
    }

    match candidate.ip.octets() {
        [192, 168, _, _] => score += 40,
        [10, _, _, _] => score += 20,
        _ => score += 10,
    }

    // Gentle tie-breaker when multiple physical interfaces are up (never overrides VPN penalty).
    if default_route_hint == Some(candidate.ip) {
        score += 60;
    }

    score
}

/// Picks the best local RFC1918 IPv4 address for hosting a LAN server (e.g. QR phone push),
/// tolerating offline LANs (`default_route_hint = None`) and VPN default routes.
pub fn select_best_local_lan_ipv4(
    candidates: &[LanInterfaceCandidate],
    default_route_hint: Option<Ipv4Addr>,
) -> Option<Ipv4Addr> {
    candidates
        .iter()
        .filter(|c| is_private_lan_ipv4(c.ip))
        .max_by_key(|c| score_local_lan_interface(c, default_route_hint))
        .map(|c| c.ip)
        .or_else(|| default_route_hint.filter(|&ip| is_private_lan_ipv4(ip)))
}

/// Picks the highest-scoring private LAN IPv4 address for reaching `target`.
pub fn select_best_lan_ipv4(
    candidates: &[LanInterfaceCandidate],
    target: Ipv4Addr,
) -> Option<Ipv4Addr> {
    candidates
        .iter()
        .filter(|c| is_private_lan_ipv4(c.ip))
        .max_by_key(|c| score_lan_interface(c, target))
        .map(|c| c.ip)
}

/// Selects the best local private LAN IPv4 address for reaching `target` by scoring
/// enumerated local interfaces first, falling back to the OS routing table probe.
pub fn select_lan_ipv4_for_target(target: Ipv4Addr) -> Option<Ipv4Addr> {
    let candidates = enumerate_lan_ipv4_interfaces();
    if let Some(best) = select_best_lan_ipv4(&candidates, target) {
        return Some(best);
    }
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect(SocketAddr::new(IpAddr::V4(target), 80)).ok()?;
    let ip = match sock.local_addr().ok()?.ip() {
        IpAddr::V4(v4) => v4,
        IpAddr::V6(_) => return None,
    };
    is_private_lan_ipv4(ip).then_some(ip)
}

/// Parses a UPnP device description XML document into a [`CastDevice`], verifying that
/// either the root device or a nested sub-device exposes `AVTransport`.
pub fn parse_upnp_device_description(xml: &str, location_url: &str) -> Result<CastDevice> {
    let parsed_url = Url::parse(location_url)
        .map_err(|e| FiraError::invalid(format!("invalid UPnP location URL: {e}")))?;
    let host = parsed_url
        .host_str()
        .filter(|h| !h.is_empty())
        .ok_or_else(|| FiraError::invalid("UPnP location URL is missing host"))?
        .to_string();
    let port = parsed_url.port_or_known_default().unwrap_or(80);

    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);

    let mut stack: Vec<String> = Vec::new();
    let mut current_text = String::new();
    let mut root_udn: Option<String> = None;
    let mut root_friendly_name: Option<String> = None;
    let mut root_model_name: Option<String> = None;
    let mut any_udn: Option<String> = None;
    let mut any_friendly_name: Option<String> = None;
    let mut any_model_name: Option<String> = None;
    let mut has_av_transport = false;
    let mut device_depth: usize = 0;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = local_tag_lower(e.name().as_ref().as_bytes());
                if local == "device" {
                    device_depth += 1;
                }
                current_text.clear();
                stack.push(local);
            }
            Ok(Event::Text(e)) => {
                let raw = e.into_inner();
                match quick_xml::escape::unescape(&raw) {
                    Ok(decoded) => current_text.push_str(&decoded),
                    Err(_) => current_text.push_str(&raw),
                }
            }
            Ok(Event::GeneralRef(e)) => {
                let name = e.into_inner();
                if let Some(resolved) = quick_xml::escape::resolve_xml_entity(&name) {
                    current_text.push_str(resolved);
                } else if let Some(ch) = resolve_numeric_entity(&name) {
                    current_text.push(ch);
                }
            }
            Ok(Event::CData(e)) => current_text.push_str(&e.into_inner()),
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();
                let tag = stack.pop().unwrap_or_default();
                let parent = stack.last().map(String::as_str);

                if !text.is_empty() {
                    match (parent, tag.as_str()) {
                        (Some("device"), "udn") => {
                            if device_depth == 1 && root_udn.is_none() {
                                root_udn = Some(text.clone());
                            }
                            if any_udn.is_none() {
                                any_udn = Some(text);
                            }
                        }
                        (Some("device"), "friendlyname") => {
                            if device_depth == 1 && root_friendly_name.is_none() {
                                root_friendly_name = Some(text.clone());
                            }
                            if any_friendly_name.is_none() {
                                any_friendly_name = Some(text);
                            }
                        }
                        (Some("device"), "modelname") => {
                            if device_depth == 1 && root_model_name.is_none() {
                                root_model_name = Some(text.clone());
                            }
                            if any_model_name.is_none() {
                                any_model_name = Some(text);
                            }
                        }
                        (Some("service"), "servicetype") => {
                            let lower = text.to_ascii_lowercase();
                            if lower.contains(":service:avtransport:") {
                                has_av_transport = true;
                            }
                        }
                        _ => {}
                    }
                }

                if tag == "device" && device_depth > 0 {
                    device_depth -= 1;
                }
            }
            Ok(Event::Eof) => break,
            Err(e) => {
                return Err(FiraError::invalid(format!(
                    "malformed UPnP device description XML: {e}"
                )));
            }
            _ => {}
        }
    }

    if !has_av_transport {
        return Err(FiraError::new(
            ErrorCode::Unsupported,
            "UPnP device does not expose AVTransport service",
        ));
    }

    let id = root_udn
        .or(any_udn)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| format!("dlna:{host}:{port}"));
    let name = root_friendly_name
        .or(any_friendly_name)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| format!("{host}:{port}"));
    let model = root_model_name.or(any_model_name).filter(|s| !s.is_empty());

    Ok(CastDevice {
        id,
        name,
        model,
        kind: CastKind::Dlna,
        host,
        port,
        location_url: Some(parsed_url.to_string()),
    })
}

/// Probes a manual private LAN IPv4 address or UPnP description URL for a DLNA renderer
/// exposing `AVTransport`.
pub async fn probe_dlna(target: &str, timeout: Duration) -> Result<CastDevice> {
    let validated = validate_probe_target(target)?;
    let per_request_timeout = timeout.clamp(Duration::from_millis(250), Duration::from_secs(5));
    let client = reqwest::Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(per_request_timeout)
        .user_agent("FiraPlayer-DLNA-Probe/1.0")
        .build()
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("build probe client: {e}")))?;

    // Try the first candidate (explicit URL when provided) synchronously so exact URLs return fast.
    let (first, rest) = match validated.candidate_urls.split_first() {
        Some(pair) => pair,
        None => {
            return Err(FiraError::not_found(format!(
                "no DLNA probe URLs generated for {}",
                validated.ip
            )));
        }
    };

    if let Ok(device) = fetch_and_parse_device(&client, first).await {
        return Ok(device);
    }

    if !rest.is_empty() {
        let mut results = stream::iter(rest.iter().cloned())
            .map(|url| {
                let client = client.clone();
                async move { fetch_and_parse_device(&client, &url).await }
            })
            .buffer_unordered(MAX_CONCURRENT_PROBES);

        while let Some(res) = results.next().await {
            if let Ok(device) = res {
                return Ok(device);
            }
        }
    }

    Err(FiraError::not_found(format!(
        "no DLNA AVTransport renderer found at {}",
        validated.ip
    )))
}

async fn read_body_limited(
    mut resp: reqwest::Response,
    url: &str,
    max_bytes: usize,
) -> Result<Vec<u8>> {
    if let Some(len) = resp.content_length() {
        if len > max_bytes as u64 {
            return Err(FiraError::invalid(
                "UPnP device description exceeded size limit",
            ));
        }
    }
    let mut body = Vec::new();
    while let Some(chunk) = resp
        .chunk()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("probe read {url}: {e}")))?
    {
        if body.len().saturating_add(chunk.len()) > max_bytes {
            return Err(FiraError::invalid(
                "UPnP device description exceeded size limit",
            ));
        }
        body.extend_from_slice(&chunk);
    }
    Ok(body)
}

async fn fetch_and_parse_device(client: &reqwest::Client, url: &str) -> Result<CastDevice> {
    let resp = client
        .get(url)
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("probe GET {url}: {e}")))?;
    if !resp.status().is_success() {
        return Err(FiraError::not_found(format!(
            "probe GET {url} returned HTTP {}",
            resp.status().as_u16()
        )));
    }
    let body = read_body_limited(resp, url, MAX_DEVICE_XML_BYTES).await?;
    let xml = String::from_utf8_lossy(&body);
    parse_upnp_device_description(&xml, url)
}

fn local_tag_lower(raw: &[u8]) -> String {
    let name = match raw.iter().rposition(|&b| b == b':') {
        Some(idx) => &raw[idx + 1..],
        None => raw,
    };
    String::from_utf8_lossy(name).to_ascii_lowercase()
}

fn resolve_numeric_entity(entity: &str) -> Option<char> {
    let code = if let Some(hex) = entity
        .strip_prefix("#x")
        .or_else(|| entity.strip_prefix("#X"))
    {
        u32::from_str_radix(hex, 16).ok()?
    } else {
        let dec = entity.strip_prefix('#')?;
        dec.parse::<u32>().ok()?
    };
    char::from_u32(code)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;

    const SAMPLE_RENDERER_XML: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
    <friendlyName>Living Room TV &amp; Soundbar</friendlyName>
    <modelName>OLED65C4</modelName>
    <UDN>uuid:12345678-abcd-ef01-2345-6789abcdef01</UDN>
    <serviceList>
      <service>
        <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
      </service>
      <service>
        <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
      </service>
    </serviceList>
  </device>
</root>"#;

    #[test]
    fn ssrf_guard_accepts_only_rfc1918_private_ipv4() {
        for ok in [
            "10.0.0.1",
            "10.255.255.254",
            "172.16.0.5",
            "172.31.255.1",
            "192.168.0.1",
            "192.168.1.88",
        ] {
            assert!(
                is_private_lan_ipv4(ok.parse().unwrap()),
                "expected private: {ok}"
            );
        }
        for bad in [
            "127.0.0.1",
            "127.1.2.3",
            "0.0.0.0",
            "169.254.169.254",
            "169.254.0.1",
            "100.64.0.1",
            "172.15.255.255",
            "172.32.0.1",
            "224.0.0.1",
            "239.255.255.250",
            "255.255.255.255",
            "8.8.8.8",
            "1.1.1.1",
            "93.184.216.34",
        ] {
            assert!(
                !is_private_lan_ipv4(bad.parse().unwrap()),
                "expected rejected: {bad}"
            );
        }
    }

    #[test]
    fn validate_probe_target_blocks_ssrf_vectors() {
        let rejected = [
            "",
            "   ",
            "127.0.0.1",
            "http://127.0.0.1:8200/description.xml",
            "169.254.169.254",
            "http://169.254.169.254/latest/meta-data/",
            "8.8.8.8",
            "http://8.8.8.8:80/desc.xml",
            "localhost",
            "http://localhost:8200/desc.xml",
            "http://router.local/desc.xml",
            "http://[::1]:8200/desc.xml",
            "fe80::1",
            "https://192.168.1.88:443/desc.xml",
            "file:///etc/passwd",
            "http://admin:secret@192.168.1.88:8200/desc.xml",
            "192.168.1.88:0",
            "192.168.1.88:99999",
        ];
        for raw in rejected {
            assert!(
                validate_probe_target(raw).is_err(),
                "expected SSRF reject for: {raw}"
            );
        }
    }

    #[test]
    fn validate_probe_target_expands_bare_ip_port_and_full_url() {
        let bare = validate_probe_target("192.168.1.88").unwrap();
        assert_eq!(bare.ip, Ipv4Addr::new(192, 168, 1, 88));
        assert_eq!(bare.port, None);
        for port in COMMON_DLNA_PORTS {
            assert!(
                bare.candidate_urls
                    .iter()
                    .any(|u| u.starts_with(&format!("http://192.168.1.88:{port}/"))),
                "missing common port {port}"
            );
        }

        let with_port = validate_probe_target("10.0.0.25:8200").unwrap();
        assert_eq!(with_port.port, Some(8200));
        assert!(with_port.candidate_urls[0].starts_with("http://10.0.0.25:8200/"));

        let full = validate_probe_target("http://172.16.5.9:49152/custom/dmr.xml").unwrap();
        assert_eq!(
            full.candidate_urls[0],
            "http://172.16.5.9:49152/custom/dmr.xml"
        );
    }

    #[test]
    fn subnet_interface_scoring_penalizes_vpn_and_docker() {
        let target = Ipv4Addr::new(192, 168, 1, 88);
        let candidates = vec![
            LanInterfaceCandidate {
                name: "utun3".to_string(),
                ip: Ipv4Addr::new(10, 8, 0, 2),
                prefix_len: 24,
            },
            LanInterfaceCandidate {
                name: "docker0".to_string(),
                ip: Ipv4Addr::new(172, 17, 0, 1),
                prefix_len: 16,
            },
            LanInterfaceCandidate {
                name: "veth1234abcd".to_string(),
                ip: Ipv4Addr::new(192, 168, 1, 50),
                prefix_len: 24,
            },
            LanInterfaceCandidate {
                name: "wlan0".to_string(),
                ip: Ipv4Addr::new(192, 168, 1, 42),
                prefix_len: 24,
            },
            LanInterfaceCandidate {
                name: "tailscale0".to_string(),
                ip: Ipv4Addr::new(100, 64, 1, 2),
                prefix_len: 10,
            },
        ];

        assert_eq!(
            select_best_lan_ipv4(&candidates, target),
            Some(Ipv4Addr::new(192, 168, 1, 42))
        );
        assert!(
            score_lan_interface(&candidates[3], target)
                > score_lan_interface(&candidates[2], target)
        );
        assert!(score_lan_interface(&candidates[4], target) < 0);
    }

    #[test]
    fn parse_upnp_xml_extracts_renderer_metadata() {
        let dev = parse_upnp_device_description(
            SAMPLE_RENDERER_XML,
            "http://192.168.1.88:49152/description.xml",
        )
        .unwrap();

        assert_eq!(dev.id, "uuid:12345678-abcd-ef01-2345-6789abcdef01");
        assert_eq!(dev.name, "Living Room TV & Soundbar");
        assert_eq!(dev.model.as_deref(), Some("OLED65C4"));
        assert_eq!(dev.kind, CastKind::Dlna);
        assert_eq!(dev.host, "192.168.1.88");
        assert_eq!(dev.port, 49152);
        assert_eq!(
            dev.location_url.as_deref(),
            Some("http://192.168.1.88:49152/description.xml")
        );
    }

    #[test]
    fn parse_upnp_xml_supports_nested_avtransport_subdevice() {
        let xml = r#"<root>
          <device>
            <friendlyName>Root Media Hub</friendlyName>
            <UDN>uuid:root-hub</UDN>
            <deviceList>
              <device>
                <friendlyName>Sub Renderer</friendlyName>
                <modelName>HiFi-Box</modelName>
                <serviceList>
                  <service>
                    <serviceType>urn:schemas-upnp-org:service:AVTransport:2</serviceType>
                  </service>
                </serviceList>
              </device>
            </deviceList>
          </device>
        </root>"#;

        let dev = parse_upnp_device_description(xml, "http://10.0.0.5:9197/desc.xml").unwrap();
        assert_eq!(dev.id, "uuid:root-hub");
        assert_eq!(dev.name, "Root Media Hub");
        assert_eq!(dev.model.as_deref(), Some("HiFi-Box"));
        assert_eq!(dev.port, 9197);
    }

    #[test]
    fn parse_upnp_xml_rejects_non_renderer_and_malformed_xml() {
        let media_server_xml = r#"<root><device>
          <friendlyName>NAS Server</friendlyName>
          <serviceList><service>
            <serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
          </service></serviceList>
        </device></root>"#;

        assert!(parse_upnp_device_description(
            media_server_xml,
            "http://192.168.1.10:8200/root.xml"
        )
        .is_err());
        assert!(parse_upnp_device_description(
            "<root><unclosed>",
            "http://192.168.1.10:8200/root.xml"
        )
        .is_err());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn read_body_limited_rejects_oversized_chunked_response_without_content_length() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (mut sock, _) = listener.accept().await.unwrap();
            let mut req_buf = [0u8; 1024];
            let _ = sock.read(&mut req_buf).await;
            let header =
                "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n";
            let _ = sock.write_all(header.as_bytes()).await;
            let chunk = vec![b'A'; 4096];
            for _ in 0..8 {
                let frame = format!("{:x}\r\n", chunk.len());
                if sock.write_all(frame.as_bytes()).await.is_err() {
                    break;
                }
                if sock.write_all(&chunk).await.is_err() {
                    break;
                }
                if sock.write_all(b"\r\n").await.is_err() {
                    break;
                }
            }
            let _ = sock.write_all(b"0\r\n\r\n").await;
        });

        let url = format!("http://{addr}/desc.xml");
        let resp = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(&url)
            .send()
            .await
            .unwrap();
        assert!(resp.content_length().is_none());
        let err = read_body_limited(resp, &url, 8192).await.unwrap_err();
        assert!(err.to_string().contains("size limit"));
        let _ = server.await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn read_body_limited_accepts_small_chunked_response() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        use tokio::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let (mut sock, _) = listener.accept().await.unwrap();
            let mut req_buf = [0u8; 1024];
            let _ = sock.read(&mut req_buf).await;
            let body = b"<root>ok</root>";
            let frame = format!(
                "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n{:x}\r\n",
                body.len()
            );
            let _ = sock.write_all(frame.as_bytes()).await;
            let _ = sock.write_all(body).await;
            let _ = sock.write_all(b"\r\n0\r\n\r\n").await;
        });

        let url = format!("http://{addr}/desc.xml");
        let resp = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap()
            .get(&url)
            .send()
            .await
            .unwrap();
        assert!(resp.content_length().is_none());
        let body = read_body_limited(resp, &url, 8192).await.unwrap();
        assert_eq!(&body, b"<root>ok</root>");
        server.await.unwrap();
    }

    #[test]
    fn select_best_local_lan_ipv4_prefers_physical_nic_offline_and_behind_vpn() {
        let candidates = vec![
            LanInterfaceCandidate {
                name: "wg0".into(),
                ip: Ipv4Addr::new(10, 8, 0, 2),
                prefix_len: 24,
            },
            LanInterfaceCandidate {
                name: "vEthernet (WSL)".into(),
                ip: Ipv4Addr::new(172, 24, 16, 1),
                prefix_len: 20,
            },
            LanInterfaceCandidate {
                name: "Wi-Fi".into(),
                ip: Ipv4Addr::new(192, 168, 50, 12),
                prefix_len: 24,
            },
        ];

        // Even when default route points through WireGuard (10.8.0.2), physical Wi-Fi wins.
        assert_eq!(
            select_best_local_lan_ipv4(&candidates, Some(Ipv4Addr::new(10, 8, 0, 2))),
            Some(Ipv4Addr::new(192, 168, 50, 12))
        );

        // Offline LAN (no default route hint at all): still picks physical Wi-Fi.
        assert_eq!(
            select_best_local_lan_ipv4(&candidates, None),
            Some(Ipv4Addr::new(192, 168, 50, 12))
        );

        // Behind Tailscale CGNAT (100.64.0.10): non-RFC1918 route hint ignored, physical Wi-Fi wins.
        assert_eq!(
            select_best_local_lan_ipv4(&candidates, Some(Ipv4Addr::new(100, 64, 0, 10))),
            Some(Ipv4Addr::new(192, 168, 50, 12))
        );

        // Tie-breaker picks the default-route physical NIC when two physical NICs exist.
        let dual_nic = vec![
            LanInterfaceCandidate {
                name: "eth0".into(),
                ip: Ipv4Addr::new(192, 168, 1, 10),
                prefix_len: 24,
            },
            LanInterfaceCandidate {
                name: "wlan0".into(),
                ip: Ipv4Addr::new(192, 168, 2, 20),
                prefix_len: 24,
            },
        ];
        assert_eq!(
            select_best_local_lan_ipv4(&dual_nic, Some(Ipv4Addr::new(192, 168, 2, 20))),
            Some(Ipv4Addr::new(192, 168, 2, 20))
        );
    }

    #[test]
    fn candidate_probe_urls_include_device_xml_fallback() {
        let validated = validate_probe_target("192.168.1.44:49152").unwrap();
        assert!(
            validated
                .candidate_urls
                .iter()
                .any(|u| u.ends_with("/device.xml")),
            "expected /device.xml fallback in {:?}",
            validated.candidate_urls
        );
    }
}
