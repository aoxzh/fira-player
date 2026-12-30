//! 虚拟文件系统。
//!
//! 扫描器、播放器、共享索引、同步都只通过 [`Vfs`] trait 访问文件，不关心底层是本地磁盘还是 NAS。
//!
//! 设计要点：
//! - **按范围读取**（[`Vfs::read_range`]）是一等公民：扫描只读文件头尾（见 [`partial`]），
//!   播放用 Range 分块读取，避免把整个文件拉下来。
//! - 路径统一用 [`VfsPath`]：相对于源根目录、用 `/` 分隔，和操作系统无关。
//! - 写入只用于 `.fira/` 目录（共享索引、同步日志），并且要能在只读共享上降级
//!   （[`VfsCapabilities::writable`]）。

pub mod dlna;
pub mod failover;
pub mod iso;
pub mod local;
pub mod nfs;
pub mod openlist;
pub mod partial;
pub mod path;
pub mod sftp;
pub mod smb;
pub mod webdav;

use async_trait::async_trait;
use bytes::Bytes;
use fira_types::{FiraError, Result, SourceConfig, SourceKind};
use std::ops::Range;
use std::sync::Arc;

pub use dlna::{
    build_browse_soap_envelope, extract_browse_response, extract_mime_from_protocol_info,
    parse_device_description_xml, parse_didl_lite_xml, parse_dlna_duration_ms,
    parse_dlna_resolution, DlnaBrowseItem, DlnaBrowsePage, DlnaBrowserClient, DlnaMediaServer,
    CONTENT_DIRECTORY_BROWSE_ACTION, CONTENT_DIRECTORY_SERVICE_TYPE,
};
pub use failover::{
    classify_failover_error, is_definite_answer, is_not_found_error, is_unreachable_error,
    FailoverErrorClass, FailoverNotFoundPolicy, FailoverPolicy, FailoverVfs,
};
pub use iso::{IsoFilesystemKind, IsoVfs, ISO_SECTOR_SIZE};
pub use local::{LocalFolderWatcher, LocalVfs};
pub use openlist::{
    parse_iso8601_ms, parse_openlist_headers, OpenListAuth, OpenListConfig, OpenListDirectLink,
    OpenListEntry, OpenListVfs, DEFAULT_OPENLIST_PER_PAGE,
};
pub use path::VfsPath;
pub use webdav::{WebDavConfig, WebDavVfs};

/// 目录项类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EntryKind {
    /// 文件。
    File,
    /// 目录。
    Dir,
    /// 其他（符号链接、设备文件……扫描时跳过）。
    Other,
}

/// 文件 / 目录元数据。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileMeta {
    /// 类型。
    pub kind: EntryKind,
    /// 大小（字节）。目录为 0。
    pub size: u64,
    /// 修改时间（Unix 毫秒）。拿不到时为 0。
    pub mtime_ms: i64,
}

/// 一个目录项。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DirEntry {
    /// 完整路径。
    pub path: VfsPath,
    /// 元数据（大多数协议在列目录时就能拿到，避免再逐个 `stat`）。
    pub meta: FileMeta,
}

/// 文件系统能力。扫描器和同步模块据此选择策略。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VfsCapabilities {
    /// 能否写入（只读共享上要禁用共享索引和同步目录）。
    pub writable: bool,
    /// 能否监听变化（本地 inotify / ReadDirectoryChangesW，SMB2 CHANGE_NOTIFY）。
    pub watch: bool,
    /// 目录的 mtime 在增删文件时是否可靠地变化（用于增量扫描剪枝）。
    pub reliable_dir_mtime: bool,
    /// 建议的并发请求数。
    pub suggested_concurrency: usize,
}

/// 统一的文件系统接口。
#[async_trait]
pub trait Vfs: Send + Sync {
    /// 源类型。
    fn kind(&self) -> SourceKind;

    /// 能力。
    fn capabilities(&self) -> VfsCapabilities;

    /// 列出目录（不递归）。
    async fn list_dir(&self, dir: &VfsPath) -> Result<Vec<DirEntry>>;

    /// 获取元数据。
    async fn stat(&self, path: &VfsPath) -> Result<FileMeta>;

    /// 读取 `range` 范围内的字节。超出文件末尾的部分会被截断。
    async fn read_range(&self, path: &VfsPath, range: Range<u64>) -> Result<Bytes>;

    /// 原子地写入整个文件（先写临时文件再重命名）。只用于 `.fira/` 目录。
    async fn write_atomic(&self, path: &VfsPath, data: Bytes) -> Result<()>;

    /// 创建目录（含父目录）。
    async fn create_dir_all(&self, path: &VfsPath) -> Result<()>;

    /// 删除指定文件（仅用于用户明确确认的重复低音质副本清理）。
    ///
    /// 默认返回 `Unsupported`；不支持删除的后端无需强行实现。
    async fn delete_file(&self, _path: &VfsPath) -> Result<()> {
        Err(FiraError::unsupported("当前音源不支持直接删除源文件"))
    }

    /// 若当前 VFS 为多地址故障转移封装（[`failover::FailoverVfs`]）或其包装层，
    /// 返回当前生效的后端地址索引（从 `0` 开始），供回环代理诊断面板展示。
    fn active_failover_index(&self) -> Option<usize> {
        None
    }
}

/// 根据音源配置创建对应的文件系统实现。
///
/// `password` 由调用方（lekis-core）从系统钥匙串里取出后传进来，VFS 不负责凭据存储。
///
/// 用户名可以写在地址里（`smb://ao@nas/music`），也可以放在 `options["username"]`
/// （UI 推荐这样做：地址里不放任何凭据，密码按 `credential_ref` 存进钥匙串）。
/// 地址里已经带用户名时以地址为准。
pub fn open(config: &SourceConfig, password: Option<String>) -> Result<Arc<dyn Vfs>> {
    open_with_policy(config, password, failover::FailoverPolicy::for_scan())
}

/// 根据音源配置与显式多地址故障转移策略创建文件系统实现。
///
/// 扫描场景建议使用 [`failover::FailoverPolicy::for_scan`]（已验证主源返回 `NotFound` 时快速失败），
/// 播放与远端拉流场景建议使用 [`failover::FailoverPolicy::for_playback`]（主源缺失时继续尝试其余镜像地址）。
pub fn open_with_policy(
    config: &SourceConfig,
    password: Option<String>,
    policy: failover::FailoverPolicy,
) -> Result<Arc<dyn Vfs>> {
    if config.addresses.is_empty() {
        return Err(FiraError::invalid("source has no address"));
    }
    let mut backends: Vec<Arc<dyn Vfs>> = Vec::new();
    let mut last_error = None;
    for raw in &config.addresses {
        let address = with_username(raw, config.options.get("username").map(String::as_str));
        match build_backend(config, &address, password.clone()) {
            Ok(vfs) => backends.push(vfs),
            Err(e) => last_error = Some(e),
        }
    }
    if backends.is_empty() {
        return Err(
            last_error.unwrap_or_else(|| FiraError::invalid("source has no usable address"))
        );
    }
    if backends.len() == 1 {
        return Ok(backends.remove(0));
    }
    Ok(Arc::new(failover::FailoverVfs::with_policy(
        backends, policy,
    )?))
}

fn build_backend(
    config: &SourceConfig,
    address: &str,
    password: Option<String>,
) -> Result<Arc<dyn Vfs>> {
    let vfs: Arc<dyn Vfs> = match config.kind {
        SourceKind::Local => Arc::new(local::LocalVfs::new(address)?),
        SourceKind::Smb => Arc::new(smb::SmbVfs::connect(address, password)?),
        SourceKind::WebDav => Arc::new(webdav::WebDavVfs::new_with_tls(
            address,
            password,
            config.allow_insecure_tls(),
        )?),
        SourceKind::OpenList => {
            // OpenList / Alist REST API v3：将可能混入地址的 userinfo 剥离，统一通过 OpenListAuth 传给 API，
            // 绝不把 token/密码写入 URL 或日志；root_path 由上层 VfsPath 统一驱动避免重复拼接。
            let mut parsed = url::Url::parse(address).map_err(|e| {
                FiraError::invalid(format!("invalid OpenList/Alist server URL: {e}"))
            })?;
            let url_user = (!parsed.username().is_empty()).then(|| {
                percent_encoding::percent_decode_str(parsed.username())
                    .decode_utf8_lossy()
                    .into_owned()
            });
            let _ = parsed.set_username("");
            let _ = parsed.set_password(None);

            let username = url_user.or_else(|| {
                config
                    .options
                    .get("username")
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
            });
            let force_token = config
                .options
                .get("auth")
                .is_some_and(|v| v.trim().eq_ignore_ascii_case("token"));

            let mut ol_cfg = openlist::OpenListConfig::new(parsed.to_string())
                .with_allow_insecure_tls(config.allow_insecure_tls());
            if let Some(secret) = password.filter(|s| !s.trim().is_empty()) {
                if force_token {
                    ol_cfg = ol_cfg.with_token(secret);
                } else if let Some(user) = username {
                    ol_cfg = ol_cfg.with_credentials(user, secret);
                } else {
                    ol_cfg = ol_cfg.with_token(secret);
                }
            }
            if let Some(fp) = config
                .options
                .get("folder_password")
                .map(String::as_str)
                .filter(|s| !s.is_empty())
            {
                ol_cfg = ol_cfg.with_folder_password(fp);
            }
            Arc::new(openlist::OpenListVfs::new(ol_cfg)?)
        }
        SourceKind::Nfs => Arc::new(nfs::NfsVfs::connect(address)?),
        SourceKind::Sftp => {
            // `options["auth"] = "key"`：凭据库里存的是私钥本身，不是密码。
            let inline_key = config
                .options
                .get(sftp::AUTH_OPTION)
                .is_some_and(|v| v.trim() == sftp::AUTH_KEY);
            Arc::new(sftp::SftpVfs::connect_with(address, password, inline_key)?)
        }
        other => {
            return Err(FiraError::invalid(format!(
                "source kind {other:?} is not a filesystem source"
            )))
        }
    };
    Ok(vfs)
}

/// 服务器上的一个共享（SMB）或导出（NFS）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShareInfo {
    /// 共享名（SMB）或导出路径（NFS，形如 `/volume1/music`）。
    pub name: String,
    /// 服务器给的备注，没有时为空串。
    pub comment: String,
}

/// 列出服务器上的共享 / 导出，用于「添加音源」时让用户点选，不用手打共享名。
///
/// 只看 `config.addresses` 的第一个地址的主机部分：SMB 地址可以不带共享名
/// （`smb://nas`），NFS 地址可以不带导出路径（`nfs://nas`）。其他类型返回 `Unsupported`。
pub async fn list_shares(
    config: &SourceConfig,
    password: Option<String>,
) -> Result<Vec<ShareInfo>> {
    let raw = config
        .addresses
        .first()
        .ok_or_else(|| FiraError::invalid("source has no address"))?;
    let address = with_username(raw, config.options.get("username").map(String::as_str));
    let mut shares = match config.kind {
        SourceKind::Smb => smb::list_shares(&address, password).await?,
        SourceKind::Nfs => nfs::list_exports(&address).await?,
        other => {
            return Err(FiraError::new(
                fira_types::ErrorCode::Unsupported,
                format!("source kind {other:?} has no share list"),
            ))
        }
    };
    shares.sort_by_key(|s| s.name.to_lowercase());
    shares.dedup_by(|a, b| a.name == b.name);
    Ok(shares)
}

/// 地址里没有用户名、而选项里给了用户名时，把用户名补进 URL 的 userinfo。
///
/// 只处理带 `scheme://` 的 URL（本地路径原样返回），用户名按 URL 规则百分号编码。
fn with_username(address: &str, username: Option<&str>) -> String {
    let Some(user) = username.map(str::trim).filter(|u| !u.is_empty()) else {
        return address.to_string();
    };
    if !address.contains("://") {
        return address.to_string();
    }
    match url::Url::parse(address) {
        Ok(mut parsed) if parsed.username().is_empty() => {
            if parsed.set_username(user).is_ok() {
                parsed.to_string()
            } else {
                address.to_string()
            }
        }
        _ => address.to_string(),
    }
}

#[cfg(test)]
mod address_secret_tests {
    use super::{address_has_secret, redact_url_credentials};

    #[test]
    fn secrets_in_addresses_are_detected() {
        assert!(address_has_secret("sftp://me:hunter2@nas/media"));
        assert!(address_has_secret(
            "sftp://me@nas/media?key=/k&key_passphrase=x"
        ));
        assert!(address_has_secret(
            "https://dav.example/remote.php?Password=x"
        ));
        assert!(!address_has_secret("sftp://me@nas:2200/media?key=/k"));
        assert!(!address_has_secret("smb://nas/music"));
        assert!(!address_has_secret("C:\\Music"));
        assert!(!address_has_secret("/storage/emulated/0/Music"));
    }

    #[test]
    fn redact_url_credentials_masks_userinfo_and_sensitive_query_params() {
        assert_eq!(
            redact_url_credentials("smb://alice:hunter2@nas.local:445/movies"),
            "smb://[REDACTED]@nas.local:445/movies"
        );
        assert_eq!(
            redact_url_credentials(
                "sftp://bob@192.168.1.10:22/media?key=/id_ed25519&key_passphrase=topsecret"
            ),
            "sftp://[REDACTED]@192.168.1.10:22/media?key=[REDACTED]&key_passphrase=[REDACTED]"
        );
        assert_eq!(
            redact_url_credentials(
                "https://cdn.example.com/video.mkv?page=2&token=eyJhbGci&sign=deadbeef&limit=50"
            ),
            "https://cdn.example.com/video.mkv?page=2&token=[REDACTED]&sign=[REDACTED]&limit=50"
        );
        assert_eq!(
            redact_url_credentials(
                "https://s3.example.com/file.mp4?X-Amz-Signature=abc123&X-Amz-Credential=akid&Expires=9999"
            ),
            "https://s3.example.com/file.mp4?X-Amz-Signature=[REDACTED]&X-Amz-Credential=[REDACTED]&Expires=9999"
        );
        assert_eq!(
            redact_url_credentials(
                "https://dav.example.com/path#access_token=secret_frag&view=grid"
            ),
            "https://dav.example.com/path#access_token=[REDACTED]&view=grid"
        );
    }

    #[test]
    fn redact_url_credentials_handles_embedded_urls_and_preserves_safe_inputs() {
        let msg = "error sending request for url (https://alice:s3cr3t@dav.example.com/dav/movie.mkv?api_key=k999&sort=asc): connection reset";
        let redacted = redact_url_credentials(msg);
        assert!(!redacted.contains("alice"));
        assert!(!redacted.contains("s3cr3t"));
        assert!(!redacted.contains("k999"));
        assert!(redacted.contains(
            "https://[REDACTED]@dav.example.com/dav/movie.mkv?api_key=[REDACTED]&sort=asc"
        ));
        assert!(redacted.ends_with("): connection reset"));

        assert_eq!(
            redact_url_credentials("https://nas.local:5006/movies?sort=asc&page=1"),
            "https://nas.local:5006/movies?sort=asc&page=1"
        );
        assert_eq!(
            redact_url_credentials("Movies/Sci-Fi/Dune (2021).mkv"),
            "Movies/Sci-Fi/Dune (2021).mkv"
        );
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod open_tests {
    use super::with_username;

    #[test]
    fn username_option_fills_missing_userinfo_only() {
        assert_eq!(
            with_username("smb://nas/music", Some("ao")),
            "smb://ao@nas/music"
        );
        assert_eq!(
            with_username("smb://me@nas/music", Some("ao")),
            "smb://me@nas/music"
        );
        assert_eq!(
            with_username("https://nas:5006/dav", Some("a b")),
            "https://a%20b@nas:5006/dav"
        );
        assert_eq!(with_username("smb://nas/music", None), "smb://nas/music");
        assert_eq!(
            with_username("smb://nas/music", Some("  ")),
            "smb://nas/music"
        );
        assert_eq!(with_username("C:\\Music", Some("ao")), "C:\\Music");
    }
}

/// 支持的音频文件扩展名（小写）。扫描器只处理这些文件。
pub const AUDIO_EXTENSIONS: &[&str] = &[
    "mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "aif", "aiff", "ogg", "oga", "opus", "ape",
    "wv", "tta", "dsf", "dff", "mka", "cue",
];

/// 脱敏单个 URL 或错误/日志字符串中嵌入的所有 URL 凭据（`user:pass@host`、敏感查询参数与敏感片段参数）。
///
/// 用于所有 `tracing::*!` 日志与网络错误消息，避免用户名、密码、JWT、CDN 签名（`sign`/`token`/
/// `X-Amz-Signature`/`api_key`/`key_passphrase` 等）泄露到诊断日志中（Nova 6.6.16 log-privacy parity）。
pub fn redact_url_credentials(input: &str) -> String {
    if !input.contains("://") {
        return input.to_string();
    }
    let bytes = input.as_bytes();
    let mut out = String::with_capacity(input.len());
    let mut cursor = 0usize;

    while let Some(rel_sep) = input[cursor..].find("://") {
        let sep_idx = cursor + rel_sep;
        // 向前回溯合法 URI scheme 字符（RFC 3986: ALPHA *( ALPHA / DIGIT / "+" / "-" / "." )）
        let mut scheme_start = sep_idx;
        while scheme_start > cursor {
            let b = bytes[scheme_start - 1];
            if b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.') {
                scheme_start -= 1;
            } else {
                break;
            }
        }
        let valid_scheme = scheme_start < sep_idx && bytes[scheme_start].is_ascii_alphabetic();
        if !valid_scheme {
            out.push_str(&input[cursor..sep_idx + 3]);
            cursor = sep_idx + 3;
            continue;
        }

        // 向后扫描直到空白或常见包裹分隔符
        let mut url_end = sep_idx + 3;
        while url_end < input.len() {
            let b = bytes[url_end];
            if b.is_ascii_whitespace()
                || matches!(b, b')' | b']' | b'}' | b'"' | b'\'' | b'>' | b',' | b';')
            {
                break;
            }
            url_end += 1;
        }

        out.push_str(&input[cursor..scheme_start]);
        let candidate = &input[scheme_start..url_end];
        out.push_str(&redact_single_url(candidate));
        cursor = url_end;
    }

    out.push_str(&input[cursor..]);
    out
}

fn is_sensitive_param_key(key: &str) -> bool {
    const EXACT_KEYS: &[&str] = &[
        "key",
        "pwd",
        "sig",
        "sign",
        "jwt",
        "auth",
        "pass",
        "cookie",
        "session",
        "session_id",
        "api_key",
        "apikey",
        "passwd",
        "password",
        "passphrase",
        "key_passphrase",
        "token",
        "access_token",
        "refresh_token",
        "authorization",
        "secret",
        "signature",
        "credential",
        "credentials",
        "x-amz-signature",
        "x-amz-credential",
        "x-amz-security-token",
    ];
    let lower = key.trim().to_ascii_lowercase();
    if EXACT_KEYS.contains(&lower.as_str()) {
        return true;
    }
    lower.contains("token")
        || lower.contains("secret")
        || lower.contains("pass")
        || lower.contains("signature")
        || lower.contains("apikey")
        || lower.contains("api_key")
        || lower.contains("credential")
}

fn redact_kv_segment(segment: &str) -> String {
    let mut changed = false;
    let mut parts = Vec::new();
    for pair in segment.split('&') {
        if let Some((k, _v)) = pair.split_once('=') {
            if is_sensitive_param_key(k) {
                changed = true;
                parts.push(format!("{k}=[REDACTED]"));
                continue;
            }
        }
        parts.push(pair.to_string());
    }
    if changed {
        parts.join("&")
    } else {
        segment.to_string()
    }
}

fn redact_single_url(raw: &str) -> String {
    let Some((scheme, rest)) = raw.split_once("://") else {
        return raw.to_string();
    };
    // 先拆分 fragment（#...）
    let (before_frag, frag_opt) = match rest.split_once('#') {
        Some((head, frag)) => (head, Some(frag)),
        None => (rest, None),
    };
    // 再拆分 query（?...）
    let (before_query, query_opt) = match before_frag.split_once('?') {
        Some((head, query)) => (head, Some(query)),
        None => (before_frag, None),
    };
    // authority 在第一个 '/' 之前
    let (authority, path) = match before_query.find('/') {
        Some(idx) => (&before_query[..idx], &before_query[idx..]),
        None => (before_query, ""),
    };
    // 如果 authority 中存在 `@`，按 RFC 3986 最后一个 `@` 之前全是 userinfo
    let redacted_authority = match authority.rfind('@') {
        Some(at_idx) => format!("[REDACTED]{}", &authority[at_idx..]),
        None => authority.to_string(),
    };

    let mut out = String::with_capacity(raw.len());
    out.push_str(scheme);
    out.push_str("://");
    out.push_str(&redacted_authority);
    out.push_str(path);
    if let Some(query) = query_opt {
        out.push('?');
        out.push_str(&redact_kv_segment(query));
    }
    if let Some(frag) = frag_opt {
        out.push('#');
        out.push_str(&redact_kv_segment(frag));
    }
    out
}

/// 地址里带不带密码一类的秘密（`user:pass@`、`?key_passphrase=`、`?password=`……）。
///
/// 音源配置原样存在 `library.sqlite` 里，秘密只能放凭据库（`credential_ref`）。
/// 核心保存音源前用它把关，防止手填 / 粘贴的地址把密码明文写进数据库。
pub fn address_has_secret(address: &str) -> bool {
    const SECRET_KEYS: &[&str] = &[
        "key_passphrase",
        "passphrase",
        "password",
        "passwd",
        "pass",
        "pwd",
        "token",
        "api_key",
        "apikey",
    ];
    let Ok(url) = url::Url::parse(address.trim()) else {
        return false;
    };
    if url.password().is_some_and(|p| !p.is_empty()) {
        return true;
    }
    url.query_pairs()
        .any(|(k, _)| SECRET_KEYS.contains(&k.to_ascii_lowercase().as_str()))
}

/// 一个目录里的条目超过上限（各后端的 `MAX_ENTRIES`）。
///
/// 不能悄悄截断：扫描器会把没列出来的文件当成已删除。返回错误后，扫描器把这个
/// 目录当成"没列全"，保留里面已入库的文件。
pub(crate) fn too_many_entries(dir: &dyn std::fmt::Display, limit: usize) -> FiraError {
    FiraError::new(
        fira_types::ErrorCode::Unsupported,
        format!("目录里的条目超过 {limit} 条，无法完整列出：{dir}"),
    )
}

/// 判断路径是不是音频文件。
pub fn is_audio_file(path: &VfsPath) -> bool {
    path.extension()
        .map(|ext| AUDIO_EXTENSIONS.contains(&ext.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}
