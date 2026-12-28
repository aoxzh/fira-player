// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 时间戳视频书签核心门面与零 FRB 变更 JSON RPC 通道（`__fira_query__:bookmarks:*`）。

use crate::FiraCore;
use fira_library::{VideoBookmark, VideoBookmarkWithMedia};
use fira_types::{FiraError, Result};
use serde::Deserialize;

/// 经 `get_setting` 路由的视频书签内部查询通道总前缀。
pub const QUERY_BOOKMARKS_PREFIX: &str = "__fira_query__:bookmarks:";
/// 列出视频书签前缀：`__fira_query__:bookmarks:list:{"item_uid":...,"profile_id":...}` -> JSON 数组。
pub const QUERY_BOOKMARKS_LIST_PREFIX: &str = "__fira_query__:bookmarks:list:";
/// 跨片库列出全部视频书签前缀：`__fira_query__:bookmarks:list_all:{"profile_id":null|i64,"query":...,"kind":...,"limit":200}` -> JSON 数组。
pub const QUERY_BOOKMARKS_LIST_ALL_PREFIX: &str = "__fira_query__:bookmarks:list_all:";
/// 新增/更新视频书签前缀：`__fira_query__:bookmarks:upsert:{"id":null|i64,"item_uid":...,"profile_id":...,"position_ms":i64,"label":...,"note":...}` -> JSON 对象。
pub const QUERY_BOOKMARKS_UPSERT_PREFIX: &str = "__fira_query__:bookmarks:upsert:";
/// 删除视频书签前缀：`__fira_query__:bookmarks:delete:{"id":i64}` -> `"ok"`。
pub const QUERY_BOOKMARKS_DELETE_PREFIX: &str = "__fira_query__:bookmarks:delete:";

#[derive(Debug, Deserialize)]
struct ListBookmarksQuery {
    item_uid: String,
    #[serde(default)]
    profile_id: i64,
}

#[derive(Debug, Deserialize)]
struct ListAllBookmarksQuery {
    #[serde(default)]
    profile_id: Option<i64>,
    #[serde(default)]
    query: Option<String>,
    #[serde(default)]
    kind: Option<String>,
    #[serde(default = "default_bookmarks_all_limit")]
    limit: u32,
    #[serde(default = "default_true")]
    include_legacy_zero: bool,
}

fn default_bookmarks_all_limit() -> u32 {
    200
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Deserialize)]
struct UpsertBookmarkQuery {
    #[serde(default)]
    id: Option<i64>,
    item_uid: String,
    #[serde(default)]
    profile_id: i64,
    position_ms: i64,
    #[serde(default)]
    label: String,
    #[serde(default)]
    note: String,
}

#[derive(Debug, Deserialize)]
struct DeleteBookmarkQuery {
    id: i64,
}

impl FiraCore {
    /// 列出指定媒体条目与档案下的时间戳视频书签（按 `position_ms` 升序）。
    pub async fn list_video_bookmarks(
        &self,
        item_uid: &str,
        profile_id: i64,
    ) -> Result<Vec<VideoBookmark>> {
        self.library
            .list_video_bookmarks(item_uid, profile_id)
            .await
    }

    /// 新增或更新时间戳视频书签。
    pub async fn upsert_video_bookmark(
        &self,
        id: Option<i64>,
        item_uid: &str,
        profile_id: i64,
        position_ms: i64,
        label: &str,
        note: &str,
    ) -> Result<VideoBookmark> {
        self.library
            .upsert_video_bookmark(id, item_uid, profile_id, position_ms, label, note)
            .await
    }

    /// 按主键删除单条时间戳视频书签。
    pub async fn delete_video_bookmark(&self, id: i64) -> Result<bool> {
        self.library.delete_video_bookmark(id).await
    }

    /// 删除指定媒体条目在所有档案下的全部视频书签。
    pub async fn delete_video_bookmarks_for_item(&self, item_uid: &str) -> Result<u64> {
        self.library.delete_video_bookmarks_for_item(item_uid).await
    }

    /// 跨片库列出指定或当前激活家庭档案的全部视频书签（严格应用非 NSFW 与内容分级门禁）。
    pub async fn list_all_video_bookmarks(
        &self,
        profile_id: Option<i64>,
        query: Option<&str>,
        kind: Option<&str>,
        limit: u32,
        include_legacy_zero: bool,
    ) -> Result<Vec<VideoBookmarkWithMedia>> {
        let resolved_pid = match profile_id {
            Some(pid) if pid > 0 => pid,
            _ => self.get_active_profile().await?.id,
        };
        self.library
            .list_all_video_bookmarks(resolved_pid, query, kind, limit, include_legacy_zero)
            .await
    }

    /// 透明分发 `__fira_query__:bookmarks:*` 内部查询通道。
    pub(crate) async fn try_handle_bookmarks_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(json_arg) = key.strip_prefix(QUERY_BOOKMARKS_LIST_ALL_PREFIX) {
            let trimmed = json_arg.trim();
            let req = if trimmed.is_empty() {
                ListAllBookmarksQuery {
                    profile_id: None,
                    query: None,
                    kind: None,
                    limit: default_bookmarks_all_limit(),
                    include_legacy_zero: true,
                }
            } else {
                serde_json::from_str::<ListAllBookmarksQuery>(trimmed).map_err(|e| {
                    FiraError::invalid(format!("invalid bookmarks:list_all json payload: {e}"))
                })?
            };
            let list = self
                .list_all_video_bookmarks(
                    req.profile_id,
                    req.query.as_deref(),
                    req.kind.as_deref(),
                    req.limit,
                    req.include_legacy_zero,
                )
                .await?;
            let json = serde_json::to_string(&list)
                .map_err(|e| FiraError::internal(format!("encode all video bookmarks: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_BOOKMARKS_LIST_PREFIX) {
            let req: ListBookmarksQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid bookmarks:list json payload: {e}"))
            })?;
            let list = self
                .list_video_bookmarks(&req.item_uid, req.profile_id)
                .await?;
            let json = serde_json::to_string(&list)
                .map_err(|e| FiraError::internal(format!("encode video bookmarks list: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_BOOKMARKS_UPSERT_PREFIX) {
            let req: UpsertBookmarkQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid bookmarks:upsert json payload: {e}"))
            })?;
            let bookmark = self
                .upsert_video_bookmark(
                    req.id,
                    &req.item_uid,
                    req.profile_id,
                    req.position_ms,
                    &req.label,
                    &req.note,
                )
                .await?;
            let json = serde_json::to_string(&bookmark)
                .map_err(|e| FiraError::internal(format!("encode video bookmark: {e}")))?;
            return Ok(Some(json));
        }

        if let Some(json_arg) = key.strip_prefix(QUERY_BOOKMARKS_DELETE_PREFIX) {
            let req: DeleteBookmarkQuery = serde_json::from_str(json_arg).map_err(|e| {
                FiraError::invalid(format!("invalid bookmarks:delete json payload: {e}"))
            })?;
            self.delete_video_bookmark(req.id).await?;
            return Ok(Some("ok".to_string()));
        }

        Ok(None)
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use serde_json::json;

    #[tokio::test]
    async fn bookmarks_zero_frb_query_channel_roundtrip() {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_bookmarks_test_{}",
            uuid::Uuid::new_v4().simple()
        ));
        let core = FiraCore::open(&dir, None).await.expect("open FiraCore");

        // 1. Upsert two bookmarks out of order via get_setting query channel
        let create_late = format!(
            "{QUERY_BOOKMARKS_UPSERT_PREFIX}{}",
            json!({
                "id": null,
                "item_uid": "tmdb:movie:438631",
                "profile_id": 0,
                "position_ms": 300_000,
                "label": "Harvester",
                "note": "IMAX sequence"
            })
        );
        let raw_late = core
            .get_setting(create_late)
            .await
            .unwrap()
            .expect("created late bookmark");
        let bm_late: VideoBookmark = serde_json::from_str(&raw_late).unwrap();
        assert_eq!(bm_late.position_ms, 300_000);
        assert_eq!(bm_late.label, "Harvester");

        let create_early = format!(
            "{QUERY_BOOKMARKS_UPSERT_PREFIX}{}",
            json!({
                "id": null,
                "item_uid": "tmdb:movie:438631",
                "profile_id": 0,
                "position_ms": 45_000,
                "label": "Caladan",
                "note": ""
            })
        );
        let raw_early = core
            .get_setting(create_early)
            .await
            .unwrap()
            .expect("created early bookmark");
        let bm_early: VideoBookmark = serde_json::from_str(&raw_early).unwrap();

        // Insert bookmark in profile 1 to verify isolation
        let create_p1 = format!(
            "{QUERY_BOOKMARKS_UPSERT_PREFIX}{}",
            json!({
                "id": null,
                "item_uid": "tmdb:movie:438631",
                "profile_id": 1,
                "position_ms": 10_000,
                "label": "Guest Pin",
                "note": ""
            })
        );
        core.get_setting(create_p1).await.unwrap().expect("p1");

        // 2. List profile 0 -> ordered ascending by position_ms
        let list_key = format!(
            "{QUERY_BOOKMARKS_LIST_PREFIX}{}",
            json!({"item_uid": "tmdb:movie:438631", "profile_id": 0})
        );
        let list_raw = core
            .get_setting(list_key.clone())
            .await
            .unwrap()
            .expect("list json");
        let list: Vec<VideoBookmark> = serde_json::from_str(&list_raw).unwrap();
        assert_eq!(list.len(), 2);
        assert_eq!(list[0].id, bm_early.id);
        assert_eq!(list[1].id, bm_late.id);

        // 3. Update existing bookmark
        let update_key = format!(
            "{QUERY_BOOKMARKS_UPSERT_PREFIX}{}",
            json!({
                "id": bm_early.id,
                "item_uid": "tmdb:movie:438631",
                "profile_id": 0,
                "position_ms": 50_000,
                "label": "Caladan Dawn",
                "note": "Blue hour"
            })
        );
        let updated_raw = core
            .get_setting(update_key)
            .await
            .unwrap()
            .expect("updated json");
        let updated: VideoBookmark = serde_json::from_str(&updated_raw).unwrap();
        assert_eq!(updated.id, bm_early.id);
        assert_eq!(updated.position_ms, 50_000);
        assert_eq!(updated.label, "Caladan Dawn");
        assert_eq!(updated.note, "Blue hour");

        // 4. Delete bookmark via query channel -> "ok"
        let delete_key = format!(
            "{QUERY_BOOKMARKS_DELETE_PREFIX}{}",
            json!({"id": bm_late.id})
        );
        let del_res = core.get_setting(delete_key).await.unwrap();
        assert_eq!(del_res.as_deref(), Some("ok"));

        let after_del_raw = core
            .get_setting(list_key.clone())
            .await
            .unwrap()
            .expect("list after delete");
        let after_del: Vec<VideoBookmark> = serde_json::from_str(&after_del_raw).unwrap();
        assert_eq!(after_del.len(), 1);
        assert_eq!(after_del[0].id, bm_early.id);

        // 5. Invalid JSON returns Err
        let bad_key = format!("{QUERY_BOOKMARKS_LIST_PREFIX}{{not-json");
        assert!(core.get_setting(bad_key).await.is_err());

        // 6. reset_all_data wipes bookmarks
        core.reset_all_data().await.expect("reset_all_data");
        let after_reset_raw = core
            .get_setting(list_key)
            .await
            .unwrap()
            .expect("list after reset");
        let after_reset: Vec<VideoBookmark> = serde_json::from_str(&after_reset_raw).unwrap();
        assert!(after_reset.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
