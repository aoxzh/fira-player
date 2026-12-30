// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]

use crate::scan_service::ActiveScanGuard;
use crate::*;
use fira_library::pick_series_playback_episode;
use fira_scanner::{ScanOptions, ScannedVideo};
use fira_types::*;
use fira_vfs::{LocalVfs, VfsPath};
use std::collections::{BTreeMap, HashMap};
use std::path::Path;
use std::sync::Arc;

#[tokio::test]
async fn nfo_only_edit_refreshes_plot_on_incremental_scan_and_force_rescan() {
    let base = std::env::temp_dir().join(format!(
        "fira_core_nfo_incremental_plot_{}",
        uuid::Uuid::new_v4().simple()
    ));
    let data_dir = base.join("data");
    let media_dir = base.join("media");
    let movie_dir = media_dir.join("Dune (2021)");
    let season_dir = media_dir.join("Andor").join("Season 01");
    std::fs::create_dir_all(&movie_dir).unwrap();
    std::fs::create_dir_all(&season_dir).unwrap();

    std::fs::write(movie_dir.join("Dune.2021.mkv"), b"fake-mkv-video-bytes").unwrap();
    std::fs::write(
        movie_dir.join("Dune.2021.nfo"),
        "<movie><title>Dune</title><year>2021</year><plot>Old plot before edit.</plot></movie>",
    )
    .unwrap();
    std::fs::write(
        media_dir.join("Andor").join("tvshow.nfo"),
        "<tvshow><title>Andor</title><plot>Show plot v1.</plot></tvshow>",
    )
    .unwrap();
    std::fs::write(
        season_dir.join("season.nfo"),
        "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Season plot v1.</plot></season>",
    )
    .unwrap();
    std::fs::write(season_dir.join("Andor.S01E01.mkv"), b"fake-ep1-bytes").unwrap();
    std::fs::write(
        season_dir.join("Andor.S01E01.nfo"),
        "<episodedetails><title>Kassa</title><plot>Episode plot v1.</plot></episodedetails>",
    )
    .unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NfoLocal".into(),
            addresses: vec![media_dir.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();

    // 1. Initial scan
    let s1 = core.scan_source(sid, true).await.unwrap();
    assert_eq!(s1.added, 2);

    let items = core.library().list_media(None, 20, 0).await.unwrap();
    let movie = items.iter().find(|m| m.title == "Dune").unwrap();
    let series = items.iter().find(|m| m.title == "Andor").unwrap();
    assert_eq!(movie.overview.as_deref(), Some("Old plot before edit."));

    // Seed realistic probe data on movie's media_file & embedded stream (matching exact size/mtime on disk)
    // so we can verify NFO-only incremental scan reuses existing video probe & embedded streams!
    let known_map = core.library().list_known_source_files(sid).await.unwrap();
    let (movie_size, movie_mtime) = known_map["Dune (2021)/Dune.2021.mkv"];
    core.library()
        .ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: VfsPath::parse("Dune (2021)/Dune.2021.mkv").unwrap(),
                size: movie_size,
                mtime_ms: movie_mtime,
                parsed: fira_scanner::filename::parse_video_filename(
                    "Dune.2021.mkv",
                    Some("Dune (2021)"),
                ),
                nfo: Some(fira_scanner::ParsedNfo {
                    kind: Some(fira_scanner::NfoKind::Movie),
                    title: Some("Dune".into()),
                    year: Some(2021),
                    overview: Some("Old plot before edit.".into()),
                    ..Default::default()
                }),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 9_300_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    bitrate_bps: Some(25_000_000),
                    dv_profile: None,
                    dv_compat_id: None,
                    streams: vec![MediaStreamInfo {
                        index: 0,
                        kind: StreamKind::Video,
                        codec: "hevc".into(),
                        language: None,
                        title: Some("4K Main".into()),
                        width: Some(3840),
                        height: Some(2160),
                        channels: None,
                        is_default: true,
                        is_forced: false,
                        is_external: false,
                        external_path: None,
                    }],
                    chapters: vec![],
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

    // 2. Modify ONLY `<plot>` in movie NFO, episode NFO, and `season.nfo` (do NOT touch .mkv files)
    std::fs::write(
        movie_dir.join("Dune.2021.nfo"),
        "<movie><title>Dune</title><year>2021</year><plot>New plot picked up by normal incremental scan!</plot></movie>",
    )
    .unwrap();
    std::fs::write(
        season_dir.join("season.nfo"),
        "<season><seasonnumber>1</seasonnumber><title>Season 1</title><plot>Season plot v2 from incremental scan!</plot></season>",
    )
    .unwrap();
    std::fs::write(
        season_dir.join("Andor.S01E01.nfo"),
        "<episodedetails><title>Kassa</title><plot>Episode plot v2 from incremental scan!</plot></episodedetails>",
    )
    .unwrap();

    // Normal incremental scan MUST pick up the new plot AND reuse existing video probe/streams!
    let s2 = core.scan_source(sid, true).await.unwrap();
    assert_eq!(s2.updated, 2);

    let movie_detail = core.library().get_media_detail(movie.id).await.unwrap();
    assert_eq!(
        movie_detail.summary.overview.as_deref(),
        Some("New plot picked up by normal incremental scan!")
    );
    assert_eq!(movie_detail.summary.video_codec.as_deref(), Some("hevc"));
    assert_eq!(movie_detail.summary.resolution_badge.as_deref(), Some("4K"));
    assert_eq!(movie_detail.summary.duration_ms, 9_300_000);
    assert!(
        movie_detail
            .streams
            .iter()
            .any(|st| !st.is_external && st.codec == "hevc"),
        "embedded probe streams MUST be preserved on NFO-only incremental scan"
    );

    let series_detail = core.library().get_media_detail(series.id).await.unwrap();
    assert_eq!(
        series_detail.episodes[0].overview.as_deref(),
        Some("Episode plot v2 from incremental scan!")
    );

    // 3. Edit `<plot>` again and run force rescan -> MUST also pick up new plot
    std::fs::write(
        movie_dir.join("Dune.2021.nfo"),
        "<movie><title>Dune</title><year>2021</year><plot>Force rescan updated plot v3.</plot></movie>",
    )
    .unwrap();
    let s3 = core.rescan_source(sid, true).await.unwrap();
    assert_eq!(s3.updated, 2);
    let movie_after_force = core.library().get_media_detail(movie.id).await.unwrap();
    assert_eq!(
        movie_after_force.summary.overview.as_deref(),
        Some("Force rescan updated plot v3.")
    );

    // 4. Verify zero-FRB JSON RPC route `__fira_query__:library:items_filtered:` works end-to-end
    let rpc_key = format!(
        "{}{}",
        custom_libraries::QUERY_LIBRARY_ITEMS_FILTERED_PREFIX,
        serde_json::json!({
            "kind": "movie",
            "video_codecs": ["hevc"],
            "sort_by": "added_asc",
            "limit": 200,
            "offset": 0
        })
    );
    let rpc_raw = core.get_setting(rpc_key).await.unwrap().unwrap();
    let rpc_items: Vec<MediaItemSummary> = serde_json::from_str(&rpc_raw).unwrap();
    assert_eq!(rpc_items.len(), 1);
    assert_eq!(rpc_items[0].title, "Dune");

    let _ = std::fs::remove_dir_all(&base);
}

fn make_valid_test_png_bytes() -> Vec<u8> {
    vec![
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
        0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
        0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
        0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
        0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]
}

#[tokio::test]
async fn actor_thumbs_and_media_overlay_query_work_and_enforce_kids_profile() {
    let base = std::env::temp_dir().join(format!(
        "fira_actor_overlay_{}_{}",
        std::process::id(),
        current_unix_ms()
    ));
    let _ = std::fs::remove_dir_all(&base);
    let data_dir = base.join("data");
    let media_dir = base.join("media");
    let show_dir = media_dir.join("Aurora");
    let s01_dir = show_dir.join("Season 01");
    let actors_dir = show_dir.join(".actors");
    std::fs::create_dir_all(&s01_dir).unwrap();
    std::fs::create_dir_all(&actors_dir).unwrap();

    let png_bytes = make_valid_test_png_bytes();
    std::fs::write(show_dir.join("poster.jpg"), &png_bytes).unwrap();
    std::fs::write(show_dir.join("clearlogo.png"), &png_bytes).unwrap();
    std::fs::write(show_dir.join("season01-poster.jpg"), &png_bytes).unwrap();
    std::fs::write(actors_dir.join("Jane_Doe.jpg"), &png_bytes).unwrap();
    std::fs::write(actors_dir.join("John_Smith.png"), &png_bytes).unwrap();
    std::fs::write(s01_dir.join("Aurora.S01E01.mkv"), b"fake-video").unwrap();
    std::fs::write(
        show_dir.join("tvshow.nfo"),
        r#"<tvshow>
            <title>Aurora</title>
            <tagline>Beyond the horizon</tagline>
            <mpaa>R</mpaa>
            <lockdata>true</lockdata>
            <actor>
                <name>Jane Doe</name>
                <role>Captain</role>
                <thumb>.actors/Jane_Doe.jpg</thumb>
            </actor>
            <actor>
                <name>John Smith</name>
                <role>Engineer</role>
            </actor>
            <actor>
                <name>Ghost Actor</name>
                <role>Mystery</role>
                <thumb>/nonexistent_docker/People/Ghost_Actor.jpg</thumb>
            </actor>
        </tvshow>"#,
    )
    .unwrap();
    std::fs::write(
        s01_dir.join("season.nfo"),
        r#"<season>
            <seasonnumber>1</seasonnumber>
            <title>Book One: Dawn</title>
            <plot>The journey begins.</plot>
            <year>2024</year>
        </season>"#,
    )
    .unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            name: "Local Show".into(),
            kind: SourceKind::Local,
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

    // 1. Verify Local `.actors/` thumb resolution + fallback + dropping dead paths.
    let series = core
        .library()
        .list_media(Some(MediaKind::Series), 10, 0)
        .await
        .unwrap()
        .into_iter()
        .next()
        .expect("series ingested");
    let credits = core.list_item_credits(series.id).await.unwrap();
    let jane = credits.iter().find(|c| c.name == "Jane Doe").expect("jane");
    assert!(
        jane.profile_image_path
            .as_deref()
            .is_some_and(|p| Path::new(p).is_file()),
        "Jane's relative .actors thumb must resolve to an existing file: {:?}",
        jane.profile_image_path
    );
    let john = credits
        .iter()
        .find(|c| c.name == "John Smith")
        .expect("john");
    assert!(
        john.profile_image_path
            .as_deref()
            .is_some_and(|p| Path::new(p).is_file()),
        "John's missing <thumb> must fall back to .actors/John_Smith.png: {:?}",
        john.profile_image_path
    );
    let ghost = credits
        .iter()
        .find(|c| c.name == "Ghost Actor")
        .expect("ghost");
    assert!(
        ghost.profile_image_path.is_none(),
        "Unresolvable Docker/NAS actor thumb path MUST be dropped, got {:?}",
        ghost.profile_image_path
    );

    // 2. Verify zero-FRB `__fira_query__:media:overlay:<id>` exposes rich local metadata.
    let overlay_raw = core
        .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", series.id.0))
        .await
        .expect("overlay query ok")
        .expect("overlay payload present");
    let overlay_val: serde_json::Value = serde_json::from_str(&overlay_raw).unwrap();
    assert_eq!(overlay_val["lock_data"], serde_json::json!(true));
    assert_eq!(
        overlay_val["tagline"],
        serde_json::json!("Beyond the horizon")
    );
    assert!(
        overlay_val["local_clearlogo"]
            .as_str()
            .is_some_and(|p| Path::new(p).is_file()),
        "local_clearlogo must be exposed"
    );
    assert!(
        overlay_val["season_posters"]["1"]
            .as_str()
            .is_some_and(|p| Path::new(p).is_file()),
        "season_posters['1'] must be exposed"
    );
    assert_eq!(
        overlay_val["seasons"]["1"]["title"],
        serde_json::json!("Book One: Dawn")
    );

    // 3. Kids profile must be denied overlay query for R-rated series.
    let kids = core
        .create_profile(CreateProfileInput {
            name: "Kids".into(),
            avatar_color: None,
            is_kids: true,
            max_rating: Some("PG".into()),
            pin: None,
        })
        .await
        .unwrap();
    core.set_active_profile(kids.id).await.unwrap();
    let denied = core
        .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", series.id.0))
        .await;
    assert!(
        denied.is_err(),
        "Kids profile must not read overlay_json of R-rated series"
    );

    // 4. Verify remote VFS actor thumb caching into ArtworkCache WebP.
    let owner = core
        .library()
        .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
        .await
        .unwrap();
    core.set_active_profile(owner.id).await.unwrap();
    let local_vfs = LocalVfs::new(&media_dir).unwrap();
    let remote_cfg = SourceConfig {
        id: None,
        name: "Remote Mock".into(),
        kind: SourceKind::Smb,
        addresses: vec!["smb://nas.invalid/media".into()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };
    let mut videos = fira_scanner::scan_directory(
        &local_vfs,
        &VfsPath::root(),
        &ScanOptions {
            probe_headers: false,
            read_nfo: true,
            use_shared_index: false,
            ..Default::default()
        },
    )
    .await
    .unwrap();
    let remote_resolved = core
        .prepare_sidecar_artwork(&remote_cfg, &local_vfs, &mut videos)
        .await;
    let cached_jane = remote_resolved
        .get(".actors/Jane_Doe.jpg")
        .expect("remote actor thumb must be cached");
    assert!(
        cached_jane.ends_with(".jpg") && Path::new(cached_jane).is_file(),
        "remote actor thumb should be transcoded to cached JPEG: {cached_jane}"
    );
    let cached_john = remote_resolved
        .get("__actor_thumb__:john smith")
        .expect("remote .actors fallback thumb must be cached");
    assert!(cached_john.ends_with(".jpg") && Path::new(cached_john).is_file());

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn profile_blocked_sources_rpc_and_overlay_is_nsfw_flag() {
    let base = std::env::temp_dir().join(format!(
        "fira_profile_acl_rpc_{}_{}",
        std::process::id(),
        current_unix_ms()
    ));
    let data_dir = base.join("data");
    let media_dir = base.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(media_dir.join("Movie (2023).mkv"), b"fake").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let owner = core
        .library()
        .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
        .await
        .unwrap();
    let kids = core
        .create_profile(CreateProfileInput {
            name: "Kids".into(),
            avatar_color: None,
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
            name: "Restricted".into(),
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
    let movie = &items[0];

    // 1. Owner overlay exposes is_nsfw: false by default, and true when adult flag is set.
    let overlay_raw = core
        .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", movie.id.0))
        .await
        .unwrap()
        .unwrap();
    let overlay_val: serde_json::Value = serde_json::from_str(&overlay_raw).unwrap();
    assert_eq!(overlay_val["is_nsfw"], serde_json::json!(false));

    core.library()
        .set_manual_metadata_override(
            movie.id,
            fira_library::ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({"adult": true})),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    let overlay_adult_raw = core
        .get_setting(format!("{QUERY_MEDIA_OVERLAY_PREFIX}{}", movie.id.0))
        .await
        .unwrap()
        .unwrap();
    let overlay_adult: serde_json::Value = serde_json::from_str(&overlay_adult_raw).unwrap();
    assert_eq!(overlay_adult["is_nsfw"], serde_json::json!(true));

    // 2. Zero-FRB set/query blocked sources via key suffix and value payload.
    let payload = serde_json::json!({
        "profile_id": kids.id,
        "blocked_source_ids": [sid.0, sid.0, -5],
    })
    .to_string();
    core.set_setting(
        format!("{CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX}{payload}"),
        String::new(),
    )
    .await
    .unwrap();
    let queried_raw = core
        .get_setting(format!("{QUERY_PROFILE_BLOCKED_SOURCES_PREFIX}{}", kids.id))
        .await
        .unwrap()
        .unwrap();
    let queried: Vec<i64> = serde_json::from_str(&queried_raw).unwrap();
    assert_eq!(queried, vec![sid.0]);

    // Owner rejects non-empty blocked sources.
    let owner_err = core
        .set_setting(
            CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX.to_string(),
            serde_json::json!({
                "profile_id": owner.id,
                "blocked_source_ids": [sid.0],
            })
            .to_string(),
        )
        .await;
    assert!(owner_err.is_err());

    // 3. Playback resolution cleanly denies blocked-source item for Kids profile.
    core.set_active_profile(kids.id).await.unwrap();
    assert!(core.resolve_playback(movie.id).await.is_err());
    core.set_active_profile(owner.id).await.unwrap();
    assert!(core.resolve_playback(movie.id).await.is_ok());

    // 4. Value-only clear resets ACL to empty array.
    core.set_setting(
        CMD_PROFILE_SET_BLOCKED_SOURCES_PREFIX.to_string(),
        serde_json::json!({
            "profile_id": kids.id,
            "blocked_source_ids": [],
        })
        .to_string(),
    )
    .await
    .unwrap();
    let cleared_raw = core
        .get_setting(format!("{QUERY_PROFILE_BLOCKED_SOURCES_PREFIX}{}", kids.id))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(cleared_raw, "[]");

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn series_play_skips_specials_and_extras_and_rescan_all_reports_errors() {
    let base = std::env::temp_dir().join(format!(
        "fira_series_play_rescan_{}_{}",
        std::process::id(),
        current_unix_ms()
    ));
    let _ = std::fs::remove_dir_all(&base);
    let data_dir = base.join("data");
    let media_dir = base.join("media");
    let show_dir = media_dir.join("Chronicle");
    let s00_dir = show_dir.join("Season 00");
    let s01_dir = show_dir.join("Season 01");
    let extras_dir = show_dir.join("Trailers");
    std::fs::create_dir_all(&s00_dir).unwrap();
    std::fs::create_dir_all(&s01_dir).unwrap();
    std::fs::create_dir_all(&extras_dir).unwrap();

    std::fs::write(s00_dir.join("Chronicle.S00E01.mkv"), b"special-01").unwrap();
    std::fs::write(s01_dir.join("Chronicle.S01E01.mkv"), b"episode-01").unwrap();
    std::fs::write(s01_dir.join("Chronicle.S01E02.mkv"), b"episode-02").unwrap();
    std::fs::write(extras_dir.join("Official Trailer.mkv"), b"trailer-01").unwrap();

    let core = FiraCore::open(&data_dir, None).await.unwrap();
    let sid = core
        .add_source(SourceConfig {
            id: None,
            name: "Local Series".into(),
            kind: SourceKind::Local,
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

    let series = core
        .library()
        .list_media(Some(MediaKind::Series), 10, 0)
        .await
        .unwrap()
        .into_iter()
        .next()
        .expect("series present");
    let detail = core.get_media_detail(series.id).await.unwrap();
    let ep1 = detail
        .episodes
        .iter()
        .find(|e| {
            e.kind == MediaKind::Episode && e.season_no == Some(1) && e.episode_no == Some(1)
        })
        .expect("S01E01");
    let ep2 = detail
        .episodes
        .iter()
        .find(|e| {
            e.kind == MediaKind::Episode && e.season_no == Some(1) && e.episode_no == Some(2)
        })
        .expect("S01E02");

    // 1. Fresh series with unwatched S00E01 + S01E01 + S01E02 + Trailer -> plays S01E01 (NOT S00E01).
    let t1 = core.resolve_playback(series.id).await.unwrap();
    assert_eq!(t1.item_id, ep1.id, "must launch S01E01 instead of S00E01");

    // 2. Watch S01E01 -> plays S01E02 (NOT S00E01).
    core.set_item_watched(ep1.id, true).await.unwrap();
    let t2 = core.resolve_playback(series.id).await.unwrap();
    assert_eq!(
        t2.item_id, ep2.id,
        "must advance to S01E02 instead of S00E01"
    );

    // 3. Start S01E02 (in-progress) while unwatching S01E01 -> resumes S01E02.
    core.set_item_watched(ep1.id, false).await.unwrap();
    core.save_watch_progress(WatchProgress {
        item_uid: ep2.uid.0.clone(),
        position_ms: 90_000,
        duration_ms: 1_800_000,
        is_watched: false,
        play_count: 1,
        last_played_at: current_unix_ms(),
        ..Default::default()
    })
    .await
    .unwrap();
    let t3 = core.resolve_playback(series.id).await.unwrap();
    assert_eq!(t3.item_id, ep2.id, "must resume in-progress S01E02");

    // 4. Mark all regular episodes watched -> restarts S01E01 (NEVER Trailer or S00E01).
    core.set_item_watched(ep1.id, true).await.unwrap();
    core.set_item_watched(ep2.id, true).await.unwrap();
    let t4 = core.resolve_playback(series.id).await.unwrap();
    assert_eq!(
        t4.item_id, ep1.id,
        "all regular watched must restart S01E01, never Trailer or Special"
    );

    // 5. Pure unit checks: only specials falls back to S00E01; only extras returns None.
    let special_only = detail
        .episodes
        .iter()
        .filter(|e| e.season_no == Some(0))
        .cloned()
        .collect::<Vec<_>>();
    let picked_special = pick_series_playback_episode(&special_only)
        .expect("falls back to S00E01 when no regular episodes exist");
    assert_eq!(picked_special.kind, MediaKind::Episode);
    assert_eq!(picked_special.season_no, Some(0));

    let extras_only = detail
        .episodes
        .iter()
        .filter(|e| e.kind == MediaKind::Other)
        .cloned()
        .collect::<Vec<_>>();
    assert!(!extras_only.is_empty());
    assert!(
        pick_series_playback_episode(&extras_only).is_none(),
        "extras alone must never be auto-played"
    );

    // 6. Add a broken local source and run CMD_RESCAN_ALL_SOURCES -> failed_sources & errors are reported.
    let broken_path = base.join("does_not_exist_folder");
    core.add_source(SourceConfig {
        id: None,
        name: "Offline NAS".into(),
        kind: SourceKind::Local,
        addresses: vec![broken_path.to_string_lossy().to_string()],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    })
    .await
    .unwrap();

    core.set_setting(CMD_RESCAN_ALL_SOURCES.to_string(), "1".to_string())
        .await
        .unwrap();
    let raw_res = core
        .get_setting(CMD_RESULT_RESCAN_ALL_SOURCES.to_string())
        .await
        .unwrap()
        .expect("rescan all result");
    let parsed_res: serde_json::Value = serde_json::from_str(&raw_res).unwrap();
    assert_eq!(parsed_res["sources_scanned"], serde_json::json!(2));
    assert_eq!(parsed_res["failed_sources"], serde_json::json!(1));
    let errs = parsed_res["errors"].as_array().expect("errors array");
    assert_eq!(errs.len(), 1);
    assert!(errs[0].as_str().unwrap_or_default().contains("Offline NAS"));

    let _ = std::fs::remove_dir_all(&base);
}

#[tokio::test]
async fn scan_cancel_rpc_and_known_probes_and_media_server_sync_back_work() {
    use axum::extract::Query;
    use axum::routing::{delete, get, post, put};
    use axum::{Json, Router};

    let base = std::env::temp_dir().join(format!(
        "fira_core_v056_e2e_{}_{}",
        std::process::id(),
        now_ms()
    ));
    let _ = std::fs::remove_dir_all(&base);
    let media_dir = base.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    std::fs::write(media_dir.join("TestMovie.2024.mkv"), b"fake-mkv").unwrap();

    #[derive(Default)]
    struct MemKeychain(std::sync::Mutex<HashMap<String, String>>);
    impl CredentialStore for MemKeychain {
        fn get(&self, key: &str) -> Option<String> {
            self.0.lock().unwrap().get(key).cloned()
        }
        fn set(&self, key: &str, secret: &str) -> Result<()> {
            self.0.lock().unwrap().insert(key.into(), secret.into());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0.lock().unwrap().remove(key);
            Ok(())
        }
    }
    let creds = Arc::new(MemKeychain::default());
    creds.set("jf_k", "jf-tok").unwrap();
    creds.set("plex_k", "plex-tok").unwrap();

    let core = FiraCore::open(base.join("data"), Some(creds))
        .await
        .unwrap();

    // 1. __fira_cmd__:scan:cancel cancels both specific source_id and all active scans,
    //    and scan_selected_paths_with_report honors cancel token.
    let guard1 = ActiveScanGuard::register(core.active_scans.clone(), SourceId(101));
    let guard2 = ActiveScanGuard::register(core.active_scans.clone(), SourceId(202));
    core.set_setting(
        CMD_SCAN_CANCEL.to_string(),
        serde_json::json!({ "source_id": 101 }).to_string(),
    )
    .await
    .unwrap();
    assert!(guard1.is_cancelled());
    assert!(!guard2.is_cancelled());
    core.set_setting(
        CMD_SCAN_CANCEL.to_string(),
        r#"{"source_id":null}"#.to_string(),
    )
    .await
    .unwrap();
    assert!(guard2.is_cancelled());

    let vfs = LocalVfs::new(&media_dir).unwrap();
    let cancel_flag = Arc::new(AtomicBool::new(true));
    let cancel_err = scan_selected_paths_with_report(
        &vfs,
        &VfsPath::root(),
        &["TestMovie.2024.mkv".to_string()],
        &ScanOptions {
            cancel: Some(cancel_flag),
            ..Default::default()
        },
    )
    .await
    .unwrap_err();
    assert_eq!(cancel_err.code, ErrorCode::Cancelled);

    // 2. Indexed Jellyfin watched/season/favorite sync-back + transcode ActiveEncodings stop
    let jf_calls = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    let jf_calls_c = jf_calls.clone();
    let jf_app = Router::new()
        .route(
            "/Users/Me",
            get(|| async { Json(serde_json::json!({ "Id": "user-1" })) }),
        )
        .route(
            "/Items",
            get(|| async {
                Json(serde_json::json!({
                    "TotalRecordCount": 1,
                    "Items": [{
                        "Id": "jf-ep-1",
                        "Name": "Episode One",
                        "Type": "Episode",
                        "SeriesId": "jf-show-1",
                        "SeriesName": "Demo Show",
                        "ParentIndexNumber": 1,
                        "IndexNumber": 1,
                        "RunTimeTicks": 12_000_000_000i64,
                        "MediaSources": [{
                            "Id": "ms-1",
                            "Container": "mkv",
                            "Size": 1024000,
                            "Bitrate": 8_000_000
                        }]
                    }]
                }))
            }),
        )
        .route(
            "/Users/{uid}/PlayedItems/jf-ep-1",
            post({
                let log = jf_calls_c.clone();
                move || {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push("POST PlayedItems".into());
                        axum::http::StatusCode::OK
                    }
                }
            })
            .delete({
                let log = jf_calls_c.clone();
                move || {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push("DELETE PlayedItems".into());
                        axum::http::StatusCode::OK
                    }
                }
            }),
        )
        .route(
            "/Users/{uid}/FavoriteItems/jf-ep-1",
            post({
                let log = jf_calls_c.clone();
                move || {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push("POST FavoriteItems".into());
                        axum::http::StatusCode::OK
                    }
                }
            }),
        )
        .route(
            "/Items/jf-ep-1/PlaybackInfo",
            post(|| async {
                Json(serde_json::json!({
                    "PlaySessionId": "ps-42",
                    "MediaSources": [{
                        "Id": "ms-1",
                        "Container": "mkv",
                        "SupportsDirectPlay": false,
                        "SupportsTranscoding": true,
                        "TranscodingUrl": "/Videos/jf-ep-1/master.m3u8?PlaySessionId=ps-42"
                    }]
                }))
            }),
        )
        .route(
            "/Sessions/Playing",
            post({
                let log = jf_calls_c.clone();
                move || {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push("POST Sessions/Playing".into());
                        axum::http::StatusCode::NO_CONTENT
                    }
                }
            }),
        )
        .route(
            "/Videos/ActiveEncodings",
            delete({
                let log = jf_calls_c.clone();
                move || {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push("DELETE ActiveEncodings".into());
                        axum::http::StatusCode::NO_CONTENT
                    }
                }
            }),
        );
    let jf_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let jf_addr = jf_listener.local_addr().unwrap();
    let jf_server = tokio::spawn(async move {
        let _ = axum::serve(jf_listener, jf_app).await;
    });

    let jf_sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Jellyfin,
            name: "JF-Sync".into(),
            addresses: vec![format!("http://{jf_addr}")],
            root_path: String::new(),
            credential_ref: Some("jf_k".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(jf_sid, false).await.unwrap();
    let jf_eps = core
        .library()
        .list_media(Some(MediaKind::Episode), 10, 0)
        .await
        .unwrap();
    let jf_ep = &jf_eps[0];

    core.set_item_watched(jf_ep.id, true).await.unwrap();
    core.set_item_watched(jf_ep.id, false).await.unwrap();
    core.set_favorite(jf_ep.id, true).await.unwrap();
    if let Some(parent_id) = jf_ep.parent_id {
        core.set_season_watched(parent_id, 1, true).await.unwrap();
    }
    // Force transcode playback -> POST /Sessions/Playing -> stop -> DELETE /Videos/ActiveEncodings
    core.set_setting("playback.direct_play".into(), "false".into())
        .await
        .unwrap();
    let target = core.resolve_playback(jf_ep.id).await.unwrap();
    core.set_setting(
        CMD_PLAYBACK_STOP_SESSION.to_string(),
        serde_json::json!({ "uri": target.uri, "position_ms": 5000 }).to_string(),
    )
    .await
    .unwrap();

    // Give spawned Jellyfin sync-back tasks a brief moment to hit localhost mock
    let deadline = std::time::Instant::now() + Duration::from_secs(3);
    loop {
        let snapshot = jf_calls.lock().unwrap().clone();
        if snapshot.iter().any(|s| s == "POST PlayedItems")
            && snapshot.iter().any(|s| s == "DELETE PlayedItems")
            && snapshot.iter().any(|s| s == "POST FavoriteItems")
            && snapshot.iter().any(|s| s == "POST Sessions/Playing")
            && snapshot.iter().any(|s| s == "DELETE ActiveEncodings")
        {
            break;
        }
        if std::time::Instant::now() >= deadline {
            panic!("missing Jellyfin sync-back calls; observed={snapshot:?}");
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }

    // 3. Indexed Plex scan preserves external subtitles + playback proxies them + scrobble/favorite sync-back
    let plex_calls = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    let plex_calls_c = plex_calls.clone();
    let plex_app = Router::new()
        .without_v07_checks()
        .route(
            "/library/sections",
            get(|| async {
                r#"<MediaContainer><Directory key="1" type="movie" title="Movies"/></MediaContainer>"#
            }),
        )
        .route(
            "/library/sections/1/all",
            get(|| async {
                r#"<MediaContainer totalSize="1">
                    <Video ratingKey="901" type="movie" title="Plex Film" year="2024" duration="7200000">
                        <Media container="mkv" videoCodec="hevc" width="1920" height="1080">
                            <Part key="/library/parts/10/file.mkv" size="2048000" container="mkv">
                                <Stream streamType="3" codec="srt" language="English" languageCode="eng" displayTitle="English (External)" key="/library/streams/555"/>
                            </Part>
                        </Media>
                    </Video>
                </MediaContainer>"#
            }),
        )
        .route(
            "/library/metadata/901",
            get(|| async {
                r#"<MediaContainer>
                    <Video ratingKey="901" type="movie" title="Plex Film">
                        <Media container="mkv">
                            <Part key="/library/parts/10/file.mkv" size="2048000" container="mkv"/>
                        </Media>
                    </Video>
                </MediaContainer>"#
            }),
        )
        .route(
            "/:/scrobble",
            get({
                let log = plex_calls_c.clone();
                move |Query(q): Query<HashMap<String, String>>| {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push(format!(
                            "scrobble:{}",
                            q.get("key").cloned().unwrap_or_default()
                        ));
                        axum::http::StatusCode::OK
                    }
                }
            }),
        )
        .route(
            "/:/rate",
            put({
                let log = plex_calls_c.clone();
                move |Query(q): Query<HashMap<String, String>>| {
                    let log = log.clone();
                    async move {
                        log.lock().unwrap().push(format!(
                            "rate:{}:{}",
                            q.get("key").cloned().unwrap_or_default(),
                            q.get("rating").cloned().unwrap_or_default()
                        ));
                        axum::http::StatusCode::OK
                    }
                }
            }),
        );
    let plex_listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let plex_addr = plex_listener.local_addr().unwrap();
    let plex_server = tokio::spawn(async move {
        let _ = axum::serve(plex_listener, plex_app).await;
    });

    let plex_sid = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Plex,
            name: "Plex-Sync".into(),
            addresses: vec![format!("http://{plex_addr}")],
            root_path: String::new(),
            credential_ref: Some("plex_k".into()),
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(plex_sid, false).await.unwrap();
    let plex_movies = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    let plex_movie = plex_movies
        .iter()
        .find(|m| m.title == "Plex Film")
        .expect("scanned Plex movie");
    let plex_target = core.resolve_playback(plex_movie.id).await.unwrap();
    assert_eq!(
        plex_target.external_subtitles.len(),
        1,
        "Plex indexed playback must register external subtitles"
    );
    assert!(plex_target.external_subtitles[0].uri.contains("/sub/"));

    core.set_item_watched(plex_movie.id, true).await.unwrap();
    core.set_favorite(plex_movie.id, true).await.unwrap();
    let deadline = std::time::Instant::now() + Duration::from_secs(3);
    loop {
        let snapshot = plex_calls.lock().unwrap().clone();
        if snapshot.iter().any(|s| s == "scrobble:901")
            && snapshot.iter().any(|s| s == "rate:901:10")
        {
            break;
        }
        if std::time::Instant::now() >= deadline {
            panic!("missing Plex sync-back calls; observed={snapshot:?}");
        }
        tokio::time::sleep(Duration::from_millis(25)).await;
    }

    jf_server.abort();
    plex_server.abort();
    let _ = std::fs::remove_dir_all(&base);
}

