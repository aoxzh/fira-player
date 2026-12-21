// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 局域网发现：用 mDNS / DNS-SD 广播本机并浏览其他 Fira Player。
//!
//! 服务类型是 [`protocol::SERVICE_TYPE`]（`_fira._tcp.local.`）。实例名用设备 ID（每台机器唯一），
//! 人看的名字放在 TXT 里（`id` / `name` / `platform`）。收到的服务直接喂给
//! [`ConnectHub::upsert_device`](super::ConnectHub::upsert_device)。
//!
//! mDNS 起不来（没有网卡、5353 端口被占）不算致命错误：调用方记一条日志，控制通道与手动
//! 按 IP:端口添加照常可用。

use super::protocol;
use super::{ConnectHub, ConnectSettings, Discovered};
use fira_types::{ErrorCode, FiraError, Result};
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use std::sync::{Arc, Mutex, Weak};

const TXT_ID: &str = "id";
const TXT_NAME: &str = "name";
const TXT_PLATFORM: &str = "platform";

/// 广播 + 浏览的运行句柄。
pub(crate) struct MdnsHandle {
    daemon: ServiceDaemon,
    fullname: Mutex<Option<String>>,
    browse_task: Option<tokio::task::JoinHandle<()>>,
}

/// 开始浏览局域网里的 Fira Player，并按 `settings` 决定是否广播本机。
pub(crate) fn start(
    hub: &Arc<ConnectHub>,
    port: u16,
    settings: &ConnectSettings,
) -> Result<MdnsHandle> {
    let daemon = ServiceDaemon::new()
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("mDNS daemon unavailable: {e}")))?;
    let events = match daemon.browse(protocol::SERVICE_TYPE) {
        Ok(events) => events,
        Err(e) => {
            let _ = daemon.shutdown();
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("mDNS browse failed: {e}"),
            ));
        }
    };
    let mut handle = MdnsHandle {
        daemon,
        fullname: Mutex::new(None),
        browse_task: None,
    };
    if settings.allow_control {
        if let Err(e) = handle.advertise(hub, port, settings) {
            handle.shutdown();
            return Err(e);
        }
    }
    handle.browse_task = Some(tokio::spawn(browse(events, Arc::downgrade(hub))));
    tracing::debug!(target: "fira_connect::mdns", port, "mDNS started");
    Ok(handle)
}

impl MdnsHandle {
    /// 设置变了：改名 / 改端口重新广播；关掉允许控制就停止广播（继续浏览）。
    pub(crate) fn update(&self, hub: &Arc<ConnectHub>, port: u16, settings: &ConnectSettings) {
        if !settings.allow_control {
            self.stop_advertising();
            return;
        }
        if let Err(e) = self.advertise(hub, port, settings) {
            tracing::warn!(target: "fira_connect::mdns", error = %e, "cannot re-advertise over mDNS");
        }
    }

    pub(crate) fn shutdown(mut self) {
        if let Some(task) = self.browse_task.take() {
            task.abort();
        }
        let _ = self.daemon.stop_browse(protocol::SERVICE_TYPE);
        if let Some(fullname) = self.fullname.lock().ok().and_then(|mut f| f.take()) {
            let _ = self.daemon.unregister(&fullname);
        }
        let _ = self.daemon.shutdown();
    }

    fn advertise(&self, hub: &ConnectHub, port: u16, settings: &ConnectSettings) -> Result<()> {
        let info = service_info(hub.device_id(), hub.platform(), port, settings)?;
        let fullname = info.get_fullname().to_string();
        self.daemon.register(info).map_err(|e| {
            FiraError::new(ErrorCode::Network, format!("mDNS register failed: {e}"))
        })?;
        if let Ok(mut current) = self.fullname.lock() {
            *current = Some(fullname);
        }
        tracing::info!(target: "fira_connect::mdns", port, name = %settings.device_name, "advertising over mDNS");
        Ok(())
    }

    fn stop_advertising(&self) {
        let fullname = self.fullname.lock().ok().and_then(|mut f| f.take());
        let Some(fullname) = fullname else { return };
        let _ = self.daemon.unregister(&fullname);
        tracing::info!(target: "fira_connect::mdns", "stopped advertising over mDNS");
    }
}

fn service_info(
    device_id: &str,
    platform: &str,
    port: u16,
    settings: &ConnectSettings,
) -> Result<ServiceInfo> {
    let instance = device_id;
    let hostname = format!("{instance}.local.");
    let properties = [
        (TXT_ID, instance),
        (TXT_NAME, settings.device_name.as_str()),
        (TXT_PLATFORM, platform),
    ];
    let info = ServiceInfo::new(
        protocol::SERVICE_TYPE,
        instance,
        &hostname,
        "",
        port,
        &properties[..],
    )
    .map_err(|e| FiraError::new(ErrorCode::Network, format!("cannot build mDNS record: {e}")))?;
    Ok(info.enable_addr_auto())
}

async fn browse(events: mdns_sd::Receiver<ServiceEvent>, hub: Weak<ConnectHub>) {
    while let Ok(event) = events.recv_async().await {
        let Some(hub) = hub.upgrade() else { return };
        match event {
            ServiceEvent::ServiceResolved(info) => {
                if let Some(d) = discovered_from_info(&info, hub.device_id()) {
                    hub.upsert_device(d);
                }
            }
            ServiceEvent::ServiceRemoved(_, fullname) => {
                hub.remove_device_by_fullname(&fullname);
            }
            _ => {}
        }
    }
    tracing::debug!(target: "fira_connect::mdns", "mDNS browse ended");
}

fn discovered_from_info(info: &ServiceInfo, self_id: &str) -> Option<Discovered> {
    let device_id = info
        .get_property_val_str(TXT_ID)
        .map(str::trim)
        .filter(|id| !id.is_empty())?
        .to_string();
    if device_id == self_id {
        return None;
    }
    let port = info.get_port();
    if port == 0 {
        return None;
    }
    let host = crate::discovery::pick_address(info.get_addresses().iter().copied())?;
    let name = info
        .get_property_val_str(TXT_NAME)
        .map(str::trim)
        .filter(|n| !n.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| device_id.clone());
    let platform = info
        .get_property_val_str(TXT_PLATFORM)
        .unwrap_or_default()
        .to_string();
    Some(Discovered {
        device_id,
        name,
        platform,
        host,
        port,
        fullname: info.get_fullname().to_string(),
    })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    fn info(id: &str, name: &str) -> ServiceInfo {
        ServiceInfo::new(
            protocol::SERVICE_TYPE,
            "instance",
            "instance.local.",
            "192.168.1.7",
            47655,
            &[(TXT_ID, id), (TXT_NAME, name), (TXT_PLATFORM, "windows")][..],
        )
        .unwrap()
    }

    #[test]
    fn resolves_a_peer_from_txt_records() {
        let d = discovered_from_info(&info("device-a", "客厅"), "device-self").expect("peer");
        assert_eq!(d.device_id, "device-a");
        assert_eq!(d.name, "客厅");
        assert_eq!(d.platform, "windows");
        assert_eq!(d.host, "192.168.1.7");
        assert_eq!(d.port, 47655);
        assert_eq!(d.fullname, "instance._fira._tcp.local.");
    }

    #[test]
    fn ignores_this_device_and_records_without_an_id() {
        assert!(discovered_from_info(&info("device-self", "这里"), "device-self").is_none());
        let anonymous = ServiceInfo::new(
            protocol::SERVICE_TYPE,
            "other",
            "other.local.",
            "192.168.1.8",
            1234,
            None,
        )
        .unwrap();
        assert!(discovered_from_info(&anonymous, "device-self").is_none());
    }

    #[test]
    fn name_falls_back_to_the_device_id() {
        let unnamed = ServiceInfo::new(
            protocol::SERVICE_TYPE,
            "other",
            "other.local.",
            "192.168.1.8",
            1234,
            &[(TXT_ID, "device-b")][..],
        )
        .unwrap();
        let d = discovered_from_info(&unnamed, "device-self").expect("peer");
        assert_eq!(d.name, "device-b");
        assert!(d.platform.is_empty());
    }
}
