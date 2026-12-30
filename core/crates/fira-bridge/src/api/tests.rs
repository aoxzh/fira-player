// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#![allow(clippy::expect_used, clippy::unwrap_used)]

use super::*;

#[test]
fn extended_bridge_end_to_end_flows() {
    let base = std::env::temp_dir().join(format!("fira_bridge_e2e_{}", std::process::id()));
    let data_dir = base.join("data");
    let media_dir = base.join("media");
    let _ = std::fs::remove_dir_all(&base);
    std::fs::create_dir_all(&media_dir).expect("mkdir media");

    // 准备一部带 NFO 与本地侧车弹幕的测试电影
    std::fs::write(
        media_dir.join("Inception (2010) 2160p HDR10.mkv"),
        b"dummy-mkv",
    )
    .expect("write mkv");
    std::fs::write(
        media_dir.join("Inception (2010) 2160p HDR10.xml"),
        r#"<i><d p="12.5,1,25,16777215,1700000000,0,abc,1">梦境开始</d></i>"#,
    )
    .expect("write danmaku");
    std::fs::write(
        media_dir.join("movie.nfo"),
        r#"<?xml version="1.0" encoding="utf-8"?>
        <movie>
          <title>盗梦空间</title>
          <year>2010</year>
          <rating>8.8</rating>
          <uniqueid type="tmdb">27205</uniqueid>
          <genre>科幻</genre>
          <director>Christopher Nolan</director>
          <actor><name>Leonardo DiCaprio</name></actor>
        </movie>"#,
    )
    .expect("write nfo");

    let port = init_core(data_dir.to_string_lossy().to_string()).expect("init_core");
    assert!(port > 0);

    // 凭据写入与清除不报错
    set_opensubtitles_api_key(Some("os-test-key".into())).expect("set os key");
    set_dandanplay_credentials(Some("dd-id".into()), Some("dd-sec".into())).expect("set dd");
    set_ai_translator_api_key(Some("ai-key".into())).expect("set ai");
    set_opensubtitles_api_key(None).expect("clear os key");

    // 公有领域内置规则与商店渠道插件过滤
    let rule_json = builtin_public_domain_rule_json();
    assert!(rule_json.contains("archive.org"));
    let store_plugins = list_plugins_for_channel("app_store".into()).expect("store plugins");
    assert!(store_plugins.is_empty());

    // 添加本机源并扫描入库
    let sid = add_source(
        "local".into(),
        "TestMedia".into(),
        media_dir.to_string_lossy().to_string(),
        String::new(),
        None,
        None,
        None,
    )
    .expect("add_source");
    scan_source(sid, false).expect("scan_source");

    // 筛选 + 类型 + 演职员 + 多版本
    let genres = list_genres().expect("list_genres");
    assert!(genres.iter().any(|g| g.name == "科幻"));

    let filtered = list_items_filtered(LibraryFilterDto {
        kind: "movie".into(),
        genre: Some("科幻".into()),
        year_min: Some(2005),
        year_max: Some(2015),
        hdr_only: true,
        min_resolution_height: Some(2160),
        watched_state: "unwatched".into(),
        favorites_only: false,
        sort_by: "rating_desc".into(),
        limit: 20,
        offset: 0,
    })
    .expect("list_items_filtered");
    assert_eq!(filtered.len(), 1);
    let item_id = filtered[0].id;

    let credits = list_item_credits(item_id).expect("list_item_credits");
    assert_eq!(credits.len(), 2);
    let nolan_id = find_person_by_name("Christopher Nolan".into())
        .expect("find_person")
        .expect("nolan id");
    let nolan = get_person_detail(nolan_id).expect("get_person_detail");
    assert_eq!(nolan.credits.len(), 1);

    let versions = list_item_versions(item_id).expect("list_item_versions");
    assert_eq!(versions.len(), 1);
    let best = select_best_version(item_id, true)
        .expect("select_best_version")
        .expect("best exists");
    assert!(best.is_local);

    // 本地侧车弹幕拉取
    let dm = fetch_danmaku_for_item(item_id, false).expect("fetch_danmaku");
    assert_eq!(dm.source, "sidecar_xml");
    assert_eq!(dm.comments.len(), 1);
    assert_eq!(dm.comments[0].text, "梦境开始");

    // 手动保存片头跳过并读取
    let intro = save_manual_intro_segment(item_id, "intro".into(), 10_000, 95_000)
        .expect("save_manual_intro");
    assert_eq!(intro.kind, "intro");
    let segs = get_intro_segments_for_item(item_id).expect("get_intro_segments");
    assert_eq!(segs.len(), 1);
    assert_eq!(segs[0].start_ms, 10_000);

    // NFO 原子写回（首次写入同名 nfo，二次 overwrite=false 跳过）
    let first_write = write_nfo_for_item(item_id, false).expect("write_nfo 1");
    assert_eq!(first_write.outcome, "written");
    let second_write = write_nfo_for_item(item_id, false).expect("write_nfo 2");
    assert_eq!(second_write.outcome, "skipped_existing");

    // 离线智能清理与续集规划（无异常）
    let cleaned = auto_clean_watched_downloads().expect("auto_clean");
    assert!(cleaned.is_empty());
    let planned = plan_next_unwatched_episodes(item_id, 3).expect("plan_next");
    assert!(planned.is_empty());

    // Kazumi 规则导入 -> 列出 -> 商店渠道隐藏 -> 禁用 -> 导出 -> 删除（仅使用合成 example.invalid 夹具）
    let sample_kazumi_json = r#"{
        "api": "1",
        "type": "anime",
        "name": "Synthetic Fixture Rule",
        "version": "1.0",
        "muliSources": true,
        "useWebview": false,
        "useNativePlayer": true,
        "usePost": false,
        "baseURL": "https://fixture.example.invalid",
        "searchURL": "https://fixture.example.invalid/search?q=@keyword",
        "searchList": "//div[@class='card']",
        "searchName": ".//a/text()",
        "searchResult": ".//a/@href",
        "chapterRoads": "//ul[@class='road']",
        "chapterResult": ".//a"
    }"#;
    let imported = kazumi_import_rule_json(sample_kazumi_json.into()).expect("kazumi import");
    assert_eq!(imported.len(), 1);
    let rule_id = imported[0].id.clone();
    assert!(imported[0].enabled);
    assert!(imported[0].multi_sources);

    let all_rules = kazumi_list_rules().expect("kazumi list");
    assert_eq!(all_rules.len(), 1);
    assert_eq!(all_rules[0].name, "Synthetic Fixture Rule");

    let open_rules =
        kazumi_list_rules_for_channel("open_source".into()).expect("kazumi open_source");
    assert_eq!(open_rules.len(), 1);
    let store_rules =
        kazumi_list_rules_for_channel("app_store".into()).expect("kazumi app_store");
    assert!(store_rules.is_empty());

    let disabled = kazumi_set_rule_enabled(rule_id.clone(), false).expect("kazumi disable");
    assert!(!disabled.enabled);

    let exported = kazumi_export_rule_json(rule_id.clone()).expect("kazumi export");
    assert!(exported.contains("fixture.example.invalid"));

    let deleted = kazumi_delete_rule(rule_id).expect("kazumi delete");
    assert!(deleted);
    assert!(kazumi_list_rules()
        .expect("kazumi list after delete")
        .is_empty());

    // Wave 4: IPTV 导入 -> 分组 -> 收藏 -> XMLTV EPG -> 播放解析 -> 删除（仅合成 example.invalid）
    let m3u = "#EXTM3U\n\
#EXTINF:-1 tvg-id=\"ch1\" group-title=\"News\",Synthetic News HD\n\
#EXTVLCOPT:http-user-agent=FiraLive/1.0\n\
https://live.example.invalid/news/index.m3u8\n";
    let pl = iptv_import_m3u_text("Test IPTV".into(), m3u.into(), None).expect("iptv import");
    assert_eq!(pl.channel_count, 1);
    assert_eq!(iptv_list_playlists().expect("iptv playlists").len(), 1);
    assert_eq!(
        iptv_list_groups(Some(pl.id.clone())).expect("iptv groups"),
        vec!["News".to_string()]
    );
    let chs = iptv_list_channels(Some(pl.id.clone()), Some("News".into()), None, false)
        .expect("iptv channels");
    assert_eq!(chs.len(), 1);
    assert!(iptv_toggle_favorite(chs[0].id.clone()).expect("iptv fav"));

    let epg_xml = r#"<?xml version="1.0" encoding="UTF-8"?>
    <tv>
      <channel id="ch1"><display-name>Synthetic News HD</display-name></channel>
      <programme start="20261223100000 +0000" stop="20261223110000 +0000" channel="ch1">
        <title>Morning Bulletin</title>
      </programme>
      <programme start="20261223110000 +0000" stop="20261223120000 +0000" channel="ch1">
        <title>Noon Report</title>
      </programme>
    </tv>"#;
    let prog_count = iptv_load_epg_xml(epg_xml.into()).expect("load epg");
    assert_eq!(prog_count, 2);
    // 2026-12-23T10:30:00Z = 1798021800
    let nn = iptv_get_now_next(chs[0].id.clone(), 1_798_021_800).expect("now next");
    assert_eq!(
        nn.now.as_ref().map(|p| p.title.as_str()),
        Some("Morning Bulletin")
    );
    assert_eq!(
        nn.next.as_ref().map(|p| p.title.as_str()),
        Some("Noon Report")
    );

    let playback = iptv_resolve_playback(chs[0].id.clone()).expect("iptv playback");
    assert!(playback.via_proxy);
    assert!(playback.uri.starts_with("http://127.0.0.1:"));
    assert!(iptv_delete_playlist(pl.id).expect("iptv delete"));

    // Wave 4: Scrobbler 配置与凭据状态（绝不泄露明文）
    let saved_cfg = save_scrobbler_config(ScrobblerConfigDto {
        trakt_enabled: true,
        bangumi_enabled: true,
        simkl_enabled: false,
        bangumi_username: Some("demo_user".into()),
        auto_scrobble_threshold_percent: 88.0,
    })
    .expect("save scrobbler");
    assert!(saved_cfg.trakt_enabled);
    assert_eq!(
        get_scrobbler_config()
            .expect("get scrobbler")
            .bangumi_username
            .as_deref(),
        Some("demo_user")
    );
    set_trakt_credentials(
        Some("trakt-cid".into()),
        Some("trakt-sec".into()),
        Some("trakt-tok".into()),
    )
    .expect("set trakt");
    set_bangumi_scrobbler_token(Some("bgm-pat".into())).expect("set bgm");
    set_simkl_credentials(Some("simkl-cid".into()), Some("simkl-tok".into()))
        .expect("set simkl");
    let cred_st = scrobbler_credential_status().expect("cred status");
    assert!(cred_st.has_trakt_client_id);
    assert!(cred_st.has_trakt_access_token);
    assert!(cred_st.has_bangumi_access_token);
    assert!(cred_st.has_simkl_access_token);
    set_trakt_credentials(None, None, None).expect("clear trakt");
    set_bangumi_scrobbler_token(None).expect("clear bgm");
    set_simkl_credentials(None, None).expect("clear simkl");

    // Wave 4: .strm 本地快捷方式解析
    let strm_file = media_dir.join("Remote.strm");
    std::fs::write(
        &strm_file,
        "#EXTVLCOPT:http-user-agent=FiraStrm/1.0\nhttps://stream.example.invalid/demo.m3u8\n",
    )
    .expect("write strm");
    let resolved_strm =
        resolve_strm_local(strm_file.to_string_lossy().to_string()).expect("resolve strm");
    assert!(resolved_strm.via_proxy);
    assert_eq!(
        resolved_strm.raw_target,
        "https://stream.example.invalid/demo.m3u8"
    );

    // Wave 6: Jellyfin 后端对齐（Next Up / More Like This / 批量标记季已看 / Trickplay 帧查询）
    let show_dir = media_dir.join("Frieren");
    std::fs::create_dir_all(&show_dir).expect("mkdir show");
    std::fs::write(show_dir.join("Frieren.S01E01.mkv"), b"ep1").expect("write ep1");
    std::fs::write(show_dir.join("Frieren.S01E02.mkv"), b"ep2").expect("write ep2");
    std::fs::write(show_dir.join("Frieren.S02E01.mkv"), b"ep3").expect("write ep3");
    // 同类科幻片用于 More Like This 验证
    std::fs::write(media_dir.join("Interstellar (2014).mkv"), b"interstellar")
        .expect("write interstellar");
    std::fs::write(
        media_dir.join("Interstellar (2014).nfo"),
        r#"<movie><title>星际穿越</title><year>2014</year><genre>科幻</genre><director>Christopher Nolan</director></movie>"#,
    )
    .expect("write interstellar nfo");
    // 为 Inception 添加 WebVTT Trickplay 侧车
    std::fs::write(
        media_dir.join("Inception (2010) 2160p HDR10.trickplay.vtt"),
        "WEBVTT\n\n00:00:00.000 --> 00:00:10.000\nsprite_0.jpg#xywh=160,90,320,180\n",
    )
    .expect("write vtt");
    std::fs::write(
        media_dir.join("sprite_0.jpg"),
        b"\xFF\xD8\xFF\xE0IMG\xFF\xD9",
    )
    .expect("write sprite");

    scan_source(sid, false).expect("rescan");

    // 1. More Like This: Inception -> Interstellar
    let similar = list_similar_items(item_id, 5).expect("list_similar_items");
    assert!(similar.iter().any(|m| m.title == "星际穿越"));

    // 2. Bulk mark Season 1 watched -> Next Up points to S02E01
    let series_list = list_media(Some("series".into()), 10, 0).expect("list series");
    let frieren_id = series_list
        .iter()
        .find(|s| s.title.contains("Frieren"))
        .expect("frieren")
        .id;
    let marked_s1 =
        mark_series_or_season_watched(frieren_id, Some(1), true).expect("mark s1 watched");
    assert_eq!(marked_s1, 2);

    let next_up = list_next_up_episodes(5).expect("list_next_up_episodes");
    assert_eq!(next_up.len(), 1);
    assert_eq!(next_up[0].season_no, Some(2));
    assert_eq!(next_up[0].episode_no, Some(1));

    let unmarked =
        mark_series_or_season_watched(frieren_id, None, false).expect("unmark series");
    assert_eq!(unmarked, 3);
    assert!(list_next_up_episodes(5)
        .expect("next_up after unmark")
        .is_empty());

    // 3. Trickplay WebVTT frame lookup over FRB
    let tp = get_trickplay_frame_for_item(item_id, 3_500)
        .expect("get_trickplay_frame_for_item")
        .expect("trickplay frame");
    assert_eq!(tp.kind, "sprite");
    assert_eq!((tp.x, tp.y, tp.w, tp.h), (160, 90, 320, 180));
    assert!(tp
        .image_url
        .as_deref()
        .is_some_and(|u| u.starts_with("http://127.0.0.1:")));

    // Wave 10: 持久化日志目录 + VLC 风格本机媒体目录自动发现
    let log_dir = get_log_dir().expect("get_log_dir");
    assert!(std::path::Path::new(&log_dir).is_dir());
    let _discovered = discover_local_media_folders().expect("discover_local_media_folders");

    // Wave 11 (LIB-10): Optical Disc / BDMV health_issues via additive kind string
    let bdmv_root = media_dir.join("Solaris_UHD").join("BDMV");
    std::fs::create_dir_all(&bdmv_root).expect("mkdir bdmv");
    std::fs::write(bdmv_root.join("index.bdmv"), b"INDX0300").expect("write index.bdmv");
    scan_source(sid, false).expect("rescan with bdmv");
    let optical = health_issues("optical_disc".into(), 50).expect("health optical_disc");
    assert_eq!(optical.len(), 1);
    assert_eq!(optical[0].kind, "optical_disc");
    assert!(optical[0].path.ends_with("BDMV/index.bdmv"));
    let bdmv_alias = health_issues("bdmv".into(), 50).expect("health bdmv alias");
    assert_eq!(bdmv_alias.len(), 1);

    // v0.3.0: Zero-Index Direct Mode over FRB API
    // 1. Local source rejects scan_mode = "direct"
    assert!(set_source_scan_mode(sid, "direct".into()).is_err());

    // 2. Jellyfin Direct Mode source over lightweight local HTTP mock
    let mock_listener = std::net::TcpListener::bind("127.0.0.1:0").expect("bind mock jf");
    let mock_addr = mock_listener.local_addr().expect("mock addr");
    let mock_handle = std::thread::spawn(move || {
        use std::io::{Read, Write};
        for _ in 0..8 {
            let Ok((mut sock, _)) = mock_listener.accept() else {
                break;
            };
            let mut buf = [0u8; 4096];
            let n = sock.read(&mut buf).unwrap_or(0);
            let req = String::from_utf8_lossy(&buf[..n]);
            let first_line = req.lines().next().unwrap_or("");
            let (status, body) = if first_line.contains("GET /Users/Me") {
                ("200 OK", r#"{"Id":"u1","Name":"demo"}"#)
            } else if first_line.contains("GET ") && first_line.contains("/Views") {
                (
                    "200 OK",
                    r#"{"Items":[{"Id":"lib1","Name":"Movies","CollectionType":"movies","ChildCount":12}]}"#,
                )
            } else if first_line.contains("POST ")
                && (first_line.contains("/PlayedItems/m1")
                    || first_line.contains("/FavoriteItems/m1")
                    || first_line.contains("/Sessions/Playing/Progress"))
            {
                ("204 No Content", "")
            } else {
                ("200 OK", r#"{"Items":[],"TotalRecordCount":0}"#)
            };
            let resp = format!(
                "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                body.len()
            );
            let _ = sock.write_all(resp.as_bytes());
            if first_line.contains("/FavoriteItems/m1") {
                break;
            }
        }
    });

    set_credential("cred-direct-jf".into(), "bridge-secret-tok".into())
        .expect("set direct cred");
    let jf_sid = add_source(
        "jellyfin".into(),
        "Direct JF".into(),
        format!("http://{mock_addr}"),
        String::new(),
        Some("demo".into()),
        Some("cred-direct-jf".into()),
        None,
    )
    .expect("add direct jf source");
    set_source_scan_mode(jf_sid, "direct".into()).expect("set direct mode");
    assert_eq!(
        get_source_scan_mode(jf_sid).expect("get direct mode"),
        "direct"
    );
    let libs = direct_list_libraries(jf_sid).expect("direct_list_libraries");
    assert_eq!(libs.len(), 1);
    assert_eq!(libs[0].library_id, "lib1");
    assert_eq!(libs[0].collection_type, "movies");
    direct_report_progress(jf_sid, "m1".into(), 10_000, 100_000, false, false)
        .expect("direct_report_progress");
    direct_set_watched(jf_sid, "m1".into(), true).expect("direct_set_watched");
    direct_set_favorite(jf_sid, "m1".into(), true).expect("direct_set_favorite");
    let _ = mock_handle.join();

    // Official NSFW Metadata Plugin FRB end-to-end verification
    let init_cfg = get_nsfw_plugin_config().expect("get_nsfw_plugin_config");
    assert!(!init_cfg.enabled);
    assert!(set_nsfw_plugin_enabled(true, None).is_err());
    assert!(list_plugins_for_channel_with_official("app_store".into())
        .expect("appstore plugins")
        .iter()
        .all(|p| p.id != fira_core::OFFICIAL_NSFW_PLUGIN_ID));
    assert!(list_plugins_for_channel_with_official("open_source".into())
        .expect("oss plugins")
        .iter()
        .any(|p| p.id == fira_core::OFFICIAL_NSFW_PLUGIN_ID && !p.enabled));

    let enabled_cfg = set_nsfw_plugin_enabled(true, Some("1.0".into())).expect("enable nsfw");
    assert!(enabled_cfg.enabled);
    assert!(set_nsfw_vault_pin(Some("1357".into())).expect("set pin"));
    assert!(verify_nsfw_vault_pin("1357".into()).expect("verify pin ok"));
    assert!(!verify_nsfw_vault_pin("0000".into()).expect("verify pin bad"));
    assert!(!set_nsfw_vault_pin(None).expect("clear pin"));
    set_item_nsfw(item_id, true).expect("mark item nsfw");
    assert!(list_nsfw_media(NsfwLibraryFilterDto {
        query: None,
        actor: None,
        studio: None,
        series: None,
        subtitled_only: false,
        uncensored_only: false,
        kind: None,
        sort_by: "added_desc".into(),
        limit: 20,
        offset: 0,
    })
    .expect("list_nsfw_media")
    .iter()
    .any(|m| m.item.id == item_id));
    let meta = get_nsfw_item_metadata(item_id)
        .expect("get_nsfw_item_metadata")
        .expect("meta present");
    assert!(meta.is_nsfw);
    assert!(list_nsfw_facets().expect("facets").total_items >= 1);
    set_item_nsfw(item_id, false).expect("unmark item nsfw");
    let disabled_cfg = set_nsfw_plugin_enabled(false, None).expect("disable nsfw");
    assert!(!disabled_cfg.enabled);

    // Opt-in self-signed TLS default false + explicit opt-in & update round-trip
    let sources_before = list_sources().expect("list_sources");
    let jf_before = sources_before
        .iter()
        .find(|s| s.id == jf_sid)
        .expect("jf source present");
    assert!(!jf_before.allow_insecure_tls);
    update_source(
        jf_sid,
        "jellyfin".into(),
        "Direct JF".into(),
        vec![format!("http://{mock_addr}")],
        String::new(),
        Some("demo".into()),
        Some("cred-direct-jf".into()),
        Some(true),
    )
    .expect("update_source enable insecure tls");
    let jf_after = list_sources()
        .expect("list_sources after")
        .into_iter()
        .find(|s| s.id == jf_sid)
        .expect("jf source present after");
    assert!(jf_after.allow_insecure_tls);

    // Continue Watching clear_watch_progress clears resume point without marking watched
    let items_for_cw = list_media(None, 20, 0).expect("list_media for cw");
    let cw_target = items_for_cw
        .iter()
        .find(|m| m.id == item_id)
        .expect("item present");
    save_watch_progress(cw_target.uid.clone(), 45_000, 120_000).expect("save cw progress");
    assert!(list_continue_watching(20)
        .expect("list cw before clear")
        .iter()
        .any(|m| m.id == item_id));
    clear_watch_progress(item_id).expect("clear_watch_progress");
    assert!(list_continue_watching(20)
        .expect("list cw after clear")
        .iter()
        .all(|m| m.id != item_id));
    let detail_after_clear = get_media_detail(item_id).expect("detail after clear");
    assert_eq!(detail_after_clear.summary.position_ms, 0);
    assert!(!detail_after_clear.summary.is_watched);

    // Family Profiles CRUD + Active Profile + PIN Verification + Progress Isolation
    let init_profiles = list_profiles().expect("list_profiles");
    assert_eq!(init_profiles.len(), 1);
    let owner = get_active_profile().expect("get_active_profile");
    assert_eq!(owner.uid, "owner");
    assert!(!owner.has_pin);

    let kids = create_profile(
        "Kids Room".into(),
        Some("#2EC4B6".into()),
        true,
        Some("PG".into()),
        Some("2468".into()),
    )
    .expect("create_profile");
    assert!(kids.is_kids);
    assert!(kids.has_pin);
    assert_eq!(kids.max_rating.as_deref(), Some("PG"));
    assert!(verify_profile_pin(kids.id, "2468".into()).expect("verify pin ok"));
    assert!(!verify_profile_pin(kids.id, "9999".into()).expect("verify pin bad"));

    let switched = set_active_profile(kids.id).expect("set_active_profile");
    assert_eq!(switched.id, kids.id);
    assert_eq!(get_active_profile().expect("active is kids").id, kids.id);

    // Save owner progress on cw_target, then verify list_continue_watching respects active Kids profile isolation.
    set_active_profile(owner.id).expect("switch owner");
    save_watch_progress(cw_target.uid.clone(), 45_000, 120_000).expect("save owner cw");
    assert!(list_continue_watching(20)
        .expect("owner cw")
        .iter()
        .any(|m| m.id == item_id));
    set_active_profile(kids.id).expect("switch back kids");
    assert!(
        list_continue_watching(20)
            .expect("kids cw isolated from owner")
            .is_empty(),
        "list_continue_watching must isolate active non-owner profile from owner progress"
    );

    let saved_prof_prog =
        save_profile_progress(kids.id, cw_target.uid.clone(), 30_000, 120_000, None)
            .expect("save_profile_progress");
    assert_eq!(saved_prof_prog.position_ms, 30_000);
    assert_eq!(
        list_continue_watching(20)
            .expect("kids cw shows own progress")
            .len(),
        1
    );
    assert_eq!(
        list_profile_progress(kids.id, 20)
            .expect("list_profile_progress")
            .len(),
        1
    );

    let updated_kids = update_profile(
        kids.id,
        Some("Junior".into()),
        None,
        None,
        None,
        true,
        None,
        true,
    )
    .expect("update_profile");
    assert_eq!(updated_kids.name, "Junior");
    assert!(updated_kids.max_rating.is_none());
    assert!(!updated_kids.has_pin);

    assert!(delete_profile(kids.id).expect("delete_profile"));
    // Deleting the active profile automatically falls back to Owner
    assert_eq!(
        get_active_profile().expect("fallback to owner").uid,
        "owner"
    );

    let _ = std::fs::remove_dir_all(&base);
}
