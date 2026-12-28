// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Pure-Rust read-only ISO-9660 (with Joliet) + UDF 1.02–2.60 [`Vfs`] adapter.
//!
//! Mounts any `.iso` disc image (Blu-ray BD-ROM, DVD-Video, or data ISO) located on any
//! [`Vfs`] backend (Local, SMB, WebDAV, OpenList, NFS, SFTP) using strictly [`Vfs::stat`] and
//! [`Vfs::read_range`] — zero full-ISO downloads, zero external C/GPL libraries, and zero-copy
//! range translation directly to the backing `Vfs::read_range` for contiguous file extents.
//!
//! Supported disc formats:
//! - **UDF 1.02 / 2.01 / 2.50 / 2.60 (ECMA-167)**: Anchor Volume Descriptor Pointer (sector
//!   256 / `N-256` / `N-1` / 512), Volume Descriptor Sequence (Partition Descriptor, Logical
//!   Volume Descriptor, Volume Descriptor Pointer chaining, Type 1 Physical and Type 2
//!   `*UDF Metadata Partition` / `*UDF Sparable Partition` maps with mirror fallback), File Set
//!   Descriptor, File Entry (tag 261) & Extended File Entry (tag 266), Short / Long / Extended
//!   Allocation Descriptors (including multi-extent files, Allocation Extent Descriptor tag 258
//!   chaining, sparse extents, and inline ICB data), File Identifier Descriptors (tag 257), and
//!   OSTA CS0 compressed Unicode (8-bit Latin-1 & 16-bit UTF-16BE) filename decoding.
//! - **ISO-9660 + Joliet fallback (ECMA-119)**: Primary Volume Descriptor (sector 16), Joliet
//!   Supplementary Volume Descriptor (UCS-2 Level 1/2/3), directory records, multi-extent file
//!   reassembly, and `;1` version suffix stripping.

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::{Bytes, BytesMut};
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::ops::Range;
use std::sync::{Arc, Mutex};

/// Standard optical disc physical sector size (2048 bytes).
pub const ISO_SECTOR_SIZE: u64 = 2048;

/// Maximum cached metadata sectors in memory (128 * 2 KiB = 256 KiB).
const SECTOR_CACHE_CAP: usize = 128;
/// Maximum cached directory listings in memory.
const DIR_CACHE_CAP: usize = 256;
/// Maximum cached resolved UDF File Entries in memory.
const FE_CACHE_CAP: usize = 512;
/// Maximum bytes read for any single directory or metadata stream (16 MiB).
const MAX_METADATA_BYTES: u64 = 16 * 1024 * 1024;
/// Maximum bytes allocated for a single `read_range` call spanning multiple extents (64 MiB).
const MAX_MULTI_EXTENT_READ_BYTES: u64 = 64 * 1024 * 1024;
/// Maximum extents permitted for a single file (guards against malformed/cyclic descriptors).
const MAX_EXTENTS_PER_FILE: usize = 65_536;
/// Maximum directory entries parsed per directory.
const MAX_DIR_ENTRIES: usize = 65_536;
/// Maximum Allocation Extent Descriptor (AED tag 258) chain hops.
const MAX_AED_CHAIN_HOPS: usize = 1024;
/// Maximum sectors scanned in a UDF Volume Descriptor Sequence.
const MAX_VDS_SECTORS: usize = 64;
/// Maximum Volume Descriptor Pointer (tag 3) hops.
const MAX_VDP_HOPS: usize = 4;
/// Maximum sectors scanned for ISO-9660 Volume Descriptors.
const MAX_ISO_VD_SECTORS: usize = 64;
/// Maximum directory traversal depth.
const MAX_PATH_DEPTH: usize = 64;
/// Maximum LVD partition map table size (64 KiB).
const MAX_LVD_MAP_TABLE_BYTES: usize = 64 * 1024;

// UDF Descriptor Tag IDs (ECMA-167).
const TAG_AVDP: u16 = 2;
const TAG_VDP: u16 = 3;
const TAG_PARTITION_DESC: u16 = 5;
const TAG_LOGICAL_VOL_DESC: u16 = 6;
const TAG_TERMINATING_DESC: u16 = 8;
const TAG_FILE_SET_DESC: u16 = 256;
const TAG_FILE_ID_DESC: u16 = 257;
const TAG_ALLOC_EXTENT_DESC: u16 = 258;
const TAG_FILE_ENTRY: u16 = 261;
const TAG_EXTENDED_FILE_ENTRY: u16 = 266;

// UDF ICB file types.
const UDF_FILE_TYPE_DIR: u8 = 4;
const UDF_FILE_TYPE_FILE: u8 = 5;
const UDF_FILE_TYPE_SYMLINK: u8 = 12;

/// Filesystem format detected inside an ISO disc image.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IsoFilesystemKind {
    /// OSTA UDF (1.02 / 2.01 / 2.50 / 2.60) — standard for Blu-ray BD-ROM and DVD-Video.
    Udf,
    /// ISO-9660 with Joliet UCS-2 (UTF-16BE) extension.
    Iso9660Joliet,
    /// Standard ISO-9660 (ECMA-119).
    Iso9660,
}

/// A single byte-level extent on the underlying `.iso` image (or sparse zero-fill when `None`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct ByteExtent {
    /// Physical byte offset in the `.iso` file, or `None` for an unrecorded/sparse zero extent.
    disc_offset: Option<u64>,
    /// Length of this extent in bytes.
    length: u64,
}

/// Backing storage for an ISO/UDF file's payload.
#[derive(Debug, Clone)]
enum FileData {
    /// Inline payload embedded directly inside a UDF File Entry / Extended File Entry.
    Inline(Bytes),
    /// One or more byte extents on the disc image.
    Extents(Arc<[ByteExtent]>),
}

/// Bounded LRU cache helper.
struct LruCache<K, V> {
    cap: usize,
    map: HashMap<K, V>,
    order: VecDeque<K>,
}

impl<K: Eq + std::hash::Hash + Clone, V: Clone> LruCache<K, V> {
    fn new(cap: usize) -> Self {
        Self {
            cap: cap.max(1),
            map: HashMap::new(),
            order: VecDeque::new(),
        }
    }

    fn get(&mut self, key: &K) -> Option<V> {
        let val = self.map.get(key).cloned()?;
        if let Some(pos) = self.order.iter().position(|k| k == key) {
            self.order.remove(pos);
        }
        self.order.push_back(key.clone());
        Some(val)
    }

    fn insert(&mut self, key: K, val: V) {
        if self.map.contains_key(&key) {
            if let Some(pos) = self.order.iter().position(|k| k == &key) {
                self.order.remove(pos);
            }
        } else {
            while self.map.len() >= self.cap {
                if let Some(oldest) = self.order.pop_front() {
                    self.map.remove(&oldest);
                } else {
                    break;
                }
            }
        }
        self.map.insert(key.clone(), val);
        self.order.push_back(key);
    }
}

/// Low-level bounded-cache reader over an underlying `.iso` file on any [`Vfs`].
struct IsoReader {
    backing: Arc<dyn Vfs>,
    iso_path: VfsPath,
    iso_size: u64,
    sector_cache: Mutex<LruCache<u64, Bytes>>,
}

impl IsoReader {
    fn new(backing: Arc<dyn Vfs>, iso_path: VfsPath, iso_size: u64) -> Self {
        Self {
            backing,
            iso_path,
            iso_size,
            sector_cache: Mutex::new(LruCache::new(SECTOR_CACHE_CAP)),
        }
    }

    /// Reads one 2048-byte physical sector using the bounded metadata LRU cache.
    async fn read_sector(&self, sector: u64) -> Result<Bytes> {
        if let Ok(mut cache) = self.sector_cache.lock() {
            if let Some(hit) = cache.get(&sector) {
                return Ok(hit);
            }
        }
        let start = sector
            .checked_mul(ISO_SECTOR_SIZE)
            .ok_or_else(|| decode_err("iso sector offset overflow"))?;
        let end = start
            .checked_add(ISO_SECTOR_SIZE)
            .ok_or_else(|| decode_err("iso sector end overflow"))?;
        if end > self.iso_size {
            return Err(decode_err(format!(
                "iso sector {sector} out of bounds (iso_size={})",
                self.iso_size
            )));
        }
        let data = self.backing.read_range(&self.iso_path, start..end).await?;
        if (data.len() as u64) < ISO_SECTOR_SIZE {
            return Err(decode_err(format!(
                "short read for iso sector {sector}: got {} bytes",
                data.len()
            )));
        }
        if let Ok(mut cache) = self.sector_cache.lock() {
            cache.insert(sector, data.clone());
        }
        Ok(data)
    }

    /// Reads exact metadata bytes at `[offset..offset+len)` (bounded by `MAX_METADATA_BYTES`).
    async fn read_metadata_raw(&self, offset: u64, len: u64) -> Result<Bytes> {
        if len == 0 {
            return Ok(Bytes::new());
        }
        if len > MAX_METADATA_BYTES {
            return Err(decode_err(format!(
                "iso metadata read of {len} bytes exceeds limit ({MAX_METADATA_BYTES})"
            )));
        }
        let end = offset
            .checked_add(len)
            .ok_or_else(|| decode_err("iso metadata offset overflow"))?;
        if end > self.iso_size {
            return Err(decode_err(format!(
                "iso metadata read {offset}..{end} exceeds iso size {}",
                self.iso_size
            )));
        }
        // Serve single-sector-aligned or intra-sector reads through the sector cache.
        let first_sector = offset / ISO_SECTOR_SIZE;
        let last_sector = (end - 1) / ISO_SECTOR_SIZE;
        if first_sector == last_sector {
            let sec = self.read_sector(first_sector).await?;
            let local_start = (offset - first_sector * ISO_SECTOR_SIZE) as usize;
            let local_end = local_start
                .checked_add(len as usize)
                .ok_or_else(|| decode_err("iso sector slice overflow"))?;
            if local_end > sec.len() {
                return Err(decode_err("iso sector slice out of bounds"));
            }
            return Ok(sec.slice(local_start..local_end));
        }
        let data = self.backing.read_range(&self.iso_path, offset..end).await?;
        if (data.len() as u64) < len {
            return Err(decode_err(format!(
                "short metadata read at {offset}: expected {len} bytes, got {}",
                data.len()
            )));
        }
        Ok(data.slice(0..len as usize))
    }

    /// Reads an extent list for metadata (directories, descriptors), bounded by `MAX_METADATA_BYTES`.
    async fn read_metadata_extents(&self, extents: &[ByteExtent], total_len: u64) -> Result<Bytes> {
        if total_len == 0 {
            return Ok(Bytes::new());
        }
        if total_len > MAX_METADATA_BYTES {
            return Err(decode_err(format!(
                "iso metadata stream of {total_len} bytes exceeds limit ({MAX_METADATA_BYTES})"
            )));
        }
        // Fast path: single physical extent
        if extents.len() == 1 {
            if let Some(off) = extents[0].disc_offset {
                let take = extents[0].length.min(total_len);
                return self.read_metadata_raw(off, take).await;
            }
        }
        let target_usize = usize::try_from(total_len)
            .map_err(|_| decode_err("iso metadata stream length overflows usize"))?;
        let mut out = BytesMut::with_capacity(target_usize);
        let mut remaining = total_len;
        for ext in extents {
            if remaining == 0 {
                break;
            }
            let take = ext.length.min(remaining);
            if take == 0 {
                continue;
            }
            match ext.disc_offset {
                Some(off) => {
                    let chunk = self.read_metadata_raw(off, take).await?;
                    out.extend_from_slice(&chunk);
                }
                None => {
                    let zeros = usize::try_from(take)
                        .map_err(|_| decode_err("sparse metadata extent overflows usize"))?;
                    out.resize(out.len() + zeros, 0);
                }
            }
            remaining -= take;
        }
        Ok(out.freeze())
    }

    /// Zero-copy range translation for file payload reads across single or multiple extents.
    async fn read_file_range(
        &self,
        data: &FileData,
        file_size: u64,
        range: Range<u64>,
    ) -> Result<Bytes> {
        if range.start >= file_size || range.start >= range.end {
            return Ok(Bytes::new());
        }
        let req_start = range.start;
        let req_end = range.end.min(file_size);
        let req_len = req_end - req_start;

        match data {
            FileData::Inline(bytes) => {
                let s = usize::try_from(req_start)
                    .unwrap_or(bytes.len())
                    .min(bytes.len());
                let e = usize::try_from(req_end)
                    .unwrap_or(bytes.len())
                    .min(bytes.len());
                if s >= e {
                    return Ok(Bytes::new());
                }
                Ok(bytes.slice(s..e))
            }
            FileData::Extents(extents) => {
                let mut slices: Vec<(Option<u64>, u64)> = Vec::new();
                let mut logical_pos = 0u64;
                for ext in extents.iter() {
                    let ext_end = logical_pos
                        .checked_add(ext.length)
                        .ok_or_else(|| decode_err("file extent logical offset overflow"))?;
                    if ext_end <= req_start {
                        logical_pos = ext_end;
                        continue;
                    }
                    if logical_pos >= req_end {
                        break;
                    }
                    let ov_start = req_start.max(logical_pos);
                    let ov_end = req_end.min(ext_end);
                    let ov_len = ov_end - ov_start;
                    let delta = ov_start - logical_pos;
                    let phys = match ext.disc_offset {
                        Some(base) => {
                            let phys_start = base.checked_add(delta).ok_or_else(|| {
                                decode_err("file extent physical offset overflow")
                            })?;
                            let phys_end = phys_start
                                .checked_add(ov_len)
                                .ok_or_else(|| decode_err("file extent physical end overflow"))?;
                            if phys_end > self.iso_size {
                                return Err(decode_err(format!(
                                    "file extent {phys_start}..{phys_end} exceeds iso size {}",
                                    self.iso_size
                                )));
                            }
                            Some(phys_start)
                        }
                        None => None,
                    };
                    slices.push((phys, ov_len));
                    logical_pos = ext_end;
                }

                // Zero-copy fast path: single contiguous physical slice -> direct Vfs::read_range.
                if slices.len() == 1 {
                    if let (Some(phys_start), len) = slices[0] {
                        let phys_end = phys_start
                            .checked_add(len)
                            .ok_or_else(|| decode_err("physical read end overflow"))?;
                        return self
                            .backing
                            .read_range(&self.iso_path, phys_start..phys_end)
                            .await;
                    }
                }

                if req_len > MAX_MULTI_EXTENT_READ_BYTES {
                    return Err(FiraError::invalid(format!(
                        "multi-extent ISO read of {req_len} bytes exceeds per-call limit ({MAX_MULTI_EXTENT_READ_BYTES})"
                    )));
                }
                let cap = usize::try_from(req_len)
                    .map_err(|_| decode_err("multi-extent read length overflows usize"))?;
                let mut out = BytesMut::with_capacity(cap);
                for (phys, len) in slices {
                    match phys {
                        Some(phys_start) => {
                            let phys_end = phys_start
                                .checked_add(len)
                                .ok_or_else(|| decode_err("physical read end overflow"))?;
                            let chunk = self
                                .backing
                                .read_range(&self.iso_path, phys_start..phys_end)
                                .await?;
                            let got = chunk.len() as u64;
                            out.extend_from_slice(&chunk);
                            if got < len {
                                break;
                            }
                        }
                        None => {
                            let zeros = usize::try_from(len)
                                .map_err(|_| decode_err("sparse read length overflows usize"))?;
                            out.resize(out.len() + zeros, 0);
                        }
                    }
                }
                Ok(out.freeze())
            }
        }
    }
}

// ===========================================================================
// UDF 1.02 - 2.60 (ECMA-167) implementation
// ===========================================================================

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
struct UdfLongAd {
    /// Raw 32-bit length (top 2 bits = extent type, low 30 bits = byte length).
    raw_len: u32,
    lbn: u32,
    part_ref: u16,
}

impl UdfLongAd {
    fn byte_len(self) -> u32 {
        self.raw_len & 0x3FFF_FFFF
    }
}

#[derive(Debug, Clone, Copy)]
struct UdfPartition {
    start_sector: u32,
    length_sectors: u32,
}

#[derive(Debug, Clone)]
enum UdfPartitionMap {
    Physical {
        partition_number: u16,
    },
    Metadata {
        extents: Arc<[ByteExtent]>,
        size: u64,
    },
    Unsupported,
}

#[derive(Debug, Clone)]
enum RawPartitionMap {
    Physical {
        partition_number: u16,
    },
    Metadata {
        partition_number: u16,
        metadata_file_lbn: u32,
        metadata_mirror_lbn: u32,
    },
    Unsupported,
}

#[derive(Debug, Clone)]
struct UdfFileEntry {
    kind: EntryKind,
    size: u64,
    mtime_ms: i64,
    data: FileData,
}

#[derive(Debug, Clone)]
struct UdfFidEntry {
    name: String,
    is_dir: bool,
    icb: UdfLongAd,
}

struct UdfVolume {
    logical_block_size: u64,
    partitions: BTreeMap<u16, UdfPartition>,
    partition_maps: Vec<UdfPartitionMap>,
    root_icb: UdfLongAd,
    volume_label: Option<String>,
    /// Cached FID listings keyed by normalized directory path (lowercase key).
    fid_cache: Mutex<LruCache<String, Arc<Vec<UdfFidEntry>>>>,
    /// Cached parsed File Entries keyed by `(part_ref, lbn)`.
    fe_cache: Mutex<LruCache<(u16, u32), UdfFileEntry>>,
}

impl UdfVolume {
    async fn probe(reader: &IsoReader) -> Result<Self> {
        let total_sectors = reader.iso_size / ISO_SECTOR_SIZE;
        if total_sectors < 17 {
            return Err(decode_err("iso image too small for UDF"));
        }

        // Probe standard AVDP locations: sector 256, N-256, N-1, 512.
        let mut candidates = Vec::with_capacity(4);
        if total_sectors > 256 {
            candidates.push(256);
        }
        if total_sectors > 512 {
            candidates.push(total_sectors - 256);
        }
        if total_sectors > 0 {
            let last = total_sectors - 1;
            if !candidates.contains(&last) {
                candidates.push(last);
            }
        }
        if total_sectors > 512 && !candidates.contains(&512) {
            candidates.push(512);
        }

        let mut avdp = None;
        for sec_idx in candidates {
            if let Ok(sec) = reader.read_sector(sec_idx).await {
                if validate_udf_tag(&sec, TAG_AVDP) {
                    let main_len = read_u32_le(&sec, 16)?;
                    let main_loc = read_u32_le(&sec, 20)?;
                    let res_len = read_u32_le(&sec, 24)?;
                    let res_loc = read_u32_le(&sec, 28)?;
                    avdp = Some(((main_loc, main_len), (res_loc, res_len)));
                    break;
                }
            }
        }

        let Some((main_vds, reserve_vds)) = avdp else {
            return Err(decode_err("no valid UDF AVDP found"));
        };

        let parsed_vds = match parse_udf_vds(reader, main_vds.0, main_vds.1).await {
            Ok(vds) => vds,
            Err(_) if reserve_vds.1 > 0 => {
                parse_udf_vds(reader, reserve_vds.0, reserve_vds.1).await?
            }
            Err(e) => return Err(e),
        };

        // Resolve Type 2 Metadata Partition Maps using their Metadata File (or Mirror) FE/EFE.
        let raw_maps_snapshot = parsed_vds.raw_maps.clone();
        let mut resolved_maps = Vec::with_capacity(parsed_vds.raw_maps.len());
        for raw_map in parsed_vds.raw_maps {
            match raw_map {
                RawPartitionMap::Physical { partition_number } => {
                    resolved_maps.push(UdfPartitionMap::Physical { partition_number });
                }
                RawPartitionMap::Metadata {
                    partition_number,
                    metadata_file_lbn,
                    metadata_mirror_lbn,
                } => {
                    let primary = load_metadata_partition_extents(
                        reader,
                        &parsed_vds.partitions,
                        &raw_maps_snapshot,
                        parsed_vds.logical_block_size,
                        partition_number,
                        metadata_file_lbn,
                    )
                    .await;
                    let (extents, size) = match primary {
                        Ok(res) => res,
                        Err(primary_err)
                            if metadata_mirror_lbn != u32::MAX
                                && metadata_mirror_lbn != metadata_file_lbn =>
                        {
                            load_metadata_partition_extents(
                                reader,
                                &parsed_vds.partitions,
                                &raw_maps_snapshot,
                                parsed_vds.logical_block_size,
                                partition_number,
                                metadata_mirror_lbn,
                            )
                            .await
                            .map_err(|_| primary_err)?
                        }
                        Err(err) => return Err(err),
                    };
                    resolved_maps.push(UdfPartitionMap::Metadata { extents, size });
                }
                RawPartitionMap::Unsupported => {
                    resolved_maps.push(UdfPartitionMap::Unsupported);
                }
            }
        }

        let mut volume = Self {
            logical_block_size: parsed_vds.logical_block_size,
            partitions: parsed_vds.partitions,
            partition_maps: resolved_maps,
            root_icb: UdfLongAd {
                raw_len: 0,
                lbn: 0,
                part_ref: 0,
            },
            volume_label: parsed_vds.volume_label,
            fid_cache: Mutex::new(LruCache::new(DIR_CACHE_CAP)),
            fe_cache: Mutex::new(LruCache::new(FE_CACHE_CAP)),
        };

        // Read File Set Descriptor (tag 256) located by LVD logical_volume_contents_use.
        let fsd_bytes = volume
            .read_udf_block(reader, parsed_vds.fsd_ad.part_ref, parsed_vds.fsd_ad.lbn)
            .await?;
        if !validate_udf_tag(&fsd_bytes, TAG_FILE_SET_DESC) || fsd_bytes.len() < 416 {
            return Err(decode_err("invalid UDF File Set Descriptor (tag 256)"));
        }
        let root_icb = parse_long_ad(&fsd_bytes, 400)?;
        if root_icb.byte_len() == 0 {
            return Err(decode_err("UDF root directory ICB has zero length"));
        }
        volume.root_icb = root_icb;

        // Verify root directory FE/EFE is valid.
        let root_fe = volume.read_file_entry(reader, root_icb).await?;
        if root_fe.kind != EntryKind::Dir {
            return Err(decode_err("UDF root ICB is not a directory"));
        }

        Ok(volume)
    }

    /// Maps `(part_ref, lbn, byte_len)` to physical disc [`ByteExtent`]s.
    fn resolve_extent(
        &self,
        part_ref: u16,
        lbn: u32,
        byte_len: u64,
        iso_size: u64,
    ) -> Result<Vec<ByteExtent>> {
        if byte_len == 0 {
            return Ok(Vec::new());
        }
        let map = self.partition_maps.get(part_ref as usize).ok_or_else(|| {
            decode_err(format!("UDF partition reference {part_ref} out of bounds"))
        })?;
        match map {
            UdfPartitionMap::Physical { partition_number } => {
                let off = resolve_physical_partition_offset(
                    &self.partitions,
                    self.logical_block_size,
                    *partition_number,
                    lbn,
                    byte_len,
                    iso_size,
                )?;
                Ok(vec![ByteExtent {
                    disc_offset: Some(off),
                    length: byte_len,
                }])
            }
            UdfPartitionMap::Metadata { extents, size } => {
                let virt_start = (lbn as u64)
                    .checked_mul(self.logical_block_size)
                    .ok_or_else(|| decode_err("UDF metadata logical offset overflow"))?;
                let virt_end = virt_start
                    .checked_add(byte_len)
                    .ok_or_else(|| decode_err("UDF metadata logical end overflow"))?;
                if virt_end > *size {
                    return Err(decode_err(format!(
                        "UDF metadata extent {virt_start}..{virt_end} exceeds metadata file size {size}"
                    )));
                }
                slice_byte_extents(extents, virt_start, virt_end)
            }
            UdfPartitionMap::Unsupported => Err(decode_err(format!(
                "unsupported UDF partition map type at index {part_ref}"
            ))),
        }
    }

    async fn read_udf_block(&self, reader: &IsoReader, part_ref: u16, lbn: u32) -> Result<Bytes> {
        let exts = self.resolve_extent(part_ref, lbn, self.logical_block_size, reader.iso_size)?;
        reader
            .read_metadata_extents(&exts, self.logical_block_size)
            .await
    }

    async fn read_file_entry(&self, reader: &IsoReader, icb: UdfLongAd) -> Result<UdfFileEntry> {
        let key = (icb.part_ref, icb.lbn);
        if let Ok(mut cache) = self.fe_cache.lock() {
            if let Some(hit) = cache.get(&key) {
                return Ok(hit);
            }
        }
        let block = self.read_udf_block(reader, icb.part_ref, icb.lbn).await?;
        let entry = self
            .parse_file_entry_block(reader, &block, icb.part_ref)
            .await?;
        if let Ok(mut cache) = self.fe_cache.lock() {
            cache.insert(key, entry.clone());
        }
        Ok(entry)
    }

    async fn parse_file_entry_block(
        &self,
        reader: &IsoReader,
        block: &[u8],
        icb_part_ref: u16,
    ) -> Result<UdfFileEntry> {
        let tag_id = read_u16_le(block, 0)?;
        let (base_header_len, mtime_off, l_ea_off, l_ad_off) = match tag_id {
            TAG_FILE_ENTRY if validate_udf_tag(block, TAG_FILE_ENTRY) => {
                (176usize, 88usize, 168usize, 172usize)
            }
            TAG_EXTENDED_FILE_ENTRY if validate_udf_tag(block, TAG_EXTENDED_FILE_ENTRY) => {
                (216usize, 96usize, 208usize, 212usize)
            }
            _ => {
                return Err(decode_err(format!(
                    "expected UDF FE (261) or EFE (266), got tag {tag_id}"
                )));
            }
        };
        if block.len() < base_header_len {
            return Err(decode_err("truncated UDF File Entry"));
        }

        let file_type = block[27];
        let kind = match file_type {
            UDF_FILE_TYPE_DIR => EntryKind::Dir,
            UDF_FILE_TYPE_FILE => EntryKind::File,
            UDF_FILE_TYPE_SYMLINK => EntryKind::Other,
            _ => EntryKind::Other,
        };
        let flags = read_u16_le(block, 34)?;
        let ad_type = flags & 0x07;
        let info_len = read_u64_le(block, 56)?;
        let mtime_ms = parse_udf_timestamp(block, mtime_off);
        let l_ea = read_u32_le(block, l_ea_off)? as usize;
        let l_ad = read_u32_le(block, l_ad_off)? as usize;

        let ad_start = base_header_len
            .checked_add(l_ea)
            .ok_or_else(|| decode_err("UDF FE allocation descriptor start overflow"))?;
        let ad_end = ad_start
            .checked_add(l_ad)
            .ok_or_else(|| decode_err("UDF FE allocation descriptor end overflow"))?;
        if ad_end > block.len() {
            return Err(decode_err(
                "UDF FE allocation descriptors exceed block size",
            ));
        }
        let ad_slice = &block[ad_start..ad_end];

        let data = match ad_type {
            3 => {
                let take = usize::try_from(info_len)
                    .unwrap_or(ad_slice.len())
                    .min(ad_slice.len());
                FileData::Inline(Bytes::copy_from_slice(&ad_slice[..take]))
            }
            0..=2 => {
                let extents = self
                    .collect_allocation_descriptors(
                        reader,
                        ad_type,
                        ad_slice,
                        icb_part_ref,
                        info_len,
                    )
                    .await?;
                FileData::Extents(Arc::from(extents))
            }
            other => {
                return Err(decode_err(format!(
                    "unsupported UDF allocation descriptor type {other}"
                )));
            }
        };

        Ok(UdfFileEntry {
            kind,
            size: if kind == EntryKind::File { info_len } else { 0 },
            mtime_ms,
            data,
        })
    }

    async fn collect_allocation_descriptors(
        &self,
        reader: &IsoReader,
        ad_type: u16,
        initial_ad_bytes: &[u8],
        default_part_ref: u16,
        info_len: u64,
    ) -> Result<Vec<ByteExtent>> {
        let mut extents = Vec::new();
        let mut collected_bytes = 0u64;
        let mut current_buf = initial_ad_bytes.to_vec();
        let mut current_part_ref = default_part_ref;
        let mut visited_aeds: HashSet<(u16, u32)> = HashSet::new();

        for _hop in 0..=MAX_AED_CHAIN_HOPS {
            let step = match ad_type {
                0 => 8usize,
                1 => 16usize,
                2 => 20usize,
                _ => return Err(decode_err("invalid UDF AD type")),
            };
            let mut cursor = 0usize;
            let mut next_aed: Option<(u16, u32, u32)> = None;

            while cursor
                .checked_add(step)
                .is_some_and(|end| end <= current_buf.len())
            {
                let (raw_len, lbn, part_ref, recorded_override) = match ad_type {
                    0 => {
                        let raw_len = read_u32_le(&current_buf, cursor)?;
                        let pos = read_u32_le(&current_buf, cursor + 4)?;
                        (raw_len, pos, current_part_ref, None)
                    }
                    1 => {
                        let ad = parse_long_ad(&current_buf, cursor)?;
                        (ad.raw_len, ad.lbn, ad.part_ref, None)
                    }
                    2 => {
                        let raw_ext_len = read_u32_le(&current_buf, cursor)?;
                        let rec_len = read_u32_le(&current_buf, cursor + 4)?;
                        let info_ext_len = read_u32_le(&current_buf, cursor + 8)?;
                        let lbn = read_u32_le(&current_buf, cursor + 12)?;
                        let part_ref = read_u16_le(&current_buf, cursor + 16)?;
                        let effective = if info_ext_len > 0 {
                            info_ext_len & 0x3FFF_FFFF
                        } else if rec_len > 0 {
                            rec_len & 0x3FFF_FFFF
                        } else {
                            raw_ext_len & 0x3FFF_FFFF
                        };
                        (raw_ext_len, lbn, part_ref, Some(effective))
                    }
                    _ => break,
                };
                cursor += step;

                let ext_type = (raw_len >> 30) as u8;
                let byte_len = u64::from(recorded_override.unwrap_or(raw_len & 0x3FFF_FFFF));
                if byte_len == 0 {
                    continue;
                }

                if ext_type == 3 {
                    // Chained Allocation Extent Descriptor (tag 258).
                    next_aed = Some((part_ref, lbn, raw_len & 0x3FFF_FFFF));
                    break;
                }

                // Clamp extent length so total mapped bytes never exceed `info_len` (when info_len > 0).
                let remaining = info_len.saturating_sub(collected_bytes);
                if info_len > 0 && remaining == 0 {
                    return Ok(extents);
                }
                let take = if info_len > 0 {
                    byte_len.min(remaining)
                } else {
                    byte_len
                };
                if take == 0 {
                    continue;
                }

                match ext_type {
                    0 => {
                        let resolved = self.resolve_extent(part_ref, lbn, take, reader.iso_size)?;
                        for r in resolved {
                            if extents.len() >= MAX_EXTENTS_PER_FILE {
                                return Err(decode_err(
                                    "UDF file exceeds maximum supported extent count",
                                ));
                            }
                            extents.push(r);
                        }
                    }
                    1 | 2 => {
                        if extents.len() >= MAX_EXTENTS_PER_FILE {
                            return Err(decode_err(
                                "UDF file exceeds maximum supported extent count",
                            ));
                        }
                        extents.push(ByteExtent {
                            disc_offset: None,
                            length: take,
                        });
                    }
                    _ => {}
                }
                collected_bytes = collected_bytes
                    .checked_add(take)
                    .ok_or_else(|| decode_err("UDF file total extent length overflow"))?;
            }

            let Some((aed_part, aed_lbn, aed_len)) = next_aed else {
                break;
            };
            if !visited_aeds.insert((aed_part, aed_lbn)) {
                return Err(decode_err("cycle detected in UDF AED chain"));
            }
            let read_len = u64::from(aed_len).max(self.logical_block_size);
            if read_len > MAX_METADATA_BYTES {
                return Err(decode_err("UDF AED extent exceeds metadata limit"));
            }
            let aed_extents = self.resolve_extent(aed_part, aed_lbn, read_len, reader.iso_size)?;
            let aed_bytes = reader.read_metadata_extents(&aed_extents, read_len).await?;
            if aed_bytes.len() < 24 || !validate_udf_tag(&aed_bytes, TAG_ALLOC_EXTENT_DESC) {
                return Err(decode_err(
                    "invalid UDF Allocation Extent Descriptor (tag 258)",
                ));
            }
            let next_l_ad = read_u32_le(&aed_bytes, 20)? as usize;
            let end = 24usize
                .checked_add(next_l_ad)
                .ok_or_else(|| decode_err("UDF AED length overflow"))?;
            if end > aed_bytes.len() {
                return Err(decode_err("UDF AED descriptors exceed block length"));
            }
            current_buf = aed_bytes[24..end].to_vec();
            current_part_ref = aed_part;
        }

        Ok(extents)
    }

    async fn read_dir_fids(
        &self,
        reader: &IsoReader,
        cache_key: &str,
        dir_icb: UdfLongAd,
    ) -> Result<Arc<Vec<UdfFidEntry>>> {
        if let Ok(mut cache) = self.fid_cache.lock() {
            if let Some(hit) = cache.get(&cache_key.to_string()) {
                return Ok(hit);
            }
        }
        let fe = self.read_file_entry(reader, dir_icb).await?;
        if fe.kind != EntryKind::Dir {
            return Err(FiraError::invalid("path is not a directory"));
        }
        let dir_bytes = match &fe.data {
            FileData::Inline(b) => b.clone(),
            FileData::Extents(exts) => {
                // Note: for directories, `fe.size` was normalized to 0 in UdfFileEntry,
                // so sum extent lengths bounded by MAX_METADATA_BYTES.
                let mut total = 0u64;
                for ext in exts.iter() {
                    total = total.saturating_add(ext.length);
                }
                reader.read_metadata_extents(exts, total).await?
            }
        };

        let fids = Arc::new(parse_udf_fids(&dir_bytes)?);
        if let Ok(mut cache) = self.fid_cache.lock() {
            cache.insert(cache_key.to_string(), fids.clone());
        }
        Ok(fids)
    }

    async fn resolve_icb(&self, reader: &IsoReader, path: &VfsPath) -> Result<UdfLongAd> {
        if path.is_root() {
            return Ok(self.root_icb);
        }
        let parts: Vec<&str> = path.as_str().split('/').filter(|s| !s.is_empty()).collect();
        if parts.len() > MAX_PATH_DEPTH {
            return Err(FiraError::invalid(
                "ISO path exceeds maximum directory depth",
            ));
        }

        let mut cur_icb = self.root_icb;
        let mut cur_key = String::new();
        for (idx, part) in parts.iter().enumerate() {
            let fids = self.read_dir_fids(reader, &cur_key, cur_icb).await?;
            // Exact match first, then ASCII case-insensitive fallback (for ISO/BDMV/DVD compatibility).
            let matched = fids
                .iter()
                .find(|f| f.name == *part)
                .or_else(|| fids.iter().find(|f| f.name.eq_ignore_ascii_case(part)))
                .ok_or_else(|| {
                    FiraError::not_found(format!("path not found in UDF ISO: {}", path.as_str()))
                })?;

            let is_last = idx + 1 == parts.len();
            if !is_last && !matched.is_dir {
                return Err(FiraError::not_found(format!(
                    "parent component '{}' is not a directory in UDF ISO",
                    part
                )));
            }
            cur_icb = matched.icb;
            if !cur_key.is_empty() {
                cur_key.push('/');
            }
            cur_key.push_str(&matched.name.to_ascii_lowercase());
        }
        Ok(cur_icb)
    }

    async fn list_dir(&self, reader: &IsoReader, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let dir_icb = self.resolve_icb(reader, dir).await?;
        let key = dir.as_str().to_ascii_lowercase();
        let fids = self.read_dir_fids(reader, &key, dir_icb).await?;
        let mut out = Vec::with_capacity(fids.len());
        for fid in fids.iter() {
            let child_path = dir.join(&fid.name);
            let meta = match self.read_file_entry(reader, fid.icb).await {
                Ok(fe) => FileMeta {
                    kind: fe.kind,
                    size: fe.size,
                    mtime_ms: fe.mtime_ms,
                },
                Err(_) => FileMeta {
                    kind: if fid.is_dir {
                        EntryKind::Dir
                    } else {
                        EntryKind::File
                    },
                    size: 0,
                    mtime_ms: 0,
                },
            };
            out.push(DirEntry {
                path: child_path,
                meta,
            });
        }
        Ok(out)
    }

    async fn stat(&self, reader: &IsoReader, path: &VfsPath) -> Result<FileMeta> {
        let icb = self.resolve_icb(reader, path).await?;
        let fe = self.read_file_entry(reader, icb).await?;
        Ok(FileMeta {
            kind: fe.kind,
            size: fe.size,
            mtime_ms: fe.mtime_ms,
        })
    }

    async fn read_range(
        &self,
        reader: &IsoReader,
        path: &VfsPath,
        range: Range<u64>,
    ) -> Result<Bytes> {
        let icb = self.resolve_icb(reader, path).await?;
        let fe = self.read_file_entry(reader, icb).await?;
        if fe.kind != EntryKind::File {
            return Err(FiraError::invalid(
                "cannot read_range on a directory in ISO",
            ));
        }
        reader.read_file_range(&fe.data, fe.size, range).await
    }
}

struct ParsedUdfVds {
    logical_block_size: u64,
    partitions: BTreeMap<u16, UdfPartition>,
    raw_maps: Vec<RawPartitionMap>,
    fsd_ad: UdfLongAd,
    volume_label: Option<String>,
}

async fn parse_udf_vds(reader: &IsoReader, start_loc: u32, byte_len: u32) -> Result<ParsedUdfVds> {
    let mut partitions: BTreeMap<u16, UdfPartition> = BTreeMap::new();
    let mut logical_block_size: Option<u64> = None;
    let mut raw_maps: Vec<RawPartitionMap> = Vec::new();
    let mut fsd_ad: Option<UdfLongAd> = None;
    let mut volume_label: Option<String> = None;

    let mut cur_loc = start_loc;
    let mut cur_len = byte_len;

    for _hop in 0..=MAX_VDP_HOPS {
        let sector_count = (u64::from(cur_len).saturating_add(ISO_SECTOR_SIZE - 1)
            / ISO_SECTOR_SIZE)
            .min(MAX_VDS_SECTORS as u64);
        let mut next_vdp: Option<(u32, u32)> = None;

        for idx in 0..sector_count {
            let sec_num = u64::from(cur_loc)
                .checked_add(idx)
                .ok_or_else(|| decode_err("UDF VDS sector overflow"))?;
            let sec = match reader.read_sector(sec_num).await {
                Ok(s) => s,
                Err(_) => break,
            };
            if sec.len() < 16 {
                break;
            }
            let tag_id = read_u16_le(&sec, 0)?;
            if !validate_udf_tag(&sec, tag_id) {
                continue;
            }
            match tag_id {
                TAG_TERMINATING_DESC => break,
                TAG_VDP => {
                    let next_len = read_u32_le(&sec, 16)?;
                    let next_loc = read_u32_le(&sec, 20)?;
                    if next_len > 0 {
                        next_vdp = Some((next_loc, next_len));
                    }
                    break;
                }
                TAG_PARTITION_DESC if sec.len() >= 196 => {
                    let part_num = read_u16_le(&sec, 22)?;
                    let part_start = read_u32_le(&sec, 188)?;
                    let part_len = read_u32_le(&sec, 192)?;
                    partitions.insert(
                        part_num,
                        UdfPartition {
                            start_sector: part_start,
                            length_sectors: part_len,
                        },
                    );
                }
                TAG_LOGICAL_VOL_DESC if sec.len() >= 440 => {
                    let block_size = u64::from(read_u32_le(&sec, 212)?);
                    if !is_valid_block_size(block_size) {
                        return Err(decode_err(format!(
                            "invalid UDF logical block size: {block_size}"
                        )));
                    }
                    logical_block_size = Some(block_size);
                    if volume_label.is_none() {
                        let lbl = decode_osta_dstring(&sec[84..212]);
                        if !lbl.trim().is_empty() {
                            volume_label = Some(lbl.trim().to_string());
                        }
                    }
                    fsd_ad = Some(parse_long_ad(&sec, 248)?);
                    let map_table_len = read_u32_le(&sec, 264)? as usize;
                    let num_maps = read_u32_le(&sec, 268)? as usize;
                    if map_table_len > MAX_LVD_MAP_TABLE_BYTES || num_maps > 64 {
                        return Err(decode_err(
                            "UDF LVD partition map table exceeds safe limits",
                        ));
                    }
                    let total_lvd_bytes = 440usize
                        .checked_add(map_table_len)
                        .ok_or_else(|| decode_err("UDF LVD length overflow"))?;
                    let lvd_buf = if total_lvd_bytes <= sec.len() {
                        sec.clone()
                    } else {
                        let base_off = sec_num
                            .checked_mul(ISO_SECTOR_SIZE)
                            .ok_or_else(|| decode_err("UDF LVD offset overflow"))?;
                        reader
                            .read_metadata_raw(base_off, total_lvd_bytes as u64)
                            .await?
                    };
                    raw_maps = parse_udf_partition_maps(&lvd_buf[440..total_lvd_bytes], num_maps)?;
                }
                _ => {}
            }
        }

        if let Some((next_loc, next_len)) = next_vdp {
            cur_loc = next_loc;
            cur_len = next_len;
        } else {
            break;
        }
    }

    let logical_block_size = logical_block_size
        .ok_or_else(|| decode_err("UDF VDS missing Logical Volume Descriptor"))?;
    let fsd_ad = fsd_ad.ok_or_else(|| decode_err("UDF LVD missing File Set Descriptor pointer"))?;
    if partitions.is_empty() || raw_maps.is_empty() {
        return Err(decode_err(
            "UDF VDS missing Partition Descriptor or Partition Maps",
        ));
    }

    Ok(ParsedUdfVds {
        logical_block_size,
        partitions,
        raw_maps,
        fsd_ad,
        volume_label,
    })
}

fn parse_udf_partition_maps(table: &[u8], expected_count: usize) -> Result<Vec<RawPartitionMap>> {
    let mut maps = Vec::with_capacity(expected_count.min(64));
    let mut pos = 0usize;
    while maps.len() < expected_count && pos + 2 <= table.len() {
        let map_type = table[pos];
        let map_len = table[pos + 1] as usize;
        if map_len < 2 {
            return Err(decode_err("UDF partition map has length < 2"));
        }
        let end = pos
            .checked_add(map_len)
            .ok_or_else(|| decode_err("UDF partition map offset overflow"))?;
        if end > table.len() {
            return Err(decode_err("UDF partition map truncated"));
        }
        let slice = &table[pos..end];
        match map_type {
            1 if slice.len() >= 6 => {
                let partition_number = read_u16_le(slice, 4)?;
                maps.push(RawPartitionMap::Physical { partition_number });
            }
            2 if slice.len() >= 64 => {
                let ident_raw = &slice[5..28];
                let ident = trim_trailing_zeros(ident_raw);
                let partition_number = read_u16_le(slice, 38)?;
                if ident == b"*UDF Metadata Partition" {
                    let metadata_file_lbn = read_u32_le(slice, 40)?;
                    let metadata_mirror_lbn = read_u32_le(slice, 44)?;
                    maps.push(RawPartitionMap::Metadata {
                        partition_number,
                        metadata_file_lbn,
                        metadata_mirror_lbn,
                    });
                } else if ident == b"*UDF Sparable Partition" || ident == b"*UDF Virtual Partition"
                {
                    maps.push(RawPartitionMap::Physical { partition_number });
                } else {
                    maps.push(RawPartitionMap::Unsupported);
                }
            }
            _ => maps.push(RawPartitionMap::Unsupported),
        }
        pos = end;
    }
    Ok(maps)
}

async fn load_metadata_partition_extents(
    reader: &IsoReader,
    partitions: &BTreeMap<u16, UdfPartition>,
    raw_maps: &[RawPartitionMap],
    logical_block_size: u64,
    partition_number: u16,
    metadata_file_lbn: u32,
) -> Result<(Arc<[ByteExtent]>, u64)> {
    let fe_off = resolve_physical_partition_offset(
        partitions,
        logical_block_size,
        partition_number,
        metadata_file_lbn,
        logical_block_size,
        reader.iso_size,
    )?;
    let block = reader.read_metadata_raw(fe_off, logical_block_size).await?;
    let tag_id = read_u16_le(&block, 0)?;
    let (base_header_len, l_ea_off, l_ad_off) = match tag_id {
        TAG_FILE_ENTRY if validate_udf_tag(&block, TAG_FILE_ENTRY) => {
            (176usize, 168usize, 172usize)
        }
        TAG_EXTENDED_FILE_ENTRY if validate_udf_tag(&block, TAG_EXTENDED_FILE_ENTRY) => {
            (216usize, 208usize, 212usize)
        }
        _ => {
            return Err(decode_err(format!(
                "invalid UDF Metadata File FE/EFE tag {tag_id}"
            )));
        }
    };
    if block.len() < base_header_len {
        return Err(decode_err("truncated UDF Metadata File FE/EFE"));
    }
    let flags = read_u16_le(&block, 34)?;
    let ad_type = flags & 0x07;
    let info_len = read_u64_le(&block, 56)?;
    let l_ea = read_u32_le(&block, l_ea_off)? as usize;
    let l_ad = read_u32_le(&block, l_ad_off)? as usize;
    let ad_start = base_header_len
        .checked_add(l_ea)
        .ok_or_else(|| decode_err("UDF Metadata File AD start overflow"))?;
    let ad_end = ad_start
        .checked_add(l_ad)
        .ok_or_else(|| decode_err("UDF Metadata File AD end overflow"))?;
    if ad_end > block.len() {
        return Err(decode_err("UDF Metadata File ADs exceed block size"));
    }

    // Build a temporary volume preserving all physical partition map indices so both
    // ShortAd (targeting `partition_number`) and LongAd (indexing `raw_maps`) resolve cleanly.
    let mut temp_maps: Vec<UdfPartitionMap> = raw_maps
        .iter()
        .map(|m| match m {
            RawPartitionMap::Physical {
                partition_number: p,
            } => UdfPartitionMap::Physical {
                partition_number: *p,
            },
            _ => UdfPartitionMap::Unsupported,
        })
        .collect();
    let short_ad_part_ref = temp_maps
        .iter()
        .position(|m| matches!(m, UdfPartitionMap::Physical { partition_number: p } if *p == partition_number))
        .unwrap_or_else(|| {
            let idx = temp_maps.len();
            temp_maps.push(UdfPartitionMap::Physical { partition_number });
            idx
        });
    let short_ad_part_ref = u16::try_from(short_ad_part_ref)
        .map_err(|_| decode_err("UDF Metadata File partition map index overflow"))?;
    let temp_vol = UdfVolume {
        logical_block_size,
        partitions: partitions.clone(),
        partition_maps: temp_maps,
        root_icb: UdfLongAd {
            raw_len: 0,
            lbn: 0,
            part_ref: 0,
        },
        volume_label: None,
        fid_cache: Mutex::new(LruCache::new(1)),
        fe_cache: Mutex::new(LruCache::new(1)),
    };

    let extents = temp_vol
        .collect_allocation_descriptors(
            reader,
            ad_type,
            &block[ad_start..ad_end],
            short_ad_part_ref,
            info_len,
        )
        .await?;
    Ok((Arc::from(extents), info_len))
}

fn resolve_physical_partition_offset(
    partitions: &BTreeMap<u16, UdfPartition>,
    logical_block_size: u64,
    partition_number: u16,
    lbn: u32,
    byte_len: u64,
    iso_size: u64,
) -> Result<u64> {
    let part = partitions
        .get(&partition_number)
        .ok_or_else(|| decode_err(format!("UDF partition {partition_number} not found")))?;
    let part_start_bytes = u64::from(part.start_sector)
        .checked_mul(ISO_SECTOR_SIZE)
        .ok_or_else(|| decode_err("UDF partition start byte offset overflow"))?;
    let part_len_bytes = u64::from(part.length_sectors)
        .checked_mul(ISO_SECTOR_SIZE)
        .ok_or_else(|| decode_err("UDF partition length byte overflow"))?;
    let rel_bytes = u64::from(lbn)
        .checked_mul(logical_block_size)
        .ok_or_else(|| decode_err("UDF logical block byte offset overflow"))?;
    let rel_end = rel_bytes
        .checked_add(byte_len)
        .ok_or_else(|| decode_err("UDF relative extent end overflow"))?;
    if part_len_bytes > 0 && rel_end > part_len_bytes {
        return Err(decode_err(format!(
            "UDF extent {rel_bytes}..{rel_end} exceeds partition {partition_number} size {part_len_bytes}"
        )));
    }
    let abs_start = part_start_bytes
        .checked_add(rel_bytes)
        .ok_or_else(|| decode_err("UDF physical offset overflow"))?;
    let abs_end = abs_start
        .checked_add(byte_len)
        .ok_or_else(|| decode_err("UDF physical end overflow"))?;
    if abs_end > iso_size {
        return Err(decode_err(format!(
            "UDF physical extent {abs_start}..{abs_end} exceeds iso size {iso_size}"
        )));
    }
    Ok(abs_start)
}

fn slice_byte_extents(
    extents: &[ByteExtent],
    req_start: u64,
    req_end: u64,
) -> Result<Vec<ByteExtent>> {
    let mut out = Vec::new();
    let mut logical_pos = 0u64;
    for ext in extents {
        let ext_end = logical_pos
            .checked_add(ext.length)
            .ok_or_else(|| decode_err("metadata extent logical offset overflow"))?;
        if ext_end <= req_start {
            logical_pos = ext_end;
            continue;
        }
        if logical_pos >= req_end {
            break;
        }
        let ov_start = req_start.max(logical_pos);
        let ov_end = req_end.min(ext_end);
        let delta = ov_start - logical_pos;
        let disc_offset = match ext.disc_offset {
            Some(base) => Some(
                base.checked_add(delta)
                    .ok_or_else(|| decode_err("metadata extent physical offset overflow"))?,
            ),
            None => None,
        };
        out.push(ByteExtent {
            disc_offset,
            length: ov_end - ov_start,
        });
        logical_pos = ext_end;
    }
    Ok(out)
}

fn parse_udf_fids(dir_bytes: &[u8]) -> Result<Vec<UdfFidEntry>> {
    let mut entries = Vec::new();
    let mut pos = 0usize;
    while pos + 38 <= dir_bytes.len() {
        if entries.len() >= MAX_DIR_ENTRIES {
            break;
        }
        let slice = &dir_bytes[pos..];
        if !validate_udf_tag(slice, TAG_FILE_ID_DESC) {
            break;
        }
        let characteristics = slice[18];
        let l_fi = slice[19] as usize;
        let icb = parse_long_ad(slice, 20)?;
        let l_iu = read_u16_le(slice, 36)? as usize;

        let id_start = 38usize
            .checked_add(l_iu)
            .ok_or_else(|| decode_err("UDF FID identifier offset overflow"))?;
        let id_end = id_start
            .checked_add(l_fi)
            .ok_or_else(|| decode_err("UDF FID identifier end overflow"))?;
        if id_end > slice.len() {
            return Err(decode_err("UDF FID truncated"));
        }
        let padded_len = id_end
            .checked_add(3)
            .ok_or_else(|| decode_err("UDF FID alignment overflow"))?
            & !3usize;
        if padded_len == 0 {
            break;
        }
        pos = pos
            .checked_add(padded_len)
            .ok_or_else(|| decode_err("UDF FID cursor overflow"))?;

        let is_deleted = (characteristics & 0x04) != 0;
        let is_parent = (characteristics & 0x08) != 0;
        if is_deleted || is_parent || l_fi == 0 {
            continue;
        }
        let name = decode_osta_cs0(&slice[id_start..id_end]);
        if is_safe_entry_name(&name) {
            entries.push(UdfFidEntry {
                name,
                is_dir: (characteristics & 0x02) != 0,
                icb,
            });
        }
    }
    Ok(entries)
}

fn validate_udf_tag(buf: &[u8], expected_tag_id: u16) -> bool {
    if buf.len() < 16 {
        return false;
    }
    let tag_id = u16::from_le_bytes([buf[0], buf[1]]);
    if tag_id != expected_tag_id {
        return false;
    }
    let mut sum: u8 = 0;
    for (i, &b) in buf[..16].iter().enumerate() {
        if i != 4 {
            sum = sum.wrapping_add(b);
        }
    }
    sum == buf[4]
}

fn parse_long_ad(buf: &[u8], off: usize) -> Result<UdfLongAd> {
    let raw_len = read_u32_le(buf, off)?;
    let lbn = read_u32_le(buf, off + 4)?;
    let part_ref = read_u16_le(buf, off + 8)?;
    Ok(UdfLongAd {
        raw_len,
        lbn,
        part_ref,
    })
}

/// Decodes an OSTA CS0 compressed Unicode byte sequence (UDF 2.1.1).
fn decode_osta_cs0(raw: &[u8]) -> String {
    let Some((&comp_id, rest)) = raw.split_first() else {
        return String::new();
    };
    match comp_id {
        8 => rest.iter().map(|&b| char::from(b)).collect(),
        16 => {
            let units = rest
                .chunks_exact(2)
                .map(|pair| u16::from_be_bytes([pair[0], pair[1]]));
            char::decode_utf16(units)
                .map(|r| r.unwrap_or(char::REPLACEMENT_CHARACTER))
                .collect()
        }
        254 | 255 => String::new(),
        _ => String::from_utf8_lossy(raw).into_owned(),
    }
}

/// Decodes an OSTA `dstring` fixed-length buffer where the final byte holds the length.
fn decode_osta_dstring(buf: &[u8]) -> String {
    let Some(&last) = buf.last() else {
        return String::new();
    };
    let len = usize::from(last).min(buf.len().saturating_sub(1));
    if len == 0 {
        return String::new();
    }
    decode_osta_cs0(&buf[..len])
}

/// Parses an ECMA-167 12-byte UDF Timestamp into Unix milliseconds.
fn parse_udf_timestamp(buf: &[u8], off: usize) -> i64 {
    let Some(ts) = buf.get(off..off + 12) else {
        return 0;
    };
    let type_and_tz = u16::from_le_bytes([ts[0], ts[1]]);
    let year = i32::from(i16::from_le_bytes([ts[2], ts[3]]));
    let month = u32::from(ts[4]);
    let day = u32::from(ts[5]);
    let hour = u32::from(ts[6]);
    let minute = u32::from(ts[7]);
    let second = u32::from(ts[8]);
    let Some(secs) = ymd_hms_to_unix_secs(year, month, day, hour, minute, second) else {
        return 0;
    };
    // Type == 1 means local time with signed 12-bit offset in minutes (-1440..=1440); -2047 = unspecified.
    let tz_type = (type_and_tz >> 12) & 0x0F;
    let tz_offset_secs = if tz_type == 1 {
        let raw12 = (type_and_tz & 0x0FFF) as i16;
        let signed12 = if (raw12 & 0x0800) != 0 {
            raw12 | !0x0FFF
        } else {
            raw12
        };
        if (-1440..=1440).contains(&signed12) {
            i64::from(signed12) * 60
        } else {
            0
        }
    } else {
        0
    };
    secs.saturating_sub(tz_offset_secs).saturating_mul(1000)
}

// ===========================================================================
// ISO-9660 + Joliet (ECMA-119) implementation
// ===========================================================================

#[derive(Debug, Clone)]
struct Iso9660Node {
    name: String,
    kind: EntryKind,
    size: u64,
    mtime_ms: i64,
    extents: Arc<[ByteExtent]>,
}

struct Iso9660Volume {
    logical_block_size: u64,
    is_joliet: bool,
    volume_label: Option<String>,
    root: Iso9660Node,
    dir_cache: Mutex<LruCache<String, Arc<Vec<Iso9660Node>>>>,
}

impl Iso9660Volume {
    async fn probe(reader: &IsoReader) -> Result<Self> {
        let total_sectors = reader.iso_size / ISO_SECTOR_SIZE;
        if total_sectors < 17 {
            return Err(decode_err("iso image too small for ISO-9660"));
        }

        let mut pvd: Option<Bytes> = None;
        let mut joliet_svd: Option<Bytes> = None;

        for idx in 0..MAX_ISO_VD_SECTORS {
            let sec_num = 16u64 + idx as u64;
            if sec_num >= total_sectors {
                break;
            }
            let sec = reader.read_sector(sec_num).await?;
            if sec.len() < 190 || &sec[1..6] != b"CD001" {
                break;
            }
            let vd_type = sec[0];
            match vd_type {
                1 if pvd.is_none() => pvd = Some(sec),
                2 if joliet_svd.is_none() && is_joliet_escape(&sec[88..120]) => {
                    joliet_svd = Some(sec);
                }
                255 => break,
                _ => {}
            }
        }

        let (vd, is_joliet) = match (joliet_svd, pvd) {
            (Some(svd), _) => (svd, true),
            (None, Some(p)) => (p, false),
            (None, None) => return Err(decode_err("no ISO-9660 PVD or Joliet SVD found")),
        };

        let logical_block_size = u64::from(read_u16_le(&vd, 128)?);
        if !is_valid_block_size(logical_block_size) {
            return Err(decode_err(format!(
                "invalid ISO-9660 logical block size: {logical_block_size}"
            )));
        }

        let volume_label = if is_joliet {
            let decoded = decode_utf16_be(&vd[40..72]);
            let trimmed = decoded.trim_matches(|c: char| c == '\0' || c.is_whitespace());
            (!trimmed.is_empty()).then(|| trimmed.to_string())
        } else {
            let decoded = String::from_utf8_lossy(&vd[40..72]);
            let trimmed = decoded.trim_matches(|c: char| c == '\0' || c.is_whitespace());
            (!trimmed.is_empty()).then(|| trimmed.to_string())
        };

        let root_rec = &vd[156..190];
        if root_rec[0] < 34 {
            return Err(decode_err("invalid ISO-9660 root directory record"));
        }
        let root_lba = u64::from(read_u32_le(root_rec, 2)?);
        let root_len = u64::from(read_u32_le(root_rec, 10)?);
        let root_off = root_lba
            .checked_mul(logical_block_size)
            .ok_or_else(|| decode_err("ISO-9660 root extent offset overflow"))?;
        let root_end = root_off
            .checked_add(root_len)
            .ok_or_else(|| decode_err("ISO-9660 root extent end overflow"))?;
        if root_end > reader.iso_size {
            return Err(decode_err("ISO-9660 root directory exceeds iso size"));
        }
        let root = Iso9660Node {
            name: String::new(),
            kind: EntryKind::Dir,
            size: root_len,
            mtime_ms: parse_iso9660_timestamp(root_rec, 18),
            extents: Arc::from([ByteExtent {
                disc_offset: Some(root_off),
                length: root_len,
            }]),
        };

        Ok(Self {
            logical_block_size,
            is_joliet,
            volume_label,
            root,
            dir_cache: Mutex::new(LruCache::new(DIR_CACHE_CAP)),
        })
    }

    async fn read_dir_nodes(
        &self,
        reader: &IsoReader,
        cache_key: &str,
        dir_node: &Iso9660Node,
    ) -> Result<Arc<Vec<Iso9660Node>>> {
        if let Ok(mut cache) = self.dir_cache.lock() {
            if let Some(hit) = cache.get(&cache_key.to_string()) {
                return Ok(hit);
            }
        }
        if dir_node.kind != EntryKind::Dir {
            return Err(FiraError::invalid("path is not a directory"));
        }
        let bytes = reader
            .read_metadata_extents(&dir_node.extents, dir_node.size)
            .await?;
        let nodes = Arc::new(parse_iso9660_dir_records(
            &bytes,
            self.logical_block_size,
            self.is_joliet,
            reader.iso_size,
        )?);
        if let Ok(mut cache) = self.dir_cache.lock() {
            cache.insert(cache_key.to_string(), nodes.clone());
        }
        Ok(nodes)
    }

    async fn resolve_node(&self, reader: &IsoReader, path: &VfsPath) -> Result<Iso9660Node> {
        if path.is_root() {
            return Ok(self.root.clone());
        }
        let parts: Vec<&str> = path.as_str().split('/').filter(|s| !s.is_empty()).collect();
        if parts.len() > MAX_PATH_DEPTH {
            return Err(FiraError::invalid(
                "ISO path exceeds maximum directory depth",
            ));
        }

        let mut cur = self.root.clone();
        let mut cur_key = String::new();
        for (idx, part) in parts.iter().enumerate() {
            let children = self.read_dir_nodes(reader, &cur_key, &cur).await?;
            let matched = children
                .iter()
                .find(|n| n.name == *part)
                .or_else(|| children.iter().find(|n| n.name.eq_ignore_ascii_case(part)))
                .ok_or_else(|| {
                    FiraError::not_found(format!(
                        "path not found in ISO-9660 image: {}",
                        path.as_str()
                    ))
                })?;
            let is_last = idx + 1 == parts.len();
            if !is_last && matched.kind != EntryKind::Dir {
                return Err(FiraError::not_found(format!(
                    "parent component '{}' is not a directory in ISO-9660 image",
                    part
                )));
            }
            cur = matched.clone();
            if !cur_key.is_empty() {
                cur_key.push('/');
            }
            cur_key.push_str(&matched.name.to_ascii_lowercase());
        }
        Ok(cur)
    }

    async fn list_dir(&self, reader: &IsoReader, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let dir_node = self.resolve_node(reader, dir).await?;
        let key = dir.as_str().to_ascii_lowercase();
        let children = self.read_dir_nodes(reader, &key, &dir_node).await?;
        Ok(children
            .iter()
            .map(|n| DirEntry {
                path: dir.join(&n.name),
                meta: FileMeta {
                    kind: n.kind,
                    size: if n.kind == EntryKind::File { n.size } else { 0 },
                    mtime_ms: n.mtime_ms,
                },
            })
            .collect())
    }

    async fn stat(&self, reader: &IsoReader, path: &VfsPath) -> Result<FileMeta> {
        let node = self.resolve_node(reader, path).await?;
        Ok(FileMeta {
            kind: node.kind,
            size: if node.kind == EntryKind::File {
                node.size
            } else {
                0
            },
            mtime_ms: node.mtime_ms,
        })
    }

    async fn read_range(
        &self,
        reader: &IsoReader,
        path: &VfsPath,
        range: Range<u64>,
    ) -> Result<Bytes> {
        let node = self.resolve_node(reader, path).await?;
        if node.kind != EntryKind::File {
            return Err(FiraError::invalid(
                "cannot read_range on a directory in ISO",
            ));
        }
        let data = FileData::Extents(node.extents);
        reader.read_file_range(&data, node.size, range).await
    }
}

fn is_joliet_escape(esc: &[u8]) -> bool {
    esc.windows(3)
        .any(|w| w == b"%/@" || w == b"%/C" || w == b"%/E")
}

fn parse_iso9660_dir_records(
    bytes: &[u8],
    logical_block_size: u64,
    is_joliet: bool,
    iso_size: u64,
) -> Result<Vec<Iso9660Node>> {
    let block_usize = usize::try_from(logical_block_size)
        .map_err(|_| decode_err("ISO-9660 block size overflows usize"))?;
    let mut nodes: Vec<Iso9660Node> = Vec::new();
    let mut pending_multi: Option<(String, EntryKind, i64, u64, Vec<ByteExtent>)> = None;

    let mut pos = 0usize;
    while pos < bytes.len() {
        let rec_len = bytes[pos] as usize;
        if rec_len == 0 {
            // Advance to next logical block boundary.
            let next_block = (pos / block_usize)
                .checked_add(1)
                .and_then(|b| b.checked_mul(block_usize))
                .ok_or_else(|| decode_err("ISO-9660 dir block advance overflow"))?;
            if next_block >= bytes.len() {
                break;
            }
            pos = next_block;
            continue;
        }
        if rec_len < 33 {
            return Err(decode_err(
                "ISO-9660 directory record shorter than 33 bytes",
            ));
        }
        let rec_end = pos
            .checked_add(rec_len)
            .ok_or_else(|| decode_err("ISO-9660 directory record end overflow"))?;
        if rec_end > bytes.len() {
            break;
        }
        let rec = &bytes[pos..rec_end];
        pos = rec_end;

        let id_len = rec[32] as usize;
        if 33usize.checked_add(id_len).is_none_or(|e| e > rec.len()) {
            return Err(decode_err("ISO-9660 file identifier truncated"));
        }
        let raw_id = &rec[33..33 + id_len];
        // Skip '.' (0x00) and '..' (0x01)
        if raw_id == [0x00] || raw_id == [0x01] || raw_id.is_empty() {
            continue;
        }

        let name = decode_iso9660_name(raw_id, is_joliet);
        if !is_safe_entry_name(&name) {
            continue;
        }
        let lba = u64::from(read_u32_le(rec, 2)?);
        let data_len = u64::from(read_u32_le(rec, 10)?);
        let mtime_ms = parse_iso9660_timestamp(rec, 18);
        let flags = rec[25];
        let is_dir = (flags & 0x02) != 0;
        let is_multi_extent = (flags & 0x80) != 0;

        let disc_off = lba
            .checked_mul(logical_block_size)
            .ok_or_else(|| decode_err("ISO-9660 file extent offset overflow"))?;
        let disc_end = disc_off
            .checked_add(data_len)
            .ok_or_else(|| decode_err("ISO-9660 file extent end overflow"))?;
        if disc_end > iso_size {
            return Err(decode_err(format!(
                "ISO-9660 file '{name}' extent {disc_off}..{disc_end} exceeds iso size {iso_size}"
            )));
        }
        let extent = ByteExtent {
            disc_offset: Some(disc_off),
            length: data_len,
        };
        let kind = if is_dir {
            EntryKind::Dir
        } else {
            EntryKind::File
        };

        if let Some((p_name, p_kind, p_mtime, p_size, mut p_extents)) = pending_multi.take() {
            if p_name == name && !is_dir && p_kind == EntryKind::File {
                if p_extents.len() >= MAX_EXTENTS_PER_FILE {
                    return Err(decode_err("ISO-9660 multi-extent file exceeds extent cap"));
                }
                let new_size = p_size
                    .checked_add(data_len)
                    .ok_or_else(|| decode_err("ISO-9660 multi-extent file size overflow"))?;
                p_extents.push(extent);
                if is_multi_extent {
                    pending_multi = Some((p_name, p_kind, p_mtime, new_size, p_extents));
                } else {
                    if nodes.len() < MAX_DIR_ENTRIES {
                        nodes.push(Iso9660Node {
                            name: p_name,
                            kind: p_kind,
                            size: new_size,
                            mtime_ms: p_mtime,
                            extents: Arc::from(p_extents),
                        });
                    }
                }
                continue;
            } else if nodes.len() < MAX_DIR_ENTRIES {
                // Flush previous incomplete multi-extent chain cleanly.
                nodes.push(Iso9660Node {
                    name: p_name,
                    kind: p_kind,
                    size: p_size,
                    mtime_ms: p_mtime,
                    extents: Arc::from(p_extents),
                });
            }
        }

        if is_multi_extent && !is_dir {
            pending_multi = Some((name, kind, mtime_ms, data_len, vec![extent]));
        } else if nodes.len() < MAX_DIR_ENTRIES {
            nodes.push(Iso9660Node {
                name,
                kind,
                size: data_len,
                mtime_ms,
                extents: Arc::from([extent]),
            });
        }
    }

    if let Some((p_name, p_kind, p_mtime, p_size, p_extents)) = pending_multi {
        if nodes.len() < MAX_DIR_ENTRIES {
            nodes.push(Iso9660Node {
                name: p_name,
                kind: p_kind,
                size: p_size,
                mtime_ms: p_mtime,
                extents: Arc::from(p_extents),
            });
        }
    }

    Ok(nodes)
}

fn decode_iso9660_name(raw: &[u8], is_joliet: bool) -> String {
    let decoded = if is_joliet {
        decode_utf16_be(raw)
    } else {
        raw.iter().map(|&b| char::from(b)).collect()
    };
    strip_iso9660_version_suffix(&decoded)
}

fn strip_iso9660_version_suffix(name: &str) -> String {
    let trimmed = name.trim_end_matches('\0');
    if let Some((base, ver)) = trimmed.rsplit_once(';') {
        if !ver.is_empty() && ver.bytes().all(|b| b.is_ascii_digit()) {
            return base.strip_suffix('.').unwrap_or(base).to_string();
        }
    }
    trimmed.to_string()
}

fn decode_utf16_be(raw: &[u8]) -> String {
    let units = raw
        .chunks_exact(2)
        .map(|pair| u16::from_be_bytes([pair[0], pair[1]]));
    char::decode_utf16(units)
        .map(|r| r.unwrap_or(char::REPLACEMENT_CHARACTER))
        .collect()
}

fn parse_iso9660_timestamp(rec: &[u8], off: usize) -> i64 {
    let Some(ts) = rec.get(off..off + 7) else {
        return 0;
    };
    let year = 1900 + i32::from(ts[0]);
    let month = u32::from(ts[1]);
    let day = u32::from(ts[2]);
    let hour = u32::from(ts[3]);
    let minute = u32::from(ts[4]);
    let second = u32::from(ts[5]);
    let gmt_quarters = i64::from(ts[6] as i8);
    let Some(secs) = ymd_hms_to_unix_secs(year, month, day, hour, minute, second) else {
        return 0;
    };
    secs.saturating_sub(gmt_quarters * 15 * 60)
        .saturating_mul(1000)
}

// ===========================================================================
// Public IsoVfs facade
// ===========================================================================

enum IsoVolume {
    Udf(UdfVolume),
    Iso9660(Iso9660Volume),
}

/// Read-only virtual filesystem adapter mounting an `.iso` disc image over any [`Vfs`].
///
/// Supports UDF 1.02–2.60 (including UDF 2.50/2.60 Metadata Partitions used by Blu-ray BD-ROM)
/// with automatic fallback to ISO-9660 / Joliet. All operations translate directly into targeted
/// [`Vfs::read_range`] calls against the backing `.iso` file without downloading the image.
pub struct IsoVfs {
    reader: IsoReader,
    volume: IsoVolume,
}

impl IsoVfs {
    /// Opens an `.iso` disc image at `iso_path` on `backing`, probing UDF first and falling back
    /// to ISO-9660 / Joliet.
    pub async fn open(backing: Arc<dyn Vfs>, iso_path: VfsPath) -> Result<Self> {
        let meta = backing.stat(&iso_path).await?;
        if meta.kind != EntryKind::File {
            return Err(FiraError::invalid("ISO path must point to a regular file"));
        }
        if meta.size < 17 * ISO_SECTOR_SIZE {
            return Err(decode_err(format!(
                "ISO image '{}' is too small ({} bytes)",
                iso_path.as_str(),
                meta.size
            )));
        }

        let reader = IsoReader::new(backing, iso_path, meta.size);

        // Prefer UDF (Blu-ray BD-ROM uses UDF 2.50/2.60; hybrid DVD-Video also has UDF 1.02).
        match UdfVolume::probe(&reader).await {
            Ok(udf) => {
                return Ok(Self {
                    reader,
                    volume: IsoVolume::Udf(udf),
                });
            }
            Err(udf_err) => {
                tracing::debug!(
                    target: "fira_vfs::iso",
                    error = %udf_err,
                    "UDF probe failed, falling back to ISO-9660 / Joliet"
                );
            }
        }

        let iso9660 = Iso9660Volume::probe(&reader).await?;
        Ok(Self {
            reader,
            volume: IsoVolume::Iso9660(iso9660),
        })
    }

    /// Returns the detected optical disc filesystem kind.
    pub fn fs_kind(&self) -> IsoFilesystemKind {
        match &self.volume {
            IsoVolume::Udf(_) => IsoFilesystemKind::Udf,
            IsoVolume::Iso9660(v) if v.is_joliet => IsoFilesystemKind::Iso9660Joliet,
            IsoVolume::Iso9660(_) => IsoFilesystemKind::Iso9660,
        }
    }

    /// Returns the disc volume identifier if present and non-empty.
    pub fn volume_label(&self) -> Option<&str> {
        match &self.volume {
            IsoVolume::Udf(v) => v.volume_label.as_deref(),
            IsoVolume::Iso9660(v) => v.volume_label.as_deref(),
        }
    }

    /// Returns the total byte size of the backing `.iso` image.
    pub fn iso_size(&self) -> u64 {
        self.reader.iso_size
    }

    /// Reads an entire small file inside the ISO image up to `max_bytes`.
    pub async fn read_file(&self, path: &VfsPath, max_bytes: u64) -> Result<Bytes> {
        let meta = self.stat(path).await?;
        if meta.kind != EntryKind::File {
            return Err(FiraError::invalid("ISO path is not a file"));
        }
        if meta.size > max_bytes {
            return Err(FiraError::invalid(format!(
                "ISO file '{}' ({} bytes) exceeds max_bytes ({max_bytes})",
                path.as_str(),
                meta.size
            )));
        }
        if meta.size == 0 {
            return Ok(Bytes::new());
        }
        self.read_range(path, 0..meta.size).await
    }
}

#[async_trait]
impl Vfs for IsoVfs {
    fn kind(&self) -> SourceKind {
        self.reader.backing.kind()
    }

    fn active_failover_index(&self) -> Option<usize> {
        self.reader.backing.active_failover_index()
    }

    fn capabilities(&self) -> VfsCapabilities {
        let base = self.reader.backing.capabilities();
        VfsCapabilities {
            writable: false,
            watch: false,
            reliable_dir_mtime: false,
            suggested_concurrency: base.suggested_concurrency,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        match &self.volume {
            IsoVolume::Udf(v) => v.list_dir(&self.reader, dir).await,
            IsoVolume::Iso9660(v) => v.list_dir(&self.reader, dir).await,
        }
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        match &self.volume {
            IsoVolume::Udf(v) => v.stat(&self.reader, path).await,
            IsoVolume::Iso9660(v) => v.stat(&self.reader, path).await,
        }
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        match &self.volume {
            IsoVolume::Udf(v) => v.read_range(&self.reader, path, range).await,
            IsoVolume::Iso9660(v) => v.read_range(&self.reader, path, range).await,
        }
    }

    async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
        Err(FiraError::unsupported("ISO disc image is read-only"))
    }

    async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
        Err(FiraError::unsupported("ISO disc image is read-only"))
    }
}

// ===========================================================================
// Low-level safe parsing utilities
// ===========================================================================

fn decode_err(msg: impl Into<String>) -> FiraError {
    FiraError::new(ErrorCode::Decode, msg)
}

fn is_valid_block_size(sz: u64) -> bool {
    (512..=65536).contains(&sz) && sz.is_power_of_two()
}

fn is_safe_entry_name(name: &str) -> bool {
    !name.is_empty()
        && name != "."
        && name != ".."
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains('\0')
}

fn trim_trailing_zeros(bytes: &[u8]) -> &[u8] {
    let mut end = bytes.len();
    while end > 0 && bytes[end - 1] == 0 {
        end -= 1;
    }
    &bytes[..end]
}

fn read_u16_le(buf: &[u8], off: usize) -> Result<u16> {
    let end = off
        .checked_add(2)
        .ok_or_else(|| decode_err("u16 read offset overflow"))?;
    let slice = buf
        .get(off..end)
        .ok_or_else(|| decode_err("unexpected EOF reading u16"))?;
    Ok(u16::from_le_bytes([slice[0], slice[1]]))
}

fn read_u32_le(buf: &[u8], off: usize) -> Result<u32> {
    let end = off
        .checked_add(4)
        .ok_or_else(|| decode_err("u32 read offset overflow"))?;
    let slice = buf
        .get(off..end)
        .ok_or_else(|| decode_err("unexpected EOF reading u32"))?;
    Ok(u32::from_le_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

fn read_u64_le(buf: &[u8], off: usize) -> Result<u64> {
    let end = off
        .checked_add(8)
        .ok_or_else(|| decode_err("u64 read offset overflow"))?;
    let slice = buf
        .get(off..end)
        .ok_or_else(|| decode_err("unexpected EOF reading u64"))?;
    Ok(u64::from_le_bytes([
        slice[0], slice[1], slice[2], slice[3], slice[4], slice[5], slice[6], slice[7],
    ]))
}

/// Converts civil Y-M-D H:M:S (Gregorian calendar) to Unix timestamp in seconds.
fn ymd_hms_to_unix_secs(
    year: i32,
    month: u32,
    day: u32,
    hour: u32,
    minute: u32,
    second: u32,
) -> Option<i64> {
    if !(1970..=9999).contains(&year)
        || !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || hour > 23
        || minute > 59
        || second > 60
    {
        return None;
    }
    let y = i64::from(year) - if month <= 2 { 1 } else { 0 };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let m = i64::from(month);
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + i64::from(day) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days_since_epoch = era * 146_097 + doe - 719_468;
    let day_secs = i64::from(hour) * 3600 + i64::from(minute) * 60 + i64::from(second);
    days_since_epoch.checked_mul(86_400)?.checked_add(day_secs)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    /// In-memory mock VFS that counts total bytes fetched via `read_range` to verify
    /// zero full-ISO downloads.
    struct MemoryVfs {
        files: HashMap<String, Bytes>,
        bytes_read: AtomicU64,
        range_calls: AtomicU64,
    }

    impl MemoryVfs {
        fn with_file(path: &str, data: Vec<u8>) -> Arc<Self> {
            let mut files = HashMap::new();
            files.insert(path.to_string(), Bytes::from(data));
            Arc::new(Self {
                files,
                bytes_read: AtomicU64::new(0),
                range_calls: AtomicU64::new(0),
            })
        }

        fn bytes_read(&self) -> u64 {
            self.bytes_read.load(Ordering::Relaxed)
        }
    }

    #[async_trait]
    impl Vfs for MemoryVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Smb
        }

        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 4,
            }
        }

        async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
            Ok(Vec::new())
        }

        async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
            let data = self
                .files
                .get(path.as_str())
                .ok_or_else(|| FiraError::not_found(path.as_str()))?;
            Ok(FileMeta {
                kind: EntryKind::File,
                size: data.len() as u64,
                mtime_ms: 0,
            })
        }

        async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
            let data = self
                .files
                .get(path.as_str())
                .ok_or_else(|| FiraError::not_found(path.as_str()))?;
            let start = (range.start as usize).min(data.len());
            let end = (range.end as usize).min(data.len());
            let slice = if start >= end {
                Bytes::new()
            } else {
                data.slice(start..end)
            };
            self.bytes_read
                .fetch_add(slice.len() as u64, Ordering::Relaxed);
            self.range_calls.fetch_add(1, Ordering::Relaxed);
            Ok(slice)
        }

        async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }

        async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }
    }

    // -----------------------------------------------------------------------
    // Synthetic UDF 2.50/2.60 disc builder (with Metadata Partition Map!)
    // -----------------------------------------------------------------------

    fn write_udf_tag(buf: &mut [u8], tag_id: u16, location: u32) {
        buf[0..2].copy_from_slice(&tag_id.to_le_bytes());
        buf[2..4].copy_from_slice(&3u16.to_le_bytes()); // version 3 (UDF 2.50/2.60)
        buf[4] = 0;
        buf[5] = 0;
        buf[6..8].copy_from_slice(&1u16.to_le_bytes());
        buf[12..16].copy_from_slice(&location.to_le_bytes());
        let mut sum: u8 = 0;
        for (i, &b) in buf[..16].iter().enumerate() {
            if i != 4 {
                sum = sum.wrapping_add(b);
            }
        }
        buf[4] = sum;
    }

    fn write_long_ad(buf: &mut [u8], off: usize, raw_len: u32, lbn: u32, part_ref: u16) {
        buf[off..off + 4].copy_from_slice(&raw_len.to_le_bytes());
        buf[off + 4..off + 8].copy_from_slice(&lbn.to_le_bytes());
        buf[off + 8..off + 10].copy_from_slice(&part_ref.to_le_bytes());
    }

    fn encode_osta_8bit(name: &str) -> Vec<u8> {
        let mut out = Vec::with_capacity(name.len() + 1);
        out.push(8);
        out.extend_from_slice(name.as_bytes());
        out
    }

    fn encode_osta_16bit(name: &str) -> Vec<u8> {
        let mut out = vec![16u8];
        for unit in name.encode_utf16() {
            out.extend_from_slice(&unit.to_be_bytes());
        }
        out
    }

    fn build_fid(
        name_cs0: &[u8],
        is_dir: bool,
        icb_lbn: u32,
        icb_part_ref: u16,
        tag_loc: u32,
    ) -> Vec<u8> {
        let raw_len = 38 + name_cs0.len();
        let padded = (raw_len + 3) & !3;
        let mut buf = vec![0u8; padded];
        buf[16..18].copy_from_slice(&1u16.to_le_bytes());
        buf[18] = if is_dir { 0x02 } else { 0x00 };
        buf[19] = name_cs0.len() as u8;
        write_long_ad(&mut buf, 20, 2048, icb_lbn, icb_part_ref);
        buf[36..38].copy_from_slice(&0u16.to_le_bytes());
        buf[38..38 + name_cs0.len()].copy_from_slice(name_cs0);
        write_udf_tag(&mut buf, TAG_FILE_ID_DESC, tag_loc);
        buf
    }

    fn build_efe(
        file_type: u8,
        ad_type: u16,
        info_len: u64,
        ad_bytes: &[u8],
        tag_loc: u32,
    ) -> [u8; 2048] {
        let mut sec = [0u8; 2048];
        sec[27] = file_type;
        sec[34..36].copy_from_slice(&ad_type.to_le_bytes());
        sec[56..64].copy_from_slice(&info_len.to_le_bytes());
        // Timestamp 2025-06-15 12:00:00 UTC
        sec[96..98].copy_from_slice(&0x1000u16.to_le_bytes());
        sec[98..100].copy_from_slice(&2025i16.to_le_bytes());
        sec[100] = 6;
        sec[101] = 15;
        sec[102] = 12;
        sec[208..212].copy_from_slice(&0u32.to_le_bytes()); // L_EA
        sec[212..216].copy_from_slice(&(ad_bytes.len() as u32).to_le_bytes()); // L_AD
        sec[216..216 + ad_bytes.len()].copy_from_slice(ad_bytes);
        write_udf_tag(&mut sec, TAG_EXTENDED_FILE_ENTRY, tag_loc);
        sec
    }

    /// Builds a complete UDF 2.50/2.60 Blu-ray ISO with:
    /// - Type 1 Physical Partition (part_ref 0) + Type 2 `*UDF Metadata Partition` (part_ref 1)
    /// - `BDMV/index.bdmv` (inline EFE)
    /// - `BDMV/PLAYLIST/00000.mpls` (single LongAd extent)
    /// - `BDMV/STREAM/00000.m2ts` (multi-extent LongAd across non-contiguous physical sectors!)
    /// - `BDMV/日本語.txt` (16-bit OSTA CS0 Unicode filename!)
    fn build_synthetic_udf250_bluray_iso(
        index_data: &[u8],
        mpls_data: &[u8],
        m2ts_part1: &[u8],
        m2ts_part2: &[u8],
    ) -> Vec<u8> {
        let total_sectors = 400usize;
        let mut img = vec![0u8; total_sectors * 2048];

        let put_sector = |img: &mut [u8], sec_idx: usize, data: &[u8]| {
            let off = sec_idx * 2048;
            let len = data.len().min(2048);
            img[off..off + len].copy_from_slice(&data[..len]);
        };

        // 1. AVDP at sector 256 -> Main VDS at sector 32 (len 16 sectors)
        let mut avdp = [0u8; 2048];
        avdp[16..20].copy_from_slice(&(16u32 * 2048).to_le_bytes());
        avdp[20..24].copy_from_slice(&32u32.to_le_bytes());
        write_udf_tag(&mut avdp, TAG_AVDP, 256);
        put_sector(&mut img, 256, &avdp);

        // 2. Partition Descriptor (tag 5) at sector 32: part 0 starts at physical sector 260, len 130
        let part_start = 260usize;
        let mut pd = [0u8; 2048];
        pd[22..24].copy_from_slice(&0u16.to_le_bytes()); // partition_number = 0
        pd[188..192].copy_from_slice(&(part_start as u32).to_le_bytes());
        pd[192..196].copy_from_slice(&130u32.to_le_bytes());
        write_udf_tag(&mut pd, TAG_PARTITION_DESC, 32);
        put_sector(&mut img, 32, &pd);

        // 3. Logical Volume Descriptor (tag 6) at sector 33
        let mut lvd = [0u8; 2048];
        let lbl = encode_osta_8bit("DUNE_UHD_BD");
        lvd[84..84 + lbl.len()].copy_from_slice(&lbl);
        lvd[211] = lbl.len() as u8;
        lvd[212..216].copy_from_slice(&2048u32.to_le_bytes()); // logical_block_size
                                                               // FSD at part_ref=1 (Metadata Partition), lbn=0
        write_long_ad(&mut lvd, 248, 2048, 0, 1);
        // Partition maps: Type 1 (6B) + Type 2 Metadata Partition (64B) = 70B
        lvd[264..268].copy_from_slice(&70u32.to_le_bytes());
        lvd[268..272].copy_from_slice(&2u32.to_le_bytes());
        // Map 0: Type 1 Physical -> partition 0
        lvd[440] = 1;
        lvd[441] = 6;
        lvd[442..444].copy_from_slice(&1u16.to_le_bytes());
        lvd[444..446].copy_from_slice(&0u16.to_le_bytes());
        // Map 1: Type 2 Metadata Partition -> partition 0, metadata_file_lbn = 0
        lvd[446] = 2;
        lvd[447] = 64;
        let ident = b"*UDF Metadata Partition";
        lvd[446 + 5..446 + 5 + ident.len()].copy_from_slice(ident);
        lvd[446 + 38..446 + 40].copy_from_slice(&0u16.to_le_bytes()); // partition_number = 0
        lvd[446 + 40..446 + 44].copy_from_slice(&0u32.to_le_bytes()); // metadata_file_lbn = 0
        lvd[446 + 44..446 + 48].copy_from_slice(&u32::MAX.to_le_bytes()); // no mirror
        write_udf_tag(&mut lvd, TAG_LOGICAL_VOL_DESC, 33);
        put_sector(&mut img, 33, &lvd);

        // 4. Terminating Descriptor (tag 8) at sector 34
        let mut td = [0u8; 2048];
        write_udf_tag(&mut td, TAG_TERMINATING_DESC, 34);
        put_sector(&mut img, 34, &td);

        // 5. Metadata File EFE at physical partition 0, lbn 0 (physical sector 260)
        // Metadata file spans physical partition lbn 1..21 (20 blocks = 40960 bytes) via ShortAd.
        let mut meta_short_ad = [0u8; 8];
        meta_short_ad[0..4].copy_from_slice(&(20u32 * 2048).to_le_bytes());
        meta_short_ad[4..8].copy_from_slice(&1u32.to_le_bytes());
        let meta_efe = build_efe(250, 0, 20 * 2048, &meta_short_ad, 0);
        put_sector(&mut img, part_start, &meta_efe);

        // Helper to write a block into Metadata Partition (virtual lbn -> physical part_start + 1 + lbn)
        let put_meta = |img: &mut [u8], meta_lbn: usize, data: &[u8]| {
            put_sector(img, part_start + 1 + meta_lbn, data);
        };

        // Metadata LBN layout:
        // 0: FSD -> root_icb = (part_ref 1, lbn 1)
        // 1: Root Dir EFE (inline FIDs: "BDMV" -> lbn 2)
        // 2: BDMV Dir EFE (inline FIDs: "index.bdmv" -> lbn 3, "PLAYLIST" -> lbn 4, "STREAM" -> lbn 5, "日本語.txt" -> lbn 8)
        // 3: index.bdmv EFE (inline data)
        // 4: PLAYLIST Dir EFE (inline FID: "00000.mpls" -> lbn 6)
        // 5: STREAM Dir EFE (inline FID: "00000.m2ts" -> lbn 7)
        // 6: 00000.mpls EFE (LongAd -> part_ref 0, lbn 30)
        // 7: 00000.m2ts EFE (2 LongAds -> part_ref 0 lbn 40 & part_ref 0 lbn 50 — non-contiguous!)
        // 8: 日本語.txt EFE (inline data b"utf16-ok")

        let mut fsd = [0u8; 2048];
        write_long_ad(&mut fsd, 400, 2048, 1, 1);
        write_udf_tag(&mut fsd, TAG_FILE_SET_DESC, 0);
        put_meta(&mut img, 0, &fsd);

        // Root dir
        let root_fids = build_fid(&encode_osta_8bit("BDMV"), true, 2, 1, 1);
        let root_efe = build_efe(UDF_FILE_TYPE_DIR, 3, root_fids.len() as u64, &root_fids, 1);
        put_meta(&mut img, 1, &root_efe);

        // BDMV dir
        let mut bdmv_fids = Vec::new();
        bdmv_fids.extend_from_slice(&build_fid(&encode_osta_8bit("index.bdmv"), false, 3, 1, 2));
        bdmv_fids.extend_from_slice(&build_fid(&encode_osta_8bit("PLAYLIST"), true, 4, 1, 2));
        bdmv_fids.extend_from_slice(&build_fid(&encode_osta_8bit("STREAM"), true, 5, 1, 2));
        bdmv_fids.extend_from_slice(&build_fid(&encode_osta_16bit("日本語.txt"), false, 8, 1, 2));
        let bdmv_efe = build_efe(UDF_FILE_TYPE_DIR, 3, bdmv_fids.len() as u64, &bdmv_fids, 2);
        put_meta(&mut img, 2, &bdmv_efe);

        // index.bdmv (inline)
        let idx_efe = build_efe(
            UDF_FILE_TYPE_FILE,
            3,
            index_data.len() as u64,
            index_data,
            3,
        );
        put_meta(&mut img, 3, &idx_efe);

        // PLAYLIST dir
        let pl_fids = build_fid(&encode_osta_8bit("00000.mpls"), false, 6, 1, 4);
        let pl_efe = build_efe(UDF_FILE_TYPE_DIR, 3, pl_fids.len() as u64, &pl_fids, 4);
        put_meta(&mut img, 4, &pl_efe);

        // STREAM dir
        let st_fids = build_fid(&encode_osta_8bit("00000.m2ts"), false, 7, 1, 5);
        let st_efe = build_efe(UDF_FILE_TYPE_DIR, 3, st_fids.len() as u64, &st_fids, 5);
        put_meta(&mut img, 5, &st_efe);

        // 00000.mpls (LongAd -> part_ref 0, lbn 30)
        let mut mpls_ad = [0u8; 16];
        write_long_ad(&mut mpls_ad, 0, mpls_data.len() as u32, 30, 0);
        let mpls_efe = build_efe(UDF_FILE_TYPE_FILE, 1, mpls_data.len() as u64, &mpls_ad, 6);
        put_meta(&mut img, 6, &mpls_efe);
        let mpls_off = (part_start + 30) * 2048;
        img[mpls_off..mpls_off + mpls_data.len()].copy_from_slice(mpls_data);

        // 00000.m2ts (2 non-contiguous LongAds -> part_ref 0 lbn 40 & lbn 50)
        let mut m2ts_ads = [0u8; 32];
        write_long_ad(&mut m2ts_ads, 0, m2ts_part1.len() as u32, 40, 0);
        write_long_ad(&mut m2ts_ads, 16, m2ts_part2.len() as u32, 50, 0);
        let m2ts_total = (m2ts_part1.len() + m2ts_part2.len()) as u64;
        let m2ts_efe = build_efe(UDF_FILE_TYPE_FILE, 1, m2ts_total, &m2ts_ads, 7);
        put_meta(&mut img, 7, &m2ts_efe);
        let p1_off = (part_start + 40) * 2048;
        img[p1_off..p1_off + m2ts_part1.len()].copy_from_slice(m2ts_part1);
        let p2_off = (part_start + 50) * 2048;
        img[p2_off..p2_off + m2ts_part2.len()].copy_from_slice(m2ts_part2);

        // 日本語.txt (inline)
        let jp_data = b"utf16-ok";
        let jp_efe = build_efe(UDF_FILE_TYPE_FILE, 3, jp_data.len() as u64, jp_data, 8);
        put_meta(&mut img, 8, &jp_efe);

        img
    }

    // -----------------------------------------------------------------------
    // Synthetic ISO-9660 (+ Joliet) DVD-Video builder
    // -----------------------------------------------------------------------

    fn build_iso9660_dir_record(raw_id: &[u8], lba: u32, data_len: u32, flags: u8) -> Vec<u8> {
        let mut rec_len = 33 + raw_id.len();
        if rec_len % 2 == 1 {
            rec_len += 1;
        }
        let mut rec = vec![0u8; rec_len];
        rec[0] = rec_len as u8;
        rec[2..6].copy_from_slice(&lba.to_le_bytes());
        rec[6..10].copy_from_slice(&lba.to_be_bytes());
        rec[10..14].copy_from_slice(&data_len.to_le_bytes());
        rec[14..18].copy_from_slice(&data_len.to_be_bytes());
        // Timestamp 2024-03-10 08:30:00 UTC
        rec[18] = 124;
        rec[19] = 3;
        rec[20] = 10;
        rec[21] = 8;
        rec[22] = 30;
        rec[23] = 0;
        rec[24] = 0;
        rec[25] = flags;
        rec[32] = raw_id.len() as u8;
        rec[33..33 + raw_id.len()].copy_from_slice(raw_id);
        rec
    }

    fn build_synthetic_iso9660_dvd_iso(vob_ext1: &[u8], vob_ext2: &[u8]) -> Vec<u8> {
        let mut img = vec![0u8; 64 * 2048];
        // Sector 16: PVD
        let pvd = &mut img[16 * 2048..17 * 2048];
        pvd[0] = 1;
        pvd[1..6].copy_from_slice(b"CD001");
        pvd[6] = 1;
        pvd[40..51].copy_from_slice(b"CLASSIC_DVD");
        pvd[128..130].copy_from_slice(&2048u16.to_le_bytes());
        pvd[130..132].copy_from_slice(&2048u16.to_be_bytes());
        // Root dir at sector 20 (len 2048)
        let root_rec = build_iso9660_dir_record(&[0x00], 20, 2048, 0x02);
        pvd[156..156 + root_rec.len()].copy_from_slice(&root_rec);

        // Sector 17: Volume Descriptor Set Terminator
        let term = &mut img[17 * 2048..18 * 2048];
        term[0] = 255;
        term[1..6].copy_from_slice(b"CD001");
        term[6] = 1;

        // Sector 20: Root dir containing VIDEO_TS -> sector 21
        let mut root_dir = Vec::new();
        root_dir.extend_from_slice(&build_iso9660_dir_record(&[0x00], 20, 2048, 0x02));
        root_dir.extend_from_slice(&build_iso9660_dir_record(&[0x01], 20, 2048, 0x02));
        root_dir.extend_from_slice(&build_iso9660_dir_record(b"VIDEO_TS", 21, 2048, 0x02));
        img[20 * 2048..20 * 2048 + root_dir.len()].copy_from_slice(&root_dir);

        // Sector 21: VIDEO_TS dir containing multi-extent VTS_01_1.VOB;1 (sectors 25 and 30)
        let mut vts_dir = Vec::new();
        vts_dir.extend_from_slice(&build_iso9660_dir_record(&[0x00], 21, 2048, 0x02));
        vts_dir.extend_from_slice(&build_iso9660_dir_record(&[0x01], 20, 2048, 0x02));
        vts_dir.extend_from_slice(&build_iso9660_dir_record(
            b"VTS_01_1.VOB;1",
            25,
            vob_ext1.len() as u32,
            0x80, // multi-extent!
        ));
        vts_dir.extend_from_slice(&build_iso9660_dir_record(
            b"VTS_01_1.VOB;1",
            30,
            vob_ext2.len() as u32,
            0x00,
        ));
        img[21 * 2048..21 * 2048 + vts_dir.len()].copy_from_slice(&vts_dir);

        img[25 * 2048..25 * 2048 + vob_ext1.len()].copy_from_slice(vob_ext1);
        img[30 * 2048..30 * 2048 + vob_ext2.len()].copy_from_slice(vob_ext2);
        img
    }

    #[tokio::test]
    async fn udf250_metadata_partition_list_stat_and_cross_extent_reads_work() {
        let index_bytes = b"INDX0200-inline-index-payload";
        let mpls_bytes = b"MPLS0200-playlist-bytes";
        let m2ts_p1: Vec<u8> = (0..4096u32).map(|i| (i % 251) as u8).collect();
        let m2ts_p2: Vec<u8> = (0..3000u32).map(|i| ((i + 77) % 251) as u8).collect();

        let iso_bytes =
            build_synthetic_udf250_bluray_iso(index_bytes, mpls_bytes, &m2ts_p1, &m2ts_p2);
        let iso_total_len = iso_bytes.len() as u64;
        let mem = MemoryVfs::with_file("Movies/Dune.iso", iso_bytes);
        let iso_path = VfsPath::parse("Movies/Dune.iso").unwrap();

        let iso_vfs = IsoVfs::open(mem.clone(), iso_path).await.unwrap();
        assert_eq!(iso_vfs.fs_kind(), IsoFilesystemKind::Udf);
        assert_eq!(iso_vfs.volume_label(), Some("DUNE_UHD_BD"));
        assert!(!iso_vfs.capabilities().writable);

        // Verify zero full-ISO download during mount!
        assert!(
            mem.bytes_read() < iso_total_len / 4,
            "mount read too many bytes: {} vs total {}",
            mem.bytes_read(),
            iso_total_len
        );

        // Directory listing + OSTA CS0 16-bit Unicode decoding
        let root_entries = iso_vfs.list_dir(&VfsPath::root()).await.unwrap();
        assert_eq!(root_entries.len(), 1);
        assert_eq!(root_entries[0].path.as_str(), "BDMV");
        assert_eq!(root_entries[0].meta.kind, EntryKind::Dir);

        let bdmv_entries = iso_vfs
            .list_dir(&VfsPath::parse("BDMV").unwrap())
            .await
            .unwrap();
        let names: Vec<&str> = bdmv_entries
            .iter()
            .filter_map(|e| e.path.file_name())
            .collect();
        assert!(names.contains(&"index.bdmv"));
        assert!(names.contains(&"PLAYLIST"));
        assert!(names.contains(&"STREAM"));
        assert!(names.contains(&"日本語.txt"));

        // Inline ICB read + case-insensitive fallback
        let idx = iso_vfs
            .read_file(&VfsPath::parse("bdmv/INDEX.BDMV").unwrap(), 1024)
            .await
            .unwrap();
        assert_eq!(idx.as_ref(), index_bytes);

        let jp = iso_vfs
            .read_file(&VfsPath::parse("BDMV/日本語.txt").unwrap(), 1024)
            .await
            .unwrap();
        assert_eq!(jp.as_ref(), b"utf16-ok");

        // Single-extent LongAd read
        let mpls = iso_vfs
            .read_file(&VfsPath::parse("BDMV/PLAYLIST/00000.mpls").unwrap(), 1024)
            .await
            .unwrap();
        assert_eq!(mpls.as_ref(), mpls_bytes);

        // Multi-extent cross-boundary byte-range read on 00000.m2ts
        let m2ts_path = VfsPath::parse("BDMV/STREAM/00000.m2ts").unwrap();
        let m2ts_meta = iso_vfs.stat(&m2ts_path).await.unwrap();
        assert_eq!(m2ts_meta.kind, EntryKind::File);
        assert_eq!(m2ts_meta.size, (m2ts_p1.len() + m2ts_p2.len()) as u64);
        assert!(m2ts_meta.mtime_ms > 0);

        let cross = iso_vfs.read_range(&m2ts_path, 4090..4110).await.unwrap();
        let mut expected_cross = Vec::new();
        expected_cross.extend_from_slice(&m2ts_p1[4090..4096]);
        expected_cross.extend_from_slice(&m2ts_p2[0..14]);
        assert_eq!(cross.as_ref(), expected_cross.as_slice());

        // Out-of-bounds range clamps cleanly
        let tail = iso_vfs.read_range(&m2ts_path, 7090..99999).await.unwrap();
        assert_eq!(tail.as_ref(), &m2ts_p2[2994..3000]);

        // Read-only write protection
        assert!(iso_vfs
            .write_atomic(&m2ts_path, Bytes::from_static(b"x"))
            .await
            .is_err());
    }

    #[tokio::test]
    async fn iso9660_dvd_multi_extent_and_version_stripping_work() {
        let vob1: Vec<u8> = (0..2048u32).map(|i| (i % 199) as u8).collect();
        let vob2: Vec<u8> = (0..1500u32).map(|i| ((i + 33) % 199) as u8).collect();
        let iso_bytes = build_synthetic_iso9660_dvd_iso(&vob1, &vob2);

        let mem = MemoryVfs::with_file("DVD/Classic.iso", iso_bytes);
        let iso_vfs = IsoVfs::open(mem, VfsPath::parse("DVD/Classic.iso").unwrap())
            .await
            .unwrap();

        assert_eq!(iso_vfs.fs_kind(), IsoFilesystemKind::Iso9660);
        assert_eq!(iso_vfs.volume_label(), Some("CLASSIC_DVD"));

        let vts_entries = iso_vfs
            .list_dir(&VfsPath::parse("VIDEO_TS").unwrap())
            .await
            .unwrap();
        assert_eq!(vts_entries.len(), 1);
        assert_eq!(vts_entries[0].path.as_str(), "VIDEO_TS/VTS_01_1.VOB");
        assert_eq!(vts_entries[0].meta.size, (vob1.len() + vob2.len()) as u64);

        // Cross-extent read spanning both ISO-9660 extents
        let vob_path = VfsPath::parse("video_ts/vts_01_1.vob").unwrap();
        let span = iso_vfs.read_range(&vob_path, 2040..2060).await.unwrap();
        let mut expected = Vec::new();
        expected.extend_from_slice(&vob1[2040..2048]);
        expected.extend_from_slice(&vob2[0..12]);
        assert_eq!(span.as_ref(), expected.as_slice());
    }

    #[tokio::test]
    async fn malformed_and_corrupt_iso_headers_fail_safely_without_panic() {
        // 1. Too-small ISO
        let tiny = MemoryVfs::with_file("tiny.iso", vec![0u8; 1024]);
        assert!(IsoVfs::open(tiny, VfsPath::parse("tiny.iso").unwrap())
            .await
            .is_err());

        // 2. All-0xFF corrupt image (triggers max u32/u64 offsets if unchecked)
        let ff_img = MemoryVfs::with_file("corrupt.iso", vec![0xFFu8; 300 * 2048]);
        assert!(IsoVfs::open(ff_img, VfsPath::parse("corrupt.iso").unwrap())
            .await
            .is_err());

        // 3. Crafted PVD with overflowing root LBA and invalid block size
        let mut bad_pvd = vec![0u8; 20 * 2048];
        let pvd = &mut bad_pvd[16 * 2048..17 * 2048];
        pvd[0] = 1;
        pvd[1..6].copy_from_slice(b"CD001");
        pvd[128..130].copy_from_slice(&2048u16.to_le_bytes());
        pvd[156] = 34;
        pvd[158..162].copy_from_slice(&u32::MAX.to_le_bytes()); // huge LBA
        pvd[166..170].copy_from_slice(&u32::MAX.to_le_bytes()); // huge length
        let mem = MemoryVfs::with_file("bad_pvd.iso", bad_pvd);
        assert!(IsoVfs::open(mem, VfsPath::parse("bad_pvd.iso").unwrap())
            .await
            .is_err());

        // 4. Crafted UDF AVDP with valid checksum but out-of-bounds VDS pointer
        let mut bad_udf = vec![0u8; 260 * 2048];
        let mut avdp = [0u8; 2048];
        avdp[16..20].copy_from_slice(&u32::MAX.to_le_bytes());
        avdp[20..24].copy_from_slice(&u32::MAX.to_le_bytes());
        write_udf_tag(&mut avdp, TAG_AVDP, 256);
        bad_udf[256 * 2048..257 * 2048].copy_from_slice(&avdp);
        let mem = MemoryVfs::with_file("bad_udf.iso", bad_udf);
        assert!(IsoVfs::open(mem, VfsPath::parse("bad_udf.iso").unwrap())
            .await
            .is_err());
    }

    #[tokio::test]
    async fn joliet_svd_preferred_over_pvd_and_decodes_utf16be_filenames() {
        let mut img = vec![0u8; 40 * 2048];
        // Sector 16: PVD pointing to empty root at sector 20
        let pvd = &mut img[16 * 2048..17 * 2048];
        pvd[0] = 1;
        pvd[1..6].copy_from_slice(b"CD001");
        pvd[6] = 1;
        pvd[40..49].copy_from_slice(b"PLAIN_PVD");
        pvd[128..130].copy_from_slice(&2048u16.to_le_bytes());
        let pvd_root = build_iso9660_dir_record(&[0x00], 20, 2048, 0x02);
        pvd[156..156 + pvd_root.len()].copy_from_slice(&pvd_root);

        // Sector 17: Joliet SVD (Level 3: "%/E") pointing to root at sector 21
        let svd = &mut img[17 * 2048..18 * 2048];
        svd[0] = 2;
        svd[1..6].copy_from_slice(b"CD001");
        svd[6] = 1;
        let lbl_utf16: Vec<u8> = "蓝光原盘"
            .encode_utf16()
            .flat_map(u16::to_be_bytes)
            .collect();
        svd[40..40 + lbl_utf16.len()].copy_from_slice(&lbl_utf16);
        svd[88..91].copy_from_slice(b"%/E");
        svd[128..130].copy_from_slice(&2048u16.to_le_bytes());
        let svd_root = build_iso9660_dir_record(&[0x00], 21, 2048, 0x02);
        svd[156..156 + svd_root.len()].copy_from_slice(&svd_root);

        // Sector 18: Terminator
        let term = &mut img[18 * 2048..19 * 2048];
        term[0] = 255;
        term[1..6].copy_from_slice(b"CD001");

        // Sector 21: Joliet root dir containing UTF-16BE "电影.mkv;1" at sector 25
        let payload = b"joliet-payload-bytes";
        let fname_utf16: Vec<u8> = "电影.mkv;1"
            .encode_utf16()
            .flat_map(u16::to_be_bytes)
            .collect();
        let mut dir_buf = Vec::new();
        dir_buf.extend_from_slice(&build_iso9660_dir_record(&[0x00], 21, 2048, 0x02));
        dir_buf.extend_from_slice(&build_iso9660_dir_record(
            &fname_utf16,
            25,
            payload.len() as u32,
            0x00,
        ));
        img[21 * 2048..21 * 2048 + dir_buf.len()].copy_from_slice(&dir_buf);
        img[25 * 2048..25 * 2048 + payload.len()].copy_from_slice(payload);

        let mem = MemoryVfs::with_file("Joliet.iso", img);
        let iso = IsoVfs::open(mem, VfsPath::parse("Joliet.iso").unwrap())
            .await
            .unwrap();
        assert_eq!(iso.fs_kind(), IsoFilesystemKind::Iso9660Joliet);
        assert_eq!(iso.volume_label(), Some("蓝光原盘"));
        let entries = iso.list_dir(&VfsPath::root()).await.unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].path.as_str(), "电影.mkv");
        let got = iso
            .read_file(&VfsPath::parse("电影.mkv").unwrap(), 1024)
            .await
            .unwrap();
        assert_eq!(got.as_ref(), payload);
    }

    #[tokio::test]
    async fn udf_fe_tag261_aed_chain_and_metadata_mirror_fallback_work() {
        let mut img = build_synthetic_udf250_bluray_iso(b"IDX", b"MPLS", b"FIRST!", b"SECOND");
        let part_start = 260usize;

        // 1. Point Metadata Mirror to physical lbn 100 and copy the valid Metadata File EFE there,
        //    then corrupt primary Metadata File EFE at lbn 0 to verify mirror fallback!
        let primary_meta = img[part_start * 2048..(part_start + 1) * 2048].to_vec();
        img[(part_start + 100) * 2048..(part_start + 101) * 2048].copy_from_slice(&primary_meta);
        img[part_start * 2048..part_start * 2048 + 16].fill(0); // corrupt primary metadata FE

        // Update LVD at sector 33 with metadata_mirror_lbn = 100 and recompute tag checksum
        let lvd = &mut img[33 * 2048..34 * 2048];
        lvd[446 + 44..446 + 48].copy_from_slice(&100u32.to_le_bytes());
        write_udf_tag(lvd, TAG_LOGICAL_VOL_DESC, 33);

        // 2. Replace 00000.m2ts (metadata lbn 7) with a classic FE (tag 261) whose LongAd
        //    chains via extent_type=3 to an AED (tag 258) at metadata lbn 10!
        let mut aed = [0u8; 2048];
        aed[20..24].copy_from_slice(&32u32.to_le_bytes()); // L_AD = 2 LongAds
        write_long_ad(&mut aed, 24, 6, 40, 0); // "FIRST!"
        write_long_ad(&mut aed, 40, 6, 50, 0); // "SECOND"
        write_udf_tag(&mut aed, TAG_ALLOC_EXTENT_DESC, 10);
        img[(part_start + 1 + 10) * 2048..(part_start + 1 + 11) * 2048].copy_from_slice(&aed);

        let mut fe = [0u8; 2048];
        fe[27] = UDF_FILE_TYPE_FILE;
        fe[34..36].copy_from_slice(&1u16.to_le_bytes()); // LongAd
        fe[56..64].copy_from_slice(&12u64.to_le_bytes()); // info_len = 12
        fe[168..172].copy_from_slice(&0u32.to_le_bytes()); // L_EA = 0
        fe[172..176].copy_from_slice(&16u32.to_le_bytes()); // L_AD = 16 (single chain AD)
                                                            // extent_type = 3 (top 2 bits = 0xC000_0000) | len 2048 -> part_ref 1, lbn 10
        write_long_ad(&mut fe, 176, 0xC000_0000 | 2048, 10, 1);
        write_udf_tag(&mut fe, TAG_FILE_ENTRY, 7);
        img[(part_start + 1 + 7) * 2048..(part_start + 1 + 8) * 2048].copy_from_slice(&fe);

        let mem = MemoryVfs::with_file("MirrorAed.iso", img);
        let iso = IsoVfs::open(mem, VfsPath::parse("MirrorAed.iso").unwrap())
            .await
            .unwrap();
        let data = iso
            .read_range(&VfsPath::parse("BDMV/STREAM/00000.m2ts").unwrap(), 0..12)
            .await
            .unwrap();
        assert_eq!(data.as_ref(), b"FIRST!SECOND");
    }
}
