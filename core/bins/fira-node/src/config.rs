// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Configuration parsing from environment variables and CLI flags.
//!
//! Supported environment variables:
//! - `FIRA_NODE_BIND` (default: `0.0.0.0:4533`)
//! - `FIRA_NODE_DATA_DIR` (default: `./data`)
//! - `FIRA_NODE_MEDIA_DIRS` (comma-separated, or OS path-list separated)
//! - `FIRA_NODE_TOKEN` (optional Bearer auth token; never logged)
//! - `FIRA_NODE_FFMPEG_PATH` (default: `ffmpeg`)
//! - `FIRA_NODE_HWACCEL` (default: `auto`; `auto|vaapi|qsv|nvenc|videotoolbox|none`)
//! - `FIRA_NODE_SCAN_INTERVAL_SECS` (default: `3600`; `0` disables periodic scans)
//! - `FIRA_NODE_TRANSCODE_IDLE_SECS` (default: `300`)

use crate::transcode::HwAccelKind;
use std::fmt;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::str::FromStr;

/// Default HTTP bind address.
pub const DEFAULT_BIND: &str = "0.0.0.0:4533";
/// Default data directory.
pub const DEFAULT_DATA_DIR: &str = "./data";
/// Default FFmpeg binary name.
pub const DEFAULT_FFMPEG_PATH: &str = "ffmpeg";
/// Default periodic scan interval in seconds (1 hour).
pub const DEFAULT_SCAN_INTERVAL_SECS: u64 = 3600;
/// Default idle timeout for transcode sessions in seconds (5 minutes).
pub const DEFAULT_TRANSCODE_IDLE_SECS: u64 = 300;

/// Result of CLI argument parsing.
#[derive(Debug, PartialEq, Eq)]
pub enum CliAction {
    /// Start the HTTP server with the parsed configuration.
    Serve(NodeConfig),
    /// Perform a built-in HTTP `/healthz` check against the local bind port and exit.
    Healthcheck(SocketAddr),
    /// Print CLI help and exit cleanly.
    PrintHelp,
    /// Print binary version and exit cleanly.
    PrintVersion,
}

/// Runtime configuration for `fira-node`.
#[derive(Clone, PartialEq, Eq)]
pub struct NodeConfig {
    /// Address and port to bind the HTTP server on.
    pub bind: SocketAddr,
    /// Writable directory for SQLite library, sync logs, and transcode scratch space.
    pub data_dir: PathBuf,
    /// Media directories registered as local library sources and allowed for transcode input.
    pub media_dirs: Vec<PathBuf>,
    /// Optional Bearer token required for all endpoints except `/healthz`.
    pub token: Option<String>,
    /// Path or executable name of `ffmpeg`.
    pub ffmpeg_path: String,
    /// Preferred hardware acceleration backend (`auto`, `vaapi`, `qsv`, `nvenc`, `videotoolbox`, `none`).
    pub hwaccel: HwAccelKind,
    /// Periodic background scan interval in seconds (`0` disables periodic scans).
    pub scan_interval_secs: u64,
    /// Idle duration in seconds after which inactive HLS transcode sessions are reaped.
    pub transcode_idle_secs: u64,
}

impl fmt::Debug for NodeConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("NodeConfig")
            .field("bind", &self.bind)
            .field("data_dir", &self.data_dir)
            .field("media_dirs", &self.media_dirs)
            .field("token", &self.token.as_ref().map(|_| "[REDACTED]"))
            .field("ffmpeg_path", &self.ffmpeg_path)
            .field("hwaccel", &self.hwaccel)
            .field("scan_interval_secs", &self.scan_interval_secs)
            .field("transcode_idle_secs", &self.transcode_idle_secs)
            .finish()
    }
}

impl NodeConfig {
    /// Load configuration from process environment variables and CLI arguments.
    pub fn from_env_and_args() -> Result<CliAction, String> {
        let args: Vec<String> = std::env::args().skip(1).collect();
        Self::parse_from(&args, |key| std::env::var(key).ok())
    }

    /// Parse configuration from explicit CLI arguments and an environment lookup function.
    pub fn parse_from<F>(args: &[String], get_env: F) -> Result<CliAction, String>
    where
        F: Fn(&str) -> Option<String>,
    {
        let mut bind_str = get_env("FIRA_NODE_BIND")
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| DEFAULT_BIND.to_string());
        let mut data_dir = get_env("FIRA_NODE_DATA_DIR")
            .filter(|s| !s.trim().is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(DEFAULT_DATA_DIR));
        let mut media_dirs = get_env("FIRA_NODE_MEDIA_DIRS")
            .map(|raw| parse_media_dirs(&raw))
            .unwrap_or_default();
        let mut token = get_env("FIRA_NODE_TOKEN").and_then(normalize_non_empty);
        let mut ffmpeg_path = get_env("FIRA_NODE_FFMPEG_PATH")
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| DEFAULT_FFMPEG_PATH.to_string());
        let mut hwaccel = match get_env("FIRA_NODE_HWACCEL").and_then(normalize_non_empty) {
            Some(raw) => HwAccelKind::from_str(&raw)?,
            None => HwAccelKind::Auto,
        };
        let mut scan_interval_secs =
            match get_env("FIRA_NODE_SCAN_INTERVAL_SECS").and_then(normalize_non_empty) {
                Some(raw) => raw
                    .parse::<u64>()
                    .map_err(|e| format!("invalid FIRA_NODE_SCAN_INTERVAL_SECS '{raw}': {e}"))?,
                None => DEFAULT_SCAN_INTERVAL_SECS,
            };
        let mut transcode_idle_secs =
            match get_env("FIRA_NODE_TRANSCODE_IDLE_SECS").and_then(normalize_non_empty) {
                Some(raw) => raw
                    .parse::<u64>()
                    .map_err(|e| format!("invalid FIRA_NODE_TRANSCODE_IDLE_SECS '{raw}': {e}"))?,
                None => DEFAULT_TRANSCODE_IDLE_SECS,
            };

        let mut healthcheck = false;
        let mut idx = 0;
        while idx < args.len() {
            let arg = args[idx].as_str();
            match arg {
                "-h" | "--help" => return Ok(CliAction::PrintHelp),
                "-V" | "--version" => return Ok(CliAction::PrintVersion),
                "--healthcheck" | "healthcheck" => {
                    healthcheck = true;
                }
                "--bind" => {
                    bind_str = next_value(args, &mut idx, "--bind")?;
                }
                "--data-dir" => {
                    data_dir = PathBuf::from(next_value(args, &mut idx, "--data-dir")?);
                }
                "--media-dir" | "--media-dirs" => {
                    let val = next_value(args, &mut idx, arg)?;
                    media_dirs.extend(parse_media_dirs(&val));
                }
                "--token" => {
                    token = normalize_non_empty(next_value(args, &mut idx, "--token")?);
                }
                "--ffmpeg-path" => {
                    ffmpeg_path = next_value(args, &mut idx, "--ffmpeg-path")?;
                }
                "--hwaccel" => {
                    let raw = next_value(args, &mut idx, "--hwaccel")?;
                    hwaccel = HwAccelKind::from_str(&raw)?;
                }
                "--scan-interval-secs" => {
                    let raw = next_value(args, &mut idx, "--scan-interval-secs")?;
                    scan_interval_secs = raw
                        .parse::<u64>()
                        .map_err(|e| format!("invalid --scan-interval-secs '{raw}': {e}"))?;
                }
                "--transcode-idle-secs" => {
                    let raw = next_value(args, &mut idx, "--transcode-idle-secs")?;
                    transcode_idle_secs = raw
                        .parse::<u64>()
                        .map_err(|e| format!("invalid --transcode-idle-secs '{raw}': {e}"))?;
                }
                other => {
                    return Err(format!("unknown argument: {other}"));
                }
            }
            idx += 1;
        }

        let bind: SocketAddr = bind_str
            .parse()
            .map_err(|e| format!("invalid bind address '{bind_str}': {e}"))?;

        if healthcheck {
            return Ok(CliAction::Healthcheck(bind));
        }

        // Deduplicate media dirs preserving order.
        let mut deduped = Vec::with_capacity(media_dirs.len());
        for dir in media_dirs {
            if !deduped.contains(&dir) {
                deduped.push(dir);
            }
        }

        Ok(CliAction::Serve(Self {
            bind,
            data_dir,
            media_dirs: deduped,
            token,
            ffmpeg_path,
            hwaccel,
            scan_interval_secs,
            transcode_idle_secs,
        }))
    }

    /// Return CLI usage text.
    pub fn help_text() -> &'static str {
        "fira-node — Optional headless server for Fira Player (MPL-2.0)\n\
         \n\
         USAGE:\n\
           fira-node [OPTIONS]\n\
           fira-node --healthcheck [--bind <ADDR>]\n\
         \n\
         OPTIONS:\n\
           --bind <ADDR>                  Bind address (env: FIRA_NODE_BIND, default: 0.0.0.0:4533)\n\
           --data-dir <PATH>              Data directory (env: FIRA_NODE_DATA_DIR, default: ./data)\n\
           --media-dir <PATH>             Media directory, repeatable (env: FIRA_NODE_MEDIA_DIRS)\n\
           --token <SECRET>               Bearer auth token (env: FIRA_NODE_TOKEN)\n\
           --ffmpeg-path <PATH>           FFmpeg executable (env: FIRA_NODE_FFMPEG_PATH, default: ffmpeg)\n\
           --hwaccel <MODE>               auto|vaapi|qsv|nvenc|videotoolbox|none (env: FIRA_NODE_HWACCEL)\n\
           --scan-interval-secs <SECS>    Periodic scan interval, 0 disables (env: FIRA_NODE_SCAN_INTERVAL_SECS)\n\
           --transcode-idle-secs <SECS>   Idle transcode reaper threshold (env: FIRA_NODE_TRANSCODE_IDLE_SECS)\n\
           --healthcheck                  Probe local /healthz and exit 0 on healthy\n\
           -h, --help                     Show this help\n\
           -V, --version                  Show version\n"
    }
}

fn next_value(args: &[String], idx: &mut usize, flag: &str) -> Result<String, String> {
    *idx += 1;
    args.get(*idx)
        .cloned()
        .ok_or_else(|| format!("missing value for {flag}"))
}

fn normalize_non_empty(value: String) -> Option<String> {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

/// Split `FIRA_NODE_MEDIA_DIRS` safely across platforms.
///
/// Accepts comma-separated paths on all platforms, plus `;` on Windows and `:` on Unix
/// (while preserving Windows drive letters like `C:\media`).
pub fn parse_media_dirs(raw: &str) -> Vec<PathBuf> {
    let mut out = Vec::new();
    for segment in raw.split(',') {
        let segment = segment.trim();
        if segment.is_empty() {
            continue;
        }
        #[cfg(windows)]
        let parts = segment.split(';');
        #[cfg(not(windows))]
        let parts = segment.split(':');

        for part in parts {
            let trimmed = part.trim();
            if !trimmed.is_empty() {
                out.push(PathBuf::from(trimmed));
            }
        }
    }
    out
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    #[test]
    fn parses_defaults_and_env_overrides() {
        let env: HashMap<&str, &str> = HashMap::from([
            ("FIRA_NODE_BIND", "127.0.0.1:4600"),
            ("FIRA_NODE_DATA_DIR", "/var/lib/fira"),
            ("FIRA_NODE_MEDIA_DIRS", "/media/movies,/media/tv"),
            ("FIRA_NODE_TOKEN", "super-secret-token"),
            ("FIRA_NODE_FFMPEG_PATH", "/usr/bin/ffmpeg"),
            ("FIRA_NODE_HWACCEL", "vaapi"),
            ("FIRA_NODE_SCAN_INTERVAL_SECS", "900"),
        ]);
        let action = NodeConfig::parse_from(&[], |k| env.get(k).map(|v| (*v).to_string())).unwrap();
        let CliAction::Serve(cfg) = action else {
            panic!("expected Serve action");
        };
        assert_eq!(cfg.bind.to_string(), "127.0.0.1:4600");
        assert_eq!(cfg.data_dir, PathBuf::from("/var/lib/fira"));
        assert_eq!(
            cfg.media_dirs,
            vec![PathBuf::from("/media/movies"), PathBuf::from("/media/tv")]
        );
        assert_eq!(cfg.token.as_deref(), Some("super-secret-token"));
        assert_eq!(cfg.ffmpeg_path, "/usr/bin/ffmpeg");
        assert_eq!(cfg.hwaccel, HwAccelKind::Vaapi);
        assert_eq!(cfg.scan_interval_secs, 900);

        // Ensure Debug never leaks the secret token.
        let debug_str = format!("{cfg:?}");
        assert!(!debug_str.contains("super-secret-token"));
        assert!(debug_str.contains("[REDACTED]"));
    }

    #[test]
    fn cli_flags_override_env() {
        let args: Vec<String> = vec![
            "--bind".into(),
            "127.0.0.1:5000".into(),
            "--hwaccel".into(),
            "nvenc".into(),
            "--scan-interval-secs".into(),
            "0".into(),
        ];
        let action = NodeConfig::parse_from(&args, |k| match k {
            "FIRA_NODE_BIND" => Some("0.0.0.0:4533".into()),
            "FIRA_NODE_HWACCEL" => Some("qsv".into()),
            _ => None,
        })
        .unwrap();
        let CliAction::Serve(cfg) = action else {
            panic!("expected Serve action");
        };
        assert_eq!(cfg.bind.to_string(), "127.0.0.1:5000");
        assert_eq!(cfg.hwaccel, HwAccelKind::Nvenc);
        assert_eq!(cfg.scan_interval_secs, 0);
    }

    #[test]
    fn parses_healthcheck_flag() {
        let args = vec![
            "--healthcheck".into(),
            "--bind".into(),
            "0.0.0.0:4533".into(),
        ];
        let action = NodeConfig::parse_from(&args, |_| None).unwrap();
        assert_eq!(
            action,
            CliAction::Healthcheck("0.0.0.0:4533".parse().unwrap())
        );
    }
}
