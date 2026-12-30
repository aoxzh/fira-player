// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HTTP integration tests for `fira-node` APIs, Bearer auth, `HttpSyncChannel`, and HLS transcode.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use axum::body::Body;
use axum::http::{header, Method, Request, StatusCode};
use fira_library::{CreditInput, CreditRole, IntroSegmentInput, ManualMetadataOverride};
use fira_node::config::NodeConfig;
use fira_node::syncplay::{SyncPlayServerMessage, ROOM_CODE_LEN};
use fira_node::transcode::HwAccelKind;
use fira_node::{init_app_with_mode, run_healthcheck};
use fira_scanner::intro_detect::IntroSegmentKind;
use fira_sync::{EntityKind, HlcClock, HttpSyncChannel, SyncChannel, SyncOp};
use fira_types::{ErrorCode, MediaItemId};
use futures_util::{SinkExt, StreamExt};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::Message as WsMsg;
use tower::ServiceExt;

fn temp_workspace(label: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "fira_node_it_{label}_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn test_config(data_dir: PathBuf, media_dirs: Vec<PathBuf>, token: Option<&str>) -> NodeConfig {
    NodeConfig {
        bind: "127.0.0.1:0".parse().unwrap(),
        data_dir,
        media_dirs,
        token: token.map(str::to_string),
        ffmpeg_path: "ffmpeg".to_string(),
        hwaccel: HwAccelKind::None,
        scan_interval_secs: 0,
        transcode_idle_secs: 300,
        transcode_max_sessions: 4,
        auto_enrich: false,
        enrich_batch_limit: 10,
        auto_trickplay: false,
        trickplay_interval_secs: 10,
        trickplay_width: 320,
        tmdb_api_key: None,
        bangumi_token: None,
    }
}

async fn read_json(resp: axum::response::Response) -> Value {
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    serde_json::from_slice(&bytes).unwrap()
}

#[tokio::test]
async fn healthz_exempt_and_bearer_auth_enforced() {
    let root = temp_workspace("auth");
    let cfg = test_config(root.join("data"), vec![], Some("top-secret-token-42"));
    let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

    // /healthz succeeds without Authorization header.
    let resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/healthz")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let body = read_json(resp).await;
    assert_eq!(body["status"], "ok");
    assert_eq!(body["service"], "fira-node");

    // Protected route without header -> 401.
    let resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/info")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);

    // Protected route with wrong token -> 401.
    let resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/info")
                .header(header::AUTHORIZATION, "Bearer wrong-token")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);

    // Protected route with valid Bearer token -> 200.
    let resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/info")
                .header(header::AUTHORIZATION, "Bearer top-secret-token-42")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(resp.status(), StatusCode::OK);
    let info = read_json(resp).await;
    assert_eq!(info["service"], "fira-node");
    assert_eq!(info["auth_enabled"], true);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn http_sync_channel_wire_compatible_roundtrip() {
    let root = temp_workspace("sync_http");
    let token = "sync-hub-token-999";
    let cfg = test_config(root.join("data"), vec![], Some(token));
    let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, router).await;
    });

    // Verify built-in healthcheck works against live server.
    run_healthcheck(addr).await.unwrap();

    let base_url = format!("http://{addr}");

    // Bad token returns ErrorCode::Auth through HttpSyncChannel.
    let bad_client = HttpSyncChannel::new(&base_url, "bad-token", "dev-a").unwrap();
    let bad_err = bad_client.pull(&[]).await.unwrap_err();
    assert_eq!(bad_err.code, ErrorCode::Auth);

    // Valid clients for dev-a and dev-b.
    let ch_a = HttpSyncChannel::new(&base_url, token, "dev-a").unwrap();
    let ch_b = HttpSyncChannel::new(&base_url, token, "dev-b").unwrap();

    let mut clock_a = HlcClock::new("dev-a");
    let h1 = clock_a.tick(10_000);
    let h2 = clock_a.tick(20_000);
    let op1 = SyncOp {
        hlc: h1.clone(),
        entity: EntityKind::WatchProgress,
        entity_id: "tmdb:movie:157336".into(),
        field: "position_ms".into(),
        value: Some(json!(1_234_000)),
    };
    let op2 = SyncOp {
        hlc: h2.clone(),
        entity: EntityKind::Setting,
        entity_id: "player.hwdec".into(),
        field: "value".into(),
        value: Some(json!("auto-safe")),
    };

    ch_a.push(&[op1.clone(), op2.clone()]).await.unwrap();

    // dev-a should not receive its own ops back.
    assert!(ch_a.pull(&[]).await.unwrap().is_empty());

    // dev-b pulls all ops from dev-a.
    let pulled = ch_b.pull(&[]).await.unwrap();
    assert_eq!(pulled, vec![op1.clone(), op2.clone()]);

    // dev-a pushes a third op; dev-b pulls incrementally with cursor h2.
    let h3 = clock_a.tick(30_000);
    let op3 = SyncOp {
        hlc: h3,
        entity: EntityKind::WatchProgress,
        entity_id: "tmdb:movie:157336".into(),
        field: "is_watched".into(),
        value: Some(json!(true)),
    };
    ch_a.push(std::slice::from_ref(&op3)).await.unwrap();

    let delta = ch_b.pull(&[("dev-a".into(), h2)]).await.unwrap();
    assert_eq!(delta, vec![op3]);

    server.abort();
    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn scan_library_summary_items_and_hls_transcode_routes() {
    let root = temp_workspace("media_and_hls");
    let media_dir = root.join("media");
    let outside_dir = root.join("outside");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&outside_dir).unwrap();

    let movie_path = media_dir.join("Interstellar (2014).mkv");
    let outside_file = outside_dir.join("private.mkv");
    std::fs::write(&movie_path, b"not-a-real-mkv-header").unwrap();
    std::fs::write(&outside_file, b"outside").unwrap();

    let cfg = test_config(
        root.join("data"),
        vec![media_dir.clone()],
        Some("node-token"),
    );
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = "Bearer node-token";

    // Trigger scan (probe_headers=false so synthetic test file ingests fast).
    let scan_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/scan")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"probe_headers":false}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(scan_resp.status(), StatusCode::OK);
    let scan_body = read_json(scan_resp).await;
    assert_eq!(scan_body["executed"], true);
    assert_eq!(scan_body["sources_scanned"], 1);
    assert_eq!(scan_body["added"], 1);

    // Library summary reflects ingested movie.
    let summary_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/summary")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(summary_resp.status(), StatusCode::OK);
    let summary = read_json(summary_resp).await;
    assert_eq!(summary["total_movies"], 1);
    assert_eq!(summary["sources_count"], 1);

    // Library health report endpoint returns structured LIB-10 report.
    let health_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/health?limit=50")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(health_resp.status(), StatusCode::OK);
    let health_report = read_json(health_resp).await;
    assert_eq!(health_report["summary"]["total_items"], 1);
    assert_eq!(health_report["summary"]["missing_file_count"], 0);
    assert_eq!(health_report["summary"]["optical_disc_count"], 0);
    assert!(health_report["optical_discs"].is_array());

    // Items endpoint returns the scanned item.
    let items_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/items?kind=movie&limit=10")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(items_resp.status(), StatusCode::OK);
    let items = read_json(items_resp).await;
    assert_eq!(items["count"], 1);
    assert_eq!(items["items"][0]["title"], "Interstellar");

    // Creating a transcode session for an outside file is rejected (403).
    let bad_path_req = json!({
        "file_path": outside_file.to_string_lossy(),
        "quality": "720p"
    });
    let bad_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(bad_path_req.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bad_resp.status(), StatusCode::FORBIDDEN);

    // Creating a transcode session for an allowed media file succeeds (201).
    let ok_req = json!({
        "file_path": movie_path.to_string_lossy(),
        "quality": "1080p",
        "start_secs": 30.0
    });
    let create_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(ok_req.to_string()))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(create_resp.status(), StatusCode::CREATED);
    let created = read_json(create_resp).await;
    let session_id = created["session_id"].as_str().unwrap().to_string();

    // Fetch master.m3u8.
    let master_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{session_id}/master.m3u8"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(master_resp.status(), StatusCode::OK);
    assert_eq!(
        master_resp.headers().get(header::CONTENT_TYPE).unwrap(),
        "application/vnd.apple.mpegurl"
    );
    let master_bytes = master_resp.into_body().collect().await.unwrap().to_bytes();
    let master_text = String::from_utf8(master_bytes.to_vec()).unwrap();
    assert!(master_text.contains("#EXTM3U"));
    assert!(master_text.contains("1920x1080"));

    // Write a simulated HLS segment and serve it.
    let seg_path = state
        .config
        .data_dir
        .join("transcode")
        .join(&session_id)
        .join("seg_00000.ts");
    std::fs::write(&seg_path, b"fake-mpegts-payload").unwrap();

    let seg_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{session_id}/seg_00000.ts"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(seg_resp.status(), StatusCode::OK);
    assert_eq!(
        seg_resp.headers().get(header::CONTENT_TYPE).unwrap(),
        "video/mp2t"
    );
    let seg_bytes = seg_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&seg_bytes[..], b"fake-mpegts-payload");

    // Disallowed segment filename rejected.
    let bad_seg_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{session_id}/secret.txt"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bad_seg_resp.status(), StatusCode::BAD_REQUEST);

    // Delete session -> 204, then subsequent master.m3u8 -> 404.
    let del_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::DELETE)
                .uri(format!("/api/v1/transcode/{session_id}"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(del_resp.status(), StatusCode::NO_CONTENT);

    let gone_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{session_id}/master.m3u8"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(gone_resp.status(), StatusCode::NOT_FOUND);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn genres_people_versions_and_intro_segments_endpoints() {
    let root = temp_workspace("catalog_rich_api");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    let movie_path = media_dir.join("Dune (2021).mkv");
    std::fs::write(&movie_path, b"synthetic-video").unwrap();

    let cfg = test_config(root.join("data"), vec![media_dir], Some("rich-token"));
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = "Bearer rich-token";

    // Scan local movie into library.
    let scan_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/scan")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"probe_headers":false}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(scan_resp.status(), StatusCode::OK);

    let items = state.core.library().list_media(None, 10, 0).await.unwrap();
    assert_eq!(items.len(), 1);
    let item_id = items[0].id;
    let item_uid = items[0].uid.0.clone();

    // Seed genres, cast/crew credits, and intro/outro skip segments.
    state
        .core
        .library()
        .upsert_item_genres(item_id, vec!["Sci-Fi".into(), "Adventure".into()])
        .await
        .unwrap();
    state
        .core
        .library()
        .upsert_item_credits(
            item_id,
            vec![CreditInput {
                name: "Denis Villeneuve".into(),
                original_name: None,
                tmdb_id: Some(137427),
                biography: Some("Canadian filmmaker.".into()),
                profile_image_path: None,
                role: CreditRole::Director,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .unwrap();
    let credits = state
        .core
        .library()
        .list_item_credits(item_id)
        .await
        .unwrap();
    assert_eq!(credits.len(), 1);
    let person_id = credits[0].person_id;

    state
        .core
        .library()
        .upsert_intro_segment(IntroSegmentInput {
            item_stable_id: item_uid.clone(),
            kind: IntroSegmentKind::Intro,
            start_ms: 10_000,
            end_ms: 95_000,
            source: "chapter".into(),
            confidence: 0.9,
        })
        .await
        .unwrap();
    state
        .core
        .library()
        .upsert_intro_segment(IntroSegmentInput {
            item_stable_id: item_uid.clone(),
            kind: IntroSegmentKind::Intro,
            start_ms: 12_000,
            end_ms: 92_000,
            source: "manual".into(),
            confidence: 1.0,
        })
        .await
        .unwrap();

    // GET /api/v1/genres
    let genres_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/genres")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(genres_resp.status(), StatusCode::OK);
    let genres_json = read_json(genres_resp).await;
    assert_eq!(genres_json["count"], 2);

    // GET /api/v1/people/{id}
    let person_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/people/{person_id}"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(person_resp.status(), StatusCode::OK);
    let person_json = read_json(person_resp).await;
    assert_eq!(person_json["name"], "Denis Villeneuve");
    assert_eq!(person_json["credits"].as_array().unwrap().len(), 1);

    // Missing person -> 404.
    let missing_person = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/people/999999")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_person.status(), StatusCode::NOT_FOUND);

    // GET /api/v1/items/{id}/versions
    let versions_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/versions", item_id.0))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(versions_resp.status(), StatusCode::OK);
    let versions_json = read_json(versions_resp).await;
    assert_eq!(versions_json["item_id"], item_id.0);
    assert_eq!(versions_json["count"], 1);
    assert_eq!(versions_json["versions"][0]["is_local"], true);

    // GET /api/v1/items/{id}/intro-segments (manual wins over chapter for same kind)
    let intro_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/intro-segments", item_id.0))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(intro_resp.status(), StatusCode::OK);
    let intro_json = read_json(intro_resp).await;
    assert_eq!(intro_json["item_stable_id"], item_uid);
    assert_eq!(intro_json["count"], 1);
    assert_eq!(intro_json["segments"][0]["source"], "manual");
    assert_eq!(intro_json["segments"][0]["start_ms"], 12_000);

    // Nonexistent item -> 404 on versions and intro-segments.
    let missing_id = MediaItemId(999_999);
    let missing_versions = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/versions", missing_id.0))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_versions.status(), StatusCode::NOT_FOUND);

    let _ = std::fs::remove_dir_all(&root);
}

async fn next_syncplay_msg<S>(stream: &mut S) -> SyncPlayServerMessage
where
    S: StreamExt<Item = Result<WsMsg, tokio_tungstenite::tungstenite::Error>> + Unpin,
{
    let frame = tokio::time::timeout(Duration::from_secs(5), stream.next())
        .await
        .expect("timed out waiting for SyncPlay WS frame")
        .expect("WebSocket stream closed unexpectedly")
        .expect("WebSocket read error");
    match frame {
        WsMsg::Text(text) => serde_json::from_str(text.as_str()).expect("valid SyncPlay JSON"),
        other => panic!("expected text WS frame, got {other:?}"),
    }
}

async fn recv_until<S, F>(stream: &mut S, mut pred: F) -> SyncPlayServerMessage
where
    S: StreamExt<Item = Result<WsMsg, tokio_tungstenite::tungstenite::Error>> + Unpin,
    F: FnMut(&SyncPlayServerMessage) -> bool,
{
    for _ in 0..12 {
        let msg = next_syncplay_msg(stream).await;
        if pred(&msg) {
            return msg;
        }
    }
    panic!("did not receive expected SyncPlay message within 12 frames");
}

#[tokio::test]
async fn syncplay_two_client_room_play_seek_host_handoff_and_cleanup() {
    let root = temp_workspace("syncplay_ws");
    let token = "syncplay-secret-token";
    let cfg = test_config(root.join("data"), vec![], Some(token));
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = format!("Bearer {token}");

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_router = router.clone();
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, server_router).await;
    });

    // 1. Create room via POST /api/syncplay/v1/rooms
    let create_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/syncplay/v1/rooms")
                .header(header::AUTHORIZATION, &auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({
                        "media_id": "anime:frieren:ep1",
                        "title": "Episode 1 — Journey's End"
                    })
                    .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(create_resp.status(), StatusCode::CREATED);
    let created = read_json(create_resp).await;
    let code = created["room_code"].as_str().unwrap().to_string();
    assert_eq!(code.len(), ROOM_CODE_LEN);
    assert!(code.bytes().all(|b| b.is_ascii_uppercase()));
    assert_eq!(created["media_id"], "anime:frieren:ep1");
    assert_eq!(created["title"], "Episode 1 — Journey's End");
    assert_eq!(created["ws_path"], format!("/api/syncplay/v1/ws/{code}"));

    // Invalid room code -> 400; missing room -> 404.
    let bad_code = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/syncplay/v1/rooms/BAD")
                .header(header::AUTHORIZATION, &auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bad_code.status(), StatusCode::BAD_REQUEST);

    let missing_room = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/syncplay/v1/rooms/ZZZZZZ")
                .header(header::AUTHORIZATION, &auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_room.status(), StatusCode::NOT_FOUND);

    // 2. Client A (Alice) connects with Bearer Authorization header.
    let mut req_a = format!("ws://{addr}/api/syncplay/v1/ws/{code}?client_id=alice&name=Alice")
        .into_client_request()
        .unwrap();
    req_a
        .headers_mut()
        .insert(header::AUTHORIZATION, auth_header.parse().unwrap());
    let (mut ws_a, _) = tokio_tungstenite::connect_async(req_a).await.unwrap();

    let sync_a = next_syncplay_msg(&mut ws_a).await;
    match sync_a {
        SyncPlayServerMessage::StateSync {
            room_code,
            host_client_id,
            participant_count,
            server_time_ms,
            ..
        } => {
            assert_eq!(room_code, code);
            assert_eq!(host_client_id.as_deref(), Some("alice"));
            assert_eq!(participant_count, 1);
            assert!(server_time_ms > 0);
        }
        other => panic!("expected initial StateSync for alice, got {other:?}"),
    }

    // 3. Client B (Bob) connects using `?token=` query fallback.
    let url_b =
        format!("ws://{addr}/api/syncplay/v1/ws/{code}?client_id=bob&name=Bob&token={token}");
    let (mut ws_b, _) = tokio_tungstenite::connect_async(&url_b).await.unwrap();

    let sync_b = next_syncplay_msg(&mut ws_b).await;
    match sync_b {
        SyncPlayServerMessage::StateSync {
            host_client_id,
            participant_count,
            ..
        } => {
            assert_eq!(host_client_id.as_deref(), Some("alice"));
            assert_eq!(participant_count, 2);
        }
        other => panic!("expected initial StateSync for bob, got {other:?}"),
    }

    // Alice observes Bob joining.
    let join_for_a = recv_until(
        &mut ws_a,
        |m| matches!(m, SyncPlayServerMessage::Join { client_id, .. } if client_id == "bob"),
    )
    .await;
    if let SyncPlayServerMessage::Join {
        participant_count,
        is_host,
        ..
    } = join_for_a
    {
        assert_eq!(participant_count, 2);
        assert!(!is_host);
    }

    // GET /api/syncplay/v1/rooms/{code} reports 2 participants.
    let info_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/syncplay/v1/rooms/{code}"))
                .header(header::AUTHORIZATION, &auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(info_resp.status(), StatusCode::OK);
    let info = read_json(info_resp).await;
    assert_eq!(info["participant_count"], 2);
    assert_eq!(info["host_client_id"], "alice");

    // 4. Play -> Seek -> Buffering -> Pause -> Heartbeat -> ChangeMedia sync.
    ws_a.send(WsMsg::Text(
        json!({"type": "Play", "position_ms": 15_000, "playback_rate": 1.0})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let play_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Play { .. })
    })
    .await;
    match play_b {
        SyncPlayServerMessage::Play {
            client_id,
            position_ms,
            playback_rate,
            server_time_ms,
        } => {
            assert_eq!(client_id, "alice");
            assert_eq!(position_ms, 15_000);
            assert!((playback_rate - 1.0).abs() < f64::EPSILON);
            assert!(server_time_ms > 0);
        }
        _ => unreachable!(),
    }

    ws_a.send(WsMsg::Text(
        json!({"type": "Seek", "position_ms": 42_000})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let seek_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Seek { .. })
    })
    .await;
    assert!(matches!(
        seek_b,
        SyncPlayServerMessage::Seek {
            position_ms: 42_000,
            ..
        }
    ));

    ws_a.send(WsMsg::Text(
        json!({"type": "Buffering", "buffering": true})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let buf_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Buffering { .. })
    })
    .await;
    assert!(matches!(
        buf_b,
        SyncPlayServerMessage::Buffering {
            buffering: true,
            ..
        }
    ));

    ws_a.send(WsMsg::Text(
        json!({"type": "Pause", "position_ms": 42_500})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let pause_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Pause { .. })
    })
    .await;
    assert!(matches!(
        pause_b,
        SyncPlayServerMessage::Pause {
            position_ms: 42_500,
            ..
        }
    ));

    ws_b.send(WsMsg::Text(
        json!({
            "type": "Heartbeat",
            "position_ms": 42_100,
            "playing": false,
            "client_time_ms": 999_001
        })
        .to_string()
        .into(),
    ))
    .await
    .unwrap();
    let hb_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Heartbeat { .. })
    })
    .await;
    match hb_b {
        SyncPlayServerMessage::Heartbeat {
            position_ms,
            playing,
            client_time_ms,
            server_time_ms,
            ..
        } => {
            assert_eq!(position_ms, 42_500);
            assert!(!playing);
            assert_eq!(client_time_ms, Some(999_001));
            assert!(server_time_ms > 0);
        }
        _ => unreachable!(),
    }

    ws_a.send(WsMsg::Text(
        json!({"type": "ChangeMedia", "media_id": "anime:frieren:ep2", "title": "Episode 2"})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let cm_b = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::ChangeMedia { .. })
    })
    .await;
    match cm_b {
        SyncPlayServerMessage::ChangeMedia {
            media_id, title, ..
        } => {
            assert_eq!(media_id, "anime:frieren:ep2");
            assert_eq!(title, "Episode 2");
        }
        _ => unreachable!(),
    }

    // 5. Automatic host handoff when Alice disconnects.
    let _ = ws_a.close(None).await;
    drop(ws_a);

    let leave_b = recv_until(
        &mut ws_b,
        |m| matches!(m, SyncPlayServerMessage::Leave { client_id, .. } if client_id == "alice"),
    )
    .await;
    match leave_b {
        SyncPlayServerMessage::Leave {
            new_host_client_id,
            participant_count,
            ..
        } => {
            assert_eq!(new_host_client_id.as_deref(), Some("bob"));
            assert_eq!(participant_count, 1);
        }
        _ => unreachable!(),
    }

    let handoff_sync = recv_until(&mut ws_b, |m| {
        matches!(
            m,
            SyncPlayServerMessage::StateSync {
                host_client_id: Some(ref h),
                participant_count: 1,
                ..
            } if h == "bob"
        )
    })
    .await;
    assert!(matches!(
        handoff_sync,
        SyncPlayServerMessage::StateSync { .. }
    ));

    // 6. Bob disconnects & idle room reaper cleans up empty room.
    let _ = ws_b.close(None).await;
    drop(ws_b);

    for _ in 0..20 {
        if let Some(info) = state.syncplay.get_room(&code).await {
            if info.participant_count == 0 {
                break;
            }
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    let empty_info = state.syncplay.get_room(&code).await.unwrap();
    assert_eq!(empty_info.participant_count, 0);
    assert!(empty_info.host_client_id.is_none());

    let reaped = state.syncplay.reap_idle_rooms(Duration::ZERO).await;
    assert_eq!(reaped, 1);
    assert_eq!(state.syncplay.active_room_count().await, 0);

    let after_reap = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/syncplay/v1/rooms/{code}"))
                .header(header::AUTHORIZATION, &auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(after_reap.status(), StatusCode::NOT_FOUND);

    server.abort();
    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn scan_endpoint_honors_on_demand_scan_mode_and_degrades_trickplay_without_ffmpeg() {
    let root = temp_workspace("nod02_src08");
    let media_dir = root.join("media");
    let on_demand_dir = root.join("on_demand");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&on_demand_dir).unwrap();

    std::fs::write(media_dir.join("Arrival (2016).mkv"), b"dummy").unwrap();
    std::fs::write(on_demand_dir.join("CloudOnly (2025).mkv"), b"dummy").unwrap();

    let mut cfg = test_config(
        root.join("data"),
        vec![media_dir.clone()],
        Some("nod02-token"),
    );
    cfg.ffmpeg_path = "/nonexistent/ffmpeg-binary".to_string();
    cfg.auto_trickplay = true;
    cfg.auto_enrich = false;

    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = "Bearer nod02-token";

    // Register a second local source with scan_mode = on_demand.
    let mut od_source = fira_types::SourceConfig {
        id: None,
        kind: fira_types::SourceKind::Local,
        name: "OnDemand Archive".into(),
        addresses: vec![on_demand_dir.to_string_lossy().into_owned()],
        root_path: String::new(),
        credential_ref: None,
        options: Default::default(),
        enabled: true,
        allow_insecure_tls: false,
    };
    od_source.set_scan_mode(fira_types::SourceScanMode::BrowseOnly);
    state.core.add_source(od_source).await.unwrap();

    // Trigger scan via HTTP with trickplay explicitly requested; missing FFmpeg must degrade gracefully.
    let scan_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/scan")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    r#"{"probe_headers":false,"enrich":false,"trickplay":true}"#,
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(scan_resp.status(), StatusCode::OK);
    let body = read_json(scan_resp).await;
    assert_eq!(body["executed"], true);
    assert_eq!(body["sources_scanned"], 1);
    assert_eq!(body["sources_skipped_on_demand"], 1);
    assert_eq!(body["added"], 1);
    assert_eq!(body["trickplay_generated"], 0);
    assert!(body["errors"].as_array().unwrap().is_empty());

    // Only the normal source movie was ingested; the on_demand source was skipped.
    let items_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/items?limit=10")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    let items_json = read_json(items_resp).await;
    assert_eq!(items_json["count"], 1);
    assert_eq!(items_json["items"][0]["title"], "Arrival");

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn profiles_crud_isolated_progress_and_parental_controls_via_http() {
    let root = temp_workspace("nod05_profiles");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(
        media_dir.join("My Neighbor Totoro (1988).mkv"),
        b"totoro-bytes",
    )
    .unwrap();
    std::fs::write(media_dir.join("Alien (1979).mkv"), b"alien-bytes-123456").unwrap();

    let cfg = test_config(
        root.join("data"),
        vec![media_dir.clone()],
        Some("family-token"),
    );
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = "Bearer family-token";

    // Scan both movies.
    let scan_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/scan")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"probe_headers":false}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(scan_resp.status(), StatusCode::OK);

    // Apply parental content ratings via overlay_json.
    let all_items = state.core.library().list_media(None, 20, 0).await.unwrap();
    let totoro = all_items
        .iter()
        .find(|m| m.title.contains("Totoro"))
        .unwrap()
        .clone();
    let alien = all_items
        .iter()
        .find(|m| m.title.contains("Alien"))
        .unwrap()
        .clone();

    state
        .core
        .library()
        .set_manual_metadata_override(
            totoro.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "G"})),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    state
        .core
        .library()
        .set_manual_metadata_override(
            alien.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "R"})),
                ..Default::default()
            },
        )
        .await
        .unwrap();

    // 1. Default Owner profile exists out of the box.
    let list_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/profiles")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(list_resp.status(), StatusCode::OK);
    let profiles_json = read_json(list_resp).await;
    assert_eq!(profiles_json["count"], 1);
    assert_eq!(profiles_json["profiles"][0]["name"], "Owner");
    assert_eq!(profiles_json["profiles"][0]["uid"], "owner");
    assert!(profiles_json["profiles"][0].get("pin_hash").is_none());
    let owner_id = profiles_json["profiles"][0]["id"].as_i64().unwrap();

    // Deleting default Owner is forbidden (400).
    let del_owner = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::DELETE)
                .uri(format!("/api/v1/profiles/{owner_id}"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(del_owner.status(), StatusCode::BAD_REQUEST);

    // 2. Create a Kids profile with PG ceiling and PIN.
    let create_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/profiles")
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({
                        "name": "Kids",
                        "avatar_color": "#2ec4b6",
                        "is_kids": true,
                        "max_rating": "PG",
                        "pin": "4321"
                    })
                    .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(create_resp.status(), StatusCode::CREATED);
    let kids = read_json(create_resp).await;
    assert_eq!(kids["name"], "Kids");
    assert_eq!(kids["avatar_color"], "#2EC4B6");
    assert_eq!(kids["is_kids"], true);
    assert_eq!(kids["max_rating"], "PG");
    assert_eq!(kids["has_pin"], true);
    assert!(kids.get("pin_hash").is_none());
    let kids_id = kids["id"].as_i64().unwrap();

    // Verify PIN endpoint checks salted SHA-256 hash.
    let pin_ok = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{kids_id}/verify-pin"))
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"pin":"4321"}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(pin_ok.status(), StatusCode::OK);
    assert_eq!(read_json(pin_ok).await["valid"], true);

    let pin_bad = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{kids_id}/verify-pin"))
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"pin":"9999"}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(pin_bad.status(), StatusCode::OK);
    assert_eq!(read_json(pin_bad).await["valid"], false);

    // 3. Parental filtering via X-Fira-Profile on GET /api/v1/library/items.
    let owner_catalog = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/items?limit=20")
                .header(header::AUTHORIZATION, auth_header)
                .header("X-Fira-Profile", owner_id.to_string())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(owner_catalog.status(), StatusCode::OK);
    let owner_catalog_json = read_json(owner_catalog).await;
    assert_eq!(owner_catalog_json["count"], 2);
    assert_eq!(owner_catalog_json["profile_id"], owner_id);

    let kids_catalog = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/items?limit=20")
                .header(header::AUTHORIZATION, auth_header)
                .header("X-Fira-Profile", kids_id.to_string())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_catalog.status(), StatusCode::OK);
    let kids_catalog_json = read_json(kids_catalog).await;
    assert_eq!(kids_catalog_json["count"], 1);
    assert_eq!(kids_catalog_json["profile_id"], kids_id);
    assert!(kids_catalog_json["items"][0]["title"]
        .as_str()
        .unwrap()
        .contains("Totoro"));

    // Unknown X-Fira-Profile returns 404 (never silently bypasses parental controls).
    let unknown_prof = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/items")
                .header(header::AUTHORIZATION, auth_header)
                .header("X-Fira-Profile", "nonexistent-profile")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(unknown_prof.status(), StatusCode::NOT_FOUND);

    // 4. Isolated profile watch progress & continue watching.
    let save_owner_prog = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{owner_id}/progress"))
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({
                        "media_uid": alien.uid.0,
                        "position_ms": 420_000,
                        "duration_ms": 7_020_000
                    })
                    .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(save_owner_prog.status(), StatusCode::OK);

    let save_kids_prog = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{kids_id}/progress"))
                .header(header::AUTHORIZATION, auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({
                        "media_uid": totoro.uid.0,
                        "position_ms": 180_000,
                        "duration_ms": 5_160_000
                    })
                    .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(save_kids_prog.status(), StatusCode::OK);

    // GET /api/v1/profiles/{id}/progress returns only that profile's progress.
    let kids_prog_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/profiles/{kids_id}/progress"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_prog_resp.status(), StatusCode::OK);
    let kids_prog_json = read_json(kids_prog_resp).await;
    assert_eq!(kids_prog_json["count"], 1);
    assert_eq!(kids_prog_json["progress"][0]["media_uid"], totoro.uid.0);
    assert_eq!(kids_prog_json["progress"][0]["position_ms"], 180_000);

    // GET /api/v1/library/continue respects X-Fira-Profile isolation.
    let owner_cw = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/continue")
                .header(header::AUTHORIZATION, auth_header)
                .header("X-Fira-Profile", "owner")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(owner_cw.status(), StatusCode::OK);
    let owner_cw_json = read_json(owner_cw).await;
    assert_eq!(owner_cw_json["count"], 1);
    assert_eq!(owner_cw_json["items"][0]["uid"], alien.uid.0);
    assert_eq!(owner_cw_json["items"][0]["position_ms"], 420_000);

    let kids_cw = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/continue")
                .header(header::AUTHORIZATION, auth_header)
                .header("X-Fira-Profile", kids_id.to_string())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_cw.status(), StatusCode::OK);
    let kids_cw_json = read_json(kids_cw).await;
    assert_eq!(kids_cw_json["count"], 1);
    assert_eq!(kids_cw_json["items"][0]["uid"], totoro.uid.0);
    assert_eq!(kids_cw_json["items"][0]["position_ms"], 180_000);

    // Legacy single-user continue watching (no X-Fira-Profile header) stays untouched.
    let legacy_cw = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/library/continue")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(legacy_cw.status(), StatusCode::OK);
    assert_eq!(read_json(legacy_cw).await["count"], 0);

    // 5. Direct stream Range endpoint + Sources list work with Bearer auth.
    let stream_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/stream", alien.id.0))
                .header(header::AUTHORIZATION, auth_header)
                .header(header::RANGE, "bytes=0-4")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(stream_resp.status(), StatusCode::PARTIAL_CONTENT);
    assert_eq!(
        stream_resp.headers().get(header::CONTENT_RANGE).unwrap(),
        "bytes 0-4/18"
    );
    let range_bytes = stream_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&range_bytes[..], b"alien");

    let sources_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/sources")
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(sources_resp.status(), StatusCode::OK);
    assert_eq!(read_json(sources_resp).await["count"], 1);

    // 6. Delete Kids profile returns 204 and removes it cleanly.
    let del_kids = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::DELETE)
                .uri(format!("/api/v1/profiles/{kids_id}"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(del_kids.status(), StatusCode::NO_CONTENT);

    let after_del = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/profiles/{kids_id}/progress"))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(after_del.status(), StatusCode::NOT_FOUND);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn web_ui_root_and_alias_serve_flame_cinema_html_with_security_headers() {
    let root = temp_workspace("nod05_web_ui");
    let cfg = test_config(root.join("data"), vec![], Some("web-ui-secret-token"));
    let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

    for path in ["/", "/web"] {
        // Web UI shell must load even when Bearer auth is enabled so the UI can prompt for a token.
        let resp = router
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(path)
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(
            resp.status(),
            StatusCode::OK,
            "path {path} should return 200"
        );

        let headers = resp.headers();
        assert_eq!(
            headers.get(header::CONTENT_TYPE).unwrap(),
            "text/html; charset=utf-8"
        );
        assert_eq!(
            headers.get(header::X_CONTENT_TYPE_OPTIONS).unwrap(),
            "nosniff"
        );
        assert_eq!(headers.get(header::X_FRAME_OPTIONS).unwrap(), "DENY");
        assert_eq!(headers.get(header::REFERRER_POLICY).unwrap(), "no-referrer");
        let csp = headers
            .get("content-security-policy")
            .unwrap()
            .to_str()
            .unwrap();
        assert!(csp.contains("default-src 'self'"));
        assert!(csp.contains("frame-ancestors 'none'"));
        assert!(csp.contains("object-src 'none'"));

        let body_bytes = resp.into_body().collect().await.unwrap().to_bytes();
        let html = String::from_utf8(body_bytes.to_vec()).unwrap();
        assert!(html.contains("Fira Node"));
        assert!(html.contains("#0A080C"));
        assert!(html.contains("#FF6B1A"));
        assert!(html.contains("sessionStorage"));
        assert!(!html.contains("web-ui-secret-token"));
        assert!(!html.contains("innerHTML"));
        assert!(!html.contains("localStorage"));
        assert!(!html.contains("https://"));
    }

    // API endpoints still strictly enforce Bearer token auth.
    let api_unauth = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/profiles")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(api_unauth.status(), StatusCode::UNAUTHORIZED);

    let _ = std::fs::remove_dir_all(&root);
}

async fn seed_sync_movie(
    lib: &fira_library::Library,
    filename: &str,
    tmdb_id: Option<i64>,
) -> MediaItemId {
    let sources = lib.list_sources().await.unwrap();
    let src_id = if let Some(existing) = sources.first().and_then(|s| s.config.id) {
        existing
    } else {
        lib.add_source(fira_types::SourceConfig {
            id: None,
            kind: fira_types::SourceKind::Local,
            name: "Local".into(),
            addresses: vec!["/tmp".into()],
            root_path: String::new(),
            credential_ref: None,
            options: Default::default(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap()
    };
    let nfo = tmdb_id.map(|tid| fira_scanner::ParsedNfo {
        tmdb_id: Some(tid),
        ..Default::default()
    });
    let video = fira_scanner::ScannedVideo {
        path: fira_vfs::VfsPath::parse(filename).unwrap(),
        size: 1024,
        mtime_ms: 1000,
        parsed: fira_scanner::filename::parse_video_filename(filename, None),
        nfo,
        series_nfo: None,
        probe: None,
        external_subtitles: vec![],
        sidecar_poster: None,
        sidecar_backdrop: None,
        sidecar_episode_thumb: None,
        season_nfo: None,
        sidecar_clearlogo: None,
        sidecar_season_poster: None,
    };
    lib.ingest_scanned_videos(src_id, vec![video])
        .await
        .unwrap();
    lib.list_media(None, 20, 0).await.unwrap()[0].id
}

#[tokio::test]
async fn sync_hub_issue4_all_three_orders_scan_then_sync_sync_then_scan_and_restart() {
    #[derive(Clone, Copy)]
    enum Order {
        ScanThenSync,
        SyncThenScan,
        RestartMidway,
    }

    for (label, order) in [
        ("scan_then_sync", Order::ScanThenSync),
        ("sync_then_scan", Order::SyncThenScan),
        ("restart_midway", Order::RestartMidway),
    ] {
        let root = temp_workspace(&format!("sync_hub_issue4_{label}"));
        let token = "sync-hub-issue4-token";
        let cfg = test_config(root.join("hub_data"), vec![], Some(token));
        let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });
        let base_url = format!("http://{addr}");

        let db_a = root.join("db_a.sqlite");
        let db_b = root.join("db_b.sqlite");
        let lib_a = fira_library::Library::open(&db_a).unwrap();
        let mut lib_b = fira_library::Library::open(&db_b).unwrap();
        let dev_a = lib_a.local_device_id().await.unwrap();
        let dev_b = lib_b.local_device_id().await.unwrap();
        let ch_a = HttpSyncChannel::new(&base_url, token, &dev_a).unwrap();
        let ch_b = HttpSyncChannel::new(&base_url, token, &dev_b).unwrap();

        let movie_a = seed_sync_movie(&lib_a, "Arrival (2016).mkv", Some(329865)).await;
        if matches!(order, Order::ScanThenSync) {
            let _ = seed_sync_movie(&lib_b, "Arrival (2016).mkv", Some(329865)).await;
        }

        lib_a.set_favorite(movie_a, true).await.unwrap();
        let col_a = lib_a
            .create_collection("Sci-Fi Hub".into(), "Via fira-node".into(), false, None)
            .await
            .unwrap();
        lib_a.add_to_collection(col_a, movie_a).await.unwrap();
        lib_a
            .set_manual_metadata_override(
                movie_a,
                ManualMetadataOverride {
                    title: Some("降临 导演剪辑版".into()),
                    overview: Some("经 fira-node SyncHub 同步".into()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();

        let pushed = fira_core::sync_engine::sync_once(&ch_a, &lib_a)
            .await
            .unwrap();
        assert!(pushed.pushed >= 10);

        let pulled = fira_core::sync_engine::sync_once(&ch_b, &lib_b)
            .await
            .unwrap();
        assert_eq!(pulled.pulled, pushed.pushed);

        match order {
            Order::ScanThenSync => {
                assert_eq!(pulled.pending_match, 0);
                assert_eq!(pulled.applied, pulled.pulled);
                assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
            }
            Order::SyncThenScan => {
                assert_eq!(pulled.pending_match, 7);
                assert_eq!(pulled.applied + pulled.pending_match, pulled.pulled);
                assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);
                let _ = seed_sync_movie(&lib_b, "Arrival (2016).mkv", Some(329865)).await;
                assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
            }
            Order::RestartMidway => {
                assert_eq!(pulled.pending_match, 7);
                drop(lib_b);
                lib_b = fira_library::Library::open(&db_b).unwrap();
                assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 7);
                let _ = seed_sync_movie(&lib_b, "Arrival (2016).mkv", Some(329865)).await;
                assert_eq!(lib_b.pending_sync_match_count().await.unwrap(), 0);
            }
        }

        let items_b = lib_b.list_media(None, 20, 0).await.unwrap();
        assert_eq!(items_b.len(), 1, "order={label}");
        let detail_b = lib_b.get_media_detail(items_b[0].id).await.unwrap();
        assert!(detail_b.summary.is_favorite, "order={label}");
        assert_eq!(detail_b.summary.title, "降临 导演剪辑版", "order={label}");
        let cols_b = lib_b.list_collections().await.unwrap();
        assert_eq!(cols_b.len(), 1, "order={label}");
        assert_eq!(cols_b[0].item_count, 1, "order={label}");

        server.abort();
        drop(lib_a);
        drop(lib_b);
        let _ = std::fs::remove_dir_all(&root);
    }
}

#[tokio::test]
async fn sync_hub_issue5_offline_rename_vs_delete_converges_both_orders_and_duplicates() {
    for a_first in [true, false] {
        let label = if a_first { "a_to_b" } else { "b_to_a" };
        let root = temp_workspace(&format!("sync_hub_issue5_{label}"));
        let token = "sync-hub-issue5-token";
        let cfg = test_config(root.join("hub_data"), vec![], Some(token));
        let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });
        let base_url = format!("http://{addr}");

        let lib_a = fira_library::Library::open(&root.join("db_a.sqlite")).unwrap();
        let lib_b = fira_library::Library::open(&root.join("db_b.sqlite")).unwrap();
        let dev_a = lib_a.local_device_id().await.unwrap();
        let dev_b = lib_b.local_device_id().await.unwrap();
        let ch_a = HttpSyncChannel::new(&base_url, token, &dev_a).unwrap();
        let ch_b = HttpSyncChannel::new(&base_url, token, &dev_b).unwrap();

        let col_a = lib_a
            .create_collection("Watchlist Hub".into(), "Initial".into(), false, None)
            .await
            .unwrap();
        fira_core::sync_engine::sync_once(&ch_a, &lib_a)
            .await
            .unwrap();
        fira_core::sync_engine::sync_once(&ch_b, &lib_b)
            .await
            .unwrap();
        let col_b = lib_b.list_collections().await.unwrap()[0].id;

        // 离线冲突：A 重命名，约 35ms 后 B 删除
        lib_a
            .update_collection(col_a, "Renamed Hub A".into(), "Updated".into(), None)
            .await
            .unwrap();
        let a_ops = lib_a.list_pending_sync_ops(100).await.unwrap();
        tokio::time::sleep(Duration::from_millis(35)).await;
        lib_b.delete_collection(col_b).await.unwrap();
        let b_ops = lib_b.list_pending_sync_ops(100).await.unwrap();

        for _round in 0..3 {
            if a_first {
                fira_core::sync_engine::sync_once(&ch_a, &lib_a)
                    .await
                    .unwrap();
                fira_core::sync_engine::sync_once(&ch_b, &lib_b)
                    .await
                    .unwrap();
            } else {
                fira_core::sync_engine::sync_once(&ch_b, &lib_b)
                    .await
                    .unwrap();
                fira_core::sync_engine::sync_once(&ch_a, &lib_a)
                    .await
                    .unwrap();
            }
        }

        // 重复投递测试
        lib_b
            .apply_remote_sync_ops(ch_b.name().to_string(), a_ops)
            .await
            .unwrap();
        lib_a
            .apply_remote_sync_ops(ch_a.name().to_string(), b_ops)
            .await
            .unwrap();

        assert!(lib_a.list_collections().await.unwrap().is_empty());
        assert!(lib_b.list_collections().await.unwrap().is_empty());

        server.abort();
        drop(lib_a);
        drop(lib_b);
        let _ = std::fs::remove_dir_all(&root);
    }
}

#[tokio::test]
async fn kids_profile_enforces_parental_gate_on_stream_transcode_and_genres() {
    let root = temp_workspace("kids_parental_routes");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    let movie_path = media_dir.join("Restricted.Film.2024.1080p.mkv");
    std::fs::write(&movie_path, b"0123456789abcdef").unwrap();
    let nfo_path = media_dir.join("Restricted.Film.2024.1080p.nfo");
    std::fs::write(
        &nfo_path,
        r#"<?xml version="1.0" encoding="utf-8"?>
<movie>
  <title>Restricted Film</title>
  <year>2024</year>
  <mpaa>R</mpaa>
  <genre>Horror</genre>
</movie>"#,
    )
    .unwrap();

    let cfg = test_config(root.join("data"), vec![media_dir.clone()], None);
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let _ = state.scanner.scan_all(false).await.unwrap();

    let items = state.core.library().list_media(None, 20, 0).await.unwrap();
    let restricted_id = items[0].id.0;

    // Create a Kids profile (blocks R-rated content).
    let kids = state
        .core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "Kids".to_string(),
            avatar_color: None,
            is_kids: true,
            max_rating: None,
            pin: None,
        })
        .await
        .unwrap();

    // 1. Direct stream blocked for Kids profile (403), allowed for default Owner (200).
    let kids_stream = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{restricted_id}/stream"))
                .header(fira_node::routes::PROFILE_HEADER, kids.uid.as_str())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_stream.status(), StatusCode::FORBIDDEN);

    let owner_stream = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{restricted_id}/stream"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(owner_stream.status(), StatusCode::OK);

    // 2. Transcode session blocked for Kids profile (both by item_id and direct file_path).
    let kids_tx_item = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::CONTENT_TYPE, "application/json")
                .header(fira_node::routes::PROFILE_HEADER, kids.uid.as_str())
                .body(Body::from(
                    json!({"item_id": restricted_id, "quality": "720p"}).to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_tx_item.status(), StatusCode::FORBIDDEN);

    let kids_tx_file = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::CONTENT_TYPE, "application/json")
                .header(fira_node::routes::PROFILE_HEADER, kids.uid.as_str())
                .body(Body::from(
                    json!({"file_path": movie_path.to_string_lossy(), "quality": "720p"})
                        .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_tx_file.status(), StatusCode::FORBIDDEN);

    // 3. Genres endpoint filters out restricted genres for Kids profile while Owner sees "Horror".
    let owner_genres = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/genres")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(owner_genres.status(), StatusCode::OK);
    let owner_json = read_json(owner_genres).await;
    assert_eq!(owner_json["count"], 1);

    let kids_genres = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/api/v1/genres")
                .header(fira_node::routes::PROFILE_HEADER, kids.uid.as_str())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_genres.status(), StatusCode::OK);
    let kids_json = read_json(kids_genres).await;
    assert_eq!(kids_json["count"], 0);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn authenticated_hls_master_and_variant_propagate_scoped_session_token_without_401() {
    let root = temp_workspace("auth_hls_token_prop");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    let movie_path = media_dir.join("Dune (2021).mkv");
    std::fs::write(&movie_path, b"synthetic-video").unwrap();

    let secret = "hls+master/secret=42";
    let cfg = test_config(root.join("data"), vec![media_dir], Some(secret));
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let auth_header = format!("Bearer {secret}");
    let enc_secret = fira_node::auth::percent_encode_query_value(secret);

    // Create two transcode sessions.
    let s1_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::AUTHORIZATION, &auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({"file_path": movie_path.to_string_lossy(), "quality": "720p"})
                        .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(s1_resp.status(), StatusCode::CREATED);
    let s1_id = read_json(s1_resp).await["session_id"]
        .as_str()
        .unwrap()
        .to_string();

    let s2_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::AUTHORIZATION, &auth_header)
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({"file_path": movie_path.to_string_lossy(), "quality": "480p"})
                        .to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(s2_resp.status(), StatusCode::CREATED);
    let s2_id = read_json(s2_resp).await["session_id"]
        .as_str()
        .unwrap()
        .to_string();

    // Fetch master.m3u8 via ?token= ONLY (like browser <video> / hls.js).
    let master_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!(
                    "/api/v1/transcode/{s1_id}/master.m3u8?token={enc_secret}"
                ))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(master_resp.status(), StatusCode::OK);
    let master_text = String::from_utf8(
        master_resp
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .to_vec(),
    )
    .unwrap();
    let variant_uri = master_text
        .lines()
        .find(|l| !l.trim().is_empty() && !l.starts_with('#'))
        .unwrap()
        .trim()
        .to_string();
    assert!(variant_uri.starts_with("index.m3u8?token="));
    // Must use a scoped session token rather than leaking raw master secret.
    assert!(!variant_uri.contains(secret));
    let scoped_tok = variant_uri
        .strip_prefix("index.m3u8?token=")
        .unwrap()
        .to_string();

    // Populate simulated FFmpeg variant playlist + init + segment files.
    let s1_dir = state.config.data_dir.join("transcode").join(&s1_id);
    std::fs::write(
        s1_dir.join("index.m3u8"),
        "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:4.0,\nseg_00000.ts\n#EXT-X-ENDLIST\n",
    )
    .unwrap();
    std::fs::write(s1_dir.join("init.mp4"), b"fake-init-mp4").unwrap();
    std::fs::write(s1_dir.join("seg_00000.ts"), b"fake-ts-bytes").unwrap();

    // Fetch index.m3u8 using ONLY the URI from master.m3u8 (no Authorization header!).
    let variant_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{s1_id}/{variant_uri}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(variant_resp.status(), StatusCode::OK);
    let variant_text = String::from_utf8(
        variant_resp
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .to_vec(),
    )
    .unwrap();
    assert!(variant_text.contains(&format!("#EXT-X-MAP:URI=\"init.mp4?token={scoped_tok}\"")));
    let seg_uri = variant_text
        .lines()
        .find(|l| l.starts_with("seg_00000.ts"))
        .unwrap()
        .trim()
        .to_string();
    assert_eq!(seg_uri, format!("seg_00000.ts?token={scoped_tok}"));

    // Fetch segment using ONLY the rewritten URI from index.m3u8 (no Authorization header!).
    let seg_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/transcode/{s1_id}/{seg_uri}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(seg_resp.status(), StatusCode::OK);
    let seg_bytes = seg_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&seg_bytes[..], b"fake-ts-bytes");

    // Cross-session replay and non-transcode API access with s1's scoped token must return 401!
    let cross_session = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!(
                    "/api/v1/transcode/{s2_id}/master.m3u8?token={scoped_tok}"
                ))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(cross_session.status(), StatusCode::UNAUTHORIZED);

    let api_denied = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items?token={scoped_tok}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(api_denied.status(), StatusCode::UNAUTHORIZED);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn verify_pin_enforces_per_ip_rate_limit_and_clears_on_success() {
    let root = temp_workspace("pin_rate_limit");
    let cfg = test_config(root.join("data"), vec![], None);
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();

    let prof = state
        .core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "Parents".into(),
            avatar_color: None,
            is_kids: false,
            max_rating: None,
            pin: Some("4321".into()),
        })
        .await
        .unwrap();

    // First 5 wrong attempts from IP A return 200 { valid: false }.
    for _ in 0..fira_node::routes::PIN_RATE_LIMIT_MAX_ATTEMPTS {
        let resp = router
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::POST)
                    .uri(format!("/api/v1/profiles/{}/verify-pin", prof.id))
                    .header("x-forwarded-for", "203.0.113.10")
                    .header(header::CONTENT_TYPE, "application/json")
                    .body(Body::from(r#"{"pin":"0000"}"#))
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(read_json(resp).await["valid"], false);
    }

    // 6th attempt from IP A is rate-limited (429 + Retry-After).
    let blocked = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{}/verify-pin", prof.id))
                .header("x-forwarded-for", "203.0.113.10")
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"pin":"4321"}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(blocked.status(), StatusCode::TOO_MANY_REQUESTS);
    assert!(blocked.headers().contains_key(header::RETRY_AFTER));

    // Distinct IP B is independent and succeeds with correct PIN (clearing its bucket).
    let ok = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri(format!("/api/v1/profiles/{}/verify-pin", prof.id))
                .header("x-forwarded-for", "203.0.113.20")
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"pin":"4321"}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(ok.status(), StatusCode::OK);
    assert_eq!(read_json(ok).await["valid"], true);

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn syncplay_blocks_guest_control_hijack_and_enforces_room_cap_over_http() {
    let root = temp_workspace("syncplay_guards");
    let cfg = test_config(root.join("data"), vec![], None);
    let (_state, router) = init_app_with_mode(cfg, true).await.unwrap();

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_router = router.clone();
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, server_router).await;
    });

    // Create room #1 and join as host (alice) + guest (bob).
    let create = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/syncplay/v1/rooms")
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"media_id":"ep1","title":"Ep 1"}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(create.status(), StatusCode::CREATED);
    let code = read_json(create).await["room_code"]
        .as_str()
        .unwrap()
        .to_string();

    let (mut ws_a, _) = tokio_tungstenite::connect_async(format!(
        "ws://{addr}/api/syncplay/v1/ws/{code}?client_id=alice&name=Alice"
    ))
    .await
    .unwrap();
    let _ = next_syncplay_msg(&mut ws_a).await;

    let (mut ws_b, _) = tokio_tungstenite::connect_async(format!(
        "ws://{addr}/api/syncplay/v1/ws/{code}?client_id=bob&name=Bob"
    ))
    .await
    .unwrap();
    let _ = next_syncplay_msg(&mut ws_b).await;

    // Guest attempts Play -> rejected with host_only Error, state untouched.
    ws_b.send(WsMsg::Text(
        json!({"type": "Play", "position_ms": 99_000})
            .to_string()
            .into(),
    ))
    .await
    .unwrap();
    let err_msg = recv_until(&mut ws_b, |m| {
        matches!(m, SyncPlayServerMessage::Error { .. })
    })
    .await;
    assert!(matches!(
        err_msg,
        SyncPlayServerMessage::Error { ref code, .. } if code == "host_only"
    ));

    // Room info confirms guest did not hijack playback.
    let info_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/syncplay/v1/rooms/{code}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    let info = read_json(info_resp).await;
    assert_eq!(info["playing"], false);
    assert_eq!(info["position_ms"], 0);

    // Exhaust remaining room cap (DEFAULT_MAX_ROOMS = 64) -> 65th creation returns 429.
    for _ in 1..fira_node::syncplay::DEFAULT_MAX_ROOMS {
        let resp = router
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::POST)
                    .uri("/api/syncplay/v1/rooms")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::CREATED);
    }
    let overflow = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/syncplay/v1/rooms")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(overflow.status(), StatusCode::TOO_MANY_REQUESTS);

    server.abort();
    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn companion_item_detail_subtitles_artwork_trickplay_and_webui_assets() {
    let root = temp_workspace("companion_apis");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();

    // Family-safe movie with sidecar subtitle + trickplay BIF + local poster.
    let safe_video = media_dir.join("Spirited.Away.2001.1080p.mkv");
    std::fs::write(&safe_video, b"0123456789abcdef").unwrap();
    std::fs::write(
        media_dir.join("Spirited.Away.2001.1080p.en.srt"),
        "1\n00:00:01,000 --> 00:00:03,000\nHello world\n",
    )
    .unwrap();
    let bif_bytes = fira_media_probe::trickplay::encode_bif_from_frames(
        10_000,
        &[vec![0xFF, 0xD8, 0xFF, 0xD9]],
    )
    .unwrap();
    std::fs::write(media_dir.join("Spirited.Away.2001.1080p.bif"), &bif_bytes).unwrap();
    let poster_file = media_dir.join("Spirited.Away.2001.1080p-poster.jpg");
    std::fs::write(&poster_file, b"\xFF\xD8\xFF\xE0FAKEJPG").unwrap();
    std::fs::write(
        media_dir.join("Spirited.Away.2001.1080p.nfo"),
        r#"<?xml version="1.0" encoding="utf-8"?><movie><title>Spirited Away</title><mpaa>PG</mpaa></movie>"#,
    )
    .unwrap();

    // Restricted movie for parental guard verification.
    let r_video = media_dir.join("Mature.Thriller.2024.mkv");
    std::fs::write(&r_video, b"fedcba9876543210").unwrap();
    std::fs::write(
        media_dir.join("Mature.Thriller.2024.en.srt"),
        "1\n00:00:01,000 --> 00:00:02,000\nRestricted\n",
    )
    .unwrap();
    std::fs::write(
        media_dir.join("Mature.Thriller.2024.nfo"),
        r#"<?xml version="1.0" encoding="utf-8"?><movie><title>Mature Thriller</title><mpaa>R</mpaa><genre>Horror</genre></movie>"#,
    )
    .unwrap();

    let cfg = test_config(root.join("data"), vec![media_dir.clone()], Some("comp-tok"));
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();
    let _ = state.scanner.scan_all(false).await.unwrap();
    let auth_header = "Bearer comp-tok";

    let items = state.core.library().list_media(None, 20, 0).await.unwrap();
    let safe_item = items.iter().find(|i| i.title == "Spirited Away").unwrap();
    let r_item = items.iter().find(|i| i.title == "Mature Thriller").unwrap();

    // Attach poster path inside data_dir artwork cache to verify artwork route.
    let art_dir = state.config.data_dir.join("artwork");
    std::fs::create_dir_all(&art_dir).unwrap();
    let cached_poster = art_dir.join("spirited.jpg");
    std::fs::write(&cached_poster, b"\xFF\xD8\xFF\xE0CACHEDJPG").unwrap();
    state
        .core
        .library()
        .update_item_poster_path(safe_item.id, cached_poster.to_string_lossy().to_string())
        .await
        .unwrap();

    // 1. GET /api/v1/items/{id} returns full companion detail with URLs and zero raw internal paths.
    let detail_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}", safe_item.id.0))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(detail_resp.status(), StatusCode::OK);
    let detail = read_json(detail_resp).await;
    assert_eq!(detail["item"]["title"], "Spirited Away");
    assert_eq!(detail["has_poster"], true);
    assert_eq!(detail["has_trickplay"], true);
    assert_eq!(
        detail["poster_url"],
        format!("/api/v1/items/{}/artwork/poster", safe_item.id.0)
    );
    assert_eq!(
        detail["trickplay_url"],
        format!("/api/v1/items/{}/trickplay.bif", safe_item.id.0)
    );
    assert_eq!(detail["subtitles"].as_array().unwrap().len(), 1);
    assert_eq!(
        detail["subtitles"][0]["url"],
        format!("/api/v1/items/{}/subtitles/0", safe_item.id.0)
    );
    assert!(detail.get("file_path").is_none());

    // 2. Subtitle delivery via ?token= works with correct MIME type.
    let sub_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!(
                    "/api/v1/items/{}/subtitles/0?token=comp-tok",
                    safe_item.id.0
                ))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(sub_resp.status(), StatusCode::OK);
    assert_eq!(
        sub_resp.headers().get(header::CONTENT_TYPE).unwrap(),
        "application/x-subrip; charset=utf-8"
    );
    let sub_text = String::from_utf8(
        sub_resp
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .to_vec(),
    )
    .unwrap();
    assert!(sub_text.contains("Hello world"));

    // 3. Artwork delivery works for poster and rejects invalid kind (400).
    let art_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!(
                    "/api/v1/items/{}/artwork/poster?token=comp-tok",
                    safe_item.id.0
                ))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(art_resp.status(), StatusCode::OK);
    assert_eq!(
        art_resp.headers().get(header::CONTENT_TYPE).unwrap(),
        "image/jpeg"
    );
    let art_bytes = art_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&art_bytes[..], b"\xFF\xD8\xFF\xE0CACHEDJPG");

    let bad_kind = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/artwork/secret", safe_item.id.0))
                .header(header::AUTHORIZATION, auth_header)
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bad_kind.status(), StatusCode::BAD_REQUEST);

    // 4. Trickplay .bif delivery supports full GET and byte Range (206).
    let bif_range = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!(
                    "/api/v1/items/{}/trickplay.bif?token=comp-tok",
                    safe_item.id.0
                ))
                .header(header::RANGE, "bytes=0-7")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(bif_range.status(), StatusCode::PARTIAL_CONTENT);
    let bif_head = bif_range.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&bif_head[..], &bif_bytes[..8]);

    // 5. Kids profile is blocked (403) on restricted item detail, subtitles, and trickplay.
    let kids = state
        .core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "Kids".into(),
            avatar_color: None,
            is_kids: true,
            max_rating: None,
            pin: None,
        })
        .await
        .unwrap();

    for path in [
        format!("/api/v1/items/{}", r_item.id.0),
        format!("/api/v1/items/{}/subtitles", r_item.id.0),
        format!("/api/v1/items/{}/subtitles/0", r_item.id.0),
        format!("/api/v1/items/{}/trickplay.bif", r_item.id.0),
    ] {
        let resp = router
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(&path)
                    .header(header::AUTHORIZATION, auth_header)
                    .header(fira_node::routes::PROFILE_HEADER, kids.uid.as_str())
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(
            resp.status(),
            StatusCode::FORBIDDEN,
            "Kids profile should get 403 on {path}"
        );
    }

    // 6. WebUI includes HLS loader & start_secs progress offset; optional /web/vendor/hls.min.js works without auth.
    let ui_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    let html = String::from_utf8(
        ui_resp
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .to_vec(),
    )
    .unwrap();
    assert!(html.contains("ensureHlsJs"));
    assert!(html.contains("activeHlsStartSecs"));
    assert!(html.contains("startMseFmp4Hls"));
    assert!(!html.contains("https://"));

    let missing_hls_js = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/web/vendor/hls.min.js")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(missing_hls_js.status(), StatusCode::NOT_FOUND);

    let web_dir = state.config.data_dir.join("web");
    std::fs::create_dir_all(&web_dir).unwrap();
    std::fs::write(web_dir.join("hls.min.js"), "/* local hls.js */").unwrap();
    let ok_hls_js = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri("/web/vendor/hls.min.js")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(ok_hls_js.status(), StatusCode::OK);
    assert_eq!(
        ok_hls_js.headers().get(header::CONTENT_TYPE).unwrap(),
        "application/javascript; charset=utf-8"
    );

    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn proxied_remote_stream_and_transcode_release_loopback_proxy_tokens() {
    use axum::routing::get as axum_get;
    use fira_types::{SourceConfig, SourceKind};

    let root = temp_workspace("remote_proxy_stream");
    let cfg = test_config(root.join("data"), vec![], None);
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();

    // Stand up a tiny local WebDAV-compatible HTTP server serving a 16-byte video with Range support.
    let payload: &'static [u8] = b"0123456789ABCDEF";
    let dav_router = axum::Router::new().route(
        "/movie.mp4",
        axum_get(move |headers: axum::http::HeaderMap| async move {
            if let Some(range) = headers.get(header::RANGE).and_then(|v| v.to_str().ok()) {
                if range == "bytes=4-11" {
                    return axum::response::Response::builder()
                        .status(StatusCode::PARTIAL_CONTENT)
                        .header(header::CONTENT_TYPE, "video/mp4")
                        .header(header::ACCEPT_RANGES, "bytes")
                        .header(header::CONTENT_RANGE, "bytes 4-11/16")
                        .header(header::CONTENT_LENGTH, "8")
                        .body(Body::from(&payload[4..12]))
                        .unwrap();
                }
            }
            axum::response::Response::builder()
                .status(StatusCode::OK)
                .header(header::CONTENT_TYPE, "video/mp4")
                .header(header::ACCEPT_RANGES, "bytes")
                .header(header::CONTENT_LENGTH, "16")
                .body(Body::from(payload))
                .unwrap()
        }),
    );
    let dav_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let dav_addr = dav_listener.local_addr().unwrap();
    let dav_server = tokio::spawn(async move {
        let _ = axum::serve(dav_listener, dav_router).await;
    });

    // Register a WebDAV source & ingest a synthetic remote item so resolve_playback uses LoopbackStreamProxy.
    let mut options = std::collections::BTreeMap::new();
    options.insert("allow_loopback".into(), "true".into());
    let src_cfg = SourceConfig {
        id: None,
        kind: SourceKind::WebDav,
        name: "Mock DAV".into(),
        addresses: vec![format!("http://{dav_addr}")],
        root_path: String::new(),
        credential_ref: None,
        options,
        enabled: true,
        allow_insecure_tls: false,
    };
    let src_id = state.core.library().add_source(src_cfg).await.unwrap();
    let scanned = fira_scanner::ScannedVideo {
        path: fira_vfs::VfsPath::parse("/movie.mp4").unwrap(),
        size: 16,
        mtime_ms: 1000,
        parsed: fira_scanner::filename::parse_video_filename("Remote.Movie.2024.mp4", None),
        nfo: None,
        series_nfo: None,
        probe: None,
        external_subtitles: vec![],
        sidecar_poster: None,
        sidecar_backdrop: None,
        sidecar_episode_thumb: None,
        season_nfo: None,
        sidecar_clearlogo: None,
        sidecar_season_poster: None,
    };
    state
        .core
        .library()
        .ingest_scanned_videos(src_id, vec![scanned])
        .await
        .unwrap();
    let item_id = state.core.library().list_media(None, 20, 0).await.unwrap()[0].id;

    assert_eq!(state.core.proxy().active_token_count(), 0);

    // 1. Direct stream on remote/proxied item relays Range bytes cleanly and releases proxy token after body drain!
    let stream_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/stream", item_id.0))
                .header(header::RANGE, "bytes=4-11")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(stream_resp.status(), StatusCode::PARTIAL_CONTENT);
    let body_bytes = stream_resp.into_body().collect().await.unwrap().to_bytes();
    assert_eq!(&body_bytes[..], b"456789AB");
    assert_eq!(state.core.proxy().active_token_count(), 0);

    // 2. Transcode session on remote/proxied item holds proxy token while active and releases on DELETE!
    let tx_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/transcode/sessions")
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(
                    json!({"item_id": item_id.0, "quality": "720p"}).to_string(),
                ))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(tx_resp.status(), StatusCode::CREATED);
    let sid = read_json(tx_resp).await["session_id"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(state.core.proxy().active_token_count() >= 1);

    let del_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::DELETE)
                .uri(format!("/api/v1/transcode/{sid}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(del_resp.status(), StatusCode::NO_CONTENT);
    assert_eq!(state.core.proxy().active_token_count(), 0);

    dav_server.abort();
    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn proxied_stream_falls_back_to_video_mime_when_upstream_omits_or_sends_octet_stream() {
    use axum::routing::get as axum_get;
    use fira_types::{SourceConfig, SourceKind};

    let root = temp_workspace("proxy_mime_fallback");
    let cfg = test_config(root.join("data"), vec![], None);
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();

    // Upstream omits Content-Type completely on /clip.mkv and sends generic application/octet-stream
    // on /stream_without_ext (whose DB container is "m2ts") and /clip.mp4.
    let payload: &'static [u8] = b"0123456789ABCDEF";
    let dav_router = axum::Router::new()
        .route(
            "/clip.mkv",
            axum_get(move || async move {
                axum::response::Response::builder()
                    .status(StatusCode::PARTIAL_CONTENT)
                    .header(header::ACCEPT_RANGES, "bytes")
                    .header(header::CONTENT_RANGE, "bytes 0-7/16")
                    .header(header::CONTENT_LENGTH, "8")
                    .body(Body::from(&payload[..8]))
                    .unwrap()
            }),
        )
        .route(
            "/clip.mp4",
            axum_get(move || async move {
                axum::response::Response::builder()
                    .status(StatusCode::OK)
                    .header(header::CONTENT_TYPE, "application/octet-stream")
                    .header(header::ACCEPT_RANGES, "bytes")
                    .header(header::CONTENT_LENGTH, "16")
                    .body(Body::from(payload))
                    .unwrap()
            }),
        )
        .route(
            "/blob",
            axum_get(move || async move {
                axum::response::Response::builder()
                    .status(StatusCode::OK)
                    .header(header::ACCEPT_RANGES, "bytes")
                    .header(header::CONTENT_LENGTH, "16")
                    .body(Body::from(payload))
                    .unwrap()
            }),
        );
    let dav_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let dav_addr = dav_listener.local_addr().unwrap();
    let dav_server = tokio::spawn(async move {
        let _ = axum::serve(dav_listener, dav_router).await;
    });

    let mut options = std::collections::BTreeMap::new();
    options.insert("allow_loopback".into(), "true".into());
    let src_id = state
        .core
        .library()
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::WebDav,
            name: "No-CT DAV".into(),
            addresses: vec![format!("http://{dav_addr}")],
            root_path: String::new(),
            credential_ref: None,
            options,
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let make_video = |path: &str, title: &str, container: &str| fira_scanner::ScannedVideo {
        path: fira_vfs::VfsPath::parse(path).unwrap(),
        size: 16,
        mtime_ms: 1000,
        parsed: fira_scanner::filename::parse_video_filename(title, None),
        nfo: None,
        series_nfo: None,
        probe: Some(fira_types::VideoProbeInfo {
            container: container.to_string(),
            duration_ms: 60_000,
            video_codec: None,
            width: None,
            height: None,
            hdr: fira_types::HdrFormat::Sdr,
            dv_profile: None,
            dv_compat_id: None,
            bitrate_bps: None,
            streams: vec![],
            chapters: vec![],
        }),
        external_subtitles: vec![],
        sidecar_poster: None,
        sidecar_backdrop: None,
        sidecar_episode_thumb: None,
        season_nfo: None,
        sidecar_clearlogo: None,
        sidecar_season_poster: None,
    };

    state
        .core
        .library()
        .ingest_scanned_videos(
            src_id,
            vec![
                make_video("/clip.mkv", "Alpha.2024.mkv", "mkv"),
                make_video("/clip.mp4", "Beta.2024.mp4", "mp4"),
                make_video("/blob", "Gamma.2024.m2ts", "m2ts"),
            ],
        )
        .await
        .unwrap();

    let items = state.core.library().list_media(None, 20, 0).await.unwrap();
    let id_for = |needle: &str| {
        items
            .iter()
            .find(|i| i.title.to_ascii_lowercase().contains(needle))
            .expect("item exists")
            .id
            .0
    };

    for (needle, expected_ct) in [
        ("alpha", "video/x-matroska"),
        ("beta", "video/mp4"),
        ("gamma", "video/mp2t"),
    ] {
        let resp = router
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(format!("/api/v1/items/{}/stream", id_for(needle)))
                    .header(header::RANGE, "bytes=0-7")
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert!(
            resp.status() == StatusCode::PARTIAL_CONTENT || resp.status() == StatusCode::OK,
            "unexpected status for {needle}: {}",
            resp.status()
        );
        let actual_ct = resp
            .headers()
            .get(header::CONTENT_TYPE)
            .and_then(|v| v.to_str().ok())
            .unwrap_or("");
        assert_eq!(
            actual_ct, expected_ct,
            "expected MIME fallback {expected_ct} for {needle}, got {actual_ct}"
        );
        let _ = resp.into_body().collect().await.unwrap();
    }

    dav_server.abort();
    let _ = std::fs::remove_dir_all(&root);
}

#[tokio::test]
async fn person_detail_and_item_versions_enforce_family_profile_header_consistently() {
    use fira_library::{CreateProfileInput, CreditInput, CreditRole};

    let root = temp_workspace("profile_person_versions");
    let media_dir = root.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(media_dir.join("Family Adventure (2024).mkv"), b"pg").unwrap();
    std::fs::write(media_dir.join("Mature Thriller (2024).mkv"), b"r").unwrap();

    let cfg = test_config(root.join("data"), vec![media_dir], None);
    let (state, router) = init_app_with_mode(cfg, true).await.unwrap();

    let scan_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::POST)
                .uri("/api/v1/scan")
                .header(header::CONTENT_TYPE, "application/json")
                .body(Body::from(r#"{"probe_headers":false,"enrich":false}"#))
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(scan_resp.status(), StatusCode::OK);

    let items = state.core.library().list_media(None, 20, 0).await.unwrap();
    let pg_item = items
        .iter()
        .find(|i| i.title.contains("Family Adventure"))
        .expect("pg item")
        .clone();
    let r_item = items
        .iter()
        .find(|i| i.title.contains("Mature Thriller"))
        .expect("r item")
        .clone();

    state
        .core
        .set_manual_metadata_override(
            pg_item.id,
            fira_library::ManualMetadataOverride {
                overlay_json: Some(json!({ "content_rating": "PG" })),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    state
        .core
        .set_manual_metadata_override(
            r_item.id,
            fira_library::ManualMetadataOverride {
                overlay_json: Some(json!({ "content_rating": "R" })),
                ..Default::default()
            },
        )
        .await
        .unwrap();

    // Link the same director to both the PG movie and the R-rated movie.
    for id in [pg_item.id, r_item.id] {
        state
            .core
            .library()
            .upsert_item_credits(
                id,
                vec![CreditInput {
                    name: "Christopher Nolan".to_string(),
                    original_name: None,
                    tmdb_id: Some(525),
                    role: CreditRole::Director,
                    character_name: None,
                    position: 0,
                    profile_image_path: None,
                    biography: None,
                }],
            )
            .await
            .unwrap();
    }
    let person_id = state
        .core
        .library()
        .find_person_by_name("Christopher Nolan")
        .await
        .unwrap()
        .expect("person id");

    let kids = state
        .core
        .library()
        .create_profile(CreateProfileInput {
            name: "Kids".to_string(),
            avatar_color: None,
            is_kids: true,
            max_rating: Some("PG".to_string()),
            pin: None,
        })
        .await
        .unwrap();

    // 1. Unfiltered / owner sees both movies on person detail.
    let owner_person_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/people/{person_id}"))
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(owner_person_resp.status(), StatusCode::OK);
    let owner_person = read_json(owner_person_resp).await;
    assert_eq!(owner_person["credits"].as_array().unwrap().len(), 2);

    // 2. Kids profile sees ONLY the PG movie on person detail (R-rated title hidden).
    let kids_person_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/people/{person_id}"))
                .header("X-Fira-Profile", kids.uid.as_str())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(kids_person_resp.status(), StatusCode::OK);
    let kids_person = read_json(kids_person_resp).await;
    let kids_credits = kids_person["credits"].as_array().unwrap();
    assert_eq!(kids_credits.len(), 1);
    assert_eq!(kids_credits[0]["item"]["id"].as_i64(), Some(pg_item.id.0));

    // 3. Kids profile is denied versions of the R-rated movie, but allowed versions of the PG movie.
    let r_versions_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/versions", r_item.id.0))
                .header("X-Fira-Profile", kids.uid.as_str())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(r_versions_resp.status(), StatusCode::FORBIDDEN);

    let pg_versions_resp = router
        .clone()
        .oneshot(
            Request::builder()
                .method(Method::GET)
                .uri(format!("/api/v1/items/{}/versions", pg_item.id.0))
                .header("X-Fira-Profile", kids.uid.as_str())
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(pg_versions_resp.status(), StatusCode::OK);
    let pg_versions = read_json(pg_versions_resp).await;
    assert_eq!(pg_versions["count"].as_u64(), Some(1));

    let _ = std::fs::remove_dir_all(&root);
}
