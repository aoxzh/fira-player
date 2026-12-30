// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]

mod playback_and_transcode_tests;
mod profile_and_library_tests;
mod source_and_scan_tests;

use crate::rpc_registry::{
    PlaybackQuery, RpcCommand, RpcEnvelope, RpcErrorCode, RpcQuery,
    QUERY_PLAYBACK_DELIVERY_CONTEXT_PREFIX, RPC_SCHEMA_VERSION,
};
use crate::*;
use fira_types::*;
use fira_vfs::VfsPath;
use std::collections::BTreeMap;

#[tokio::test]
async fn playback_stream_info_distinguishes_explicit_delivery_context_from_legacy_uri_fallback() {
    let dir = std::env::temp_dir().join(format!("fira_delivery_ctx_test_{}", uuid::Uuid::new_v4()));
    let media_dir = dir.join("media");
    std::fs::create_dir_all(&media_dir).unwrap();
    let movie_path = media_dir.join("Dune (2021).mkv");
    std::fs::write(&movie_path, b"FAKE_MKV_BYTES_0123456789").unwrap();

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let source_id = core
        .add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Local Movies".to_string(),
            addresses: vec![media_dir.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .unwrap();
    core.scan_source(source_id, false).await.unwrap();
    let items = core
        .library()
        .list_media(Some(MediaKind::Movie), 10, 0)
        .await
        .unwrap();
    let target = core.resolve_playback(items[0].id).await.unwrap();

    // 1. Registered local playback carries explicit DeliveryContext (never legacy URI inferred).
    let info = core.get_playback_stream_info(&target.uri);
    assert!(info.is_explicit_session());
    assert!(!info.is_legacy_uri_inferred);
    assert_eq!(info.source_kind, "local");
    assert_eq!(info.delivery_mode, "local_file");
    let ctx = info.effective_delivery_context();
    assert_eq!(ctx.origin, DeliveryContextOrigin::ExplicitSession);
    assert!(ctx.is_explicit());
    assert!(!ctx.via_proxy);
    assert!(!ctx.can_transcode);
    assert!(core
        .lookup_registered_playback_stream_info(&target.uri)
        .is_some());

    // Querying via frozen zero-FRB delivery_context RPC returns explicit JSON.
    let raw_ctx = core
        .get_setting(format!(
            "{QUERY_PLAYBACK_DELIVERY_CONTEXT_PREFIX}{}",
            target.uri
        ))
        .await
        .unwrap()
        .expect("delivery context json");
    let parsed_ctx: DeliveryContext = serde_json::from_str(&raw_ctx).unwrap();
    assert_eq!(parsed_ctx.origin, DeliveryContextOrigin::ExplicitSession);
    assert_eq!(parsed_ctx.source_kind, "local");

    // 2. Registered explicit Jellyfin HLS session reports explicit context with play_session_id & can_transcode=true.
    let hls_uri = "http://127.0.0.1:43210/stream/deadbeef/master.m3u8";
    core.record_playback_stream(
        PlaybackStreamInfo {
            uri: hls_uri.to_string(),
            transcodable: true,
            delivery_mode: "hls_transcode".to_string(),
            source_kind: "jellyfin".to_string(),
            container: "m3u8".to_string(),
            version_label: Some("1080p".to_string()),
            source_bitrate_bps: Some(12_000_000),
            requested_bitrate_bps: Some(4_000_000),
            actual_bitrate_bps: Some(4_000_000),
            requested_max_height: Some(1080),
            play_session_id: Some("ps-99".to_string()),
            media_source_id: Some("ms-42".to_string()),
            is_legacy_uri_inferred: false,
            delivery_context: None,
        },
        None,
    );
    let hls_info = core.get_playback_stream_info(hls_uri);
    assert!(!hls_info.is_legacy_uri_inferred);
    let hls_ctx = hls_info.effective_delivery_context();
    assert_eq!(hls_ctx.origin, DeliveryContextOrigin::ExplicitSession);
    assert_eq!(hls_ctx.source_kind, "jellyfin");
    assert_eq!(hls_ctx.delivery_mode, "hls_transcode");
    assert!(hls_ctx.via_proxy);
    assert!(hls_ctx.can_transcode);
    assert_eq!(hls_ctx.play_session_id.as_deref(), Some("ps-99"));
    assert_eq!(hls_ctx.media_source_id.as_deref(), Some("ms-42"));

    // 3. Unregistered HTTP URI falls back to LegacyUriFallback and returns None from strict lookup.
    let unknown_uri = "https://cdn.example.invalid/unregistered/video.mp4";
    assert!(core
        .lookup_registered_playback_stream_info(unknown_uri)
        .is_none());
    let inferred = core.get_playback_stream_info(unknown_uri);
    assert!(inferred.is_legacy_uri_inferred);
    assert!(!inferred.is_explicit_session());
    assert_eq!(inferred.delivery_mode, "direct_play");
    assert_eq!(inferred.source_kind, "unknown");
    let inferred_ctx = inferred.effective_delivery_context();
    assert_eq!(
        inferred_ctx.origin,
        DeliveryContextOrigin::LegacyUriFallback
    );
    assert!(inferred_ctx.is_legacy_inferred());

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn vfs_for_scan_vs_vfs_for_playback_enforce_distinct_not_found_failover_policies() {
    let dir = std::env::temp_dir().join(format!(
        "fira_core_vfs_policy_test_{}",
        uuid::Uuid::new_v4()
    ));
    let primary = dir.join("nas_primary");
    let backup = dir.join("nas_backup");
    std::fs::create_dir_all(&primary).unwrap();
    std::fs::create_dir_all(&backup).unwrap();
    std::fs::write(primary.join("primary_only.mkv"), b"PRIMARY").unwrap();
    std::fs::write(backup.join("backup_only.mkv"), b"BACKUP!").unwrap();

    let core = FiraCore::open(dir.join("data"), None).await.unwrap();
    let cfg = SourceConfig {
        id: Some(SourceId(77)),
        kind: SourceKind::Local,
        name: "Mirrored NAS".to_string(),
        addresses: vec![
            primary.to_string_lossy().into_owned(),
            backup.to_string_lossy().into_owned(),
        ],
        root_path: String::new(),
        credential_ref: None,
        options: BTreeMap::new(),
        enabled: true,
        allow_insecure_tls: false,
    };

    // Scan VFS retains StopOnConfirmedNotFound once primary is verified.
    let scan_vfs = core.vfs_for_scan(&cfg).unwrap();
    scan_vfs.list_dir(&VfsPath::root()).await.unwrap();
    let scan_err = scan_vfs
        .stat(&VfsPath::parse("backup_only.mkv").unwrap())
        .await
        .unwrap_err();
    assert_eq!(scan_err.code, ErrorCode::NotFound);

    // Playback VFS uses FallbackOnNotFound and transparently serves backup_only.mkv.
    let playback_vfs = core.vfs_for_playback(&cfg).unwrap();
    playback_vfs.list_dir(&VfsPath::root()).await.unwrap();
    let bytes = playback_vfs
        .read_range(&VfsPath::parse("backup_only.mkv").unwrap(), 0..7)
        .await
        .unwrap();
    assert_eq!(&bytes[..], b"BACKUP!");
    assert_eq!(playback_vfs.active_failover_index(), Some(1));

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn typed_rpc_registry_dispatches_via_setting_shims_and_direct_api() {
    let dir = std::env::temp_dir().join(format!("fira_rpc_registry_e2e_{}", uuid::Uuid::new_v4()));
    let core = FiraCore::open(dir.join("data"), None).await.unwrap();

    // Direct typed query execution
    let raw_storage = core
        .execute_rpc_query(RpcQuery::Offline(
            crate::rpc_registry::OfflineQuery::Storage,
        ))
        .await
        .unwrap()
        .expect("storage json");
    assert!(raw_storage.contains("quota_mb"));

    // Compatibility shim through get_setting / set_setting
    let raw_stats = core
        .get_setting("__fira_query__:playback:proxy_stats:".to_string())
        .await
        .unwrap()
        .expect("proxy stats json");
    assert!(raw_stats.contains("active_tokens"));

    let q = RpcQuery::parse_strict("__fira_query__:playback:info:/tmp/sample.mkv").unwrap();
    assert_eq!(
        q,
        RpcQuery::Playback(PlaybackQuery::StreamInfo {
            uri: "/tmp/sample.mkv".to_string(),
        })
    );
    let info_json = core.execute_rpc_query(q).await.unwrap().expect("info");
    let info: PlaybackStreamInfo = serde_json::from_str(&info_json).unwrap();
    assert!(info.is_legacy_uri_inferred);
    assert_eq!(info.delivery_mode, "local_file");

    // Typed command dispatch via set_setting shim
    core.set_setting(
        crate::rpc_registry::CMD_OFFLINE_RECONCILE_NETWORK.to_string(),
        String::new(),
    )
    .await
    .unwrap();
    assert!(RpcCommand::parse_strict("normal.key", "1").is_err());

    let env: RpcEnvelope<()> = RpcEnvelope::err(RpcErrorCode::UnknownOperation, "unsupported");
    assert_eq!(env.version, RPC_SCHEMA_VERSION);
    assert!(!env.ok);

    let _ = std::fs::remove_dir_all(&dir);
}
