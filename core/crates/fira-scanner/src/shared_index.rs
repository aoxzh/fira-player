// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! NAS 共享扫描索引（`.fira/index`，复用自 Lekis LIB-05）。
//!
//! 第一台扫描完的设备把目录内视频的文件名解析、NFO 解析与轻量容器探针结果
//! 写入 `<共享根目录>/.fira/index/<目录路径哈希>.cbor.zst`；
//! 其他设备接入同一 SMB / WebDAV / NFS / SFTP 源时直接校验 `(size, mtime_ms)` 复用，
//! 跳过跨网 NFO 读取与容器头尾探测。

use crate::filename::ParsedFilename;
use crate::nfo::ParsedNfo;
use bytes::Bytes;
use fira_types::{now_ms, ErrorCode, FiraError, Result, VideoProbeInfo};
use fira_vfs::{Vfs, VfsPath};
use serde::{Deserialize, Serialize};
use std::io::Cursor;

/// 共享元数据目录名。
pub const SHARED_DIR: &str = ".fira";
/// 共享索引子目录名。
pub const INDEX_DIR: &str = "index";
/// 分片格式版本号；遇到更高版本时忽略该分片并回退常规扫描。
pub const FORMAT_VERSION: u16 = 1;
/// zstd 压缩级别（元数据优先压缩速度）。
const COMPRESSION_LEVEL: i32 = 3;
/// 分片后缀。
const SHARD_SUFFIX: &str = ".cbor.zst";
/// 单个分片最大读取字节数（16 MiB），防止损坏文件撑爆内存。
const MAX_SHARD_BYTES: u64 = 16 * 1024 * 1024;

/// 共享索引分片头。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShardHeader {
    /// 格式版本号。
    pub format_version: u16,
    /// 该分片对应的目录相对路径（空串表示源根目录）。
    pub dir: String,
    /// 写入时目录的 mtime（毫秒）。
    pub dir_mtime_ms: i64,
    /// 写入设备 ID。
    pub written_by: String,
    /// 写入时间戳（Unix 毫秒）。
    pub written_at_ms: i64,
    /// 当前目录及相关祖先 `.nfo` 文件的 `(name, size, mtime_ms)` 指纹；变化时立即失效旧 NFO 缓存。
    #[serde(default)]
    pub nfo_fingerprint: Option<u64>,
}

/// 单个视频文件的共享索引条目。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ShardEntry {
    /// 文件名（不含目录）。
    pub name: String,
    /// 文件大小（字节）。
    pub size: u64,
    /// 修改时间（Unix 毫秒）。
    pub mtime_ms: i64,
    /// 文件名解析结果。
    pub parsed: ParsedFilename,
    /// 同名或目录级 `movie.nfo` 解析结果。
    pub nfo: Option<ParsedNfo>,
    /// 剧集目录 `tvshow.nfo` 解析结果。
    pub series_nfo: Option<ParsedNfo>,
    /// 分季目录 `season.nfo` 解析结果。
    #[serde(default)]
    pub season_nfo: Option<ParsedNfo>,
    /// 轻量容器探测结果。
    pub probe: Option<VideoProbeInfo>,
}

/// 共享索引目录路径（`.fira/index`）。
pub fn index_dir() -> VfsPath {
    VfsPath::root().join(SHARED_DIR).join(INDEX_DIR)
}

/// 指定目录对应的分片路径（`.fira/index/<fnv1a>.cbor.zst`）。
pub fn shard_path(dir: &VfsPath) -> VfsPath {
    index_dir().join(&format!("{:016x}{SHARD_SUFFIX}", fnv1a(dir.as_str())))
}

fn fnv1a(s: &str) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in s.as_bytes() {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x0100_0000_01b3);
    }
    hash
}

/// 编码单个分片为 zstd 压缩的 CBOR 流：`[ShardHeader][ShardEntry]...`。
pub fn encode_shard(header: &ShardHeader, entries: &[ShardEntry]) -> Result<Vec<u8>> {
    let mut raw = Vec::with_capacity(entries.len() * 256 + 128);
    ciborium::ser::into_writer(header, &mut raw)
        .map_err(|e| FiraError::internal(format!("encode shared index header: {e}")))?;
    for entry in entries {
        ciborium::ser::into_writer(entry, &mut raw)
            .map_err(|e| FiraError::internal(format!("encode shared index entry: {e}")))?;
    }
    zstd::bulk::compress(&raw, COMPRESSION_LEVEL)
        .map_err(|e| FiraError::internal(format!("compress shared index shard: {e}")))
}

/// 解码分片；格式版本高于 [`FORMAT_VERSION`] 时返回 `Ok(None)`；尾部截断保留前面已解出的条目。
pub fn decode_shard(compressed: &[u8]) -> Result<Option<(ShardHeader, Vec<ShardEntry>)>> {
    let raw = zstd::stream::decode_all(Cursor::new(compressed)).map_err(|e| {
        FiraError::new(
            ErrorCode::Decode,
            format!("decompress shared index shard: {e}"),
        )
    })?;
    let mut cursor = Cursor::new(raw.as_slice());
    let header: ShardHeader = ciborium::de::from_reader(&mut cursor).map_err(|e| {
        FiraError::new(
            ErrorCode::Decode,
            format!("decode shared index header: {e}"),
        )
    })?;
    if header.format_version > FORMAT_VERSION {
        return Ok(None);
    }
    let mut entries = Vec::new();
    while (cursor.position() as usize) < raw.len() {
        match ciborium::de::from_reader::<ShardEntry, _>(&mut cursor) {
            Ok(entry) => entries.push(entry),
            Err(err) => {
                tracing::warn!(
                    target: "fira_scanner::shared_index",
                    dir = %header.dir,
                    parsed = entries.len(),
                    error = %fira_vfs::redact_url_credentials(&err.to_string()),
                    "truncated or corrupt shard tail; keeping decoded entries"
                );
                break;
            }
        }
    }
    Ok(Some((header, entries)))
}

/// 原子写入一个目录分片；只读共享返回 [`ErrorCode::PermissionDenied`]。
pub async fn write_shard(
    vfs: &dyn Vfs,
    dir: &VfsPath,
    dir_mtime_ms: i64,
    written_by: &str,
    entries: &[ShardEntry],
) -> Result<()> {
    write_shard_with_nfo_fingerprint(vfs, dir, dir_mtime_ms, None, written_by, entries).await
}

/// 原子写入一个带目录 `.nfo` 指纹的分片；只读共享返回 [`ErrorCode::PermissionDenied`]。
pub async fn write_shard_with_nfo_fingerprint(
    vfs: &dyn Vfs,
    dir: &VfsPath,
    dir_mtime_ms: i64,
    nfo_fingerprint: Option<u64>,
    written_by: &str,
    entries: &[ShardEntry],
) -> Result<()> {
    if !vfs.capabilities().writable {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            format!("shared index is read-only for {:?}", dir.as_str()),
        ));
    }
    let header = ShardHeader {
        format_version: FORMAT_VERSION,
        dir: dir.as_str().to_string(),
        dir_mtime_ms,
        written_by: written_by.to_string(),
        written_at_ms: now_ms(),
        nfo_fingerprint,
    };
    let path = shard_path(dir);
    if let Some(parent) = path.parent() {
        vfs.create_dir_all(&parent).await?;
    }
    let encoded = encode_shard(&header, entries)?;
    vfs.write_atomic(&path, Bytes::from(encoded)).await?;
    tracing::debug!(
        target: "fira_scanner::shared_index",
        path = %path.as_str(),
        entries = entries.len(),
        "wrote shared index shard"
    );
    Ok(())
}

/// 读取一个目录分片；分片不存在、版本过高或损坏时返回 `Ok(None)` 并记录日志。
pub async fn read_shard(
    vfs: &dyn Vfs,
    dir: &VfsPath,
) -> Result<Option<(ShardHeader, Vec<ShardEntry>)>> {
    let path = shard_path(dir);
    let data = match vfs.read_range(&path, 0..MAX_SHARD_BYTES).await {
        Ok(b) if !b.is_empty() => b,
        Ok(_) => return Ok(None),
        Err(err) if err.code == ErrorCode::NotFound => return Ok(None),
        Err(err) => {
            tracing::debug!(
                target: "fira_scanner::shared_index",
                path = %path.as_str(),
                error = %fira_vfs::redact_url_credentials(&err.to_string()),
                "failed to read shared index shard"
            );
            return Ok(None);
        }
    };
    match decode_shard(&data) {
        Ok(Some((header, entries))) if header.dir == dir.as_str() => Ok(Some((header, entries))),
        Ok(_) => Ok(None),
        Err(err) => {
            tracing::warn!(
                target: "fira_scanner::shared_index",
                path = %path.as_str(),
                error = %fira_vfs::redact_url_credentials(&err.to_string()),
                "ignoring corrupt shared index shard"
            );
            Ok(None)
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use crate::filename::parse_video_filename;
    use fira_types::VideoProbeInfo;

    #[test]
    fn roundtrip_encode_and_decode_shard() {
        let header = ShardHeader {
            format_version: FORMAT_VERSION,
            dir: "Movies/SciFi".into(),
            dir_mtime_ms: 1_700_000_000_000,
            written_by: "dev-1".into(),
            written_at_ms: 1_700_000_001_000,
            nfo_fingerprint: Some(42),
        };
        let entry = ShardEntry {
            name: "Dune (2021) 2160p HDR10.mkv".into(),
            size: 12_345_678,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename("Dune (2021) 2160p HDR10.mkv", Some("SciFi")),
            nfo: None,
            series_nfo: None,
            season_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 9_300_000,
                width: Some(3840),
                height: Some(2160),
                ..VideoProbeInfo::default()
            }),
        };
        let blob = encode_shard(&header, std::slice::from_ref(&entry)).unwrap();
        let (decoded_hdr, decoded_entries) = decode_shard(&blob).unwrap().unwrap();
        assert_eq!(decoded_hdr, header);
        assert_eq!(decoded_entries, vec![entry]);
    }

    #[test]
    fn future_version_shard_is_ignored() {
        let header = ShardHeader {
            format_version: FORMAT_VERSION + 1,
            dir: String::new(),
            dir_mtime_ms: 0,
            written_by: "future".into(),
            written_at_ms: 0,
            nfo_fingerprint: None,
        };
        let blob = encode_shard(&header, &[]).unwrap();
        assert!(decode_shard(&blob).unwrap().is_none());
    }
}
