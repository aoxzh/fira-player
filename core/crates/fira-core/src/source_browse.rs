// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 远端目录浏览与视频文件筛选。
//!
//! 供「添加媒体源」时的未保存目录浏览（`browse_source`）以及「已保存媒体源」的
//! 远端文件浏览器（`browse_saved_source`）复用，过滤 NAS 系统目录与隐藏文件，
//! 仅暴露可见子目录与可播放视频文件，并标注已入库状态。

use fira_vfs::{DirEntry, EntryKind, VfsPath};
use std::collections::HashSet;

/// 远端目录浏览支持的视频文件扩展名（小写）。
pub const BROWSE_VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "mp4", "mov", "avi", "webm", "ts", "m2ts", "flv", "wmv", "m4v", "mpg", "mpeg", "rmvb",
    "strm", "iso",
];

/// NAS 与操作系统保留目录（在浏览媒体文件夹时自动隐藏）。
const SYSTEM_DIRS: &[&str] = &[
    "@eaDir",
    "#recycle",
    "#snapshot",
    "$RECYCLE.BIN",
    "System Volume Information",
    "lost+found",
];

/// 远端一层目录里的单个视频文件条目。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SourceVideoEntry {
    /// 文件名（保留原始大小写）。
    pub name: String,
    /// 相对媒体源根目录的路径（`/` 分隔）。
    pub path: String,
    /// 文件大小（字节；未知时为 0）。
    pub size: u64,
    /// 修改时间（Unix 毫秒；未知时为 0）。
    pub mtime_ms: i64,
    /// 是否已经导入本地资料库（浏览已保存媒体源时填充）。
    pub imported: bool,
}

/// 一层目录的浏览结果。
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct SourceListing {
    /// 子文件夹名（不含隐藏 / NAS 系统目录），按名称不区分大小写排序并去重。
    pub folders: Vec<String>,
    /// 这一层直接包含的视频文件数量（不递归）。
    pub video_files: u32,
    /// 这一层直接包含的视频文件列表（按名称不区分大小写排序并去重）。
    pub files: Vec<SourceVideoEntry>,
    /// 这一层里已有已入库视频的直属子文件夹名集合（浏览已保存媒体源时填充）。
    pub imported_folders: Vec<String>,
}

/// 判断路径扩展名是否属于可浏览播放的视频文件。
pub fn is_browse_video_file(path: &VfsPath) -> bool {
    path.extension()
        .is_some_and(|ext| BROWSE_VIDEO_EXTENSIONS.contains(&ext.to_ascii_lowercase().as_str()))
}

fn is_hidden(name: &str) -> bool {
    name.starts_with('.') || SYSTEM_DIRS.iter().any(|d| d.eq_ignore_ascii_case(name))
}

impl SourceListing {
    /// 从 `list_dir` 的原始目录项整理出子文件夹与视频文件列表（不含入库状态）。
    pub fn from_entries(entries: Vec<DirEntry>) -> Self {
        Self::from_entries_with_imported(entries, &HashSet::new(), &HashSet::new())
    }

    /// 从 `list_dir` 的原始目录项整理出子文件夹与视频文件列表，并附带已入库标记。
    ///
    /// - `imported_files`：当前目录中已入库视频的完整相对路径（`VfsPath::as_str()`）；
    /// - `imported_folder_names`：当前目录中已有已入库视频的直属子目录名称。
    pub fn from_entries_with_imported(
        entries: Vec<DirEntry>,
        imported_files: &HashSet<String>,
        imported_folder_names: &HashSet<String>,
    ) -> Self {
        let mut folders = Vec::new();
        let mut files = Vec::new();

        for entry in entries {
            let Some(name) = entry.path.file_name().map(str::to_string) else {
                continue;
            };
            if is_hidden(&name) {
                continue;
            }
            match entry.meta.kind {
                EntryKind::Dir => folders.push(name),
                EntryKind::File if is_browse_video_file(&entry.path) => {
                    let path_str = entry.path.as_str().to_string();
                    let imported = imported_files.contains(&path_str);
                    files.push(SourceVideoEntry {
                        name,
                        path: path_str,
                        size: entry.meta.size,
                        mtime_ms: entry.meta.mtime_ms,
                        imported,
                    });
                }
                _ => {}
            }
        }

        folders.sort_by(|a, b| {
            a.to_lowercase()
                .cmp(&b.to_lowercase())
                .then_with(|| a.cmp(b))
        });
        folders.dedup();

        files.sort_by(|a, b| {
            a.name
                .to_lowercase()
                .cmp(&b.name.to_lowercase())
                .then_with(|| a.path.cmp(&b.path))
        });
        files.dedup_by(|a, b| a.path == b.path);

        let imported_folders: Vec<String> = folders
            .iter()
            .filter(|f| imported_folder_names.contains(*f))
            .cloned()
            .collect();
        let video_files = files.len().min(u32::MAX as usize) as u32;

        Self {
            folders,
            video_files,
            files,
            imported_folders,
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use fira_vfs::{FileMeta, VfsPath};

    fn entry(path: &str, kind: EntryKind, size: u64) -> DirEntry {
        DirEntry {
            path: VfsPath::parse(path).expect("valid vfs path"),
            meta: FileMeta {
                kind,
                size,
                mtime_ms: 1_700_000_000_000,
            },
        }
    }

    #[test]
    fn filters_hidden_system_dirs_and_marks_imported_videos() {
        let imported_files: HashSet<String> = [
            "Videos/a_movie.MKV".to_string(),
            "Videos/bluray.iso".to_string(),
        ]
        .into_iter()
        .collect();
        let imported_folders: HashSet<String> = ["Anime".to_string()].into_iter().collect();

        let listing = SourceListing::from_entries_with_imported(
            vec![
                entry("Videos/movies", EntryKind::Dir, 0),
                entry("Videos/Anime", EntryKind::Dir, 0),
                entry("Videos/Anime", EntryKind::Dir, 0),
                entry("Videos/@eaDir", EntryKind::Dir, 0),
                entry("Videos/.fira", EntryKind::Dir, 0),
                entry("Videos/#recycle", EntryKind::Dir, 0),
                entry("Videos/#snapshot", EntryKind::Dir, 0),
                entry("Videos/$RECYCLE.BIN", EntryKind::Dir, 0),
                entry("Videos/System Volume Information", EntryKind::Dir, 0),
                entry("Videos/lost+found", EntryKind::Dir, 0),
                entry("Videos/b_clip.mp4", EntryKind::File, 2048),
                entry("Videos/a_movie.MKV", EntryKind::File, 4096),
                entry("Videos/bluray.iso", EntryKind::File, 8192),
                entry("Videos/old_drama.rmvb", EntryKind::File, 1024),
                entry("Videos/._appledouble.mkv", EntryKind::File, 512),
                entry("Videos/poster.jpg", EntryKind::File, 300),
                entry("Videos/subtitle.ass", EntryKind::File, 128),
                entry("Videos/symlink", EntryKind::Other, 0),
            ],
            &imported_files,
            &imported_folders,
        );

        assert_eq!(listing.folders, vec!["Anime", "movies"]);
        assert_eq!(listing.imported_folders, vec!["Anime"]);
        assert_eq!(listing.video_files, 4);
        assert_eq!(listing.files.len(), 4);

        assert_eq!(listing.files[0].name, "a_movie.MKV");
        assert!(listing.files[0].imported);
        assert_eq!(listing.files[0].size, 4096);

        assert_eq!(listing.files[1].name, "b_clip.mp4");
        assert!(!listing.files[1].imported);

        assert_eq!(listing.files[2].name, "bluray.iso");
        assert!(listing.files[2].imported);

        assert_eq!(listing.files[3].name, "old_drama.rmvb");
        assert!(!listing.files[3].imported);
    }

    #[test]
    fn from_entries_leaves_imported_empty() {
        let listing = SourceListing::from_entries(vec![
            entry("Dune.2021.m2ts", EntryKind::File, 10_000),
            entry("Series", EntryKind::Dir, 0),
        ]);
        assert_eq!(listing.folders, vec!["Series"]);
        assert_eq!(listing.video_files, 1);
        assert!(!listing.files[0].imported);
        assert!(listing.imported_folders.is_empty());
    }
}
