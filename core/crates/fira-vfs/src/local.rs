//! 本地文件系统（含移动硬盘）。

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{FiraError, Result, SourceKind};
use notify::{EventKind, RecommendedWatcher, RecursiveMode, Watcher};
use std::io::{Read, Seek, SeekFrom};
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::UNIX_EPOCH;
use tokio::sync::mpsc;

static LOCAL_TMP_SEQ: AtomicU64 = AtomicU64::new(1);

/// 本地文件夹实时监听句柄（LIB-04）：drop 时自动停止监听。
pub struct LocalFolderWatcher {
    _watcher: RecommendedWatcher,
}

/// 本地文件系统。
///
/// TODO(SRC-01)：按卷 ID 识别移动硬盘（盘符变了也能认出来）。
pub struct LocalVfs {
    root: PathBuf,
}

impl LocalVfs {
    /// 以 `root` 为根目录创建。
    pub fn new(root: impl AsRef<Path>) -> Result<Self> {
        let root = root.as_ref().to_path_buf();
        if !root.is_absolute() {
            return Err(FiraError::invalid(
                "local source root must be an absolute path",
            ));
        }
        Ok(Self { root })
    }

    /// 递归监听本地根目录下的文件增删改事件（LIB-04）。
    ///
    /// 只推送可能改变曲库的 Create / Modify / Remove 事件；调用方负责防抖并触发增量扫描。
    pub fn watch(&self) -> Result<(LocalFolderWatcher, mpsc::UnboundedReceiver<Vec<PathBuf>>)> {
        let (tx, rx) = mpsc::unbounded_channel();
        let mut watcher =
            notify::recommended_watcher(move |res: notify::Result<notify::Event>| match res {
                Ok(event) => {
                    let relevant = matches!(
                        event.kind,
                        EventKind::Create(_) | EventKind::Modify(_) | EventKind::Remove(_)
                    );
                    if relevant {
                        let paths: Vec<PathBuf> = event
                            .paths
                            .into_iter()
                            .filter(|p| !is_ignored_watch_path(p))
                            .collect();
                        if !paths.is_empty() {
                            let _ = tx.send(paths);
                        }
                    }
                }
                Err(e) => {
                    tracing::debug!(target: "vfs::local::watch", error = %e, "fs watch error");
                }
            })
            .map_err(|e| FiraError::internal(format!("init local watcher: {e}")))?;

        watcher
            .watch(&self.root, RecursiveMode::Recursive)
            .map_err(|e| FiraError::internal(format!("watch {}: {e}", self.root.display())))?;

        Ok((LocalFolderWatcher { _watcher: watcher }, rx))
    }

    fn resolve(&self, path: &VfsPath) -> PathBuf {
        let mut full = self.root.clone();
        for part in path.as_str().split('/').filter(|s| !s.is_empty()) {
            full.push(part);
        }
        full
    }
}

fn is_ignored_watch_path(path: &Path) -> bool {
    for component in path.components() {
        if let std::path::Component::Normal(name) = component {
            let name = name.to_string_lossy();
            if name == ".fira"
                || name == "@eaDir"
                || name == ".fira-meta.json"
                || name.ends_with(".fira-tmp")
                || name.ends_with(".fira.tmp")
                || name.ends_with(".fira-backup.json")
            {
                return true;
            }
        }
    }
    false
}

fn to_meta(m: &std::fs::Metadata) -> FileMeta {
    let kind = if m.is_file() {
        EntryKind::File
    } else if m.is_dir() {
        EntryKind::Dir
    } else {
        EntryKind::Other
    };
    let mtime_ms = m
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    FileMeta {
        kind,
        size: if m.is_file() { m.len() } else { 0 },
        mtime_ms,
    }
}

#[async_trait]
impl Vfs for LocalVfs {
    fn kind(&self) -> SourceKind {
        SourceKind::Local
    }

    fn capabilities(&self) -> VfsCapabilities {
        VfsCapabilities {
            writable: true,
            watch: true,
            reliable_dir_mtime: true,
            suggested_concurrency: 16,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let mut rd = tokio::fs::read_dir(self.resolve(dir)).await?;
        let mut out = Vec::new();
        while let Some(entry) = rd.next_entry().await? {
            let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
                tracing::warn!(target: "vfs::local", "skipping non-UTF-8 file name");
                continue;
            };
            let meta = match entry.metadata().await {
                Ok(m) => to_meta(&m),
                Err(e) => {
                    tracing::debug!(target: "vfs::local", error = %e, "stat failed, skipping");
                    continue;
                }
            };
            out.push(DirEntry {
                path: dir.join(&name),
                meta,
            });
        }
        Ok(out)
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        Ok(to_meta(&tokio::fs::metadata(self.resolve(path)).await?))
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        if range.end < range.start {
            return Err(FiraError::invalid("range end < start"));
        }
        let want = range.end - range.start;
        if want == 0 {
            return Ok(Bytes::new());
        }
        let target = self.resolve(path);
        let start_req = range.start;
        let end_req = range.end;
        tokio::task::spawn_blocking(move || -> Result<Bytes> {
            let mut file = std::fs::File::open(&target)?;
            let len = file.metadata()?.len();
            let start = start_req.min(len);
            let end = end_req.min(len);
            let to_read = usize::try_from(end.saturating_sub(start))
                .map_err(|_| FiraError::invalid("read range exceeds addressable memory"))?;
            if to_read == 0 {
                return Ok(Bytes::new());
            }
            file.seek(SeekFrom::Start(start))?;
            let mut buf = vec![0u8; to_read];
            let mut filled = 0usize;
            while filled < to_read {
                let n = file.read(&mut buf[filled..])?;
                if n == 0 {
                    break;
                }
                filled += n;
            }
            buf.truncate(filled);
            Ok(Bytes::from(buf))
        })
        .await
        .map_err(|e| FiraError::internal(format!("local read_range join error: {e}")))?
    }

    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
        let target = self.resolve(path);
        let seq = LOCAL_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let base_name = target
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("file");
        let tmp = target.with_file_name(format!("{base_name}.{}.{seq}.fira-tmp", std::process::id()));
        if let Err(err) = tokio::fs::write(&tmp, &data).await {
            let _ = tokio::fs::remove_file(&tmp).await;
            return Err(err.into());
        }
        if let Err(err) = tokio::fs::rename(&tmp, &target).await {
            let _ = tokio::fs::remove_file(&tmp).await;
            return Err(err.into());
        }
        Ok(())
    }

    async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
        tokio::fs::create_dir_all(self.resolve(path)).await?;
        Ok(())
    }

    async fn delete_file(&self, path: &VfsPath) -> Result<()> {
        if path.is_root() {
            return Err(FiraError::invalid("不能删除根目录"));
        }
        match tokio::fs::remove_file(self.resolve(path)).await {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(e.into()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn list_read_write_roundtrip() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("fira-vfs-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir)?;
        let vfs = LocalVfs::new(&dir)?;
        let p = VfsPath::parse("a.flac").unwrap_or_default();
        vfs.write_atomic(&p, Bytes::from_static(b"0123456789"))
            .await?;

        let entries = vfs.list_dir(&VfsPath::root()).await?;
        assert!(entries.iter().any(|e| e.path == p && e.meta.size == 10));

        let head = vfs.read_range(&p, 0..4).await?;
        assert_eq!(&head[..], b"0123");
        let tail = vfs.read_range(&p, 8..100).await?;
        assert_eq!(&tail[..], b"89");

        std::fs::remove_dir_all(&dir)?;
        Ok(())
    }

    #[tokio::test]
    async fn watch_detects_new_audio_file() -> Result<()> {
        let dir = std::env::temp_dir().join(format!("fira-vfs-watch-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir)?;
        let vfs = LocalVfs::new(&dir)?;
        assert!(vfs.capabilities().watch);
        let (_guard, mut rx) = vfs.watch()?;
        let target = dir.join("track.flac");
        tokio::fs::write(&target, b"fLaC").await?;
        let got = tokio::time::timeout(std::time::Duration::from_secs(3), rx.recv()).await;
        let _ = std::fs::remove_dir_all(&dir);
        assert!(
            got.ok().flatten().is_some(),
            "expected fs watcher to emit event on file creation"
        );
        Ok(())
    }

    #[test]
    fn watch_filter_skips_internal_lekis_paths() {
        assert!(is_ignored_watch_path(Path::new(
            "/music/.fira/index/abc.cbor.zst"
        )));
        assert!(is_ignored_watch_path(Path::new(
            "/music/album/cover.fira-tmp"
        )));
        assert!(is_ignored_watch_path(Path::new(
            "/music/album/.fira-meta.json"
        )));
        assert!(is_ignored_watch_path(Path::new(
            "/music/album/a.flac.fira-backup.json"
        )));
        assert!(!is_ignored_watch_path(Path::new("/music/album/a.flac")));
        assert!(!is_ignored_watch_path(Path::new("/music/album/cover.jpg")));
    }

    #[tokio::test]
    async fn write_atomic_handles_concurrent_same_stem_files_and_ignores_tmp() -> Result<()> {
        let dir = std::env::temp_dir().join(format!(
            "fira-vfs-atomic-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir)?;
        let vfs = LocalVfs::new(&dir)?;
        let nfo = VfsPath::parse("movie.nfo").unwrap_or_default();
        let jpg = VfsPath::parse("movie.jpg").unwrap_or_default();

        let (r1, r2) = tokio::join!(
            vfs.write_atomic(&nfo, Bytes::from_static(b"<movie/>")),
            vfs.write_atomic(&jpg, Bytes::from_static(b"\xff\xd8\xff\xd9")),
        );
        r1?;
        r2?;

        assert_eq!(vfs.read_range(&nfo, 0..100).await?.as_ref(), b"<movie/>");
        assert_eq!(
            vfs.read_range(&jpg, 0..100).await?.as_ref(),
            b"\xff\xd8\xff\xd9"
        );
        assert!(vfs.read_range(&nfo, 4..4).await?.is_empty());
        #[allow(clippy::reversed_empty_ranges)]
        let invalid_range = 8..4;
        assert!(vfs.read_range(&nfo, invalid_range).await.is_err());

        // No stray temp files remain in the directory.
        let leftover: Vec<_> = std::fs::read_dir(&dir)?
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().ends_with(".fira-tmp"))
            .collect();
        assert!(leftover.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
        Ok(())
    }
}
