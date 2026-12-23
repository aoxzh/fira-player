// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! `fira-node` — Optional headless server for Fira Player (`NOD-01`..`NOD-04`).
//!
//! Provides:
//! - Remote HLC Sync Hub (`/api/sync/v1/*`) compatible with `fira-sync::HttpSyncChannel`
//! - 7×24 background library scanner and catalog query API (`/api/v1/scan`, `/api/v1/library/summary`, `/api/v1/items`)
//! - Adaptive hardware HLS transcoder (`/api/v1/transcode/*`) with VAAPI/QSV/NVENC/VideoToolbox/software fallback
//! - Real-time SyncPlay Watch-Together WebSocket hub (`/api/syncplay/v1/*`)

pub mod auth;
pub mod config;
pub mod routes;
pub mod scanner;
pub mod sync_hub;
pub mod syncplay;
pub mod transcode;

use crate::config::NodeConfig;
use crate::routes::{build_router, AppState};
use crate::scanner::ScanManager;
use crate::sync_hub::SyncHub;
use crate::syncplay::SyncPlayHub;
use crate::transcode::{detect_hwaccel, TranscodeManager};
use axum::Router;
use fira_core::FiraCore;
use fira_types::Result;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

/// Assemble application state and Axum router from a [`NodeConfig`].
pub async fn init_app(config: NodeConfig) -> Result<(AppState, Router)> {
    init_app_with_mode(config, false).await
}

/// Assemble application state with optional dry-run transcoder mode (for testing without FFmpeg).
pub async fn init_app_with_mode(
    config: NodeConfig,
    dry_run_transcoder: bool,
) -> Result<(AppState, Router)> {
    std::fs::create_dir_all(&config.data_dir)?;

    let core = FiraCore::open(&config.data_dir, None).await?;
    let sync_hub = Arc::new(SyncHub::open(&config.data_dir)?);
    let scanner = Arc::new(ScanManager::new(core.clone()));
    scanner
        .ensure_media_dirs_registered(&config.media_dirs)
        .await?;

    let hwaccel_caps = detect_hwaccel(&config.ffmpeg_path, config.hwaccel);
    let transcoder = if dry_run_transcoder {
        Arc::new(TranscodeManager::new_dry_run(
            &config.data_dir,
            &hwaccel_caps,
        )?)
    } else {
        Arc::new(TranscodeManager::new(
            &config.data_dir,
            &config.ffmpeg_path,
            &hwaccel_caps,
        )?)
    };

    let syncplay = Arc::new(SyncPlayHub::new());

    let state = AppState {
        config: Arc::new(config),
        started_at: Instant::now(),
        core,
        sync_hub,
        syncplay,
        scanner,
        transcoder,
        hwaccel_caps,
    };
    let router = build_router(state.clone());
    Ok((state, router))
}

/// Built-in zero-dependency HTTP `/healthz` probe for Docker `HEALTHCHECK`.
pub async fn run_healthcheck(bind: SocketAddr) -> std::result::Result<(), String> {
    let target_ip = match bind.ip() {
        IpAddr::V4(ip) if ip.is_unspecified() => IpAddr::V4(Ipv4Addr::LOCALHOST),
        IpAddr::V6(ip) if ip.is_unspecified() => IpAddr::V6(Ipv6Addr::LOCALHOST),
        other => other,
    };
    let target = SocketAddr::new(target_ip, bind.port());

    let probe = async {
        let mut stream = TcpStream::connect(target)
            .await
            .map_err(|e| format!("connect {target}: {e}"))?;
        let req = format!(
            "GET /healthz HTTP/1.1\r\nHost: localhost:{}\r\nConnection: close\r\n\r\n",
            bind.port()
        );
        stream
            .write_all(req.as_bytes())
            .await
            .map_err(|e| format!("write request: {e}"))?;
        let mut buf = [0u8; 512];
        let n = stream
            .read(&mut buf)
            .await
            .map_err(|e| format!("read response: {e}"))?;
        let resp = String::from_utf8_lossy(&buf[..n]);
        if resp.starts_with("HTTP/1.1 200") || resp.starts_with("HTTP/1.0 200") {
            Ok(())
        } else {
            Err(format!(
                "unhealthy status line: {}",
                resp.lines().next().unwrap_or("<empty>")
            ))
        }
    };

    tokio::time::timeout(Duration::from_secs(5), probe)
        .await
        .map_err(|_| "healthcheck timed out after 5s".to_string())?
}
