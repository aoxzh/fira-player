// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）核心装配层。

pub mod discovery;
pub mod enrich;
pub mod stream_proxy;

pub use discovery::{DiscoveredKind, DiscoveredService, DiscoveryProtocol};
pub use enrich::{EnrichConfigStatus, EnrichRunStats, CRED_BANGUMI_TOKEN, CRED_TMDB_API_KEY};
pub use fira_library::{
    EnrichApplyPayload, EnrichCandidateInput, EnrichCandidateRecord, IngestStats, Library,
    MediaItemDetail, SourceRecord,
};
pub use stream_proxy::LoopbackStreamProxy;

use fira_scanner::ScanOptions;
use fira_types::*;
use fira_vfs::{Vfs, VfsPath};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, RwLock};
use std::time::Duration;
use tokio::sync::broadcast;

/// 系统钥匙串凭据存储抽象：明文密钥仅留在系统钥匙串中，核心层按引用读取。
pub trait CredentialStore: Send + Sync {
    /// 读取指定引用的凭据；不存在或解密失败返回 `None`。
    fn get(&self, key: &str) -> Option<String>;
    /// 写入或覆盖加密凭据。
    fn set(&self, key: &str, secret: &str) -> Result<()>;
    /// 删除凭据。
    fn delete(&self, key: &str) -> Result<()>;
}

/// Fira 核心服务实例（由 FFI 桥接层或 `fira-node` 持有）。
#[derive(Clone)]
pub struct FiraCore {
    data_dir: PathBuf,
    library: Library,
    proxy: LoopbackStreamProxy,
    events: broadcast::Sender<CoreEvent>,
    vfs_cache: Arc<RwLock<HashMap<SourceId, Arc<dyn Vfs>>>>,
    credentials: Option<Arc<dyn CredentialStore>>,
}

impl FiraCore {
    /// 初始化核心：打开本地 SQLite、启动 `127.0.0.1` 回环 Range 代理。
    pub async fn open(
        data_dir: impl AsRef<Path>,
        credentials: Option<Arc<dyn CredentialStore>>,
    ) -> Result<Self> {
        let data_dir = data_dir.as_ref().to_path_buf();
        std::fs::create_dir_all(&data_dir)?;
        let db_path = data_dir.join("fira-library.sqlite");
        let library = Library::open(&db_path)?;
        let proxy = LoopbackStreamProxy::start().await?;
        let (events, _) = broadcast::channel(256);

        Ok(Self {
            data_dir,
            library,
            proxy,
            events,
            vfs_cache: Arc::new(RwLock::new(HashMap::new())),
            credentials,
        })
    }

    /// 数据目录。
    pub fn data_dir(&self) -> &Path {
        &self.data_dir
    }

    /// 影视资料库句柄。
    pub fn library(&self) -> &Library {
        &self.library
    }

    /// 回环 HTTP Range 代理句柄。
    pub fn proxy(&self) -> &LoopbackStreamProxy {
        &self.proxy
    }

    /// 订阅核心事件流。
    pub fn subscribe(&self) -> broadcast::Receiver<CoreEvent> {
        self.events.subscribe()
    }

    /// 局域网自动发现 NAS（mDNS / WS-Discovery / SSDP，复用自 `moonmusic`）。
    pub async fn discover_lan(&self, timeout_ms: u64) -> Vec<DiscoveredService> {
        discovery::discover(Duration::from_millis(timeout_ms)).await
    }

    /// 新增媒体源。
    pub async fn add_source(&self, config: SourceConfig) -> Result<SourceId> {
        if config.addresses.is_empty() {
            return Err(FiraError::invalid("source must have at least one address"));
        }
        let id = self.library.add_source(config).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(id)
    }

    /// 删除媒体源并释放其 VFS 缓存。
    pub async fn delete_source(&self, id: SourceId) -> Result<()> {
        if let Ok(mut cache) = self.vfs_cache.write() {
            cache.remove(&id);
        }
        self.library.delete_source(id).await?;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 扫描指定文件系统媒体源（本地 / SMB / WebDAV / NFS / SFTP）并入库。
    pub async fn scan_source(
        &self,
        source_id: SourceId,
        probe_headers: bool,
    ) -> Result<IngestStats> {
        let record = self.library.get_source(source_id).await?;
        let vfs = self.vfs_for_source(&record.config)?;
        let root = if record.config.root_path.trim().is_empty() {
            VfsPath::root()
        } else {
            VfsPath::parse(&record.config.root_path)
                .ok_or_else(|| FiraError::invalid("invalid source root_path"))?
        };

        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Walking,
            done: 0,
            total: None,
        });

        let options = ScanOptions {
            probe_headers,
            read_nfo: true,
        };
        let videos = match fira_scanner::scan_directory(vfs.as_ref(), &root, &options).await {
            Ok(v) => v,
            Err(err) => {
                let _ = self
                    .library
                    .mark_source_scanned(source_id, Some(err.to_string()))
                    .await;
                let _ = self.events.send(CoreEvent::ScanFailed {
                    source_id,
                    code: err.code,
                    detail: err.message.clone(),
                });
                return Err(err);
            }
        };

        let total = videos.len() as u64;
        let _ = self.events.send(CoreEvent::ScanProgress {
            source_id,
            phase: ScanPhase::Probing,
            done: total,
            total: Some(total),
        });

        let stats = self
            .library
            .ingest_scanned_videos(source_id, videos)
            .await?;
        self.library.mark_source_scanned(source_id, None).await?;

        let _ = self.events.send(CoreEvent::ScanFinished {
            source_id,
            added: stats.added,
            updated: stats.updated,
            removed: 0,
        });
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    /// 解析单个影视条目的播放地址与外挂字幕：
    /// - 本机 `Local` 源直传绝对路径（零 HTTP 开销）；
    /// - `SMB / WebDAV / NFS / SFTP` 网络源签发 `127.0.0.1` 回环 HTTP Range 代理 URL（凭据隔离 + 预读缓冲）。
    pub async fn resolve_playback(&self, item_id: MediaItemId) -> Result<PlaybackTarget> {
        let mut detail = self.library.get_media_detail(item_id).await?;
        // 如果点击的是剧集主条目，自动选择上次看到或第 1 集播放
        if detail.summary.kind == MediaKind::Series {
            if let Some(next_ep) = detail
                .episodes
                .iter()
                .find(|e| !e.is_watched)
                .or_else(|| detail.episodes.first())
            {
                detail = self.library.get_media_detail(next_ep.id).await?;
            } else {
                return Err(FiraError::not_found("series has no playable episodes"));
            }
        }

        let source_id = detail
            .source_id
            .ok_or_else(|| FiraError::not_found("media item has no linked source file"))?;
        let rel_path = detail
            .file_path
            .clone()
            .ok_or_else(|| FiraError::not_found("media item has no file path"))?;
        let source = self.library.get_source(source_id).await?;

        let (uri, via_proxy, external_subtitles) = if source.config.kind == SourceKind::Local {
            let base = source
                .config
                .addresses
                .first()
                .ok_or_else(|| FiraError::invalid("local source missing root folder"))?;
            let full = join_local_path(base, &rel_path);
            let mut subs = Vec::new();
            for s in detail.streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
                    subs.push(ExternalSubtitleTarget {
                        title: s.title.clone().unwrap_or_else(|| sp.clone()),
                        language: s.language.clone(),
                        format: s.codec.clone(),
                        uri: join_local_path(base, sp),
                    });
                }
            }
            (full, false, subs)
        } else {
            let vfs = self.vfs_for_source(&source.config)?;
            let vpath = VfsPath::parse(&rel_path)
                .ok_or_else(|| FiraError::invalid("invalid media relative path"))?;
            let stream_url = self
                .proxy
                .register_video(vfs.clone(), vpath, Some(detail.file_size))
                .await?;
            let mut subs = Vec::new();
            for s in detail.streams.iter().filter(|s| s.is_external) {
                if let Some(ref sp) = s.external_path {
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
            (stream_url, true, subs)
        };

        let subtitle = match (detail.summary.season_no, detail.summary.episode_no) {
            (Some(s), Some(e)) => Some(format!("S{s:02}E{e:02}")),
            _ => detail.summary.year.map(|y| y.to_string()),
        };

        Ok(PlaybackTarget {
            item_id: detail.summary.id,
            item_uid: detail.summary.uid.0,
            title: detail.summary.title,
            subtitle,
            uri,
            via_proxy,
            container: detail.container,
            size_bytes: detail.file_size,
            resume_position_ms: if detail.summary.is_watched {
                0
            } else {
                detail.summary.position_ms
            },
            duration_ms: detail.summary.duration_ms,
            external_subtitles,
        })
    }

    fn vfs_for_source(&self, config: &SourceConfig) -> Result<Arc<dyn Vfs>> {
        if let Some(id) = config.id {
            if let Ok(cache) = self.vfs_cache.read() {
                if let Some(existing) = cache.get(&id) {
                    return Ok(existing.clone());
                }
            }
        }
        let password = match (&config.credential_ref, &self.credentials) {
            (Some(cref), Some(store)) => store.get(cref),
            _ => None,
        };
        let vfs = fira_vfs::open(config, password)?;
        if let Some(id) = config.id {
            if let Ok(mut cache) = self.vfs_cache.write() {
                cache.insert(id, vfs.clone());
            }
        }
        Ok(vfs)
    }
}

fn join_local_path(base: &str, rel: &str) -> String {
    let mut path = PathBuf::from(base);
    for seg in rel.split('/').filter(|s| !s.is_empty()) {
        path.push(seg);
    }
    path.to_string_lossy().to_string()
}
