// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! VLC 风格本机常见视频目录自动发现。
//!
//! 快速探测操作系统默认视频/下载目录（Windows / macOS / Linux / Android），
//! 仅做有界浅层遍历（深度 ≤ 2、总耗时预算 < 200ms），供用户一键导入并扫描。

use fira_scanner::is_video_file;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

/// 目录扫描最大遍历深度（0 = 目录自身，2 = 最多两层子目录）。
const MAX_DISCOVERY_DEPTH: usize = 2;
/// 单个候选目录最多检查的文件/目录项数，防止超大 Downloads 目录卡顿。
const MAX_ENTRIES_PER_FOLDER: usize = 500;
/// 单次发现调用的硬时间预算（180ms，确保整体 < 200ms）。
const TOTAL_DISCOVERY_BUDGET: Duration = Duration::from_millis(180);

/// 发现到的本机常见媒体目录信息。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LocalMediaFolder {
    /// 目录绝对路径。
    pub path: String,
    /// 人类可读的展示标签（如 `"Videos"`、`"Movies"`、`"Downloads"`）。
    pub label: String,
    /// 浅层统计（深度 ≤ 2）发现的视频文件数量。
    pub video_count: u32,
}

/// 发现当前操作系统下存在的常见本地视频目录，并附带快速浅层视频计数。
pub fn discover_local_media_folders() -> Vec<LocalMediaFolder> {
    let candidates = os_candidate_media_folders();
    discover_local_media_folders_in(&candidates)
}

/// 在给定 `(目录路径, 展示标签)` 候选列表上执行去重与快速浅层视频统计（便于离线单测）。
pub fn discover_local_media_folders_in(candidates: &[(PathBuf, String)]) -> Vec<LocalMediaFolder> {
    let deadline = Instant::now() + TOTAL_DISCOVERY_BUDGET;
    let mut seen: HashSet<PathBuf> = HashSet::new();
    let mut out = Vec::new();

    for (raw_path, label) in candidates {
        if !raw_path.is_dir() {
            continue;
        }
        let canonical = std::fs::canonicalize(raw_path).unwrap_or_else(|_| raw_path.clone());
        if !seen.insert(canonical) {
            continue;
        }
        let video_count = count_videos_bounded(raw_path, deadline);
        out.push(LocalMediaFolder {
            path: raw_path.to_string_lossy().to_string(),
            label: label.clone(),
            video_count,
        });
    }

    out
}

fn os_candidate_media_folders() -> Vec<(PathBuf, String)> {
    let mut list = Vec::new();

    #[cfg(target_os = "android")]
    {
        for (sub, label) in [
            ("/storage/emulated/0/Movies", "Movies"),
            ("/storage/emulated/0/Download", "Downloads"),
            ("/storage/emulated/0/DCIM", "DCIM"),
            ("/storage/emulated/0/Video", "Video"),
            ("/storage/emulated/0/Videos", "Videos"),
        ] {
            list.push((PathBuf::from(sub), label.to_string()));
        }
    }

    #[cfg(target_os = "windows")]
    {
        if let Some(home) = std::env::var_os("USERPROFILE").map(PathBuf::from) {
            list.push((home.join("Videos"), "Videos".to_string()));
            list.push((home.join("Movies"), "Movies".to_string()));
            list.push((home.join("Downloads"), "Downloads".to_string()));
        }
    }

    #[cfg(target_os = "macos")]
    {
        if let Some(home) = std::env::var_os("HOME").map(PathBuf::from) {
            list.push((home.join("Movies"), "Movies".to_string()));
            list.push((home.join("Downloads"), "Downloads".to_string()));
            list.push((home.join("Videos"), "Videos".to_string()));
        }
    }

    #[cfg(all(unix, not(target_os = "macos"), not(target_os = "android")))]
    {
        if let Some(xdg) = std::env::var_os("XDG_VIDEOS_DIR").map(PathBuf::from) {
            if !xdg.as_os_str().is_empty() {
                list.push((xdg, "Videos".to_string()));
            }
        }
        if let Some(home) = std::env::var_os("HOME").map(PathBuf::from) {
            list.push((home.join("Videos"), "Videos".to_string()));
            list.push((home.join("Movies"), "Movies".to_string()));
            list.push((home.join("Downloads"), "Downloads".to_string()));
        }
    }

    list
}

fn count_videos_bounded(root: &Path, deadline: Instant) -> u32 {
    let mut stack: Vec<(PathBuf, usize)> = vec![(root.to_path_buf(), 0)];
    let mut visited_entries = 0usize;
    let mut count = 0u32;

    while let Some((dir, depth)) = stack.pop() {
        if visited_entries >= MAX_ENTRIES_PER_FOLDER || Instant::now() >= deadline {
            break;
        }
        let Ok(read_dir) = std::fs::read_dir(&dir) else {
            continue;
        };
        for entry in read_dir.flatten() {
            visited_entries += 1;
            if visited_entries > MAX_ENTRIES_PER_FOLDER || Instant::now() >= deadline {
                break;
            }
            let name = entry.file_name();
            let name_str = name.to_string_lossy();
            if name_str.starts_with('.') {
                continue;
            }
            let Ok(ft) = entry.file_type() else {
                continue;
            };
            if ft.is_file() {
                if is_video_file(&name_str) {
                    count = count.saturating_add(1);
                }
            } else if ft.is_dir() && depth < MAX_DISCOVERY_DEPTH {
                stack.push((entry.path(), depth + 1));
            }
        }
    }

    count
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn discovers_existing_folders_counts_bounded_depth_and_deduplicates() {
        let base = std::env::temp_dir().join(format!(
            "fira_local_discovery_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&base);
        let videos = base.join("Videos");
        let sub1 = videos.join("Anime");
        let sub2 = sub1.join("Season01");
        let deep = sub2.join("TooDeep");
        std::fs::create_dir_all(&deep).unwrap();
        let downloads = base.join("Downloads");
        std::fs::create_dir_all(&downloads).unwrap();

        std::fs::write(videos.join("film.mkv"), b"v1").unwrap();
        std::fs::write(sub1.join("ep01.MP4"), b"v2").unwrap();
        std::fs::write(sub2.join("ep02.mkv"), b"v3").unwrap();
        // depth 3 (> MAX_DISCOVERY_DEPTH=2) should not be counted
        std::fs::write(deep.join("hidden_deep.mkv"), b"v4").unwrap();
        // non-video ignored
        std::fs::write(downloads.join("readme.txt"), b"txt").unwrap();

        let missing = base.join("NonExistent");
        let found = discover_local_media_folders_in(&[
            (videos.clone(), "Videos".to_string()),
            (videos.clone(), "Videos Dup".to_string()),
            (downloads.clone(), "Downloads".to_string()),
            (missing, "Missing".to_string()),
        ]);

        assert_eq!(found.len(), 2);
        assert_eq!(found[0].label, "Videos");
        assert_eq!(found[0].video_count, 3);
        assert_eq!(found[1].label, "Downloads");
        assert_eq!(found[1].video_count, 0);

        let _ = std::fs::remove_dir_all(&base);
    }
}
