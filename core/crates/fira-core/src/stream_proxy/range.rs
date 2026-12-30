// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! HTTP `Range` / `Content-Range` parsing and O(1) lazy VFS/concat chunk planners.

use super::cache::{is_hot_cache_offset, CACHE_BLOCK_SIZE, HOT_EDGE_BYTES};
use super::registry::ConcatSegment;
use super::vfs_body::READ_CHUNK_SIZE;
use fira_vfs::VfsPath;

#[derive(Debug, Clone, Copy)]
pub(super) enum VfsPlanItem {
    CachedBlock {
        block_idx: u64,
        block_start: u64,
        block_end: u64,
        slice_start: usize,
        slice_len: usize,
    },
    Direct {
        req_start: u64,
        req_end: u64,
    },
}

/// 惰性 O(1) 内存分块规划迭代器（避免 60 GiB 4K REMUX 开放区间 Seek 时一次性分配数万条 `Vec`）。
pub(super) struct VfsChunkIter {
    cursor: u64,
    req_start: u64,
    stop_exclusive: u64,
    total_size: u64,
    range_len: u64,
    tail_hot_start: u64,
}

impl VfsChunkIter {
    fn new(start: u64, end: u64, total_size: u64) -> Self {
        let stop_exclusive = end.saturating_add(1);
        let range_len = stop_exclusive.saturating_sub(start);
        let tail_hot_start = total_size.saturating_sub(HOT_EDGE_BYTES);
        Self {
            cursor: start,
            req_start: start,
            stop_exclusive,
            total_size,
            range_len,
            tail_hot_start,
        }
    }
}

impl Iterator for VfsChunkIter {
    type Item = VfsPlanItem;

    fn next(&mut self) -> Option<Self::Item> {
        if self.cursor >= self.stop_exclusive {
            return None;
        }
        if is_hot_cache_offset(self.cursor, self.req_start, self.total_size, self.range_len) {
            let block_idx = self.cursor / CACHE_BLOCK_SIZE;
            let block_start = block_idx.saturating_mul(CACHE_BLOCK_SIZE);
            let block_end = block_start
                .saturating_add(CACHE_BLOCK_SIZE)
                .min(self.total_size);
            let slice_start = usize::try_from(self.cursor.saturating_sub(block_start)).unwrap_or(0);
            let take_end = block_end.min(self.stop_exclusive);
            let slice_len = usize::try_from(take_end.saturating_sub(self.cursor)).unwrap_or(0);
            if slice_len == 0 {
                self.cursor = self.stop_exclusive;
                return None;
            }
            self.cursor = take_end;
            Some(VfsPlanItem::CachedBlock {
                block_idx,
                block_start,
                block_end,
                slice_start,
                slice_len,
            })
        } else {
            let mut next_end = self
                .cursor
                .saturating_add(READ_CHUNK_SIZE)
                .min(self.stop_exclusive);
            if self.cursor < self.tail_hot_start && next_end > self.tail_hot_start {
                next_end = self.tail_hot_start;
            }
            if next_end <= self.cursor {
                self.cursor = self.stop_exclusive;
                return None;
            }
            let req_start = self.cursor;
            self.cursor = next_end;
            Some(VfsPlanItem::Direct {
                req_start,
                req_end: next_end,
            })
        }
    }
}

pub(super) fn plan_vfs_chunks(start: u64, end: u64, total_size: u64) -> VfsChunkIter {
    VfsChunkIter::new(start, end, total_size)
}

#[derive(Clone)]
pub(super) struct ConcatPlanItem {
    pub(super) path: VfsPath,
    pub(super) local_start: u64,
    pub(super) local_end: u64,
}

pub(super) fn plan_concat_chunks(
    segments: &[ConcatSegment],
    start: u64,
    end: u64,
) -> Vec<ConcatPlanItem> {
    let mut plan = Vec::new();
    let mut cursor = start;
    let stop_exclusive = end.saturating_add(1);
    let mut seg_idx = segments.partition_point(|s| s.offset.saturating_add(s.size) <= cursor);

    while cursor < stop_exclusive && seg_idx < segments.len() {
        let seg = &segments[seg_idx];
        let seg_end = seg.offset.saturating_add(seg.size);
        if cursor >= seg_end {
            seg_idx += 1;
            continue;
        }
        let local_start = cursor - seg.offset;
        let global_next_end = cursor
            .saturating_add(READ_CHUNK_SIZE)
            .min(seg_end)
            .min(stop_exclusive);
        let local_end = global_next_end - seg.offset;
        plan.push(ConcatPlanItem {
            path: seg.path.clone(),
            local_start,
            local_end,
        });
        cursor = global_next_end;
        if cursor >= seg_end {
            seg_idx += 1;
        }
    }
    plan
}

/// 解析 HTTP `Content-Range: bytes <start>-<end>/<total|*>`。
pub(super) fn parse_content_range(raw: &str) -> Option<(u64, u64, Option<u64>)> {
    let trimmed = raw.trim();
    if trimmed.len() < 6 || !trimmed[..6].eq_ignore_ascii_case("bytes ") {
        return None;
    }
    let rest = trimmed[6..].trim();
    let (range_part, total_part) = rest.split_once('/')?;
    let (start_s, end_s) = range_part.trim().split_once('-')?;
    let start: u64 = start_s.trim().parse().ok()?;
    let end: u64 = end_s.trim().parse().ok()?;
    if start > end {
        return None;
    }
    let total_trimmed = total_part.trim();
    let total = if total_trimmed == "*" {
        None
    } else {
        let t: u64 = total_trimmed.parse().ok()?;
        if end >= t {
            return None;
        }
        Some(t)
    };
    Some((start, end, total))
}

/// 解析 HTTP `Range: bytes=start-end` / `bytes=start-` / `bytes=-suffix`。
pub fn parse_byte_range(header: &str, total: u64) -> Option<(u64, u64)> {
    if total == 0 {
        return None;
    }
    let spec = header.trim().strip_prefix("bytes=")?;
    let first = spec.split(',').next()?.trim();
    let (a, b) = first.split_once('-')?;
    let (start, end) = if a.is_empty() {
        let suffix: u64 = b.parse().ok()?;
        if suffix == 0 {
            return None;
        }
        (total.saturating_sub(suffix), total - 1)
    } else {
        let start: u64 = a.parse().ok()?;
        let end = if b.is_empty() {
            total - 1
        } else {
            b.parse::<u64>().ok()?.min(total - 1)
        };
        (start, end)
    };
    (start <= end && start < total).then_some((start, end))
}
