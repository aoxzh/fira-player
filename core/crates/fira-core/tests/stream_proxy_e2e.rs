// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! End-to-end integration tests for local scan, playback resolution,
//! loopback HTTP Range streaming proxy, and sidecar subtitle serving.

#![allow(clippy::expect_used, clippy::unwrap_used)]

use axum::http::{header, StatusCode};
use fira_core::FiraCore;
use fira_types::{SourceConfig, SourceKind};
use fira_vfs::{LocalVfs, Vfs, VfsPath};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

/// 2.5 MiB deterministic payload so Range requests cross multiple 512 KiB chunks.
const VIDEO_LEN: usize = 2_621_440;

const VIDEO_NAME: &str = "Solar.Odyssey.2025.mkv";
const SUBTITLE_NAME: &str = "Solar.Odyssey.2025.zh.srt";
const SUBTITLE_BODY: &str = "\
1
00:00:01,000 --> 00:00:04,500
欢迎来到焰狮影院。

2
00:00:05,000 --> 00:00:09,000
本地回环 Range 代理与外挂字幕端到端校验。
";

struct TempDirGuard(PathBuf);

impl TempDirGuard {
    fn create(prefix: &str) -> Self {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let path = std::env::temp_dir().join(format!("{prefix}_{}_{}", std::process::id(), nanos));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("create temp test dir");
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

fn synthetic_video_bytes() -> Vec<u8> {
    (0..VIDEO_LEN)
        .map(|i| ((i.wrapping_mul(31).wrapping_add(17)) % 251) as u8)
        .collect()
}

#[tokio::test]
async fn e2e_local_scan_resolve_and_loopback_range_proxy_with_subtitle() {
    let media_dir = TempDirGuard::create("fira_e2e_media");
    let data_dir = TempDirGuard::create("fira_e2e_data");

    let payload = synthetic_video_bytes();
    let video_path = media_dir.path().join(VIDEO_NAME);
    let subtitle_path = media_dir.path().join(SUBTITLE_NAME);
    std::fs::write(&video_path, &payload).expect("write synthetic video");
    std::fs::write(&subtitle_path, SUBTITLE_BODY).expect("write sidecar subtitle");

    // 1. Open FiraCore, add a local source, scan, and verify direct local playback + Chinese subtitle.
    let core = FiraCore::open(data_dir.path(), None)
        .await
        .expect("open FiraCore");

    let source_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local E2E Test".to_string(),
            addresses: vec![media_dir.path().to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add local source");

    let stats = core
        .scan_source(source_id, false)
        .await
        .expect("scan local source");
    assert_eq!(stats.added, 1, "expected 1 video ingested");

    let items = core
        .library()
        .list_media(None, 20, 0)
        .await
        .expect("list media");
    assert_eq!(items.len(), 1);

    let playback = core
        .resolve_playback(items[0].id)
        .await
        .expect("resolve playback");
    assert!(!playback.via_proxy, "local source should resolve directly");
    assert_eq!(PathBuf::from(&playback.uri), video_path);
    assert_eq!(playback.size_bytes, VIDEO_LEN as u64);

    let zh_sub = playback
        .external_subtitles
        .iter()
        .find(|s| s.language.as_deref() == Some("zh"))
        .expect("expected detected Chinese external subtitle");
    assert_eq!(zh_sub.format, "srt");
    assert_eq!(PathBuf::from(&zh_sub.uri), subtitle_path);

    // 2. Register the video & subtitle via LocalVfs on the core's loopback proxy.
    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(media_dir.path()).expect("open LocalVfs"));
    let video_vpath = VfsPath::parse(VIDEO_NAME).expect("parse video vpath");
    let sub_vpath = VfsPath::parse(SUBTITLE_NAME).expect("parse subtitle vpath");

    let video_url = core
        .proxy()
        .register_video(vfs.clone(), video_vpath, None)
        .await
        .expect("register video on loopback proxy");
    let sub_url = core
        .proxy()
        .register_subtitle(vfs, sub_vpath)
        .await
        .expect("register subtitle on loopback proxy");

    let port = core.proxy().local_addr().port();
    assert!(
        video_url.starts_with(&format!("http://127.0.0.1:{port}/stream/")),
        "unexpected video proxy URL: {video_url}"
    );
    assert!(
        sub_url.starts_with(&format!("http://127.0.0.1:{port}/sub/")),
        "unexpected subtitle proxy URL: {sub_url}"
    );

    let client = reqwest::Client::builder()
        .no_proxy()
        .build()
        .expect("build reqwest client");

    // 2.1 HEAD -> 200 OK, Accept-Ranges: bytes, exact Content-Length.
    let head = client.head(&video_url).send().await.expect("HEAD video");
    assert_eq!(head.status(), StatusCode::OK);
    assert_eq!(
        head.headers()
            .get(header::ACCEPT_RANGES)
            .and_then(|v| v.to_str().ok()),
        Some("bytes")
    );
    assert_eq!(
        head.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some(VIDEO_LEN.to_string().as_str())
    );
    assert_eq!(
        head.headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("video/x-matroska")
    );

    // 2.2 GET Range: bytes=0-1023 -> 206 Partial Content, Content-Range, exact first 1024 bytes.
    let first = client
        .get(&video_url)
        .header(header::RANGE, "bytes=0-1023")
        .send()
        .await
        .expect("GET head range");
    assert_eq!(first.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        first
            .headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some(format!("bytes 0-1023/{VIDEO_LEN}").as_str())
    );
    let first_bytes = first.bytes().await.expect("read head range bytes");
    assert_eq!(first_bytes.len(), 1024);
    assert_eq!(&first_bytes[..], &payload[0..1024]);

    // 2.3 GET mid-stream across 512 KiB chunk boundaries -> 206 and exact byte pattern.
    let mid = client
        .get(&video_url)
        .header(header::RANGE, "bytes=600000-1200000")
        .send()
        .await
        .expect("GET mid range");
    assert_eq!(mid.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        mid.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some(format!("bytes 600000-1200000/{VIDEO_LEN}").as_str())
    );
    let mid_bytes = mid.bytes().await.expect("read mid range bytes");
    assert_eq!(mid_bytes.len(), 600_001);
    assert_eq!(&mid_bytes[..], &payload[600_000..=1_200_000]);

    // 2.4 GET suffix/tail range to EOF -> 206 and exact trailing bytes.
    let tail = client
        .get(&video_url)
        .header(header::RANGE, "bytes=2620000-")
        .send()
        .await
        .expect("GET tail range");
    assert_eq!(tail.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        tail.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some(format!("bytes 2620000-{}/{VIDEO_LEN}", VIDEO_LEN - 1).as_str())
    );
    let tail_bytes = tail.bytes().await.expect("read tail range bytes");
    assert_eq!(tail_bytes.len(), VIDEO_LEN - 2_620_000);
    assert_eq!(&tail_bytes[..], &payload[2_620_000..]);

    // 2.5 Out-of-bounds range -> 416 Range Not Satisfiable.
    let oob = client
        .get(&video_url)
        .header(header::RANGE, "bytes=99999999-")
        .send()
        .await
        .expect("GET out-of-bounds range");
    assert_eq!(oob.status(), StatusCode::RANGE_NOT_SATISFIABLE);
    assert_eq!(
        oob.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some(format!("bytes */{VIDEO_LEN}").as_str())
    );

    // 2.6 Unknown/invalid token -> 404 Not Found.
    let bad_token_url =
        format!("http://127.0.0.1:{port}/stream/00000000000000000000000000000000/{VIDEO_NAME}");
    let missing = client
        .get(&bad_token_url)
        .send()
        .await
        .expect("GET invalid token");
    assert_eq!(missing.status(), StatusCode::NOT_FOUND);

    // 2.7 Registered subtitle URL -> 200 OK with exact SRT contents.
    let sub_resp = client.get(&sub_url).send().await.expect("GET subtitle");
    assert_eq!(sub_resp.status(), StatusCode::OK);
    let sub_text = sub_resp.text().await.expect("read subtitle text");
    assert_eq!(sub_text, SUBTITLE_BODY);
}
