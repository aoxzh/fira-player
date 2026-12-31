// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used)]

use super::cache::*;
use super::hls::*;
use super::range::*;
use super::registry::*;
use super::vfs_body::*;
use super::*;
use axum::http::HeaderValue;
use bytes::Bytes;
use fira_types::FiraError;
use fira_vfs::{LocalVfs, Vfs, VfsPath};
use futures_util::StreamExt;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::time::Duration;

#[tokio::test]
async fn serves_full_and_partial_ranges_over_loopback() {
    let dir = std::env::temp_dir().join(format!("fira_proxy_test_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("mkdir");
    let payload: Vec<u8> = (0..1_200_000u32).map(|i| (i % 251) as u8).collect();
    std::fs::write(dir.join("sample.mkv"), &payload).expect("write");

    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
    let proxy = LoopbackStreamProxy::start().await.expect("start proxy");
    let url = proxy
        .register_video(vfs, VfsPath::parse("sample.mkv").expect("path"), None)
        .await
        .expect("register");

    let client = reqwest::Client::new();
    // 1. HEAD
    let head = client.head(&url).send().await.expect("head");
    assert_eq!(head.status(), StatusCode::OK);
    assert_eq!(
        head.headers()
            .get(header::ACCEPT_RANGES)
            .and_then(|v| v.to_str().ok()),
        Some("bytes")
    );

    // 2. Partial Range (206)
    let part = client
        .get(&url)
        .header(header::RANGE, "bytes=1000-600999")
        .send()
        .await
        .expect("range get");
    assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
    let body = part.bytes().await.expect("bytes");
    assert_eq!(body.len(), 600_000);
    assert_eq!(&body[..], &payload[1000..601000]);

    // 3. Invalid Range (416)
    let bad = client
        .get(&url)
        .header(header::RANGE, "bytes=99999999-100000000")
        .send()
        .await
        .expect("bad range");
    assert_eq!(bad.status(), StatusCode::RANGE_NOT_SATISFIABLE);

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn upstream_stream_injects_auth_header_and_forwards_ranges() {
    let payload: Arc<Vec<u8>> = Arc::new((0..300_000u32).map(|i| (i % 241) as u8).collect());
    let upstream_payload = payload.clone();
    let app = Router::new()
        .route(
            "/media.mkv",
            get({
                let payload = upstream_payload.clone();
                move |headers: HeaderMap| {
                    let payload = payload.clone();
                    async move {
                        if headers.get("x-test-token").and_then(|v| v.to_str().ok())
                            != Some("secret-token")
                        {
                            return (StatusCode::UNAUTHORIZED, Body::empty()).into_response();
                        }
                        let total = payload.len() as u64;
                        let range = headers
                            .get(header::RANGE)
                            .and_then(|v| v.to_str().ok())
                            .and_then(|h| parse_byte_range(h, total));
                        if let Some((start, end)) = range {
                            let body = payload[start as usize..=end as usize].to_vec();
                            let len = body.len();
                            let mut resp =
                                (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                            resp.headers_mut().insert(
                                header::CONTENT_RANGE,
                                HeaderValue::from_str(&format!("bytes {start}-{end}/{total}"))
                                    .unwrap(),
                            );
                            resp.headers_mut()
                                .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                            return resp;
                        }
                        (StatusCode::OK, Body::from(payload.to_vec())).into_response()
                    }
                }
            })
            .head({
                let payload = payload.clone();
                move |headers: HeaderMap| {
                    let payload = payload.clone();
                    async move {
                        if headers.get("x-test-token").and_then(|v| v.to_str().ok())
                            != Some("secret-token")
                        {
                            return StatusCode::UNAUTHORIZED.into_response();
                        }
                        let mut resp = StatusCode::OK.into_response();
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(payload.len()));
                        resp
                    }
                }
            }),
        )
        .with_state(());

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_upstream_video(
            format!("http://{addr}/media.mkv"),
            vec![("X-Test-Token".to_string(), "secret-token".to_string())],
            None,
            Some("media.mkv".to_string()),
        )
        .await
        .expect("register upstream");
    assert!(!url.contains("secret-token"));

    let client = reqwest::Client::new();
    let head = client.head(&url).send().await.expect("head");
    assert_eq!(head.status(), StatusCode::OK);
    assert_eq!(
        head.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("300000")
    );

    let part = client
        .get(&url)
        .header(header::RANGE, "bytes=100-599")
        .send()
        .await
        .expect("range");
    assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        part.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some("bytes 100-599/300000")
    );
    let body = part.bytes().await.expect("bytes");
    assert_eq!(&body[..], &payload[100..600]);
}

#[tokio::test]
async fn remote_http_stream_forwards_referer_and_user_agent_for_mp4_and_hls() {
    let mp4_bytes: Arc<Vec<u8>> = Arc::new((0..65_536u32).map(|i| (i % 199) as u8).collect());
    let mp4_for_get = mp4_bytes.clone();
    let mp4_for_head = mp4_bytes.clone();

    let check_headers = |headers: &HeaderMap| -> bool {
        headers.get(header::REFERER).and_then(|v| v.to_str().ok())
            == Some("https://cdn.example.invalid/watch/1")
            && headers
                .get(header::USER_AGENT)
                .and_then(|v| v.to_str().ok())
                == Some("FiraCustomUA/2.0")
    };

    let app = Router::new()
        .route(
            "/video/ep1.mp4",
            get(move |headers: HeaderMap| {
                let payload = mp4_for_get.clone();
                async move {
                    if !check_headers(&headers) {
                        return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                    }
                    let total = payload.len() as u64;
                    if let Some((start, end)) = headers
                        .get(header::RANGE)
                        .and_then(|v| v.to_str().ok())
                        .and_then(|h| parse_byte_range(h, total))
                    {
                        let slice = payload[start as usize..=end as usize].to_vec();
                        let len = slice.len();
                        let mut resp =
                            (StatusCode::PARTIAL_CONTENT, Body::from(slice)).into_response();
                        resp.headers_mut().insert(
                            header::CONTENT_RANGE,
                            HeaderValue::from_str(&format!("bytes {start}-{end}/{total}"))
                                .unwrap(),
                        );
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                        return resp;
                    }
                    (StatusCode::OK, Body::from(payload.to_vec())).into_response()
                }
            })
            .head(move |headers: HeaderMap| {
                let len = mp4_for_head.len();
                async move {
                    if !check_headers(&headers) {
                        return StatusCode::FORBIDDEN.into_response();
                    }
                    let mut resp = StatusCode::OK.into_response();
                    resp.headers_mut()
                        .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                    resp
                }
            }),
        )
        .route(
            "/hls/master.m3u8",
            get(move |headers: HeaderMap| async move {
                if !check_headers(&headers) {
                    return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                }
                let playlist = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-KEY:METHOD=AES-128,URI=\"enc.key\"\n#EXTINF:6.0,\nseg0.ts\n#EXT-X-ENDLIST\n";
                (StatusCode::OK, playlist).into_response()
            }),
        )
        .route(
            "/hls/enc.key",
            get(move |headers: HeaderMap| async move {
                if !check_headers(&headers) {
                    return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                }
                (StatusCode::OK, vec![0xAAu8; 16]).into_response()
            }),
        )
        .route(
            "/hls/seg0.ts",
            get(move |headers: HeaderMap| async move {
                if !check_headers(&headers) {
                    return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                }
                (StatusCode::OK, b"TS-SEGMENT-PAYLOAD".to_vec()).into_response()
            }),
        );

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let custom_headers = vec![
        (
            "Referer".to_string(),
            "https://cdn.example.invalid/watch/1".to_string(),
        ),
        ("User-Agent".to_string(), "FiraCustomUA/2.0".to_string()),
    ];

    // 1. Direct MP4 with Range + custom Referer/UA
    let mp4_proxy_url = proxy
        .register_remote_http_stream(
            format!("http://{addr}/video/ep1.mp4"),
            custom_headers.clone(),
        )
        .await
        .expect("register mp4");
    assert!(!mp4_proxy_url.contains("FiraCustomUA"));

    let client = reqwest::Client::new();
    let part = client
        .get(&mp4_proxy_url)
        .header(header::RANGE, "bytes=128-511")
        .send()
        .await
        .expect("mp4 range");
    assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
    let bytes = part.bytes().await.expect("bytes");
    assert_eq!(&bytes[..], &mp4_bytes[128..512]);

    // 2. HLS .m3u8 manifest rewrite + segment & key header forwarding
    let hls_proxy_url = proxy
        .register_remote_http_stream(format!("http://{addr}/hls/master.m3u8"), custom_headers)
        .await
        .expect("register hls");
    let playlist_resp = client.get(&hls_proxy_url).send().await.expect("get m3u8");
    assert_eq!(playlist_resp.status(), StatusCode::OK);
    let playlist_text = playlist_resp.text().await.expect("text");
    assert!(playlist_text.contains("URI=\"/hls/"));
    let seg_line = playlist_text
        .lines()
        .find(|l| l.starts_with("/hls/") && l.ends_with(".ts"))
        .expect("rewritten ts segment line");
    let seg_url = format!("http://{}{seg_line}", proxy.local_addr());
    let seg_resp = client.get(&seg_url).send().await.expect("get seg");
    assert_eq!(seg_resp.status(), StatusCode::OK);
    assert_eq!(
        seg_resp.bytes().await.unwrap().as_ref(),
        b"TS-SEGMENT-PAYLOAD"
    );
}

#[tokio::test]
async fn vfs_stream_aborts_read_ahead_promptly_on_client_seek_disconnect() {
    use fira_types::SourceKind;
    use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
    use std::future::Future;
    use std::ops::Range;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct SlowCountingVfs {
        size: u64,
        reads: Arc<AtomicUsize>,
    }

    impl Vfs for SlowCountingVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Smb
        }
        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 2,
            }
        }
        fn list_dir<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _dir: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<Vec<DirEntry>>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(Vec::new()) })
        }
        fn stat<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<FileMeta>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let size = self.size;
            Box::pin(async move {
                Ok(FileMeta {
                    kind: EntryKind::File,
                    size,
                    mtime_ms: 0,
                })
            })
        }
        fn read_range<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            range: Range<u64>,
        ) -> Pin<Box<dyn Future<Output = Result<Bytes>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let reads = self.reads.clone();
            Box::pin(async move {
                let n = reads.fetch_add(1, Ordering::SeqCst);
                if n >= 2 {
                    tokio::time::sleep(Duration::from_millis(80)).await;
                }
                let len = range.end.saturating_sub(range.start) as usize;
                Ok(Bytes::from(vec![0x5Au8; len]))
            })
        }
        fn write_atomic<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            _data: Bytes,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
        fn create_dir_all<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
    }

    let total_size: u64 = 16 * 1024 * 1024; // 16 MiB = 64 chunks of 256 KiB
    let reads = Arc::new(AtomicUsize::new(0));
    let vfs: Arc<dyn Vfs> = Arc::new(SlowCountingVfs {
        size: total_size,
        reads: reads.clone(),
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_video(
            vfs,
            VfsPath::parse("movie.mkv").expect("path"),
            Some(total_size),
        )
        .await
        .expect("register");

    let client = reqwest::Client::new();
    let mut resp = client.get(&url).send().await.expect("get");
    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(
        resp.headers()
            .get(header::ACCEPT_RANGES)
            .and_then(|v| v.to_str().ok()),
        Some("bytes")
    );
    assert_eq!(
        resp.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("16777216")
    );

    // Read first chunk then drop response immediately to simulate player seek cancel
    let first = resp.chunk().await.expect("chunk").expect("some");
    assert!(!first.is_empty());
    drop(resp);

    tokio::time::sleep(Duration::from_millis(120)).await;
    let reads_after_drop = reads.load(Ordering::SeqCst);
    // Should have aborted well before reading all 64 chunks
    assert!(
        reads_after_drop < 20,
        "producer kept reading after disconnect: {reads_after_drop} reads"
    );
    // After another pause, no further reads should occur
    tokio::time::sleep(Duration::from_millis(180)).await;
    assert_eq!(
        reads.load(Ordering::SeqCst),
        reads_after_drop,
        "producer did not stop after disconnect"
    );
}

#[tokio::test]
async fn subtitle_proxy_transcodes_gbk_text_subtitles_to_utf8_and_preserves_binary_sup() {
    let dir = std::env::temp_dir().join(format!(
        "fira_proxy_sub_utf8_{}_{}",
        std::process::id(),
        fira_types::now_ms()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("mkdir");

    // GBK 编码中文字幕（"你好世界" = C4 E3 BA C3 CA C0 BD E7）
    let mut gbk_srt = b"1\r\n00:00:01,000 --> 00:00:03,000\r\n".to_vec();
    gbk_srt.extend_from_slice(&[0xC4, 0xE3, 0xBA, 0xC3, 0xCA, 0xC0, 0xBD, 0xE7]);
    gbk_srt.extend_from_slice(b"\r\n");
    std::fs::write(dir.join("movie.chs.srt"), &gbk_srt).expect("write srt");

    // 二进制 PGS .sup 字幕必须保持原始字节不变
    let raw_sup: Vec<u8> = vec![0x50, 0x47, 0x00, 0xFF, 0xFE, 0xC4, 0xE3];
    std::fs::write(dir.join("movie.sup"), &raw_sup).expect("write sup");

    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
    let proxy = LoopbackStreamProxy::start().await.expect("proxy");

    let srt_url = proxy
        .register_subtitle(vfs.clone(), VfsPath::parse("movie.chs.srt").expect("path"))
        .await
        .expect("register srt");
    let resp = reqwest::get(&srt_url).await.expect("get srt");
    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(
        resp.headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("application/x-subrip; charset=utf-8")
    );
    let text = resp.text().await.expect("utf8 text");
    assert!(text.contains("你好世界"), "unexpected text: {text}");

    let sup_url = proxy
        .register_subtitle(vfs, VfsPath::parse("movie.sup").expect("path"))
        .await
        .expect("register sup");
    let sup_bytes = reqwest::get(&sup_url)
        .await
        .expect("get sup")
        .bytes()
        .await
        .expect("bytes");
    assert_eq!(sup_bytes.as_ref(), raw_sup.as_slice());

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn concat_video_serves_seamless_range_requests_across_clip_boundaries() {
    let dir = std::env::temp_dir().join(format!(
        "fira_proxy_concat_{}_{}",
        std::process::id(),
        fira_types::now_ms()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).expect("mkdir");

    let clip1 = b"AAAA_CLIP_ONE_1111"; // 18 bytes
    let clip2 = b"BBBB_CLIP_TWO_222222"; // 20 bytes
    let clip3 = b"CCCC_CLIP_THREE"; // 15 bytes
    let mut expected = Vec::new();
    expected.extend_from_slice(clip1);
    expected.extend_from_slice(clip2);
    expected.extend_from_slice(clip3);
    let total = expected.len();

    std::fs::write(dir.join("00001.m2ts"), clip1).expect("write c1");
    std::fs::write(dir.join("00002.m2ts"), clip2).expect("write c2");
    std::fs::write(dir.join("00003.m2ts"), clip3).expect("write c3");

    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).expect("vfs"));
    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_concat_video(
            vfs,
            vec![
                (VfsPath::parse("00001.m2ts").expect("p1"), None),
                (VfsPath::parse("00002.m2ts").expect("p2"), None),
                (VfsPath::parse("00003.m2ts").expect("p3"), None),
            ],
            Some("00800.mpls.m2ts".to_string()),
        )
        .await
        .expect("register concat");

    let client = reqwest::Client::new();
    // 1. HEAD returns combined length & video/mp2t & Accept-Ranges: bytes
    let head = client.head(&url).send().await.expect("head");
    assert_eq!(head.status(), StatusCode::OK);
    assert_eq!(
        head.headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("video/mp2t")
    );
    assert_eq!(
        head.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some(total.to_string().as_str())
    );
    assert_eq!(
        head.headers()
            .get(header::ACCEPT_RANGES)
            .and_then(|v| v.to_str().ok()),
        Some("bytes")
    );

    // 2. Full GET returns exact concatenation
    let full = client
        .get(&url)
        .send()
        .await
        .expect("get full")
        .bytes()
        .await
        .expect("bytes");
    assert_eq!(full.as_ref(), expected.as_slice());

    // 3. Cross-boundary Range spanning end of clip1 + all of clip2 + start of clip3
    let part = client
        .get(&url)
        .header(header::RANGE, "bytes=14-42")
        .send()
        .await
        .expect("range cross");
    assert_eq!(part.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        part.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some(format!("bytes 14-42/{total}").as_str())
    );
    let slice = part.bytes().await.expect("slice");
    assert_eq!(slice.as_ref(), &expected[14..=42]);

    // 4. Out-of-bounds Range returns 416
    let oob = client
        .get(&url)
        .header(header::RANGE, "bytes=999-1200")
        .send()
        .await
        .expect("oob");
    assert_eq!(oob.status(), StatusCode::RANGE_NOT_SATISFIABLE);

    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn hls_sub_url_fifo_evicts_oldest_segments_and_preserves_recent_playlists_and_keys() {
    let sub_urls = Arc::new(Mutex::new(HlsSubUrlTable::default()));
    let next_id = Arc::new(std::sync::atomic::AtomicU64::new(1));

    // Register an active variant playlist and AES key early
    let variant_url = reqwest::Url::parse("https://cdn.example/live/1080p.m3u8").unwrap();
    let key_url = reqwest::Url::parse("https://cdn.example/live/enc.key").unwrap();
    let variant_path = register_hls_sub_url(&variant_url, "tok", &sub_urls, &next_id);
    let key_path = register_hls_sub_url(&key_url, "tok", &sub_urls, &next_id);
    let variant_id = variant_path.rsplit('/').next().unwrap().to_string();
    let key_id = key_path.rsplit('/').next().unwrap().to_string();

    // Register 8,250 media segments (> 8,192 cap)
    let mut seg_ids = Vec::with_capacity(8250);
    for i in 0..8250 {
        let u = reqwest::Url::parse(&format!("https://cdn.example/live/seg_{i}.ts")).unwrap();
        let p = register_hls_sub_url(&u, "tok", &sub_urls, &next_id);
        seg_ids.push(p.rsplit('/').next().unwrap().to_string());
    }

    let table = sub_urls.lock().unwrap();
    assert_eq!(table.map.len(), MAX_HLS_SUB_URLS);
    // Active .m3u8 variant & .key MUST survive FIFO eviction
    assert_eq!(
        table.get(&variant_id).map(String::as_str),
        Some("https://cdn.example/live/1080p.m3u8")
    );
    assert_eq!(
        table.get(&key_id).map(String::as_str),
        Some("https://cdn.example/live/enc.key")
    );
    // Oldest segments were evicted FIFO (2 + 8250 - 8192 = 60 evicted)
    assert!(table.get(&seg_ids[0]).is_none());
    assert!(table.get(&seg_ids[59]).is_none());
    // All recent segments remain resolvable (no mass clear / 404 storm)
    assert!(table.get(&seg_ids[60]).is_some());
    assert!(table.get(&seg_ids[8249]).is_some());
}

#[tokio::test]
async fn concat_vfs_body_propagates_unexpected_eof_on_early_segment_truncation() {
    let dir =
        std::env::temp_dir().join(format!("fira_concat_eof_{}", uuid::Uuid::new_v4().simple()));
    std::fs::create_dir_all(&dir).unwrap();
    // Segment 1 is physically only 6 bytes, while the ConcatSegment metadata claims 16 bytes
    // (simulating a NAS file truncated/short-read after registration).
    std::fs::write(dir.join("seg1.m2ts"), b"123456").unwrap();
    std::fs::write(dir.join("seg2.m2ts"), b"ABCDEFGHIJKLMNOP").unwrap();
    let vfs = Arc::new(fira_vfs::LocalVfs::new(&dir).unwrap());

    let segments: Arc<[ConcatSegment]> = Arc::from(vec![
        ConcatSegment {
            path: VfsPath::parse("seg1.m2ts").unwrap(),
            offset: 0,
            size: 16,
        },
        ConcatSegment {
            path: VfsPath::parse("seg2.m2ts").unwrap(),
            offset: 16,
            size: 16,
        },
    ]);
    let body = concat_vfs_body(
        vfs,
        segments,
        0,
        31,
        32,
        "eof_test".to_string(),
        build_block_cache(),
        None,
        None,
        Arc::new(ProxyMetrics::default()),
        ActiveStreamGuard::acquire(
            Arc::new(AtomicUsize::new(0)),
            Arc::new(AtomicU64::new(0)),
            Arc::new(AtomicU64::new(0)),
        ),
    );
    let mut stream = body.into_data_stream();

    let first = stream
        .next()
        .await
        .expect("first chunk")
        .expect("initial 6 bytes ok");
    assert_eq!(&first[..], b"123456");

    let second = stream.next().await.expect("eof error item");
    let err = second.expect_err("must surface UnexpectedEof instead of skipping bytes");
    assert!(
        err.to_string().contains("ended early"),
        "unexpected error message: {err}"
    );

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn open_ended_range_populates_moka_edge_cache_and_pipelines_concurrent_reads() {
    use fira_types::SourceKind;
    use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
    use std::future::Future;
    use std::ops::Range;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct InstrumentedVfs {
        data: Arc<Vec<u8>>,
        reads: Arc<AtomicUsize>,
        in_flight: Arc<AtomicUsize>,
        peak_in_flight: Arc<AtomicUsize>,
    }

    impl Vfs for InstrumentedVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Smb
        }
        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 8,
            }
        }
        fn list_dir<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _dir: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<Vec<DirEntry>>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(Vec::new()) })
        }
        fn stat<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<FileMeta>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let size = self.data.len() as u64;
            Box::pin(async move {
                Ok(FileMeta {
                    kind: EntryKind::File,
                    size,
                    mtime_ms: 0,
                })
            })
        }
        fn read_range<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            range: Range<u64>,
        ) -> Pin<Box<dyn Future<Output = Result<Bytes>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let data = Arc::clone(&self.data);
            let reads = Arc::clone(&self.reads);
            let in_flight = Arc::clone(&self.in_flight);
            let peak = Arc::clone(&self.peak_in_flight);
            Box::pin(async move {
                reads.fetch_add(1, Ordering::SeqCst);
                let cur = in_flight.fetch_add(1, Ordering::SeqCst) + 1;
                peak.fetch_max(cur, Ordering::SeqCst);
                tokio::time::sleep(Duration::from_millis(8)).await;
                in_flight.fetch_sub(1, Ordering::SeqCst);
                let s = (range.start as usize).min(data.len());
                let e = (range.end as usize).min(data.len());
                Ok(Bytes::copy_from_slice(&data[s..e]))
            })
        }
        fn write_atomic<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            _data: Bytes,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
        fn create_dir_all<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
    }

    // 6 MiB synthetic file: first 2 MiB + middle 2 MiB + last 2 MiB
    let total = 6 * 1024 * 1024usize;
    let payload: Arc<Vec<u8>> = Arc::new((0..total).map(|i| (i % 251) as u8).collect());
    let reads = Arc::new(AtomicUsize::new(0));
    let in_flight = Arc::new(AtomicUsize::new(0));
    let peak = Arc::new(AtomicUsize::new(0));

    let vfs: Arc<dyn Vfs> = Arc::new(InstrumentedVfs {
        data: Arc::clone(&payload),
        reads: Arc::clone(&reads),
        in_flight: Arc::clone(&in_flight),
        peak_in_flight: Arc::clone(&peak),
    });
    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_video(
            vfs,
            VfsPath::parse("4k_remux.mkv").expect("path"),
            Some(total as u64),
        )
        .await
        .expect("register");

    let client = reqwest::Client::new();
    // Open-ended Range: bytes=0- (length > 2 MiB!)
    let resp = client
        .get(&url)
        .header(header::RANGE, "bytes=0-")
        .send()
        .await
        .expect("open range");
    assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
    let got = resp.bytes().await.expect("bytes");
    assert_eq!(got.as_ref(), payload.as_slice());

    // Verify pipelining actually ran >= 2 concurrent in-flight VFS reads!
    assert!(
        peak.load(Ordering::SeqCst) >= 2,
        "expected pipelined concurrency >= 2, got {}",
        peak.load(Ordering::SeqCst)
    );

    let reads_after_first = reads.load(Ordering::SeqCst);

    // Re-reading head (MP4 moov / MKV SeekHead) and tail (MKV Cues) must hit moka cache with ZERO VFS reads!
    let head_resp = client
        .get(&url)
        .header(header::RANGE, "bytes=0-524287")
        .send()
        .await
        .expect("head revisit");
    assert_eq!(
        head_resp.bytes().await.expect("head bytes").as_ref(),
        &payload[..524_288]
    );

    let tail_start = total - 524_288;
    let tail_resp = client
        .get(&url)
        .header(header::RANGE, format!("bytes={tail_start}-{}", total - 1))
        .send()
        .await
        .expect("tail revisit");
    assert_eq!(
        tail_resp.bytes().await.expect("tail bytes").as_ref(),
        &payload[tail_start..]
    );

    assert_eq!(
        reads.load(Ordering::SeqCst),
        reads_after_first,
        "head/tail reads after open-ended Range: bytes=0- must be 100% cache hits"
    );
}

#[tokio::test]
async fn upstream_subtitle_proxy_transcodes_big5_and_gbk_to_utf8() {
    let big5_expected =
        "1\r\n00:00:01,000 --> 00:00:04,500\r\n歡迎來到影院，這是一段繁體中文電影字幕測試！\r\n";
    let mut big5_raw = b"1\r\n00:00:01,000 --> 00:00:04,500\r\n".to_vec();
    big5_raw.extend_from_slice(&[
        0xC5, 0x77, 0xAA, 0xEF, 0xA8, 0xD3, 0xA8, 0xEC, 0xBC, 0x76, 0xB0, 0x7C, 0xA1, 0x41, 0xB3,
        0x6F, 0xAC, 0x4F, 0xA4, 0x40, 0xAC, 0x71, 0xC1, 0x63, 0xC5, 0xE9, 0xA4, 0xA4, 0xA4, 0xE5,
        0xB9, 0x71, 0xBC, 0x76, 0xA6, 0x72, 0xB9, 0xF5, 0xB4, 0xFA, 0xB8, 0xD5, 0xA1, 0x49,
    ]);
    big5_raw.extend_from_slice(b"\r\n");
    let big5_bytes: Arc<Vec<u8>> = Arc::new(big5_raw);
    let big5_srv = Arc::clone(&big5_bytes);

    let app = Router::new().route(
        "/subs/movie.cht.srt",
        get(move |headers: HeaderMap| {
            let payload = Arc::clone(&big5_srv);
            async move {
                if headers.get("x-emby-token").and_then(|v| v.to_str().ok()) != Some("tok123") {
                    return (StatusCode::UNAUTHORIZED, Body::empty()).into_response();
                }
                (StatusCode::OK, Body::from(payload.as_ref().clone())).into_response()
            }
        }),
    );

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let sub_url = proxy
        .register_upstream_subtitle_with_tls(
            format!("http://{addr}/subs/movie.cht.srt"),
            vec![("X-Emby-Token".to_string(), "tok123".to_string())],
            Some("movie.cht.srt".to_string()),
            false,
        )
        .await
        .expect("register upstream sub");

    let resp = reqwest::get(&sub_url).await.expect("get sub");
    assert_eq!(resp.status(), StatusCode::OK);
    assert_eq!(
        resp.headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok()),
        Some("application/x-subrip; charset=utf-8")
    );
    let text = resp.text().await.expect("utf8 text");
    assert_eq!(text, big5_expected);
}

#[tokio::test]
async fn cached_block_fills_short_reads_without_skipping_bytes_or_poisoning_cache() {
    use fira_types::SourceKind;
    use fira_vfs::{DirEntry, EntryKind, FileMeta, VfsCapabilities};
    use std::future::Future;
    use std::ops::Range;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicUsize, Ordering};

    struct ShortReadVfs {
        data: Arc<Vec<u8>>,
        max_per_read: usize,
        reads: Arc<AtomicUsize>,
    }

    impl Vfs for ShortReadVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Nfs
        }
        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 4,
            }
        }
        fn list_dir<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _dir: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<Vec<DirEntry>>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(Vec::new()) })
        }
        fn stat<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<FileMeta>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let size = self.data.len() as u64;
            Box::pin(async move {
                Ok(FileMeta {
                    kind: EntryKind::File,
                    size,
                    mtime_ms: 0,
                })
            })
        }
        fn read_range<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            range: Range<u64>,
        ) -> Pin<Box<dyn Future<Output = Result<Bytes>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            let data = Arc::clone(&self.data);
            let cap = self.max_per_read;
            let reads = Arc::clone(&self.reads);
            Box::pin(async move {
                reads.fetch_add(1, Ordering::SeqCst);
                let s = (range.start as usize).min(data.len());
                let e = (range.end as usize).min(data.len());
                if s >= e {
                    return Ok(Bytes::new());
                }
                let take = (e - s).min(cap);
                Ok(Bytes::copy_from_slice(&data[s..s + take]))
            })
        }
        fn write_atomic<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            _data: Bytes,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
        fn create_dir_all<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> Pin<Box<dyn Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(()) })
        }
    }

    // 700 KiB file (< 2 MiB, all served via CachedBlock) where every VFS read returns at most 64 KiB.
    let total = 700 * 1024usize;
    let payload: Arc<Vec<u8>> = Arc::new((0..total).map(|i| ((i * 7) % 251) as u8).collect());
    let reads = Arc::new(AtomicUsize::new(0));
    let vfs: Arc<dyn Vfs> = Arc::new(ShortReadVfs {
        data: Arc::clone(&payload),
        max_per_read: 64 * 1024,
        reads: Arc::clone(&reads),
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_video(
            vfs,
            VfsPath::parse("short_read.mkv").expect("path"),
            Some(total as u64),
        )
        .await
        .expect("register");

    let client = reqwest::Client::new();
    let first = client
        .get(&url)
        .header(header::RANGE, "bytes=0-")
        .send()
        .await
        .expect("first get");
    assert_eq!(first.status(), StatusCode::PARTIAL_CONTENT);
    let first_bytes = first.bytes().await.expect("first bytes");
    assert_eq!(first_bytes.len(), total);
    assert_eq!(first_bytes.as_ref(), payload.as_slice());

    let reads_after_first = reads.load(Ordering::SeqCst);

    // Re-reading any sub-range across cached blocks must be 100% byte-exact AND trigger 0 VFS reads!
    let second = client
        .get(&url)
        .header(header::RANGE, "bytes=100000-600000")
        .send()
        .await
        .expect("second get");
    let second_bytes = second.bytes().await.expect("second bytes");
    assert_eq!(second_bytes.as_ref(), &payload[100_000..=600_000]);
    assert_eq!(
        reads.load(Ordering::SeqCst),
        reads_after_first,
        "cached blocks must hold full 256 KiB data after short-read assembly"
    );
}

#[tokio::test]
async fn upstream_chunked_short_206_responses_satisfy_full_range_and_seeks() {
    let payload: Arc<Vec<u8>> = Arc::new(b"0123456789ABCDEF".to_vec()); // 16 bytes
    let shrunk_payload: Arc<Vec<u8>> = Arc::new(b"0123456789AB".to_vec()); // 12 bytes

    let p_get = Arc::clone(&payload);
    let p_head = Arc::clone(&payload);
    let s_get = Arc::clone(&shrunk_payload);

    let app = Router::new()
        .route(
            "/chunked.bin",
            get(move |headers: HeaderMap| {
                let data = Arc::clone(&p_get);
                async move {
                    let total = data.len() as u64;
                    let range = headers
                        .get(header::RANGE)
                        .and_then(|v| v.to_str().ok())
                        .and_then(|h| parse_byte_range(h, total));
                    if let Some((start, end)) = range {
                        // Simulate upstream capping every 206 response to at most 4 bytes.
                        let chunk_end = end.min(start.saturating_add(3)).min(total - 1);
                        let body = data[start as usize..=chunk_end as usize].to_vec();
                        let len = body.len();
                        let mut resp =
                            (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                        resp.headers_mut().insert(
                            header::CONTENT_RANGE,
                            HeaderValue::from_str(&format!("bytes {start}-{chunk_end}/{total}"))
                                .unwrap(),
                        );
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                        return resp;
                    }
                    (StatusCode::OK, Body::from(data.as_ref().clone())).into_response()
                }
            })
            .head(move || {
                let data = Arc::clone(&p_head);
                async move {
                    let mut resp = (StatusCode::OK, Body::empty()).into_response();
                    resp.headers_mut()
                        .insert(header::CONTENT_LENGTH, HeaderValue::from(data.len()));
                    resp
                }
            }),
        )
        .route(
            "/shrunk.bin",
            get(move |headers: HeaderMap| {
                let data = Arc::clone(&s_get);
                async move {
                    let total = data.len() as u64;
                    let range = headers
                        .get(header::RANGE)
                        .and_then(|v| v.to_str().ok())
                        .and_then(|h| parse_byte_range(h, total));
                    if let Some((start, end)) = range {
                        let chunk_end = end.min(start.saturating_add(3)).min(total - 1);
                        let body = data[start as usize..=chunk_end as usize].to_vec();
                        let len = body.len();
                        let mut resp =
                            (StatusCode::PARTIAL_CONTENT, Body::from(body)).into_response();
                        resp.headers_mut().insert(
                            header::CONTENT_RANGE,
                            HeaderValue::from_str(&format!("bytes {start}-{chunk_end}/{total}"))
                                .unwrap(),
                        );
                        resp.headers_mut()
                            .insert(header::CONTENT_LENGTH, HeaderValue::from(len));
                        return resp;
                    }
                    (StatusCode::RANGE_NOT_SATISFIABLE, Body::empty()).into_response()
                }
            }),
        );

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let url = proxy
        .register_upstream_video(
            format!("http://{addr}/chunked.bin"),
            Vec::new(),
            None,
            Some("chunked.bin".to_string()),
        )
        .await
        .expect("register");

    let client = reqwest::Client::new();

    // 1. Open-ended seek Range: bytes=8- (requires 2 upstream 4-byte 206 chunks)
    let r1 = client
        .get(&url)
        .header(header::RANGE, "bytes=8-")
        .send()
        .await
        .expect("r1");
    assert_eq!(r1.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        r1.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some("bytes 8-15/16")
    );
    assert_eq!(
        r1.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("8")
    );
    assert_eq!(r1.bytes().await.expect("r1 bytes").as_ref(), b"89ABCDEF");

    // 2. Consecutive seek Range: bytes=3-12 (requires 3 upstream chunks: 3-6, 7-10, 11-12)
    let r2 = client
        .get(&url)
        .header(header::RANGE, "bytes=3-12")
        .send()
        .await
        .expect("r2");
    assert_eq!(r2.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        r2.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some("bytes 3-12/16")
    );
    assert_eq!(
        r2.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("10")
    );
    assert_eq!(r2.bytes().await.expect("r2 bytes").as_ref(), b"3456789ABC");

    // 3. Consecutive tail seek Range: bytes=14-
    let r3 = client
        .get(&url)
        .header(header::RANGE, "bytes=14-")
        .send()
        .await
        .expect("r3");
    assert_eq!(r3.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        r3.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some("bytes 14-15/16")
    );
    assert_eq!(
        r3.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("2")
    );
    assert_eq!(r3.bytes().await.expect("r3 bytes").as_ref(), b"EF");

    // 4. Full GET without Range header (still stitched across 4-byte 206 chunks)
    let r4 = client.get(&url).send().await.expect("r4");
    assert_eq!(r4.status(), StatusCode::OK);
    assert_eq!(
        r4.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("16")
    );
    assert_eq!(
        r4.bytes().await.expect("r4 bytes").as_ref(),
        b"0123456789ABCDEF"
    );

    // 5. Upstream actual total smaller than stale size_hint (16 -> 12) adjusts headers accurately
    let shrunk_url = proxy
        .register_upstream_video(
            format!("http://{addr}/shrunk.bin"),
            Vec::new(),
            Some(16),
            Some("shrunk.bin".to_string()),
        )
        .await
        .expect("register shrunk");
    let r5 = client
        .get(&shrunk_url)
        .header(header::RANGE, "bytes=8-")
        .send()
        .await
        .expect("r5");
    assert_eq!(r5.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        r5.headers()
            .get(header::CONTENT_RANGE)
            .and_then(|v| v.to_str().ok()),
        Some("bytes 8-11/12")
    );
    assert_eq!(
        r5.headers()
            .get(header::CONTENT_LENGTH)
            .and_then(|v| v.to_str().ok()),
        Some("4")
    );
    assert_eq!(r5.bytes().await.expect("r5 bytes").as_ref(), b"89AB");
}

#[tokio::test]
async fn hls_three_level_nested_extensionless_subplaylists_with_query_params() {
    use axum::extract::RawQuery;

    let app = Router::new()
        .route(
            "/root/master.m3u8",
            get(|headers: HeaderMap| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                {
                    return (StatusCode::FORBIDDEN, Body::empty()).into_response();
                }
                let body = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"Eng\",URI=\"audio/track?lang=en\"\n",
                    "#EXT-X-STREAM-INF:BANDWIDTH=4000000,AUDIO=\"aud\"\n",
                    "variants/hd?profile=main&id=1\n",
                );
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/root/variants/hd",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("profile=main&id=1")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                // Level 2 points to Level 3 via an extensionless relative path with query params,
                // plus an untagged extensionless manifest path tested via Content-Type / #EXTM3U sniffing.
                let body = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-STREAM-INF:BANDWIDTH=2000000\n",
                    "../nested/level3?q=42\n",
                );
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "text/plain")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/root/nested/level3",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("q=42")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                let body = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-TARGETDURATION:4\n",
                    "#EXTINF:4.0,\n",
                    "chunks/seg0.ts?sig=abc\n",
                    "#EXTINF:4.0,\n",
                    "untagged_sub?mode=sniff\n",
                    "#EXT-X-ENDLIST\n",
                );
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "text/plain")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/root/nested/untagged_sub",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("mode=sniff")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                let body = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-TARGETDURATION:4\n",
                    "#EXTINF:4.0,\n",
                    "chunks/seg1.ts?sig=def\n",
                    "#EXT-X-ENDLIST\n",
                );
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "text/plain")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/root/nested/chunks/seg0.ts",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("sig=abc")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                (StatusCode::OK, b"LEVEL3-SEG0-BYTES".as_slice()).into_response()
            }),
        )
        .route(
            "/root/nested/chunks/seg1.ts",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("sig=def")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                (StatusCode::OK, b"SNIFFED-SEG1-BYTES".as_slice()).into_response()
            }),
        )
        .route(
            "/root/audio/track",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("lang=en")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                let body = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-TARGETDURATION:4\n",
                    "#EXTINF:4.0,\n",
                    "a0.aac?tok=a1\n",
                    "#EXT-X-ENDLIST\n",
                );
                (
                    StatusCode::OK,
                    [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    body,
                )
                    .into_response()
            }),
        )
        .route(
            "/root/audio/a0.aac",
            get(|headers: HeaderMap, RawQuery(q): RawQuery| async move {
                if headers.get("x-cdn-auth").and_then(|v| v.to_str().ok()) != Some("hls-secret")
                    || q.as_deref() != Some("tok=a1")
                {
                    return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                }
                (StatusCode::OK, b"AUDIO-AAC-BYTES".as_slice()).into_response()
            }),
        );

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let master_url = proxy
        .register_remote_http_stream(
            format!("http://{addr}/root/master.m3u8"),
            vec![("X-Cdn-Auth".to_string(), "hls-secret".to_string())],
        )
        .await
        .expect("register master");
    let proxy_base = reqwest::Url::parse(&master_url).expect("base");

    // Level 1 -> Level 2 (extensionless variant + extensionless audio media playlist)
    let master_text = reqwest::get(&master_url)
        .await
        .expect("get master")
        .text()
        .await
        .expect("master text");
    let level2_rel = master_text
        .lines()
        .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .expect("level2 uri");
    assert!(
        level2_rel.ends_with(".m3u8"),
        "EXT-X-STREAM-INF extensionless variant must be registered as .m3u8, got {level2_rel}"
    );

    let audio_rel = master_text
        .lines()
        .find(|l| l.starts_with("#EXT-X-MEDIA:"))
        .and_then(|l| l.split("URI=\"").nth(1))
        .and_then(|s| s.split('"').next())
        .expect("audio uri");
    assert!(
        audio_rel.ends_with(".m3u8"),
        "EXT-X-MEDIA extensionless playlist must be registered as .m3u8, got {audio_rel}"
    );

    // Verify audio playlist -> audio segment
    let audio_playlist_url = proxy_base.join(audio_rel).unwrap();
    let audio_m3u8 = reqwest::get(audio_playlist_url)
        .await
        .expect("get audio m3u8")
        .text()
        .await
        .expect("audio text");
    let audio_seg_rel = audio_m3u8
        .lines()
        .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .expect("audio seg");
    let audio_seg_resp = reqwest::get(proxy_base.join(audio_seg_rel).unwrap())
        .await
        .expect("get audio seg");
    assert_eq!(audio_seg_resp.status(), StatusCode::OK);
    assert_eq!(
        audio_seg_resp.bytes().await.unwrap().as_ref(),
        b"AUDIO-AAC-BYTES"
    );

    // Level 2 -> Level 3 (extensionless nested variant)
    let level2_text = reqwest::get(proxy_base.join(level2_rel).unwrap())
        .await
        .expect("get level2")
        .text()
        .await
        .expect("level2 text");
    let level3_rel = level2_text
        .lines()
        .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .expect("level3 uri");
    assert!(
        level3_rel.ends_with(".m3u8"),
        "nested EXT-X-STREAM-INF variant must be registered as .m3u8, got {level3_rel}"
    );

    // Level 3 -> seg0.ts + untagged extensionless sub-playlist (sniffed via #EXTM3U)
    let level3_text = reqwest::get(proxy_base.join(level3_rel).unwrap())
        .await
        .expect("get level3")
        .text()
        .await
        .expect("level3 text");
    let level3_uris: Vec<&str> = level3_text
        .lines()
        .filter(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .collect();
    assert_eq!(level3_uris.len(), 2);

    let seg0_resp = reqwest::get(proxy_base.join(level3_uris[0]).unwrap())
        .await
        .expect("get seg0");
    assert_eq!(seg0_resp.status(), StatusCode::OK);
    assert_eq!(
        seg0_resp.bytes().await.unwrap().as_ref(),
        b"LEVEL3-SEG0-BYTES"
    );

    // Second entry is untagged extensionless `untagged_sub?mode=sniff` served as text/plain;
    // #EXTM3U body sniffing must rewrite it using real upstream base URL so chunks/seg1.ts resolves!
    let sniffed_resp = reqwest::get(proxy_base.join(level3_uris[1]).unwrap())
        .await
        .expect("get untagged sub");
    assert_eq!(sniffed_resp.status(), StatusCode::OK);
    let sniffed_text = sniffed_resp.text().await.expect("sniffed text");
    let seg1_rel = sniffed_text
        .lines()
        .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .expect("seg1 uri");
    let seg1_resp = reqwest::get(proxy_base.join(seg1_rel).unwrap())
        .await
        .expect("get seg1");
    assert_eq!(seg1_resp.status(), StatusCode::OK);
    assert_eq!(
        seg1_resp.bytes().await.unwrap().as_ref(),
        b"SNIFFED-SEG1-BYTES"
    );
}

#[tokio::test]
async fn hls_long_vod_playlist_over_8192_segments_never_evicts_first_segment() {
    use axum::extract::RawQuery;

    const TOTAL_SEGMENTS: usize = 8193;
    let mut manifest = String::from(
        "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:2\n",
    );
    for i in 0..TOTAL_SEGMENTS {
        manifest.push_str(&format!("#EXTINF:2.0,\nseg_{i:05}.ts?k=v{i}\n"));
    }
    manifest.push_str("#EXT-X-ENDLIST\n");
    let manifest = Arc::new(manifest);

    let m_srv = Arc::clone(&manifest);
    let app = Router::new()
        .route(
            "/vod/index.m3u8",
            get(move || {
                let body = Arc::clone(&m_srv);
                async move {
                    (
                        StatusCode::OK,
                        [(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        body.as_ref().clone(),
                    )
                }
            }),
        )
        .route(
            "/vod/{seg}",
            get(
                |AxumPath(seg): AxumPath<String>, RawQuery(q): RawQuery| async move {
                    let idx_str = seg
                        .strip_prefix("seg_")
                        .and_then(|s| s.strip_suffix(".ts"))
                        .unwrap_or("");
                    let Ok(idx) = idx_str.parse::<usize>() else {
                        return (StatusCode::NOT_FOUND, Body::empty()).into_response();
                    };
                    if q.as_deref() != Some(format!("k=v{idx}").as_str()) {
                        return (StatusCode::BAD_REQUEST, Body::empty()).into_response();
                    }
                    (StatusCode::OK, format!("VOD_SEG_{idx:05}_DATA")).into_response()
                },
            ),
        );

    let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let playlist_url = proxy
        .register_remote_http_stream(format!("http://{addr}/vod/index.m3u8"), Vec::new())
        .await
        .expect("register vod");
    let proxy_base = reqwest::Url::parse(&playlist_url).expect("base");

    let rewritten = reqwest::get(&playlist_url)
        .await
        .expect("get vod playlist")
        .text()
        .await
        .expect("vod text");
    let seg_uris: Vec<&str> = rewritten
        .lines()
        .filter(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .collect();
    assert_eq!(seg_uris.len(), TOTAL_SEGMENTS);
    assert!(
        !seg_uris[0].contains("k=v0"),
        "encoded VOD segment path must not expose raw query parameters"
    );

    // Segment #0, #1, #8192, and seeking back to #0 must all return 200 with exact bytes.
    for (idx, expected) in [
        (0usize, "VOD_SEG_00000_DATA"),
        (1usize, "VOD_SEG_00001_DATA"),
        (8192usize, "VOD_SEG_08192_DATA"),
        (0usize, "VOD_SEG_00000_DATA"),
    ] {
        let resp = reqwest::get(proxy_base.join(seg_uris[idx]).unwrap())
            .await
            .expect("get vod seg");
        assert_eq!(resp.status(), StatusCode::OK, "segment #{idx} failed");
        assert_eq!(resp.text().await.expect("seg body"), expected);
    }

    // Tampered VOD token must be rejected with 404 (HMAC verification).
    let token = seg_uris[0].split('/').nth(2).expect("token");
    let tampered_resp = reqwest::get(
        proxy_base
            .join(&format!("/hls/{token}/v0_AAAAAAAAAAAAAAAA.ts"))
            .unwrap(),
    )
    .await
    .expect("tampered get");
    assert_eq!(tampered_resp.status(), StatusCode::NOT_FOUND);

    // Verify memory stayed strictly bounded (0 per-segment map entries for VOD!).
    let map_guard = proxy.state.tokens.lock().expect("tokens lock");
    let entry = map_guard.get(token).expect("token entry");
    let mut verified_hls = false;
    if let StreamBacking::Hls { ref sub_urls, .. } = entry.backing {
        let table = sub_urls.lock().expect("sub_urls lock");
        assert!(
            table.map.len() <= MAX_HLS_SUB_URLS,
            "HLS map exceeded cap: {}",
            table.map.len()
        );
        assert_eq!(
            table.map.len(),
            0,
            "VOD segments should use O(1) base table"
        );
        assert_eq!(table.bases.len(), 1);
        verified_hls = true;
    }
    assert!(verified_hls, "expected StreamBacking::Hls");
}

#[tokio::test]
async fn concat_stream_uses_hot_block_cache_across_segment_boundary() {
    use std::sync::atomic::AtomicUsize;

    struct CountingMemoryVfs {
        files: HashMap<String, Bytes>,
        read_calls: Arc<AtomicUsize>,
    }

    #[async_trait::async_trait]
    impl Vfs for CountingMemoryVfs {
        fn kind(&self) -> fira_types::SourceKind {
            fira_types::SourceKind::Local
        }

        fn capabilities(&self) -> fira_vfs::VfsCapabilities {
            fira_vfs::VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 2,
            }
        }

        async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<fira_vfs::DirEntry>> {
            Ok(Vec::new())
        }

        async fn stat(&self, path: &VfsPath) -> Result<fira_vfs::FileMeta> {
            let data = self
                .files
                .get(path.as_str())
                .ok_or_else(|| FiraError::not_found(path.as_str()))?;
            Ok(fira_vfs::FileMeta {
                kind: fira_vfs::EntryKind::File,
                size: data.len() as u64,
                mtime_ms: 0,
            })
        }

        async fn read_range(&self, path: &VfsPath, range: std::ops::Range<u64>) -> Result<Bytes> {
            self.read_calls.fetch_add(1, Ordering::SeqCst);
            let data = self
                .files
                .get(path.as_str())
                .ok_or_else(|| FiraError::not_found(path.as_str()))?;
            let s = (range.start as usize).min(data.len());
            let e = (range.end as usize).min(data.len());
            Ok(data.slice(s..e))
        }

        async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }

        async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }
    }

    let mut files = HashMap::new();
    files.insert("seg1.m2ts".to_string(), Bytes::from(vec![b'A'; 180 * 1024]));
    files.insert("seg2.m2ts".to_string(), Bytes::from(vec![b'B'; 180 * 1024]));
    let read_calls = Arc::new(AtomicUsize::new(0));
    let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
        files,
        read_calls: Arc::clone(&read_calls),
    });

    let proxy = LoopbackStreamProxy::start().await.expect("proxy");
    let uri = proxy
        .register_concat_video(
            vfs,
            vec![
                (VfsPath::parse("seg1.m2ts").unwrap(), None),
                (VfsPath::parse("seg2.m2ts").unwrap(), None),
            ],
            Some("00001.m2ts".to_string()),
        )
        .await
        .expect("register concat");

    let client = reqwest::Client::new();
    // Range straddling the 180 KiB boundary between seg1 and seg2 inside block 0 (0..256 KiB).
    let r1 = client
        .get(&uri)
        .header(header::RANGE, "bytes=184310-184330")
        .send()
        .await
        .expect("first range");
    assert_eq!(r1.status(), StatusCode::PARTIAL_CONTENT);
    let b1 = r1.bytes().await.expect("b1");
    assert_eq!(b1.len(), 21);
    assert!(b1[..10].iter().all(|&b| b == b'A'));
    assert!(b1[10..].iter().all(|&b| b == b'B'));
    let calls_after_first = read_calls.load(Ordering::SeqCst);
    assert!(calls_after_first >= 2);

    // Repeat same boundary seek: must be served 100% from hot-block cache with 0 extra VFS reads!
    let r2 = client
        .get(&uri)
        .header(header::RANGE, "bytes=184310-184330")
        .send()
        .await
        .expect("second range");
    assert_eq!(r2.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(r2.bytes().await.expect("b2"), b1);
    assert_eq!(
        read_calls.load(Ordering::SeqCst),
        calls_after_first,
        "second boundary seek must hit hot-block cache with 0 extra VFS reads"
    );

    let snap = proxy.diagnostics_snapshot(Some(&uri));
    assert_eq!(snap.stream_backing.as_deref(), Some("concat"));
    assert_eq!(snap.cache_misses, 1);
    assert_eq!(snap.cache_hits, 1);
    assert_eq!(snap.cache_hit_rate_pct, 50.0);
    assert_eq!(snap.bytes_served, 42);
}

#[tokio::test]
async fn bounded_lru_token_cap_evicts_least_recently_used_and_supports_release() {
    let dir = std::env::temp_dir().join(format!("fira-proxy-lru-{}", uuid::Uuid::new_v4()));
    std::fs::create_dir_all(&dir).unwrap();
    for name in ["a.mkv", "b.mkv", "c.mkv"] {
        std::fs::write(dir.join(name), format!("DATA-{name}")).unwrap();
    }
    let vfs: Arc<dyn Vfs> = Arc::new(fira_vfs::LocalVfs::new(&dir).unwrap());
    let proxy = LoopbackStreamProxy::start_with_max_tokens(2)
        .await
        .expect("proxy");

    let url_a = proxy
        .register_video(Arc::clone(&vfs), VfsPath::parse("a.mkv").unwrap(), None)
        .await
        .unwrap();
    let url_b = proxy
        .register_video(Arc::clone(&vfs), VfsPath::parse("b.mkv").unwrap(), None)
        .await
        .unwrap();
    assert_eq!(proxy.active_token_count(), 2);

    // Touch `url_a` so `url_b` becomes least recently used.
    let client = reqwest::Client::new();
    let resp_a = client.head(&url_a).send().await.unwrap();
    assert_eq!(resp_a.status(), StatusCode::OK);

    // Registering `url_c` must evict `url_b`, keeping `url_a` and `url_c` alive.
    let url_c = proxy
        .register_video(Arc::clone(&vfs), VfsPath::parse("c.mkv").unwrap(), None)
        .await
        .unwrap();
    assert_eq!(proxy.active_token_count(), 2);
    assert_eq!(
        client.head(&url_b).send().await.unwrap().status(),
        StatusCode::NOT_FOUND
    );
    assert_eq!(
        client.head(&url_a).send().await.unwrap().status(),
        StatusCode::OK
    );
    assert_eq!(
        client.head(&url_c).send().await.unwrap().status(),
        StatusCode::OK
    );

    let snap = proxy.diagnostics_snapshot(Some(&url_a));
    assert_eq!(snap.max_tokens, 2);
    assert_eq!(snap.active_tokens, 2);
    assert_eq!(snap.evicted_tokens, 1);

    // Explicit release on stop drops token immediately.
    assert!(proxy.release_stream_url(&url_a));
    assert!(!proxy.release_stream_url(&url_a));
    assert_eq!(proxy.active_token_count(), 1);
    assert_eq!(
        client.head(&url_a).send().await.unwrap().status(),
        StatusCode::NOT_FOUND
    );

    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn lazy_vfs_chunk_planner_is_o1_memory_and_hls_blocks_non_http_and_cross_origin_auth() {
    // 60 GiB remux open-ended seek produces chunks lazily without allocating a huge Vec.
    let total = 60u64 * 1024 * 1024 * 1024;
    let mut iter = plan_vfs_chunks(0, total - 1, total);
    let first = iter.next().expect("first chunk");
    assert!(matches!(
        first,
        VfsPlanItem::CachedBlock { block_idx: 0, .. }
    ));

    // Malicious non-http(s) URIs inside HLS manifests are never proxied.
    let sub_urls = Arc::new(Mutex::new(HlsSubUrlTable::default()));
    let next_sub_id = Arc::new(std::sync::atomic::AtomicU64::new(1));
    let sub_key = [7u8; 16];
    let base = reqwest::Url::parse("https://cdn.example.invalid/live/index.m3u8").unwrap();
    let manifest = "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"file:///etc/passwd\"\n#EXTINF:4.0,\nftp://evil.invalid/seg.ts\n#EXTINF:4.0,\nseg01.ts\n#EXT-X-ENDLIST\n";
    let rewritten =
        rewrite_hls_manifest(manifest, &base, "tok1", &sub_urls, &next_sub_id, &sub_key);
    assert!(rewritten.contains("URI=\"file:///etc/passwd\""));
    assert!(rewritten.contains("ftp://evil.invalid/seg.ts"));
    assert!(rewritten.contains("/hls/tok1/"));

    // Cross-origin HLS segment requests strip auth tokens while keeping Referer/User-Agent.
    let hdrs = vec![
        ("X-Emby-Token".into(), "secret-token".into()),
        ("Authorization".into(), "Bearer secret".into()),
        ("Referer".into(), "https://cdn.example.invalid/".into()),
        ("User-Agent".into(), "FiraPlayer".into()),
    ];
    let same = filter_hls_sub_headers(
        "https://media.example.invalid/hls/index.m3u8",
        "https://media.example.invalid/hls/seg0.ts",
        &hdrs,
    );
    assert_eq!(same.len(), 4);
    let cross = filter_hls_sub_headers(
        "https://media.example.invalid/hls/index.m3u8",
        "https://other-cdn.example.invalid/seg0.ts",
        &hdrs,
    );
    assert_eq!(cross.len(), 2);
    assert!(cross.iter().all(|(k, _)| !is_sensitive_auth_header(k)));
}

#[tokio::test]
async fn image_pool_isolation_never_evicts_active_media_tokens() {
    let dir = std::env::temp_dir().join(format!(
        "fira_proxy_img_pool_test_{}_{}",
        std::process::id(),
        fira_types::now_ms()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("movie.mkv"), b"media-payload").unwrap();

    let proxy = LoopbackStreamProxy::start_with_max_tokens(2).await.unwrap();
    let vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).unwrap());
    let media_url = proxy
        .register_video(Arc::clone(&vfs), VfsPath::parse("movie.mkv").unwrap(), None)
        .await
        .unwrap();
    assert!(proxy.is_token_live(&media_url));

    // Register 100 images into the dedicated image_tokens pool -> must NEVER evict media_url!
    let mut last_img_url = String::new();
    for i in 0..100 {
        last_img_url = proxy
            .register_memory_image(
                Bytes::from_static(b"\xFF\xD8\xFF\xD9"),
                &format!("p{i}.jpg"),
            )
            .unwrap();
        assert!(last_img_url.contains("/img/"));
    }
    assert_eq!(proxy.active_token_count(), 1);
    assert_eq!(proxy.active_image_token_count(), 100);
    assert!(proxy.is_token_live(&media_url));
    assert!(proxy.is_token_live(&last_img_url));

    let client = reqwest::Client::new();
    assert_eq!(
        client
            .get(&media_url)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap(),
        Bytes::from_static(b"media-payload")
    );
    assert_eq!(
        client
            .get(&last_img_url)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap(),
        Bytes::from_static(b"\xFF\xD8\xFF\xD9")
    );

    assert!(proxy.release_stream_url(&last_img_url));
    assert!(!proxy.is_token_live(&last_img_url));
    assert!(proxy.is_token_live(&media_url));

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn upstream_expiry_status_codes_pass_through_without_www_authenticate_or_body() {
    async fn serve_status(status: StatusCode) -> Response {
        Response::builder()
            .status(status)
            .header(header::WWW_AUTHENTICATE, "Bearer realm=\"secret-upstream\"")
            .header("x-secret-debug", "should-be-stripped")
            .body(Body::from("sensitive upstream error body"))
            .unwrap()
    }

    let app = Router::new()
        .route(
            "/401",
            get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
        )
        .route(
            "/403",
            get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
        )
        .route(
            "/410",
            get(|| async { serve_status(StatusCode::GONE).await }),
        );
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_task = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.unwrap();
    let client = reqwest::Client::new();

    for (path, expected) in [
        ("/401", StatusCode::UNAUTHORIZED),
        ("/403", StatusCode::FORBIDDEN),
        ("/410", StatusCode::GONE),
    ] {
        let upstream_url = format!("http://{addr}{path}");

        // 1. Known size -> upstream_range_response path
        let ranged_uri = proxy
            .register_upstream_video(
                upstream_url.clone(),
                vec![],
                Some(1024),
                Some("video.mkv".to_string()),
            )
            .await
            .unwrap();
        let resp = client
            .get(&ranged_uri)
            .header(header::RANGE, "bytes=0-127")
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), expected, "ranged path for {path}");
        assert!(
            resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
            "ranged path must strip WWW-Authenticate for {path}"
        );
        assert!(
            resp.headers().get("x-secret-debug").is_none(),
            "ranged path must strip arbitrary upstream headers for {path}"
        );
        assert!(
            resp.bytes().await.unwrap().is_empty(),
            "ranged path must strip upstream body for {path}"
        );

        // 2. Unknown size -> passthrough_upstream path
        let passthrough_uri = proxy
            .register_upstream_video(upstream_url, vec![], None, Some("video.mkv".to_string()))
            .await
            .unwrap();
        let resp = client.get(&passthrough_uri).send().await.unwrap();
        assert_eq!(resp.status(), expected, "passthrough path for {path}");
        assert!(
            resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
            "passthrough path must strip WWW-Authenticate for {path}"
        );
        assert!(
            resp.headers().get("x-secret-debug").is_none(),
            "passthrough path must strip arbitrary upstream headers for {path}"
        );
        assert!(
            resp.bytes().await.unwrap().is_empty(),
            "passthrough path must strip upstream body for {path}"
        );
    }

    server_task.abort();
}

#[tokio::test]
async fn hls_manifest_subplaylist_and_segment_expiry_status_codes_pass_through_sanitized() {
    async fn serve_status(status: StatusCode) -> Response {
        Response::builder()
            .status(status)
            .header(header::WWW_AUTHENTICATE, "Bearer realm=\"secret-hls\"")
            .header("x-secret-debug", "hls-leak")
            .body(Body::from("sensitive hls error payload"))
            .unwrap()
    }

    let app = Router::new()
        .route(
            "/master_401.m3u8",
            get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
        )
        .route(
            "/master_403.m3u8",
            get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
        )
        .route(
            "/master_410.m3u8",
            get(|| async { serve_status(StatusCode::GONE).await }),
        )
        .route(
            "/ok_master.m3u8",
            get(|| async {
                Response::builder()
                    .status(StatusCode::OK)
                    .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
                    .body(Body::from(
                        "#EXTM3U\n\
                         #EXT-X-STREAM-INF:BANDWIDTH=4000000\n\
                         variant_401.m3u8\n\
                         #EXT-X-STREAM-INF:BANDWIDTH=2000000\n\
                         variant_403.m3u8\n\
                         #EXT-X-STREAM-INF:BANDWIDTH=1000000\n\
                         variant_410.m3u8\n",
                    ))
                    .unwrap()
            }),
        )
        .route(
            "/ok_media.m3u8",
            get(|| async {
                Response::builder()
                    .status(StatusCode::OK)
                    .header(header::CONTENT_TYPE, "application/vnd.apple.mpegurl")
                    .body(Body::from(
                        "#EXTM3U\n\
                         #EXT-X-TARGETDURATION:4\n\
                         #EXTINF:4.0,\n\
                         seg_401.ts\n\
                         #EXTINF:4.0,\n\
                         seg_403.ts\n\
                         #EXTINF:4.0,\n\
                         seg_410.ts\n\
                         #EXT-X-ENDLIST\n",
                    ))
                    .unwrap()
            }),
        )
        .route(
            "/variant_401.m3u8",
            get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
        )
        .route(
            "/variant_403.m3u8",
            get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
        )
        .route(
            "/variant_410.m3u8",
            get(|| async { serve_status(StatusCode::GONE).await }),
        )
        .route(
            "/seg_401.ts",
            get(|| async { serve_status(StatusCode::UNAUTHORIZED).await }),
        )
        .route(
            "/seg_403.ts",
            get(|| async { serve_status(StatusCode::FORBIDDEN).await }),
        )
        .route(
            "/seg_410.ts",
            get(|| async { serve_status(StatusCode::GONE).await }),
        );

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_task = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start().await.unwrap();
    let client = reqwest::Client::new();

    let assert_sanitized = |resp: &reqwest::Response, expected: StatusCode, ctx: &str| {
        assert_eq!(resp.status(), expected, "{ctx}");
        assert_eq!(
            resp.headers()
                .get(header::CACHE_CONTROL)
                .and_then(|v| v.to_str().ok()),
            Some("no-store"),
            "{ctx} must set Cache-Control: no-store"
        );
        assert!(
            resp.headers().get(header::WWW_AUTHENTICATE).is_none(),
            "{ctx} must strip WWW-Authenticate"
        );
        assert!(
            resp.headers().get("x-secret-debug").is_none(),
            "{ctx} must strip arbitrary upstream headers"
        );
    };

    // 1. Master HLS playlist fetch (`fetch_and_rewrite_hls`)
    for (path, expected) in [
        ("/master_401.m3u8", StatusCode::UNAUTHORIZED),
        ("/master_403.m3u8", StatusCode::FORBIDDEN),
        ("/master_410.m3u8", StatusCode::GONE),
    ] {
        let uri = proxy
            .register_upstream_hls_with_tls(format!("http://{addr}{path}"), vec![], false)
            .await
            .unwrap();
        let resp = client.get(&uri).send().await.unwrap();
        assert_sanitized(&resp, expected, &format!("master {path}"));
        assert!(resp.bytes().await.unwrap().is_empty());
    }

    // 2. Sub-playlist (`handle_hls_sub` -> `.m3u8` -> `fetch_and_rewrite_hls`)
    let ok_master_uri = proxy
        .register_upstream_hls_with_tls(format!("http://{addr}/ok_master.m3u8"), vec![], false)
        .await
        .unwrap();
    let master_body = client
        .get(&ok_master_uri)
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let variant_uris: Vec<&str> = master_body
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    assert_eq!(variant_uris.len(), 3);
    let base_master = reqwest::Url::parse(&ok_master_uri).unwrap();
    for (rel, expected) in variant_uris.into_iter().zip([
        StatusCode::UNAUTHORIZED,
        StatusCode::FORBIDDEN,
        StatusCode::GONE,
    ]) {
        let resp = client
            .get(base_master.join(rel).unwrap())
            .send()
            .await
            .unwrap();
        assert_sanitized(&resp, expected, &format!("variant {rel}"));
        assert!(resp.bytes().await.unwrap().is_empty());
    }

    // 3. HLS segment (`handle_hls_sub` -> `.ts`)
    let ok_media_uri = proxy
        .register_upstream_hls_with_tls(format!("http://{addr}/ok_media.m3u8"), vec![], false)
        .await
        .unwrap();
    let media_body = client
        .get(&ok_media_uri)
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let seg_uris: Vec<&str> = media_body
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .collect();
    assert_eq!(seg_uris.len(), 3);
    let base_media = reqwest::Url::parse(&ok_media_uri).unwrap();
    for (rel, expected) in seg_uris.into_iter().zip([
        StatusCode::UNAUTHORIZED,
        StatusCode::FORBIDDEN,
        StatusCode::GONE,
    ]) {
        let resp = client
            .get(base_media.join(rel).unwrap())
            .send()
            .await
            .unwrap();
        assert_sanitized(&resp, expected, &format!("segment {rel}"));
        assert!(resp.bytes().await.unwrap().is_empty());
    }

    server_task.abort();
}

#[tokio::test]
async fn subtitle_pool_isolation_and_active_stream_pinning_prevent_mid_playback_eviction() {
    use tokio::sync::Notify;

    struct GatedVfs {
        inner: LocalVfs,
        first_read_started: Arc<Notify>,
        allow_finish: Arc<Notify>,
        gate_armed: Arc<std::sync::atomic::AtomicBool>,
    }

    #[async_trait::async_trait]
    impl Vfs for GatedVfs {
        fn kind(&self) -> fira_types::SourceKind {
            self.inner.kind()
        }
        fn capabilities(&self) -> fira_vfs::VfsCapabilities {
            self.inner.capabilities()
        }
        async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<fira_vfs::DirEntry>> {
            self.inner.list_dir(dir).await
        }
        async fn stat(&self, path: &VfsPath) -> Result<fira_vfs::FileMeta> {
            self.inner.stat(path).await
        }
        async fn read_range(&self, path: &VfsPath, range: std::ops::Range<u64>) -> Result<Bytes> {
            if self.gate_armed.swap(false, Ordering::AcqRel) {
                self.first_read_started.notify_one();
                self.allow_finish.notified().await;
            }
            self.inner.read_range(path, range).await
        }
        async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
            self.inner.write_atomic(path, data).await
        }
        async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
            self.inner.create_dir_all(path).await
        }
    }

    let dir = std::env::temp_dir().join(format!(
        "fira_proxy_pin_sub_pool_{}_{}",
        std::process::id(),
        fira_types::now_ms()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let video_payload = vec![0xABu8; 32 * 1024];
    std::fs::write(dir.join("active.mkv"), &video_payload).unwrap();
    std::fs::write(dir.join("other.mkv"), b"other-video").unwrap();
    std::fs::write(
        dir.join("sub.srt"),
        b"1\n00:00:00,000 --> 00:00:01,000\nHi\n",
    )
    .unwrap();

    let proxy = LoopbackStreamProxy::start_with_max_tokens(2).await.unwrap();
    let first_read_started = Arc::new(Notify::new());
    let allow_finish = Arc::new(Notify::new());
    let gated_vfs: Arc<dyn Vfs> = Arc::new(GatedVfs {
        inner: LocalVfs::new(&dir).unwrap(),
        first_read_started: Arc::clone(&first_read_started),
        allow_finish: Arc::clone(&allow_finish),
        gate_armed: Arc::new(std::sync::atomic::AtomicBool::new(true)),
    });
    let plain_vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&dir).unwrap());

    let active_url = proxy
        .register_video(
            Arc::clone(&gated_vfs),
            VfsPath::parse("active.mkv").unwrap(),
            None,
        )
        .await
        .unwrap();

    // 1. Registering 100 `/sub/` tokens goes into the isolated `sub_tokens` pool and NEVER
    //    evicts the `/stream/` token (even with max_tokens = 2).
    let mut last_sub_url = String::new();
    for _ in 0..100 {
        last_sub_url = proxy
            .register_subtitle(Arc::clone(&plain_vfs), VfsPath::parse("sub.srt").unwrap())
            .await
            .unwrap();
        assert!(last_sub_url.contains("/sub/"));
    }
    assert_eq!(proxy.active_token_count(), 1);
    assert_eq!(proxy.active_subtitle_token_count(), 100);
    assert!(proxy.is_token_live(&active_url));
    assert!(proxy.is_token_live(&last_sub_url));

    let client = reqwest::Client::new();
    let sub_resp = client.get(&last_sub_url).send().await.unwrap();
    assert_eq!(sub_resp.status(), StatusCode::OK);
    assert!(sub_resp.text().await.unwrap().contains("Hi"));
    assert!(proxy.release_stream_url(&last_sub_url));
    assert!(!proxy.is_token_live(&last_sub_url));

    // 2. Start an in-flight GET on `active_url` and wait until the VFS read is actively running.
    let active_url_bg = active_url.clone();
    let client_bg = client.clone();
    let inflight = tokio::spawn(async move {
        let resp = client_bg.get(&active_url_bg).send().await.unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        resp.bytes().await.unwrap()
    });
    first_read_started.notified().await;

    // While `active_url` is pinned in-flight, flood the 2-slot video token table with 10 batch
    // registrations (simulating season batch scans / episode prefetch).
    let mut batch_urls = Vec::new();
    for _ in 0..10 {
        let u = proxy
            .register_video(
                Arc::clone(&plain_vfs),
                VfsPath::parse("other.mkv").unwrap(),
                None,
            )
            .await
            .unwrap();
        batch_urls.push(u);
    }

    // `active_url` MUST still be live (pinned tokens are skipped by LRU eviction), while
    // older unpinned batch tokens were evicted!
    assert!(
        proxy.is_token_live(&active_url),
        "in-flight active video stream token must never be LRU-evicted"
    );
    assert!(!proxy.is_token_live(&batch_urls[0]));
    assert!(proxy.is_token_live(batch_urls.last().unwrap()));

    // Let the in-flight response finish and verify payload integrity.
    allow_finish.notify_one();
    let body = inflight.await.unwrap();
    assert_eq!(body.as_ref(), video_payload.as_slice());

    // Dropping the guard bumps `last_accessed_seq` to MRU, so an immediate seek reconnect
    // after finishing the open Range stream STILL succeeds even if another token registers.
    let _extra = proxy
        .register_video(
            Arc::clone(&plain_vfs),
            VfsPath::parse("other.mkv").unwrap(),
            None,
        )
        .await
        .unwrap();
    let seek_resp = client
        .get(&active_url)
        .header(header::RANGE, "bytes=0-15")
        .send()
        .await
        .unwrap();
    assert_eq!(seek_resp.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(seek_resp.bytes().await.unwrap().len(), 16);

    // Once completely idle and displaced by 2 newer registrations, normal LRU eviction reclaims it.
    let _n1 = proxy
        .register_video(
            Arc::clone(&plain_vfs),
            VfsPath::parse("other.mkv").unwrap(),
            None,
        )
        .await
        .unwrap();
    let _n2 = proxy
        .register_video(
            Arc::clone(&plain_vfs),
            VfsPath::parse("other.mkv").unwrap(),
            None,
        )
        .await
        .unwrap();
    assert_eq!(proxy.active_token_count(), 2);
    assert!(!proxy.is_token_live(&active_url));

    let _ = std::fs::remove_dir_all(&dir);
}

#[derive(Clone)]
struct CountingMemoryVfs {
    data: Arc<Vec<u8>>,
    reads: Arc<AtomicUsize>,
    delay: Duration,
}

#[async_trait::async_trait]
impl Vfs for CountingMemoryVfs {
    fn kind(&self) -> fira_types::SourceKind {
        fira_types::SourceKind::WebDav
    }

    fn capabilities(&self) -> fira_vfs::VfsCapabilities {
        fira_vfs::VfsCapabilities {
            writable: false,
            watch: false,
            reliable_dir_mtime: true,
            suggested_concurrency: 8,
        }
    }

    async fn list_dir(&self, _path: &VfsPath) -> fira_types::Result<Vec<fira_vfs::DirEntry>> {
        Ok(vec![])
    }

    async fn stat(&self, _path: &VfsPath) -> fira_types::Result<fira_vfs::FileMeta> {
        Ok(fira_vfs::FileMeta {
            kind: fira_vfs::EntryKind::File,
            size: self.data.len() as u64,
            mtime_ms: 1_700_000_000_000,
        })
    }

    async fn read_range(
        &self,
        _path: &VfsPath,
        range: std::ops::Range<u64>,
    ) -> fira_types::Result<Bytes> {
        self.reads.fetch_add(1, Ordering::SeqCst);
        if !self.delay.is_zero() {
            tokio::time::sleep(self.delay).await;
        }
        let s = (range.start as usize).min(self.data.len());
        let e = (range.end as usize).min(self.data.len());
        Ok(Bytes::copy_from_slice(&self.data[s..e]))
    }

    async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> fira_types::Result<()> {
        Err(FiraError::unsupported("read-only"))
    }

    async fn create_dir_all(&self, _path: &VfsPath) -> fira_types::Result<()> {
        Err(FiraError::unsupported("read-only"))
    }
}

#[tokio::test]
async fn disk_cache_cross_session_hit_for_vfs_and_http_without_refetching_l3() {
    let dir = std::env::temp_dir().join(format!("fira_disk_cross_{}", uuid::Uuid::new_v4()));
    let cache_dir = dir.join("playback_cache");
    let size = (DISK_BLOCK_SIZE as usize) * 2;
    let payload: Arc<Vec<u8>> = Arc::new((0..size).map(|i| ((i * 31) % 251) as u8).collect());
    let vfs_reads = Arc::new(AtomicUsize::new(0));
    let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
        data: Arc::clone(&payload),
        reads: Arc::clone(&vfs_reads),
        delay: Duration::ZERO,
    });
    let vfs_key = "vfs:s1:/movies/cross.mkv:2097152:100".to_string();

    // Session 1: populate block 0 in L2 disk cache via VFS.
    let proxy1 = LoopbackStreamProxy::start_with_cache_dir(cache_dir.clone())
        .await
        .unwrap();
    let url1 = proxy1
        .register_video_cached(
            Arc::clone(&vfs),
            VfsPath::parse("cross.mkv").unwrap(),
            Some(size as u64),
            Some(vfs_key.clone()),
        )
        .await
        .unwrap();
    let client = reqwest::Client::new();
    let resp1 = client
        .get(&url1)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(resp1.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        resp1.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    // Give lookahead prefetch a brief moment to settle, then shut down session 1.
    tokio::time::sleep(Duration::from_millis(120)).await;
    let reads_after_s1 = vfs_reads.load(Ordering::SeqCst);
    assert!(reads_after_s1 >= 1);
    drop(proxy1);

    // Session 2: brand new proxy instance + brand new token, same stable cache_key.
    let proxy2 = LoopbackStreamProxy::start_with_cache_dir(cache_dir.clone())
        .await
        .unwrap();
    let url2 = proxy2
        .register_video_cached(
            Arc::clone(&vfs),
            VfsPath::parse("cross.mkv").unwrap(),
            Some(size as u64),
            Some(vfs_key),
        )
        .await
        .unwrap();
    let resp2 = client
        .get(&url2)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(resp2.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        resp2.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    assert_eq!(
        vfs_reads.load(Ordering::SeqCst),
        reads_after_s1,
        "session 2 must hit L2 disk cache without calling VFS"
    );
    assert!(proxy2.disk_cache_stats().disk_hits >= 1);

    // Corrupt block 0 on disk and cold-clear L1 -> L2 detects hash64 mismatch, auto-evicts, & falls back to L3.
    let key_hash = disk_cache::hash_cache_key("vfs:s1:/movies/cross.mkv:2097152:100");
    let blk0_path = cache_dir.join(&key_hash).join("b_00000000.blk");
    let mut raw = std::fs::read(&blk0_path).unwrap();
    raw[24 + 7] ^= 0xFF;
    std::fs::write(&blk0_path, raw).unwrap();
    proxy2.state.block_cache.invalidate_all();
    proxy2.state.block_cache.run_pending_tasks();
    let url3 = proxy2
        .register_video_cached(
            Arc::clone(&vfs),
            VfsPath::parse("cross.mkv").unwrap(),
            Some(size as u64),
            Some("vfs:s1:/movies/cross.mkv:2097152:100".to_string()),
        )
        .await
        .unwrap();
    let resp3 = client
        .get(&url3)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(resp3.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        resp3.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    assert!(proxy2.disk_cache_stats().integrity_failures >= 1);
    assert!(vfs_reads.load(Ordering::SeqCst) > reads_after_s1);

    // Also verify HTTP upstream cross-session L2 hit and size==0 / HLS bypass.
    let http_hits = Arc::new(AtomicUsize::new(0));
    let up_payload = Arc::clone(&payload);
    let up_hits = Arc::clone(&http_hits);
    let app = Router::new().route(
        "/video.mkv",
        get(move |headers: HeaderMap| {
            let p = Arc::clone(&up_payload);
            let h = Arc::clone(&up_hits);
            async move {
                h.fetch_add(1, Ordering::SeqCst);
                let total = p.len() as u64;
                if let Some((s, e)) = headers
                    .get(header::RANGE)
                    .and_then(|v| v.to_str().ok())
                    .and_then(|r| parse_byte_range(r, total))
                {
                    let slice = p[s as usize..=e as usize].to_vec();
                    let len = slice.len();
                    let mut resp = (StatusCode::PARTIAL_CONTENT, Body::from(slice)).into_response();
                    resp.headers_mut().insert(
                        header::CONTENT_RANGE,
                        HeaderValue::from_str(&format!("bytes {s}-{e}/{total}")).unwrap(),
                    );
                    resp.headers_mut().insert(
                        header::CONTENT_LENGTH,
                        HeaderValue::from_str(&len.to_string()).unwrap(),
                    );
                    return resp;
                }
                (StatusCode::OK, Body::from(p.as_ref().clone())).into_response()
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let up_addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });
    let up_url = format!("http://127.0.0.1:{}/video.mkv", up_addr.port());
    let srv_key = "srv:s2:item1:ms1:2097152".to_string();

    let hu1 = proxy2
        .register_upstream_video_with_tls_cached(
            up_url.clone(),
            vec![],
            Some(size as u64),
            Some("video.mkv".to_string()),
            false,
            Some(srv_key.clone()),
        )
        .await
        .unwrap();
    let hr1 = client
        .get(&hu1)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(hr1.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        hr1.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    tokio::time::sleep(Duration::from_millis(120)).await;
    let http_after_s1 = http_hits.load(Ordering::SeqCst);
    assert!(http_after_s1 >= 1);
    drop(proxy2);

    let proxy3 = LoopbackStreamProxy::start_with_cache_dir(cache_dir.clone())
        .await
        .unwrap();
    let hu2 = proxy3
        .register_upstream_video_with_tls_cached(
            up_url.clone(),
            vec![],
            Some(size as u64),
            Some("video.mkv".to_string()),
            false,
            Some(srv_key),
        )
        .await
        .unwrap();
    let hr2 = client
        .get(&hu2)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(hr2.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        hr2.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    assert_eq!(http_hits.load(Ordering::SeqCst), http_after_s1);

    // Registering with cache_key: None (e.g. .strm / live) or HLS must never create new disk cache entries.
    let entries_before = proxy3.disk_cache_stats().entry_count;
    let live_url = proxy3
        .register_upstream_video_with_tls_cached(
            up_url,
            vec![],
            Some(size as u64),
            Some("strm.mkv".to_string()),
            false,
            None,
        )
        .await
        .unwrap();
    let lr = client
        .get(&live_url)
        .header(header::RANGE, "bytes=0-1023")
        .send()
        .await
        .unwrap();
    assert_eq!(lr.status(), StatusCode::PARTIAL_CONTENT);
    let _ = lr.bytes().await.unwrap();
    assert_eq!(proxy3.disk_cache_stats().entry_count, entries_before);

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn disk_cache_metered_cap_halts_prefetch_while_direct_reads_succeed() {
    let dir = std::env::temp_dir().join(format!("fira_disk_metered_{}", uuid::Uuid::new_v4()));
    let cache_dir = dir.join("playback_cache");
    let blocks = 6usize;
    let size = (DISK_BLOCK_SIZE as usize) * blocks;
    let payload: Arc<Vec<u8>> = Arc::new((0..size).map(|i| (i % 253) as u8).collect());
    let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
        data: Arc::clone(&payload),
        reads: Arc::new(AtomicUsize::new(0)),
        delay: Duration::ZERO,
    });

    let proxy = LoopbackStreamProxy::start_with_cache_dir(cache_dir)
        .await
        .unwrap();
    let patch = DiskCacheConfigPatch {
        cellular_cap_bytes: Some(DISK_BLOCK_SIZE * 2),
        metered_active: Some(true),
        reset_metered_counters: Some(true),
        ..Default::default()
    };
    proxy.apply_disk_cache_config(&patch).await;

    let url = proxy
        .register_video_cached(
            vfs,
            VfsPath::parse("metered.mkv").unwrap(),
            Some(size as u64),
            Some("vfs:s9:/metered.mkv:6291456:1".to_string()),
        )
        .await
        .unwrap();

    let client = reqwest::Client::new();
    // On-demand read of block 0 succeeds and triggers lookahead prefetch capped at 2 MiB (blocks 1 & 2).
    let r0 = client
        .get(&url)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(r0.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        r0.bytes().await.unwrap().as_ref(),
        &payload[..DISK_BLOCK_SIZE as usize]
    );
    tokio::time::sleep(Duration::from_millis(200)).await;

    let stats = proxy.disk_cache_stats();
    assert!(stats.cellular_cap_reached);
    assert_eq!(stats.metered_prefetch_bytes_used, DISK_BLOCK_SIZE * 2);
    assert_eq!(stats.metered_direct_bytes_used, DISK_BLOCK_SIZE);
    assert_eq!(proxy.disk_cache().unwrap().effective_pipeline_depth(4), 1);

    // On-demand read of block 5 (beyond prefetch cap) still succeeds seamlessly.
    let s5 = (DISK_BLOCK_SIZE as usize) * 5;
    let r5 = client
        .get(&url)
        .header(header::RANGE, format!("bytes={s5}-{}", size - 1))
        .send()
        .await
        .unwrap();
    assert_eq!(r5.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(r5.bytes().await.unwrap().as_ref(), &payload[s5..size]);
    assert_eq!(
        proxy.disk_cache_stats().metered_direct_bytes_used,
        DISK_BLOCK_SIZE * 2
    );

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn disk_cache_singleflight_deduplicates_concurrent_l3_fetches() {
    let dir = std::env::temp_dir().join(format!("fira_disk_sf_{}", uuid::Uuid::new_v4()));
    let cache_dir = dir.join("playback_cache");
    let size = DISK_BLOCK_SIZE as usize;
    let payload: Arc<Vec<u8>> = Arc::new((0..size).map(|i| (i % 199) as u8).collect());
    let reads = Arc::new(AtomicUsize::new(0));
    let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
        data: Arc::clone(&payload),
        reads: Arc::clone(&reads),
        delay: Duration::from_millis(80),
    });

    let proxy = LoopbackStreamProxy::start_with_cache_dir(cache_dir)
        .await
        .unwrap();
    let url = proxy
        .register_video_cached(
            vfs,
            VfsPath::parse("sf.mkv").unwrap(),
            Some(size as u64),
            Some("vfs:s3:/sf.mkv:1048576:1".to_string()),
        )
        .await
        .unwrap();

    let client = reqwest::Client::new();
    let (a, b) = tokio::join!(
        async {
            client
                .get(&url)
                .header(header::RANGE, "bytes=0-1048575")
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
        },
        async {
            client
                .get(&url)
                .header(header::RANGE, "bytes=0-1048575")
                .send()
                .await
                .unwrap()
                .bytes()
                .await
                .unwrap()
        },
    );
    assert_eq!(a.as_ref(), payload.as_slice());
    assert_eq!(b.as_ref(), payload.as_slice());
    assert_eq!(
        reads.load(Ordering::SeqCst),
        1,
        "singleflight must coalesce concurrent misses for the same block"
    );

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn http_disk_cache_bounds_oversized_200_ok_response_to_single_block() {
    let dir = std::env::temp_dir().join(format!("fira_disk_oom_{}", uuid::Uuid::new_v4()));
    let cache_dir = dir.join("playback_cache");
    let total_size = (DISK_BLOCK_SIZE as usize) * 3;
    let payload: Arc<Vec<u8>> = Arc::new((0..total_size).map(|i| (i % 239) as u8).collect());
    let up_payload = Arc::clone(&payload);
    // Upstream ignores Range header and replies 200 OK with full 3 MiB streamed body.
    let app = Router::new().route(
        "/ignore_range.mkv",
        get(move || {
            let p = Arc::clone(&up_payload);
            async move {
                let chunks = (0..3).map(move |i| {
                    let s = i * (DISK_BLOCK_SIZE as usize);
                    let e = s + (DISK_BLOCK_SIZE as usize);
                    Ok::<_, std::io::Error>(Bytes::copy_from_slice(&p[s..e]))
                });
                (
                    StatusCode::OK,
                    Body::from_stream(futures_util::stream::iter(chunks)),
                )
                    .into_response()
            }
        }),
    );
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let up_addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let proxy = LoopbackStreamProxy::start_with_cache_dir(cache_dir)
        .await
        .unwrap();
    let url = proxy
        .register_upstream_video_with_tls_cached(
            format!("http://127.0.0.1:{}/ignore_range.mkv", up_addr.port()),
            vec![],
            Some(total_size as u64),
            Some("ignore_range.mkv".to_string()),
            false,
            Some("srv:s7:oom:m1:3145728".to_string()),
        )
        .await
        .unwrap();

    let resp = reqwest::Client::new()
        .get(&url)
        .header(header::RANGE, "bytes=0-1048575")
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
    let body = resp.bytes().await.unwrap();
    assert_eq!(body.len(), DISK_BLOCK_SIZE as usize);
    assert_eq!(&body[..], &payload[..DISK_BLOCK_SIZE as usize]);
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn open_ended_range_triggers_lookahead_and_enforces_metered_cap() {
    let dir = std::env::temp_dir().join(format!("fira_disk_open_ended_{}", uuid::Uuid::new_v4()));
    let cache_dir = dir.join("playback_cache");
    let total_size = (DISK_BLOCK_SIZE as usize) * 5;
    let payload: Arc<Vec<u8>> = Arc::new((0..total_size).map(|i| (i % 227) as u8).collect());
    let vfs: Arc<dyn Vfs> = Arc::new(CountingMemoryVfs {
        data: Arc::clone(&payload),
        reads: Arc::new(AtomicUsize::new(0)),
        delay: Duration::from_millis(20),
    });

    let proxy = LoopbackStreamProxy::start_with_cache_dir(cache_dir)
        .await
        .unwrap();
    proxy
        .apply_disk_cache_config(&DiskCacheConfigPatch {
            cellular_cap_bytes: Some(DISK_BLOCK_SIZE * 2),
            metered_active: Some(true),
            reset_metered_counters: Some(true),
            ..Default::default()
        })
        .await;

    let url = proxy
        .register_video_cached(
            vfs,
            VfsPath::parse("open.mkv").unwrap(),
            Some(total_size as u64),
            Some("vfs:s8:/open.mkv:5242880:1".to_string()),
        )
        .await
        .unwrap();

    // Open-ended Range: bytes=0- (libmpv's primary request pattern).
    let resp = reqwest::Client::new()
        .get(&url)
        .header(header::RANGE, "bytes=0-")
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::PARTIAL_CONTENT);
    let body = resp.bytes().await.unwrap();
    assert_eq!(body.len(), total_size);
    assert_eq!(&body[..], payload.as_slice());

    tokio::time::sleep(Duration::from_millis(120)).await;
    let stats = proxy.disk_cache_stats();
    assert!(
        stats.metered_prefetch_bytes_used > 0,
        "open-ended Range: bytes=0- must trigger lookahead prefetch"
    );
    assert!(
        stats.metered_prefetch_bytes_used <= DISK_BLOCK_SIZE * 2,
        "lookahead prefetch must never exceed cellular cap"
    );
    let _ = std::fs::remove_dir_all(&dir);
}
