// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Reproducible P95 performance telemetry benchmark for Fira Player.
//!
//! Measures and reports p50 / p95 / p99 latency for three release-critical paths:
//! 1. Large-library first-screen query (`--items`, default 2,048 synthetic movies in temp SQLite).
//! 2. Playback startup (`resolve_playback` + loopback proxy registration + first 4 KiB byte read).
//! 3. Seek recovery (cross-chunk 64 KiB `Range` seeks over loopback HTTP proxy).
//!
//! Usage:
//! ```text
//! cargo run --manifest-path core/Cargo.toml -p fira-core --example bench_p95 --release -- \
//!   --items 2048 --iterations 30 --json-out p95-telemetry.json --markdown-out p95-summary.md
//! ```

use axum::http::{header, StatusCode};
use fira_core::{FiraCore, LibraryFilter, LibraryKindFilter, LibrarySortBy};
use fira_scanner::filename::ParsedFilename;
use fira_scanner::ScannedVideo;
use fira_types::{now_ms, HdrFormat, MediaKind, SourceConfig, SourceKind, VideoProbeInfo};
use fira_vfs::{LocalVfs, Vfs, VfsPath};
use serde::Serialize;
use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const BENCH_MEDIA_BYTES: usize = 3 * 1024 * 1024;
const BENCH_VIDEO_NAME: &str = "Fira.Bench.Startup.2025.4K.HEVC.mkv";

#[derive(Debug, Clone)]
struct BenchConfig {
    items: usize,
    iterations: usize,
    json_out: Option<PathBuf>,
    markdown_out: Option<PathBuf>,
    budget_first_screen_ms: Option<f64>,
    budget_startup_ms: Option<f64>,
    budget_seek_ms: Option<f64>,
}

impl Default for BenchConfig {
    fn default() -> Self {
        Self {
            items: 2048,
            iterations: 30,
            json_out: None,
            markdown_out: None,
            budget_first_screen_ms: None,
            budget_startup_ms: None,
            budget_seek_ms: None,
        }
    }
}

#[derive(Debug, Clone, Serialize)]
struct MetricReport {
    metric: String,
    samples: usize,
    min_ms: f64,
    mean_ms: f64,
    p50_ms: f64,
    p95_ms: f64,
    p99_ms: f64,
    max_ms: f64,
    budget_p95_ms: Option<f64>,
    passed_budget: bool,
}

#[derive(Debug, Clone, Serialize)]
struct TelemetryReport {
    schema_version: u32,
    core_version: String,
    recorded_at_ms: i64,
    library_items: usize,
    iterations: usize,
    platform_os: String,
    platform_arch: String,
    metrics: Vec<MetricReport>,
    all_budgets_passed: bool,
}

struct TempDirGuard(PathBuf);

impl TempDirGuard {
    fn create(prefix: &str) -> Result<Self, String> {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let path = std::env::temp_dir().join(format!("{prefix}_{}_{}", std::process::id(), nanos));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).map_err(|e| format!("create temp dir: {e}"))?;
        Ok(Self(path))
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct LatencyWindow {
    samples_ms: Vec<f64>,
}

impl LatencyWindow {
    fn with_capacity(capacity: usize) -> Self {
        Self {
            samples_ms: Vec::with_capacity(capacity),
        }
    }

    fn record_duration(&mut self, d: Duration) {
        let ms = d.as_secs_f64() * 1000.0;
        if ms.is_finite() && ms >= 0.0 {
            self.samples_ms.push(ms);
        }
    }

    fn to_report(&self, metric: &str, budget_p95_ms: Option<f64>) -> MetricReport {
        if self.samples_ms.is_empty() {
            return MetricReport {
                metric: metric.to_string(),
                samples: 0,
                min_ms: 0.0,
                mean_ms: 0.0,
                p50_ms: 0.0,
                p95_ms: 0.0,
                p99_ms: 0.0,
                max_ms: 0.0,
                budget_p95_ms,
                passed_budget: true,
            };
        }
        let mut sorted = self.samples_ms.clone();
        sorted.sort_by(f64::total_cmp);
        let len = sorted.len();
        let mean_ms = sorted.iter().sum::<f64>() / (len as f64);
        let p50_ms = nearest_rank(&sorted, 0.50);
        let p95_ms = nearest_rank(&sorted, 0.95);
        let p99_ms = nearest_rank(&sorted, 0.99);
        let passed_budget = budget_p95_ms.is_none_or(|b| p95_ms <= b);
        MetricReport {
            metric: metric.to_string(),
            samples: len,
            min_ms: round3(sorted[0]),
            mean_ms: round3(mean_ms),
            p50_ms: round3(p50_ms),
            p95_ms: round3(p95_ms),
            p99_ms: round3(p99_ms),
            max_ms: round3(sorted[len - 1]),
            budget_p95_ms,
            passed_budget,
        }
    }
}

fn nearest_rank(sorted: &[f64], percentile: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len() as f64) * percentile).ceil() as usize;
    sorted[idx.saturating_sub(1).min(sorted.len() - 1)]
}

fn round3(v: f64) -> f64 {
    (v * 1000.0).round() / 1000.0
}

fn parse_args() -> Result<BenchConfig, String> {
    let mut cfg = BenchConfig::default();
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--items" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --items".to_string())?;
                cfg.items = raw
                    .parse::<usize>()
                    .map_err(|_| format!("invalid --items value: {raw}"))?
                    .max(10);
            }
            "--iterations" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --iterations".to_string())?;
                cfg.iterations = raw
                    .parse::<usize>()
                    .map_err(|_| format!("invalid --iterations value: {raw}"))?
                    .max(3);
            }
            "--json-out" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --json-out".to_string())?;
                cfg.json_out = Some(PathBuf::from(raw));
            }
            "--markdown-out" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --markdown-out".to_string())?;
                cfg.markdown_out = Some(PathBuf::from(raw));
            }
            "--budget-first-screen-ms" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --budget-first-screen-ms".to_string())?;
                cfg.budget_first_screen_ms = Some(
                    raw.parse::<f64>()
                        .map_err(|_| format!("invalid --budget-first-screen-ms: {raw}"))?,
                );
            }
            "--budget-startup-ms" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --budget-startup-ms".to_string())?;
                cfg.budget_startup_ms = Some(
                    raw.parse::<f64>()
                        .map_err(|_| format!("invalid --budget-startup-ms: {raw}"))?,
                );
            }
            "--budget-seek-ms" => {
                let raw = args
                    .next()
                    .ok_or_else(|| "missing value for --budget-seek-ms".to_string())?;
                cfg.budget_seek_ms = Some(
                    raw.parse::<f64>()
                        .map_err(|_| format!("invalid --budget-seek-ms: {raw}"))?,
                );
            }
            "--help" | "-h" => {
                println!(
                    "Fira Player P95 Telemetry Benchmark\n\
                     Options:\n\
                       --items <N>                    Synthetic library item count (default: 2048)\n\
                       --iterations <N>               Measurement iterations per metric (default: 30)\n\
                       --json-out <PATH>              Write JSON telemetry report to PATH\n\
                       --markdown-out <PATH>          Append Markdown table summary to PATH\n\
                       --budget-first-screen-ms <MS>  Fail if first-screen p95 exceeds MS\n\
                       --budget-startup-ms <MS>       Fail if playback-startup p95 exceeds MS\n\
                       --budget-seek-ms <MS>          Fail if seek-recovery p95 exceeds MS"
                );
                std::process::exit(0);
            }
            other => {
                return Err(format!("unknown argument: {other}"));
            }
        }
    }
    Ok(cfg)
}

fn build_synthetic_movies(count: usize) -> Result<Vec<ScannedVideo>, String> {
    let codecs = ["av1", "hevc", "h264"];
    let base_mtime = now_ms() - (count as i64) * 1000;
    let mut out = Vec::with_capacity(count);
    for i in 0..count {
        let codec = codecs[i % codecs.len()];
        let is_4k = i % 3 == 0;
        let height = if is_4k { 2160 } else { 1080 };
        let width = if is_4k { 3840 } else { 1920 };
        let resolution = if is_4k { "4K" } else { "1080p" };
        let hdr = if i % 4 == 0 {
            HdrFormat::Hdr10
        } else {
            HdrFormat::Sdr
        };
        let year = 2000 + (i % 26) as i32;
        let rel = format!("bench/movie_{i:05}/Fira.Bench.{i:05}.{year}.{resolution}.{codec}.mkv");
        let path = VfsPath::parse(&rel).ok_or_else(|| format!("parse vfs path: {rel}"))?;
        out.push(ScannedVideo {
            path,
            size: 4_000_000_000 + (i as u64) * 4096,
            mtime_ms: base_mtime + (i as i64) * 1000,
            parsed: ParsedFilename {
                title: format!("Bench Film {i:05}"),
                kind: MediaKind::Movie,
                year: Some(year),
                resolution: Some(resolution.to_string()),
                hdr,
                video_codec: Some(codec.to_string()),
                ..ParsedFilename::default()
            },
            nfo: None,
            series_nfo: None,
            season_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".to_string(),
                duration_ms: 5_400_000 + (i as u64) * 1000,
                video_codec: Some(codec.to_string()),
                width: Some(width),
                height: Some(height),
                hdr,
                bitrate_bps: Some(if is_4k { 24_000_000 } else { 8_000_000 }),
                dv_profile: None,
                dv_compat_id: None,
                streams: Vec::new(),
                chapters: Vec::new(),
            }),
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
            sidecar_episode_thumb: None,
        });
    }
    Ok(out)
}

fn synthetic_payload(len: usize) -> Vec<u8> {
    (0..len)
        .map(|i| ((i.wrapping_mul(37).wrapping_add(13)) % 251) as u8)
        .collect()
}

fn render_markdown(report: &TelemetryReport) -> String {
    let mut md = String::new();
    md.push_str(&format!(
        "### Fira Player P95 Performance Telemetry (v{}, {} items, {} iterations, {}/{})\n\n",
        report.core_version,
        report.library_items,
        report.iterations,
        report.platform_os,
        report.platform_arch
    ));
    md.push_str(
        "| Metric | Samples | p50 (ms) | **p95 (ms)** | p99 (ms) | Max (ms) | Budget (ms) | Status |\n",
    );
    md.push_str("| --- | ---: | ---: | ---: | ---: | ---: | ---: | :---: |\n");
    for m in &report.metrics {
        let budget_str = m
            .budget_p95_ms
            .map(|b| format!("{b:.1}"))
            .unwrap_or_else(|| "—".to_string());
        let status = if m.passed_budget { "PASS" } else { "FAIL" };
        md.push_str(&format!(
            "| `{}` | {} | {:.2} | **{:.2}** | {:.2} | {:.2} | {} | {} |\n",
            m.metric, m.samples, m.p50_ms, m.p95_ms, m.p99_ms, m.max_ms, budget_str, status
        ));
    }
    md.push('\n');
    md
}

async fn run_benchmark(cfg: &BenchConfig) -> Result<TelemetryReport, String> {
    let media_dir = TempDirGuard::create("fira_bench_media")?;
    let data_dir = TempDirGuard::create("fira_bench_data")?;

    let payload = synthetic_payload(BENCH_MEDIA_BYTES);
    fs::write(media_dir.path().join(BENCH_VIDEO_NAME), &payload)
        .map_err(|e| format!("write synthetic video: {e}"))?;

    let core = FiraCore::open(data_dir.path(), None)
        .await
        .map_err(|e| format!("open FiraCore: {e}"))?;

    let local_src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Bench Local Media".to_string(),
            addresses: vec![media_dir.path().to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .map_err(|e| format!("add local source: {e}"))?;
    core.scan_source(local_src_id, false)
        .await
        .map_err(|e| format!("scan local source: {e}"))?;

    let real_items = core
        .library()
        .list_media(None, 5, 0)
        .await
        .map_err(|e| format!("list real item: {e}"))?;
    let real_item_id = real_items
        .first()
        .ok_or_else(|| "expected scanned local media item".to_string())?
        .id;

    let synth_src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Bench Synthetic Large Library".to_string(),
            addresses: vec!["/virtual/bench".to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .map_err(|e| format!("add synthetic source: {e}"))?;
    let synthetic_videos = build_synthetic_movies(cfg.items)?;
    core.library()
        .ingest_scanned_videos(synth_src_id, synthetic_videos)
        .await
        .map_err(|e| format!("ingest synthetic movies: {e}"))?;

    let vfs: Arc<dyn Vfs> =
        Arc::new(LocalVfs::new(media_dir.path()).map_err(|e| format!("open LocalVfs: {e}"))?);
    let vpath = VfsPath::parse(BENCH_VIDEO_NAME)
        .ok_or_else(|| format!("parse vpath: {BENCH_VIDEO_NAME}"))?;
    let seek_proxy_url = core
        .proxy()
        .register_video(vfs.clone(), vpath.clone(), Some(BENCH_MEDIA_BYTES as u64))
        .await
        .map_err(|e| format!("register seek video: {e}"))?;
    let client = reqwest::Client::builder()
        .no_proxy()
        .build()
        .map_err(|e| format!("build reqwest client: {e}"))?;

    // Warm up caches & pools once before timed iterations.
    let _ = core
        .library()
        .list_items_filtered(LibraryFilter {
            kind: LibraryKindFilter::Movie,
            limit: 60,
            offset: 0,
            ..LibraryFilter::default()
        })
        .await
        .map_err(|e| format!("warmup query: {e}"))?;
    let _ = core
        .resolve_playback(real_item_id)
        .await
        .map_err(|e| format!("warmup resolve: {e}"))?;

    let mut first_screen_win = LatencyWindow::with_capacity(cfg.iterations);
    let mut startup_win = LatencyWindow::with_capacity(cfg.iterations);
    let mut seek_win = LatencyWindow::with_capacity(cfg.iterations);

    for _ in 0..cfg.iterations {
        let t0 = Instant::now();
        let page = core
            .library()
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Movie,
                sort_by: LibrarySortBy::AddedDesc,
                limit: 60,
                offset: 0,
                ..LibraryFilter::default()
            })
            .await
            .map_err(|e| format!("first-screen query: {e}"))?;
        let _ = core
            .library()
            .list_continue_watching(20)
            .await
            .map_err(|e| format!("continue watching query: {e}"))?;
        let _ = core
            .library()
            .list_genres()
            .await
            .map_err(|e| format!("genres query: {e}"))?;
        if page.is_empty() {
            return Err("first-screen query returned 0 items".to_string());
        }
        first_screen_win.record_duration(t0.elapsed());
    }

    for _ in 0..cfg.iterations {
        let t0 = Instant::now();
        let _ = core
            .resolve_playback(real_item_id)
            .await
            .map_err(|e| format!("resolve_playback: {e}"))?;
        let url = core
            .proxy()
            .register_video(vfs.clone(), vpath.clone(), Some(BENCH_MEDIA_BYTES as u64))
            .await
            .map_err(|e| format!("register startup video: {e}"))?;
        let resp = client
            .get(&url)
            .header(header::RANGE, "bytes=0-4095")
            .send()
            .await
            .map_err(|e| format!("startup GET: {e}"))?;
        if resp.status() != StatusCode::PARTIAL_CONTENT {
            return Err(format!("unexpected startup HTTP status: {}", resp.status()));
        }
        let chunk = resp
            .bytes()
            .await
            .map_err(|e| format!("startup bytes: {e}"))?;
        if chunk.len() != 4096 || chunk[..] != payload[0..4096] {
            return Err("startup first-byte payload mismatch".to_string());
        }
        startup_win.record_duration(t0.elapsed());
    }

    let seek_offsets = [
        262_144usize,
        600_000,
        1_048_576,
        1_750_000,
        2_200_000,
        BENCH_MEDIA_BYTES - 65_536,
    ];
    for i in 0..cfg.iterations {
        let start = seek_offsets[i % seek_offsets.len()];
        let end = (start + 65_535).min(BENCH_MEDIA_BYTES - 1);
        let t0 = Instant::now();
        let resp = client
            .get(&seek_proxy_url)
            .header(header::RANGE, format!("bytes={start}-{end}"))
            .send()
            .await
            .map_err(|e| format!("seek GET: {e}"))?;
        if resp.status() != StatusCode::PARTIAL_CONTENT {
            return Err(format!("unexpected seek HTTP status: {}", resp.status()));
        }
        let body = resp.bytes().await.map_err(|e| format!("seek bytes: {e}"))?;
        if body.len() != end - start + 1 || body[..] != payload[start..=end] {
            return Err("seek payload mismatch".to_string());
        }
        seek_win.record_duration(t0.elapsed());
    }

    let metrics = vec![
        first_screen_win.to_report("large_library_first_screen", cfg.budget_first_screen_ms),
        startup_win.to_report("playback_startup", cfg.budget_startup_ms),
        seek_win.to_report("seek_recovery", cfg.budget_seek_ms),
    ];
    let all_budgets_passed = metrics.iter().all(|m| m.passed_budget);

    Ok(TelemetryReport {
        schema_version: 1,
        core_version: env!("CARGO_PKG_VERSION").to_string(),
        recorded_at_ms: now_ms(),
        library_items: cfg.items + 1,
        iterations: cfg.iterations,
        platform_os: std::env::consts::OS.to_string(),
        platform_arch: std::env::consts::ARCH.to_string(),
        metrics,
        all_budgets_passed,
    })
}

#[tokio::main]
async fn main() {
    let cfg = match parse_args() {
        Ok(c) => c,
        Err(err) => {
            eprintln!("error: {err}");
            std::process::exit(2);
        }
    };

    let report = match run_benchmark(&cfg).await {
        Ok(r) => r,
        Err(err) => {
            eprintln!("benchmark failed: {err}");
            std::process::exit(1);
        }
    };

    let md = render_markdown(&report);
    print!("{md}");

    if let Some(json_path) = &cfg.json_out {
        if let Some(parent) = json_path.parent().filter(|p| !p.as_os_str().is_empty()) {
            let _ = fs::create_dir_all(parent);
        }
        match serde_json::to_string_pretty(&report) {
            Ok(json) => {
                if let Err(err) = fs::write(json_path, format!("{json}\n")) {
                    eprintln!("failed to write {}: {err}", json_path.display());
                    std::process::exit(1);
                }
            }
            Err(err) => {
                eprintln!("failed to serialize telemetry JSON: {err}");
                std::process::exit(1);
            }
        }
    }

    if let Some(md_path) = &cfg.markdown_out {
        if let Some(parent) = md_path.parent().filter(|p| !p.as_os_str().is_empty()) {
            let _ = fs::create_dir_all(parent);
        }
        match OpenOptions::new().create(true).append(true).open(md_path) {
            Ok(mut f) => {
                if let Err(err) = f.write_all(md.as_bytes()) {
                    eprintln!("failed to append markdown to {}: {err}", md_path.display());
                    std::process::exit(1);
                }
            }
            Err(err) => {
                eprintln!("failed to open {}: {err}", md_path.display());
                std::process::exit(1);
            }
        }
    }

    if !report.all_budgets_passed {
        eprintln!("P95 telemetry budget check FAILED.");
        std::process::exit(1);
    }
}
