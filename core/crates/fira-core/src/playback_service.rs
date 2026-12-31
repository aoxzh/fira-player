// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Playback target resolution, explicit [`DeliveryContext`] tracking, quality renegotiation,
//! watch progress persistence, and live sidecar subtitle discovery on [`FiraCore`].

use crate::network::has_remote_address;
use crate::source_service::{is_media_server, join_local_path};
use crate::{
    bluray, compute_resume_position_ms, current_unix_ms, media_server, FiraCore, REMOTE_OP_TIMEOUT,
    SETTING_ACTIVE_PROFILE_ID,
};
use fira_library::{
    compute_is_watched, pick_best_version_for_network, MediaItemDetail, OfflineStatus,
    SaveProfileProgressInput, SourceRecord, DEFAULT_OWNER_PROFILE_UID,
};
use fira_types::{
    ErrorCode, ExternalSubtitleTarget, FiraError, MediaItemId, MediaStreamInfo, PlaybackTarget,
    Result, SourceConfig, SourceId, SourceKind, WatchProgress,
};
use fira_vfs::{Vfs, VfsPath};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

/// Provenance of a [`DeliveryContext`] / [`PlaybackStreamInfo`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DeliveryContextOrigin {
    /// Recorded explicitly when [`FiraCore`] resolved or renegotiated a playback session.
    #[default]
    ExplicitSession,
    /// Synthesized via legacy URI-shape heuristics because no registered session matched the URI.
    LegacyUriFallback,
}

/// Explicit playback delivery context carried alongside [`PlaybackStreamInfo`].
///
/// Distinguishes registered playback session metadata (`delivery_mode`, `source_kind`,
/// `play_session_id`, `media_source_id`, `can_transcode`) from legacy URI-based inference so
/// callers never mistake guessed metadata for a verified session.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct DeliveryContext {
    /// Provenance of this context (`explicit_session` vs `legacy_uri_fallback`).
    #[serde(default)]
    pub origin: DeliveryContextOrigin,
    /// Effective transport mode: `direct_play` / `hls_transcode` / `local_file` / `proxy_stream`.
    pub delivery_mode: String,
    /// Canonical source kind (`jellyfin` / `emby` / `plex` / `local` / `offline` / `smb` / `webdav` / ...).
    pub source_kind: String,
    /// Whether playback is routed through the local loopback stream proxy.
    #[serde(default)]
    pub via_proxy: bool,
    /// Whether server-side transcoding / quality renegotiation is supported.
    #[serde(default)]
    pub can_transcode: bool,
    /// Active media-server play session ID when applicable.
    #[serde(default)]
    pub play_session_id: Option<String>,
    /// Active media-server media source ID when applicable.
    #[serde(default)]
    pub media_source_id: Option<String>,
}

impl DeliveryContext {
    /// Returns `true` when this context comes from an explicitly registered playback session.
    pub fn is_explicit(&self) -> bool {
        self.origin == DeliveryContextOrigin::ExplicitSession
    }

    /// Returns `true` when this context was synthesized via legacy URI heuristics.
    pub fn is_legacy_inferred(&self) -> bool {
        self.origin == DeliveryContextOrigin::LegacyUriFallback
    }
}

/// 播放流运行时元数据与转码能力信息（供播放器画质抽屉与播放信息面板展示）。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PlaybackStreamInfo {
    /// 当前生效的播放地址（本地路径或 `127.0.0.1` 回环代理 URL）。
    pub uri: String,
    /// 当前源是否支持服务端转码/画质切换（仅 Jellyfin / Emby 为 `true`）。
    pub transcodable: bool,
    /// 传输方式：`direct_play` / `hls_transcode` / `local_file` / `proxy_stream`。
    pub delivery_mode: String,
    /// 媒体源类型标识（如 `jellyfin` / `emby` / `plex` / `local` / `offline` / `smb` / `webdav`）。
    pub source_kind: String,
    /// 当前容器或流格式（如 `mkv` / `m3u8` / `mp4`）。
    pub container: String,
    /// 当前播放版本/文件标签（可选）。
    pub version_label: Option<String>,
    /// 原始片源码率（bps，可选）。
    pub source_bitrate_bps: Option<u64>,
    /// 请求的目标最大码率上限（bps；`None` 表示原画/不限码率）。
    pub requested_bitrate_bps: Option<u64>,
    /// 实际协商或估算的流码率（bps，可选）。
    pub actual_bitrate_bps: Option<u64>,
    /// 请求的目标最大分辨率高度（像素；`None` 表示原画）。
    pub requested_max_height: Option<u32>,
    /// 媒体服务器播放会话 ID（可选）。
    pub play_session_id: Option<String>,
    /// 媒体服务器源 ID（可选）。
    pub media_source_id: Option<String>,
    /// 是否由旧版 URI 形态启发式推断生成（显式注册会话恒为 `false`）。
    #[serde(default)]
    pub is_legacy_uri_inferred: bool,
    /// 结构化交付上下文，显式区分已注册播放会话与旧版 URI 推断回退。
    #[serde(default)]
    pub delivery_context: Option<DeliveryContext>,
}

impl PlaybackStreamInfo {
    /// Returns `true` when this stream info comes from an explicitly registered playback session.
    pub fn is_explicit_session(&self) -> bool {
        !self.is_legacy_uri_inferred
    }

    /// Returns the structured [`DeliveryContext`], synthesizing one consistent with this struct's
    /// fields if an older serialized payload omitted `delivery_context`.
    pub fn effective_delivery_context(&self) -> DeliveryContext {
        if let Some(ref ctx) = self.delivery_context {
            return ctx.clone();
        }
        DeliveryContext {
            origin: if self.is_legacy_uri_inferred {
                DeliveryContextOrigin::LegacyUriFallback
            } else {
                DeliveryContextOrigin::ExplicitSession
            },
            delivery_mode: self.delivery_mode.clone(),
            source_kind: self.source_kind.clone(),
            via_proxy: is_loopback_uri(&self.uri)
                || matches!(
                    self.delivery_mode.as_str(),
                    "proxy_stream" | "hls_transcode"
                ),
            can_transcode: self.transcodable,
            play_session_id: self.play_session_id.clone(),
            media_source_id: self.media_source_id.clone(),
        }
    }

    /// Normalize and attach an explicit [`DeliveryContext`] for a newly resolved or renegotiated session,
    /// ensuring `is_legacy_uri_inferred == false` and never emitting a misleading `"unknown"` source kind.
    pub(crate) fn with_explicit_delivery_context(mut self) -> Self {
        self.is_legacy_uri_inferred = false;
        let kind_trimmed = self.source_kind.trim();
        if kind_trimmed.is_empty() || kind_trimmed.eq_ignore_ascii_case("unknown") {
            self.source_kind = if self.delivery_mode == "local_file" {
                "local".to_string()
            } else {
                "remote".to_string()
            };
        }
        let via_proxy = is_loopback_uri(&self.uri)
            || matches!(
                self.delivery_mode.as_str(),
                "proxy_stream" | "hls_transcode"
            );
        self.delivery_context = Some(DeliveryContext {
            origin: DeliveryContextOrigin::ExplicitSession,
            delivery_mode: self.delivery_mode.clone(),
            source_kind: self.source_kind.clone(),
            via_proxy,
            can_transcode: self.transcodable,
            play_session_id: self.play_session_id.clone(),
            media_source_id: self.media_source_id.clone(),
        });
        self
    }
}

/// 播放器画质/转码重新协商请求载荷。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct PlaybackQualityRequest {
    /// 当前或初始播放地址（`PlaybackTarget.uri` 或上次重新协商返回的 `uri`）。
    pub uri: String,
    /// 目标最大码率（bps；`None` 表示恢复原画）。
    #[serde(default)]
    pub max_bitrate_bps: Option<u64>,
    /// 目标最大高度（像素，如 `720`；`None` 表示不限高度）。
    #[serde(default)]
    pub max_height: Option<u32>,
}

#[derive(Debug, Clone)]
pub(crate) struct TranscodeOrigin {
    pub(crate) source_id: SourceId,
    pub(crate) remote_id: String,
    pub(crate) file_size: u64,
    pub(crate) original_container: String,
    pub(crate) version_label: Option<String>,
    pub(crate) source_bitrate_bps: Option<u64>,
}

#[derive(Debug, Clone)]
pub(crate) struct PlaybackStreamRecord {
    pub(crate) info: PlaybackStreamInfo,
    pub(crate) origin: Option<TranscodeOrigin>,
    pub(crate) recorded_at_ms: i64,
}

const MAX_PLAYBACK_STREAM_RECORDS: usize = 64;

pub(crate) fn normalize_playback_stream_key(uri: &str) -> String {
    let trimmed = uri.trim();
    if let Ok(mut parsed) = reqwest::Url::parse(trimmed) {
        if matches!(parsed.scheme(), "http" | "https")
            && matches!(parsed.host_str(), Some("127.0.0.1" | "localhost"))
        {
            parsed.set_query(None);
            parsed.set_fragment(None);
            return parsed.to_string();
        }
    }
    trimmed.to_string()
}

pub(crate) fn is_loopback_uri(uri: &str) -> bool {
    reqwest::Url::parse(uri.trim())
        .ok()
        .is_some_and(|u| matches!(u.host_str(), Some("127.0.0.1" | "localhost")))
}

fn infer_legacy_playback_stream_info(uri: &str) -> PlaybackStreamInfo {
    let trimmed = uri.trim();
    let is_http = trimmed.starts_with("http://") || trimmed.starts_with("https://");
    let is_loopback = is_loopback_uri(trimmed);
    let delivery_mode = if is_loopback {
        "proxy_stream"
    } else if is_http {
        "direct_play"
    } else {
        "local_file"
    };
    let source_kind = if is_http { "unknown" } else { "local" };
    let container = trimmed
        .split('?')
        .next()
        .unwrap_or(trimmed)
        .rsplit(['/', '\\'])
        .next()
        .and_then(|name| name.rsplit_once('.'))
        .map(|(_, ext)| ext.to_ascii_lowercase())
        .unwrap_or_default();
    let version_label = trimmed
        .split('?')
        .next()
        .unwrap_or(trimmed)
        .rsplit(['/', '\\'])
        .next()
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let delivery_context = DeliveryContext {
        origin: DeliveryContextOrigin::LegacyUriFallback,
        delivery_mode: delivery_mode.to_string(),
        source_kind: source_kind.to_string(),
        via_proxy: is_loopback,
        can_transcode: false,
        play_session_id: None,
        media_source_id: None,
    };
    PlaybackStreamInfo {
        uri: trimmed.to_string(),
        transcodable: false,
        delivery_mode: delivery_mode.to_string(),
        source_kind: source_kind.to_string(),
        container,
        version_label,
        source_bitrate_bps: None,
        requested_bitrate_bps: None,
        actual_bitrate_bps: None,
        requested_max_height: None,
        play_session_id: None,
        media_source_id: None,
        is_legacy_uri_inferred: true,
        delivery_context: Some(delivery_context),
    }
}

impl FiraCore {
    pub(crate) fn record_playback_stream(
        &self,
        info: PlaybackStreamInfo,
        origin: Option<TranscodeOrigin>,
    ) {
        let info = info.with_explicit_delivery_context();
        let key = normalize_playback_stream_key(&info.uri);
        if let Ok(mut map) = self.playback_streams.write() {
            if map.len() >= MAX_PLAYBACK_STREAM_RECORDS && !map.contains_key(&key) {
                if let Some(oldest_key) = map
                    .iter()
                    .min_by_key(|(_, rec)| rec.recorded_at_ms)
                    .map(|(k, _)| k.clone())
                {
                    map.remove(&oldest_key);
                }
            }
            map.insert(
                key,
                PlaybackStreamRecord {
                    info,
                    origin,
                    recorded_at_ms: current_unix_ms(),
                },
            );
        }
    }

    /// 严格按已注册播放会话查找传输元数据（未注册时返回 `None`，绝不做 URI 启发式猜测）。
    pub fn lookup_registered_playback_stream_info(&self, uri: &str) -> Option<PlaybackStreamInfo> {
        let key = normalize_playback_stream_key(uri);
        self.playback_streams
            .read()
            .ok()
            .and_then(|map| map.get(&key).map(|rec| rec.info.clone()))
    }

    /// 查询指定播放 URI 的显式 [`DeliveryContext`]（若无已注册会话则返回明确标记为 `LegacyUriFallback` 的回退上下文）。
    pub fn get_playback_delivery_context(&self, uri: &str) -> DeliveryContext {
        self.get_playback_stream_info(uri)
            .effective_delivery_context()
    }

    /// 查询指定播放 URI 的传输模式、转码能力与码率元数据。
    ///
    /// 优先返回显式注册的播放会话元数据（`is_legacy_uri_inferred = false`）；
    /// 仅当不存在匹配会话时回退至旧版 URI 形态推断（显式标记 `is_legacy_uri_inferred = true`
    /// 与 `DeliveryContextOrigin::LegacyUriFallback`）。
    pub fn get_playback_stream_info(&self, uri: &str) -> PlaybackStreamInfo {
        if let Some(info) = self.lookup_registered_playback_stream_info(uri) {
            return info;
        }
        infer_legacy_playback_stream_info(uri)
    }

    /// 若指定回环 URI 对应一条已记录的 Jellyfin/Emby 转码或播放会话，后台上报停止并回收服务端 `ActiveEncodings`。
    pub(crate) fn spawn_stop_transcode_session_for_uri(&self, uri: &str, position_ms: Option<u64>) {
        let key = normalize_playback_stream_key(uri);
        let removed = self
            .playback_streams
            .write()
            .ok()
            .and_then(|mut map| map.remove(&key));
        let Some(rec) = removed else {
            return;
        };
        let Some(origin) = rec.origin else {
            return;
        };
        if rec.info.delivery_mode != "hls_transcode" && rec.info.play_session_id.is_none() {
            return;
        }
        let library = self.library.clone();
        let credentials = self.credentials.clone();
        let is_away = self.is_network_away();
        let play_session_id = rec.info.play_session_id;
        let media_source_id = rec.info.media_source_id;
        tokio::spawn(async move {
            let Ok(source) = library.get_source(origin.source_id).await else {
                return;
            };
            if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                return;
            }
            let Ok(base_url) = media_server::server_base_url_for_network(&source.config, is_away)
            else {
                return;
            };
            let token = source
                .config
                .credential_ref
                .as_deref()
                .and_then(|k| credentials.as_ref().and_then(|c| c.get(k)))
                .filter(|t| !t.trim().is_empty());
            let Some(token) = token else {
                return;
            };
            let device_id = library.local_device_id().await.unwrap_or_default();
            let _ = media_server::jellyfin_stop_transcode_session_with_tls(
                source.config.kind,
                &base_url,
                &token,
                &device_id,
                Some(&origin.remote_id),
                media_source_id.as_deref(),
                play_session_id.as_deref(),
                position_ms,
                source.config.allow_insecure_tls(),
            )
            .await;
        });
    }

    /// 为支持服务端转码的媒体服务器流（Jellyfin / Emby）重新协商画质与码率并签发新回环代理地址。
    pub async fn renegotiate_playback_quality(
        &self,
        req: PlaybackQualityRequest,
    ) -> Result<PlaybackStreamInfo> {
        let key = normalize_playback_stream_key(&req.uri);
        let record = self
            .playback_streams
            .read()
            .ok()
            .and_then(|map| map.get(&key).cloned())
            .ok_or_else(|| {
                FiraError::unsupported("playback stream does not support server-side transcoding")
            })?;
        let origin = record
            .origin
            .clone()
            .filter(|_| record.info.transcodable)
            .ok_or_else(|| {
                FiraError::unsupported("playback stream does not support server-side transcoding")
            })?;

        let source = self.library.get_source(origin.source_id).await?;
        if !matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
            return Err(FiraError::unsupported(
                "only Jellyfin and Emby sources support server-side transcode re-negotiation",
            ));
        }

        let base_url =
            media_server::server_base_url_for_network(&source.config, self.is_network_away())?;
        let token = self
            .resolve_password(&source.config, None)
            .filter(|t| !t.trim().is_empty())
            .ok_or_else(|| FiraError::new(ErrorCode::Auth, "missing media server credential"))?;
        let insecure_tls = source.config.allow_insecure_tls();
        let device_id = self.library.local_device_id().await.unwrap_or_default();

        let old_was_transcode =
            record.info.delivery_mode == "hls_transcode" || record.info.play_session_id.is_some();

        let requested_bitrate = req.max_bitrate_bps.filter(|&b| b > 0);
        let requested_height = req.max_height.filter(|&h| h > 0);
        let want_transcode = requested_bitrate.is_some() || requested_height.is_some();

        let negotiated = media_server::jellyfin_negotiate_playback_stream_with_device_and_tls(
            source.config.kind,
            &base_url,
            &token,
            &device_id,
            &origin.remote_id,
            requested_bitrate,
            requested_height,
            !want_transcode,
            insecure_tls,
        )
        .await?;

        let is_hls = negotiated.mode == media_server::StreamDeliveryMode::HlsTranscode;
        if want_transcode && !is_hls {
            return Err(FiraError::unsupported(
                "media server did not return a transcode stream for the requested quality",
            ));
        }

        let eff_container = if negotiated.container.trim().is_empty() {
            if is_hls {
                "m3u8".to_string()
            } else if origin.original_container.trim().is_empty() {
                "mkv".to_string()
            } else {
                origin.original_container.clone()
            }
        } else {
            negotiated.container.clone()
        };

        let new_uri = if is_hls {
            self.proxy
                .register_upstream_hls_with_tls(negotiated.url, negotiated.headers, insecure_tls)
                .await?
        } else {
            let cache_key = (origin.file_size > 0).then(|| {
                format!(
                    "srv:s{}:{}:{}:{}",
                    origin.source_id.0,
                    origin.remote_id,
                    negotiated.media_source_id.as_deref().unwrap_or(""),
                    origin.file_size
                )
            });
            self.proxy
                .register_upstream_video_with_tls_cached(
                    negotiated.url,
                    negotiated.headers,
                    (origin.file_size > 0).then_some(origin.file_size),
                    Some(format!("video.{eff_container}")),
                    insecure_tls,
                    cache_key,
                )
                .await?
        };

        let source_bitrate_bps = if !is_hls {
            negotiated.bitrate_bps.or(origin.source_bitrate_bps)
        } else {
            origin.source_bitrate_bps
        };
        let actual_bitrate_bps = negotiated.bitrate_bps.or(source_bitrate_bps);
        let info = PlaybackStreamInfo {
            uri: new_uri,
            transcodable: true,
            delivery_mode: if is_hls {
                "hls_transcode".to_string()
            } else {
                "direct_play".to_string()
            },
            source_kind: source.config.kind.as_str().to_string(),
            container: eff_container,
            version_label: origin.version_label.clone(),
            source_bitrate_bps,
            requested_bitrate_bps: requested_bitrate,
            actual_bitrate_bps,
            requested_max_height: requested_height,
            play_session_id: negotiated.play_session_id.clone(),
            media_source_id: negotiated.media_source_id.clone(),
            is_legacy_uri_inferred: false,
            delivery_context: None,
        }
        .with_explicit_delivery_context();
        let new_key = normalize_playback_stream_key(&info.uri);
        self.record_playback_stream(info.clone(), Some(origin.clone()));

        // Only release the old proxy token, stop the old server transcode session, and remove
        // the old `playback_streams` entry AFTER replacement negotiation & registration succeeded.
        if old_was_transcode {
            let same_session = record.info.play_session_id.is_some()
                && record.info.play_session_id == info.play_session_id;
            if !same_session {
                let _ = media_server::jellyfin_stop_transcode_session_with_tls(
                    source.config.kind,
                    &base_url,
                    &token,
                    &device_id,
                    Some(&origin.remote_id),
                    record.info.media_source_id.as_deref(),
                    record.info.play_session_id.as_deref(),
                    None,
                    insecure_tls,
                )
                .await;
            }
            if new_key != key {
                let _ = self.proxy.release_stream_url(&req.uri);
                if let Ok(mut map) = self.playback_streams.write() {
                    map.remove(&key);
                }
            }
        }

        if is_hls || info.play_session_id.is_some() {
            let kind = source.config.kind;
            let bg_base = base_url.clone();
            let bg_token = token.clone();
            let bg_dev = device_id.clone();
            let bg_remote = origin.remote_id.clone();
            let bg_msid = negotiated.media_source_id;
            let bg_psid = negotiated.play_session_id;
            tokio::spawn(async move {
                let _ = media_server::jellyfin_report_playing_start_with_tls(
                    kind,
                    &bg_base,
                    &bg_token,
                    &bg_dev,
                    &bg_remote,
                    bg_msid.as_deref(),
                    bg_psid.as_deref(),
                    0,
                    is_hls,
                    insecure_tls,
                )
                .await;
            });
        }
        Ok(info)
    }

    /// 直接解析已保存媒体源内任意视频文件的播放目标（免扫库即时串流）：
    /// - 本地源直传绝对路径；
    /// - 网络源注册到 `127.0.0.1` 回环 Range 代理，返回 `item_id = MediaItemId(0)` 与
    ///   `item_uid = "remote:<source_id>:<rel_path>"`；
    /// - `.mpls` / `.bdmv` 自动解析为无缝 `.m2ts` / `Concat` 回环流；`.iso` 返回明确提示。
    pub async fn resolve_remote_file_playback(
        &self,
        source_id: SourceId,
        rel_path: &str,
    ) -> Result<PlaybackTarget> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "only filesystem sources support direct file playback",
            ));
        }
        let vpath = VfsPath::parse(rel_path)
            .filter(|p| !p.is_root())
            .ok_or_else(|| FiraError::invalid("invalid remote file path"))?;

        let empty_seen = std::collections::HashSet::new();

        if bluray::is_disc_iso_path(vpath.as_str()) {
            if source.config.kind == SourceKind::Local {
                let base = source
                    .config
                    .addresses
                    .first()
                    .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
                let local_path = join_local_path(base, vpath.as_str());
                let size_bytes = std::fs::metadata(&local_path).map(|m| m.len()).unwrap_or(0);
                let title = vpath
                    .file_name()
                    .unwrap_or("Blu-ray ISO")
                    .rsplit_once('.')
                    .map(|(stem, _)| stem)
                    .unwrap_or("Blu-ray ISO")
                    .to_string();
                let external_subtitles = self
                    .discover_live_sidecar_subtitles(
                        &source.config,
                        None,
                        vpath.as_str(),
                        &empty_seen,
                    )
                    .await;
                self.record_playback_stream(
                    PlaybackStreamInfo {
                        uri: local_path.clone(),
                        transcodable: false,
                        delivery_mode: "local_file".to_string(),
                        source_kind: "local".to_string(),
                        container: "iso".to_string(),
                        version_label: Some(title.clone()),
                        source_bitrate_bps: None,
                        requested_bitrate_bps: None,
                        actual_bitrate_bps: None,
                        requested_max_height: None,
                        play_session_id: None,
                        media_source_id: None,
                        is_legacy_uri_inferred: false,
                        delivery_context: None,
                    },
                    None,
                );
                return Ok(PlaybackTarget {
                    item_id: MediaItemId(0),
                    item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
                    title,
                    subtitle: Some("Blu-ray / DVD ISO Disc Menu".to_string()),
                    uri: local_path,
                    via_proxy: false,
                    container: "iso".to_string(),
                    size_bytes,
                    resume_position_ms: 0,
                    duration_ms: 0,
                    dolby_vision_profile: None,
                    dolby_vision_compat_id: None,
                    external_subtitles,
                });
            }
            let fallback_title = vpath
                .file_name()
                .unwrap_or("Blu-ray ISO")
                .rsplit_once('.')
                .map(|(stem, _)| stem)
                .filter(|s| !s.is_empty())
                .unwrap_or("Blu-ray ISO")
                .to_string();
            let remote_vfs = self.vfs_for_playback(&source.config).ok();
            let external_subtitles = self
                .discover_live_sidecar_subtitles(
                    &source.config,
                    remote_vfs,
                    vpath.as_str(),
                    &empty_seen,
                )
                .await;
            return self
                .resolve_remote_iso_playback_target(
                    source_id,
                    vpath.as_str(),
                    MediaItemId(0),
                    format!("remote:{}:{}", source_id.0, vpath.as_str()),
                    fallback_title,
                    0,
                    0,
                    None,
                    None,
                    external_subtitles,
                )
                .await;
        }
        if bluray::is_bdmv_descriptor_path(vpath.as_str()) {
            let playlist_id = bluray::parse_mpls_playlist_id(vpath.as_str());
            let plan = self
                .resolve_bluray_playlist_source(source_id, vpath.as_str(), playlist_id)
                .await?;
            let remote_vfs = if source.config.kind == SourceKind::Local {
                None
            } else {
                self.vfs_for_playback(&source.config).ok()
            };
            let external_subtitles = self
                .discover_live_sidecar_subtitles(
                    &source.config,
                    remote_vfs,
                    vpath.as_str(),
                    &empty_seen,
                )
                .await;
            self.record_playback_stream(
                PlaybackStreamInfo {
                    uri: plan.playable_uri.clone(),
                    transcodable: false,
                    delivery_mode: if plan.via_proxy {
                        "proxy_stream".to_string()
                    } else {
                        "local_file".to_string()
                    },
                    source_kind: source.config.kind.as_str().to_string(),
                    container: "m2ts".to_string(),
                    version_label: Some(plan.playlist_name.clone()),
                    source_bitrate_bps: None,
                    requested_bitrate_bps: None,
                    actual_bitrate_bps: None,
                    requested_max_height: None,
                    play_session_id: None,
                    media_source_id: None,
                    is_legacy_uri_inferred: false,
                    delivery_context: None,
                },
                None,
            );
            return Ok(PlaybackTarget {
                item_id: MediaItemId(0),
                item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
                title: plan
                    .disc_title
                    .unwrap_or_else(|| plan.playlist_name.clone()),
                subtitle: Some(plan.playlist_name),
                uri: plan.playable_uri,
                via_proxy: plan.via_proxy,
                container: "m2ts".to_string(),
                size_bytes: 0,
                resume_position_ms: 0,
                duration_ms: plan.duration_ms,
                dolby_vision_profile: None,
                dolby_vision_compat_id: None,
                external_subtitles,
            });
        }

        let (uri, via_proxy, size_bytes, remote_vfs) = if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = join_local_path(base, vpath.as_str());
            let size = std::fs::metadata(&full).map(|m| m.len()).unwrap_or(0);
            (full, false, size, None)
        } else {
            let vfs = self.vfs_for_playback(&source.config)?;
            let meta = tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.stat(&vpath))
                .await
                .map_err(|_| FiraError::new(ErrorCode::Network, "remote file stat timed out"))??;
            let cache_key = (meta.size > 0).then(|| {
                format!(
                    "vfs:s{}:{}:{}:{}",
                    source_id.0,
                    vpath.as_str(),
                    meta.size,
                    meta.mtime_ms
                )
            });
            let url = self
                .proxy
                .register_video_cached(vfs.clone(), vpath.clone(), Some(meta.size), cache_key)
                .await?;
            (url, true, meta.size, Some(vfs))
        };

        let external_subtitles = self
            .discover_live_sidecar_subtitles(
                &source.config,
                remote_vfs,
                vpath.as_str(),
                &empty_seen,
            )
            .await;

        let file_name = vpath.file_name().unwrap_or(vpath.as_str());
        let title = file_name
            .rsplit_once('.')
            .map(|(stem, _)| stem)
            .filter(|s| !s.is_empty())
            .unwrap_or(file_name)
            .to_string();
        let container = vpath
            .extension()
            .map(str::to_ascii_lowercase)
            .unwrap_or_default();

        self.record_playback_stream(
            PlaybackStreamInfo {
                uri: uri.clone(),
                transcodable: false,
                delivery_mode: if via_proxy {
                    "proxy_stream".to_string()
                } else {
                    "local_file".to_string()
                },
                source_kind: source.config.kind.as_str().to_string(),
                container: container.clone(),
                version_label: Some(file_name.to_string()),
                source_bitrate_bps: None,
                requested_bitrate_bps: None,
                actual_bitrate_bps: None,
                requested_max_height: None,
                play_session_id: None,
                media_source_id: None,
                is_legacy_uri_inferred: false,
                delivery_context: None,
            },
            None,
        );
        Ok(PlaybackTarget {
            item_id: MediaItemId(0),
            item_uid: format!("remote:{}:{}", source_id.0, vpath.as_str()),
            title,
            subtitle: Some(source.config.name),
            uri,
            via_proxy,
            container,
            size_bytes,
            resume_position_ms: 0,
            duration_ms: 0,
            dolby_vision_profile: None,
            dolby_vision_compat_id: None,
            external_subtitles,
        })
    }

    /// 解析单个影视条目的播放地址与外挂字幕：
    /// - 本机 `Local` 源直传绝对路径（零 HTTP 开销）；
    /// - `SMB / WebDAV / NFS / SFTP` 网络源签发 `127.0.0.1` 回环 HTTP Range 代理 URL（凭据隔离 + 预读缓冲）；
    /// - `Jellyfin / Emby / Plex` 由回环代理在服务端注入认证头并转发 Range。
    pub async fn resolve_playback(&self, item_id: MediaItemId) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, None, true).await
    }

    /// 按指定家庭档案解析播放目标（遵守内容分级门禁，并读取该档案的独立续播位置与已看归零规则）。
    pub async fn resolve_playback_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, Some(profile_id), true)
            .await
    }

    async fn resolve_playback_bundle(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
        prefer_offline_cache: bool,
    ) -> Result<PlaybackTarget> {
        let bundle = self
            .library
            .load_playback_resolution_bundle(
                item_id,
                profile_id,
                SETTING_ACTIVE_PROFILE_ID,
                prefer_offline_cache,
            )
            .await?;

        let detail = bundle.detail;
        // 优先命中本地已完成的离线缓存文件（断网也能直接本地播放）
        if prefer_offline_cache {
            if let Some(cached) = bundle.offline_download {
                if cached.status == OfflineStatus::Completed
                    && !cached.local_path.is_empty()
                    && Path::new(&cached.local_path).exists()
                {
                    let size_bytes = std::fs::metadata(&cached.local_path)
                        .map(|m| m.len())
                        .unwrap_or(cached.bytes_done);
                    let bundled_subs = self.list_offline_bundled_subtitles(detail.summary.id);
                    let (offline_dv_profile, offline_dv_compat_id) = cached
                        .file_id
                        .and_then(|fid| bundle.versions.iter().find(|v| v.file_id == fid))
                        .map(|v| (v.dv_profile, v.dv_compat_id))
                        .unwrap_or((detail.dv_profile, detail.dv_compat_id));
                    self.record_playback_stream(
                        PlaybackStreamInfo {
                            uri: cached.local_path.clone(),
                            transcodable: false,
                            delivery_mode: "local_file".to_string(),
                            source_kind: "offline".to_string(),
                            container: cached.container.clone(),
                            version_label: Some(detail.summary.title.clone()),
                            source_bitrate_bps: None,
                            requested_bitrate_bps: None,
                            actual_bitrate_bps: None,
                            requested_max_height: None,
                            play_session_id: None,
                            media_source_id: None,
                            is_legacy_uri_inferred: false,
                            delivery_context: None,
                        },
                        None,
                    );
                    return Ok(PlaybackTarget {
                        item_id: detail.summary.id,
                        item_uid: detail.summary.uid.0,
                        title: detail.summary.title,
                        subtitle: detail.summary.original_title,
                        uri: cached.local_path,
                        via_proxy: false,
                        container: cached.container,
                        size_bytes,
                        resume_position_ms: compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        duration_ms: detail.summary.duration_ms,
                        dolby_vision_profile: offline_dv_profile,
                        dolby_vision_compat_id: offline_dv_compat_id,
                        external_subtitles: bundled_subs,
                    });
                }
            }
        }

        // 多版本聚合与网络感知选路（SRC-09 / SRC-10）：
        // 结合 Home/Away 状态、多地址远端可达性与本机磁盘文件可用性，动态选出最佳播放版本。
        let versions = bundle.versions;
        let sources = bundle.sources;
        if !versions.is_empty() {
            let is_away = self.is_network_away();
            if let Some(chosen) = pick_best_version_for_network(
                &versions,
                is_away,
                |sid| {
                    sources
                        .get(&sid)
                        .is_some_and(|rec| has_remote_address(&rec.config.addresses))
                },
                |entry| {
                    sources
                        .get(&entry.source_id)
                        .and_then(|rec| rec.config.addresses.first())
                        .is_some_and(|base| Path::new(&join_local_path(base, &entry.path)).exists())
                },
            )
            .cloned()
            {
                let streams = if bundle.primary_file_id == Some(chosen.file_id) {
                    detail.streams.clone()
                } else {
                    self.library.list_file_streams(chosen.file_id).await?
                };
                let preloaded_source = sources.get(&chosen.source_id).cloned();
                return self
                    .resolve_playback_with_selected_file_and_source(
                        detail,
                        chosen.source_id,
                        preloaded_source,
                        chosen.path,
                        chosen.size_bytes,
                        chosen.container,
                        chosen.dv_profile,
                        chosen.dv_compat_id,
                        streams,
                    )
                    .await;
            }
        }

        let source_id = detail
            .source_id
            .ok_or_else(|| FiraError::not_found("media item has no linked source file"))?;
        let rel_path = detail
            .file_path
            .clone()
            .ok_or_else(|| FiraError::not_found("media item has no file path"))?;
        let file_size = detail.file_size;
        let container = detail.container.clone();
        let dv_profile = detail.dv_profile;
        let dv_compat_id = detail.dv_compat_id;
        let streams = detail.streams.clone();
        let preloaded_source = sources.get(&source_id).cloned();
        self.resolve_playback_with_selected_file_and_source(
            detail,
            source_id,
            preloaded_source,
            rel_path,
            file_size,
            container,
            dv_profile,
            dv_compat_id,
            streams,
        )
        .await
    }

    /// 为指定影视条目的特定文件版本（`file_id`）解析播放目标（`SRC-09` 手动切换版本）。
    pub async fn resolve_playback_for_file(
        &self,
        item_id: MediaItemId,
        file_id: i64,
    ) -> Result<PlaybackTarget> {
        let active = self.get_active_profile().await?;
        self.resolve_playback_for_file_and_profile(item_id, file_id, active.id)
            .await
    }

    /// 按指定家庭档案为特定文件版本（`file_id`）解析播放目标。
    pub async fn resolve_playback_for_file_and_profile(
        &self,
        item_id: MediaItemId,
        file_id: i64,
        profile_id: i64,
    ) -> Result<PlaybackTarget> {
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile_id)
            .await?;
        let versions = self
            .library
            .list_item_versions_for_profile(detail.summary.id, Some(profile_id))
            .await?;
        let chosen = versions
            .into_iter()
            .find(|v| v.file_id == file_id)
            .ok_or_else(|| {
                FiraError::not_found(format!(
                    "version file {file_id} not found for media item {item_id}"
                ))
            })?;
        let streams = self.library.list_file_streams(chosen.file_id).await?;
        self.resolve_playback_with_selected_file(
            detail,
            chosen.source_id,
            chosen.path,
            chosen.size_bytes,
            chosen.container,
            chosen.dv_profile,
            chosen.dv_compat_id,
            streams,
        )
        .await
    }

    pub(crate) async fn resolve_playback_uncached(
        &self,
        item_id: MediaItemId,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_bundle(item_id, None, false).await
    }

    #[allow(clippy::too_many_arguments)]
    async fn resolve_playback_with_selected_file(
        &self,
        detail: MediaItemDetail,
        source_id: SourceId,
        rel_path: String,
        file_size: u64,
        container: String,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        streams: Vec<MediaStreamInfo>,
    ) -> Result<PlaybackTarget> {
        self.resolve_playback_with_selected_file_and_source(
            detail,
            source_id,
            None,
            rel_path,
            file_size,
            container,
            dv_profile,
            dv_compat_id,
            streams,
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    async fn resolve_playback_with_selected_file_and_source(
        &self,
        detail: MediaItemDetail,
        source_id: SourceId,
        preloaded_source: Option<SourceRecord>,
        rel_path: String,
        file_size: u64,
        container: String,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        streams: Vec<MediaStreamInfo>,
    ) -> Result<PlaybackTarget> {
        let source = match preloaded_source {
            Some(rec) => rec,
            None => self.library.get_source(source_id).await?,
        };

        if source.config.kind.is_filesystem() {
            if bluray::is_disc_iso_path(&rel_path) {
                if source.config.kind == SourceKind::Local {
                    let base =
                        source.config.addresses.first().ok_or_else(|| {
                            FiraError::invalid("local source missing root folder")
                        })?;
                    let local_path = join_local_path(base, &rel_path);
                    let size_bytes = std::fs::metadata(&local_path)
                        .map(|m| m.len())
                        .unwrap_or(file_size);
                    let mut external_subtitles = Vec::new();
                    let mut seen = std::collections::HashSet::new();
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref sp) = s.external_path {
                            seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                            external_subtitles.push(ExternalSubtitleTarget {
                                title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                language: s.language.clone(),
                                format: s.codec.clone(),
                                uri: join_local_path(base, sp),
                            });
                        }
                    }
                    let live_subs = self
                        .discover_live_sidecar_subtitles(&source.config, None, &rel_path, &seen)
                        .await;
                    external_subtitles.extend(live_subs);
                    return Ok(PlaybackTarget {
                        item_id: detail.summary.id,
                        item_uid: detail.summary.uid.0,
                        title: detail.summary.title,
                        subtitle: detail.summary.original_title,
                        uri: local_path,
                        via_proxy: false,
                        container: "iso".to_string(),
                        size_bytes,
                        resume_position_ms: compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        duration_ms: detail.summary.duration_ms,
                        dolby_vision_profile: dv_profile,
                        dolby_vision_compat_id: dv_compat_id,
                        external_subtitles,
                    });
                }
                let mut external_subtitles = Vec::new();
                let mut seen = std::collections::HashSet::new();
                let remote_vfs = self.vfs_for_playback(&source.config).ok();
                if let Some(ref vfs) = remote_vfs {
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref sp) = s.external_path {
                            seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                            if let Some(sub_vpath) = VfsPath::parse(sp) {
                                if let Ok(sub_url) =
                                    self.proxy.register_subtitle(vfs.clone(), sub_vpath).await
                                {
                                    external_subtitles.push(ExternalSubtitleTarget {
                                        title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                }
                let live_subs = self
                    .discover_live_sidecar_subtitles(&source.config, remote_vfs, &rel_path, &seen)
                    .await;
                external_subtitles.extend(live_subs);
                return self
                    .resolve_remote_iso_playback_target(
                        source_id,
                        &rel_path,
                        detail.summary.id,
                        detail.summary.uid.0,
                        detail.summary.title,
                        compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        ),
                        detail.summary.duration_ms,
                        dv_profile,
                        dv_compat_id,
                        external_subtitles,
                    )
                    .await;
            }
            if bluray::is_bdmv_descriptor_path(&rel_path) {
                let playlist_id = bluray::parse_mpls_playlist_id(&rel_path);
                return self
                    .resolve_bluray_playback_with_detail(
                        detail,
                        source_id,
                        Some(source),
                        rel_path,
                        streams,
                        dv_profile,
                        dv_compat_id,
                        playlist_id,
                    )
                    .await;
            }
        }

        let version_label = if is_media_server(source.config.kind) {
            let mut parts: Vec<String> = Vec::new();
            if let Some(ref res) = detail.summary.resolution_badge {
                if !res.trim().is_empty() {
                    parts.push(res.trim().to_string());
                }
            }
            if let Some(ref hdr) = detail.summary.hdr_badge {
                if !hdr.trim().is_empty() {
                    parts.push(hdr.trim().to_string());
                }
            }
            if let Some(ref codec) = detail.summary.video_codec {
                if !codec.trim().is_empty() {
                    parts.push(codec.trim().to_ascii_uppercase());
                }
            }
            if !container.trim().is_empty() {
                parts.push(container.trim().to_ascii_uppercase());
            }
            if !parts.is_empty() {
                Some(parts.join(" · "))
            } else {
                Some(detail.summary.title.clone())
            }
        } else {
            rel_path
                .rsplit(['/', '\\'])
                .next()
                .filter(|s| !s.trim().is_empty())
                .map(str::to_string)
                .or_else(|| Some(detail.summary.title.clone()))
        };
        let estimated_source_bitrate = if file_size > 0 && detail.summary.duration_ms > 0 {
            Some(file_size.saturating_mul(8).saturating_mul(1000) / detail.summary.duration_ms)
        } else {
            None
        };

        let (uri, via_proxy, external_subtitles, eff_container, eff_size_bytes) = if is_media_server(
            source.config.kind,
        ) {
            let base_url =
                media_server::server_base_url_for_network(&source.config, self.is_network_away())?;
            let token = self
                .resolve_password(&source.config, None)
                .filter(|t| !t.trim().is_empty())
                .ok_or_else(|| {
                    FiraError::new(ErrorCode::Auth, "missing media server credential")
                })?;
            let insecure_tls = source.config.allow_insecure_tls();
            let mut subs = Vec::new();
            match source.config.kind {
                SourceKind::Jellyfin | SourceKind::Emby => {
                    let direct_play = self
                        .library
                        .get_setting("playback.direct_play".to_string())
                        .await
                        .ok()
                        .flatten()
                        .map(|v| {
                            let t = v.trim();
                            !(t.eq_ignore_ascii_case("false") || t == "0")
                        })
                        .unwrap_or(true);
                    let max_bitrate_bps = self
                        .library
                        .get_setting("playback.max_bitrate_bps".to_string())
                        .await
                        .ok()
                        .flatten()
                        .and_then(|v| v.trim().parse::<u64>().ok())
                        .filter(|&b| b > 0);

                    let device_id = self.library.local_device_id().await.unwrap_or_default();
                    let (
                        url,
                        headers,
                        eff_container,
                        size_hint,
                        is_hls,
                        play_session_id,
                        media_source_id,
                        negotiated_bitrate_bps,
                    ) = if !direct_play || max_bitrate_bps.is_some() {
                        match media_server::jellyfin_negotiate_playback_stream_with_device_and_tls(
                            source.config.kind,
                            &base_url,
                            &token,
                            &device_id,
                            &rel_path,
                            max_bitrate_bps,
                            None,
                            direct_play,
                            insecure_tls,
                        )
                        .await
                        {
                            Ok(negotiated) => {
                                let is_hls = negotiated.mode
                                    == media_server::StreamDeliveryMode::HlsTranscode;
                                let c = if negotiated.container.trim().is_empty() {
                                    if is_hls {
                                        "m3u8".to_string()
                                    } else if container.trim().is_empty() {
                                        "mkv".to_string()
                                    } else {
                                        container.clone()
                                    }
                                } else {
                                    negotiated.container
                                };
                                let hint = if is_hls {
                                    None
                                } else {
                                    (file_size > 0).then_some(file_size)
                                };
                                (
                                    negotiated.url,
                                    negotiated.headers,
                                    c,
                                    hint,
                                    is_hls,
                                    negotiated.play_session_id,
                                    negotiated.media_source_id,
                                    negotiated.bitrate_bps,
                                )
                            }
                            Err(_) => {
                                let (u, h) = media_server::jellyfin_stream_source(
                                    source.config.kind,
                                    &base_url,
                                    &token,
                                    &rel_path,
                                )?;
                                let c = if container.trim().is_empty() {
                                    "mkv".to_string()
                                } else {
                                    container.clone()
                                };
                                (
                                    u,
                                    h,
                                    c,
                                    (file_size > 0).then_some(file_size),
                                    false,
                                    None,
                                    None,
                                    None,
                                )
                            }
                        }
                    } else {
                        let (u, h) = media_server::jellyfin_stream_source(
                            source.config.kind,
                            &base_url,
                            &token,
                            &rel_path,
                        )?;
                        let c = if container.trim().is_empty() {
                            "mkv".to_string()
                        } else {
                            container.clone()
                        };
                        (
                            u,
                            h,
                            c,
                            (file_size > 0).then_some(file_size),
                            false,
                            None,
                            None,
                            None,
                        )
                    };
                    let stream_url = if is_hls {
                        self.proxy
                            .register_upstream_hls_with_tls(url, headers, insecure_tls)
                            .await?
                    } else {
                        let cache_key = (file_size > 0).then(|| {
                            format!(
                                "srv:s{}:{}:{}:{}",
                                source_id.0,
                                rel_path,
                                media_source_id.as_deref().unwrap_or(""),
                                file_size
                            )
                        });
                        self.proxy
                            .register_upstream_video_with_tls_cached(
                                url,
                                headers,
                                size_hint,
                                Some(format!("video.{eff_container}")),
                                insecure_tls,
                                cache_key,
                            )
                            .await?
                    };
                    let source_bitrate_bps = if !is_hls {
                        negotiated_bitrate_bps.or(estimated_source_bitrate)
                    } else {
                        estimated_source_bitrate
                    };
                    self.record_playback_stream(
                        PlaybackStreamInfo {
                            uri: stream_url.clone(),
                            transcodable: true,
                            delivery_mode: if is_hls {
                                "hls_transcode".to_string()
                            } else {
                                "direct_play".to_string()
                            },
                            source_kind: source.config.kind.as_str().to_string(),
                            container: eff_container.clone(),
                            version_label: version_label.clone(),
                            source_bitrate_bps,
                            requested_bitrate_bps: max_bitrate_bps,
                            actual_bitrate_bps: negotiated_bitrate_bps.or(source_bitrate_bps),
                            requested_max_height: None,
                            play_session_id: play_session_id.clone(),
                            media_source_id: media_source_id.clone(),
                            is_legacy_uri_inferred: false,
                            delivery_context: None,
                        },
                        Some(TranscodeOrigin {
                            source_id,
                            remote_id: rel_path.clone(),
                            file_size,
                            original_container: container.clone(),
                            version_label: version_label.clone(),
                            source_bitrate_bps,
                        }),
                    );
                    if is_hls || play_session_id.is_some() {
                        let kind = source.config.kind;
                        let bg_base = base_url.clone();
                        let bg_token = token.clone();
                        let bg_dev = device_id.clone();
                        let bg_remote = rel_path.clone();
                        let bg_msid = media_source_id.clone();
                        let bg_psid = play_session_id.clone();
                        let bg_pos = compute_resume_position_ms(
                            detail.summary.position_ms,
                            detail.summary.is_watched,
                            false,
                        );
                        tokio::spawn(async move {
                            let _ = media_server::jellyfin_report_playing_start_with_tls(
                                kind,
                                &bg_base,
                                &bg_token,
                                &bg_dev,
                                &bg_remote,
                                bg_msid.as_deref(),
                                bg_psid.as_deref(),
                                bg_pos,
                                is_hls,
                                insecure_tls,
                            )
                            .await;
                        });
                    }
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref delivery) = s.external_path {
                            if let Ok((surl, sh)) = media_server::jellyfin_subtitle_source(
                                source.config.kind,
                                &base_url,
                                &token,
                                delivery,
                            ) {
                                if let Ok(sub_url) = self
                                    .proxy
                                    .register_upstream_subtitle_with_tls(
                                        surl,
                                        sh,
                                        Some(format!("subtitle.{}", s.codec)),
                                        insecure_tls,
                                    )
                                    .await
                                {
                                    subs.push(ExternalSubtitleTarget {
                                        title: s.title.clone().unwrap_or_else(|| delivery.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                    (
                        stream_url,
                        true,
                        subs,
                        eff_container,
                        if is_hls { 0 } else { file_size },
                    )
                }
                SourceKind::Plex => {
                    let (url, headers, plex_container, size) =
                        media_server::plex_stream_source_with_tls(
                            &base_url,
                            &token,
                            &rel_path,
                            insecure_tls,
                        )
                        .await?;
                    let size_hint = if size > 0 {
                        Some(size)
                    } else {
                        (file_size > 0).then_some(file_size)
                    };
                    let eff_container = if plex_container.trim().is_empty() {
                        container.as_str()
                    } else {
                        plex_container.as_str()
                    };
                    let eff_container = if eff_container.trim().is_empty() {
                        "mkv"
                    } else {
                        eff_container
                    };
                    let eff_cache_size = size_hint.unwrap_or(file_size);
                    let cache_key = (eff_cache_size > 0)
                        .then(|| format!("srv:s{}:{rel_path}::{eff_cache_size}", source_id.0));
                    let stream_url = self
                        .proxy
                        .register_upstream_video_with_tls_cached(
                            url,
                            headers,
                            size_hint,
                            Some(format!("video.{eff_container}")),
                            insecure_tls,
                            cache_key,
                        )
                        .await?;
                    for s in streams.iter().filter(|s| s.is_external) {
                        if let Some(ref stream_key) = s.external_path {
                            if let Ok((surl, sh)) =
                                media_server::plex_subtitle_source(&base_url, &token, stream_key)
                            {
                                if let Ok(sub_url) = self
                                    .proxy
                                    .register_upstream_subtitle_with_tls(
                                        surl,
                                        sh,
                                        Some(format!("subtitle.{}", s.codec)),
                                        insecure_tls,
                                    )
                                    .await
                                {
                                    subs.push(ExternalSubtitleTarget {
                                        title: s
                                            .title
                                            .clone()
                                            .unwrap_or_else(|| stream_key.clone()),
                                        language: s.language.clone(),
                                        format: s.codec.clone(),
                                        uri: sub_url,
                                    });
                                }
                            }
                        }
                    }
                    let eff_size = size_hint.unwrap_or(file_size);
                    self.record_playback_stream(
                        PlaybackStreamInfo {
                            uri: stream_url.clone(),
                            transcodable: false,
                            delivery_mode: "direct_play".to_string(),
                            source_kind: "plex".to_string(),
                            container: eff_container.to_string(),
                            version_label: version_label.clone(),
                            source_bitrate_bps: estimated_source_bitrate,
                            requested_bitrate_bps: None,
                            actual_bitrate_bps: estimated_source_bitrate,
                            requested_max_height: None,
                            play_session_id: None,
                            media_source_id: None,
                            is_legacy_uri_inferred: false,
                            delivery_context: None,
                        },
                        None,
                    );
                    (stream_url, true, subs, eff_container.to_string(), eff_size)
                }
                _ => return Err(FiraError::unsupported("unsupported media server kind")),
            }
        } else if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = join_local_path(base, &rel_path);
            let mut subs = Vec::new();
            let mut seen = std::collections::HashSet::new();
            for s in streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                    subs.push(ExternalSubtitleTarget {
                        title: s.title.clone().unwrap_or_else(|| sp.clone()),
                        language: s.language.clone(),
                        format: s.codec.clone(),
                        uri: join_local_path(base, sp),
                    });
                }
            }
            let live_subs = self
                .discover_live_sidecar_subtitles(&source.config, None, &rel_path, &seen)
                .await;
            subs.extend(live_subs);
            let (local_uri, local_via_proxy) = if is_strm_path(&rel_path) {
                if let Ok(raw) = std::fs::read_to_string(&full) {
                    if let Some(target_url) = parse_strm_target(&raw) {
                        if target_url.starts_with("http://") || target_url.starts_with("https://") {
                            let proxied = self
                                .proxy
                                .register_upstream_video(
                                    target_url,
                                    Vec::new(),
                                    None,
                                    Some(strm_proxy_filename(&rel_path)),
                                )
                                .await?;
                            (proxied, true)
                        } else {
                            (target_url, false)
                        }
                    } else {
                        (full, false)
                    }
                } else {
                    (full, false)
                }
            } else {
                (full, false)
            };
            self.record_playback_stream(
                PlaybackStreamInfo {
                    uri: local_uri.clone(),
                    transcodable: false,
                    delivery_mode: if local_via_proxy {
                        "proxy_stream".to_string()
                    } else {
                        "local_file".to_string()
                    },
                    source_kind: "local".to_string(),
                    container: container.clone(),
                    version_label: version_label.clone(),
                    source_bitrate_bps: estimated_source_bitrate,
                    requested_bitrate_bps: None,
                    actual_bitrate_bps: estimated_source_bitrate,
                    requested_max_height: None,
                    play_session_id: None,
                    media_source_id: None,
                    is_legacy_uri_inferred: false,
                    delivery_context: None,
                },
                None,
            );
            (
                local_uri,
                local_via_proxy,
                subs,
                container.clone(),
                file_size,
            )
        } else {
            let vfs = self.vfs_for_playback(&source.config)?;
            let vpath = VfsPath::parse(&rel_path)
                .ok_or_else(|| FiraError::invalid("invalid media relative path"))?;
            let stream_url = if is_strm_path(&rel_path) {
                let bytes = vfs.read_range(&vpath, 0..4096).await?;
                let text = String::from_utf8_lossy(&bytes);
                if let Some(target_url) = parse_strm_target(&text) {
                    if target_url.starts_with("http://") || target_url.starts_with("https://") {
                        self.proxy
                            .register_upstream_video(
                                target_url,
                                Vec::new(),
                                None,
                                Some(strm_proxy_filename(&rel_path)),
                            )
                            .await?
                    } else {
                        target_url
                    }
                } else {
                    self.proxy
                        .register_video(vfs.clone(), vpath, Some(file_size))
                        .await?
                }
            } else {
                let mtime_ms = self
                    .library
                    .get_file_mtime_ms(source_id, &rel_path)
                    .await
                    .ok()
                    .flatten()
                    .unwrap_or(0);
                let cache_key = (file_size > 0).then(|| {
                    format!(
                        "vfs:s{}:{}:{}:{}",
                        source_id.0,
                        vpath.as_str(),
                        file_size,
                        mtime_ms
                    )
                });
                self.proxy
                    .register_video_cached(vfs.clone(), vpath, Some(file_size), cache_key)
                    .await?
            };
            let mut subs = Vec::new();
            let mut seen = std::collections::HashSet::new();
            for s in streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    seen.insert(sp.replace('\\', "/").to_ascii_lowercase());
                    if let Some(sub_vpath) = VfsPath::parse(sp) {
                        if let Ok(sub_url) =
                            self.proxy.register_subtitle(vfs.clone(), sub_vpath).await
                        {
                            subs.push(ExternalSubtitleTarget {
                                title: s.title.clone().unwrap_or_else(|| sp.clone()),
                                language: s.language.clone(),
                                format: s.codec.clone(),
                                uri: sub_url,
                            });
                        }
                    }
                }
            }
            let live_subs = self
                .discover_live_sidecar_subtitles(&source.config, Some(vfs), &rel_path, &seen)
                .await;
            subs.extend(live_subs);
            self.record_playback_stream(
                PlaybackStreamInfo {
                    uri: stream_url.clone(),
                    transcodable: false,
                    delivery_mode: "proxy_stream".to_string(),
                    source_kind: source.config.kind.as_str().to_string(),
                    container: container.clone(),
                    version_label: version_label.clone(),
                    source_bitrate_bps: estimated_source_bitrate,
                    requested_bitrate_bps: None,
                    actual_bitrate_bps: estimated_source_bitrate,
                    requested_max_height: None,
                    play_session_id: None,
                    media_source_id: None,
                    is_legacy_uri_inferred: false,
                    delivery_context: None,
                },
                None,
            );
            (stream_url, true, subs, container.clone(), file_size)
        };

        let subtitle = match (detail.summary.season_no, detail.summary.episode_no) {
            (Some(s), Some(e)) => Some(format!("S{s:02}E{e:02}")),
            _ => detail.summary.year.map(|y| y.to_string()),
        };

        // 播放文件系统视频时若尚无片头/片尾跳过区间，后台按 Range 探测容器内封章节并懒写入 `intro_segment`（绝不阻塞起播）。
        if source.config.kind.is_filesystem() {
            self.spawn_lazy_chapter_intro_detection(detail.summary.id);
        }

        Ok(PlaybackTarget {
            item_id: detail.summary.id,
            item_uid: detail.summary.uid.0,
            title: detail.summary.title,
            subtitle,
            uri,
            via_proxy,
            container: eff_container,
            size_bytes: eff_size_bytes,
            resume_position_ms: compute_resume_position_ms(
                detail.summary.position_ms,
                detail.summary.is_watched,
                false,
            ),
            duration_ms: detail.summary.duration_ms,
            dolby_vision_profile: dv_profile,
            dolby_vision_compat_id: dv_compat_id,
            external_subtitles,
        })
    }

    /// 保存本地观影进度（自动路由至当前激活家庭档案；仅主档案写入 `watch_progress` 并回写媒体服务器）。
    ///
    /// 防护：当播放器在首帧前关闭或出错上报 `position_ms == 0 && !is_watched` 时，
    /// 若本机已有断点或已看状态，则既不抹除本机进度也不向远端服务器回写 0。
    pub async fn save_watch_progress(&self, progress: WatchProgress) -> Result<()> {
        self.save_watch_progress_for_profile(None, progress).await
    }

    /// 按显式捕获或当前激活的家庭档案保存观影进度：
    /// - 家庭成员档案仅写入 `profile_watch_progress`（与默认主档案 `watch_progress` 完全隔离）；
    /// - 默认 `"owner"` 主档案写入 `watch_progress` 并使用与本地 SQLite 完全一致的 `is_watched` 结果回写 Jellyfin/Emby/Plex。
    pub async fn save_watch_progress_for_profile(
        &self,
        profile_id: Option<i64>,
        progress: WatchProgress,
    ) -> Result<()> {
        let profile = match profile_id {
            Some(id) => self.library.get_profile(id).await?,
            None => self.get_active_profile().await?,
        };
        let uid = progress.item_uid.clone();
        let pos_ms = progress.position_ms;
        let dur_ms = progress.duration_ms;
        let computed_watched = compute_is_watched(progress.is_watched, pos_ms, dur_ms);

        if profile.uid != DEFAULT_OWNER_PROFILE_UID {
            self.library
                .save_profile_progress(
                    profile.id,
                    SaveProfileProgressInput {
                        media_uid: uid,
                        position_ms: pos_ms,
                        duration_ms: dur_ms,
                        is_watched: Some(computed_watched),
                        last_played_at: (progress.last_played_at > 0)
                            .then_some(progress.last_played_at),
                    },
                )
                .await?;
            if computed_watched {
                self.maybe_auto_clean_watched_downloads().await;
            }
            return Ok(());
        }

        let skip_remote_zero_wipe = if pos_ms == 0 && !computed_watched {
            self.library
                .watch_progress(uid.clone())
                .await
                .ok()
                .flatten()
                .is_some_and(|existing| existing.position_ms > 0 || existing.is_watched)
        } else {
            false
        };

        self.library.save_watch_progress(progress).await?;
        let _ = self
            .library
            .delete_profile_progress_row(profile.id, uid.clone())
            .await;

        let is_watched = self
            .library
            .watch_progress(uid.clone())
            .await
            .ok()
            .flatten()
            .map(|saved| saved.is_watched)
            .unwrap_or(computed_watched);

        if is_watched {
            self.maybe_auto_clean_watched_downloads().await;
        }

        if skip_remote_zero_wipe {
            return Ok(());
        }

        if let Ok(Some((source_id, remote_item_id))) =
            self.library.find_media_file_link_by_uid(uid).await
        {
            if let Ok(source) = self.library.get_source(source_id).await {
                let insecure_tls = source.config.allow_insecure_tls();
                if matches!(source.config.kind, SourceKind::Jellyfin | SourceKind::Emby) {
                    if let (Ok(base_url), Some(token)) = (
                        media_server::server_base_url_for_network(
                            &source.config,
                            self.is_network_away(),
                        ),
                        self.resolve_password(&source.config, None)
                            .filter(|t| !t.trim().is_empty()),
                    ) {
                        let kind = source.config.kind;
                        tokio::spawn(async move {
                            if let Err(err) = media_server::jellyfin_report_progress_with_tls(
                                kind,
                                &base_url,
                                &token,
                                &remote_item_id,
                                pos_ms,
                                is_watched,
                                insecure_tls,
                            )
                            .await
                            {
                                tracing::debug!(
                                    target: "fira_core::media_server",
                                    error = %err,
                                    "jellyfin progress write-back skipped"
                                );
                            }
                        });
                    }
                } else if source.config.kind == SourceKind::Plex {
                    if let (Ok(base_url), Some(token)) = (
                        media_server::server_base_url_for_network(
                            &source.config,
                            self.is_network_away(),
                        ),
                        self.resolve_password(&source.config, None)
                            .filter(|t| !t.trim().is_empty()),
                    ) {
                        tokio::spawn(async move {
                            if let Err(err) = media_server::plex_report_progress_with_tls(
                                &base_url,
                                &token,
                                &remote_item_id,
                                pos_ms,
                                dur_ms,
                                is_watched,
                                insecure_tls,
                            )
                            .await
                            {
                                tracing::debug!(
                                    target: "fira_core::media_server",
                                    error = %err,
                                    "plex progress write-back skipped"
                                );
                            }
                        });
                    }
                }
            }
        }
        Ok(())
    }

    /// 轻量级实时同目录外挂字幕发现（Local `read_dir` / 远端 VFS 短超时 `list_dir`），
    /// 自动匹配 `<video_stem>.*.{srt,ass,ssa,vtt,sup,sub}` 与 BDMV/VIDEO_TS 光盘根目录字幕，
    /// 与 `media_stream` 已有记录去重，并将远端侧车即时注册到 `LoopbackStreamProxy`。
    pub(crate) async fn discover_live_sidecar_subtitles(
        &self,
        source_config: &SourceConfig,
        remote_vfs: Option<Arc<dyn Vfs>>,
        video_rel_path: &str,
        existing_external_paths: &std::collections::HashSet<String>,
    ) -> Vec<ExternalSubtitleTarget> {
        const LIVE_SUB_TIMEOUT: Duration = Duration::from_secs(3);
        const PLAYABLE_SUB_EXTS: &[&str] = &["srt", "ass", "ssa", "vtt", "sup", "sub"];

        let normalized = video_rel_path.trim().replace('\\', "/");
        let Some(safe_vpath) = VfsPath::parse(&normalized).filter(|p| !p.is_root()) else {
            return Vec::new();
        };
        let parts: Vec<&str> = safe_vpath
            .as_str()
            .split('/')
            .filter(|s| !s.is_empty())
            .collect();
        if parts.is_empty() {
            return Vec::new();
        }

        let disc_idx = parts
            .iter()
            .position(|p| p.eq_ignore_ascii_case("BDMV") || p.eq_ignore_ascii_case("VIDEO_TS"));
        let is_disc = disc_idx.is_some();

        let (search_dir_rel, match_stem) = if let Some(idx) = disc_idx {
            let disc_root = &parts[..idx];
            let dir_rel = disc_root.join("/");
            let stem = disc_root.last().copied().unwrap_or("disc").to_string();
            (dir_rel, stem)
        } else {
            let file_name = *parts.last().unwrap_or(&"");
            let dir_rel = parts[..parts.len() - 1].join("/");
            let stem = file_name
                .rsplit_once('.')
                .map(|(s, _)| s)
                .unwrap_or(file_name)
                .to_string();
            (dir_rel, stem)
        };
        let matches_video_sub = |sub_name: &str, sibling_stems: &[String]| -> Option<String> {
            if sub_name.starts_with('.') {
                return None;
            }
            let lower = sub_name.to_ascii_lowercase();
            let (_, ext) = lower.rsplit_once('.')?;
            if !PLAYABLE_SUB_EXTS.contains(&ext) {
                return None;
            }
            if is_disc {
                return Some(ext.to_string());
            }
            if fira_scanner::sidecar_subtitle_matches_video(
                sub_name,
                &match_stem,
                sibling_stems.iter().map(String::as_str),
            ) {
                return Some(ext.to_string());
            }
            None
        };

        let mut seen: std::collections::HashSet<String> = existing_external_paths
            .iter()
            .map(|p| {
                p.trim_start_matches('/')
                    .replace('\\', "/")
                    .to_ascii_lowercase()
            })
            .collect();
        let mut discovered: Vec<(String, String, String)> = Vec::new();

        if source_config.kind == SourceKind::Local {
            let Some(base) = source_config.addresses.first().cloned() else {
                return Vec::new();
            };
            let dir_fs = if search_dir_rel.is_empty() {
                PathBuf::from(&base)
            } else {
                PathBuf::from(join_local_path(&base, &search_dir_rel))
            };
            let match_stem_for_scan = match_stem.clone();
            let scan_res = tokio::task::spawn_blocking(move || {
                let mut sub_dirs: Vec<(String, PathBuf)> = Vec::new();
                let mut root_files: Vec<String> = Vec::new();
                let mut sibling_video_stems: Vec<String> = Vec::new();
                let mut discovered: Vec<(String, String, String)> = Vec::new();
                let check_sub = |sub_name: &str, sibling_stems: &[String]| -> Option<String> {
                    if sub_name.starts_with('.') {
                        return None;
                    }
                    let lower = sub_name.to_ascii_lowercase();
                    let (_, ext) = lower.rsplit_once('.')?;
                    if !PLAYABLE_SUB_EXTS.contains(&ext) {
                        return None;
                    }
                    if is_disc {
                        return Some(ext.to_string());
                    }
                    if fira_scanner::sidecar_subtitle_matches_video(
                        sub_name,
                        &match_stem_for_scan,
                        sibling_stems.iter().map(String::as_str),
                    ) {
                        return Some(ext.to_string());
                    }
                    None
                };

                // 单次遍历主目录，先采集兄弟视频主干以支持同目录相似片名消歧，同时记录 `subs`/`subtitles` 子目录。
                if let Ok(rd) = std::fs::read_dir(&dir_fs) {
                    for entry in rd.flatten() {
                        let Ok(ft) = entry.file_type() else {
                            continue;
                        };
                        let Some(name) = entry.file_name().to_str().map(str::to_string) else {
                            continue;
                        };
                        if ft.is_dir() {
                            let dl = name.to_ascii_lowercase();
                            if dl == "subs" || dl == "subtitles" {
                                let sub_rel = if search_dir_rel.is_empty() {
                                    name
                                } else {
                                    format!("{search_dir_rel}/{name}")
                                };
                                sub_dirs.push((sub_rel, entry.path()));
                            }
                        } else if ft.is_file() {
                            if !is_disc && fira_scanner::is_video_file(&name) {
                                let stem = name.rsplit_once('.').map(|(s, _)| s).unwrap_or(&name);
                                sibling_video_stems.push(stem.to_string());
                            }
                            root_files.push(name);
                        }
                    }
                }
                for name in root_files {
                    if let Some(ext) = check_sub(&name, &sibling_video_stems) {
                        let rel = if search_dir_rel.is_empty() {
                            name.clone()
                        } else {
                            format!("{search_dir_rel}/{name}")
                        };
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, name, ext));
                        }
                    }
                }
                for (rel_prefix, fs_dir) in sub_dirs {
                    let Ok(rd) = std::fs::read_dir(&fs_dir) else {
                        continue;
                    };
                    for entry in rd.flatten() {
                        if !entry.file_type().is_ok_and(|ft| ft.is_file()) {
                            continue;
                        }
                        let Some(fname) = entry.file_name().to_str().map(str::to_string) else {
                            continue;
                        };
                        let Some(ext) = check_sub(&fname, &sibling_video_stems) else {
                            continue;
                        };
                        let rel = if rel_prefix.is_empty() {
                            fname.clone()
                        } else {
                            format!("{rel_prefix}/{fname}")
                        };
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, fname, ext));
                        }
                    }
                }
                discovered.sort_by(|a, b| a.0.cmp(&b.0));
                discovered
            })
            .await
            .unwrap_or_default();

            return scan_res
                .into_iter()
                .map(|(rel, fname, ext)| ExternalSubtitleTarget {
                    title: fname.clone(),
                    language: fira_scanner::detect_subtitle_language(&fname, &match_stem),
                    format: ext,
                    uri: join_local_path(&base, &rel),
                })
                .collect();
        }

        let Some(vfs) = remote_vfs else {
            return Vec::new();
        };
        let search_vpath = if search_dir_rel.is_empty() {
            VfsPath::root()
        } else {
            match VfsPath::parse(&search_dir_rel) {
                Some(p) => p,
                None => return Vec::new(),
            }
        };
        let entries =
            match tokio::time::timeout(LIVE_SUB_TIMEOUT, vfs.list_dir(&search_vpath)).await {
                Ok(Ok(e)) => e,
                _ => return Vec::new(),
            };

        let mut sub_dirs = Vec::new();
        let mut root_files: Vec<(String, String)> = Vec::new();
        let mut sibling_video_stems: Vec<String> = Vec::new();
        for entry in entries {
            let Some(fname) = entry.path.file_name().map(str::to_string) else {
                continue;
            };
            match entry.meta.kind {
                fira_vfs::EntryKind::Dir => {
                    let dl = fname.to_ascii_lowercase();
                    if dl == "subs" || dl == "subtitles" {
                        sub_dirs.push(entry.path);
                    }
                }
                fira_vfs::EntryKind::File => {
                    if !is_disc && fira_scanner::is_video_file(&fname) {
                        let stem = fname.rsplit_once('.').map(|(s, _)| s).unwrap_or(&fname);
                        sibling_video_stems.push(stem.to_string());
                    }
                    root_files.push((entry.path.as_str().to_string(), fname));
                }
                fira_vfs::EntryKind::Other => {}
            }
        }
        for (rel, fname) in root_files {
            if let Some(ext) = matches_video_sub(&fname, &sibling_video_stems) {
                let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                if seen.insert(norm_key) {
                    discovered.push((rel, fname, ext));
                }
            }
        }
        for sd in sub_dirs {
            if let Ok(Ok(sub_entries)) =
                tokio::time::timeout(LIVE_SUB_TIMEOUT, vfs.list_dir(&sd)).await
            {
                for entry in sub_entries {
                    if entry.meta.kind != fira_vfs::EntryKind::File {
                        continue;
                    }
                    let Some(fname) = entry.path.file_name().map(str::to_string) else {
                        continue;
                    };
                    if let Some(ext) = matches_video_sub(&fname, &sibling_video_stems) {
                        let rel = entry.path.as_str().to_string();
                        let norm_key = rel.trim_start_matches('/').to_ascii_lowercase();
                        if seen.insert(norm_key) {
                            discovered.push((rel, fname, ext));
                        }
                    }
                }
            }
        }

        discovered.sort_by(|a, b| a.0.cmp(&b.0));
        let mut out = Vec::with_capacity(discovered.len());
        for (rel, fname, ext) in discovered {
            if let Some(sub_vpath) = VfsPath::parse(&rel) {
                if let Ok(sub_url) = self.proxy.register_subtitle(vfs.clone(), sub_vpath).await {
                    out.push(ExternalSubtitleTarget {
                        title: fname.clone(),
                        language: fira_scanner::detect_subtitle_language(&fname, &match_stem),
                        format: ext,
                        uri: sub_url,
                    });
                }
            }
        }
        out
    }
}

pub(crate) fn is_strm_path(path: &str) -> bool {
    path.trim().to_ascii_lowercase().ends_with(".strm")
}

/// 从 `.strm` 快捷方式文件文本中提取首个有效的直链 URL 或目标路径。
pub(crate) fn parse_strm_target(content: &str) -> Option<String> {
    for raw_line in content.lines() {
        let line = raw_line.trim().trim_start_matches('\u{feff}');
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        return Some(line.to_string());
    }
    None
}

fn strm_proxy_filename(rel_path: &str) -> String {
    let base = rel_path.rsplit(['/', '\\']).next().unwrap_or("stream.mkv");
    let stem = base
        .strip_suffix(".strm")
        .or_else(|| base.strip_suffix(".STRM"))
        .unwrap_or(base);
    if stem.contains('.') {
        stem.to_string()
    } else {
        format!("{stem}.mkv")
    }
}
