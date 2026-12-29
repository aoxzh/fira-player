//! NFSv3（SRC-08，P1）：基于 `nfs3_client` 的纯 Rust 实现。
//!
//! 覆盖 Linux NAS（群晖的 NFS 导出、TrueNAS、OpenMediaVault……）和各类
//! 内网文件服务器。只做 **NFSv3**：v4 的协议完全不一样（有会话、有 OPEN/CLOSE），
//! 这个 crate 不支持，真遇到 v4-only 的服务器需要另找库。
//!
//! 要点：
//! - **地址**：`nfs://host[:port]/export[/path]`。URL 的整个路径部分就是服务器上的
//!   **导出路径**（NFS 的导出名由服务器定义，客户端无从推断），挂载成功后 VFS 根就是它。
//! - **host 必须是 IP 或可解析的主机名**：`nfs3_client` 内部用 `host.parse::<IpAddr>()`
//!   去连 portmapper，主机名会直接报错。所以这里在建立连接时自己先做一次 DNS 解析。
//! - **端口**：默认走 portmapper（111）问 mountd 和 nfsd 的端口；`?pmport=` /
//!   `?mountport=` / `?nfsport=` 可以手动指定（防火墙只放行固定端口时有用）。
//! - **特权端口**：库默认从 300-1023 的本地端口发起连接（NFS 服务器常要求
//!   `insecure` 或特权端口），Windows 上普通用户绑不了低端口，所以**默认关掉**，
//!   需要时用 `?privileged=1` 打开（Linux/Android 上有 root 才行）。
//! - **认证**：AUTH_NULL（匿名）。NFS 的 AUTH_UNIX 要自己拼 uid/gid 列表，
//!   `nfs3_client` 只暴露 `credential: opaque_auth`，暂不实现（见 `TODO(nfs-auth)`）。
//! - **凭据不进日志**：NFSv3 本身没有密码，tracing 只输出主机和导出路径。
//!
//! 读写实现说明：
//! - `list_dir` 用 `READDIRPLUS`：一次调用就把每个条目的属性带回来，省掉 N 次 `GETATTR`。
//!   服务器不支持时会退化成 `READDIR` + 逐条 `GETATTR`。
//! - `read_range` 按 `NFS_MAXDATA` 上限分块循环读（一次最多几 MB）。
//! - `write_atomic` 是「新建临时文件 → 分块 WRITE → COMMIT → RENAME 覆盖」，
//!   NFSv3 的 `RENAME` 具备 POSIX 语义，目标已存在时会被原子替换。
//! - `create_dir_all` 逐级 `MKDIR`，服务器回 `NFS3ERR_EXIST` 就当成功。

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use moka::sync::Cache;
use nfs3_client::nfs3_types::nfs3;
use nfs3_client::nfs3_types::nfs3::{
    fattr3, filename3, ftype3, nfs_fh3, nfsstat3, stable_how, Nfs3Option,
};
use nfs3_client::nfs3_types::xdr_codec::Opaque;
use nfs3_client::tokio::{TokioConnector, TokioIo};
use nfs3_client::{ConnectError, Nfs3Connection, Nfs3ConnectionBuilder, RpcError};
use std::ops::Range;
use std::time::Duration;
use tokio::net::TcpStream;
use tokio::sync::Mutex;

/// portmapper 的默认端口（RFC 1057 里写死的 111）。
const PMAP_PORT: u16 = 111;

/// NFSv3 挂载与握手超时（8 秒），防止黑洞内网地址拖死 `FailoverVfs` 快速切换。
pub const NFS_CONNECT_TIMEOUT: Duration = Duration::from_secs(8);

/// 单次 NFSv3 远端 RPC 操作超时（30 秒），防止 NAS 休眠或网络半开连接导致扫描与流媒体代理永久挂起。
pub const NFS_OP_TIMEOUT: Duration = Duration::from_secs(30);

/// `VfsPath -> nfs_fh3` 句柄缓存上限（覆盖活跃媒体文件及中间目录层级，消除每块 N 级 `LOOKUP` RPC）。
const FH_CACHE_MAX_ENTRIES: u64 = 512;

/// `nfs_fh3` 缓存空闲 TTL（2 分钟无访问自动淘汰；遇到 `NFS3ERR_STALE` / `NFS3ERR_BADHANDLE` 时立即驱逐并重试）。
const FH_CACHE_IDLE_TTL: Duration = Duration::from_secs(120);

/// 单次 `READ` 的最大字节数。NFSv3 服务器一般只接受 32 KiB ~ 1 MiB，
/// 超出会在协议层被截断成一次短读，所以这里取 1 MiB 并靠循环补满。
const READ_CHUNK: usize = 1024 * 1024;

/// 单次 `WRITE` 的最大字节数。和 `READ_CHUNK` 同理，NFS 的 `wtmax` 常见是 64 KiB。
const WRITE_CHUNK: usize = 256 * 1024;

/// `READDIRPLUS` 一次性请求的目录项字节数。太小会需要很多轮，太大会被服务器拒绝。
const READDIR_COUNT: u32 = 64 * 1024;

/// 单个目录最多返回多少个条目（防御性上限，防止服务器 cookie 不前进时死循环）。
const MAX_ENTRIES: usize = 200_000;

/// NFS 源的连接参数。
///
/// 刻意不实现 `Debug`：虽然 NFSv3 没有密码，但导出路径也可能算内部信息，
/// 需要打印时用下面这些明确的字段。
#[derive(Clone, PartialEq, Eq)]
struct NfsTarget {
    /// 主机名或 IP 字面量（不带端口）。
    host: String,
    /// portmapper 端口（默认 111）。
    pmap_port: u16,
    /// mountd 端口（`None` 表示问 portmapper）。
    mount_port: Option<u16>,
    /// nfsd 端口（`None` 表示问 portmapper）。
    nfs_port: Option<u16>,
    /// 服务器上的导出路径，形如 `/volume1/music`。
    export: String,
    /// 是否从特权端口（300-1023）发起连接。
    privileged: bool,
    /// 导出里的子目录（`?subdir=`，`/` 分隔、无首尾 `/`，空串表示导出根）。
    subdir: String,
}

/// NFS 文件系统。
pub struct NfsVfs {
    /// 连接参数。
    target: NfsTarget,
    /// 懒惰建立的会话。
    session: Mutex<Option<NfsSession>>,
    /// 带空闲 TTL 的 `VfsPath -> nfs_fh3` 缓存（消除顺序/随机分块读时的重复 N 级 `LOOKUP` RPC）。
    fh_cache: Cache<String, nfs_fh3>,
}

/// 建立好的一对 RPC 连接。
struct NfsSession {
    /// mountd + nfsd 连接，`Deref` 到 `Nfs3Client`。
    conn: Nfs3Connection<TokioIo<TcpStream>>,
    /// 导出根目录的文件句柄。
    root: nfs_fh3,
}

impl NfsVfs {
    /// 连接 `nfs://host[:port]/export[/path]`。
    ///
    /// 可选查询参数：
    /// - `pmport=111`：portmapper 端口；
    /// - `mountport=xxx`、`nfsport=xxx`：跳过 portmapper 直接指定端口；
    /// - `privileged=1`：从特权端口发起连接（需要 root/管理员）。
    ///
    /// 只做参数解析，**不发网络请求**（真正挂载推迟到第一次访问）。
    pub fn connect(url: &str) -> Result<Self> {
        let target = parse_nfs_url(url)?;
        tracing::debug!(
            target: "vfs::nfs",
            host = %target.host,
            export = %target.export,
            pmap_port = target.pmap_port,
            "配置 NFS 源"
        );
        let fh_cache = Cache::builder()
            .max_capacity(FH_CACHE_MAX_ENTRIES)
            .time_to_idle(FH_CACHE_IDLE_TTL)
            .build();
        Ok(Self {
            target,
            session: Mutex::new(None),
            fh_cache,
        })
    }

    /// 失效单个路径的 `nfs_fh3` 缓存。
    fn invalidate_fh(&self, path: &VfsPath) {
        if !path.is_root() {
            self.fh_cache.invalidate(path.as_str());
        }
    }

    /// 取得会话并在 [`NFS_OP_TIMEOUT`] 保护下执行 RPC 操作。
    ///
    /// - 失败不缓存：下次调用会重新挂载，避免一次网络抖动让源永久失效；
    /// - 复用已有缓存会话时，若遇到网络断开或操作超时，自动清空会话与 `fh_cache` 并重挂重试一次。
    async fn with_session<T, F>(&self, f: F) -> Result<T>
    where
        F: for<'a> Fn(
            &'a mut Nfs3Connection<TokioIo<TcpStream>>,
            &'a nfs_fh3,
        ) -> futures_util::future::BoxFuture<'a, Result<T>>,
    {
        let host = self.target.host.clone();
        let export = self.target.export.clone();
        run_nfs_session_op(
            &self.session,
            NFS_OP_TIMEOUT,
            &host,
            &export,
            || async { self.mount().await },
            || self.fh_cache.invalidate_all(),
            |session| f(&mut session.conn, &session.root),
        )
        .await
    }

    /// 真正去 mountd 那里挂载导出目录，并记下根文件句柄（受 [`NFS_CONNECT_TIMEOUT`] 保护）。
    async fn mount(&self) -> Result<NfsSession> {
        let mount_fut = async {
            let host = resolve_host(&self.target.host, self.target.pmap_port).await?;

            let mut builder =
                Nfs3ConnectionBuilder::new(TokioConnector, host.as_str(), &self.target.export)
                    .portmapper_port(self.target.pmap_port)
                    .connect_from_privileged_port(self.target.privileged);
            if let Some(port) = self.target.mount_port {
                builder = builder.mount_port(port);
            }
            if let Some(port) = self.target.nfs_port {
                builder = builder.nfs3_port(port);
            }

            let mut conn = builder.mount().await.map_err(connect_err)?;
            let mut root = conn.root_nfs_fh3();
            if !self.target.subdir.is_empty() {
                // 子目录不是独立的导出：先挂导出根，再逐级 LOOKUP 到子目录。
                let sub = VfsPath::parse(&self.target.subdir)
                    .ok_or_else(|| FiraError::invalid("NFS 子目录不合法"))?;
                root = resolve_fh(&mut conn, &root, &sub).await?;
            }
            tracing::debug!(
                target: "vfs::nfs",
                host = %self.target.host,
                export = %self.target.export,
                nfs_port = conn.nfs3_port,
                "NFS 导出挂载成功"
            );
            Ok::<_, FiraError>(NfsSession { conn, root })
        };
        tokio::time::timeout(NFS_CONNECT_TIMEOUT, mount_fut)
            .await
            .map_err(|_| {
                FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "NFS: 挂载 {}:{} 超时（>{}s）",
                        self.target.host,
                        self.target.export,
                        NFS_CONNECT_TIMEOUT.as_secs()
                    ),
                )
            })?
    }
}

#[async_trait]
impl Vfs for NfsVfs {
    fn kind(&self) -> SourceKind {
        SourceKind::Nfs
    }

    fn capabilities(&self) -> VfsCapabilities {
        VfsCapabilities {
            writable: true,
            watch: false,
            // NFS 的目录 mtime 由服务器维护，是可靠的。
            reliable_dir_mtime: true,
            // RPC 是「一问一答」的，并发太高只会排在同一对 socket 上。
            suggested_concurrency: 8,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let dir = dir.clone();
        let fh_cache = self.fh_cache.clone();
        self.with_session(move |conn, root| {
            let dir = dir.clone();
            let fh_cache = fh_cache.clone();
            Box::pin(async move {
                let (fh, from_cache) = resolve_fh_cached(conn, root, &dir, &fh_cache).await?;
                let (fh, attrs) = match getattr(conn, &fh).await {
                    Ok(a) => (fh, a),
                    Err(err) if from_cache && is_stale_fh_error(&err) => {
                        evict_path_and_ancestors(&fh_cache, &dir);
                        let fresh = resolve_fh_fresh(conn, root, &dir, &fh_cache).await?;
                        let a = getattr(conn, &fresh).await?;
                        (fresh, a)
                    }
                    Err(err) => return Err(err),
                };
                if attrs.type_ != ftype3::NF3DIR {
                    return Err(FiraError::invalid(format!("NFS: {dir} 不是目录")));
                }
                // READDIRPLUS 一次带回属性；服务器不支持时降到 READDIR + GETATTR。
                let mut entries = match readdir_plus(conn, &fh, &dir, &fh_cache).await {
                    Ok(entries) => entries
                        .into_iter()
                        .map(|(name, meta)| DirEntry {
                            path: dir.join(&name),
                            meta,
                        })
                        .collect::<Vec<_>>(),
                    Err(FiraError {
                        code: ErrorCode::Unsupported,
                        ..
                    }) => {
                        let names = readdir_plain(conn, &fh).await?;
                        let mut out = Vec::with_capacity(names.len());
                        for name in names {
                            // 只对子目录名做 lookup，避免拼出多余前缀。
                            let child_name = name.as_str();
                            let child_path = dir.join(child_name);
                            let child_fh = lookup(conn, &fh, child_name).await?;
                            fh_cache.insert(child_path.as_str().to_string(), child_fh.clone());
                            let child_attrs = getattr(conn, &child_fh).await?;
                            out.push(DirEntry {
                                path: child_path,
                                meta: fattr_meta(&child_attrs),
                            });
                        }
                        out
                    }
                    Err(e) => return Err(e),
                };
                entries.sort_by(|a, b| a.path.cmp(&b.path));
                Ok(entries)
            })
        })
        .await
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        let path = path.clone();
        let fh_cache = self.fh_cache.clone();
        self.with_session(move |conn, root| {
            let path = path.clone();
            let fh_cache = fh_cache.clone();
            Box::pin(async move {
                let (fh, from_cache) = resolve_fh_cached(conn, root, &path, &fh_cache).await?;
                let attrs = match getattr(conn, &fh).await {
                    Ok(a) => a,
                    Err(err) if from_cache && is_stale_fh_error(&err) => {
                        evict_path_and_ancestors(&fh_cache, &path);
                        let fresh = resolve_fh_fresh(conn, root, &path, &fh_cache).await?;
                        getattr(conn, &fresh).await?
                    }
                    Err(err) => return Err(err),
                };
                Ok(fattr_meta(&attrs))
            })
        })
        .await
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        if range.end < range.start {
            return Err(FiraError::invalid(format!(
                "NFS: 非法区间 {}..{}",
                range.start, range.end
            )));
        }
        let want = range.end - range.start;
        if want == 0 {
            return Ok(Bytes::new());
        }
        let path = path.clone();
        let fh_cache = self.fh_cache.clone();
        self.with_session(move |conn, root| {
            let path = path.clone();
            let fh_cache = fh_cache.clone();
            Box::pin(async move {
                let (mut fh, mut from_cache) =
                    resolve_fh_cached(conn, root, &path, &fh_cache).await?;
                loop {
                    match read_range_with_fh(conn, &fh, range.start, range.end, want).await {
                        Ok(bytes) => return Ok(bytes),
                        Err(ReadFhError::Stale) if from_cache => {
                            // 缓存的 nfs_fh3 已过期（文件被替换或服务器重置句柄），驱逐并重新 LOOKUP 重试一次。
                            tracing::debug!(
                                target: "vfs::nfs",
                                path = %path.as_str(),
                                "NFS 缓存句柄失效，驱逐并重新 LOOKUP 重试"
                            );
                            evict_path_and_ancestors(&fh_cache, &path);
                            fh = resolve_fh_fresh(conn, root, &path, &fh_cache).await?;
                            from_cache = false;
                        }
                        Err(ReadFhError::Stale) => {
                            evict_path_and_ancestors(&fh_cache, &path);
                            return Err(nfsstat_err(nfsstat3::NFS3ERR_STALE, "read"));
                        }
                        Err(ReadFhError::Other(err)) => return Err(err),
                    }
                }
            })
        })
        .await
    }

    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
        let target = path.clone();
        let fh_cache = self.fh_cache.clone();
        self.invalidate_fh(path);
        let res = self
            .with_session(move |conn, root| {
                let target = target.clone();
                let fh_cache = fh_cache.clone();
                let data = data.clone();
                Box::pin(async move {
                    let parent = target.parent().unwrap_or_else(VfsPath::root);
                    let name = target.file_name().ok_or_else(|| {
                        FiraError::invalid(format!("NFS: 目标不是文件：{target}"))
                    })?;
                    let (parent_fh, _) = resolve_fh_cached(conn, root, &parent, &fh_cache).await?;

                    // 1) 在同一个目录里建临时文件（同目录才能保证 rename 是原子的）。
                    let tmp_name = format!("{name}.fira-tmp");
                    let create = nfs3::CREATE3args {
                        where_: nfs3::diropargs3 {
                            dir: parent_fh.clone(),
                            name: nfs_name(&tmp_name),
                        },
                        // UNCHECKED：存在就截断，不存在就新建。
                        how: nfs3::createhow3::UNCHECKED(nfs3::sattr3 {
                            size: Nfs3Option::Some(0),
                            ..Default::default()
                        }),
                    };
                    let created = conn.create(&create).await.map_err(rpc_err)?;
                    let file_fh = match created {
                        nfs3::Nfs3Result::Ok(ok) => match ok.obj {
                            Nfs3Option::Some(fh) => fh,
                            Nfs3Option::None => {
                                // 服务器没给句柄（少见），退化成再 lookup 一次。
                                lookup(conn, &parent_fh, &tmp_name).await?
                            }
                        },
                        nfs3::Nfs3Result::Err((code, _)) => {
                            return Err(nfsstat_err(code, "create"))
                        }
                    };

                    // 2) 分块写。任何一步失败都要清掉临时文件，别把垃圾留在共享目录里。
                    let write_result = write_all(conn, &file_fh, &data).await;
                    if let Err(e) = write_result {
                        let _ = remove_file(conn, &parent_fh, &tmp_name).await;
                        return Err(e);
                    }
                    if let Err(e) = commit(conn, &file_fh, data.len() as u64).await {
                        let _ = remove_file(conn, &parent_fh, &tmp_name).await;
                        return Err(e);
                    }

                    // 3) RENAME 覆盖目标（NFSv3 的 RENAME 是 POSIX 语义，目标存在会被替换）。
                    let rename = nfs3::RENAME3args {
                        from: nfs3::diropargs3 {
                            dir: parent_fh.clone(),
                            name: nfs_name(&tmp_name),
                        },
                        to: nfs3::diropargs3 {
                            dir: parent_fh,
                            name: nfs_name(name),
                        },
                    };
                    match conn.rename(&rename).await.map_err(rpc_err)? {
                        nfs3::Nfs3Result::Ok(_) => {
                            fh_cache.invalidate(target.as_str());
                            Ok(())
                        }
                        nfs3::Nfs3Result::Err((code, _)) => Err(nfsstat_err(code, "rename")),
                    }
                })
            })
            .await;
        self.invalidate_fh(path);
        res
    }

    async fn delete_file(&self, path: &VfsPath) -> Result<()> {
        if path.is_root() {
            return Err(FiraError::invalid("NFS: 不能删除根目录"));
        }
        let target = path.clone();
        let fh_cache = self.fh_cache.clone();
        self.invalidate_fh(path);
        let res = self
            .with_session(move |conn, root| {
                let target = target.clone();
                let fh_cache = fh_cache.clone();
                Box::pin(async move {
                    let parent = target.parent().unwrap_or_else(VfsPath::root);
                    let name = target.file_name().ok_or_else(|| {
                        FiraError::invalid(format!("NFS: 目标不是文件：{target}"))
                    })?;
                    let (parent_fh, _) = resolve_fh_cached(conn, root, &parent, &fh_cache).await?;
                    let r = remove_file(conn, &parent_fh, name).await;
                    fh_cache.invalidate(target.as_str());
                    r
                })
            })
            .await;
        self.invalidate_fh(path);
        res
    }

    async fn create_dir_all(&self, dir: &VfsPath) -> Result<()> {
        if dir.is_root() {
            return Ok(());
        }
        let dir = dir.clone();
        let fh_cache = self.fh_cache.clone();
        self.with_session(move |conn, root| {
            let dir = dir.clone();
            let fh_cache = fh_cache.clone();
            Box::pin(async move {
                let mut current = root.clone();
                let mut acc = VfsPath::root();
                for seg in dir.as_str().split('/').filter(|s| !s.is_empty()) {
                    acc = acc.join(seg);
                    if let Some(cached) = fh_cache.get(acc.as_str()) {
                        current = cached;
                        continue;
                    }
                    let args = nfs3::MKDIR3args {
                        where_: nfs3::diropargs3 {
                            dir: current.clone(),
                            name: nfs_name(seg),
                        },
                        attributes: nfs3::sattr3::default(),
                    };
                    match conn.mkdir(&args).await.map_err(rpc_err)? {
                        nfs3::Nfs3Result::Ok(ok) => {
                            current = match ok.obj {
                                Nfs3Option::Some(fh) => fh,
                                Nfs3Option::None => lookup(conn, &current, seg).await?,
                            };
                        }
                        // 已存在就是我们要的效果；顺手 lookup 出句柄继续往下走。
                        nfs3::Nfs3Result::Err((nfsstat3::NFS3ERR_EXIST, _)) => {
                            current = lookup(conn, &current, seg).await?;
                        }
                        nfs3::Nfs3Result::Err((code, _)) => {
                            return Err(nfsstat_err(code, "mkdir"));
                        }
                    }
                    fh_cache.insert(acc.as_str().to_string(), current.clone());
                }
                Ok(())
            })
        })
        .await
    }
}

/// 通用 NFS 会话执行器：受 `op_timeout` 保护，并在复用已有会话遇到网络错误或超时时自动清空缓存并重挂重试一次。
async fn run_nfs_session_op<S, T, MountF, MountFut, InvalidateF, OpF>(
    slot: &Mutex<Option<S>>,
    op_timeout: Duration,
    host: &str,
    export: &str,
    mut mount: MountF,
    invalidate_cache: InvalidateF,
    op: OpF,
) -> Result<T>
where
    MountF: FnMut() -> MountFut,
    MountFut: std::future::Future<Output = Result<S>>,
    InvalidateF: Fn(),
    OpF: for<'a> Fn(&'a mut S) -> futures_util::future::BoxFuture<'a, Result<T>>,
{
    let mut guard = slot.lock().await;
    let mut attempt = 0u8;
    loop {
        attempt += 1;
        let reused = guard.is_some();
        if guard.is_none() {
            *guard = Some(mount().await?);
        }
        let session = match guard.as_mut() {
            Some(s) => s,
            None => {
                return Err(FiraError::internal("NFS 会话在挂载后消失"));
            }
        };
        match tokio::time::timeout(op_timeout, op(session)).await {
            Ok(Ok(v)) => return Ok(v),
            Ok(Err(err)) if err.code == ErrorCode::Network => {
                tracing::debug!(
                    target: "vfs::nfs",
                    host = %host,
                    export = %export,
                    error = %err,
                    reused,
                    "NFS 会话异常，清空会话与句柄缓存"
                );
                *guard = None;
                invalidate_cache();
                if !(reused && attempt == 1) {
                    return Err(err);
                }
            }
            Ok(Err(err)) => return Err(err),
            Err(_) => {
                tracing::warn!(
                    target: "vfs::nfs",
                    host = %host,
                    export = %export,
                    timeout_secs = op_timeout.as_secs(),
                    reused,
                    "NFS 操作超时，丢弃会话并清空句柄缓存"
                );
                *guard = None;
                invalidate_cache();
                if !(reused && attempt == 1) {
                    return Err(FiraError::new(
                        ErrorCode::Network,
                        format!(
                            "NFS: 操作 {host}:{export} 超时（>{}s）",
                            op_timeout.as_secs()
                        ),
                    ));
                }
            }
        }
    }
}

/// 把主机名解析成 IP 字面量。
///
/// `nfs3_client` 内部 `host.parse::<IpAddr>()`，给它主机名会直接失败，所以先自己解析。
async fn resolve_host(host: &str, port: u16) -> Result<String> {
    if host.parse::<std::net::IpAddr>().is_ok() {
        return Ok(host.to_string());
    }
    if host.starts_with('[') && host.ends_with(']') {
        // 已经是 `[::1]` 形式，去掉方括号就能 parse。
        let bare = &host[1..host.len() - 1];
        if bare.parse::<std::net::IpAddr>().is_ok() {
            return Ok(bare.to_string());
        }
    }
    let addrs: Vec<_> = tokio::net::lookup_host((host, port))
        .await
        .map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("NFS: 解析主机名 {host} 失败：{e}"),
            )
        })?
        .collect();
    // 优先 IPv4：很多 NFS 服务器只在 v4 上监听，而且 portmapper 的 v6 支持不普遍。
    let picked = addrs
        .iter()
        .find(|a| a.is_ipv4())
        .or_else(|| addrs.first())
        .ok_or_else(|| {
            FiraError::new(
                ErrorCode::Network,
                format!("NFS: 主机名 {host} 没有解析结果"),
            )
        })?;
    Ok(picked.ip().to_string())
}

/// `Nfs3Client` 的别名，纯粹为了让下面的签名短一点。
type Nfs3ClientRef<IO> = nfs3_client::Nfs3Client<IO>;

/// 用 `LOOKUP` 逐段解析路径，返回文件句柄。
///
/// `path` 为空（根）时直接用给定的起点句柄，不做任何 RPC。
async fn resolve_fh<IO>(
    conn: &mut Nfs3ClientRef<IO>,
    root: &nfs_fh3,
    path: &VfsPath,
) -> Result<nfs_fh3>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let mut current = root.clone();
    for seg in path.as_str().split('/').filter(|s| !s.is_empty()) {
        current = lookup(conn, &current, seg).await?;
    }
    Ok(current)
}

/// 优先从 `moka` 缓存命中 `nfs_fh3`（返回 `(fh, from_cache)`）；未命中时从最深已缓存父目录起步
/// 仅 `LOOKUP` 剩余层级，并将每一级句柄回填缓存。
async fn resolve_fh_cached<IO>(
    conn: &mut Nfs3ClientRef<IO>,
    root: &nfs_fh3,
    path: &VfsPath,
    cache: &Cache<String, nfs_fh3>,
) -> Result<(nfs_fh3, bool)>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    if path.is_root() {
        return Ok((root.clone(), false));
    }
    if let Some(hit) = cache.get(path.as_str()) {
        return Ok((hit, true));
    }
    let segments: Vec<&str> = path.as_str().split('/').filter(|s| !s.is_empty()).collect();
    // 从最深祖先向前查找已缓存的目录句柄，尽量少发 LOOKUP。
    let mut start_idx = 0usize;
    let mut current = root.clone();
    let mut ancestor_from_cache = false;
    for depth in (1..segments.len()).rev() {
        let prefix = segments[..depth].join("/");
        if let Some(hit) = cache.get(&prefix) {
            current = hit;
            start_idx = depth;
            ancestor_from_cache = true;
            break;
        }
    }
    let mut acc = if start_idx == 0 {
        String::new()
    } else {
        segments[..start_idx].join("/")
    };
    for seg in &segments[start_idx..] {
        match lookup(conn, &current, seg).await {
            Ok(fh) => {
                if !acc.is_empty() {
                    acc.push('/');
                }
                acc.push_str(seg);
                cache.insert(acc.clone(), fh.clone());
                current = fh;
            }
            Err(err) if ancestor_from_cache && is_stale_fh_error(&err) => {
                // 某个缓存父目录句柄过期：清掉该路径所有祖先缓存并从根重新 LOOKUP。
                evict_path_and_ancestors(cache, path);
                let fresh = resolve_fh_fresh(conn, root, path, cache).await?;
                return Ok((fresh, false));
            }
            Err(err) => return Err(err),
        }
    }
    Ok((current, false))
}

/// 跳过缓存直接从根目录逐级 `LOOKUP`，并回填每一级到 `moka` 缓存。
async fn resolve_fh_fresh<IO>(
    conn: &mut Nfs3ClientRef<IO>,
    root: &nfs_fh3,
    path: &VfsPath,
    cache: &Cache<String, nfs_fh3>,
) -> Result<nfs_fh3>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    if path.is_root() {
        return Ok(root.clone());
    }
    let mut current = root.clone();
    let mut acc = String::new();
    for seg in path.as_str().split('/').filter(|s| !s.is_empty()) {
        current = lookup(conn, &current, seg).await?;
        if !acc.is_empty() {
            acc.push('/');
        }
        acc.push_str(seg);
        cache.insert(acc.clone(), current.clone());
    }
    Ok(current)
}

/// 驱逐 `path` 及其所有祖先路径的缓存句柄。
fn evict_path_and_ancestors(cache: &Cache<String, nfs_fh3>, path: &VfsPath) {
    let mut cur = Some(path.clone());
    while let Some(p) = cur {
        if p.is_root() {
            break;
        }
        cache.invalidate(p.as_str());
        cur = p.parent();
    }
}

/// 判断错误是否来自 NFS 句柄失效（`NFS3ERR_STALE` / `NFS3ERR_BADHANDLE`）。
fn is_stale_fh_error(err: &FiraError) -> bool {
    err.code == ErrorCode::Network
        && (err.message.contains("STALE") || err.message.contains("BADHANDLE"))
}

enum ReadFhError {
    Stale,
    Other(FiraError),
}

async fn read_range_with_fh<IO>(
    conn: &mut Nfs3ClientRef<IO>,
    fh: &nfs_fh3,
    start: u64,
    end: u64,
    want: u64,
) -> std::result::Result<Bytes, ReadFhError>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(0).min(8 << 20));
    let mut pos = start;
    while pos < end {
        let chunk = usize::try_from((end - pos).min(READ_CHUNK as u64)).unwrap_or(READ_CHUNK);
        let args = nfs3::READ3args {
            file: fh.clone(),
            offset: pos,
            count: u32::try_from(chunk).unwrap_or(u32::MAX),
        };
        let res = conn
            .read(&args)
            .await
            .map_err(|e| ReadFhError::Other(rpc_err(e)))?;
        let ok = match res {
            nfs3::Nfs3Result::Ok(ok) => ok,
            nfs3::Nfs3Result::Err((nfsstat3::NFS3ERR_STALE | nfsstat3::NFS3ERR_BADHANDLE, _)) => {
                return Err(ReadFhError::Stale);
            }
            nfs3::Nfs3Result::Err((code, _)) => {
                // 越界读 NFS 也回 NFS3_OK + eof，所以走到这里一定是真错误。
                return Err(ReadFhError::Other(nfsstat_err(code, "read")));
            }
        };
        let data = ok.data.to_vec();
        if data.is_empty() {
            break;
        }
        pos += data.len() as u64;
        out.extend_from_slice(&data);
        if ok.eof || out.len() as u64 >= want {
            break;
        }
    }
    out.truncate(usize::try_from(want).unwrap_or(out.len()));
    Ok(Bytes::from(out))
}

/// 单段 `LOOKUP`。
async fn lookup<IO>(conn: &mut Nfs3ClientRef<IO>, dir: &nfs_fh3, name: &str) -> Result<nfs_fh3>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let args = nfs3::LOOKUP3args {
        what: nfs3::diropargs3 {
            dir: dir.clone(),
            name: nfs_name(name),
        },
    };
    match conn.lookup(&args).await.map_err(rpc_err)? {
        nfs3::Nfs3Result::Ok(ok) => Ok(ok.object),
        nfs3::Nfs3Result::Err((code, _)) => Err(nfsstat_err(code, "lookup")),
    }
}

/// 取属性。
async fn getattr<IO>(conn: &mut Nfs3ClientRef<IO>, fh: &nfs_fh3) -> Result<fattr3>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let args = nfs3::GETATTR3args { object: fh.clone() };
    match conn.getattr(&args).await.map_err(rpc_err)? {
        nfs3::Nfs3Result::Ok(ok) => Ok(ok.obj_attributes),
        nfs3::Nfs3Result::Err((code, _)) => Err(nfsstat_err(code, "getattr")),
    }
}

/// `READDIRPLUS`，一次拿全名字 + 属性（顺手将服务器返回的子项 `nfs_fh3` 预热进缓存）。
///
/// 返回 `Unsupported` 表示服务器不支持这个 RPC，调用方可以退回 `READDIR`。
async fn readdir_plus<IO>(
    conn: &mut Nfs3ClientRef<IO>,
    dir: &nfs_fh3,
    dir_path: &VfsPath,
    fh_cache: &Cache<String, nfs_fh3>,
) -> Result<Vec<(String, FileMeta)>>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let mut out = Vec::new();
    let mut cookie: nfs3::cookie3 = 0;
    let mut cookieverf = nfs3::cookieverf3::default();
    loop {
        let args = nfs3::READDIRPLUS3args {
            dir: dir.clone(),
            cookie,
            cookieverf,
            dircount: READDIR_COUNT,
            maxcount: READDIR_COUNT,
        };
        let res = conn.readdirplus(&args).await.map_err(rpc_err)?;
        let ok = match res {
            nfs3::Nfs3Result::Ok(ok) => ok,
            nfs3::Nfs3Result::Err((nfsstat3::NFS3ERR_NOTSUPP, _)) => {
                return Err(FiraError::new(
                    ErrorCode::Unsupported,
                    "NFS: 服务器不支持 READDIRPLUS",
                ));
            }
            nfs3::Nfs3Result::Err((code, _)) => return Err(nfsstat_err(code, "readdirplus")),
        };
        cookieverf = ok.cookieverf;
        let eof = ok.reply.eof;
        let entries = ok.reply.entries.into_inner();
        if entries.is_empty() {
            if eof {
                break;
            }
            // cookie 没前进又没有条目 —— 服务器有 bug，别死循环。
            return Err(FiraError::new(
                ErrorCode::Decode,
                "NFS: READDIRPLUS 返回空页但未到末尾",
            ));
        }
        for entry in entries {
            cookie = entry.cookie;
            let name = decode_name(&entry.name.0);
            let Some(name) = name.filter(|n| usable_entry_name(n)) else {
                continue;
            };
            if let Nfs3Option::Some(ref child_fh) = entry.name_handle {
                let child_path = dir_path.join(&name);
                fh_cache.insert(child_path.as_str().to_string(), child_fh.clone());
            }
            let meta = match entry.name_attributes {
                Nfs3Option::Some(attrs) => fattr_meta(&attrs),
                Nfs3Option::None => {
                    // 服务器没给属性：拿着句柄单查一次。
                    let attrs = match entry.name_handle {
                        Nfs3Option::Some(fh) => getattr(conn, &fh).await?,
                        Nfs3Option::None => {
                            let fh = lookup(conn, dir, &name).await?;
                            getattr(conn, &fh).await?
                        }
                    };
                    fattr_meta(&attrs)
                }
            };
            out.push((name, meta));
            if out.len() > MAX_ENTRIES {
                return Err(crate::too_many_entries(&"NFS", MAX_ENTRIES));
            }
        }
        // 页尾判断：`eof` 为真说明这是最后一页；否则用本页最后一个 cookie 继续问。
        if eof {
            break;
        }
    }
    Ok(out)
}

/// `READDIR`，只拿名字（不支持 `READDIRPLUS` 时的退路）。
async fn readdir_plain<IO>(conn: &mut Nfs3ClientRef<IO>, dir: &nfs_fh3) -> Result<Vec<String>>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let mut out = Vec::new();
    let mut cookie: nfs3::cookie3 = 0;
    let mut cookieverf = nfs3::cookieverf3::default();
    loop {
        let args = nfs3::READDIR3args {
            dir: dir.clone(),
            cookie,
            cookieverf,
            count: READDIR_COUNT,
        };
        let res = conn.readdir(&args).await.map_err(rpc_err)?;
        let ok = match res {
            nfs3::Nfs3Result::Ok(ok) => ok,
            nfs3::Nfs3Result::Err((code, _)) => return Err(nfsstat_err(code, "readdir")),
        };
        cookieverf = ok.cookieverf;
        let eof = ok.reply.eof;
        let entries = ok.reply.entries.into_inner();
        if entries.is_empty() {
            if eof {
                break;
            }
            return Err(FiraError::new(
                ErrorCode::Decode,
                "NFS: READDIR 返回空页但未到末尾",
            ));
        }
        let mut advanced = false;
        for entry in entries {
            cookie = entry.cookie;
            advanced = true;
            if let Some(name) = decode_name(&entry.name.0) {
                if usable_entry_name(&name) {
                    out.push(name);
                }
            }
            if out.len() > MAX_ENTRIES {
                return Err(crate::too_many_entries(&"NFS", MAX_ENTRIES));
            }
        }
        if eof || !advanced {
            break;
        }
    }
    Ok(out)
}

/// 分块写完整数据（兼容服务端 `wtmax` 小于 `WRITE_CHUNK` 导致的合法短写）。
async fn write_all<IO>(conn: &mut Nfs3ClientRef<IO>, fh: &nfs_fh3, data: &[u8]) -> Result<()>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let mut pos = 0usize;
    while pos < data.len() {
        let end = (pos + WRITE_CHUNK).min(data.len());
        let chunk = &data[pos..end];
        let args = nfs3::WRITE3args {
            file: fh.clone(),
            offset: pos as u64,
            count: u32::try_from(chunk.len()).unwrap_or(u32::MAX),
            // UNSTABLE：先只进缓存，最后统一 COMMIT 一次，比每个块都 FILE_SYNC 快得多。
            stable: stable_how::UNSTABLE,
            data: Opaque::borrowed(chunk),
        };
        let written = match conn.write(&args).await.map_err(rpc_err)? {
            nfs3::Nfs3Result::Ok(ok) => ok.count,
            nfs3::Nfs3Result::Err((code, _)) => return Err(nfsstat_err(code, "write")),
        };
        pos = advance_write_pos(pos, chunk.len(), written)?;
    }
    Ok(())
}

/// 校验并推进 NFS 写偏移：支持服务端 `wtmax` 小于单块大小引起的合法短写，
/// 拒绝 0 字节无进展写与超出请求长度的异常响应。
fn advance_write_pos(pos: usize, chunk_len: usize, written: u32) -> Result<usize> {
    let n = written as usize;
    if n == 0 {
        return Err(FiraError::new(
            ErrorCode::Io,
            format!("NFS: 零字节短写 (offset={pos}, want={chunk_len})"),
        ));
    }
    if n > chunk_len {
        return Err(FiraError::new(
            ErrorCode::Io,
            format!("NFS: 异常写长度 {n}/{chunk_len}"),
        ));
    }
    Ok(pos + n)
}

#[cfg(test)]
async fn write_all_with<'a, F, Fut>(
    data: &'a [u8],
    chunk_limit: usize,
    mut write_chunk: F,
) -> Result<()>
where
    F: FnMut(u64, &'a [u8]) -> Fut,
    Fut: std::future::Future<Output = Result<u32>>,
{
    let step = chunk_limit.max(1);
    let mut pos = 0usize;
    while pos < data.len() {
        let end = (pos + step).min(data.len());
        let chunk = &data[pos..end];
        let written = write_chunk(pos as u64, chunk).await?;
        pos = advance_write_pos(pos, chunk.len(), written)?;
    }
    Ok(())
}

/// `COMMIT`：把 UNSTABLE 写落盘。
async fn commit<IO>(conn: &mut Nfs3ClientRef<IO>, fh: &nfs_fh3, size: u64) -> Result<()>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let args = nfs3::COMMIT3args {
        file: fh.clone(),
        offset: 0,
        count: u32::try_from(size).unwrap_or(u32::MAX),
    };
    match conn.commit(&args).await.map_err(rpc_err)? {
        nfs3::Nfs3Result::Ok(_) => Ok(()),
        nfs3::Nfs3Result::Err((code, _)) => Err(nfsstat_err(code, "commit")),
    }
}

/// 删文件（清理临时文件用，失败不覆盖主错误）。
async fn remove_file<IO>(conn: &mut Nfs3ClientRef<IO>, dir: &nfs_fh3, name: &str) -> Result<()>
where
    IO: nfs3_client::io::AsyncRead + nfs3_client::io::AsyncWrite + Send,
{
    let args = nfs3::REMOVE3args {
        object: nfs3::diropargs3 {
            dir: dir.clone(),
            name: nfs_name(name),
        },
    };
    match conn.remove(&args).await.map_err(rpc_err)? {
        nfs3::Nfs3Result::Ok(_) => Ok(()),
        nfs3::Nfs3Result::Err((code, _)) => Err(nfsstat_err(code, "remove")),
    }
}

/// `fattr3` → `FileMeta`。
fn fattr_meta(attrs: &fattr3) -> FileMeta {
    FileMeta {
        kind: match attrs.type_ {
            ftype3::NF3REG => EntryKind::File,
            ftype3::NF3DIR => EntryKind::Dir,
            _ => EntryKind::Other,
        },
        size: attrs.size,
        // nfstime3 是「秒 + 纳秒」，转成毫秒。
        mtime_ms: i64::from(attrs.mtime.seconds) * 1000
            + i64::from(attrs.mtime.nseconds / 1_000_000),
    }
}

/// 把文件名包成 NFS 的 `filename3`。
fn nfs_name(name: &str) -> filename3<'_> {
    filename3(Opaque::borrowed(name.as_bytes()))
}

/// 从 `Opaque` 里取出 UTF-8 文件名；非 UTF-8 返回 `None`（调用方跳过）。
fn decode_name(opaque: &Opaque<'_>) -> Option<String> {
    std::str::from_utf8(opaque.as_ref())
        .ok()
        .map(ToString::to_string)
}

/// 一个目录项能不能用：跳过 `.`、`..`、空名和带 `/` 的名字。
///
/// 空名看着无害，实际会让扫描器死循环：`VfsPath::join("")` 返回原目录，
/// 于是同一层被反复列出来、`changed` 无限增长（`lekis-scanner::walk` 没有
/// visited 集合）。SFTP / SMB 早就过滤了，NFS 这里补齐。
fn usable_entry_name(name: &str) -> bool {
    !name.is_empty() && name != "." && name != ".." && !name.contains('/')
}

/// `nfsstat3` → `FiraError`。
fn nfsstat_err(code: nfsstat3, what: &str) -> FiraError {
    let error_code = match code {
        nfsstat3::NFS3ERR_NOENT => ErrorCode::NotFound,
        nfsstat3::NFS3ERR_ACCES | nfsstat3::NFS3ERR_PERM | nfsstat3::NFS3ERR_ROFS => {
            ErrorCode::PermissionDenied
        }
        nfsstat3::NFS3ERR_EXIST
        | nfsstat3::NFS3ERR_NOTDIR
        | nfsstat3::NFS3ERR_ISDIR
        | nfsstat3::NFS3ERR_INVAL
        | nfsstat3::NFS3ERR_NAMETOOLONG
        | nfsstat3::NFS3ERR_BADTYPE => ErrorCode::InvalidArgument,
        nfsstat3::NFS3ERR_NOTSUPP => ErrorCode::Unsupported,
        // 句柄失效（服务器重启或导出被卸载）在网络层看起来就是「连不上」。
        nfsstat3::NFS3ERR_STALE | nfsstat3::NFS3ERR_BADHANDLE => ErrorCode::Network,
        nfsstat3::NFS3ERR_NOSPC
        | nfsstat3::NFS3ERR_DQUOT
        | nfsstat3::NFS3ERR_IO
        | nfsstat3::NFS3ERR_NXIO => ErrorCode::Io,
        _ => ErrorCode::Io,
    };
    FiraError::new(error_code, format!("NFS {what} 失败：{code}"))
}

/// `RpcError` → `FiraError`。
fn rpc_err(err: RpcError) -> FiraError {
    match err {
        RpcError::Io(e) => FiraError::from(e),
        RpcError::Xdr(e) => FiraError::new(ErrorCode::Decode, format!("NFS XDR 错误：{e}")),
        RpcError::Auth(stat) => FiraError::new(ErrorCode::Auth, format!("NFS 认证失败：{stat:?}")),
        other => FiraError::new(ErrorCode::Network, format!("NFS RPC 错误：{other}")),
    }
}

/// `ConnectError` → `FiraError`。
fn connect_err(err: ConnectError) -> FiraError {
    match err {
        ConnectError::Io(e) => FiraError::new(ErrorCode::Network, format!("NFS 连接失败：{e}")),
        ConnectError::Portmap(e) => {
            FiraError::new(ErrorCode::Network, format!("NFS portmapper 失败：{e}"))
        }
        ConnectError::Mount(e) => {
            FiraError::new(ErrorCode::NotFound, format!("NFS 挂载导出失败：{e}"))
        }
    }
}

/// 列出服务器的 NFS 导出（MOUNT 协议的 `EXPORT` 过程）。
///
/// `url` 只需要 `nfs://host[:port]`（端口是 portmapper 端口），导出路径可以省略。
pub async fn list_exports(url: &str) -> Result<Vec<crate::ShareInfo>> {
    use nfs3_client::net::Connector;
    use std::net::{IpAddr, SocketAddr};

    let target = parse_nfs_target(url, false)?;
    tracing::debug!(target: "vfs::nfs", host = %target.host, "列出 NFS 导出");
    let host = resolve_host(&target.host, target.pmap_port).await?;
    let ip: IpAddr = host
        .parse()
        .map_err(|_| FiraError::new(ErrorCode::Network, "NFS: 主机地址不合法"))?;
    let net = |e: std::io::Error| FiraError::new(ErrorCode::Network, format!("NFS 连接失败：{e}"));
    let mount_port = match target.mount_port {
        Some(port) => port,
        None => {
            let io = TokioConnector
                .connect(SocketAddr::new(ip, target.pmap_port))
                .await
                .map_err(net)?;
            let mut portmapper = nfs3_client::PortmapperClient::new(io);
            portmapper
                .getport(
                    nfs3_client::nfs3_types::mount::PROGRAM,
                    nfs3_client::nfs3_types::mount::VERSION,
                    nfs3_client::nfs3_types::portmap::IPPROTO_TCP,
                )
                .await
                .map_err(|e| {
                    FiraError::new(ErrorCode::Network, format!("NFS portmapper 失败：{e}"))
                })?
        }
    };
    let io = TokioConnector
        .connect(SocketAddr::new(ip, mount_port))
        .await
        .map_err(net)?;
    let mut mount = nfs3_client::MountClient::new(io);
    let exports = mount.export().await.map_err(rpc_err)?;
    Ok(exports
        .0
        .into_iter()
        .map(|node| crate::ShareInfo {
            name: String::from_utf8_lossy(node.ex_dir.0.as_ref()).into_owned(),
            comment: String::new(),
        })
        .filter(|s| !s.name.is_empty())
        .collect())
}

/// 解析 `nfs://host[:port]/export[?subdir=a/b]`。
fn parse_nfs_url(url: &str) -> Result<NfsTarget> {
    parse_nfs_target(url, true)
}

/// 解析 NFS 地址；`require_export` 为假时允许只有主机（列导出用）。
fn parse_nfs_target(url: &str, require_export: bool) -> Result<NfsTarget> {
    let rest = url
        .strip_prefix("nfs://")
        .ok_or_else(|| FiraError::invalid("NFS 地址必须以 nfs:// 开头"))?;

    // 拆出查询串（`?pmport=...`）和片段。
    let (rest, query) = match rest.split_once('?') {
        Some((head, tail)) => (head, tail.split('#').next().unwrap_or("")),
        None => (rest.split('#').next().unwrap_or(rest), ""),
    };

    let (authority, path) = match rest.find('/') {
        Some(idx) => (&rest[..idx], &rest[idx..]),
        None => (rest, ""),
    };

    // 主机 + 可选端口。IPv6 用 `[::1]` 形式。
    let (host, port_part) = if let Some(stripped) = authority.strip_prefix('[') {
        let end = stripped
            .find(']')
            .ok_or_else(|| FiraError::invalid("NFS 地址的 IPv6 主机缺少 `]`"))?;
        let host = &stripped[..end];
        let after = &stripped[end + 1..];
        let port = after.strip_prefix(':');
        if !after.is_empty() && port.is_none() {
            return Err(FiraError::invalid("NFS 地址的 IPv6 主机后面只能是端口"));
        }
        (format!("[{host}]"), port)
    } else {
        match authority.rsplit_once(':') {
            Some((host, port)) => (host.to_string(), Some(port)),
            None => (authority.to_string(), None),
        }
    };

    if host.is_empty() {
        return Err(FiraError::invalid("NFS 地址缺少主机名"));
    }

    let export = percent_decode(path);
    if require_export && (export.is_empty() || export == "/") {
        return Err(FiraError::invalid(
            "NFS 地址必须带导出路径，例如 nfs://192.168.1.10/volume1/music",
        ));
    }
    if export.contains("..") {
        return Err(FiraError::invalid("NFS 导出路径不允许包含 `..`"));
    }

    let mut target = NfsTarget {
        host,
        // URL 里的端口在 NFS 上没有唯一含义，这里当作 portmapper 端口。
        pmap_port: parse_port(port_part)?.unwrap_or(PMAP_PORT),
        mount_port: None,
        nfs_port: None,
        export,
        privileged: false,
        subdir: String::new(),
    };

    for pair in query.split('&').filter(|s| !s.is_empty()) {
        let (key, value) = match pair.split_once('=') {
            Some(kv) => kv,
            None => continue,
        };
        match key {
            "pmport" | "portmapper" => {
                if let Some(port) = parse_port(Some(value))? {
                    target.pmap_port = port;
                }
            }
            "mountport" => target.mount_port = parse_port(Some(value))?,
            "nfsport" => target.nfs_port = parse_port(Some(value))?,
            "privileged" => target.privileged = matches!(value, "1" | "true" | "yes"),
            "subdir" => {
                let raw = percent_decode(&value.replace('+', " "));
                target.subdir = VfsPath::parse(&raw)
                    .ok_or_else(|| FiraError::invalid("NFS 子目录不允许包含 `..`"))?
                    .as_str()
                    .to_string();
            }
            // 未知参数忽略：源配置里可能带着给别的后端用的选项。
            _ => {}
        }
    }

    Ok(target)
}

/// 解析可选端口号。
fn parse_port(raw: Option<&str>) -> Result<Option<u16>> {
    let Some(raw) = raw else { return Ok(None) };
    if raw.is_empty() {
        return Ok(None);
    }
    raw.parse::<u16>()
        .map(Some)
        .map_err(|_| FiraError::invalid(format!("NFS 端口不合法：{raw}")))
}

/// 朴素的 percent 解码（导出路径里可能有中文/空格）。
fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        // 按字节判断，绝不能拿 &str 的按字节切片：`%` 后面跟中文时
        // `input[i + 1..i + 3]` 会切开多字节字符而 panic（导出路径里
        // 完全可能出现 `100%音乐` 这种写法）。
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && bytes[i + 1].is_ascii_hexdigit()
            && bytes[i + 2].is_ascii_hexdigit()
        {
            let hex = [bytes[i + 1], bytes[i + 2]];
            if let Ok(text) = std::str::from_utf8(&hex) {
                if let Ok(value) = u8::from_str_radix(text, 16) {
                    out.push(value);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    // 测试里允许 unwrap/expect/panic：失败信息比返回 Result 更直观。
    #![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

    use super::*;

    #[test]
    fn entry_names_skip_empty_and_relative() {
        assert!(!usable_entry_name(""));
        assert!(!usable_entry_name("."));
        assert!(!usable_entry_name(".."));
        assert!(!usable_entry_name("Music/Albums"));
        assert!(usable_entry_name("Music"));
        assert!(usable_entry_name("音乐"));
    }

    #[test]
    fn percent_decode_never_panics_on_non_ascii_after_percent() {
        // 一个 `%` 后面直接跟中文：以前会按字节切 &str，panic。
        assert_eq!(percent_decode("100%音乐"), "100%音乐");
        assert_eq!(percent_decode("%音"), "%音");
        // 正常编码仍然解码。
        assert_eq!(percent_decode("%E9%9F%B3%E4%B9%90"), "音乐");
        assert_eq!(percent_decode("100%25"), "100%");
        assert_eq!(percent_decode("a%2"), "a%2");
    }

    #[test]
    fn parses_minimal_url() {
        let t = parse_nfs_url("nfs://192.168.1.10/volume1/music").expect("应能解析");
        assert_eq!(t.host, "192.168.1.10");
        assert_eq!(t.pmap_port, 111);
        assert_eq!(t.export, "/volume1/music");
        assert!(t.mount_port.is_none());
        assert!(!t.privileged);
    }

    #[test]
    fn parses_port_and_options() {
        let t = parse_nfs_url("nfs://10.0.0.5:1111/data?mountport=20048&nfsport=2049&privileged=1")
            .expect("应能解析");
        assert_eq!(t.pmap_port, 1111);
        assert_eq!(t.mount_port, Some(20048));
        assert_eq!(t.nfs_port, Some(2049));
        assert!(t.privileged);
    }

    #[test]
    fn parses_ipv6_host() {
        let t = parse_nfs_url("nfs://[fe80::1]/export").expect("应能解析");
        assert_eq!(t.host, "[fe80::1]");
        assert_eq!(t.export, "/export");
    }

    #[test]
    fn parses_subdir_and_host_only_target() {
        let t = parse_nfs_url("nfs://nas/volume1/music?subdir=FLAC%2F%E5%8F%A4%E5%85%B8/")
            .expect("应能解析");
        assert_eq!(t.export, "/volume1/music");
        assert_eq!(t.subdir, "FLAC/古典");
        let t = parse_nfs_url("nfs://nas/export?subdir=A/./B").expect("应能解析");
        assert_eq!(t.subdir, "A/B");
        let t = parse_nfs_target("nfs://nas:1111", false).expect("列导出时可以不带导出路径");
        assert_eq!(t.host, "nas");
        assert_eq!(t.pmap_port, 1111);
        assert_eq!(t.export, "");
    }

    #[test]
    fn decodes_chinese_export_path() {
        let t = parse_nfs_url("nfs://nas/%E9%9F%B3%E4%B9%90").expect("应能解析");
        assert_eq!(t.export, "/音乐");
    }

    #[test]
    fn rejects_bad_urls() {
        assert!(parse_nfs_url("http://nas/export").is_err());
        assert!(parse_nfs_url("nfs://nas").is_err(), "缺导出路径");
        assert!(parse_nfs_url("nfs:///export").is_err(), "缺主机");
        assert!(
            parse_nfs_url("nfs://nas/export/../etc").is_err(),
            "不允许 .."
        );
        assert!(parse_nfs_url("nfs://nas/export?nfsport=abc").is_err());
        assert!(parse_nfs_url("nfs://nas/export?subdir=a/../b").is_err());
    }

    #[test]
    fn host_without_port_resolves_via_lookup_shape() {
        // 纯逻辑检查：IP 字面量不需要 DNS。
        let t = parse_nfs_url("nfs://127.0.0.1/export").expect("应能解析");
        assert_eq!(t.host, "127.0.0.1");
    }

    #[test]
    fn error_codes_map_from_nfsstat() {
        assert_eq!(
            nfsstat_err(nfsstat3::NFS3ERR_NOENT, "x").code,
            ErrorCode::NotFound
        );
        assert_eq!(
            nfsstat_err(nfsstat3::NFS3ERR_ACCES, "x").code,
            ErrorCode::PermissionDenied
        );
        assert_eq!(
            nfsstat_err(nfsstat3::NFS3ERR_NOTDIR, "x").code,
            ErrorCode::InvalidArgument
        );
        assert_eq!(
            nfsstat_err(nfsstat3::NFS3ERR_NOTSUPP, "x").code,
            ErrorCode::Unsupported
        );
        assert_eq!(
            nfsstat_err(nfsstat3::NFS3ERR_STALE, "x").code,
            ErrorCode::Network
        );
    }

    #[test]
    fn fattr_converts_to_file_meta() {
        let mut attrs = fattr3 {
            type_: ftype3::NF3DIR,
            mode: 0o755,
            nlink: 2,
            uid: 0,
            gid: 0,
            size: 4096,
            used: 4096,
            rdev: Default::default(),
            fsid: 1,
            fileid: 2,
            atime: nfs3::nfstime3::default(),
            mtime: nfs3::nfstime3 {
                seconds: 1_700_000_000,
                nseconds: 500_000_000,
            },
            ctime: nfs3::nfstime3::default(),
        };
        let meta = fattr_meta(&attrs);
        assert_eq!(meta.kind, EntryKind::Dir);
        assert_eq!(meta.size, 4096);
        assert_eq!(meta.mtime_ms, 1_700_000_000_500);
        attrs.type_ = ftype3::NF3REG;
        assert_eq!(fattr_meta(&attrs).kind, EntryKind::File);
        attrs.type_ = ftype3::NF3LNK;
        assert_eq!(fattr_meta(&attrs).kind, EntryKind::Other);
    }

    #[test]
    fn name_roundtrip_and_invalid_utf8() {
        let name = nfs_name("中文.flac");
        assert_eq!(decode_name(&name.0).as_deref(), Some("中文.flac"));
        let bad = Opaque::borrowed(&[0xff, 0xfe]);
        assert!(decode_name(&bad).is_none());
    }

    #[test]
    fn fh_cache_evicts_path_and_ancestors_and_detects_stale_errors() {
        let cache: Cache<String, nfs_fh3> = Cache::builder().max_capacity(32).build();
        let dummy_fh = || nfs_fh3 {
            data: Opaque::owned(vec![1, 2, 3, 4]),
        };
        cache.insert("Movies".to_string(), dummy_fh());
        cache.insert("Movies/4K".to_string(), dummy_fh());
        cache.insert("Movies/4K/Dune.mkv".to_string(), dummy_fh());
        cache.insert("TV/Show.mkv".to_string(), dummy_fh());

        let target = VfsPath::parse("Movies/4K/Dune.mkv").expect("path");
        evict_path_and_ancestors(&cache, &target);

        assert!(cache.get("Movies/4K/Dune.mkv").is_none());
        assert!(cache.get("Movies/4K").is_none());
        assert!(cache.get("Movies").is_none());
        assert!(cache.get("TV/Show.mkv").is_some());

        assert!(is_stale_fh_error(&nfsstat_err(
            nfsstat3::NFS3ERR_STALE,
            "read"
        )));
        assert!(is_stale_fh_error(&nfsstat_err(
            nfsstat3::NFS3ERR_BADHANDLE,
            "getattr"
        )));
        assert!(!is_stale_fh_error(&nfsstat_err(
            nfsstat3::NFS3ERR_NOENT,
            "lookup"
        )));
    }

    #[tokio::test]
    async fn session_op_times_out_evicts_cache_and_retries_once_when_reused() {
        use std::sync::atomic::{AtomicUsize, Ordering};

        // 1. Fresh session stalling mid-RPC times out promptly, drops session & clears fh_cache.
        let slot: Mutex<Option<u32>> = Mutex::new(None);
        let mounts = AtomicUsize::new(0);
        let invalidations = AtomicUsize::new(0);
        let err = run_nfs_session_op(
            &slot,
            Duration::from_millis(40),
            "nas.invalid",
            "/media",
            || async {
                let id = mounts.fetch_add(1, Ordering::SeqCst) as u32 + 1;
                Ok(id)
            },
            || {
                invalidations.fetch_add(1, Ordering::SeqCst);
            },
            |_s| {
                Box::pin(async {
                    tokio::time::sleep(Duration::from_secs(2)).await;
                    Ok::<u32, FiraError>(1)
                })
            },
        )
        .await
        .expect_err("stalled fresh RPC must time out");
        assert_eq!(err.code, ErrorCode::Network);
        assert!(slot.lock().await.is_none(), "session must be dropped");
        assert_eq!(invalidations.load(Ordering::SeqCst), 1);
        assert_eq!(mounts.load(Ordering::SeqCst), 1);

        // 2. Cached idle session failing with Network automatically remounts & retries once.
        let slot: Mutex<Option<u32>> = Mutex::new(Some(1));
        let mounts = AtomicUsize::new(0);
        let invalidations = AtomicUsize::new(0);
        let val = run_nfs_session_op(
            &slot,
            Duration::from_millis(200),
            "nas.invalid",
            "/media",
            || async {
                let id = mounts.fetch_add(1, Ordering::SeqCst) as u32 + 2;
                Ok(id)
            },
            || {
                invalidations.fetch_add(1, Ordering::SeqCst);
            },
            |s| {
                let session_gen = *s;
                Box::pin(async move {
                    if session_gen == 1 {
                        Err(FiraError::new(ErrorCode::Network, "broken pipe"))
                    } else {
                        Ok(session_gen * 10)
                    }
                })
            },
        )
        .await
        .expect("reused stale session should reconnect and succeed");
        assert_eq!(val, 20);
        assert_eq!(*slot.lock().await, Some(2));
        assert_eq!(mounts.load(Ordering::SeqCst), 1);
        assert_eq!(invalidations.load(Ordering::SeqCst), 1);

        // 3. Reused session stalling mid-RPC times out, remounts once, and succeeds on fresh session.
        let slot: Mutex<Option<u32>> = Mutex::new(Some(1));
        let mounts = AtomicUsize::new(0);
        let val = run_nfs_session_op(
            &slot,
            Duration::from_millis(40),
            "nas.invalid",
            "/media",
            || async {
                let id = mounts.fetch_add(1, Ordering::SeqCst) as u32 + 2;
                Ok(id)
            },
            || {},
            |s| {
                let session_gen = *s;
                Box::pin(async move {
                    if session_gen == 1 {
                        tokio::time::sleep(Duration::from_secs(2)).await;
                    }
                    Ok(session_gen)
                })
            },
        )
        .await
        .expect("reused timed-out session should remount once and succeed");
        assert_eq!(val, 2);
        assert_eq!(mounts.load(Ordering::SeqCst), 1);
    }

    #[tokio::test]
    async fn write_all_advances_across_64kib_short_writes_and_rejects_zero_progress() {
        // 模拟 64 KiB wtmax NFSv3 导出，写入 200 KiB（> 64 KiB）时每次只接受 64 KiB。
        let payload: Vec<u8> = (0..200 * 1024usize).map(|i| (i % 251) as u8).collect();
        let written = std::sync::Arc::new(tokio::sync::Mutex::new(Vec::<u8>::new()));
        let offsets = std::sync::Arc::new(tokio::sync::Mutex::new(Vec::<u64>::new()));

        let w_ref = std::sync::Arc::clone(&written);
        let o_ref = std::sync::Arc::clone(&offsets);
        write_all_with(&payload, WRITE_CHUNK, move |offset, chunk| {
            let w_ref = std::sync::Arc::clone(&w_ref);
            let o_ref = std::sync::Arc::clone(&o_ref);
            async move {
                o_ref.lock().await.push(offset);
                let accept = chunk.len().min(64 * 1024);
                w_ref.lock().await.extend_from_slice(&chunk[..accept]);
                Ok(accept as u32)
            }
        })
        .await
        .expect("short writes must advance pos += ok.count");

        assert_eq!(*written.lock().await, payload);
        assert_eq!(*offsets.lock().await, vec![0, 65_536, 131_072, 196_608]);

        // 零字节短写必须报错而不是死循环。
        let err = write_all_with(&payload[..128], WRITE_CHUNK, |_, _| async { Ok(0) })
            .await
            .expect_err("zero-byte write must fail");
        assert_eq!(err.code, ErrorCode::Io);
    }
}
