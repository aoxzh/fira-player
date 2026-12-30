// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Blu-ray BDMV / ISO disc inspection, title playback, and `.strm` FRB APIs.

use super::playback::{to_playback_target_dto, PlaybackTargetDto};
use super::KeyValueDto;
use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 蓝光播放列表章节 DTO。
#[derive(Debug, Clone)]
pub struct BlurayChapterDto {
    pub index: u32,
    pub title: String,
    pub start_ms: u64,
    pub end_ms: Option<u64>,
    pub play_item_id: u16,
}


/// 蓝光 `STN_table` 音视频/字幕轨道摘要 DTO。
#[derive(Debug, Clone)]
pub struct BlurayStreamSummaryDto {
    pub codec: String,
    pub detail: Option<String>,
    pub language: Option<String>,
}


/// 蓝光原盘单条 `.mpls` 播放列表 DTO。
#[derive(Debug, Clone)]
pub struct BlurayPlaylistDto {
    pub playlist_id: Option<u32>,
    pub name: String,
    pub version: String,
    pub duration_ms: u64,
    pub segment_count: u32,
    pub has_multi_angle: bool,
    pub chapters: Vec<BlurayChapterDto>,
    pub video_streams: Vec<BlurayStreamSummaryDto>,
    pub audio_streams: Vec<BlurayStreamSummaryDto>,
    pub subtitle_streams: Vec<BlurayStreamSummaryDto>,
}


/// 蓝光原盘完整菜单与版本分类 DTO（Kodi 级主正片 / 加长版 / 花絮菜单）。
#[derive(Debug, Clone)]
pub struct BlurayDiscMenuDto {
    pub disc_title: Option<String>,
    pub disc_language: Option<String>,
    pub thumbnails: Vec<String>,
    pub has_hdmv_menu: bool,
    pub has_bdj_menu: bool,
    pub main_feature: Option<BlurayPlaylistDto>,
    pub alternate_editions: Vec<BlurayPlaylistDto>,
    pub extras: Vec<BlurayPlaylistDto>,
}


/// 蓝光播放列表可执行播放计划 DTO。
#[derive(Debug, Clone)]
pub struct BlurayPlaybackPlanDto {
    pub playlist_id: u32,
    pub playlist_name: String,
    pub disc_title: Option<String>,
    pub native_bd_uri: Option<String>,
    pub playable_uri: String,
    pub via_proxy: bool,
    pub segment_urls: Vec<String>,
    pub chapters: Vec<BlurayChapterDto>,
    pub duration_ms: u64,
}


/// 增强型 `.strm` 快捷方式解析与代理装配结果 DTO。
#[derive(Debug, Clone)]
pub struct ResolvedStrmPlaybackDto {
    pub uri: String,
    pub raw_target: String,
    pub via_proxy: bool,
    pub headers: Vec<KeyValueDto>,
    pub kodi_props: Vec<KeyValueDto>,
}


/// 扫描本机蓝光原盘目录并返回 Kodi 级菜单与版本分类。
#[frb]
pub fn inspect_bluray_local(dir_path: String) -> std::result::Result<BlurayDiscMenuDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let menu = s
        .runtime
        .block_on(s.core.inspect_bluray_local(std::path::Path::new(&dir_path)))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_disc_menu_dto(menu))
}


/// 扫描文件系统媒体源中的蓝光原盘目录并返回菜单与版本分类。
#[frb]
pub fn inspect_bluray_source(
    source_id: i64,
    rel_path: String,
) -> std::result::Result<BlurayDiscMenuDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let menu = s
        .runtime
        .block_on(s.core.inspect_bluray_source(SourceId(source_id), &rel_path))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_disc_menu_dto(menu))
}


/// 为本机蓝光原盘生成可执行播放计划（`playlist_id` 为空时默认选中主正片）。
#[frb]
pub fn resolve_bluray_playlist_local(
    dir_path: String,
    playlist_id: Option<u32>,
) -> std::result::Result<BlurayPlaybackPlanDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let plan = s
        .runtime
        .block_on(
            s.core
                .resolve_bluray_playlist_local(std::path::Path::new(&dir_path), playlist_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_playback_plan_dto(plan))
}


/// 为文件系统媒体源上的蓝光原盘生成播放计划（远端源自动通过回环代理注册多片段 `.m2ts`）。
#[frb]
pub fn resolve_bluray_playlist_source(
    source_id: i64,
    rel_path: String,
    playlist_id: Option<u32>,
) -> std::result::Result<BlurayPlaybackPlanDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let plan = s
        .runtime
        .block_on(s.core.resolve_bluray_playlist_source(
            SourceId(source_id),
            &rel_path,
            playlist_id,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_bluray_playback_plan_dto(plan))
}


/// 为片库中的蓝光原盘条目切换并解析指定播放列表（支持无缝拼接多片段 `.m2ts`），
/// 返回可直接交给播放器打开的 [`PlaybackTargetDto`]。
#[frb]
pub fn resolve_playback_for_bluray_title(
    item_id: i64,
    playlist_id: Option<u32>,
) -> std::result::Result<PlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(
            s.core
                .resolve_playback_for_bluray_title(MediaItemId(item_id), playlist_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(target))
}


/// 按指定家庭档案为片库中的蓝光原盘条目切换并解析指定播放列表。
#[frb]
pub fn resolve_playback_for_bluray_title_for_profile(
    item_id: i64,
    playlist_id: Option<u32>,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(s.core.resolve_playback_for_bluray_title_for_profile(
            MediaItemId(item_id),
            playlist_id,
            profile_id,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(target))
}


/// 解析本机增强型 `.strm` 快捷方式文件（含 `#KODIPROP:`/`#EXTVLCOPT:` 与自定义头回环代理）。
#[frb]
pub fn resolve_strm_local(
    file_path: String,
) -> std::result::Result<ResolvedStrmPlaybackDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let resolved = s
        .runtime
        .block_on(s.core.resolve_strm_local(std::path::Path::new(&file_path)))
        .map_err(|e| e.to_string())?;
    Ok(ResolvedStrmPlaybackDto {
        uri: resolved.uri,
        raw_target: resolved.raw_target,
        via_proxy: resolved.via_proxy,
        headers: resolved
            .headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
        kodi_props: resolved
            .kodi_props
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
    })
}


fn to_bluray_chapter_dto(c: fira_scanner::BdmvChapter) -> BlurayChapterDto {
    BlurayChapterDto {
        index: c.index,
        title: c.title,
        start_ms: c.start_ms,
        end_ms: c.end_ms,
        play_item_id: c.play_item_id,
    }
}


fn to_bluray_playlist_dto(p: fira_scanner::BdmvPlaylist) -> BlurayPlaylistDto {
    let segment_count = p.play_items.len() as u32;
    let (v_streams, a_streams, s_streams) = p.primary_streams();
    let video_streams = v_streams
        .iter()
        .map(|v| {
            let parts: Vec<&str> = [
                v.resolution.as_deref(),
                v.frame_rate.as_deref(),
                v.dynamic_range.as_deref(),
            ]
            .into_iter()
            .flatten()
            .collect();
            BlurayStreamSummaryDto {
                codec: v.codec.clone(),
                detail: (!parts.is_empty()).then(|| parts.join(" ")),
                language: None,
            }
        })
        .collect();
    let audio_streams = a_streams
        .iter()
        .map(|a| BlurayStreamSummaryDto {
            codec: a.codec.clone(),
            detail: a.channels.clone(),
            language: a.language.clone(),
        })
        .collect();
    let subtitle_streams = s_streams
        .iter()
        .map(|s| BlurayStreamSummaryDto {
            codec: s.codec.clone(),
            detail: None,
            language: s.language.clone(),
        })
        .collect();
    BlurayPlaylistDto {
        playlist_id: p.playlist_id,
        name: p.name,
        version: p.version,
        duration_ms: p.total_duration_ms,
        segment_count,
        has_multi_angle: p.has_multi_angle,
        chapters: p.chapters.into_iter().map(to_bluray_chapter_dto).collect(),
        video_streams,
        audio_streams,
        subtitle_streams,
    }
}


fn to_bluray_disc_menu_dto(m: fira_scanner::BdmvDiscMenu) -> BlurayDiscMenuDto {
    BlurayDiscMenuDto {
        disc_title: m.disc_title,
        disc_language: m.disc_language,
        thumbnails: m.thumbnails.into_iter().map(|t| t.href).collect(),
        has_hdmv_menu: m.has_hdmv_menu,
        has_bdj_menu: m.has_bdj_menu,
        main_feature: m.main_feature.map(to_bluray_playlist_dto),
        alternate_editions: m
            .alternate_editions
            .into_iter()
            .map(to_bluray_playlist_dto)
            .collect(),
        extras: m.extras.into_iter().map(to_bluray_playlist_dto).collect(),
    }
}


fn to_bluray_playback_plan_dto(p: fira_core::BlurayPlaybackPlan) -> BlurayPlaybackPlanDto {
    BlurayPlaybackPlanDto {
        playlist_id: p.playlist_id,
        playlist_name: p.playlist_name,
        disc_title: p.disc_title,
        native_bd_uri: p.native_bd_uri,
        playable_uri: p.playable_uri,
        via_proxy: p.via_proxy,
        segment_urls: p.segment_urls,
        chapters: p.chapters.into_iter().map(to_bluray_chapter_dto).collect(),
        duration_ms: p.duration_ms,
    }
}

