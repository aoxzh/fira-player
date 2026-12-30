// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Adaptive Hardware HLS Transcoder (`NOD-03`).
//!
//! Invokes the host `ffmpeg` binary as an external subprocess (zero static/GPL linking)
//! with hardware acceleration support for VAAPI, Intel QSV, NVIDIA NVENC, Apple
//! VideoToolbox, and software fallback.

use crate::auth::percent_encode_query_value;
use fira_types::{ErrorCode, FiraError, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fmt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::str::FromStr;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::io::AsyncReadExt;
use tokio::process::{Child, Command};
use tokio::sync::{watch, Mutex};
use tracing::{info, warn};

/// Default Linux DRM render node used by VAAPI and QSV.
pub const DEFAULT_RENDER_DEVICE: &str = "/dev/dri/renderD128";
/// Default HLS segment duration in seconds.
pub const DEFAULT_HLS_SEGMENT_SECS: u32 = 4;
/// Default maximum concurrent FFmpeg transcode sessions allowed on a single node.
pub const DEFAULT_MAX_CONCURRENT_SESSIONS: usize = 4;
/// Default time to wait during session creation for FFmpeg to produce the initial `index.m3u8`.
pub const DEFAULT_STARTUP_READY_TIMEOUT: Duration = Duration::from_secs(5);
/// Polling interval while waiting for initial HLS playlist readiness.
const STARTUP_POLL_INTERVAL: Duration = Duration::from_millis(50);
/// Maximum FFmpeg stderr bytes retained per session for diagnostics (prevents unbounded growth).
const MAX_STDERR_CAPTURE_BYTES: usize = 8 * 1024;
/// Maximum time to wait for a terminated FFmpeg child process to exit before removing its temp dir.
const CHILD_EXIT_WAIT_TIMEOUT: Duration = Duration::from_secs(3);

/// HLS container segment format (`mpegts` default, or `fmp4` for zero-CDN MSE browsers).
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HlsSegmentFormat {
    /// Classic MPEG-TS `.ts` segments (widest player compatibility).
    #[default]
    Ts,
    /// Fragmented MP4 `init.mp4` + `.m4s` segments (playable directly via browser MSE).
    Fmp4,
}

impl HlsSegmentFormat {
    /// Stable lowercase identifier.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Ts => "ts",
            Self::Fmp4 => "fmp4",
        }
    }
}

impl FromStr for HlsSegmentFormat {
    type Err = String;

    fn from_str(s: &str) -> std::result::Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "" | "ts" | "mpegts" => Ok(Self::Ts),
            "fmp4" | "m4s" | "mp4" => Ok(Self::Fmp4),
            other => Err(format!(
                "unsupported segment_format '{other}' (expected ts|fmp4)"
            )),
        }
    }
}

/// Supported hardware acceleration backends.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HwAccelKind {
    /// Automatically detect best available hardware encoder on startup.
    #[default]
    Auto,
    /// Linux VA-API (Intel/AMD iGPU via `/dev/dri/renderD128`).
    Vaapi,
    /// Intel Quick Sync Video (`h264_qsv`).
    Qsv,
    /// NVIDIA NVENC (`h264_nvenc`).
    Nvenc,
    /// Apple VideoToolbox (`h264_videotoolbox`).
    VideoToolbox,
    /// Pure software transcoding fallback.
    None,
}

impl HwAccelKind {
    /// Stable lowercase identifier.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Vaapi => "vaapi",
            Self::Qsv => "qsv",
            Self::Nvenc => "nvenc",
            Self::VideoToolbox => "videotoolbox",
            Self::None => "none",
        }
    }
}

impl fmt::Display for HwAccelKind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for HwAccelKind {
    type Err = String;

    fn from_str(s: &str) -> std::result::Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "auto" => Ok(Self::Auto),
            "vaapi" => Ok(Self::Vaapi),
            "qsv" => Ok(Self::Qsv),
            "nvenc" | "cuda" => Ok(Self::Nvenc),
            "videotoolbox" | "vt" => Ok(Self::VideoToolbox),
            "none" | "sw" | "software" | "cpu" => Ok(Self::None),
            other => Err(format!(
                "unsupported hwaccel mode '{other}' (expected auto|vaapi|qsv|nvenc|videotoolbox|none)"
            )),
        }
    }
}

/// Hardware acceleration capability probe snapshot reported in `/api/v1/info`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HwAccelCapabilities {
    /// User-configured preference.
    pub configured: HwAccelKind,
    /// Resolved active acceleration backend.
    pub active: HwAccelKind,
    /// Whether the configured `ffmpeg` binary responded to `-encoders`.
    pub ffmpeg_available: bool,
    /// Relevant H.264 encoders advertised by host FFmpeg.
    pub detected_encoders: Vec<String>,
    /// Selected software fallback encoder name (`libopenh264` or `libx264`).
    pub software_encoder: String,
}

/// Adaptive HLS quality presets.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QualityPreset {
    /// 480p mobile-friendly stream (~1.5 Mbps).
    #[serde(rename = "480p")]
    P480,
    /// 720p HD stream (~4 Mbps).
    #[default]
    #[serde(rename = "720p")]
    P720,
    /// 1080p Full HD stream (~8 Mbps).
    #[serde(rename = "1080p")]
    P1080,
    /// Video stream copy (remux to HLS without re-encoding video).
    #[serde(rename = "original")]
    Original,
}

impl QualityPreset {
    /// Stable preset string.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::P480 => "480p",
            Self::P720 => "720p",
            Self::P1080 => "1080p",
            Self::Original => "original",
        }
    }

    /// Target maximum video height in pixels (`None` for original remux).
    pub fn max_height(self) -> Option<u32> {
        match self {
            Self::P480 => Some(480),
            Self::P720 => Some(720),
            Self::P1080 => Some(1080),
            Self::Original => None,
        }
    }

    /// Target video bitrate in kbps (`None` for original remux).
    pub fn video_bitrate_kbps(self) -> Option<u32> {
        match self {
            Self::P480 => Some(1_500),
            Self::P720 => Some(4_000),
            Self::P1080 => Some(8_000),
            Self::Original => None,
        }
    }

    /// Maximum video bitrate in kbps.
    pub fn maxrate_kbps(self) -> Option<u32> {
        match self {
            Self::P480 => Some(2_000),
            Self::P720 => Some(5_000),
            Self::P1080 => Some(10_000),
            Self::Original => None,
        }
    }

    /// VBV buffer size in kbps.
    pub fn bufsize_kbps(self) -> Option<u32> {
        match self {
            Self::P480 => Some(4_000),
            Self::P720 => Some(10_000),
            Self::P1080 => Some(20_000),
            Self::Original => None,
        }
    }

    /// Target AAC audio bitrate in kbps.
    pub fn audio_bitrate_kbps(self) -> u32 {
        match self {
            Self::P480 => 128,
            Self::P720 => 192,
            Self::P1080 => 256,
            Self::Original => 192,
        }
    }

    /// Advertised HLS master playlist bandwidth in bps.
    pub fn advertised_bandwidth_bps(self) -> u64 {
        match self {
            Self::P480 => 1_750_000,
            Self::P720 => 4_500_000,
            Self::P1080 => 8_500_000,
            Self::Original => 20_000_000,
        }
    }

    /// Resolution hint for `#EXT-X-STREAM-INF` (`None` for original remux).
    pub fn resolution_hint(self) -> Option<&'static str> {
        match self {
            Self::P480 => Some("854x480"),
            Self::P720 => Some("1280x720"),
            Self::P1080 => Some("1920x1080"),
            Self::Original => None,
        }
    }
}

impl FromStr for QualityPreset {
    type Err = String;

    fn from_str(s: &str) -> std::result::Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "480p" | "480" => Ok(Self::P480),
            "720p" | "720" => Ok(Self::P720),
            "1080p" | "1080" => Ok(Self::P1080),
            "original" | "remux" | "copy" => Ok(Self::Original),
            other => Err(format!(
                "unsupported quality preset '{other}' (expected 480p|720p|1080p|original)"
            )),
        }
    }
}

/// Complete specification for building an FFmpeg HLS command.
#[derive(Debug, Clone)]
pub struct TranscodeJobSpec {
    /// Local filesystem path or internal loopback URL passed to `-i`.
    pub input: String,
    /// Dedicated per-session output directory.
    pub output_dir: PathBuf,
    /// Requested quality preset.
    pub preset: QualityPreset,
    /// Resolved hardware acceleration backend (`Auto` is treated as `None`).
    pub hwaccel: HwAccelKind,
    /// Software H.264 encoder used when `hwaccel` is `None`.
    pub software_encoder: String,
    /// DRM render device path for VAAPI / QSV (defaults to `/dev/dri/renderD128`).
    pub render_device: String,
    /// Optional start offset in seconds.
    pub start_secs: Option<f64>,
    /// HLS segment duration in seconds.
    pub segment_secs: u32,
    /// HLS segment container format (`ts` default, or `fmp4`).
    pub segment_format: HlsSegmentFormat,
}

/// Pure function selecting active hwaccel and software encoder from probed host info.
pub fn select_hwaccel_from_probe(
    preferred: HwAccelKind,
    detected_encoders: &[String],
    has_dri_device: bool,
    has_nvidia_device: bool,
    target_os: &str,
) -> (HwAccelKind, String) {
    let has_enc = |name: &str| detected_encoders.iter().any(|e| e == name);

    // Prefer BSD-2-Clause `libopenh264` when available on LGPL FFmpeg builds,
    // otherwise use host `libx264`.
    let software_encoder = if has_enc("libopenh264") {
        "libopenh264".to_string()
    } else if has_enc("libx264") {
        "libx264".to_string()
    } else {
        "libopenh264".to_string()
    };

    let active = match preferred {
        HwAccelKind::None => HwAccelKind::None,
        HwAccelKind::Vaapi => HwAccelKind::Vaapi,
        HwAccelKind::Qsv => HwAccelKind::Qsv,
        HwAccelKind::Nvenc => HwAccelKind::Nvenc,
        HwAccelKind::VideoToolbox => HwAccelKind::VideoToolbox,
        HwAccelKind::Auto => match target_os {
            "macos" => {
                if has_enc("h264_videotoolbox") {
                    HwAccelKind::VideoToolbox
                } else {
                    HwAccelKind::None
                }
            }
            "linux" => {
                if has_nvidia_device && has_enc("h264_nvenc") {
                    HwAccelKind::Nvenc
                } else if has_dri_device && has_enc("h264_qsv") {
                    HwAccelKind::Qsv
                } else if has_dri_device && has_enc("h264_vaapi") {
                    HwAccelKind::Vaapi
                } else {
                    HwAccelKind::None
                }
            }
            _ => HwAccelKind::None,
        },
    };

    (active, software_encoder)
}

/// Probe host `ffmpeg` for available hardware and software H.264 encoders.
pub fn detect_hwaccel(ffmpeg_path: &str, preferred: HwAccelKind) -> HwAccelCapabilities {
    let output = std::process::Command::new(ffmpeg_path)
        .args(["-hide_banner", "-encoders"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output();

    let (ffmpeg_available, detected_encoders) = match output {
        Ok(out) if out.status.success() => {
            let text = String::from_utf8_lossy(&out.stdout);
            let interesting = [
                "h264_vaapi",
                "h264_qsv",
                "h264_nvenc",
                "h264_videotoolbox",
                "libopenh264",
                "libx264",
            ];
            let found: Vec<String> = interesting
                .iter()
                .filter(|enc| {
                    text.lines()
                        .any(|line| line.split_whitespace().nth(1) == Some(**enc))
                })
                .map(|s| (*s).to_string())
                .collect();
            (true, found)
        }
        _ => (false, Vec::new()),
    };

    let has_dri = Path::new(DEFAULT_RENDER_DEVICE).exists();
    let has_nvidia = Path::new("/dev/nvidia0").exists() || Path::new("/dev/nvidiactl").exists();

    let (active, software_encoder) = select_hwaccel_from_probe(
        preferred,
        &detected_encoders,
        has_dri,
        has_nvidia,
        std::env::consts::OS,
    );

    HwAccelCapabilities {
        configured: preferred,
        active,
        ffmpeg_available,
        detected_encoders,
        software_encoder,
    }
}

/// Build the complete FFmpeg CLI argument vector for an HLS transcode/remux job.
pub fn build_ffmpeg_hls_args(spec: &TranscodeJobSpec) -> Vec<String> {
    let mut args = vec![
        "-hide_banner".to_string(),
        "-loglevel".to_string(),
        "warning".to_string(),
        "-y".to_string(),
    ];

    if let Some(secs) = spec.start_secs {
        if secs.is_finite() && secs > 0.0 {
            args.push("-ss".to_string());
            args.push(format!("{secs:.3}"));
        }
    }

    let segment_secs = spec.segment_secs.max(1);
    let render_device = if spec.render_device.trim().is_empty() {
        DEFAULT_RENDER_DEVICE
    } else {
        spec.render_device.as_str()
    };

    let effective_hw = match spec.preset {
        QualityPreset::Original => HwAccelKind::None,
        _ => match spec.hwaccel {
            HwAccelKind::Auto => HwAccelKind::None,
            other => other,
        },
    };

    // Pre-input hardware decoding flags.
    match effective_hw {
        HwAccelKind::Vaapi => {
            args.extend([
                "-hwaccel".to_string(),
                "vaapi".to_string(),
                "-hwaccel_device".to_string(),
                render_device.to_string(),
                "-hwaccel_output_format".to_string(),
                "vaapi".to_string(),
            ]);
        }
        HwAccelKind::Qsv => {
            args.extend([
                "-hwaccel".to_string(),
                "qsv".to_string(),
                "-qsv_device".to_string(),
                render_device.to_string(),
                "-hwaccel_output_format".to_string(),
                "qsv".to_string(),
            ]);
        }
        HwAccelKind::Nvenc => {
            args.extend(["-hwaccel".to_string(), "cuda".to_string()]);
        }
        HwAccelKind::VideoToolbox => {
            args.extend(["-hwaccel".to_string(), "videotoolbox".to_string()]);
        }
        HwAccelKind::None | HwAccelKind::Auto => {}
    }

    // Input and stream mapping.
    args.extend([
        "-i".to_string(),
        spec.input.clone(),
        "-map".to_string(),
        "0:v:0".to_string(),
        "-map".to_string(),
        "0:a:0?".to_string(),
        "-sn".to_string(),
    ]);

    // Video codec / scaling / bitrate.
    match spec.preset {
        QualityPreset::Original => {
            args.extend(["-c:v".to_string(), "copy".to_string()]);
        }
        preset => {
            let height = preset.max_height().unwrap_or(720);
            let bitrate = preset.video_bitrate_kbps().unwrap_or(4_000);
            let maxrate = preset.maxrate_kbps().unwrap_or(5_000);
            let bufsize = preset.bufsize_kbps().unwrap_or(10_000);

            match effective_hw {
                HwAccelKind::Vaapi => {
                    args.extend([
                        "-vf".to_string(),
                        format!(
                            "format=nv12|vaapi,hwupload,scale_vaapi=w=-2:h='min(ih,{height})':format=nv12"
                        ),
                        "-c:v".to_string(),
                        "h264_vaapi".to_string(),
                    ]);
                }
                HwAccelKind::Qsv => {
                    args.extend([
                        "-vf".to_string(),
                        format!("scale_qsv=w=-2:h='min(ih,{height})'"),
                        "-c:v".to_string(),
                        "h264_qsv".to_string(),
                        "-preset".to_string(),
                        "fast".to_string(),
                    ]);
                }
                HwAccelKind::Nvenc => {
                    args.extend([
                        "-vf".to_string(),
                        format!("scale=-2:'min(ih,{height})',format=yuv420p"),
                        "-c:v".to_string(),
                        "h264_nvenc".to_string(),
                        "-pix_fmt".to_string(),
                        "yuv420p".to_string(),
                        "-preset".to_string(),
                        "p4".to_string(),
                        "-rc".to_string(),
                        "vbr".to_string(),
                    ]);
                }
                HwAccelKind::VideoToolbox => {
                    args.extend([
                        "-vf".to_string(),
                        format!("scale=-2:'min(ih,{height})'"),
                        "-c:v".to_string(),
                        "h264_videotoolbox".to_string(),
                    ]);
                }
                HwAccelKind::None | HwAccelKind::Auto => {
                    let sw_enc = if spec.software_encoder.trim().is_empty() {
                        "libopenh264"
                    } else {
                        spec.software_encoder.as_str()
                    };
                    args.extend([
                        "-vf".to_string(),
                        format!("scale=-2:'min(ih,{height})'"),
                        "-c:v".to_string(),
                        sw_enc.to_string(),
                    ]);
                    if sw_enc == "libx264" {
                        args.extend(["-preset".to_string(), "veryfast".to_string()]);
                    }
                    args.extend(["-pix_fmt".to_string(), "yuv420p".to_string()]);
                }
            }

            args.extend([
                "-b:v".to_string(),
                format!("{bitrate}k"),
                "-maxrate".to_string(),
                format!("{maxrate}k"),
                "-bufsize".to_string(),
                format!("{bufsize}k"),
                "-force_key_frames".to_string(),
                format!("expr:gte(t,n_forced*{segment_secs})"),
            ]);
        }
    }

    // Audio encoding for universal HLS playback.
    args.extend([
        "-c:a".to_string(),
        "aac".to_string(),
        "-b:a".to_string(),
        format!("{}k", spec.preset.audio_bitrate_kbps()),
        "-ac".to_string(),
        "2".to_string(),
    ]);

    // HLS output muxer.
    let seg_pattern = match spec.segment_format {
        HlsSegmentFormat::Ts => spec
            .output_dir
            .join("seg_%05d.ts")
            .to_string_lossy()
            .to_string(),
        HlsSegmentFormat::Fmp4 => spec
            .output_dir
            .join("seg_%05d.m4s")
            .to_string_lossy()
            .to_string(),
    };
    let playlist_path = spec
        .output_dir
        .join("index.m3u8")
        .to_string_lossy()
        .to_string();

    args.extend([
        "-f".to_string(),
        "hls".to_string(),
        "-hls_time".to_string(),
        segment_secs.to_string(),
        "-hls_playlist_type".to_string(),
        "event".to_string(),
        "-hls_flags".to_string(),
        "independent_segments+append_list".to_string(),
    ]);
    if spec.segment_format == HlsSegmentFormat::Fmp4 {
        args.extend([
            "-hls_segment_type".to_string(),
            "fmp4".to_string(),
            "-hls_fmp4_init_filename".to_string(),
            "init.mp4".to_string(),
        ]);
    }
    args.extend([
        "-hls_segment_filename".to_string(),
        seg_pattern,
        playlist_path,
    ]);

    args
}

fn append_token_query(uri: &str, encoded_token: &str) -> String {
    if uri.is_empty() || encoded_token.is_empty() {
        return uri.to_string();
    }
    if let Some((_, query)) = uri.split_once('?') {
        if query
            .split('&')
            .any(|kv| kv.split_once('=').is_some_and(|(k, _)| k == "token"))
        {
            return uri.to_string();
        }
        return format!("{uri}&token={encoded_token}");
    }
    format!("{uri}?token={encoded_token}")
}

fn rewrite_tag_uri_attributes(line: &str, encoded_token: &str) -> String {
    let mut out = String::with_capacity(line.len() + encoded_token.len() + 8);
    let mut rest = line;
    while let Some(idx) = rest.find("URI=\"") {
        let prefix_end = idx + 5;
        out.push_str(&rest[..prefix_end]);
        let after_open = &rest[prefix_end..];
        if let Some(close_idx) = after_open.find('"') {
            let inner_uri = &after_open[..close_idx];
            out.push_str(&append_token_query(inner_uri, encoded_token));
            out.push('"');
            rest = &after_open[close_idx + 1..];
        } else {
            out.push_str(after_open);
            rest = "";
            break;
        }
    }
    out.push_str(rest);
    out
}

/// Rewrite every relative playlist, segment, and `URI="..."` reference in an M3U8
/// document so authenticated HLS clients do not hit 401 Unauthorized on child requests.
pub fn rewrite_hls_playlist_uris(playlist: &str, token: &str) -> String {
    let trimmed_tok = token.trim();
    if trimmed_tok.is_empty() {
        return playlist.to_string();
    }
    let encoded = percent_encode_query_value(trimmed_tok);
    let mut out = String::with_capacity(playlist.len() + 256);
    for line in playlist.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push('\n');
        } else if trimmed.starts_with('#') {
            if line.contains("URI=\"") {
                out.push_str(&rewrite_tag_uri_attributes(line, &encoded));
            } else {
                out.push_str(line);
            }
            out.push('\n');
        } else {
            out.push_str(&append_token_query(trimmed, &encoded));
            out.push('\n');
        }
    }
    out
}

/// Render the HLS `master.m3u8` playlist for a transcode session.
pub fn render_master_playlist(preset: QualityPreset) -> String {
    render_master_playlist_with_token(preset, None)
}

/// Render the HLS `master.m3u8` playlist, optionally propagating `?token=` into `index.m3u8`.
pub fn render_master_playlist_with_token(preset: QualityPreset, token: Option<&str>) -> String {
    let bandwidth = preset.advertised_bandwidth_bps();
    let stream_inf = match preset.resolution_hint() {
        Some(res) => format!(
            "#EXT-X-STREAM-INF:BANDWIDTH={bandwidth},RESOLUTION={res},CODECS=\"avc1.640028,mp4a.40.2\""
        ),
        None => format!("#EXT-X-STREAM-INF:BANDWIDTH={bandwidth}"),
    };
    let raw = format!("#EXTM3U\n#EXT-X-VERSION:3\n{stream_inf}\nindex.m3u8\n");
    match token.map(str::trim).filter(|t| !t.is_empty()) {
        Some(tok) => rewrite_hls_playlist_uris(&raw, tok),
        None => raw,
    }
}

/// Validate a transcode session ID (safe path component, no traversal).
pub fn validate_session_id(id: &str) -> Result<&str> {
    if id.is_empty()
        || id.len() > 64
        || !id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        return Err(FiraError::invalid("invalid transcode session id"));
    }
    Ok(id)
}

/// Validate a requested HLS segment or playlist filename against path traversal.
pub fn validate_segment_name(name: &str) -> Result<&str> {
    if name.is_empty()
        || name.len() > 64
        || name.starts_with('.')
        || name.contains("..")
        || name.contains('/')
        || name.contains('\\')
        || name.contains('\0')
    {
        return Err(FiraError::invalid("invalid HLS segment name"));
    }

    let allowed = name == "master.m3u8"
        || name == "index.m3u8"
        || name == "init.mp4"
        || (name.starts_with("seg_")
            && (name.ends_with(".ts") || name.ends_with(".m4s"))
            && name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'.'));

    if !allowed {
        return Err(FiraError::invalid("disallowed HLS artifact filename"));
    }
    Ok(name)
}

/// Resolve an HLS segment path inside `session_dir`, guaranteeing zero path traversal.
pub fn resolve_session_file(session_dir: &Path, segment: &str) -> Result<PathBuf> {
    let clean_name = validate_segment_name(segment)?;
    let canon_dir = std::fs::canonicalize(session_dir)
        .map_err(|_| FiraError::not_found("transcode session directory missing"))?;
    let candidate = canon_dir.join(clean_name);
    let canon_file = std::fs::canonicalize(&candidate)
        .map_err(|_| FiraError::not_found("HLS segment not ready or not found"))?;
    if !canon_file.starts_with(&canon_dir) || !canon_file.is_file() {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "path traversal denied",
        ));
    }
    Ok(canon_file)
}

/// Validate that a direct `file_path` transcode input is a real file inside one of `allowed_media_dirs`.
pub fn validate_media_input_path(
    requested: &Path,
    allowed_media_dirs: &[PathBuf],
) -> Result<PathBuf> {
    if allowed_media_dirs.is_empty() {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "direct file_path transcoding requires configured FIRA_NODE_MEDIA_DIRS",
        ));
    }
    let canon_target = std::fs::canonicalize(requested)
        .map_err(|_| FiraError::not_found("media input file not found"))?;
    if !canon_target.is_file() {
        return Err(FiraError::invalid("media input path is not a regular file"));
    }

    for allowed_dir in allowed_media_dirs {
        if let Ok(canon_dir) = std::fs::canonicalize(allowed_dir) {
            if canon_target.starts_with(&canon_dir) {
                return Ok(canon_target);
            }
        }
    }

    Err(FiraError::new(
        ErrorCode::PermissionDenied,
        "media input path is outside configured media directories",
    ))
}

/// MIME content-type for an HLS artifact filename.
pub fn content_type_for_segment(name: &str) -> &'static str {
    if name.ends_with(".m3u8") {
        "application/vnd.apple.mpegurl"
    } else if name.ends_with(".ts") {
        "video/mp2t"
    } else if name.ends_with(".m4s") {
        "video/iso.segment"
    } else if name.ends_with(".mp4") {
        "video/mp4"
    } else {
        "application/octet-stream"
    }
}

/// Public metadata returned when creating or inspecting a transcode session.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TranscodeSessionInfo {
    /// Unique session ID.
    pub session_id: String,
    /// Quality preset.
    pub quality: QualityPreset,
    /// Active hardware acceleration mode used for this session.
    pub hwaccel: HwAccelKind,
    /// Relative URL for the HLS master playlist.
    pub master_url: String,
    /// Relative URL for the media variant playlist.
    pub playlist_url: String,
}

struct TranscodeSession {
    id: String,
    preset: QualityPreset,
    work_dir: PathBuf,
    last_accessed: Instant,
    child: Option<Child>,
    stderr_buf: Arc<Mutex<String>>,
    stderr_task: Option<tokio::task::JoinHandle<()>>,
    on_cleanup: Option<Box<dyn FnOnce() + Send>>,
}

impl Drop for TranscodeSession {
    fn drop(&mut self) {
        if let Some(cb) = self.on_cleanup.take() {
            cb();
        }
        if let Some(task) = self.stderr_task.take() {
            task.abort();
        }
        if let Some(mut child) = self.child.take() {
            let _ = child.start_kill();
        }
    }
}

impl TranscodeSession {
    fn has_exited(&mut self) -> bool {
        let Some(child) = self.child.as_mut() else {
            return false;
        };
        matches!(child.try_wait(), Ok(Some(_)))
    }

    async fn terminate_and_cleanup(&mut self) {
        if let Some(cb) = self.on_cleanup.take() {
            cb();
        }
        if let Some(mut child) = self.child.take() {
            let _ = child.start_kill();
            if tokio::time::timeout(CHILD_EXIT_WAIT_TIMEOUT, child.wait())
                .await
                .is_err()
            {
                warn!(
                    session_id = %self.id,
                    "timed out waiting for ffmpeg child exit before cleanup"
                );
            }
        }
        if let Some(task) = self.stderr_task.take() {
            let _ = tokio::time::timeout(Duration::from_millis(250), task).await;
        }
        // Retry briefly on Windows where file handle release can lag child exit by a few ms.
        for attempt in 0..3 {
            match std::fs::remove_dir_all(&self.work_dir) {
                Ok(()) => break,
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => break,
                Err(err) if attempt < 2 => {
                    tracing::debug!(
                        session_id = %self.id,
                        attempt,
                        error = %err,
                        "retrying transcode work dir cleanup"
                    );
                    tokio::time::sleep(Duration::from_millis(50)).await;
                }
                Err(err) => {
                    warn!(session_id = %self.id, error = %err, "failed to remove transcode work dir");
                }
            }
        }
    }
}

fn spawn_stderr_collector(
    stderr: Option<tokio::process::ChildStderr>,
) -> (Arc<Mutex<String>>, Option<tokio::task::JoinHandle<()>>) {
    let buf = Arc::new(Mutex::new(String::new()));
    let Some(mut stderr) = stderr else {
        return (buf, None);
    };
    let buf_clone = Arc::clone(&buf);
    let handle = tokio::spawn(async move {
        let mut chunk = [0u8; 1024];
        loop {
            match stderr.read(&mut chunk).await {
                Ok(0) | Err(_) => break,
                Ok(n) => {
                    let text = String::from_utf8_lossy(&chunk[..n]);
                    let mut guard = buf_clone.lock().await;
                    guard.push_str(&text);
                    if guard.len() > MAX_STDERR_CAPTURE_BYTES {
                        let excess = guard.len() - MAX_STDERR_CAPTURE_BYTES;
                        let mut cut = excess;
                        while cut < guard.len() && !guard.is_char_boundary(cut) {
                            cut += 1;
                        }
                        guard.drain(..cut);
                    }
                }
            }
        }
    });
    (buf, Some(handle))
}

fn playlist_ready(path: &Path) -> bool {
    match std::fs::metadata(path) {
        Ok(meta) => meta.is_file() && meta.len() > 0,
        Err(_) => false,
    }
}

fn summarize_stderr(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return "no stderr output".to_string();
    }
    let last_lines: Vec<&str> = trimmed
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .rev()
        .take(4)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    let joined = last_lines.join(" | ");
    if joined.len() > 400 {
        let mut cut = joined.len() - 400;
        while cut < joined.len() && !joined.is_char_boundary(cut) {
            cut += 1;
        }
        joined[cut..].to_string()
    } else {
        joined
    }
}

struct SessionsState {
    map: HashMap<String, TranscodeSession>,
    pending: usize,
}

/// Manages active FFmpeg HLS transcode sessions and idle reaping.
pub struct TranscodeManager {
    root_dir: PathBuf,
    ffmpeg_path: String,
    hwaccel: HwAccelKind,
    software_encoder: String,
    detected_encoders: Vec<String>,
    spawn_process: bool,
    max_concurrent_sessions: usize,
    startup_timeout: Duration,
    sessions: Mutex<SessionsState>,
}

impl TranscodeManager {
    /// Create a transcode manager storing temporary HLS segments under `<data_dir>/transcode`.
    pub fn new(
        data_dir: &Path,
        ffmpeg_path: impl Into<String>,
        caps: &HwAccelCapabilities,
    ) -> Result<Self> {
        let root_dir = data_dir.join("transcode");
        std::fs::create_dir_all(&root_dir)?;
        Ok(Self {
            root_dir,
            ffmpeg_path: ffmpeg_path.into(),
            hwaccel: caps.active,
            software_encoder: caps.software_encoder.clone(),
            detected_encoders: caps.detected_encoders.clone(),
            spawn_process: true,
            max_concurrent_sessions: DEFAULT_MAX_CONCURRENT_SESSIONS,
            startup_timeout: DEFAULT_STARTUP_READY_TIMEOUT,
            sessions: Mutex::new(SessionsState {
                map: HashMap::new(),
                pending: 0,
            }),
        })
    }

    /// Override the maximum number of concurrent transcode sessions (clamped to `>= 1`).
    pub fn with_max_concurrent_sessions(mut self, max_sessions: usize) -> Self {
        self.max_concurrent_sessions = max_sessions.max(1);
        self
    }

    /// Override how long `create_session` polls for initial `index.m3u8` readiness.
    pub fn with_startup_timeout(mut self, timeout: Duration) -> Self {
        self.startup_timeout = timeout;
        self
    }

    /// Maximum concurrent transcode sessions permitted by this manager.
    pub fn max_concurrent_sessions(&self) -> usize {
        self.max_concurrent_sessions
    }

    /// Create a transcode manager in dry-run mode (writes `master.m3u8` without spawning FFmpeg).
    /// Useful for unit and HTTP integration tests on machines without FFmpeg or a GPU.
    pub fn new_dry_run(data_dir: &Path, caps: &HwAccelCapabilities) -> Result<Self> {
        let mut mgr = Self::new(data_dir, "ffmpeg", caps)?;
        mgr.spawn_process = false;
        Ok(mgr)
    }

    fn fallback_software_encoder(&self) -> String {
        if self.detected_encoders.iter().any(|e| e == "libx264") {
            "libx264".to_string()
        } else if !self.software_encoder.trim().is_empty() {
            self.software_encoder.clone()
        } else {
            "libx264".to_string()
        }
    }

    /// Start a new HLS transcode session for the given media input.
    pub async fn create_session(
        &self,
        input: String,
        preset: QualityPreset,
        start_secs: Option<f64>,
    ) -> Result<TranscodeSessionInfo> {
        self.create_session_with_options(input, preset, start_secs, HlsSegmentFormat::Ts, None)
            .await
    }

    /// Start a new HLS transcode session with explicit segment format and teardown cleanup hook
    /// (e.g. releasing a `LoopbackStreamProxy` token on session delete, reap, failure, or drop).
    pub async fn create_session_with_options(
        &self,
        input: String,
        preset: QualityPreset,
        start_secs: Option<f64>,
        segment_format: HlsSegmentFormat,
        on_cleanup: Option<Box<dyn FnOnce() + Send>>,
    ) -> Result<TranscodeSessionInfo> {
        // Reap any crashed/exited zombie sessions if we are at capacity before rejecting.
        let mut crashed_to_clean = Vec::new();
        let reserved = {
            let mut guard = self.sessions.lock().await;
            if guard.map.len().saturating_add(guard.pending) >= self.max_concurrent_sessions {
                let dead_ids: Vec<String> = guard
                    .map
                    .iter_mut()
                    .filter_map(|(id, s)| s.has_exited().then(|| id.clone()))
                    .collect();
                for id in dead_ids {
                    if let Some(dead) = guard.map.remove(&id) {
                        crashed_to_clean.push(dead);
                    }
                }
            }
            if guard.map.len().saturating_add(guard.pending) >= self.max_concurrent_sessions {
                false
            } else {
                guard.pending = guard.pending.saturating_add(1);
                true
            }
        };

        for mut dead in crashed_to_clean {
            warn!(session_id = %dead.id, "reaping exited zombie transcode session");
            dead.terminate_and_cleanup().await;
        }

        if !reserved {
            if let Some(cb) = on_cleanup {
                cb();
            }
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                format!(
                    "maximum concurrent transcode sessions ({}) reached",
                    self.max_concurrent_sessions
                ),
            ));
        }

        let create_result = self
            .spawn_and_register_session(input, preset, start_secs, segment_format, on_cleanup)
            .await;

        if create_result.is_err() {
            let mut guard = self.sessions.lock().await;
            guard.pending = guard.pending.saturating_sub(1);
        }
        create_result
    }

    async fn spawn_ffmpeg_and_wait_ready(
        &self,
        spec: &TranscodeJobSpec,
        session_id: &str,
    ) -> std::result::Result<
        (
            Child,
            Arc<Mutex<String>>,
            Option<tokio::task::JoinHandle<()>>,
        ),
        String,
    > {
        let args = build_ffmpeg_hls_args(spec);
        let mut cmd = Command::new(&self.ffmpeg_path);
        cmd.args(&args)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        let mut child = cmd
            .spawn()
            .map_err(|err| format!("failed to spawn ffmpeg ('{}'): {err}", self.ffmpeg_path))?;
        let (stderr_buf, stderr_task) = spawn_stderr_collector(child.stderr.take());

        let index_path = spec.output_dir.join("index.m3u8");
        let deadline = Instant::now() + self.startup_timeout;

        loop {
            if playlist_ready(&index_path) {
                return Ok((child, stderr_buf, stderr_task));
            }
            match child.try_wait() {
                Ok(Some(status)) => {
                    if let Some(task) = stderr_task {
                        let _ = tokio::time::timeout(Duration::from_millis(250), task).await;
                    }
                    // FFmpeg may have produced index.m3u8 right before exiting cleanly on very short clips.
                    if status.success() && playlist_ready(&index_path) {
                        return Ok((child, stderr_buf, None));
                    }
                    let stderr_text = stderr_buf.lock().await.clone();
                    return Err(format!(
                        "ffmpeg exited early ({status}): {}",
                        summarize_stderr(&stderr_text)
                    ));
                }
                Ok(None) => {}
                Err(err) => {
                    let _ = child.start_kill();
                    if let Some(task) = stderr_task {
                        task.abort();
                    }
                    return Err(format!("failed to poll ffmpeg child process: {err}"));
                }
            }

            if Instant::now() >= deadline {
                warn!(
                    session_id = %session_id,
                    hwaccel = spec.hwaccel.as_str(),
                    timeout_ms = self.startup_timeout.as_millis() as u64,
                    "HLS index.m3u8 not yet ready after startup wait; returning active session"
                );
                return Ok((child, stderr_buf, stderr_task));
            }
            tokio::time::sleep(STARTUP_POLL_INTERVAL).await;
        }
    }

    async fn spawn_and_register_session(
        &self,
        input: String,
        preset: QualityPreset,
        start_secs: Option<f64>,
        segment_format: HlsSegmentFormat,
        mut on_cleanup: Option<Box<dyn FnOnce() + Send>>,
    ) -> Result<TranscodeSessionInfo> {
        let session_id = format!("hls-{}", uuid::Uuid::new_v4().simple());
        let work_dir = self.root_dir.join(&session_id);
        if let Err(err) = std::fs::create_dir_all(&work_dir) {
            if let Some(cb) = on_cleanup.take() {
                cb();
            }
            return Err(err.into());
        }

        let master_content = render_master_playlist(preset);
        if let Err(err) = std::fs::write(work_dir.join("master.m3u8"), master_content) {
            let _ = std::fs::remove_dir_all(&work_dir);
            if let Some(cb) = on_cleanup.take() {
                cb();
            }
            return Err(err.into());
        }

        let mut effective_hw = if preset == QualityPreset::Original {
            HwAccelKind::None
        } else {
            self.hwaccel
        };

        let mut spec = TranscodeJobSpec {
            input,
            output_dir: work_dir.clone(),
            preset,
            hwaccel: effective_hw,
            software_encoder: self.software_encoder.clone(),
            render_device: DEFAULT_RENDER_DEVICE.to_string(),
            start_secs,
            segment_secs: DEFAULT_HLS_SEGMENT_SECS,
            segment_format,
        };

        let (child, stderr_buf, stderr_task) = if self.spawn_process {
            match self.spawn_ffmpeg_and_wait_ready(&spec, &session_id).await {
                Ok((c, buf, task)) => (Some(c), buf, task),
                Err(hw_err) if effective_hw != HwAccelKind::None => {
                    let fallback_enc = self.fallback_software_encoder();
                    warn!(
                        session_id = %session_id,
                        hwaccel = effective_hw.as_str(),
                        software_encoder = %fallback_enc,
                        error = %hw_err,
                        "hardware transcode failed; retrying with software encoder fallback"
                    );
                    // Remove any partial segment artifacts before retrying on software encoder.
                    if let Ok(entries) = std::fs::read_dir(&work_dir) {
                        for entry in entries.flatten() {
                            if entry.file_name() != "master.m3u8" {
                                let _ = std::fs::remove_file(entry.path());
                            }
                        }
                    }
                    effective_hw = HwAccelKind::None;
                    spec.hwaccel = HwAccelKind::None;
                    spec.software_encoder = fallback_enc;
                    match self.spawn_ffmpeg_and_wait_ready(&spec, &session_id).await {
                        Ok((c, buf, task)) => (Some(c), buf, task),
                        Err(sw_err) => {
                            let _ = std::fs::remove_dir_all(&work_dir);
                            if let Some(cb) = on_cleanup.take() {
                                cb();
                            }
                            return Err(FiraError::internal(format!(
                                "HLS transcode failed (hw: {hw_err}; sw fallback: {sw_err})"
                            )));
                        }
                    }
                }
                Err(err) => {
                    let _ = std::fs::remove_dir_all(&work_dir);
                    if let Some(cb) = on_cleanup.take() {
                        cb();
                    }
                    return Err(FiraError::internal(err));
                }
            }
        } else {
            (None, Arc::new(Mutex::new(String::new())), None)
        };

        let now = Instant::now();
        let session = TranscodeSession {
            id: session_id.clone(),
            preset,
            work_dir,
            last_accessed: now,
            child,
            stderr_buf,
            stderr_task,
            on_cleanup,
        };

        {
            let mut guard = self.sessions.lock().await;
            guard.pending = guard.pending.saturating_sub(1);
            guard.map.insert(session_id.clone(), session);
        }

        info!(
            session_id = %session_id,
            quality = preset.as_str(),
            hwaccel = effective_hw.as_str(),
            segment_format = segment_format.as_str(),
            "created HLS transcode session"
        );

        Ok(TranscodeSessionInfo {
            master_url: format!("/api/v1/transcode/{session_id}/master.m3u8"),
            playlist_url: format!("/api/v1/transcode/{session_id}/index.m3u8"),
            session_id,
            quality: preset,
            hwaccel: effective_hw,
        })
    }

    /// Touch a session's access timestamp and resolve the validated path to an HLS file.
    pub async fn resolve_artifact(&self, session_id: &str, segment: &str) -> Result<PathBuf> {
        let clean_id = validate_session_id(session_id)?;
        let clean_seg = validate_segment_name(segment)?;

        let (work_dir, stderr_buf) = {
            let mut guard = self.sessions.lock().await;
            let session = guard
                .map
                .get_mut(clean_id)
                .ok_or_else(|| FiraError::not_found("transcode session not found"))?;
            session.last_accessed = Instant::now();
            (session.work_dir.clone(), Arc::clone(&session.stderr_buf))
        };

        let work_dir_clone = work_dir.clone();
        let seg_owned = clean_seg.to_string();
        let resolved =
            tokio::task::spawn_blocking(move || resolve_session_file(&work_dir_clone, &seg_owned))
                .await
                .map_err(|e| FiraError::internal(format!("resolve artifact task error: {e}")))?;

        if let Err(err) = resolved {
            // Surface diagnostic context when FFmpeg died before writing index.m3u8.
            if clean_seg == "index.m3u8" {
                let diag = stderr_buf.lock().await.clone();
                if !diag.trim().is_empty() {
                    warn!(
                        session_id = %clean_id,
                        stderr = %summarize_stderr(&diag),
                        "index.m3u8 unavailable for transcode session"
                    );
                }
            }
            return Err(err);
        }
        resolved
    }

    /// Return the `master.m3u8` contents for an active session and refresh its idle timer.
    pub async fn master_playlist(&self, session_id: &str) -> Result<String> {
        self.master_playlist_with_token(session_id, None).await
    }

    /// Return the `master.m3u8` contents for an active session with optional `?token=` propagation.
    pub async fn master_playlist_with_token(
        &self,
        session_id: &str,
        token: Option<&str>,
    ) -> Result<String> {
        let clean_id = validate_session_id(session_id)?;
        let mut guard = self.sessions.lock().await;
        let session = guard
            .map
            .get_mut(clean_id)
            .ok_or_else(|| FiraError::not_found("transcode session not found"))?;
        session.last_accessed = Instant::now();
        Ok(render_master_playlist_with_token(session.preset, token))
    }

    /// Terminate and clean up a single session. Returns `true` if the session existed.
    pub async fn delete_session(&self, session_id: &str) -> Result<bool> {
        let clean_id = validate_session_id(session_id)?;
        let removed = {
            let mut guard = self.sessions.lock().await;
            guard.map.remove(clean_id)
        };
        if let Some(mut session) = removed {
            session.terminate_and_cleanup().await;
            info!(session_id = %clean_id, "deleted HLS transcode session");
            Ok(true)
        } else {
            Ok(false)
        }
    }

    /// Number of currently tracked transcode sessions.
    pub async fn active_session_count(&self) -> usize {
        self.sessions.lock().await.map.len()
    }

    /// Reap sessions idle longer than `max_idle` and return how many were removed.
    pub async fn reap_idle_sessions(&self, max_idle: Duration) -> usize {
        self.reap_idle_sessions_at(Instant::now(), max_idle).await
    }

    /// Reap sessions idle longer than `max_idle` relative to `now` (deterministic for tests).
    pub async fn reap_idle_sessions_at(&self, now: Instant, max_idle: Duration) -> usize {
        let mut to_reap = Vec::new();
        {
            let mut guard = self.sessions.lock().await;
            let expired_ids: Vec<String> = guard
                .map
                .iter()
                .filter(|(_, s)| now.saturating_duration_since(s.last_accessed) >= max_idle)
                .map(|(id, _)| id.clone())
                .collect();
            for id in expired_ids {
                if let Some(session) = guard.map.remove(&id) {
                    to_reap.push(session);
                }
            }
        }
        let count = to_reap.len();
        for mut session in to_reap {
            info!(session_id = %session.id, "reaping idle HLS transcode session");
            session.terminate_and_cleanup().await;
        }
        count
    }

    /// Kill all running FFmpeg sessions and clean up work directories on shutdown.
    pub async fn shutdown_all(&self) {
        let drained: Vec<TranscodeSession> = {
            let mut guard = self.sessions.lock().await;
            guard.map.drain().map(|(_, s)| s).collect()
        };
        for mut session in drained {
            session.terminate_and_cleanup().await;
        }
    }

    /// Spawn the background idle session reaper loop.
    pub fn spawn_reaper(
        self: &Arc<Self>,
        idle_timeout: Duration,
        mut shutdown_rx: watch::Receiver<bool>,
    ) -> tokio::task::JoinHandle<()> {
        let mgr = Arc::clone(self);
        let check_interval = Duration::from_secs(30).min(idle_timeout.max(Duration::from_secs(1)));
        tokio::spawn(async move {
            let mut ticker = tokio::time::interval(check_interval);
            ticker.tick().await;
            loop {
                tokio::select! {
                    _ = ticker.tick() => {
                        let reaped = mgr.reap_idle_sessions(idle_timeout).await;
                        if reaped > 0 {
                            info!(reaped, "reaped idle transcode sessions");
                        }
                    }
                    _ = wait_shutdown(&mut shutdown_rx) => {
                        mgr.shutdown_all().await;
                        break;
                    }
                }
            }
        })
    }
}

async fn wait_shutdown(rx: &mut watch::Receiver<bool>) {
    loop {
        if *rx.borrow() {
            return;
        }
        if rx.changed().await.is_err() {
            return;
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    fn sample_spec(hwaccel: HwAccelKind, preset: QualityPreset) -> TranscodeJobSpec {
        TranscodeJobSpec {
            input: "/media/movies/sample.mkv".to_string(),
            output_dir: PathBuf::from("/data/transcode/hls-test"),
            preset,
            hwaccel,
            software_encoder: "libopenh264".to_string(),
            render_device: DEFAULT_RENDER_DEVICE.to_string(),
            start_secs: None,
            segment_secs: 4,
            segment_format: HlsSegmentFormat::Ts,
        }
    }

    #[test]
    fn builds_vaapi_args() {
        let args = build_ffmpeg_hls_args(&sample_spec(HwAccelKind::Vaapi, QualityPreset::P720));
        assert!(args.windows(2).any(|w| w == ["-hwaccel", "vaapi"]));
        assert!(args
            .windows(2)
            .any(|w| w == ["-hwaccel_device", "/dev/dri/renderD128"]));
        assert!(args.windows(2).any(|w| w == ["-c:v", "h264_vaapi"]));
        assert!(args
            .iter()
            .any(|a| a.contains("scale_vaapi=w=-2:h='min(ih,720)'")));
        assert!(args.windows(2).any(|w| w == ["-b:v", "4000k"]));
        assert!(args.windows(2).any(|w| w == ["-f", "hls"]));
    }

    #[test]
    fn builds_qsv_nvenc_videotoolbox_and_software_args() {
        let qsv = build_ffmpeg_hls_args(&sample_spec(HwAccelKind::Qsv, QualityPreset::P1080));
        assert!(qsv.windows(2).any(|w| w == ["-hwaccel", "qsv"]));
        assert!(qsv.windows(2).any(|w| w == ["-c:v", "h264_qsv"]));
        assert!(qsv.windows(2).any(|w| w == ["-b:v", "8000k"]));

        let nvenc = build_ffmpeg_hls_args(&sample_spec(HwAccelKind::Nvenc, QualityPreset::P480));
        assert!(nvenc.windows(2).any(|w| w == ["-hwaccel", "cuda"]));
        assert!(nvenc.windows(2).any(|w| w == ["-c:v", "h264_nvenc"]));
        assert!(nvenc.windows(2).any(|w| w == ["-b:v", "1500k"]));

        let vt =
            build_ffmpeg_hls_args(&sample_spec(HwAccelKind::VideoToolbox, QualityPreset::P720));
        assert!(vt.windows(2).any(|w| w == ["-hwaccel", "videotoolbox"]));
        assert!(vt.windows(2).any(|w| w == ["-c:v", "h264_videotoolbox"]));

        let mut sw_spec = sample_spec(HwAccelKind::None, QualityPreset::P720);
        sw_spec.start_secs = Some(125.5);
        let sw = build_ffmpeg_hls_args(&sw_spec);
        assert!(sw.windows(2).any(|w| w == ["-ss", "125.500"]));
        assert!(sw.windows(2).any(|w| w == ["-c:v", "libopenh264"]));
        assert!(!sw.iter().any(|a| a == "-hwaccel"));
    }

    #[test]
    fn builds_original_remux_args_without_hwaccel() {
        let args = build_ffmpeg_hls_args(&sample_spec(HwAccelKind::Nvenc, QualityPreset::Original));
        assert!(args.windows(2).any(|w| w == ["-c:v", "copy"]));
        assert!(!args.iter().any(|a| a == "-hwaccel"));
        assert!(!args.iter().any(|a| a == "-vf"));
    }

    #[test]
    fn auto_detect_hwaccel_selection_matrix() {
        let all = vec![
            "h264_vaapi".into(),
            "h264_qsv".into(),
            "h264_nvenc".into(),
            "h264_videotoolbox".into(),
            "libopenh264".into(),
        ];

        assert_eq!(
            select_hwaccel_from_probe(HwAccelKind::Auto, &all, true, true, "linux"),
            (HwAccelKind::Nvenc, "libopenh264".into())
        );
        assert_eq!(
            select_hwaccel_from_probe(HwAccelKind::Auto, &all, true, false, "linux"),
            (HwAccelKind::Qsv, "libopenh264".into())
        );
        assert_eq!(
            select_hwaccel_from_probe(
                HwAccelKind::Auto,
                &["h264_vaapi".into(), "libx264".into()],
                true,
                false,
                "linux"
            ),
            (HwAccelKind::Vaapi, "libx264".into())
        );
        assert_eq!(
            select_hwaccel_from_probe(HwAccelKind::Auto, &all, false, false, "linux"),
            (HwAccelKind::None, "libopenh264".into())
        );
        assert_eq!(
            select_hwaccel_from_probe(HwAccelKind::Auto, &all, false, false, "macos"),
            (HwAccelKind::VideoToolbox, "libopenh264".into())
        );
    }

    #[test]
    fn segment_and_session_id_path_traversal_guards() {
        assert!(validate_session_id("hls-0123abcd_9").is_ok());
        assert!(validate_session_id("../etc").is_err());
        assert!(validate_session_id("a/b").is_err());
        assert!(validate_session_id("").is_err());

        assert!(validate_segment_name("master.m3u8").is_ok());
        assert!(validate_segment_name("index.m3u8").is_ok());
        assert!(validate_segment_name("seg_00001.ts").is_ok());
        assert!(validate_segment_name("seg_00042.m4s").is_ok());
        assert!(validate_segment_name("../secret.txt").is_err());
        assert!(validate_segment_name("..\\secret.txt").is_err());
        assert!(validate_segment_name(".hidden").is_err());
        assert!(validate_segment_name("arbitrary.mkv").is_err());
        assert!(validate_segment_name("seg_00001.ts/../../etc/passwd").is_err());
    }

    #[test]
    fn media_input_path_enforces_allowed_media_dirs() {
        let base = std::env::temp_dir().join(format!(
            "fira_node_path_guard_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let allowed = base.join("media");
        let outside = base.join("secret");
        std::fs::create_dir_all(&allowed).unwrap();
        std::fs::create_dir_all(&outside).unwrap();

        let movie = allowed.join("movie.mkv");
        let secret = outside.join("token.txt");
        std::fs::write(&movie, b"video").unwrap();
        std::fs::write(&secret, b"secret").unwrap();

        assert!(validate_media_input_path(&movie, std::slice::from_ref(&allowed)).is_ok());
        assert!(validate_media_input_path(&secret, std::slice::from_ref(&allowed)).is_err());
        let traversal = allowed.join("..").join("secret").join("token.txt");
        assert!(validate_media_input_path(&traversal, std::slice::from_ref(&allowed)).is_err());

        let _ = std::fs::remove_dir_all(&base);
    }

    #[tokio::test]
    async fn session_lifecycle_and_idle_reaper() {
        let tmp = std::env::temp_dir().join(format!(
            "fira_node_transcode_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&tmp).unwrap();

        let caps = HwAccelCapabilities {
            configured: HwAccelKind::None,
            active: HwAccelKind::None,
            ffmpeg_available: false,
            detected_encoders: vec![],
            software_encoder: "libopenh264".into(),
        };
        let mgr = TranscodeManager::new_dry_run(&tmp, &caps).unwrap();

        let info = mgr
            .create_session("/media/sample.mkv".into(), QualityPreset::P720, Some(10.0))
            .await
            .unwrap();
        assert_eq!(mgr.active_session_count().await, 1);

        let master = mgr.master_playlist(&info.session_id).await.unwrap();
        assert!(master.contains("#EXTM3U"));
        assert!(master.contains("index.m3u8"));

        // Write a fake segment into the session dir and verify resolve_artifact serves it
        // while rejecting traversal.
        let session_dir = tmp.join("transcode").join(&info.session_id);
        std::fs::write(session_dir.join("seg_00000.ts"), b"ts-bytes").unwrap();
        let resolved = mgr
            .resolve_artifact(&info.session_id, "seg_00000.ts")
            .await
            .unwrap();
        assert_eq!(std::fs::read(resolved).unwrap(), b"ts-bytes");
        assert!(mgr
            .resolve_artifact(&info.session_id, "../master.m3u8")
            .await
            .is_err());

        // Advance time beyond idle threshold and verify reaping cleans up dir & map.
        let future = Instant::now() + Duration::from_secs(600);
        let reaped = mgr
            .reap_idle_sessions_at(future, Duration::from_secs(300))
            .await;
        assert_eq!(reaped, 1);
        assert_eq!(mgr.active_session_count().await, 0);
        assert!(!session_dir.exists());

        // Create and explicitly delete a session.
        let info2 = mgr
            .create_session("/media/sample2.mkv".into(), QualityPreset::Original, None)
            .await
            .unwrap();
        assert!(mgr.delete_session(&info2.session_id).await.unwrap());
        assert!(!mgr.delete_session(&info2.session_id).await.unwrap());

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[tokio::test]
    async fn enforces_max_concurrent_transcode_sessions_cap() {
        let tmp = std::env::temp_dir().join(format!(
            "fira_node_transcode_cap_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&tmp).unwrap();

        let caps = HwAccelCapabilities {
            configured: HwAccelKind::None,
            active: HwAccelKind::None,
            ffmpeg_available: false,
            detected_encoders: vec![],
            software_encoder: "libopenh264".into(),
        };
        let mgr = TranscodeManager::new_dry_run(&tmp, &caps)
            .unwrap()
            .with_max_concurrent_sessions(2);

        let s1 = mgr
            .create_session("/media/a.mkv".into(), QualityPreset::P720, None)
            .await
            .unwrap();
        let s2 = mgr
            .create_session("/media/b.mkv".into(), QualityPreset::P720, None)
            .await
            .unwrap();
        let overflow = mgr
            .create_session("/media/c.mkv".into(), QualityPreset::P720, None)
            .await;
        assert_eq!(overflow.unwrap_err().code, ErrorCode::RateLimited);
        assert_eq!(mgr.active_session_count().await, 2);

        // Deleting one frees a slot for a new session.
        assert!(mgr.delete_session(&s1.session_id).await.unwrap());
        let s3 = mgr
            .create_session("/media/c.mkv".into(), QualityPreset::P720, None)
            .await
            .unwrap();
        assert_eq!(mgr.active_session_count().await, 2);

        let _ = mgr.delete_session(&s2.session_id).await;
        let _ = mgr.delete_session(&s3.session_id).await;
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn rewrites_master_and_variant_hls_playlists_with_token() {
        let master = render_master_playlist_with_token(QualityPreset::P720, Some("tok+en/1="));
        assert!(master.contains("index.m3u8?token=tok%2Ben%2F1%3D"));

        let variant = concat!(
            "#EXTM3U\n",
            "#EXT-X-VERSION:7\n",
            "#EXT-X-MAP:URI=\"init.mp4\"\n",
            "#EXTINF:4.000,\n",
            "seg_00000.m4s\n",
            "#EXTINF:4.000,\n",
            "seg_00001.m4s\n",
            "#EXT-X-ENDLIST\n"
        );
        let rewritten = rewrite_hls_playlist_uris(variant, "abc123");
        assert!(rewritten.contains("#EXT-X-MAP:URI=\"init.mp4?token=abc123\""));
        assert!(rewritten.contains("\nseg_00000.m4s?token=abc123\n"));
        assert!(rewritten.contains("\nseg_00001.m4s?token=abc123\n"));
        // Idempotent when token is already present.
        assert_eq!(rewrite_hls_playlist_uris(&rewritten, "abc123"), rewritten);
    }

    #[tokio::test]
    async fn cleanup_callback_fires_on_delete_reap_and_drop() {
        use std::sync::atomic::{AtomicUsize, Ordering};

        let tmp = std::env::temp_dir().join(format!(
            "fira_node_transcode_cleanup_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&tmp).unwrap();
        let caps = HwAccelCapabilities {
            configured: HwAccelKind::None,
            active: HwAccelKind::None,
            ffmpeg_available: false,
            detected_encoders: vec![],
            software_encoder: "libx264".into(),
        };

        let released = Arc::new(AtomicUsize::new(0));
        {
            let mgr = TranscodeManager::new_dry_run(&tmp, &caps).unwrap();

            let r1 = Arc::clone(&released);
            let s1 = mgr
                .create_session_with_options(
                    "/media/a.mkv".into(),
                    QualityPreset::P720,
                    None,
                    HlsSegmentFormat::Ts,
                    Some(Box::new(move || {
                        r1.fetch_add(1, Ordering::SeqCst);
                    })),
                )
                .await
                .unwrap();
            assert!(mgr.delete_session(&s1.session_id).await.unwrap());
            assert_eq!(released.load(Ordering::SeqCst), 1);

            let r2 = Arc::clone(&released);
            let _s2 = mgr
                .create_session_with_options(
                    "/media/b.mkv".into(),
                    QualityPreset::P720,
                    None,
                    HlsSegmentFormat::Ts,
                    Some(Box::new(move || {
                        r2.fetch_add(1, Ordering::SeqCst);
                    })),
                )
                .await
                .unwrap();
            // Dropping TranscodeManager without explicit delete must still fire cleanup once.
        }
        assert_eq!(released.load(Ordering::SeqCst), 2);
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[tokio::test]
    async fn waits_for_index_readiness_and_falls_back_from_hwaccel_to_libx264() {
        let tmp = std::env::temp_dir().join(format!(
            "fira_node_transcode_fallback_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&tmp).unwrap();

        #[cfg(windows)]
        let fake_ffmpeg = {
            let p = tmp.join("fake_ffmpeg.cmd");
            // Fail on h264_nvenc with stderr message; succeed on libx264 and write index.m3u8.
            let script = "@echo off\r\n\
echo %* | findstr /C:\"h264_nvenc\" >nul\r\n\
if not errorlevel 1 (\r\n\
  echo NVENC driver unavailable 1>&2\r\n\
  exit /b 1\r\n\
)\r\n\
for %%A in (%*) do set LAST=%%~A\r\n\
(\r\n\
  echo #EXTM3U\r\n\
  echo #EXTINF:4.0,\r\n\
  echo seg_00000.ts\r\n\
)> \"%LAST%.tmp\"\r\n\
move /y \"%LAST%.tmp\" \"%LAST%\" >nul\r\n\
exit /b 0\r\n";
            std::fs::write(&p, script).unwrap();
            p.to_string_lossy().to_string()
        };

        #[cfg(unix)]
        let fake_ffmpeg = {
            use std::os::unix::fs::PermissionsExt;
            let p = tmp.join("fake_ffmpeg.sh");
            let script = "#!/bin/sh\n\
for arg in \"$@\"; do\n\
  if [ \"$arg\" = \"h264_nvenc\" ]; then\n\
    echo 'NVENC driver unavailable' >&2\n\
    exit 1\n\
  fi\n\
  last=\"$arg\"\n\
done\n\
printf '#EXTM3U\\n#EXTINF:4.0,\\nseg_00000.ts\\n' > \"$last\"\n\
exit 0\n";
            std::fs::write(&p, script).unwrap();
            let mut perms = std::fs::metadata(&p).unwrap().permissions();
            perms.set_mode(0o755);
            std::fs::set_permissions(&p, perms).unwrap();
            p.to_string_lossy().to_string()
        };

        let caps = HwAccelCapabilities {
            configured: HwAccelKind::Nvenc,
            active: HwAccelKind::Nvenc,
            ffmpeg_available: true,
            detected_encoders: vec!["h264_nvenc".into(), "libx264".into()],
            software_encoder: "libx264".into(),
        };
        let mgr = TranscodeManager::new(&tmp, fake_ffmpeg, &caps)
            .unwrap()
            .with_startup_timeout(Duration::from_secs(3));

        let info = mgr
            .create_session("/media/hdr.mkv".into(), QualityPreset::P720, None)
            .await
            .unwrap();
        // Confirmed automatic fallback to software encoder!
        assert_eq!(info.hwaccel, HwAccelKind::None);
        // index.m3u8 is already ready without immediate 404 race!
        let idx_path = mgr
            .resolve_artifact(&info.session_id, "index.m3u8")
            .await
            .unwrap();
        assert!(std::fs::read_to_string(idx_path)
            .unwrap()
            .contains("seg_00000.ts"));

        let _ = mgr.delete_session(&info.session_id).await;
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
