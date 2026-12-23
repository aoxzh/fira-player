// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HTTP integration tests for `fira-node` APIs, Bearer auth, `HttpSyncChannel`, and HLS transcode.

#![allow(clippy::unwrap_used, clippy::expect_used)]

use axum::body::Body;
use axum::http::{header, Method, Request, StatusCode};
use fira_library::{CreditInput, CreditRole, IntroSegmentInput};
use fira_node::config::NodeConfig;
use fira_node::transcode::HwAccelKind;
use fira_node::{init_app_with_mode, run_healthcheck};
use fira_scanner::intro_detect::IntroSegmentKind;
use fira_sync::{EntityKind, HlcClock, HttpSyncChannel, SyncChannel, SyncOp};
use fira_types::{ErrorCode, MediaItemId};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use std::path::PathBuf;
use tokio::net::TcpListener;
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
