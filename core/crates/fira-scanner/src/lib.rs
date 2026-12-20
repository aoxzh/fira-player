// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player 影视扫描器：目录遍历、视频与外挂字幕/NFO/侧车海报匹配。

pub mod filename;
pub mod nfo;

use crate::filename::{parse_video_filename, ParsedFilename};
use crate::nfo::{parse_nfo, ParsedNfo};
use fira_types::{MediaStreamInfo, Result, StreamKind, VideoProbeInfo};
use fira_vfs::{EntryKind, Vfs, VfsPath};
use std::collections::VecDeque;

/// 支持的视频文件扩展名（小写）。
pub const VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts", "flv", "wmv", "rmvb", "strm",
];

/// 支持的外挂字幕文件扩展名（小写）。
pub const SUBTITLE_EXTENSIONS: &[&str] = &["ass", "ssa", "srt", "vtt", "sup", "sub", "idx"];

/// 扫描得到的单条视频文件及同目录关联资源。
#[derive(Debug, Clone)]
pub struct ScannedVideo {
    /// 源内相对路径。
    pub path: VfsPath,
    /// 文件大小（字节）。
    pub size: u64,
    /// 修改时间（Unix 毫秒）。
    pub mtime_ms: i64,
    /// 文件名智能解析结果。
    pub parsed: ParsedFilename,
    /// 本地 `.nfo` 优先解析结果（如有）。
    pub nfo: Option<ParsedNfo>,
    /// 所属剧集根目录的 `tvshow.nfo`（如有）。
    pub series_nfo: Option<ParsedNfo>,
    /// 轻量容器探测结果（极速扫描模式可为 `None`）。
    pub probe: Option<VideoProbeInfo>,
    /// 匹配到的外挂字幕列表。
    pub external_subtitles: Vec<MediaStreamInfo>,
    /// 同目录海报路径（如有）。
    pub sidecar_poster: Option<VfsPath>,
    /// 同目录横幅剧照路径（如有）。
    pub sidecar_backdrop: Option<VfsPath>,
}

/// 扫描选项。
#[derive(Debug, Clone)]
pub struct ScanOptions {
    /// 是否执行轻量容器头尾探测（大网盘极速建库时可设为 `false`）。
    pub probe_headers: bool,
    /// 是否解析同目录 `.nfo` 文件。
    pub read_nfo: bool,
}

impl Default for ScanOptions {
    fn default() -> Self {
        Self {
            probe_headers: true,
            read_nfo: true,
        }
    }
}

/// 判断路径是否为支持的视频文件。
pub fn is_video_file(name: &str) -> bool {
    ext_lower(name).is_some_and(|e| VIDEO_EXTENSIONS.contains(&e.as_str()))
}

/// 判断路径是否为外挂字幕文件。
pub fn is_subtitle_file(name: &str) -> bool {
    ext_lower(name).is_some_and(|e| SUBTITLE_EXTENSIONS.contains(&e.as_str()))
}

fn ext_lower(name: &str) -> Option<String> {
    let (_, ext) = name.rsplit_once('.')?;
    (!ext.is_empty() && ext.len() <= 6).then(|| ext.to_ascii_lowercase())
}

fn stem_of(name: &str) -> &str {
    name.rsplit_once('.').map(|(s, _)| s).unwrap_or(name)
}

fn is_ignored_dir(name: &str) -> bool {
    matches!(
        name,
        ".fira" | ".lekis" | "@eaDir" | "#recycle" | "$RECYCLE.BIN" | "System Volume Information"
    ) || name.starts_with('.')
}

/// 从外挂字幕文件名后缀提取语言标签（如 `ep01.chs.ass` -> `zh-Hans`）。
pub fn detect_subtitle_language(sub_file_name: &str, video_stem: &str) -> Option<String> {
    let sub_stem = stem_of(sub_file_name);
    let suffix = sub_stem
        .strip_prefix(video_stem)
        .unwrap_or(sub_stem)
        .trim_start_matches(['.', '_', '-', ' '])
        .to_ascii_lowercase();
    if suffix.is_empty() {
        return None;
    }
    for token in suffix.split(['.', '_', '-', ' ']) {
        match token {
            "chs" | "sc" | "gb" | "zh-cn" | "zh-hans" | "hans" => {
                return Some("zh-Hans".to_string());
            }
            "cht" | "tc" | "big5" | "zh-tw" | "zh-hant" | "hant" => {
                return Some("zh-Hant".to_string());
            }
            "zh" | "chi" | "zho" | "cn" => return Some("zh".to_string()),
            "en" | "eng" => return Some("en".to_string()),
            "ja" | "jp" | "jpn" => return Some("ja".to_string()),
            "ko" | "kor" => return Some("ko".to_string()),
            "jpsc" | "jpchs" => return Some("zh-Hans".to_string()),
            "jptc" | "jpcht" => return Some("zh-Hant".to_string()),
            _ => {}
        }
    }
    None
}

/// 遍历 VFS 目录树，输出带文件名解析、NFO、外挂字幕和可选头尾探测的扫描结果。
pub async fn scan_directory(
    vfs: &dyn Vfs,
    root: &VfsPath,
    options: &ScanOptions,
) -> Result<Vec<ScannedVideo>> {
    let mut queue = VecDeque::new();
    queue.push_back(root.clone());
    let mut results = Vec::new();

    while let Some(dir) = queue.pop_front() {
        let entries = match vfs.list_dir(&dir).await {
            Ok(e) => e,
            Err(err) => {
                tracing::warn!(target: "fira_scanner", dir = %dir.as_str(), error = %err, "list_dir failed");
                continue;
            }
        };

        let mut videos = Vec::new();
        let mut subtitles = Vec::new();
        let mut nfo_files = Vec::new();
        let mut poster: Option<VfsPath> = None;
        let mut backdrop: Option<VfsPath> = None;

        for entry in entries {
            let name = entry.path.file_name().unwrap_or_default().to_string();
            match entry.meta.kind {
                EntryKind::Dir => {
                    if !is_ignored_dir(&name) {
                        queue.push_back(entry.path);
                    }
                }
                EntryKind::File => {
                    let lower = name.to_ascii_lowercase();
                    if is_video_file(&lower) {
                        videos.push(entry);
                    } else if is_subtitle_file(&lower) {
                        subtitles.push(entry.path);
                    } else if lower.ends_with(".nfo") {
                        nfo_files.push(entry.path);
                    } else if matches!(
                        lower.as_str(),
                        "poster.jpg" | "poster.png" | "poster.webp" | "folder.jpg" | "cover.jpg"
                    ) {
                        poster = Some(entry.path);
                    } else if matches!(
                        lower.as_str(),
                        "fanart.jpg" | "fanart.png" | "backdrop.jpg" | "backdrop.webp"
                    ) {
                        backdrop = Some(entry.path);
                    }
                }
                EntryKind::Other => {}
            }
        }

        if videos.is_empty() {
            continue;
        }

        // 若存在 `Subs` / `Subtitles` 子目录，顺带收集外挂字幕
        for sub_dir_name in ["Subs", "Subtitles", "subs", "subtitles"] {
            let sub_dir = dir.join(sub_dir_name);
            if let Ok(sub_entries) = vfs.list_dir(&sub_dir).await {
                for se in sub_entries {
                    if se.meta.kind == EntryKind::File
                        && is_subtitle_file(se.path.file_name().unwrap_or_default())
                    {
                        subtitles.push(se.path);
                    }
                }
            }
        }

        // 解析目录级 tvshow.nfo / movie.nfo
        let mut dir_tvshow_nfo: Option<ParsedNfo> = None;
        let mut dir_movie_nfo: Option<ParsedNfo> = None;
        if options.read_nfo {
            for nfo_path in &nfo_files {
                let lower = nfo_path
                    .file_name()
                    .unwrap_or_default()
                    .to_ascii_lowercase();
                if lower == "tvshow.nfo" {
                    dir_tvshow_nfo = read_nfo_file(vfs, nfo_path).await;
                } else if lower == "movie.nfo" {
                    dir_movie_nfo = read_nfo_file(vfs, nfo_path).await;
                }
            }
        }

        let parent_dir_name = dir.file_name().map(str::to_string);

        for video in videos {
            let file_name = video.path.file_name().unwrap_or_default().to_string();
            let v_stem = stem_of(&file_name);
            let v_stem_lower = v_stem.to_ascii_lowercase();

            let parsed = parse_video_filename(&file_name, parent_dir_name.as_deref());

            // 匹配同名 .nfo
            let mut item_nfo = None;
            if options.read_nfo {
                if let Some(matched_nfo) = nfo_files.iter().find(|p| {
                    stem_of(p.file_name().unwrap_or_default()).eq_ignore_ascii_case(v_stem)
                }) {
                    item_nfo = read_nfo_file(vfs, matched_nfo).await;
                } else if dir_movie_nfo.is_some() {
                    item_nfo = dir_movie_nfo.clone();
                }
            }

            // 匹配外挂字幕（与视频文件同前缀）
            let mut ext_subs = Vec::new();
            for (idx, sub_path) in subtitles.iter().enumerate() {
                let sub_name = sub_path.file_name().unwrap_or_default();
                let sub_lower = sub_name.to_ascii_lowercase();
                if sub_lower.starts_with(&v_stem_lower) {
                    let format = ext_lower(sub_name).unwrap_or_else(|| "srt".to_string());
                    let lang = detect_subtitle_language(sub_name, v_stem);
                    ext_subs.push(MediaStreamInfo {
                        index: -((idx as i32) + 1),
                        kind: StreamKind::Subtitle,
                        codec: format,
                        language: lang,
                        title: Some(sub_name.to_string()),
                        width: None,
                        height: None,
                        channels: None,
                        is_default: false,
                        is_forced: false,
                        is_external: true,
                        external_path: Some(sub_path.as_str().to_string()),
                    });
                }
            }

            let probe = if options.probe_headers {
                match fira_media_probe::probe_vfs(vfs, &video.path, Some(video.meta.size)).await {
                    Ok(p) => Some(p),
                    Err(err) => {
                        tracing::debug!(
                            target: "fira_scanner",
                            path = %video.path.as_str(),
                            error = %err,
                            "media probe failed, continuing with filename metadata"
                        );
                        None
                    }
                }
            } else {
                None
            };

            results.push(ScannedVideo {
                path: video.path,
                size: video.meta.size,
                mtime_ms: video.meta.mtime_ms,
                parsed,
                nfo: item_nfo,
                series_nfo: dir_tvshow_nfo.clone(),
                probe,
                external_subtitles: ext_subs,
                sidecar_poster: poster.clone(),
                sidecar_backdrop: backdrop.clone(),
            });
        }
    }

    Ok(results)
}

async fn read_nfo_file(vfs: &dyn Vfs, path: &VfsPath) -> Option<ParsedNfo> {
    let bytes = vfs.read_range(path, 0..256 * 1024).await.ok()?;
    let text = std::str::from_utf8(&bytes).ok()?;
    parse_nfo(text)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_vfs::LocalVfs;

    #[tokio::test]
    async fn scans_local_directory_with_nfo_and_external_subtitles() {
        let dir = std::env::temp_dir().join(format!("fira_scan_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");
        std::fs::write(dir.join("Inception (2010) 2160p HDR10.mkv"), b"dummy").expect("write mkv");
        std::fs::write(
            dir.join("Inception (2010) 2160p HDR10.chs.ass"),
            b"[Script Info]",
        )
        .expect("write sub");
        std::fs::write(
            dir.join("movie.nfo"),
            "<movie><title>盗梦空间</title><year>2010</year><uniqueid type=\"tmdb\">27205</uniqueid></movie>",
        )
        .expect("write nfo");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let scanned = scan_directory(&vfs, &VfsPath::root(), &ScanOptions::default())
            .await
            .expect("scan");

        assert_eq!(scanned.len(), 1);
        let item = &scanned[0];
        assert_eq!(
            item.nfo.as_ref().and_then(|n| n.title.as_deref()),
            Some("盗梦空间")
        );
        assert_eq!(item.external_subtitles.len(), 1);
        assert_eq!(item.external_subtitles[0].codec, "ass");
        assert_eq!(
            item.external_subtitles[0].language.as_deref(),
            Some("zh-Hans")
        );

        let _ = std::fs::remove_dir_all(&dir);
    }
}
