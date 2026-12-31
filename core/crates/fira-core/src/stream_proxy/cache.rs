// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Lock-free `moka` hot-block cache for loopback stream proxy seek & edge reads.

use super::registry::ProxyMetrics;
use bytes::Bytes;
use moka::sync::Cache;
use std::sync::atomic::Ordering;
use std::time::Duration;

/// 热块缓存对齐粒度（256 KiB，专为 mpv/Media3 头尾探测与 MKV Cues / MP4 moov 随机 Seek 设计）。
pub(super) const CACHE_BLOCK_SIZE: u64 = 256 * 1024;
/// 无锁 `moka` 热块缓存字节权重上限（桌面 32 MiB；移动端 12 MiB）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(super) const CACHE_MAX_BYTES: u64 = 32 * 1024 * 1024;
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(super) const CACHE_MAX_BYTES: u64 = 12 * 1024 * 1024;
/// 热块缓存空闲 TTL（5 分钟无访问自动淘汰释放内存）。
pub(super) const CACHE_IDLE_TTL: Duration = Duration::from_secs(300);
/// 长度 ≤ 2 MiB 的随机小范围读取全部走热块缓存。
pub(super) const CACHEABLE_RANGE_MAX_BYTES: u64 = 2 * 1024 * 1024;
/// 即使在开放区间 `Range: bytes=0-` / `bytes=N-` 下也始终缓存文件首尾各 2 MiB（MP4 moov / MKV Cues）。
pub(super) const HOT_EDGE_BYTES: u64 = 2 * 1024 * 1024;
/// 开放区间 Seek 请求起始位置的前 1 MiB 同样写入热块缓存，消除反复微调进度条回源延迟。
pub(super) const SEEK_HEAD_CACHE_BYTES: u64 = 1024 * 1024;

/// 无锁字节加权热块缓存类型（`(stream_token, block_idx) -> Bytes`）。
pub(super) type BlockCache = Cache<(String, u64), Bytes>;

pub(super) fn build_block_cache() -> BlockCache {
    Cache::builder()
        .max_capacity(CACHE_MAX_BYTES)
        .weigher(|_key, value: &Bytes| u32::try_from(value.len()).unwrap_or(u32::MAX))
        .time_to_idle(CACHE_IDLE_TTL)
        .build()
}

/// 判断给定偏移是否属于热块缓存区：
/// 1. 长度 ≤ 2 MiB 的小范围随机读取；
/// 2. 文件前 2 MiB（MP4 ftyp/moov、MKV EBML/SeekHead）；
/// 3. 文件尾 2 MiB（MP4 尾部 moov、MKV 尾部 Cues）；
/// 4. 任意开放区间 Seek 请求起始处的前 1 MiB（消除快速拖动/重开流时的重复回源）。
#[inline]
pub(super) fn is_hot_cache_offset(
    offset: u64,
    req_start: u64,
    total_size: u64,
    range_len: u64,
) -> bool {
    if range_len <= CACHEABLE_RANGE_MAX_BYTES {
        return true;
    }
    if offset < HOT_EDGE_BYTES {
        return true;
    }
    if total_size > 0 && offset >= total_size.saturating_sub(HOT_EDGE_BYTES) {
        return true;
    }
    offset < req_start.saturating_add(SEEK_HEAD_CACHE_BYTES)
}

/// 同步热块缓存快路径：当请求区间 ≤ 2 MiB 且覆盖的全部 256 KiB 对齐块均已命中无锁 `moka` 缓存时，
/// 直接零 `tokio::spawn`、零 `mpsc` 通道、单块零拷贝返回 `Bytes`，大幅压低 Seek 与头尾探测 P95 延迟。
pub(super) fn try_serve_cached_range(
    block_cache: &BlockCache,
    metrics: &ProxyMetrics,
    cache_key: &str,
    start: u64,
    end: u64,
    content_len: u64,
) -> Option<Bytes> {
    if content_len == 0 || content_len > CACHEABLE_RANGE_MAX_BYTES {
        return None;
    }
    let first_block = start / CACHE_BLOCK_SIZE;
    let last_block = end / CACHE_BLOCK_SIZE;

    if first_block == last_block {
        let block = block_cache.get(&(cache_key.to_string(), first_block))?;
        let block_start = first_block.saturating_mul(CACHE_BLOCK_SIZE);
        let slice_start = usize::try_from(start.saturating_sub(block_start)).ok()?;
        let take = usize::try_from(content_len).ok()?;
        if slice_start.saturating_add(take) > block.len() {
            return None;
        }
        metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
        metrics
            .bytes_served
            .fetch_add(take as u64, Ordering::Relaxed);
        return Some(block.slice(slice_start..slice_start + take));
    }

    let num_blocks =
        usize::try_from(last_block.saturating_sub(first_block).saturating_add(1)).ok()?;
    let mut hits: Vec<Bytes> = Vec::with_capacity(num_blocks);
    for b in first_block..=last_block {
        let block = block_cache.get(&(cache_key.to_string(), b))?;
        hits.push(block);
    }

    let total_len = usize::try_from(content_len).ok()?;
    let mut out = bytes::BytesMut::with_capacity(total_len);
    let stop_exclusive = end.saturating_add(1);
    for (idx, block) in hits.iter().enumerate() {
        let b_idx = first_block.saturating_add(idx as u64);
        let b_start = b_idx.saturating_mul(CACHE_BLOCK_SIZE);
        let b_end = b_start.saturating_add(block.len() as u64);
        let seg_start = start.max(b_start);
        let seg_end = stop_exclusive.min(b_end);
        if seg_end <= seg_start {
            return None;
        }
        let local_s = usize::try_from(seg_start.saturating_sub(b_start)).ok()?;
        let local_e = usize::try_from(seg_end.saturating_sub(b_start)).ok()?;
        if local_e > block.len() {
            return None;
        }
        out.extend_from_slice(&block[local_s..local_e]);
    }
    if out.len() != total_len {
        return None;
    }

    metrics
        .cache_hits
        .fetch_add(num_blocks as u64, Ordering::Relaxed);
    metrics
        .bytes_served
        .fetch_add(total_len as u64, Ordering::Relaxed);
    Some(out.freeze())
}

/// 将 1 MiB 持久化磁盘块切分为对齐的 256 KiB 热块并回填 L1 `moka` 内存缓存（仅覆盖热区偏移）。
pub(super) fn populate_l1_from_disk_block(
    block_cache: &BlockCache,
    l1_key: &str,
    disk_block_idx: u64,
    disk_data: &Bytes,
    total_size: u64,
    req_start: u64,
    range_len: u64,
) {
    let base_offset = disk_block_idx.saturating_mul(super::disk_cache::DISK_BLOCK_SIZE);
    let mut pos = 0usize;
    while pos < disk_data.len() {
        let abs_offset = base_offset.saturating_add(pos as u64);
        let ram_block_idx = abs_offset / CACHE_BLOCK_SIZE;
        let expected_end = abs_offset.saturating_add(CACHE_BLOCK_SIZE).min(total_size);
        let expected_len = usize::try_from(expected_end.saturating_sub(abs_offset)).unwrap_or(0);
        if expected_len == 0 || pos.saturating_add(expected_len) > disk_data.len() {
            break;
        }
        if is_hot_cache_offset(abs_offset, req_start, total_size, range_len) {
            let slice = disk_data.slice(pos..pos + expected_len);
            block_cache.insert((l1_key.to_string(), ram_block_idx), slice);
        }
        pos = pos.saturating_add(expected_len);
    }
}
