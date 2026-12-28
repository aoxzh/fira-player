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
//! - `FIRA_NODE_TRANSCODE_MAX_SESSIONS` (default: `4`)
//! - `FIRA_NODE_AUTO_ENRICH` (default: `true`; `true|false|1|0`)
//! - `FIRA_NODE_ENRICH_LIMIT` (default: `50`)
//! - `FIRA_NODE_AUTO_TRICKPLAY` (default: `true`; `true|false|1|0`)
//! - `FIRA_NODE_TRICKPLAY_INTERVAL_SECS` (default: `10`)
//! - `FIRA_NODE_TRICKPLAY_WIDTH` (default: `320`)
//! - `FIRA_NODE_TMDB_API_KEY` (optional TMDB key for headless enrichment; never logged)
//! - `FIRA_NODE_BANGUMI_TOKEN` (optional Bangumi token for headless enrichment; never logged)

use crate::transcode::{HwAccelKind, DEFAULT_MAX_CONCURRENT_SESSIONS};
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
/// Default maximum concurrent transcode sessions per node.
pub const DEFAULT_TRANSCODE_MAX_SESSIONS: usize = DEFAULT_MAX_CONCURRENT_SESSIONS;
/// Default maximum items auto-enriched per scan pass.
pub const DEFAULT_ENRICH_BATCH_LIMIT: u32 = 50;
/// Default interval between generated Trickplay thumbnails in seconds.
pub const DEFAULT_TRICKPLAY_INTERVAL_SECS: u32 = 10;
/// Default width (px) of generated Trickplay thumbnails.
pub const DEFAULT_TRICKPLAY_WIDTH: u32 = 320;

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
    /// Maximum concurrent active FFmpeg HLS transcode sessions allowed.
    pub transcode_max_sessions: usize,
    /// Automatically run `fira-enrich` metadata enrichment after library scans (`NOD-02`).
    pub auto_enrich: bool,
    /// Maximum number of un-enriched items processed per scan pass.
    pub enrich_batch_limit: u32,
    /// Automatically generate `.bif` Trickplay thumbnails after scans when FFmpeg is available (`NOD-02`).
    pub auto_trickplay: bool,
    /// Sampling interval (seconds) between generated Trickplay thumbnails.
    pub trickplay_interval_secs: u32,
    /// Target thumbnail width (pixels) for generated Trickplay frames.
    pub trickplay_width: u32,
    /// Optional TMDB API key / v4 Bearer token for headless enrichment (never logged).
    pub tmdb_api_key: Option<String>,
    /// Optional Bangumi access token for headless enrichment (never logged).
    pub bangumi_token: Option<String>,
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
            .field("transcode_max_sessions", &self.transcode_max_sessions)
            .field("auto_enrich", &self.auto_enrich)
            .field("enrich_batch_limit", &self.enrich_batch_limit)
            .field("auto_trickplay", &self.auto_trickplay)
            .field("trickplay_interval_secs", &self.trickplay_interval_secs)
            .field("trickplay_width", &self.trickplay_width)
            .field(
                "tmdb_api_key",
                &self.tmdb_api_key.as_ref().map(|_| "[REDACTED]"),
            )
            .field(
                "bangumi_token",
                &self.bangumi_token.as_ref().map(|_| "[REDACTED]"),
            )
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
        let mut transcode_max_sessions =
            match get_env("FIRA_NODE_TRANSCODE_MAX_SESSIONS").and_then(normalize_non_empty) {
                Some(raw) => raw.parse::<usize>().map_err(|e| {
                    format!("invalid FIRA_NODE_TRANSCODE_MAX_SESSIONS '{raw}': {e}")
                })?,
                None => DEFAULT_TRANSCODE_MAX_SESSIONS,
            };
        let mut auto_enrich = match get_env("FIRA_NODE_AUTO_ENRICH").and_then(normalize_non_empty) {
            Some(raw) => parse_bool_flag(&raw, "FIRA_NODE_AUTO_ENRICH")?,
            None => true,
        };
        let mut enrich_batch_limit =
            match get_env("FIRA_NODE_ENRICH_LIMIT").and_then(normalize_non_empty) {
                Some(raw) => raw
                    .parse::<u32>()
                    .map_err(|e| format!("invalid FIRA_NODE_ENRICH_LIMIT '{raw}': {e}"))?,
                None => DEFAULT_ENRICH_BATCH_LIMIT,
            };
        let mut auto_trickplay =
            match get_env("FIRA_NODE_AUTO_TRICKPLAY").and_then(normalize_non_empty) {
                Some(raw) => parse_bool_flag(&raw, "FIRA_NODE_AUTO_TRICKPLAY")?,
                None => true,
            };
        let mut trickplay_interval_secs =
            match get_env("FIRA_NODE_TRICKPLAY_INTERVAL_SECS").and_then(normalize_non_empty) {
                Some(raw) => raw.parse::<u32>().map_err(|e| {
                    format!("invalid FIRA_NODE_TRICKPLAY_INTERVAL_SECS '{raw}': {e}")
                })?,
                None => DEFAULT_TRICKPLAY_INTERVAL_SECS,
            };
        let mut trickplay_width =
            match get_env("FIRA_NODE_TRICKPLAY_WIDTH").and_then(normalize_non_empty) {
                Some(raw) => raw
                    .parse::<u32>()
                    .map_err(|e| format!("invalid FIRA_NODE_TRICKPLAY_WIDTH '{raw}': {e}"))?,
                None => DEFAULT_TRICKPLAY_WIDTH,
            };
        let tmdb_api_key = get_env("FIRA_NODE_TMDB_API_KEY").and_then(normalize_non_empty);
        let bangumi_token = get_env("FIRA_NODE_BANGUMI_TOKEN").and_then(normalize_non_empty);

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
                "--transcode-max-sessions" => {
                    let raw = next_value(args, &mut idx, "--transcode-max-sessions")?;
                    transcode_max_sessions = raw
                        .parse::<usize>()
                        .map_err(|e| format!("invalid --transcode-max-sessions '{raw}': {e}"))?;
                }
                "--auto-enrich" => {
                    auto_enrich = true;
                }
                "--no-auto-enrich" => {
                    auto_enrich = false;
                }
                "--enrich-limit" => {
                    let raw = next_value(args, &mut idx, "--enrich-limit")?;
                    enrich_batch_limit = raw
                        .parse::<u32>()
                        .map_err(|e| format!("invalid --enrich-limit '{raw}': {e}"))?;
                }
                "--auto-trickplay" => {
                    auto_trickplay = true;
                }
                "--no-auto-trickplay" => {
                    auto_trickplay = false;
                }
                "--trickplay-interval-secs" => {
                    let raw = next_value(args, &mut idx, "--trickplay-interval-secs")?;
                    trickplay_interval_secs = raw
                        .parse::<u32>()
                        .map_err(|e| format!("invalid --trickplay-interval-secs '{raw}': {e}"))?;
                }
                "--trickplay-width" => {
                    let raw = next_value(args, &mut idx, "--trickplay-width")?;
                    trickplay_width = raw
                        .parse::<u32>()
                        .map_err(|e| format!("invalid --trickplay-width '{raw}': {e}"))?;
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
            transcode_max_sessions: transcode_max_sessions.max(1),
            auto_enrich,
            enrich_batch_limit,
            auto_trickplay,
            trickplay_interval_secs: trickplay_interval_secs.max(1),
            trickplay_width: trickplay_width.clamp(80, 1280),
            tmdb_api_key,
            bangumi_token,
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
           --transcode-max-sessions <N>   Max concurrent transcode sessions (env: FIRA_NODE_TRANSCODE_MAX_SESSIONS, default: 4)\n\
           --auto-enrich / --no-auto-enrich       Toggle post-scan metadata enrichment (env: FIRA_NODE_AUTO_ENRICH)\n\
           --enrich-limit <N>                     Max items enriched per scan (env: FIRA_NODE_ENRICH_LIMIT)\n\
           --auto-trickplay / --no-auto-trickplay Toggle post-scan Trickplay BIF generation (env: FIRA_NODE_AUTO_TRICKPLAY)\n\
           --trickplay-interval-secs <SECS>       Trickplay thumbnail interval (env: FIRA_NODE_TRICKPLAY_INTERVAL_SECS)\n\
           --trickplay-width <PX>                 Trickplay thumbnail width (env: FIRA_NODE_TRICKPLAY_WIDTH)\n\
           --healthcheck                  Probe local /healthz and exit 0 on healthy\n\
           -h, --help                     Show this help\n\
           -V, --version                  Show version\n"
    }
}

fn parse_bool_flag(raw: &str, name: &str) -> Result<bool, String> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "1" | "true" | "yes" | "on" => Ok(true),
        "0" | "false" | "no" | "off" => Ok(false),
        other => Err(format!("invalid {name} '{other}' (expected true|false)")),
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
            ("FIRA_NODE_AUTO_ENRICH", "false"),
            ("FIRA_NODE_ENRICH_LIMIT", "25"),
            ("FIRA_NODE_AUTO_TRICKPLAY", "false"),
            ("FIRA_NODE_TRICKPLAY_INTERVAL_SECS", "15"),
            ("FIRA_NODE_TRICKPLAY_WIDTH", "480"),
            ("FIRA_NODE_TMDB_API_KEY", "secret-tmdb-key"),
            ("FIRA_NODE_BANGUMI_TOKEN", "secret-bgm-token"),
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
        assert!(!cfg.auto_enrich);
        assert_eq!(cfg.enrich_batch_limit, 25);
        assert!(!cfg.auto_trickplay);
        assert_eq!(cfg.trickplay_interval_secs, 15);
        assert_eq!(cfg.trickplay_width, 480);
        assert_eq!(cfg.tmdb_api_key.as_deref(), Some("secret-tmdb-key"));
        assert_eq!(cfg.bangumi_token.as_deref(), Some("secret-bgm-token"));

        // Ensure Debug never leaks any secret token or API key.
        let debug_str = format!("{cfg:?}");
        assert!(!debug_str.contains("super-secret-token"));
        assert!(!debug_str.contains("secret-tmdb-key"));
        assert!(!debug_str.contains("secret-bgm-token"));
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
