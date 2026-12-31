// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Bounded LRU token registry, active-stream pinning guards, diagnostics, and stream registration.

use super::cache::{BlockCache, CACHE_MAX_BYTES};
use super::disk_cache::{
    hash_cache_key, DiskBlockCache, DiskCacheClearReport, DiskCacheConfigPatch,
    DiskCacheConfigSnapshot, DiskCacheStatsSnapshot, DEFAULT_CACHE_MAX_BYTES, DEFAULT_CACHE_MAX_GB,
    DEFAULT_CELLULAR_CAP_BYTES, DEFAULT_CELLULAR_CAP_MB, DISK_BLOCK_SIZE, QUOTA_OPTIONS_GB,
};
use super::hls::{looks_like_hls_url, HlsSubUrlTable};
use super::subtitle::{
    fetch_upstream_text_subtitle_utf8, is_text_subtitle_filename, MAX_TRANSCODE_SUBTITLE_BYTES,
};
use super::transport::{
    infer_remote_filename, mime_for_filename, probe_upstream_size, sanitize_upstream_headers,
};
use super::LoopbackStreamProxy;
use bytes::Bytes;
use fira_types::{FiraError, Result};
use fira_vfs::{Vfs, VfsPath};
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// 每个流令牌的有效期（12 小时）。
pub(super) const TOKEN_TTL: Duration = Duration::from_secs(12 * 3600);
/// 代理令牌表最大常驻容量（超过后按 LRU 淘汰最久未访问令牌，避免长时播放/蓝光切轨造成 VFS/字幕句柄泄漏）。
pub const MAX_PROXY_TOKENS: usize = 64;
/// 字幕代理令牌表最大常驻容量（独立于视频流 64 槽位池，避免大目录侧车字幕或批量字幕扫描挤掉在播视频令牌）。
pub const MAX_SUBTITLE_PROXY_TOKENS: usize = 512;
/// 图片代理令牌表最大常驻容量（与 `DirectModeCache` 4096 项对齐，避免浏览海量海报/剧照挤掉活跃视频与字幕播放令牌）。
pub const MAX_IMAGE_PROXY_TOKENS: usize = 4096;

/// 虚拟拼接流（蓝光多片段 `.m2ts` 无缝播放）的单个片段元数据。
#[derive(Clone)]
pub(super) struct ConcatSegment {
    pub(super) path: VfsPath,
    pub(super) offset: u64,
    pub(super) size: u64,
}

#[derive(Clone)]
pub(super) enum StreamBacking {
    Vfs {
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
    },
    /// 按序虚拟拼接多个 VFS 文件（专为蓝光无缝分支多片段 `.m2ts` 设计，对播放器暴露为单一可 Range Seek 的 `video/mp2t` 流）。
    Concat {
        vfs: Arc<dyn Vfs>,
        segments: Arc<[ConcatSegment]>,
    },
    /// 内存静态字节（用于已自动转码为 UTF-8 的非 UTF-8 外挂文本字幕）。
    Memory {
        bytes: Bytes,
    },
    Http {
        client: reqwest::Client,
        url: String,
        headers: Vec<(String, String)>,
    },
    Hls {
        client: reqwest::Client,
        url: String,
        headers: Vec<(String, String)>,
        sub_urls: Arc<Mutex<HlsSubUrlTable>>,
        next_sub_id: Arc<std::sync::atomic::AtomicU64>,
        sub_key: [u8; 16],
    },
}

/// RAII guard pinning a registered token while an HTTP response stream is in-flight,
/// preventing LRU eviction mid-playback and bumping `last_accessed_seq` on drop so an immediate
/// seek reconnect stays MRU.
pub(super) struct ActiveStreamGuard {
    active_refs: Arc<AtomicUsize>,
    last_accessed_seq: Arc<AtomicU64>,
    table_seq: Arc<AtomicU64>,
}

impl ActiveStreamGuard {
    pub(super) fn acquire(
        active_refs: Arc<AtomicUsize>,
        last_accessed_seq: Arc<AtomicU64>,
        table_seq: Arc<AtomicU64>,
    ) -> Self {
        let seq = table_seq.fetch_add(1, Ordering::AcqRel).saturating_add(1);
        last_accessed_seq.store(seq, Ordering::Release);
        active_refs.fetch_add(1, Ordering::AcqRel);
        Self {
            active_refs,
            last_accessed_seq,
            table_seq,
        }
    }
}

impl Drop for ActiveStreamGuard {
    fn drop(&mut self) {
        let seq = self
            .table_seq
            .fetch_add(1, Ordering::AcqRel)
            .saturating_add(1);
        self.last_accessed_seq.store(seq, Ordering::Release);
        self.active_refs.fetch_sub(1, Ordering::AcqRel);
    }
}

#[derive(Clone)]
pub(super) struct RegisteredStream {
    pub(super) backing: StreamBacking,
    pub(super) size: u64,
    pub(super) content_type: &'static str,
    pub(super) cache_key_hash: Option<String>,
    pub(super) created_at: Instant,
    last_accessed_seq: Arc<AtomicU64>,
    active_refs: Arc<AtomicUsize>,
}

impl RegisteredStream {
    pub(super) fn with_cache_key(
        backing: StreamBacking,
        size: u64,
        content_type: &'static str,
        cache_key: Option<String>,
    ) -> Self {
        let eligible = size > 0
            && !matches!(
                backing,
                StreamBacking::Hls { .. } | StreamBacking::Memory { .. }
            );
        let cache_key_hash = if eligible {
            cache_key
                .map(|k| k.trim().to_string())
                .filter(|k| !k.is_empty())
                .map(|k| hash_cache_key(&k))
        } else {
            None
        };
        Self {
            backing,
            size,
            content_type,
            cache_key_hash,
            created_at: Instant::now(),
            last_accessed_seq: Arc::new(AtomicU64::new(0)),
            active_refs: Arc::new(AtomicUsize::new(0)),
        }
    }

    pub(super) fn l1_cache_key<'a>(&'a self, token: &'a str) -> &'a str {
        self.cache_key_hash.as_deref().unwrap_or(token)
    }

    pub(super) fn is_pinned(&self) -> bool {
        self.active_refs.load(Ordering::Acquire) > 0
    }

    pub(super) fn is_live(&self, now: Instant) -> bool {
        self.is_pinned() || now.duration_since(self.created_at) < TOKEN_TTL
    }
}

/// Bounded LRU token table for [`LoopbackStreamProxy`], skipping actively pinned in-flight streams.
pub(super) struct TokenTable {
    map: HashMap<String, RegisteredStream>,
    access_seq: Arc<AtomicU64>,
    max_tokens: usize,
}

impl TokenTable {
    pub(super) fn with_capacity(max_tokens: usize) -> Self {
        Self {
            map: HashMap::new(),
            access_seq: Arc::new(AtomicU64::new(0)),
            max_tokens: max_tokens.max(1),
        }
    }

    pub(super) fn get(&self, token: &str) -> Option<&RegisteredStream> {
        self.map.get(token)
    }

    pub(super) fn touch_and_pin(
        &mut self,
        token: &str,
    ) -> Option<(RegisteredStream, ActiveStreamGuard)> {
        let now = Instant::now();
        let valid = self.map.get(token).is_some_and(|e| e.is_live(now));
        if !valid {
            self.map.remove(token);
            return None;
        }
        let entry = self.map.get(token)?;
        let guard = ActiveStreamGuard::acquire(
            Arc::clone(&entry.active_refs),
            Arc::clone(&entry.last_accessed_seq),
            Arc::clone(&self.access_seq),
        );
        Some((entry.clone(), guard))
    }

    pub(super) fn insert_bounded(&mut self, token: String, entry: RegisteredStream) -> u64 {
        let now = Instant::now();
        self.map.retain(|_, v| v.is_live(now));
        let mut evicted = 0u64;
        if !self.map.contains_key(&token) {
            while self.map.len() >= self.max_tokens {
                if let Some(lru_key) = self
                    .map
                    .iter()
                    .filter(|(_, v)| !v.is_pinned())
                    .min_by_key(|(_, v)| v.last_accessed_seq.load(Ordering::Acquire))
                    .map(|(k, _)| k.clone())
                {
                    self.map.remove(&lru_key);
                    evicted = evicted.saturating_add(1);
                } else {
                    // All existing tokens are pinned by active in-flight streams; allow temporary
                    // capacity overflow rather than aborting live playback.
                    break;
                }
            }
        }
        let seq = self
            .access_seq
            .fetch_add(1, Ordering::AcqRel)
            .saturating_add(1);
        entry.last_accessed_seq.store(seq, Ordering::Release);
        self.map.insert(token, entry);
        evicted
    }

    pub(super) fn remove(&mut self, token: &str) -> bool {
        self.map.remove(token).is_some()
    }

    pub(super) fn active_count(&self) -> usize {
        let now = Instant::now();
        self.map.values().filter(|v| v.is_live(now)).count()
    }
}

/// Lock-free runtime counters for loopback stream proxy diagnostics (C1).
#[derive(Default)]
pub(super) struct ProxyMetrics {
    pub(super) cache_hits: AtomicU64,
    pub(super) cache_misses: AtomicU64,
    pub(super) bytes_served: AtomicU64,
    evicted_tokens: AtomicU64,
    pub(super) read_errors: AtomicU64,
}

/// Live loopback stream proxy diagnostics snapshot (C1).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProxyDiagnosticsSnapshot {
    /// Number of currently active (non-expired) registered stream tokens.
    pub active_tokens: usize,
    /// Maximum bounded LRU token capacity.
    pub max_tokens: usize,
    /// Total tokens evicted due to the LRU token capacity cap.
    pub evicted_tokens: u64,
    /// Total hot-block cache hits across VFS and Blu-ray/ISO Concat streams.
    pub cache_hits: u64,
    /// Total hot-block cache misses across VFS and Blu-ray/ISO Concat streams.
    pub cache_misses: u64,
    /// Hot-block cache hit rate percentage (`0.0..=100.0`).
    pub cache_hit_rate_pct: f64,
    /// Approximate resident bytes in the lock-free hot-block cache.
    pub cache_weighted_bytes: u64,
    /// Configured hot-block cache byte ceiling.
    pub cache_capacity_bytes: u64,
    /// Total payload bytes served through the loopback proxy.
    pub bytes_served: u64,
    /// Total stream/upstream read errors recorded.
    pub read_errors: u64,
    /// Active failover backend index (`0`, `1`, ...) for the queried stream URI when backed by `FailoverVfs`.
    pub failover_index: Option<usize>,
    /// Backing kind for the queried stream URI (`"vfs"`, `"concat"`, `"http"`, `"hls"`, `"memory"`), if matched.
    pub stream_backing: Option<String>,
}

#[derive(Clone)]
pub(super) struct ProxyState {
    pub(super) tokens: Arc<Mutex<TokenTable>>,
    pub(super) sub_tokens: Arc<Mutex<TokenTable>>,
    pub(super) image_tokens: Arc<Mutex<TokenTable>>,
    pub(super) block_cache: BlockCache,
    pub(super) disk_cache: Option<Arc<DiskBlockCache>>,
    pub(super) metrics: Arc<ProxyMetrics>,
    pub(super) rng: Arc<SystemRandom>,
    pub(super) http_no_redirect: reqwest::Client,
    pub(super) http_follow_redirect: reqwest::Client,
    pub(super) http_no_redirect_insecure: Arc<OnceLock<reqwest::Client>>,
    pub(super) http_follow_redirect_insecure: Arc<OnceLock<reqwest::Client>>,
}

impl LoopbackStreamProxy {
    /// 显式释放指定回环代理 URL 或令牌，及时回收底层 VFS/ISO/HLS、字幕或图片句柄。
    pub fn release_stream_url(&self, uri_or_token: &str) -> bool {
        let Some(token) = extract_proxy_token(uri_or_token) else {
            return false;
        };
        if uri_or_token.contains("/sub/") {
            return self
                .state
                .sub_tokens
                .lock()
                .map(|mut table| table.remove(&token))
                .unwrap_or(false);
        }
        if uri_or_token.contains("/img/") {
            return self
                .state
                .image_tokens
                .lock()
                .map(|mut table| table.remove(&token))
                .unwrap_or(false);
        }
        let removed_media = self
            .state
            .tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false);
        if removed_media {
            return true;
        }
        let removed_sub = self
            .state
            .sub_tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false);
        if removed_sub {
            return true;
        }
        self.state
            .image_tokens
            .lock()
            .map(|mut table| table.remove(&token))
            .unwrap_or(false)
    }

    /// 检查给定回环代理 URL 或令牌是否仍处于有效未过期状态（供 `DirectModeCache` 避免复用已淘汰 URL）。
    pub fn is_token_live(&self, uri_or_token: &str) -> bool {
        let Some(token) = extract_proxy_token(uri_or_token) else {
            return false;
        };
        let now = Instant::now();
        let check_table = |lock: &Arc<Mutex<TokenTable>>| {
            lock.lock()
                .map(|table| table.get(&token).is_some_and(|e| e.is_live(now)))
                .unwrap_or(false)
        };
        if uri_or_token.contains("/img/") {
            return check_table(&self.state.image_tokens);
        }
        if uri_or_token.contains("/sub/") {
            return check_table(&self.state.sub_tokens);
        }
        check_table(&self.state.tokens)
            || check_table(&self.state.sub_tokens)
            || check_table(&self.state.image_tokens)
    }

    /// 返回当前未过期的活跃视频流代理令牌数（独立于字幕与图片池）。
    pub fn active_token_count(&self) -> usize {
        self.state
            .tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 返回当前未过期的活跃字幕代理令牌数（独立于视频流 64 槽位池）。
    pub fn active_subtitle_token_count(&self) -> usize {
        self.state
            .sub_tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 返回当前未过期的活跃图片代理令牌数（独立于视频/字幕池）。
    pub fn active_image_token_count(&self) -> usize {
        self.state
            .image_tokens
            .lock()
            .map(|table| table.active_count())
            .unwrap_or(0)
    }

    /// 采集回环代理热块缓存命中率、吞吐、令牌与故障转移索引诊断快照。
    pub fn diagnostics_snapshot(&self, uri_or_token: Option<&str>) -> ProxyDiagnosticsSnapshot {
        self.state.block_cache.run_pending_tasks();
        let target_token = uri_or_token.and_then(extract_proxy_token);
        let now = Instant::now();
        let describe_entry = |entry: &RegisteredStream| match &entry.backing {
            StreamBacking::Vfs { vfs, .. } => {
                (vfs.active_failover_index(), Some("vfs".to_string()))
            }
            StreamBacking::Concat { vfs, .. } => {
                (vfs.active_failover_index(), Some("concat".to_string()))
            }
            StreamBacking::Http { .. } => (None, Some("http".to_string())),
            StreamBacking::Hls { .. } => (None, Some("hls".to_string())),
            StreamBacking::Memory { .. } => (None, Some("memory".to_string())),
        };

        let (active_tokens, max_tokens, mut failover_index, mut stream_backing) = self
            .state
            .tokens
            .lock()
            .map(|table| {
                let active = table.active_count();
                let max_t = table.max_tokens;
                let (fo, backing) = target_token
                    .as_deref()
                    .and_then(|tok| table.get(tok))
                    .filter(|e| e.is_live(now))
                    .map(describe_entry)
                    .unwrap_or((None, None));
                (active, max_t, fo, backing)
            })
            .unwrap_or((0, MAX_PROXY_TOKENS, None, None));

        if stream_backing.is_none() {
            if let Some(tok) = target_token.as_deref() {
                if let Ok(table) = self.state.sub_tokens.lock() {
                    if let Some((fo, backing)) = table
                        .get(tok)
                        .filter(|e| e.is_live(now))
                        .map(describe_entry)
                    {
                        failover_index = fo;
                        stream_backing = backing;
                    }
                }
            }
        }

        let cache_hits = self.state.metrics.cache_hits.load(Ordering::Relaxed);
        let cache_misses = self.state.metrics.cache_misses.load(Ordering::Relaxed);
        let total_lookups = cache_hits.saturating_add(cache_misses);
        let cache_hit_rate_pct = if total_lookups == 0 {
            0.0
        } else {
            ((cache_hits as f64) * 1000.0 / (total_lookups as f64)).round() / 10.0
        };

        ProxyDiagnosticsSnapshot {
            active_tokens,
            max_tokens,
            evicted_tokens: self.state.metrics.evicted_tokens.load(Ordering::Relaxed),
            cache_hits,
            cache_misses,
            cache_hit_rate_pct,
            cache_weighted_bytes: self.state.block_cache.weighted_size(),
            cache_capacity_bytes: CACHE_MAX_BYTES,
            bytes_served: self.state.metrics.bytes_served.load(Ordering::Relaxed),
            read_errors: self.state.metrics.read_errors.load(Ordering::Relaxed),
            failover_index,
            stream_backing,
        }
    }

    /// Returns the attached persistent disk block cache, if configured.
    pub fn disk_cache(&self) -> Option<&Arc<DiskBlockCache>> {
        self.state.disk_cache.as_ref()
    }

    /// Returns a combined L1 RAM + L2 persistent disk cache diagnostics snapshot.
    pub fn disk_cache_stats(&self) -> DiskCacheStatsSnapshot {
        self.state.block_cache.run_pending_tasks();
        let ram_weighted_bytes = self.state.block_cache.weighted_size();
        if let Some(ref dc) = self.state.disk_cache {
            return dc.stats_snapshot(ram_weighted_bytes, CACHE_MAX_BYTES);
        }
        DiskCacheStatsSnapshot {
            enabled: false,
            max_bytes: DEFAULT_CACHE_MAX_BYTES,
            max_gb: DEFAULT_CACHE_MAX_GB,
            used_bytes: 0,
            entry_count: 0,
            block_count: 0,
            block_size_bytes: DISK_BLOCK_SIZE,
            disk_hits: 0,
            disk_misses: 0,
            disk_hit_rate_pct: 0.0,
            ram_weighted_bytes,
            ram_capacity_bytes: CACHE_MAX_BYTES,
            evicted_blocks: 0,
            evicted_bytes: 0,
            integrity_failures: 0,
            metered_active: false,
            cellular_cap_bytes: DEFAULT_CELLULAR_CAP_BYTES,
            cellular_cap_mb: DEFAULT_CELLULAR_CAP_MB,
            metered_prefetch_bytes_used: 0,
            metered_direct_bytes_used: 0,
            cellular_cap_reached: false,
            cache_dir: String::new(),
        }
    }

    /// Returns the current persistent disk cache configuration snapshot.
    pub fn disk_cache_config(&self) -> DiskCacheConfigSnapshot {
        if let Some(ref dc) = self.state.disk_cache {
            return dc.config_snapshot();
        }
        DiskCacheConfigSnapshot {
            enabled: false,
            max_bytes: DEFAULT_CACHE_MAX_BYTES,
            max_gb: DEFAULT_CACHE_MAX_GB,
            cellular_cap_bytes: DEFAULT_CELLULAR_CAP_BYTES,
            cellular_cap_mb: DEFAULT_CELLULAR_CAP_MB,
            metered_active: false,
            quota_options_gb: QUOTA_OPTIONS_GB.to_vec(),
        }
    }

    /// Applies a partial configuration patch to the persistent disk cache.
    pub async fn apply_disk_cache_config(
        &self,
        patch: &DiskCacheConfigPatch,
    ) -> DiskCacheConfigSnapshot {
        if let Some(ref dc) = self.state.disk_cache {
            return dc.apply_config_patch(patch).await;
        }
        self.disk_cache_config()
    }

    /// Updates metered/cellular prefetch budget mode on the persistent disk cache.
    pub fn set_disk_cache_metered(&self, metered: bool, reset_counters: bool) {
        if let Some(ref dc) = self.state.disk_cache {
            dc.set_metered(metered, reset_counters);
        }
    }

    /// Clears L1 RAM cache and L2 persistent disk cache entries.
    pub async fn clear_disk_cache(&self, include_pinned: bool) -> DiskCacheClearReport {
        self.state.block_cache.invalidate_all();
        self.state.block_cache.run_pending_tasks();
        if let Some(ref dc) = self.state.disk_cache {
            return dc.clear(include_pinned).await;
        }
        DiskCacheClearReport::default()
    }

    /// 为指定 VFS 视频文件签发回环播放地址。
    pub async fn register_video(
        &self,
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
        size_hint: Option<u64>,
    ) -> Result<String> {
        self.register_video_cached(vfs, path, size_hint, None).await
    }

    /// 为指定 VFS 视频文件签发回环播放地址并绑定跨会话稳定缓存键（`None` 时仅走 L1/L3）。
    pub async fn register_video_cached(
        &self,
        vfs: Arc<dyn Vfs>,
        path: VfsPath,
        size_hint: Option<u64>,
        cache_key: Option<String>,
    ) -> Result<String> {
        let size = match size_hint {
            Some(s) if s > 0 => s,
            _ => vfs.stat(&path).await?.size,
        };
        let file_name = path.file_name().unwrap_or("media.bin").to_string();
        let content_type = mime_for_filename(&file_name);
        let backing = StreamBacking::Vfs { vfs, path };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &file_name,
                cache_key,
            },
        )
    }

    /// 为多片段 VFS 视频（如蓝光无缝分支的多个 `BDMV/STREAM/XXXXX.m2ts`）签发单一无缝回环播放地址。
    ///
    /// 对下游 `libmpv` 表现为单一连续的 `video/mp2t` 流，完整支持跨片段边界的 RFC 9110 `HEAD` / `GET` / `Range: bytes=A-B`。
    pub async fn register_concat_video(
        &self,
        vfs: Arc<dyn Vfs>,
        segments: Vec<(VfsPath, Option<u64>)>,
        file_name: Option<String>,
    ) -> Result<String> {
        self.register_concat_video_cached(vfs, segments, file_name, None)
            .await
    }

    /// 为多片段 VFS 视频签发无缝回环播放地址并绑定跨会话稳定缓存键。
    pub async fn register_concat_video_cached(
        &self,
        vfs: Arc<dyn Vfs>,
        segments: Vec<(VfsPath, Option<u64>)>,
        file_name: Option<String>,
        cache_key: Option<String>,
    ) -> Result<String> {
        if segments.is_empty() {
            return Err(FiraError::invalid(
                "concat stream requires at least one segment",
            ));
        }
        let mut built = Vec::with_capacity(segments.len());
        let mut offset = 0u64;
        for (path, size_hint) in segments {
            let size = match size_hint {
                Some(s) if s > 0 => s,
                _ => vfs.stat(&path).await?.size,
            };
            if size == 0 {
                continue;
            }
            built.push(ConcatSegment { path, offset, size });
            offset = offset.saturating_add(size);
        }
        if built.is_empty() || offset == 0 {
            return Err(FiraError::not_found(
                "concat stream segments are empty or missing",
            ));
        }
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "bluray_title.m2ts".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Concat {
            vfs,
            segments: Arc::from(built),
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size: offset,
                content_type,
                file_name: &name,
                cache_key,
            },
        )
    }

    /// 为指定 VFS 外挂字幕文件签发回环访问地址。
    ///
    /// 对于文本字幕格式（`.srt`/`.ass`/`.ssa`/`.vtt`/`.lrc`）且大小 ≤ 16 MiB，
    /// 会自动探测并转码 GB18030/GBK/UTF-16LE/BE/Shift-JIS 等非 UTF-8 编码为干净 UTF-8，
    /// 彻底避免 `libmpv` 在 NAS 外挂中文字幕上出现乱码；二进制字幕（`.sup`/`.sub`/`.idx`）及雪碧图原样按需分块传输。
    pub async fn register_subtitle(&self, vfs: Arc<dyn Vfs>, path: VfsPath) -> Result<String> {
        let size = vfs.stat(&path).await?.size;
        let file_name = path.file_name().unwrap_or("subtitle.bin").to_string();
        let content_type = mime_for_filename(&file_name);

        let (backing, effective_size) = if is_text_subtitle_filename(&file_name)
            && size > 0
            && size <= MAX_TRANSCODE_SUBTITLE_BYTES
        {
            match vfs.read_range(&path, 0..size).await {
                Ok(raw) => {
                    let utf8 = fira_enrich::decode_subtitle_bytes(&raw);
                    let bytes = Bytes::from(utf8.into_bytes());
                    let len = bytes.len() as u64;
                    (StreamBacking::Memory { bytes }, len)
                }
                Err(err) => {
                    tracing::debug!(
                        target: "fira_core::stream_proxy",
                        path = %path.as_str(),
                        error = %err,
                        "subtitle pre-read for UTF-8 transcode failed, falling back to streaming VFS"
                    );
                    (StreamBacking::Vfs { vfs, path }, size)
                }
            }
        } else {
            (StreamBacking::Vfs { vfs, path }, size)
        };

        self.insert_subtitle_stream(&TokenSpec {
            backing,
            size: effective_size,
            content_type,
            file_name: &file_name,
            cache_key: None,
        })
    }

    /// 为上游 HTTP 媒体流（Jellyfin / Emby / Plex 等）签发回环播放地址。
    ///
    /// `headers` 中的认证头（如 `X-Emby-Token` / `X-Plex-Token`）只保存在 Rust 内存中，
    /// 不会出现在返回给 `libmpv` 的本地 URL 或日志中。
    pub async fn register_upstream_video(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        size_hint: Option<u64>,
        file_name: Option<String>,
    ) -> Result<String> {
        self.register_upstream_video_with_tls_cached(
            url, headers, size_hint, file_name, false, None,
        )
        .await
    }

    /// 为上游 HTTP 媒体流签发回环播放地址，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    pub async fn register_upstream_video_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        size_hint: Option<u64>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        self.register_upstream_video_with_tls_cached(
            url,
            headers,
            size_hint,
            file_name,
            allow_insecure_tls,
            None,
        )
        .await
    }

    /// 为上游 HTTP 媒体流签发回环播放地址，支持 TLS 开关与跨会话稳定持久化缓存键。
    pub async fn register_upstream_video_with_tls_cached(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        size_hint: Option<u64>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
        cache_key: Option<String>,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let size = match size_hint {
            Some(s) if s > 0 => s,
            _ => probe_upstream_size(&client, &url, &headers)
                .await
                .unwrap_or(0),
        };
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "media.mkv".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Http {
            client,
            url,
            headers,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &name,
                cache_key,
            },
        )
    }

    /// 为上游 HTTP 字幕流签发回环访问地址。
    pub async fn register_upstream_subtitle(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
    ) -> Result<String> {
        self.register_upstream_subtitle_with_tls(url, headers, file_name, false)
            .await
    }

    /// 为上游 HTTP 字幕流签发回环访问地址，并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    ///
    /// 对于文本字幕（`.srt`/`.ass`/`.ssa`/`.vtt`/`.lrc`），会尝试预先拉取（≤ 16 MiB）并自动探测转码
    /// 为干净 UTF-8，避免媒体服务器或远端字幕在 Media3 / libmpv 上出现乱码；失败或超大时回退流式代理。
    pub async fn register_upstream_subtitle_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "subtitle.srt".to_string());
        let content_type = mime_for_filename(&name);

        let (backing, effective_size) = if is_text_subtitle_filename(&name) {
            match fetch_upstream_text_subtitle_utf8(&client, &url, &headers).await {
                Some(bytes) => {
                    let len = bytes.len() as u64;
                    (StreamBacking::Memory { bytes }, len)
                }
                None => (
                    StreamBacking::Http {
                        client,
                        url,
                        headers,
                    },
                    0,
                ),
            }
        } else {
            (
                StreamBacking::Http {
                    client,
                    url,
                    headers,
                },
                0,
            )
        };

        self.insert_subtitle_stream(&TokenSpec {
            backing,
            size: effective_size,
            content_type,
            file_name: &name,
            cache_key: None,
        })
    }

    /// 为远端需要认证头的图片资源（海报、背景图、头像、Trickplay 雪碧图）签发独立图片池回环 URL。
    ///
    /// 使用容量为 [`MAX_IMAGE_PROXY_TOKENS`]（4096）的独立 `image_tokens` LRU 表，
    /// 彻底隔离海量浏览图片请求与活跃视频/字幕播放流（64 槽位 `tokens` 表）。
    pub async fn register_upstream_image_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        file_name: Option<String>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let client = self.state.client_no_redirect(allow_insecure_tls)?;
        let name = file_name
            .filter(|n| !n.trim().is_empty())
            .unwrap_or_else(|| "image.jpg".to_string());
        let content_type = mime_for_filename(&name);
        let backing = StreamBacking::Http {
            client,
            url,
            headers,
        };
        self.insert_image_stream(&TokenSpec {
            backing,
            size: 0,
            content_type,
            file_name: &name,
            cache_key: None,
        })
    }

    /// 为内存中的静态图片字节（如 Trickplay 缩略图/雪碧图缓存）签发独立图片池回环 URL。
    pub fn register_memory_image(&self, bytes: Bytes, file_name: &str) -> Result<String> {
        let size = bytes.len() as u64;
        let content_type = mime_for_filename(file_name);
        self.insert_image_stream(&TokenSpec {
            backing: StreamBacking::Memory { bytes },
            size,
            content_type,
            file_name,
            cache_key: None,
        })
    }

    /// 为指定 VFS 图片文件（如本地/NAS Trickplay 雪碧图）签发独立图片池回环 URL（不占用 64 上限的媒体流令牌池）。
    pub async fn register_vfs_image(&self, vfs: Arc<dyn Vfs>, path: VfsPath) -> Result<String> {
        let size = vfs.stat(&path).await?.size;
        let file_name = path.file_name().unwrap_or("image.jpg").to_string();
        let content_type = mime_for_filename(&file_name);
        self.insert_image_stream(&TokenSpec {
            backing: StreamBacking::Vfs { vfs, path },
            size,
            content_type,
            file_name: &file_name,
            cache_key: None,
        })
    }

    /// 为远端 HTTP/HTTPS 视频流或 HLS (`.m3u8`) 播放列表签发本机回环代理地址（支持自定义 `Referer` /
    /// `User-Agent` / `Origin` 等请求头，专供 Kazumi 规则流与防盗链 CDN 播放）。
    ///
    /// - 对 `.mp4`/`.mkv`/`.webm` 等直连流转发 `Range` 并注入自定义请求头；
    /// - 对 `.m3u8` HLS 清单自动将相对/绝对分片与子清单改写回本机回环令牌路径，
    ///   所有分片与密钥拉取均在 Rust 服务端注入请求头，避免 `libmpv` 遭遇 403 或在日志中泄露请求头。
    pub async fn register_remote_http_stream(
        &self,
        url: String,
        headers: Vec<(String, String)>,
    ) -> Result<String> {
        self.register_remote_http_stream_with_tls(url, headers, false)
            .await
    }

    /// 强制按 HLS 清单代理模式注册上游 HTTP/HTTPS 流（用于 Jellyfin / Emby 转码流等已协商为 HLS
    /// 的上游地址，即使上游路径不含 `.m3u8` 扩展名也能完整改写子清单与相对分片路径并注入鉴权头）。
    pub async fn register_upstream_hls_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let parsed = reqwest::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid upstream HLS URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "upstream HLS URL must use http or https scheme",
            ));
        }

        let sanitized_headers = sanitize_upstream_headers(headers);
        let client = self.state.client_follow_redirect(allow_insecure_tls)?;
        let sub_key = random_sub_key(&self.state.rng)?;
        let backing = StreamBacking::Hls {
            client,
            url: parsed.to_string(),
            headers: sanitized_headers,
            sub_urls: Arc::new(Mutex::new(HlsSubUrlTable::default())),
            next_sub_id: Arc::new(std::sync::atomic::AtomicU64::new(1)),
            sub_key,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size: 0,
                content_type: "application/vnd.apple.mpegurl; charset=utf-8",
                file_name: "index.m3u8",
                cache_key: None,
            },
        )
    }

    /// 为远端 HTTP/HTTPS 视频流或 HLS (`.m3u8`) 播放列表签发本机回环代理地址，
    /// 并显式控制是否允许自签名/无效 HTTPS TLS 证书。
    pub async fn register_remote_http_stream_with_tls(
        &self,
        url: String,
        headers: Vec<(String, String)>,
        allow_insecure_tls: bool,
    ) -> Result<String> {
        let parsed = reqwest::Url::parse(url.trim())
            .map_err(|e| FiraError::invalid(format!("invalid remote stream URL: {e}")))?;
        if !matches!(parsed.scheme(), "http" | "https") {
            return Err(FiraError::invalid(
                "remote stream URL must use http or https scheme",
            ));
        }

        let sanitized_headers = sanitize_upstream_headers(headers);

        let client = self.state.client_follow_redirect(allow_insecure_tls)?;

        let file_name = infer_remote_filename(&parsed);
        let is_hls = looks_like_hls_url(&parsed);

        if is_hls {
            let sub_key = random_sub_key(&self.state.rng)?;
            let backing = StreamBacking::Hls {
                client,
                url: parsed.to_string(),
                headers: sanitized_headers,
                sub_urls: Arc::new(Mutex::new(HlsSubUrlTable::default())),
                next_sub_id: Arc::new(std::sync::atomic::AtomicU64::new(1)),
                sub_key,
            };
            return self.insert_stream(
                "stream",
                &TokenSpec {
                    backing,
                    size: 0,
                    content_type: "application/vnd.apple.mpegurl; charset=utf-8",
                    file_name: &file_name,
                    cache_key: None,
                },
            );
        }

        let size = probe_upstream_size(&client, parsed.as_str(), &sanitized_headers)
            .await
            .unwrap_or(0);
        let content_type = mime_for_filename(&file_name);
        let backing = StreamBacking::Http {
            client,
            url: parsed.to_string(),
            headers: sanitized_headers,
        };
        self.insert_stream(
            "stream",
            &TokenSpec {
                backing,
                size,
                content_type,
                file_name: &file_name,
                cache_key: None,
            },
        )
    }

    fn insert_stream(&self, prefix: &str, spec: &TokenSpec<'_>) -> Result<String> {
        let token = random_hex_token(&self.state.rng)?;
        {
            let mut table = self
                .state
                .tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy token map poisoned"))?;
            let evicted = table.insert_bounded(
                token.clone(),
                RegisteredStream::with_cache_key(
                    spec.backing.clone(),
                    spec.size,
                    spec.content_type,
                    spec.cache_key.clone(),
                ),
            );
            if evicted > 0 {
                self.state
                    .metrics
                    .evicted_tokens
                    .fetch_add(evicted, Ordering::Relaxed);
            }
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/{prefix}/{token}/{encoded_name}",
            self.addr.port()
        ))
    }

    fn insert_subtitle_stream(&self, spec: &TokenSpec<'_>) -> Result<String> {
        let token = random_hex_token(&self.state.rng)?;
        {
            let mut table = self
                .state
                .sub_tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy subtitle token map poisoned"))?;
            let _ = table.insert_bounded(
                token.clone(),
                RegisteredStream::with_cache_key(
                    spec.backing.clone(),
                    spec.size,
                    spec.content_type,
                    None,
                ),
            );
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/sub/{token}/{encoded_name}",
            self.addr.port()
        ))
    }

    fn insert_image_stream(&self, spec: &TokenSpec<'_>) -> Result<String> {
        let token = random_hex_token(&self.state.rng)?;
        {
            let mut table = self
                .state
                .image_tokens
                .lock()
                .map_err(|_| FiraError::internal("stream proxy image token map poisoned"))?;
            let _ = table.insert_bounded(
                token.clone(),
                RegisteredStream::with_cache_key(
                    spec.backing.clone(),
                    spec.size,
                    spec.content_type,
                    None,
                ),
            );
        }
        let encoded_name = percent_encoding::utf8_percent_encode(
            spec.file_name,
            percent_encoding::NON_ALPHANUMERIC,
        );
        Ok(format!(
            "http://127.0.0.1:{}/img/{token}/{encoded_name}",
            self.addr.port()
        ))
    }
}

/// Extracts the proxy stream token from either a loopback proxy URL
/// (`http://127.0.0.1:<port>/(stream|sub|img|hls)/<token>/...`) or a raw hex token string.
pub(super) fn extract_proxy_token(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Ok(parsed) = reqwest::Url::parse(trimmed) {
        let mut segs = parsed.path_segments()?;
        let kind = segs.next()?;
        if matches!(kind, "stream" | "sub" | "img" | "hls") {
            let tok = segs.next()?.trim();
            if !tok.is_empty() {
                return Some(tok.to_string());
            }
        }
        return None;
    }
    let clean = trimmed.split(['?', '#', '/']).next().unwrap_or_default();
    if !clean.is_empty() && clean.bytes().all(|b| b.is_ascii_hexdigit()) {
        Some(clean.to_string())
    } else {
        None
    }
}

pub(super) struct TokenSpec<'a> {
    pub(super) backing: StreamBacking,
    pub(super) size: u64,
    pub(super) content_type: &'static str,
    pub(super) file_name: &'a str,
    pub(super) cache_key: Option<String>,
}

pub(super) fn random_sub_key(rng: &SystemRandom) -> Result<[u8; 16]> {
    let mut key = [0u8; 16];
    rng.fill(&mut key)
        .map_err(|_| FiraError::internal("failed to generate HLS sub key"))?;
    Ok(key)
}

pub(super) fn random_hex_token(rng: &SystemRandom) -> Result<String> {
    let mut buf = [0u8; 16];
    rng.fill(&mut buf)
        .map_err(|_| FiraError::internal("failed to generate stream token"))?;
    Ok(hex::encode(buf))
}
