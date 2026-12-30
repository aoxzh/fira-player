// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Offline download queue, storage quota, and smart auto-cache FRB APIs.

use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 离线缓存任务 DTO。
#[derive(Debug, Clone)]
pub struct OfflineDownloadDto {
    pub item_id: i64,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub container: String,
    pub poster_path: Option<String>,
    pub local_path: String,
    pub status: String,
    pub bytes_done: u64,
    pub bytes_total: u64,
    pub error: Option<String>,
    pub updated_at: i64,
}


/// 离线缓存存储统计 DTO。
#[derive(Debug, Clone)]
pub struct OfflineStorageDto {
    pub used_bytes: u64,
    pub quota_mb: u64,
    pub completed_count: u64,
    pub active_count: u64,
}


/// 列出全部离线缓存任务。
#[frb]
pub fn offline_list() -> std::result::Result<Vec<OfflineDownloadDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let list = st
        .runtime
        .block_on(st.core.offline_list())
        .map_err(|e| e.to_string())?;
    Ok(list.into_iter().map(to_offline_dto).collect())
}


/// 获取离线缓存空间与任务统计。
#[frb]
pub fn offline_storage() -> std::result::Result<OfflineStorageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.offline_storage())
        .map_err(|e| e.to_string())?;
    Ok(OfflineStorageDto {
        used_bytes: s.used_bytes,
        quota_mb: s.quota_mb,
        completed_count: s.completed_count,
        active_count: s.active_count,
    })
}


/// 设置离线空间配额（MiB，0 表示不限）。
#[frb]
pub fn offline_set_quota_mb(quota_mb: u64) -> std::result::Result<OfflineStorageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(st.core.offline_set_quota_mb(quota_mb))
        .map_err(|e| e.to_string())?;
    Ok(OfflineStorageDto {
        used_bytes: s.used_bytes,
        quota_mb: s.quota_mb,
        completed_count: s.completed_count,
        active_count: s.active_count,
    })
}


/// 将指定影片加入离线缓存下载队列。
#[frb]
pub fn offline_enqueue(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_enqueue(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_offline_dto(rec))
}


/// 暂停指定离线下载任务（保留 `.part` 断点文件并标记为 `"paused"`）。
#[frb]
pub fn offline_pause(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_pause(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_offline_dto(rec))
}


/// 恢复已暂停的离线下载任务（校验 Wi-Fi-only 后从 `.part` 断点续传）。
#[frb]
pub fn offline_resume(item_id: i64) -> std::result::Result<OfflineDownloadDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let rec = st
        .runtime
        .block_on(st.core.offline_resume(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_offline_dto(rec))
}


/// 取消指定离线下载任务。
#[frb]
pub fn offline_cancel(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.offline_cancel(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}


/// 删除离线缓存记录并移除本地文件。
#[frb]
pub fn offline_remove(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.offline_remove(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}


fn to_offline_dto(r: fira_core::OfflineDownloadRecord) -> OfflineDownloadDto {
    OfflineDownloadDto {
        item_id: r.item_id.0,
        item_uid: r.item_uid,
        title: r.title,
        subtitle: r.subtitle,
        container: r.container,
        poster_path: r.poster_path,
        local_path: r.local_path,
        status: r.status.as_str().to_string(),
        bytes_done: r.bytes_done,
        bytes_total: r.bytes_total,
        error: r.error,
        updated_at: r.updated_at,
    }
}


/// 自动清理已看完影片的离线缓存，返回已清理条目 ID 列表（OFF-02）。
#[frb]
pub fn auto_clean_watched_downloads() -> std::result::Result<Vec<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let removed = s
        .runtime
        .block_on(s.core.auto_clean_watched_downloads())
        .map_err(|e| e.to_string())?;
    Ok(removed.into_iter().map(|id| id.0).collect())
}


/// 规划剧集接下来待离线缓存的最多 `count` 集未看单集（OFF-02）。
#[frb]
pub fn plan_next_unwatched_episodes(
    series_or_episode_id: i64,
    count: u32,
) -> std::result::Result<Vec<i64>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let ids = s
        .runtime
        .block_on(
            s.core
                .plan_next_unwatched_episodes(MediaItemId(series_or_episode_id), count as usize),
        )
        .map_err(|e| e.to_string())?;
    Ok(ids.into_iter().map(|id| id.0).collect())
}

