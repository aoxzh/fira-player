// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Home / Away 网络环境判定与多地址故障转移排序（复用自 Lekis SRC-14）。

use std::net::{IpAddr, Ipv4Addr};

/// 家庭 Wi-Fi SSID 列表设置键（逗号 / 分号 / 换行分隔）。
pub const SETTING_HOME_SSIDS: &str = "network.home_ssids";
/// 手动强制「外出模式」开关设置键（`"true"` / `"false"`）。
pub const SETTING_MANUAL_AWAY: &str = "network.manual_away";

/// 底层网络连接类型（区分 Wi-Fi / 有线 / 蜂窝移动网络 / 离线 / 未知）。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum NetworkConnectionType {
    /// 未上报或无法识别。
    #[default]
    Unknown,
    /// Wi-Fi 无线局域网。
    Wifi,
    /// 有线以太网。
    Ethernet,
    /// 蜂窝移动网络（4G / 5G 等）。
    Cellular,
    /// 无网络连接。
    Offline,
}

impl NetworkConnectionType {
    /// 从字符串解析连接类型（不区分大小写）。
    pub fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "wifi" | "wi-fi" | "wlan" => Self::Wifi,
            "ethernet" | "lan" | "wired" => Self::Ethernet,
            "cellular" | "mobile" | "wwan" | "4g" | "5g" => Self::Cellular,
            "offline" | "none" => Self::Offline,
            _ => Self::Unknown,
        }
    }

    /// 转为稳定 wire 字符串。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Unknown => "unknown",
            Self::Wifi => "wifi",
            Self::Ethernet => "ethernet",
            Self::Cellular => "cellular",
            Self::Offline => "offline",
        }
    }

    /// 是否明确处于蜂窝移动网络。
    pub fn is_cellular(self) -> bool {
        matches!(self, Self::Cellular)
    }

    /// 是否明确处于 Wi-Fi / 有线非蜂窝网络。
    pub fn is_wifi_or_ethernet(self) -> bool {
        matches!(self, Self::Wifi | Self::Ethernet)
    }
}

/// 平台注入的精细网络与电量状态。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct NetworkEnvironment {
    /// 基础连接是否处于移动网络 / 在外。
    pub away: bool,
    /// 当前是否计费网络（蜂窝或计费热点）。
    pub metered: bool,
    /// 设备是否处于低电量且未充电状态。
    pub low_battery: bool,
    /// 当前连接的 Wi-Fi SSID（拿不到或非 Wi-Fi 时为 `None`）。
    pub current_ssid: Option<String>,
    /// 底层连接类型（Wi-Fi / 有线 / 蜂窝 / 离线 / 未知）。
    pub connection_type: NetworkConnectionType,
}

impl NetworkEnvironment {
    /// 当前网络是否触发「仅 Wi-Fi 离线下载」拦截（蜂窝网络或计费连接）。
    pub fn is_cellular_or_metered(&self) -> bool {
        self.metered || self.connection_type.is_cellular()
    }
}

/// 暴露给 UI 的网络故障转移状态快照。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct NetworkStatus {
    /// 综合判定结果：`true` 表示当前处于外出网络，优先走公网 / Tailscale / 备用地址。
    pub is_away: bool,
    /// 用户是否手动强制开启了外出模式。
    pub manual_away: bool,
    /// 当前检测到的 Wi-Fi SSID（若有）。
    pub current_ssid: Option<String>,
    /// 用户配置的家庭 Wi-Fi SSID 列表原文。
    pub home_ssids: String,
}

/// 结合用户配置的家庭 SSID 列表，综合判定当前是否属于「在外」网络。
///
/// - 移动网络（`env.away == true` 或 `env.connection_type == Cellular`）直接判定为在外；
/// - 若用户配置了非空 `home_ssids` 且当前能拿到 `current_ssid`，则仅当 SSID 命中列表
///   （不区分大小写、去首尾引号）才视作在家；
/// - 其余情况（未配置 SSID 列表或有线 / 无 SSID）沿用 `env.away`。
pub fn evaluate_network_away(env: &NetworkEnvironment, home_ssids_raw: Option<&str>) -> bool {
    if env.away || env.connection_type.is_cellular() {
        return true;
    }
    let Some(raw) = home_ssids_raw else {
        return false;
    };
    let configured: Vec<String> = raw
        .split([',', ';', '\n', '\r'])
        .map(|s| s.trim().trim_matches('"').to_lowercase())
        .filter(|s| !s.is_empty())
        .collect();
    if configured.is_empty() {
        return false;
    }
    let Some(ssid) = env
        .current_ssid
        .as_deref()
        .map(|s| s.trim().trim_matches('"').to_lowercase())
        .filter(|s| !s.is_empty() && s != "<unknown ssid>")
    else {
        return false;
    };
    !configured.iter().any(|home| home == &ssid)
}

/// 根据当前是否处于外出网络，为多地址源重排尝试顺序。
///
/// - 在家：保持用户配置顺序（通常内网地址在第一位）。
/// - 在外：将非局域网地址（公网域名、HTTPS 反代、Tailscale `100.64.0.0/10` 等）
///   排在局域网地址（RFC1918 / `.local` / 链路本地）之前，避免先等内网超时。
pub fn order_addresses_for_network(addresses: &[String], is_away: bool) -> Vec<String> {
    if !is_away || addresses.len() <= 1 {
        return addresses.to_vec();
    }
    let mut remote = Vec::with_capacity(addresses.len());
    let mut lan = Vec::with_capacity(addresses.len());
    for addr in addresses {
        if is_lan_address(addr) {
            lan.push(addr.clone());
        } else {
            remote.push(addr.clone());
        }
    }
    if remote.is_empty() || lan.is_empty() {
        return addresses.to_vec();
    }
    remote.extend(lan);
    remote
}

/// 判断多地址源是否配置了至少一个非局域网地址（公网域名、HTTPS 反代或 Tailscale `100.64.0.0/10`）。
pub fn has_remote_address(addresses: &[String]) -> bool {
    addresses
        .iter()
        .any(|addr| !addr.trim().is_empty() && !is_lan_address(addr))
}

fn is_lan_address(raw: &str) -> bool {
    let trimmed = raw.trim();
    let host = extract_host(trimmed);
    if host.is_empty() {
        return false;
    }
    let lower = host.to_ascii_lowercase();
    if lower == "localhost" || lower.ends_with(".local") || lower.ends_with(".lan") {
        return true;
    }
    if let Ok(ip) = lower.parse::<IpAddr>() {
        return match ip {
            IpAddr::V4(v4) => is_lan_ipv4(v4),
            IpAddr::V6(v6) => {
                v6.is_loopback()
                    || (v6.segments()[0] & 0xfe00) == 0xfc00
                    || (v6.segments()[0] & 0xffc0) == 0xfe80
            }
        };
    }
    !lower.contains('.')
}

fn is_lan_ipv4(ip: Ipv4Addr) -> bool {
    ip.is_private() || ip.is_loopback() || ip.is_link_local()
}

fn extract_host(raw: &str) -> &str {
    let without_scheme = raw.split_once("://").map(|(_, rest)| rest).unwrap_or(raw);
    let authority = without_scheme.split('/').next().unwrap_or(without_scheme);
    let host_port = authority
        .rsplit_once('@')
        .map(|(_, hp)| hp)
        .unwrap_or(authority);
    if let Some(rest) = host_port.strip_prefix('[') {
        rest.split(']').next().unwrap_or("")
    } else {
        host_port.split(':').next().unwrap_or(host_port)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn evaluate_network_away_respects_home_ssids() {
        let cafe = NetworkEnvironment {
            away: false,
            metered: false,
            low_battery: false,
            current_ssid: Some("\"Starbucks-WiFi\"".into()),
            connection_type: NetworkConnectionType::Wifi,
        };
        assert!(!evaluate_network_away(&cafe, None));
        assert!(evaluate_network_away(&cafe, Some("Home5G, Home2.4G")));

        let home = NetworkEnvironment {
            current_ssid: Some("home5g".into()),
            ..cafe
        };
        assert!(!evaluate_network_away(&home, Some("Home5G, Home2.4G")));

        let cellular = NetworkEnvironment {
            away: true,
            current_ssid: Some("home5g".into()),
            connection_type: NetworkConnectionType::Cellular,
            ..home.clone()
        };
        assert!(evaluate_network_away(&cellular, Some("Home5G")));

        let cellular_by_type = NetworkEnvironment {
            away: false,
            metered: false,
            low_battery: false,
            current_ssid: None,
            connection_type: NetworkConnectionType::Cellular,
        };
        assert!(evaluate_network_away(&cellular_by_type, Some("Home5G")));
        assert!(cellular_by_type.is_cellular_or_metered());

        let metered_wifi = NetworkEnvironment {
            away: false,
            metered: true,
            low_battery: false,
            current_ssid: Some("PhoneHotspot".into()),
            connection_type: NetworkConnectionType::Wifi,
        };
        assert!(metered_wifi.is_cellular_or_metered());

        let unmetered_eth = NetworkEnvironment {
            away: false,
            metered: false,
            low_battery: false,
            current_ssid: None,
            connection_type: NetworkConnectionType::Ethernet,
        };
        assert!(!unmetered_eth.is_cellular_or_metered());
    }

    #[test]
    fn order_addresses_prefers_remote_and_tailscale_when_away() {
        let addrs = vec![
            "smb://192.168.1.10/movies".to_string(),
            "https://nas.example.com/dav".to_string(),
            "smb://100.90.12.3/movies".to_string(),
        ];
        assert_eq!(order_addresses_for_network(&addrs, false), addrs);
        assert_eq!(
            order_addresses_for_network(&addrs, true),
            vec![
                "https://nas.example.com/dav".to_string(),
                "smb://100.90.12.3/movies".to_string(),
                "smb://192.168.1.10/movies".to_string(),
            ]
        );
    }
}
