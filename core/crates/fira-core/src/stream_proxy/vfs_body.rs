// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Pipelined VFS and multi-segment concat streaming HTTP bodies.

use super::cache::{populate_l1_from_disk_block, BlockCache};
use super::disk_cache::{
    expected_block_len, DiskBlockCache, DISK_BLOCK_SIZE, PREFETCH_AHEAD_BLOCKS,
};
use super::range::{plan_concat_chunks, plan_vfs_chunks, VfsPlanItem};
use super::registry::{ActiveStreamGuard, ConcatSegment, ProxyMetrics};
use axum::body::Body;
use bytes::Bytes;
use fira_types::Result;
use fira_vfs::{Vfs, VfsPath};
use futures_util::StreamExt;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use tokio::sync::mpsc;

/// 每次从 VFS 拉取的顺序大流分块大小（桌面 2 MiB 解锁 4K REMUX 100+ Mbps 高 BDP 吞吐；移动端 1 MiB 兼顾流畅度与内存峰值）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(super) const READ_CHUNK_SIZE: u64 = 2 * 1024 * 1024;
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(super) const READ_CHUNK_SIZE: u64 = 1024 * 1024;
/// VFS 并发流水线在途分块数（桌面 4 路并发 = 8 MiB 在途窗口；移动端 3 路并发 = 3 MiB 在途窗口）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(super) const VFS_PIPELINE_DEPTH: usize = 4;
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(super) const VFS_PIPELINE_DEPTH: usize = 3;
/// 后台预读缓冲通道槽数（桌面 8×2 MiB = 16 MiB；移动端 6×1 MiB = 6 MiB 兼顾 4K 100Mbps+ 与内存占用）。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(super) const PREFETCH_SLOTS: usize = 8;
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(super) const PREFETCH_SLOTS: usize = 6;

/// 完整读取 `[start, end)`（遇到合法短读时自动循环补齐直到 `end` 或真实 EOF），
/// 防止将不完整的短读块写入热块缓存或跳过字节破坏 `Content-Length`。
pub(super) async fn read_full_range(
    vfs: &Arc<dyn Vfs>,
    path: &VfsPath,
    start: u64,
    end: u64,
) -> Result<Bytes> {
    let want = end.saturating_sub(start);
    if want == 0 {
        return Ok(Bytes::new());
    }
    let first = vfs.read_range(path, start..end).await?;
    if first.is_empty() || (first.len() as u64) >= want {
        return Ok(first);
    }
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(first.len()));
    out.extend_from_slice(&first);
    let mut pos = start.saturating_add(first.len() as u64);
    while pos < end {
        let extra = vfs.read_range(path, pos..end).await?;
        if extra.is_empty() {
            break;
        }
        pos = pos.saturating_add(extra.len() as u64);
        out.extend_from_slice(&extra);
    }
    out.truncate(usize::try_from(want).unwrap_or(out.len()));
    Ok(Bytes::from(out))
}

#[allow(clippy::too_many_arguments)]
pub(super) fn vfs_body(
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
    start: u64,
    end: u64,
    total_size: u64,
    l1_key: String,
    block_cache: BlockCache,
    disk_cache: Option<Arc<DiskBlockCache>>,
    cache_key_hash: Option<String>,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    if let (Some(dc), Some(kh)) = (disk_cache.as_ref(), cache_key_hash.as_ref()) {
        if dc.is_enabled() && total_size > 0 {
            return vfs_disk_cached_body(
                vfs,
                path,
                start,
                end,
                total_size,
                l1_key,
                block_cache,
                Arc::clone(dc),
                kh.clone(),
                metrics,
                guard,
            );
        }
    }
    let pipeline_depth = disk_cache.as_ref().map_or(VFS_PIPELINE_DEPTH, |dc| {
        dc.effective_pipeline_depth(VFS_PIPELINE_DEPTH)
    });
    let prefetch_slots = disk_cache.as_ref().map_or(PREFETCH_SLOTS, |dc| {
        dc.effective_pipeline_depth(PREFETCH_SLOTS)
    });
    let plan = plan_vfs_chunks(start, end, total_size);
    // 启动并发流水线预读任务：
    // - 文件首尾各 2 MiB 与 Seek 起始 1 MiB 始终命中/填充无锁 `moka` 热块缓存；
    // - 顺序大流按 2 MiB（桌面）/ 1 MiB（移动）分块，通过 `buffered(VFS_PIPELINE_DEPTH)` 保持 3–4 路在途并发。
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(prefetch_slots);
    tokio::spawn(async move {
        let mut pipelined = futures_util::stream::iter(plan.into_iter().map(|item| {
            let vfs = Arc::clone(&vfs);
            let path = path.clone();
            let l1_key = l1_key.clone();
            let block_cache = block_cache.clone();
            let metrics = Arc::clone(&metrics);
            async move {
                match item {
                    VfsPlanItem::CachedBlock {
                        block_idx,
                        block_start,
                        block_end,
                        slice_start,
                        slice_len,
                    } => {
                        let key = (l1_key, block_idx);
                        let expected_block_len = block_end.saturating_sub(block_start);
                        let block = if let Some(hit) = block_cache.get(&key) {
                            metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
                            hit
                        } else {
                            metrics.cache_misses.fetch_add(1, Ordering::Relaxed);
                            match read_full_range(&vfs, &path, block_start, block_end).await {
                                Ok(b) => {
                                    // 仅在读满完整对齐块（达到 `block_end`）时入缓存，避免截断/短读污染热块缓存。
                                    if !b.is_empty() && (b.len() as u64) == expected_block_len {
                                        block_cache.insert(key, b.clone());
                                    }
                                    b
                                }
                                Err(err) => return (item, Err(err)),
                            }
                        };
                        if slice_start >= block.len() {
                            return (item, Ok(Bytes::new()));
                        }
                        let take = slice_len.min(block.len() - slice_start);
                        (item, Ok(block.slice(slice_start..slice_start + take)))
                    }
                    VfsPlanItem::Direct { req_start, req_end } => {
                        let expected = req_end.saturating_sub(req_start);
                        let res = vfs.read_range(&path, req_start..req_end).await.map(|b| {
                            if (b.len() as u64) > expected {
                                let take = usize::try_from(expected).unwrap_or(b.len());
                                b.slice(..take)
                            } else {
                                b
                            }
                        });
                        (item, res)
                    }
                }
            }
        }))
        .buffered(pipeline_depth);

        loop {
            let next_item = tokio::select! {
                biased;
                _ = tx.closed() => break,
                item = pipelined.next() => item,
            };
            let Some((item, res)) = next_item else {
                break;
            };
            match res {
                Ok(chunk) if chunk.is_empty() => break,
                Ok(chunk) => {
                    let got = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        // 下游（如 mpv Seek 中断旧连接）已关闭，立即优雅退出并取消在途预读。
                        break;
                    }
                    metrics.bytes_served.fetch_add(got, Ordering::Relaxed);
                    // 若顺序直读分块出现合法短读，补齐该块剩余字节避免跳过数据。
                    if let VfsPlanItem::Direct { req_start, req_end } = item {
                        let expected = req_end.saturating_sub(req_start);
                        if got < expected {
                            let mut rem_start = req_start.saturating_add(got);
                            let mut hit_eof = false;
                            while rem_start < req_end {
                                let fill = tokio::select! {
                                    biased;
                                    _ = tx.closed() => return,
                                    r = vfs.read_range(&path, rem_start..req_end) => r,
                                };
                                match fill {
                                    Ok(extra) if extra.is_empty() => {
                                        hit_eof = true;
                                        break;
                                    }
                                    Ok(extra) => {
                                        let n = extra.len() as u64;
                                        if tx.send(Ok(extra)).await.is_err() {
                                            return;
                                        }
                                        metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                                        rem_start = rem_start.saturating_add(n);
                                    }
                                    Err(err) => {
                                        metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                                        tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs short-read fill failed");
                                        let _ = tx
                                            .send(Err(std::io::Error::other(err.to_string())))
                                            .await;
                                        return;
                                    }
                                }
                            }
                            if hit_eof {
                                break;
                            }
                        }
                    }
                }
                Err(err) => {
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    tracing::debug!(target: "fira_core::stream_proxy", error = %err, "vfs chunk read failed");
                    let _ = tx.send(Err(std::io::Error::other(err.to_string()))).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

/// 跨虚拟拼接段精确读取 `[start, end)`（遇到短读自动循环补齐，遇到片段提前 EOF 立即连同已读前缀报错，
/// 供 Blu-ray / ISO Concat 热块缓存与跨片段顺序预读共用）。
pub(super) async fn read_concat_full_range(
    vfs: &Arc<dyn Vfs>,
    segments: &[ConcatSegment],
    start: u64,
    end: u64,
) -> std::result::Result<Bytes, (Option<Bytes>, std::io::Error)> {
    let want = end.saturating_sub(start);
    if want == 0 {
        return Ok(Bytes::new());
    }
    let items = plan_concat_chunks(segments, start, end.saturating_sub(1));
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(0));
    for item in items {
        let mut rem_start = item.local_start;
        while rem_start < item.local_end {
            let chunk = match vfs.read_range(&item.path, rem_start..item.local_end).await {
                Ok(c) => c,
                Err(e) => {
                    let prefix = (!out.is_empty()).then(|| Bytes::from(out));
                    return Err((prefix, std::io::Error::other(e.to_string())));
                }
            };
            if chunk.is_empty() {
                let prefix = (!out.is_empty()).then(|| Bytes::from(out));
                return Err((
                    prefix,
                    std::io::Error::new(
                        std::io::ErrorKind::UnexpectedEof,
                        format!(
                            "concat segment '{}' ended early at offset {} (expected up to {})",
                            item.path.as_str(),
                            rem_start,
                            item.local_end
                        ),
                    ),
                ));
            }
            let take = chunk.len().min(
                usize::try_from(item.local_end.saturating_sub(rem_start)).unwrap_or(chunk.len()),
            );
            out.extend_from_slice(&chunk[..take]);
            rem_start = rem_start.saturating_add(take as u64);
        }
    }
    Ok(Bytes::from(out))
}

#[allow(clippy::too_many_arguments)]
pub(super) fn concat_vfs_body(
    vfs: Arc<dyn Vfs>,
    segments: Arc<[ConcatSegment]>,
    start: u64,
    end: u64,
    total_size: u64,
    l1_key: String,
    block_cache: BlockCache,
    disk_cache: Option<Arc<DiskBlockCache>>,
    cache_key_hash: Option<String>,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    if let (Some(dc), Some(kh)) = (disk_cache.as_ref(), cache_key_hash.as_ref()) {
        if dc.is_enabled() && total_size > 0 {
            return concat_disk_cached_body(
                vfs,
                segments,
                start,
                end,
                total_size,
                l1_key,
                block_cache,
                Arc::clone(dc),
                kh.clone(),
                metrics,
                guard,
            );
        }
    }
    let pipeline_depth = disk_cache.as_ref().map_or(VFS_PIPELINE_DEPTH, |dc| {
        dc.effective_pipeline_depth(VFS_PIPELINE_DEPTH)
    });
    let prefetch_slots = disk_cache.as_ref().map_or(PREFETCH_SLOTS, |dc| {
        dc.effective_pipeline_depth(PREFETCH_SLOTS)
    });
    let plan = plan_vfs_chunks(start, end, total_size);
    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(prefetch_slots);
    tokio::spawn(async move {
        let mut pipelined = futures_util::stream::iter(plan.into_iter().map(|item| {
            let vfs = Arc::clone(&vfs);
            let segments = Arc::clone(&segments);
            let l1_key = l1_key.clone();
            let block_cache = block_cache.clone();
            let metrics = Arc::clone(&metrics);
            async move {
                match item {
                    VfsPlanItem::CachedBlock {
                        block_idx,
                        block_start,
                        block_end,
                        slice_start,
                        slice_len,
                    } => {
                        let key = (l1_key, block_idx);
                        let expected_block_len = block_end.saturating_sub(block_start);
                        let block = if let Some(hit) = block_cache.get(&key) {
                            metrics.cache_hits.fetch_add(1, Ordering::Relaxed);
                            hit
                        } else {
                            metrics.cache_misses.fetch_add(1, Ordering::Relaxed);
                            match read_concat_full_range(&vfs, &segments, block_start, block_end)
                                .await
                            {
                                Ok(b) => {
                                    if !b.is_empty() && (b.len() as u64) == expected_block_len {
                                        block_cache.insert(key, b.clone());
                                    }
                                    b
                                }
                                Err((partial, err)) => {
                                    let sliced_partial = partial.and_then(|p| {
                                        if slice_start >= p.len() {
                                            None
                                        } else {
                                            let take = slice_len.min(p.len() - slice_start);
                                            (take > 0)
                                                .then(|| p.slice(slice_start..slice_start + take))
                                        }
                                    });
                                    return Err((sliced_partial, err));
                                }
                            }
                        };
                        if slice_start >= block.len() {
                            return Ok(Bytes::new());
                        }
                        let take = slice_len.min(block.len() - slice_start);
                        Ok(block.slice(slice_start..slice_start + take))
                    }
                    VfsPlanItem::Direct { req_start, req_end } => {
                        read_concat_full_range(&vfs, &segments, req_start, req_end).await
                    }
                }
            }
        }))
        .buffered(pipeline_depth);

        loop {
            let next_item = tokio::select! {
                biased;
                _ = tx.closed() => break,
                item = pipelined.next() => item,
            };
            let Some(res) = next_item else {
                break;
            };
            match res {
                Ok(chunk) if chunk.is_empty() => break,
                Ok(chunk) => {
                    let n = chunk.len() as u64;
                    if tx.send(Ok(chunk)).await.is_err() {
                        break;
                    }
                    metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                }
                Err((partial, err)) => {
                    if let Some(prefix) = partial {
                        let n = prefix.len() as u64;
                        if tx.send(Ok(prefix)).await.is_err() {
                            break;
                        }
                        metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                    }
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    tracing::warn!(
                        target: "fira_core::stream_proxy",
                        error = %err,
                        "concat vfs stream read failed"
                    );
                    let _ = tx.send(Err(err)).await;
                    break;
                }
            }
        }
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

async fn fetch_vfs_disk_block(
    disk_cache: &Arc<DiskBlockCache>,
    key_hash: &str,
    block_idx: u64,
    total_size: u64,
    clear_gen: u64,
    vfs: &Arc<dyn Vfs>,
    path: &VfsPath,
) -> std::result::Result<Bytes, std::io::Error> {
    if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
        return Ok(hit);
    }
    let sf_guard = disk_cache.acquire_singleflight(key_hash, block_idx).await;
    if sf_guard.is_none() {
        if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
            return Ok(hit);
        }
    }
    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
    let b_end = b_start.saturating_add(DISK_BLOCK_SIZE).min(total_size);
    let want_len = expected_block_len(block_idx, total_size);
    let fetched = read_full_range(vfs, path, b_start, b_end)
        .await
        .map_err(|e| std::io::Error::other(e.to_string()))?;
    disk_cache.record_metered_direct(fetched.len() as u64);
    if want_len > 0 && (fetched.len() as u64) == want_len {
        disk_cache
            .write_block(key_hash, block_idx, total_size, fetched.clone(), clear_gen)
            .await;
    }
    drop(sf_guard);
    Ok(fetched)
}

fn spawn_vfs_lookahead_prefetch(
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    start_block: u64,
    total_size: u64,
    clear_gen: u64,
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
) {
    if total_size == 0 || !disk_cache.is_enabled() || disk_cache.is_metered_prefetch_halted() {
        return;
    }
    let file_last_block = (total_size - 1) / DISK_BLOCK_SIZE;
    if start_block > file_last_block {
        return;
    }
    let stop_block = start_block
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);
    tokio::spawn(async move {
        for b in start_block..=stop_block {
            if !disk_cache.is_enabled() || disk_cache.clear_generation() != clear_gen {
                break;
            }
            if disk_cache.contains_block(&key_hash, b) {
                continue;
            }
            let want_len = expected_block_len(b, total_size);
            if want_len == 0 {
                break;
            }
            let Some(sf_guard) = disk_cache.acquire_singleflight(&key_hash, b).await else {
                continue;
            };
            if disk_cache.contains_block(&key_hash, b) {
                drop(sf_guard);
                continue;
            }
            if !disk_cache.reserve_metered_prefetch(want_len) {
                drop(sf_guard);
                break;
            }
            let b_start = b.saturating_mul(DISK_BLOCK_SIZE);
            let b_end = b_start.saturating_add(want_len);
            if let Ok(fetched) = read_full_range(&vfs, &path, b_start, b_end).await {
                if (fetched.len() as u64) == want_len {
                    disk_cache
                        .write_block(&key_hash, b, total_size, fetched, clear_gen)
                        .await;
                }
            } else {
                drop(sf_guard);
                break;
            }
            drop(sf_guard);
        }
    });
}

#[allow(clippy::too_many_arguments)]
fn vfs_disk_cached_body(
    vfs: Arc<dyn Vfs>,
    path: VfsPath,
    start: u64,
    end: u64,
    total_size: u64,
    l1_key: String,
    block_cache: BlockCache,
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    let first_block = start / DISK_BLOCK_SIZE;
    let last_block = end / DISK_BLOCK_SIZE;
    let range_len = end.saturating_sub(start).saturating_add(1);
    let clear_gen = disk_cache.clear_generation();
    let slots = disk_cache.effective_pipeline_depth(PREFETCH_SLOTS);
    let pin = disk_cache.pin_stream(&key_hash, total_size, first_block);

    let file_last_block = (total_size.saturating_sub(1)) / DISK_BLOCK_SIZE;
    let initial_prefetch_start = if last_block < file_last_block {
        last_block.saturating_add(1)
    } else {
        first_block.saturating_add(1)
    };
    spawn_vfs_lookahead_prefetch(
        Arc::clone(&disk_cache),
        key_hash.clone(),
        initial_prefetch_start,
        total_size,
        clear_gen,
        Arc::clone(&vfs),
        path.clone(),
    );
    let mut prefetched_through = initial_prefetch_start
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);

    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(slots);
    tokio::spawn(async move {
        let stop_exclusive = end.saturating_add(1);
        for block_idx in first_block..=last_block {
            if tx.is_closed() {
                break;
            }
            pin.set_cursor_block(block_idx);
            if block_idx < file_last_block && block_idx.saturating_add(1) > prefetched_through {
                let next_start = block_idx.saturating_add(1);
                spawn_vfs_lookahead_prefetch(
                    Arc::clone(&disk_cache),
                    key_hash.clone(),
                    next_start,
                    total_size,
                    clear_gen,
                    Arc::clone(&vfs),
                    path.clone(),
                );
                prefetched_through = next_start
                    .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
                    .min(file_last_block);
            }
            match fetch_vfs_disk_block(
                &disk_cache,
                &key_hash,
                block_idx,
                total_size,
                clear_gen,
                &vfs,
                &path,
            )
            .await
            {
                Ok(block) => {
                    populate_l1_from_disk_block(
                        &block_cache,
                        &l1_key,
                        block_idx,
                        &block,
                        total_size,
                        start,
                        range_len,
                    );
                    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
                    let b_end = b_start.saturating_add(block.len() as u64);
                    let seg_start = start.max(b_start);
                    let seg_end = stop_exclusive.min(b_end);
                    if seg_end <= seg_start {
                        break;
                    }
                    let local_s = usize::try_from(seg_start.saturating_sub(b_start)).unwrap_or(0);
                    let local_e = usize::try_from(seg_end.saturating_sub(b_start))
                        .unwrap_or(block.len())
                        .min(block.len());
                    let slice = block.slice(local_s..local_e);
                    let n = slice.len() as u64;
                    if tx.send(Ok(slice)).await.is_err() {
                        break;
                    }
                    metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                }
                Err(err) => {
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    let _ = tx.send(Err(err)).await;
                    break;
                }
            }
        }
        drop(pin);
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}

async fn fetch_concat_disk_block(
    disk_cache: &Arc<DiskBlockCache>,
    key_hash: &str,
    block_idx: u64,
    total_size: u64,
    clear_gen: u64,
    vfs: &Arc<dyn Vfs>,
    segments: &[ConcatSegment],
) -> std::result::Result<Bytes, (Option<Bytes>, std::io::Error)> {
    if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
        return Ok(hit);
    }
    let sf_guard = disk_cache.acquire_singleflight(key_hash, block_idx).await;
    if sf_guard.is_none() {
        if let Some(hit) = disk_cache.read_block(key_hash, block_idx, total_size).await {
            return Ok(hit);
        }
    }
    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
    let b_end = b_start.saturating_add(DISK_BLOCK_SIZE).min(total_size);
    let want_len = expected_block_len(block_idx, total_size);
    let fetched = read_concat_full_range(vfs, segments, b_start, b_end).await?;
    disk_cache.record_metered_direct(fetched.len() as u64);
    if want_len > 0 && (fetched.len() as u64) == want_len {
        disk_cache
            .write_block(key_hash, block_idx, total_size, fetched.clone(), clear_gen)
            .await;
    }
    drop(sf_guard);
    Ok(fetched)
}

fn spawn_concat_lookahead_prefetch(
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    start_block: u64,
    total_size: u64,
    clear_gen: u64,
    vfs: Arc<dyn Vfs>,
    segments: Arc<[ConcatSegment]>,
) {
    if total_size == 0 || !disk_cache.is_enabled() || disk_cache.is_metered_prefetch_halted() {
        return;
    }
    let file_last_block = (total_size - 1) / DISK_BLOCK_SIZE;
    if start_block > file_last_block {
        return;
    }
    let stop_block = start_block
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);
    tokio::spawn(async move {
        for b in start_block..=stop_block {
            if !disk_cache.is_enabled() || disk_cache.clear_generation() != clear_gen {
                break;
            }
            if disk_cache.contains_block(&key_hash, b) {
                continue;
            }
            let want_len = expected_block_len(b, total_size);
            if want_len == 0 {
                break;
            }
            let Some(sf_guard) = disk_cache.acquire_singleflight(&key_hash, b).await else {
                continue;
            };
            if disk_cache.contains_block(&key_hash, b) {
                drop(sf_guard);
                continue;
            }
            if !disk_cache.reserve_metered_prefetch(want_len) {
                drop(sf_guard);
                break;
            }
            let b_start = b.saturating_mul(DISK_BLOCK_SIZE);
            let b_end = b_start.saturating_add(want_len);
            if let Ok(fetched) = read_concat_full_range(&vfs, &segments, b_start, b_end).await {
                if (fetched.len() as u64) == want_len {
                    disk_cache
                        .write_block(&key_hash, b, total_size, fetched, clear_gen)
                        .await;
                }
            } else {
                drop(sf_guard);
                break;
            }
            drop(sf_guard);
        }
    });
}

#[allow(clippy::too_many_arguments)]
fn concat_disk_cached_body(
    vfs: Arc<dyn Vfs>,
    segments: Arc<[ConcatSegment]>,
    start: u64,
    end: u64,
    total_size: u64,
    l1_key: String,
    block_cache: BlockCache,
    disk_cache: Arc<DiskBlockCache>,
    key_hash: String,
    metrics: Arc<ProxyMetrics>,
    guard: ActiveStreamGuard,
) -> Body {
    let first_block = start / DISK_BLOCK_SIZE;
    let last_block = end / DISK_BLOCK_SIZE;
    let range_len = end.saturating_sub(start).saturating_add(1);
    let clear_gen = disk_cache.clear_generation();
    let slots = disk_cache.effective_pipeline_depth(PREFETCH_SLOTS);
    let pin = disk_cache.pin_stream(&key_hash, total_size, first_block);

    let file_last_block = (total_size.saturating_sub(1)) / DISK_BLOCK_SIZE;
    let initial_prefetch_start = if last_block < file_last_block {
        last_block.saturating_add(1)
    } else {
        first_block.saturating_add(1)
    };
    spawn_concat_lookahead_prefetch(
        Arc::clone(&disk_cache),
        key_hash.clone(),
        initial_prefetch_start,
        total_size,
        clear_gen,
        Arc::clone(&vfs),
        Arc::clone(&segments),
    );
    let mut prefetched_through = initial_prefetch_start
        .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
        .min(file_last_block);

    let (tx, rx) = mpsc::channel::<std::result::Result<Bytes, std::io::Error>>(slots);
    tokio::spawn(async move {
        let stop_exclusive = end.saturating_add(1);
        for block_idx in first_block..=last_block {
            if tx.is_closed() {
                break;
            }
            pin.set_cursor_block(block_idx);
            if block_idx < file_last_block && block_idx.saturating_add(1) > prefetched_through {
                let next_start = block_idx.saturating_add(1);
                spawn_concat_lookahead_prefetch(
                    Arc::clone(&disk_cache),
                    key_hash.clone(),
                    next_start,
                    total_size,
                    clear_gen,
                    Arc::clone(&vfs),
                    Arc::clone(&segments),
                );
                prefetched_through = next_start
                    .saturating_add(PREFETCH_AHEAD_BLOCKS.saturating_sub(1))
                    .min(file_last_block);
            }
            match fetch_concat_disk_block(
                &disk_cache,
                &key_hash,
                block_idx,
                total_size,
                clear_gen,
                &vfs,
                &segments,
            )
            .await
            {
                Ok(block) => {
                    populate_l1_from_disk_block(
                        &block_cache,
                        &l1_key,
                        block_idx,
                        &block,
                        total_size,
                        start,
                        range_len,
                    );
                    let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
                    let b_end = b_start.saturating_add(block.len() as u64);
                    let seg_start = start.max(b_start);
                    let seg_end = stop_exclusive.min(b_end);
                    if seg_end <= seg_start {
                        break;
                    }
                    let local_s = usize::try_from(seg_start.saturating_sub(b_start)).unwrap_or(0);
                    let local_e = usize::try_from(seg_end.saturating_sub(b_start))
                        .unwrap_or(block.len())
                        .min(block.len());
                    let slice = block.slice(local_s..local_e);
                    let n = slice.len() as u64;
                    if tx.send(Ok(slice)).await.is_err() {
                        break;
                    }
                    metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                }
                Err((partial, err)) => {
                    if let Some(prefix) = partial {
                        let b_start = block_idx.saturating_mul(DISK_BLOCK_SIZE);
                        let b_end = b_start.saturating_add(prefix.len() as u64);
                        let seg_start = start.max(b_start);
                        let seg_end = stop_exclusive.min(b_end);
                        if seg_end > seg_start {
                            let local_s =
                                usize::try_from(seg_start.saturating_sub(b_start)).unwrap_or(0);
                            let local_e = usize::try_from(seg_end.saturating_sub(b_start))
                                .unwrap_or(prefix.len())
                                .min(prefix.len());
                            let slice = prefix.slice(local_s..local_e);
                            let n = slice.len() as u64;
                            if tx.send(Ok(slice)).await.is_err() {
                                break;
                            }
                            metrics.bytes_served.fetch_add(n, Ordering::Relaxed);
                        }
                    }
                    metrics.read_errors.fetch_add(1, Ordering::Relaxed);
                    let _ = tx.send(Err(err)).await;
                    break;
                }
            }
        }
        drop(pin);
    });

    let stream = futures_util::stream::unfold((rx, guard), |(mut rx, guard)| async move {
        rx.recv().await.map(|item| (item, (rx, guard)))
    });
    Body::from_stream(stream)
}
