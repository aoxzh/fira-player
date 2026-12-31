// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Cross-session persistent disk block cache with crash-safe `FPB1` `.blk` files,
//! active playback window pinning, LRU eviction, singleflight deduplication, and
//! metered/cellular prefetch budget enforcement.

use bytes::Bytes;
use fira_types::{FiraError, Result};
use ring::digest::{digest, SHA256};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, RwLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tokio::sync::watch;

/// Persistent disk block alignment size (1 MiB, 4x RAM `CACHE_BLOCK_SIZE`).
pub const DISK_BLOCK_SIZE: u64 = 1_048_576;

/// Magic bytes prefixing every self-validating `.blk` file header.
const BLK_MAGIC: &[u8; 4] = b"FPB1";

/// Fixed binary header length for `.blk` files: magic(4) + len(4) + block_idx(8) + hash64(8).
const BLK_HEADER_LEN: usize = 24;

/// Default setting key controlling whether persistent disk caching is enabled.
pub const SETTING_PLAYBACK_CACHE_ENABLED: &str = "playback.cache_enabled";

/// Default setting key storing the persistent disk cache capacity limit in GiB.
pub const SETTING_PLAYBACK_CACHE_MAX_GB: &str = "playback.cache_max_gb";

/// Default setting key storing the cellular/metered speculative prefetch budget in MiB.
pub const SETTING_PLAYBACK_CACHE_CELLULAR_CAP_MB: &str = "playback.cache_cellular_cap_mb";

/// Zero-FRB query returning live [`DiskCacheStatsSnapshot`] JSON.
pub const QUERY_PLAYBACK_CACHE_STATS: &str = "__fira_query__:playback:cache_stats";

/// Zero-FRB query returning live [`DiskCacheConfigSnapshot`] JSON.
pub const QUERY_PLAYBACK_CACHE_CONFIG: &str = "__fira_query__:playback:cache_config";

/// Zero-FRB command patching persistent disk cache configuration JSON.
pub const CMD_PLAYBACK_CACHE_SET_CONFIG: &str = "__fira_cmd__:playback:cache_set_config";

/// Zero-FRB command clearing RAM and disk playback caches.
pub const CMD_PLAYBACK_CACHE_CLEAR: &str = "__fira_cmd__:playback:cache_clear";

/// Zero-FRB command result key for [`CMD_PLAYBACK_CACHE_CLEAR`] when no `req_id` is supplied.
pub const CMD_RESULT_PLAYBACK_CACHE_CLEAR: &str = "__fira_cmd_result__:playback:cache_clear";

/// Zero-FRB command result key prefix for [`CMD_PLAYBACK_CACHE_CLEAR`] with a `req_id`.
pub const CMD_RESULT_PLAYBACK_CACHE_CLEAR_PREFIX: &str =
    "__fira_cmd_result__:playback:cache_clear:";

/// Zero-FRB command toggling metered/cellular mode for playback cache prefetch budgeting.
pub const CMD_PLAYBACK_CACHE_SET_METERED: &str = "__fira_cmd__:playback:cache_set_metered";

/// Default persistent disk cache capacity in GiB.
pub const DEFAULT_CACHE_MAX_GB: u64 = 2;

/// Default persistent disk cache capacity in bytes (2 GiB).
pub const DEFAULT_CACHE_MAX_BYTES: u64 = DEFAULT_CACHE_MAX_GB * 1024 * 1024 * 1024;

/// Minimum allowed persistent disk cache capacity in bytes (256 MiB).
pub const MIN_CACHE_MAX_BYTES: u64 = 256 * 1024 * 1024;

/// Maximum allowed persistent disk cache capacity in bytes (50 GiB).
pub const MAX_CACHE_MAX_BYTES: u64 = 50 * 1024 * 1024 * 1024;

/// Default cellular/metered speculative prefetch cap in MiB (50 MiB, matching FNTV 1.5.2).
pub const DEFAULT_CELLULAR_CAP_MB: u64 = 50;

/// Default cellular/metered speculative prefetch cap in bytes (52,428,800 B).
pub const DEFAULT_CELLULAR_CAP_BYTES: u64 = DEFAULT_CELLULAR_CAP_MB * 1024 * 1024;

/// Maximum allowed cellular/metered speculative prefetch cap in bytes (2 GiB).
pub const MAX_CELLULAR_CAP_BYTES: u64 = 2 * 1024 * 1024 * 1024;

/// Recommended UI quota preset options in GiB (FNTV 1.5.2 parity).
pub const QUOTA_OPTIONS_GB: [u64; 5] = [1, 2, 5, 10, 20];

/// Forward lookahead prefetch depth on desktop (16 × 1 MiB = 16 MiB).
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(super) const PREFETCH_AHEAD_BLOCKS: u64 = 16;

/// Forward lookahead prefetch depth on mobile (8 × 1 MiB = 8 MiB).
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(super) const PREFETCH_AHEAD_BLOCKS: u64 = 8;

/// Flush `index.json` after this many block writes per entry.
const INDEX_FLUSH_BLOCK_INTERVAL: u64 = 4;

/// Flush `index.json` after this many milliseconds since the last flush.
const INDEX_FLUSH_INTERVAL_MS: u64 = 2_000;

/// Minimum bytes freed during emergency disk-full (`ENOSPC`) eviction.
const EMERGENCY_TRIM_FLOOR_BYTES: u64 = 32 * 1024 * 1024;

const BYTES_PER_MIB: u64 = 1024 * 1024;
const BYTES_PER_GIB: u64 = 1024 * 1024 * 1024;

/// Live diagnostic snapshot returned by `__fira_query__:playback:cache_stats`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DiskCacheStatsSnapshot {
    /// Whether persistent disk block caching is enabled.
    pub enabled: bool,
    /// Configured capacity ceiling in bytes.
    pub max_bytes: u64,
    /// Configured capacity ceiling rounded to GiB.
    pub max_gb: u64,
    /// Total cached payload bytes currently stored on disk.
    pub used_bytes: u64,
    /// Number of distinct cached media stream entries on disk.
    pub entry_count: usize,
    /// Total number of cached 1 MiB `.blk` files on disk.
    pub block_count: usize,
    /// Alignment size of each disk block in bytes (`1_048_576`).
    pub block_size_bytes: u64,
    /// Total L2 disk cache hits.
    pub disk_hits: u64,
    /// Total L2 disk cache misses.
    pub disk_misses: u64,
    /// L2 disk cache hit rate percentage (`0.0..=100.0`).
    pub disk_hit_rate_pct: f64,
    /// Approximate resident bytes in the L1 `moka` RAM cache.
    pub ram_weighted_bytes: u64,
    /// Configured L1 `moka` RAM cache byte ceiling.
    pub ram_capacity_bytes: u64,
    /// Total blocks evicted by capacity or disk-full trimming.
    pub evicted_blocks: u64,
    /// Total payload bytes evicted by capacity or disk-full trimming.
    pub evicted_bytes: u64,
    /// Total corrupt/truncated `.blk` files detected and removed.
    pub integrity_failures: u64,
    /// Whether metered/cellular prefetch budgeting is currently active.
    pub metered_active: bool,
    /// Configured cellular/metered speculative prefetch cap in bytes.
    pub cellular_cap_bytes: u64,
    /// Configured cellular/metered speculative prefetch cap in MiB.
    pub cellular_cap_mb: u64,
    /// Speculative prefetch bytes consumed in the current metered session.
    pub metered_prefetch_bytes_used: u64,
    /// On-demand direct Range bytes fetched from L3 in the current metered session.
    pub metered_direct_bytes_used: u64,
    /// Whether speculative prefetch has halted because the metered budget was reached.
    pub cellular_cap_reached: bool,
    /// Filesystem path of the persistent disk cache directory.
    pub cache_dir: String,
}

/// Configuration snapshot returned by `__fira_query__:playback:cache_config`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiskCacheConfigSnapshot {
    /// Whether persistent disk block caching is enabled.
    pub enabled: bool,
    /// Configured capacity ceiling in bytes.
    pub max_bytes: u64,
    /// Configured capacity ceiling rounded to GiB.
    pub max_gb: u64,
    /// Configured cellular/metered speculative prefetch cap in bytes.
    pub cellular_cap_bytes: u64,
    /// Configured cellular/metered speculative prefetch cap in MiB.
    pub cellular_cap_mb: u64,
    /// Whether metered/cellular prefetch budgeting is currently active.
    pub metered_active: bool,
    /// Supported quota preset options in GiB (`[1, 2, 5, 10, 20]`).
    pub quota_options_gb: Vec<u64>,
}

/// Result returned by `__fira_cmd__:playback:cache_clear`.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiskCacheClearReport {
    /// Total cached payload bytes freed from disk.
    pub freed_bytes: u64,
    /// Number of `.blk` files deleted.
    pub removed_blocks: u64,
    /// Number of stream cache directories removed.
    pub removed_entries: u64,
}

/// Partial patch payload accepted by `__fira_cmd__:playback:cache_set_config`.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DiskCacheConfigPatch {
    /// Optional toggle enabling or disabling persistent disk caching.
    #[serde(default)]
    pub enabled: Option<bool>,
    /// Optional capacity ceiling in GiB (converted to bytes and clamped).
    #[serde(default)]
    pub max_gb: Option<u64>,
    /// Optional capacity ceiling in bytes (takes precedence over `max_gb` when both are set).
    #[serde(default)]
    pub max_bytes: Option<u64>,
    /// Optional metered prefetch cap in MiB (converted to bytes and clamped).
    #[serde(default)]
    pub cellular_cap_mb: Option<u64>,
    /// Optional metered prefetch cap in bytes (takes precedence over `cellular_cap_mb`).
    #[serde(default)]
    pub cellular_cap_bytes: Option<u64>,
    /// Optional override for metered/cellular mode.
    #[serde(default)]
    pub metered_active: Option<bool>,
    /// When `true`, resets metered byte counters and clears `cellular_cap_reached`.
    #[serde(default)]
    pub reset_metered_counters: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PersistedBlockMeta {
    len: u64,
    last_access_ms: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct PersistedEntryIndex {
    total_size: u64,
    last_access_ms: u64,
    #[serde(default)]
    blocks: HashMap<u64, PersistedBlockMeta>,
}

#[derive(Debug, Clone)]
struct EntryMeta {
    total_size: u64,
    last_access_ms: u64,
    blocks: HashMap<u64, PersistedBlockMeta>,
    writes_since_flush: u64,
    last_flush_ms: u64,
}

impl EntryMeta {
    fn to_persisted(&self) -> PersistedEntryIndex {
        PersistedEntryIndex {
            total_size: self.total_size,
            last_access_ms: self.last_access_ms,
            blocks: self.blocks.clone(),
        }
    }
}

#[derive(Default)]
struct DiskIndex {
    used_bytes: u64,
    block_count: usize,
    entries: HashMap<String, EntryMeta>,
}

struct PinState {
    key_hash: String,
    cursor_block: Arc<AtomicU64>,
    total_size: u64,
}

/// Active playback pin preventing LRU eviction of `[cursor-1..=cursor+5]` and head/tail blocks.
pub(super) struct DiskStreamPin {
    cache: Arc<DiskBlockCache>,
    pin_id: u64,
    key_hash: String,
    cursor_block: Arc<AtomicU64>,
}

impl DiskStreamPin {
    /// Update the active playback cursor block index protected by this pin.
    pub(super) fn set_cursor_block(&self, block_idx: u64) {
        self.cursor_block.store(block_idx, Ordering::Release);
    }
}

impl Drop for DiskStreamPin {
    fn drop(&mut self) {
        if let Ok(mut pins) = self.cache.pins.write() {
            pins.remove(&self.pin_id);
        }
        // Flush debounced index metadata on stream close when dirty.
        let snapshot = self.cache.take_dirty_entry_snapshot(&self.key_hash);
        if let Some(persisted) = snapshot {
            let dir = self.cache.entry_dir(&self.key_hash);
            let seq = self.cache.next_tmp_seq();
            if let Ok(handle) = tokio::runtime::Handle::try_current() {
                handle.spawn_blocking(move || {
                    let _ = write_index_atomic(&dir, &persisted, seq);
                });
            } else {
                let _ = write_index_atomic(&dir, &persisted, seq);
            }
        }
    }
}

/// RAII guard for singleflight block deduplication; notifies waiters on completion or cancellation.
pub(super) struct SingleflightGuard {
    cache: Arc<DiskBlockCache>,
    key: (String, u64),
    id: u64,
    tx: watch::Sender<bool>,
}

impl Drop for SingleflightGuard {
    fn drop(&mut self) {
        if let Ok(mut map) = self.cache.in_flight.lock() {
            if map.get(&self.key).is_some_and(|(id, _)| *id == self.id) {
                map.remove(&self.key);
            }
        }
        let _ = self.tx.send(true);
    }
}

type SingleflightMap = HashMap<(String, u64), (u64, watch::Receiver<bool>)>;

/// Persistent 1 MiB block cache backed by `<cache_dir>/<sha256_64hex>/b_<idx:08x>.blk`.
pub struct DiskBlockCache {
    cache_dir: PathBuf,
    enabled: AtomicBool,
    max_bytes: AtomicU64,
    metered_active: AtomicBool,
    cellular_cap_bytes: AtomicU64,
    metered_prefetch_bytes_used: AtomicU64,
    metered_direct_bytes_used: AtomicU64,
    cellular_cap_reached: AtomicBool,
    disk_hits: AtomicU64,
    disk_misses: AtomicU64,
    evicted_blocks: AtomicU64,
    evicted_bytes: AtomicU64,
    integrity_failures: AtomicU64,
    tmp_seq: AtomicU64,
    next_pin_id: AtomicU64,
    next_sf_id: AtomicU64,
    clear_gen: AtomicU64,
    index: RwLock<DiskIndex>,
    pins: RwLock<HashMap<u64, PinState>>,
    in_flight: Mutex<SingleflightMap>,
}

impl DiskBlockCache {
    /// Open or create a persistent disk block cache asynchronously, recovering valid `.blk` files
    /// and cleaning up stale `.tmp.*` and corrupt blocks on a blocking worker thread.
    pub async fn open(cache_dir: PathBuf) -> Result<Arc<Self>> {
        tokio::task::spawn_blocking(move || Self::open_blocking(cache_dir))
            .await
            .map_err(|e| FiraError::internal(format!("join disk cache open task: {e}")))?
    }

    /// Synchronous counterpart of [`Self::open`] for blocking startup and unit tests.
    pub fn open_blocking(cache_dir: PathBuf) -> Result<Arc<Self>> {
        std::fs::create_dir_all(&cache_dir)?;
        let (index, integrity_failures) = scan_and_recover_cache_dir(&cache_dir);
        let cache = Arc::new(Self {
            cache_dir,
            enabled: AtomicBool::new(true),
            max_bytes: AtomicU64::new(DEFAULT_CACHE_MAX_BYTES),
            metered_active: AtomicBool::new(false),
            cellular_cap_bytes: AtomicU64::new(DEFAULT_CELLULAR_CAP_BYTES),
            metered_prefetch_bytes_used: AtomicU64::new(0),
            metered_direct_bytes_used: AtomicU64::new(0),
            cellular_cap_reached: AtomicBool::new(false),
            disk_hits: AtomicU64::new(0),
            disk_misses: AtomicU64::new(0),
            evicted_blocks: AtomicU64::new(0),
            evicted_bytes: AtomicU64::new(0),
            integrity_failures: AtomicU64::new(integrity_failures),
            tmp_seq: AtomicU64::new(1),
            next_pin_id: AtomicU64::new(1),
            next_sf_id: AtomicU64::new(1),
            clear_gen: AtomicU64::new(0),
            index: RwLock::new(index),
            pins: RwLock::new(HashMap::new()),
            in_flight: Mutex::new(HashMap::new()),
        });
        Ok(cache)
    }

    /// Root filesystem directory containing content-addressed cache entries.
    pub fn cache_dir(&self) -> &Path {
        &self.cache_dir
    }

    /// Whether persistent disk caching is currently enabled.
    pub fn is_enabled(&self) -> bool {
        self.enabled.load(Ordering::Acquire)
    }

    /// Current configured disk capacity ceiling in bytes.
    pub fn max_bytes(&self) -> u64 {
        self.max_bytes.load(Ordering::Acquire)
    }

    /// Current cellular/metered speculative prefetch cap in bytes.
    pub fn cellular_cap_bytes(&self) -> u64 {
        self.cellular_cap_bytes.load(Ordering::Acquire)
    }

    /// Whether metered/cellular prefetch budgeting is active.
    pub fn is_metered(&self) -> bool {
        self.metered_active.load(Ordering::Acquire)
    }

    /// Monotonic generation bumped on every [`Self::clear`] so stale background prefetches abort.
    pub(super) fn clear_generation(&self) -> u64 {
        self.clear_gen.load(Ordering::Acquire)
    }

    /// Returns `true` when metered mode is active and speculative prefetch must be clamped/halted.
    pub(super) fn is_metered_prefetch_halted(&self) -> bool {
        self.is_metered()
            && (self.cellular_cap_reached.load(Ordering::Acquire)
                || self.cellular_cap_bytes.load(Ordering::Acquire) == 0)
    }

    /// Clamp streaming pipeline/prefetch depth to `1` slot once the metered prefetch cap is reached.
    pub(super) fn effective_pipeline_depth(&self, default_depth: usize) -> usize {
        if self.is_metered_prefetch_halted() {
            1
        } else {
            default_depth.max(1)
        }
    }

    /// Record on-demand Range bytes fetched from L3 while on a metered connection.
    pub(super) fn record_metered_direct(&self, bytes: u64) {
        if bytes > 0 && self.is_metered() {
            self.metered_direct_bytes_used
                .fetch_add(bytes, Ordering::Relaxed);
        }
    }

    /// Atomically reserve `bytes` from the cellular/metered speculative prefetch budget.
    ///
    /// Returns `false` and marks `cellular_cap_reached` when the cap is `0` or would be exceeded.
    pub(super) fn reserve_metered_prefetch(&self, bytes: u64) -> bool {
        if !self.is_metered() {
            return true;
        }
        let cap = self.cellular_cap_bytes.load(Ordering::Acquire);
        if cap == 0 {
            self.cellular_cap_reached.store(true, Ordering::Release);
            return false;
        }
        let mut cur = self.metered_prefetch_bytes_used.load(Ordering::Acquire);
        loop {
            let next = match cur.checked_add(bytes) {
                Some(n) if n <= cap => n,
                _ => {
                    self.cellular_cap_reached.store(true, Ordering::Release);
                    return false;
                }
            };
            match self.metered_prefetch_bytes_used.compare_exchange_weak(
                cur,
                next,
                Ordering::AcqRel,
                Ordering::Acquire,
            ) {
                Ok(_) => return true,
                Err(actual) => cur = actual,
            }
        }
    }

    /// Toggle metered/cellular mode, resetting byte counters when transitioning off metered
    /// or when `reset_counters` is explicitly requested.
    pub fn set_metered(&self, metered: bool, reset_counters: bool) {
        let prev = self.metered_active.swap(metered, Ordering::AcqRel);
        if (prev && !metered) || reset_counters {
            self.metered_prefetch_bytes_used.store(0, Ordering::Release);
            self.metered_direct_bytes_used.store(0, Ordering::Release);
            self.cellular_cap_reached.store(false, Ordering::Release);
        }
    }

    /// Update cache configuration flags/quotas and immediately trim unpinned blocks if lowered.
    pub async fn apply_config_patch(
        self: &Arc<Self>,
        patch: &DiskCacheConfigPatch,
    ) -> DiskCacheConfigSnapshot {
        if let Some(enabled) = patch.enabled {
            self.enabled.store(enabled, Ordering::Release);
        }
        let mut lowered = false;
        let new_max = patch
            .max_bytes
            .or_else(|| patch.max_gb.map(|gb| gb.saturating_mul(BYTES_PER_GIB)));
        if let Some(raw_max) = new_max {
            let clamped = raw_max.clamp(MIN_CACHE_MAX_BYTES, MAX_CACHE_MAX_BYTES);
            let prev = self.max_bytes.swap(clamped, Ordering::AcqRel);
            lowered = clamped < prev;
        }
        // Apply metered_active and counter reset FIRST so cap evaluation observes final state.
        let reset = patch.reset_metered_counters.unwrap_or(false);
        match patch.metered_active {
            Some(metered) => {
                self.set_metered(metered, reset);
            }
            None if reset => {
                self.metered_prefetch_bytes_used.store(0, Ordering::Release);
                self.metered_direct_bytes_used.store(0, Ordering::Release);
                self.cellular_cap_reached.store(false, Ordering::Release);
            }
            None => {}
        }
        let new_cap = patch.cellular_cap_bytes.or_else(|| {
            patch
                .cellular_cap_mb
                .map(|mb| mb.saturating_mul(BYTES_PER_MIB))
        });
        if let Some(raw_cap) = new_cap {
            let clamped = raw_cap.min(MAX_CELLULAR_CAP_BYTES);
            self.cellular_cap_bytes.store(clamped, Ordering::Release);
        }
        let metered_now = self.is_metered();
        let cap_now = self.cellular_cap_bytes.load(Ordering::Acquire);
        let used_now = self.metered_prefetch_bytes_used.load(Ordering::Acquire);
        if !metered_now {
            self.cellular_cap_reached.store(false, Ordering::Release);
        } else if cap_now == 0 || used_now >= cap_now {
            self.cellular_cap_reached.store(true, Ordering::Release);
        } else if new_cap.is_some() || reset {
            self.cellular_cap_reached.store(false, Ordering::Release);
        }

        if lowered {
            let cache = Arc::clone(self);
            let target = self.max_bytes.load(Ordering::Acquire).saturating_mul(19) / 20;
            let _ = tokio::task::spawn_blocking(move || {
                cache.evict_to_target_blocking(target);
            })
            .await;
        }
        self.config_snapshot()
    }

    /// Lower or raise `max_bytes` directly without clamping (for small-size unit tests).
    #[cfg(test)]
    pub(crate) fn set_max_bytes_for_test(&self, max_bytes: u64) {
        self.max_bytes.store(max_bytes, Ordering::Release);
        let target = max_bytes.saturating_mul(19) / 20;
        self.evict_to_target_blocking(target);
    }

    /// Build a live [`DiskCacheConfigSnapshot`].
    pub fn config_snapshot(&self) -> DiskCacheConfigSnapshot {
        let max_bytes = self.max_bytes.load(Ordering::Acquire);
        let cellular_cap_bytes = self.cellular_cap_bytes.load(Ordering::Acquire);
        DiskCacheConfigSnapshot {
            enabled: self.enabled.load(Ordering::Acquire),
            max_bytes,
            max_gb: bytes_to_gb_rounded(max_bytes),
            cellular_cap_bytes,
            cellular_cap_mb: bytes_to_mb_rounded(cellular_cap_bytes),
            metered_active: self.metered_active.load(Ordering::Acquire),
            quota_options_gb: QUOTA_OPTIONS_GB.to_vec(),
        }
    }

    /// Build a live [`DiskCacheStatsSnapshot`] combined with L1 `moka` RAM metrics.
    pub fn stats_snapshot(
        &self,
        ram_weighted_bytes: u64,
        ram_capacity_bytes: u64,
    ) -> DiskCacheStatsSnapshot {
        let (used_bytes, entry_count, block_count) = self
            .index
            .read()
            .map(|idx| (idx.used_bytes, idx.entries.len(), idx.block_count))
            .unwrap_or((0, 0, 0));
        let max_bytes = self.max_bytes.load(Ordering::Acquire);
        let cellular_cap_bytes = self.cellular_cap_bytes.load(Ordering::Acquire);
        let disk_hits = self.disk_hits.load(Ordering::Relaxed);
        let disk_misses = self.disk_misses.load(Ordering::Relaxed);
        let total = disk_hits.saturating_add(disk_misses);
        let disk_hit_rate_pct = if total == 0 {
            0.0
        } else {
            ((disk_hits as f64) * 1000.0 / (total as f64)).round() / 10.0
        };

        DiskCacheStatsSnapshot {
            enabled: self.enabled.load(Ordering::Acquire),
            max_bytes,
            max_gb: bytes_to_gb_rounded(max_bytes),
            used_bytes,
            entry_count,
            block_count,
            block_size_bytes: DISK_BLOCK_SIZE,
            disk_hits,
            disk_misses,
            disk_hit_rate_pct,
            ram_weighted_bytes,
            ram_capacity_bytes,
            evicted_blocks: self.evicted_blocks.load(Ordering::Relaxed),
            evicted_bytes: self.evicted_bytes.load(Ordering::Relaxed),
            integrity_failures: self.integrity_failures.load(Ordering::Relaxed),
            metered_active: self.metered_active.load(Ordering::Acquire),
            cellular_cap_bytes,
            cellular_cap_mb: bytes_to_mb_rounded(cellular_cap_bytes),
            metered_prefetch_bytes_used: self.metered_prefetch_bytes_used.load(Ordering::Relaxed),
            metered_direct_bytes_used: self.metered_direct_bytes_used.load(Ordering::Relaxed),
            cellular_cap_reached: self.cellular_cap_reached.load(Ordering::Acquire),
            cache_dir: self.cache_dir.to_string_lossy().to_string(),
        }
    }

    /// Pin an active playback stream so LRU eviction protects `[cursor-1..=cursor+5]`
    /// and head/tail edge blocks.
    pub(super) fn pin_stream(
        self: &Arc<Self>,
        key_hash: &str,
        total_size: u64,
        initial_block: u64,
    ) -> DiskStreamPin {
        let pin_id = self.next_pin_id.fetch_add(1, Ordering::Relaxed);
        let cursor_block = Arc::new(AtomicU64::new(initial_block));
        if let Ok(mut pins) = self.pins.write() {
            pins.insert(
                pin_id,
                PinState {
                    key_hash: key_hash.to_string(),
                    cursor_block: Arc::clone(&cursor_block),
                    total_size,
                },
            );
        }
        DiskStreamPin {
            cache: Arc::clone(self),
            pin_id,
            key_hash: key_hash.to_string(),
            cursor_block,
        }
    }

    /// Check in-memory whether a block exists in L2 without reading disk payload.
    pub(super) fn contains_block(&self, key_hash: &str, block_idx: u64) -> bool {
        self.index
            .read()
            .map(|idx| {
                idx.entries
                    .get(key_hash)
                    .is_some_and(|e| e.blocks.contains_key(&block_idx))
            })
            .unwrap_or(false)
    }

    /// Acquire singleflight leadership for `(key_hash, block_idx)`.
    ///
    /// Returns `Some(guard)` when this caller should fetch from L3 and populate L2, or `None`
    /// after waiting for an existing in-flight fetch to finish.
    pub(super) async fn acquire_singleflight(
        self: &Arc<Self>,
        key_hash: &str,
        block_idx: u64,
    ) -> Option<SingleflightGuard> {
        let key = (key_hash.to_string(), block_idx);
        let wait_rx = {
            let mut map = self.in_flight.lock().ok()?;
            if let Some((_, rx)) = map.get(&key) {
                Some(rx.clone())
            } else {
                let id = self.next_sf_id.fetch_add(1, Ordering::Relaxed);
                let (tx, rx) = watch::channel(false);
                map.insert(key.clone(), (id, rx));
                return Some(SingleflightGuard {
                    cache: Arc::clone(self),
                    key,
                    id,
                    tx,
                });
            }
        };
        if let Some(mut rx) = wait_rx {
            let _ = rx.wait_for(|&done| done).await;
        }
        None
    }

    /// Read and validate a 1 MiB `.blk` file from L2 disk cache.
    ///
    /// On header/hash corruption, deletes the file, drops it from the index,
    /// increments `integrity_failures`, and returns `None` so callers fall back to L3.
    pub(super) async fn read_block(
        self: &Arc<Self>,
        key_hash: &str,
        block_idx: u64,
        total_size: u64,
    ) -> Option<Bytes> {
        if !self.is_enabled() {
            return None;
        }
        if !self.contains_block(key_hash, block_idx) {
            self.disk_misses.fetch_add(1, Ordering::Relaxed);
            return None;
        }
        let path = self.block_path(key_hash, block_idx);
        let expected_len = (total_size > 0).then(|| expected_block_len(block_idx, total_size));
        if expected_len == Some(0) {
            self.disk_misses.fetch_add(1, Ordering::Relaxed);
            return None;
        }
        let read_res = tokio::task::spawn_blocking(move || std::fs::read(&path))
            .await
            .ok()?;

        match read_res {
            Ok(raw) => {
                if let Some(payload) = decode_and_verify_blk(&raw, block_idx, expected_len) {
                    self.touch_block(key_hash, block_idx, total_size);
                    self.disk_hits.fetch_add(1, Ordering::Relaxed);
                    Some(payload)
                } else {
                    self.handle_corrupt_block(key_hash, block_idx);
                    self.disk_misses.fetch_add(1, Ordering::Relaxed);
                    None
                }
            }
            Err(_) => {
                self.remove_missing_block_from_index(key_hash, block_idx);
                self.disk_misses.fetch_add(1, Ordering::Relaxed);
                None
            }
        }
    }

    /// Atomically write a complete 1 MiB (or EOF-tail) block into L2 disk cache.
    pub(super) async fn write_block(
        self: &Arc<Self>,
        key_hash: &str,
        block_idx: u64,
        total_size: u64,
        payload: Bytes,
        expected_clear_gen: u64,
    ) {
        if !self.is_enabled() || total_size == 0 {
            return;
        }
        if self.clear_gen.load(Ordering::Acquire) != expected_clear_gen {
            return;
        }
        let want_len = expected_block_len(block_idx, total_size);
        if want_len == 0 || (payload.len() as u64) != want_len {
            return;
        }

        let cache = Arc::clone(self);
        let kh = key_hash.to_string();
        let _ = tokio::task::spawn_blocking(move || {
            cache.write_block_blocking(&kh, block_idx, total_size, &payload, expected_clear_gen);
        })
        .await;
    }

    fn write_block_blocking(
        &self,
        key_hash: &str,
        block_idx: u64,
        total_size: u64,
        payload: &[u8],
        expected_clear_gen: u64,
    ) {
        if !self.is_enabled() || self.clear_gen.load(Ordering::Acquire) != expected_clear_gen {
            return;
        }
        let incoming_len = payload.len() as u64;
        let max_bytes = self.max_bytes.load(Ordering::Acquire);
        let existing_len = self
            .index
            .read()
            .ok()
            .and_then(|idx| {
                idx.entries
                    .get(key_hash)
                    .and_then(|e| e.blocks.get(&block_idx))
                    .map(|b| b.len)
            })
            .unwrap_or(0);
        let net_added = incoming_len.saturating_sub(existing_len);
        let cur_used = self.index.read().map(|i| i.used_bytes).unwrap_or(0);
        if cur_used.saturating_add(net_added) > max_bytes {
            let watermark = max_bytes.saturating_mul(19) / 20;
            let target = watermark.saturating_sub(net_added);
            self.evict_to_target_blocking(target);
            let after_used = self.index.read().map(|i| i.used_bytes).unwrap_or(0);
            if after_used.saturating_add(net_added) > max_bytes {
                return;
            }
        }

        if self.clear_gen.load(Ordering::Acquire) != expected_clear_gen {
            return;
        }
        let entry_dir = self.entry_dir(key_hash);
        if std::fs::create_dir_all(&entry_dir).is_err() {
            return;
        }
        let encoded = encode_blk(block_idx, payload);
        let final_path = entry_dir.join(block_file_name(block_idx));
        let mut write_res =
            write_file_atomic(&entry_dir, &final_path, &encoded, self.next_tmp_seq());
        if let Err(ref err) = write_res {
            if is_disk_full(err) {
                let trim_amount = EMERGENCY_TRIM_FLOOR_BYTES.max(max_bytes / 10);
                let now_used = self.index.read().map(|i| i.used_bytes).unwrap_or(0);
                self.evict_to_target_blocking(now_used.saturating_sub(trim_amount));
                write_res =
                    write_file_atomic(&entry_dir, &final_path, &encoded, self.next_tmp_seq());
            }
        }
        if let Err(err) = write_res {
            tracing::debug!(
                target: "fira_core::stream_proxy::disk_cache",
                error = %err,
                "skipping disk cache block write after error"
            );
            return;
        }

        if self.clear_gen.load(Ordering::Acquire) != expected_clear_gen {
            let _ = std::fs::remove_file(&final_path);
            return;
        }

        let now = now_unix_ms_u64();
        let flush_payload =
            self.record_written_block(key_hash, block_idx, total_size, incoming_len, now);
        if let Some(persisted) = flush_payload {
            let _ = write_index_atomic(&entry_dir, &persisted, self.next_tmp_seq());
        }
    }

    /// Clear cached entries on disk, skipping actively pinned streams unless `include_pinned` is true.
    pub async fn clear(self: &Arc<Self>, include_pinned: bool) -> DiskCacheClearReport {
        self.clear_gen.fetch_add(1, Ordering::AcqRel);
        let cache = Arc::clone(self);
        tokio::task::spawn_blocking(move || cache.clear_blocking(include_pinned))
            .await
            .unwrap_or_default()
    }

    fn clear_blocking(&self, include_pinned: bool) -> DiskCacheClearReport {
        let pinned_keys: HashSet<String> = if include_pinned {
            HashSet::new()
        } else {
            self.pins
                .read()
                .map(|pins| pins.values().map(|p| p.key_hash.clone()).collect())
                .unwrap_or_default()
        };

        let mut report = DiskCacheClearReport::default();
        let mut dirs_to_remove: Vec<PathBuf> = Vec::new();
        if let Ok(mut idx) = self.index.write() {
            let keys_to_remove: Vec<String> = idx
                .entries
                .keys()
                .filter(|k| include_pinned || !pinned_keys.contains(*k))
                .cloned()
                .collect();
            for key_hash in keys_to_remove {
                if let Some(entry) = idx.entries.remove(&key_hash) {
                    let entry_bytes: u64 = entry.blocks.values().map(|b| b.len).sum();
                    report.freed_bytes = report.freed_bytes.saturating_add(entry_bytes);
                    report.removed_blocks = report
                        .removed_blocks
                        .saturating_add(entry.blocks.len() as u64);
                    report.removed_entries = report.removed_entries.saturating_add(1);
                    idx.used_bytes = idx.used_bytes.saturating_sub(entry_bytes);
                    idx.block_count = idx.block_count.saturating_sub(entry.blocks.len());
                    dirs_to_remove.push(self.entry_dir(&key_hash));
                }
            }
        }

        if include_pinned {
            let _ = std::fs::remove_dir_all(&self.cache_dir);
            let _ = std::fs::create_dir_all(&self.cache_dir);
        } else {
            for dir in dirs_to_remove {
                let _ = std::fs::remove_dir_all(dir);
            }
        }
        report
    }

    fn evict_to_target_blocking(&self, target_bytes: u64) {
        let active_pins: Vec<(String, u64, u64)> = self
            .pins
            .read()
            .map(|pins| {
                pins.values()
                    .map(|p| {
                        (
                            p.key_hash.clone(),
                            p.cursor_block.load(Ordering::Acquire),
                            p.total_size,
                        )
                    })
                    .collect()
            })
            .unwrap_or_default();
        let active_key_set: HashSet<&str> =
            active_pins.iter().map(|(k, _, _)| k.as_str()).collect();

        let mut files_to_delete: Vec<PathBuf> = Vec::new();
        let mut dirs_to_delete: Vec<PathBuf> = Vec::new();
        let mut indexes_to_flush: Vec<(PathBuf, PersistedEntryIndex)> = Vec::new();
        let mut evicted_blocks_now = 0u64;
        let mut evicted_bytes_now = 0u64;

        if let Ok(mut idx) = self.index.write() {
            if idx.used_bytes <= target_bytes {
                return;
            }
            // Tuple: (is_active_stream, last_access_ms, key_hash, block_idx, len)
            // Inactive streams are evicted first, then distant unpinned blocks of active streams.
            let mut candidates: Vec<(bool, u64, String, u64, u64)> = Vec::new();
            for (key_hash, entry) in &idx.entries {
                let is_active = active_key_set.contains(key_hash.as_str());
                for (&block_idx, meta) in &entry.blocks {
                    if is_block_pinned(&active_pins, key_hash, block_idx, entry.total_size) {
                        continue;
                    }
                    candidates.push((
                        is_active,
                        meta.last_access_ms,
                        key_hash.clone(),
                        block_idx,
                        meta.len,
                    ));
                }
            }
            candidates.sort_by(|a, b| {
                a.0.cmp(&b.0)
                    .then_with(|| a.1.cmp(&b.1))
                    .then_with(|| a.2.cmp(&b.2))
                    .then_with(|| a.3.cmp(&b.3))
            });

            let mut touched_keys: HashSet<String> = HashSet::new();
            for (_, _, key_hash, block_idx, len) in candidates {
                if idx.used_bytes <= target_bytes {
                    break;
                }
                if let Some(entry) = idx.entries.get_mut(&key_hash) {
                    if entry.blocks.remove(&block_idx).is_some() {
                        idx.used_bytes = idx.used_bytes.saturating_sub(len);
                        idx.block_count = idx.block_count.saturating_sub(1);
                        evicted_blocks_now = evicted_blocks_now.saturating_add(1);
                        evicted_bytes_now = evicted_bytes_now.saturating_add(len);
                        files_to_delete.push(self.block_path(&key_hash, block_idx));
                        touched_keys.insert(key_hash);
                    }
                }
            }

            for key_hash in touched_keys {
                let empty = idx
                    .entries
                    .get(&key_hash)
                    .is_some_and(|e| e.blocks.is_empty());
                let dir = self.entry_dir(&key_hash);
                if empty {
                    idx.entries.remove(&key_hash);
                    dirs_to_delete.push(dir);
                } else if let Some(entry) = idx.entries.get_mut(&key_hash) {
                    entry.writes_since_flush = 0;
                    entry.last_flush_ms = now_unix_ms_u64();
                    indexes_to_flush.push((dir, entry.to_persisted()));
                }
            }
        }

        if evicted_blocks_now > 0 {
            self.evicted_blocks
                .fetch_add(evicted_blocks_now, Ordering::Relaxed);
            self.evicted_bytes
                .fetch_add(evicted_bytes_now, Ordering::Relaxed);
        }
        for path in files_to_delete {
            let _ = std::fs::remove_file(path);
        }
        for dir in dirs_to_delete {
            let _ = std::fs::remove_dir_all(dir);
        }
        for (dir, persisted) in indexes_to_flush {
            let _ = write_index_atomic(&dir, &persisted, self.next_tmp_seq());
        }
    }

    fn record_written_block(
        &self,
        key_hash: &str,
        block_idx: u64,
        total_size: u64,
        len: u64,
        now_ms: u64,
    ) -> Option<PersistedEntryIndex> {
        let mut idx = self.index.write().ok()?;
        let mut used_bytes = idx.used_bytes;
        let mut block_count = idx.block_count;
        let entry = idx
            .entries
            .entry(key_hash.to_string())
            .or_insert_with(|| EntryMeta {
                total_size,
                last_access_ms: now_ms,
                blocks: HashMap::new(),
                writes_since_flush: 0,
                last_flush_ms: now_ms,
            });
        if total_size > 0 {
            entry.total_size = total_size;
        }
        entry.last_access_ms = now_ms;
        if let Some(prev) = entry.blocks.insert(
            block_idx,
            PersistedBlockMeta {
                len,
                last_access_ms: now_ms,
            },
        ) {
            used_bytes = used_bytes.saturating_sub(prev.len).saturating_add(len);
        } else {
            used_bytes = used_bytes.saturating_add(len);
            block_count = block_count.saturating_add(1);
        }
        entry.writes_since_flush = entry.writes_since_flush.saturating_add(1);
        let should_flush = entry.writes_since_flush >= INDEX_FLUSH_BLOCK_INTERVAL
            || now_ms.saturating_sub(entry.last_flush_ms) >= INDEX_FLUSH_INTERVAL_MS;
        let flushed = should_flush.then(|| {
            entry.writes_since_flush = 0;
            entry.last_flush_ms = now_ms;
            entry.to_persisted()
        });
        idx.used_bytes = used_bytes;
        idx.block_count = block_count;
        flushed
    }

    fn touch_block(&self, key_hash: &str, block_idx: u64, total_size: u64) {
        let now = now_unix_ms_u64();
        if let Ok(mut idx) = self.index.write() {
            if let Some(entry) = idx.entries.get_mut(key_hash) {
                if total_size > 0 && entry.total_size == 0 {
                    entry.total_size = total_size;
                }
                entry.last_access_ms = now;
                if let Some(block) = entry.blocks.get_mut(&block_idx) {
                    block.last_access_ms = now;
                }
            }
        }
    }

    fn handle_corrupt_block(&self, key_hash: &str, block_idx: u64) {
        self.integrity_failures.fetch_add(1, Ordering::Relaxed);
        let path = self.block_path(key_hash, block_idx);
        let _ = std::fs::remove_file(&path);
        self.remove_missing_block_from_index(key_hash, block_idx);
    }

    fn remove_missing_block_from_index(&self, key_hash: &str, block_idx: u64) {
        let mut flush_target: Option<(PathBuf, PersistedEntryIndex)> = None;
        let mut remove_dir: Option<PathBuf> = None;
        if let Ok(mut idx) = self.index.write() {
            let mut removed_len: Option<u64> = None;
            let mut empty = false;
            if let Some(entry) = idx.entries.get_mut(key_hash) {
                if let Some(meta) = entry.blocks.remove(&block_idx) {
                    removed_len = Some(meta.len);
                    empty = entry.blocks.is_empty();
                    if !empty {
                        entry.writes_since_flush = 0;
                        entry.last_flush_ms = now_unix_ms_u64();
                        flush_target = Some((self.entry_dir(key_hash), entry.to_persisted()));
                    }
                }
            }
            if let Some(len) = removed_len {
                idx.used_bytes = idx.used_bytes.saturating_sub(len);
                idx.block_count = idx.block_count.saturating_sub(1);
                if empty {
                    idx.entries.remove(key_hash);
                    remove_dir = Some(self.entry_dir(key_hash));
                }
            }
        }
        if let Some(dir) = remove_dir {
            let _ = std::fs::remove_dir_all(dir);
        } else if let Some((dir, persisted)) = flush_target {
            let _ = write_index_atomic(&dir, &persisted, self.next_tmp_seq());
        }
    }

    fn take_dirty_entry_snapshot(&self, key_hash: &str) -> Option<PersistedEntryIndex> {
        let mut idx = self.index.write().ok()?;
        let entry = idx.entries.get_mut(key_hash)?;
        if entry.writes_since_flush == 0 || entry.blocks.is_empty() {
            return None;
        }
        entry.writes_since_flush = 0;
        entry.last_flush_ms = now_unix_ms_u64();
        Some(entry.to_persisted())
    }

    fn entry_dir(&self, key_hash: &str) -> PathBuf {
        self.cache_dir.join(key_hash)
    }

    fn block_path(&self, key_hash: &str, block_idx: u64) -> PathBuf {
        self.cache_dir
            .join(key_hash)
            .join(block_file_name(block_idx))
    }

    fn next_tmp_seq(&self) -> u64 {
        self.tmp_seq.fetch_add(1, Ordering::Relaxed)
    }
}

/// Compute lowercase 64-hex SHA-256 hash of a stable cache key.
pub(super) fn hash_cache_key(cache_key: &str) -> String {
    let digest = digest(&SHA256, cache_key.as_bytes());
    hex::encode(digest.as_ref())
}

/// Compute the expected payload length in bytes of `block_idx` within a file of `total_size`.
pub(super) fn expected_block_len(block_idx: u64, total_size: u64) -> u64 {
    if total_size == 0 {
        return 0;
    }
    let start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
    if start >= total_size {
        return 0;
    }
    DISK_BLOCK_SIZE.min(total_size - start)
}

fn payload_hash64(payload: &[u8]) -> u64 {
    let d = digest(&SHA256, payload);
    let bytes = d.as_ref();
    let mut head = [0u8; 8];
    head.copy_from_slice(&bytes[..8]);
    u64::from_le_bytes(head)
}

fn encode_blk(block_idx: u64, payload: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(BLK_HEADER_LEN + payload.len());
    let payload_len = u32::try_from(payload.len()).unwrap_or(u32::MAX);
    out.extend_from_slice(BLK_MAGIC);
    out.extend_from_slice(&payload_len.to_le_bytes());
    out.extend_from_slice(&block_idx.to_le_bytes());
    out.extend_from_slice(&payload_hash64(payload).to_le_bytes());
    out.extend_from_slice(payload);
    out
}

fn decode_and_verify_blk(
    raw: &[u8],
    expected_block_idx: u64,
    expected_len: Option<u64>,
) -> Option<Bytes> {
    if raw.len() < BLK_HEADER_LEN || &raw[0..4] != BLK_MAGIC {
        return None;
    }
    let payload_len = u32::from_le_bytes([raw[4], raw[5], raw[6], raw[7]]) as u64;
    if payload_len == 0 || payload_len > DISK_BLOCK_SIZE {
        return None;
    }
    let expected_total = BLK_HEADER_LEN.checked_add(usize::try_from(payload_len).ok()?)?;
    if raw.len() != expected_total {
        return None;
    }
    if let Some(want) = expected_len {
        if payload_len != want {
            return None;
        }
    }
    let block_idx = u64::from_le_bytes([
        raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15],
    ]);
    if block_idx != expected_block_idx {
        return None;
    }
    let stored_hash64 = u64::from_le_bytes([
        raw[16], raw[17], raw[18], raw[19], raw[20], raw[21], raw[22], raw[23],
    ]);
    let payload = &raw[BLK_HEADER_LEN..];
    if payload_hash64(payload) != stored_hash64 {
        return None;
    }
    Some(Bytes::copy_from_slice(payload))
}

fn block_file_name(block_idx: u64) -> String {
    format!("b_{block_idx:08x}.blk")
}

fn parse_block_file_idx(file_name: &str) -> Option<u64> {
    let hex_part = file_name.strip_prefix("b_")?.strip_suffix(".blk")?;
    if hex_part.len() != 8 || !hex_part.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    u64::from_str_radix(hex_part, 16).ok()
}

fn is_valid_key_hash_dir_name(name: &str) -> bool {
    name.len() == 64 && name.bytes().all(|b| b.is_ascii_hexdigit())
}

fn is_block_pinned(
    pins: &[(String, u64, u64)],
    key_hash: &str,
    block_idx: u64,
    entry_total_size: u64,
) -> bool {
    for (pin_key, cursor, pin_total_size) in pins {
        if pin_key != key_hash {
            continue;
        }
        // Active playback window: [cursor - 1 ..= cursor + 5].
        if block_idx >= cursor.saturating_sub(1) && block_idx <= cursor.saturating_add(5) {
            return true;
        }
        // Head edge blocks (0..=1).
        if block_idx <= 1 {
            return true;
        }
        // Tail edge blocks (last_block - 1 ..= last_block).
        let eff_total = if *pin_total_size > 0 {
            *pin_total_size
        } else {
            entry_total_size
        };
        if eff_total > 0 {
            let last_block = (eff_total - 1) / DISK_BLOCK_SIZE;
            if block_idx >= last_block.saturating_sub(1) && block_idx <= last_block {
                return true;
            }
        }
    }
    false
}

fn write_index_atomic(
    entry_dir: &Path,
    persisted: &PersistedEntryIndex,
    seq: u64,
) -> std::io::Result<()> {
    let encoded = serde_json::to_vec(persisted).map_err(std::io::Error::other)?;
    let final_path = entry_dir.join("index.json");
    write_file_atomic(entry_dir, &final_path, &encoded, seq)
}

fn write_file_atomic(dir: &Path, final_path: &Path, bytes: &[u8], seq: u64) -> std::io::Result<()> {
    let stem = final_path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("tmp");
    let tmp_path = dir.join(format!("{stem}.tmp.{seq}"));
    {
        let mut file = std::fs::File::create(&tmp_path)?;
        if let Err(e) = file.write_all(bytes).and_then(|()| file.flush()) {
            let _ = std::fs::remove_file(&tmp_path);
            return Err(e);
        }
    }

    match std::fs::rename(&tmp_path, final_path) {
        Ok(()) => Ok(()),
        Err(err)
            if matches!(
                err.kind(),
                std::io::ErrorKind::PermissionDenied | std::io::ErrorKind::AlreadyExists
            ) =>
        {
            std::thread::sleep(Duration::from_millis(15));
            match std::fs::rename(&tmp_path, final_path) {
                Ok(()) => Ok(()),
                Err(retry_err) => {
                    let _ = std::fs::remove_file(&tmp_path);
                    Err(retry_err)
                }
            }
        }
        Err(err) => {
            let _ = std::fs::remove_file(&tmp_path);
            Err(err)
        }
    }
}

fn is_disk_full(err: &std::io::Error) -> bool {
    err.kind() == std::io::ErrorKind::StorageFull || matches!(err.raw_os_error(), Some(28 | 112))
}

fn now_unix_ms_u64() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn file_mtime_ms(path: &Path) -> u64 {
    std::fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or_else(now_unix_ms_u64)
}

fn bytes_to_gb_rounded(bytes: u64) -> u64 {
    if bytes == 0 {
        0
    } else {
        (bytes.saturating_add(BYTES_PER_GIB / 2)) / BYTES_PER_GIB
    }
}

fn bytes_to_mb_rounded(bytes: u64) -> u64 {
    if bytes == 0 {
        0
    } else {
        (bytes.saturating_add(BYTES_PER_MIB / 2)) / BYTES_PER_MIB
    }
}

fn scan_and_recover_cache_dir(cache_dir: &Path) -> (DiskIndex, u64) {
    let mut index = DiskIndex::default();
    let mut integrity_failures = 0u64;
    let Ok(rd) = std::fs::read_dir(cache_dir) else {
        return (index, 0);
    };
    let mut seq = 1u64;

    for entry in rd.flatten() {
        let path = entry.path();
        let Some(name) = entry.file_name().to_str().map(str::to_string) else {
            continue;
        };
        if path.is_file() {
            if name.contains(".tmp") {
                let _ = std::fs::remove_file(&path);
            }
            continue;
        }
        if !path.is_dir() || !is_valid_key_hash_dir_name(&name) {
            continue;
        }

        let persisted: Option<PersistedEntryIndex> = std::fs::read(path.join("index.json"))
            .ok()
            .and_then(|raw| serde_json::from_slice(&raw).ok());
        let total_size = persisted.as_ref().map(|p| p.total_size).unwrap_or(0);
        let prev_blocks = persisted
            .as_ref()
            .map(|p| p.blocks.clone())
            .unwrap_or_default();
        let mut recovered_blocks: HashMap<u64, PersistedBlockMeta> = HashMap::new();
        let mut max_access_ms = persisted.as_ref().map(|p| p.last_access_ms).unwrap_or(0);
        let mut needs_flush = persisted.is_none();

        if let Ok(sub_rd) = std::fs::read_dir(&path) {
            for sub in sub_rd.flatten() {
                let sub_path = sub.path();
                if !sub_path.is_file() {
                    continue;
                }
                let Some(fname) = sub.file_name().to_str().map(str::to_string) else {
                    continue;
                };
                if fname.contains(".tmp") {
                    let _ = std::fs::remove_file(&sub_path);
                    continue;
                }
                if fname == "index.json" {
                    continue;
                }
                let Some(block_idx) = parse_block_file_idx(&fname) else {
                    continue;
                };
                let expected_len =
                    (total_size > 0).then(|| expected_block_len(block_idx, total_size));
                let valid_len = std::fs::read(&sub_path).ok().and_then(|raw| {
                    decode_and_verify_blk(&raw, block_idx, expected_len).map(|b| b.len() as u64)
                });
                if let Some(len) = valid_len {
                    let access_ms = prev_blocks
                        .get(&block_idx)
                        .map(|m| m.last_access_ms)
                        .unwrap_or_else(|| file_mtime_ms(&sub_path));
                    if !prev_blocks.contains_key(&block_idx) {
                        needs_flush = true;
                    }
                    max_access_ms = max_access_ms.max(access_ms);
                    recovered_blocks.insert(
                        block_idx,
                        PersistedBlockMeta {
                            len,
                            last_access_ms: access_ms,
                        },
                    );
                } else {
                    let _ = std::fs::remove_file(&sub_path);
                    integrity_failures = integrity_failures.saturating_add(1);
                    needs_flush = true;
                }
            }
        }

        if recovered_blocks.len() != prev_blocks.len() {
            needs_flush = true;
        }
        if recovered_blocks.is_empty() {
            let _ = std::fs::remove_dir_all(&path);
            continue;
        }

        let entry_bytes: u64 = recovered_blocks.values().map(|b| b.len).sum();
        let entry_meta = EntryMeta {
            total_size,
            last_access_ms: max_access_ms,
            blocks: recovered_blocks,
            writes_since_flush: 0,
            last_flush_ms: now_unix_ms_u64(),
        };
        if needs_flush {
            seq = seq.saturating_add(1);
            let _ = write_index_atomic(&path, &entry_meta.to_persisted(), seq);
        }
        index.used_bytes = index.used_bytes.saturating_add(entry_bytes);
        index.block_count = index.block_count.saturating_add(entry_meta.blocks.len());
        index.entries.insert(name, entry_meta);
    }

    (index, integrity_failures)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    fn temp_cache_dir(label: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("fira_disk_cache_{label}_{}", uuid::Uuid::new_v4()));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn blk_header_roundtrip_and_corruption_detection() {
        let payload = vec![0xABu8; 4096];
        let mut encoded = encode_blk(3, &payload);
        let decoded = decode_and_verify_blk(&encoded, 3, Some(4096)).expect("valid blk");
        assert_eq!(&decoded[..], &payload[..]);

        // Wrong block_idx
        assert!(decode_and_verify_blk(&encoded, 4, Some(4096)).is_none());
        // Wrong expected length
        assert!(decode_and_verify_blk(&encoded, 3, Some(4095)).is_none());
        // Truncated
        assert!(decode_and_verify_blk(&encoded[..encoded.len() - 1], 3, Some(4096)).is_none());
        // Flip one payload byte -> hash64 mismatch
        encoded[BLK_HEADER_LEN + 10] ^= 0x01;
        assert!(decode_and_verify_blk(&encoded, 3, Some(4096)).is_none());
    }

    #[tokio::test]
    async fn crash_recovery_cleans_tmp_and_preserves_intact_blk() {
        let dir = temp_cache_dir("crash_recovery");
        let cache = DiskBlockCache::open(dir.clone()).await.unwrap();
        let key_hash = hash_cache_key("vfs:s1:/movies/demo.mkv:2097152:100");
        let blk0 = Bytes::from(vec![0x11u8; DISK_BLOCK_SIZE as usize]);
        let blk1 = Bytes::from(vec![0x22u8; DISK_BLOCK_SIZE as usize]);

        cache
            .write_block(&key_hash, 0, DISK_BLOCK_SIZE * 2, blk0.clone(), 0)
            .await;
        // Write block 1 directly after index flush to simulate lag, plus leave a stale .tmp file.
        let entry_dir = dir.join(&key_hash);
        std::fs::create_dir_all(&entry_dir).unwrap();
        std::fs::write(entry_dir.join(block_file_name(1)), encode_blk(1, &blk1)).unwrap();
        let tmp_file = entry_dir.join("b_00000000.tmp.999");
        std::fs::write(&tmp_file, b"partial-crash-data").unwrap();
        drop(cache);

        let reopened = DiskBlockCache::open(dir.clone()).await.unwrap();
        assert!(!tmp_file.exists(), "stale .tmp must be deleted on open");
        let got0 = reopened
            .read_block(&key_hash, 0, DISK_BLOCK_SIZE * 2)
            .await
            .unwrap();
        assert_eq!(got0, blk0);
        let got1 = reopened
            .read_block(&key_hash, 1, DISK_BLOCK_SIZE * 2)
            .await
            .unwrap();
        assert_eq!(got1, blk1);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn corrupt_blk_fails_hash64_deletes_file_and_increments_counter() {
        let dir = temp_cache_dir("corrupt_blk");
        let cache = DiskBlockCache::open(dir.clone()).await.unwrap();
        let key_hash = hash_cache_key("vfs:s1:/movies/bad.mkv:1048576:1");
        let blk = Bytes::from(vec![0x5Au8; DISK_BLOCK_SIZE as usize]);
        cache
            .write_block(&key_hash, 0, DISK_BLOCK_SIZE, blk, 0)
            .await;

        let blk_path = dir.join(&key_hash).join(block_file_name(0));
        let mut raw = std::fs::read(&blk_path).unwrap();
        raw[BLK_HEADER_LEN + 42] ^= 0xFF;
        std::fs::write(&blk_path, raw).unwrap();

        assert!(cache
            .read_block(&key_hash, 0, DISK_BLOCK_SIZE)
            .await
            .is_none());
        assert!(!blk_path.exists());
        let stats = cache.stats_snapshot(0, 0);
        assert_eq!(stats.integrity_failures, 1);
        assert_eq!(stats.used_bytes, 0);
        assert_eq!(stats.block_count, 0);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn lru_eviction_preserves_pinned_window_and_trims_to_watermark() {
        let dir = temp_cache_dir("lru_pin");
        let cache = DiskBlockCache::open(dir.clone()).await.unwrap();
        let active_key = hash_cache_key("vfs:s1:/movies/active.mkv:10485760:1");
        let old_key = hash_cache_key("vfs:s1:/movies/old.mkv:2097152:1");
        let total_active = DISK_BLOCK_SIZE * 10;

        // Write 2 MiB inactive stream and 8 MiB active stream blocks (0, 2, 3, 4, 5, 6, 7, 9).
        for b in 0..2 {
            cache
                .write_block(
                    &old_key,
                    b,
                    DISK_BLOCK_SIZE * 2,
                    Bytes::from(vec![b as u8; DISK_BLOCK_SIZE as usize]),
                    0,
                )
                .await;
        }
        let pin = cache.pin_stream(&active_key, total_active, 3);
        for b in [0u64, 2, 3, 4, 5, 6, 7, 9] {
            cache
                .write_block(
                    &active_key,
                    b,
                    total_active,
                    Bytes::from(vec![(b + 10) as u8; DISK_BLOCK_SIZE as usize]),
                    0,
                )
                .await;
        }
        drop(pin);
        let pin = cache.pin_stream(&active_key, total_active, 5);
        // Active cursor=5 protects [4..=10], head [0..=1], tail [8..=9].
        // Blocks 2 and 3 of active_key and blocks 0 and 1 of old_key are unpinned.
        cache.set_max_bytes_for_test(DISK_BLOCK_SIZE * 6);
        // Inactive stream blocks evicted first.
        assert!(!cache.contains_block(&old_key, 0));
        assert!(!cache.contains_block(&old_key, 1));
        // Distant unpinned blocks evicted to stay under budget.
        assert!(!cache.contains_block(&active_key, 2));
        assert!(!cache.contains_block(&active_key, 3));
        // Pinned blocks survive.
        assert!(cache.contains_block(&active_key, 0));
        assert!(cache.contains_block(&active_key, 5));
        assert!(cache.contains_block(&active_key, 9));
        let stats = cache.stats_snapshot(0, 0);
        assert!(stats.evicted_blocks >= 4);
        assert!(stats.evicted_bytes >= DISK_BLOCK_SIZE * 4);
        drop(pin);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn metered_budget_reserves_and_halts_prefetch_cleanly() {
        let dir = temp_cache_dir("metered");
        let cache = DiskBlockCache::open_blocking(dir.clone()).unwrap();
        cache
            .cellular_cap_bytes
            .store(2 * DISK_BLOCK_SIZE, Ordering::Release);
        cache.set_metered(true, false);

        assert!(cache.reserve_metered_prefetch(DISK_BLOCK_SIZE));
        assert!(cache.reserve_metered_prefetch(DISK_BLOCK_SIZE));
        assert!(!cache.reserve_metered_prefetch(DISK_BLOCK_SIZE));
        assert!(cache.is_metered_prefetch_halted());
        assert_eq!(cache.effective_pipeline_depth(4), 1);

        cache.record_metered_direct(512 * 1024);
        let snap = cache.stats_snapshot(0, 0);
        assert!(snap.cellular_cap_reached);
        assert_eq!(snap.metered_prefetch_bytes_used, 2 * DISK_BLOCK_SIZE);
        assert_eq!(snap.metered_direct_bytes_used, 512 * 1024);

        // Switching off metered resets counters.
        cache.set_metered(false, false);
        let snap2 = cache.stats_snapshot(0, 0);
        assert!(!snap2.cellular_cap_reached);
        assert_eq!(snap2.metered_prefetch_bytes_used, 0);
        assert_eq!(snap2.metered_direct_bytes_used, 0);
        assert_eq!(cache.effective_pipeline_depth(4), 4);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn singleflight_follower_never_deadlocks_if_leader_drops_before_poll() {
        let dir = temp_cache_dir("sf_watch");
        let cache = DiskBlockCache::open(dir.clone()).await.unwrap();
        let key = hash_cache_key("vfs:s1:/race.mkv:1048576:1");

        // 1. Exact lost-wakeup window: follower clones watch::Receiver while leader is active,
        // leader drops (removing entry + sending true) BEFORE follower polls wait_for().
        let leader = cache.acquire_singleflight(&key, 0).await.unwrap();
        let mut rx = cache
            .in_flight
            .lock()
            .unwrap()
            .get(&(key.clone(), 0))
            .unwrap()
            .1
            .clone();
        drop(leader);
        let wait_res = tokio::time::timeout(Duration::from_secs(2), rx.wait_for(|&done| done))
            .await
            .expect("watch singleflight must not lose wakeup or deadlock");
        assert_eq!(wait_res.ok().as_deref(), Some(&true));

        // 2. Concurrent spawn path: follower awaits active leader drop and returns None.
        let leader2 = cache.acquire_singleflight(&key, 1).await.unwrap();
        let follower_cache = Arc::clone(&cache);
        let follower_key = key.clone();
        let follower =
            tokio::spawn(
                async move { follower_cache.acquire_singleflight(&follower_key, 1).await },
            );
        tokio::task::yield_now().await;
        drop(leader2);
        let res = tokio::time::timeout(Duration::from_secs(2), follower)
            .await
            .expect("follower must wake when leader drops")
            .unwrap();
        assert!(res.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn config_patch_recomputes_cellular_cap_reached_in_single_patch() {
        let dir = temp_cache_dir("patch_cap");
        let cache = DiskBlockCache::open(dir.clone()).await.unwrap();

        // Setting metered_active=true and cellular_cap_mb=0 in one patch must clamp immediately.
        cache
            .apply_config_patch(&DiskCacheConfigPatch {
                metered_active: Some(true),
                cellular_cap_mb: Some(0),
                ..Default::default()
            })
            .await;
        assert!(cache.is_metered_prefetch_halted());
        assert_eq!(cache.effective_pipeline_depth(4), 1);

        // Raise cap to 10 MiB, consume 5 MiB, then lower cap to 4 MiB -> cap_reached becomes true.
        cache
            .apply_config_patch(&DiskCacheConfigPatch {
                cellular_cap_mb: Some(10),
                ..Default::default()
            })
            .await;
        assert!(!cache.is_metered_prefetch_halted());
        assert!(cache.reserve_metered_prefetch(5 * DISK_BLOCK_SIZE));
        cache
            .apply_config_patch(&DiskCacheConfigPatch {
                cellular_cap_mb: Some(4),
                ..Default::default()
            })
            .await;
        assert!(cache.is_metered_prefetch_halted());
        assert_eq!(cache.effective_pipeline_depth(4), 1);

        // Unrelated patch (enabled=true) must keep cellular_cap_reached=true.
        cache
            .apply_config_patch(&DiskCacheConfigPatch {
                enabled: Some(true),
                ..Default::default()
            })
            .await;
        assert!(cache.is_metered_prefetch_halted());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
