// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Family user profile and profile-scoped catalog/progress FRB APIs.

use super::library::{to_media_dto, MediaItemDto};
use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 家庭用户档案 DTO（永不暴露 `pin_hash`）。
#[derive(Debug, Clone)]
pub struct UserProfileDto {
    pub id: i64,
    pub uid: String,
    pub name: String,
    pub avatar_color: String,
    pub is_kids: bool,
    pub max_rating: Option<String>,
    pub has_pin: bool,
    pub created_at: i64,
    pub updated_at: i64,
}


/// 分档案观影进度 DTO。
#[derive(Debug, Clone)]
pub struct ProfileWatchProgressDto {
    pub profile_id: i64,
    pub media_uid: String,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub is_watched: bool,
    pub play_count: u32,
    pub last_played_at: i64,
}


fn to_user_profile_dto(p: fira_core::UserProfile) -> UserProfileDto {
    UserProfileDto {
        id: p.id,
        uid: p.uid,
        name: p.name,
        avatar_color: p.avatar_color,
        is_kids: p.is_kids,
        max_rating: p.max_rating,
        has_pin: p.has_pin,
        created_at: p.created_at,
        updated_at: p.updated_at,
    }
}


fn to_profile_watch_progress_dto(p: fira_core::ProfileWatchProgress) -> ProfileWatchProgressDto {
    ProfileWatchProgressDto {
        profile_id: p.profile_id,
        media_uid: p.media_uid,
        position_ms: p.position_ms,
        duration_ms: p.duration_ms,
        is_watched: p.is_watched,
        play_count: p.play_count,
        last_played_at: p.last_played_at,
    }
}


/// 列出全部家庭用户档案（默认 `"owner"` 主档案排在最前）。
#[frb]
pub fn list_profiles() -> std::result::Result<Vec<UserProfileDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.list_profiles())
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_user_profile_dto).collect())
}


/// 获取当前激活的家庭用户档案（若未设置或已删除，自动回退到 `"owner"`）。
#[frb]
pub fn get_active_profile() -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.get_active_profile())
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}


/// 切换当前激活的家庭用户档案。
#[frb]
pub fn set_active_profile(profile_id: i64) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.set_active_profile(profile_id))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}


/// 新建家庭用户档案（含儿童模式、最高内容分级及可选 4+ 位 PIN）。
#[frb]
pub fn create_profile(
    name: String,
    avatar_color: Option<String>,
    is_kids: bool,
    max_rating: Option<String>,
    pin: Option<String>,
) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let profile = st
        .runtime
        .block_on(st.core.create_profile(fira_core::CreateProfileInput {
            name,
            avatar_color,
            is_kids,
            max_rating,
            pin,
        }))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}


/// 更新家庭用户档案属性（`clear_max_rating` / `clear_pin` 为 `true` 时清除对应配置）。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn update_profile(
    profile_id: i64,
    name: Option<String>,
    avatar_color: Option<String>,
    is_kids: Option<bool>,
    max_rating: Option<String>,
    clear_max_rating: bool,
    pin: Option<String>,
    clear_pin: bool,
) -> std::result::Result<UserProfileDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rating_update = if clear_max_rating {
        Some(None)
    } else {
        max_rating.map(Some)
    };
    let pin_update = if clear_pin { Some(None) } else { pin.map(Some) };
    let profile = st
        .runtime
        .block_on(st.core.update_profile(
            profile_id,
            fira_core::UpdateProfileInput {
                name,
                avatar_color,
                is_kids,
                max_rating: rating_update,
                pin: pin_update,
            },
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_user_profile_dto(profile))
}


/// 删除家庭用户档案（默认 `"owner"` 主档案不可删除）。
#[frb]
pub fn delete_profile(profile_id: i64) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.delete_profile(profile_id))
        .map_err(|e| e.to_string())
}


/// 校验家庭档案的访问 PIN（未设 PIN 时返回 `true`）。
#[frb]
pub fn verify_profile_pin(profile_id: i64, pin: String) -> std::result::Result<bool, String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.verify_profile_pin(profile_id, pin))
        .map_err(|e| e.to_string())
}


/// 按档案列出影视条目（带儿童/分级过滤与独立进度）。
#[frb]
pub fn list_media_for_profile(
    profile_id: i64,
    kind: Option<String>,
    query: Option<String>,
    limit: u32,
    offset: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let parsed_kind = kind.as_deref().and_then(MediaKind::parse);
    let items = st
        .runtime
        .block_on(
            st.core
                .list_media_for_profile(profile_id, parsed_kind, query, limit, offset),
        )
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 按档案列出「继续观看」条目（带儿童/分级过滤与独立进度）。
#[frb]
pub fn list_continue_watching_for_profile(
    profile_id: i64,
    limit: u32,
) -> std::result::Result<Vec<MediaItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(
            st.core
                .list_continue_watching_for_profile(profile_id, limit),
        )
        .map_err(|e| e.to_string())?;
    Ok(items.into_iter().map(to_media_dto).collect())
}


/// 列出指定档案的全部观影进度记录。
#[frb]
pub fn list_profile_progress(
    profile_id: i64,
    limit: u32,
) -> std::result::Result<Vec<ProfileWatchProgressDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.list_profile_progress(profile_id, limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(to_profile_watch_progress_dto)
        .collect())
}


/// 保存指定档案的观影进度记录。
#[frb]
pub fn save_profile_progress(
    profile_id: i64,
    media_uid: String,
    position_ms: u64,
    duration_ms: u64,
    is_watched: Option<bool>,
) -> std::result::Result<ProfileWatchProgressDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let saved = st
        .runtime
        .block_on(st.core.save_profile_progress(
            profile_id,
            fira_core::SaveProfileProgressInput {
                media_uid,
                position_ms,
                duration_ms,
                is_watched,
                last_played_at: None,
            },
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_profile_watch_progress_dto(saved))
}

