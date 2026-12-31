// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Blu-ray 蓝光原盘菜单装配与增强 `.strm` 直链代理播放（`FiraCore` 装配层）。
//!
//! 将 `fira-scanner` 的 [`fira_scanner::bdmv`] 与 [`fira_scanner::strm`] 统一接入 `FiraCore`：
//! - 本地与远端 NAS（SMB / WebDAV / NFS / SFTP）蓝光原盘目录扫描与 Kodi 级菜单分类
//!   （`main_feature` / `alternate_editions` / `extras`、`STN_table` 音轨与 PGS 字幕、章节表）；
//! - 本地原盘返回直连 `.m2ts` 片段路径与 `bd://<playlist_id>/<disc_root>` 原生菜单 URI，
//!   远端 NAS 原盘自动将多片段 `.m2ts` 经本机 `127.0.0.1` [`crate::LoopbackStreamProxy`] 注册为无缝回环流；
//! - 增强型 `.strm` 快捷方式解析（支持 `#KODIPROP:`、`#EXTVLCOPT:` 与管道头），
//!   携带自定义请求头的远端流自动经回环代理注入 `User-Agent` / `Referer` 等请求头。

use crate::FiraCore;
use fira_library::{MediaItemDetail, SourceRecord};
use fira_scanner::bdmv::{inspect_bdmv_disc, BdmvChapter, BdmvDiscMenu, BdmvPlaylist};
use fira_scanner::strm::parse_strm_bytes;
use fira_types::{
    ExternalSubtitleTarget, FiraError, MediaItemId, MediaStreamInfo, PlaybackTarget, Result,
    SourceId, SourceKind,
};
use fira_vfs::{EntryKind, IsoFilesystemKind, IsoVfs, LocalVfs, Vfs, VfsPath};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// 单个 `.strm` 文件允许读取的最大字节数（256 KiB）。
const MAX_STRM_FILE_BYTES: u64 = 256 * 1024;

/// 蓝光原盘单个播放列表解析后的可执行播放计划。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BlurayPlaybackPlan {
    /// 选中的 `.mpls` 播放列表编号（如 `0` 对应 `00000.mpls`）。
    pub playlist_id: u32,
    /// 播放列表文件名（如 `"00000.mpls"`）。
    pub playlist_name: String,
    /// 光盘标题（来自 `BDMV/META/DL/bdmt_*.xml`，可选）。
    pub disc_title: Option<String>,
    /// 本机原盘直连 `libmpv` / `libbluray` URI（如 `bd://0/<disc_root>`；远端 NAS 为 `None`）。
    pub native_bd_uri: Option<String>,
    /// 无需 `libbluray` 即可在全平台 `libmpv` 直接播放的统一地址：
    /// - 单片段本机原盘为直连 `.m2ts` 文件路径（`via_proxy = false`）；
    /// - 多片段无缝分支（Seamless Branching）本机原盘或远端 NAS 原盘为 `127.0.0.1` 回环拼接流
    ///   （`StreamBacking::Concat`，支持跨片段 HTTP Range 拖拽，`via_proxy = true`）。
    pub playable_uri: String,
    /// [`Self::playable_uri`] 是否经由本机 `127.0.0.1` 回环代理提供。
    pub via_proxy: bool,
    /// 按播放顺序排列的 `.m2ts` 片段地址（本机为绝对路径，远端 NAS 为 `127.0.0.1` 回环代理 URL）。
    pub segment_urls: Vec<String>,
    /// 播放列表完整章节列表（毫秒级精确跳转点）。
    pub chapters: Vec<BdmvChapter>,
    /// 播放列表总时长（毫秒）。
    pub duration_ms: u64,
}

/// 光盘镜像（`.iso`）内识别出的影片结构类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RemoteIsoDiscKind {
    /// 蓝光原盘（`BDMV/PLAYLIST/*.mpls` + `BDMV/STREAM/*.m2ts`）。
    BlurayBdmv,
    /// DVD-Video 原盘（`VIDEO_TS/VTS_XX_Y.VOB`）。
    DvdVideoTs,
}

/// 远端 NAS `.iso`（蓝光 / DVD）免下载直链串流播放计划。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteIsoPlaybackPlan {
    /// 识别出的光盘结构类型（蓝光 BDMV 或 DVD VIDEO_TS）。
    pub disc_kind: RemoteIsoDiscKind,
    /// 底层光盘文件系统标识（`"udf"` / `"iso9660_joliet"` / `"iso9660"`）。
    pub filesystem: String,
    /// 光盘标题（来自 `bdmt_*.xml` 或光盘卷标）。
    pub disc_title: Option<String>,
    /// 副标题描述（如 `"00800.mpls"` 或 `"VIDEO_TS / VTS_01"`）。
    pub subtitle: String,
    /// 选中的蓝光 `.mpls` 播放列表编号（DVD 为 `None`）。
    pub playlist_id: Option<u32>,
    /// 经由本机 `127.0.0.1` 回环代理拼接后的无缝可 Seek 播放 URL。
    pub playable_uri: String,
    /// 容器格式（`"m2ts"` 或 `"vob"`）。
    pub container: String,
    /// 选中主正片拼接流的总字节数。
    pub total_bytes: u64,
    /// 播放列表总时长（毫秒；DVD 无 IFO 时长解析时为 `0`）。
    pub duration_ms: u64,
    /// 组成主正片的各个虚拟段回环 URL（`.m2ts` 或 `.VOB`）。
    pub segment_urls: Vec<String>,
    /// 蓝光章节表（DVD 为空）。
    pub chapters: Vec<BdmvChapter>,
}

/// 增强型 `.strm` 快捷方式解析与代理装配结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResolvedStrmPlayback {
    /// 最终交给播放器打开的播放地址（含自定义头的远端 URL 自动走 `127.0.0.1` 回环代理）。
    pub uri: String,
    /// `.strm` 文件中解析出的原始目标 URL 或相对路径。
    pub raw_target: String,
    /// 是否经由本机 `127.0.0.1` 回环代理转发。
    pub via_proxy: bool,
    /// 提取的自定义 HTTP 请求头列表（`User-Agent`、`Referer` 等）。
    pub headers: Vec<(String, String)>,
    /// 原始 `#KODIPROP:` 属性键值集合。
    pub kodi_props: BTreeMap<String, String>,
}

impl FiraCore {
    /// 扫描本机蓝光原盘目录（支持传入光盘根目录或直接传入 `BDMV` 目录），返回完整 [`BdmvDiscMenu`]。
    pub async fn inspect_bluray_local(&self, dir_path: &Path) -> Result<BdmvDiscMenu> {
        let (disc_root, vfs_root) = normalize_local_bdmv_root(dir_path)?;
        let vfs = LocalVfs::new(&disc_root)?;
        inspect_bdmv_disc(&vfs, &vfs_root).await
    }

    /// 扫描任意文件系统媒体源（本机 / SMB / WebDAV / NFS / SFTP）中的蓝光原盘目录或 `.iso` 镜像，
    /// 返回完整 [`BdmvDiscMenu`]。
    pub async fn inspect_bluray_source(
        &self,
        source_id: SourceId,
        rel_path: &str,
    ) -> Result<BdmvDiscMenu> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "Blu-ray BDMV inspection is only supported on filesystem sources",
            ));
        }
        let vfs = self.vfs_for_source(&source.config)?;
        let raw_vpath = parse_rel_or_root(rel_path)?;
        if is_disc_iso_path(raw_vpath.as_str()) {
            let iso_vfs = IsoVfs::open(vfs, raw_vpath).await?;
            return inspect_bdmv_disc(&iso_vfs, &VfsPath::root()).await;
        }
        let vpath = normalize_vfs_bdmv_root(&raw_vpath);
        inspect_bdmv_disc(vfs.as_ref(), &vpath).await
    }

    /// 为本机蓝光原盘生成播放计划（返回通用 `playable_uri`、`bd://` 原生 URI、按序 `.m2ts` 路径与章节表）。
    ///
    /// - 单片段 `.mpls`：`playable_uri` 直接指向该 `.m2ts` 本地路径（`via_proxy = false`）；
    /// - 多片段无缝分支 `.mpls`：`playable_uri` 通过本机 `LoopbackStreamProxy::register_concat_video`
    ///   拼接为单一可 Range 拖拽的 `video/mp2t` 回环流（`via_proxy = true`），无需 `libbluray`。
    /// - 当 `playlist_id` 为 `None` 时自动选择智能识别的 `main_feature`。
    pub async fn resolve_bluray_playlist_local(
        &self,
        dir_path: &Path,
        playlist_id: Option<u32>,
    ) -> Result<BlurayPlaybackPlan> {
        self.resolve_bluray_playlist_local_with_source(dir_path, playlist_id, None)
            .await
    }

    async fn resolve_bluray_playlist_local_with_source(
        &self,
        dir_path: &Path,
        playlist_id: Option<u32>,
        source_id: Option<SourceId>,
    ) -> Result<BlurayPlaybackPlan> {
        let (disc_root, _) = normalize_local_bdmv_root(dir_path)?;
        let menu = self.inspect_bluray_local(&disc_root).await?;
        let selected = pick_playlist_from_menu(&menu, playlist_id)?;
        let resolved_id = selected.playlist_id.unwrap_or(0);

        if selected.play_items.is_empty() {
            return Err(FiraError::not_found(
                "Blu-ray playlist contains no playable .m2ts stream clips",
            ));
        }

        let stream_dir = disc_root.join("BDMV").join("STREAM");
        let segment_urls: Vec<String> = selected
            .play_items
            .iter()
            .map(|item| normalize_path_for_uri(&stream_dir.join(&item.clip_file_name)))
            .collect();

        let (playable_uri, via_proxy) = if selected.play_items.len() == 1 {
            (segment_urls[0].clone(), false)
        } else {
            let local_vfs: Arc<dyn Vfs> = Arc::new(LocalVfs::new(&disc_root)?);
            let mut concat_segments = Vec::with_capacity(selected.play_items.len());
            let mut seg_paths = Vec::with_capacity(selected.play_items.len());
            let mut total_size = 0u64;
            let mut all_sizes_known = true;
            for item in &selected.play_items {
                let rel_clip = format!("BDMV/STREAM/{}", item.clip_file_name);
                let clip_vpath = VfsPath::parse(&rel_clip).ok_or_else(|| {
                    FiraError::invalid(format!("invalid clip name: {}", item.clip_file_name))
                })?;
                let size_hint = std::fs::metadata(stream_dir.join(&item.clip_file_name))
                    .ok()
                    .map(|m| m.len());
                if let Some(sz) = size_hint {
                    total_size = total_size.saturating_add(sz);
                } else {
                    all_sizes_known = false;
                }
                seg_paths.push(rel_clip);
                concat_segments.push((clip_vpath, size_hint));
            }
            let stream_name = format!(
                "{}.m2ts",
                selected
                    .name
                    .strip_suffix(".mpls")
                    .or_else(|| selected.name.strip_suffix(".MPLS"))
                    .unwrap_or(&selected.name)
            );
            let disc_label = normalize_path_for_uri(&disc_root);
            let cache_key = (all_sizes_known && total_size > 0).then(|| {
                let sid = source_id.map(|s| s.0).unwrap_or(0);
                format!(
                    "concat:s{sid}:{disc_label}:{}:{total_size}",
                    seg_paths.join("|")
                )
            });
            let concat_url = self
                .proxy
                .register_concat_video_cached(
                    local_vfs,
                    concat_segments,
                    Some(stream_name),
                    cache_key,
                )
                .await?;
            (concat_url, true)
        };

        let native_bd_uri = Some(format_bd_uri(resolved_id, &disc_root));

        Ok(BlurayPlaybackPlan {
            playlist_id: resolved_id,
            playlist_name: selected.name.clone(),
            disc_title: menu.disc_title.clone(),
            native_bd_uri,
            playable_uri,
            via_proxy,
            segment_urls,
            chapters: selected.chapters.clone(),
            duration_ms: selected.total_duration_ms,
        })
    }

    /// 为任意文件系统媒体源上的蓝光原盘生成播放计划。
    ///
    /// - 本机源单片段直连 `.m2ts`，多片段经 `LoopbackStreamProxy` 无缝拼接；
    /// - SMB / WebDAV / NFS / SFTP 远端源自动通过 `LoopbackStreamProxy` 注册单片段或多片段无缝拼接流。
    pub async fn resolve_bluray_playlist_source(
        &self,
        source_id: SourceId,
        rel_path: &str,
        playlist_id: Option<u32>,
    ) -> Result<BlurayPlaybackPlan> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "Blu-ray BDMV playback is only supported on filesystem sources",
            ));
        }

        if source.config.kind == SourceKind::Local && !is_disc_iso_path(rel_path) {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full_dir = if rel_path.trim().is_empty() {
                PathBuf::from(base)
            } else {
                PathBuf::from(crate::join_local_path(base, rel_path))
            };
            return self
                .resolve_bluray_playlist_local_with_source(&full_dir, playlist_id, Some(source_id))
                .await;
        }

        let vfs = self.vfs_for_playback(&source.config)?;
        let raw_vpath = parse_rel_or_root(rel_path)?;
        if is_disc_iso_path(raw_vpath.as_str()) {
            let disc_label = raw_vpath.as_str().to_string();
            let iso_vfs: Arc<dyn Vfs> = Arc::new(IsoVfs::open(vfs, raw_vpath).await?);
            return self
                .resolve_bluray_playlist_in_vfs(
                    iso_vfs,
                    &VfsPath::root(),
                    playlist_id,
                    true,
                    Some(source_id),
                    Some(&disc_label),
                )
                .await;
        }
        let disc_label = raw_vpath.as_str().to_string();
        let root_vpath = normalize_vfs_bdmv_root(&raw_vpath);
        self.resolve_bluray_playlist_in_vfs(
            vfs,
            &root_vpath,
            playlist_id,
            false,
            Some(source_id),
            Some(&disc_label),
        )
        .await
    }

    async fn resolve_bluray_playlist_in_vfs(
        &self,
        vfs: Arc<dyn Vfs>,
        root_vpath: &VfsPath,
        playlist_id: Option<u32>,
        force_concat: bool,
        source_id: Option<SourceId>,
        disc_label: Option<&str>,
    ) -> Result<BlurayPlaybackPlan> {
        let menu = inspect_bdmv_disc(vfs.as_ref(), root_vpath).await?;
        let selected = pick_playlist_from_menu(&menu, playlist_id)?;
        let resolved_id = selected.playlist_id.unwrap_or(0);

        if selected.play_items.is_empty() {
            return Err(FiraError::not_found(
                "Blu-ray playlist contains no playable .m2ts stream clips",
            ));
        }

        let bdmv_dir = if root_vpath
            .file_name()
            .is_some_and(|n| n.eq_ignore_ascii_case("BDMV"))
        {
            root_vpath.clone()
        } else {
            root_vpath.join("BDMV")
        };
        let stream_dir = bdmv_dir.join("STREAM");

        let mut concat_segments = Vec::with_capacity(selected.play_items.len());
        let mut mtimes = Vec::with_capacity(selected.play_items.len());
        let mut total_size = 0u64;
        for item in &selected.play_items {
            let clip_vpath = stream_dir.join(&item.clip_file_name);
            let meta = vfs.stat(&clip_vpath).await?;
            total_size = total_size.saturating_add(meta.size);
            mtimes.push(meta.mtime_ms);
            concat_segments.push((clip_vpath, Some(meta.size)));
        }

        let disc_scope = disc_label.unwrap_or(root_vpath.as_str());
        let (playable_uri, segment_urls) = if !force_concat && concat_segments.len() == 1 {
            let (clip_vpath, size) = concat_segments.remove(0);
            let mtime_ms = mtimes.first().copied().unwrap_or(0);
            let cache_key = size.filter(|&s| s > 0).and_then(|s| {
                source_id.map(|sid| {
                    format!(
                        "vfs:s{}:{disc_scope}:{}:{s}:{mtime_ms}",
                        sid.0,
                        clip_vpath.as_str()
                    )
                })
            });
            let proxied = self
                .proxy
                .register_video_cached(vfs, clip_vpath, size, cache_key)
                .await?;
            (proxied.clone(), vec![proxied])
        } else {
            let stream_name = format!(
                "{}.m2ts",
                selected
                    .name
                    .strip_suffix(".mpls")
                    .or_else(|| selected.name.strip_suffix(".MPLS"))
                    .unwrap_or(&selected.name)
            );
            let clip_paths: Vec<String> = concat_segments
                .iter()
                .map(|(p, _)| p.as_str().to_string())
                .collect();
            let cache_key = (total_size > 0)
                .then(|| {
                    source_id.map(|sid| {
                        format!(
                            "concat:s{}:{disc_scope}:{}:{total_size}",
                            sid.0,
                            clip_paths.join("|")
                        )
                    })
                })
                .flatten();
            let concat_uri = self
                .proxy
                .register_concat_video_cached(vfs, concat_segments, Some(stream_name), cache_key)
                .await?;
            let descriptors = clip_paths
                .into_iter()
                .map(|p| format!("{concat_uri}#segment={p}"))
                .collect();
            (concat_uri, descriptors)
        };

        Ok(BlurayPlaybackPlan {
            playlist_id: resolved_id,
            playlist_name: selected.name.clone(),
            disc_title: menu.disc_title.clone(),
            native_bd_uri: None,
            playable_uri,
            via_proxy: true,
            segment_urls,
            chapters: selected.chapters.clone(),
            duration_ms: selected.total_duration_ms,
        })
    }

    /// 将任意底层 [`Vfs`] 上的 `.iso` 光盘镜像以纯只读 Range 方式挂载为 [`IsoVfs`]，
    /// 自动识别蓝光 `BDMV/PLAYLIST/*.mpls` 或 DVD `VIDEO_TS/VTS_XX_Y.VOB`，
    /// 并通过 [`crate::LoopbackStreamProxy::register_concat_video`] 注册为可即时 Seek 的回环串流。
    pub async fn prepare_remote_disc_playback(
        &self,
        backing_vfs: Arc<dyn Vfs>,
        iso_path: VfsPath,
        playlist_id: Option<u32>,
    ) -> Result<RemoteIsoPlaybackPlan> {
        self.prepare_remote_disc_playback_with_source(backing_vfs, iso_path, playlist_id, None)
            .await
    }

    async fn prepare_remote_disc_playback_with_source(
        &self,
        backing_vfs: Arc<dyn Vfs>,
        iso_path: VfsPath,
        playlist_id: Option<u32>,
        source_id: Option<SourceId>,
    ) -> Result<RemoteIsoPlaybackPlan> {
        let iso_label = iso_path.as_str().to_string();
        let iso_vfs = Arc::new(IsoVfs::open(backing_vfs, iso_path).await?);
        let fs_label = match iso_vfs.fs_kind() {
            IsoFilesystemKind::Udf => "udf",
            IsoFilesystemKind::Iso9660Joliet => "iso9660_joliet",
            IsoFilesystemKind::Iso9660 => "iso9660",
        }
        .to_string();
        let volume_label = iso_vfs
            .volume_label()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_string);

        // 1. 优先探测蓝光原盘 BDMV 结构
        let vfs_dyn: Arc<dyn Vfs> = iso_vfs.clone();
        if let Ok(menu) = inspect_bdmv_disc(vfs_dyn.as_ref(), &VfsPath::root()).await {
            if let Ok(selected) = pick_playlist_from_menu(&menu, playlist_id) {
                if !selected.play_items.is_empty() {
                    let stream_dir = VfsPath::root().join("BDMV").join("STREAM");
                    let mut concat_segments = Vec::with_capacity(selected.play_items.len());
                    let mut clip_paths = Vec::with_capacity(selected.play_items.len());
                    let mut total_bytes = 0u64;
                    for item in &selected.play_items {
                        let clip_vpath = stream_dir.join(&item.clip_file_name);
                        let meta = vfs_dyn.stat(&clip_vpath).await?;
                        clip_paths.push(clip_vpath.as_str().to_string());
                        concat_segments.push((clip_vpath, Some(meta.size)));
                        total_bytes = total_bytes.saturating_add(meta.size);
                    }
                    let stream_name = format!(
                        "{}.m2ts",
                        selected
                            .name
                            .strip_suffix(".mpls")
                            .or_else(|| selected.name.strip_suffix(".MPLS"))
                            .unwrap_or(&selected.name)
                    );
                    let cache_key = (total_bytes > 0)
                        .then(|| {
                            source_id.map(|sid| {
                                format!(
                                    "concat:s{}:{iso_label}:{}:{total_bytes}",
                                    sid.0,
                                    clip_paths.join("|")
                                )
                            })
                        })
                        .flatten();
                    let playable_uri = self
                        .proxy
                        .register_concat_video_cached(
                            vfs_dyn,
                            concat_segments,
                            Some(stream_name),
                            cache_key,
                        )
                        .await?;
                    let segment_urls = clip_paths
                        .into_iter()
                        .map(|p| format!("{playable_uri}#segment={p}"))
                        .collect();
                    let disc_title = menu
                        .disc_title
                        .as_deref()
                        .map(str::trim)
                        .filter(|t| {
                            !t.is_empty() && !fira_scanner::bdmv::is_generic_bdmv_disc_title(t)
                        })
                        .map(str::to_string)
                        .or(volume_label);
                    return Ok(RemoteIsoPlaybackPlan {
                        disc_kind: RemoteIsoDiscKind::BlurayBdmv,
                        filesystem: fs_label,
                        disc_title,
                        subtitle: selected.name.clone(),
                        playlist_id: selected.playlist_id,
                        playable_uri,
                        container: "m2ts".to_string(),
                        total_bytes,
                        duration_ms: selected.total_duration_ms,
                        segment_urls,
                        chapters: selected.chapters.clone(),
                    });
                }
            }
        }

        // 2. 回退探测 DVD-Video `VIDEO_TS/` 主标题 `.VOB` 序列
        if let Some((title_label, vob_segments)) =
            resolve_dvd_video_ts_segments(vfs_dyn.as_ref()).await?
        {
            let mut concat_segments = Vec::with_capacity(vob_segments.len());
            let mut vob_paths = Vec::with_capacity(vob_segments.len());
            let mut total_bytes = 0u64;
            for (vob_path, size) in vob_segments {
                vob_paths.push(vob_path.as_str().to_string());
                concat_segments.push((vob_path, Some(size)));
                total_bytes = total_bytes.saturating_add(size);
            }
            let stream_name = format!("{title_label}.vob");
            let cache_key = (total_bytes > 0)
                .then(|| {
                    source_id.map(|sid| {
                        format!(
                            "concat:s{}:{iso_label}:{}:{total_bytes}",
                            sid.0,
                            vob_paths.join("|")
                        )
                    })
                })
                .flatten();
            let playable_uri = self
                .proxy
                .register_concat_video_cached(
                    vfs_dyn,
                    concat_segments,
                    Some(stream_name),
                    cache_key,
                )
                .await?;
            let segment_urls = vob_paths
                .into_iter()
                .map(|p| format!("{playable_uri}#segment={p}"))
                .collect();
            return Ok(RemoteIsoPlaybackPlan {
                disc_kind: RemoteIsoDiscKind::DvdVideoTs,
                filesystem: fs_label,
                disc_title: volume_label,
                subtitle: format!("VIDEO_TS / {title_label}"),
                playlist_id: None,
                playable_uri,
                container: "vob".to_string(),
                total_bytes,
                duration_ms: 0,
                segment_urls,
                chapters: Vec::new(),
            });
        }

        Err(FiraError::not_found(
            "ISO disc image contains neither a playable Blu-ray BDMV playlist nor DVD VIDEO_TS title",
        ))
    }

    /// 为远端文件系统媒体源（SMB / WebDAV / NFS / SFTP / OpenList）上的 `.iso` 镜像解析直连回环串流计划。
    pub async fn resolve_remote_iso_playback(
        &self,
        source_id: SourceId,
        rel_path: &str,
        playlist_id: Option<u32>,
    ) -> Result<RemoteIsoPlaybackPlan> {
        let source = self.library.get_source(source_id).await?;
        if !source.config.kind.is_filesystem() {
            return Err(FiraError::unsupported(
                "Remote ISO streaming is only supported on filesystem sources",
            ));
        }
        let vfs = self.vfs_for_playback(&source.config)?;
        let iso_vpath = parse_rel_or_root(rel_path)?;
        if iso_vpath.is_root() {
            return Err(FiraError::invalid("ISO file path cannot be empty"));
        }
        self.prepare_remote_disc_playback_with_source(vfs, iso_vpath, playlist_id, Some(source_id))
            .await
    }

    /// 将远端 `.iso` 解析结果装配为统一的 [`PlaybackTarget`]（供 `resolve_remote_file_playback`
    /// 与 `resolve_playback_with_selected_file` 复用）。
    #[allow(clippy::too_many_arguments)]
    pub(crate) async fn resolve_remote_iso_playback_target(
        &self,
        source_id: SourceId,
        rel_path: &str,
        item_id: MediaItemId,
        item_uid: String,
        fallback_title: String,
        resume_position_ms: u64,
        fallback_duration_ms: u64,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        external_subtitles: Vec<ExternalSubtitleTarget>,
    ) -> Result<PlaybackTarget> {
        let plan = self
            .resolve_remote_iso_playback(source_id, rel_path, None)
            .await?;
        let title = plan
            .disc_title
            .as_deref()
            .map(str::trim)
            .filter(|t| !t.is_empty() && !fira_scanner::bdmv::is_generic_bdmv_disc_title(t))
            .map(str::to_string)
            .unwrap_or(fallback_title);
        Ok(PlaybackTarget {
            item_id,
            item_uid,
            title,
            subtitle: Some(plan.subtitle),
            uri: plan.playable_uri,
            via_proxy: true,
            container: plan.container,
            size_bytes: plan.total_bytes,
            resume_position_ms,
            duration_ms: if plan.duration_ms > 0 {
                plan.duration_ms
            } else {
                fallback_duration_ms
            },
            dolby_vision_profile: dv_profile,
            dolby_vision_compat_id: dv_compat_id,
            external_subtitles,
        })
    }

    /// 为片库中的蓝光原盘条目切换并解析指定播放列表（`playlist_id` 为空时选择主正片），
    /// 自动遵守当前激活家庭档案门禁并读取该档案的独立续播进度，
    /// 返回可直接交给 `libmpv` 播放的 [`PlaybackTarget`]（支持跨多 `.m2ts` 片段无缝拼接）。
    pub async fn resolve_playback_for_bluray_title(
        &self,
        item_id: MediaItemId,
        playlist_id: Option<u32>,
    ) -> Result<PlaybackTarget> {
        let active = self.get_active_profile().await?;
        self.resolve_playback_for_bluray_title_for_profile(item_id, playlist_id, active.id)
            .await
    }

    /// 按指定家庭档案为片库中的蓝光原盘条目切换并解析指定播放列表（`playlist_id` 为空时选择主正片）。
    pub async fn resolve_playback_for_bluray_title_for_profile(
        &self,
        item_id: MediaItemId,
        playlist_id: Option<u32>,
        profile_id: i64,
    ) -> Result<PlaybackTarget> {
        let detail = self
            .library
            .get_media_detail_for_profile(item_id, profile_id)
            .await?;
        let source_id = detail
            .source_id
            .ok_or_else(|| FiraError::not_found("media item has no linked source file"))?;
        let rel_path = detail
            .file_path
            .clone()
            .ok_or_else(|| FiraError::not_found("media item has no file path"))?;
        let streams = detail.streams.clone();
        let dv_profile = detail.dv_profile;
        let dv_compat_id = detail.dv_compat_id;
        self.resolve_bluray_playback_with_detail(
            detail,
            source_id,
            None,
            rel_path,
            streams,
            dv_profile,
            dv_compat_id,
            playlist_id,
        )
        .await
    }

    /// 使用已完成家庭档案校验与文件版本选定的 [`MediaItemDetail`] 解析蓝光播放目标，
    /// 避免二次无档案查询丢失家庭档案上下文或覆盖指定版本文件。
    #[allow(clippy::too_many_arguments)]
    pub(crate) async fn resolve_bluray_playback_with_detail(
        &self,
        detail: MediaItemDetail,
        source_id: SourceId,
        preloaded_source: Option<SourceRecord>,
        rel_path: String,
        streams: Vec<MediaStreamInfo>,
        dv_profile: Option<u8>,
        dv_compat_id: Option<u8>,
        playlist_id: Option<u32>,
    ) -> Result<PlaybackTarget> {
        let source = match preloaded_source {
            Some(rec) => rec,
            None => self.library.get_source(source_id).await?,
        };
        if !source.config.enabled {
            return Err(FiraError::not_found(format!(
                "media source {} is disabled",
                source_id
            )));
        }

        let plan = self
            .resolve_bluray_playlist_source(source_id, &rel_path, playlist_id)
            .await?;

        let mut external_subtitles = Vec::new();
        let mut seen_sub_paths = std::collections::HashSet::new();
        let mut remote_vfs = None;
        if source.config.kind == SourceKind::Local {
            if let Some(base) = source.config.addresses.first() {
                for s in streams.iter().filter(|s| s.is_external) {
                    if let Some(ref sp) = s.external_path {
                        seen_sub_paths.insert(sp.replace('\\', "/").to_ascii_lowercase());
                        external_subtitles.push(ExternalSubtitleTarget {
                            title: s.title.clone().unwrap_or_else(|| sp.clone()),
                            language: s.language.clone(),
                            format: s.codec.clone(),
                            uri: crate::join_local_path(base, sp),
                        });
                    }
                }
            }
        } else if let Ok(vfs) = self.vfs_for_playback(&source.config) {
            for s in streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    seen_sub_paths.insert(sp.replace('\\', "/").to_ascii_lowercase());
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
            remote_vfs = Some(vfs);
        }

        // 实时扫描蓝光光盘根目录（及 Subs/Subtitles）下的外挂字幕并与 media_stream 去重，
        // 确保新下载或手工放入的侧车字幕免全量重扫立即可见。
        let live_subs = self
            .discover_live_sidecar_subtitles(&source.config, remote_vfs, &rel_path, &seen_sub_paths)
            .await;
        external_subtitles.extend(live_subs);

        let title = plan
            .disc_title
            .as_deref()
            .map(str::trim)
            .filter(|t| !t.is_empty() && !fira_scanner::bdmv::is_generic_bdmv_disc_title(t))
            .map(str::to_string)
            .unwrap_or(detail.summary.title);
        Ok(PlaybackTarget {
            item_id: detail.summary.id,
            item_uid: detail.summary.uid.0,
            title,
            subtitle: Some(plan.playlist_name),
            uri: plan.playable_uri,
            via_proxy: plan.via_proxy,
            container: "m2ts".to_string(),
            size_bytes: detail.file_size,
            resume_position_ms: crate::compute_resume_position_ms(
                detail.summary.position_ms,
                detail.summary.is_watched,
                false,
            ),
            duration_ms: if plan.duration_ms > 0 {
                plan.duration_ms
            } else {
                detail.summary.duration_ms
            },
            dolby_vision_profile: dv_profile,
            dolby_vision_compat_id: dv_compat_id,
            external_subtitles,
        })
    }

    /// 解析本机 `.strm` 文件（支持 `#KODIPROP:`、`#EXTVLCOPT:` 与管道头），
    /// 若指向含自定义请求头的远端 HTTP/HTTPS 流则自动经本机回环代理注入请求头。
    pub async fn resolve_strm_local(&self, file_path: &Path) -> Result<ResolvedStrmPlayback> {
        let meta = std::fs::metadata(file_path)?;
        if !meta.is_file() {
            return Err(FiraError::invalid("strm path is not a file"));
        }
        if meta.len() > MAX_STRM_FILE_BYTES {
            return Err(FiraError::invalid("strm file exceeds 256 KiB size limit"));
        }
        let bytes = std::fs::read(file_path)?;
        let parsed = parse_strm_bytes(&bytes)?;

        let headers: Vec<(String, String)> = parsed.headers.into_iter().collect();

        if parsed.is_remote {
            if !headers.is_empty() {
                let proxy_url = self
                    .proxy
                    .register_remote_http_stream(parsed.target_url.clone(), headers.clone())
                    .await?;
                return Ok(ResolvedStrmPlayback {
                    uri: proxy_url,
                    raw_target: parsed.target_url,
                    via_proxy: true,
                    headers,
                    kodi_props: parsed.kodi_props,
                });
            }
            return Ok(ResolvedStrmPlayback {
                uri: parsed.target_url.clone(),
                raw_target: parsed.target_url,
                via_proxy: false,
                headers: Vec::new(),
                kodi_props: parsed.kodi_props,
            });
        }

        // 安全相对路径：解析到 `.strm` 同级目录
        let base_dir = file_path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or_else(|| Path::new("."));
        let mut resolved = base_dir.to_path_buf();
        for seg in parsed.target_url.split('/').filter(|s| !s.is_empty()) {
            resolved.push(seg);
        }
        Ok(ResolvedStrmPlayback {
            uri: resolved.to_string_lossy().to_string(),
            raw_target: parsed.target_url,
            via_proxy: false,
            headers,
            kodi_props: parsed.kodi_props,
        })
    }
}

fn normalize_local_bdmv_root(dir_path: &Path) -> Result<(PathBuf, VfsPath)> {
    // 兼容传入光盘根目录、`BDMV` 目录、或指向 `BDMV/index.bdmv` / `BDMV\STREAM\00001.m2ts` 的文件路径
    let base_dir = if dir_path.is_file() {
        dir_path
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .ok_or_else(|| FiraError::not_found("Blu-ray path has no parent folder"))?
    } else if dir_path.is_dir() {
        dir_path
    } else {
        return Err(FiraError::not_found(
            "Blu-ray directory does not exist or is not a folder",
        ));
    };

    for ancestor in base_dir.ancestors() {
        if ancestor
            .file_name()
            .and_then(|s| s.to_str())
            .is_some_and(|n| n.eq_ignore_ascii_case("BDMV"))
        {
            let parent = ancestor
                .parent()
                .filter(|p| !p.as_os_str().is_empty())
                .ok_or_else(|| FiraError::invalid("BDMV folder has no parent directory"))?;
            return Ok((parent.to_path_buf(), VfsPath::root()));
        }
    }

    Ok((base_dir.to_path_buf(), VfsPath::root()))
}

/// 将本机路径规范化为跨平台 POSIX `/` 风格字符串（剥离 Windows `\\?\` 前缀），
/// 确保 `bd://` URI 与 `.m2ts` 片段路径在 Windows 与 Linux 上行为一致。
pub(crate) fn normalize_path_for_uri(path: &Path) -> String {
    let raw = path.to_string_lossy();
    let stripped = if let Some(unc) = raw.strip_prefix(r"\\?\UNC\") {
        format!("//{}", unc.replace('\\', "/"))
    } else if let Some(rest) = raw.strip_prefix(r"\\?\") {
        rest.replace('\\', "/")
    } else {
        raw.replace('\\', "/")
    };
    // 保留裸盘符根目录（如 `D:/`）或 POSIX 根目录 `/`，去除普通目录尾部多余 `/`
    let is_bare_drive_root =
        stripped.len() == 3 && stripped.as_bytes()[1] == b':' && stripped.ends_with('/');
    if stripped == "/" || is_bare_drive_root {
        stripped
    } else {
        stripped.trim_end_matches('/').to_string()
    }
}

/// 构造跨平台 `bd://<playlist_id>/<disc_root>` URI（在 Windows 上自动将 `\` 转为 `/` 并剥离 `\\?\`）。
pub(crate) fn format_bd_uri(playlist_id: u32, disc_root: &Path) -> String {
    format!("bd://{playlist_id}/{}", normalize_path_for_uri(disc_root))
}

fn parse_rel_or_root(rel_path: &str) -> Result<VfsPath> {
    let normalized = rel_path.trim().replace('\\', "/");
    let trimmed = normalized.trim_matches('/');
    if trimmed.is_empty() {
        Ok(VfsPath::root())
    } else {
        VfsPath::parse(trimmed)
            .ok_or_else(|| FiraError::invalid(format!("invalid VFS relative path: {rel_path}")))
    }
}

/// 若 VFS 路径指向 `BDMV` 目录或其子路径（如 `Movies/Dune/BDMV/PLAYLIST/00800.mpls`），
/// 向上归一化为对应的光盘根目录，确保 `inspect_bdmv_disc` 能稳定找到 `BDMV/PLAYLIST`。
pub(crate) fn normalize_vfs_bdmv_root(vpath: &VfsPath) -> VfsPath {
    if vpath.is_root() {
        return VfsPath::root();
    }
    let parts: Vec<&str> = vpath.as_str().split('/').collect();
    if let Some(bdmv_idx) = parts.iter().position(|p| p.eq_ignore_ascii_case("BDMV")) {
        if bdmv_idx == 0 {
            return VfsPath::root();
        }
        if let Some(parent) = VfsPath::parse(&parts[..bdmv_idx].join("/")) {
            return parent;
        }
    }
    vpath.clone()
}

/// 判断路径是否为蓝光 BDMV 索引或播放列表文件（`.mpls` / `.bdmv`）。
pub(crate) fn is_bdmv_descriptor_path(path: &str) -> bool {
    let lower = path.trim().to_ascii_lowercase();
    lower.ends_with(".mpls") || lower.ends_with(".bdmv")
}

/// 若路径指向 `NNNNN.mpls`，提取其中的数字播放列表编号。
pub(crate) fn parse_mpls_playlist_id(path: &str) -> Option<u32> {
    let normalized = path.replace('\\', "/");
    let file_name = normalized.rsplit('/').next()?;
    let stem = file_name
        .strip_suffix(".mpls")
        .or_else(|| file_name.strip_suffix(".MPLS"))?;
    stem.parse::<u32>().ok()
}

/// 判断路径是否为光盘镜像文件（`.iso`）。
pub(crate) fn is_disc_iso_path(path: &str) -> bool {
    path.trim().to_ascii_lowercase().ends_with(".iso")
}

/// 解析 DVD `VIDEO_TS` 目录下的 `VTS_XX_Y.VOB` 文件名，返回 `(title_set, part_index)`。
fn parse_dvd_vts_vob_name(name: &str) -> Option<(u8, u8)> {
    let upper = name.to_ascii_uppercase();
    let rest = upper.strip_prefix("VTS_")?;
    let body = rest.strip_suffix(".VOB")?;
    let (vts_str, part_str) = body.split_once('_')?;
    if vts_str.len() != 2 || part_str.len() != 1 {
        return None;
    }
    let vts = vts_str.parse::<u8>().ok()?;
    let part = part_str.parse::<u8>().ok()?;
    if vts == 0 {
        return None;
    }
    Some((vts, part))
}

/// 在只读光盘 VFS 中探测 `VIDEO_TS/` 目录并选出主正片标题集（`VTS_XX_1..9.VOB` 中总字节数最大者）。
async fn resolve_dvd_video_ts_segments(
    vfs: &dyn Vfs,
) -> Result<Option<(String, Vec<(VfsPath, u64)>)>> {
    let video_ts_dir = VfsPath::root().join("VIDEO_TS");
    let entries = match vfs.list_dir(&video_ts_dir).await {
        Ok(list) => list,
        Err(_) => return Ok(None),
    };

    // 按标题集 XX 分组收集非菜单 VOB（Y >= 1）
    let mut title_sets: BTreeMap<u8, Vec<(u8, VfsPath, u64)>> = BTreeMap::new();
    let mut fallback_vob: Option<(String, VfsPath, u64)> = None;

    for entry in entries {
        if entry.meta.kind != EntryKind::File || entry.meta.size == 0 {
            continue;
        }
        let Some(name) = entry.path.file_name() else {
            continue;
        };
        if !name.to_ascii_uppercase().ends_with(".VOB") {
            continue;
        }
        if let Some((vts, part)) = parse_dvd_vts_vob_name(name) {
            if part >= 1 {
                title_sets
                    .entry(vts)
                    .or_default()
                    .push((part, entry.path, entry.meta.size));
                continue;
            }
        }
        let take_fallback = fallback_vob
            .as_ref()
            .is_none_or(|(_, _, sz)| entry.meta.size > *sz);
        if take_fallback {
            let stem = name
                .rsplit_once('.')
                .map(|(s, _)| s)
                .unwrap_or(name)
                .to_string();
            fallback_vob = Some((stem, entry.path, entry.meta.size));
        }
    }

    if let Some((best_vts, mut parts)) =
        title_sets
            .into_iter()
            .max_by(|(a_id, a_vec), (b_id, b_vec)| {
                let a_sum = a_vec
                    .iter()
                    .fold(0u64, |acc, (_, _, sz)| acc.saturating_add(*sz));
                let b_sum = b_vec
                    .iter()
                    .fold(0u64, |acc, (_, _, sz)| acc.saturating_add(*sz));
                a_sum.cmp(&b_sum).then_with(|| b_id.cmp(a_id))
            })
    {
        parts.sort_by_key(|(part, _, _)| *part);
        let segments = parts
            .into_iter()
            .map(|(_, path, size)| (path, size))
            .collect();
        return Ok(Some((format!("VTS_{best_vts:02}"), segments)));
    }

    if let Some((stem, path, size)) = fallback_vob {
        return Ok(Some((stem, vec![(path, size)])));
    }

    Ok(None)
}

fn pick_playlist_from_menu(menu: &BdmvDiscMenu, playlist_id: Option<u32>) -> Result<&BdmvPlaylist> {
    if let Some(target_id) = playlist_id {
        if let Some(ref mf) = menu.main_feature {
            if mf.playlist_id == Some(target_id) {
                return Ok(mf);
            }
        }
        if let Some(pl) = menu
            .alternate_editions
            .iter()
            .chain(menu.extras.iter())
            .find(|p| p.playlist_id == Some(target_id))
        {
            return Ok(pl);
        }
        return Err(FiraError::not_found(format!(
            "Blu-ray playlist {target_id:05}.mpls not found in disc menu"
        )));
    }

    menu.main_feature
        .as_ref()
        .or_else(|| menu.alternate_editions.first())
        .or_else(|| menu.extras.first())
        .ok_or_else(|| FiraError::not_found("no playable Blu-ray playlist found in BDMV folder"))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::http::{header, HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::get;
    use axum::Router;
    use fira_types::now_ms;

    fn temp_bdmv_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_bluray_{tag}_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// 构造一个最小合法的合成 `.mpls`（含多片段 PlayItem 与章节 PlayListMark）。
    fn build_synthetic_mpls(clips: &[(&str, u32, u32)], chapter_ticks: &[(u16, u32)]) -> Vec<u8> {
        let mut playlist_body = Vec::new();
        playlist_body.extend_from_slice(&0u16.to_be_bytes()); // reserved
        playlist_body.extend_from_slice(&(clips.len() as u16).to_be_bytes());
        playlist_body.extend_from_slice(&0u16.to_be_bytes()); // sub_path count

        for &(clip_id, in_t, out_t) in clips {
            let mut item = Vec::new();
            item.extend_from_slice(clip_id.as_bytes());
            item.extend_from_slice(b"M2TS");
            item.extend_from_slice(&[0u8, 0x01]); // reserved + flags (connection=1)
            item.push(0); // ref_to_stc_id
            item.extend_from_slice(&in_t.to_be_bytes());
            item.extend_from_slice(&out_t.to_be_bytes());
            item.extend_from_slice(&[0u8; 12]); // UO mask + still mode + STN length(0)
            playlist_body.extend_from_slice(&(item.len() as u16).to_be_bytes());
            playlist_body.extend_from_slice(&item);
        }

        let mut playlist_section = Vec::new();
        playlist_section.extend_from_slice(&(playlist_body.len() as u32).to_be_bytes());
        playlist_section.extend_from_slice(&playlist_body);

        let mut mark_body = Vec::new();
        mark_body.extend_from_slice(&(chapter_ticks.len() as u16).to_be_bytes());
        for &(play_item_id, ts) in chapter_ticks {
            mark_body.push(0); // reserved
            mark_body.push(0x01); // Entry-mark
            mark_body.extend_from_slice(&play_item_id.to_be_bytes());
            mark_body.extend_from_slice(&ts.to_be_bytes());
            mark_body.extend_from_slice(&0xFFFFu16.to_be_bytes()); // entry_es_pid
            mark_body.extend_from_slice(&0u32.to_be_bytes()); // duration
        }
        let mut mark_section = Vec::new();
        mark_section.extend_from_slice(&(mark_body.len() as u32).to_be_bytes());
        mark_section.extend_from_slice(&mark_body);

        let playlist_start = 40u32;
        let mark_start = playlist_start + playlist_section.len() as u32;

        let mut mpls = Vec::new();
        mpls.extend_from_slice(b"MPLS0200");
        mpls.extend_from_slice(&playlist_start.to_be_bytes());
        mpls.extend_from_slice(&mark_start.to_be_bytes());
        mpls.extend_from_slice(&0u32.to_be_bytes()); // extension_start
        mpls.resize(40, 0);
        mpls.extend_from_slice(&playlist_section);
        mpls.extend_from_slice(&mark_section);
        mpls
    }

    #[tokio::test]
    async fn bluray_local_inspect_and_playlist_plan_work() {
        let dir = temp_bdmv_dir("disc");
        let disc_root = dir.join("Dune_UHD_BDMV");
        let bdmv = disc_root.join("BDMV");
        std::fs::create_dir_all(bdmv.join("PLAYLIST")).unwrap();
        std::fs::create_dir_all(bdmv.join("STREAM")).unwrap();
        std::fs::create_dir_all(bdmv.join("META").join("DL")).unwrap();

        // 光盘元数据 XML
        std::fs::write(
            bdmv.join("META").join("DL").join("bdmt_eng.xml"),
            r#"<?xml version="1.0" encoding="UTF-8"?>
<disclib xmlns:di="urn:BDA:bdmv;disclib">
  <di:discinfo>
    <di:title><di:name>Dune UHD Special Edition</di:name></di:title>
  </di:discinfo>
</disclib>"#,
        )
        .unwrap();

        // 正片 00800.mpls（2 个无缝分支片段，总计 20 分钟 + 2 个章节）
        let ten_min = 600 * 45_000u32;
        let main_mpls = build_synthetic_mpls(
            &[("00001", 0, ten_min), ("00002", 0, ten_min)],
            &[(0, 0), (1, 120 * 45_000)],
        );
        std::fs::write(bdmv.join("PLAYLIST").join("00800.mpls"), main_mpls).unwrap();

        // 2 分钟花絮 00005.mpls
        let extra_mpls = build_synthetic_mpls(&[("00009", 0, 120 * 45_000)], &[(0, 0)]);
        std::fs::write(bdmv.join("PLAYLIST").join("00005.mpls"), extra_mpls).unwrap();

        std::fs::write(bdmv.join("STREAM").join("00001.m2ts"), b"m2ts-1").unwrap();
        std::fs::write(bdmv.join("STREAM").join("00002.m2ts"), b"m2ts-2").unwrap();
        std::fs::write(bdmv.join("STREAM").join("00009.m2ts"), b"m2ts-extra").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // 1. 扫描原盘菜单
        let menu = core.inspect_bluray_local(&disc_root).await.unwrap();
        assert_eq!(menu.disc_title.as_deref(), Some("Dune UHD Special Edition"));
        assert_eq!(menu.main_feature.as_ref().unwrap().playlist_id, Some(800));
        assert_eq!(menu.extras.len(), 1);
        assert_eq!(menu.extras[0].playlist_id, Some(5));

        // 2. 解析默认主正片播放计划（2 个无缝分支片段 -> 经 127.0.0.1 Concat 代理无缝拼接）
        let plan = core
            .resolve_bluray_playlist_local(&disc_root, None)
            .await
            .unwrap();
        assert_eq!(plan.playlist_id, 800);
        assert_eq!(plan.duration_ms, 1_200_000);
        assert_eq!(plan.segment_urls.len(), 2);
        assert!(plan.segment_urls[0].ends_with("00001.m2ts"));
        assert!(plan.segment_urls[1].ends_with("00002.m2ts"));
        assert!(plan.via_proxy);
        assert!(plan.playable_uri.starts_with("http://127.0.0.1:"));
        // 验证多片段无缝拼接 HTTP GET（video/mp2t）与跨边界 206 Range 拖拽
        let client = reqwest::Client::new();
        let full_resp = client.get(&plan.playable_uri).send().await.unwrap();
        assert_eq!(full_resp.status(), StatusCode::OK);
        assert_eq!(
            full_resp
                .headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("video/mp2t")
        );
        let full_body = full_resp.bytes().await.unwrap();
        assert_eq!(full_body.as_ref(), b"m2ts-1m2ts-2");
        let ranged = client
            .get(&plan.playable_uri)
            .header(header::RANGE, "bytes=4-8")
            .send()
            .await
            .unwrap();
        assert_eq!(ranged.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(ranged.bytes().await.unwrap().as_ref(), b"-1m2t");
        assert!(plan
            .native_bd_uri
            .as_deref()
            .unwrap()
            .starts_with("bd://800/"));
        assert_eq!(plan.chapters.len(), 2);
        assert_eq!(plan.chapters[1].start_ms, 720_000);

        // 3. 按显式 ID 选择单片段花絮播放列表 -> 直接返回本地 .m2ts（无需代理）
        let extra_plan = core
            .resolve_bluray_playlist_local(&disc_root, Some(5))
            .await
            .unwrap();
        assert_eq!(extra_plan.playlist_id, 5);
        assert_eq!(extra_plan.segment_urls.len(), 1);
        assert!(extra_plan.segment_urls[0].ends_with("00009.m2ts"));
        assert!(!extra_plan.via_proxy);
        assert_eq!(extra_plan.playable_uri, extra_plan.segment_urls[0]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn resolve_strm_local_proxies_header_gated_remote_stream_and_resolves_relative() {
        let app = Router::new().route(
            "/stream/film.mp4",
            get(|headers: HeaderMap| async move {
                let ok = headers
                    .get(header::USER_AGENT)
                    .and_then(|v| v.to_str().ok())
                    == Some("FiraStrmUA/1.0")
                    && headers.get(header::REFERER).and_then(|v| v.to_str().ok())
                        == Some("https://portal.example.invalid/");
                if !ok {
                    return (StatusCode::FORBIDDEN, "forbidden").into_response();
                }
                (StatusCode::OK, b"STRM-VIDEO-BYTES".to_vec()).into_response()
            }),
        );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let dir = temp_bdmv_dir("strm");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // 1. 含 #EXTVLCOPT 请求头的远端 .strm 自动经 127.0.0.1 代理注入请求头
        let remote_strm = dir.join("remote.strm");
        std::fs::write(
            &remote_strm,
            format!(
                "#EXTVLCOPT:http-user-agent=FiraStrmUA/1.0\n\
                 #EXTVLCOPT:http-referrer=https://portal.example.invalid/\n\
                 #KODIPROP:inputstream.adaptive.manifest_type=hls\n\
                 http://{addr}/stream/film.mp4\n"
            ),
        )
        .unwrap();

        let resolved = core.resolve_strm_local(&remote_strm).await.unwrap();
        assert!(resolved.via_proxy);
        assert!(resolved.uri.starts_with("http://127.0.0.1:"));
        assert_eq!(
            resolved
                .kodi_props
                .get("inputstream.adaptive.manifest_type")
                .map(String::as_str),
            Some("hls")
        );

        let resp = reqwest::Client::new()
            .get(&resolved.uri)
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(resp.bytes().await.unwrap().as_ref(), b"STRM-VIDEO-BYTES");

        // 2. 相对路径 .strm 解析到同目录文件
        let rel_strm = dir.join("local.strm");
        std::fs::write(&rel_strm, "clips/episode01.mkv\n").unwrap();
        let rel_resolved = core.resolve_strm_local(&rel_strm).await.unwrap();
        assert!(!rel_resolved.via_proxy);
        assert!(rel_resolved.uri.ends_with("episode01.mkv"));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bluray_windows_backslash_and_bd_uri_normalization() {
        // 1. format_bd_uri & normalize_path_for_uri strip Windows backslashes & \\?\ verbatim prefix
        assert_eq!(
            format_bd_uri(800, Path::new(r"D:\Media\Dune_UHD\")),
            "bd://800/D:/Media/Dune_UHD"
        );
        assert_eq!(
            format_bd_uri(0, Path::new(r"\\?\D:\Media\Dune_UHD")),
            "bd://0/D:/Media/Dune_UHD"
        );
        assert_eq!(
            format_bd_uri(1, Path::new("/mnt/media/Dune_UHD/")),
            "bd://1//mnt/media/Dune_UHD"
        );
        assert_eq!(
            normalize_path_for_uri(Path::new(r"D:\Media\Disc\BDMV\STREAM\00001.m2ts")),
            "D:/Media/Disc/BDMV/STREAM/00001.m2ts"
        );

        // 2. parse_rel_or_root accepts Windows backslashes identically to POSIX slashes
        assert_eq!(
            parse_rel_or_root(r"\Movies\Dune\BDMV\STREAM\00001.m2ts")
                .unwrap()
                .as_str(),
            "Movies/Dune/BDMV/STREAM/00001.m2ts"
        );
        assert_eq!(
            parse_rel_or_root(r"Movies\Dune\BDMV\").unwrap().as_str(),
            "Movies/Dune/BDMV"
        );

        // 3. End-to-end local inspect/resolve when passing BDMV/STREAM/00001.m2ts directly
        let dir = temp_bdmv_dir("win_norm");
        let disc_root = dir.join("BladeRunner_BDMV");
        let bdmv = disc_root.join("BDMV");
        std::fs::create_dir_all(bdmv.join("PLAYLIST")).unwrap();
        std::fs::create_dir_all(bdmv.join("STREAM")).unwrap();
        let mpls = build_synthetic_mpls(&[("00001", 0, 600 * 45_000)], &[(0, 0)]);
        std::fs::write(bdmv.join("PLAYLIST").join("00800.mpls"), mpls).unwrap();
        let m2ts = bdmv.join("STREAM").join("00001.m2ts");
        std::fs::write(&m2ts, b"clip").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let plan = core
            .resolve_bluray_playlist_local(&m2ts, None)
            .await
            .unwrap();
        let bd_uri = plan.native_bd_uri.as_deref().unwrap();
        assert!(bd_uri.starts_with("bd://800/"));
        assert!(
            !bd_uri.contains('\\'),
            "bd_uri contained backslash: {bd_uri}"
        );
        assert!(plan.segment_urls[0].ends_with("/BDMV/STREAM/00001.m2ts"));
        assert!(!plan.segment_urls[0].contains('\\'));
        assert!(!plan.via_proxy);
        assert_eq!(plan.playable_uri, plan.segment_urls[0]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bluray_title_switch_and_iso_guard_work() {
        let dir = temp_bdmv_dir("title_switch");
        let media_root = dir.join("library");
        let disc_root = media_root.join("Alien_UHD");
        let bdmv = disc_root.join("BDMV");
        std::fs::create_dir_all(bdmv.join("PLAYLIST")).unwrap();
        std::fs::create_dir_all(bdmv.join("STREAM")).unwrap();

        let ten_min = 600 * 45_000u32;
        let main_mpls =
            build_synthetic_mpls(&[("00001", 0, ten_min), ("00002", 0, ten_min)], &[(0, 0)]);
        std::fs::write(bdmv.join("PLAYLIST").join("00800.mpls"), main_mpls).unwrap();
        let extra_mpls = build_synthetic_mpls(&[("00009", 0, 120 * 45_000)], &[(0, 0)]);
        std::fs::write(bdmv.join("PLAYLIST").join("00005.mpls"), extra_mpls).unwrap();
        std::fs::write(bdmv.join("STREAM").join("00001.m2ts"), b"AAAA").unwrap();
        std::fs::write(bdmv.join("STREAM").join("00002.m2ts"), b"BBBB").unwrap();
        std::fs::write(bdmv.join("STREAM").join("00009.m2ts"), b"CCCC").unwrap();
        std::fs::write(media_root.join("Movie.iso"), b"iso-dummy").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let source_id = core
            .add_source(fira_types::SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "BDLib".into(),
                addresses: vec![media_root.to_string_lossy().to_string()],
                root_path: "/".into(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // 1. Direct .mpls resolution via resolve_remote_file_playback -> seamless Concat URL
        let mpls_target = core
            .resolve_remote_file_playback(source_id, "Alien_UHD/BDMV/PLAYLIST/00800.mpls")
            .await
            .unwrap();
        assert!(mpls_target.via_proxy);
        assert!(mpls_target.uri.starts_with("http://127.0.0.1:"));
        assert_eq!(mpls_target.container, "m2ts");
        let body = reqwest::Client::new()
            .get(&mpls_target.uri)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        assert_eq!(body.as_ref(), b"AAAABBBB");

        // 2. Switching to single-clip playlist 00005.mpls resolves directly to local .m2ts
        let extra_target = core
            .resolve_remote_file_playback(source_id, "Alien_UHD/BDMV/PLAYLIST/00005.mpls")
            .await
            .unwrap();
        assert!(!extra_target.via_proxy);
        assert!(extra_target.uri.ends_with("/BDMV/STREAM/00009.m2ts"));

        // 3. Local .iso resolves directly to local path (container = "iso") for native libmpv bd://menu
        let iso_target = core
            .resolve_remote_file_playback(source_id, "Movie.iso")
            .await
            .unwrap();
        assert!(!iso_target.via_proxy);
        assert_eq!(iso_target.container, "iso");
        assert!(iso_target.uri.ends_with("Movie.iso"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    // -----------------------------------------------------------------------
    // Remote NAS .iso (UDF 2.50 Blu-ray & ISO-9660 DVD VIDEO_TS) end-to-end tests
    // -----------------------------------------------------------------------

    struct MockRemoteVfs {
        files: std::collections::HashMap<String, bytes::Bytes>,
        bytes_read: std::sync::atomic::AtomicU64,
    }

    impl MockRemoteVfs {
        fn new(path: &str, data: Vec<u8>) -> Arc<Self> {
            let mut files = std::collections::HashMap::new();
            files.insert(path.to_string(), bytes::Bytes::from(data));
            Arc::new(Self {
                files,
                bytes_read: std::sync::atomic::AtomicU64::new(0),
            })
        }

        fn bytes_read(&self) -> u64 {
            self.bytes_read.load(std::sync::atomic::Ordering::Relaxed)
        }
    }

    impl Vfs for MockRemoteVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Smb
        }

        fn capabilities(&self) -> fira_vfs::VfsCapabilities {
            fira_vfs::VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 4,
            }
        }

        fn list_dir<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _dir: &'life1 VfsPath,
        ) -> std::pin::Pin<
            Box<
                dyn std::future::Future<Output = Result<Vec<fira_vfs::DirEntry>>>
                    + Send
                    + 'async_trait,
            >,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Ok(Vec::new()) })
        }

        fn stat<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
        ) -> std::pin::Pin<
            Box<dyn std::future::Future<Output = Result<fira_vfs::FileMeta>> + Send + 'async_trait>,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move {
                let data = self
                    .files
                    .get(path.as_str())
                    .ok_or_else(|| FiraError::not_found(path.as_str()))?;
                Ok(fira_vfs::FileMeta {
                    kind: EntryKind::File,
                    size: data.len() as u64,
                    mtime_ms: 0,
                })
            })
        }

        fn read_range<'life0, 'life1, 'async_trait>(
            &'life0 self,
            path: &'life1 VfsPath,
            range: std::ops::Range<u64>,
        ) -> std::pin::Pin<
            Box<dyn std::future::Future<Output = Result<bytes::Bytes>> + Send + 'async_trait>,
        >
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async move {
                let data = self
                    .files
                    .get(path.as_str())
                    .ok_or_else(|| FiraError::not_found(path.as_str()))?;
                let start = (range.start as usize).min(data.len());
                let end = (range.end as usize).min(data.len());
                let slice = if start >= end {
                    bytes::Bytes::new()
                } else {
                    data.slice(start..end)
                };
                self.bytes_read
                    .fetch_add(slice.len() as u64, std::sync::atomic::Ordering::Relaxed);
                Ok(slice)
            })
        }

        fn write_atomic<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
            _data: bytes::Bytes,
        ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Err(FiraError::unsupported("read-only")) })
        }

        fn create_dir_all<'life0, 'life1, 'async_trait>(
            &'life0 self,
            _path: &'life1 VfsPath,
        ) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<()>> + Send + 'async_trait>>
        where
            'life0: 'async_trait,
            'life1: 'async_trait,
            Self: 'async_trait,
        {
            Box::pin(async { Err(FiraError::unsupported("read-only")) })
        }
    }

    fn write_udf_tag(buf: &mut [u8], tag_id: u16, location: u32) {
        buf[0..2].copy_from_slice(&tag_id.to_le_bytes());
        buf[2..4].copy_from_slice(&3u16.to_le_bytes());
        buf[4] = 0;
        buf[6..8].copy_from_slice(&1u16.to_le_bytes());
        buf[12..16].copy_from_slice(&location.to_le_bytes());
        let mut sum: u8 = 0;
        for (i, &b) in buf[..16].iter().enumerate() {
            if i != 4 {
                sum = sum.wrapping_add(b);
            }
        }
        buf[4] = sum;
    }

    fn write_long_ad(buf: &mut [u8], off: usize, raw_len: u32, lbn: u32, part_ref: u16) {
        buf[off..off + 4].copy_from_slice(&raw_len.to_le_bytes());
        buf[off + 4..off + 8].copy_from_slice(&lbn.to_le_bytes());
        buf[off + 8..off + 10].copy_from_slice(&part_ref.to_le_bytes());
    }

    fn build_udf_fid(name: &str, is_dir: bool, icb_lbn: u32, tag_loc: u32) -> Vec<u8> {
        let mut cs0 = Vec::with_capacity(name.len() + 1);
        cs0.push(8);
        cs0.extend_from_slice(name.as_bytes());
        let padded = (38 + cs0.len() + 3) & !3;
        let mut buf = vec![0u8; padded];
        buf[16..18].copy_from_slice(&1u16.to_le_bytes());
        buf[18] = if is_dir { 0x02 } else { 0x00 };
        buf[19] = cs0.len() as u8;
        write_long_ad(&mut buf, 20, 2048, icb_lbn, 1);
        buf[38..38 + cs0.len()].copy_from_slice(&cs0);
        write_udf_tag(&mut buf, 257, tag_loc);
        buf
    }

    fn build_udf_efe(
        file_type: u8,
        ad_type: u16,
        info_len: u64,
        ad_bytes: &[u8],
        tag_loc: u32,
    ) -> [u8; 2048] {
        let mut sec = [0u8; 2048];
        sec[27] = file_type;
        sec[34..36].copy_from_slice(&ad_type.to_le_bytes());
        sec[56..64].copy_from_slice(&info_len.to_le_bytes());
        sec[212..216].copy_from_slice(&(ad_bytes.len() as u32).to_le_bytes());
        sec[216..216 + ad_bytes.len()].copy_from_slice(ad_bytes);
        write_udf_tag(&mut sec, 266, tag_loc);
        sec
    }

    fn build_remote_udf250_bluray_iso(mpls: &[u8], clip1: &[u8], clip2: &[u8]) -> Vec<u8> {
        let mut img = vec![0u8; 400 * 2048];
        let put = |img: &mut [u8], sec: usize, data: &[u8]| {
            img[sec * 2048..sec * 2048 + data.len()].copy_from_slice(data);
        };
        let part_start = 260usize;

        let mut avdp = [0u8; 2048];
        avdp[16..20].copy_from_slice(&(16u32 * 2048).to_le_bytes());
        avdp[20..24].copy_from_slice(&32u32.to_le_bytes());
        write_udf_tag(&mut avdp, 2, 256);
        put(&mut img, 256, &avdp);

        let mut pd = [0u8; 2048];
        pd[188..192].copy_from_slice(&(part_start as u32).to_le_bytes());
        pd[192..196].copy_from_slice(&130u32.to_le_bytes());
        write_udf_tag(&mut pd, 5, 32);
        put(&mut img, 32, &pd);

        let mut lvd = [0u8; 2048];
        let lbl = b"\x08INTERSTELLAR_UHD";
        lvd[84..84 + lbl.len()].copy_from_slice(lbl);
        lvd[211] = lbl.len() as u8;
        lvd[212..216].copy_from_slice(&2048u32.to_le_bytes());
        write_long_ad(&mut lvd, 248, 2048, 0, 1);
        lvd[264..268].copy_from_slice(&70u32.to_le_bytes());
        lvd[268..272].copy_from_slice(&2u32.to_le_bytes());
        lvd[440] = 1;
        lvd[441] = 6;
        lvd[442..444].copy_from_slice(&1u16.to_le_bytes());
        lvd[446] = 2;
        lvd[447] = 64;
        let ident = b"*UDF Metadata Partition";
        lvd[446 + 5..446 + 5 + ident.len()].copy_from_slice(ident);
        lvd[446 + 44..446 + 48].copy_from_slice(&u32::MAX.to_le_bytes());
        write_udf_tag(&mut lvd, 6, 33);
        put(&mut img, 33, &lvd);

        let mut td = [0u8; 2048];
        write_udf_tag(&mut td, 8, 34);
        put(&mut img, 34, &td);

        // Metadata file EFE at part_start + 0, spanning lbn 1..21
        let mut meta_ad = [0u8; 8];
        meta_ad[0..4].copy_from_slice(&(20u32 * 2048).to_le_bytes());
        meta_ad[4..8].copy_from_slice(&1u32.to_le_bytes());
        put(
            &mut img,
            part_start,
            &build_udf_efe(250, 0, 20 * 2048, &meta_ad, 0),
        );

        let put_meta = |img: &mut [u8], lbn: usize, data: &[u8]| {
            put(img, part_start + 1 + lbn, data);
        };

        let mut fsd = [0u8; 2048];
        write_long_ad(&mut fsd, 400, 2048, 1, 1);
        write_udf_tag(&mut fsd, 256, 0);
        put_meta(&mut img, 0, &fsd);

        let root_fids = build_udf_fid("BDMV", true, 2, 1);
        put_meta(
            &mut img,
            1,
            &build_udf_efe(4, 3, root_fids.len() as u64, &root_fids, 1),
        );

        let mut bdmv_fids = Vec::new();
        bdmv_fids.extend_from_slice(&build_udf_fid("PLAYLIST", true, 3, 2));
        bdmv_fids.extend_from_slice(&build_udf_fid("STREAM", true, 4, 2));
        put_meta(
            &mut img,
            2,
            &build_udf_efe(4, 3, bdmv_fids.len() as u64, &bdmv_fids, 2),
        );

        let pl_fids = build_udf_fid("00800.mpls", false, 5, 3);
        put_meta(
            &mut img,
            3,
            &build_udf_efe(4, 3, pl_fids.len() as u64, &pl_fids, 3),
        );

        let mut st_fids = Vec::new();
        st_fids.extend_from_slice(&build_udf_fid("00001.m2ts", false, 6, 4));
        st_fids.extend_from_slice(&build_udf_fid("00002.m2ts", false, 7, 4));
        put_meta(
            &mut img,
            4,
            &build_udf_efe(4, 3, st_fids.len() as u64, &st_fids, 4),
        );

        // 00800.mpls at physical lbn 30
        let mut mpls_ad = [0u8; 16];
        write_long_ad(&mut mpls_ad, 0, mpls.len() as u32, 30, 0);
        put_meta(
            &mut img,
            5,
            &build_udf_efe(5, 1, mpls.len() as u64, &mpls_ad, 5),
        );
        put(&mut img, part_start + 30, mpls);

        // 00001.m2ts at physical lbn 40
        let mut c1_ad = [0u8; 16];
        write_long_ad(&mut c1_ad, 0, clip1.len() as u32, 40, 0);
        put_meta(
            &mut img,
            6,
            &build_udf_efe(5, 1, clip1.len() as u64, &c1_ad, 6),
        );
        put(&mut img, part_start + 40, clip1);

        // 00002.m2ts at physical lbn 50
        let mut c2_ad = [0u8; 16];
        write_long_ad(&mut c2_ad, 0, clip2.len() as u32, 50, 0);
        put_meta(
            &mut img,
            7,
            &build_udf_efe(5, 1, clip2.len() as u64, &c2_ad, 7),
        );
        put(&mut img, part_start + 50, clip2);

        img
    }

    fn build_iso_dir_rec(name: &[u8], lba: u32, len: u32, flags: u8) -> Vec<u8> {
        let mut rec_len = 33 + name.len();
        if rec_len % 2 == 1 {
            rec_len += 1;
        }
        let mut rec = vec![0u8; rec_len];
        rec[0] = rec_len as u8;
        rec[2..6].copy_from_slice(&lba.to_le_bytes());
        rec[10..14].copy_from_slice(&len.to_le_bytes());
        rec[25] = flags;
        rec[32] = name.len() as u8;
        rec[33..33 + name.len()].copy_from_slice(name);
        rec
    }

    fn build_remote_iso9660_dvd_iso(vob1: &[u8], vob2: &[u8]) -> Vec<u8> {
        let mut img = vec![0u8; 80 * 2048];
        let pvd = &mut img[16 * 2048..17 * 2048];
        pvd[0] = 1;
        pvd[1..6].copy_from_slice(b"CD001");
        pvd[6] = 1;
        pvd[40..50].copy_from_slice(b"MATRIX_DVD");
        pvd[128..130].copy_from_slice(&2048u16.to_le_bytes());
        let root_rec = build_iso_dir_rec(&[0x00], 20, 2048, 0x02);
        pvd[156..156 + root_rec.len()].copy_from_slice(&root_rec);
        img[17 * 2048] = 255;
        img[17 * 2048 + 1..17 * 2048 + 6].copy_from_slice(b"CD001");

        let mut root_dir = Vec::new();
        root_dir.extend_from_slice(&build_iso_dir_rec(&[0x00], 20, 2048, 0x02));
        root_dir.extend_from_slice(&build_iso_dir_rec(b"VIDEO_TS", 21, 2048, 0x02));
        img[20 * 2048..20 * 2048 + root_dir.len()].copy_from_slice(&root_dir);

        // VIDEO_TS contains menu VTS_01_0.VOB, main feature VTS_01_1.VOB + VTS_01_2.VOB, and tiny extra VTS_02_1.VOB
        let menu_vob = b"MENU-SKIP-ME";
        let extra_vob = b"TINY";
        let mut vts_dir = Vec::new();
        vts_dir.extend_from_slice(&build_iso_dir_rec(&[0x00], 21, 2048, 0x02));
        vts_dir.extend_from_slice(&build_iso_dir_rec(
            b"VTS_01_0.VOB;1",
            24,
            menu_vob.len() as u32,
            0x00,
        ));
        vts_dir.extend_from_slice(&build_iso_dir_rec(
            b"VTS_01_1.VOB;1",
            25,
            vob1.len() as u32,
            0x00,
        ));
        vts_dir.extend_from_slice(&build_iso_dir_rec(
            b"VTS_01_2.VOB;1",
            30,
            vob2.len() as u32,
            0x00,
        ));
        vts_dir.extend_from_slice(&build_iso_dir_rec(
            b"VTS_02_1.VOB;1",
            35,
            extra_vob.len() as u32,
            0x00,
        ));
        img[21 * 2048..21 * 2048 + vts_dir.len()].copy_from_slice(&vts_dir);
        img[24 * 2048..24 * 2048 + menu_vob.len()].copy_from_slice(menu_vob);
        img[25 * 2048..25 * 2048 + vob1.len()].copy_from_slice(vob1);
        img[30 * 2048..30 * 2048 + vob2.len()].copy_from_slice(vob2);
        img[35 * 2048..35 * 2048 + extra_vob.len()].copy_from_slice(extra_vob);
        img
    }

    #[tokio::test]
    async fn remote_udf250_bluray_iso_streams_via_concat_proxy_with_range_seek() {
        let ten_min = 600 * 45_000u32;
        let mpls = build_synthetic_mpls(
            &[("00001", 0, ten_min), ("00002", 0, ten_min)],
            &[(0, 0), (1, 120 * 45_000)],
        );
        let clip1 = b"CLIP1-M2TS-DATA-AAAA";
        let clip2 = b"CLIP2-M2TS-DATA-BBBB";
        let iso_bytes = build_remote_udf250_bluray_iso(&mpls, clip1, clip2);
        let iso_len = iso_bytes.len() as u64;
        let mock_vfs = MockRemoteVfs::new("NAS/Interstellar.iso", iso_bytes);

        let dir = temp_bdmv_dir("remote_iso_bd");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        let plan = core
            .prepare_remote_disc_playback(
                mock_vfs.clone(),
                VfsPath::parse("NAS/Interstellar.iso").unwrap(),
                None,
            )
            .await
            .unwrap();

        assert_eq!(plan.disc_kind, RemoteIsoDiscKind::BlurayBdmv);
        assert_eq!(plan.filesystem, "udf");
        assert_eq!(plan.disc_title.as_deref(), Some("INTERSTELLAR_UHD"));
        assert_eq!(plan.playlist_id, Some(800));
        assert_eq!(plan.container, "m2ts");
        assert_eq!(plan.duration_ms, 1_200_000);
        assert_eq!(plan.chapters.len(), 2);
        assert_eq!(plan.chapters[1].start_ms, 720_000);
        assert_eq!(plan.total_bytes, (clip1.len() + clip2.len()) as u64);
        assert!(plan.playable_uri.starts_with("http://127.0.0.1:"));

        // Stream full concat and cross-clip 206 Range seek through LoopbackStreamProxy
        let client = reqwest::Client::new();
        let full = client.get(&plan.playable_uri).send().await.unwrap();
        assert_eq!(full.status(), StatusCode::OK);
        assert_eq!(
            full.headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("video/mp2t")
        );
        let mut expected = Vec::new();
        expected.extend_from_slice(clip1);
        expected.extend_from_slice(clip2);
        assert_eq!(full.bytes().await.unwrap().as_ref(), expected.as_slice());

        let ranged = client
            .get(&plan.playable_uri)
            .header(header::RANGE, "bytes=16-24")
            .send()
            .await
            .unwrap();
        assert_eq!(ranged.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(ranged.bytes().await.unwrap().as_ref(), b"AAAACLIP2");

        // Confirm zero full-ISO download happened on the backing NAS VFS
        assert!(
            mock_vfs.bytes_read() < iso_len / 4,
            "remote ISO streaming downloaded too much: {} vs {}",
            mock_vfs.bytes_read(),
            iso_len
        );

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn remote_iso9660_dvd_iso_selects_main_vts_and_streams_concat_vob() {
        let vob1 = b"DVD-VTS01-PART1-STREAM";
        let vob2 = b"DVD-VTS01-PART2-STREAM";
        let iso_bytes = build_remote_iso9660_dvd_iso(vob1, vob2);
        let mock_vfs = MockRemoteVfs::new("NAS/Matrix.iso", iso_bytes);

        let dir = temp_bdmv_dir("remote_iso_dvd");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        let plan = core
            .prepare_remote_disc_playback(mock_vfs, VfsPath::parse("NAS/Matrix.iso").unwrap(), None)
            .await
            .unwrap();

        assert_eq!(plan.disc_kind, RemoteIsoDiscKind::DvdVideoTs);
        assert_eq!(plan.filesystem, "iso9660");
        assert_eq!(plan.disc_title.as_deref(), Some("MATRIX_DVD"));
        assert_eq!(plan.subtitle, "VIDEO_TS / VTS_01");
        assert_eq!(plan.container, "vob");
        assert_eq!(plan.segment_urls.len(), 2);
        assert_eq!(plan.total_bytes, (vob1.len() + vob2.len()) as u64);
        assert_eq!(
            core.proxy_diagnostics_snapshot(Some(&plan.playable_uri))
                .active_tokens,
            1,
            "concat DVD ISO must register only 1 proxy token instead of redundant per-VOB tokens"
        );

        let client = reqwest::Client::new();
        let resp = client.get(&plan.playable_uri).send().await.unwrap();
        assert_eq!(resp.status(), StatusCode::OK);
        assert_eq!(
            resp.headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok()),
            Some("video/mpeg")
        );
        let mut expected = Vec::new();
        expected.extend_from_slice(vob1);
        expected.extend_from_slice(vob2);
        assert_eq!(resp.bytes().await.unwrap().as_ref(), expected.as_slice());

        // Cross-VOB 206 Partial Content seek
        let ranged = client
            .get(&plan.playable_uri)
            .header(header::RANGE, "bytes=18-26")
            .send()
            .await
            .unwrap();
        assert_eq!(ranged.status(), StatusCode::PARTIAL_CONTENT);
        assert_eq!(ranged.bytes().await.unwrap().as_ref(), b"REAMDVD-V");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bluray_playback_resolution_preserves_family_profile_access_and_resume_progress() {
        use fira_library::{CreateProfileInput, SaveProfileProgressInput};
        use fira_types::{ErrorCode, SourceConfig};

        let dir = temp_bdmv_dir("bluray_profile_ctx");
        let media_root = dir.join("media");
        let disc_root = media_root.join("Blade Runner 2049 (2017)");
        let bdmv_dir = disc_root.join("BDMV");
        std::fs::create_dir_all(bdmv_dir.join("PLAYLIST")).unwrap();
        std::fs::create_dir_all(bdmv_dir.join("STREAM")).unwrap();
        std::fs::write(bdmv_dir.join("index.bdmv"), b"INDX0200").unwrap();
        std::fs::write(
            bdmv_dir.join("PLAYLIST/00001.mpls"),
            build_synthetic_mpls(&[("00001", 0, 600 * 45_000)], &[(0, 0)]),
        )
        .unwrap();
        std::fs::write(bdmv_dir.join("STREAM/00001.m2ts"), vec![0x47u8; 4096]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let src_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local BD".to_string(),
                addresses: vec![media_root.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(src_id, false).await.unwrap();
        let items = core.library().list_media(None, 20, 0).await.unwrap();
        assert_eq!(items.len(), 1);
        let disc_item = &items[0];

        // Create two profiles: an adult member ("Alex") and a Kids profile ("Kids").
        let owner = core.library().resolve_profile("owner").await.unwrap();
        let alex = core
            .library()
            .create_profile(CreateProfileInput {
                name: "Alex".to_string(),
                avatar_color: None,
                is_kids: false,
                max_rating: None,
                pin: None,
            })
            .await
            .unwrap();
        let kids = core
            .library()
            .create_profile(CreateProfileInput {
                name: "Kids".to_string(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".to_string()),
                pin: None,
            })
            .await
            .unwrap();

        // Save distinct resume positions for owner vs Alex.
        core.library()
            .save_profile_progress(
                owner.id,
                SaveProfileProgressInput {
                    media_uid: disc_item.uid.0.clone(),
                    position_ms: 120_000,
                    duration_ms: 600_000,
                    is_watched: Some(false),
                    last_played_at: None,
                },
            )
            .await
            .unwrap();
        core.library()
            .save_profile_progress(
                alex.id,
                SaveProfileProgressInput {
                    media_uid: disc_item.uid.0.clone(),
                    position_ms: 345_000,
                    duration_ms: 600_000,
                    is_watched: Some(false),
                    last_played_at: None,
                },
            )
            .await
            .unwrap();

        // Resolving via resolve_playback_for_profile AND resolve_playback_for_bluray_title_for_profile
        // must both keep Alex's profile progress (345_000ms), NOT owner's (120_000ms).
        let alex_main = core
            .resolve_playback_for_profile(disc_item.id, alex.id)
            .await
            .unwrap();
        assert_eq!(alex_main.resume_position_ms, 345_000);

        let alex_title = core
            .resolve_playback_for_bluray_title_for_profile(disc_item.id, Some(1), alex.id)
            .await
            .unwrap();
        assert_eq!(alex_title.resume_position_ms, 345_000);

        // Mark disc as R-rated: Kids profile must be denied across ALL Blu-ray playback entrypoints.
        core.set_manual_metadata_override(
            disc_item.id,
            fira_library::ManualMetadataOverride {
                overlay_json: Some(serde_json::json!({ "content_rating": "R" })),
                ..Default::default()
            },
        )
        .await
        .unwrap();
        let denied_main = core
            .resolve_playback_for_profile(disc_item.id, kids.id)
            .await
            .unwrap_err();
        assert_eq!(denied_main.code, ErrorCode::PermissionDenied);

        let denied_title = core
            .resolve_playback_for_bluray_title_for_profile(disc_item.id, Some(1), kids.id)
            .await
            .unwrap_err();
        assert_eq!(denied_title.code, ErrorCode::PermissionDenied);

        core.set_active_profile(kids.id).await.unwrap();
        let denied_active = core
            .resolve_playback_for_bluray_title(disc_item.id, Some(1))
            .await
            .unwrap_err();
        assert_eq!(denied_active.code, ErrorCode::PermissionDenied);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn bluray_title_playback_blocks_private_nsfw_and_blocked_multiversion_source() {
        use fira_library::CreateProfileInput;
        use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
        use fira_types::{ErrorCode, SourceConfig, VideoProbeInfo};

        let dir = temp_bdmv_dir("bluray_nsfw_blocked_acl");
        let nsfw_media = dir.join("nsfw_media");
        let blocked_bd_media = dir.join("blocked_bd");
        let allowed_bd_media = dir.join("allowed_bd");
        let make_bdmv = |root: &Path, clip_byte: u8| {
            let bdmv = root.join("BDMV");
            std::fs::create_dir_all(bdmv.join("PLAYLIST")).unwrap();
            std::fs::create_dir_all(bdmv.join("STREAM")).unwrap();
            std::fs::write(bdmv.join("index.bdmv"), b"INDX0200").unwrap();
            std::fs::write(
                bdmv.join("PLAYLIST/00001.mpls"),
                build_synthetic_mpls(&[("00001", 0, 600 * 45_000)], &[(0, 0)]),
            )
            .unwrap();
            std::fs::write(bdmv.join("STREAM/00001.m2ts"), vec![clip_byte; 4096]).unwrap();
        };
        make_bdmv(&nsfw_media.join("PrivateDisc (2025)"), 0x47);
        make_bdmv(&blocked_bd_media.join("SharedDisc (2025)"), 0x47);
        make_bdmv(&allowed_bd_media.join("SharedDisc (2025)"), 0x47);

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let owner = core.library().resolve_profile("owner").await.unwrap();
        let kids = core
            .library()
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();
        let r_user = core
            .library()
            .create_profile(CreateProfileInput {
                name: "MatureR".into(),
                avatar_color: None,
                is_kids: false,
                max_rating: Some("R".into()),
                pin: None,
            })
            .await
            .unwrap();

        // 1. Private NSFW Blu-ray disc (clean overlay_json, no mature genres) must be denied to Kids & R-limited profiles.
        let mut nsfw_cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NSFW BD".into(),
            addresses: vec![nsfw_media.to_string_lossy().to_string()],
            root_path: String::new(),
            credential_ref: None,
            options: Default::default(),
            enabled: true,
            allow_insecure_tls: false,
        };
        nsfw_cfg.set_is_nsfw(true);
        let sid_nsfw = core.add_source(nsfw_cfg).await.unwrap();
        core.scan_source(sid_nsfw, false).await.unwrap();
        let nsfw_disc = core
            .library()
            .list_nsfw_media(fira_library::NsfwLibraryFilter::default())
            .await
            .unwrap()
            .remove(0);

        for pid in [kids.id, r_user.id] {
            let err_title = core
                .resolve_playback_for_bluray_title_for_profile(nsfw_disc.summary.id, Some(1), pid)
                .await
                .unwrap_err();
            assert_eq!(err_title.code, ErrorCode::PermissionDenied);
            let err_main = core
                .resolve_playback_for_profile(nsfw_disc.summary.id, pid)
                .await
                .unwrap_err();
            assert_eq!(err_main.code, ErrorCode::PermissionDenied);
        }
        assert!(core
            .resolve_playback_for_bluray_title_for_profile(nsfw_disc.summary.id, Some(1), owner.id)
            .await
            .is_ok());

        // 2. Multi-version Blu-ray: higher-scoring Blu-ray on BLOCKED Source 1 + lower-scoring Blu-ray
        //    on ALLOWED Source 2 -> resolve_playback_for_bluray_title_for_profile MUST play Source 2, NEVER Source 1!
        let sid_blocked = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Blocked BD".into(),
                addresses: vec![blocked_bd_media.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        let sid_allowed = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Allowed BD".into(),
                addresses: vec![allowed_bd_media.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: Default::default(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.library()
            .set_profile_blocked_sources(kids.id, vec![sid_blocked.0])
            .await
            .unwrap();

        let shared_nfo = || {
            Some(ParsedNfo {
                kind: Some(NfoKind::Movie),
                title: Some("SharedDisc".into()),
                year: Some(2025),
                tmdb_id: Some(717_273),
                ..Default::default()
            })
        };
        core.library()
            .ingest_scanned_videos(
                sid_blocked,
                vec![ScannedVideo {
                    path: VfsPath::parse("SharedDisc (2025)/BDMV/index.bdmv").unwrap(),
                    size: 60_000_000_000,
                    mtime_ms: 100,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "SharedDisc.2025.2160p.mkv",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "bdmv".into(),
                        width: Some(3840),
                        height: Some(2160),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();
        core.library()
            .ingest_scanned_videos(
                sid_allowed,
                vec![ScannedVideo {
                    path: VfsPath::parse("SharedDisc (2025)/BDMV/index.bdmv").unwrap(),
                    size: 20_000_000_000,
                    mtime_ms: 101,
                    parsed: fira_scanner::filename::parse_video_filename(
                        "SharedDisc.2025.1080p.mkv",
                        None,
                    ),
                    nfo: shared_nfo(),
                    series_nfo: None,
                    season_nfo: None,
                    probe: Some(VideoProbeInfo {
                        container: "bdmv".into(),
                        width: Some(1920),
                        height: Some(1080),
                        ..Default::default()
                    }),
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                }],
            )
            .await
            .unwrap();

        let shared_item = core
            .library()
            .list_media(Some(fira_types::MediaKind::Movie), 20, 0)
            .await
            .unwrap()
            .into_iter()
            .find(|m| m.title == "SharedDisc")
            .expect("shared disc");

        let kids_target = core
            .resolve_playback_for_bluray_title_for_profile(shared_item.id, Some(1), kids.id)
            .await
            .expect("kids plays allowed bluray source");
        assert!(
            kids_target.uri.contains("allowed_bd"),
            "Kids must resolve allowed_bd, got: {}",
            kids_target.uri
        );
        assert!(
            !kids_target.uri.contains("blocked_bd"),
            "Kids must NEVER resolve blocked_bd, got: {}",
            kids_target.uri
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}
