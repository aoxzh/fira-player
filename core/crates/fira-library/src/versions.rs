// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 同片多版本聚合与智能源版本选择（SRC-09）。

use crate::db::{DbResultExt, Library};
use crate::profiles;
use fira_types::{ErrorCode, FiraError, HdrFormat, MediaItemId, Result, SourceId, SourceKind};
use rusqlite::{params, OptionalExtension, Row};
use serde::{Deserialize, Serialize};

/// 同一影视条目下的单个媒体文件版本（跨本机、NAS 与媒体服务器）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaVersionEntry {
    /// 关联的影视条目 ID。
    pub item_id: MediaItemId,
    /// `media_file` 主键 ID。
    pub file_id: i64,
    /// 所属媒体源 ID。
    pub source_id: SourceId,
    /// 所属媒体源名称。
    pub source_name: String,
    /// 所属媒体源类型。
    pub source_kind: SourceKind,
    /// 是否为本机磁盘直读源（`SourceKind::Local`）。
    pub is_local: bool,
    /// 是否为局域网直连文件系统源（`Local` / `Smb` / `Nfs`）。
    pub is_lan_direct: bool,
    /// 源内相对路径。
    pub path: String,
    /// 版本标签（如 `4K`、`1080p`、`Remux`）。
    pub version_label: String,
    /// 入库质量分（`media_item_file.quality_score`）。
    pub quality_score: i64,
    /// 封装容器格式。
    pub container: String,
    /// 视频宽度（像素，可选）。
    pub width: Option<u32>,
    /// 视频高度（像素，可选）。
    pub height: Option<u32>,
    /// 归一化分辨率分级（`8K` / `4K` / `2K` / `1080p` / `720p` / `SD`）。
    pub resolution: Option<String>,
    /// HDR 动态范围格式。
    pub hdr_type: HdrFormat,
    /// 主视频编码（如 `hevc`、`av1`、`h264`）。
    pub video_codec: Option<String>,
    /// 文件大小（字节）。
    pub size_bytes: u64,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 估算总码率（bps，可选）。
    pub bitrate_bps: Option<u64>,
    /// Dolby Vision profile identifier probed from container metadata, if available.
    pub dv_profile: Option<u8>,
    /// Dolby Vision base-layer signal compatibility ID probed from container metadata, if available.
    pub dv_compat_id: Option<u8>,
}

impl MediaVersionEntry {
    /// 计算版本综合优先级分（供自动选择播放源使用）。
    ///
    /// - `prefer_local = true`：优先本机与局域网直连原盘/文件（避免远端服务器转码或带宽受限），
    ///   同层级内按分辨率、HDR、编码与码率择优；
    /// - `prefer_local = false`：优先最高画质（4K/HDR/杜比视界/高码率），
    ///   同画质时优先本机或局域网直连版本。
    pub fn selection_score(&self, prefer_local: bool) -> i64 {
        let locality_score: i64 = if prefer_local {
            match self.source_kind {
                SourceKind::Local => 10_000,
                SourceKind::Smb | SourceKind::Nfs => 6_000,
                SourceKind::WebDav | SourceKind::OpenList | SourceKind::Sftp | SourceKind::Dlna => {
                    2_500
                }
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex | SourceKind::Plugin => {
                    1_000
                }
            }
        } else {
            match self.source_kind {
                SourceKind::Local => 300,
                SourceKind::Smb | SourceKind::Nfs => 200,
                SourceKind::WebDav | SourceKind::OpenList | SourceKind::Sftp | SourceKind::Dlna => {
                    100
                }
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex | SourceKind::Plugin => {
                    0
                }
            }
        };

        let res_score: i64 = match self.resolution.as_deref() {
            Some("8K") => 2_500,
            Some("4K") => 2_000,
            Some("2K") => 1_500,
            Some("1080p") => 1_000,
            Some("720p") => 500,
            Some("SD") => 200,
            _ => 0,
        };

        let hdr_score: i64 = match self.hdr_type {
            HdrFormat::DolbyVision => 400,
            HdrFormat::Hdr10Plus => 300,
            HdrFormat::Hdr10 | HdrFormat::Hlg => 200,
            HdrFormat::Sdr => 0,
        };

        let codec_score: i64 = match self.video_codec.as_deref() {
            Some("av1" | "hevc") => 100,
            Some("vp9" | "h264") => 50,
            _ => 0,
        };

        let base_quality = self.quality_score.clamp(0, 1_000);
        locality_score + res_score + hdr_score + codec_score + base_quality
    }
}

fn infer_resolution(
    width: Option<u32>,
    height: Option<u32>,
    version_label: &str,
) -> Option<String> {
    let w = width.unwrap_or(0);
    let h = height.unwrap_or(0);
    if w >= 7200 || h >= 4000 {
        return Some("8K".to_string());
    }
    if w >= 3600 || h >= 2000 {
        return Some("4K".to_string());
    }
    if w >= 2400 || h >= 1350 {
        return Some("2K".to_string());
    }
    if w >= 1800 || h >= 1000 {
        return Some("1080p".to_string());
    }
    if w >= 1200 || h >= 680 {
        return Some("720p".to_string());
    }
    if w > 0 || h > 0 {
        return Some("SD".to_string());
    }
    let up = version_label.trim().to_ascii_uppercase();
    if up.contains("8K") || up.contains("4320") {
        Some("8K".to_string())
    } else if up.contains("4K") || up.contains("2160") {
        Some("4K".to_string())
    } else if up.contains("2K") || up.contains("1440") {
        Some("2K".to_string())
    } else if up.contains("1080") {
        Some("1080p".to_string())
    } else if up.contains("720") {
        Some("720p".to_string())
    } else if up.contains("SD") || up.contains("480") {
        Some("SD".to_string())
    } else {
        None
    }
}

fn map_version_row(r: &Row<'_>) -> rusqlite::Result<MediaVersionEntry> {
    let source_kind_raw: String = r.get(4)?;
    let source_kind = SourceKind::parse(&source_kind_raw).unwrap_or(SourceKind::Local);
    let version_label: String = r.get(6)?;
    let width = r.get::<_, Option<i64>>(9)?.map(|v| v.max(0) as u32);
    let height = r.get::<_, Option<i64>>(10)?.map(|v| v.max(0) as u32);
    let hdr_raw: String = r.get(11)?;
    let resolution = infer_resolution(width, height, &version_label);

    Ok(MediaVersionEntry {
        item_id: MediaItemId(r.get(0)?),
        file_id: r.get(1)?,
        source_id: SourceId(r.get(2)?),
        source_name: r.get(3)?,
        source_kind,
        is_local: source_kind == SourceKind::Local,
        is_lan_direct: matches!(
            source_kind,
            SourceKind::Local | SourceKind::Smb | SourceKind::Nfs
        ),
        path: r.get(5)?,
        version_label,
        quality_score: r.get(7)?,
        container: r.get(8)?,
        width,
        height,
        resolution,
        hdr_type: HdrFormat::parse(&hdr_raw),
        video_codec: r.get(12)?,
        size_bytes: r.get::<_, i64>(13)?.max(0) as u64,
        duration_ms: r.get::<_, i64>(14)?.max(0) as u64,
        bitrate_bps: r.get::<_, Option<i64>>(15)?.map(|v| v.max(0) as u64),
        dv_profile: r
            .get::<_, Option<i64>>(16)?
            .and_then(|v| u8::try_from(v).ok()),
        dv_compat_id: r
            .get::<_, Option<i64>>(17)?
            .and_then(|v| u8::try_from(v).ok()),
    })
}

/// 纯函数版本选择器：从候选列表中按 `prefer_local` 选出综合评分最高的版本。
pub fn pick_best_version(
    versions: &[MediaVersionEntry],
    prefer_local: bool,
) -> Option<&MediaVersionEntry> {
    versions.iter().max_by(|a, b| {
        a.selection_score(prefer_local)
            .cmp(&b.selection_score(prefer_local))
            .then_with(|| a.size_bytes.cmp(&b.size_bytes))
            .then_with(|| b.file_id.cmp(&a.file_id))
    })
}

/// 网络与可用性感知版本选择器（`SRC-09` + `SRC-10`）。
///
/// - 自动规避磁盘文件已丢失/外置硬盘未挂载的本机版本（若存在其他可用版本）；
/// - 在家（`is_away == false`）：优先本机可用文件 > 局域网直连（SMB/NFS）> WebDAV/SFTP > 远端媒体服务器；
/// - 在外（`is_away == true`）：优先本机可用文件 > 远端直连/媒体服务器（含配置了公网/Tailscale 地址的多地址 NAS 源）> 仅局域网可达源。
pub fn pick_best_version_for_network(
    versions: &[MediaVersionEntry],
    is_away: bool,
    source_has_remote_addr: impl Fn(SourceId) -> bool,
    local_available: impl Fn(&MediaVersionEntry) -> bool,
) -> Option<&MediaVersionEntry> {
    if versions.is_empty() {
        return None;
    }

    let score = |entry: &MediaVersionEntry| -> i64 {
        let tier_score: i64 = if entry.source_kind == SourceKind::Local {
            if local_available(entry) {
                20_000
            } else {
                // 本机磁盘缺失/硬盘未挂载时降权到最低，允许平滑回退到 NAS / 媒体服务器版本
                -10_000
            }
        } else if is_away {
            match entry.source_kind {
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex | SourceKind::Plugin => {
                    12_000
                }
                SourceKind::WebDav | SourceKind::OpenList | SourceKind::Sftp => {
                    if source_has_remote_addr(entry.source_id) {
                        11_000
                    } else {
                        2_000
                    }
                }
                SourceKind::Smb | SourceKind::Nfs => {
                    if source_has_remote_addr(entry.source_id) {
                        10_000
                    } else {
                        1_000
                    }
                }
                SourceKind::Dlna => 1_000,
                SourceKind::Local => 20_000,
            }
        } else {
            match entry.source_kind {
                SourceKind::Smb | SourceKind::Nfs => 14_000,
                SourceKind::WebDav | SourceKind::OpenList | SourceKind::Sftp | SourceKind::Dlna => {
                    8_000
                }
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex | SourceKind::Plugin => {
                    5_000
                }
                SourceKind::Local => 20_000,
            }
        };

        // 叠加画质、HDR、编码与入库质量分（不重复叠加 locality）
        let quality = entry.selection_score(false)
            - match entry.source_kind {
                SourceKind::Local => 300,
                SourceKind::Smb | SourceKind::Nfs => 200,
                SourceKind::WebDav | SourceKind::OpenList | SourceKind::Sftp | SourceKind::Dlna => {
                    100
                }
                SourceKind::Jellyfin | SourceKind::Emby | SourceKind::Plex | SourceKind::Plugin => {
                    0
                }
            };

        tier_score + quality
    };

    versions.iter().max_by(|a, b| {
        score(a)
            .cmp(&score(b))
            .then_with(|| a.size_bytes.cmp(&b.size_bytes))
            .then_with(|| b.file_id.cmp(&a.file_id))
    })
}

pub(crate) fn list_item_versions_in_db(
    conn: &rusqlite::Connection,
    item_id: MediaItemId,
) -> Result<Vec<MediaVersionEntry>> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT mif.item_id, mf.id, s.id, s.name, s.kind, mf.path,
                    mif.version_label, mif.quality_score, mf.container,
                    mf.width, mf.height, mf.hdr_type, mf.video_codec,
                    mf.size, mf.duration_ms, mf.bitrate_bps,
                    mf.dv_profile, mf.dv_compat_id
             FROM media_item_file mif
             INNER JOIN media_file mf ON mf.id = mif.file_id
             INNER JOIN source s ON s.id = mf.source_id
             WHERE mif.item_id = ?1
               AND s.enabled = 1
             ORDER BY mif.quality_score DESC, mf.size DESC, mf.id ASC",
        )
        .db()?;
    let rows = stmt.query_map(params![item_id.0], map_version_row).db()?;
    let mut out = Vec::new();
    for row in rows {
        out.push(row.db()?);
    }
    out.sort_by(|a, b| {
        b.selection_score(false)
            .cmp(&a.selection_score(false))
            .then_with(|| b.size_bytes.cmp(&a.size_bytes))
            .then_with(|| a.file_id.cmp(&b.file_id))
    });
    Ok(out)
}

impl Library {
    /// 列出指定影视条目关联的全部已启用媒体文件版本（按画质与文件大小降序）。
    pub async fn list_item_versions(&self, item_id: MediaItemId) -> Result<Vec<MediaVersionEntry>> {
        self.list_item_versions_for_profile(item_id, None).await
    }

    /// 按家庭档案列出指定影视条目的全部已启用媒体文件版本（执行儿童模式、内容分级与 NSFW 门禁）。
    pub async fn list_item_versions_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
    ) -> Result<Vec<MediaVersionEntry>> {
        self.read(move |conn| {
            let mut blocked_ids: &[i64] = &[];
            let profile = match profile_id {
                Some(pid) => Some(profiles::load_profile_by_id(conn, pid)?),
                None => None,
            };
            if let Some(ref prof) = profile {
                let item_row: Option<(Option<i64>, String, i64)> = conn
                    .query_row(
                        "SELECT parent_id, COALESCE(overlay_json, ''), COALESCE(is_nsfw, 0)
                         FROM media_item
                         WHERE id = ?1",
                        params![item_id.0],
                        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                    )
                    .optional()
                    .db()?;
                let Some((parent_id, overlay_json, is_nsfw)) = item_row else {
                    return Err(FiraError::not_found(format!(
                        "media item {item_id} not found"
                    )));
                };
                let nsfw_blocked = is_nsfw != 0
                    && (prof.is_kids
                        || prof
                            .max_rating
                            .as_deref()
                            .and_then(profiles::ContentRatingTier::parse)
                            .is_some_and(|t| t < profiles::ContentRatingTier::AdultsOnly));
                if nsfw_blocked
                    || !profiles::item_allowed_for_profile_in_db(
                        conn,
                        prof,
                        item_id.0,
                        parent_id,
                        &overlay_json,
                    )?
                {
                    return Err(FiraError::new(
                        ErrorCode::PermissionDenied,
                        format!(
                            "media item {item_id} is restricted for profile '{}'",
                            prof.name
                        ),
                    ));
                }
                blocked_ids = prof.effective_blocked_source_ids();
            }
            let versions = list_item_versions_in_db(conn, item_id)?;
            if blocked_ids.is_empty() {
                return Ok(versions);
            }
            Ok(versions
                .into_iter()
                .filter(|v| !blocked_ids.contains(&v.source_id.0))
                .collect())
        })
        .await
    }

    /// 为指定影视条目智能选出最佳播放版本（`prefer_local` 控制优先本机/局域网直连或画质优先）。
    pub async fn select_best_version(
        &self,
        item_id: MediaItemId,
        prefer_local: bool,
    ) -> Result<Option<MediaVersionEntry>> {
        self.select_best_version_for_profile(item_id, None, prefer_local)
            .await
    }

    /// 按家庭档案为指定影视条目智能选出最佳播放版本（遵守档案访问门禁）。
    pub async fn select_best_version_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: Option<i64>,
        prefer_local: bool,
    ) -> Result<Option<MediaVersionEntry>> {
        let versions = self
            .list_item_versions_for_profile(item_id, profile_id)
            .await?;
        Ok(pick_best_version(&versions, prefer_local).cloned())
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
    use fira_types::{SourceConfig, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "fira_versions_{tag}_{}_{n}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    #[tokio::test]
    async fn lists_multi_source_versions_and_selects_best_by_locality_or_quality() {
        let db_path = temp_db("multi");
        let lib = Library::open(&db_path).expect("open db");

        let local_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local SSD".into(),
                addresses: vec![r"D:\Media\Movies".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("local source");

        let smb_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Smb,
                name: "Home NAS".into(),
                addresses: vec!["smb://192.168.1.10/Media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("smb source");

        let jellyfin_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "Remote Jellyfin".into(),
                addresses: vec!["https://media.example.invalid".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("jellyfin source");

        let shared_nfo = || {
            Some(ParsedNfo {
                kind: Some(NfoKind::Movie),
                title: Some("沙丘".into()),
                year: Some(2021),
                tmdb_id: Some(438_631),
                ..Default::default()
            })
        };

        // 1. 本机 1080p SDR 版本
        lib.ingest_scanned_videos(
            local_sid,
            vec![ScannedVideo {
                path: VfsPath::parse("Dune.2021.1080p.x264.mkv").expect("p1"),
                size: 6_000_000_000,
                mtime_ms: 1_700_000_000_000,
                parsed: parse_video_filename("Dune.2021.1080p.x264.mkv", None),
                nfo: shared_nfo(),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 9_300_000,
                    video_codec: Some("h264".into()),
                    width: Some(1920),
                    height: Some(1080),
                    hdr: HdrFormat::Sdr,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .expect("ingest local");

        // 2. 局域网 SMB 4K HDR10 版本
        lib.ingest_scanned_videos(
            smb_sid,
            vec![ScannedVideo {
                path: VfsPath::parse("Movies/Dune.2021.2160p.HDR10.mkv").expect("p2"),
                size: 28_000_000_000,
                mtime_ms: 1_700_000_000_000,
                parsed: parse_video_filename("Dune.2021.2160p.HDR10.mkv", Some("Movies")),
                nfo: shared_nfo(),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 9_300_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .expect("ingest smb");

        // 3. 远端 Jellyfin 4K 杜比视界版本
        lib.ingest_scanned_videos(
            jellyfin_sid,
            vec![ScannedVideo {
                path: VfsPath::parse("jellyfin/438631/Dune.2021.2160p.DV.mkv").expect("p3"),
                size: 42_000_000_000,
                mtime_ms: 1_700_000_000_000,
                parsed: parse_video_filename("Dune.2021.2160p.DV.mkv", None),
                nfo: shared_nfo(),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 9_300_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::DolbyVision,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .expect("ingest jellyfin");

        let movies = lib
            .list_media(Some(fira_types::MediaKind::Movie), 10, 0)
            .await
            .expect("list");
        assert_eq!(movies.len(), 1);
        let dune_id = movies[0].id;

        let versions = lib.list_item_versions(dune_id).await.expect("versions");
        assert_eq!(versions.len(), 3);
        // 默认画质列表按最高画质降序，杜比视界 4K 排在最前
        assert_eq!(versions[0].source_kind, SourceKind::Jellyfin);
        assert_eq!(versions[0].hdr_type, HdrFormat::DolbyVision);
        assert!(!versions[0].is_local);

        // prefer_local = true 时优先本机直读版本
        let best_local = lib
            .select_best_version(dune_id, true)
            .await
            .expect("best local")
            .expect("some");
        assert_eq!(best_local.source_kind, SourceKind::Local);
        assert!(best_local.is_local);
        assert!(best_local.is_lan_direct);

        // prefer_local = false 时优先画质最高的 4K DV 版本
        let best_quality = lib
            .select_best_version(dune_id, false)
            .await
            .expect("best quality")
            .expect("some");
        assert_eq!(best_quality.source_kind, SourceKind::Jellyfin);
        assert_eq!(best_quality.hdr_type, HdrFormat::DolbyVision);
        assert_eq!(best_quality.resolution.as_deref(), Some("4K"));

        // 网络感知选路（SRC-10）：
        // 1) 在家且本机磁盘不可用（拔出外置硬盘） -> 自动跳过本机，选局域网 SMB 4K HDR10
        let home_missing_local =
            pick_best_version_for_network(&versions, false, |sid| sid == jellyfin_sid, |_| false)
                .expect("home fallback");
        assert_eq!(home_missing_local.source_kind, SourceKind::Smb);

        // 2) 外出模式且本机不可用、SMB 无公网地址 -> 自动切远端 Jellyfin
        let away_remote =
            pick_best_version_for_network(&versions, true, |sid| sid == jellyfin_sid, |_| false)
                .expect("away remote");
        assert_eq!(away_remote.source_kind, SourceKind::Jellyfin);

        // 3) 禁用某个源后 list_item_versions 不再返回该禁用源版本
        let mut disabled_jf = lib.get_source(jellyfin_sid).await.expect("get jf").config;
        disabled_jf.enabled = false;
        lib.update_source(disabled_jf).await.expect("disable jf");
        let enabled_only = lib
            .list_item_versions(dune_id)
            .await
            .expect("enabled versions");
        assert_eq!(enabled_only.len(), 2);
        assert!(enabled_only.iter().all(|v| v.source_id != jellyfin_sid));

        // 4) 家庭档案内容分级限制：R 级影片对儿童档案禁止读取多版本列表
        lib.set_manual_metadata_override(
            dune_id,
            crate::ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({ "content_rating": "R" })),
                ..Default::default()
            },
        )
        .await
        .expect("set R rating");
        let kids = lib
            .create_profile(crate::CreateProfileInput {
                name: "Kids".to_string(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".to_string()),
                pin: None,
            })
            .await
            .expect("create kids profile");
        let denied = lib
            .list_item_versions_for_profile(dune_id, Some(kids.id))
            .await
            .expect_err("kids profile must be denied R-rated versions");
        assert_eq!(denied.code, ErrorCode::PermissionDenied);

        let owner = lib.resolve_profile("owner").await.expect("owner profile");
        let owner_versions = lib
            .list_item_versions_for_profile(dune_id, Some(owner.id))
            .await
            .expect("owner versions");
        assert_eq!(owner_versions.len(), 2);

        let _ = std::fs::remove_file(&db_path);
    }

    #[tokio::test]
    async fn dv_profile_and_compat_id_persist_preserve_and_refresh_on_ingest() {
        let db_path = temp_db("dv_roundtrip");
        let lib = Library::open(&db_path).expect("open db");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "DV SSD".into(),
                addresses: vec![r"D:\Media\DV".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        let p5_path = VfsPath::parse("Show.2025.2160p.DV.P5.mp4").expect("p5 path");
        let p81_path = VfsPath::parse("Show.2025.2160p.DV.P81.mkv").expect("p81 path");
        let shared_nfo = || {
            Some(ParsedNfo {
                kind: Some(NfoKind::Movie),
                title: Some("DV Sample".into()),
                year: Some(2025),
                tmdb_id: Some(999_001),
                ..Default::default()
            })
        };

        // 1. Ingest P5 (5, 0) and P8.1 (8, 1)
        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: p5_path.clone(),
                    size: 10_000_000_000,
                    mtime_ms: 1_700_000_001_000,
                    parsed: parse_video_filename("Show.2025.2160p.DV.P5.mp4", None),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mp4".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(5),
                        dv_compat_id: Some(0),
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
                    path: p81_path.clone(),
                    size: 20_000_000_000,
                    mtime_ms: 1_700_000_002_000,
                    parsed: parse_video_filename("Show.2025.2160p.DV.P81.mkv", None),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "mkv".into(),
                        duration_ms: 7_200_000,
                        video_codec: Some("hevc".into()),
                        width: Some(3840),
                        height: Some(2160),
                        hdr: HdrFormat::DolbyVision,
                        dv_profile: Some(8),
                        dv_compat_id: Some(1),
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
        .expect("initial ingest");

        let items = lib
            .list_media(Some(fira_types::MediaKind::Movie), 10, 0)
            .await
            .expect("list media");
        assert_eq!(items.len(), 1);
        let item_id = items[0].id;

        // 2. Re-ingest with probe: None and unchanged (size, mtime_ms) -> DV fields preserved!
        lib.ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: p5_path.clone(),
                size: 10_000_000_000,
                mtime_ms: 1_700_000_001_000,
                parsed: parse_video_filename("Show.2025.2160p.DV.P5.mp4", None),
                nfo: shared_nfo(),
                series_nfo: None,
                probe: None,
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .expect("unchanged reingest");

        let probes = lib
            .list_known_source_probes(sid)
            .await
            .expect("known probes");
        let p5_probe = probes.get(p5_path.as_str()).expect("p5 probe");
        assert_eq!(p5_probe.dv_profile, Some(5));
        assert_eq!(p5_probe.dv_compat_id, Some(0));
        let p81_probe = probes.get(p81_path.as_str()).expect("p81 probe");
        assert_eq!(p81_probe.dv_profile, Some(8));
        assert_eq!(p81_probe.dv_compat_id, Some(1));

        let owner = lib.resolve_profile("owner").await.expect("owner");
        let detail = lib.get_media_detail(item_id).await.expect("detail");
        assert_eq!(detail.dv_profile, Some(8));
        assert_eq!(detail.dv_compat_id, Some(1));
        let profile_detail = lib
            .get_media_detail_for_profile(item_id, owner.id)
            .await
            .expect("profile detail");
        assert_eq!(profile_detail.dv_profile, Some(8));
        assert_eq!(profile_detail.dv_compat_id, Some(1));

        let versions = lib.list_item_versions(item_id).await.expect("versions");
        assert_eq!(versions.len(), 2);
        let v_p5 = versions
            .iter()
            .find(|v| v.path == p5_path.as_str())
            .expect("v_p5");
        assert_eq!(v_p5.dv_profile, Some(5));
        assert_eq!(v_p5.dv_compat_id, Some(0));
        let v_p81 = versions
            .iter()
            .find(|v| v.path == p81_path.as_str())
            .expect("v_p81");
        assert_eq!(v_p81.dv_profile, Some(8));
        assert_eq!(v_p81.dv_compat_id, Some(1));

        // 3. Re-ingest with fresh non-DV probe -> DV fields cleared to None
        lib.ingest_scanned_videos(
            sid,
            vec![ScannedVideo {
                path: p5_path.clone(),
                size: 10_000_000_000,
                mtime_ms: 1_700_000_009_000,
                parsed: parse_video_filename("Show.2025.2160p.DV.P5.mp4", None),
                nfo: shared_nfo(),
                series_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mp4".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::Hdr10,
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_episode_thumb: None,
                season_nfo: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
            }],
        )
        .await
        .expect("fresh non-dv reingest");

        let refreshed_versions = lib.list_item_versions(item_id).await.expect("versions");
        let refreshed_p5 = refreshed_versions
            .iter()
            .find(|v| v.path == p5_path.as_str())
            .expect("refreshed v_p5");
        assert_eq!(refreshed_p5.dv_profile, None);
        assert_eq!(refreshed_p5.dv_compat_id, None);

        let _ = std::fs::remove_file(&db_path);
    }
}
