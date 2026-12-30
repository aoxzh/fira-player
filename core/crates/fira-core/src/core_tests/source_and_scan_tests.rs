// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]

use crate::scan_service::{cache_remote_sidecar, scan_selected_paths};
use crate::*;
use fira_enrich::{ArtworkCache, ArtworkKind};
use fira_scanner::ScanOptions;
use fira_types::*;
use fira_vfs::{LocalVfs, Vfs, VfsPath};
use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::sync::atomic::Ordering;
use std::sync::Arc;

#[tokio::test]
async fn local_browse_update_sidecar_and_direct_playback_work() {
    let base_tmp =
        std::env::temp_dir().join(format!("fira_core_nas_test_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&base_tmp);
    let data_dir = base_tmp.join("data");
    let media_dir = base_tmp.join("media");
    let movie_dir = media_dir.join("Dune");
    std::fs::create_dir_all(&movie_dir).expect("mkdir movie");
    std::fs::create_dir_all(media_dir.join("@eaDir")).expect("mkdir sysdir");
    std::fs::write(movie_dir.join("Dune.2021.mkv"), b"fake-mkv-payload").expect("write mkv");
    std::fs::write(media_dir.join("Clip.mp4"), b"fake-mp4").expect("write mp4");
    // Write a tiny valid 1x1 PNG as sidecar poster
    let png_bytes: &[u8] = &[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
        0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
        0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
        0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ];
    std::fs::write(movie_dir.join("poster.png"), png_bytes).expect("write poster");

    let core = FiraCore::open(&data_dir, None).await.expect("open core");
    let cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "Local Test".into(),
        addresses: vec![media_dir.to_string_lossy().to_string()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };

    // 1. Test & browse unsaved source
    core.test_source(cfg.clone(), None)
        .await
        .expect("test_source");
    let pre_listing = core
        .browse_source(cfg.clone(), "", None)
        .await
        .expect("browse_source");
    assert_eq!(pre_listing.folders, vec!["Dune"]);
    assert_eq!(pre_listing.video_files, 1);
    assert_eq!(pre_listing.files[0].name, "Clip.mp4");

    // 2. Reject inline secrets in update_source
    let sid = core.add_source(cfg.clone()).await.expect("add_source");
    let bad_cfg = SourceConfig {
        id: Some(sid),
        kind: SourceKind::Smb,
        name: "Bad".into(),
        addresses: vec!["smb://user:secret@nas/movies".into()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    assert!(core.update_source(bad_cfg).await.is_err());

    // 3. Valid update_source
    let mut updated_cfg = cfg.clone();
    updated_cfg.id = Some(sid);
    updated_cfg.name = "Local Cinema".into();
    core.update_source(updated_cfg)
        .await
        .expect("update_source");

    // 4. Scan and verify local sidecar poster is resolved to absolute local path
    core.scan_source(sid, false).await.expect("scan_source");
    let items = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .expect("list_media");
    let dune = items
        .iter()
        .find(|m| m.title.contains("Dune"))
        .expect("Dune item");
    let expected_poster = movie_dir.join("poster.png").to_string_lossy().to_string();
    assert_eq!(dune.poster_path.as_deref(), Some(expected_poster.as_str()));

    // 5. Browse saved source sees imported file and imported folder
    let saved_listing = core
        .browse_saved_source(sid, "")
        .await
        .expect("browse_saved_source");
    assert_eq!(saved_listing.imported_folders, vec!["Dune"]);
    assert!(saved_listing.files[0].imported);

    // 6. Direct remote file playback
    let target = core
        .resolve_remote_file_playback(sid, "Dune/Dune.2021.mkv")
        .await
        .expect("resolve_remote_file_playback");
    assert_eq!(target.item_id, MediaItemId(0));
    assert_eq!(
        target.item_uid,
        format!("remote:{}:Dune/Dune.2021.mkv", sid.0)
    );
    assert!(!target.via_proxy);
    assert_eq!(target.container, "mkv");
    assert_eq!(target.size_bytes, 16);

    // 7. Remote sidecar caching helper converts VFS PNG into local JPEG cache
    let vfs = LocalVfs::new(&media_dir).expect("local vfs");
    let cache = ArtworkCache::new(data_dir.join("artwork")).expect("artwork cache");
    let cached = cache_remote_sidecar(
        &vfs,
        &cache,
        ArtworkKind::Poster,
        &VfsPath::parse("Dune/poster.png").expect("path"),
    )
    .await
    .expect("cached jpeg path");
    assert!(cached.ends_with(".jpg"));
    assert!(Path::new(&cached).is_file());

    let _ = std::fs::remove_dir_all(&base_tmp);
}

#[tokio::test]
async fn openlist_source_end_to_end_test_browse_and_playback_via_keychain() {
    use axum::http::{header, HeaderMap, StatusCode};
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use std::sync::Mutex;

    struct MemCredStore(Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCredStore {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            if let Ok(mut map) = self.0.lock() {
                map.insert(key.to_string(), secret.to_string());
            }
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            if let Ok(mut map) = self.0.lock() {
                map.remove(key);
            }
            Ok(())
        }
    }

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let raw_cdn_url = format!("http://{addr}/cdn/movie.mkv");

    let app = Router::new()
        .route(
            "/api/auth/login",
            post(|Json(body): Json<serde_json::Value>| async move {
                if body.get("username").and_then(|v| v.as_str()) == Some("alice")
                    && body.get("password").and_then(|v| v.as_str()) == Some("topsecret")
                {
                    Json(serde_json::json!({
                        "code": 200,
                        "message": "success",
                        "data": { "token": "jwt-openlist-token" }
                    }))
                } else {
                    Json(serde_json::json!({
                        "code": 401,
                        "message": "invalid credentials",
                        "data": null
                    }))
                }
            }),
        )
        .route(
            "/api/fs/list",
            post(|headers: HeaderMap, Json(body): Json<serde_json::Value>| async move {
                if headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok())
                    != Some("jwt-openlist-token")
                {
                    return Json(serde_json::json!({ "code": 401, "message": "unauth", "data": null }));
                }
                let path = body.get("path").and_then(|v| v.as_str()).unwrap_or("/");
                if path == "/Movies" {
                    Json(serde_json::json!({
                        "code": 200,
                        "message": "success",
                        "data": {
                            "content": [{
                                "name": "Inception.2010.mkv",
                                "size": 16,
                                "is_dir": false,
                                "modified": "2026-01-01T00:00:00Z"
                            }],
                            "total": 1
                        }
                    }))
                } else {
                    Json(serde_json::json!({
                        "code": 200,
                        "message": "success",
                        "data": {
                            "content": [{
                                "name": "Movies",
                                "size": 0,
                                "is_dir": true,
                                "modified": "2026-01-01T00:00:00Z"
                            }],
                            "total": 1
                        }
                    }))
                }
            }),
        )
        .route(
            "/api/fs/get",
            post({
                let cdn = raw_cdn_url.clone();
                move |headers: HeaderMap, Json(_body): Json<serde_json::Value>| {
                    let cdn = cdn.clone();
                    async move {
                        if headers.get(header::AUTHORIZATION).and_then(|v| v.to_str().ok())
                            != Some("jwt-openlist-token")
                        {
                            return Json(serde_json::json!({ "code": 401, "message": "unauth", "data": null }));
                        }
                        Json(serde_json::json!({
                            "code": 200,
                            "message": "success",
                            "data": {
                                "name": "Inception.2010.mkv",
                                "size": 16,
                                "is_dir": false,
                                "modified": "2026-01-01T00:00:00Z",
                                "raw_url": cdn
                            }
                        }))
                    }
                }
            }),
        )
        .route(
            "/cdn/movie.mkv",
            get(|| async { (StatusCode::OK, b"OPENLIST-STREAM!".to_vec()) }),
        );

    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let base_tmp = std::env::temp_dir().join(format!(
        "fira_core_openlist_test_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&base_tmp);
    let creds = Arc::new(MemCredStore(Mutex::new(HashMap::new())));
    creds.set("cred_ol_1", "topsecret").expect("set cred");

    let core = FiraCore::open(base_tmp.join("data"), Some(creds))
        .await
        .expect("open core");

    assert_eq!(SourceKind::parse("alist"), Some(SourceKind::OpenList));
    assert_eq!(SourceKind::parse("openlist"), Some(SourceKind::OpenList));

    let mut options = std::collections::BTreeMap::new();
    options.insert("username".to_string(), "alice".to_string());
    let cfg = SourceConfig {
        id: None,
        kind: SourceKind::OpenList,
        name: "Cloud OpenList".into(),
        addresses: vec![format!("http://{addr}")],
        root_path: "/Movies".into(),
        credential_ref: Some("cred_ol_1".into()),
        options,
        enabled: true,
        allow_insecure_tls: false,
    };

    // 1. test_source authenticates via keychain credentials and lists /Movies
    core.test_source(cfg.clone(), None)
        .await
        .expect("test_source openlist");

    // 2. add_source + browse_saved_source + resolve_remote_file_playback
    let sid = core.add_source(cfg).await.expect("add_source openlist");
    let listing = core
        .browse_saved_source(sid, "Movies")
        .await
        .expect("browse openlist");
    assert_eq!(listing.files.len(), 1);
    assert_eq!(listing.files[0].name, "Inception.2010.mkv");

    let target = core
        .resolve_remote_file_playback(sid, "Movies/Inception.2010.mkv")
        .await
        .expect("resolve openlist playback");
    assert!(target.via_proxy);
    assert!(target.uri.starts_with("http://127.0.0.1:"));
    assert!(!target.uri.contains("topsecret"));
    assert!(!target.uri.contains("jwt-openlist-token"));

    let body = reqwest::get(&target.uri)
        .await
        .expect("fetch proxied openlist")
        .bytes()
        .await
        .expect("bytes");
    assert_eq!(body.as_ref(), b"OPENLIST-STREAM!");

    server.abort();
    let _ = std::fs::remove_dir_all(&base_tmp);
}

#[tokio::test]
async fn save_watch_progress_zero_position_never_wipes_resume_or_watched_state() {
    let base_tmp = std::env::temp_dir().join(format!(
        "fira_core_progress_guard_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&base_tmp);
    let core = FiraCore::open(base_tmp.join("data"), None)
        .await
        .expect("open core");

    let uid = "tmdb:movie:27205".to_string();
    // 1. Save mid-playback resume position (25 min / 2 hr)
    core.save_watch_progress(WatchProgress {
        item_uid: uid.clone(),
        position_ms: 1_500_000,
        duration_ms: 7_200_000,
        is_watched: false,
        play_count: 1,
        last_played_at: 10_000,
        ..Default::default()
    })
    .await
    .expect("save resume");

    // Accidental close before first frame (position_ms == 0, is_watched == false) must NOT wipe 1_500_000
    core.save_watch_progress(WatchProgress {
        item_uid: uid.clone(),
        position_ms: 0,
        duration_ms: 7_200_000,
        is_watched: false,
        play_count: 0,
        last_played_at: 20_000,
        ..Default::default()
    })
    .await
    .expect("zero close");

    let wp = core
        .library()
        .watch_progress(uid.clone())
        .await
        .expect("read")
        .expect("exists");
    assert_eq!(wp.position_ms, 1_500_000);
    assert!(!wp.is_watched);
    assert_eq!(wp.last_played_at, 10_000);

    // 2. Finish watching (>92% auto-marks watched), then accidental 0 close must NOT clear is_watched
    core.save_watch_progress(WatchProgress {
        item_uid: uid.clone(),
        position_ms: 7_000_000,
        duration_ms: 7_200_000,
        is_watched: false,
        play_count: 1,
        last_played_at: 30_000,
        ..Default::default()
    })
    .await
    .expect("save finished");

    core.save_watch_progress(WatchProgress {
        item_uid: uid.clone(),
        position_ms: 0,
        duration_ms: 0,
        is_watched: false,
        play_count: 0,
        last_played_at: 40_000,
        ..Default::default()
    })
    .await
    .expect("zero close after watched");

    let wp2 = core
        .library()
        .watch_progress(uid)
        .await
        .expect("read2")
        .expect("exists2");
    assert!(wp2.is_watched);
    assert_eq!(wp2.position_ms, 7_000_000);

    let _ = std::fs::remove_dir_all(&base_tmp);
}

#[tokio::test]
async fn webdav_nas_end_to_end_handles_301_redirects_cjk_namespaces_readonly_and_playback() {
    use axum::body::Body;
    use axum::extract::Request;
    use axum::http::{header, StatusCode};
    use axum::response::{IntoResponse, Response};
    use axum::Router;
    use std::sync::Mutex;

    struct MemCredStore(Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCredStore {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            if let Ok(mut map) = self.0.lock() {
                map.insert(key.to_string(), secret.to_string());
            }
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            if let Ok(mut map) = self.0.lock() {
                map.remove(key);
            }
            Ok(())
        }
    }

    // base64("nasuser:naspass") == "bmFzdXNlcjpuYXNwYXNz"
    let expected_auth = "Basic bmFzdXNlcjpuYXNwYXNz".to_string();
    let movie_payload = b"WEBDAV-INCEPTION-MKV-BYTES".to_vec();
    let ep_payload = b"WEBDAV-FRIEREN-EP1-BYTES".to_vec();

    // 模拟真实群晖/Apache WebDAV 行为：
    // 1. 要求 Basic 认证（401 on bad creds）；
    // 2. 混合 D: / d: / 无前缀 XML 命名空间；
    // 3. 目录不带结尾 `/` 返回 301 到带 `/` 地址（验证 PROPFIND 跳转不被改写为 GET）；
    // 4. 含中文路径、大写 .MKV、Season 01 子目录与父目录 tvshow.nfo；
    // 5. 只读共享：MKCOL / PUT 返回 403 Forbidden，共享索引写入应优雅降级。
    let app = Router::new().fallback({
        let expected_auth = expected_auth.clone();
        let movie_payload = movie_payload.clone();
        let ep_payload = ep_payload.clone();
        move |req: Request| {
            let expected_auth = expected_auth.clone();
            let movie_payload = movie_payload.clone();
            let ep_payload = ep_payload.clone();
            async move {
                let auth = req
                    .headers()
                    .get(header::AUTHORIZATION)
                    .and_then(|v| v.to_str().ok());
                if auth != Some(expected_auth.as_str()) {
                    return (
                        StatusCode::UNAUTHORIZED,
                        [(header::WWW_AUTHENTICATE, "Basic realm=\"NAS\"")],
                        "Unauthorized",
                    )
                        .into_response();
                }
                let method = req.method().as_str().to_string();
                let raw_path = req.uri().path().to_string();
                let decoded = percent_encoding::percent_decode_str(&raw_path)
                    .decode_utf8_lossy()
                    .into_owned();

                if method == "MKCOL" || method == "PUT" {
                    return (StatusCode::FORBIDDEN, "read-only share").into_response();
                }

                if method == "PROPFIND" {
                    // 模拟 Apache/Synology：对不带结尾 `/` 的目录返回 301 跳转
                    if matches!(
                        decoded.as_str(),
                        "/dav"
                            | "/dav/电影"
                            | "/dav/电影/盗梦空间 (2010)"
                            | "/dav/TV"
                            | "/dav/TV/Frieren"
                            | "/dav/TV/Frieren/Season 01"
                    ) {
                        return Response::builder()
                            .status(StatusCode::MOVED_PERMANENTLY)
                            .header(header::LOCATION, format!("{raw_path}/"))
                            .body(Body::empty())
                            .unwrap();
                    }

                    let xml: Option<&str> = match decoded.as_str() {
                        "/dav/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
<D:href>/dav/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <d:response xmlns:d="DAV:">
<d:href>/dav/TV/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <response>
<href>/dav/@eaDir/</href>
<propstat><prop><resourcetype><collection/></resourcetype></prop></propstat>
  </response>
</D:multistatus>"#,
                        ),
                        "/dav/电影/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                        ),
                        "/dav/电影/盗梦空间 (2010)/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/</D:href>
<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/Inception.2010.1080p.MKV</D:href>
<D:propstat><D:prop><D:resourcetype/><D:getcontentlength>26</D:getcontentlength></D:prop></D:propstat>
  </D:response>
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/movie.nfo</D:href>
<D:propstat><D:prop><D:resourcetype/><D:getcontentlength>82</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                        ),
                        "/dav/TV/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
<d:href>/dav/TV/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
<d:href>/dav/TV/Frieren/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                        ),
                        "/dav/TV/Frieren/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
<d:href>/dav/TV/Frieren/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
<d:href>/dav/TV/Frieren/tvshow.nfo</d:href>
<d:propstat><d:prop><d:resourcetype/><d:getcontentlength>90</d:getcontentlength></d:prop></d:propstat>
  </d:response>
  <d:response>
<d:href>/dav/TV/Frieren/Season%2001/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                        ),
                        "/dav/TV/Frieren/Season 01/" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
<d:href>/dav/TV/Frieren/Season%2001/</d:href>
<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
<d:href>/dav/TV/Frieren/Season%2001/%5BSubsPlease%5D%20Sousou%20no%20Frieren%20-%2001%20(1080p).mkv</d:href>
<d:propstat><d:prop><d:resourcetype/><d:getcontentlength>24</d:getcontentlength></d:prop></d:propstat>
  </d:response>
</d:multistatus>"#,
                        ),
                        "/dav/电影/盗梦空间 (2010)/Inception.2010.1080p.MKV" => Some(
                            r#"<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
<D:href>/dav/%E7%94%B5%E5%BD%B1/%E7%9B%97%E6%A2%A6%E7%A9%BA%E9%97%B4%20(2010)/Inception.2010.1080p.MKV</D:href>
<D:propstat><D:prop><D:resourcetype/><D:getcontentlength>26</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>"#,
                        ),
                        _ => None,
                    };
                    return match xml {
                        Some(body) => Response::builder()
                            .status(StatusCode::MULTI_STATUS)
                            .header(header::CONTENT_TYPE, "application/xml; charset=utf-8")
                            .body(Body::from(body))
                            .unwrap(),
                        None => StatusCode::NOT_FOUND.into_response(),
                    };
                }

                if method == "GET" {
                    let bytes: Option<Vec<u8>> = match decoded.as_str() {
                        "/dav/电影/盗梦空间 (2010)/movie.nfo" => Some(
                            b"<movie><title>\xE7\x9B\x97\xE6\xA2\xA6\xE7\xA9\xBA\xE9\x97\xB4</title><year>2010</year><uniqueid type=\"tmdb\">27205</uniqueid></movie>".to_vec(),
                        ),
                        "/dav/TV/Frieren/tvshow.nfo" => Some(
                            b"<tvshow><title>\xE8\x91\xAC\xE9\x80\x81\xE7\x9A\x84\xE8\x8A\x99\xE8\x8E\x89\xE8\x8E\xB2</title><year>2023</year><uniqueid type=\"tmdb\">209867</uniqueid></tvshow>".to_vec(),
                        ),
                        "/dav/电影/盗梦空间 (2010)/Inception.2010.1080p.MKV" => {
                            Some(movie_payload.clone())
                        }
                        "/dav/TV/Frieren/Season 01/[SubsPlease] Sousou no Frieren - 01 (1080p).mkv" => {
                            Some(ep_payload.clone())
                        }
                        _ => None,
                    };
                    return match bytes {
                        Some(b) => (StatusCode::OK, b).into_response(),
                        None => StatusCode::NOT_FOUND.into_response(),
                    };
                }

                StatusCode::METHOD_NOT_ALLOWED.into_response()
            }
        }
    });

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let server = tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    let base_tmp = std::env::temp_dir().join(format!(
        "fira_core_webdav_e2e_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&base_tmp);
    let creds = Arc::new(MemCredStore(Mutex::new(HashMap::new())));
    creds.set("src_webdav_1", "naspass").unwrap();
    creds.set("src_webdav_bad", "wrongpass").unwrap();

    let core = FiraCore::open(base_tmp.join("data"), Some(creds))
        .await
        .expect("open core");

    // 1. 错误密码扫描必须返回 Err 并写回 last_scan_error（绝不能静默返回 added=0）
    let mut bad_opts = BTreeMap::new();
    bad_opts.insert("username".to_string(), "nasuser".to_string());
    let bad_sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::WebDav,
            name: "Bad Creds NAS".into(),
            addresses: vec![format!("http://{addr}/dav")],
            root_path: String::new(),
            credential_ref: Some("src_webdav_bad".into()),
            options: bad_opts,
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add bad source");
    let scan_err = core
        .scan_source(bad_sid, false)
        .await
        .expect_err("bad creds scan must fail");
    assert_eq!(scan_err.code, ErrorCode::Auth);
    let bad_rec = core.library().get_source(bad_sid).await.unwrap();
    assert!(bad_rec.last_scan_error.is_some());

    // 2. 正确配置（完全模拟 Flutter network_source_dialog.dart 输出）
    let mut opts = BTreeMap::new();
    opts.insert("username".to_string(), "nasuser".to_string());
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::WebDav,
            name: "Synology WebDAV".into(),
            addresses: vec![format!("http://{addr}/dav")],
            root_path: String::new(),
            credential_ref: Some("src_webdav_1".into()),
            options: opts,
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add webdav source");

    let stats = core.scan_source(sid, false).await.expect("scan webdav");
    assert_eq!(stats.added, 2);

    // 3. list_media 必须立即可见电影（盗梦空间）与剧集（葬送的芙莉莲，继承父目录 tvshow.nfo）
    let items = core.library().list_media(None, 20, 0).await.unwrap();
    assert_eq!(items.len(), 2);
    let movie = items
        .iter()
        .find(|m| m.kind == MediaKind::Movie)
        .expect("movie present");
    assert_eq!(movie.title, "盗梦空间");
    assert_eq!(movie.year, Some(2010));

    let series = items
        .iter()
        .find(|m| m.kind == MediaKind::Series)
        .expect("series present");
    assert_eq!(series.title, "葬送的芙莉莲");
    assert_eq!(series.child_count, 1);

    let detail = core.library().get_media_detail(series.id).await.unwrap();
    assert_eq!(detail.episodes.len(), 1);
    assert_eq!(detail.episodes[0].season_no, Some(1));
    assert_eq!(detail.episodes[0].episode_no, Some(1));

    // 4. resolve_playback 经回环 Range 代理成功拉取字节且不泄露密码
    let target = core.resolve_playback(movie.id).await.expect("playback");
    assert!(target.via_proxy);
    assert!(target.uri.starts_with("http://127.0.0.1:"));
    assert!(!target.uri.contains("naspass"));
    let streamed = reqwest::get(&target.uri)
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    assert_eq!(streamed.as_ref(), movie_payload.as_slice());

    // 5. SMB 缺少共享名应在 add_source 阶段即被拦截
    let missing_share = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Smb,
            name: "Missing Share".into(),
            addresses: vec!["smb://192.168.1.10".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await;
    assert!(missing_share.is_err());

    server.abort();
    let _ = std::fs::remove_dir_all(&base_tmp);
}

#[tokio::test]
async fn per_source_scan_mode_persists_and_honors_all_selected_and_on_demand() {
    let base = std::env::temp_dir().join(format!(
        "fira_scan_mode_test_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&base);
    let data_dir = base.join("data");
    let dir_all = base.join("src_all");
    let dir_selected = base.join("src_selected");
    let dir_on_demand = base.join("src_on_demand");
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(&dir_all).unwrap();
    std::fs::create_dir_all(dir_selected.join("Picked")).unwrap();
    std::fs::create_dir_all(dir_selected.join("Ignored")).unwrap();
    std::fs::create_dir_all(&dir_on_demand).unwrap();

    std::fs::write(dir_all.join("AllMovie (2021).mkv"), b"dummy").unwrap();
    std::fs::write(
        dir_selected.join("Picked").join("PickedMovie (2022).mkv"),
        b"dummy",
    )
    .unwrap();
    std::fs::write(
        dir_selected.join("Ignored").join("IgnoredMovie (2023).mkv"),
        b"dummy",
    )
    .unwrap();
    std::fs::write(dir_on_demand.join("CloudMovie (2024).mkv"), b"dummy").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();

    // 1. 默认 scan_mode = all
    let sid_all = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "All Source".into(),
            addresses: vec![dir_all.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    // 2. selected 模式仅扫描 Picked 子目录
    let mut sel_cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "Selected Source".into(),
        addresses: vec![dir_selected.to_string_lossy().into_owned()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    sel_cfg.set_scan_mode(SourceScanMode::Selected);
    sel_cfg.set_selected_paths(vec!["Picked".into()]);
    let sid_selected = core.add_source(sel_cfg).await.unwrap();

    // 3. on_demand 模式
    let mut od_cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "OnDemand Source".into(),
        addresses: vec![dir_on_demand.to_string_lossy().into_owned()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    od_cfg.set_scan_mode(SourceScanMode::BrowseOnly);
    let sid_od = core.add_source(od_cfg).await.unwrap();

    // 验证非法 scan_mode 在 add_source 时被拒绝
    let mut bad_cfg = SourceConfig {
        id: None,
        kind: SourceKind::Local,
        name: "Invalid Mode".into(),
        addresses: vec![dir_all.to_string_lossy().into_owned()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    bad_cfg
        .options
        .insert(SCAN_MODE_OPTION_KEY.into(), "bogus_mode".into());
    assert!(core.add_source(bad_cfg).await.is_err());

    // 重新打开 Core 验证 SQLite source.scan_mode 持久化
    drop(core);
    let core = FiraCore::open(&data_dir, None).await.unwrap();
    assert_eq!(
        core.library()
            .get_source(sid_all)
            .await
            .unwrap()
            .config
            .scan_mode(),
        SourceScanMode::All
    );
    assert_eq!(
        core.library()
            .get_source(sid_selected)
            .await
            .unwrap()
            .config
            .scan_mode(),
        SourceScanMode::Selected
    );
    assert_eq!(
        core.library()
            .get_source(sid_od)
            .await
            .unwrap()
            .config
            .scan_mode(),
        SourceScanMode::BrowseOnly
    );

    // 全库自动扫描：扫描 all + selected（仅 Picked），跳过 on_demand
    let full = core.scan_all_sources(false).await.unwrap();
    assert_eq!(full.sources_scanned, 2);
    assert_eq!(full.sources_skipped_on_demand, 1);
    assert_eq!(full.added, 2);
    let items = core.library().list_media(None, 20, 0).await.unwrap();
    let titles: Vec<&str> = items.iter().map(|i| i.title.as_str()).collect();
    assert!(titles.contains(&"AllMovie"));
    assert!(titles.contains(&"PickedMovie"));
    assert!(!titles.contains(&"IgnoredMovie"));
    assert!(!titles.contains(&"CloudMovie"));

    // on_demand 源无需扫库即可按需浏览
    let listing = core.browse_saved_source(sid_od, "").await.unwrap();
    assert_eq!(listing.files.len(), 1);
    assert_eq!(listing.files[0].name, "CloudMovie (2024).mkv");

    // 显式定向扫描 on_demand 源时可执行入库
    let targeted = core.scan_source(sid_od, false).await.unwrap();
    assert_eq!(targeted.added, 1);

    // set_source_scan_mode 动态切换持久化
    core.set_source_scan_mode(sid_od, SourceScanMode::All)
        .await
        .unwrap();
    assert_eq!(
        core.library()
            .get_source(sid_od)
            .await
            .unwrap()
            .config
            .scan_mode(),
        SourceScanMode::All
    );

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn nas_series_coalesces_year_mismatch_prunes_deleted_and_guards_empty_unmounted_share() {
    let base = std::env::temp_dir().join(format!(
        "fira_core_nas_prune_coalesce_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let data_dir = base.join("data");
    let media_dir = base.join("nas");
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(media_dir.join("Show (2024)/Season 01")).unwrap();
    std::fs::create_dir_all(media_dir.join("Show/Season 02")).unwrap();

    // One episode under `Show (2024)/Season 01` (year=Some(2024)), another under `Show/Season 02` (year=None)
    std::fs::write(media_dir.join("Show (2024)/Season 01/EP01.mkv"), b"ep1").unwrap();
    std::fs::write(media_dir.join("Show/Season 02/EP01.mkv"), b"ep2").unwrap();
    // Two movies to test prune on delete + watch_progress preservation + empty-share guard
    std::fs::write(media_dir.join("KeepMovie (2020).mkv"), b"keep").unwrap();
    std::fs::write(media_dir.join("OldMovie (2021).mkv"), b"old").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NAS".into(),
            addresses: vec![media_dir.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let s1 = core.scan_source(sid, false).await.unwrap();
    assert_eq!(s1.added, 4);
    assert_eq!(s1.removed, 0);

    // BUG-NAS-2: `Show (2024)` + `Show` must coalesce into ONE Series card with 2 episodes!
    let series_list = core
        .library()
        .list_media(Some(MediaKind::Series), 20, 0)
        .await
        .unwrap();
    assert_eq!(series_list.len(), 1);
    let detail = core
        .library()
        .get_media_detail(series_list[0].id)
        .await
        .unwrap();
    assert_eq!(detail.episodes.len(), 2);

    // Record watch progress on OldMovie before deleting it from disk
    let movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .unwrap();
    let old_movie = movies
        .iter()
        .find(|m| m.title == "OldMovie")
        .expect("OldMovie present");
    core.library()
        .save_watch_progress(fira_types::WatchProgress {
            item_uid: old_movie.uid.0.clone(),
            position_ms: 42_000,
            duration_ms: 120_000,
            is_watched: false,
            play_count: 1,
            last_played_at: fira_types::now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();

    // BUG-NAS-3: Delete OldMovie on NAS -> clean full scan prunes it and reports removed=1
    std::fs::remove_file(media_dir.join("OldMovie (2021).mkv")).unwrap();
    let s2 = core.scan_source(sid, false).await.unwrap();
    assert_eq!(s2.removed, 1);
    let movies_after = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .unwrap();
    assert_eq!(movies_after.len(), 1);
    assert_eq!(movies_after[0].title, "KeepMovie");

    // Re-adding OldMovie later preserves its watch_progress!
    std::fs::write(media_dir.join("OldMovie (2021).mkv"), b"old-back").unwrap();
    let _ = core.scan_source(sid, false).await.unwrap();
    let restored = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .unwrap()
        .into_iter()
        .find(|m| m.title == "OldMovie")
        .expect("OldMovie restored");
    assert_eq!(restored.position_ms, 42_000);

    // BUG-NAS-3 Offline-NAS Safety Guard: simulating empty unmounted NAS directory (0 files)
    // MUST NOT wipe existing library items!
    std::fs::remove_dir_all(&media_dir).unwrap();
    std::fs::create_dir_all(&media_dir).unwrap();
    let s3 = core.scan_source(sid, false).await.unwrap();
    assert_eq!(s3.removed, 0);
    let movies_guarded = core
        .library()
        .list_media(Some(MediaKind::Movie), 20, 0)
        .await
        .unwrap();
    assert_eq!(movies_guarded.len(), 2);

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn scan_selected_paths_continues_past_single_failed_path() {
    struct PartialDeniedVfs {
        inner: fira_vfs::LocalVfs,
    }

    impl Vfs for PartialDeniedVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Local
        }
        fn capabilities(&self) -> fira_vfs::VfsCapabilities {
            self.inner.capabilities()
        }
        fn list_dir<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
        ) -> std::pin::Pin<
            Box<
                dyn std::future::Future<Output = Result<Vec<fira_vfs::DirEntry>>>
                    + Send
                    + 'async_trait,
            >,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move {
                if path.as_str() == "Locked" {
                    return Err(FiraError::new(
                        ErrorCode::PermissionDenied,
                        "access denied to Locked",
                    ));
                }
                self.inner.list_dir(path).await
            })
        }
        fn stat<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
        ) -> std::pin::Pin<
            Box<
                dyn std::future::Future<Output = Result<fira_vfs::FileMeta>>
                    + Send
                    + 'async_trait,
            >,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move {
                if path.as_str() == "Locked" {
                    return Err(FiraError::new(
                        ErrorCode::PermissionDenied,
                        "access denied to Locked",
                    ));
                }
                self.inner.stat(path).await
            })
        }
        fn read_range<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
            range: std::ops::Range<u64>,
        ) -> std::pin::Pin<
            Box<dyn std::future::Future<Output = Result<bytes::Bytes>> + Send + 'async_trait>,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move { self.inner.read_range(path, range).await })
        }
        fn write_atomic<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
            data: bytes::Bytes,
        ) -> std::pin::Pin<
            Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move { self.inner.write_atomic(path, data).await })
        }
        fn create_dir_all<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
        ) -> std::pin::Pin<
            Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move { self.inner.create_dir_all(path).await })
        }
    }

    let base = std::env::temp_dir().join(format!(
        "fira_core_selected_resilience_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(base.join("Locked")).unwrap();
    std::fs::create_dir_all(base.join("Good")).unwrap();
    std::fs::write(base.join("Good/Arrival (2016).mkv"), b"movie").unwrap();

    let vfs = PartialDeniedVfs {
        inner: fira_vfs::LocalVfs::new(&base).unwrap(),
    };
    let opts = ScanOptions {
        probe_headers: false,
        use_shared_index: false,
        ..Default::default()
    };

    // One path fails PermissionDenied, second succeeds -> must return Arrival instead of aborting.
    let found = scan_selected_paths(
        &vfs,
        &VfsPath::root(),
        &["Locked".into(), "Good".into()],
        &opts,
    )
    .await
    .unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].parsed.title, "Arrival");

    // All selected paths fail -> must bubble up error.
    let all_fail = scan_selected_paths(&vfs, &VfsPath::root(), &["Locked".into()], &opts).await;
    assert!(all_fail.is_err());

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn scan_source_ingests_batches_incrementally_before_scan_finished() {
    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_incremental_data_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = std::env::temp_dir().join(format!(
        "fira_core_incremental_media_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(&media_dir).unwrap();

    // 30 movies across 30 folders -> must flush first batch immediately and then every 24 items
    for i in 1..=30u32 {
        let folder = media_dir.join(format!("Film {i:02} (2020)"));
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join(format!("Film {i:02} (2020).mkv")), b"vid").unwrap();
    }

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let mut rx = core.subscribe();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Incremental NAS".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let stats = core.scan_source(sid, false).await.unwrap();
    assert_eq!(stats.added, 30);
    assert_eq!(stats.updated, 0);

    let mut catalog_changes_before_finish = 0usize;
    let mut saw_finished = false;
    while let Ok(ev) = rx.try_recv() {
        match ev {
            CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            } if !saw_finished => {
                catalog_changes_before_finish += 1;
            }
            CoreEvent::ScanFinished {
                source_id, added, ..
            } if source_id == sid => {
                assert_eq!(added, 30);
                saw_finished = true;
            }
            _ => {}
        }
    }
    assert!(saw_finished);
    assert!(
        catalog_changes_before_finish >= 2,
        "expected >=2 incremental LibraryChanged events before ScanFinished, got {catalog_changes_before_finish}"
    );

    let listed = core.library().list_media(None, 50, 0).await.unwrap();
    assert_eq!(listed.len(), 30);

    let _ = std::fs::remove_dir_all(&data_dir);
    let _ = std::fs::remove_dir_all(&media_dir);
}

#[tokio::test]
async fn delete_source_end_to_end_cleans_library_caches_credentials_and_preserves_disk_files() {
    struct MemCreds(std::sync::Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .remove(key);
            Ok(())
        }
    }

    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_delete_src_data_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let dir_a = std::env::temp_dir().join(format!(
        "fira_core_delete_src_a_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let dir_b = std::env::temp_dir().join(format!(
        "fira_core_delete_src_b_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(dir_a.join("Severance")).unwrap();
    std::fs::create_dir_all(&dir_b).unwrap();

    let disk_movie_a = dir_a.join("Interstellar (2014).mkv");
    let disk_ep_a = dir_a.join("Severance").join("Severance.S01E01.mkv");
    let disk_movie_b = dir_b.join("Arrival (2016).mkv");
    std::fs::write(&disk_movie_a, b"fake-video-a").unwrap();
    std::fs::write(&disk_ep_a, b"fake-ep-a").unwrap();
    std::fs::write(&disk_movie_b, b"fake-video-b").unwrap();

    let creds = Arc::new(MemCreds(std::sync::Mutex::new(HashMap::new())));
    creds.set("cred_src_a", "secret_token").unwrap();

    let core = FiraCore::open(&data_dir, Some(creds.clone()))
        .await
        .unwrap();
    let src_a = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Source A".into(),
            addresses: vec![dir_a.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: Some("cred_src_a".into()),
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    let src_b = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Source B".into(),
            addresses: vec![dir_b.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    core.scan_source(src_a, false).await.unwrap();
    core.scan_source(src_b, false).await.unwrap();

    assert_eq!(
        core.library().list_media(None, 20, 0).await.unwrap().len(),
        3
    );
    assert_eq!(
        core.library()
            .search_media("Interstellar", 10)
            .await
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        core.library()
            .search_media("Severance", 10)
            .await
            .unwrap()
            .len(),
        2 // series + episode
    );

    let mut rx = core.subscribe();
    // Register a simulated in-flight scan flag for src_a to prove delete_source signals cancellation
    let in_flight_flag = Arc::new(AtomicBool::new(false));
    core.active_scans
        .write()
        .unwrap()
        .insert(src_a, in_flight_flag.clone());

    core.delete_source(src_a).await.unwrap();

    // Active scan was signalled to cancel
    assert!(in_flight_flag.load(Ordering::Acquire));

    // Events emitted for both Sources and Catalog
    let mut saw_sources = false;
    let mut saw_catalog = false;
    while let Ok(ev) = rx.try_recv() {
        match ev {
            CoreEvent::LibraryChanged {
                scope: LibraryScope::Sources,
            } => saw_sources = true,
            CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            } => saw_catalog = true,
            _ => {}
        }
    }
    assert!(saw_sources && saw_catalog);

    // Source A's videos are completely gone, Source B's Arrival remains
    let remaining = core.library().list_media(None, 20, 0).await.unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].title, "Arrival");
    assert!(core
        .library()
        .search_media("Interstellar", 10)
        .await
        .unwrap()
        .is_empty());
    assert!(core
        .library()
        .search_media("Severance", 10)
        .await
        .unwrap()
        .is_empty());
    assert_eq!(core.library().list_sources().await.unwrap().len(), 1);

    // Orphan credential was cleaned up
    assert!(creds.get("cred_src_a").is_none());

    // Original files on disk are NEVER deleted
    assert!(disk_movie_a.exists());
    assert!(disk_ep_a.exists());
    assert!(disk_movie_b.exists());

    let _ = std::fs::remove_dir_all(&data_dir);
    let _ = std::fs::remove_dir_all(&dir_a);
    let _ = std::fs::remove_dir_all(&dir_b);
}

#[tokio::test]
async fn reset_all_data_wipes_sources_media_settings_fts_caches_and_allows_fresh_scan() {
    struct MemCreds(std::sync::Mutex<HashMap<String, String>>);
    impl CredentialStore for MemCreds {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .insert(key.to_string(), secret.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .remove(key);
            Ok(())
        }
        fn clear_all(&self) -> Result<()> {
            self.0
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .clear();
            Ok(())
        }
    }

    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_reset_data_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = std::env::temp_dir().join(format!(
        "fira_core_reset_media_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(&media_dir).unwrap();
    let video_file = media_dir.join("Blade.Runner.2049.2017.mkv");
    std::fs::write(&video_file, b"fake-video-content").unwrap();

    // Pre-create cache dirs to verify reset_all_data cleans disk caches
    let artwork_dir = data_dir.join("artwork");
    let subtitles_dir = data_dir.join("subtitles");
    let trickplay_dir = data_dir.join("trickplay");
    std::fs::create_dir_all(&artwork_dir).unwrap();
    std::fs::create_dir_all(&subtitles_dir).unwrap();
    std::fs::create_dir_all(&trickplay_dir).unwrap();
    std::fs::write(artwork_dir.join("poster.jpg"), b"img").unwrap();
    std::fs::write(subtitles_dir.join("sub.srt"), b"sub").unwrap();
    std::fs::write(trickplay_dir.join("preview.bif"), b"bif").unwrap();

    let creds = Arc::new(MemCreds(std::sync::Mutex::new(HashMap::new())));
    creds.set("src_secret", "top-secret").unwrap();
    creds.set(CRED_TMDB_API_KEY, "tmdb-key").unwrap();

    let core = FiraCore::open(&data_dir, Some(creds.clone()))
        .await
        .unwrap();
    let src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Main Movies".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: Some("src_secret".into()),
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(src_id, false).await.unwrap();
    core.set_setting("user.pref".into(), "dark".into())
        .await
        .unwrap();
    assert_eq!(
        core.library().list_media(None, 10, 0).await.unwrap().len(),
        1
    );
    assert_eq!(
        core.library()
            .search_media("Blade", 10)
            .await
            .unwrap()
            .len(),
        1
    );

    let active_flag = Arc::new(AtomicBool::new(false));
    core.active_scans
        .write()
        .unwrap()
        .insert(src_id, active_flag.clone());
    let mut rx = core.subscribe();

    // Trigger reset_all_data via maintenance command path in FiraCore::set_setting
    core.set_setting(CMD_RESET_ALL_DATA.into(), "1".into())
        .await
        .unwrap();

    assert!(active_flag.load(Ordering::Acquire));
    assert!(core.library().list_sources().await.unwrap().is_empty());
    assert!(core
        .library()
        .list_media(None, 10, 0)
        .await
        .unwrap()
        .is_empty());
    assert!(core
        .library()
        .search_media("Blade", 10)
        .await
        .unwrap()
        .is_empty());
    assert_eq!(
        core.library()
            .get_setting("user.pref".into())
            .await
            .unwrap(),
        None
    );
    assert!(creds.get("src_secret").is_none());
    assert!(creds.get(CRED_TMDB_API_KEY).is_none());
    assert!(!artwork_dir.exists());
    assert!(!subtitles_dir.exists());
    assert!(!trickplay_dir.exists());

    let mut saw_sources = false;
    let mut saw_catalog = false;
    while let Ok(ev) = rx.try_recv() {
        match ev {
            CoreEvent::LibraryChanged {
                scope: LibraryScope::Sources,
            } => saw_sources = true,
            CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            } => saw_catalog = true,
            _ => {}
        }
    }
    assert!(saw_sources && saw_catalog);

    // Immediately add a fresh source and scan without restarting FiraCore!
    let fresh_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Fresh After Reset".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    let stats = core.scan_source(fresh_id, false).await.unwrap();
    assert_eq!(stats.added, 1);
    assert_eq!(
        core.library().list_media(None, 10, 0).await.unwrap().len(),
        1
    );
    assert!(video_file.exists());

    let _ = std::fs::remove_dir_all(&data_dir);
    let _ = std::fs::remove_dir_all(&media_dir);
}

#[tokio::test]
async fn rescan_all_sources_and_purge_orphan_commands_work_end_to_end() {
    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_rescan_all_data_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = std::env::temp_dir().join(format!(
        "fira_core_rescan_all_media_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(&media_dir).unwrap();
    let movie_1 = media_dir.join("Inception (2010).mkv");
    let movie_2 = media_dir.join("Tenet (2020).mkv");
    std::fs::write(&movie_1, b"m1").unwrap();
    std::fs::write(&movie_2, b"m2").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let src_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Nolan".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    // Rescan all via set_setting command
    core.set_setting(CMD_RESCAN_ALL_SOURCES.into(), "1".into())
        .await
        .unwrap();
    let res_json = core
        .library()
        .get_setting(CMD_RESULT_RESCAN_ALL_SOURCES.into())
        .await
        .unwrap()
        .expect("rescan result json");
    let parsed: serde_json::Value = serde_json::from_str(&res_json).unwrap();
    assert_eq!(parsed["sources_scanned"], 1);
    assert_eq!(parsed["added"], 2);

    // Delete movie_2 from disk and run rescan_all_sources(true)
    std::fs::remove_file(&movie_2).unwrap();
    let rescan_stats = core.rescan_all_sources(true).await.unwrap();
    assert_eq!(rescan_stats.updated, 1);
    assert!(rescan_stats.removed >= 1);
    let remaining = core.library().list_media(None, 20, 0).await.unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].title, "Inception");

    // Inject a synthetic orphaned media_item directly into SQLite and purge via command
    core.library()
        .write(|conn| {
            conn.execute_batch(
                "INSERT INTO media_item (uid, kind, title, sort_title, added_at, updated_at)
                 VALUES ('orphan:movie:1', 'movie', 'Stray Movie', 'stray movie', 100, 100);",
            )
            .map_err(|e| FiraError::new(ErrorCode::Database, e.to_string()))?;
            Ok(())
        })
        .await
        .unwrap();
    assert_eq!(
        core.library().list_media(None, 20, 0).await.unwrap().len(),
        2
    );

    core.set_setting(CMD_PURGE_ORPHANS.into(), "1".into())
        .await
        .unwrap();
    let count_str = core
        .library()
        .get_setting(CMD_RESULT_PURGE_ORPHANS.into())
        .await
        .unwrap()
        .expect("purge result count");
    assert_eq!(count_str, "1");
    assert_eq!(
        core.library().list_media(None, 20, 0).await.unwrap().len(),
        1
    );

    // Also test single-source rescan command
    core.set_setting(CMD_RESCAN_SOURCE.into(), format!("{}:1", src_id.0))
        .await
        .unwrap();
    let single_json = core
        .library()
        .get_setting(CMD_RESULT_RESCAN_SOURCE.into())
        .await
        .unwrap()
        .expect("single rescan result");
    let single_parsed: serde_json::Value = serde_json::from_str(&single_json).unwrap();
    assert_eq!(single_parsed["updated"], 1);

    let _ = std::fs::remove_dir_all(&data_dir);
    let _ = std::fs::remove_dir_all(&media_dir);
}

#[tokio::test]
async fn scan_source_emits_walking_probing_and_finished_progress_snapshots() {
    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_scan_progress_data_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = std::env::temp_dir().join(format!(
        "fira_core_scan_progress_media_{}",
        uuid::Uuid::new_v4().simple()
    ));
    std::fs::create_dir_all(&data_dir).unwrap();
    std::fs::create_dir_all(&media_dir).unwrap();

    for i in 1..=28u32 {
        let folder = media_dir.join(format!("Cinema {i:02} (2024)"));
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join(format!("Cinema {i:02} (2024).mkv")), b"vid").unwrap();
    }

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let mut rx = core.subscribe();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NAS Movies".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    let stats = core.scan_source(sid, false).await.unwrap();
    assert_eq!(stats.added, 28);

    let mut walking_events = 0usize;
    let mut probing_events = 0usize;
    let mut saw_final_progress = false;
    let mut saw_finished = false;
    while let Ok(ev) = rx.try_recv() {
        match ev {
            CoreEvent::ScanProgress {
                source_id,
                phase: ScanPhase::Walking,
                ..
            } if source_id == sid => walking_events += 1,
            CoreEvent::ScanProgress {
                source_id,
                phase: ScanPhase::Probing,
                done,
                total,
            } if source_id == sid => {
                probing_events += 1;
                if done == 28 && total == Some(28) {
                    saw_final_progress = true;
                }
            }
            CoreEvent::ScanFinished {
                source_id, added, ..
            } if source_id == sid => {
                assert_eq!(added, 28);
                saw_finished = true;
            }
            _ => {}
        }
    }
    assert!(
        walking_events >= 2,
        "expected >=2 walking progress events, got {walking_events}"
    );
    assert!(
        probing_events >= 2,
        "expected >=2 probing progress events, got {probing_events}"
    );
    assert!(saw_final_progress);
    assert!(saw_finished);

    let snap = core
        .current_scan_progress()
        .expect("scan progress snapshot");
    assert!(!snap.active);
    assert!(snap.finished);
    assert_eq!(snap.source_id, sid.0);
    assert_eq!(snap.source_name, "NAS Movies");
    assert_eq!(snap.done, 28);
    assert_eq!(snap.total, Some(28));
    assert_eq!(snap.added, 28);

    let persisted = core
        .library()
        .get_setting(SETTING_PROGRESS_SCAN.to_string())
        .await
        .unwrap()
        .expect("persisted scan progress json");
    let parsed: ScanProgressSnapshot = serde_json::from_str(&persisted).unwrap();
    assert_eq!(parsed.done, 28);
    assert_eq!(parsed.total, Some(28));
    assert!(parsed.finished);

    let _ = std::fs::remove_dir_all(&data_dir);
    let _ = std::fs::remove_dir_all(&media_dir);
}

#[tokio::test]
async fn core_clear_watch_progress_clears_resume_without_marking_watched() {
    let data_dir = std::env::temp_dir().join(format!(
        "fira_core_clear_cw_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let media_dir = data_dir.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(media_dir.join("Tenet (2020).mkv"), vec![0u8; 4096]).unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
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
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    assert_eq!(movies.len(), 1);
    let tenet = &movies[0];

    core.save_watch_progress(WatchProgress {
        item_uid: tenet.uid.0.clone(),
        position_ms: 1_800_000,
        duration_ms: 9_000_000,
        is_watched: false,
        play_count: 1,
        last_played_at: now_ms(),
        ..Default::default()
    })
    .await
    .unwrap();
    assert_eq!(
        core.library()
            .list_continue_watching(10)
            .await
            .unwrap()
            .len(),
        1
    );

    core.clear_watch_progress(tenet.id).await.unwrap();
    assert!(core
        .library()
        .list_continue_watching(10)
        .await
        .unwrap()
        .is_empty());

    let detail = core.library().get_media_detail(tenet.id).await.unwrap();
    assert_eq!(detail.summary.position_ms, 0);
    assert!(!detail.summary.is_watched);

    let _ = std::fs::remove_dir_all(&data_dir);
}

