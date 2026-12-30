// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Playback resolution, trickplay, Direct Mode, IPTV, and scrobbler FRB APIs.

use super::library::MediaStreamDto;
use super::KeyValueDto;
use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// Trakt 双向观影历史同步报告 DTO。
#[derive(Debug, Clone)]
pub struct TraktSyncReportDto {
    pub pulled: u32,
    pub matched: u32,
    pub updated: u32,
}


/// Trakt `/sync/playback` 单条暂停续播条目 DTO。
#[derive(Debug, Clone)]
pub struct TraktPlaybackItemDto {
    pub id: u64,
    pub progress: f32,
    pub paused_at: String,
    pub title: String,
    pub year: Option<i32>,
    pub tmdb_id: Option<u64>,
    pub imdb_id: Option<String>,
    pub season: Option<u32>,
    pub episode: Option<u32>,
}


/// Trakt `/sync/playback` 续播进度同步报告 DTO。
#[derive(Debug, Clone)]
pub struct TraktPlaybackSyncReportDto {
    pub pulled: u32,
    pub matched: u32,
    pub updated: u32,
    pub skipped: u32,
}


/// 外挂字幕播放目标 DTO。
#[derive(Debug, Clone)]
pub struct ExternalSubtitleDto {
    pub title: String,
    pub language: Option<String>,
    pub format: String,
    pub uri: String,
}


/// 最终播放目标 DTO（本机路径或 `127.0.0.1` 回环 Range 代理 URL）。
#[derive(Debug, Clone)]
pub struct PlaybackTargetDto {
    pub item_id: i64,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub uri: String,
    pub via_proxy: bool,
    pub container: String,
    pub size_bytes: u64,
    pub resume_position_ms: u64,
    pub duration_ms: u64,
    pub dolby_vision_profile: Option<u8>,
    pub dolby_vision_compat_id: Option<u8>,
    pub external_subtitles: Vec<ExternalSubtitleDto>,
}


/// 进度条悬停预览单帧 DTO（`.bif` 单帧 JPEG 字节或 WebVTT 雪碧图裁剪坐标）。
#[derive(Debug, Clone)]
pub struct TrickplayFrameDto {
    /// 来源类型：`"bif"` 或 `"sprite"`。
    pub kind: String,
    /// 命中帧的时间戳（毫秒）。
    pub timestamp_ms: u64,
    /// BIF 模式下的单帧 JPEG 字节（雪碧图模式下为 `None`）。
    pub jpeg_bytes: Option<Vec<u8>>,
    /// 雪碧图模式下的图片 URL（BIF 模式下为 `None`）。
    pub image_url: Option<String>,
    /// 雪碧图裁剪起点 X（像素）。
    pub x: u32,
    /// 雪碧图裁剪起点 Y（像素）。
    pub y: u32,
    /// 雪碧图裁剪宽度（像素）。
    pub w: u32,
    /// 雪碧图裁剪高度（像素）。
    pub h: u32,
}


/// 查询指定影片在 `position_ms` 处的进度条缩略图预览帧（支持 `.bif` 与 WebVTT 雪碧图）。
#[frb]
pub fn get_trickplay_frame_for_item(
    item_id: i64,
    position_ms: u64,
) -> std::result::Result<Option<TrickplayFrameDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let frame = st
        .runtime
        .block_on(
            st.core
                .get_trickplay_frame_for_item(MediaItemId(item_id), position_ms),
        )
        .map_err(|e| e.to_string())?;
    Ok(frame.map(|f| TrickplayFrameDto {
        kind: f.kind,
        timestamp_ms: f.timestamp_ms,
        jpeg_bytes: f.jpeg_bytes,
        image_url: f.image_url,
        x: f.x,
        y: f.y,
        w: f.w,
        h: f.h,
    }))
}


/// 解析播放目标（本机直传路径，网络源自动签发 `127.0.0.1` 回环 Range 代理 URL）。
#[frb]
pub fn resolve_playback(item_id: i64) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(st.core.resolve_playback(MediaItemId(item_id)))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}


/// 按指定家庭档案解析播放目标（遵守内容分级门禁，并读取该档案的独立续播位置）。
#[frb]
pub fn resolve_playback_for_profile(
    item_id: i64,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_playback_for_profile(MediaItemId(item_id), profile_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}


/// 为指定影视条目的特定文件版本（`file_id`）解析完整播放目标（含完整路径/代理 URL 与外挂字幕）。
#[frb]
pub fn resolve_playback_for_file(
    item_id: i64,
    file_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_playback_for_file(MediaItemId(item_id), file_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}


/// 按指定家庭档案为特定文件版本（`file_id`）解析完整播放目标。
#[frb]
pub fn resolve_playback_for_file_and_profile(
    item_id: i64,
    file_id: i64,
    profile_id: i64,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(st.core.resolve_playback_for_file_and_profile(
            MediaItemId(item_id),
            file_id,
            profile_id,
        ))
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}


/// 直接解析已保存媒体源中任意视频文件的播放目标（远端文件浏览器即时串流）。
#[frb]
pub fn resolve_remote_file_playback(
    source_id: i64,
    rel_path: String,
) -> std::result::Result<PlaybackTargetDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let t = st
        .runtime
        .block_on(
            st.core
                .resolve_remote_file_playback(SourceId(source_id), &rel_path),
        )
        .map_err(|e| e.to_string())?;
    Ok(to_playback_target_dto(t))
}


/// 保存观影进度（自动路由至当前激活家庭档案）。
#[frb]
pub fn save_watch_progress(
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.save_watch_progress(WatchProgress {
            item_uid,
            position_ms,
            duration_ms,
            ..Default::default()
        }))
        .map_err(|e| e.to_string())
}


/// 按显式捕获的家庭档案 ID 保存观影进度（避免播放途中切换档案时写错归属）。
#[frb]
pub fn save_watch_progress_for_profile(
    profile_id: i64,
    item_uid: String,
    position_ms: u64,
    duration_ms: u64,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.save_watch_progress_for_profile(
            Some(profile_id),
            WatchProgress {
                item_uid,
                position_ms,
                duration_ms,
                ..Default::default()
            },
        ))
        .map_err(|e| e.to_string())
}


/// 清除单个条目的「继续观看」未看完续播断点（不将其标记为已看）。
#[frb]
pub fn clear_watch_progress(item_id: i64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.clear_watch_progress(MediaItemId(item_id)))
        .map_err(|e| e.to_string())
}


pub(super) fn to_playback_target_dto(t: PlaybackTarget) -> PlaybackTargetDto {
    PlaybackTargetDto {
        item_id: t.item_id.0,
        item_uid: t.item_uid,
        title: t.title,
        subtitle: t.subtitle,
        uri: t.uri,
        via_proxy: t.via_proxy,
        container: t.container,
        size_bytes: t.size_bytes,
        resume_position_ms: t.resume_position_ms,
        duration_ms: t.duration_ms,
        dolby_vision_profile: t.dolby_vision_profile,
        dolby_vision_compat_id: t.dolby_vision_compat_id,
        external_subtitles: t
            .external_subtitles
            .into_iter()
            .map(|s| ExternalSubtitleDto {
                title: s.title,
                language: s.language,
                format: s.format,
                uri: s.uri,
            })
            .collect(),
    }
}


/// IPTV 播放列表记录 DTO。
#[derive(Debug, Clone)]
pub struct IptvPlaylistDto {
    pub id: String,
    pub name: String,
    pub source_url: Option<String>,
    pub epg_urls: Vec<String>,
    pub channel_count: u64,
    pub updated_at: i64,
}


/// IPTV 单个频道 DTO。
#[derive(Debug, Clone)]
pub struct IptvChannelDto {
    pub id: String,
    pub playlist_id: String,
    pub name: String,
    pub stream_url: String,
    pub tvg_id: Option<String>,
    pub tvg_name: Option<String>,
    pub tvg_logo: Option<String>,
    pub tvg_chno: Option<String>,
    pub group_title: Option<String>,
    pub catchup: Option<String>,
    pub catchup_source: Option<String>,
    pub catchup_days: Option<u32>,
    pub user_agent: Option<String>,
    pub referer: Option<String>,
    pub extra_headers: Vec<KeyValueDto>,
    pub is_favorite: bool,
}


/// XMLTV 单条 EPG 节目 DTO。
#[derive(Debug, Clone)]
pub struct EpgProgramDto {
    pub channel_id: String,
    pub start_epoch_secs: i64,
    pub stop_epoch_secs: i64,
    pub title: String,
    pub description: Option<String>,
    pub categories: Vec<String>,
}


/// 频道当前正在播出与下一档 EPG 节目 DTO。
#[derive(Debug, Clone)]
pub struct IptvNowNextDto {
    pub channel_id: String,
    pub epg_channel_id: Option<String>,
    pub now: Option<EpgProgramDto>,
    pub next: Option<EpgProgramDto>,
}


/// IPTV 频道播放解析结果 DTO。
#[derive(Debug, Clone)]
pub struct IptvPlaybackTargetDto {
    pub channel_id: String,
    pub channel_name: String,
    pub uri: String,
    pub via_proxy: bool,
    pub headers: Vec<KeyValueDto>,
}


/// Scrobbler 非敏感配置 DTO（`SCB-01`）。
#[derive(Debug, Clone)]
pub struct ScrobblerConfigDto {
    pub trakt_enabled: bool,
    pub bangumi_enabled: bool,
    pub simkl_enabled: bool,
    pub bangumi_username: Option<String>,
    pub auto_scrobble_threshold_percent: f32,
}


/// Scrobbler 凭据配置状态 DTO（仅布尔值，绝不回传明文令牌）。
#[derive(Debug, Clone)]
pub struct ScrobblerCredentialStatusDto {
    pub has_trakt_client_id: bool,
    pub has_trakt_client_secret: bool,
    pub has_trakt_access_token: bool,
    pub has_bangumi_access_token: bool,
    pub has_simkl_client_id: bool,
    pub has_simkl_access_token: bool,
}


/// Trakt.tv OAuth2 Device Code 授权信息 DTO。
#[derive(Debug, Clone)]
pub struct TraktDeviceCodeDto {
    pub device_code: String,
    pub user_code: String,
    pub verification_url: String,
    pub expires_in: u64,
    pub interval: u64,
}


/// Trakt.tv Device Code 轮询结果 DTO（成功时令牌仅写入系统钥匙串，不回传 Dart）。
#[derive(Debug, Clone)]
pub struct TraktDevicePollDto {
    /// `"pending"` | `"slow_down"` | `"authorized"` | `"expired"` | `"denied"`。
    pub status: String,
    pub authorized: bool,
}


/// 单个 Scrobbler 提供方上报结果 DTO。
#[derive(Debug, Clone)]
pub struct ScrobbleReportDto {
    pub provider: String,
    pub action: Option<String>,
    pub progress_percent: Option<f32>,
    pub marked_watched: bool,
    pub remote_id: Option<String>,
    pub error: Option<String>,
}


/// 从 M3U/M3U8 文本导入 IPTV 直播源播放列表。
#[frb]
pub fn iptv_import_m3u_text(
    name: String,
    content: String,
    epg_url: Option<String>,
) -> std::result::Result<IptvPlaylistDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let rec = s
        .core
        .iptv_import_m3u_text(&name, &content, epg_url.as_deref())
        .map_err(|e| e.to_string())?;
    Ok(to_iptv_playlist_dto(rec))
}


/// 从 HTTP/HTTPS URL 下载并导入 IPTV M3U/M3U8 播放列表。
#[frb]
pub fn iptv_import_m3u_url(
    name: String,
    url: String,
) -> std::result::Result<IptvPlaylistDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let rec = s
        .runtime
        .block_on(s.core.iptv_import_m3u_url(&name, &url))
        .map_err(|e| e.to_string())?;
    Ok(to_iptv_playlist_dto(rec))
}


/// 列出全部已导入的 IPTV 播放列表。
#[frb]
pub fn iptv_list_playlists() -> std::result::Result<Vec<IptvPlaylistDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .iptv_list_playlists()
        .into_iter()
        .map(to_iptv_playlist_dto)
        .collect())
}


/// 删除指定 IPTV 播放列表。
#[frb]
pub fn iptv_delete_playlist(playlist_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .iptv_delete_playlist(&playlist_id)
        .map_err(|e| e.to_string())
}


/// 按播放列表、分组、关键词与收藏状态列出 IPTV 频道。
#[frb]
pub fn iptv_list_channels(
    playlist_id: Option<String>,
    group: Option<String>,
    query: Option<String>,
    favorites_only: bool,
) -> std::result::Result<Vec<IptvChannelDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core
        .iptv_list_channels(
            playlist_id.as_deref(),
            group.as_deref(),
            query.as_deref(),
            favorites_only,
        )
        .into_iter()
        .map(to_iptv_channel_dto)
        .collect())
}


/// 列出指定播放列表（或全部播放列表）的 IPTV 频道分组列表。
#[frb]
pub fn iptv_list_groups(playlist_id: Option<String>) -> std::result::Result<Vec<String>, String> {
    let s = state().map_err(|e| e.to_string())?;
    Ok(s.core.iptv_list_groups(playlist_id.as_deref()))
}


/// 切换指定 IPTV 频道的收藏状态，返回切换后的收藏状态。
#[frb]
pub fn iptv_toggle_favorite(channel_id: String) -> std::result::Result<bool, String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .iptv_toggle_favorite(&channel_id)
        .map_err(|e| e.to_string())
}


/// 加载 XMLTV EPG 文本，返回加载的节目总数。
#[frb]
pub fn iptv_load_epg_xml(xml: String) -> std::result::Result<u64, String> {
    let s = state().map_err(|e| e.to_string())?;
    let count = s.core.iptv_load_epg_xml(&xml).map_err(|e| e.to_string())?;
    Ok(count as u64)
}


/// 从远端 URL 拉取 XMLTV EPG（支持 `.xml` 与 `.xml.gz`），返回加载的节目总数。
#[frb]
pub fn iptv_refresh_epg(epg_url: String) -> std::result::Result<u64, String> {
    let s = state().map_err(|e| e.to_string())?;
    let count = s
        .runtime
        .block_on(s.core.iptv_refresh_epg(&epg_url))
        .map_err(|e| e.to_string())?;
    Ok(count as u64)
}


/// 查询指定 IPTV 频道在某时间点正在播出与下一档 EPG 节目。
#[frb]
pub fn iptv_get_now_next(
    channel_id: String,
    now_epoch_secs: i64,
) -> std::result::Result<IptvNowNextDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let res = s.core.iptv_get_now_next(&channel_id, now_epoch_secs);
    Ok(IptvNowNextDto {
        channel_id: res.channel_id,
        epg_channel_id: res.epg_channel_id,
        now: res.now.map(to_epg_program_dto),
        next: res.next.map(to_epg_program_dto),
    })
}


/// 解析 IPTV 频道播放地址（带 `User-Agent`/`Referer` 时自动经本机回环代理注入）。
#[frb]
pub fn iptv_resolve_playback(
    channel_id: String,
) -> std::result::Result<IptvPlaybackTargetDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let target = s
        .runtime
        .block_on(s.core.iptv_resolve_playback(&channel_id))
        .map_err(|e| e.to_string())?;
    Ok(IptvPlaybackTargetDto {
        channel_id: target.channel_id,
        channel_name: target.channel_name,
        uri: target.uri,
        via_proxy: target.via_proxy,
        headers: target
            .headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
    })
}


/// 读取 Scrobbler 非敏感配置（`SCB-01`）。
#[frb]
pub fn get_scrobbler_config() -> std::result::Result<ScrobblerConfigDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let cfg = s.core.get_scrobbler_config().map_err(|e| e.to_string())?;
    Ok(to_scrobbler_config_dto(cfg))
}


/// 保存 Scrobbler 非敏感配置到 `<data_dir>/scrobbler.json`（`SCB-01`）。
#[frb]
pub fn save_scrobbler_config(
    config: ScrobblerConfigDto,
) -> std::result::Result<ScrobblerConfigDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let saved = s
        .core
        .save_scrobbler_config(fira_core::ScrobblerConfig {
            trakt_enabled: config.trakt_enabled,
            bangumi_enabled: config.bangumi_enabled,
            simkl_enabled: config.simkl_enabled,
            bangumi_username: config.bangumi_username,
            auto_scrobble_threshold_percent: config.auto_scrobble_threshold_percent,
        })
        .map_err(|e| e.to_string())?;
    Ok(to_scrobbler_config_dto(saved))
}


/// 查询 Trakt / Bangumi / Simkl 凭据配置状态（仅布尔值，不回传明文令牌）。
#[frb]
pub fn scrobbler_credential_status() -> std::result::Result<ScrobblerCredentialStatusDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let st = s.core.scrobbler_credential_status();
    Ok(ScrobblerCredentialStatusDto {
        has_trakt_client_id: st.has_trakt_client_id,
        has_trakt_client_secret: st.has_trakt_client_secret,
        has_trakt_access_token: st.has_trakt_access_token,
        has_bangumi_access_token: st.has_bangumi_access_token,
        has_simkl_client_id: st.has_simkl_client_id,
        has_simkl_access_token: st.has_simkl_access_token,
    })
}


/// 写入或清除 Trakt.tv 凭据（仅存入系统加密钥匙串）。
#[frb]
pub fn set_trakt_credentials(
    client_id: Option<String>,
    client_secret: Option<String>,
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_trakt_credentials(
            client_id.as_deref(),
            client_secret.as_deref(),
            access_token.as_deref(),
        )
        .map_err(|e| e.to_string())
}


/// 写入或清除 Bangumi.tv Personal Access Token（仅存入系统加密钥匙串）。
#[frb]
pub fn set_bangumi_scrobbler_token(
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_bangumi_scrobbler_token(access_token.as_deref())
        .map_err(|e| e.to_string())
}


/// 写入或清除 Simkl 凭据（仅存入系统加密钥匙串）。
#[frb]
pub fn set_simkl_credentials(
    client_id: Option<String>,
    access_token: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_simkl_credentials(client_id.as_deref(), access_token.as_deref())
        .map_err(|e| e.to_string())
}


/// 发起 Trakt.tv OAuth2 Device Code 授权流程。
#[frb]
pub fn trakt_request_device_code() -> std::result::Result<TraktDeviceCodeDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let code = s
        .runtime
        .block_on(s.core.trakt_request_device_code())
        .map_err(|e| e.to_string())?;
    Ok(TraktDeviceCodeDto {
        device_code: code.device_code,
        user_code: code.user_code,
        verification_url: code.verification_url,
        expires_in: code.expires_in,
        interval: code.interval,
    })
}


/// 轮询 Trakt.tv Device Code 授权状态（授权成功后自动加密保存令牌到钥匙串）。
#[frb]
pub fn trakt_poll_device_token(
    device_code: String,
) -> std::result::Result<TraktDevicePollDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let poll = s
        .runtime
        .block_on(s.core.trakt_poll_device_token(&device_code))
        .map_err(|e| e.to_string())?;
    let (status, authorized) = match poll {
        fira_enrich::TraktDevicePollResult::Pending => ("pending", false),
        fira_enrich::TraktDevicePollResult::SlowDown => ("slow_down", false),
        fira_enrich::TraktDevicePollResult::Authorized(_) => ("authorized", true),
        fira_enrich::TraktDevicePollResult::Expired => ("expired", false),
        fira_enrich::TraktDevicePollResult::Denied => ("denied", false),
    };
    Ok(TraktDevicePollDto {
        status: status.to_string(),
        authorized,
    })
}


/// 从 Trakt.tv 拉取观影历史并按 TMDB / IMDb ID 双向归并到本地 SQLite（自动处理过期/401 令牌轮换）。
#[frb]
pub fn trakt_sync_watched_history(
    limit: Option<u32>,
) -> std::result::Result<TraktSyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.trakt_sync_watched_history(limit.unwrap_or(100)))
        .map_err(|e| e.to_string())?;
    Ok(TraktSyncReportDto {
        pulled: report.pulled,
        matched: report.matched,
        updated: report.updated,
    })
}


/// 从 Trakt.tv 拉取 `/sync/playback` 暂停续播条目列表（自动处理令牌刷新）。
#[frb]
pub fn trakt_pull_playback_progress(
    limit: Option<u32>,
) -> std::result::Result<Vec<TraktPlaybackItemDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let items = st
        .runtime
        .block_on(st.core.trakt_pull_playback_progress(limit))
        .map_err(|e| e.to_string())?;
    Ok(items
        .into_iter()
        .map(|item| TraktPlaybackItemDto {
            id: item.id,
            progress: item.progress,
            paused_at: item.paused_at,
            title: item.ids.title,
            year: item.ids.year,
            tmdb_id: item.ids.tmdb_id,
            imdb_id: item.ids.imdb_id,
            season: item.ids.season,
            episode: item.ids.episode,
        })
        .collect())
}


/// 删除 Trakt.tv 上指定 `playback_id` 的续播记录（`DELETE /sync/playback/{id}`）。
#[frb]
pub fn trakt_delete_playback_progress(playback_id: u64) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.trakt_delete_playback_progress(playback_id))
        .map_err(|e| e.to_string())
}


/// 从 Trakt.tv 拉取 `/sync/playback` 并按 LWW 规则归并到本地 SQLite 续播进度。
#[frb]
pub fn trakt_sync_playback_progress(
    limit: Option<u32>,
) -> std::result::Result<TraktPlaybackSyncReportDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let report = st
        .runtime
        .block_on(st.core.trakt_sync_playback_progress(limit))
        .map_err(|e| e.to_string())?;
    Ok(TraktPlaybackSyncReportDto {
        pulled: report.pulled,
        matched: report.matched,
        updated: report.updated,
        skipped: report.skipped,
    })
}


/// 将条目播放进度同步上报至全部已启用的 Scrobbler 平台（`action`: `"start"` / `"pause"` / `"stop"`）。
#[frb]
pub fn scrobble_item_playback(
    item_id: i64,
    action: String,
    progress_percent: f32,
) -> std::result::Result<Vec<ScrobbleReportDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let parsed_action = match action.trim().to_ascii_lowercase().as_str() {
        "start" => fira_enrich::ScrobbleAction::Start,
        "pause" => fira_enrich::ScrobbleAction::Pause,
        "stop" => fira_enrich::ScrobbleAction::Stop,
        other => return Err(format!("invalid scrobble action: {other}")),
    };
    let reports = s
        .runtime
        .block_on(s.core.scrobble_item_playback(
            MediaItemId(item_id),
            parsed_action,
            progress_percent,
        ))
        .map_err(|e| e.to_string())?;
    Ok(reports
        .into_iter()
        .map(|r| {
            let (act, prog, watched, remote_id) = match r.outcome {
                Some(o) => (
                    Some(o.action.as_str().to_string()),
                    Some(o.progress_percent),
                    o.marked_watched,
                    o.remote_id,
                ),
                None => (None, None, false, None),
            };
            ScrobbleReportDto {
                provider: r.provider,
                action: act,
                progress_percent: prog,
                marked_watched: watched,
                remote_id,
                error: r.error,
            }
        })
        .collect())
}


fn to_iptv_playlist_dto(p: fira_core::IptvPlaylistRecord) -> IptvPlaylistDto {
    IptvPlaylistDto {
        id: p.id,
        name: p.name,
        source_url: p.source_url,
        epg_urls: p.epg_urls,
        channel_count: p.channel_count as u64,
        updated_at: p.updated_at,
    }
}


fn to_iptv_channel_dto(c: fira_core::IptvChannel) -> IptvChannelDto {
    IptvChannelDto {
        id: c.id,
        playlist_id: c.playlist_id,
        name: c.name,
        stream_url: c.stream_url,
        tvg_id: c.tvg_id,
        tvg_name: c.tvg_name,
        tvg_logo: c.tvg_logo,
        tvg_chno: c.tvg_chno,
        group_title: c.group_title,
        catchup: c.catchup,
        catchup_source: c.catchup_source,
        catchup_days: c.catchup_days,
        user_agent: c.user_agent,
        referer: c.referer,
        extra_headers: c
            .extra_headers
            .into_iter()
            .map(|(key, value)| KeyValueDto { key, value })
            .collect(),
        is_favorite: c.is_favorite,
    }
}


fn to_epg_program_dto(p: fira_core::EpgProgram) -> EpgProgramDto {
    EpgProgramDto {
        channel_id: p.channel_id,
        start_epoch_secs: p.start_epoch_secs,
        stop_epoch_secs: p.stop_epoch_secs,
        title: p.title,
        description: p.description,
        categories: p.categories,
    }
}


fn to_scrobbler_config_dto(c: fira_core::ScrobblerConfig) -> ScrobblerConfigDto {
    ScrobblerConfigDto {
        trakt_enabled: c.trakt_enabled,
        bangumi_enabled: c.bangumi_enabled,
        simkl_enabled: c.simkl_enabled,
        bangumi_username: c.bangumi_username,
        auto_scrobble_threshold_percent: c.auto_scrobble_threshold_percent,
    }
}

// ---------------------------------------------------------------------------
// v0.3.0: 媒体服务器零索引直连模式（Direct Mode：Jellyfin / Emby / Plex）
// ---------------------------------------------------------------------------


/// Direct Mode 媒体库 / 分区视图 DTO。
#[derive(Debug, Clone)]
pub struct DirectLibraryViewDto {
    pub source_id: i64,
    pub library_id: String,
    pub name: String,
    pub collection_type: String,
    pub item_count: Option<u32>,
    pub image_url: Option<String>,
}


/// Direct Mode 列表卡片条目摘要 DTO。
#[derive(Debug, Clone)]
pub struct DirectMediaItemDto {
    pub source_id: i64,
    pub remote_id: String,
    pub kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub subtitle: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub runtime_ms: u64,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub series_id: Option<String>,
    pub series_name: Option<String>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub child_count: Option<u32>,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
}


/// Direct Mode 首页三大聚合中心 DTO（Continue Watching / Next Up / Recently Added）。
#[derive(Debug, Clone)]
pub struct DirectHomeSectionsDto {
    pub continue_watching: Vec<DirectMediaItemDto>,
    pub next_up: Vec<DirectMediaItemDto>,
    pub recently_added: Vec<DirectMediaItemDto>,
}


/// Direct Mode 分页浏览 / 搜索结果 DTO。
#[derive(Debug, Clone)]
pub struct DirectBrowsePageDto {
    pub items: Vec<DirectMediaItemDto>,
    pub total_count: u32,
    pub offset: u32,
    pub limit: u32,
    pub has_more: bool,
}


/// Direct Mode 演职员 DTO。
#[derive(Debug, Clone)]
pub struct DirectPersonDto {
    pub name: String,
    pub role: Option<String>,
    pub kind: String,
    pub image_url: Option<String>,
}


/// Direct Mode 章节标记 DTO。
#[derive(Debug, Clone)]
pub struct DirectChapterDto {
    pub title: String,
    pub start_ms: u64,
    pub end_ms: Option<u64>,
}


/// Direct Mode 片头 / 片尾跳过区间 DTO。
#[derive(Debug, Clone)]
pub struct DirectIntroSegmentDto {
    pub kind: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub source: String,
}


/// Direct Mode 剧集季度与分集列表 DTO。
#[derive(Debug, Clone)]
pub struct DirectSeasonDto {
    pub remote_id: String,
    pub title: String,
    pub season_no: u32,
    pub episode_count: Option<u32>,
    pub poster_url: Option<String>,
    pub episodes: Vec<DirectMediaItemDto>,
}


/// Direct Mode 条目完整详情 DTO。
#[derive(Debug, Clone)]
pub struct DirectItemDetailDto {
    pub source_id: i64,
    pub remote_id: String,
    pub kind: String,
    pub title: String,
    pub original_title: Option<String>,
    pub year: Option<i32>,
    pub overview: Option<String>,
    pub rating: Option<f32>,
    pub genres: Vec<String>,
    pub runtime_ms: u64,
    pub position_ms: u64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub series_id: Option<String>,
    pub series_name: Option<String>,
    pub season_no: Option<u32>,
    pub episode_no: Option<u32>,
    pub container: String,
    pub file_size: u64,
    pub resolution_badge: Option<String>,
    pub hdr_badge: Option<String>,
    pub video_codec: Option<String>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub clearlogo_url: Option<String>,
    pub streams: Vec<MediaStreamDto>,
    pub cast_and_crew: Vec<DirectPersonDto>,
    pub seasons: Vec<DirectSeasonDto>,
    pub chapters: Vec<DirectChapterDto>,
    pub segments: Vec<DirectIntroSegmentDto>,
}


/// Direct Mode 零入库即时播放会话 DTO（经本机回环 Range/HLS 代理，不含原始凭据）。
#[derive(Debug, Clone)]
pub struct PlaybackSessionDto {
    pub source_id: i64,
    pub remote_id: String,
    pub item_uid: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub uri: String,
    pub via_proxy: bool,
    pub container: String,
    pub size_bytes: u64,
    pub resume_position_ms: u64,
    pub duration_ms: u64,
    pub delivery_mode: String,
    pub play_session_id: Option<String>,
    pub media_source_id: Option<String>,
    pub external_subtitles: Vec<ExternalSubtitleDto>,
    pub chapters: Vec<DirectChapterDto>,
    pub segments: Vec<DirectIntroSegmentDto>,
}


fn to_direct_media_item_dto(it: fira_core::DirectMediaItem) -> DirectMediaItemDto {
    DirectMediaItemDto {
        source_id: it.source_id.0,
        remote_id: it.remote_id,
        kind: it.kind,
        title: it.title,
        original_title: it.original_title,
        subtitle: it.subtitle,
        year: it.year,
        overview: it.overview,
        rating: it.rating,
        runtime_ms: it.runtime_ms,
        position_ms: it.position_ms,
        is_watched: it.is_watched,
        is_favorite: it.is_favorite,
        series_id: it.series_id,
        series_name: it.series_name,
        season_no: it.season_no,
        episode_no: it.episode_no,
        child_count: it.child_count,
        resolution_badge: it.resolution_badge,
        hdr_badge: it.hdr_badge,
        video_codec: it.video_codec,
        poster_url: it.poster_url,
        backdrop_url: it.backdrop_url,
    }
}


fn to_direct_chapter_dto(c: fira_core::DirectChapter) -> DirectChapterDto {
    DirectChapterDto {
        title: c.title,
        start_ms: c.start_ms,
        end_ms: c.end_ms,
    }
}


fn to_direct_segment_dto(s: fira_core::DirectIntroSegment) -> DirectIntroSegmentDto {
    DirectIntroSegmentDto {
        kind: s.kind,
        start_ms: s.start_ms,
        end_ms: s.end_ms,
        source: s.source,
    }
}


/// 列出 Jellyfin / Emby / Plex 媒体服务器上的实时媒体库 / 分区视图。
#[frb]
pub fn direct_list_libraries(
    source_id: i64,
) -> std::result::Result<Vec<DirectLibraryViewDto>, String> {
    let st = state().map_err(|e| e.to_string())?;
    let libs = st
        .runtime
        .block_on(st.core.direct_list_libraries(SourceId(source_id)))
        .map_err(|e| e.to_string())?;
    Ok(libs
        .into_iter()
        .map(|v| DirectLibraryViewDto {
            source_id: v.source_id.0,
            library_id: v.library_id,
            name: v.name,
            collection_type: v.collection_type,
            item_count: v.item_count,
            image_url: v.image_url,
        })
        .collect())
}


/// 获取媒体服务器首页实时聚合中心（Continue Watching / Next Up / Recently Added）。
#[frb]
pub fn direct_get_home_sections(
    source_id: i64,
    limit: Option<u32>,
) -> std::result::Result<DirectHomeSectionsDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let home = st
        .runtime
        .block_on(st.core.direct_get_home_sections(SourceId(source_id), limit))
        .map_err(|e| e.to_string())?;
    Ok(DirectHomeSectionsDto {
        continue_watching: home
            .continue_watching
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        next_up: home
            .next_up
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        recently_added: home
            .recently_added
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
    })
}


/// 实时分页浏览媒体库 / 合集 / 播放列表 / 季，或执行服务端搜索、排序与筛选。
#[frb]
#[allow(clippy::too_many_arguments)]
pub fn direct_browse_items(
    source_id: i64,
    library_id: Option<String>,
    parent_id: Option<String>,
    search_term: Option<String>,
    sort_by: Option<String>,
    filter: Option<String>,
    limit: Option<u32>,
    offset: Option<u32>,
) -> std::result::Result<DirectBrowsePageDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let query = fira_core::DirectBrowseQuery {
        library_id,
        parent_id,
        search_term,
        sort_by,
        filter,
        limit,
        offset,
    };
    let page = st
        .runtime
        .block_on(st.core.direct_browse_items(SourceId(source_id), query))
        .map_err(|e| e.to_string())?;
    Ok(DirectBrowsePageDto {
        items: page
            .items
            .into_iter()
            .map(to_direct_media_item_dto)
            .collect(),
        total_count: page.total_count,
        offset: page.offset,
        limit: page.limit,
        has_more: page.has_more,
    })
}


/// 实时获取远端条目的完整元数据、演职员、季/集、媒体流、章节与跳过区间。
#[frb]
pub fn direct_get_item_detail(
    source_id: i64,
    remote_id: String,
) -> std::result::Result<DirectItemDetailDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let d = st
        .runtime
        .block_on(
            st.core
                .direct_get_item_detail(SourceId(source_id), &remote_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(DirectItemDetailDto {
        source_id: d.source_id.0,
        remote_id: d.remote_id,
        kind: d.kind,
        title: d.title,
        original_title: d.original_title,
        year: d.year,
        overview: d.overview,
        rating: d.rating,
        genres: d.genres,
        runtime_ms: d.runtime_ms,
        position_ms: d.position_ms,
        is_watched: d.is_watched,
        is_favorite: d.is_favorite,
        series_id: d.series_id,
        series_name: d.series_name,
        season_no: d.season_no,
        episode_no: d.episode_no,
        container: d.container,
        file_size: d.file_size,
        resolution_badge: d.resolution_badge,
        hdr_badge: d.hdr_badge,
        video_codec: d.video_codec,
        poster_url: d.poster_url,
        backdrop_url: d.backdrop_url,
        clearlogo_url: d.clearlogo_url,
        streams: d
            .streams
            .into_iter()
            .map(|s| MediaStreamDto {
                index: s.index,
                kind: match s.kind {
                    StreamKind::Video => "video",
                    StreamKind::Audio => "audio",
                    StreamKind::Subtitle => "subtitle",
                }
                .to_string(),
                codec: s.codec,
                language: s.language,
                title: s.title,
                width: s.width,
                height: s.height,
                channels: s.channels,
                is_default: s.is_default,
                is_forced: s.is_forced,
                is_external: s.is_external,
            })
            .collect(),
        cast_and_crew: d
            .cast_and_crew
            .into_iter()
            .map(|p| DirectPersonDto {
                name: p.name,
                role: p.role,
                kind: p.kind,
                image_url: p.image_url,
            })
            .collect(),
        seasons: d
            .seasons
            .into_iter()
            .map(|s| DirectSeasonDto {
                remote_id: s.remote_id,
                title: s.title,
                season_no: s.season_no,
                episode_count: s.episode_count,
                poster_url: s.poster_url,
                episodes: s
                    .episodes
                    .into_iter()
                    .map(to_direct_media_item_dto)
                    .collect(),
            })
            .collect(),
        chapters: d.chapters.into_iter().map(to_direct_chapter_dto).collect(),
        segments: d.segments.into_iter().map(to_direct_segment_dto).collect(),
    })
}


/// 零入库即时解析远端条目的本机回环播放会话（Range 直连或 Jellyfin HLS 协商）。
#[frb]
pub fn direct_resolve_playback(
    source_id: i64,
    remote_id: String,
) -> std::result::Result<PlaybackSessionDto, String> {
    let st = state().map_err(|e| e.to_string())?;
    let s = st
        .runtime
        .block_on(
            st.core
                .direct_resolve_playback(SourceId(source_id), &remote_id),
        )
        .map_err(|e| e.to_string())?;
    Ok(PlaybackSessionDto {
        source_id: s.source_id.0,
        remote_id: s.remote_id,
        item_uid: s.item_uid,
        title: s.title,
        subtitle: s.subtitle,
        uri: s.uri,
        via_proxy: s.via_proxy,
        container: s.container,
        size_bytes: s.size_bytes,
        resume_position_ms: s.resume_position_ms,
        duration_ms: s.duration_ms,
        delivery_mode: s.delivery_mode,
        play_session_id: s.play_session_id,
        media_source_id: s.media_source_id,
        external_subtitles: s
            .external_subtitles
            .into_iter()
            .map(|sub| ExternalSubtitleDto {
                title: sub.title,
                language: sub.language,
                format: sub.format,
                uri: sub.uri,
            })
            .collect(),
        chapters: s.chapters.into_iter().map(to_direct_chapter_dto).collect(),
        segments: s.segments.into_iter().map(to_direct_segment_dto).collect(),
    })
}


/// 实时回写 Direct Mode 播放进度（播放中 / 暂停 / 停止）。
#[frb]
pub fn direct_report_progress(
    source_id: i64,
    remote_id: String,
    position_ms: i64,
    duration_ms: i64,
    is_paused: bool,
    is_stopped: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(st.core.direct_report_progress(
            SourceId(source_id),
            &remote_id,
            position_ms,
            duration_ms,
            is_paused,
            is_stopped,
        ))
        .map_err(|e| e.to_string())
}


/// 实时切换远端条目的已看 / 未看状态。
#[frb]
pub fn direct_set_watched(
    source_id: i64,
    remote_id: String,
    watched: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .direct_set_watched(SourceId(source_id), &remote_id, watched),
        )
        .map_err(|e| e.to_string())
}


/// 实时切换远端条目的收藏状态。
#[frb]
pub fn direct_set_favorite(
    source_id: i64,
    remote_id: String,
    favorite: bool,
) -> std::result::Result<(), String> {
    let st = state().map_err(|e| e.to_string())?;
    st.runtime
        .block_on(
            st.core
                .direct_set_favorite(SourceId(source_id), &remote_id, favorite),
        )
        .map_err(|e| e.to_string())
}

// =============================================================================
// Official NSFW Metadata Plugin (Default-OFF, Peach-Mitao + MHTI)
// =============================================================================

