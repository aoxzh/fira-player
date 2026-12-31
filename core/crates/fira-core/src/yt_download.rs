// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Optional Built-in `yt-download` (`yt-dlp`) Plugin backend (`dev.fira.plugin.official-yt-download`).
//!
//! **Compliance & Security Invariants**:
//! - Strictly **OFF by default** (`plugins.official_yt_download_enabled != "true"`).
//! - Always hidden and rejected under [`DistributionChannel::AppStore`].
//! - Desktop platforms (`windows` / `macos` / `linux`) support local `yt-dlp` binary discovery,
//!   opt-in SHA-256-verified official binary installation into `<data_dir>/tools/`, URL probing,
//!   and concurrent downloads with live progress, cancel, retry, and subtitle bundling.
//! - Mobile platforms (`android` / `ios`) report `platformSupported: false` with structured
//!   `"mobile_sandbox_restricted"` / `"web_sniffer"` fallback guidance.
//! - Zero shell invocation: always executes `tokio::process::Command::new(&binary)` with `--`
//!   preceding user URLs, SSRF validation via [`crate::ssrf::validate_outbound_url`], and strict
//!   allowlists for format selectors, subtitle language codes, and browser cookie sources.

use crate::offline::OFFLINE_WIFI_ONLY_BLOCKED_ERR;
use crate::ssrf::{
    build_no_redirect_client, validate_outbound_url, validate_redirect_hop, OutboundUrlPolicy,
    MAX_OUTBOUND_REDIRECTS,
};
use crate::FiraCore;
use fira_plugin_host::DistributionChannel;
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, Result};
use futures_util::StreamExt;
use ring::digest::{Context as Sha256Context, SHA256};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::process::Command;
use tokio::sync::{watch, Semaphore};
use url::Url;
use uuid::Uuid;

/// Stable reverse-domain plugin ID for the Official Optional `yt-download` (`yt-dlp`) plugin.
pub const OFFICIAL_YT_DOWNLOAD_PLUGIN_ID: &str = "dev.fira.plugin.official-yt-download";

/// SQLite setting key for enabling/disabling the official `yt-download` plugin (default `"false"`).
pub const SETTING_YT_DOWNLOAD_ENABLED: &str = "plugins.official_yt_download_enabled";

/// SQLite setting key for user-configured custom `yt-dlp` binary path.
pub const SETTING_YT_DOWNLOAD_BINARY_PATH: &str = "plugins.yt_download.binary_path";

/// SQLite setting key for user-configured custom `ffmpeg` binary path.
pub const SETTING_YT_DOWNLOAD_FFMPEG_PATH: &str = "plugins.yt_download.ffmpeg_path";

/// SQLite setting key for default quality preset or format selector.
pub const SETTING_YT_DOWNLOAD_DEFAULT_FORMAT: &str = "plugins.yt_download.default_format";

/// SQLite setting key for embedding downloaded subtitles (`"true"` / `"false"`).
pub const SETTING_YT_DOWNLOAD_EMBED_SUBS: &str = "plugins.yt_download.embed_subtitles";

/// SQLite setting key for comma-separated default subtitle language codes.
pub const SETTING_YT_DOWNLOAD_SUB_LANGS: &str = "plugins.yt_download.subtitle_langs";

/// SQLite setting key for optional opt-in browser cookie source (`chrome`/`edge`/`firefox`/etc.).
pub const SETTING_YT_DOWNLOAD_COOKIES_BROWSER: &str = "plugins.yt_download.cookies_from_browser";

/// SQLite setting key for optional custom download output directory.
pub const SETTING_YT_DOWNLOAD_OUTPUT_DIR: &str = "plugins.yt_download.output_dir";

/// Zero-FRB query key: read `yt-download` environment, binary/ffmpeg status, and config.
pub const QUERY_YT_DOWNLOAD_STATUS: &str = "__fira_query__:yt_download:status";

/// Zero-FRB query key: list persisted `yt-download` tasks (newest first).
pub const QUERY_YT_DOWNLOAD_LIST: &str = "__fira_query__:yt_download:list";

/// Zero-FRB command key: update `yt-download` configuration settings.
pub const CMD_YT_DOWNLOAD_CONFIG: &str = "__fira_cmd__:yt_download:config";

/// Zero-FRB command key: download & SHA-256 verify official `yt-dlp` binary (Desktop only).
pub const CMD_YT_DOWNLOAD_INSTALL_BINARY: &str = "__fira_cmd__:yt_download:install_binary";

/// Zero-FRB command key: probe a webpage/video URL for formats, presets, and subtitles.
pub const CMD_YT_DOWNLOAD_PROBE: &str = "__fira_cmd__:yt_download:probe";

/// Zero-FRB command key: enqueue a `yt-dlp` offline download task.
pub const CMD_YT_DOWNLOAD_ENQUEUE: &str = "__fira_cmd__:yt_download:enqueue";

/// Zero-FRB command key: cancel an active or queued `yt-download` task.
pub const CMD_YT_DOWNLOAD_CANCEL: &str = "__fira_cmd__:yt_download:cancel";

/// Zero-FRB command key: retry a failed or cancelled `yt-download` task.
pub const CMD_YT_DOWNLOAD_RETRY: &str = "__fira_cmd__:yt_download:retry";

/// Zero-FRB command key: remove a `yt-download` task (optionally deleting downloaded media).
pub const CMD_YT_DOWNLOAD_REMOVE: &str = "__fira_cmd__:yt_download:remove";

/// Zero-FRB in-memory command result prefix (`__fira_cmd_result__:yt_download:<reqId>`).
pub const CMD_RESULT_YT_DOWNLOAD_PREFIX: &str = "__fira_cmd_result__:yt_download:";

/// Maximum concurrent `yt-dlp` download processes.
pub const MAX_CONCURRENT_YT_DOWNLOADS: usize = 2;

/// Default quality preset identifier when unset.
const DEFAULT_YT_FORMAT_PRESET: &str = "best_mp4";

/// Default subtitle languages when unset.
const DEFAULT_YT_SUB_LANGS: &str = "zh-Hans,zh-Hant,en,ja";

/// Probe timeout for `yt-dlp --dump-single-json`.
const YT_PROBE_TIMEOUT: Duration = Duration::from_secs(30);

/// Maximum stdout bytes accepted from `yt-dlp --dump-single-json` (16 MiB).
const YT_PROBE_MAX_STDOUT_BYTES: usize = 16 * 1024 * 1024;

/// Maximum binary size accepted for managed `yt-dlp` download (96 MiB).
const MAX_MANAGED_YTDLP_BINARY_BYTES: u64 = 96 * 1024 * 1024;

/// Maximum size for `SHA2-256SUMS` checksum manifest (512 KiB).
const MAX_CHECKSUM_MANIFEST_BYTES: usize = 512 * 1024;

/// Pinned official GitHub Release download base URL for `yt-dlp`.
const YTDLP_OFFICIAL_RELEASE_BASE: &str =
    "https://github.com/yt-dlp/yt-dlp/releases/latest/download";

/// Structured marker emitted by `--progress-template download:...`.
const FIRA_PROGRESS_PREFIX: &str = "FIRA_PROG|";

/// Structured marker emitted by `--progress-template postprocess:...`.
const FIRA_POSTPROCESS_PREFIX: &str = "FIRA_POST|";

/// Structured marker emitted by `--print after_move:...`.
const FIRA_FINAL_PATH_PREFIX: &str = "FIRA_FINAL|";

/// Allowed browser names for `--cookies-from-browser`.
const ALLOWED_COOKIE_BROWSERS: &[&str] = &[
    "chrome", "chromium", "edge", "firefox", "brave", "safari", "opera", "vivaldi",
];

/// Returns `true` when the current OS allows local `yt-dlp` binary execution.
pub const fn is_yt_download_platform_supported() -> bool {
    !cfg!(any(target_os = "android", target_os = "ios"))
}

/// Returns the official release asset filename for the current desktop OS/architecture.
pub fn official_ytdlp_asset_name() -> &'static str {
    if cfg!(target_os = "windows") {
        "yt-dlp.exe"
    } else if cfg!(target_os = "macos") {
        "yt-dlp_macos"
    } else if cfg!(all(target_os = "linux", target_arch = "aarch64")) {
        "yt-dlp_linux_aarch64"
    } else {
        "yt-dlp_linux"
    }
}

/// Returns the local `ffmpeg` executable filename for the current OS.
fn ffmpeg_binary_filename() -> &'static str {
    if cfg!(target_os = "windows") {
        "ffmpeg.exe"
    } else {
        "ffmpeg"
    }
}

/// Returns the system `PATH` lookup filename for `yt-dlp` (strictly executable binaries, never `.cmd`/`.bat`).
fn path_ytdlp_filename() -> &'static str {
    if cfg!(target_os = "windows") {
        "yt-dlp.exe"
    } else {
        "yt-dlp"
    }
}

/// Persisted configuration snapshot for the optional `yt-download` plugin.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtDownloadConfig {
    /// Optional user-configured explicit path to `yt-dlp` / `yt-dlp.exe`.
    pub binary_path: Option<String>,
    /// Optional user-configured explicit path to `ffmpeg` / `ffmpeg.exe`.
    pub ffmpeg_path: Option<String>,
    /// Default quality preset or validated format selector (e.g. `"best_mp4"`).
    pub default_format: String,
    /// Whether to embed downloaded subtitles into the output media container when `ffmpeg` is available.
    pub embed_subtitles: bool,
    /// Comma-separated default subtitle language codes (e.g. `"zh-Hans,zh-Hant,en,ja"`).
    pub subtitle_langs: String,
    /// Optional browser name for `--cookies-from-browser` (strict allowlist; default `None`).
    pub cookies_from_browser: Option<String>,
    /// Optional custom download output directory override (`None` = `<data_dir>/offline/yt_downloads`).
    pub output_dir: Option<String>,
}

impl Default for YtDownloadConfig {
    fn default() -> Self {
        Self {
            binary_path: None,
            ffmpeg_path: None,
            default_format: DEFAULT_YT_FORMAT_PRESET.to_string(),
            embed_subtitles: true,
            subtitle_langs: DEFAULT_YT_SUB_LANGS.to_string(),
            cookies_from_browser: None,
            output_dir: None,
        }
    }
}

/// Environment & binary readiness snapshot returned by `__fira_query__:yt_download:status`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtDlpEnvironmentStatus {
    /// Stable official plugin reverse-domain ID (`dev.fira.plugin.official-yt-download`).
    pub plugin_id: String,
    /// Effective enabled state (`false` if setting is off or blocked by `AppStore` channel).
    pub enabled: bool,
    /// Whether the active distribution channel permits this plugin (`false` in `AppStore`).
    pub channel_allowed: bool,
    /// Whether the host OS permits local `yt-dlp` binary execution (`true` on Desktop, `false` on Android/iOS).
    pub platform_supported: bool,
    /// Host operating system identifier (`windows` / `macos` / `linux` / `android` / `ios`).
    pub platform: String,
    /// Machine-readable reason when unavailable (`"app_store_restricted"` | `"mobile_sandbox_restricted"`).
    pub unsupported_reason: Option<String>,
    /// Suggested built-in fallback capability when restricted (`"web_sniffer"` on mobile).
    pub fallback_hint: Option<String>,
    /// Whether a usable `yt-dlp` binary was located.
    pub binary_found: bool,
    /// Resolved absolute path to the active `yt-dlp` binary, if found.
    pub binary_path: Option<String>,
    /// Detected `yt-dlp --version` string, if available.
    pub binary_version: Option<String>,
    /// `true` when the active binary is FirePlayer's managed copy inside `<data_dir>/tools/`.
    pub is_managed_binary: bool,
    /// Whether `ffmpeg` is available for DASH video+audio merging and subtitle embedding.
    pub ffmpeg_available: bool,
    /// Resolved absolute path to `ffmpeg`, if found.
    pub ffmpeg_path: Option<String>,
    /// Effective absolute directory where downloaded videos are saved.
    pub effective_output_dir: String,
    /// Current persisted plugin configuration.
    pub config: YtDownloadConfig,
}

/// Single media format entry returned by URL probing.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtFormatOption {
    /// Format identifier passed to `yt-dlp -f`.
    pub format_id: String,
    /// Container extension (e.g. `"mp4"`, `"webm"`, `"m4a"`).
    pub ext: String,
    /// Concise quality/resolution badge (e.g. `"1080p"`, `"1080p60"`, `"audio"`).
    pub resolution: String,
    /// Video width in pixels, if video.
    pub width: Option<u32>,
    /// Video height in pixels, if video.
    pub height: Option<u32>,
    /// Frame rate, if reported.
    pub fps: Option<f64>,
    /// Video codec string (`None` if audio-only).
    pub vcodec: Option<String>,
    /// Audio codec string (`None` if video-only).
    pub acodec: Option<String>,
    /// Exact or approximate file size in bytes.
    pub filesize_bytes: Option<u64>,
    /// `true` when `filesize_bytes` is estimated rather than exact.
    pub filesize_estimated: bool,
    /// Average total bitrate in kbps, if reported.
    pub tbr_kbps: Option<f64>,
    /// `true` for audio-only formats.
    pub is_audio_only: bool,
    /// `true` when the format includes an audio stream.
    pub has_audio: bool,
    /// `true` when the format includes a video stream.
    pub has_video: bool,
    /// `true` when the format is video-only and needs `ffmpeg` to merge audio.
    pub needs_merge: bool,
    /// Optional extractor format note (e.g. `"1080p"`, `"medium"`).
    pub note: Option<String>,
}

/// Curated one-tap quality preset derived from probed formats and `ffmpeg` availability.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtQualityPreset {
    /// Stable preset ID (e.g. `"best_mp4"`, `"best_1080p"`, `"audio_m4a"`).
    pub id: String,
    /// Human-readable display label (e.g. `"Best MP4 (1080p)"`).
    pub label: String,
    /// Validated `yt-dlp -f` format selector string.
    pub format_selector: String,
    /// `true` when this preset extracts audio only.
    pub audio_only: bool,
    /// `true` when this preset benefits from or requires `ffmpeg`.
    pub needs_ffmpeg: bool,
    /// Best-effort estimated byte size for UI preview.
    pub estimated_bytes: Option<u64>,
}

/// Subtitle track discovered during URL probing.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtSubtitleTrack {
    /// Language code (e.g. `"en"`, `"zh-Hans"`, `"ja"`).
    pub lang: String,
    /// Display name (or language code fallback).
    pub name: String,
    /// `true` for auto-generated captions (`automatic_captions`).
    pub is_auto: bool,
    /// Available subtitle formats reported by the extractor (e.g. `["vtt", "srt"]`).
    pub exts: Vec<String>,
}

/// Full metadata, formats, presets, and subtitle tracks returned by `__fira_cmd__:yt_download:probe`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtProbeInfo {
    /// Original submitted URL.
    pub url: String,
    /// Canonical webpage URL reported by `yt-dlp`.
    pub webpage_url: String,
    /// Media title.
    pub title: String,
    /// Channel / uploader display name.
    pub uploader: Option<String>,
    /// Duration in seconds.
    pub duration_sec: Option<f64>,
    /// Poster / thumbnail URL.
    pub thumbnail_url: Option<String>,
    /// Extractor name (e.g. `"Youtube"`, `"BiliBili"`).
    pub extractor: Option<String>,
    /// Whether `ffmpeg` is available on this machine for merging/converting.
    pub ffmpeg_available: bool,
    /// Sorted list of selectable individual streams.
    pub formats: Vec<YtFormatOption>,
    /// Curated quality presets tailored to available formats and `ffmpeg` availability.
    pub presets: Vec<YtQualityPreset>,
    /// Available manual and automatic subtitle tracks.
    pub subtitles: Vec<YtSubtitleTrack>,
}

/// Lifecycle state of a `yt-download` task.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum YtDownloadStatus {
    /// Waiting for a worker slot.
    Queued,
    /// Inspecting metadata before transfer.
    Probing,
    /// Actively transferring media bytes.
    Downloading,
    /// Post-processing / muxing audio+video or embedding subtitles.
    Merging,
    /// Completed and ready for offline playback.
    Completed,
    /// Failed with an error message (retryable).
    Failed,
    /// Manually cancelled by user.
    Cancelled,
}

impl YtDownloadStatus {
    /// Returns `true` for non-terminal in-flight statuses.
    pub const fn is_active(self) -> bool {
        matches!(
            self,
            Self::Queued | Self::Probing | Self::Downloading | Self::Merging
        )
    }
}

/// Persisted `yt-download` offline task record.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct YtDownloadTask {
    /// Stable task UUID.
    pub id: String,
    /// Validated webpage/video URL.
    pub url: String,
    /// Display title.
    pub title: String,
    /// Uploader / channel name.
    pub uploader: Option<String>,
    /// Thumbnail artwork URL.
    pub thumbnail_url: Option<String>,
    /// Validated `yt-dlp -f` selector used for this task.
    pub format_selector: String,
    /// Human-readable quality badge (e.g. `"1080p MP4"`).
    pub quality_label: String,
    /// Whether audio-only extraction was requested.
    pub audio_only: bool,
    /// Selected subtitle language codes.
    pub subtitle_langs: Vec<String>,
    /// Whether subtitle embedding was requested.
    pub embed_subtitles: bool,
    /// Current lifecycle state.
    pub status: YtDownloadStatus,
    /// Fractional download progress (`0.0..=1.0`).
    pub progress: f64,
    /// Downloaded bytes so far.
    pub bytes_done: u64,
    /// Total expected or estimated bytes (`0` when unknown).
    pub bytes_total: u64,
    /// Current transfer speed in bytes/sec, if known.
    pub speed_bps: Option<u64>,
    /// Estimated time remaining in seconds, if known.
    pub eta_seconds: Option<u64>,
    /// Final local file path once completed.
    pub local_path: Option<String>,
    /// Container extension (e.g. `"mp4"`, `"mkv"`, `"m4a"`, `"mp3"`).
    pub container: String,
    /// Downloaded sidecar subtitle absolute paths, if any.
    pub subtitle_paths: Vec<String>,
    /// Failure description, if failed.
    pub error: Option<String>,
    /// Creation timestamp (Unix milliseconds).
    pub created_at: i64,
    /// Last update timestamp (Unix milliseconds).
    pub updated_at: i64,
}

struct ActiveYtDownload {
    generation: u64,
    tx: watch::Sender<bool>,
}

/// Runtime manager owning active `yt-dlp` download handles and persisted queue state.
///
/// Strict lock acquisition order (deadlock-free): `persist_lock` -> `active_cancels` -> `tasks`.
pub(crate) struct YtDownloadHub {
    tasks_file: PathBuf,
    persist_lock: Mutex<()>,
    next_generation: AtomicU64,
    active_cancels: Mutex<HashMap<String, ActiveYtDownload>>,
    tasks: RwLock<Vec<YtDownloadTask>>,
    semaphore: Arc<Semaphore>,
}

impl YtDownloadHub {
    /// Creates and hydrates the hub from `<data_dir>/offline/yt_downloads/tasks.json`,
    /// reconciling any interrupted active tasks from a prior crash/exit into `failed`.
    pub(crate) fn open(data_dir: &Path) -> Self {
        let tasks_file = data_dir
            .join("offline")
            .join("yt_downloads")
            .join("tasks.json");
        let mut tasks = load_tasks_from_disk(&tasks_file);
        let reconciled = reconcile_interrupted_tasks_in_place(&mut tasks);
        if reconciled > 0 {
            let _ = save_tasks_to_disk(&tasks_file, &tasks);
        }
        Self {
            tasks_file,
            persist_lock: Mutex::new(()),
            next_generation: AtomicU64::new(0),
            active_cancels: Mutex::new(HashMap::new()),
            tasks: RwLock::new(tasks),
            semaphore: Arc::new(Semaphore::new(MAX_CONCURRENT_YT_DOWNLOADS)),
        }
    }

    fn snapshot_tasks(&self) -> Vec<YtDownloadTask> {
        let mut list = self
            .tasks
            .read()
            .map(|guard| guard.clone())
            .unwrap_or_default();
        list.sort_by_key(|a| std::cmp::Reverse(a.created_at));
        list
    }

    fn get_task(&self, task_id: &str) -> Option<YtDownloadTask> {
        self.tasks
            .read()
            .ok()
            .and_then(|g| g.iter().find(|t| t.id == task_id).cloned())
    }

    fn upsert_task(&self, task: YtDownloadTask, persist: bool) {
        let _persist_guard = persist.then(|| self.persist_lock.lock().ok()).flatten();
        let snapshot = if let Ok(mut guard) = self.tasks.write() {
            if let Some(slot) = guard.iter_mut().find(|t| t.id == task.id) {
                *slot = task;
            } else {
                guard.insert(0, task);
            }
            guard.sort_by_key(|a| std::cmp::Reverse(a.created_at));
            persist.then(|| guard.clone())
        } else {
            None
        };
        if let Some(list) = snapshot {
            let _ = save_tasks_to_disk(&self.tasks_file, &list);
        }
    }

    fn mutate_task<F>(&self, task_id: &str, persist: bool, f: F) -> Option<YtDownloadTask>
    where
        F: FnOnce(&mut YtDownloadTask),
    {
        let _persist_guard = persist.then(|| self.persist_lock.lock().ok()).flatten();
        let (updated, snapshot) = if let Ok(mut guard) = self.tasks.write() {
            if let Some(slot) = guard.iter_mut().find(|t| t.id == task_id) {
                f(slot);
                let cloned = slot.clone();
                let snap = persist.then(|| guard.clone());
                (Some(cloned), snap)
            } else {
                (None, None)
            }
        } else {
            (None, None)
        };
        if let Some(list) = snapshot {
            let _ = save_tasks_to_disk(&self.tasks_file, &list);
        }
        updated
    }

    /// Mutates a task only if `generation` is still the active worker generation for `task_id`.
    /// Prevents a stale exiting worker from clobbering a restarted retry worker or post-reset state.
    fn mutate_task_for_generation<F>(
        &self,
        task_id: &str,
        generation: u64,
        persist: bool,
        f: F,
    ) -> Option<YtDownloadTask>
    where
        F: FnOnce(&mut YtDownloadTask),
    {
        let _persist_guard = persist.then(|| self.persist_lock.lock().ok()).flatten();
        let (updated, snapshot) = {
            let Ok(cancels) = self.active_cancels.lock() else {
                return None;
            };
            if !cancels
                .get(task_id)
                .is_some_and(|active| active.generation == generation)
            {
                return None;
            }
            if let Ok(mut guard) = self.tasks.write() {
                if let Some(slot) = guard.iter_mut().find(|t| t.id == task_id) {
                    f(slot);
                    let cloned = slot.clone();
                    let snap = persist.then(|| guard.clone());
                    (Some(cloned), snap)
                } else {
                    (None, None)
                }
            } else {
                (None, None)
            }
        };
        if let Some(list) = snapshot {
            let _ = save_tasks_to_disk(&self.tasks_file, &list);
        }
        updated
    }

    fn remove_task(&self, task_id: &str) -> Option<YtDownloadTask> {
        let _persist_guard = self.persist_lock.lock().ok();
        if let Ok(mut cancels) = self.active_cancels.lock() {
            if let Some(active) = cancels.remove(task_id) {
                let _ = active.tx.send(true);
            }
        }
        let (removed, snapshot) = if let Ok(mut guard) = self.tasks.write() {
            if let Some(pos) = guard.iter().position(|t| t.id == task_id) {
                let item = guard.remove(pos);
                let snap = guard.clone();
                (Some(item), Some(snap))
            } else {
                (None, None)
            }
        } else {
            (None, None)
        };
        if let Some(list) = snapshot {
            let _ = save_tasks_to_disk(&self.tasks_file, &list);
        }
        removed
    }

    fn register_cancel(&self, task_id: &str) -> (u64, watch::Receiver<bool>) {
        let generation = self.next_generation.fetch_add(1, Ordering::Relaxed) + 1;
        let (tx, rx) = watch::channel(false);
        if let Ok(mut guard) = self.active_cancels.lock() {
            if let Some(prev) =
                guard.insert(task_id.to_string(), ActiveYtDownload { generation, tx })
            {
                let _ = prev.tx.send(true);
            }
        }
        (generation, rx)
    }

    fn signal_cancel(&self, task_id: &str) -> bool {
        if let Ok(guard) = self.active_cancels.lock() {
            if let Some(active) = guard.get(task_id) {
                let _ = active.tx.send(true);
                return true;
            }
        }
        false
    }

    fn is_current_generation(&self, task_id: &str, generation: u64) -> bool {
        self.active_cancels
            .lock()
            .map(|guard| {
                guard
                    .get(task_id)
                    .is_some_and(|active| active.generation == generation)
            })
            .unwrap_or(false)
    }

    /// Removes the active slot ONLY when it still belongs to `generation`,
    /// preventing a stale exiting worker from deleting a newer retry worker's handle.
    fn finish_active(&self, task_id: &str, generation: u64) {
        if let Ok(mut guard) = self.active_cancels.lock() {
            if guard
                .get(task_id)
                .is_some_and(|active| active.generation == generation)
            {
                guard.remove(task_id);
            }
        }
    }

    /// Cancels all active downloads and wipes in-memory + persisted task state (for `reset_all_data`).
    pub(crate) fn clear_all(&self) {
        let _persist_guard = self.persist_lock.lock().ok();
        if let Ok(mut cancels) = self.active_cancels.lock() {
            for (_, active) in cancels.drain() {
                let _ = active.tx.send(true);
            }
        }
        if let Ok(mut guard) = self.tasks.write() {
            guard.clear();
        }
        let _ = std::fs::remove_file(&self.tasks_file);
    }
}

/// Reconciles any non-terminal tasks left over from a previous run into `Failed`.
pub fn reconcile_interrupted_tasks_in_place(tasks: &mut [YtDownloadTask]) -> usize {
    let mut count = 0usize;
    let now = now_ms();
    for task in tasks.iter_mut() {
        if task.status.is_active() {
            task.status = YtDownloadStatus::Failed;
            task.speed_bps = None;
            task.eta_seconds = None;
            task.error = Some("Interrupted when app closed; retry to resume".to_string());
            task.updated_at = now;
            count += 1;
        }
    }
    count
}

fn load_tasks_from_disk(path: &Path) -> Vec<YtDownloadTask> {
    let Ok(raw) = std::fs::read_to_string(path) else {
        return Vec::new();
    };
    serde_json::from_str::<Vec<YtDownloadTask>>(&raw).unwrap_or_default()
}

fn save_tasks_to_disk(path: &Path, tasks: &[YtDownloadTask]) -> Result<()> {
    let Some(parent) = path.parent() else {
        return Err(FiraError::invalid(
            "tasks.json path missing parent directory",
        ));
    };
    std::fs::create_dir_all(parent)?;
    let bytes = serde_json::to_vec_pretty(tasks)
        .map_err(|e| FiraError::internal(format!("encode yt_download tasks: {e}")))?;
    let tmp = parent.join(format!("tasks.{}.tmp", Uuid::new_v4()));
    std::fs::write(&tmp, bytes)?;
    if path.exists() {
        let _ = std::fs::remove_file(path);
    }
    if let Err(err) = std::fs::rename(&tmp, path) {
        let _ = std::fs::remove_file(&tmp);
        return Err(err.into());
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Validation & Parsing Utilities
// ---------------------------------------------------------------------------

/// Validates a user-submitted video/webpage URL against SSRF and CLI flag-injection.
pub fn validate_yt_video_url(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("video URL cannot be empty"));
    }
    if trimmed.len() > 2048 {
        return Err(FiraError::invalid("video URL exceeds 2048 character limit"));
    }
    if trimmed.starts_with('-') {
        return Err(FiraError::invalid(
            "video URL must start with http:// or https://",
        ));
    }
    if trimmed.chars().any(|c| c.is_control()) {
        return Err(FiraError::invalid(
            "video URL contains invalid control characters",
        ));
    }
    let parsed = validate_outbound_url(trimmed, OutboundUrlPolicy::PublicHttpOrHttps)?;
    Ok(parsed.to_string())
}

/// Validates a `yt-dlp -f` format selector against a strict allowlist (prevents option/shell injection).
pub fn validate_format_selector(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 128 {
        return Err(FiraError::invalid(
            "format selector must be 1..=128 characters",
        ));
    }
    if trimmed.starts_with('-') {
        return Err(FiraError::invalid("format selector cannot start with '-'"));
    }
    let all_safe = trimmed.chars().all(|c| {
        c.is_ascii_alphanumeric()
            || matches!(
                c,
                '_' | '+' | '/' | '[' | ']' | '=' | '<' | '>' | '.' | ',' | ':' | '-' | '?' | '*'
            )
    });
    if !all_safe {
        return Err(FiraError::invalid(format!(
            "format selector contains disallowed characters: {trimmed}"
        )));
    }
    Ok(trimmed.to_string())
}

/// Validates a single subtitle language code (e.g. `en`, `zh-Hans`, `ja`, `en.*`).
pub fn validate_subtitle_lang(raw: &str) -> Result<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.len() > 32 {
        return Err(FiraError::invalid(
            "subtitle language code must be 1..=32 characters",
        ));
    }
    if trimmed.starts_with('-') {
        return Err(FiraError::invalid(
            "subtitle language code cannot start with '-'",
        ));
    }
    let all_safe = trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | '*'));
    if !all_safe {
        return Err(FiraError::invalid(format!(
            "invalid subtitle language code: {trimmed}"
        )));
    }
    Ok(trimmed.to_string())
}

/// Validates a comma-separated list of subtitle language codes.
pub fn validate_subtitle_langs_csv(raw: &str) -> Result<Vec<String>> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for part in raw.split(',') {
        let trimmed = part.trim();
        if trimmed.is_empty() {
            continue;
        }
        let valid = validate_subtitle_lang(trimmed)?;
        let key = valid.to_ascii_lowercase();
        if seen.insert(key) {
            out.push(valid);
        }
        if out.len() >= 12 {
            break;
        }
    }
    Ok(out)
}

/// Validates an optional `--cookies-from-browser` value against a strict browser allowlist.
pub fn validate_cookies_from_browser(raw: &str) -> Result<String> {
    let lower = raw.trim().to_ascii_lowercase();
    if ALLOWED_COOKIE_BROWSERS.contains(&lower.as_str()) {
        Ok(lower)
    } else {
        Err(FiraError::invalid(format!(
            "unsupported cookiesFromBrowser value '{raw}'; allowed: {}",
            ALLOWED_COOKIE_BROWSERS.join(", ")
        )))
    }
}

/// Validates an optional custom output directory path (absolute, no `..`, no NUL).
pub fn validate_custom_output_dir(raw: &str) -> Result<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err(FiraError::invalid("invalid output directory path"));
    }
    let path = PathBuf::from(trimmed);
    if !path.is_absolute() {
        return Err(FiraError::invalid(
            "output directory must be an absolute path",
        ));
    }
    if path.components().any(|c| matches!(c, Component::ParentDir)) {
        return Err(FiraError::invalid(
            "output directory must not contain '..' parent traversal",
        ));
    }
    Ok(path)
}

/// Validates a user-configured binary path (`yt-dlp` / `ffmpeg`): absolute, no `..`, no script/shell extensions.
pub fn validate_custom_binary_path(raw: &str) -> Result<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err(FiraError::invalid("invalid binary path"));
    }
    let path = PathBuf::from(trimmed);
    if !path.is_absolute() {
        return Err(FiraError::invalid("binary path must be an absolute path"));
    }
    if path.components().any(|c| matches!(c, Component::ParentDir)) {
        return Err(FiraError::invalid("binary path must not contain '..'"));
    }
    if let Some(file_name) = path.file_name().and_then(|s| s.to_str()) {
        // Strip trailing dots/spaces so Windows trailing-dot aliases (e.g. `yt-dlp.bat.`) cannot bypass the check.
        let normalized = file_name.trim_end_matches(['.', ' ']);
        if let Some((_, ext)) = normalized.rsplit_once('.') {
            let lower = ext.to_ascii_lowercase();
            if matches!(
                lower.as_str(),
                "bat" | "cmd" | "ps1" | "vbs" | "vbe" | "js" | "jse" | "wsf" | "wsh"
            ) {
                return Err(FiraError::invalid(
                    "shell/script wrapper extensions are not permitted for binary paths",
                ));
            }
        }
    }
    Ok(path)
}

/// Checks whether a URL host belongs to official GitHub Release download domains.
pub fn is_allowed_ytdlp_release_host(url: &Url) -> bool {
    if url.scheme() != "https" {
        return false;
    }
    let Some(host) = url.host_str() else {
        return false;
    };
    let lower = host.to_ascii_lowercase();
    matches!(
        lower.as_str(),
        "github.com"
            | "objects.githubusercontent.com"
            | "release-assets.githubusercontent.com"
            | "github-releases.githubusercontent.com"
    )
}

/// Extracts the expected lowercase hex SHA-256 digest for `asset_name` from a `SHA2-256SUMS` file.
pub fn parse_sha256_sums_entry(sums_content: &str, asset_name: &str) -> Option<String> {
    for raw_line in sums_content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let mut parts = line.split_whitespace();
        let hash = parts.next()?;
        let name = parts.next()?.trim_start_matches('*');
        if name == asset_name && hash.len() == 64 && hash.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Some(hash.to_ascii_lowercase());
        }
    }
    None
}

/// Resolves a preset keyword (`best_mp4`, `best_1080p`, etc.) into a concrete `yt-dlp -f` selector.
pub fn resolve_preset_format_selector(selector_or_preset: &str, ffmpeg_available: bool) -> String {
    match selector_or_preset.trim() {
        "" | "best_mp4" => {
            if ffmpeg_available {
                "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b".to_string()
            } else {
                "b[ext=mp4]/b".to_string()
            }
        }
        "best_2160p" => {
            if ffmpeg_available {
                "bv*[height<=2160][ext=mp4]+ba[ext=m4a]/b[height<=2160][ext=mp4]/bv*[height<=2160]+ba/b[height<=2160]/b".to_string()
            } else {
                "b[height<=2160][ext=mp4]/b[height<=2160]/b".to_string()
            }
        }
        "best_1440p" => {
            if ffmpeg_available {
                "bv*[height<=1440][ext=mp4]+ba[ext=m4a]/b[height<=1440][ext=mp4]/bv*[height<=1440]+ba/b[height<=1440]/b".to_string()
            } else {
                "b[height<=1440][ext=mp4]/b[height<=1440]/b".to_string()
            }
        }
        "best_1080p" => {
            if ffmpeg_available {
                "bv*[height<=1080][ext=mp4]+ba[ext=m4a]/b[height<=1080][ext=mp4]/bv*[height<=1080]+ba/b[height<=1080]/b".to_string()
            } else {
                "b[height<=1080][ext=mp4]/b[height<=1080]/b".to_string()
            }
        }
        "best_720p" => {
            if ffmpeg_available {
                "bv*[height<=720][ext=mp4]+ba[ext=m4a]/b[height<=720][ext=mp4]/bv*[height<=720]+ba/b[height<=720]/b".to_string()
            } else {
                "b[height<=720][ext=mp4]/b[height<=720]/b".to_string()
            }
        }
        "best_480p" => {
            if ffmpeg_available {
                "bv*[height<=480][ext=mp4]+ba[ext=m4a]/b[height<=480][ext=mp4]/bv*[height<=480]+ba/b[height<=480]/b".to_string()
            } else {
                "b[height<=480][ext=mp4]/b[height<=480]/b".to_string()
            }
        }
        "audio_m4a" => "ba[ext=m4a]/ba/b".to_string(),
        "audio_mp3" => "ba[ext=mp3]/ba/b".to_string(),
        other => other.to_string(),
    }
}

/// Parsed single line from `yt-dlp --progress-template "download:FIRA_PROG|..."`.
#[derive(Debug, Clone, PartialEq)]
pub struct ParsedYtProgressLine {
    /// Raw status (`"downloading"` | `"finished"`).
    pub status: String,
    /// Downloaded bytes so far.
    pub bytes_done: u64,
    /// Exact or estimated total bytes (`0` if unknown).
    pub bytes_total: u64,
    /// Fractional progress (`0.0..=1.0`).
    pub progress: f64,
    /// Transfer speed in bytes/sec.
    pub speed_bps: Option<u64>,
    /// Remaining ETA in seconds.
    pub eta_seconds: Option<u64>,
}

/// Parses a structured `FIRA_PROG|...` line emitted by `yt-dlp`.
pub fn parse_ytdlp_progress_line(line: &str) -> Option<ParsedYtProgressLine> {
    let payload = line.trim().strip_prefix(FIRA_PROGRESS_PREFIX)?;
    let parts: Vec<&str> = payload.split('|').collect();
    if parts.len() < 6 {
        return None;
    }
    let status = parts[0].trim().to_ascii_lowercase();
    let bytes_done = parse_optional_u64_num(parts[1]).unwrap_or(0);
    let total_exact = parse_optional_u64_num(parts[2]).unwrap_or(0);
    let total_est = parse_optional_u64_num(parts[3]).unwrap_or(0);
    let bytes_total = if total_exact > 0 {
        total_exact
    } else {
        total_est.max(bytes_done)
    };
    let speed_bps = parse_optional_u64_num(parts[4]);
    let eta_seconds = parse_optional_u64_num(parts[5]);
    let progress = if status == "finished" {
        1.0
    } else if bytes_total > 0 {
        (bytes_done as f64 / bytes_total as f64).clamp(0.0, 1.0)
    } else {
        0.0
    };
    Some(ParsedYtProgressLine {
        status,
        bytes_done,
        bytes_total,
        progress,
        speed_bps,
        eta_seconds,
    })
}

/// Parses a `FIRA_FINAL|<filepath>` output line emitted by `yt-dlp --print after_move:...`.
pub fn parse_ytdlp_final_path_line(line: &str) -> Option<String> {
    let raw = line.trim().strip_prefix(FIRA_FINAL_PATH_PREFIX)?.trim();
    if raw.is_empty() || raw.eq_ignore_ascii_case("na") || raw.eq_ignore_ascii_case("none") {
        None
    } else {
        Some(raw.to_string())
    }
}

fn parse_optional_u64_num(raw: &str) -> Option<u64> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("na")
        || trimmed.eq_ignore_ascii_case("none")
        || trimmed.eq_ignore_ascii_case("unknown")
    {
        return None;
    }
    if let Ok(v) = trimmed.parse::<u64>() {
        return Some(v);
    }
    let f = trimmed.parse::<f64>().ok()?;
    if f.is_finite() && f >= 0.0 {
        Some(f.round() as u64)
    } else {
        None
    }
}

/// Parses `yt-dlp --dump-single-json` output into structured [`YtProbeInfo`].
pub fn parse_ytdlp_probe_json(
    raw_json: &str,
    requested_url: &str,
    ffmpeg_available: bool,
) -> Result<YtProbeInfo> {
    let root: Value = serde_json::from_str(raw_json)
        .map_err(|e| FiraError::invalid(format!("failed to decode yt-dlp JSON metadata: {e}")))?;
    let webpage_url = root
        .get("webpage_url")
        .or_else(|| root.get("original_url"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(requested_url)
        .to_string();
    let title = root
        .get("title")
        .or_else(|| root.get("fulltitle"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Video")
        .to_string();
    let uploader = root
        .get("uploader")
        .or_else(|| root.get("channel"))
        .or_else(|| root.get("creator"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);
    let duration_sec = root
        .get("duration")
        .and_then(Value::as_f64)
        .filter(|d| d.is_finite() && *d > 0.0);
    let thumbnail_url = root
        .get("thumbnail")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| s.starts_with("http://") || s.starts_with("https://"))
        .map(ToString::to_string);
    let extractor = root
        .get("extractor_key")
        .or_else(|| root.get("extractor"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);

    let mut formats = Vec::new();
    let mut seen_format_ids = HashSet::new();
    if let Some(raw_formats) = root.get("formats").and_then(Value::as_array) {
        for f in raw_formats {
            let Some(format_id) = f
                .get("format_id")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
            else {
                continue;
            };
            if validate_format_selector(format_id).is_err() {
                continue;
            }
            if !seen_format_ids.insert(format_id.to_string()) {
                continue;
            }
            let ext = f
                .get("ext")
                .and_then(Value::as_str)
                .map(|s| s.trim().to_ascii_lowercase())
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| "mp4".to_string());
            if ext == "mhtml" || ext == "jpg" || ext == "webp" || ext == "png" {
                continue;
            }
            let vcodec = f
                .get("vcodec")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("none"))
                .map(ToString::to_string);
            let acodec = f
                .get("acodec")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("none"))
                .map(ToString::to_string);
            let width = f
                .get("width")
                .and_then(Value::as_u64)
                .and_then(|v| u32::try_from(v).ok())
                .filter(|&w| w > 0);
            let height = f
                .get("height")
                .and_then(Value::as_u64)
                .and_then(|v| u32::try_from(v).ok())
                .filter(|&h| h > 0);
            let fps = f
                .get("fps")
                .and_then(Value::as_f64)
                .filter(|v| v.is_finite() && *v > 0.0);
            let has_video = vcodec.is_some() || height.is_some();
            let has_audio = acodec.is_some()
                || (!has_video
                    && matches!(
                        ext.as_str(),
                        "m4a" | "mp3" | "opus" | "aac" | "flac" | "ogg" | "wav"
                    ));
            if !has_video && !has_audio {
                continue;
            }
            let is_audio_only = !has_video && has_audio;
            let needs_merge = has_video && !has_audio;
            let tbr_kbps = f
                .get("tbr")
                .or_else(|| f.get("abr"))
                .or_else(|| f.get("vbr"))
                .and_then(Value::as_f64)
                .filter(|v| v.is_finite() && *v > 0.0);
            let exact_size = f.get("filesize").and_then(Value::as_u64).filter(|&s| s > 0);
            let approx_size = f
                .get("filesize_approx")
                .and_then(Value::as_u64)
                .filter(|&s| s > 0)
                .or_else(|| match (tbr_kbps, duration_sec) {
                    (Some(kbps), Some(dur)) => {
                        let est = ((kbps * 1000.0 / 8.0) * dur).round();
                        if est.is_finite() && est > 0.0 {
                            Some(est as u64)
                        } else {
                            None
                        }
                    }
                    _ => None,
                });
            let (filesize_bytes, filesize_estimated) = if let Some(sz) = exact_size {
                (Some(sz), false)
            } else {
                (approx_size, approx_size.is_some())
            };
            let note = f
                .get("format_note")
                .and_then(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let resolution = if is_audio_only {
                match tbr_kbps {
                    Some(k) => format!("Audio {} kbps", k.round() as u32),
                    None => "Audio".to_string(),
                }
            } else if let Some(h) = height {
                if fps.is_some_and(|rate| rate >= 48.0) {
                    format!("{h}p{}", fps.map(|r| r.round() as u32).unwrap_or(60))
                } else {
                    format!("{h}p")
                }
            } else {
                note.clone().unwrap_or_else(|| "Video".to_string())
            };
            formats.push(YtFormatOption {
                format_id: format_id.to_string(),
                ext,
                resolution,
                width,
                height,
                fps,
                vcodec,
                acodec,
                filesize_bytes,
                filesize_estimated,
                tbr_kbps,
                is_audio_only,
                has_audio,
                has_video,
                needs_merge,
                note,
            });
        }
    }

    // Sort: video before audio-only, higher height -> higher fps -> muxed -> mp4 -> higher bitrate.
    formats.sort_by(|a, b| {
        a.is_audio_only
            .cmp(&b.is_audio_only)
            .then_with(|| b.height.unwrap_or(0).cmp(&a.height.unwrap_or(0)))
            .then_with(|| b.fps.unwrap_or(0.0).total_cmp(&a.fps.unwrap_or(0.0)))
            .then_with(|| a.needs_merge.cmp(&b.needs_merge))
            .then_with(|| (b.ext == "mp4").cmp(&(a.ext == "mp4")))
            .then_with(|| {
                b.tbr_kbps
                    .unwrap_or(0.0)
                    .total_cmp(&a.tbr_kbps.unwrap_or(0.0))
            })
    });
    formats.truncate(40);

    let presets = build_quality_presets(&formats, ffmpeg_available);
    let subtitles = parse_subtitle_tracks(&root);

    Ok(YtProbeInfo {
        url: requested_url.to_string(),
        webpage_url,
        title,
        uploader,
        duration_sec,
        thumbnail_url,
        extractor,
        ffmpeg_available,
        formats,
        presets,
        subtitles,
    })
}

/// Builds curated quick-pick quality presets tailored to probed formats and `ffmpeg` availability.
pub fn build_quality_presets(
    formats: &[YtFormatOption],
    ffmpeg_available: bool,
) -> Vec<YtQualityPreset> {
    let best_audio_bytes = formats
        .iter()
        .filter(|f| f.is_audio_only)
        .filter_map(|f| f.filesize_bytes)
        .max();

    let estimate_for_cap = |max_height: Option<u32>| -> Option<u64> {
        let best_video = formats
            .iter()
            .filter(|f| {
                f.has_video
                    && max_height.is_none_or(|cap| f.height.unwrap_or(0) <= cap)
                    && (ffmpeg_available || !f.needs_merge)
            })
            .max_by(|a, b| {
                a.height
                    .unwrap_or(0)
                    .cmp(&b.height.unwrap_or(0))
                    .then_with(|| {
                        a.tbr_kbps
                            .unwrap_or(0.0)
                            .total_cmp(&b.tbr_kbps.unwrap_or(0.0))
                    })
            })?;
        let vbytes = best_video.filesize_bytes?;
        if best_video.needs_merge {
            Some(vbytes.saturating_add(best_audio_bytes.unwrap_or(0)))
        } else {
            Some(vbytes)
        }
    };

    let max_video_height = formats
        .iter()
        .filter(|f| f.has_video && (ffmpeg_available || !f.needs_merge))
        .filter_map(|f| f.height)
        .max();

    let mut presets = vec![YtQualityPreset {
        id: "best_mp4".to_string(),
        label: match max_video_height {
            Some(h) => format!("Best MP4 ({h}p)"),
            None => "Best Available (MP4)".to_string(),
        },
        format_selector: resolve_preset_format_selector("best_mp4", ffmpeg_available),
        audio_only: false,
        needs_ffmpeg: ffmpeg_available,
        estimated_bytes: estimate_for_cap(None),
    }];

    let available_heights: HashSet<u32> = formats
        .iter()
        .filter(|f| f.has_video)
        .filter_map(|f| f.height)
        .collect();

    for tier in [2160u32, 1440, 1080, 720, 480] {
        let should_include =
            available_heights.iter().any(|&h| h >= tier) || (tier == 1080 || tier == 720);
        if !should_include {
            continue;
        }
        let id = format!("best_{tier}p");
        presets.push(YtQualityPreset {
            label: format!("{tier}p MP4"),
            format_selector: resolve_preset_format_selector(&id, ffmpeg_available),
            id,
            audio_only: false,
            needs_ffmpeg: ffmpeg_available,
            estimated_bytes: estimate_for_cap(Some(tier)),
        });
    }

    presets.push(YtQualityPreset {
        id: "audio_m4a".to_string(),
        label: "Audio Only (M4A)".to_string(),
        format_selector: resolve_preset_format_selector("audio_m4a", ffmpeg_available),
        audio_only: true,
        needs_ffmpeg: false,
        estimated_bytes: best_audio_bytes,
    });
    if ffmpeg_available {
        presets.push(YtQualityPreset {
            id: "audio_mp3".to_string(),
            label: "Audio Only (MP3)".to_string(),
            format_selector: resolve_preset_format_selector("audio_mp3", ffmpeg_available),
            audio_only: true,
            needs_ffmpeg: true,
            estimated_bytes: best_audio_bytes,
        });
    }

    presets
}

fn parse_subtitle_tracks(root: &Value) -> Vec<YtSubtitleTrack> {
    let mut tracks = Vec::new();
    let mut seen = HashSet::new();
    for (field, is_auto) in [("subtitles", false), ("automatic_captions", true)] {
        let Some(map) = root.get(field).and_then(Value::as_object) else {
            continue;
        };
        for (lang, entries_val) in map {
            let trimmed_lang = lang.trim();
            if validate_subtitle_lang(trimmed_lang).is_err() {
                continue;
            }
            if !seen.insert((trimmed_lang.to_ascii_lowercase(), is_auto)) {
                continue;
            }
            let mut name = trimmed_lang.to_string();
            let mut exts = Vec::new();
            if let Some(arr) = entries_val.as_array() {
                for item in arr {
                    if let Some(n) = item
                        .get("name")
                        .and_then(Value::as_str)
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                    {
                        if name == trimmed_lang {
                            name = n.to_string();
                        }
                    }
                    if let Some(ext) = item
                        .get("ext")
                        .and_then(Value::as_str)
                        .map(|s| s.trim().to_ascii_lowercase())
                        .filter(|s| !s.is_empty())
                    {
                        if !exts.contains(&ext) {
                            exts.push(ext);
                        }
                    }
                }
            }
            tracks.push(YtSubtitleTrack {
                lang: trimmed_lang.to_string(),
                name,
                is_auto,
                exts,
            });
        }
    }

    let priority_rank = |lang: &str| -> u8 {
        let l = lang.to_ascii_lowercase();
        if l.starts_with("zh-hans") || l == "zh-cn" || l == "zh" {
            0
        } else if l.starts_with("zh-hant") || l == "zh-tw" || l == "zh-hk" {
            1
        } else if l == "en" || l.starts_with("en-") {
            2
        } else if l == "ja" || l.starts_with("ja-") {
            3
        } else {
            10
        }
    };

    tracks.sort_by(|a, b| {
        a.is_auto
            .cmp(&b.is_auto)
            .then_with(|| priority_rank(&a.lang).cmp(&priority_rank(&b.lang)))
            .then_with(|| a.lang.cmp(&b.lang))
    });
    tracks.truncate(40);
    tracks
}

fn sanitize_filename_stem(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len().min(64));
    let mut prev_sep = false;
    for ch in raw.chars() {
        if out.len() >= 64 {
            break;
        }
        if ch.is_ascii_alphanumeric()
            || (!ch.is_ascii() && !ch.is_control() && ch != '/' && ch != '\\')
        {
            out.push(ch);
            prev_sep = false;
        } else if matches!(ch, ' ' | '-' | '_' | '.') && !prev_sep && !out.is_empty() {
            out.push('_');
            prev_sep = true;
        }
    }
    let trimmed = out.trim_matches(['_', '.', '-']).to_string();
    if trimmed.is_empty() {
        "video".to_string()
    } else {
        trimmed
    }
}

fn infer_container_from_path_or_task(
    path: Option<&str>,
    audio_only: bool,
    format_selector: &str,
) -> String {
    if let Some(p) = path {
        if let Some(ext) = Path::new(p).extension().and_then(|s| s.to_str()) {
            let lower = ext.trim().to_ascii_lowercase();
            if !lower.is_empty() {
                return lower;
            }
        }
    }
    let lower = format_selector.to_ascii_lowercase();
    if audio_only {
        if lower.contains("mp3") {
            return "mp3".to_string();
        }
        return "m4a".to_string();
    }
    if lower.contains("webm") {
        "webm".to_string()
    } else if lower.contains("mkv") {
        "mkv".to_string()
    } else {
        "mp4".to_string()
    }
}

fn find_in_system_path(executable_name: &str) -> Option<PathBuf> {
    let path_env = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&path_env) {
        let candidate = dir.join(executable_name);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    None
}

fn configure_hidden_command(binary: &Path) -> Command {
    let mut cmd = Command::new(binary);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    #[cfg(windows)]
    {
        // CREATE_NO_WINDOW prevents flashing console windows on Windows GUI builds.
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

async fn probe_binary_version(binary: &Path) -> Option<String> {
    let mut cmd = configure_hidden_command(binary);
    cmd.arg("--version");
    let output = tokio::time::timeout(Duration::from_secs(5), cmd.output())
        .await
        .ok()?
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8_lossy(&output.stdout);
    text.lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .map(|line| line.chars().take(64).collect())
}

fn discover_sidecar_subtitles(media_path: &Path) -> Vec<String> {
    let Some(parent) = media_path.parent() else {
        return Vec::new();
    };
    let Some(stem) = media_path.file_stem().and_then(|s| s.to_str()) else {
        return Vec::new();
    };
    let Ok(entries) = std::fs::read_dir(parent) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(ext) = path.extension().and_then(|s| s.to_str()) else {
            continue;
        };
        let lower_ext = ext.to_ascii_lowercase();
        if !matches!(lower_ext.as_str(), "srt" | "vtt" | "ass" | "ssa") {
            continue;
        }
        let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if fname.starts_with(stem) {
            out.push(path.to_string_lossy().to_string());
        }
    }
    out.sort();
    out
}

fn cleanup_partial_files_for_stem(output_dir: &Path, stem_prefix: &str) {
    let Ok(entries) = std::fs::read_dir(output_dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if fname.starts_with(stem_prefix)
            && (fname.ends_with(".part") || fname.ends_with(".ytdl") || fname.contains(".part-"))
        {
            let _ = std::fs::remove_file(path);
        }
    }
}

fn discover_final_media_for_stem(output_dir: &Path, stem_prefix: &str) -> Option<PathBuf> {
    let entries = std::fs::read_dir(output_dir).ok()?;
    let mut best: Option<(u64, PathBuf)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(fname) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if !fname.starts_with(stem_prefix) {
            continue;
        }
        let lower = fname.to_ascii_lowercase();
        if lower.ends_with(".part")
            || lower.ends_with(".ytdl")
            || lower.ends_with(".srt")
            || lower.ends_with(".vtt")
            || lower.ends_with(".ass")
            || lower.ends_with(".ssa")
            || lower.ends_with(".json")
        {
            continue;
        }
        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        if best.as_ref().is_none_or(|(bsize, _)| size > *bsize) {
            best = Some((size, path));
        }
    }
    best.map(|(_, p)| p)
}

fn task_stem_prefix(task_id: &str, title: &str) -> String {
    let short_id: String = task_id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .take(8)
        .collect();
    format!("{}_{}", sanitize_filename_stem(title), short_id)
}

/// Builds the safe shell-free argument vector for a `yt-dlp` download invocation.
#[allow(clippy::too_many_arguments)]
pub fn build_ytdlp_download_args(
    url: &str,
    format_selector: &str,
    audio_only: bool,
    subtitle_langs: &[String],
    embed_subtitles: bool,
    output_template: &str,
    ffmpeg_path: Option<&Path>,
    cookies_from_browser: Option<&str>,
) -> Vec<String> {
    let mut args = vec![
        "--no-playlist".to_string(),
        "--no-warnings".to_string(),
        "--no-color".to_string(),
        "--no-simulate".to_string(),
        "--no-quiet".to_string(),
        "--progress".to_string(),
        "--newline".to_string(),
        "--progress-template".to_string(),
        format!(
            "download:{FIRA_PROGRESS_PREFIX}%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s"
        ),
        "--progress-template".to_string(),
        format!("postprocess:{FIRA_POSTPROCESS_PREFIX}%(progress.status)s"),
        "--print".to_string(),
        format!("after_move:{FIRA_FINAL_PATH_PREFIX}%(filepath)s"),
        "-f".to_string(),
        format_selector.to_string(),
        "-o".to_string(),
        output_template.to_string(),
    ];

    if let Some(ffmpeg) = ffmpeg_path {
        if let Some(parent) = ffmpeg.parent() {
            args.push("--ffmpeg-location".to_string());
            args.push(parent.to_string_lossy().to_string());
        }
    }

    if audio_only {
        if ffmpeg_path.is_some() {
            args.push("-x".to_string());
            args.push("--audio-format".to_string());
            if format_selector.to_ascii_lowercase().contains("mp3") {
                args.push("mp3".to_string());
            } else {
                args.push("m4a".to_string());
            }
        }
    } else if ffmpeg_path.is_some() && format_selector.contains('+') {
        args.push("--merge-output-format".to_string());
        args.push("mp4".to_string());
    }

    if !subtitle_langs.is_empty() {
        args.push("--write-subs".to_string());
        args.push("--write-auto-subs".to_string());
        args.push("--sub-langs".to_string());
        args.push(subtitle_langs.join(","));
        if ffmpeg_path.is_some() {
            args.push("--convert-subs".to_string());
            args.push("srt".to_string());
            if embed_subtitles && !audio_only {
                args.push("--embed-subs".to_string());
            }
        }
    }

    if let Some(browser) = cookies_from_browser {
        if ALLOWED_COOKIE_BROWSERS.contains(&browser) {
            args.push("--cookies-from-browser".to_string());
            args.push(browser.to_string());
        }
    }

    // Strict option terminator preventing URL flag injection.
    args.push("--".to_string());
    args.push(url.to_string());
    args
}

// ---------------------------------------------------------------------------
// Zero-FRB Command Payloads
// ---------------------------------------------------------------------------

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtConfigCmd {
    #[serde(default)]
    req_id: Option<String>,
    #[serde(default)]
    binary_path: Option<String>,
    #[serde(default)]
    ffmpeg_path: Option<String>,
    #[serde(default)]
    default_format: Option<String>,
    #[serde(default)]
    embed_subtitles: Option<bool>,
    #[serde(default)]
    subtitle_langs: Option<String>,
    #[serde(default)]
    cookies_from_browser: Option<String>,
    #[serde(default)]
    output_dir: Option<String>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtReqOnlyCmd {
    #[serde(default)]
    req_id: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtProbeCmd {
    #[serde(default)]
    req_id: Option<String>,
    url: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtEnqueueCmd {
    #[serde(default)]
    req_id: Option<String>,
    url: String,
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    uploader: Option<String>,
    #[serde(default)]
    thumbnail_url: Option<String>,
    #[serde(default)]
    format_selector: Option<String>,
    #[serde(default)]
    quality_label: Option<String>,
    #[serde(default)]
    audio_only: bool,
    #[serde(default)]
    subtitle_langs: Vec<String>,
    #[serde(default)]
    embed_subtitles: Option<bool>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtTaskIdCmd {
    #[serde(default)]
    req_id: Option<String>,
    task_id: String,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct YtRemoveCmd {
    #[serde(default)]
    req_id: Option<String>,
    task_id: String,
    #[serde(default = "default_true")]
    delete_file: bool,
}

const fn default_true() -> bool {
    true
}

// ---------------------------------------------------------------------------
// FiraCore Integration & Zero-FRB RPC Facade
// ---------------------------------------------------------------------------

impl FiraCore {
    /// Directory storing optional managed desktop tools (`<data_dir>/tools`).
    pub fn tools_dir(&self) -> PathBuf {
        self.data_dir.join("tools")
    }

    /// Default directory for `yt-download` offline videos (`<data_dir>/offline/yt_downloads`).
    pub fn yt_downloads_dir(&self) -> PathBuf {
        self.offline_dir().join("yt_downloads")
    }

    /// Returns whether the official optional `yt-download` plugin is enabled
    /// (strictly `false` by default and always `false` under [`DistributionChannel::AppStore`]).
    pub async fn is_official_yt_download_enabled(&self) -> bool {
        if self.effective_distribution_channel().await == DistributionChannel::AppStore {
            return false;
        }
        self.library
            .get_setting(SETTING_YT_DOWNLOAD_ENABLED.to_string())
            .await
            .ok()
            .flatten()
            .is_some_and(|v| {
                let t = v.trim();
                t.eq_ignore_ascii_case("true") || t == "1"
            })
    }

    async fn ensure_yt_download_allowed(&self) -> Result<()> {
        if self.effective_distribution_channel().await == DistributionChannel::AppStore {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "app_store_restricted: yt-download plugin is not available in App Store builds",
            ));
        }
        if !self.is_official_yt_download_enabled().await {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "official yt-download plugin is disabled",
            ));
        }
        if !is_yt_download_platform_supported() {
            return Err(FiraError::new(
                ErrorCode::Unsupported,
                "mobile_sandbox_restricted: yt-dlp binary execution is restricted on mobile platforms; use the built-in Web Sniffer instead",
            ));
        }
        Ok(())
    }

    /// Reads the persisted [`YtDownloadConfig`] from SQLite settings.
    pub async fn yt_download_config(&self) -> Result<YtDownloadConfig> {
        let get_opt = |k: &str| {
            let key = k.to_string();
            let lib = self.library.clone();
            async move {
                lib.get_setting(key)
                    .await
                    .ok()
                    .flatten()
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
            }
        };

        let binary_path = get_opt(SETTING_YT_DOWNLOAD_BINARY_PATH).await;
        let ffmpeg_path = get_opt(SETTING_YT_DOWNLOAD_FFMPEG_PATH).await;
        let default_format = get_opt(SETTING_YT_DOWNLOAD_DEFAULT_FORMAT)
            .await
            .unwrap_or_else(|| DEFAULT_YT_FORMAT_PRESET.to_string());
        let embed_subtitles = get_opt(SETTING_YT_DOWNLOAD_EMBED_SUBS)
            .await
            .is_none_or(|v| !v.eq_ignore_ascii_case("false") && v != "0");
        let subtitle_langs = get_opt(SETTING_YT_DOWNLOAD_SUB_LANGS)
            .await
            .unwrap_or_else(|| DEFAULT_YT_SUB_LANGS.to_string());
        let cookies_from_browser = get_opt(SETTING_YT_DOWNLOAD_COOKIES_BROWSER)
            .await
            .and_then(|v| validate_cookies_from_browser(&v).ok());
        let output_dir = get_opt(SETTING_YT_DOWNLOAD_OUTPUT_DIR).await;

        Ok(YtDownloadConfig {
            binary_path,
            ffmpeg_path,
            default_format,
            embed_subtitles,
            subtitle_langs,
            cookies_from_browser,
            output_dir,
        })
    }

    fn resolve_ytdlp_binary(&self, cfg: &YtDownloadConfig) -> Option<(PathBuf, bool)> {
        if !is_yt_download_platform_supported() {
            return None;
        }
        if let Some(ref custom) = cfg.binary_path {
            if let Ok(path) = validate_custom_binary_path(custom) {
                if path.is_file() {
                    return Some((path, false));
                }
            }
        }
        let managed = self.tools_dir().join(official_ytdlp_asset_name());
        if managed.is_file() {
            return Some((managed, true));
        }
        find_in_system_path(path_ytdlp_filename()).map(|p| (p, false))
    }

    fn resolve_ffmpeg_binary(&self, cfg: &YtDownloadConfig) -> Option<PathBuf> {
        if !is_yt_download_platform_supported() {
            return None;
        }
        if let Some(ref custom) = cfg.ffmpeg_path {
            if let Ok(path) = validate_custom_binary_path(custom) {
                if path.is_file() {
                    return Some(path);
                }
            }
        }
        let managed = self.tools_dir().join(ffmpeg_binary_filename());
        if managed.is_file() {
            return Some(managed);
        }
        find_in_system_path(ffmpeg_binary_filename())
    }

    fn resolve_effective_output_dir(&self, cfg: &YtDownloadConfig) -> PathBuf {
        cfg.output_dir
            .as_deref()
            .and_then(|raw| validate_custom_output_dir(raw).ok())
            .unwrap_or_else(|| self.yt_downloads_dir())
    }

    /// Returns the full environment, binary discovery, and configuration snapshot.
    pub async fn yt_download_status(&self) -> Result<YtDlpEnvironmentStatus> {
        let channel = self.effective_distribution_channel().await;
        let channel_allowed = channel != DistributionChannel::AppStore;
        let enabled = self.is_official_yt_download_enabled().await;
        let platform_supported = is_yt_download_platform_supported();
        let config = self.yt_download_config().await?;
        let effective_output_dir = self
            .resolve_effective_output_dir(&config)
            .to_string_lossy()
            .to_string();

        let (unsupported_reason, fallback_hint) = if !channel_allowed {
            (Some("app_store_restricted".to_string()), None)
        } else if !platform_supported {
            (
                Some("mobile_sandbox_restricted".to_string()),
                Some("web_sniffer".to_string()),
            )
        } else {
            (None, None)
        };

        let (
            binary_found,
            binary_path,
            binary_version,
            is_managed_binary,
            ffmpeg_available,
            ffmpeg_path,
        ) = if channel_allowed && platform_supported {
            let resolved_bin = self.resolve_ytdlp_binary(&config);
            let resolved_ffmpeg = self.resolve_ffmpeg_binary(&config);
            let (bf, bp, bv, managed) = match resolved_bin {
                Some((path, is_managed)) => {
                    let ver = probe_binary_version(&path).await;
                    (
                        true,
                        Some(path.to_string_lossy().to_string()),
                        ver,
                        is_managed,
                    )
                }
                None => (false, None, None, false),
            };
            let (fa, fp) = match resolved_ffmpeg {
                Some(path) => (true, Some(path.to_string_lossy().to_string())),
                None => (false, None),
            };
            (bf, bp, bv, managed, fa, fp)
        } else {
            (false, None, None, false, false, None)
        };

        Ok(YtDlpEnvironmentStatus {
            plugin_id: OFFICIAL_YT_DOWNLOAD_PLUGIN_ID.to_string(),
            enabled,
            channel_allowed,
            platform_supported,
            platform: std::env::consts::OS.to_string(),
            unsupported_reason,
            fallback_hint,
            binary_found,
            binary_path,
            binary_version,
            is_managed_binary,
            ffmpeg_available,
            ffmpeg_path,
            effective_output_dir,
            config,
        })
    }

    /// Lists persisted `yt-download` tasks (returns empty under `AppStore`).
    pub async fn yt_download_list(&self) -> Vec<YtDownloadTask> {
        if self.effective_distribution_channel().await == DistributionChannel::AppStore {
            return Vec::new();
        }
        self.yt_download.snapshot_tasks()
    }

    /// Downloads and SHA-256 verifies the official `yt-dlp` binary into `<data_dir>/tools/`.
    pub async fn yt_download_install_official_binary(&self) -> Result<YtDlpEnvironmentStatus> {
        self.ensure_yt_download_allowed().await?;
        let asset = official_ytdlp_asset_name();
        let sums_url = format!("{YTDLP_OFFICIAL_RELEASE_BASE}/SHA2-256SUMS");
        let bin_url = format!("{YTDLP_OFFICIAL_RELEASE_BASE}/{asset}");

        let client = build_no_redirect_client(
            Duration::from_secs(120),
            Duration::from_secs(15),
            Some("FiraPlayer/1.0"),
        )?;

        // 1. Fetch & parse official SHA2-256SUMS manifest.
        let sums_bytes =
            fetch_verified_github_release_bytes(&client, &sums_url, MAX_CHECKSUM_MANIFEST_BYTES)
                .await?;
        let sums_text = String::from_utf8_lossy(&sums_bytes);
        let expected_sha256 = parse_sha256_sums_entry(&sums_text, asset).ok_or_else(|| {
            FiraError::invalid(format!(
                "SHA2-256SUMS did not contain a valid SHA-256 entry for {asset}"
            ))
        })?;

        // 2. Stream binary to `<data_dir>/tools/<asset>.part` while computing SHA-256.
        let tools_dir = self.tools_dir();
        std::fs::create_dir_all(&tools_dir)?;
        let final_path = tools_dir.join(asset);
        let part_path = tools_dir.join(format!("{asset}.part"));
        let _ = std::fs::remove_file(&part_path);

        let actual_sha256 = stream_github_release_to_file(
            &client,
            &bin_url,
            &part_path,
            MAX_MANAGED_YTDLP_BINARY_BYTES,
        )
        .await
        .inspect_err(|_| {
            let _ = std::fs::remove_file(&part_path);
        })?;

        if actual_sha256 != expected_sha256 {
            let _ = std::fs::remove_file(&part_path);
            return Err(FiraError::new(
                ErrorCode::InvalidArgument,
                format!(
                    "SHA-256 verification failed for {asset}: expected {expected_sha256}, got {actual_sha256}"
                ),
            ));
        }

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mut perms = std::fs::metadata(&part_path)?.permissions();
            perms.set_mode(0o755);
            std::fs::set_permissions(&part_path, perms)?;
        }

        if final_path.exists() {
            let _ = std::fs::remove_file(&final_path);
        }
        std::fs::rename(&part_path, &final_path)?;

        self.yt_download_status().await
    }

    /// Probes a user-provided video/webpage URL via `yt-dlp --dump-single-json`.
    pub async fn yt_download_probe(&self, raw_url: &str) -> Result<YtProbeInfo> {
        self.ensure_yt_download_allowed().await?;
        let url = validate_yt_video_url(raw_url)?;
        let cfg = self.yt_download_config().await?;
        let (binary, _) = self.resolve_ytdlp_binary(&cfg).ok_or_else(|| {
            FiraError::new(
                ErrorCode::NotFound,
                "yt_dlp_not_found: yt-dlp binary not found; install or configure its path in yt-download settings",
            )
        })?;
        let ffmpeg_available = self.resolve_ffmpeg_binary(&cfg).is_some();

        let mut cmd = configure_hidden_command(&binary);
        cmd.args([
            "--no-playlist",
            "--no-warnings",
            "--no-color",
            "--skip-download",
            "--dump-single-json",
        ]);
        if let Some(ref browser) = cfg.cookies_from_browser {
            if ALLOWED_COOKIE_BROWSERS.contains(&browser.as_str()) {
                cmd.args(["--cookies-from-browser", browser.as_str()]);
            }
        }
        cmd.args(["--", &url]);

        let output = tokio::time::timeout(YT_PROBE_TIMEOUT, cmd.output())
            .await
            .map_err(|_| FiraError::new(ErrorCode::Network, "yt-dlp probe timed out (30s)"))?
            .map_err(|e| {
                FiraError::new(ErrorCode::Internal, format!("failed to spawn yt-dlp: {e}"))
            })?;

        if output.stdout.len() > YT_PROBE_MAX_STDOUT_BYTES {
            return Err(FiraError::invalid(
                "yt-dlp probe JSON exceeded 16 MiB safety limit",
            ));
        }

        if !output.status.success() {
            let stderr_text = String::from_utf8_lossy(&output.stderr);
            let msg = stderr_text
                .lines()
                .rev()
                .find(|l| !l.trim().is_empty())
                .unwrap_or("yt-dlp failed to inspect URL")
                .trim();
            return Err(FiraError::new(
                ErrorCode::Network,
                format!(
                    "yt-dlp probe failed: {}",
                    msg.chars().take(300).collect::<String>()
                ),
            ));
        }

        let stdout_text = String::from_utf8_lossy(&output.stdout);
        parse_ytdlp_probe_json(&stdout_text, &url, ffmpeg_available)
    }

    /// Enqueues a `yt-download` offline task and spawns its background `yt-dlp` worker.
    #[allow(clippy::too_many_arguments)]
    pub async fn yt_download_enqueue(
        &self,
        raw_url: &str,
        title: Option<String>,
        uploader: Option<String>,
        thumbnail_url: Option<String>,
        raw_format_selector: Option<String>,
        quality_label: Option<String>,
        audio_only: bool,
        raw_subtitle_langs: Vec<String>,
        embed_subtitles: Option<bool>,
    ) -> Result<YtDownloadTask> {
        self.ensure_yt_download_allowed().await?;
        if self.is_offline_blocked_by_metered_network().await {
            return Err(FiraError::new(
                ErrorCode::Network,
                OFFLINE_WIFI_ONLY_BLOCKED_ERR,
            ));
        }

        let url = validate_yt_video_url(raw_url)?;
        let cfg = self.yt_download_config().await?;
        let (binary, _) = self.resolve_ytdlp_binary(&cfg).ok_or_else(|| {
            FiraError::new(
                ErrorCode::NotFound,
                "yt_dlp_not_found: yt-dlp binary not found; install or configure its path in yt-download settings",
            )
        })?;
        let ffmpeg_path = self.resolve_ffmpeg_binary(&cfg);
        let ffmpeg_available = ffmpeg_path.is_some();

        let requested_selector = raw_format_selector
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&cfg.default_format);
        let resolved_selector =
            resolve_preset_format_selector(requested_selector, ffmpeg_available);
        let format_selector = validate_format_selector(&resolved_selector)?;

        let mut subtitle_langs = Vec::new();
        for lang in raw_subtitle_langs {
            let trimmed = lang.trim();
            if !trimmed.is_empty() {
                subtitle_langs.push(validate_subtitle_lang(trimmed)?);
            }
        }
        let embed_subs = embed_subtitles.unwrap_or(cfg.embed_subtitles);

        let now = now_ms();
        let task_id = Uuid::new_v4().to_string();
        let display_title = title
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| {
                Url::parse(&url)
                    .ok()
                    .and_then(|u| u.host_str().map(ToString::to_string))
                    .unwrap_or_else(|| "Web Video".to_string())
            });
        let quality = quality_label
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| {
                if audio_only {
                    "Audio".to_string()
                } else {
                    "Auto".to_string()
                }
            });
        let container = infer_container_from_path_or_task(None, audio_only, &format_selector);

        let task = YtDownloadTask {
            id: task_id.clone(),
            url,
            title: display_title,
            uploader: uploader
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string),
            thumbnail_url: thumbnail_url
                .as_deref()
                .map(str::trim)
                .filter(|s| s.starts_with("http://") || s.starts_with("https://"))
                .map(ToString::to_string),
            format_selector,
            quality_label: quality,
            audio_only,
            subtitle_langs,
            embed_subtitles: embed_subs,
            status: YtDownloadStatus::Queued,
            progress: 0.0,
            bytes_done: 0,
            bytes_total: 0,
            speed_bps: None,
            eta_seconds: None,
            local_path: None,
            container,
            subtitle_paths: Vec::new(),
            error: None,
            created_at: now,
            updated_at: now,
        };

        self.yt_download.upsert_task(task.clone(), true);
        let output_dir = self.resolve_effective_output_dir(&cfg);
        self.spawn_yt_download_worker(
            task.clone(),
            binary,
            ffmpeg_path,
            output_dir,
            cfg.cookies_from_browser,
        );
        Ok(task)
    }

    /// Cancels an active or queued `yt-download` task.
    pub async fn yt_download_cancel(&self, task_id: &str) -> Result<YtDownloadTask> {
        if self.effective_distribution_channel().await == DistributionChannel::AppStore {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "app_store_restricted: yt-download plugin is not available in App Store builds",
            ));
        }
        let id = task_id.trim();
        let _ = self.yt_download.signal_cancel(id);
        let updated = self
            .yt_download
            .mutate_task(id, true, |t| {
                if t.status != YtDownloadStatus::Completed {
                    t.status = YtDownloadStatus::Cancelled;
                    t.speed_bps = None;
                    t.eta_seconds = None;
                    t.updated_at = now_ms();
                }
            })
            .ok_or_else(|| FiraError::not_found(format!("yt_download task not found: {id}")))?;
        Ok(updated)
    }

    /// Retries a failed or cancelled `yt-download` task.
    pub async fn yt_download_retry(&self, task_id: &str) -> Result<YtDownloadTask> {
        self.ensure_yt_download_allowed().await?;
        if self.is_offline_blocked_by_metered_network().await {
            return Err(FiraError::new(
                ErrorCode::Network,
                OFFLINE_WIFI_ONLY_BLOCKED_ERR,
            ));
        }
        let id = task_id.trim();
        let existing = self
            .yt_download
            .get_task(id)
            .ok_or_else(|| FiraError::not_found(format!("yt_download task not found: {id}")))?;
        if existing.status == YtDownloadStatus::Completed || existing.status.is_active() {
            return Ok(existing);
        }

        // Defense-in-depth: re-validate persisted parameters before spawning external process.
        let validated_url = validate_yt_video_url(&existing.url)?;
        let validated_format = validate_format_selector(&existing.format_selector)?;
        let mut validated_subs = Vec::with_capacity(existing.subtitle_langs.len());
        for lang in &existing.subtitle_langs {
            validated_subs.push(validate_subtitle_lang(lang)?);
        }

        let cfg = self.yt_download_config().await?;
        let (binary, _) = self.resolve_ytdlp_binary(&cfg).ok_or_else(|| {
            FiraError::new(
                ErrorCode::NotFound,
                "yt_dlp_not_found: yt-dlp binary not found; install or configure its path in yt-download settings",
            )
        })?;
        let ffmpeg_path = self.resolve_ffmpeg_binary(&cfg);
        let output_dir = self.resolve_effective_output_dir(&cfg);

        let updated = self
            .yt_download
            .mutate_task(id, true, |t| {
                t.url = validated_url;
                t.format_selector = validated_format;
                t.subtitle_langs = validated_subs;
                t.status = YtDownloadStatus::Queued;
                t.progress = 0.0;
                t.speed_bps = None;
                t.eta_seconds = None;
                t.error = None;
                t.updated_at = now_ms();
            })
            .ok_or_else(|| FiraError::not_found(format!("yt_download task not found: {id}")))?;

        self.spawn_yt_download_worker(
            updated.clone(),
            binary,
            ffmpeg_path,
            output_dir,
            cfg.cookies_from_browser,
        );
        Ok(updated)
    }

    /// Removes a `yt-download` task from the queue and optionally deletes its downloaded media, subtitles & partial fragments.
    pub async fn yt_download_remove(&self, task_id: &str, delete_file: bool) -> Result<bool> {
        if self.effective_distribution_channel().await == DistributionChannel::AppStore {
            return Err(FiraError::new(
                ErrorCode::PermissionDenied,
                "app_store_restricted: yt-download plugin is not available in App Store builds",
            ));
        }
        let id = task_id.trim();
        let Some(removed) = self.yt_download.remove_task(id) else {
            return Ok(false);
        };
        if delete_file {
            if let Some(ref p) = removed.local_path {
                let _ = std::fs::remove_file(p);
            }
            for sub in &removed.subtitle_paths {
                let _ = std::fs::remove_file(sub);
            }
            let stem_prefix = task_stem_prefix(&removed.id, &removed.title);
            if let Ok(cfg) = self.yt_download_config().await {
                let output_dir = self.resolve_effective_output_dir(&cfg);
                cleanup_partial_files_for_stem(&output_dir, &stem_prefix);
            }
            let default_dir = self.yt_downloads_dir();
            cleanup_partial_files_for_stem(&default_dir, &stem_prefix);
        }
        Ok(true)
    }

    fn spawn_yt_download_worker(
        &self,
        task: YtDownloadTask,
        binary: PathBuf,
        ffmpeg_path: Option<PathBuf>,
        output_dir: PathBuf,
        cookies_from_browser: Option<String>,
    ) {
        let core = self.clone();
        let (generation, mut cancel_rx) = self.yt_download.register_cancel(&task.id);
        tokio::spawn(async move {
            let task_id = task.id.clone();
            let stem_prefix = task_stem_prefix(&task_id, &task.title);

            if *cancel_rx.borrow() {
                core.yt_download.finish_active(&task_id, generation);
                return;
            }

            let permit = tokio::select! {
                changed = cancel_rx.changed() => {
                    if changed.is_err() || *cancel_rx.borrow() {
                        core.yt_download.finish_active(&task_id, generation);
                        return;
                    }
                    match core.yt_download.semaphore.clone().acquire_owned().await {
                        Ok(p) => p,
                        Err(_) => {
                            core.yt_download.finish_active(&task_id, generation);
                            return;
                        }
                    }
                }
                acquired = core.yt_download.semaphore.clone().acquire_owned() => {
                    match acquired {
                        Ok(p) => p,
                        Err(_) => {
                            core.yt_download.finish_active(&task_id, generation);
                            return;
                        }
                    }
                }
            };
            let _permit = permit;

            if *cancel_rx.borrow() || !core.yt_download.is_current_generation(&task_id, generation)
            {
                core.yt_download.finish_active(&task_id, generation);
                return;
            }

            if let Err(err) = std::fs::create_dir_all(&output_dir) {
                core.yt_download
                    .mutate_task_for_generation(&task_id, generation, true, |t| {
                        t.status = YtDownloadStatus::Failed;
                        t.error = Some(format!("failed to create output directory: {err}"));
                        t.updated_at = now_ms();
                    });
                core.yt_download.finish_active(&task_id, generation);
                return;
            }

            core.yt_download
                .mutate_task_for_generation(&task_id, generation, true, |t| {
                    t.status = YtDownloadStatus::Downloading;
                    t.error = None;
                    t.updated_at = now_ms();
                });

            let output_template = output_dir
                .join(format!("{stem_prefix}.%(ext)s"))
                .to_string_lossy()
                .to_string();
            let args = build_ytdlp_download_args(
                &task.url,
                &task.format_selector,
                task.audio_only,
                &task.subtitle_langs,
                task.embed_subtitles,
                &output_template,
                ffmpeg_path.as_deref(),
                cookies_from_browser.as_deref(),
            );

            let mut cmd = configure_hidden_command(&binary);
            cmd.args(&args);

            let mut child = match cmd.spawn() {
                Ok(c) => c,
                Err(err) => {
                    core.yt_download
                        .mutate_task_for_generation(&task_id, generation, true, |t| {
                            t.status = YtDownloadStatus::Failed;
                            t.error = Some(format!("failed to launch yt-dlp: {err}"));
                            t.updated_at = now_ms();
                        });
                    core.yt_download.finish_active(&task_id, generation);
                    return;
                }
            };

            let mut last_persist_ms = now_ms();
            let run_out = drive_ytdlp_child(
                &mut child,
                &mut cancel_rx,
                |prog| {
                    let now = now_ms();
                    let should_persist = now.saturating_sub(last_persist_ms) >= 1000;
                    if should_persist {
                        last_persist_ms = now;
                    }
                    core.yt_download.mutate_task_for_generation(
                        &task_id,
                        generation,
                        should_persist,
                        |t| {
                            t.status = if prog.status == "finished" {
                                YtDownloadStatus::Merging
                            } else {
                                YtDownloadStatus::Downloading
                            };
                            t.progress = prog.progress;
                            t.bytes_done = prog.bytes_done;
                            if prog.bytes_total > 0 {
                                t.bytes_total = prog.bytes_total;
                            }
                            t.speed_bps = prog.speed_bps;
                            t.eta_seconds = prog.eta_seconds;
                            t.updated_at = now;
                        },
                    );
                },
                || {
                    core.yt_download
                        .mutate_task_for_generation(&task_id, generation, false, |t| {
                            t.status = YtDownloadStatus::Merging;
                            t.speed_bps = None;
                            t.eta_seconds = None;
                            t.updated_at = now_ms();
                        });
                },
            )
            .await;

            if run_out.cancelled || *cancel_rx.borrow() {
                if core.yt_download.is_current_generation(&task_id, generation) {
                    cleanup_partial_files_for_stem(&output_dir, &stem_prefix);
                    core.yt_download
                        .mutate_task_for_generation(&task_id, generation, true, |t| {
                            t.status = YtDownloadStatus::Cancelled;
                            t.speed_bps = None;
                            t.eta_seconds = None;
                            t.updated_at = now_ms();
                        });
                } else if core.yt_download.get_task(&task_id).is_none() {
                    // Task was removed while active (not superseded by a retry); now that the
                    // child process has exited and released file handles, clean up leftover `.part`.
                    cleanup_partial_files_for_stem(&output_dir, &stem_prefix);
                }
                core.yt_download.finish_active(&task_id, generation);
                return;
            }

            if !core.yt_download.is_current_generation(&task_id, generation) {
                core.yt_download.finish_active(&task_id, generation);
                return;
            }

            let status = child.wait().await;
            match status {
                Ok(exit) if exit.success() => {
                    let resolved_path = run_out
                        .final_path
                        .filter(|p| Path::new(p).is_file())
                        .or_else(|| {
                            discover_final_media_for_stem(&output_dir, &stem_prefix)
                                .map(|p| p.to_string_lossy().to_string())
                        });
                    let final_size = resolved_path
                        .as_deref()
                        .and_then(|p| std::fs::metadata(p).ok())
                        .map(|m| m.len())
                        .unwrap_or(0);
                    let sub_paths = resolved_path
                        .as_deref()
                        .map(|p| discover_sidecar_subtitles(Path::new(p)))
                        .unwrap_or_default();
                    let container = infer_container_from_path_or_task(
                        resolved_path.as_deref(),
                        task.audio_only,
                        &task.format_selector,
                    );
                    if core
                        .yt_download
                        .mutate_task_for_generation(&task_id, generation, true, |t| {
                            t.status = YtDownloadStatus::Completed;
                            t.progress = 1.0;
                            if final_size > 0 {
                                t.bytes_done = final_size;
                                t.bytes_total = final_size;
                            }
                            t.speed_bps = None;
                            t.eta_seconds = None;
                            t.local_path = resolved_path;
                            t.container = container;
                            t.subtitle_paths = sub_paths;
                            t.error = None;
                            t.updated_at = now_ms();
                        })
                        .is_some()
                    {
                        let _ = core.events.send(CoreEvent::LibraryChanged {
                            scope: LibraryScope::Catalog,
                        });
                    }
                }
                Ok(exit) => {
                    let tail = run_out
                        .last_stderr_lines
                        .iter()
                        .rev()
                        .find(|l| !l.is_empty())
                        .cloned()
                        .unwrap_or_else(|| format!("yt-dlp exited with status {exit}"));
                    let truncated: String = tail.chars().take(400).collect();
                    core.yt_download
                        .mutate_task_for_generation(&task_id, generation, true, |t| {
                            t.status = YtDownloadStatus::Failed;
                            t.speed_bps = None;
                            t.eta_seconds = None;
                            t.error = Some(truncated);
                            t.updated_at = now_ms();
                        });
                }
                Err(err) => {
                    core.yt_download
                        .mutate_task_for_generation(&task_id, generation, true, |t| {
                            t.status = YtDownloadStatus::Failed;
                            t.speed_bps = None;
                            t.eta_seconds = None;
                            t.error = Some(format!("yt-dlp process wait error: {err}"));
                            t.updated_at = now_ms();
                        });
                }
            }
            core.yt_download.finish_active(&task_id, generation);
        });
    }

    /// Zero-FRB query dispatch for `__fira_query__:yt_download:*` and `__fira_cmd_result__:yt_download:*`.
    pub(crate) async fn try_handle_yt_download_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(req_id) = key.strip_prefix(CMD_RESULT_YT_DOWNLOAD_PREFIX) {
            return Ok(self.take_rpc_result(req_id));
        }
        if key == QUERY_YT_DOWNLOAD_STATUS {
            let status = self.yt_download_status().await?;
            let json = serde_json::to_string(&status)
                .map_err(|e| FiraError::internal(format!("encode yt_download status: {e}")))?;
            return Ok(Some(json));
        }
        if key == QUERY_YT_DOWNLOAD_LIST {
            let list = self.yt_download_list().await;
            let json = serde_json::to_string(&list)
                .map_err(|e| FiraError::internal(format!("encode yt_download list: {e}")))?;
            return Ok(Some(json));
        }
        Ok(None)
    }

    /// Zero-FRB command dispatch for `__fira_cmd__:yt_download:*`.
    pub(crate) async fn handle_yt_download_cmd(&self, key: &str, value: &str) -> Result<()> {
        match key {
            CMD_YT_DOWNLOAD_CONFIG => {
                if self.effective_distribution_channel().await == DistributionChannel::AppStore {
                    return Err(FiraError::new(
                        ErrorCode::PermissionDenied,
                        "app_store_restricted: yt-download plugin is not available in App Store builds",
                    ));
                }
                let cmd: YtConfigCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:config payload: {e}"))
                })?;
                if let Some(raw_bin) = cmd.binary_path {
                    let trimmed = raw_bin.trim();
                    if trimmed.is_empty() {
                        self.library
                            .delete_setting(SETTING_YT_DOWNLOAD_BINARY_PATH.to_string())
                            .await?;
                    } else {
                        let valid = validate_custom_binary_path(trimmed)?;
                        self.library
                            .set_setting(
                                SETTING_YT_DOWNLOAD_BINARY_PATH.to_string(),
                                valid.to_string_lossy().to_string(),
                            )
                            .await?;
                    }
                }
                if let Some(raw_ff) = cmd.ffmpeg_path {
                    let trimmed = raw_ff.trim();
                    if trimmed.is_empty() {
                        self.library
                            .delete_setting(SETTING_YT_DOWNLOAD_FFMPEG_PATH.to_string())
                            .await?;
                    } else {
                        let valid = validate_custom_binary_path(trimmed)?;
                        self.library
                            .set_setting(
                                SETTING_YT_DOWNLOAD_FFMPEG_PATH.to_string(),
                                valid.to_string_lossy().to_string(),
                            )
                            .await?;
                    }
                }
                if let Some(raw_fmt) = cmd.default_format {
                    let valid = validate_format_selector(&raw_fmt)?;
                    self.library
                        .set_setting(SETTING_YT_DOWNLOAD_DEFAULT_FORMAT.to_string(), valid)
                        .await?;
                }
                if let Some(embed) = cmd.embed_subtitles {
                    self.library
                        .set_setting(
                            SETTING_YT_DOWNLOAD_EMBED_SUBS.to_string(),
                            if embed { "true" } else { "false" }.to_string(),
                        )
                        .await?;
                }
                if let Some(raw_langs) = cmd.subtitle_langs {
                    let langs = validate_subtitle_langs_csv(&raw_langs)?;
                    self.library
                        .set_setting(SETTING_YT_DOWNLOAD_SUB_LANGS.to_string(), langs.join(","))
                        .await?;
                }
                if let Some(raw_browser) = cmd.cookies_from_browser {
                    let trimmed = raw_browser.trim();
                    if trimmed.is_empty() {
                        self.library
                            .delete_setting(SETTING_YT_DOWNLOAD_COOKIES_BROWSER.to_string())
                            .await?;
                    } else {
                        let valid = validate_cookies_from_browser(trimmed)?;
                        self.library
                            .set_setting(SETTING_YT_DOWNLOAD_COOKIES_BROWSER.to_string(), valid)
                            .await?;
                    }
                }
                if let Some(raw_out) = cmd.output_dir {
                    let trimmed = raw_out.trim();
                    if trimmed.is_empty() {
                        self.library
                            .delete_setting(SETTING_YT_DOWNLOAD_OUTPUT_DIR.to_string())
                            .await?;
                    } else {
                        let valid = validate_custom_output_dir(trimmed)?;
                        self.library
                            .set_setting(
                                SETTING_YT_DOWNLOAD_OUTPUT_DIR.to_string(),
                                valid.to_string_lossy().to_string(),
                            )
                            .await?;
                    }
                }
                let status = self.yt_download_status().await?;
                let payload = serde_json::to_string(&status)
                    .map_err(|e| FiraError::internal(format!("encode yt_download status: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_INSTALL_BINARY => {
                let cmd: YtReqOnlyCmd = if value.trim().is_empty() {
                    YtReqOnlyCmd::default()
                } else {
                    serde_json::from_str(value).map_err(|e| {
                        FiraError::invalid(format!(
                            "invalid yt_download:install_binary payload: {e}"
                        ))
                    })?
                };
                let status = self.yt_download_install_official_binary().await?;
                let payload = serde_json::to_string(&status)
                    .map_err(|e| FiraError::internal(format!("encode yt_download status: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_PROBE => {
                let cmd: YtProbeCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:probe payload: {e}"))
                })?;
                let info = self.yt_download_probe(&cmd.url).await?;
                let payload = serde_json::to_string(&info)
                    .map_err(|e| FiraError::internal(format!("encode yt_download probe: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_ENQUEUE => {
                let cmd: YtEnqueueCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:enqueue payload: {e}"))
                })?;
                let task = self
                    .yt_download_enqueue(
                        &cmd.url,
                        cmd.title,
                        cmd.uploader,
                        cmd.thumbnail_url,
                        cmd.format_selector,
                        cmd.quality_label,
                        cmd.audio_only,
                        cmd.subtitle_langs,
                        cmd.embed_subtitles,
                    )
                    .await?;
                let payload = serde_json::to_string(&task)
                    .map_err(|e| FiraError::internal(format!("encode yt_download task: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_CANCEL => {
                let cmd: YtTaskIdCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:cancel payload: {e}"))
                })?;
                let task = self.yt_download_cancel(&cmd.task_id).await?;
                let payload = serde_json::to_string(&task)
                    .map_err(|e| FiraError::internal(format!("encode yt_download task: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_RETRY => {
                let cmd: YtTaskIdCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:retry payload: {e}"))
                })?;
                let task = self.yt_download_retry(&cmd.task_id).await?;
                let payload = serde_json::to_string(&task)
                    .map_err(|e| FiraError::internal(format!("encode yt_download task: {e}")))?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            CMD_YT_DOWNLOAD_REMOVE => {
                let cmd: YtRemoveCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid yt_download:remove payload: {e}"))
                })?;
                let removed = self
                    .yt_download_remove(&cmd.task_id, cmd.delete_file)
                    .await?;
                let payload = json!({
                    "removed": removed,
                    "taskId": cmd.task_id,
                })
                .to_string();
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            _ => Err(FiraError::invalid(format!(
                "unknown yt_download command: {key}"
            ))),
        }
    }
}

struct ChildRunOutput {
    cancelled: bool,
    final_path: Option<String>,
    last_stderr_lines: Vec<String>,
}

/// Streams stdout and stderr from a running `yt-dlp` child process while listening
/// reactively for cancellation (even if the child is completely silent or stalled).
async fn drive_ytdlp_child<FProg, FMerge>(
    child: &mut tokio::process::Child,
    cancel_rx: &mut watch::Receiver<bool>,
    mut on_progress: FProg,
    mut on_merging: FMerge,
) -> ChildRunOutput
where
    FProg: FnMut(ParsedYtProgressLine),
    FMerge: FnMut(),
{
    if *cancel_rx.borrow() {
        let _ = child.kill().await;
        let _ = child.wait().await;
        return ChildRunOutput {
            cancelled: true,
            final_path: None,
            last_stderr_lines: Vec::new(),
        };
    }

    let stdout = child.stdout.take();
    let stderr = child.stderr.take();
    let mut stdout_lines = stdout.map(|s| BufReader::new(s).lines());
    let mut stderr_lines = stderr.map(|s| BufReader::new(s).lines());

    let mut final_path: Option<String> = None;
    let mut last_stderr_lines: Vec<String> = Vec::new();
    let mut cancelled = false;

    let mut handle_line = |line: &str, is_stderr: bool| {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            return;
        }
        if let Some(prog) = parse_ytdlp_progress_line(trimmed) {
            on_progress(prog);
            return;
        }
        if let Some(path) = parse_ytdlp_final_path_line(trimmed) {
            final_path = Some(path);
            return;
        }
        if trimmed.starts_with(FIRA_POSTPROCESS_PREFIX)
            || trimmed.contains("[Merger]")
            || trimmed.contains("[ExtractAudio]")
            || trimmed.contains("[EmbedSubtitle]")
        {
            on_merging();
            return;
        }
        if is_stderr {
            if last_stderr_lines.len() >= 8 {
                last_stderr_lines.remove(0);
            }
            last_stderr_lines.push(trimmed.to_string());
        }
    };

    loop {
        tokio::select! {
            changed = cancel_rx.changed() => {
                if changed.is_err() || *cancel_rx.borrow() {
                    cancelled = true;
                    let _ = child.kill().await;
                    let _ = child.wait().await;
                    break;
                }
            }
            line_res = async {
                match stdout_lines.as_mut() {
                    Some(reader) => reader.next_line().await,
                    None => std::future::pending().await,
                }
            }, if stdout_lines.is_some() => {
                match line_res {
                    Ok(Some(line)) => handle_line(&line, false),
                    Ok(None) | Err(_) => {
                        stdout_lines = None;
                    }
                }
            }
            err_res = async {
                match stderr_lines.as_mut() {
                    Some(reader) => reader.next_line().await,
                    None => std::future::pending().await,
                }
            }, if stderr_lines.is_some() => {
                match err_res {
                    Ok(Some(line)) => handle_line(&line, true),
                    Ok(None) | Err(_) => {
                        stderr_lines = None;
                    }
                }
            }
        }
        if stdout_lines.is_none() && stderr_lines.is_none() {
            break;
        }
    }

    ChildRunOutput {
        cancelled,
        final_path,
        last_stderr_lines,
    }
}

// ---------------------------------------------------------------------------
// Guarded GitHub Release HTTP Helpers (SSRF + Domain Allowlist + SHA-256)
// ---------------------------------------------------------------------------

async fn fetch_verified_github_release_bytes(
    client: &reqwest::Client,
    initial_url: &str,
    max_bytes: usize,
) -> Result<Vec<u8>> {
    let origin = validate_outbound_url(initial_url, OutboundUrlPolicy::PublicHttpsOnly)?;
    if !is_allowed_ytdlp_release_host(&origin) {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "blocked non-official yt-dlp release download host",
        ));
    }
    let mut current = origin.clone();
    for hop in 0..=MAX_OUTBOUND_REDIRECTS {
        let mut resp = client.get(current.as_str()).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("yt-dlp release fetch failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if matches!(status.as_u16(), 301 | 302 | 303 | 307 | 308) {
            if hop == MAX_OUTBOUND_REDIRECTS {
                return Err(FiraError::new(ErrorCode::Network, "too many redirects"));
            }
            let loc = resp
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .ok_or_else(|| {
                    FiraError::new(ErrorCode::Network, "redirect missing Location header")
                })?;
            let next = current
                .join(loc)
                .map_err(|e| FiraError::invalid(format!("invalid redirect URL: {e}")))?;
            validate_redirect_hop(&origin, &next, OutboundUrlPolicy::PublicHttpsOnly)?;
            if !is_allowed_ytdlp_release_host(&next) {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "blocked redirect outside official GitHub release hosts",
                ));
            }
            current = next;
            continue;
        }
        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("yt-dlp release server returned HTTP {}", status.as_u16()),
            ));
        }
        let mut out = Vec::new();
        while let Some(chunk) = resp.chunk().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("yt-dlp release read failed: {}", e.without_url()),
            )
        })? {
            if out.len().saturating_add(chunk.len()) > max_bytes {
                return Err(FiraError::invalid(format!(
                    "release payload exceeds {max_bytes} byte limit"
                )));
            }
            out.extend_from_slice(&chunk);
        }
        return Ok(out);
    }
    Err(FiraError::new(ErrorCode::Network, "too many redirects"))
}

async fn stream_github_release_to_file(
    client: &reqwest::Client,
    initial_url: &str,
    dest_part: &Path,
    max_bytes: u64,
) -> Result<String> {
    let origin = validate_outbound_url(initial_url, OutboundUrlPolicy::PublicHttpsOnly)?;
    if !is_allowed_ytdlp_release_host(&origin) {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "blocked non-official yt-dlp release download host",
        ));
    }
    let mut current = origin.clone();
    for hop in 0..=MAX_OUTBOUND_REDIRECTS {
        let resp = client.get(current.as_str()).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("yt-dlp binary download failed: {}", e.without_url()),
            )
        })?;
        let status = resp.status();
        if matches!(status.as_u16(), 301 | 302 | 303 | 307 | 308) {
            if hop == MAX_OUTBOUND_REDIRECTS {
                return Err(FiraError::new(ErrorCode::Network, "too many redirects"));
            }
            let loc = resp
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|v| v.to_str().ok())
                .ok_or_else(|| {
                    FiraError::new(ErrorCode::Network, "redirect missing Location header")
                })?;
            let next = current
                .join(loc)
                .map_err(|e| FiraError::invalid(format!("invalid redirect URL: {e}")))?;
            validate_redirect_hop(&origin, &next, OutboundUrlPolicy::PublicHttpsOnly)?;
            if !is_allowed_ytdlp_release_host(&next) {
                return Err(FiraError::new(
                    ErrorCode::PermissionDenied,
                    "blocked redirect outside official GitHub release hosts",
                ));
            }
            current = next;
            continue;
        }
        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("yt-dlp binary server returned HTTP {}", status.as_u16()),
            ));
        }
        if let Some(len) = resp.content_length() {
            if len > max_bytes {
                return Err(FiraError::invalid(format!(
                    "yt-dlp binary exceeds {max_bytes} byte limit"
                )));
            }
        }

        let mut file = tokio::fs::File::create(dest_part).await?;
        let mut hasher = Sha256Context::new(&SHA256);
        let mut written = 0u64;
        let mut stream = resp.bytes_stream();
        while let Some(chunk_res) = stream.next().await {
            let chunk = chunk_res.map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("yt-dlp binary stream error: {}", e.without_url()),
                )
            })?;
            written = written.saturating_add(chunk.len() as u64);
            if written > max_bytes {
                return Err(FiraError::invalid(format!(
                    "yt-dlp binary exceeds {max_bytes} byte limit"
                )));
            }
            hasher.update(&chunk);
            file.write_all(&chunk).await?;
        }
        file.flush().await?;
        let digest = hasher.finish();
        return Ok(hex::encode(digest.as_ref()));
    }
    Err(FiraError::new(ErrorCode::Network, "too many redirects"))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use crate::{NetworkConnectionType, NetworkEnvironment};

    #[test]
    fn validates_urls_selectors_subtitles_and_cookie_browsers() {
        assert!(validate_yt_video_url("https://www.youtube.com/watch?v=dQw4w9WgXcQ").is_ok());
        assert!(validate_yt_video_url("http://127.0.0.1:8080/video").is_err());
        assert!(validate_yt_video_url("http://169.254.169.254/latest/meta-data/").is_err());
        assert!(validate_yt_video_url("file:///etc/passwd").is_err());
        assert!(validate_yt_video_url("--exec=calc.exe").is_err());
        assert!(validate_yt_video_url("https://user:pass@example.com/v").is_err());

        assert!(validate_format_selector("bv*[height<=1080][ext=mp4]+ba[ext=m4a]/b").is_ok());
        assert!(validate_format_selector("-f bad").is_err());
        assert!(validate_format_selector("best; rm -rf /").is_err());
        assert!(validate_format_selector("best | cat").is_err());

        assert_eq!(
            validate_subtitle_langs_csv("zh-Hans, en, EN, ja").unwrap(),
            vec!["zh-Hans", "en", "ja"]
        );
        assert!(validate_subtitle_lang("--all").is_err());
        assert!(validate_subtitle_lang("en;whoami").is_err());

        assert_eq!(validate_cookies_from_browser("Chrome").unwrap(), "chrome");
        assert!(validate_cookies_from_browser("chrome;evil").is_err());

        assert!(validate_custom_binary_path("relative/yt-dlp").is_err());
        assert!(validate_custom_output_dir("relative/out").is_err());

        #[cfg(windows)]
        {
            assert!(validate_custom_binary_path(r"C:\tools\yt-dlp.exe").is_ok());
            assert!(validate_custom_binary_path(r"C:\tools\yt-dlp.bat").is_err());
            assert!(validate_custom_binary_path(r"C:\tools\yt-dlp.bat.").is_err());
            assert!(validate_custom_binary_path(r"C:\tools\yt-dlp.cmd ").is_err());
            assert!(validate_custom_binary_path(r"C:\tools\..\bin\yt-dlp.exe").is_err());
            assert!(validate_custom_output_dir(r"C:\downloads\fireplayer").is_ok());
            assert!(validate_custom_output_dir(r"C:\downloads\..\escape").is_err());
        }
        #[cfg(not(windows))]
        {
            assert!(validate_custom_binary_path("/usr/local/bin/yt-dlp").is_ok());
            assert!(validate_custom_binary_path("/tmp/yt-dlp.bat").is_err());
            assert!(validate_custom_binary_path("/tmp/yt-dlp.bat.").is_err());
            assert!(validate_custom_binary_path("/tmp/../bin/yt-dlp").is_err());
            assert!(validate_custom_output_dir("/tmp/downloads").is_ok());
            assert!(validate_custom_output_dir("/tmp/../escape").is_err());
        }
    }

    #[test]
    fn parses_sha256_sums_and_release_host_allowlist() {
        let sample = "\
# comment
0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  yt-dlp.exe
fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210  *yt-dlp_macos
badhash  yt-dlp_linux
";
        assert_eq!(
            parse_sha256_sums_entry(sample, "yt-dlp.exe").as_deref(),
            Some("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
        );
        assert_eq!(
            parse_sha256_sums_entry(sample, "yt-dlp_macos").as_deref(),
            Some("fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210")
        );
        assert!(parse_sha256_sums_entry(sample, "yt-dlp_linux").is_none());

        assert!(is_allowed_ytdlp_release_host(
            &Url::parse("https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe")
                .unwrap()
        ));
        assert!(is_allowed_ytdlp_release_host(
            &Url::parse("https://objects.githubusercontent.com/abc").unwrap()
        ));
        assert!(!is_allowed_ytdlp_release_host(
            &Url::parse("http://github.com/yt-dlp/yt-dlp").unwrap()
        ));
        assert!(!is_allowed_ytdlp_release_host(
            &Url::parse("https://evil.example.com/yt-dlp.exe").unwrap()
        ));
    }

    #[test]
    fn parses_progress_and_final_path_lines() {
        let p =
            parse_ytdlp_progress_line("FIRA_PROG|downloading|5242880|10485760|NA|1048576.5|5.2")
                .unwrap();
        assert_eq!(p.status, "downloading");
        assert_eq!(p.bytes_done, 5_242_880);
        assert_eq!(p.bytes_total, 10_485_760);
        assert!((p.progress - 0.5).abs() < 1e-6);
        assert_eq!(p.speed_bps, Some(1_048_577));
        assert_eq!(p.eta_seconds, Some(5));

        let est = parse_ytdlp_progress_line("FIRA_PROG|downloading|1000|NA|4000|NA|NA").unwrap();
        assert_eq!(est.bytes_total, 4000);
        assert!((est.progress - 0.25).abs() < 1e-6);
        assert_eq!(est.speed_bps, None);
        assert_eq!(est.eta_seconds, None);

        let fin = parse_ytdlp_progress_line("FIRA_PROG|finished|4000|4000|NA|NA|0").unwrap();
        assert_eq!(fin.progress, 1.0);

        assert_eq!(
            parse_ytdlp_final_path_line("FIRA_FINAL|/offline/yt_downloads/demo_abcd1234.mp4")
                .as_deref(),
            Some("/offline/yt_downloads/demo_abcd1234.mp4")
        );
        assert!(parse_ytdlp_final_path_line("FIRA_FINAL|NA").is_none());
    }

    #[test]
    fn parses_probe_json_formats_presets_and_subtitles() {
        let sample = json!({
            "webpage_url": "https://example.com/watch?v=123",
            "title": "4K Cinema Demo",
            "uploader": "Fira Studio",
            "duration": 120.0,
            "thumbnail": "https://cdn.example.com/thumb.jpg",
            "extractor_key": "DemoTube",
            "formats": [
                {
                    "format_id": "sb0",
                    "ext": "mhtml",
                    "vcodec": "none",
                    "acodec": "none"
                },
                {
                    "format_id": "137",
                    "ext": "mp4",
                    "width": 1920,
                    "height": 1080,
                    "fps": 60.0,
                    "vcodec": "avc1",
                    "acodec": "none",
                    "filesize": 50_000_000u64,
                    "tbr": 3500.0
                },
                {
                    "format_id": "22",
                    "ext": "mp4",
                    "width": 1280,
                    "height": 720,
                    "fps": 30.0,
                    "vcodec": "avc1",
                    "acodec": "mp4a",
                    "filesize_approx": 25_000_000u64,
                    "tbr": 1600.0
                },
                {
                    "format_id": "140",
                    "ext": "m4a",
                    "vcodec": "none",
                    "acodec": "mp4a.40.2",
                    "filesize": 2_000_000u64,
                    "tbr": 128.0
                }
            ],
            "subtitles": {
                "en": [{"ext": "vtt", "name": "English"}],
                "zh-Hans": [{"ext": "srt", "name": "Chinese (Simplified)"}]
            },
            "automatic_captions": {
                "ja": [{"ext": "vtt", "name": "Japanese (auto)"}]
            }
        })
        .to_string();

        let with_ffmpeg =
            parse_ytdlp_probe_json(&sample, "https://example.com/watch?v=123", true).unwrap();
        assert_eq!(with_ffmpeg.title, "4K Cinema Demo");
        assert_eq!(with_ffmpeg.uploader.as_deref(), Some("Fira Studio"));
        assert_eq!(with_ffmpeg.formats.len(), 3);
        assert_eq!(with_ffmpeg.formats[0].format_id, "137");
        assert_eq!(with_ffmpeg.formats[0].resolution, "1080p60");
        assert!(with_ffmpeg.formats[0].needs_merge);
        assert!(!with_ffmpeg.formats[0].filesize_estimated);
        assert_eq!(with_ffmpeg.formats[1].format_id, "22");
        assert!(!with_ffmpeg.formats[1].needs_merge);
        assert!(with_ffmpeg.formats[1].filesize_estimated);
        assert!(with_ffmpeg.formats[2].is_audio_only);
        assert_eq!(with_ffmpeg.subtitles[0].lang, "zh-Hans");
        assert!(!with_ffmpeg.subtitles[0].is_auto);
        assert_eq!(with_ffmpeg.subtitles[1].lang, "en");
        assert_eq!(with_ffmpeg.subtitles[2].lang, "ja");
        assert!(with_ffmpeg.subtitles[2].is_auto);
        assert!(with_ffmpeg.presets.iter().any(|p| p.id == "audio_mp3"));
        assert_eq!(with_ffmpeg.presets[0].estimated_bytes, Some(52_000_000));

        let no_ffmpeg =
            parse_ytdlp_probe_json(&sample, "https://example.com/watch?v=123", false).unwrap();
        assert!(!no_ffmpeg.presets.iter().any(|p| p.id == "audio_mp3"));
        assert_eq!(no_ffmpeg.presets[0].format_selector, "b[ext=mp4]/b");
        assert_eq!(no_ffmpeg.presets[0].estimated_bytes, Some(25_000_000));
    }

    #[test]
    fn builds_safe_argv_with_option_terminator_before_url() {
        let args = build_ytdlp_download_args(
            "https://example.com/watch?v=1",
            "bv*[height<=1080]+ba/b",
            false,
            &["zh-Hans".to_string(), "en".to_string()],
            true,
            "/tmp/out/demo_1234.%(ext)s",
            Some(Path::new("/usr/bin/ffmpeg")),
            Some("chrome"),
        );
        let len = args.len();
        assert_eq!(args[len - 2], "--");
        assert_eq!(args[len - 1], "https://example.com/watch?v=1");
        assert!(args.contains(&"--no-simulate".to_string()));
        assert!(args.contains(&"--no-quiet".to_string()));
        assert!(args.contains(&"--progress".to_string()));
        assert!(args.contains(&format!(
            "postprocess:{FIRA_POSTPROCESS_PREFIX}%(progress.status)s"
        )));
        assert!(args.contains(&"--embed-subs".to_string()));
        assert!(args.contains(&"--cookies-from-browser".to_string()));
        assert!(args.contains(&"chrome".to_string()));

        // Audio MP3 preset must resolve to an mp3-recognised selector and pass `-x --audio-format mp3` when ffmpeg is present.
        let mp3_selector = resolve_preset_format_selector("audio_mp3", true);
        assert_eq!(mp3_selector, "ba[ext=mp3]/ba/b");
        assert_eq!(
            infer_container_from_path_or_task(None, true, &mp3_selector),
            "mp3"
        );
        let mp3_args = build_ytdlp_download_args(
            "https://example.com/watch?v=2",
            &mp3_selector,
            true,
            &[],
            false,
            "/tmp/out/audio_1234.%(ext)s",
            Some(Path::new("/usr/bin/ffmpeg")),
            None,
        );
        let audio_fmt_idx = mp3_args
            .iter()
            .position(|a| a == "--audio-format")
            .expect("expected --audio-format for audio_mp3 with ffmpeg");
        assert!(mp3_args.contains(&"-x".to_string()));
        assert_eq!(mp3_args[audio_fmt_idx + 1], "mp3");

        // Audio M4A without ffmpeg must NOT pass `-x` or `--audio-format` so yt-dlp downloads native audio directly.
        let m4a_selector = resolve_preset_format_selector("audio_m4a", false);
        let m4a_no_ffmpeg = build_ytdlp_download_args(
            "https://example.com/watch?v=3",
            &m4a_selector,
            true,
            &[],
            false,
            "/tmp/out/audio_5678.%(ext)s",
            None,
            None,
        );
        assert!(!m4a_no_ffmpeg.contains(&"-x".to_string()));
        assert!(!m4a_no_ffmpeg.contains(&"--audio-format".to_string()));
    }

    #[tokio::test]
    async fn cancels_silent_running_child_promptly() {
        #[cfg(windows)]
        let mut cmd = {
            let mut c = configure_hidden_command(Path::new("powershell.exe"));
            c.args(["-NoProfile", "-Command", "Start-Sleep -Seconds 20"]);
            c
        };
        #[cfg(not(windows))]
        let mut cmd = {
            let mut c = configure_hidden_command(Path::new("sleep"));
            c.arg("20");
            c
        };

        let mut child = cmd.spawn().expect("spawn silent sleeping child");
        let (cancel_tx, mut cancel_rx) = watch::channel(false);

        let canceller = tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(120)).await;
            let _ = cancel_tx.send(true);
        });

        let started = std::time::Instant::now();
        let run_out = tokio::time::timeout(
            Duration::from_secs(5),
            drive_ytdlp_child(&mut child, &mut cancel_rx, |_| {}, || {}),
        )
        .await
        .expect("silent child must be cancelled promptly without hanging");
        let _ = canceller.await;

        assert!(run_out.cancelled);
        assert!(started.elapsed() < Duration::from_secs(5));
    }

    #[tokio::test]
    async fn parses_progress_and_markers_on_stderr_without_polluting_error_tail() {
        #[cfg(windows)]
        let mut cmd = {
            let mut c = configure_hidden_command(Path::new("powershell.exe"));
            c.args([
                "-NoProfile",
                "-Command",
                "[Console]::Error.WriteLine('FIRA_PROG|downloading|50|100|NA|10|5'); [Console]::Error.WriteLine('FIRA_POST|started'); [Console]::Error.WriteLine('ERROR: sample warning'); [Console]::Out.WriteLine('FIRA_FINAL|/out/v.mp4')",
            ]);
            c
        };
        #[cfg(not(windows))]
        let mut cmd = {
            let mut c = configure_hidden_command(Path::new("sh"));
            c.args([
                "-c",
                "printf 'FIRA_PROG|downloading|50|100|NA|10|5\\nFIRA_POST|started\\nERROR: sample warning\\n' >&2; printf 'FIRA_FINAL|/out/v.mp4\\n'",
            ]);
            c
        };

        let mut child = cmd.spawn().expect("spawn marker test child");
        let (_cancel_tx, mut cancel_rx) = watch::channel(false);
        let mut progress_events = Vec::new();
        let mut merging_hits = 0usize;

        let run_out = drive_ytdlp_child(
            &mut child,
            &mut cancel_rx,
            |prog| progress_events.push(prog),
            || merging_hits += 1,
        )
        .await;
        let exit = child.wait().await.expect("wait for marker child");
        assert!(exit.success());

        assert!(!run_out.cancelled);
        assert_eq!(progress_events.len(), 1);
        assert_eq!(progress_events[0].bytes_done, 50);
        assert_eq!(progress_events[0].bytes_total, 100);
        assert_eq!(merging_hits, 1);
        assert_eq!(run_out.final_path.as_deref(), Some("/out/v.mp4"));
        assert_eq!(
            run_out.last_stderr_lines,
            vec!["ERROR: sample warning".to_string()]
        );
    }

    #[test]
    fn stale_worker_finish_does_not_clobber_restarted_generation() {
        let dir = std::env::temp_dir().join(format!(
            "fira_yt_gen_test_{}_{}",
            std::process::id(),
            Uuid::new_v4()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let hub = YtDownloadHub::open(&dir);
        let task_id = "gen-task-1";
        hub.upsert_task(
            YtDownloadTask {
                id: task_id.to_string(),
                url: "https://example.com/v".to_string(),
                title: "Gen Test".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Downloading,
                progress: 0.25,
                bytes_done: 25,
                bytes_total: 100,
                speed_bps: None,
                eta_seconds: None,
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: None,
                created_at: 1,
                updated_at: 1,
            },
            true,
        );

        let (gen1, rx1) = hub.register_cancel(task_id);
        assert!(hub.is_current_generation(task_id, gen1));

        // Retry supersedes gen1 with gen2 and cancels rx1.
        let (gen2, rx2) = hub.register_cancel(task_id);
        assert!(gen2 > gen1);
        assert!(*rx1.borrow());
        assert!(!*rx2.borrow());
        assert!(!hub.is_current_generation(task_id, gen1));
        assert!(hub.is_current_generation(task_id, gen2));

        // Stale gen1 worker must NOT mutate task state or clear gen2's active slot.
        let stale_res = hub.mutate_task_for_generation(task_id, gen1, true, |t| {
            t.status = YtDownloadStatus::Cancelled;
        });
        assert!(stale_res.is_none());
        assert_eq!(
            hub.get_task(task_id).unwrap().status,
            YtDownloadStatus::Downloading
        );

        hub.finish_active(task_id, gen1);
        assert!(hub.is_current_generation(task_id, gen2));

        // Current gen2 worker CAN mutate and finish cleanly.
        let fresh_res = hub.mutate_task_for_generation(task_id, gen2, true, |t| {
            t.status = YtDownloadStatus::Completed;
            t.progress = 1.0;
        });
        assert!(fresh_res.is_some());
        assert_eq!(
            hub.get_task(task_id).unwrap().status,
            YtDownloadStatus::Completed
        );
        hub.finish_active(task_id, gen2);
        assert!(!hub.is_current_generation(task_id, gen2));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn reconciles_interrupted_tasks_on_boot() {
        let mut tasks = vec![
            YtDownloadTask {
                id: "t1".to_string(),
                url: "https://example.com/a".to_string(),
                title: "A".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Downloading,
                progress: 0.4,
                bytes_done: 400,
                bytes_total: 1000,
                speed_bps: Some(100),
                eta_seconds: Some(6),
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: None,
                created_at: 10,
                updated_at: 10,
            },
            YtDownloadTask {
                id: "t2".to_string(),
                url: "https://example.com/b".to_string(),
                title: "B".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Completed,
                progress: 1.0,
                bytes_done: 1000,
                bytes_total: 1000,
                speed_bps: None,
                eta_seconds: None,
                local_path: Some("/tmp/b.mp4".to_string()),
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: None,
                created_at: 20,
                updated_at: 20,
            },
        ];
        assert_eq!(reconcile_interrupted_tasks_in_place(&mut tasks), 1);
        assert_eq!(tasks[0].status, YtDownloadStatus::Failed);
        assert!(tasks[0].error.as_deref().unwrap().contains("Interrupted"));
        assert_eq!(tasks[1].status, YtDownloadStatus::Completed);
    }

    #[tokio::test]
    async fn enforces_default_off_app_store_gate_config_rpc_and_reset_cleanup() {
        let dir = std::env::temp_dir().join(format!(
            "fira_yt_download_test_{}_{}",
            std::process::id(),
            Uuid::new_v4()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let core = FiraCore::open(&dir, None).await.unwrap();

        // 1. Default OFF: status succeeds with enabled=false, probe/enqueue rejected.
        let status_json = core
            .get_setting(QUERY_YT_DOWNLOAD_STATUS.to_string())
            .await
            .unwrap()
            .unwrap();
        let status: YtDlpEnvironmentStatus = serde_json::from_str(&status_json).unwrap();
        assert_eq!(status.plugin_id, OFFICIAL_YT_DOWNLOAD_PLUGIN_ID);
        assert!(!status.enabled);
        assert!(status.channel_allowed);
        assert_eq!(
            status.platform_supported,
            is_yt_download_platform_supported()
        );

        assert!(core
            .set_setting(
                CMD_YT_DOWNLOAD_PROBE.to_string(),
                r#"{"reqId":"p1","url":"https://example.com/v"}"#.to_string(),
            )
            .await
            .is_err());

        // 2. Enable via official plugin setting + update config via RPC.
        core.set_setting(SETTING_YT_DOWNLOAD_ENABLED.to_string(), "true".to_string())
            .await
            .unwrap();
        assert!(core.is_official_yt_download_enabled().await);

        core.set_setting(
            CMD_YT_DOWNLOAD_CONFIG.to_string(),
            json!({
                "reqId": "cfg1",
                "defaultFormat": "best_720p",
                "embedSubtitles": false,
                "subtitleLangs": "en,ja",
                "cookiesFromBrowser": "firefox"
            })
            .to_string(),
        )
        .await
        .unwrap();
        let cfg_res = core
            .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}cfg1"))
            .await
            .unwrap()
            .unwrap();
        let cfg_status: YtDlpEnvironmentStatus = serde_json::from_str(&cfg_res).unwrap();
        assert!(cfg_status.enabled);
        assert_eq!(cfg_status.config.default_format, "best_720p");
        assert!(!cfg_status.config.embed_subtitles);
        assert_eq!(cfg_status.config.subtitle_langs, "en,ja");
        assert_eq!(
            cfg_status.config.cookies_from_browser.as_deref(),
            Some("firefox")
        );

        // 3. Metered network blocks enqueue cleanly.
        core.set_network_environment(NetworkEnvironment {
            away: true,
            metered: true,
            low_battery: false,
            current_ssid: None,
            connection_type: NetworkConnectionType::Cellular,
        })
        .await
        .unwrap();
        let metered_err = core
            .set_setting(
                CMD_YT_DOWNLOAD_ENQUEUE.to_string(),
                r#"{"reqId":"e1","url":"https://example.com/watch?v=1"}"#.to_string(),
            )
            .await
            .unwrap_err();
        assert!(metered_err.message.contains("wifi_only_metered"));

        // 4. AppStore channel strictly disables and blocks yt_download RPCs.
        core.set_distribution_channel(DistributionChannel::AppStore);
        assert!(!core.is_official_yt_download_enabled().await);
        let store_status: YtDlpEnvironmentStatus = serde_json::from_str(
            &core
                .get_setting(QUERY_YT_DOWNLOAD_STATUS.to_string())
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert!(!store_status.channel_allowed);
        assert!(!store_status.enabled);
        assert_eq!(
            store_status.unsupported_reason.as_deref(),
            Some("app_store_restricted")
        );
        assert!(core
            .set_setting(
                CMD_YT_DOWNLOAD_CONFIG.to_string(),
                r#"{"defaultFormat":"best_mp4"}"#.to_string(),
            )
            .await
            .is_err());

        // 5. Switch back to OpenSource, create fake tools dir + task, verify remove & reset_all_data.
        core.set_distribution_channel(DistributionChannel::OpenSource);
        std::fs::create_dir_all(core.tools_dir()).unwrap();
        std::fs::write(core.tools_dir().join("dummy.bin"), b"ok").unwrap();
        core.yt_download.upsert_task(
            YtDownloadTask {
                id: "task-demo-1".to_string(),
                url: "https://example.com/v1".to_string(),
                title: "Demo".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Failed,
                progress: 0.0,
                bytes_done: 0,
                bytes_total: 0,
                speed_bps: None,
                eta_seconds: None,
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: Some("network".to_string()),
                created_at: 1,
                updated_at: 1,
            },
            true,
        );

        let listed: Vec<YtDownloadTask> = serde_json::from_str(
            &core
                .get_setting(QUERY_YT_DOWNLOAD_LIST.to_string())
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(listed.len(), 1);

        core.reset_all_data().await.unwrap();
        assert!(!core.tools_dir().exists());
        assert!(core.yt_download_list().await.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn handles_cancel_remove_config_clear_and_boot_reconciliation_via_rpc() {
        let dir = std::env::temp_dir().join(format!(
            "fira_yt_download_rpc_{}_{}",
            std::process::id(),
            Uuid::new_v4()
        ));
        let _ = std::fs::remove_dir_all(&dir);

        // Pre-seed an interrupted Downloading task + a Completed task with media & sidecar subtitle.
        let yt_dir = dir.join("offline").join("yt_downloads");
        std::fs::create_dir_all(&yt_dir).unwrap();
        let media_file = yt_dir.join("clip_abc.mp4");
        let sub_file = yt_dir.join("clip_abc.en.srt");
        std::fs::write(&media_file, b"mp4bytes").unwrap();
        std::fs::write(&sub_file, b"1\n00:00:01,000 --> 00:00:02,000\nHi\n").unwrap();

        let seeded = vec![
            YtDownloadTask {
                id: "interrupted-1".to_string(),
                url: "https://example.com/interrupted".to_string(),
                title: "Interrupted Video".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Downloading,
                progress: 0.5,
                bytes_done: 500,
                bytes_total: 1000,
                speed_bps: Some(128),
                eta_seconds: Some(4),
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: None,
                created_at: 200,
                updated_at: 200,
            },
            YtDownloadTask {
                id: "completed-1".to_string(),
                url: "https://example.com/done".to_string(),
                title: "Completed Video".to_string(),
                uploader: Some("Creator".to_string()),
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "1080p".to_string(),
                audio_only: false,
                subtitle_langs: vec!["en".to_string()],
                embed_subtitles: true,
                status: YtDownloadStatus::Completed,
                progress: 1.0,
                bytes_done: 8,
                bytes_total: 8,
                speed_bps: None,
                eta_seconds: None,
                local_path: Some(media_file.to_string_lossy().to_string()),
                container: "mp4".to_string(),
                subtitle_paths: vec![sub_file.to_string_lossy().to_string()],
                error: None,
                created_at: 100,
                updated_at: 100,
            },
        ];
        save_tasks_to_disk(&yt_dir.join("tasks.json"), &seeded).unwrap();

        // Boot reconciles interrupted Downloading -> Failed while preserving Completed.
        let core = FiraCore::open(&dir, None).await.unwrap();
        let list: Vec<YtDownloadTask> = serde_json::from_str(
            &core
                .get_setting(QUERY_YT_DOWNLOAD_LIST.to_string())
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].id, "interrupted-1");
        assert_eq!(list[0].status, YtDownloadStatus::Failed);
        assert!(list[0].error.as_deref().unwrap().contains("Interrupted"));
        assert_eq!(list[1].id, "completed-1");
        assert_eq!(list[1].status, YtDownloadStatus::Completed);

        // Cancel RPC marks non-completed task as Cancelled.
        core.set_setting(
            CMD_YT_DOWNLOAD_CANCEL.to_string(),
            json!({ "reqId": "c1", "taskId": "interrupted-1" }).to_string(),
        )
        .await
        .unwrap();
        let cancelled: YtDownloadTask = serde_json::from_str(
            &core
                .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}c1"))
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(cancelled.status, YtDownloadStatus::Cancelled);

        // Retry on already Completed task returns Completed cleanly when enabled.
        core.set_setting(SETTING_YT_DOWNLOAD_ENABLED.to_string(), "true".to_string())
            .await
            .unwrap();
        core.set_setting(
            CMD_YT_DOWNLOAD_RETRY.to_string(),
            json!({ "reqId": "r1", "taskId": "completed-1" }).to_string(),
        )
        .await
        .unwrap();
        let retried: YtDownloadTask = serde_json::from_str(
            &core
                .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}r1"))
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(retried.status, YtDownloadStatus::Completed);

        // Remove RPC with deleteFile=true removes both media file and sidecar subtitle.
        core.set_setting(
            CMD_YT_DOWNLOAD_REMOVE.to_string(),
            json!({ "reqId": "rm1", "taskId": "completed-1", "deleteFile": true }).to_string(),
        )
        .await
        .unwrap();
        let rm_json: Value = serde_json::from_str(
            &core
                .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}rm1"))
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(rm_json["removed"], true);
        assert!(!media_file.exists());
        assert!(!sub_file.exists());

        // Remove RPC with deleteFile=true also cleans leftover `.part` / `.ytdl` fragments when `local_path` is None.
        let partial_stem = task_stem_prefix("interrupted-1", "Interrupted Video");
        let part_file = yt_dir.join(format!("{partial_stem}.mp4.part"));
        let ytdl_file = yt_dir.join(format!("{partial_stem}.ytdl"));
        std::fs::write(&part_file, b"partial").unwrap();
        std::fs::write(&ytdl_file, b"{}").unwrap();
        core.set_setting(
            CMD_YT_DOWNLOAD_REMOVE.to_string(),
            json!({ "reqId": "rm2", "taskId": "interrupted-1", "deleteFile": true }).to_string(),
        )
        .await
        .unwrap();
        assert!(!part_file.exists());
        assert!(!ytdl_file.exists());

        // Retry on an already active (Downloading) task is a safe no-op returning the existing task.
        core.yt_download.upsert_task(
            YtDownloadTask {
                id: "active-1".to_string(),
                url: "https://example.com/active".to_string(),
                title: "Active Video".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Downloading,
                progress: 0.35,
                bytes_done: 350,
                bytes_total: 1000,
                speed_bps: Some(100),
                eta_seconds: Some(6),
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: None,
                created_at: 300,
                updated_at: 300,
            },
            true,
        );
        core.set_setting(
            CMD_YT_DOWNLOAD_RETRY.to_string(),
            json!({ "reqId": "r_active", "taskId": "active-1" }).to_string(),
        )
        .await
        .unwrap();
        let active_retry: YtDownloadTask = serde_json::from_str(
            &core
                .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}r_active"))
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(active_retry.status, YtDownloadStatus::Downloading);
        assert!((active_retry.progress - 0.35).abs() < 1e-6);

        // Retry re-validates persisted URL and format selector against tampering.
        core.yt_download.upsert_task(
            YtDownloadTask {
                id: "tampered-url".to_string(),
                url: "http://127.0.0.1/ssrf".to_string(),
                title: "Tampered".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "b".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Failed,
                progress: 0.0,
                bytes_done: 0,
                bytes_total: 0,
                speed_bps: None,
                eta_seconds: None,
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: Some("failed".to_string()),
                created_at: 301,
                updated_at: 301,
            },
            true,
        );
        assert!(core
            .set_setting(
                CMD_YT_DOWNLOAD_RETRY.to_string(),
                json!({ "taskId": "tampered-url" }).to_string(),
            )
            .await
            .is_err());

        core.yt_download.upsert_task(
            YtDownloadTask {
                id: "tampered-fmt".to_string(),
                url: "https://example.com/ok".to_string(),
                title: "Tampered Fmt".to_string(),
                uploader: None,
                thumbnail_url: None,
                format_selector: "best;rm -rf /".to_string(),
                quality_label: "720p".to_string(),
                audio_only: false,
                subtitle_langs: Vec::new(),
                embed_subtitles: false,
                status: YtDownloadStatus::Failed,
                progress: 0.0,
                bytes_done: 0,
                bytes_total: 0,
                speed_bps: None,
                eta_seconds: None,
                local_path: None,
                container: "mp4".to_string(),
                subtitle_paths: Vec::new(),
                error: Some("failed".to_string()),
                created_at: 302,
                updated_at: 302,
            },
            true,
        );
        assert!(core
            .set_setting(
                CMD_YT_DOWNLOAD_RETRY.to_string(),
                json!({ "taskId": "tampered-fmt" }).to_string(),
            )
            .await
            .is_err());

        // Config RPC clears optional overrides when passed empty string, and rejects invalid inputs.
        core.set_setting(
            CMD_YT_DOWNLOAD_CONFIG.to_string(),
            json!({ "reqId": "cf1", "cookiesFromBrowser": "edge" }).to_string(),
        )
        .await
        .unwrap();
        core.set_setting(
            CMD_YT_DOWNLOAD_CONFIG.to_string(),
            json!({ "reqId": "cf2", "cookiesFromBrowser": "" }).to_string(),
        )
        .await
        .unwrap();
        let cleared: YtDlpEnvironmentStatus = serde_json::from_str(
            &core
                .get_setting(format!("{CMD_RESULT_YT_DOWNLOAD_PREFIX}cf2"))
                .await
                .unwrap()
                .unwrap(),
        )
        .unwrap();
        assert_eq!(cleared.config.cookies_from_browser, None);
        assert!(core
            .set_setting(
                CMD_YT_DOWNLOAD_CONFIG.to_string(),
                json!({ "cookiesFromBrowser": "badbrowser" }).to_string(),
            )
            .await
            .is_err());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
