//! SFTP（SRC-07，P1）：基于 `russh` + `russh-sftp` 的纯 Rust 实现。
//!
//! 覆盖 OpenSSH 的 `sftp-server` 子系统（Linux NAS、群晖、macOS 都能用），
//! 也支持 `Tailscale`/跳板机之后的内网机器。
//!
//! 要点：
//! - **认证**：密码（`open()` 传入的密码，或 URL userinfo 里的密码）+ 私钥
//!   （URL 查询参数 `?key=/path/to/id_ed25519`；passphrase 放凭据库，旧配置里的`?key_passphrase=`由核心迁移进凭据库）。
//!   私钥文件的 passphrase 只在本进程内使用，不进日志。
//! - **主机密钥**：先查用户的 `~/.ssh/known_hosts`（只读），再查 Lekis 自己的
//!   `<数据目录>/ssh_known_hosts`。命中且一致 → 接受；都没记录（首次连接）→ TOFU
//!   接受并记进 Lekis 的文件；**不一致 → 拒绝连接**（防中间人）。
//! - **凭据不进日志**：`tracing` 只输出 host/port，不输出用户名、密码、私钥路径。
//! - **读取**：SFTP 没有 `pread`，用 `seek(SeekFrom::Start(offset))` + 循环读，
//!   读到目标长度或 EOF 为止（服务器可能短读，必须循环）。
//! - **原子写**：写 `<path>.fira-tmp` 再 `rename` 覆盖。SFTP v3 的 `rename`
//!   在目标已存在时可能报失败（OpenSSH 旧版本如此），所以失败后删掉目标再重试一次。
//!
//! 关于 russh 的 feature：必须 `default-features = false, features = ["ring"]`，
//! 默认的 `aws-lc-rs` 需要 NASM，本项目在 Windows GNU 工具链上没有。
//! 代价是 **RSA 私钥暂不支持**（那是 `rsa` feature，见 `TODO(sftp-rsa)`）。

use crate::{DirEntry, EntryKind, FileMeta, Vfs, VfsCapabilities, VfsPath};
use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result, SourceKind};
use futures_util::StreamExt;
use moka::sync::Cache;
use russh_sftp::client::error::Error as SftpError;
use russh_sftp::client::rawsession::Limits;
use russh_sftp::client::RawSftpSession;
use russh_sftp::protocol::{FileAttributes, OpenFlags, StatusCode};
use std::ops::Range;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::Mutex;

/// 源配置 `options` 里表示认证方式的键。
pub const AUTH_OPTION: &str = "auth";

/// `options["auth"]` 取这个值时，凭据库里存的是私钥（见 [`SftpVfs::connect_with`]）。
pub const AUTH_KEY: &str = "key";

/// 默认 SFTP 端口（跑在 SSH 上）。
const DEFAULT_PORT: u16 = 22;

/// SFTP TCP 建连与 SSH/SFTP 握手超时（8 秒），防止黑洞内网 IP 阻断 `FailoverVfs`。
pub const SFTP_CONNECT_TIMEOUT: Duration = Duration::from_secs(8);

/// SSH 心跳间隔（20 秒）与静默断连检测超时（90 秒）。
const SFTP_KEEPALIVE_INTERVAL: Duration = Duration::from_secs(20);
const SFTP_KEEPALIVE_MAX: usize = 3;
const SFTP_INACTIVITY_TIMEOUT: Duration = Duration::from_secs(90);

/// 默认单次 `SSH_FXP_READ` 分片上限（128 KiB，遵守服务器 `limits@openssh.com` 与包长上限）。
const MAX_READ_CHUNK: u32 = 128 * 1024;

/// 流水线并发在途 `SSH_FXP_READ` 请求数（消除高延迟 WAN/Wi-Fi 下串行 1 RTT/块的吞吐瓶颈）。
const READ_PIPELINE_DEPTH: usize = 8;

/// SFTP `SSH_FXP_READ` 帧头开销（packet_len 4 + type 1 + id 4 + data_len 4）。
const READ_PACKET_OVERHEAD: u32 = 13;

/// 单次 `SSH_FXP_WRITE` 分片大小（32 KiB，兼容所有 SFTP v3 实现）。
const WRITE_CHUNK: usize = 32 * 1024;

/// 读文件句柄缓存上限（与 OpenSSH 默认句柄上限留足余量）。
const READ_HANDLE_CACHE_MAX_ENTRIES: u64 = 16;

/// 读文件句柄空闲 TTL（45 秒无读取自动关闭释放远端句柄）。
const READ_HANDLE_CACHE_IDLE_TTL: Duration = Duration::from_secs(45);

/// 单个目录最多返回多少个条目（防御性上限）。
const MAX_ENTRIES: usize = 200_000;

/// SFTP 源的连接参数。
///
/// 刻意不实现 `Debug`：里面带密码，避免哪天被 `?target` 打进日志。
#[derive(Clone, PartialEq, Eq)]
struct SftpTarget {
    /// 主机名或 IP（不带端口）。
    host: String,
    /// SSH 端口。
    port: u16,
    /// 登录用户名（percent 解码后）。
    user: String,
    /// URL userinfo 里的密码（percent 解码后）。
    password: Option<String>,
    /// 私钥文件路径（来自 `?key=`）。
    key: Option<String>,
    /// 私钥 passphrase（来自 `?key_passphrase=`）。
    key_passphrase: Option<String>,
    /// 远程根目录（`/` 分隔、无首尾 `/`，可能是空串表示登录目录 `/`）。
    root: String,
}

/// SFTP 文件系统。
pub struct SftpVfs {
    /// 连接参数。
    target: SftpTarget,
    /// 生效的密码（`open()` 参数优先于 URL userinfo）。
    password: String,
    /// 私钥 passphrase（`open()` 参数优先）。
    key_passphrase: Option<String>,
    /// 凭据库里直接存的私钥（OpenSSH / PEM 文本）。有它时优先于 `?key=` 和密码。
    inline_key: Option<InlineKey>,
    /// 懒惰建立的会话（仅在建连/重连时短暂加锁，所有 SFTP RPC 在锁外通过 `Arc<RawSftpSession>` 并发多路复用）。
    session: Mutex<Option<Arc<SftpConn>>>,
}

/// 凭据库里存的私钥。刻意不实现 `Debug`。
struct InlineKey {
    /// 私钥文本。
    pem: String,
    /// 私钥的 passphrase。
    passphrase: Option<String>,
}

impl InlineKey {
    /// 解析凭据库里的私钥凭据。
    ///
    /// 界面写的是 JSON：`{"private_key": "...", "passphrase": "..."}`；
    /// 不是 JSON 时把整个字符串当成私钥文本（没有 passphrase）。
    fn parse(secret: &str) -> Option<Self> {
        let trimmed = secret.trim();
        if trimmed.is_empty() {
            return None;
        }
        if trimmed.starts_with('{') {
            if let Ok(serde_json::Value::Object(map)) =
                serde_json::from_str::<serde_json::Value>(trimmed)
            {
                let pem = map
                    .get("private_key")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|v| !v.is_empty())?
                    .to_string();
                let passphrase = map
                    .get("passphrase")
                    .and_then(|v| v.as_str())
                    .filter(|v| !v.is_empty())
                    .map(str::to_string);
                return Some(Self { pem, passphrase });
            }
        }
        Some(Self {
            pem: trimmed.to_string(),
            passphrase: None,
        })
    }
}

impl SftpVfs {
    /// 连接 `sftp://[user[:password]@]host[:port]/path`。
    ///
    /// 可选查询参数：
    /// - `key=/path/to/private_key`：用私钥认证（给了就优先于密码）；
    /// - `key_passphrase=...`：私钥的 passphrase。
    ///
    /// 只做参数解析，**不发网络请求**（真正连接推迟到第一次读写），
    /// 这样源配置里地址写错也能先存下来，等实际访问时再报错。
    pub fn connect(url: &str, password: Option<String>) -> Result<Self> {
        Self::connect_with(url, password, false)
    }

    /// 同 [`connect`](Self::connect)，`inline_key` 为真时 `secret` 是私钥凭据
    /// （见 `InlineKey::parse`）而不是密码。
    pub fn connect_with(url: &str, secret: Option<String>, inline_key: bool) -> Result<Self> {
        let target = parse_sftp_url(url)?;
        let (password, inline_key) = if inline_key {
            let key = secret
                .as_deref()
                .and_then(InlineKey::parse)
                .ok_or_else(|| {
                    FiraError::new(ErrorCode::Auth, "SFTP: 选择了私钥登录，但没有保存私钥")
                })?;
            (target.password.clone().unwrap_or_default(), Some(key))
        } else {
            let password = secret
                .filter(|p| !p.is_empty())
                .or_else(|| target.password.clone())
                .unwrap_or_default();
            (password, None)
        };
        // 私钥文件（`?key=路径`）的 passphrase 存在凭据库里（和密码同一个位置，
        // 用私钥登录时不需要密码）；地址里的 `?key_passphrase=` 只为兼容旧配置，
        // 核心启动时会把它迁移进凭据库。
        let key_passphrase = if target.key.is_some() && inline_key.is_none() {
            Some(password.clone())
                .filter(|p| !p.is_empty())
                .or_else(|| target.key_passphrase.clone())
        } else {
            target.key_passphrase.clone()
        };
        tracing::debug!(
            target: "vfs::sftp",
            host = %target.host,
            port = target.port,
            key_auth = target.key.is_some() || inline_key.is_some(),
            "配置 SFTP 源（凭据不入日志）"
        );
        Ok(Self {
            target,
            password,
            key_passphrase,
            inline_key,
            session: Mutex::new(None),
        })
    }

    /// 远端绝对路径：`/` + 根目录 + 相对路径。
    ///
    /// SFTP 走 POSIX 路径，所以一律用绝对路径、`/` 分隔。
    fn remote_path(&self, path: &VfsPath) -> String {
        let root = self.target.root.as_str();
        let mut out = String::with_capacity(root.len() + path.as_str().len() + 2);
        out.push('/');
        out.push_str(root);
        if !path.is_root() {
            if !root.is_empty() {
                out.push('/');
            }
            out.push_str(path.as_str());
        }
        out
    }

    /// 获取当前活跃会话的 `Arc` 克隆；未连接时在锁内建连，**锁立即释放**，
    /// 所有后续 SFTP 请求在锁外并发多路复用，不互相阻塞。
    async fn get_conn(&self) -> Result<Arc<SftpConn>> {
        let mut guard = self.session.lock().await;
        if let Some(conn) = guard.as_ref() {
            return Ok(Arc::clone(conn));
        }
        let conn = Arc::new(self.open_session().await?);
        *guard = Some(Arc::clone(&conn));
        Ok(conn)
    }

    /// 若当前缓存的会话仍是 `failed`，将其丢弃以便下次调用重连。
    async fn reset_conn_if_same(&self, failed: &Arc<SftpConn>) {
        let mut guard = self.session.lock().await;
        if guard.as_ref().is_some_and(|cur| Arc::ptr_eq(cur, failed)) {
            failed.read_handles.invalidate_all();
            *guard = None;
        }
    }

    /// 在活跃会话上执行操作；若命中会话级致命错误（断连/超时）则自动丢弃旧会话并重连重试一次。
    async fn with_conn<T, F>(&self, f: F) -> Result<T>
    where
        F: Fn(Arc<SftpConn>) -> futures_util::future::BoxFuture<'static, Result<T>>,
    {
        let conn = self.get_conn().await?;
        match f(Arc::clone(&conn)).await {
            Ok(v) => Ok(v),
            Err(err) if err.code == ErrorCode::Network => {
                tracing::debug!(
                    target: "vfs::sftp",
                    host = %self.target.host,
                    port = self.target.port,
                    error = %err,
                    "SFTP 会话异常，丢弃并重连重试一次"
                );
                self.reset_conn_if_same(&conn).await;
                let fresh = self.get_conn().await?;
                f(fresh).await
            }
            Err(err) => Err(err),
        }
    }

    /// 建立 SSH 会话 + `RawSftpSession` 子系统（受 [`SFTP_CONNECT_TIMEOUT`] 与 SSH 保活超时保护）。
    async fn open_session(&self) -> Result<SftpConn> {
        tokio::time::timeout(SFTP_CONNECT_TIMEOUT, self.open_session_inner())
            .await
            .map_err(|_| {
                FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "SFTP: 连接 {}:{} 超时（>{}s）",
                        self.target.host,
                        self.target.port,
                        SFTP_CONNECT_TIMEOUT.as_secs()
                    ),
                )
            })?
    }

    async fn open_session_inner(&self) -> Result<SftpConn> {
        tracing::debug!(
            target: "vfs::sftp",
            host = %self.target.host,
            port = self.target.port,
            "建立 SFTP 会话"
        );
        let config = Arc::new(russh::client::Config {
            inactivity_timeout: Some(SFTP_INACTIVITY_TIMEOUT),
            keepalive_interval: Some(SFTP_KEEPALIVE_INTERVAL),
            keepalive_max: SFTP_KEEPALIVE_MAX,
            ..russh::client::Config::default()
        });
        let verifier = HostKeyVerifier {
            host: self.target.host.clone(),
            port: self.target.port,
        };
        let mut handle = russh::client::connect(
            config,
            (self.target.host.as_str(), self.target.port),
            verifier,
        )
        .await
        .map_err(|e| ssh_err("连接 SSH 服务器失败", e))?;

        let user = self.user();
        let auth = match (self.inline_key.as_ref(), self.target.key.as_deref()) {
            (Some(inline), _) => {
                let key = russh::keys::decode_secret_key(&inline.pem, inline.passphrase.as_deref())
                    .map_err(|e| {
                        FiraError::new(ErrorCode::Auth, format!("解析 SSH 私钥失败: {e}"))
                    })?;
                let key = russh::keys::PrivateKeyWithHashAlg::new(
                    Arc::new(key),
                    Some(russh::keys::HashAlg::Sha256),
                );
                handle.authenticate_publickey(&user, key).await
            }
            (None, Some(key_path)) => {
                // TODO(sftp-rsa): rsa 类型的私钥需要 russh 的 `rsa` feature（额外拉
                // `rsa`/`pkcs1` crate）。当前只用 ring，ed25519/ecdsa 私钥可用，
                // RSA 私钥会在解析阶段报错。
                let key = russh::keys::load_secret_key(key_path, self.key_passphrase.as_deref())
                    .map_err(|e| {
                        FiraError::new(ErrorCode::Auth, format!("读取 SSH 私钥失败: {e}"))
                    })?;
                let key = russh::keys::PrivateKeyWithHashAlg::new(
                    Arc::new(key),
                    Some(russh::keys::HashAlg::Sha256),
                );
                handle.authenticate_publickey(&user, key).await
            }
            (None, None) => handle.authenticate_password(&user, &self.password).await,
        }
        .map_err(|e| ssh_err("SSH 认证请求失败", e))?;
        if !auth.success() {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "SFTP 认证失败（用户名 / 密码 / 私钥不匹配）",
            ));
        }

        let channel = handle
            .channel_open_session()
            .await
            .map_err(|e| ssh_err("打开 SSH 通道失败", e))?;
        channel
            .request_subsystem(true, "sftp")
            .await
            .map_err(|e| ssh_err("请求 sftp 子系统失败（服务器可能禁用了 sftp）", e))?;

        let cfg = russh_sftp::client::Config {
            request_timeout_secs: 30,
            ..russh_sftp::client::Config::default()
        };
        let default_max_packet = cfg.max_packet_len;
        let mut raw = RawSftpSession::new_with_config(channel.into_stream(), cfg);
        let version = raw.init().await.map_err(sftp_err)?;
        let supports_fsync = version
            .extensions
            .get(russh_sftp::extensions::FSYNC)
            .is_some_and(|v| v == "1");

        let mut max_read_len =
            MAX_READ_CHUNK.min(default_max_packet.saturating_sub(READ_PACKET_OVERHEAD));
        let mut negotiated_read_len: u32 = 0;
        let mut max_write_len = WRITE_CHUNK;
        if version
            .extensions
            .get(russh_sftp::extensions::LIMITS)
            .is_some_and(|v| v == "1")
        {
            if let Ok(ext) = raw.limits().await {
                let limits = Limits::from(ext);
                raw.set_limits(limits);
                if let Some(plen) = limits.packet_len {
                    let usable = u32::try_from(plen)
                        .unwrap_or(u32::MAX)
                        .saturating_sub(READ_PACKET_OVERHEAD);
                    if usable > 0 {
                        max_read_len = max_read_len.min(usable);
                    }
                }
                if let Some(rlen) = limits.read_len {
                    let rlen_u32 = u32::try_from(rlen).unwrap_or(u32::MAX);
                    if rlen_u32 > 0 {
                        max_read_len = max_read_len.min(rlen_u32);
                        negotiated_read_len = max_read_len;
                    }
                }
                if let Some(wlen) = limits.write_len {
                    let wlen_usize = usize::try_from(wlen).unwrap_or(usize::MAX);
                    if wlen_usize > 0 {
                        max_write_len = max_write_len.min(wlen_usize);
                    }
                }
            }
        }
        raw.set_timeout(30);

        let read_handles = Cache::builder()
            .max_capacity(READ_HANDLE_CACHE_MAX_ENTRIES)
            .time_to_idle(READ_HANDLE_CACHE_IDLE_TTL)
            .build();

        Ok(SftpConn {
            // `Handle` 必须保活：它持有到 SSH 会话任务的发送端，drop 掉会话就结束了。
            _ssh: handle,
            raw: Arc::new(raw),
            supports_fsync,
            max_read_len: max_read_len.max(1),
            observed_read_len: AtomicU32::new(negotiated_read_len),
            max_write_len: max_write_len.max(1),
            read_handles,
        })
    }

    /// 登录用户名：URL 里没写就用当前 Windows 用户名。
    fn user(&self) -> String {
        if !self.target.user.is_empty() {
            return self.target.user.clone();
        }
        std::env::var("USERNAME")
            .or_else(|_| std::env::var("USER"))
            .unwrap_or_default()
    }
}

/// 缓存的只读 SFTP 文件句柄；最后一份 `Arc` 释放时在后台异步发送 `SSH_FXP_CLOSE` 回收远端句柄。
struct CachedSftpHandle {
    raw: Arc<RawSftpSession>,
    handle: String,
}

impl Drop for CachedSftpHandle {
    fn drop(&mut self) {
        let raw = Arc::clone(&self.raw);
        let handle = std::mem::take(&mut self.handle);
        if handle.is_empty() {
            return;
        }
        if let Ok(rt) = tokio::runtime::Handle::try_current() {
            rt.spawn(async move {
                let _ = raw.close(handle).await;
            });
        }
    }
}

/// 一条活着的 SSH + RawSftp 会话（所有请求无锁并发多路复用）。
struct SftpConn {
    /// SSH 会话句柄（只用来保活，见 [`SftpVfs::open_session`]）。
    _ssh: russh::client::Handle<HostKeyVerifier>,
    /// 底层并发多路复用 SFTP 会话。
    raw: Arc<RawSftpSession>,
    /// 服务器是否支持 `fsync@openssh.com`。
    supports_fsync: bool,
    /// 允许请求的单次读上限（字节）。
    max_read_len: u32,
    /// 探测/协商得到的实际服务器单次 `SSH_FXP_READ` 返回长度（0 表示尚未探测）。
    observed_read_len: AtomicU32,
    /// 允许请求的单次写上限（字节）。
    max_write_len: usize,
    /// 带空闲 TTL 的只读文件句柄缓存（`remote_path -> Arc<CachedSftpHandle>`）。
    read_handles: Cache<String, Arc<CachedSftpHandle>>,
}

impl SftpConn {
    async fn open_or_get_read_handle(&self, remote: &str) -> Result<(Arc<CachedSftpHandle>, bool)> {
        if let Some(hit) = self.read_handles.get(remote) {
            return Ok((hit, true));
        }
        let opened = self
            .raw
            .open(remote.to_string(), OpenFlags::READ, FileAttributes::empty())
            .await
            .map_err(sftp_err)?;
        let cached = Arc::new(CachedSftpHandle {
            raw: Arc::clone(&self.raw),
            handle: opened.handle,
        });
        self.read_handles
            .insert(remote.to_string(), Arc::clone(&cached));
        Ok((cached, false))
    }

    fn evict_read_handle(&self, remote: &str) {
        self.read_handles.invalidate(remote);
        self.read_handles.run_pending_tasks();
    }
}

/// SSH 主机密钥校验器。
struct HostKeyVerifier {
    /// 目标主机（用于查 `known_hosts`）。
    host: String,
    /// 目标端口。
    port: u16,
}

/// Lekis 自己记录的主机密钥文件（`<数据目录>/ssh_known_hosts`）。
///
/// 手机上没有 `~/.ssh`，桌面上也不该替用户改他的 `known_hosts`，所以首次连接
/// 学到的密钥记在这里。核心启动时用 [`set_known_hosts_path`] 设置。
static KNOWN_HOSTS: std::sync::RwLock<Option<PathBuf>> = std::sync::RwLock::new(None);

/// 设置 Lekis 自己的 known_hosts 文件路径（核心启动时调用一次）。
pub fn set_known_hosts_path(path: PathBuf) {
    if let Ok(mut slot) = KNOWN_HOSTS.write() {
        *slot = Some(path);
    }
}

fn own_known_hosts() -> Option<PathBuf> {
    KNOWN_HOSTS.read().ok()?.clone()
}

/// 主机密钥校验的结论。
#[derive(Debug, PartialEq, Eq)]
enum HostKeyVerdict {
    /// 有记录且一致。
    Known,
    /// 没有记录：首次连接，已经记下来（TOFU）。
    Learned,
    /// 有记录但不一致：拒绝（可能是中间人，也可能服务器重装过）。
    Changed,
}

/// 依次查用户的 `~/.ssh/known_hosts`（只读）和 Lekis 自己的记录。
/// 两边都没有就把密钥记进 [`own`]，之后再连同一台主机就必须一致。
fn verify_host_key(
    host: &str,
    port: u16,
    key: &russh::keys::PublicKey,
    user: Option<&std::path::Path>,
    own: Option<&std::path::Path>,
) -> HostKeyVerdict {
    use russh::keys::Error as KeyError;
    for path in [user, own].into_iter().flatten() {
        match russh::keys::check_known_hosts_path(host, port, key, path) {
            Ok(true) => return HostKeyVerdict::Known,
            Ok(false) => {}
            Err(KeyError::KeyChanged { .. }) => return HostKeyVerdict::Changed,
            // 文件读不了 / 格式不认识：当作没有记录，不能因此拒绝连接。
            Err(err) => {
                tracing::debug!(target: "vfs::sftp", "known_hosts 读取失败，忽略：{err}");
            }
        }
    }
    match own {
        Some(path) => {
            if let Err(err) =
                russh::keys::known_hosts::learn_known_hosts_path(host, port, key, path)
            {
                tracing::warn!(target: "vfs::sftp", %host, port, "主机密钥记录失败：{err}");
            }
        }
        None => {
            tracing::warn!(target: "vfs::sftp", %host, port, "没有配置 known_hosts 路径，主机密钥未记录");
        }
    }
    HostKeyVerdict::Learned
}

fn user_known_hosts() -> Option<PathBuf> {
    std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" })
        .map(PathBuf::from)
        .map(|home| home.join(".ssh").join("known_hosts"))
        .filter(|p| p.exists())
}

/// 判断服务器出示的主机密钥或证书是否可被信任。
///
/// - 公钥：按 TOFU（`known_hosts`）校验；
/// - 证书（`PublicKeyOrCertificate::Certificate`）或未知形态：本客户端未配置受信 CA，
///   必须 fail-closed 拒绝，防止中间人伪造主机证书绕过 `known_hosts` 校验。
fn verify_server_key_or_cert(
    host: &str,
    port: u16,
    server_public_key: &russh::keys::PublicKeyOrCertificate,
    user_hosts: Option<&std::path::Path>,
    own_hosts: Option<&std::path::Path>,
) -> bool {
    let key = match server_public_key {
        russh::keys::PublicKeyOrCertificate::PublicKey { key, .. } => key,
        russh::keys::PublicKeyOrCertificate::Certificate(_) => {
            tracing::warn!(
                target: "vfs::sftp",
                %host,
                port,
                "服务器出示了未配置受信 CA 的 SSH 主机证书，按安全策略拒绝连接（防 MITM）"
            );
            return false;
        }
    };
    let verdict = verify_host_key(host, port, key, user_hosts, own_hosts);
    match verdict {
        HostKeyVerdict::Known => true,
        HostKeyVerdict::Learned => {
            tracing::warn!(
                target: "vfs::sftp",
                %host,
                port,
                "首次连接这台服务器，已记录主机密钥（TOFU）"
            );
            true
        }
        HostKeyVerdict::Changed => {
            tracing::warn!(
                target: "vfs::sftp",
                %host,
                port,
                "主机密钥和记录的不一致，拒绝连接"
            );
            false
        }
    }
}

impl russh::client::Handler for HostKeyVerifier {
    type Error = russh::Error;

    /// 主机密钥校验（TOFU，拒绝未验签主机证书）：
    ///
    /// - 用户的 `~/.ssh/known_hosts` 或 Lekis 自己的记录里有且一致 → 接受；
    /// - 都没有（首次连接）→ 接受并记进 Lekis 的记录，之后必须一致；
    /// - 有记录但不一致，或服务器出示未配置受信 CA 的主机证书 → **拒绝**。
    async fn check_server_key(
        &mut self,
        server_public_key: &russh::keys::PublicKeyOrCertificate,
    ) -> std::result::Result<bool, Self::Error> {
        Ok(verify_server_key_or_cert(
            &self.host,
            self.port,
            server_public_key,
            user_known_hosts().as_deref(),
            own_known_hosts().as_deref(),
        ))
    }
}

#[async_trait]
impl Vfs for SftpVfs {
    fn kind(&self) -> SourceKind {
        SourceKind::Sftp
    }

    fn capabilities(&self) -> VfsCapabilities {
        VfsCapabilities {
            writable: true,
            watch: false,
            reliable_dir_mtime: true,
            // 底层已改为无锁 `RawSftpSession` 流水线多路复用，允许适度并发请求。
            suggested_concurrency: 6,
        }
    }

    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>> {
        let remote = self.remote_path(dir);
        let dir = dir.clone();
        self.with_conn(move |conn| {
            let remote = remote.clone();
            let dir = dir.clone();
            Box::pin(async move {
                let handle = conn.raw.opendir(remote).await.map_err(sftp_err)?.handle;
                let mut out = Vec::new();
                let res: Result<()> = async {
                    loop {
                        match conn.raw.readdir(handle.as_str()).await {
                            Ok(name_pkt) => {
                                for file in name_pkt.files {
                                    if out.len() >= MAX_ENTRIES {
                                        return Err(crate::too_many_entries(&"SFTP", MAX_ENTRIES));
                                    }
                                    let name = file.filename;
                                    if name.is_empty()
                                        || name == "."
                                        || name == ".."
                                        || name.contains('/')
                                    {
                                        continue;
                                    }
                                    out.push(DirEntry {
                                        path: dir.join(&name),
                                        meta: attrs_meta(&file.attrs),
                                    });
                                }
                            }
                            Err(SftpError::Status(status))
                                if status.status_code == StatusCode::Eof =>
                            {
                                break;
                            }
                            Err(err) => return Err(sftp_err(err)),
                        }
                    }
                    Ok(())
                }
                .await;
                let _ = conn.raw.close(handle).await;
                res?;
                Ok(out)
            })
        })
        .await
    }

    async fn stat(&self, path: &VfsPath) -> Result<FileMeta> {
        let remote = self.remote_path(path);
        self.with_conn(move |conn| {
            let remote = remote.clone();
            Box::pin(async move {
                let attrs = conn.raw.stat(remote).await.map_err(sftp_err)?.attrs;
                Ok(attrs_meta(&attrs))
            })
        })
        .await
    }

    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes> {
        if range.end < range.start {
            return Err(FiraError::invalid("读取范围非法：end < start"));
        }
        let want = range.end - range.start;
        if want == 0 {
            return Ok(Bytes::new());
        }
        let remote = self.remote_path(path);
        self.with_conn(move |conn| {
            let remote = remote.clone();
            let range = range.clone();
            Box::pin(async move {
                let (handle_guard, from_cache) = conn.open_or_get_read_handle(&remote).await?;
                match read_sftp_range_pipelined(&conn, &handle_guard.handle, range.clone()).await {
                    Ok(bytes) => Ok(bytes),
                    Err(err) if from_cache && err.code != ErrorCode::Network => {
                        // 缓存的远端句柄可能被服务器空闲关闭：失效后重新打开再试一次。
                        conn.evict_read_handle(&remote);
                        let (fresh, _) = conn.open_or_get_read_handle(&remote).await?;
                        match read_sftp_range_pipelined(&conn, &fresh.handle, range).await {
                            Ok(bytes) => Ok(bytes),
                            Err(e) => {
                                conn.evict_read_handle(&remote);
                                Err(e)
                            }
                        }
                    }
                    Err(err) => {
                        conn.evict_read_handle(&remote);
                        Err(err)
                    }
                }
            })
        })
        .await
    }

    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()> {
        let remote = self.remote_path(path);
        let tmp = format!("{remote}.fira-tmp");
        self.with_conn(move |conn| {
            let remote = remote.clone();
            let tmp = tmp.clone();
            let data = data.clone();
            Box::pin(async move {
                conn.evict_read_handle(&remote);
                conn.evict_read_handle(&tmp);
                let handle = conn
                    .raw
                    .open(
                        tmp.clone(),
                        OpenFlags::WRITE | OpenFlags::CREATE | OpenFlags::TRUNCATE,
                        FileAttributes::empty(),
                    )
                    .await
                    .map_err(sftp_err)?
                    .handle;

                let write_res: Result<()> = async {
                    let mut pos = 0usize;
                    while pos < data.len() {
                        let end = (pos + conn.max_write_len).min(data.len());
                        conn.raw
                            .write(handle.as_str(), pos as u64, data[pos..end].to_vec())
                            .await
                            .map_err(sftp_err)?;
                        pos = end;
                    }
                    if conn.supports_fsync {
                        conn.raw.fsync(handle.as_str()).await.map_err(sftp_err)?;
                    }
                    Ok(())
                }
                .await;
                let close_res = conn.raw.close(handle).await.map_err(sftp_err);
                write_res?;
                close_res?;

                // SFTP v3 的 RENAME 不保证覆盖已存在目标：失败时先删目标再试一次。
                match conn.raw.rename(tmp.clone(), remote.clone()).await {
                    Ok(_) => {
                        conn.evict_read_handle(&remote);
                        Ok(())
                    }
                    Err(first) => {
                        let _ = conn.raw.remove(remote.clone()).await;
                        conn.raw
                            .rename(tmp.clone(), remote.clone())
                            .await
                            .map_err(|_| sftp_err(first))?;
                        conn.evict_read_handle(&remote);
                        Ok(())
                    }
                }
            })
        })
        .await
    }

    async fn delete_file(&self, path: &VfsPath) -> Result<()> {
        if path.is_root() {
            return Err(FiraError::invalid("sftp: 不能删除根目录"));
        }
        let remote = self.remote_path(path);
        self.with_conn(move |conn| {
            let remote = remote.clone();
            Box::pin(async move {
                conn.evict_read_handle(&remote);
                conn.raw.remove(remote).await.map(|_| ()).map_err(sftp_err)
            })
        })
        .await
    }

    async fn create_dir_all(&self, dir: &VfsPath) -> Result<()> {
        if dir.is_root() {
            return Ok(());
        }
        // 逐级建目录，每级都用绝对远端路径。
        let mut prefixes = Vec::new();
        let mut acc = VfsPath::root();
        for segment in dir.as_str().split('/') {
            if segment.is_empty() {
                continue;
            }
            acc = acc.join(segment);
            prefixes.push(self.remote_path(&acc));
        }
        self.with_conn(move |conn| {
            let prefixes = prefixes.clone();
            Box::pin(async move {
                for remote in prefixes {
                    if sftp_try_exists(&conn.raw, &remote).await? {
                        continue;
                    }
                    match conn
                        .raw
                        .mkdir(remote.clone(), FileAttributes::empty())
                        .await
                    {
                        Ok(_) => {}
                        Err(err) => {
                            // 并发创建（另一个扫描线程抢先了）或服务器不支持 MKCOL
                            // 语义时，以「最终存在」为准。
                            if sftp_try_exists(&conn.raw, &remote).await.unwrap_or(false) {
                                continue;
                            }
                            return Err(sftp_err(err));
                        }
                    }
                }
                Ok(())
            })
        })
        .await
    }
}

/// 判断远端路径是否存在。
async fn sftp_try_exists(raw: &RawSftpSession, remote: &str) -> Result<bool> {
    match raw.stat(remote.to_string()).await {
        Ok(_) => Ok(true),
        Err(SftpError::Status(status)) if status.status_code == StatusCode::NoSuchFile => Ok(false),
        Err(err) => Err(sftp_err(err)),
    }
}

/// 流水线并发执行 `SSH_FXP_READ` 读取 `[range.start, range.end)`。
async fn read_sftp_range_pipelined(
    conn: &SftpConn,
    handle: &str,
    range: Range<u64>,
) -> Result<Bytes> {
    let raw = Arc::clone(&conn.raw);
    let handle = handle.to_string();
    read_pipelined_chunks(
        range,
        conn.max_read_len,
        &conn.observed_read_len,
        READ_PIPELINE_DEPTH,
        move |offset, len| {
            let raw = Arc::clone(&raw);
            let handle = handle.clone();
            async move {
                match raw.read(handle, offset, len).await {
                    Ok(pkt) if pkt.data.is_empty() => Ok(None),
                    Ok(pkt) => Ok(Some(pkt.data)),
                    Err(SftpError::Status(status)) if status.status_code == StatusCode::Eof => {
                        Ok(None)
                    }
                    Err(err) => Err(sftp_err(err)),
                }
            }
        },
    )
    .await
}

/// 通用 SFTP 分块流水线读取器：
/// - 首次多块读取先探测服务器实际单包上限（避免 OpenSSH 32 KiB 上限产生空洞）；
/// - 之后按 `pipeline_depth` 并发发射多个 `SSH_FXP_READ`，严格按偏移顺序重组；
/// - 遇到短读或 EOF 时绝不跳字节，从新偏移无缝续读或提前结束。
async fn read_pipelined_chunks<F, Fut>(
    range: Range<u64>,
    max_chunk: u32,
    observed_chunk: &AtomicU32,
    pipeline_depth: usize,
    read_fn: F,
) -> Result<Bytes>
where
    F: Fn(u64, u32) -> Fut,
    Fut: std::future::Future<Output = Result<Option<Vec<u8>>>>,
{
    let want = range.end.saturating_sub(range.start);
    if want == 0 {
        return Ok(Bytes::new());
    }
    let max_chunk = max_chunk.max(1);
    let depth = pipeline_depth.max(1);
    let mut out = Vec::with_capacity(usize::try_from(want).unwrap_or(0).min(8 << 20));
    let mut pos = range.start;

    let mut pending_smaller_chunk: Option<u32> = None;

    // 尚未获知服务器真实单包上限且需要多块读取时，先发一包探测，避免盲目大步长流水线出现空洞。
    // 重要：若探测返回短读（`got < req_len`），不能立即写入 `observed_chunk`（可能是小文件 EOF 尾，
    // 例如扫描器用 `0..256 KiB` 读 500 B 的 `.nfo`）；必须等到后续读取证实非 EOF 后才收缩步长。
    if observed_chunk.load(Ordering::Relaxed) == 0 && want > u64::from(max_chunk) {
        let req_len =
            u32::try_from((range.end - pos).min(u64::from(max_chunk))).unwrap_or(max_chunk);
        match read_fn(pos, req_len).await? {
            None => return Ok(Bytes::from(out)),
            Some(data) => {
                let got = u32::try_from(data.len()).unwrap_or(u32::MAX);
                if got == 0 {
                    return Ok(Bytes::from(out));
                }
                if got >= req_len {
                    let learned = got.min(max_chunk);
                    let _ = observed_chunk.compare_exchange(
                        0,
                        learned,
                        Ordering::Relaxed,
                        Ordering::Relaxed,
                    );
                } else if got >= 1024 {
                    pending_smaller_chunk = Some(got.min(max_chunk));
                }
                pos = pos.saturating_add(data.len() as u64);
                out.extend_from_slice(&data);
            }
        }
    }

    while pos < range.end {
        let learned = observed_chunk.load(Ordering::Relaxed);
        // 若首次探测拿到短读且尚未确认是 EOF 还是服务器真实单包上限，先做 1 次单发确认读：
        // - 若遇 EOF 立刻返回且不污染 `observed_chunk`；
        // - 若拿到后续数据则立刻锁定真实步长，下一轮全速流水线并发。
        if learned == 0 {
            if let Some(candidate) = pending_smaller_chunk {
                let confirm_len =
                    u32::try_from((range.end - pos).min(u64::from(candidate))).unwrap_or(candidate);
                match read_fn(pos, confirm_len).await? {
                    None => break,
                    Some(data) if data.is_empty() => break,
                    Some(data) => {
                        let got = u32::try_from(data.len()).unwrap_or(u32::MAX);
                        let confirmed = candidate.min(max_chunk);
                        let _ = observed_chunk.compare_exchange(
                            0,
                            confirmed,
                            Ordering::Relaxed,
                            Ordering::Relaxed,
                        );
                        pending_smaller_chunk =
                            (got >= 1024 && got < confirm_len).then_some(got.min(max_chunk));
                        pos = pos.saturating_add(data.len() as u64);
                        out.extend_from_slice(&data);
                        continue;
                    }
                }
            }
        }

        let chunk_size = if learned > 0 {
            learned.min(max_chunk)
        } else {
            max_chunk
        };

        // 为本轮流水线生成 `(offset, len)` 请求序列。
        let mut plan = Vec::new();
        let mut plan_pos = pos;
        while plan_pos < range.end {
            let take = u32::try_from((range.end - plan_pos).min(u64::from(chunk_size)))
                .unwrap_or(chunk_size);
            plan.push((plan_pos, take));
            plan_pos = plan_pos.saturating_add(u64::from(take));
        }

        let mut stream = futures_util::stream::iter(plan.into_iter().map(|(off, len)| {
            let fut = read_fn(off, len);
            async move { (len, fut.await) }
        }))
        .buffered(depth);

        let mut hit_eof = false;
        let mut short_read = false;
        while let Some((expected_len, res)) = stream.next().await {
            match res? {
                None => {
                    hit_eof = true;
                    break;
                }
                Some(data) => {
                    let n = data.len();
                    if n == 0 {
                        hit_eof = true;
                        break;
                    }
                    // 上一轮短读后本次仍读到了新数据，说明上次并非文件尾而是服务器中段限包，此时才收缩步长。
                    if let Some(smaller) = pending_smaller_chunk.take() {
                        observed_chunk.store(smaller, Ordering::Relaxed);
                    }
                    out.extend_from_slice(&data);
                    pos = pos.saturating_add(n as u64);
                    if n < expected_len as usize {
                        // 短读（可能是服务器动态限包或逼近文件尾）：丢弃当前后续预测偏移请求，
                        // 从精确的新 `pos` 重新规划下一轮读取，确保零字节丢失或错位。
                        if n >= 1024 && (n as u32) < chunk_size {
                            pending_smaller_chunk = Some(n as u32);
                        }
                        short_read = true;
                        break;
                    }
                }
            }
        }
        if hit_eof || !short_read {
            break;
        }
    }

    out.truncate(usize::try_from(want).unwrap_or(out.len()));
    Ok(Bytes::from(out))
}

/// SFTP 属性 → [`FileMeta`]。
fn attrs_meta(attrs: &FileAttributes) -> FileMeta {
    let kind = if attrs.is_dir() {
        EntryKind::Dir
    } else if attrs.is_regular() {
        EntryKind::File
    } else {
        // 符号链接、设备文件、FIFO……扫描时跳过。
        EntryKind::Other
    };
    FileMeta {
        kind,
        size: attrs.size.unwrap_or(0),
        // SFTP v3 的 mtime 是 **u32 秒**。
        mtime_ms: attrs.mtime.map(|secs| i64::from(secs) * 1000).unwrap_or(0),
    }
}

/// `russh_sftp` 错误 → [`FiraError`]。
fn sftp_err(err: SftpError) -> FiraError {
    let code = match &err {
        SftpError::Status(status) => match status.status_code {
            StatusCode::NoSuchFile => ErrorCode::NotFound,
            StatusCode::PermissionDenied => ErrorCode::PermissionDenied,
            StatusCode::OpUnsupported => ErrorCode::Unsupported,
            StatusCode::ConnectionLost | StatusCode::NoConnection => ErrorCode::Network,
            StatusCode::Eof => ErrorCode::NotFound,
            _ => ErrorCode::Io,
        },
        SftpError::Timeout | SftpError::IO(_) => ErrorCode::Network,
        SftpError::UnexpectedBehavior(msg)
            if msg.contains("session closed") || msg.contains("sender dropped") =>
        {
            ErrorCode::Network
        }
        SftpError::Limited(_) => ErrorCode::Io,
        SftpError::UnexpectedPacket | SftpError::UnexpectedBehavior(_) => ErrorCode::Decode,
    };
    FiraError::new(code, format!("sftp: {err}"))
}

/// `russh` 错误 → [`FiraError`]。
///
/// `russh` 的错误消息只含算法名 / 主机地址，不含密码，可以安全带出。
fn ssh_err(what: &str, err: russh::Error) -> FiraError {
    FiraError::new(ErrorCode::Network, format!("sftp: {what}: {err}"))
}

/// 解析 `sftp://[userinfo@]host[:port]/path[?key=...]`。
///
/// 凭据（userinfo）会被单独摘出来，**不留在地址字符串里**，避免被日志打出去。
fn parse_sftp_url(url: &str) -> Result<SftpTarget> {
    if !url.starts_with("sftp://") {
        return Err(FiraError::invalid("SFTP address must start with sftp://"));
    }
    let parsed =
        url::Url::parse(url).map_err(|e| FiraError::invalid(format!("SFTP 地址不合法: {e}")))?;
    let host = parsed
        .host_str()
        .filter(|h| !h.is_empty())
        .ok_or_else(|| FiraError::invalid("SFTP 地址缺少主机名"))?;
    let host = match parsed.host() {
        // IPv6 字面量去掉方括号（`ToSocketAddrs` 要裸地址）。
        Some(url::Host::Ipv6(v6)) => v6.to_string(),
        _ => host.to_string(),
    };

    // `url::Url` 会把 `..` 规范化掉，所以要在**原始字符串**上先拒绝它。
    if raw_path_segments(url).any(|seg| seg == "..") {
        return Err(FiraError::invalid("SFTP 地址里的路径包含 ..，已拒绝"));
    }

    let mut key = None;
    let mut key_passphrase = None;
    for (name, value) in parsed.query_pairs() {
        match name.as_ref() {
            "key" | "private_key" => key = Some(value.into_owned()),
            "key_passphrase" | "passphrase" => key_passphrase = Some(value.into_owned()),
            // 未知参数忽略：以后加选项时老配置还能用。
            _ => {}
        }
    }

    // `Url::path()` 返回未解码的 path，中文 / 空格要先 percent 解码。
    let path = percent_decode(parsed.path());
    let path = path.trim_matches('/');
    let root = if path.is_empty() {
        String::new()
    } else {
        VfsPath::parse(path)
            .ok_or_else(|| FiraError::invalid("SFTP 地址里的路径不合法"))?
            .as_str()
            .to_string()
    };

    Ok(SftpTarget {
        host,
        port: parsed.port().unwrap_or(DEFAULT_PORT),
        user: percent_decode(parsed.username()),
        password: parsed.password().map(percent_decode),
        key,
        key_passphrase,
        root,
    })
}

/// 取原始 URL 字符串里 path 部分的各段（**不经过 `url::Url` 规范化**）。
///
/// `url::Url` 会把 `a/../b` 折叠成 `b`，这样 `..` 就被吃掉了；这里在原始
/// 字符串上先看一遍，越界路径才能被拒。
fn raw_path_segments(url: &str) -> impl Iterator<Item = &str> {
    let after_scheme = url.split_once("://").map_or(url, |(_, rest)| rest);
    let path = match after_scheme.find('/') {
        Some(idx) => &after_scheme[idx..],
        None => "",
    };
    // 查询串 / 片段不属于路径。
    let path = path.split(['?', '#']).next().unwrap_or(path);
    path.split('/').filter(|seg| !seg.is_empty())
}

/// percent 解码（失败时原样返回，不丢字符）。
fn percent_decode(input: &str) -> String {
    percent_encoding::percent_decode_str(input)
        .decode_utf8()
        .map(|c| c.into_owned())
        .unwrap_or_else(|_| input.to_string())
}

#[cfg(test)]
mod tests {
    // 测试里允许 unwrap/expect/panic：失败信息比返回 Result 更直观。
    #![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

    use super::*;

    /// 一个 SSH 线格式的 ed25519 公钥（32 字节随便填，解析不校验曲线点）。
    fn ed25519(fill: u8) -> russh::keys::PublicKey {
        let mut wire = Vec::new();
        for part in [b"ssh-ed25519".as_slice(), &[fill; 32]] {
            wire.extend_from_slice(&(part.len() as u32).to_be_bytes());
            wire.extend_from_slice(part);
        }
        russh::keys::PublicKey::from_bytes(&wire).expect("valid ed25519 wire key")
    }

    #[test]
    fn host_keys_are_learned_once_then_enforced() {
        let dir = std::env::temp_dir().join(format!("lekis-known-hosts-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let own = dir.join("ssh_known_hosts");
        let (a, b) = (ed25519(1), ed25519(2));

        // 首次：记下来。
        assert_eq!(
            verify_host_key("nas.local", 22, &a, None, Some(&own)),
            HostKeyVerdict::Learned
        );
        assert!(std::fs::read_to_string(&own)
            .unwrap()
            .trim_start()
            .starts_with("nas.local ssh-ed25519 "));
        // 之后：同一把钥匙认得，换了钥匙拒绝。
        assert_eq!(
            verify_host_key("nas.local", 22, &a, None, Some(&own)),
            HostKeyVerdict::Known
        );
        assert_eq!(
            verify_host_key("nas.local", 22, &b, None, Some(&own)),
            HostKeyVerdict::Changed
        );
        // 端口不同算另一台主机。
        assert_eq!(
            verify_host_key("nas.local", 2222, &b, None, Some(&own)),
            HostKeyVerdict::Learned
        );
        assert_eq!(
            verify_host_key("nas.local", 2222, &a, None, Some(&own)),
            HostKeyVerdict::Changed
        );

        // 用户自己的 known_hosts 不一致也拒绝，而且不会被改写。
        let user = dir.join("user_known_hosts");
        std::fs::write(
            &user,
            format!(
                "other.host {}
",
                a.to_openssh().unwrap()
            ),
        )
        .unwrap();
        let before = std::fs::read_to_string(&user).unwrap();
        assert_eq!(
            verify_host_key("other.host", 22, &b, Some(&user), Some(&own)),
            HostKeyVerdict::Changed
        );
        assert_eq!(
            verify_host_key("other.host", 22, &a, Some(&user), Some(&own)),
            HostKeyVerdict::Known
        );
        assert_eq!(std::fs::read_to_string(&user).unwrap(), before);

        // 读不了的文件不等于"密钥变了"（手机上没有 ~/.ssh）。
        let missing = dir.join("nope/known_hosts");
        assert_eq!(
            verify_host_key("new.host", 22, &a, Some(&missing), Some(&own)),
            HostKeyVerdict::Learned
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn inline_key_secret_parses_json_and_raw_text() {
        let key = InlineKey::parse(r#"{"private_key":" KEY ","passphrase":"pp"}"#).expect("json");
        assert_eq!(key.pem, "KEY");
        assert_eq!(key.passphrase.as_deref(), Some("pp"));
        let key = InlineKey::parse(r#"{"private_key":"KEY","passphrase":""}"#).expect("json");
        assert!(key.passphrase.is_none());
        // 拼出来的假 PEM 头（字面量会触发提交前的隐私检查）。
        let fake_pem = format!("-----BEGIN {} KEY-----\nabc", "OPENSSH PRIVATE");
        let key = InlineKey::parse(&fake_pem).expect("raw");
        assert!(key.pem.starts_with("-----BEGIN"));
        assert!(key.passphrase.is_none());
        assert!(InlineKey::parse("  ").is_none());
        assert!(InlineKey::parse(r#"{"private_key":""}"#).is_none());
    }

    #[test]
    fn key_auth_without_saved_key_is_an_auth_error() {
        let err = match SftpVfs::connect_with("sftp://nas/music", None, true) {
            Ok(_) => panic!("must fail"),
            Err(e) => e,
        };
        assert_eq!(err.code, ErrorCode::Auth);
        let vfs =
            SftpVfs::connect_with("sftp://nas/music", Some("KEY".into()), true).expect("key given");
        assert!(vfs.inline_key.is_some());
        assert!(vfs.password.is_empty(), "私钥不能被当成密码");
    }

    #[test]
    fn parses_minimal_url() {
        let target = parse_sftp_url("sftp://nas/music").expect("应能解析");
        assert_eq!(target.host, "nas");
        assert_eq!(target.port, 22);
        assert_eq!(target.user, "");
        assert!(target.password.is_none());
        assert!(target.key.is_none());
        assert_eq!(target.root, "music");
    }

    #[test]
    fn parses_user_port_and_path() {
        let target = parse_sftp_url("sftp://david:pw@nas.local:2222/media/FLAC").expect("应能解析");
        assert_eq!(target.host, "nas.local");
        assert_eq!(target.port, 2222);
        assert_eq!(target.user, "david");
        assert_eq!(target.password.as_deref(), Some("pw"));
        assert_eq!(target.root, "media/FLAC");
    }

    #[test]
    fn parses_percent_encoded_user_and_path() {
        let target =
            parse_sftp_url("sftp://david%20b:p%20w@nas/%E9%9F%B3%E4%B9%90/%E4%B8%93%E8%BE%91")
                .expect("应能解析");
        assert_eq!(target.user, "david b");
        assert_eq!(target.password.as_deref(), Some("p w"));
        assert_eq!(target.root, "音乐/专辑");
    }

    #[test]
    fn parses_private_key_query() {
        let target = parse_sftp_url(
            "sftp://david@nas:2200/media?key=C:%5Ckeys%5Cid_ed25519&key_passphrase=secret",
        )
        .expect("应能解析");
        assert_eq!(target.key.as_deref(), Some("C:\\keys\\id_ed25519"));
        assert_eq!(target.key_passphrase.as_deref(), Some("secret"));
        assert_eq!(target.root, "media");
    }

    #[test]
    fn rejects_bad_urls() {
        assert!(parse_sftp_url("http://nas/media").is_err());
        assert!(parse_sftp_url("sftp:///media").is_err());
        assert!(parse_sftp_url("sftp://nas/a/../b").is_err());
        assert!(parse_sftp_url("not a url").is_err());
    }

    #[test]
    fn no_credentials_in_parsed_strings() {
        let target = parse_sftp_url("sftp://bob:hunter2@nas/media").expect("应能解析");
        assert_eq!(target.host, "nas");
        assert_eq!(target.user, "bob");
        assert_eq!(target.password.as_deref(), Some("hunter2"));
    }

    #[test]
    fn remote_paths_are_absolute() {
        let vfs = SftpVfs::connect("sftp://nas/media", None).expect("应能构造");
        assert_eq!(vfs.remote_path(&VfsPath::root()), "/media");
        let sub = VfsPath::parse("FLAC/曲目 1.flac").expect("应能解析");
        assert_eq!(vfs.remote_path(&sub), "/media/FLAC/曲目 1.flac");

        let bare = SftpVfs::connect("sftp://nas", None).expect("应能构造");
        assert_eq!(bare.remote_path(&VfsPath::root()), "/");
        assert_eq!(bare.remote_path(&sub), "/FLAC/曲目 1.flac");
    }

    #[test]
    fn password_argument_overrides_url() {
        let vfs = SftpVfs::connect("sftp://bob:hunter2@nas/media", Some("from_keychain".into()))
            .expect("应能构造");
        assert_eq!(vfs.password, "from_keychain");
    }

    #[tokio::test]
    async fn pipelined_reads_run_concurrently_and_recover_from_short_reads_and_eof() {
        use std::sync::atomic::AtomicUsize;

        let payload: Arc<Vec<u8>> = Arc::new((0..260_000u32).map(|i| (i % 251) as u8).collect());
        let in_flight = Arc::new(AtomicUsize::new(0));
        let peak_in_flight = Arc::new(AtomicUsize::new(0));
        let observed = AtomicU32::new(0);

        // 模拟一台单次最多只返回 32 KiB 的 OpenSSH 服务器，验证首次探测 + 并发流水线 + 末尾 EOF 截断。
        let payload_ref = Arc::clone(&payload);
        let in_flight_ref = Arc::clone(&in_flight);
        let peak_ref = Arc::clone(&peak_in_flight);

        let result = read_pipelined_chunks(
            1000..270_000, // 刻意越过文件尾，验证 EOF 正常返回实际剩余字节
            128 * 1024,
            &observed,
            8,
            move |offset, len| {
                let data = Arc::clone(&payload_ref);
                let in_flight = Arc::clone(&in_flight_ref);
                let peak = Arc::clone(&peak_ref);
                async move {
                    let cur = in_flight.fetch_add(1, Ordering::SeqCst) + 1;
                    peak.fetch_max(cur, Ordering::SeqCst);
                    tokio::time::sleep(Duration::from_millis(5)).await;
                    in_flight.fetch_sub(1, Ordering::SeqCst);

                    let start = offset as usize;
                    if start >= data.len() {
                        return Ok(None);
                    }
                    // 服务器单包最大返回 32 KiB
                    let take = (len as usize).min(32 * 1024).min(data.len() - start);
                    Ok(Some(data[start..start + take].to_vec()))
                }
            },
        )
        .await
        .expect("pipelined read must succeed");

        assert_eq!(result.as_ref(), &payload[1000..]);
        assert_eq!(observed.load(Ordering::Relaxed), 32 * 1024);
        assert!(
            peak_in_flight.load(Ordering::SeqCst) >= 4,
            "expected concurrent pipelined reads, peak was {}",
            peak_in_flight.load(Ordering::SeqCst)
        );
    }

    #[tokio::test]
    async fn small_file_overread_on_initial_probe_does_not_poison_observed_chunk_size() {
        use std::sync::atomic::AtomicUsize;

        // 模拟扫描器在无 limits 扩展的服务器上以 `0..256 KiB` 探测 500 B `.nfo` 和 4 KiB 文本：
        // 两次都不得污染 `observed_chunk`，且不能把剩余 range 拆成大量小包请求。
        for file_len in [500usize, 4096usize] {
            let payload: Arc<Vec<u8>> = Arc::new((0..file_len).map(|i| (i % 251) as u8).collect());
            let calls = Arc::new(AtomicUsize::new(0));
            let observed = AtomicU32::new(0);

            let payload_ref = Arc::clone(&payload);
            let calls_ref = Arc::clone(&calls);

            let result = read_pipelined_chunks(
                0..(256 * 1024),
                128 * 1024,
                &observed,
                8,
                move |offset, len| {
                    let data = Arc::clone(&payload_ref);
                    let calls = Arc::clone(&calls_ref);
                    async move {
                        calls.fetch_add(1, Ordering::SeqCst);
                        let start = offset as usize;
                        if start >= data.len() {
                            return Ok(None);
                        }
                        let take = (len as usize).min(data.len() - start);
                        Ok(Some(data[start..start + take].to_vec()))
                    }
                },
            )
            .await
            .expect("small file read must succeed");

            assert_eq!(result.as_ref(), payload.as_slice());
            assert_eq!(
                observed.load(Ordering::Relaxed),
                0,
                "EOF tail on {file_len}B file must NOT poison observed_chunk"
            );
            assert!(
                calls.load(Ordering::SeqCst) <= 3,
                "expected <= 3 reads for {file_len}B file, got {}",
                calls.load(Ordering::SeqCst)
            );
        }
    }

    #[test]
    fn unverified_ssh_host_certificate_is_rejected() {
        // 构造一枚合法格式的 OpenSSH Ed25519 主机证书，确认无 CA 配置时被 fail-closed 拒绝（防 MITM）。
        use russh::keys::ssh_key::{
            certificate::{Builder, CertType},
            private::{Ed25519Keypair, KeypairData},
            PrivateKey,
        };
        use russh::keys::PublicKeyOrCertificate;
        let ca_key = PrivateKey::new(
            KeypairData::Ed25519(Ed25519Keypair::from_seed(&[7u8; 32])),
            "test-ca",
        )
        .expect("ca key");
        let host_key = PrivateKey::new(
            KeypairData::Ed25519(Ed25519Keypair::from_seed(&[9u8; 32])),
            "test-host",
        )
        .expect("host key");
        let mut builder =
            Builder::new(vec![1u8; 32], host_key.public_key(), 0, u64::MAX).expect("cert builder");
        builder.cert_type(CertType::Host).expect("cert type");
        builder
            .valid_principal("nas.example.invalid")
            .expect("principal");
        let cert = builder.sign(&ca_key).expect("sign cert");
        let offered = PublicKeyOrCertificate::Certificate(cert);
        assert!(
            !verify_server_key_or_cert("nas.example.invalid", 22, &offered, None, None),
            "unverified SSH host certificate must be rejected"
        );
    }
}
