// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Cross-module release gate & P95 latency telemetry integration test suite.
//!
//! Covers the release-gate scenarios required before cutting a release:
//! 1. Dual temporary SQLite DBs: HLC sync pipeline + multi-profile progress isolation.
//! 2. 201-movie pagination sample: full cross-page consistency & filtered/sorted stability.
//! 3. Loopback HTTP media server: HLS header-injected proxy + Range 206 seeking.
//! 4. P95 latency telemetry over a 2,048-item synthetic library, playback startup
//!    (`resolve_playback` + first-byte loopback read), and cross-chunk seek recovery.

#![allow(clippy::expect_used, clippy::unwrap_used)]

use axum::extract::Path as AxumPath;
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::Router;
use fira_core::{
    CreateProfileInput, FiraCore, LibraryFilter, LibraryKindFilter, LibrarySortBy,
    SaveProfileProgressInput,
};
use fira_scanner::filename::ParsedFilename;
use fira_scanner::ScannedVideo;
use fira_types::{
    now_ms, HdrFormat, MediaKind, SourceConfig, SourceKind, VideoProbeInfo, WatchProgress,
};
use fira_vfs::{LocalVfs, Vfs, VfsPath};
use serde::Serialize;
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::net::TcpListener;

const SYNTHETIC_MEDIA_BYTES: usize = 3 * 1024 * 1024; // 3 MiB across chunk boundaries

struct TempDirGuard(PathBuf);

impl TempDirGuard {
    fn create(prefix: &str) -> Self {
        static COUNTER: AtomicUsize = AtomicUsize::new(0);
        let seq = COUNTER.fetch_add(1, Ordering::Relaxed);
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let path =
            std::env::temp_dir().join(format!("{prefix}_{}_{}_{}", std::process::id(), nanos, seq));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Bounded ring-buffer latency tracker computing nearest-rank p50/p95/p99 on read.
#[derive(Debug, Clone)]
struct LatencyWindow {
    capacity: usize,
    samples_ms: Vec<f64>,
    write_idx: usize,
    total_recorded: u64,
}

#[derive(Debug, Clone, Serialize)]
struct P95Summary {
    metric: String,
    count: usize,
    total_recorded: u64,
    min_ms: f64,
    mean_ms: f64,
    p50_ms: f64,
    p95_ms: f64,
    p99_ms: f64,
    max_ms: f64,
}

impl LatencyWindow {
    fn with_capacity(capacity: usize) -> Self {
        let cap = capacity.max(1);
        Self {
            capacity: cap,
            samples_ms: Vec::with_capacity(cap),
            write_idx: 0,
            total_recorded: 0,
        }
    }

    fn record_duration(&mut self, elapsed: Duration) {
        self.record_ms(elapsed.as_secs_f64() * 1000.0);
    }

    fn record_ms(&mut self, value_ms: f64) {
        if !value_ms.is_finite() || value_ms < 0.0 {
            return;
        }
        if self.samples_ms.len() < self.capacity {
            self.samples_ms.push(value_ms);
        } else {
            self.samples_ms[self.write_idx] = value_ms;
            self.write_idx = (self.write_idx + 1) % self.capacity;
        }
        self.total_recorded = self.total_recorded.saturating_add(1);
    }

    fn summary(&self, metric: &str) -> P95Summary {
        if self.samples_ms.is_empty() {
            return P95Summary {
                metric: metric.to_string(),
                count: 0,
                total_recorded: self.total_recorded,
                min_ms: 0.0,
                mean_ms: 0.0,
                p50_ms: 0.0,
                p95_ms: 0.0,
                p99_ms: 0.0,
                max_ms: 0.0,
            };
        }
        let mut sorted = self.samples_ms.clone();
        sorted.sort_by(f64::total_cmp);
        let len = sorted.len();
        let sum: f64 = sorted.iter().sum();
        P95Summary {
            metric: metric.to_string(),
            count: len,
            total_recorded: self.total_recorded,
            min_ms: sorted[0],
            mean_ms: sum / (len as f64),
            p50_ms: nearest_rank(&sorted, 0.50),
            p95_ms: nearest_rank(&sorted, 0.95),
            p99_ms: nearest_rank(&sorted, 0.99),
            max_ms: sorted[len - 1],
        }
    }
}

fn nearest_rank(sorted: &[f64], percentile: f64) -> f64 {
    if sorted.is_empty() {
        return 0.0;
    }
    let idx = ((sorted.len() as f64) * percentile).ceil() as usize;
    let clamped = idx.saturating_sub(1).min(sorted.len() - 1);
    sorted[clamped]
}

fn build_synthetic_movies(count: usize) -> Vec<ScannedVideo> {
    let codecs = ["av1", "hevc", "h264"];
    let base_mtime = now_ms() - (count as i64) * 1000;
    let mut videos = Vec::with_capacity(count);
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
        let title = format!("Release Gate Film {i:04}");
        let rel =
            format!("movies/film_{i:04}/Release.Gate.Film.{i:04}.{year}.{resolution}.{codec}.mkv");
        let parsed = ParsedFilename {
            title,
            kind: MediaKind::Movie,
            year: Some(year),
            resolution: Some(resolution.to_string()),
            hdr,
            video_codec: Some(codec.to_string()),
            ..ParsedFilename::default()
        };
        let probe = VideoProbeInfo {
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
        };
        videos.push(ScannedVideo {
            path: VfsPath::parse(&rel).expect("valid synthetic vfs path"),
            size: 4_000_000_000 + (i as u64) * 4096,
            mtime_ms: base_mtime + (i as i64) * 1000,
            parsed,
            nfo: None,
            series_nfo: None,
            season_nfo: None,
            probe: Some(probe),
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
            sidecar_episode_thumb: None,
        });
    }
    videos
}

fn synthetic_payload(len: usize) -> Vec<u8> {
    (0..len)
        .map(|i| ((i.wrapping_mul(37).wrapping_add(13)) % 251) as u8)
        .collect()
}

fn parse_single_byte_range(raw: &str, total: usize) -> Option<(usize, usize)> {
    let spec = raw.strip_prefix("bytes=")?;
    let (start_s, end_s) = spec.split_once('-')?;
    let start: usize = start_s.parse().ok()?;
    if start >= total {
        return None;
    }
    let end = if end_s.is_empty() {
        total - 1
    } else {
        end_s.parse::<usize>().ok()?.min(total - 1)
    };
    if end < start {
        return None;
    }
    Some((start, end))
}

#[test]
fn latency_window_computes_exact_nearest_rank_percentiles_and_ring_eviction() {
    let mut win = LatencyWindow::with_capacity(20);
    for v in 1..=20 {
        win.record_ms(v as f64);
    }
    let s = win.summary("unit_test");
    assert_eq!(s.count, 20);
    assert_eq!(s.total_recorded, 20);
    assert_eq!(s.min_ms, 1.0);
    assert_eq!(s.p50_ms, 10.0);
    assert_eq!(s.p95_ms, 19.0);
    assert_eq!(s.p99_ms, 20.0);
    assert_eq!(s.max_ms, 20.0);

    // Overflow ring buffer with 20 higher values and confirm bounded capacity + eviction.
    for v in 101..=120 {
        win.record_ms(v as f64);
    }
    let after = win.summary("unit_test");
    assert_eq!(after.count, 20);
    assert_eq!(after.total_recorded, 40);
    assert_eq!(after.min_ms, 101.0);
    assert_eq!(after.p95_ms, 119.0);
}

#[tokio::test]
async fn release_gate_dual_db_sync_and_profile_isolation() {
    let dir_a = TempDirGuard::create("fira_gate_db_a");
    let dir_b = TempDirGuard::create("fira_gate_db_b");
    let core_a = FiraCore::open(dir_a.path(), None)
        .await
        .expect("open core A");
    let core_b = FiraCore::open(dir_b.path(), None)
        .await
        .expect("open core B");

    let src_cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "Dual-DB Gate Source".to_string(),
        addresses: vec!["/virtual/movies".to_string()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    let src_a = core_a.add_source(src_cfg.clone()).await.expect("add src A");
    let src_b = core_b.add_source(src_cfg).await.expect("add src B");

    let sample_videos = build_synthetic_movies(3);
    core_a
        .library()
        .ingest_scanned_videos(src_a, sample_videos.clone())
        .await
        .expect("ingest A");
    core_b
        .library()
        .ingest_scanned_videos(src_b, sample_videos)
        .await
        .expect("ingest B");

    let items_a = core_a
        .library()
        .list_media(None, 10, 0)
        .await
        .expect("list A");
    assert_eq!(items_a.len(), 3);
    let target = &items_a[0];

    // 1. Multi-profile watch progress isolation on DB A.
    let profiles = core_a
        .library()
        .list_profiles()
        .await
        .expect("list profiles");
    let owner_id = profiles[0].id;
    let guest = core_a
        .library()
        .create_profile(CreateProfileInput {
            name: "LivingRoomGuest".to_string(),
            avatar_color: Some("#2A9D8F".to_string()),
            is_kids: false,
            max_rating: None,
            pin: None,
        })
        .await
        .expect("create second profile");

    core_a
        .library()
        .save_profile_progress(
            owner_id,
            SaveProfileProgressInput {
                media_uid: target.uid.0.clone(),
                position_ms: 1_200_000,
                duration_ms: 5_400_000,
                is_watched: Some(false),
                last_played_at: None,
            },
        )
        .await
        .expect("save owner profile progress");

    core_a
        .library()
        .save_profile_progress(
            guest.id,
            SaveProfileProgressInput {
                media_uid: target.uid.0.clone(),
                position_ms: 3_600_000,
                duration_ms: 5_400_000,
                is_watched: Some(false),
                last_played_at: None,
            },
        )
        .await
        .expect("save guest profile progress");

    let owner_prog = core_a
        .library()
        .get_profile_progress(owner_id, target.uid.0.clone())
        .await
        .expect("get owner prog")
        .expect("owner prog exists");
    let guest_prog = core_a
        .library()
        .get_profile_progress(guest.id, target.uid.0.clone())
        .await
        .expect("get guest prog")
        .expect("guest prog exists");
    assert_eq!(owner_prog.position_ms, 1_200_000);
    assert_eq!(guest_prog.position_ms, 3_600_000);

    // 2. Dual-DB HLC sync (watch progress + favorite + collection creation & membership).
    core_a
        .library()
        .save_watch_progress(WatchProgress {
            item_uid: target.uid.0.clone(),
            position_ms: 1_850_000,
            duration_ms: 5_400_000,
            is_watched: false,
            play_count: 1,
            last_played_at: now_ms(),
            selected_audio_lang: Some("ja".to_string()),
            selected_sub_lang: Some("zh".to_string()),
            sub_offset_ms: 0,
            audio_offset_ms: 0,
        })
        .await
        .expect("save watch progress A");
    core_a
        .library()
        .set_favorite(target.id, true)
        .await
        .expect("set favorite A");
    let col_id = core_a
        .library()
        .create_collection(
            "Sci-Fi Release Gate".to_string(),
            "Dual-DB synced collection".to_string(),
            false,
            None,
        )
        .await
        .expect("create collection A");
    core_a
        .library()
        .add_to_collection(col_id, target.id)
        .await
        .expect("add to collection A");

    let ops = core_a
        .library()
        .list_pending_sync_ops(200)
        .await
        .expect("list outbox ops");
    assert!(!ops.is_empty(), "expected pending HLC sync ops from DB A");

    let summary = core_b
        .library()
        .apply_remote_sync_ops("release-gate-channel".to_string(), ops.clone())
        .await
        .expect("apply sync ops to DB B");
    assert!(summary.applied > 0, "expected remote ops applied on DB B");

    let hlcs: Vec<String> = ops.iter().map(|op| op.hlc.to_string()).collect();
    core_a
        .library()
        .ack_pending_sync_ops(hlcs)
        .await
        .expect("ack outbox ops");
    assert!(
        core_a
            .library()
            .list_pending_sync_ops(50)
            .await
            .expect("recheck outbox")
            .is_empty(),
        "acked outbox should be empty"
    );

    let synced_prog = core_b
        .library()
        .watch_progress(target.uid.0.clone())
        .await
        .expect("read synced progress B")
        .expect("synced progress should exist on B");
    assert_eq!(synced_prog.position_ms, 1_850_000);

    let items_b = core_b
        .library()
        .list_media(None, 10, 0)
        .await
        .expect("list B");
    let synced_item = items_b
        .iter()
        .find(|m| m.uid == target.uid)
        .expect("synced item in B");
    assert!(synced_item.is_favorite, "favorite should sync to DB B");

    let cols_b = core_b
        .library()
        .list_collections()
        .await
        .expect("list collections B");
    let synced_col = cols_b
        .iter()
        .find(|c| c.name == "Sci-Fi Release Gate")
        .expect("collection should sync to DB B");
    let col_items_b = core_b
        .library()
        .list_collection_items(synced_col.id)
        .await
        .expect("list synced collection items B");
    assert_eq!(col_items_b.len(), 1);
    assert_eq!(col_items_b[0].uid, target.uid);
}

#[tokio::test]
async fn release_gate_201_movie_pagination_and_filter_consistency() {
    let dir = TempDirGuard::create("fira_gate_201_movies");
    let core = FiraCore::open(dir.path(), None).await.expect("open core");
    let src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "201 Movie Fixture".to_string(),
            addresses: vec!["/virtual/201".to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add source");

    let movies = build_synthetic_movies(201);
    let stats = core
        .library()
        .ingest_scanned_videos(src_id, movies)
        .await
        .expect("ingest 201 movies");
    assert_eq!(stats.added, 201);

    // Walk all 201 movies in pages of 50 across multiple sort orders and ensure zero duplicates/gaps.
    for sort_by in [
        LibrarySortBy::AddedDesc,
        LibrarySortBy::TitleAsc,
        LibrarySortBy::YearDesc,
    ] {
        let mut seen = HashSet::new();
        let mut offset = 0u32;
        loop {
            let page = core
                .library()
                .list_items_filtered(LibraryFilter {
                    kind: LibraryKindFilter::Movie,
                    sort_by,
                    limit: 50,
                    offset,
                    ..LibraryFilter::default()
                })
                .await
                .expect("paginated query");
            let count = page.len();
            for item in page {
                assert!(
                    seen.insert(item.id.0),
                    "duplicate movie id {} across pagination (sort={sort_by:?}, offset={offset})",
                    item.id.0
                );
            }
            if count < 50 {
                break;
            }
            offset += 50;
        }
        assert_eq!(
            seen.len(),
            201,
            "expected all 201 unique movies across paginated walk (sort={sort_by:?})"
        );
    }

    // Filtered cross-page check: HDR-only movies (i % 4 == 0 => 51 out of 201).
    let mut hdr_seen = HashSet::new();
    let mut offset = 0u32;
    loop {
        let page = core
            .library()
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Movie,
                hdr_only: true,
                sort_by: LibrarySortBy::TitleAsc,
                limit: 20,
                offset,
                ..LibraryFilter::default()
            })
            .await
            .expect("hdr filtered pagination");
        let count = page.len();
        for item in page {
            assert!(item.hdr_badge.is_some(), "expected HDR badge on HDR filter");
            assert!(
                hdr_seen.insert(item.id.0),
                "duplicate HDR item across pages"
            );
        }
        if count < 20 {
            break;
        }
        offset += 20;
    }
    assert_eq!(hdr_seen.len(), 51, "expected 51 HDR movies out of 201");
}

#[tokio::test]
async fn release_gate_loopback_media_server_hls_and_range_proxy() {
    let dir = TempDirGuard::create("fira_gate_loopback_media");
    let core = FiraCore::open(dir.path(), None).await.expect("open core");

    let expected_token = "gate-secret-token-42";
    let ts_seg0 = Arc::new(vec![0x47u8, 0x40, 0x11, 0x10, 0xAA, 0xBB, 0xCC, 0xDD]);
    let ts_seg1 = Arc::new(vec![0x47u8, 0x00, 0x11, 0x11, 0x11, 0x22, 0x33, 0x44]);
    let mp4_blob = Arc::new(synthetic_payload(SYNTHETIC_MEDIA_BYTES));

    let seg0_c = ts_seg0.clone();
    let seg1_c = ts_seg1.clone();
    let mp4_c = mp4_blob.clone();

    let app = Router::new()
        .route(
            "/hls/master.m3u8",
            get(move |headers: HeaderMap| async move {
                let auth = headers
                    .get("x-emby-token")
                    .and_then(|v| v.to_str().ok())
                    .unwrap_or_default();
                if auth != expected_token {
                    return StatusCode::UNAUTHORIZED.into_response();
                }
                let body = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1280x720\nvariant_720p.m3u8\n";
                (
                    [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/hls/variant_720p.m3u8",
            get(move |headers: HeaderMap| async move {
                let auth = headers
                    .get("x-emby-token")
                    .and_then(|v| v.to_str().ok())
                    .unwrap_or_default();
                if auth != expected_token {
                    return StatusCode::UNAUTHORIZED.into_response();
                }
                let body = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:6.0,\nseg0.ts\n#EXTINF:6.0,\nseg1.ts\n#EXT-X-ENDLIST\n";
                (
                    [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/hls/{seg}",
            get(move |AxumPath(seg): AxumPath<String>, headers: HeaderMap| {
                let s0 = seg0_c.clone();
                let s1 = seg1_c.clone();
                async move {
                    let auth = headers
                        .get("x-emby-token")
                        .and_then(|v| v.to_str().ok())
                        .unwrap_or_default();
                    if auth != expected_token {
                        return StatusCode::UNAUTHORIZED.into_response();
                    }
                    match seg.as_str() {
                        "seg0.ts" => ([(header::CONTENT_TYPE, "video/mp2t")], (*s0).clone())
                            .into_response(),
                        "seg1.ts" => ([(header::CONTENT_TYPE, "video/mp2t")], (*s1).clone())
                            .into_response(),
                        _ => StatusCode::NOT_FOUND.into_response(),
                    }
                }
            }),
        )
        .route(
            "/direct/movie.mp4",
            get(move |headers: HeaderMap| {
                let data = mp4_c.clone();
                async move {
                    let auth = headers
                        .get("x-emby-token")
                        .and_then(|v| v.to_str().ok())
                        .unwrap_or_default();
                    if auth != expected_token {
                        return StatusCode::UNAUTHORIZED.into_response();
                    }
                    let total = data.len();
                    if let Some(range_hdr) = headers.get(header::RANGE).and_then(|v| v.to_str().ok())
                    {
                        if let Some((start, end)) = parse_single_byte_range(range_hdr, total) {
                            let slice = data[start..=end].to_vec();
                            return Response::builder()
                                .status(StatusCode::PARTIAL_CONTENT)
                                .header(header::CONTENT_TYPE, "video/mp4")
                                .header(header::ACCEPT_RANGES, "bytes")
                                .header(
                                    header::CONTENT_RANGE,
                                    format!("bytes {start}-{end}/{total}"),
                                )
                                .header(header::CONTENT_LENGTH, slice.len())
                                .body(axum::body::Body::from(slice))
                                .expect("build 206 response");
                        }
                        return StatusCode::RANGE_NOT_SATISFIABLE.into_response();
                    }
                    Response::builder()
                        .status(StatusCode::OK)
                        .header(header::CONTENT_TYPE, "video/mp4")
                        .header(header::ACCEPT_RANGES, "bytes")
                        .header(header::CONTENT_LENGTH, total)
                        .body(axum::body::Body::from((*data).clone()))
                        .expect("build 200 response")
                }
            }),
        );

    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind loopback media server");
    let addr = listener.local_addr().expect("media server addr");
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let client = reqwest::Client::builder()
        .no_proxy()
        .build()
        .expect("reqwest client");

    // 1. HLS proxy test: master -> rewritten variant -> rewritten TS segment (token never in URL).
    let hls_proxy_url = core
        .proxy()
        .register_remote_http_stream(
            format!("http://127.0.0.1:{}/hls/master.m3u8", addr.port()),
            vec![("X-Emby-Token".to_string(), expected_token.to_string())],
        )
        .await
        .expect("register HLS stream");
    assert!(
        !hls_proxy_url.contains(expected_token),
        "auth token must never appear in loopback proxy URL"
    );

    let master_body = client
        .get(&hls_proxy_url)
        .send()
        .await
        .expect("GET master.m3u8")
        .text()
        .await
        .expect("read master.m3u8");
    let proxy_base = format!("http://{}", core.proxy().local_addr());
    let variant_line = master_body
        .lines()
        .find(|l| l.starts_with("/hls/") || l.starts_with("http://127.0.0.1:"))
        .expect("rewritten variant playlist URL");
    let variant_url = if variant_line.starts_with("http://") {
        variant_line.to_string()
    } else {
        format!("{proxy_base}{variant_line}")
    };

    let variant_body = client
        .get(&variant_url)
        .send()
        .await
        .expect("GET variant.m3u8")
        .text()
        .await
        .expect("read variant.m3u8");
    let seg_urls: Vec<String> = variant_body
        .lines()
        .filter(|l| l.starts_with("/hls/") || l.starts_with("http://127.0.0.1:"))
        .map(|l| {
            if l.starts_with("http://") {
                l.to_string()
            } else {
                format!("{proxy_base}{l}")
            }
        })
        .collect();
    assert_eq!(seg_urls.len(), 2, "expected 2 rewritten TS segment URLs");

    let seg0_bytes = client
        .get(&seg_urls[0])
        .send()
        .await
        .expect("GET seg0.ts")
        .bytes()
        .await
        .expect("read seg0.ts");
    assert_eq!(&seg0_bytes[..], &ts_seg0[..]);

    // 2. Direct upstream HTTP Range seek test.
    let direct_proxy_url = core
        .proxy()
        .register_upstream_video(
            format!("http://127.0.0.1:{}/direct/movie.mp4", addr.port()),
            vec![("X-Emby-Token".to_string(), expected_token.to_string())],
            Some(SYNTHETIC_MEDIA_BYTES as u64),
            Some("movie.mp4".to_string()),
        )
        .await
        .expect("register direct upstream video");

    let seek_start = 1_500_000usize;
    let seek_end = 1_565_535usize;
    let resp = client
        .get(&direct_proxy_url)
        .header(header::RANGE, format!("bytes={seek_start}-{seek_end}"))
        .send()
        .await
        .expect("GET range seek");
    assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
    let bytes = resp.bytes().await.expect("read range bytes");
    assert_eq!(bytes.len(), seek_end - seek_start + 1);
    assert_eq!(&bytes[..], &mp4_blob[seek_start..=seek_end]);

    server.abort();
}

#[tokio::test]
async fn p95_telemetry_large_library_startup_and_seek_budgets() {
    let media_dir = TempDirGuard::create("fira_p95_media");
    let data_dir = TempDirGuard::create("fira_p95_data");
    let core = FiraCore::open(data_dir.path(), None)
        .await
        .expect("open core");

    // 1. Seed 2,048 synthetic movies in temporary SQLite + 1 real local video for playback resolve.
    let payload = synthetic_payload(SYNTHETIC_MEDIA_BYTES);
    let real_video_name = "Benchmark.Startup.2025.4K.HEVC.mkv";
    std::fs::write(media_dir.path().join(real_video_name), &payload)
        .expect("write benchmark video");

    let local_src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "P95 Local Media".to_string(),
            addresses: vec![media_dir.path().to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add local source");
    let scan_stats = core
        .scan_source(local_src_id, false)
        .await
        .expect("scan real media");
    assert_eq!(scan_stats.added, 1);
    let real_items = core
        .library()
        .list_media(None, 10, 0)
        .await
        .expect("list real item");
    let real_item_id = real_items[0].id;

    let synth_src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "P95 2048-Item Synthetic Library".to_string(),
            addresses: vec!["/virtual/p95_2048".to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add synthetic source");
    let synthetic = build_synthetic_movies(2048);
    let ingest = core
        .library()
        .ingest_scanned_videos(synth_src_id, synthetic)
        .await
        .expect("ingest 2048 synthetic movies");
    assert_eq!(ingest.added, 2048);

    // Register loopback VFS stream for startup + seek measurements.
    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(media_dir.path()).expect("open LocalVfs"));
    let vpath = VfsPath::parse(real_video_name).expect("parse vpath");
    let proxy_url = core
        .proxy()
        .register_video(
            vfs.clone(),
            vpath.clone(),
            Some(SYNTHETIC_MEDIA_BYTES as u64),
        )
        .await
        .expect("register loopback proxy video");
    let client = reqwest::Client::builder()
        .no_proxy()
        .build()
        .expect("reqwest client");

    // Warm-up 1 iteration of each path before measuring.
    let _ = core
        .library()
        .list_items_filtered(LibraryFilter {
            kind: LibraryKindFilter::Movie,
            limit: 60,
            offset: 0,
            ..LibraryFilter::default()
        })
        .await
        .expect("warmup first screen");
    let _ = core
        .resolve_playback(real_item_id)
        .await
        .expect("warmup resolve");

    let mut first_screen_win = LatencyWindow::with_capacity(64);
    let mut startup_win = LatencyWindow::with_capacity(64);
    let mut seek_win = LatencyWindow::with_capacity(64);

    // Metric 1: Large-library (2,049 items) first-screen query (page 1 + continue watching + genres).
    for _ in 0..20 {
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
            .expect("first screen page");
        let _cw = core
            .library()
            .list_continue_watching(20)
            .await
            .expect("continue watching");
        let _genres = core.library().list_genres().await.expect("genres");
        assert_eq!(page.len(), 60);
        first_screen_win.record_duration(t0.elapsed());
    }

    // Metric 2: Playback startup (`resolve_playback` + proxy register + first 4 KiB byte delivery).
    for _ in 0..20 {
        let t0 = Instant::now();
        let resolved = core
            .resolve_playback(real_item_id)
            .await
            .expect("resolve playback");
        assert_eq!(resolved.size_bytes, SYNTHETIC_MEDIA_BYTES as u64);
        let url = core
            .proxy()
            .register_video(
                vfs.clone(),
                vpath.clone(),
                Some(SYNTHETIC_MEDIA_BYTES as u64),
            )
            .await
            .expect("register stream");
        let resp = client
            .get(&url)
            .header(header::RANGE, "bytes=0-4095")
            .send()
            .await
            .expect("startup first-byte GET");
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        let first_chunk = resp.bytes().await.expect("startup bytes");
        assert_eq!(first_chunk.len(), 4096);
        assert_eq!(&first_chunk[..], &payload[0..4096]);
        startup_win.record_duration(t0.elapsed());
    }

    // Metric 3: Seek recovery (varied mid-stream & tail 64 KiB Range reads over loopback proxy).
    let seek_offsets = [
        262_144usize,
        600_000,
        1_048_576,
        1_750_000,
        2_200_000,
        SYNTHETIC_MEDIA_BYTES - 65_536,
    ];
    for i in 0..24 {
        let start = seek_offsets[i % seek_offsets.len()];
        let end = (start + 65_535).min(SYNTHETIC_MEDIA_BYTES - 1);
        let t0 = Instant::now();
        let resp = client
            .get(&proxy_url)
            .header(header::RANGE, format!("bytes={start}-{end}"))
            .send()
            .await
            .expect("seek GET");
        assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
        let body = resp.bytes().await.expect("seek bytes");
        assert_eq!(body.len(), end - start + 1);
        assert_eq!(&body[..], &payload[start..=end]);
        seek_win.record_duration(t0.elapsed());
    }

    let first_screen = first_screen_win.summary("large_library_first_screen_2049_items");
    let startup = startup_win.summary("playback_startup_resolve_and_first_byte");
    let seek = seek_win.summary("seek_recovery_loopback_range_64k");

    let json_report = serde_json::to_string(&vec![&first_screen, &startup, &seek])
        .expect("serialize p95 telemetry summary");
    eprintln!("[fira-p95-telemetry] {json_report}");

    // Generous CI-safe regression ceilings (strict release targets are checked by `tools/bench-p95`).
    assert!(
        first_screen.p95_ms < 1500.0,
        "large-library first-screen p95 regressed: {:.2} ms",
        first_screen.p95_ms
    );
    assert!(
        startup.p95_ms < 1000.0,
        "playback startup p95 regressed: {:.2} ms",
        startup.p95_ms
    );
    assert!(
        seek.p95_ms < 1000.0,
        "seek recovery p95 regressed: {:.2} ms",
        seek.p95_ms
    );
}
