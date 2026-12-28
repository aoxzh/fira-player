// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 批量多选资料库操作核心门面与零 FRB 变更 JSON RPC 通道（F1）：
//! - 命令写入：`__fira_cmd__:library:batch_action`
//! - 结果读取：`__fira_cmd_result__:library_batch:<req_id>`

use crate::FiraCore;
use fira_library::{BatchLibraryActionKind, BatchLibraryActionReport, BatchLibraryActionRequest};
use fira_types::{CoreEvent, FiraError, LibraryScope, MediaItemId, Result};
use serde::Deserialize;

/// 批量操作命令键。
pub const CMD_LIBRARY_BATCH_ACTION: &str = "__fira_cmd__:library:batch_action";

/// 批量操作命令结果读取前缀（读取即弹出）。
pub const CMD_RESULT_LIBRARY_BATCH_PREFIX: &str = "__fira_cmd_result__:library_batch:";

#[derive(Debug, Deserialize)]
struct BatchActionCmdPayload {
    #[serde(default)]
    req_id: Option<String>,
    action: String,
    #[serde(default)]
    item_ids: Vec<i64>,
    #[serde(default)]
    profile_id: Option<i64>,
    #[serde(default)]
    collection_id: Option<i64>,
    #[serde(default)]
    overwrite_nfo: bool,
    #[serde(default = "default_true")]
    include_episodes: bool,
    #[serde(default = "default_true")]
    include_artwork: bool,
}

fn default_true() -> bool {
    true
}

impl FiraCore {
    /// 执行批量资料库操作（自动解析当前激活家庭档案并广播目录变更事件）。
    pub async fn execute_batch_library_action(
        &self,
        mut req: BatchLibraryActionRequest,
    ) -> Result<BatchLibraryActionReport> {
        let profile_id = match req.profile_id {
            Some(pid) => pid,
            None => self.get_active_profile().await?.id,
        };
        req.profile_id = Some(profile_id);

        let mut cleared_owner_uids: Vec<String> = Vec::new();
        if req.action == BatchLibraryActionKind::ClearProgress {
            if let Ok(profile) = self.library.get_profile(profile_id).await {
                if profile.uid == fira_library::DEFAULT_OWNER_PROFILE_UID {
                    for &raw_id in &req.item_ids {
                        if raw_id <= 0 {
                            continue;
                        }
                        if let Ok(detail) = self
                            .library
                            .get_media_detail_for_profile(MediaItemId(raw_id), profile.id)
                            .await
                        {
                            if !detail.summary.is_watched && detail.summary.position_ms > 0 {
                                cleared_owner_uids.push(detail.summary.uid.0.clone());
                            }
                            if detail.summary.kind == fira_types::MediaKind::Series {
                                for ep in &detail.episodes {
                                    if !ep.is_watched && ep.position_ms > 0 {
                                        cleared_owner_uids.push(ep.uid.0.clone());
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        let report = self.library.execute_batch_library_action(req).await?;
        if report.succeeded > 0 {
            for uid in &cleared_owner_uids {
                let _ = self.lan_sync_record_tombstone(uid).await;
            }
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(report)
    }

    /// 透明分发 `__fira_cmd__:library:batch_action` 命令。
    pub(crate) async fn handle_library_batch_cmd(&self, key: &str, value: &str) -> Result<()> {
        if key != CMD_LIBRARY_BATCH_ACTION {
            return Err(FiraError::invalid(format!(
                "unknown library batch command: {key}"
            )));
        }
        let cmd: BatchActionCmdPayload = serde_json::from_str(value).map_err(|e| {
            FiraError::invalid(format!("invalid library:batch_action json payload: {e}"))
        })?;
        let profile_id = match cmd.profile_id {
            Some(pid) => pid,
            None => self.get_active_profile().await?.id,
        };
        let action_norm = cmd.action.trim().to_ascii_lowercase();

        let report = if action_norm == "export_nfo" {
            let requested = cmd.item_ids.iter().filter(|&&id| id > 0).count() as u32;
            let allowed = self
                .library
                .filter_allowed_item_ids_for_profile(cmd.item_ids, Some(profile_id))
                .await?;
            let skipped_by_policy = requested.saturating_sub(allowed.len() as u32);
            if allowed.is_empty() {
                BatchLibraryActionReport {
                    action: "export_nfo".to_string(),
                    requested,
                    succeeded: 0,
                    skipped: skipped_by_policy,
                    failed: 0,
                    errors: Vec::new(),
                }
            } else {
                let ids: Vec<MediaItemId> = allowed.into_iter().map(MediaItemId).collect();
                let nfo_rep = self
                    .batch_write_nfo(
                        ids,
                        None,
                        cmd.overwrite_nfo,
                        cmd.include_episodes,
                        cmd.include_artwork,
                    )
                    .await?;
                BatchLibraryActionReport {
                    action: "export_nfo".to_string(),
                    requested,
                    succeeded: nfo_rep.written,
                    skipped: skipped_by_policy.saturating_add(nfo_rep.skipped),
                    failed: nfo_rep.failed,
                    errors: nfo_rep.errors.into_iter().take(20).collect(),
                }
            }
        } else {
            let kind = match action_norm.as_str() {
                "mark_watched" => BatchLibraryActionKind::MarkWatched,
                "mark_unwatched" => BatchLibraryActionKind::MarkUnwatched,
                "set_favorite" => BatchLibraryActionKind::SetFavorite,
                "unset_favorite" => BatchLibraryActionKind::UnsetFavorite,
                "add_to_collection" => BatchLibraryActionKind::AddToCollection,
                "remove_from_collection" => BatchLibraryActionKind::RemoveFromCollection,
                "clear_progress" => BatchLibraryActionKind::ClearProgress,
                other => {
                    return Err(FiraError::invalid(format!(
                        "unsupported batch library action: {other}"
                    )));
                }
            };
            self.execute_batch_library_action(BatchLibraryActionRequest {
                action: kind,
                item_ids: cmd.item_ids,
                profile_id: Some(profile_id),
                collection_id: cmd.collection_id,
            })
            .await?
        };

        let payload = serde_json::to_string(&report)
            .map_err(|e| FiraError::internal(format!("encode batch action report: {e}")))?;
        self.store_rpc_result(cmd.req_id.as_deref(), payload);
        Ok(())
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_library::CreateProfileInput;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use serde_json::json;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn batch_action_zero_frb_rpc_roundtrip_and_kids_guard() {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_batch_rpc_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let core = FiraCore::open(&dir, None).await.expect("open core");
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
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
                        path: VfsPath::parse("Ponyo (2008).mkv").unwrap(),
                        size: 1_000_000,
                        mtime_ms: 1000,
                        parsed: parse_video_filename("Ponyo (2008).mkv", None),
                        nfo: Some(ParsedNfo {
                            kind: Some(NfoKind::Movie),
                            title: Some("Ponyo".into()),
                            year: Some(2008),
                            genres: vec!["Family".into()],
                            ..Default::default()
                        }),
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 6_000_000,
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
                        path: VfsPath::parse("Alien (1979).mkv").unwrap(),
                        size: 1_000_000,
                        mtime_ms: 2000,
                        parsed: parse_video_filename("Alien (1979).mkv", None),
                        nfo: Some(ParsedNfo {
                            kind: Some(NfoKind::Movie),
                            title: Some("Alien".into()),
                            year: Some(1979),
                            genres: vec!["Horror".into()],
                            ..Default::default()
                        }),
                        series_nfo: None,
                        probe: Some(VideoProbeInfo {
                            container: "mkv".into(),
                            duration_ms: 7_000_000,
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

        let items = core.library().list_media(None, 20, 0).await.unwrap();
        let ponyo = items.iter().find(|m| m.title == "Ponyo").unwrap().id.0;
        let alien = items.iter().find(|m| m.title == "Alien").unwrap().id.0;

        let kids = core
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                is_kids: true,
                max_rating: Some("PG".into()),
                ..Default::default()
            })
            .await
            .unwrap();
        core.set_active_profile(kids.id).await.unwrap();

        let req_id = "batch_req_1";
        let payload = json!({
            "req_id": req_id,
            "action": "mark_watched",
            "item_ids": [ponyo, alien]
        })
        .to_string();
        core.set_setting(CMD_LIBRARY_BATCH_ACTION.to_string(), payload)
            .await
            .unwrap();

        let raw = core
            .get_setting(format!("{CMD_RESULT_LIBRARY_BATCH_PREFIX}{req_id}"))
            .await
            .unwrap()
            .expect("batch rpc result");
        let rep: BatchLibraryActionReport = serde_json::from_str(&raw).unwrap();
        assert_eq!(rep.action, "mark_watched");
        assert_eq!(rep.succeeded, 1);
        assert_eq!(rep.skipped, 1);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
