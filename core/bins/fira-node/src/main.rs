// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! `fira-node` binary entry point.

use fira_node::config::{CliAction, NodeConfig};
use fira_node::syncplay::DEFAULT_ROOM_IDLE_SECS;
use fira_node::{init_app, run_healthcheck};
use std::process::ExitCode;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::sync::watch;
use tracing::{error, info, warn};
use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> ExitCode {
    let action = match NodeConfig::from_env_and_args() {
        Ok(action) => action,
        Err(err) => {
            eprintln!("fira-node: {err}\n\n{}", NodeConfig::help_text());
            return ExitCode::from(2);
        }
    };

    match action {
        CliAction::PrintHelp => {
            print!("{}", NodeConfig::help_text());
            return ExitCode::SUCCESS;
        }
        CliAction::PrintVersion => {
            println!("fira-node {}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        CliAction::Healthcheck(bind) => {
            return match run_healthcheck(bind).await {
                Ok(()) => ExitCode::SUCCESS,
                Err(err) => {
                    eprintln!("healthcheck failed: {err}");
                    ExitCode::FAILURE
                }
            };
        }
        CliAction::Serve(config) => {
            init_logging();
            if let Err(err) = serve(config).await {
                error!(error = %err, "fira-node terminated with error");
                return ExitCode::FAILURE;
            }
            ExitCode::SUCCESS
        }
    }
}

fn init_logging() {
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| EnvFilter::new("fira_node=info,fira_core=info,warn"));
    tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_target(true)
        .init();
}

async fn serve(config: NodeConfig) -> std::result::Result<(), Box<dyn std::error::Error>> {
    let bind = config.bind;
    let scan_interval_secs = config.scan_interval_secs;
    let transcode_idle_secs = config.transcode_idle_secs;

    if config.token.is_none() {
        warn!("FIRA_NODE_TOKEN is not set; HTTP API authentication is disabled");
    }

    let (state, router) = init_app(config).await?;
    info!(
        version = env!("CARGO_PKG_VERSION"),
        %bind,
        hwaccel = state.hwaccel_caps.active.as_str(),
        ffmpeg_available = state.hwaccel_caps.ffmpeg_available,
        auth_enabled = state.config.token.is_some(),
        "starting fira-node"
    );

    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let scan_handle = state
        .scanner
        .spawn_background_scheduler(scan_interval_secs, shutdown_rx.clone());
    let reaper_handle = state.transcoder.spawn_reaper(
        Duration::from_secs(transcode_idle_secs),
        shutdown_rx.clone(),
    );
    let syncplay_reaper_handle = state
        .syncplay
        .spawn_reaper(Duration::from_secs(DEFAULT_ROOM_IDLE_SECS), shutdown_rx);

    let listener = TcpListener::bind(bind).await?;
    info!(local_addr = %listener.local_addr()?, "fira-node listening");

    axum::serve(
        listener,
        router.into_make_service_with_connect_info::<std::net::SocketAddr>(),
    )
    .with_graceful_shutdown(shutdown_signal())
    .await?;

    info!("shutdown signal received, draining background tasks");
    let _ = shutdown_tx.send(true);
    state.transcoder.shutdown_all().await;
    if let Some(handle) = scan_handle {
        let _ = handle.await;
    }
    let _ = reaper_handle.await;
    let _ = syncplay_reaper_handle.await;

    info!("fira-node stopped cleanly");
    Ok(())
}

async fn shutdown_signal() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };

    #[cfg(unix)]
    let terminate = async {
        if let Ok(mut sig) =
            tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())
        {
            sig.recv().await;
        }
    };

    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();

    tokio::select! {
        _ = ctrl_c => {}
        _ = terminate => {}
    }
}
