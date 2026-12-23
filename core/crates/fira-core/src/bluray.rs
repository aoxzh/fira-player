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
use fira_scanner::bdmv::{inspect_bdmv_disc, BdmvChapter, BdmvDiscMenu, BdmvPlaylist};
use fira_scanner::strm::parse_strm_bytes;
use fira_types::{FiraError, Result, SourceId, SourceKind};
use fira_vfs::{LocalVfs, VfsPath};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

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
    /// 按播放顺序排列的 `.m2ts` 片段地址（本机为绝对路径，远端 NAS 为 `127.0.0.1` 回环代理 URL）。
    pub segment_urls: Vec<String>,
    /// 播放列表完整章节列表（毫秒级精确跳转点）。
    pub chapters: Vec<BdmvChapter>,
    /// 播放列表总时长（毫秒）。
    pub duration_ms: u64,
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

    /// 扫描任意文件系统媒体源（本机 / SMB / WebDAV / NFS / SFTP）中的蓝光原盘目录，返回完整 [`BdmvDiscMenu`]。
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
        let vpath = parse_rel_or_root(rel_path)?;
        inspect_bdmv_disc(vfs.as_ref(), &vpath).await
    }

    /// 为本机蓝光原盘生成播放计划（返回 `bd://` 原生 URI + 按序 `.m2ts` 绝对路径与章节表）。
    ///
    /// 当 `playlist_id` 为 `None` 时自动选择智能识别的 `main_feature`。
    pub async fn resolve_bluray_playlist_local(
        &self,
        dir_path: &Path,
        playlist_id: Option<u32>,
    ) -> Result<BlurayPlaybackPlan> {
        let (disc_root, _) = normalize_local_bdmv_root(dir_path)?;
        let menu = self.inspect_bluray_local(&disc_root).await?;
        let selected = pick_playlist_from_menu(&menu, playlist_id)?;
        let resolved_id = selected.playlist_id.unwrap_or(0);

        let stream_dir = disc_root.join("BDMV").join("STREAM");
        let segment_urls: Vec<String> = selected
            .play_items
            .iter()
            .map(|item| normalize_path_for_uri(&stream_dir.join(&item.clip_file_name)))
            .collect();

        let native_bd_uri = Some(format_bd_uri(resolved_id, &disc_root));

        Ok(BlurayPlaybackPlan {
            playlist_id: resolved_id,
            playlist_name: selected.name.clone(),
            disc_title: menu.disc_title.clone(),
            native_bd_uri,
            segment_urls,
            chapters: selected.chapters.clone(),
            duration_ms: selected.total_duration_ms,
        })
    }

    /// 为任意文件系统媒体源上的蓝光原盘生成播放计划。
    ///
    /// - 本机源直接返回 `.m2ts` 本地路径与 `bd://` 原生 URI；
    /// - SMB / WebDAV / NFS / SFTP 远端源自动将每个 `.m2ts` 片段注册到 `LoopbackStreamProxy`，
    ///   实现无缝多片段回环代理播放。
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

        if source.config.kind == SourceKind::Local {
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
                .resolve_bluray_playlist_local(&full_dir, playlist_id)
                .await;
        }

        let vfs = self.vfs_for_source(&source.config)?;
        let root_vpath = parse_rel_or_root(rel_path)?;
        let menu = inspect_bdmv_disc(vfs.as_ref(), &root_vpath).await?;
        let selected = pick_playlist_from_menu(&menu, playlist_id)?;
        let resolved_id = selected.playlist_id.unwrap_or(0);

        let bdmv_dir = if root_vpath
            .file_name()
            .is_some_and(|n| n.eq_ignore_ascii_case("BDMV"))
        {
            root_vpath
        } else {
            root_vpath.join("BDMV")
        };
        let stream_dir = bdmv_dir.join("STREAM");

        let mut segment_urls = Vec::with_capacity(selected.play_items.len());
        for item in &selected.play_items {
            let clip_vpath = stream_dir.join(&item.clip_file_name);
            let proxied = self
                .proxy
                .register_video(vfs.clone(), clip_vpath, None)
                .await?;
            segment_urls.push(proxied);
        }

        Ok(BlurayPlaybackPlan {
            playlist_id: resolved_id,
            playlist_name: selected.name.clone(),
            disc_title: menu.disc_title.clone(),
            native_bd_uri: None,
            segment_urls,
            chapters: selected.chapters.clone(),
            duration_ms: selected.total_duration_ms,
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

        // 2. 解析默认主正片播放计划
        let plan = core
            .resolve_bluray_playlist_local(&disc_root, None)
            .await
            .unwrap();
        assert_eq!(plan.playlist_id, 800);
        assert_eq!(plan.duration_ms, 1_200_000);
        assert_eq!(plan.segment_urls.len(), 2);
        assert!(plan.segment_urls[0].ends_with("00001.m2ts"));
        assert!(plan.segment_urls[1].ends_with("00002.m2ts"));
        assert!(plan
            .native_bd_uri
            .as_deref()
            .unwrap()
            .starts_with("bd://800/"));
        assert_eq!(plan.chapters.len(), 2);
        assert_eq!(plan.chapters[1].start_ms, 720_000);

        // 3. 按显式 ID 选择花絮播放列表
        let extra_plan = core
            .resolve_bluray_playlist_local(&disc_root, Some(5))
            .await
            .unwrap();
        assert_eq!(extra_plan.playlist_id, 5);
        assert_eq!(extra_plan.segment_urls.len(), 1);
        assert!(extra_plan.segment_urls[0].ends_with("00009.m2ts"));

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

        let _ = std::fs::remove_dir_all(&dir);
    }
}
