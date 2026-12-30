// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]

use crate::*;
use fira_types::*;
use fira_vfs::VfsPath;
use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::sync::Arc;

#[tokio::test]
async fn kazumi_and_iptv_hubs_initialize_lazily_and_load_persisted_state_on_first_access() {
    let data_dir = std::env::temp_dir().join(format!(
        "fira_lazy_hubs_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&data_dir);

    // 1. 先通过一个实例写入 Kazumi 规则、IPTV 播放列表、收藏与 EPG 缓存并持久化到磁盘。
    let channel_id = {
        let seed = FiraCore::open(&data_dir, None).await.unwrap();
        assert!(!seed.is_kazumi_loaded());
        assert!(!seed.is_iptv_loaded());

        let rule_json = serde_json::json!({
            "api": "1",
            "type": "anime",
            "name": "Lazy Test Source",
            "version": "1.0",
            "muliSources": true,
            "useWebview": false,
            "useNativePlayer": true,
            "usePost": false,
            "userAgent": "FiraLazyTestUA/1.0",
            "baseURL": "https://mock.example.invalid",
            "searchURL": "https://mock.example.invalid/search?q=@keyword",
            "searchList": "//div[@class='card']",
            "searchName": ".//a[@class='title']/text()",
            "searchResult": ".//a[@class='title']/@href",
            "chapterRoads": "//ul[@class='road']",
            "chapterResult": ".//a",
            "referer": "https://mock.example.invalid/"
        })
        .to_string();
        let rules = seed.kazumi_import_rule_json(&rule_json).unwrap();
        assert_eq!(rules.len(), 1);
        assert!(seed.is_kazumi_loaded());
        assert!(!seed.is_iptv_loaded());

        let m3u = "#EXTM3U\n#EXTINF:-1 tvg-id=\"ch1\" group-title=\"News\",Channel One\nhttps://example.com/live/ch1.m3u8\n";
        let pl = seed.iptv_import_m3u_text("Starter TV", m3u, None).unwrap();
        assert_eq!(pl.channel_count, 1);
        assert!(seed.is_iptv_loaded());

        let channels = seed.iptv_list_channels(Some(&pl.id), None, None, false);
        let ch_id = channels[0].id.clone();
        assert!(seed.iptv_toggle_favorite(&ch_id).unwrap());

        let xmltv = r#"<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="ch1"><display-name>Channel One</display-name></channel>
  <programme start="20260401120000 +0000" stop="20260401130000 +0000" channel="ch1">
<title>Noon News</title>
  </programme>
</tv>"#;
        assert_eq!(seed.iptv_load_epg_xml(xmltv).unwrap(), 1);
        ch_id
    };

    // 2. 重新打开 FiraCore：启动阶段不得急切加载 KazumiHub 或 IptvHub。
    let reopened = FiraCore::open(&data_dir, None).await.unwrap();
    let reopened_clone = reopened.clone();
    assert!(!reopened.is_kazumi_loaded());
    assert!(!reopened.is_iptv_loaded());

    // 3. 首次访问 Kazumi：按需加载且不影响 IPTV 的惰性状态，且克隆共享同一实例。
    let rules = reopened.kazumi_list_rules();
    assert_eq!(rules.len(), 1);
    assert!(reopened.is_kazumi_loaded());
    assert!(reopened_clone.is_kazumi_loaded());
    assert!(!reopened.is_iptv_loaded());

    // 4. 首次访问 IPTV（经由克隆并发触发）：完整恢复播放列表、收藏与 EPG 缓存。
    let favs = reopened_clone.iptv_list_channels(None, None, None, true);
    assert_eq!(favs.len(), 1);
    assert_eq!(favs[0].id, channel_id);
    assert!(reopened.is_iptv_loaded());
    let ts = parse_xmltv_timestamp("20260401123000 +0000").unwrap();
    let nn = reopened.iptv_get_now_next(&channel_id, ts);
    assert_eq!(nn.now.as_ref().map(|p| p.title.as_str()), Some("Noon News"));

    // 5. reset_all_data 应清空已加载中枢的内存与磁盘状态。
    reopened.reset_all_data().await.unwrap();
    assert!(reopened.kazumi_list_rules().is_empty());
    assert!(reopened.iptv_list_playlists().is_empty());

    let _ = std::fs::remove_dir_all(&data_dir);
}

#[tokio::test]
async fn jellyfin_and_emby_library_transcode_serves_ts_segment_not_m3u8() {
    use axum::extract::Path as AxumPath;
    use axum::http::{HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::{get, post};
    use axum::Router;
    use std::sync::Mutex;

    struct MemCreds(Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0
                .lock()
                .unwrap()
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0.lock().unwrap().remove(key);
            Ok(())
        }
    }

    let ts_bytes: &'static [u8] = b"\x47\x40\x00\x10ORIGIN_JELLYFIN_TS_SEGMENT_0";

    let app = Router::new()
        .route(
            "/Items/{id}/PlaybackInfo",
            post(
                |AxumPath(id): AxumPath<String>, headers: HeaderMap| async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                        != Some("secret-jf-token")
                    {
                        return (StatusCode::UNAUTHORIZED, "").into_response();
                    }
                    let resp = serde_json::json!({
                        "PlaySessionId": "ps-issue-7",
                        "MediaSources": [{
                            "Id": format!("ms-{id}"),
                            "Container": "mkv",
                            "Bitrate": 24_000_000u64,
                            "SupportsDirectPlay": true,
                            "TranscodingUrl": format!("/videos/{id}/main.m3u8?PlaySessionId=ps-issue-7")
                        }]
                    });
                    (StatusCode::OK, axum::Json(resp)).into_response()
                },
            ),
        )
        .route(
            "/videos/{id}/main.m3u8",
            get(|headers: HeaderMap| async move {
                if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                    != Some("secret-jf-token")
                {
                    return (StatusCode::UNAUTHORIZED, "").into_response();
                }
                let m3u8 = concat!(
                    "#EXTM3U\n",
                    "#EXT-X-VERSION:3\n",
                    "#EXT-X-TARGETDURATION:4\n",
                    "#EXTINF:4.0,\n",
                    "seg0.ts\n",
                    "#EXT-X-ENDLIST\n",
                );
                (
                    StatusCode::OK,
                    [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    m3u8,
                )
                    .into_response()
            }),
        )
        .route(
            "/videos/{id}/seg0.ts",
            get(move |headers: HeaderMap| async move {
                if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                    != Some("secret-jf-token")
                {
                    return (StatusCode::UNAUTHORIZED, axum::body::Body::empty())
                        .into_response();
                }
                (StatusCode::OK, ts_bytes).into_response()
            }),
        );

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    for kind in [SourceKind::Jellyfin, SourceKind::Emby] {
        let data_dir = std::env::temp_dir().join(format!(
            "fira_issue7_{}_{}_{}",
            kind.as_str(),
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&data_dir);
        let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
        creds.set("cred-jf-7", "secret-jf-token").unwrap();
        let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

        let src_id = core
            .add_source(SourceConfig {
                id: None,
                name: format!("Mock {}", kind.as_str()),
                kind,
                addresses: vec![format!("http://{addr}")],
                root_path: "/".to_string(),
                credential_ref: Some("cred-jf-7".to_string()),
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        core.library()
            .ingest_server_entries(
                src_id,
                vec![fira_library::ServerMediaEntry {
                    uid: format!("tmdb:movie:7001:{}", kind.as_str()),
                    kind: MediaKind::Movie,
                    parent_uid: None,
                    parent_title: None,
                    parent_year: None,
                    season_no: None,
                    episode_no: None,
                    title: "Transcode Test Movie".to_string(),
                    original_title: None,
                    year: Some(2024),
                    overview: None,
                    rating: None,
                    duration_ms: 120_000,
                    poster_path: None,
                    backdrop_path: None,
                    resolution_badge: Some("4K".to_string()),
                    hdr_badge: None,
                    video_codec: Some("HEVC".to_string()),
                    external_id: "item-7".to_string(),
                    container: "mkv".to_string(),
                    size_bytes: 500_000_000,
                    streams: Vec::new(),
                    played: None,
                    playback_position_ms: None,
                    last_played_at_ms: None,
                    is_favorite: None,
                }],
            )
            .await
            .unwrap();

        core.set_setting("playback.direct_play".to_string(), "false".to_string())
            .await
            .unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        assert_eq!(movies.len(), 1);
        let target = core.resolve_playback(movies[0].id).await.unwrap();
        assert!(target.via_proxy);
        assert_eq!(target.container, "m3u8");
        assert_eq!(target.size_bytes, 0);

        let manifest_resp = reqwest::get(&target.uri).await.unwrap();
        assert_eq!(manifest_resp.status(), StatusCode::OK);
        let manifest_text = manifest_resp.text().await.unwrap();
        assert!(manifest_text.starts_with("#EXTM3U"));
        let first_seg_rel = manifest_text
            .lines()
            .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
            .expect("first segment url");
        assert!(
            first_seg_rel.starts_with("/hls/"),
            "HLS segment must be rewritten through /hls/ proxy path, got: {first_seg_rel}"
        );

        let seg_url = reqwest::Url::parse(&target.uri)
            .unwrap()
            .join(first_seg_rel)
            .unwrap();
        let seg_resp = reqwest::get(seg_url).await.unwrap();
        assert_eq!(seg_resp.status(), StatusCode::OK);
        let seg_bytes = seg_resp.bytes().await.unwrap();
        assert_eq!(seg_bytes.as_ref(), ts_bytes);
        assert!(!seg_bytes.starts_with(b"#EXTM3U"));

        let _ = std::fs::remove_dir_all(&data_dir);
    }
}

#[tokio::test]
async fn jellyfin_quality_renegotiation_sends_new_transcode_params_and_updates_playback_info() {
    use axum::extract::{Path as AxumPath, RawQuery};
    use axum::http::{HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::{get, post};
    use axum::Router;
    use std::sync::Mutex;

    struct MemCreds(Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0
                .lock()
                .unwrap()
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0.lock().unwrap().remove(key);
            Ok(())
        }
    }

    let recorded_playback_infos: Arc<Mutex<Vec<serde_json::Value>>> =
        Arc::new(Mutex::new(Vec::new()));
    let recorded_manifest_queries: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));

    let pb_store = Arc::clone(&recorded_playback_infos);
    let mq_store = Arc::clone(&recorded_manifest_queries);

    let app = Router::new()
        .route(
            "/Items/{id}/PlaybackInfo",
            post(
                move |AxumPath(id): AxumPath<String>,
                      headers: HeaderMap,
                      axum::Json(payload): axum::Json<serde_json::Value>| {
                    let pb_store = Arc::clone(&pb_store);
                    async move {
                        if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                            != Some("secret-q-token")
                        {
                            return (StatusCode::UNAUTHORIZED, "").into_response();
                        }
                        let max_br = payload
                            .get("MaxStreamingBitrate")
                            .and_then(|v| v.as_u64())
                            .unwrap_or(120_000_000);
                        let max_h = payload.get("MaxHeight").and_then(|v| v.as_u64());
                        pb_store.lock().unwrap().push(payload);

                        let mut transcoding_url =
                            format!("/videos/{id}/master.m3u8?PlaySessionId=ps-q&VideoBitRate={max_br}");
                        if let Some(h) = max_h {
                            transcoding_url.push_str(&format!("&MaxHeight={h}"));
                        }
                        let resp = serde_json::json!({
                            "PlaySessionId": "ps-q",
                            "MediaSources": [{
                                "Id": format!("ms-{id}"),
                                "Container": "mkv",
                                "Bitrate": 24_000_000u64,
                                "SupportsDirectPlay": true,
                                "TranscodingUrl": transcoding_url
                            }]
                        });
                        (StatusCode::OK, axum::Json(resp)).into_response()
                    }
                },
            ),
        )
        .route(
            "/videos/{id}/master.m3u8",
            get(move |headers: HeaderMap, RawQuery(q): RawQuery| {
                let mq_store = Arc::clone(&mq_store);
                async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok())
                        != Some("secret-q-token")
                    {
                        return (StatusCode::UNAUTHORIZED, "").into_response();
                    }
                    let query = q.unwrap_or_default();
                    mq_store.lock().unwrap().push(query);
                    let m3u8 = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg720_0.ts\n#EXT-X-ENDLIST\n";
                    (
                        StatusCode::OK,
                        [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                        m3u8,
                    )
                        .into_response()
                }
            }),
        )
        .route(
            "/videos/{id}/seg720_0.ts",
            get(|| async { (StatusCode::OK, b"TRANSCODED_720P_4MBPS_BYTES".as_slice()) }),
        )
        .route(
            "/Videos/{id}/stream",
            get(|| async { (StatusCode::OK, b"ORIGINAL_DIRECT_PLAY_MKV".as_slice()) })
                .head(|| async {
                    let mut resp = (StatusCode::OK, axum::body::Body::empty()).into_response();
                    resp.headers_mut().insert(
                        axum::http::header::CONTENT_LENGTH,
                        axum::http::HeaderValue::from_static("24"),
                    );
                    resp
                }),
        );

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let data_dir =
        std::env::temp_dir().join(format!("fira_issue9_{}_{}", std::process::id(), now_ms()));
    let _ = std::fs::remove_dir_all(&data_dir);
    let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
    creds.set("cred-jf-9", "secret-q-token").unwrap();
    let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

    let src_id = core
        .add_source(SourceConfig {
            id: None,
            name: "Mock Jellyfin Quality".to_string(),
            kind: SourceKind::Jellyfin,
            addresses: vec![format!("http://{addr}")],
            root_path: "/".to_string(),
            credential_ref: Some("cred-jf-9".to_string()),
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    core.library()
        .ingest_server_entries(
            src_id,
            vec![fira_library::ServerMediaEntry {
                uid: "tmdb:movie:9001".to_string(),
                kind: MediaKind::Movie,
                parent_uid: None,
                parent_title: None,
                parent_year: None,
                season_no: None,
                episode_no: None,
                title: "Quality Switch Movie".to_string(),
                original_title: None,
                year: Some(2024),
                overview: None,
                rating: None,
                duration_ms: 100_000,
                poster_path: None,
                backdrop_path: None,
                resolution_badge: Some("4K".to_string()),
                hdr_badge: None,
                video_codec: Some("HEVC".to_string()),
                external_id: "item-9".to_string(),
                container: "mkv".to_string(),
                size_bytes: 300_000_000,
                streams: Vec::new(),
                played: None,
                playback_position_ms: None,
                last_played_at_ms: None,
                is_favorite: None,
            }],
        )
        .await
        .unwrap();

    let movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    let target = core.resolve_playback(movies[0].id).await.unwrap();

    // 1. Query initial playback info via frozen get_setting channel
    let raw_info = core
        .get_setting(format!("{QUERY_PLAYBACK_INFO_PREFIX}{}", target.uri))
        .await
        .unwrap()
        .expect("playback info json");
    let initial_info: PlaybackStreamInfo = serde_json::from_str(&raw_info).unwrap();
    assert!(initial_info.transcodable);
    assert_eq!(initial_info.delivery_mode, "direct_play");
    assert_eq!(
        initial_info.version_label.as_deref(),
        Some("4K · HEVC · MKV")
    );
    assert_eq!(initial_info.requested_bitrate_bps, None);
    assert_eq!(initial_info.requested_max_height, None);

    // 2. Switch to 720p · 4 Mbps via frozen get_setting renegotiate channel
    let req_json = serde_json::to_string(&PlaybackQualityRequest {
        uri: target.uri.clone(),
        max_bitrate_bps: Some(4_000_000),
        max_height: Some(720),
    })
    .unwrap();
    let raw_720 = core
        .get_setting(format!("{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{req_json}"))
        .await
        .unwrap()
        .expect("renegotiated json");
    let info_720: PlaybackStreamInfo = serde_json::from_str(&raw_720).unwrap();
    assert_ne!(info_720.uri, target.uri);
    assert!(info_720.transcodable);
    assert_eq!(info_720.delivery_mode, "hls_transcode");
    assert_eq!(info_720.container, "m3u8");
    assert_eq!(info_720.requested_bitrate_bps, Some(4_000_000));
    assert_eq!(info_720.actual_bitrate_bps, Some(4_000_000));
    assert_eq!(info_720.requested_max_height, Some(720));

    // Verify upstream received the new PlaybackInfo transcode parameters
    {
        let calls = recorded_playback_infos.lock().unwrap();
        assert_eq!(calls.len(), 1);
        assert_eq!(calls[0]["MaxStreamingBitrate"], 4_000_000);
        assert_eq!(calls[0]["MaxHeight"], 720);
        assert_eq!(calls[0]["EnableDirectPlay"], false);
    }

    // Fetch manifest & first segment from the new loopback URI
    let m3u8 = reqwest::get(&info_720.uri)
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    let seg_rel = m3u8
        .lines()
        .find(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .expect("seg rel");
    let seg_bytes = reqwest::get(
        reqwest::Url::parse(&info_720.uri)
            .unwrap()
            .join(seg_rel)
            .unwrap(),
    )
    .await
    .unwrap()
    .bytes()
    .await
    .unwrap();
    assert_eq!(seg_bytes.as_ref(), b"TRANSCODED_720P_4MBPS_BYTES");
    {
        let queries = recorded_manifest_queries.lock().unwrap();
        assert_eq!(queries.len(), 1);
        assert!(
            queries[0].contains("VideoBitRate=4000000") && queries[0].contains("MaxHeight=720"),
            "unexpected upstream manifest query: {}",
            queries[0]
        );
    }

    // 3. Switch back to Original (null bitrate & height) using the newly issued URI
    let orig_req_json = serde_json::to_string(&PlaybackQualityRequest {
        uri: info_720.uri.clone(),
        max_bitrate_bps: None,
        max_height: None,
    })
    .unwrap();
    let raw_orig = core
        .get_setting(format!(
            "{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{orig_req_json}"
        ))
        .await
        .unwrap()
        .expect("original json");
    let info_orig: PlaybackStreamInfo = serde_json::from_str(&raw_orig).unwrap();
    assert_eq!(info_orig.delivery_mode, "direct_play");
    assert_eq!(info_orig.requested_bitrate_bps, None);
    assert_eq!(info_orig.requested_max_height, None);

    // 4. Local non-transcodable path reports transcodable=false and rejects renegotiation
    let local_info_raw = core
        .get_setting(format!("{QUERY_PLAYBACK_INFO_PREFIX}/movies/local_4k.mkv"))
        .await
        .unwrap()
        .expect("local info");
    let local_info: PlaybackStreamInfo = serde_json::from_str(&local_info_raw).unwrap();
    assert!(!local_info.transcodable);
    assert_eq!(local_info.delivery_mode, "local_file");

    let bad_req = serde_json::to_string(&PlaybackQualityRequest {
        uri: "/movies/local_4k.mkv".to_string(),
        max_bitrate_bps: Some(4_000_000),
        max_height: Some(720),
    })
    .unwrap();
    assert!(
        core.get_setting(format!("{QUERY_PLAYBACK_RENEGOTIATE_PREFIX}{bad_req}"))
            .await
            .is_err(),
        "non-transcodable local file must reject quality renegotiation"
    );

    let _ = std::fs::remove_dir_all(&data_dir);
}

#[test]
fn watched_threshold_and_resume_position_helpers_are_consistent() {
    // Issue #15: unified 92% watched threshold across 89%, 90%, 91%, 92%, and manual mark-watched.
    assert!(!compute_is_watched(false, 89_000, 100_000));
    assert!(!compute_is_watched(false, 90_000, 100_000));
    assert!(!compute_is_watched(false, 91_000, 100_000));
    assert!(compute_is_watched(false, 92_000, 100_000));
    assert!(compute_is_watched(false, 100_000, 100_000));
    assert!(compute_is_watched(true, 0, 100_000));
    assert!(compute_is_watched(true, 10_000, 100_000));

    // Issue #16: watched items reset resume position to 0; start_from_beginning always wins.
    assert_eq!(compute_resume_position_ms(95_000, true, false), 0);
    assert_eq!(compute_resume_position_ms(95_000, true, true), 0);
    assert_eq!(compute_resume_position_ms(50_000, false, false), 50_000);
    assert_eq!(compute_resume_position_ms(50_000, false, true), 0);
}

#[tokio::test]
async fn kids_profile_search_and_detail_enforce_rating_filter_end_to_end() {
    let dir = std::env::temp_dir().join(format!(
        "fira_issue1_kids_search_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = dir.join("movies");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(
        media_dir.join("Dragon Chronicles (2020).mkv"),
        vec![0u8; 2048],
    )
    .unwrap();
    std::fs::write(
        media_dir.join("Dragon Chronicles Kids (2021).mkv"),
        vec![0u8; 2048],
    )
    .unwrap();

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let owner = core.get_active_profile().await.unwrap();
    let kids = core
        .create_profile(CreateProfileInput {
            name: "Mia".into(),
            avatar_color: Some("#2EC4B6".into()),
            is_kids: true,
            max_rating: Some("PG".into()),
            pin: None,
        })
        .await
        .unwrap();

    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Movies".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(sid, false).await.unwrap();

    let items = core.library().list_media(None, 20, 0).await.unwrap();
    let r_movie = items
        .iter()
        .find(|m| m.title == "Dragon Chronicles")
        .expect("r movie");
    let pg_movie = items
        .iter()
        .find(|m| m.title == "Dragon Chronicles Kids")
        .expect("pg movie");

    core.set_manual_metadata_override(
        r_movie.id,
        ManualMetadataOverride {
            overlay_json: Some(serde_json::json!({"content_rating": "R"})),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    core.set_manual_metadata_override(
        pg_movie.id,
        ManualMetadataOverride {
            overlay_json: Some(serde_json::json!({"content_rating": "PG"})),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    // Switch to Kids profile: library, search (even with limit=1), detail, and playback block R-rated movie.
    core.set_active_profile(kids.id).await.unwrap();
    let kids_lib = core
        .list_media_for_profile(kids.id, None, None, 20, 0)
        .await
        .unwrap();
    assert_eq!(kids_lib.len(), 1);
    assert_eq!(kids_lib[0].id, pg_movie.id);

    let kids_search = core.search_media("Dragon Chronicles", 1).await.unwrap();
    assert_eq!(kids_search.len(), 1);
    assert_eq!(kids_search[0].id, pg_movie.id);

    let detail_err = core.get_media_detail(r_movie.id).await.unwrap_err();
    assert_eq!(detail_err.code, ErrorCode::PermissionDenied);
    let play_err = core.resolve_playback(r_movie.id).await.unwrap_err();
    assert_eq!(play_err.code, ErrorCode::PermissionDenied);

    // Switch back to adult Owner profile: search & detail succeed for R-rated movie.
    core.set_active_profile(owner.id).await.unwrap();
    let owner_search = core.search_media("Dragon Chronicles", 10).await.unwrap();
    assert_eq!(owner_search.len(), 2);
    assert!(core.get_media_detail(r_movie.id).await.is_ok());

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn member_and_owner_profiles_keep_completely_isolated_progress_across_all_views() {
    let dir = std::env::temp_dir().join(format!(
        "fira_issue2_profile_progress_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = dir.join("movies");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(media_dir.join("Interstellar (2014).mkv"), vec![0u8; 4096]).unwrap();

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let owner = core.get_active_profile().await.unwrap();
    let alex = core
        .create_profile(CreateProfileInput {
            name: "Alex".into(),
            avatar_color: Some("#3A86FF".into()),
            is_kids: false,
            max_rating: None,
            pin: None,
        })
        .await
        .unwrap();

    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Movies".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(sid, false).await.unwrap();

    let movie = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap()
        .pop()
        .expect("movie");

    // Create a custom library pointing at this source.
    let custom_lib = core
        .library()
        .create_custom_library(CustomLibraryInput {
            name: "Sci-Fi Vault".into(),
            content_type: "movie".into(),
            icon: "movie".into(),
            accent_color: None,
            cover_mode: "auto_collage".into(),
            custom_cover_path: None,
            default_view_mode: None,
            show_on_home: true,
            strict_kind: false,
            hide_for_kids: false,
            allowed_profile_ids: vec![],
            folders: vec![CustomLibraryFolderInput {
                source_id: sid.0,
                folder_path: String::new(),
            }],
        })
        .await
        .unwrap();

    // 1. Owner plays to 10:00 (600_000 / 3_600_000).
    core.set_active_profile(owner.id).await.unwrap();
    core.save_watch_progress_for_profile(
        Some(owner.id),
        WatchProgress {
            item_uid: movie.uid.0.clone(),
            position_ms: 600_000,
            duration_ms: 3_600_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 10_000,
            ..Default::default()
        },
    )
    .await
    .unwrap();

    assert_eq!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        600_000
    );
    assert_eq!(
        core.resolve_playback(movie.id)
            .await
            .unwrap()
            .resume_position_ms,
        600_000
    );
    let owner_cl = core
        .library()
        .list_custom_library_items(
            custom_lib.id,
            Some(owner.id),
            LibraryFilter {
                watched_state: WatchedStateFilter::InProgress,
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(owner_cl.len(), 1);
    assert_eq!(owner_cl[0].position_ms, 600_000);

    // 2. Switch to Alex: Alex has NO progress yet on any view!
    core.set_active_profile(alex.id).await.unwrap();
    assert!(core
        .list_continue_watching_for_profile(alex.id, 10)
        .await
        .unwrap()
        .is_empty());
    let alex_detail_0 = core.get_media_detail(movie.id).await.unwrap();
    assert_eq!(alex_detail_0.summary.position_ms, 0);
    assert!(!alex_detail_0.summary.is_watched);
    assert_eq!(
        core.resolve_playback(movie.id)
            .await
            .unwrap()
            .resume_position_ms,
        0
    );
    assert!(core
        .library()
        .list_custom_library_items(
            custom_lib.id,
            Some(alex.id),
            LibraryFilter {
                watched_state: WatchedStateFilter::InProgress,
                ..Default::default()
            },
        )
        .await
        .unwrap()
        .is_empty());

    // 3. Alex plays to 25:00 (1_500_000 / 3_600_000).
    core.save_watch_progress(WatchProgress {
        item_uid: movie.uid.0.clone(),
        position_ms: 1_500_000,
        duration_ms: 3_600_000,
        is_watched: false,
        play_count: 1,
        last_played_at: 20_000,
        ..Default::default()
    })
    .await
    .unwrap();

    let alex_cw = core
        .list_continue_watching_for_profile(alex.id, 10)
        .await
        .unwrap();
    assert_eq!(alex_cw.len(), 1);
    assert_eq!(alex_cw[0].position_ms, 1_500_000);
    assert_eq!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        1_500_000
    );
    assert_eq!(
        core.resolve_playback(movie.id)
            .await
            .unwrap()
            .resume_position_ms,
        1_500_000
    );
    let alex_cl = core
        .library()
        .list_custom_library_items(
            custom_lib.id,
            Some(alex.id),
            LibraryFilter {
                watched_state: WatchedStateFilter::InProgress,
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(alex_cl.len(), 1);
    assert_eq!(alex_cl[0].position_ms, 1_500_000);

    // 4. Switch back to Owner: Owner is STILL at 600_000 across all views!
    core.set_active_profile(owner.id).await.unwrap();
    assert_eq!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        600_000
    );
    assert_eq!(
        core.resolve_playback(movie.id)
            .await
            .unwrap()
            .resume_position_ms,
        600_000
    );
    let owner_cw = core
        .list_continue_watching_for_profile(owner.id, 10)
        .await
        .unwrap();
    assert_eq!(owner_cw.len(), 1);
    assert_eq!(owner_cw[0].position_ms, 600_000);

    // 5. Captured profile_id write while Owner is active still updates Alex, NOT Owner!
    core.save_watch_progress_for_profile(
        Some(alex.id),
        WatchProgress {
            item_uid: movie.uid.0.clone(),
            position_ms: 1_800_000,
            duration_ms: 3_600_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 30_000,
            ..Default::default()
        },
    )
    .await
    .unwrap();
    assert_eq!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        600_000
    );
    assert_eq!(
        core.get_media_detail_for_profile(movie.id, alex.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        1_800_000
    );

    // 6. Alex marks watched and clears progress without touching Owner!
    core.set_active_profile(alex.id).await.unwrap();
    core.clear_watch_progress(movie.id).await.unwrap();
    assert_eq!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .position_ms,
        0
    );
    core.set_item_watched(movie.id, true).await.unwrap();
    assert!(
        core.get_media_detail(movie.id)
            .await
            .unwrap()
            .summary
            .is_watched
    );
    assert_eq!(
        core.resolve_playback(movie.id)
            .await
            .unwrap()
            .resume_position_ms,
        0
    );

    // Owner is still at 600_000 and unwatched!
    core.set_active_profile(owner.id).await.unwrap();
    let owner_final = core.get_media_detail(movie.id).await.unwrap().summary;
    assert_eq!(owner_final.position_ms, 600_000);
    assert!(!owner_final.is_watched);

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn multi_version_resolution_returns_full_paths_and_falls_back_when_preferred_moved() {
    let dir = std::env::temp_dir().join(format!(
        "fira_issue6_multiversion_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let disk_a = dir.join("disk_4k");
    let disk_b = dir.join("disk_1080p");
    std::fs::create_dir_all(&disk_a).unwrap();
    std::fs::create_dir_all(&disk_b).unwrap();

    let file_4k = disk_a.join("Inception (2010) 2160p HDR10.mkv");
    let file_1080 = disk_b.join("Inception (2010) 1080p.mkv");
    let sub_1080 = disk_b.join("Inception (2010) 1080p.en.srt");
    std::fs::write(&file_4k, vec![0u8; 8192]).unwrap();
    std::fs::write(&file_1080, vec![0u8; 4096]).unwrap();
    std::fs::write(&sub_1080, "1\n00:00:01,000 --> 00:00:03,000\nHello\n").unwrap();

    // Confirm CWD != media source directories.
    let cwd = std::env::current_dir().unwrap();
    assert_ne!(cwd, disk_a);
    assert_ne!(cwd, disk_b);

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let sid_a = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "USB 4K".into(),
            addresses: vec![disk_a.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    let sid_b = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "SSD 1080p".into(),
            addresses: vec![disk_b.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(sid_a, false).await.unwrap();
    core.scan_source(sid_b, false).await.unwrap();

    let movie = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap()
        .pop()
        .expect("merged movie");
    let versions = core.list_item_versions(movie.id).await.unwrap();
    assert_eq!(versions.len(), 2);

    let v_1080 = versions
        .iter()
        .find(|v| v.source_id == sid_b)
        .expect("1080p version");

    // Explicit file_id resolution returns full absolute path + sidecar subtitle (never source-relative path).
    let explicit = core
        .resolve_playback_for_file(movie.id, v_1080.file_id)
        .await
        .unwrap();
    assert!(Path::new(&explicit.uri).is_absolute());
    assert!(Path::new(&explicit.uri).exists());
    assert!(explicit.uri.contains("1080p"));
    assert!(!explicit.external_subtitles.is_empty());

    // Move/remove preferred 4K file -> auto-playback falls back to remaining 1080p version with full absolute path.
    std::fs::remove_file(&file_4k).unwrap();
    let fallback = core.resolve_playback(movie.id).await.unwrap();
    assert!(Path::new(&fallback.uri).is_absolute());
    assert!(Path::new(&fallback.uri).exists());
    assert!(fallback.uri.contains("1080p"));

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn watched_state_agrees_between_local_db_and_jellyfin_plex_at_89_90_91_92_and_manual() {
    use axum::{
        extract::{Query, State},
        routing::{get, post},
        Json, Router,
    };
    use std::sync::Mutex;

    #[derive(Default)]
    struct RecordedCalls {
        jellyfin_is_played: Vec<(u64, bool)>,
        plex_scrobbles: usize,
        plex_timelines: Vec<u64>,
    }

    let state = Arc::new(Mutex::new(RecordedCalls::default()));
    let app = Router::new()
        .without_v07_checks()
        .route(
            "/Sessions/Playing/Stopped",
            post(
                |State(st): State<Arc<Mutex<RecordedCalls>>>,
                 Json(body): Json<serde_json::Value>| async move {
                    let ticks = body
                        .get("PositionTicks")
                        .and_then(|v| v.as_u64())
                        .unwrap_or(0);
                    let is_played = body
                        .get("IsPlayed")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(false);
                    st.lock()
                        .unwrap()
                        .jellyfin_is_played
                        .push((ticks / 10_000, is_played));
                    axum::http::StatusCode::NO_CONTENT
                },
            ),
        )
        .route(
            "/:/timeline",
            get(
                |State(st): State<Arc<Mutex<RecordedCalls>>>,
                 Query(q): Query<HashMap<String, String>>| async move {
                    let time_ms = q
                        .get("time")
                        .and_then(|s| s.parse::<u64>().ok())
                        .unwrap_or(0);
                    st.lock().unwrap().plex_timelines.push(time_ms);
                    axum::http::StatusCode::OK
                },
            ),
        )
        .route(
            "/:/scrobble",
            get(|State(st): State<Arc<Mutex<RecordedCalls>>>| async move {
                st.lock().unwrap().plex_scrobbles += 1;
                axum::http::StatusCode::OK
            }),
        )
        .with_state(state.clone());

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_task = tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    let base_url = format!("http://{addr}");

    struct StaticTokenCreds(String);
    impl CredentialStore for StaticTokenCreds {
        fn get(&self, _key: &str) -> Option<String> {
            Some(self.0.clone())
        }
        fn set(&self, _key: &str, _value: &str) -> Result<()> {
            Ok(())
        }
        fn delete(&self, _key: &str) -> Result<()> {
            Ok(())
        }
    }

    let dir = std::env::temp_dir().join(format!(
        "fira_issue15_threshold_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let core = FiraCore::open(
        dir.join("data"),
        Some(Arc::new(StaticTokenCreds("tok123".into()))),
    )
    .await
    .unwrap();

    let jf_sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Jellyfin,
            name: "Mock Jellyfin".into(),
            addresses: vec![base_url.clone()],
            root_path: String::new(),
            credential_ref: Some("cred_jf_test".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    let _ = core
        .library()
        .ingest_server_entries(
            jf_sid,
            vec![fira_library::ServerMediaEntry {
                uid: "server:jellyfin:mock:jf_movie_1".into(),
                kind: MediaKind::Movie,
                parent_uid: None,
                parent_title: None,
                parent_year: None,
                season_no: None,
                episode_no: None,
                title: "Threshold Test".into(),
                original_title: None,
                year: Some(2024),
                overview: None,
                rating: None,
                duration_ms: 100_000,
                poster_path: None,
                backdrop_path: None,
                resolution_badge: Some("1080p".into()),
                hdr_badge: None,
                video_codec: Some("h264".into()),
                external_id: "jf_movie_1".into(),
                container: "mkv".into(),
                size_bytes: 1024,
                streams: vec![],
                played: Some(false),
                playback_position_ms: Some(0),
                last_played_at_ms: None,
                is_favorite: Some(false),
            }],
        )
        .await
        .unwrap();

    let movie = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap()
        .pop()
        .expect("jf movie");

    // Test 89%, 90%, 91%, 92%: local SQLite and Jellyfin remote writeback must agree at every point!
    for (pct, expected_watched) in [(89u64, false), (90, false), (91, false), (92, true)] {
        let pos = pct * 1_000;
        core.save_watch_progress(WatchProgress {
            item_uid: movie.uid.0.clone(),
            position_ms: pos,
            duration_ms: 100_000,
            is_watched: false,
            play_count: 1,
            last_played_at: 1000 + pct as i64,
            ..Default::default()
        })
        .await
        .unwrap();

        let local = core
            .library()
            .watch_progress(movie.uid.0.clone())
            .await
            .unwrap()
            .expect("saved progress");
        assert_eq!(
            local.is_watched, expected_watched,
            "local DB watched mismatch at {pct}%"
        );
    }

    // Wait briefly for spawned Jellyfin HTTP writeback tasks to land.
    for _ in 0..40 {
        if state.lock().unwrap().jellyfin_is_played.len() >= 4 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
    {
        let recorded = state.lock().unwrap();
        assert_eq!(recorded.jellyfin_is_played.len(), 4);
        for (pos, is_played) in &recorded.jellyfin_is_played {
            let expected = *pos >= 92_000;
            assert_eq!(
                *is_played, expected,
                "Jellyfin IsPlayed mismatch at position {pos}ms"
            );
        }
    }

    // Plex direct helper: 89/90/91% must NOT scrobble; 92% and manual is_watched=true MUST scrobble!
    for pos in [89_000u64, 90_000, 91_000] {
        media_server::plex_report_progress(&base_url, "ptok", "rk1", pos, 100_000, false)
            .await
            .unwrap();
    }
    assert_eq!(state.lock().unwrap().plex_scrobbles, 0);

    media_server::plex_report_progress(&base_url, "ptok", "rk1", 92_000, 100_000, false)
        .await
        .unwrap();
    assert_eq!(state.lock().unwrap().plex_scrobbles, 1);

    media_server::plex_report_progress(&base_url, "ptok", "rk1", 10_000, 100_000, true)
        .await
        .unwrap();
    assert_eq!(state.lock().unwrap().plex_scrobbles, 2);

    server_task.abort();
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn watched_movie_resumes_at_zero_online_and_from_offline_cache_and_iso() {
    let dir = std::env::temp_dir().join(format!(
        "fira_issue16_watched_resume_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = dir.join("movies");
    let cache_dir = dir.join("offline_cache");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&cache_dir).unwrap();

    let video_path = media_dir.join("Dune (2021).mkv");
    let iso_path = media_dir.join("Blade Runner (1982).iso");
    std::fs::write(&video_path, vec![0u8; 4096]).unwrap();
    std::fs::write(&iso_path, vec![0u8; 4096]).unwrap();

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(sid, false).await.unwrap();

    let items = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    let dune = items.iter().find(|m| m.title == "Dune").expect("dune");
    let br = items
        .iter()
        .find(|m| m.title == "Blade Runner")
        .expect("iso movie");

    // Save 95/100s progress (watched = true) for both movies.
    for item in [dune, br] {
        core.save_watch_progress(WatchProgress {
            item_uid: item.uid.0.clone(),
            position_ms: 95_000,
            duration_ms: 100_000,
            is_watched: true,
            play_count: 1,
            last_played_at: 5_000,
            ..Default::default()
        })
        .await
        .unwrap();
    }

    // 1. Online / regular playback returns resume_position_ms == 0.
    let online_target = core.resolve_playback(dune.id).await.unwrap();
    assert_eq!(online_target.resume_position_ms, 0);

    // 2. Local ISO playback returns resume_position_ms == 0.
    let iso_target = core.resolve_playback(br.id).await.unwrap();
    assert_eq!(iso_target.container, "iso");
    assert_eq!(iso_target.resume_position_ms, 0);

    // 3. Completed offline cache hit ALSO returns resume_position_ms == 0!
    let cached_file = cache_dir.join("item_dune.mkv");
    std::fs::write(&cached_file, vec![1u8; 4096]).unwrap();
    core.library()
        .upsert_offline_download(OfflineDownloadRecord {
            item_id: dune.id,
            item_uid: dune.uid.0.clone(),
            file_id: None,
            title: dune.title.clone(),
            subtitle: None,
            container: "mkv".into(),
            poster_path: None,
            local_path: cached_file.to_string_lossy().to_string(),
            status: OfflineStatus::Completed,
            bytes_done: 4096,
            bytes_total: 4096,
            source_fingerprint: None,
            reserved_bytes: 0,
            error: None,
            updated_at: 6_000,
        })
        .await
        .unwrap();

    let offline_target = core.resolve_playback(dune.id).await.unwrap();
    assert_eq!(offline_target.uri, cached_file.to_string_lossy());
    assert_eq!(offline_target.resume_position_ms, 0);

    let _ = std::fs::remove_dir_all(&dir);
}


#[tokio::test]
async fn scan_and_live_sidecar_subtitles_and_profile_versions_stay_consistent() {
    let base = std::env::temp_dir().join(format!(
        "fira_v057_sidecar_and_profile_{}_{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    let _ = std::fs::remove_dir_all(&base);
    let media_dir = base.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    for name in [
        "Movie.mkv",
        "Movie.zh-Hans.forced.srt",
        "Movie2.mkv",
        "Movie2.srt",
        "MovieExtra.srt",
        "Movie.2024.mkv",
        "Movie.2024.zh.srt",
    ] {
        std::fs::write(media_dir.join(name), b"payload").unwrap();
    }

    let core = FiraCore::open(base.join("data"), None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(sid, false).await.unwrap();

    let movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .unwrap();
    let movie = movies
        .iter()
        .find(|m| m.title.eq_ignore_ascii_case("Movie") && m.year.is_none())
        .expect("Movie.mkv item");

    // Drop a brand-new sibling subtitle AFTER scan to verify live sidecar discovery uses
    // the exact same strict matcher & sibling video disambiguation.
    std::fs::write(media_dir.join("Movie forced.srt"), b"live").unwrap();
    std::fs::write(media_dir.join("Movie.2024.en.srt"), b"other-movie").unwrap();

    let target = core.resolve_playback(movie.id).await.unwrap();
    let mut sub_titles: Vec<String> = target
        .external_subtitles
        .iter()
        .map(|s| s.title.clone())
        .collect();
    sub_titles.sort();
    assert_eq!(
        sub_titles,
        vec!["Movie forced.srt", "Movie.zh-Hans.forced.srt"]
    );

    // Profile filtering consistency across list_item_versions / select_best_version / resolve_playback_for_file_and_profile
    let versions = core.list_item_versions(movie.id).await.unwrap();
    assert_eq!(versions.len(), 1);
    let file_id = versions[0].file_id;

    core.set_manual_metadata_override(
        movie.id,
        ManualMetadataOverride {
            overlay_json: Some(serde_json::json!({ "content_rating": "R" })),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    let kids = core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "Kids".to_string(),
            avatar_color: None,
            is_kids: true,
            max_rating: Some("PG".to_string()),
            pin: None,
        })
        .await
        .unwrap();

    let err_ver = core
        .list_item_versions_for_profile(movie.id, kids.id)
        .await
        .unwrap_err();
    assert_eq!(err_ver.code, ErrorCode::PermissionDenied);

    let err_play = core
        .resolve_playback_for_file_and_profile(movie.id, file_id, kids.id)
        .await
        .unwrap_err();
    assert_eq!(err_play.code, ErrorCode::PermissionDenied);

    core.set_active_profile(kids.id).await.unwrap();
    assert_eq!(
        core.list_item_versions(movie.id).await.unwrap_err().code,
        ErrorCode::PermissionDenied
    );
    assert_eq!(
        core.select_best_version(movie.id, true)
            .await
            .unwrap_err()
            .code,
        ErrorCode::PermissionDenied
    );

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn resolve_playback_for_file_and_profile_uses_selected_version_dv_fields() {
    let base = std::env::temp_dir().join(format!(
        "fira_core_dv_versions_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let media_dir = base.join("media");
    let data_dir = base.join("data");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::write(media_dir.join("Film.2025.2160p.P81.mkv"), b"p81").unwrap();
    std::fs::write(media_dir.join("Film.2025.2160p.P5.mp4"), b"p5").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "DV Test".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let shared_nfo = || {
        Some(fira_scanner::ParsedNfo {
            kind: Some(fira_scanner::NfoKind::Movie),
            title: Some("DV MultiVersion".into()),
            year: Some(2025),
            tmdb_id: Some(777_123),
            ..Default::default()
        })
    };
    core.library()
        .ingest_scanned_videos(
            sid,
            vec![
                fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Film.2025.2160p.P81.mkv").unwrap(),
                    size: 30_000_000_000,
                    mtime_ms: 1_000,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Film.2025.2160p.P81.mkv",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(8),
                        dv_compat_id: Some(1),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
                fira_scanner::ScannedVideo {
                    path: VfsPath::parse("Film.2025.2160p.P5.mp4").unwrap(),
                    size: 12_000_000_000,
                    mtime_ms: 2_000,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "Film.2025.2160p.P5.mp4",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mp4".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(5),
                        dv_compat_id: Some(0),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_episode_thumb: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                },
            ],
        )
        .await
        .unwrap();

    let movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    assert_eq!(movies.len(), 1);
    let movie_id = movies[0].id;
    let owner = core.get_active_profile().await.unwrap();

    // Primary version is larger P8.1 MKV
    let primary_target = core
        .resolve_playback_for_profile(movie_id, owner.id)
        .await
        .unwrap();
    assert_eq!(primary_target.dolby_vision_profile, Some(8));
    assert_eq!(primary_target.dolby_vision_compat_id, Some(1));

    // Explicit selection of smaller P5 MP4 MUST return P5 (5, 0), NOT primary detail's (8, 1)!
    let versions = core
        .list_item_versions_for_profile(movie_id, owner.id)
        .await
        .unwrap();
    let p5_version = versions
        .iter()
        .find(|v| v.path.ends_with("P5.mp4"))
        .unwrap();
    let p5_target = core
        .resolve_playback_for_file_and_profile(movie_id, p5_version.file_id, owner.id)
        .await
        .unwrap();
    assert_eq!(p5_target.dolby_vision_profile, Some(5));
    assert_eq!(p5_target.dolby_vision_compat_id, Some(0));

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn incremental_rescan_lazily_backfills_v18_dv_profile_and_compat_id() {
    fn mkbox(fourcc: &[u8; 4], body: &[u8]) -> Vec<u8> {
        let mut out = Vec::with_capacity(8 + body.len());
        out.extend_from_slice(&((8 + body.len()) as u32).to_be_bytes());
        out.extend_from_slice(fourcc);
        out.extend_from_slice(body);
        out
    }
    let build_p81_mp4 = || {
        let mut dv_rec = [0u8; 24];
        dv_rec[0] = 1;
        dv_rec[2] = 8 << 1;
        dv_rec[3] = (6 << 3) | 0x05;
        dv_rec[4] = 1 << 4;
        let mut mvhd_body = vec![0u8; 20];
        mvhd_body[12..16].copy_from_slice(&1000u32.to_be_bytes());
        mvhd_body[16..20].copy_from_slice(&90_000u32.to_be_bytes());
        let mut tkhd_body = vec![0u8; 84];
        tkhd_body[12..16].copy_from_slice(&1u32.to_be_bytes());
        tkhd_body[76..80].copy_from_slice(&(3840u32 << 16).to_be_bytes());
        tkhd_body[80..84].copy_from_slice(&(2160u32 << 16).to_be_bytes());
        let mut hdlr_v = vec![0u8; 12];
        hdlr_v[8..12].copy_from_slice(b"vide");
        let mut entry_body = vec![0u8; 78];
        entry_body[24..26].copy_from_slice(&3840u16.to_be_bytes());
        entry_body[26..28].copy_from_slice(&2160u16.to_be_bytes());
        entry_body.extend(mkbox(b"dvcC", &dv_rec));
        let mut stsd_body = vec![0u8; 8];
        stsd_body[7] = 1;
        stsd_body.extend(mkbox(b"hev1", &entry_body));
        let minf = mkbox(b"minf", &mkbox(b"stbl", &mkbox(b"stsd", &stsd_body)));
        let mut mdia = mkbox(b"hdlr", &hdlr_v);
        mdia.extend(minf);
        let mut trak = mkbox(b"tkhd", &tkhd_body);
        trak.extend(mkbox(b"mdia", &mdia));
        let mut moov = mkbox(b"mvhd", &mvhd_body);
        moov.extend(mkbox(b"trak", &trak));
        let mut out = mkbox(b"ftyp", b"isom\0\0\x02\0isom");
        out.extend(mkbox(b"moov", &moov));
        out
    };

    let base = std::env::temp_dir().join(format!(
        "fira_core_v18_dv_backfill_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let media_dir = base.join("media");
    let data_dir = base.join("data");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&data_dir).unwrap();

    let dv_bytes = build_p81_mp4();
    std::fs::write(media_dir.join("Dune.2024.2160p.DV.mp4"), &dv_bytes).unwrap();
    std::fs::write(media_dir.join("Plain.2024.1080p.mkv"), b"not-dv-payload").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "BackfillLocal".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let first = core.scan_source(sid, true).await.unwrap();
    assert_eq!(first.added, 2);

    // Simulate a v0.5.8 (v18) DB upgraded by Migration 19: hdr_type='dolby_vision' with
    // dv_profile = NULL and dv_compat_id = NULL, while file (size, mtime_ms) is unchanged!
    let known_before = core.library().list_known_source_files(sid).await.unwrap();
    let (dv_size, dv_mtime) = known_before["Dune.2024.2160p.DV.mp4"];
    core.library()
        .ingest_scanned_videos(
            sid,
            vec![fira_scanner::ScannedVideo {
                path: VfsPath::parse("Dune.2024.2160p.DV.mp4").unwrap(),
                size: dv_size,
                mtime_ms: dv_mtime,
                parsed: fira_scanner::filename::parse_video_filename(
                    "Dune.2024.2160p.DV.mp4",
                    None,
                ),
                nfo: None,
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mp4".into(),
                    duration_ms: 90_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: None,
                    dv_compat_id: None,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();

    let movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    let dune = movies.iter().find(|m| m.title == "Dune").expect("dune");
    let before_detail = core.library().get_media_detail(dune.id).await.unwrap();
    assert_eq!(before_detail.dv_profile, None);
    assert_eq!(before_detail.dv_compat_id, None);

    // One normal incremental scan with probe_headers=true must backfill ONLY the DV file!
    let backfill = core.scan_source(sid, true).await.unwrap();
    assert_eq!(backfill.added, 0);
    assert_eq!(backfill.updated, 1);
    let after_detail = core.library().get_media_detail(dune.id).await.unwrap();
    assert_eq!(after_detail.dv_profile, Some(8));
    assert_eq!(after_detail.dv_compat_id, Some(1));

    // Subsequent incremental scan must skip both files cleanly (0 updates).
    let steady = core.scan_source(sid, true).await.unwrap();
    assert_eq!(steady.added, 0);
    assert_eq!(steady.updated, 0);

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn renegotiate_playback_quality_preserves_active_hls_token_and_origin_on_failure() {
    use axum::extract::{Path as AxumPath, RawQuery};
    use axum::http::{HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::{delete, get, post};
    use axum::Router;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Mutex;

    struct MemCreds(Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            if let Ok(mut m) = self.0.lock() {
                m.insert(key.to_string(), secret.to_string());
            }
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            if let Ok(mut m) = self.0.lock() {
                m.remove(key);
            }
            Ok(())
        }
    }

    // Mode: 0 = HLS ok, 1 = HTTP 500 error, 2 = direct-play-only (fails want_transcode && !is_hls)
    let mode = Arc::new(AtomicUsize::new(0));
    let stop_calls = Arc::new(AtomicUsize::new(0));
    let session_counter = Arc::new(AtomicUsize::new(1));

    let mode_pb = Arc::clone(&mode);
    let sc_pb = Arc::clone(&session_counter);
    let stops_del = Arc::clone(&stop_calls);

    let app = Router::new()
        .route(
            "/Items/{id}/PlaybackInfo",
            post(
                move |AxumPath(id): AxumPath<String>,
                      axum::Json(payload): axum::Json<serde_json::Value>| {
                    let mode = Arc::clone(&mode_pb);
                    let sc = Arc::clone(&sc_pb);
                    async move {
                        match mode.load(Ordering::SeqCst) {
                            1 => (StatusCode::INTERNAL_SERVER_ERROR, "upstream boom")
                                .into_response(),
                            2 => {
                                // Returns direct-play only without TranscodingUrl when transcode was requested
                                let resp = serde_json::json!({
                                    "PlaySessionId": "ps-direct-only",
                                    "MediaSources": [{
                                        "Id": format!("ms-{id}"),
                                        "Container": "mkv",
                                        "Bitrate": 24_000_000u64,
                                        "SupportsDirectPlay": true
                                    }]
                                });
                                (StatusCode::OK, axum::Json(resp)).into_response()
                            }
                            _ => {
                                let sid = sc.fetch_add(1, Ordering::SeqCst);
                                let max_br = payload
                                    .get("MaxStreamingBitrate")
                                    .and_then(|v| v.as_u64())
                                    .unwrap_or(120_000_000);
                                let transcoding_url = format!(
                                    "/videos/{id}/master.m3u8?PlaySessionId=ps-{sid}&VideoBitRate={max_br}"
                                );
                                let resp = serde_json::json!({
                                    "PlaySessionId": format!("ps-{sid}"),
                                    "MediaSources": [{
                                        "Id": format!("ms-{id}"),
                                        "Container": "mkv",
                                        "Bitrate": 24_000_000u64,
                                        "SupportsDirectPlay": true,
                                        "TranscodingUrl": transcoding_url
                                    }]
                                });
                                (StatusCode::OK, axum::Json(resp)).into_response()
                            }
                        }
                    }
                },
            ),
        )
        .route(
            "/videos/{id}/master.m3u8",
            get(|_q: RawQuery| async {
                let m3u8 = "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n";
                (
                    StatusCode::OK,
                    [(axum::http::header::CONTENT_TYPE, "application/vnd.apple.mpegurl")],
                    m3u8,
                )
            }),
        )
        .route(
            "/videos/{id}/seg0.ts",
            get(|| async { (StatusCode::OK, b"LIVE_HLS_SEGMENT".as_slice()) }),
        )
        .route(
            "/Videos/{id}/stream",
            get(|| async { (StatusCode::OK, b"DIRECT_PLAY".as_slice()) }),
        )
        .route(
            "/Videos/ActiveEncodings",
            delete(move |_headers: HeaderMap| {
                let stops = Arc::clone(&stops_del);
                async move {
                    stops.fetch_add(1, Ordering::SeqCst);
                    StatusCode::NO_CONTENT
                }
            }),
        )
        .route("/Sessions/Playing", post(|| async { StatusCode::NO_CONTENT }))
        .route(
            "/Sessions/Playing/Stopped",
            post(|| async { StatusCode::NO_CONTENT }),
        );

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server_task = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let data_dir = std::env::temp_dir().join(format!(
        "fira_reneg_preserve_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&data_dir);
    let creds = Arc::new(MemCreds(Mutex::new(HashMap::new())));
    creds.set("cred-jf-reneg", "tok-reneg").unwrap();
    let core = FiraCore::open(&data_dir, Some(creds)).await.unwrap();

    let src_id = core
        .add_source(SourceConfig {
            id: None,
            name: "Mock JF Reneg".into(),
            kind: SourceKind::Jellyfin,
            addresses: vec![format!("http://{addr}")],
            root_path: "/".into(),
            credential_ref: Some("cred-jf-reneg".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    core.library()
        .ingest_server_entries(
            src_id,
            vec![fira_library::ServerMediaEntry {
                uid: "tmdb:movie:9099".into(),
                kind: MediaKind::Movie,
                parent_uid: None,
                parent_title: None,
                parent_year: None,
                season_no: None,
                episode_no: None,
                title: "Reneg Test".into(),
                original_title: None,
                year: Some(2025),
                overview: None,
                rating: None,
                duration_ms: 100_000,
                poster_path: None,
                backdrop_path: None,
                resolution_badge: Some("4K".into()),
                hdr_badge: None,
                video_codec: Some("HEVC".into()),
                external_id: "item-reneg".into(),
                container: "mkv".into(),
                size_bytes: 100_000_000,
                streams: Vec::new(),
                played: None,
                playback_position_ms: None,
                last_played_at_ms: None,
                is_favorite: None,
            }],
        )
        .await
        .unwrap();

    let movie = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap()
        .remove(0);
    let initial = core.resolve_playback(movie.id).await.unwrap();

    // 1. Establish active HLS transcode session (720p)
    let hls_720 = core
        .renegotiate_playback_quality(PlaybackQualityRequest {
            uri: initial.uri.clone(),
            max_bitrate_bps: Some(4_000_000),
            max_height: Some(720),
        })
        .await
        .unwrap();
    assert_eq!(hls_720.delivery_mode, "hls_transcode");
    assert!(core.proxy().is_token_live(&hls_720.uri));

    // 2. Fail next renegotiation with upstream HTTP 500 -> old HLS token, server session,
    //    and playback_streams TranscodeOrigin MUST remain intact!
    mode.store(1, Ordering::SeqCst);
    assert!(core
        .renegotiate_playback_quality(PlaybackQualityRequest {
            uri: hls_720.uri.clone(),
            max_bitrate_bps: Some(8_000_000),
            max_height: Some(1080),
        })
        .await
        .is_err());
    assert_eq!(stop_calls.load(Ordering::SeqCst), 0);
    assert!(core.proxy().is_token_live(&hls_720.uri));
    assert_eq!(
        reqwest::get(&hls_720.uri).await.unwrap().status(),
        StatusCode::OK
    );
    assert!(core.get_playback_stream_info(&hls_720.uri).transcodable);

    // 3. Fail next renegotiation via `want_transcode && !is_hls` -> old HLS token & origin STILL intact!
    mode.store(2, Ordering::SeqCst);
    let err = core
        .renegotiate_playback_quality(PlaybackQualityRequest {
            uri: hls_720.uri.clone(),
            max_bitrate_bps: Some(8_000_000),
            max_height: Some(1080),
        })
        .await
        .unwrap_err();
    assert_eq!(err.code, ErrorCode::Unsupported);
    assert_eq!(stop_calls.load(Ordering::SeqCst), 0);
    assert!(core.proxy().is_token_live(&hls_720.uri));
    assert!(core.get_playback_stream_info(&hls_720.uri).transcodable);

    // 4. Restore server to succeed -> retry on the STILL-preserved old URI succeeds AND THEN
    //    stops the old transcode session and releases the old proxy token!
    mode.store(0, Ordering::SeqCst);
    let hls_1080 = core
        .renegotiate_playback_quality(PlaybackQualityRequest {
            uri: hls_720.uri.clone(),
            max_bitrate_bps: Some(8_000_000),
            max_height: Some(1080),
        })
        .await
        .unwrap();
    assert_ne!(hls_1080.uri, hls_720.uri);
    assert!(core.proxy().is_token_live(&hls_1080.uri));
    assert!(!core.proxy().is_token_live(&hls_720.uri));
    assert_eq!(stop_calls.load(Ordering::SeqCst), 1);

    server_task.abort();
    let _ = std::fs::remove_dir_all(&data_dir);
}

#[tokio::test]
async fn resolve_playback_for_profile_blocks_private_nsfw_and_preserves_allowed_dv_on_offline_fallback(
) {
    let base = std::env::temp_dir().join(format!(
        "fira_core_nsfw_offline_dv_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let nsfw_dir = base.join("nsfw");
    let blocked_dir = base.join("blocked");
    let allowed_dir = base.join("allowed");
    let data_dir = base.join("data");
    std::fs::create_dir_all(&nsfw_dir).unwrap();
    std::fs::create_dir_all(&blocked_dir).unwrap();
    std::fs::create_dir_all(&allowed_dir).unwrap();
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::write(nsfw_dir.join("Secret.2025.mp4"), b"nsfw").unwrap();
    std::fs::write(blocked_dir.join("Movie.2025.2160p.P5.mp4"), b"p5").unwrap();
    std::fs::write(allowed_dir.join("Movie.2025.1080p.P81.mkv"), b"p81").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let owner = core.get_active_profile().await.unwrap();
    let kids = core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "Kids".into(),
            avatar_color: None,
            is_kids: true,
            max_rating: Some("PG".into()),
            pin: None,
        })
        .await
        .unwrap();
    let r_profile = core
        .library()
        .create_profile(fira_library::CreateProfileInput {
            name: "RProfile".into(),
            avatar_color: None,
            is_kids: false,
            max_rating: Some("R".into()),
            pin: None,
        })
        .await
        .unwrap();

    let mut nsfw_cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "NSFW".into(),
        addresses: vec![nsfw_dir.to_string_lossy().to_string()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    nsfw_cfg.set_is_nsfw(true);
    let sid_nsfw = core.add_source(nsfw_cfg).await.unwrap();
    core.scan_source(sid_nsfw, false).await.unwrap();
    let nsfw_item = core
        .library()
        .list_nsfw_media(fira_library::NsfwLibraryFilter::default())
        .await
        .unwrap()
        .remove(0);

    // Kids & R-limited profiles MUST receive PermissionDenied from resolve_playback_for_profile!
    for pid in [kids.id, r_profile.id] {
        let err = core
            .resolve_playback_for_profile(nsfw_item.summary.id, pid)
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::PermissionDenied);
    }
    assert!(core
        .resolve_playback_for_profile(nsfw_item.summary.id, owner.id)
        .await
        .is_ok());

    // Multi-version blocked source (P5) + allowed source (P8.1) + offline cache without file_id
    let sid_blocked = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Blocked".into(),
            addresses: vec![blocked_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    let sid_allowed = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Allowed".into(),
            addresses: vec![allowed_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.library()
        .set_profile_blocked_sources(kids.id, vec![sid_blocked.0])
        .await
        .unwrap();

    let shared_nfo = || {
        Some(fira_scanner::ParsedNfo {
            kind: Some(fira_scanner::NfoKind::Movie),
            title: Some("OfflineDvFallback".into()),
            year: Some(2025),
            tmdb_id: Some(888_456),
            ..Default::default()
        })
    };
    core.library()
        .ingest_scanned_videos(
            sid_blocked,
            vec![fira_scanner::ScannedVideo {
                path: VfsPath::parse("Movie.2025.2160p.P5.mp4").unwrap(),
                size: 30_000_000_000,
                mtime_ms: 100,
                parsed: fira_scanner::filename::parse_video_filename(
                    "Movie.2025.2160p.P5.mp4",
                    None,
                ),
                nfo: shared_nfo(),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mp4".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: Some(5),
                    dv_compat_id: Some(0),
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();
    core.library()
        .ingest_scanned_videos(
            sid_allowed,
            vec![fira_scanner::ScannedVideo {
                path: VfsPath::parse("Movie.2025.1080p.P81.mkv").unwrap(),
                size: 8_000_000_000,
                mtime_ms: 101,
                parsed: fira_scanner::filename::parse_video_filename(
                    "Movie.2025.1080p.P81.mkv",
                    None,
                ),
                nfo: shared_nfo(),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(1920),
                    height: Some(1080),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: Some(8),
                    dv_compat_id: Some(1),
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();

    let mv = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap()
        .into_iter()
        .find(|m| m.title == "OfflineDvFallback")
        .expect("mv");
    let kids_target = core
        .resolve_playback_for_profile(mv.id, kids.id)
        .await
        .unwrap();
    assert_eq!(kids_target.dolby_vision_profile, Some(8));
    assert_eq!(kids_target.dolby_vision_compat_id, Some(1));
    assert!(kids_target.uri.contains("P81.mkv"));

    let _ = std::fs::remove_dir_all(&base);
}
