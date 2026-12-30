//! Multi-address failover for filesystem sources (SRC-14).
//!
//! A source may list a home NAS address, a Tailscale address and a public
//! address. Construction does not contact the network, so the first backend is
//! simply tried at operation time; when it fails we transparently retry the
//! remaining addresses and remember the one that worked. Writes intentionally
//! stay on the current (or first writable) backend so one `write_atomic` can
//! never be duplicated on two NAS endpoints.
//!
//! Error handling separates **path not found** ([`FailoverErrorClass::NotFound`])
//! from **backend unreachable** ([`FailoverErrorClass::Unreachable`]) and
//! **request-level definite errors** ([`FailoverErrorClass::DefiniteRequestError`]):
//! - Unreachable/transport errors always trigger failover to remaining backends.
//! - Request-level definite errors (e.g. `InvalidArgument`, `Unsupported`) stop
//!   immediately on a verified backend.
//! - `NotFound` behavior on a verified backend is controlled by
//!   [`FailoverNotFoundPolicy`]: mirrored scans can fast-fail via
//!   [`FailoverPolicy::for_scan`], while playback can fall back across
//!   async-replicated mirrors via [`FailoverPolicy::for_playback`].

use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use std::ops::Range;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

use crate::{DirEntry, FileMeta, Vfs, VfsCapabilities, VfsPath};

/// High-level classification of a VFS error for multi-address failover decisions.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FailoverErrorClass {
    /// The backend responded that the requested path does not exist (`ErrorCode::NotFound`).
    NotFound,
    /// The backend gave a definite non-`NotFound` error about the request itself
    /// (invalid argument, unsupported operation, decode failure, cancelled, etc.).
    DefiniteRequestError,
    /// The backend is unreachable or failed at the transport/I/O/auth/server layer.
    Unreachable,
}

/// Controls whether a confirmed `NotFound` from a verified backend stops failover
/// or falls back to alternate configured mirrors.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum FailoverNotFoundPolicy {
    /// Once the active backend has answered successfully, treat `NotFound` as
    /// final without probing remaining addresses (fast-fail for mirrored scans).
    #[default]
    StopOnConfirmedNotFound,
    /// Even when the active backend is verified healthy, fall back to alternate
    /// mirrors on `NotFound` (supports async-replicated NAS / primary-backup playback).
    FallbackOnNotFound,
}

/// Configurable failover policy for [`FailoverVfs`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct FailoverPolicy {
    /// How `ErrorCode::NotFound` is handled once a backend has been verified reachable.
    pub not_found: FailoverNotFoundPolicy,
}

impl FailoverPolicy {
    /// Preset for library scanning and directory mirroring: fast-fail on confirmed `NotFound`
    /// so missing sidecars/files do not incur extra round-trips on alternate addresses.
    pub const fn for_scan() -> Self {
        Self {
            not_found: FailoverNotFoundPolicy::StopOnConfirmedNotFound,
        }
    }

    /// Preset for media playback and remote streaming: fall back to alternate mirrors on
    /// `NotFound` so async-replicated or primary/backup NAS setups can still play files
    /// present on another configured address.
    pub const fn for_playback() -> Self {
        Self {
            not_found: FailoverNotFoundPolicy::FallbackOnNotFound,
        }
    }

    /// Construct a policy with an explicit [`FailoverNotFoundPolicy`].
    pub const fn with_not_found(not_found: FailoverNotFoundPolicy) -> Self {
        Self { not_found }
    }
}

impl Default for FailoverPolicy {
    fn default() -> Self {
        Self::for_scan()
    }
}

/// Classify a [`FiraError`] into [`FailoverErrorClass::NotFound`],
/// [`FailoverErrorClass::DefiniteRequestError`], or [`FailoverErrorClass::Unreachable`].
pub fn classify_failover_error(error: &FiraError) -> FailoverErrorClass {
    match error.code {
        ErrorCode::NotFound => FailoverErrorClass::NotFound,
        ErrorCode::InvalidArgument
        | ErrorCode::Unsupported
        | ErrorCode::NotImplemented
        | ErrorCode::Decode
        | ErrorCode::Cancelled => FailoverErrorClass::DefiniteRequestError,
        ErrorCode::Io
        | ErrorCode::Network
        | ErrorCode::Auth
        | ErrorCode::Database
        | ErrorCode::Plugin
        | ErrorCode::PermissionDenied
        | ErrorCode::RateLimited
        | ErrorCode::Internal => FailoverErrorClass::Unreachable,
    }
}

/// Returns `true` when `error` specifically reports a missing path (`ErrorCode::NotFound`).
pub fn is_not_found_error(error: &FiraError) -> bool {
    matches!(classify_failover_error(error), FailoverErrorClass::NotFound)
}

/// Returns `true` when `error` indicates a transport, I/O, auth, or backend reachability failure.
pub fn is_unreachable_error(error: &FiraError) -> bool {
    matches!(
        classify_failover_error(error),
        FailoverErrorClass::Unreachable
    )
}

/// Whether `error` says something about the request rather than about the
/// address being reachable (includes both `NotFound` and non-`NotFound`
/// request errors; prefer [`classify_failover_error`] when distinguishing them).
pub fn is_definite_answer(error: &FiraError) -> bool {
    !is_unreachable_error(error)
}

/// A VFS that tries several addresses in order according to [`FailoverPolicy`].
pub struct FailoverVfs {
    backends: Vec<Arc<dyn Vfs>>,
    current: AtomicUsize,
    /// Set once the current backend has answered successfully.
    verified: AtomicBool,
    policy: FailoverPolicy,
}

impl FailoverVfs {
    /// Build from at least one backend using the default scan policy
    /// ([`FailoverPolicy::for_scan`]); the first backend is preferred.
    pub fn new(backends: Vec<Arc<dyn Vfs>>) -> Result<Self> {
        Self::with_policy(backends, FailoverPolicy::for_scan())
    }

    /// Build from at least one backend with an explicit [`FailoverPolicy`].
    pub fn with_policy(backends: Vec<Arc<dyn Vfs>>, policy: FailoverPolicy) -> Result<Self> {
        if backends.is_empty() {
            return Err(FiraError::invalid(
                "failover vfs needs at least one backend",
            ));
        }
        Ok(Self {
            backends,
            current: AtomicUsize::new(0),
            verified: AtomicBool::new(false),
            policy,
        })
    }

    fn current(&self) -> usize {
        self.current.load(Ordering::Relaxed) % self.backends.len()
    }

    /// Returns the zero-based index of the currently active backend address.
    pub fn active_backend_index(&self) -> usize {
        self.current()
    }

    /// Returns the total number of configured failover backend addresses.
    pub fn backend_count(&self) -> usize {
        self.backends.len()
    }

    /// Returns the active [`FailoverPolicy`].
    pub fn policy(&self) -> FailoverPolicy {
        self.policy
    }

    /// Returns whether the currently active backend has previously answered successfully.
    pub fn is_active_backend_verified(&self) -> bool {
        self.verified.load(Ordering::Relaxed)
    }

    /// Try backends according to [`FailoverPolicy`], starting at the last known-good one.
    ///
    /// Under [`FailoverNotFoundPolicy::FallbackOnNotFound`], if the verified primary returns
    /// `NotFound` and all remaining reachable mirrors also return `NotFound`, `NotFound` is
    /// returned while keeping the primary marked verified; if a fallback mirror is unreachable,
    /// that last error is propagated to avoid claiming confirmed absence across an unreachable mirror.
    async fn try_read<T, F, Fut>(&self, mut f: F) -> Result<T>
    where
        F: FnMut(Arc<dyn Vfs>) -> Fut,
        Fut: std::future::Future<Output = Result<T>>,
    {
        let start = self.current();
        let start_was_verified = self.verified.load(Ordering::Relaxed);
        let mut last_error = None;
        for step in 0..self.backends.len() {
            let index = (start + step) % self.backends.len();
            match f(self.backends[index].clone()).await {
                Ok(value) => {
                    self.current.store(index, Ordering::Relaxed);
                    self.verified.store(true, Ordering::Relaxed);
                    return Ok(value);
                }
                Err(e) => {
                    if e.code == ErrorCode::Cancelled {
                        return Err(e);
                    }
                    let class = classify_failover_error(&e);
                    if step == 0 {
                        match class {
                            FailoverErrorClass::DefiniteRequestError if start_was_verified => {
                                return Err(e);
                            }
                            FailoverErrorClass::NotFound
                                if start_was_verified
                                    && self.policy.not_found
                                        == FailoverNotFoundPolicy::StopOnConfirmedNotFound =>
                            {
                                return Err(e);
                            }
                            FailoverErrorClass::NotFound if start_was_verified => {
                                // Primary answered `NotFound`, so it is still reachable;
                                // keep `verified` intact while checking alternate mirrors.
                            }
                            FailoverErrorClass::Unreachable => {
                                self.verified.store(false, Ordering::Relaxed);
                            }
                            FailoverErrorClass::NotFound
                            | FailoverErrorClass::DefiniteRequestError => {
                                // Unverified primary returned NotFound or a request error
                                // (e.g. missing mount point on first contact): allow failover.
                                self.verified.store(false, Ordering::Relaxed);
                            }
                        }
                    }
                    last_error = Some(e);
                }
            }
        }
        Err(last_error.unwrap_or_else(|| FiraError::internal("failover vfs has no backend")))
    }

    fn write_backend(&self) -> Arc<dyn Vfs> {
        let current = self.current();
        if self.backends[current].capabilities().writable {
            return self.backends[current].clone();
        }
        self.backends
            .iter()
            .find(|vfs| vfs.capabilities().writable)
            .cloned()
            .unwrap_or_else(|| self.backends[current].clone())
    }
}

#[async_trait]
impl Vfs for FailoverVfs {
    fn kind(&self) -> SourceKind {
        self.backends[self.current()].kind()
    }

    fn active_failover_index(&self) -> Option<usize> {
        Some(self.current())
    }

    fn capabilities(&self) -> VfsCapabilities {
        // The UI only needs one summary. Prefer the current backend, but if it
        // is read-only and another address is writable, expose writable so
        // shared-index writes are still attempted via `write_backend`.
        let current = self.backends[self.current()].capabilities();
        if current.writable {
            current
        } else {
            self.backends
                .iter()
                .map(|vfs| vfs.capabilities())
                .find(|caps| caps.writable)
                .unwrap_or(current)
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let dir = dir.clone();
        self.try_read(move |vfs| {
            let dir = dir.clone();
            async move { vfs.list_dir(&dir).await }
        })
        .await
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        let path = path.clone();
        self.try_read(move |vfs| {
            let path = path.clone();
            async move { vfs.stat(&path).await }
        })
        .await
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        let path = path.clone();
        self.try_read(move |vfs| {
            let path = path.clone();
            let range = range.clone();
            async move { vfs.read_range(&path, range).await }
        })
        .await
    }

    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
        let vfs = self.write_backend();
        vfs.write_atomic(path, data).await
    }

    async fn create_dir_all(&self, path: &VfsPath) -> Result<()> {
        let vfs = self.write_backend();
        vfs.create_dir_all(path).await
    }

    async fn delete_file(&self, path: &VfsPath) -> Result<()> {
        let vfs = self.write_backend();
        vfs.delete_file(path).await
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use crate::local::LocalVfs;
    use fira_types::SourceConfig;

    fn temp_dir(name: &str) -> std::path::PathBuf {
        let dir =
            std::env::temp_dir().join(format!("fira-vfs-failover-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn error_classification_separates_not_found_definite_and_unreachable() {
        let not_found = FiraError::not_found("missing.mkv");
        assert_eq!(
            classify_failover_error(&not_found),
            FailoverErrorClass::NotFound
        );
        assert!(is_not_found_error(&not_found));
        assert!(!is_unreachable_error(&not_found));
        assert!(is_definite_answer(&not_found));

        let invalid = FiraError::invalid("bad range");
        assert_eq!(
            classify_failover_error(&invalid),
            FailoverErrorClass::DefiniteRequestError
        );
        assert!(!is_not_found_error(&invalid));
        assert!(!is_unreachable_error(&invalid));
        assert!(is_definite_answer(&invalid));

        let network = FiraError::new(ErrorCode::Network, "timeout");
        assert_eq!(
            classify_failover_error(&network),
            FailoverErrorClass::Unreachable
        );
        assert!(!is_not_found_error(&network));
        assert!(is_unreachable_error(&network));
        assert!(!is_definite_answer(&network));

        let io_err = FiraError::new(ErrorCode::Io, "connection reset");
        assert_eq!(
            classify_failover_error(&io_err),
            FailoverErrorClass::Unreachable
        );
        assert!(is_unreachable_error(&io_err));
    }

    #[tokio::test]
    async fn missing_first_backend_falls_back_and_remembers_the_second() {
        let first = temp_dir("first");
        let second = temp_dir("second");
        std::fs::write(second.join("track.flac"), b"audio").unwrap();
        std::fs::remove_dir_all(&first).unwrap();

        let vfs = FailoverVfs::new(vec![
            Arc::new(LocalVfs::new(&first).unwrap()) as Arc<dyn Vfs>,
            Arc::new(LocalVfs::new(&second).unwrap()) as Arc<dyn Vfs>,
        ])
        .unwrap();

        let entries = vfs.list_dir(&VfsPath::root()).await.unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].path.as_str(), "track.flac");
        // The second address becomes sticky for later reads.
        let meta = vfs
            .stat(&VfsPath::parse("track.flac").unwrap())
            .await
            .unwrap();
        assert_eq!(meta.size, 5);
        assert_eq!(vfs.current(), 1);

        let _ = std::fs::remove_dir_all(&second);
    }

    #[tokio::test]
    async fn missing_file_on_a_verified_backend_does_not_fail_over() {
        let first = temp_dir("verified-first");
        let second = temp_dir("verified-second");
        std::fs::write(first.join("a.flac"), b"a").unwrap();
        std::fs::write(second.join("b.flac"), b"b").unwrap();
        let vfs = FailoverVfs::with_policy(
            vec![
                Arc::new(LocalVfs::new(&first).unwrap()) as Arc<dyn Vfs>,
                Arc::new(LocalVfs::new(&second).unwrap()) as Arc<dyn Vfs>,
            ],
            FailoverPolicy::for_scan(),
        )
        .unwrap();
        assert_eq!(
            vfs.policy().not_found,
            FailoverNotFoundPolicy::StopOnConfirmedNotFound
        );
        vfs.list_dir(&VfsPath::root()).await.unwrap();
        assert!(vfs.is_active_backend_verified());
        // b.flac only exists on the second address, but the scan policy stops
        // on confirmed NotFound from a verified primary.
        let err = vfs
            .stat(&VfsPath::parse("b.flac").unwrap())
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::NotFound);
        assert_eq!(vfs.current(), 0);
        assert!(vfs.is_active_backend_verified());
        let _ = std::fs::remove_dir_all(&first);
        let _ = std::fs::remove_dir_all(&second);
    }

    #[tokio::test]
    async fn playback_policy_falls_back_to_alternate_mirror_on_not_found() {
        let primary = temp_dir("playback-primary");
        let backup = temp_dir("playback-backup");
        std::fs::write(primary.join("a.mkv"), b"PRIMARY-A").unwrap();
        std::fs::write(backup.join("b.mkv"), b"BACKUP-B!").unwrap();

        let vfs = FailoverVfs::with_policy(
            vec![
                Arc::new(LocalVfs::new(&primary).unwrap()) as Arc<dyn Vfs>,
                Arc::new(LocalVfs::new(&backup).unwrap()) as Arc<dyn Vfs>,
            ],
            FailoverPolicy::for_playback(),
        )
        .unwrap();
        assert_eq!(
            vfs.policy().not_found,
            FailoverNotFoundPolicy::FallbackOnNotFound
        );

        // Verify primary first by reading a.mkv.
        let a_bytes = vfs
            .read_range(&VfsPath::parse("a.mkv").unwrap(), 0..9)
            .await
            .unwrap();
        assert_eq!(&a_bytes[..], b"PRIMARY-A");
        assert_eq!(vfs.active_backend_index(), 0);
        assert!(vfs.is_active_backend_verified());

        // Now request b.mkv, which only exists on the async-replicated backup mirror.
        // Under FallbackOnNotFound, FailoverVfs falls back to mirror 1 and serves it.
        let b_meta = vfs.stat(&VfsPath::parse("b.mkv").unwrap()).await.unwrap();
        assert_eq!(b_meta.size, 9);
        assert_eq!(vfs.active_backend_index(), 1);
        let b_bytes = vfs
            .read_range(&VfsPath::parse("b.mkv").unwrap(), 0..9)
            .await
            .unwrap();
        assert_eq!(&b_bytes[..], b"BACKUP-B!");

        // Requesting a.mkv again seamlessly falls back to primary (index 0).
        let a_again = vfs
            .read_range(&VfsPath::parse("a.mkv").unwrap(), 0..9)
            .await
            .unwrap();
        assert_eq!(&a_again[..], b"PRIMARY-A");
        assert_eq!(vfs.active_backend_index(), 0);

        // A file absent from ALL mirrors returns NotFound while keeping active verified.
        let err = vfs
            .stat(&VfsPath::parse("never-existed.mkv").unwrap())
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::NotFound);
        assert_eq!(vfs.active_backend_index(), 0);
        assert!(vfs.is_active_backend_verified());

        let _ = std::fs::remove_dir_all(&primary);
        let _ = std::fs::remove_dir_all(&backup);
    }

    #[tokio::test]
    async fn definite_non_not_found_error_does_not_fail_over_under_playback_policy() {
        struct CountingDefiniteErrorVfs {
            reads: AtomicUsize,
        }

        #[async_trait]
        impl Vfs for CountingDefiniteErrorVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }

            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }

            async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
                Ok(Vec::new())
            }

            async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
                self.reads.fetch_add(1, Ordering::Relaxed);
                Err(FiraError::invalid("malformed share path"))
            }

            async fn read_range(&self, _path: &VfsPath, _range: Range<u64>) -> Result<Bytes> {
                self.reads.fetch_add(1, Ordering::Relaxed);
                Err(FiraError::unsupported("range not supported"))
            }

            async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }

            async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }
        }

        struct CountingBackupVfs {
            calls: Arc<AtomicUsize>,
        }

        #[async_trait]
        impl Vfs for CountingBackupVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }

            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }

            async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
                self.calls.fetch_add(1, Ordering::Relaxed);
                Ok(Vec::new())
            }

            async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
                self.calls.fetch_add(1, Ordering::Relaxed);
                Ok(FileMeta {
                    kind: crate::EntryKind::File,
                    size: 10,
                    mtime_ms: 0,
                })
            }

            async fn read_range(&self, _path: &VfsPath, _range: Range<u64>) -> Result<Bytes> {
                self.calls.fetch_add(1, Ordering::Relaxed);
                Ok(Bytes::from_static(b"0123456789"))
            }

            async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }

            async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }
        }

        let backup_calls = Arc::new(AtomicUsize::new(0));
        let vfs = FailoverVfs::with_policy(
            vec![
                Arc::new(CountingDefiniteErrorVfs {
                    reads: AtomicUsize::new(0),
                }) as Arc<dyn Vfs>,
                Arc::new(CountingBackupVfs {
                    calls: backup_calls.clone(),
                }) as Arc<dyn Vfs>,
            ],
            FailoverPolicy::for_playback(),
        )
        .unwrap();

        // Mark primary as verified.
        vfs.list_dir(&VfsPath::root()).await.unwrap();
        assert!(vfs.is_active_backend_verified());

        // InvalidArgument / Unsupported are definite request errors, not NotFound or Unreachable:
        // backup mirror must NOT be probed even under FallbackOnNotFound.
        let err = vfs
            .stat(&VfsPath::parse("movie.mkv").unwrap())
            .await
            .unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidArgument);
        assert_eq!(backup_calls.load(Ordering::Relaxed), 0);
        assert_eq!(vfs.active_backend_index(), 0);
    }

    #[tokio::test]
    async fn open_with_policy_wires_scan_vs_playback_failover_semantics() {
        let primary = temp_dir("open-policy-primary");
        let backup = temp_dir("open-policy-backup");
        std::fs::write(primary.join("only_primary.mkv"), b"1111").unwrap();
        std::fs::write(backup.join("only_backup.mkv"), b"2222").unwrap();

        let cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "NAS Mirrors".to_string(),
            addresses: vec![
                primary.to_string_lossy().into_owned(),
                backup.to_string_lossy().into_owned(),
            ],
            root_path: String::new(),
            credential_ref: None,
            options: std::collections::BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };

        let scan_vfs = crate::open_with_policy(&cfg, None, FailoverPolicy::for_scan()).unwrap();
        scan_vfs.list_dir(&VfsPath::root()).await.unwrap();
        assert_eq!(
            scan_vfs
                .stat(&VfsPath::parse("only_backup.mkv").unwrap())
                .await
                .unwrap_err()
                .code,
            ErrorCode::NotFound
        );

        let playback_vfs =
            crate::open_with_policy(&cfg, None, FailoverPolicy::for_playback()).unwrap();
        playback_vfs.list_dir(&VfsPath::root()).await.unwrap();
        let data = playback_vfs
            .read_range(&VfsPath::parse("only_backup.mkv").unwrap(), 0..4)
            .await
            .unwrap();
        assert_eq!(&data[..], b"2222");
        assert_eq!(playback_vfs.active_failover_index(), Some(1));

        let _ = std::fs::remove_dir_all(&primary);
        let _ = std::fs::remove_dir_all(&backup);
    }

    #[test]
    fn rejects_empty_backend_list() {
        assert!(FailoverVfs::new(Vec::new()).is_err());
        assert!(FailoverVfs::with_policy(Vec::new(), FailoverPolicy::for_playback()).is_err());
    }

    struct TimeoutErrorVfs;

    #[async_trait]
    impl Vfs for TimeoutErrorVfs {
        fn kind(&self) -> SourceKind {
            SourceKind::Smb
        }

        fn capabilities(&self) -> VfsCapabilities {
            VfsCapabilities {
                writable: false,
                watch: false,
                reliable_dir_mtime: false,
                suggested_concurrency: 2,
            }
        }

        async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
            Err(FiraError::new(
                ErrorCode::Network,
                "smb connect timed out after 8s",
            ))
        }

        async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
            Err(FiraError::new(
                ErrorCode::Network,
                "smb connect timed out after 8s",
            ))
        }

        async fn read_range(&self, _path: &VfsPath, _range: Range<u64>) -> Result<Bytes> {
            Err(FiraError::new(
                ErrorCode::Network,
                "smb connect timed out after 8s",
            ))
        }

        async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }

        async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
            Err(FiraError::unsupported("read-only"))
        }
    }

    #[tokio::test]
    async fn network_timeout_fails_over_and_exposes_active_failover_index() {
        let backup = temp_dir("timeout-backup");
        std::fs::write(backup.join("movie.mkv"), b"hello-4k").unwrap();

        let vfs = FailoverVfs::new(vec![
            Arc::new(TimeoutErrorVfs) as Arc<dyn Vfs>,
            Arc::new(LocalVfs::new(&backup).unwrap()) as Arc<dyn Vfs>,
        ])
        .unwrap();

        assert_eq!(vfs.backend_count(), 2);
        assert_eq!(vfs.active_failover_index(), Some(0));

        let data = vfs
            .read_range(&VfsPath::parse("movie.mkv").unwrap(), 0..8)
            .await
            .unwrap();
        assert_eq!(&data[..], b"hello-4k");
        assert_eq!(vfs.active_backend_index(), 1);
        assert_eq!(vfs.active_failover_index(), Some(1));

        let _ = std::fs::remove_dir_all(&backup);
    }

    #[tokio::test]
    async fn verified_backend_becoming_unreachable_fails_over_under_both_policies() {
        struct FlakyPrimaryVfs {
            fail_network: AtomicBool,
        }

        #[async_trait]
        impl Vfs for FlakyPrimaryVfs {
            fn kind(&self) -> SourceKind {
                SourceKind::Smb
            }

            fn capabilities(&self) -> VfsCapabilities {
                VfsCapabilities {
                    writable: false,
                    watch: false,
                    reliable_dir_mtime: false,
                    suggested_concurrency: 2,
                }
            }

            async fn list_dir(&self, _dir: &VfsPath) -> Result<Vec<DirEntry>> {
                if self.fail_network.load(Ordering::Relaxed) {
                    return Err(FiraError::new(ErrorCode::Network, "primary dropped"));
                }
                Ok(Vec::new())
            }

            async fn stat(&self, _path: &VfsPath) -> Result<FileMeta> {
                if self.fail_network.load(Ordering::Relaxed) {
                    return Err(FiraError::new(ErrorCode::Network, "primary dropped"));
                }
                Err(FiraError::not_found("missing"))
            }

            async fn read_range(&self, _path: &VfsPath, _range: Range<u64>) -> Result<Bytes> {
                Err(FiraError::new(ErrorCode::Network, "primary dropped"))
            }

            async fn write_atomic(&self, _path: &VfsPath, _data: Bytes) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }

            async fn create_dir_all(&self, _path: &VfsPath) -> Result<()> {
                Err(FiraError::unsupported("read-only"))
            }
        }

        let backup = temp_dir("flaky-backup");
        std::fs::write(backup.join("film.mkv"), b"FALLBACK").unwrap();

        for policy in [FailoverPolicy::for_scan(), FailoverPolicy::for_playback()] {
            let primary = Arc::new(FlakyPrimaryVfs {
                fail_network: AtomicBool::new(false),
            });
            let vfs = FailoverVfs::with_policy(
                vec![
                    primary.clone() as Arc<dyn Vfs>,
                    Arc::new(LocalVfs::new(&backup).unwrap()) as Arc<dyn Vfs>,
                ],
                policy,
            )
            .unwrap();

            // Verify primary first.
            vfs.list_dir(&VfsPath::root()).await.unwrap();
            assert!(vfs.is_active_backend_verified());

            // Now primary becomes unreachable -> MUST fail over under both scan and playback policies.
            primary.fail_network.store(true, Ordering::Relaxed);
            let data = vfs
                .read_range(&VfsPath::parse("film.mkv").unwrap(), 0..8)
                .await
                .unwrap();
            assert_eq!(&data[..], b"FALLBACK");
            assert_eq!(vfs.active_backend_index(), 1);
            assert!(vfs.is_active_backend_verified());
        }

        let _ = std::fs::remove_dir_all(&backup);
    }
}
