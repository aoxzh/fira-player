// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TinyMediaManager (TMM) / Kodi / 飞牛影视兼容 `.nfo` 与侧车艺术图（`poster.jpg` / `fanart.jpg`）导出包。
//!
//! 独立模块，避免与 `subtitles_danmaku.rs` 耦合；所有本地文件写入均采用「同目录临时文件 + 落盘同步 + 原子替换」。

use crate::FiraCore;
use bytes::Bytes;
use fira_scanner::{
    nfo_filename_for_video, render_nfo, write_nfo_atomic, write_nfo_vfs, NfoActor, NfoArtwork,
    NfoDocument, NfoWriteOutcome, MOVIE_NFO_FILENAME, TVSHOW_NFO_FILENAME,
};
use fira_types::*;
use fira_vfs::{Vfs, VfsPath};
use std::fs::OpenOptions;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static TMP_ART_COUNTER: AtomicU64 = AtomicU64::new(1);

/// 单个影视条目的 TMM `.nfo` + 侧车艺术图导出报告。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NfoBundleReport {
    /// 主 `.nfo` 目标路径（`movie.nfo` / `<stem>.nfo` / `tvshow.nfo`）。
    pub main_nfo_path: String,
    /// 主 `.nfo` 写入结果（`"written"` | `"skipped_existing"`）。
    pub main_outcome: NfoWriteOutcome,
    /// 写入成功的分集 `.nfo` 数量。
    pub episodes_written: u32,
    /// 因 `overwrite == false` 跳过的已有分集 `.nfo` 数量。
    pub episodes_skipped: u32,
    /// 写入成功的侧车图片数量（`poster.jpg` / `fanart.jpg` / `<ep>-thumb.jpg`）。
    pub artwork_written: u32,
    /// 因 `overwrite == false` 跳过的已有侧车图片数量。
    pub artwork_skipped: u32,
}

/// 批量 TMM `.nfo` 导出汇总报告。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct BatchNfoExportReport {
    /// 主 `.nfo` 成功写入的条目数。
    pub written: u32,
    /// 主 `.nfo` 因已存在而跳过的条目数。
    pub skipped: u32,
    /// 导出失败的条目数。
    pub failed: u32,
    /// 累计写入的分集 `.nfo` 数量。
    pub episodes_written: u32,
    /// 累计写入的侧车图片数量。
    pub artwork_written: u32,
    /// 错误摘要列表（最多保留 50 条）。
    pub errors: Vec<String>,
}

impl FiraCore {
    /// 导出单个影视条目的 TMM/Kodi/fnOS 兼容 `.nfo` 完整包（主 NFO + 可选全部分集 NFO + 可选侧车 `poster.jpg`/`fanart.jpg`）。
    pub async fn write_nfo_bundle_for_item(
        &self,
        item_id: MediaItemId,
        overwrite: bool,
        include_episodes: bool,
        include_artwork: bool,
    ) -> Result<NfoBundleReport> {
        let detail = self.library.get_media_detail(item_id).await?;
        let mut doc = build_tmm_nfo_document(&detail.summary);
        self.populate_nfo_ids_genres_credits(item_id, &mut doc)
            .await;

        let (source_id, rel_path, is_series_dir) =
            if let (Some(sid), Some(rp)) = (detail.source_id, detail.file_path.clone()) {
                (sid, rp, detail.summary.kind == MediaKind::Series)
            } else if detail.summary.kind == MediaKind::Series {
                let first_ep = detail.episodes.first().ok_or_else(|| {
                    FiraError::not_found("series has no episode to locate NFO folder")
                })?;
                let ep_detail = self.library.get_media_detail(first_ep.id).await?;
                let sid = ep_detail
                    .source_id
                    .ok_or_else(|| FiraError::not_found("series episode has no linked source"))?;
                let rp = ep_detail
                    .file_path
                    .ok_or_else(|| FiraError::not_found("series episode has no file path"))?;
                (sid, rp, true)
            } else {
                return Err(FiraError::not_found(
                    "media item has no linked source file for NFO bundle export",
                ));
            };

        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "TMM NFO bundle export is only supported on filesystem sources",
            ));
        }

        let target_rel = resolve_tmm_nfo_rel_path(&rel_path, is_series_dir);
        let main_dir_rel = parent_dir_of_rel(&target_rel);
        let is_local = source.config.kind == SourceKind::Local;
        let local_base = if is_local {
            Some(
                source
                    .config
                    .addresses
                    .first()
                    .ok_or_else(|| FiraError::invalid("local source missing root folder"))?
                    .clone(),
            )
        } else {
            None
        };
        let remote_vfs = if is_local {
            None
        } else {
            Some(self.vfs_for_source(&source.config)?)
        };

        // 共享/扁平目录中的单文件电影使用 `<stem>-poster.jpg` / `<stem>-fanart.jpg`，
        // 避免不同电影互相覆盖公共 `poster.jpg` / `fanart.jpg`。
        let use_stem_artwork = !is_series_dir
            && !is_disc_rel_path(&rel_path)
            && is_shared_or_flat_movie_dir(
                &main_dir_rel,
                local_base.as_deref(),
                remote_vfs.as_deref(),
            )
            .await;
        let (poster_file_name, fanart_file_name) = if use_stem_artwork {
            let stem = video_stem_from_rel(&rel_path);
            (format!("{stem}-poster.jpg"), format!("{stem}-fanart.jpg"))
        } else {
            ("poster.jpg".to_string(), "fanart.jpg".to_string())
        };

        if include_artwork {
            if has_local_artwork_file(detail.summary.poster_path.as_deref()) {
                doc.thumbs.push(NfoArtwork {
                    url: poster_file_name.clone(),
                    aspect: Some("poster".to_string()),
                    preview: None,
                    season: None,
                });
            }
            if has_local_artwork_file(detail.summary.backdrop_path.as_deref()) {
                doc.fanarts.push(NfoArtwork {
                    url: fanart_file_name.clone(),
                    aspect: Some("fanart".to_string()),
                    preview: None,
                    season: None,
                });
            }
        }

        let xml = render_nfo(&doc)?;

        let (main_nfo_path, main_outcome) = if let Some(ref base) = local_base {
            let full = PathBuf::from(crate::join_local_path(base, &target_rel));
            let outcome = write_nfo_atomic(&full, &xml, overwrite)?;
            (full.to_string_lossy().to_string(), outcome)
        } else {
            let vfs = remote_vfs
                .as_ref()
                .ok_or_else(|| FiraError::internal("remote vfs unavailable"))?;
            let vpath = VfsPath::parse(&target_rel)
                .ok_or_else(|| FiraError::invalid("invalid target NFO VFS path"))?;
            let outcome = write_nfo_vfs(vfs.as_ref(), &vpath, &xml, overwrite).await?;
            (target_rel.clone(), outcome)
        };

        let mut report = NfoBundleReport {
            main_nfo_path,
            main_outcome,
            episodes_written: 0,
            episodes_skipped: 0,
            artwork_written: 0,
            artwork_skipped: 0,
        };

        // 1. 导出主条目侧车海报与横幅剧照 (`poster.jpg`/`fanart.jpg` 或共享目录 `<stem>-poster.jpg`/`<stem>-fanart.jpg`)
        if include_artwork {
            if let Some(poster_src) = detail.summary.poster_path.as_deref() {
                if let Some(jpeg_bytes) = load_local_artwork_as_jpeg(poster_src) {
                    let art_rel = join_rel_dir(&main_dir_rel, &poster_file_name);
                    if let Ok(outcome) = write_sidecar_bytes(
                        local_base.as_deref(),
                        remote_vfs.as_deref(),
                        &art_rel,
                        &jpeg_bytes,
                        overwrite,
                    )
                    .await
                    {
                        match outcome {
                            NfoWriteOutcome::Written => report.artwork_written += 1,
                            NfoWriteOutcome::SkippedExisting => report.artwork_skipped += 1,
                        }
                    }
                }
            }
            if let Some(backdrop_src) = detail.summary.backdrop_path.as_deref() {
                if let Some(jpeg_bytes) = load_local_artwork_as_jpeg(backdrop_src) {
                    let art_rel = join_rel_dir(&main_dir_rel, &fanart_file_name);
                    if let Ok(outcome) = write_sidecar_bytes(
                        local_base.as_deref(),
                        remote_vfs.as_deref(),
                        &art_rel,
                        &jpeg_bytes,
                        overwrite,
                    )
                    .await
                    {
                        match outcome {
                            NfoWriteOutcome::Written => report.artwork_written += 1,
                            NfoWriteOutcome::SkippedExisting => report.artwork_skipped += 1,
                        }
                    }
                }
            }
        }

        // 2. 若为剧集且开启分集导出，逐集写出 `<ep_stem>.nfo`、分季 `season.nfo` 与可选 `<ep_stem>-thumb.jpg`
        let mut season_dirs: std::collections::BTreeMap<u32, String> =
            std::collections::BTreeMap::new();
        if include_episodes && detail.summary.kind == MediaKind::Series {
            for ep in &detail.episodes {
                let Ok(ep_detail) = self.library.get_media_detail(ep.id).await else {
                    continue;
                };
                let Some(ep_rel) = ep_detail.file_path.as_deref() else {
                    continue;
                };
                // 仅写入同一媒体源的分集（避免跨源路径错位）
                if ep_detail.source_id != Some(source_id) {
                    continue;
                }
                let s_no = ep_detail.summary.season_no.unwrap_or(1);
                let ep_dir = parent_dir_of_rel(ep_rel);
                if ep_dir != main_dir_rel {
                    season_dirs.entry(s_no).or_insert(ep_dir);
                }

                let mut ep_doc = build_tmm_nfo_document(&ep_detail.summary);
                self.populate_nfo_ids_genres_credits(ep.id, &mut ep_doc)
                    .await;
                let Ok(ep_xml) = render_nfo(&ep_doc) else {
                    continue;
                };
                let ep_nfo_rel = resolve_tmm_nfo_rel_path(ep_rel, false);
                let write_res = if let Some(ref base) = local_base {
                    let full = PathBuf::from(crate::join_local_path(base, &ep_nfo_rel));
                    write_nfo_atomic(&full, &ep_xml, overwrite)
                } else if let Some(vfs) = remote_vfs.as_deref() {
                    if let Some(vp) = VfsPath::parse(&ep_nfo_rel) {
                        write_nfo_vfs(vfs, &vp, &ep_xml, overwrite).await
                    } else {
                        continue;
                    }
                } else {
                    continue;
                };

                if let Ok(outcome) = write_res {
                    match outcome {
                        NfoWriteOutcome::Written => report.episodes_written += 1,
                        NfoWriteOutcome::SkippedExisting => report.episodes_skipped += 1,
                    }
                }

                if include_artwork {
                    let ep_art_src = ep_detail
                        .summary
                        .backdrop_path
                        .as_deref()
                        .or(ep_detail.summary.poster_path.as_deref());
                    if let Some(src) = ep_art_src {
                        if let Some(jpeg_bytes) = load_local_artwork_as_jpeg(src) {
                            let thumb_rel = episode_thumb_rel_path(ep_rel);
                            if let Ok(outcome) = write_sidecar_bytes(
                                local_base.as_deref(),
                                remote_vfs.as_deref(),
                                &thumb_rel,
                                &jpeg_bytes,
                                overwrite,
                            )
                            .await
                            {
                                match outcome {
                                    NfoWriteOutcome::Written => report.artwork_written += 1,
                                    NfoWriteOutcome::SkippedExisting => report.artwork_skipped += 1,
                                }
                            }
                        }
                    }
                }
            }

            // 为每个分季子目录导出标准 `season.nfo`
            for (season_no, season_dir) in season_dirs {
                let season_title = if season_no == 0 {
                    "Specials".to_string()
                } else {
                    format!("Season {season_no}")
                };
                let mut season_doc = NfoDocument::season(season_no, &season_title);
                season_doc.year = detail.summary.year;
                if let Ok(season_xml) = render_nfo(&season_doc) {
                    let season_nfo_rel =
                        join_rel_dir(&season_dir, fira_scanner::SEASON_NFO_FILENAME);
                    if let Some(ref base) = local_base {
                        let full = PathBuf::from(crate::join_local_path(base, &season_nfo_rel));
                        let _ = write_nfo_atomic(&full, &season_xml, overwrite);
                    } else if let Some(vfs) = remote_vfs.as_deref() {
                        if let Some(vp) = VfsPath::parse(&season_nfo_rel) {
                            let _ = write_nfo_vfs(vfs, &vp, &season_xml, overwrite).await;
                        }
                    }
                }
            }
        }

        Ok(report)
    }

    /// 批量导出 TMM `.nfo` 与侧车艺术图。
    ///
    /// - 当 `item_ids` 非空时仅导出指定条目；
    /// - 当 `item_ids` 为空时导出 `source_id`（或全部媒体源）下的所有顶层电影与剧集。
    pub async fn batch_write_nfo(
        &self,
        item_ids: Vec<MediaItemId>,
        source_id: Option<SourceId>,
        overwrite: bool,
        include_episodes: bool,
        include_artwork: bool,
    ) -> Result<BatchNfoExportReport> {
        let targets = if item_ids.is_empty() {
            self.library
                .list_top_level_item_ids_for_source(source_id, 2000)
                .await?
        } else {
            item_ids
        };

        let mut summary = BatchNfoExportReport::default();
        for id in targets {
            match self
                .write_nfo_bundle_for_item(id, overwrite, include_episodes, include_artwork)
                .await
            {
                Ok(rep) => {
                    match rep.main_outcome {
                        NfoWriteOutcome::Written => summary.written += 1,
                        NfoWriteOutcome::SkippedExisting => summary.skipped += 1,
                    }
                    summary.episodes_written += rep.episodes_written;
                    summary.artwork_written += rep.artwork_written;
                }
                Err(err) => {
                    summary.failed += 1;
                    if summary.errors.len() < 50 {
                        summary
                            .errors
                            .push(format!("item {}: {}", id.0, err.message));
                    }
                }
            }
        }

        Ok(summary)
    }

    async fn populate_nfo_ids_genres_credits(&self, item_id: MediaItemId, doc: &mut NfoDocument) {
        if let Ok((tmdb_id, imdb_id, bangumi_id)) =
            self.library.get_item_external_ids(item_id).await
        {
            if doc.tmdb_id.is_none() {
                doc.tmdb_id = tmdb_id;
            }
            if doc.imdb_id.is_none() {
                doc.imdb_id = imdb_id;
            }
            if doc.bangumi_id.is_none() {
                doc.bangumi_id = bangumi_id;
            }
        }
        if let Ok(genres) = self.library.list_item_genres(item_id).await {
            doc.genres = genres;
        }
        if let Ok(credits) = self.library.list_item_credits(item_id).await {
            for credit in credits {
                match credit.role {
                    fira_library::CreditRole::Director => doc.directors.push(credit.name),
                    fira_library::CreditRole::Writer => doc.writers.push(credit.name),
                    fira_library::CreditRole::Studio => doc.studios.push(credit.name),
                    fira_library::CreditRole::Actor => doc.actors.push(NfoActor {
                        name: credit.name,
                        role: credit.character_name,
                        order: Some(credit.position),
                        // 仅保留公开 HTTP(S) 头像地址，严禁把本机磁盘缓存路径泄漏写入 `.nfo` 文件。
                        thumb: sanitize_actor_thumb_for_nfo(credit.profile_image_path.as_deref()),
                    }),
                    fira_library::CreditRole::Producer | fira_library::CreditRole::Crew => {}
                }
            }
        }
    }
}

fn build_tmm_nfo_document(summary: &MediaItemSummary) -> NfoDocument {
    let mut doc = match summary.kind {
        MediaKind::Series => NfoDocument::tvshow(&summary.title),
        MediaKind::Season => NfoDocument::season(summary.season_no.unwrap_or(1), &summary.title),
        MediaKind::Episode => NfoDocument::episode(
            summary.season_no.unwrap_or(1),
            summary.episode_no.unwrap_or(1),
            &summary.title,
        ),
        MediaKind::Movie | MediaKind::Other => NfoDocument::movie(&summary.title),
    };
    doc.original_title = summary.original_title.clone();
    doc.plot = summary.overview.clone();
    doc.year = summary.year;
    doc.rating = summary.rating;
    if summary.duration_ms >= 60_000 {
        doc.runtime_minutes = Some((summary.duration_ms / 60_000) as u32);
    }

    let uid = summary.uid.0.as_str();
    if let Some(rest) = uid.strip_prefix("tmdb:") {
        let parts: Vec<&str> = rest.split(':').collect();
        if parts.len() >= 2 {
            if let Ok(id) = parts[1].parse::<i64>() {
                doc.tmdb_id = Some(id);
            }
        }
    } else if let Some(rest) = uid.strip_prefix("imdb:") {
        if !rest.trim().is_empty() {
            doc.imdb_id = Some(rest.trim().to_string());
        }
    } else if let Some(rest) = uid.strip_prefix("bangumi:") {
        if let Ok(id) = rest.trim().parse::<i64>() {
            doc.bangumi_id = Some(id);
        }
    }
    doc
}

fn resolve_tmm_nfo_rel_path(rel_path: &str, is_series_dir: bool) -> String {
    let normalized = rel_path.trim().replace('\\', "/");
    let parts: Vec<&str> = normalized.split('/').filter(|s| !s.is_empty()).collect();

    if is_series_dir {
        let mut dir_parts = if parts.len() > 1 {
            &parts[..parts.len() - 1]
        } else {
            &[][..]
        };
        // 向上剥离 `4K HDR` / `Season 01` / `第一季` 等子目录，定位至剧集根目录
        while let Some(&last) = dir_parts.last() {
            if fira_scanner::is_season_dir_name(last)
                || fira_scanner::smart_parser::is_generic_wrapper_dir(last)
            {
                dir_parts = &dir_parts[..dir_parts.len() - 1];
            } else {
                break;
            }
        }
        if dir_parts.is_empty() {
            return TVSHOW_NFO_FILENAME.to_string();
        }
        return format!("{}/{TVSHOW_NFO_FILENAME}", dir_parts.join("/"));
    }

    // 蓝光 BDMV / DVD VIDEO_TS 写回至光盘根目录 `movie.nfo`
    for marker in ["BDMV", "VIDEO_TS"] {
        if let Some(idx) = parts.iter().position(|p| p.eq_ignore_ascii_case(marker)) {
            let disc_root = &parts[..idx];
            if disc_root.is_empty() {
                return MOVIE_NFO_FILENAME.to_string();
            }
            return format!("{}/{MOVIE_NFO_FILENAME}", disc_root.join("/"));
        }
    }

    let file_name = parts.last().copied().unwrap_or(normalized.as_str());
    let nfo_name = nfo_filename_for_video(file_name);
    let parent = parent_dir_of_rel(&normalized);
    join_rel_dir(&parent, &nfo_name)
}

fn episode_thumb_rel_path(ep_rel_path: &str) -> String {
    let normalized = ep_rel_path.trim().replace('\\', "/");
    let parent = parent_dir_of_rel(&normalized);
    let file_name = normalized
        .rsplit_once('/')
        .map(|(_, f)| f)
        .unwrap_or(&normalized);
    let stem = Path::new(file_name)
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or(file_name);
    join_rel_dir(&parent, &format!("{stem}-thumb.jpg"))
}

fn parent_dir_of_rel(rel_path: &str) -> String {
    let normalized = rel_path.trim().replace('\\', "/");
    match normalized.rsplit_once('/') {
        Some((dir, _)) => dir.to_string(),
        None => String::new(),
    }
}

fn join_rel_dir(dir: &str, file: &str) -> String {
    let d = dir.trim_matches('/');
    if d.is_empty() {
        file.to_string()
    } else {
        format!("{d}/{file}")
    }
}

fn sanitize_actor_thumb_for_nfo(raw: Option<&str>) -> Option<String> {
    let trimmed = raw?.trim();
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        Some(trimmed.to_string())
    } else {
        None
    }
}

fn is_disc_rel_path(rel_path: &str) -> bool {
    let upper = rel_path.replace('\\', "/").to_ascii_uppercase();
    upper.contains("/BDMV/")
        || upper.starts_with("BDMV/")
        || upper.contains("/VIDEO_TS/")
        || upper.starts_with("VIDEO_TS/")
}

fn video_stem_from_rel(rel_path: &str) -> String {
    let normalized = rel_path.trim().replace('\\', "/");
    let file_name = normalized
        .rsplit_once('/')
        .map(|(_, f)| f)
        .unwrap_or(&normalized);
    Path::new(file_name)
        .file_stem()
        .and_then(|s| s.to_str())
        .filter(|s| !s.is_empty())
        .unwrap_or(file_name)
        .to_string()
}

/// 判断影片所在目录是否为根目录或包含多个视频文件的共享/扁平目录。
async fn is_shared_or_flat_movie_dir(
    dir_rel: &str,
    local_base: Option<&str>,
    remote_vfs: Option<&dyn Vfs>,
) -> bool {
    if dir_rel.trim().is_empty() {
        return true;
    }
    if let Some(base) = local_base {
        let dir_path = PathBuf::from(crate::join_local_path(base, dir_rel));
        if let Ok(read_dir) = std::fs::read_dir(&dir_path) {
            let mut video_count = 0usize;
            for entry in read_dir.flatten() {
                if entry.file_type().is_ok_and(|t| t.is_file()) {
                    let name = entry.file_name().to_string_lossy().to_string();
                    if fira_scanner::is_video_file(&name) {
                        video_count += 1;
                        if video_count > 1 {
                            return true;
                        }
                    }
                }
            }
        }
        return false;
    }
    if let Some(vfs) = remote_vfs {
        if let Some(vpath) = VfsPath::parse(dir_rel) {
            if let Ok(entries) = vfs.list_dir(&vpath).await {
                let video_count = entries
                    .iter()
                    .filter(|e| {
                        e.meta.kind == fira_vfs::EntryKind::File
                            && e.path.file_name().is_some_and(fira_scanner::is_video_file)
                    })
                    .count();
                return video_count > 1;
            }
        }
    }
    false
}

fn has_local_artwork_file(path: Option<&str>) -> bool {
    let Some(p) = path.map(str::trim).filter(|s| !s.is_empty()) else {
        return false;
    };
    if p.starts_with("http://") || p.starts_with("https://") {
        return false;
    }
    Path::new(p).is_file()
}

fn load_local_artwork_as_jpeg(path: &str) -> Option<Vec<u8>> {
    let trimmed = path.trim();
    if trimmed.is_empty() || trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        return None;
    }
    let raw = std::fs::read(trimmed).ok()?;
    if raw.is_empty() {
        return None;
    }
    fira_enrich::transcode_to_jpeg(&raw).ok()
}

async fn write_sidecar_bytes(
    local_base: Option<&str>,
    remote_vfs: Option<&dyn Vfs>,
    rel_path: &str,
    data: &[u8],
    overwrite: bool,
) -> Result<NfoWriteOutcome> {
    if let Some(base) = local_base {
        let target = PathBuf::from(crate::join_local_path(base, rel_path));
        if !overwrite && target.exists() {
            return Ok(NfoWriteOutcome::SkippedExisting);
        }
        write_bytes_atomic_local(&target, data)?;
        return Ok(NfoWriteOutcome::Written);
    }

    let vfs = remote_vfs.ok_or_else(|| FiraError::internal("remote vfs unavailable"))?;
    if !vfs.capabilities().writable {
        return Err(FiraError::new(
            ErrorCode::Unsupported,
            "target VFS source is read-only",
        ));
    }
    let vpath = VfsPath::parse(rel_path)
        .ok_or_else(|| FiraError::invalid(format!("invalid sidecar path: {rel_path}")))?;
    if !overwrite && vfs.stat(&vpath).await.is_ok() {
        return Ok(NfoWriteOutcome::SkippedExisting);
    }
    vfs.write_atomic(&vpath, Bytes::copy_from_slice(data))
        .await?;
    Ok(NfoWriteOutcome::Written)
}

fn write_bytes_atomic_local(path: &Path, data: &[u8]) -> Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| FiraError::invalid("sidecar path has no parent directory"))?;
    std::fs::create_dir_all(parent)?;
    let seq = TMP_ART_COUNTER.fetch_add(1, Ordering::Relaxed);
    let file_name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("sidecar.jpg");
    let tmp_path = parent.join(format!(
        ".{file_name}.fira-tmp-{}-{seq}",
        std::process::id()
    ));
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&tmp_path)?;
    f.write_all(data)?;
    f.sync_all()?;
    drop(f);
    if path.exists() {
        let _ = std::fs::remove_file(path);
    }
    std::fs::rename(&tmp_path, path)?;
    Ok(())
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn writes_tmm_series_bundle_with_tvshow_episode_nfos_and_jpeg_sidecars() {
        let base_dir =
            std::env::temp_dir().join(format!("fira_tmm_nfo_bundle_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base_dir);
        let data_dir = base_dir.join("data");
        let media_dir = base_dir.join("media");
        let season_dir = media_dir.join("繁花 (2023)").join("Season 01");
        std::fs::create_dir_all(&season_dir).expect("mkdir season");
        std::fs::write(season_dir.join("S01E01.mkv"), b"ep1").expect("write ep1");
        std::fs::write(season_dir.join("S01E02.mkv"), b"ep2").expect("write ep2");

        // 构造一张合法 PNG 充当本地已缓存海报，验证导出时自动转码为 poster.jpg
        let poster_src = data_dir.join("cached_poster.png");
        std::fs::create_dir_all(&data_dir).expect("mkdir data");
        let tiny_png: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];
        std::fs::write(&poster_src, tiny_png).expect("write png");

        let core = FiraCore::open(&data_dir, None).await.expect("open core");
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "LocalTV".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");
        core.scan_source(sid, false).await.expect("scan");

        let items = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .expect("list series");
        assert_eq!(items.len(), 1);
        let series_id = items[0].id;

        core.library()
            .apply_enrich_metadata(
                series_id,
                fira_library::EnrichApplyPayload {
                    title: Some("繁花".into()),
                    original_title: Some("Blossoms Shanghai".into()),
                    year: Some(2023),
                    overview: Some("九十年代上海滩商海浮沉。".into()),
                    rating: Some(8.7),
                    poster_path: Some(poster_src.to_string_lossy().to_string()),
                    backdrop_path: Some(poster_src.to_string_lossy().to_string()),
                    tmdb_id: Some(209523),
                    bangumi_id: None,
                    accepted_candidate_id: None,
                    ..Default::default()
                },
            )
            .await
            .expect("apply enrich");

        let report = core
            .write_nfo_bundle_for_item(series_id, true, true, true)
            .await
            .expect("write bundle");
        assert_eq!(report.main_outcome, NfoWriteOutcome::Written);
        assert_eq!(report.episodes_written, 2);
        assert_eq!(report.artwork_written, 2);

        let show_root = media_dir.join("繁花 (2023)");
        let tvshow_nfo = std::fs::read_to_string(show_root.join("tvshow.nfo")).expect("tvshow");
        assert!(tvshow_nfo.contains("<title>繁花</title>"));
        assert!(tvshow_nfo.contains("209523"));
        assert!(show_root.join("poster.jpg").exists());
        assert!(show_root.join("fanart.jpg").exists());
        assert!(season_dir.join("S01E01.nfo").exists());
        assert!(season_dir.join("S01E02.nfo").exists());

        // 验证 JPEG 魔数
        let poster_bytes = std::fs::read(show_root.join("poster.jpg")).expect("poster");
        assert_eq!(&poster_bytes[..3], &[0xFF, 0xD8, 0xFF]);

        // 二次不覆写导出应全部跳过
        let batch = core
            .batch_write_nfo(vec![], Some(sid), false, true, true)
            .await
            .expect("batch");
        assert_eq!(batch.written, 0);
        assert_eq!(batch.skipped, 1);
        assert_eq!(batch.failed, 0);

        // season.nfo 也应已写入季目录
        assert!(
            season_dir.join("season.nfo").exists(),
            "series NFO export should emit season.nfo inside season folder"
        );

        let _ = std::fs::remove_dir_all(&base_dir);
    }

    #[tokio::test]
    async fn nfo_flat_folder_uses_stem_artwork_and_strips_local_actor_thumb() {
        let base_dir = std::env::temp_dir().join(format!(
            "fira_tmm_flat_nfo_test_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base_dir);
        let data_dir = base_dir.join("data");
        let media_dir = base_dir.join("movies");
        std::fs::create_dir_all(&media_dir).unwrap();

        // Shared flat directory containing TWO distinct movies
        std::fs::write(media_dir.join("MovieA.2020.mkv"), b"movie-a").unwrap();
        std::fs::write(media_dir.join("MovieB.2021.mkv"), b"movie-b").unwrap();

        let poster_src = base_dir.join("poster_src.png");
        let tiny_png: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00,
            0x00, 0x90, 0x77, 0x53, 0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, 0x08,
            0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];
        std::fs::write(&poster_src, tiny_png).unwrap();

        let core = FiraCore::open(&data_dir, None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "FlatMovies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let movies = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap();
        let movie_a = movies
            .iter()
            .find(|m| m.title.contains("MovieA"))
            .expect("MovieA");
        core.library()
            .apply_enrich_metadata(
                movie_a.id,
                fira_library::EnrichApplyPayload {
                    poster_path: Some(poster_src.to_string_lossy().to_string()),
                    backdrop_path: Some(poster_src.to_string_lossy().to_string()),
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        core.library()
            .upsert_item_credits(
                movie_a.id,
                vec![
                    fira_library::CreditInput {
                        name: "Local Cached Actor".into(),
                        original_name: None,
                        tmdb_id: None,
                        biography: None,
                        profile_image_path: Some("/var/cache/fira/actor.webp".into()),
                        role: fira_library::CreditRole::Actor,
                        character_name: Some("Lead".into()),
                        position: 0,
                    },
                    fira_library::CreditInput {
                        name: "Public Url Actor".into(),
                        original_name: None,
                        tmdb_id: None,
                        biography: None,
                        profile_image_path: Some("https://image.tmdb.org/t/p/w185/abc.jpg".into()),
                        role: fira_library::CreditRole::Actor,
                        character_name: Some("Support".into()),
                        position: 1,
                    },
                ],
            )
            .await
            .unwrap();

        let report = core
            .write_nfo_bundle_for_item(movie_a.id, true, false, true)
            .await
            .unwrap();
        assert_eq!(report.main_outcome, NfoWriteOutcome::Written);
        // Flat folder MUST use `<stem>-poster.jpg` & `<stem>-fanart.jpg` instead of clobbering `poster.jpg`
        assert!(media_dir.join("MovieA.2020-poster.jpg").exists());
        assert!(media_dir.join("MovieA.2020-fanart.jpg").exists());
        assert!(!media_dir.join("poster.jpg").exists());
        assert!(!media_dir.join("fanart.jpg").exists());

        let nfo = std::fs::read_to_string(media_dir.join("MovieA.2020.nfo")).unwrap();
        assert!(
            !nfo.contains("/var/cache/fira"),
            "local cache path must be stripped from NfoActor.thumb: {nfo}"
        );
        assert!(nfo.contains("https://image.tmdb.org/t/p/w185/abc.jpg"));

        let _ = std::fs::remove_dir_all(&base_dir);
    }
}
