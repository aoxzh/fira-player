// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 分档案观影分析统计与通用设置删除零 FRB JSON RPC 通道（F3 + H1 备份回滚）。

use crate::FiraCore;
use fira_library::DetailedViewingStats;
use fira_types::{CoreEvent, FiraError, LibraryScope, Result};
use serde::Deserialize;

/// 读取分档案深度观影统计与历史时间线的前缀：
/// `__fira_query__:stats:detailed:{"profile_id":null|i64,"days":84,"history_limit":80}`
pub const QUERY_STATS_DETAILED_PREFIX: &str = "__fira_query__:stats:detailed:";

/// 从当前或指定档案的观影历史中移除单条记录的命令键：
/// `__fira_cmd__:stats:remove_history` -> `{"item_uid":"...","profile_id":null|i64}`
pub const CMD_STATS_REMOVE_HISTORY: &str = "__fira_cmd__:stats:remove_history";

/// 安全删除单条普通应用设置键的命令键（供设置备份回滚清除原本不存在的键，拒绝内部/凭据键）。
pub const CMD_SETTING_DELETE: &str = "__fira_cmd__:setting:delete";

/// 按白名单前缀列出动态非敏感设置键名（仅允许 `series_skip.` 与 `collections.item_order.`）。
pub const QUERY_SETTING_LIST_PREFIX: &str = "__fira_query__:setting:list_prefix:";

#[derive(Debug, Deserialize)]
struct DetailedStatsQuery {
    #[serde(default)]
    profile_id: Option<i64>,
    #[serde(default = "default_days")]
    days: u32,
    #[serde(default = "default_history_limit")]
    history_limit: u32,
}

fn default_days() -> u32 {
    84
}

fn default_history_limit() -> u32 {
    80
}

#[derive(Debug, Deserialize)]
struct RemoveHistoryCmd {
    item_uid: String,
    #[serde(default)]
    profile_id: Option<i64>,
}

impl FiraCore {
    /// 获取分档案深度观影分析、12 周热力图与历史时间线（未指定档案时自动使用当前激活家庭档案）。
    pub async fn viewing_stats_detailed(
        &self,
        profile_id: Option<i64>,
        days: u32,
        history_limit: u32,
    ) -> Result<DetailedViewingStats> {
        let resolved_pid = match profile_id {
            Some(pid) if pid > 0 => Some(pid),
            _ => Some(self.get_active_profile().await?.id),
        };
        self.library
            .viewing_stats_detailed(resolved_pid, days, history_limit)
            .await
    }

    /// 透明分发 `__fira_query__:stats:detailed:*` 与 `__fira_query__:setting:list_prefix:*` 只读查询。
    pub(crate) async fn try_handle_stats_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(prefix_raw) = key.strip_prefix(QUERY_SETTING_LIST_PREFIX) {
            let prefix = prefix_raw.trim();
            const ALLOWED_PREFIXES: &[&str] = &["series_skip.", "collections.item_order."];
            if !ALLOWED_PREFIXES.contains(&prefix) {
                return Err(FiraError::invalid(format!(
                    "setting list_prefix not allowed: {prefix}"
                )));
            }
            let keys = self
                .library
                .list_setting_keys_by_prefix(prefix.to_string())
                .await?;
            let json = serde_json::to_string(&keys)
                .map_err(|e| FiraError::internal(format!("encode setting key list: {e}")))?;
            return Ok(Some(json));
        }
        if let Some(arg) = key.strip_prefix(QUERY_STATS_DETAILED_PREFIX) {
            let trimmed = arg.trim();
            let req = if trimmed.is_empty() {
                DetailedStatsQuery {
                    profile_id: None,
                    days: default_days(),
                    history_limit: default_history_limit(),
                }
            } else if let Ok(pid) = trimmed.parse::<i64>() {
                DetailedStatsQuery {
                    profile_id: Some(pid),
                    days: default_days(),
                    history_limit: default_history_limit(),
                }
            } else {
                serde_json::from_str::<DetailedStatsQuery>(trimmed).map_err(|e| {
                    FiraError::invalid(format!("invalid stats:detailed json payload: {e}"))
                })?
            };
            let stats = self
                .viewing_stats_detailed(req.profile_id, req.days, req.history_limit)
                .await?;
            let json = serde_json::to_string(&stats)
                .map_err(|e| FiraError::internal(format!("encode detailed viewing stats: {e}")))?;
            return Ok(Some(json));
        }
        Ok(None)
    }

    /// 透明分发 `__fira_cmd__:stats:*` 命令。
    pub(crate) async fn handle_stats_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key != CMD_STATS_REMOVE_HISTORY {
            return Err(FiraError::invalid(format!("unknown stats command: {key}")));
        }
        let cmd: RemoveHistoryCmd = serde_json::from_str(value).map_err(|e| {
            FiraError::invalid(format!("invalid stats:remove_history json payload: {e}"))
        })?;
        let pid = match cmd.profile_id {
            Some(id) if id > 0 => id,
            _ => self.get_active_profile().await?.id,
        };
        let is_owner = self
            .library
            .get_profile(pid)
            .await
            .map(|p| p.uid == fira_library::DEFAULT_OWNER_PROFILE_UID)
            .unwrap_or(false);
        let removed = self
            .library
            .remove_watch_history_entry(Some(pid), &cmd.item_uid)
            .await?;
        if removed {
            if is_owner {
                let _ = self.lan_sync_record_tombstone(&cmd.item_uid).await;
            }
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(())
    }

    /// 安全删除单条普通应用设置键（供设置备份回滚使用，禁止删除内部命令键或同步设备 ID）。
    pub(crate) async fn handle_setting_delete_cmd(&self, target_key: &str) -> Result<()> {
        let clean = target_key.trim();
        if clean.is_empty()
            || clean.starts_with("__fira_")
            || clean == "sync.device_id"
            || clean == "profile.active_id"
        {
            return Err(FiraError::invalid(format!(
                "refusing to delete protected setting key: {clean}"
            )));
        }
        self.library.delete_setting(clean.to_string()).await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::bookmarks::QUERY_BOOKMARKS_LIST_ALL_PREFIX;
    use crate::custom_libraries::QUERY_LIBRARY_ITEMS_FILTERED_PREFIX;
    use crate::scrobbler::{
        CRED_TRAKT_ACCESS_TOKEN, CRED_TRAKT_CLIENT_ID, CRED_TRAKT_REFRESH_TOKEN,
        SETTING_TRAKT_TOKEN_EXPIRES_AT,
    };
    use crate::CredentialStore;
    use fira_library::{
        CreateProfileInput, CreditInput, CreditRole, DetailedViewingStats, LibraryFilter,
        LibraryKindFilter, VideoBookmarkWithMedia,
    };
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{
        HdrFormat, MediaItemId, SourceConfig, SourceKind, VideoProbeInfo, WatchProgress,
    };
    use fira_vfs::VfsPath;
    use serde_json::json;
    use std::collections::{BTreeMap, HashMap};
    use std::sync::{Arc, Mutex};

    #[derive(Default)]
    struct MemCredStore {
        map: Mutex<HashMap<String, String>>,
    }

    impl CredentialStore for MemCredStore {
        fn get(&self, key: &str) -> Option<String> {
            self.map.lock().ok()?.get(key).cloned()
        }
        fn set(&self, key: &str, value: &str) -> Result<()> {
            self.map
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .insert(key.to_string(), value.to_string());
            Ok(())
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.map
                .lock()
                .map_err(|_| FiraError::internal("poisoned"))?
                .remove(key);
            Ok(())
        }
    }

    #[tokio::test]
    async fn profile_isolation_filtered_collections_bookmarks_stats_and_trakt_cleanup() {
        let dir = std::env::temp_dir().join(format!(
            "fira_h1_f1_f3_e2e_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let creds = Arc::new(MemCredStore::default());
        let core = FiraCore::open(&dir, Some(creds.clone()))
            .await
            .expect("open core");

        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "NAS".into(),
                addresses: vec![dir.to_string_lossy().into_owned()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        core.library()
            .ingest_scanned_videos(
                sid,
                vec![
                    ScannedVideo {
                        path: VfsPath::parse("Spirited Away (2001) 2160p HDR10.mkv").unwrap(),
                        size: 5_000_000,
                        mtime_ms: 1000,
                        parsed: parse_video_filename("Spirited Away (2001) 2160p HDR10.mkv", None),
                        nfo: Some(ParsedNfo {
                            kind: Some(NfoKind::Movie),
                            title: Some("Spirited Away".into()),
                            year: Some(2001),
                            rating: Some(9.2),
                            genres: vec!["Anime".into(), "Family".into()],
                            actors: vec!["Shared Actor".into()],
                            ..Default::default()
                        }),
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 7_500_000,
                            width: Some(3840),
                            height: Some(2160),
                            hdr: HdrFormat::Hdr10,
                            video_codec: Some("hevc".into()),
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                    ScannedVideo {
                        path: VfsPath::parse("Mature Thriller (2022) 2160p.mkv").unwrap(),
                        size: 6_000_000,
                        mtime_ms: 2000,
                        parsed: parse_video_filename("Mature Thriller (2022) 2160p.mkv", None),
                        nfo: Some(ParsedNfo {
                            kind: Some(NfoKind::Movie),
                            title: Some("Mature Thriller".into()),
                            year: Some(2022),
                            rating: Some(8.4),
                            genres: vec!["Horror".into(), "Thriller".into()],
                            actors: vec!["Shared Actor".into()],
                            ..Default::default()
                        }),
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 6_000_000,
                            width: Some(3840),
                            height: Some(2160),
                            video_codec: Some("hevc".into()),
                            ..Default::default()
                        }),
                        external_subtitles: vec![],
                        sidecar_poster: None,
                        sidecar_backdrop: None,
                        sidecar_episode_thumb: None,
                        season_nfo: None,
                        sidecar_clearlogo: None,
                        sidecar_season_poster: None,
                    },
                ],
            )
            .await
            .unwrap();

        let all = core.library().list_media(None, 20, 0).await.unwrap();
        let spirited = all.iter().find(|m| m.title == "Spirited Away").unwrap();
        let mature = all.iter().find(|m| m.title == "Mature Thriller").unwrap();

        // Ensure credits exist for person detail isolation test
        core.upsert_item_credits(
            spirited.id,
            vec![CreditInput {
                name: "Shared Actor".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Actor,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .unwrap();
        core.upsert_item_credits(
            mature.id,
            vec![CreditInput {
                name: "Shared Actor".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Actor,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .unwrap();

        // Manual collection containing both items + mark mature as watched by Owner
        let col_id = core
            .create_collection("Mixed List".into(), String::new(), false, None)
            .await
            .unwrap();
        core.add_to_collection(col_id, spirited.id).await.unwrap();
        core.add_to_collection(col_id, mature.id).await.unwrap();
        core.save_watch_progress(WatchProgress {
            item_uid: mature.uid.0.clone(),
            position_ms: 6_000_000,
            duration_ms: 6_000_000,
            is_watched: true,
            play_count: 1,
            last_played_at: fira_types::now_ms(),
            ..Default::default()
        })
        .await
        .unwrap();

        let kids = core
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                is_kids: true,
                max_rating: Some("PG".into()),
                ..Default::default()
            })
            .await
            .unwrap();

        // Add bookmarks for Kids on both items (Kids should only see Spirited Away via global hub)
        core.upsert_video_bookmark(
            None,
            &spirited.uid.0,
            kids.id,
            120_000,
            "Bathhouse",
            "Magic",
        )
        .await
        .unwrap();
        core.upsert_video_bookmark(None, &mature.uid.0, kids.id, 60_000, "Restricted", "")
            .await
            .unwrap();

        // Switch to Kids profile
        core.set_active_profile(kids.id).await.unwrap();

        // 1. SQL filtered library with kind=Anime & genre=Family works for Kids and blocks Mature
        let anime_hits = core
            .list_items_filtered(LibraryFilter {
                kind: LibraryKindFilter::Anime,
                genre: Some("Family".into()),
                ..Default::default()
            })
            .await
            .unwrap();
        assert_eq!(anime_hits.len(), 1);
        assert_eq!(anime_hits[0].id, spirited.id);

        // Zero-FRB filtered library RPC also enforces active Kids profile
        let rpc_raw = core
            .get_setting(format!(
                "{QUERY_LIBRARY_ITEMS_FILTERED_PREFIX}{}",
                json!({"kind": "all", "min_resolution_height": 2160})
            ))
            .await
            .unwrap()
            .expect("rpc filtered");
        let rpc_items: Vec<fira_types::MediaItemSummary> = serde_json::from_str(&rpc_raw).unwrap();
        assert_eq!(rpc_items.len(), 1);
        assert_eq!(rpc_items[0].id, spirited.id);

        // 2. Manual collection blocks Mature item for Kids
        let col_items = core.list_collection_items(col_id).await.unwrap();
        assert_eq!(col_items.len(), 1);
        assert_eq!(col_items[0].id, spirited.id);

        // 3. Person detail hides Mature filmography for Kids
        let person_id = core
            .find_person_by_name("Shared Actor")
            .await
            .unwrap()
            .unwrap();
        let person = core.get_person_detail(person_id).await.unwrap();
        assert_eq!(person.credits.len(), 1);
        assert_eq!(person.credits[0].item.id, spirited.id);

        // 4. Global Bookmarks Hub RPC filters out Mature item for Kids
        let bm_raw = core
            .get_setting(format!(
                "{QUERY_BOOKMARKS_LIST_ALL_PREFIX}{}",
                json!({"query": "", "limit": 50})
            ))
            .await
            .unwrap()
            .expect("bookmarks list_all");
        let bms: Vec<VideoBookmarkWithMedia> = serde_json::from_str(&bm_raw).unwrap();
        assert_eq!(bms.len(), 1);
        assert_eq!(bms[0].label, "Bathhouse");

        // 5. Detailed Stats RPC isolates Kids (0 watched, does not leak Owner's Mature history)
        let stats_raw = core
            .get_setting(format!(
                "{QUERY_STATS_DETAILED_PREFIX}{}",
                json!({"days": 28, "history_limit": 20})
            ))
            .await
            .unwrap()
            .expect("stats detailed");
        let detailed: DetailedViewingStats = serde_json::from_str(&stats_raw).unwrap();
        assert_eq!(detailed.profile_id, kids.id);
        assert_eq!(detailed.summary.watched_count, 0);
        assert!(detailed.watch_history.is_empty());

        // 6. delete_profile cleans up video_bookmark rows for the deleted profile
        core.delete_profile(kids.id).await.unwrap();
        let leftover = core
            .list_video_bookmarks(&spirited.uid.0, kids.id)
            .await
            .unwrap();
        assert!(leftover.is_empty());

        // 7. Trakt disconnect clears refresh_token and expires_at
        creds.set(CRED_TRAKT_CLIENT_ID, "cid").unwrap();
        creds.set(CRED_TRAKT_ACCESS_TOKEN, "atok").unwrap();
        creds.set(CRED_TRAKT_REFRESH_TOKEN, "rtok").unwrap();
        core.set_setting(
            SETTING_TRAKT_TOKEN_EXPIRES_AT.to_string(),
            "9999999999".to_string(),
        )
        .await
        .unwrap();
        core.set_trakt_credentials(None, None, None).unwrap();
        assert!(creds.get(CRED_TRAKT_REFRESH_TOKEN).is_none());
        assert!(core
            .get_setting(SETTING_TRAKT_TOKEN_EXPIRES_AT.to_string())
            .await
            .unwrap()
            .is_none());

        // 8. Setting delete command removes non-protected key and rejects protected keys
        core.set_setting("theme.mode".to_string(), "light".to_string())
            .await
            .unwrap();
        core.set_setting(CMD_SETTING_DELETE.to_string(), "theme.mode".to_string())
            .await
            .unwrap();
        assert!(core
            .get_setting("theme.mode".to_string())
            .await
            .unwrap()
            .is_none());
        assert!(core
            .set_setting(CMD_SETTING_DELETE.to_string(), "sync.device_id".to_string())
            .await
            .is_err());

        // 9. Prefix key listing discovers dynamic series_skip.* keys and rejects secret prefixes
        core.set_setting(
            "series_skip.42".to_string(),
            r#"{"introStart":15}"#.to_string(),
        )
        .await
        .unwrap();
        let skip_keys_raw = core
            .get_setting(format!("{QUERY_SETTING_LIST_PREFIX}series_skip."))
            .await
            .unwrap()
            .expect("list_prefix series_skip.");
        let skip_keys: Vec<String> = serde_json::from_str(&skip_keys_raw).unwrap();
        assert_eq!(skip_keys, vec!["series_skip.42".to_string()]);
        assert!(core
            .get_setting(format!("{QUERY_SETTING_LIST_PREFIX}scrobbler."))
            .await
            .is_err());

        // Verify MediaItemId import used cleanly
        assert_ne!(MediaItemId(0), spirited.id);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
