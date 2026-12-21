// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 离线缓存任务调度器（支持本地/NAS/媒体服务器流式下载、取消与空间配额）。

use crate::FiraCore;
use fira_library::{OfflineDownloadRecord, OfflineStatus};
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, MediaItemId, Result};
use futures_util::StreamExt;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::watch;

/// 离线缓存空间配额设置键（单位 MiB，`"0"` 表示不限）。
pub const SETTING_OFFLINE_QUOTA_MB: &str = "offline.quota_mb";
/// 默认配额：20 GiB。
pub const DEFAULT_OFFLINE_QUOTA_MB: u64 = 20 * 1024;

/// 离线存储空间统计摘要。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OfflineStorageSummary {
    /// 已完成离线缓存占用的字节数。
    pub used_bytes: u64,
    /// 配额上限（MiB；`0` 表示不限制）。
    pub quota_mb: u64,
    /// 已完成数量。
    pub completed_count: u64,
    /// 正在排队或下载中的任务数量。
    pub active_count: u64,
}

#[derive(Default)]
pub(crate) struct OfflineHub {
    cancels: Mutex<HashMap<MediaItemId, watch::Sender<bool>>>,
}

impl OfflineHub {
    fn register(&self, id: MediaItemId) -> watch::Receiver<bool> {
        let (tx, rx) = watch::channel(false);
        if let Ok(mut guard) = self.cancels.lock() {
            if let Some(prev) = guard.insert(id, tx) {
                let _ = prev.send(true);
            }
        }
        rx
    }

    fn cancel(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.cancels.lock() {
            if let Some(tx) = guard.remove(&id) {
                let _ = tx.send(true);
            }
        }
    }

    fn finish(&self, id: MediaItemId) {
        if let Ok(mut guard) = self.cancels.lock() {
            guard.remove(&id);
        }
    }
}

impl FiraCore {
    /// 离线缓存根目录（`<data_dir>/offline`）。
    pub fn offline_dir(&self) -> PathBuf {
        self.data_dir.join("offline")
    }

    /// 列出全部离线下载记录。
    pub async fn offline_list(&self) -> Result<Vec<OfflineDownloadRecord>> {
        self.library.list_offline_downloads().await
    }

    /// 获取离线缓存空间与任务统计。
    pub async fn offline_storage(&self) -> Result<OfflineStorageSummary> {
        let list = self.library.list_offline_downloads().await?;
        let quota_mb = self.offline_quota_mb().await;
        let mut used_bytes = 0u64;
        let mut completed_count = 0u64;
        let mut active_count = 0u64;
        for item in list {
            match item.status {
                OfflineStatus::Completed => {
                    completed_count += 1;
                    let on_disk = std::fs::metadata(&item.local_path)
                        .map(|m| m.len())
                        .unwrap_or(item.bytes_done);
                    used_bytes = used_bytes.saturating_add(on_disk);
                }
                OfflineStatus::Queued | OfflineStatus::Downloading => {
                    active_count += 1;
                }
                OfflineStatus::Failed | OfflineStatus::Cancelled => {}
            }
        }
        Ok(OfflineStorageSummary {
            used_bytes,
            quota_mb,
            completed_count,
            active_count,
        })
    }

    /// 读取离线空间配额（MiB，`0` 表示不限制）。
    pub async fn offline_quota_mb(&self) -> u64 {
        self.library
            .get_setting(SETTING_OFFLINE_QUOTA_MB.to_string())
            .await
            .ok()
            .flatten()
            .and_then(|v| v.trim().parse::<u64>().ok())
            .unwrap_or(DEFAULT_OFFLINE_QUOTA_MB)
    }

    /// 设置离线空间配额（MiB，`0` 表示不限制）。
    pub async fn offline_set_quota_mb(&self, quota_mb: u64) -> Result<OfflineStorageSummary> {
        self.library
            .set_setting(SETTING_OFFLINE_QUOTA_MB.to_string(), quota_mb.to_string())
            .await?;
        self.offline_storage().await
    }

    /// 将指定影片加入离线下载队列并立即在后台开始缓存。
    pub async fn offline_enqueue(&self, item_id: MediaItemId) -> Result<OfflineDownloadRecord> {
        if let Some(existing) = self.library.get_offline_download(item_id).await? {
            if existing.status == OfflineStatus::Completed
                && Path::new(&existing.local_path).exists()
            {
                return Ok(existing);
            }
        }

        let detail = self.library.get_media_detail(item_id).await?;
        let target = self.resolve_playback_uncached(item_id).await?;
        let quota_mb = self.offline_quota_mb().await;
        if quota_mb > 0 {
            let used = self.library.offline_total_bytes().await?;
            let quota_bytes = quota_mb.saturating_mul(1024 * 1024);
            if used.saturating_add(target.size_bytes) > quota_bytes {
                return Err(FiraError::invalid(
                    "offline cache quota exceeded; raise quota or remove old downloads",
                ));
            }
        }

        let dir = self.offline_dir();
        std::fs::create_dir_all(&dir)?;
        let ext =
            crate::connect::stream::extension_from_uri_or_container(&target.container, &target.uri);
        let final_path = dir.join(format!("item_{}.{ext}", item_id.0));
        let local_path_str = final_path.to_string_lossy().to_string();

        let rec = OfflineDownloadRecord {
            item_id,
            item_uid: target.item_uid.clone(),
            title: target.title.clone(),
            subtitle: target.subtitle.clone(),
            container: ext,
            poster_path: detail.summary.poster_path,
            local_path: local_path_str,
            status: OfflineStatus::Queued,
            bytes_done: 0,
            bytes_total: target.size_bytes,
            error: None,
            updated_at: now_ms(),
        };
        self.library.upsert_offline_download(rec.clone()).await?;

        let cancel_rx = self.offline.register(item_id);
        let core = self.clone();
        let src_uri = target.uri.clone();
        let expected_size = target.size_bytes;
        tokio::spawn(async move {
            run_download_task(core, item_id, src_uri, final_path, expected_size, cancel_rx).await;
        });
        Ok(rec)
    }

    /// 取消正在进行的离线下载任务。
    pub async fn offline_cancel(&self, item_id: MediaItemId) -> Result<()> {
        self.offline.cancel(item_id);
        self.library
            .update_offline_progress(item_id, OfflineStatus::Cancelled, 0, 0, None)
            .await?;
        Ok(())
    }

    /// 删除离线缓存记录并清理本地视频文件。
    pub async fn offline_remove(&self, item_id: MediaItemId) -> Result<()> {
        self.offline.cancel(item_id);
        if let Some(path) = self.library.delete_offline_download(item_id).await? {
            if !path.is_empty() {
                let p = PathBuf::from(&path);
                let _ = std::fs::remove_file(&p);
                let part = part_path(&p);
                let _ = std::fs::remove_file(part);
            }
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }
}

fn part_path(final_path: &Path) -> PathBuf {
    let mut os = final_path.as_os_str().to_os_string();
    os.push(".part");
    PathBuf::from(os)
}

async fn run_download_task(
    core: FiraCore,
    item_id: MediaItemId,
    src_uri: String,
    final_path: PathBuf,
    expected_size: u64,
    cancel_rx: watch::Receiver<bool>,
) {
    let part = part_path(&final_path);
    let _ = core
        .library
        .update_offline_progress(item_id, OfflineStatus::Downloading, 0, expected_size, None)
        .await;

    let res = if src_uri.starts_with("http://") || src_uri.starts_with("https://") {
        download_http(&core, item_id, &src_uri, &part, expected_size, cancel_rx).await
    } else {
        copy_local(
            &core,
            item_id,
            Path::new(&src_uri),
            &part,
            expected_size,
            cancel_rx,
        )
        .await
    };

    core.offline.finish(item_id);
    match res {
        Ok((done, total)) => {
            if let Err(err) = std::fs::rename(&part, &final_path) {
                let _ = std::fs::remove_file(&part);
                let _ = core
                    .library
                    .update_offline_progress(
                        item_id,
                        OfflineStatus::Failed,
                        0,
                        total,
                        Some(format!("finalize offline file: {err}")),
                    )
                    .await;
                return;
            }
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Completed,
                    done,
                    total.max(done),
                    None,
                )
                .await;
            let _ = core.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Catalog,
            });
        }
        Err(err) if err.code == ErrorCode::Cancelled => {
            let _ = std::fs::remove_file(&part);
            let _ = core
                .library
                .update_offline_progress(item_id, OfflineStatus::Cancelled, 0, expected_size, None)
                .await;
        }
        Err(err) => {
            let _ = std::fs::remove_file(&part);
            let _ = core
                .library
                .update_offline_progress(
                    item_id,
                    OfflineStatus::Failed,
                    0,
                    expected_size,
                    Some(err.message),
                )
                .await;
        }
    }
}

async fn download_http(
    core: &FiraCore,
    item_id: MediaItemId,
    url: &str,
    dest: &Path,
    expected_size: u64,
    cancel_rx: watch::Receiver<bool>,
) -> Result<(u64, u64)> {
    let client = reqwest::Client::new();
    let resp = client
        .get(url)
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, format!("offline http: {e}")))?;
    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("offline http status {}", resp.status()),
        ));
    }
    let total = resp.content_length().unwrap_or(expected_size);
    let mut file = tokio::fs::File::create(dest).await?;
    let mut stream = resp.bytes_stream();
    let mut done = 0u64;
    let mut last_report = 0u64;

    while let Some(chunk) = stream.next().await {
        if *cancel_rx.borrow() {
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let bytes =
            chunk.map_err(|e| FiraError::new(ErrorCode::Network, format!("offline chunk: {e}")))?;
        file.write_all(&bytes).await?;
        done = done.saturating_add(bytes.len() as u64);
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = core
                .library
                .update_offline_progress(item_id, OfflineStatus::Downloading, done, total, None)
                .await;
        }
    }
    file.flush().await?;
    Ok((done, total.max(done)))
}

async fn copy_local(
    core: &FiraCore,
    item_id: MediaItemId,
    src: &Path,
    dest: &Path,
    expected_size: u64,
    cancel_rx: watch::Receiver<bool>,
) -> Result<(u64, u64)> {
    let mut reader = tokio::fs::File::open(src).await?;
    let total = reader
        .metadata()
        .await
        .map(|m| m.len())
        .unwrap_or(expected_size);
    let mut writer = tokio::fs::File::create(dest).await?;
    let mut buf = vec![0u8; 256 * 1024];
    let mut done = 0u64;
    let mut last_report = 0u64;

    loop {
        if *cancel_rx.borrow() {
            return Err(FiraError::new(ErrorCode::Cancelled, "cancelled"));
        }
        let n = reader.read(&mut buf).await?;
        if n == 0 {
            break;
        }
        writer.write_all(&buf[..n]).await?;
        done = done.saturating_add(n as u64);
        if done.saturating_sub(last_report) >= 512 * 1024 {
            last_report = done;
            let _ = core
                .library
                .update_offline_progress(item_id, OfflineStatus::Downloading, done, total, None)
                .await;
        }
    }
    writer.flush().await?;
    Ok((done, total.max(done)))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_types::{SourceConfig, SourceKind};
    use std::collections::BTreeMap;
    use std::time::Duration;

    #[tokio::test]
    async fn offline_download_caches_locally_and_serves_playback_offline() {
        let dir = std::env::temp_dir().join(format!("fira_offline_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let src_file = media_dir.join("Blade Runner (1982) 1080p.mp4");
        std::fs::write(&src_file, vec![0x42u8; 4096]).unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let source_id = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Media".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
            })
            .await
            .unwrap();
        core.scan_source(source_id, false).await.unwrap();
        let items = core.library().list_media(None, 10, 0).await.unwrap();
        let item_id = items[0].id;

        core.offline_enqueue(item_id).await.unwrap();
        let mut completed = None;
        for _ in 0..40 {
            let list = core.offline_list().await.unwrap();
            if let Some(rec) = list.into_iter().find(|r| r.item_id == item_id) {
                if rec.status == OfflineStatus::Completed {
                    completed = Some(rec);
                    break;
                }
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let rec = completed.expect("offline download completed");
        assert_eq!(rec.bytes_done, 4096);
        assert!(Path::new(&rec.local_path).exists());

        // 删除原始文件后仍应命中本地离线缓存！
        std::fs::remove_file(&src_file).unwrap();
        let target = core.resolve_playback(item_id).await.unwrap();
        assert_eq!(target.uri, rec.local_path);
        assert!(!target.via_proxy);

        core.offline_remove(item_id).await.unwrap();
        assert!(!Path::new(&rec.local_path).exists());
        assert!(core.offline_list().await.unwrap().is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
