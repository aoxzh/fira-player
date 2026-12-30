// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Family user profile management and profile-scoped library/progress queries on [`FiraCore`].

use crate::{FiraCore, SETTING_ACTIVE_PROFILE_ID};
use fira_library::{
    CreateProfileInput, MediaItemDetail, ProfileWatchProgress, SaveProfileProgressInput,
    UpdateProfileInput, UserProfile, DEFAULT_OWNER_PROFILE_UID,
};
use fira_types::{CoreEvent, LibraryScope, MediaItemId, MediaItemSummary, MediaKind, Result};

impl FiraCore {
    /// 列出全部家庭用户档案（默认 `"owner"` 主档案排在最前）。
    pub async fn list_profiles(&self) -> Result<Vec<UserProfile>> {
        self.library.list_profiles().await
    }

    /// 按主键 ID 读取单个家庭用户档案。
    pub async fn get_profile(&self, id: i64) -> Result<UserProfile> {
        self.library.get_profile(id).await
    }

    /// 获取当前激活的家庭用户档案（若未配置或目标已被删除，自动回退到 `"owner"` 主档案）。
    pub async fn get_active_profile(&self) -> Result<UserProfile> {
        self.library
            .get_active_or_owner_profile(SETTING_ACTIVE_PROFILE_ID)
            .await
    }

    /// 切换当前激活的家庭用户档案并持久化到 SQLite `setting`。
    pub async fn set_active_profile(&self, id: i64) -> Result<UserProfile> {
        let profile = self.library.get_profile(id).await?;
        self.library
            .set_setting(
                SETTING_ACTIVE_PROFILE_ID.to_string(),
                profile.id.to_string(),
            )
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 新建家庭用户档案。
    pub async fn create_profile(&self, input: CreateProfileInput) -> Result<UserProfile> {
        let profile = self.library.create_profile(input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 更新家庭用户档案属性（名称、头像色、儿童模式、分级上限与 PIN）。
    pub async fn update_profile(&self, id: i64, input: UpdateProfileInput) -> Result<UserProfile> {
        let profile = self.library.update_profile(id, input).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(profile)
    }

    /// 删除家庭用户档案（不可删除 `"owner"`；若删除的是当前激活档案，则自动回退到 `"owner"`）。
    pub async fn delete_profile(&self, id: i64) -> Result<bool> {
        let was_active = self
            .library
            .get_setting(SETTING_ACTIVE_PROFILE_ID.to_string())
            .await?
            .and_then(|s| s.trim().parse::<i64>().ok())
            == Some(id);
        let deleted = self.library.delete_profile(id).await?;
        if deleted && was_active {
            if let Ok(owner) = self
                .library
                .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
                .await
            {
                let _ = self
                    .library
                    .set_setting(SETTING_ACTIVE_PROFILE_ID.to_string(), owner.id.to_string())
                    .await;
            }
        }
        if deleted {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Ok(deleted)
    }

    /// 校验指定家庭档案的访问 PIN（未设 PIN 时返回 `Ok(true)`）。
    pub async fn verify_profile_pin(&self, id: i64, pin: String) -> Result<bool> {
        self.library.verify_profile_pin(id, pin).await
    }

    /// 按指定档案列出影视条目（带分档案进度与儿童/分级过滤）。
    pub async fn list_media_for_profile(
        &self,
        profile_id: i64,
        kind: Option<MediaKind>,
        query: Option<String>,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .list_media_for_profile(profile_id, kind, query, limit, offset)
            .await
    }


    /// 按指定档案获取「继续观看」列表（严格隔离进度并执行儿童/分级过滤）。
    pub async fn list_continue_watching_for_profile(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .list_continue_watching_for_profile(profile_id, limit)
            .await
    }

    /// 列出指定档案的全部观影进度记录。
    pub async fn list_profile_progress(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<ProfileWatchProgress>> {
        self.library.list_profile_progress(profile_id, limit).await
    }


    /// 按指定家庭档案执行多语言全文检索（在分页/LIMIT 前强制执行儿童模式与分级过滤）。
    pub async fn search_media_for_profile(
        &self,
        profile_id: i64,
        query: &str,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.library
            .search_media_for_profile(profile_id, query, limit)
            .await
    }


    /// 按指定家庭档案读取条目详情（强制执行内容分级门禁并返回该档案独立观影进度）。
    pub async fn get_media_detail_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<MediaItemDetail> {
        self.library
            .get_media_detail_for_profile(item_id, profile_id)
            .await
    }

    /// 保存指定档案的观影进度记录。
    pub async fn save_profile_progress(
        &self,
        profile_id: i64,
        input: SaveProfileProgressInput,
    ) -> Result<ProfileWatchProgress> {
        let saved = self
            .library
            .save_profile_progress(profile_id, input)
            .await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(saved)
    }

}
