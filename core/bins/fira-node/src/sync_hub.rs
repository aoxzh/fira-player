// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Remote Sync Hub (`NOD-04`), wire-compatible with `fira-sync::HttpSyncChannel`.
//!
//! Persistence layout under `<data_dir>/sync/`:
//! ```text
//! <data_dir>/sync/
//!   <device_id>/
//!     ops.log.zst   # zstd-compressed stream of [SyncLogHeader][SyncOp]... CBOR objects
//! ```
//!
//! Every write is performed atomically via temp file + `sync_all` + rename, so readers
//! and crashes never observe partial or corrupted log files.

use fira_sync::channel::{SyncLogHeader, COMPRESSION_LEVEL, FORMAT_VERSION};
use fira_sync::{
    Hlc, HttpPullRequest, HttpPullResponse, HttpPushRequest, HttpPushResponse, SyncOp,
};
use fira_types::{ErrorCode, FiraError, Result};
use std::collections::{HashMap, HashSet};
use std::io::{Cursor, Read};
use std::path::{Path, PathBuf};
use tokio::sync::RwLock;
use tracing::warn;

const DEVICE_LOG_FILENAME: &str = "ops.log.zst";

/// Maximum permitted compressed sync log file size on disk (16 MiB).
pub const MAX_SYNC_LOG_COMPRESSED_BYTES: u64 = 16 * 1024 * 1024;
/// Maximum permitted decompressed sync log size in memory (32 MiB) to prevent zstd zip-bomb OOM.
pub const MAX_SYNC_LOG_DECOMPRESSED_BYTES: usize = 32 * 1024 * 1024;

/// Persistent HTTP sync hub serving `/api/sync/v1/*`.
pub struct SyncHub {
    root_dir: PathBuf,
    io_lock: RwLock<()>,
}

impl SyncHub {
    /// Open or initialize the sync storage directory `<data_dir>/sync`.
    pub fn open(data_dir: &Path) -> Result<Self> {
        let root_dir = data_dir.join("sync");
        std::fs::create_dir_all(&root_dir)?;
        Ok(Self {
            root_dir,
            io_lock: RwLock::new(()),
        })
    }

    /// Root sync storage directory.
    pub fn root_dir(&self) -> &Path {
        &self.root_dir
    }

    /// Validate a device ID so it cannot escape `<data_dir>/sync/`.
    pub fn validate_device_id(device_id: &str) -> Result<&str> {
        let trimmed = device_id.trim();
        if trimmed.is_empty()
            || trimmed != device_id
            || trimmed.len() > 128
            || trimmed.starts_with('.')
            || trimmed.contains("..")
            || trimmed.contains('/')
            || trimmed.contains('\\')
            || trimmed.contains('\0')
            || !trimmed
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'))
        {
            return Err(FiraError::invalid(
                "invalid device_id: must be 1..=128 safe ASCII characters without path separators",
            ));
        }
        Ok(trimmed)
    }

    /// Handle `POST /api/sync/v1/push`.
    pub async fn push(&self, req: HttpPushRequest) -> Result<HttpPushResponse> {
        let device_id = Self::validate_device_id(&req.device_id)?.to_string();
        if req.ops.is_empty() {
            return Ok(HttpPushResponse { accepted: 0 });
        }

        let _guard = self.io_lock.write().await;
        let root_dir = self.root_dir.clone();
        let ops = req.ops;

        let accepted = tokio::task::spawn_blocking(move || -> Result<usize> {
            let device_dir = root_dir.join(&device_id);
            std::fs::create_dir_all(&device_dir)?;
            let log_path = device_dir.join(DEVICE_LOG_FILENAME);

            let (mut existing, created_at_ms) = if log_path.exists() {
                match read_device_log(&log_path) {
                    Ok((hdr, ops)) => (ops, hdr.created_at_ms),
                    Err(err) => {
                        warn!(device = %device_id, error = %err, "resetting unreadable sync log");
                        (Vec::new(), fira_types::now_ms())
                    }
                }
            } else {
                (Vec::new(), fira_types::now_ms())
            };

            let mut seen_hlcs: HashSet<String> =
                existing.iter().map(|op| op.hlc.to_string()).collect();
            let mut newly_added = 0usize;
            for op in ops {
                let key = op.hlc.to_string();
                if seen_hlcs.insert(key) {
                    existing.push(op);
                    newly_added += 1;
                }
            }

            if newly_added > 0 || !log_path.exists() {
                existing.sort_by(|a, b| a.hlc.cmp(&b.hlc));
                let header = SyncLogHeader {
                    format_version: FORMAT_VERSION,
                    device_id: device_id.clone(),
                    created_at_ms,
                };
                let encoded = encode_log(&header, &existing)?;
                write_atomic(&log_path, &encoded)?;
            }

            Ok(newly_added)
        })
        .await
        .map_err(|e| FiraError::internal(format!("sync push task join error: {e}")))??;

        Ok(HttpPushResponse { accepted })
    }

    /// Handle `POST /api/sync/v1/pull`.
    pub async fn pull(&self, req: HttpPullRequest) -> Result<HttpPullResponse> {
        let requester = Self::validate_device_id(&req.device_id)?.to_string();
        let cursors: HashMap<String, Hlc> = req.since.into_iter().collect();
        let root_dir = self.root_dir.clone();

        let _guard = self.io_lock.read().await;
        let ops = tokio::task::spawn_blocking(move || -> Result<Vec<SyncOp>> {
            let mut collected = Vec::new();
            let entries = match std::fs::read_dir(&root_dir) {
                Ok(e) => e,
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
                Err(err) => return Err(err.into()),
            };

            for entry in entries {
                let entry = entry?;
                let file_type = entry.file_type()?;
                if !file_type.is_dir() {
                    continue;
                }
                let name = entry.file_name();
                let Some(remote_device) = name.to_str() else {
                    continue;
                };
                if remote_device.starts_with('.') || remote_device == requester {
                    continue;
                }

                let log_path = entry.path().join(DEVICE_LOG_FILENAME);
                if !log_path.exists() {
                    continue;
                }

                let device_ops = match read_device_log(&log_path) {
                    Ok((_, ops)) => ops,
                    Err(err) => {
                        warn!(device = %remote_device, error = %err, "skipping unreadable sync log");
                        continue;
                    }
                };

                let dir_cursor = cursors.get(remote_device);
                for op in device_ops {
                    if op.hlc.device == requester {
                        continue;
                    }
                    let cursor = dir_cursor.or_else(|| cursors.get(&op.hlc.device));
                    if let Some(since_hlc) = cursor {
                        if op.hlc <= *since_hlc {
                            continue;
                        }
                    }
                    collected.push(op);
                }
            }

            collected.sort_by(|a, b| a.hlc.cmp(&b.hlc));
            Ok(collected)
        })
        .await
        .map_err(|e| FiraError::internal(format!("sync pull task join error: {e}")))??;

        Ok(HttpPullResponse { ops })
    }

    /// List known device IDs that have pushed logs to this sync hub.
    pub async fn list_devices(&self) -> Result<Vec<String>> {
        let root_dir = self.root_dir.clone();
        let _guard = self.io_lock.read().await;
        tokio::task::spawn_blocking(move || -> Result<Vec<String>> {
            let mut devices = Vec::new();
            let entries = match std::fs::read_dir(&root_dir) {
                Ok(e) => e,
                Err(err) if err.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
                Err(err) => return Err(err.into()),
            };
            for entry in entries {
                let entry = entry?;
                if !entry.file_type()?.is_dir() {
                    continue;
                }
                if let Some(name) = entry.file_name().to_str() {
                    if !name.starts_with('.') {
                        devices.push(name.to_string());
                    }
                }
            }
            devices.sort();
            Ok(devices)
        })
        .await
        .map_err(|e| FiraError::internal(format!("sync devices task join error: {e}")))?
    }
}

fn encode_log(header: &SyncLogHeader, ops: &[SyncOp]) -> Result<Vec<u8>> {
    let mut raw = Vec::new();
    ciborium::into_writer(header, &mut raw)
        .map_err(|e| FiraError::internal(format!("encode sync header: {e}")))?;
    for op in ops {
        ciborium::into_writer(op, &mut raw)
            .map_err(|e| FiraError::internal(format!("encode sync op: {e}")))?;
    }
    zstd::bulk::compress(&raw, COMPRESSION_LEVEL)
        .map_err(|e| FiraError::internal(format!("compress sync log: {e}")))
}

/// Decompress a zstd-encoded sync log with a strict output byte cap to prevent zip-bomb OOM.
pub fn decode_zstd_bounded(compressed: &[u8], max_bytes: usize) -> Result<Vec<u8>> {
    let decoder = zstd::stream::read::Decoder::new(Cursor::new(compressed))
        .map_err(|e| FiraError::internal(format!("init zstd decoder: {e}")))?;
    let limit = (max_bytes as u64).saturating_add(1);
    let mut raw = Vec::new();
    decoder
        .take(limit)
        .read_to_end(&mut raw)
        .map_err(|e| FiraError::internal(format!("decompress sync log: {e}")))?;
    if raw.len() > max_bytes {
        return Err(FiraError::new(
            ErrorCode::InvalidArgument,
            format!("sync log exceeds maximum decompressed size ({max_bytes} bytes)"),
        ));
    }
    Ok(raw)
}

fn read_device_log(path: &Path) -> Result<(SyncLogHeader, Vec<SyncOp>)> {
    let meta = std::fs::metadata(path)?;
    if meta.len() > MAX_SYNC_LOG_COMPRESSED_BYTES {
        return Err(FiraError::new(
            ErrorCode::InvalidArgument,
            format!(
                "compressed sync log exceeds maximum size ({MAX_SYNC_LOG_COMPRESSED_BYTES} bytes)"
            ),
        ));
    }
    let compressed = std::fs::read(path)?;
    let raw = decode_zstd_bounded(&compressed, MAX_SYNC_LOG_DECOMPRESSED_BYTES)?;
    let mut cursor = Cursor::new(raw.as_slice());
    let header: SyncLogHeader = ciborium::from_reader(&mut cursor)
        .map_err(|e| FiraError::internal(format!("decode sync header: {e}")))?;
    if header.format_version > FORMAT_VERSION {
        return Ok((header, Vec::new()));
    }
    let mut ops = Vec::new();
    while (cursor.position() as usize) < raw.len() {
        let op: SyncOp = ciborium::from_reader(&mut cursor)
            .map_err(|e| FiraError::internal(format!("decode sync op: {e}")))?;
        ops.push(op);
    }
    Ok((header, ops))
}

fn write_atomic(target: &Path, bytes: &[u8]) -> Result<()> {
    let parent = target
        .parent()
        .ok_or_else(|| FiraError::invalid("atomic write target has no parent"))?;
    let tmp_name = format!(".tmp-{}", uuid::Uuid::new_v4().simple());
    let tmp_path = parent.join(tmp_name);

    {
        use std::io::Write as _;
        let mut file = std::fs::File::create(&tmp_path)?;
        file.write_all(bytes)?;
        file.sync_all()?;
    }

    if let Err(err) = std::fs::rename(&tmp_path, target) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(err.into());
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_sync::{EntityKind, HlcClock};
    use serde_json::json;

    fn temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_node_sync_{label}_{}",
            uuid::Uuid::new_v4().simple()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn rejects_path_traversal_device_ids() {
        assert!(SyncHub::validate_device_id("../escape").is_err());
        assert!(SyncHub::validate_device_id(".hidden").is_err());
        assert!(SyncHub::validate_device_id("dev/a").is_err());
        assert!(SyncHub::validate_device_id("dev\\a").is_err());
        assert!(SyncHub::validate_device_id("").is_err());
        assert!(SyncHub::validate_device_id("dev-iphone_15.local").is_ok());
    }

    #[tokio::test]
    async fn push_pull_dedup_and_cursor_filtering() {
        let dir = temp_dir("roundtrip");
        let hub = SyncHub::open(&dir).unwrap();

        let mut clock_a = HlcClock::new("dev-a");
        let t1 = clock_a.tick(1000);
        let t2 = clock_a.tick(2000);
        let op1 = SyncOp {
            hlc: t1.clone(),
            entity: EntityKind::WatchProgress,
            entity_id: "movie:1".into(),
            field: "position_ms".into(),
            value: Some(json!(42000)),
        };
        let op2 = SyncOp {
            hlc: t2.clone(),
            entity: EntityKind::WatchProgress,
            entity_id: "movie:1".into(),
            field: "is_watched".into(),
            value: Some(json!(true)),
        };

        let r1 = hub
            .push(HttpPushRequest {
                device_id: "dev-a".into(),
                ops: vec![op1.clone(), op2.clone()],
            })
            .await
            .unwrap();
        assert_eq!(r1.accepted, 2);

        // Re-pushing the same ops is idempotent (0 newly accepted).
        let r2 = hub
            .push(HttpPushRequest {
                device_id: "dev-a".into(),
                ops: vec![op1.clone()],
            })
            .await
            .unwrap();
        assert_eq!(r2.accepted, 0);

        // Device A pulling sees none of its own ops.
        let self_pull = hub
            .pull(HttpPullRequest {
                device_id: "dev-a".into(),
                since: vec![],
            })
            .await
            .unwrap();
        assert!(self_pull.ops.is_empty());

        // Device B pulling from scratch receives both ops sorted by HLC.
        let full_pull = hub
            .pull(HttpPullRequest {
                device_id: "dev-b".into(),
                since: vec![],
            })
            .await
            .unwrap();
        assert_eq!(full_pull.ops, vec![op1.clone(), op2.clone()]);

        // Device B pulling with cursor at t1 receives only op2.
        let delta_pull = hub
            .pull(HttpPullRequest {
                device_id: "dev-b".into(),
                since: vec![("dev-a".into(), t1)],
            })
            .await
            .unwrap();
        assert_eq!(delta_pull.ops, vec![op2]);

        let devices = hub.list_devices().await.unwrap();
        assert_eq!(devices, vec!["dev-a".to_string()]);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn decode_zstd_bounded_rejects_oversized_payload_zip_bomb() {
        // 2 MiB of zeros compresses to only a few dozen bytes with zstd.
        let zeros = vec![0u8; 2 * 1024 * 1024];
        let bomb = zstd::bulk::compress(&zeros, COMPRESSION_LEVEL).unwrap();
        assert!(bomb.len() < 4096);

        let err = decode_zstd_bounded(&bomb, 64 * 1024).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidArgument);
        assert!(err.message.contains("exceeds maximum decompressed size"));

        // Payload within cap decompresses cleanly.
        let small = vec![42u8; 4096];
        let compressed = zstd::bulk::compress(&small, COMPRESSION_LEVEL).unwrap();
        assert_eq!(decode_zstd_bounded(&compressed, 64 * 1024).unwrap(), small);
    }
}
