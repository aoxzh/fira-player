//! 桥接层的凭据存储（SRC-15）：按引用保存 SMB / WebDAV 密码、服务器 token。
//!
//! 放在 `api` 模块之外，frb 不会把它导出给 Dart；Dart 只能通过 `set_credential` /
//! `delete_credential` 写，**永远读不回明文**（核心在连接时自己取）。
//!
//! 存储格式：应用数据目录下的 `credentials.json`
//!
//! ```json
//! { "version": 1, "scheme": "dpapi", "entries": { "<ref>": "<base64 密文>" } }
//! ```
//!
//! - Windows：每条用 DPAPI（`CryptProtectData`，当前用户范围 + 固定熵）加密，
//!   只有同一 Windows 用户能解开；文件被拷到别的机器 / 别的账号上无法解密。
//! - Android：用 Android Keystore 里的 AES-256-GCM 密钥加密（密钥不出 Keystore）。
//!   `CredentialCipher.kt` 负责 JNI 调用，IV 和密文一起存进 base64。
//! - macOS：256 位主密钥保存在系统 Keychain（`/usr/bin/security`，写入走 stdin 管道
//!   不经命令行参数暴露），每条凭据用 `ring` AES-256-GCM + 随机 96-bit nonce 信封加密
//!   （`scheme = "macos-keychain-aes-gcm-v1"`）；无交互式钥匙串的 headless 环境退回
//!   `0600` 本机派生密钥文件（`macos-keyfile-aes-gcm-v1`），绝不写明文。
//! - Linux：256 位主密钥优先保存在 FreeDesktop Secret Service（`secret-tool` / `kwallet-query`，
//!   写入走 stdin 管道不经命令行参数暴露），每条凭据用 `ring` AES-256-GCM 信封加密
//!   （`scheme = "linux-secret-service-aes-gcm-v1"`）；无钥匙串守护进程的 headless 环境
//!   退回 `0600` 随机密钥 + `/etc/machine-id` HKDF 派生密钥文件
//!   （`linux-keyfile-aes-gcm-v1`），钥匙串恢复后自动无缝升级并删除密钥文件。
//! - 兼容迁移：旧版 `scheme = "plain"`（仅 base64）在打开时自动解密并用当前加密方案重写。
//! - 防降级保护：若磁盘已是钥匙串加密方案而当前钥匙串暂时锁定/不可用，保留原密文不清空。
//!
//! 主数据库（`library.sqlite`）里只有 `credential_ref`，从不存密码。

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use base64::Engine as _;
use fira_types::{FiraError, Result};

/// 文件名（放在核心的数据目录里）。
pub(crate) const FILE_NAME: &str = "credentials.json";

/// 旧版未加密方案（仅 base64）；打开时自动迁移至当前加密方案。
const LEGACY_PLAIN_SCHEME: &str = "plain";

#[cfg(windows)]
const SCHEME: &str = "dpapi";
#[cfg(target_os = "android")]
const SCHEME: &str = "android-keystore-aes-gcm-v1";
#[cfg(target_os = "macos")]
const KEYRING_SCHEME: &str = "macos-keychain-aes-gcm-v1";
#[cfg(target_os = "macos")]
const KEYFILE_SCHEME: &str = "macos-keyfile-aes-gcm-v1";
#[cfg(target_os = "linux")]
const KEYRING_SCHEME: &str = "linux-secret-service-aes-gcm-v1";
#[cfg(target_os = "linux")]
const KEYFILE_SCHEME: &str = "linux-keyfile-aes-gcm-v1";
#[cfg(not(any(
    windows,
    target_os = "android",
    target_os = "macos",
    target_os = "linux"
)))]
const SCHEME: &str = "plain";

#[derive(serde::Serialize, serde::Deserialize, Default)]
struct OnDisk {
    version: u32,
    scheme: String,
    entries: BTreeMap<String, String>,
}

struct StoreState {
    scheme: String,
    entries: BTreeMap<String, String>,
    /// 磁盘文件使用更高强度钥匙串方案但当前钥匙串暂时不可用时置为 `true`，
    /// 禁止静默降级或覆盖用户已有密文。
    locked: bool,
}

/// 文件存储的凭据。内存里只保存密文，取用时才解开。
pub(crate) struct FileCredentials {
    path: PathBuf,
    #[cfg(any(target_os = "macos", target_os = "linux"))]
    backend: unix_keyring::UnixBackend,
    state: Mutex<StoreState>,
}

impl FileCredentials {
    /// 打开（不存在就当空的）。自动将旧版 `plain`（以及可用的 keyfile）无缝迁移到
    /// 当前加密方案；文件损坏时记一条警告并从空开始，不让 App 起不来。
    pub(crate) fn open(dir: &Path) -> Self {
        let path = dir.join(FILE_NAME);
        #[cfg(any(target_os = "macos", target_os = "linux"))]
        let backend = unix_keyring::UnixBackend::resolve(dir);

        #[cfg(any(target_os = "macos", target_os = "linux"))]
        let active_scheme = backend.scheme().to_string();
        #[cfg(not(any(target_os = "macos", target_os = "linux")))]
        let active_scheme = SCHEME.to_string();

        let disk_opt = match std::fs::read(&path) {
            Ok(bytes) => match serde_json::from_slice::<OnDisk>(&bytes) {
                Ok(disk) => Some(disk),
                Err(e) => {
                    tracing::warn!(target: "bridge", error = %e, "credential store is corrupt, starting empty");
                    None
                }
            },
            Err(_) => None,
        };

        let mut should_persist = false;
        #[cfg(any(target_os = "macos", target_os = "linux"))]
        let mut remove_keyfile_after_persist = false;

        let state = match disk_opt {
            None => StoreState {
                scheme: active_scheme,
                entries: BTreeMap::new(),
                locked: false,
            },
            Some(disk) if disk.scheme == active_scheme => StoreState {
                scheme: disk.scheme,
                entries: disk.entries,
                locked: false,
            },
            Some(disk)
                if disk.scheme == LEGACY_PLAIN_SCHEME && active_scheme != LEGACY_PLAIN_SCHEME =>
            {
                let mut migrated = BTreeMap::new();
                let mut all_ok = true;
                for (k, v) in &disk.entries {
                    let decoded = base64::engine::general_purpose::STANDARD
                        .decode(v)
                        .ok()
                        .and_then(|raw| String::from_utf8(raw).ok());
                    let Some(plain) = decoded else {
                        all_ok = false;
                        continue;
                    };
                    #[cfg(any(target_os = "macos", target_os = "linux"))]
                    let sealed = backend
                        .protect(plain.as_bytes())
                        .map(|b| base64::engine::general_purpose::STANDARD.encode(b));
                    #[cfg(not(any(target_os = "macos", target_os = "linux")))]
                    let sealed = seal(&plain);
                    match sealed {
                        Ok(s) => {
                            migrated.insert(k.clone(), s);
                        }
                        Err(e) => {
                            tracing::warn!(target: "bridge", key = %k, error = %e, "failed to migrate legacy plain credential");
                            all_ok = false;
                        }
                    }
                }
                if all_ok || !migrated.is_empty() {
                    tracing::info!(
                        target: "bridge",
                        count = migrated.len(),
                        scheme = %active_scheme,
                        "migrated legacy plaintext credentials to encrypted store"
                    );
                    should_persist = true;
                    StoreState {
                        scheme: active_scheme,
                        entries: migrated,
                        locked: false,
                    }
                } else {
                    tracing::warn!(target: "bridge", "could not migrate legacy plain credentials; keeping existing file untouched");
                    StoreState {
                        scheme: disk.scheme,
                        entries: disk.entries,
                        locked: true,
                    }
                }
            }
            #[cfg(any(target_os = "macos", target_os = "linux"))]
            Some(disk) if disk.scheme == KEYFILE_SCHEME && active_scheme == KEYRING_SCHEME => {
                match unix_keyring::migrate_keyfile_entries(dir, &disk.entries, &backend) {
                    Ok(migrated) => {
                        tracing::info!(
                            target: "bridge",
                            count = migrated.len(),
                            scheme = %active_scheme,
                            "upgraded keyfile-encrypted credentials to OS keyring"
                        );
                        should_persist = true;
                        remove_keyfile_after_persist = true;
                        StoreState {
                            scheme: active_scheme,
                            entries: migrated,
                            locked: false,
                        }
                    }
                    Err(e) => {
                        tracing::warn!(target: "bridge", error = %e, "failed to upgrade keyfile credentials to OS keyring; preserving original file");
                        StoreState {
                            scheme: disk.scheme,
                            entries: disk.entries,
                            locked: true,
                        }
                    }
                }
            }
            #[cfg(any(target_os = "macos", target_os = "linux"))]
            Some(disk) if disk.scheme == KEYRING_SCHEME && active_scheme == KEYFILE_SCHEME => {
                tracing::warn!(
                    target: "bridge",
                    "OS keyring is currently unavailable/locked; preserving existing keyring-encrypted credentials without downgrading"
                );
                StoreState {
                    scheme: disk.scheme,
                    entries: disk.entries,
                    locked: true,
                }
            }
            Some(disk) => {
                tracing::warn!(target: "bridge", scheme = %disk.scheme, "credential store scheme mismatch, ignoring stored secrets");
                StoreState {
                    scheme: active_scheme,
                    entries: BTreeMap::new(),
                    locked: false,
                }
            }
        };

        let store = Self {
            path,
            #[cfg(any(target_os = "macos", target_os = "linux"))]
            backend,
            state: Mutex::new(state),
        };
        if should_persist {
            if let Ok(guard) = store.state.lock() {
                if let Err(e) = store.persist(&guard.scheme, &guard.entries) {
                    tracing::warn!(target: "bridge", error = %e, "failed to persist migrated credential store");
                } else {
                    #[cfg(any(target_os = "macos", target_os = "linux"))]
                    if remove_keyfile_after_persist {
                        let _ = std::fs::remove_file(unix_keyring::keyfile_path(dir));
                    }
                }
            }
        }
        store
    }

    fn persist(&self, scheme: &str, entries: &BTreeMap<String, String>) -> Result<()> {
        let disk = OnDisk {
            version: 1,
            scheme: scheme.to_string(),
            entries: entries.clone(),
        };
        let bytes = serde_json::to_vec_pretty(&disk)
            .map_err(|e| FiraError::internal(format!("serialize credentials: {e}")))?;
        if let Some(dir) = self.path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let tmp = self.path.with_extension("json.tmp");
        write_private(&tmp, &bytes)?;
        std::fs::rename(&tmp, &self.path)?;
        Ok(())
    }

    fn seal_value(&self, secret: &str) -> Result<String> {
        #[cfg(any(target_os = "macos", target_os = "linux"))]
        let sealed = self.backend.protect(secret.as_bytes())?;
        #[cfg(not(any(target_os = "macos", target_os = "linux")))]
        let sealed = protect(secret.as_bytes())?;
        Ok(base64::engine::general_purpose::STANDARD.encode(sealed))
    }

    fn open_value(&self, stored: &str) -> Result<String> {
        let raw = base64::engine::general_purpose::STANDARD
            .decode(stored)
            .map_err(|e| FiraError::internal(format!("credential is not base64: {e}")))?;
        #[cfg(any(target_os = "macos", target_os = "linux"))]
        let plain = self.backend.unprotect(&raw)?;
        #[cfg(not(any(target_os = "macos", target_os = "linux")))]
        let plain = unprotect(&raw)?;
        String::from_utf8(plain).map_err(|_| FiraError::internal("credential is not UTF-8"))
    }
}

/// 写文件；Unix 上只给属主读写（0600）。
fn write_private(path: &Path, bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(())
}

#[cfg(not(any(target_os = "macos", target_os = "linux")))]
fn seal(secret: &str) -> Result<String> {
    let sealed = protect(secret.as_bytes())?;
    Ok(base64::engine::general_purpose::STANDARD.encode(sealed))
}

impl fira_core::CredentialStore for FileCredentials {
    fn get(&self, key: &str) -> Option<String> {
        let (stored, locked) = {
            let guard = self.state.lock().ok()?;
            (guard.entries.get(key).cloned()?, guard.locked)
        };
        if locked {
            tracing::warn!(target: "bridge", "credential store is locked while OS keyring is unavailable");
            return None;
        }
        match self.open_value(&stored) {
            Ok(secret) => Some(secret),
            Err(e) => {
                tracing::warn!(target: "bridge", code = %e.code.as_str(), "cannot unseal credential");
                None
            }
        }
    }

    fn set(&self, key: &str, secret: &str) -> Result<()> {
        let sealed = self.seal_value(secret)?;
        let mut guard = self
            .state
            .lock()
            .map_err(|_| FiraError::internal("credential store poisoned"))?;
        if guard.locked {
            return Err(FiraError::new(
                fira_types::ErrorCode::Auth,
                "OS keyring is locked or unavailable; unlock it before modifying stored credentials",
            ));
        }
        guard.entries.insert(key.to_string(), sealed);
        self.persist(&guard.scheme, &guard.entries)
    }

    fn delete(&self, key: &str) -> Result<()> {
        let mut guard = self
            .state
            .lock()
            .map_err(|_| FiraError::internal("credential store poisoned"))?;
        if guard.locked {
            return Err(FiraError::new(
                fira_types::ErrorCode::Auth,
                "OS keyring is locked or unavailable; unlock it before deleting stored credentials",
            ));
        }
        if guard.entries.remove(key).is_some() {
            self.persist(&guard.scheme, &guard.entries)?;
        }
        Ok(())
    }

    fn clear_all(&self) -> Result<()> {
        let mut guard = self
            .state
            .lock()
            .map_err(|_| FiraError::internal("credential store poisoned"))?;
        guard.entries.clear();
        guard.locked = false;
        let _ = std::fs::remove_file(&self.path);
        let _ = std::fs::remove_file(self.path.with_extension("json.tmp"));
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// 加密方案
// ---------------------------------------------------------------------------

#[cfg(windows)]
use dpapi::{protect, unprotect};

#[cfg(target_os = "android")]
use android_keystore::{protect, unprotect};

#[cfg(not(any(
    windows,
    target_os = "android",
    target_os = "macos",
    target_os = "linux"
)))]
fn protect(data: &[u8]) -> Result<Vec<u8>> {
    Ok(data.to_vec())
}

#[cfg(not(any(
    windows,
    target_os = "android",
    target_os = "macos",
    target_os = "linux"
)))]
fn unprotect(data: &[u8]) -> Result<Vec<u8>> {
    Ok(data.to_vec())
}

/// `ring` AES-256-GCM 信封加密与 HKDF-SHA256 设备密钥派生（macOS / Linux 及测试共用）。
#[cfg(any(target_os = "macos", target_os = "linux", test))]
mod aead_envelope {
    use super::{FiraError, Result};
    use ring::aead::{Aad, LessSafeKey, Nonce, UnboundKey, AES_256_GCM, NONCE_LEN};
    use ring::hkdf;
    use ring::rand::{SecureRandom, SystemRandom};

    const AAD_LABEL: &[u8] = b"fira.credentials.v1";
    const KEYFILE_INFO: &[u8] = b"fira.credentials.keyfile.v1";

    struct KeyLen32;
    impl hkdf::KeyType for KeyLen32 {
        fn len(&self) -> usize {
            32
        }
    }

    pub(super) fn generate_key() -> Result<[u8; 32]> {
        let rng = SystemRandom::new();
        let mut key = [0u8; 32];
        rng.fill(&mut key)
            .map_err(|_| FiraError::internal("CSPRNG failed generating credential master key"))?;
        Ok(key)
    }

    pub(super) fn derive_machine_bound_key(raw: &[u8; 32], machine_id: &[u8]) -> Result<[u8; 32]> {
        let salt = hkdf::Salt::new(hkdf::HKDF_SHA256, machine_id);
        let prk = salt.extract(raw);
        let okm = prk
            .expand(&[KEYFILE_INFO], KeyLen32)
            .map_err(|_| FiraError::internal("HKDF expand failed"))?;
        let mut out = [0u8; 32];
        okm.fill(&mut out)
            .map_err(|_| FiraError::internal("HKDF fill failed"))?;
        Ok(out)
    }

    pub(super) fn encrypt(key_bytes: &[u8; 32], plaintext: &[u8]) -> Result<Vec<u8>> {
        let rng = SystemRandom::new();
        let mut nonce_bytes = [0u8; NONCE_LEN];
        rng.fill(&mut nonce_bytes)
            .map_err(|_| FiraError::internal("CSPRNG failed generating AES-GCM nonce"))?;
        let unbound = UnboundKey::new(&AES_256_GCM, key_bytes)
            .map_err(|_| FiraError::internal("invalid AES-256-GCM key"))?;
        let key = LessSafeKey::new(unbound);
        let mut buf = plaintext.to_vec();
        key.seal_in_place_append_tag(
            Nonce::assume_unique_for_key(nonce_bytes),
            Aad::from(AAD_LABEL),
            &mut buf,
        )
        .map_err(|_| FiraError::internal("AES-256-GCM encryption failed"))?;
        let mut out = Vec::with_capacity(NONCE_LEN + buf.len());
        out.extend_from_slice(&nonce_bytes);
        out.extend_from_slice(&buf);
        Ok(out)
    }

    pub(super) fn decrypt(key_bytes: &[u8; 32], sealed: &[u8]) -> Result<Vec<u8>> {
        if sealed.len() < NONCE_LEN + AES_256_GCM.tag_len() {
            return Err(FiraError::internal("credential ciphertext is truncated"));
        }
        let mut nonce_bytes = [0u8; NONCE_LEN];
        nonce_bytes.copy_from_slice(&sealed[..NONCE_LEN]);
        let unbound = UnboundKey::new(&AES_256_GCM, key_bytes)
            .map_err(|_| FiraError::internal("invalid AES-256-GCM key"))?;
        let key = LessSafeKey::new(unbound);
        let mut buf = sealed[NONCE_LEN..].to_vec();
        let plain = key
            .open_in_place(
                Nonce::assume_unique_for_key(nonce_bytes),
                Aad::from(AAD_LABEL),
                &mut buf,
            )
            .map_err(|_| FiraError::internal("AES-256-GCM authentication failed"))?;
        Ok(plain.to_vec())
    }
}

/// macOS Keychain / Linux Secret Service 主密钥管理（写入一律走 stdin 管道，不落命令行参数）。
#[cfg(any(target_os = "macos", target_os = "linux"))]
mod unix_keyring {
    use super::{aead_envelope, write_private, FiraError, Result, KEYFILE_SCHEME, KEYRING_SCHEME};
    use base64::Engine as _;
    use std::collections::BTreeMap;
    use std::io::Write;
    use std::path::{Path, PathBuf};
    use std::process::{Command, Stdio};

    const SERVICE: &str = "dev.fira.fira";
    const ACCOUNT: &str = "master-credential-key-v1";
    const KEYFILE_NAME: &str = "credentials.key";

    pub(super) struct UnixBackend {
        scheme: &'static str,
        key: [u8; 32],
    }

    impl UnixBackend {
        pub(super) fn resolve(dir: &Path) -> Self {
            match load_or_create_os_key() {
                Ok(key) => Self {
                    scheme: KEYRING_SCHEME,
                    key,
                },
                Err(reason) => {
                    tracing::warn!(
                        target: "bridge",
                        reason = %reason,
                        "OS keyring unavailable; falling back to 0600 machine-bound AES-256-GCM keyfile"
                    );
                    let key = load_or_create_keyfile(dir).unwrap_or_else(|e| {
                        tracing::error!(target: "bridge", error = %e, "keyfile init failed; using ephemeral session key");
                        aead_envelope::generate_key().unwrap_or([0u8; 32])
                    });
                    Self {
                        scheme: KEYFILE_SCHEME,
                        key,
                    }
                }
            }
        }

        pub(super) fn scheme(&self) -> &'static str {
            self.scheme
        }

        pub(super) fn protect(&self, data: &[u8]) -> Result<Vec<u8>> {
            aead_envelope::encrypt(&self.key, data)
        }

        pub(super) fn unprotect(&self, data: &[u8]) -> Result<Vec<u8>> {
            aead_envelope::decrypt(&self.key, data)
        }
    }

    pub(super) fn keyfile_path(dir: &Path) -> PathBuf {
        dir.join(KEYFILE_NAME)
    }

    pub(super) fn migrate_keyfile_entries(
        dir: &Path,
        entries: &BTreeMap<String, String>,
        target: &UnixBackend,
    ) -> Result<BTreeMap<String, String>> {
        let old_key = read_existing_keyfile(dir)?;
        let mut out = BTreeMap::new();
        for (k, v) in entries {
            let raw = base64::engine::general_purpose::STANDARD
                .decode(v)
                .map_err(|e| FiraError::internal(format!("keyfile entry decode: {e}")))?;
            let plain = aead_envelope::decrypt(&old_key, &raw)?;
            let re_sealed = target.protect(&plain)?;
            out.insert(
                k.clone(),
                base64::engine::general_purpose::STANDARD.encode(re_sealed),
            );
        }
        Ok(out)
    }

    fn decode_key_b64(text: &str) -> Option<[u8; 32]> {
        let bytes = base64::engine::general_purpose::STANDARD
            .decode(text.trim())
            .ok()?;
        let arr: [u8; 32] = bytes.try_into().ok()?;
        Some(arr)
    }

    fn machine_binding_salt() -> Vec<u8> {
        #[cfg(target_os = "linux")]
        {
            for p in ["/etc/machine-id", "/var/lib/dbus/machine-id"] {
                if let Ok(id) = std::fs::read_to_string(p) {
                    let trimmed = id.trim();
                    if !trimmed.is_empty() {
                        return trimmed.as_bytes().to_vec();
                    }
                }
            }
        }
        #[cfg(target_os = "macos")]
        {
            if let Ok(out) = Command::new("/usr/sbin/ioreg")
                .args(["-rd1", "-c", "IOPlatformExpertDevice"])
                .output()
            {
                if out.status.success() {
                    let text = String::from_utf8_lossy(&out.stdout);
                    for line in text.lines() {
                        if line.contains("IOPlatformUUID") {
                            if let Some(uuid) = line.split('"').nth(3) {
                                if !uuid.is_empty() {
                                    return uuid.as_bytes().to_vec();
                                }
                            }
                        }
                    }
                }
            }
        }
        let user = std::env::var("USER").unwrap_or_default();
        format!("fira-fallback-{user}").into_bytes()
    }

    fn read_existing_keyfile(dir: &Path) -> Result<[u8; 32]> {
        let path = keyfile_path(dir);
        let text = std::fs::read_to_string(&path)?;
        let raw = decode_key_b64(&text)
            .ok_or_else(|| FiraError::internal("credentials.key is invalid"))?;
        aead_envelope::derive_machine_bound_key(&raw, &machine_binding_salt())
    }

    fn load_or_create_keyfile(dir: &Path) -> Result<[u8; 32]> {
        let path = keyfile_path(dir);
        if path.is_file() {
            if let Ok(key) = read_existing_keyfile(dir) {
                return Ok(key);
            }
        }
        std::fs::create_dir_all(dir)?;
        let raw = aead_envelope::generate_key()?;
        let encoded = base64::engine::general_purpose::STANDARD.encode(raw);
        let tmp = path.with_extension("key.tmp");
        write_private(&tmp, encoded.as_bytes())?;
        std::fs::rename(&tmp, &path)?;
        aead_envelope::derive_machine_bound_key(&raw, &machine_binding_salt())
    }

    #[cfg(target_os = "macos")]
    fn load_or_create_os_key() -> std::result::Result<[u8; 32], String> {
        // 读取：不传密钥参数，直接从 stdout 获取。
        let out = Command::new("/usr/bin/security")
            .args(["find-generic-password", "-s", SERVICE, "-a", ACCOUNT, "-w"])
            .stdin(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("spawn security: {e}"))?;
        if out.status.success() {
            let text = String::from_utf8_lossy(&out.stdout);
            if let Some(key) = decode_key_b64(&text) {
                return Ok(key);
            }
        }
        // 写入：通过 `security -i` 交互式 stdin 管道传入，避免密钥出现在 `ps` 命令行参数中。
        let key = aead_envelope::generate_key().map_err(|e| e.to_string())?;
        let encoded = base64::engine::general_purpose::STANDARD.encode(key);
        let mut child = Command::new("/usr/bin/security")
            .arg("-i")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("spawn security -i: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            let cmd = format!(
                "add-generic-password -U -s {SERVICE} -a {ACCOUNT} -l \"Fira Music Master Credential Key\" -w \"{encoded}\"\n"
            );
            stdin
                .write_all(cmd.as_bytes())
                .map_err(|e| format!("write security stdin: {e}"))?;
        }
        let status = child
            .wait_with_output()
            .map_err(|e| format!("wait security -i: {e}"))?;
        if !status.status.success() {
            return Err(format!(
                "security add-generic-password failed: {}",
                String::from_utf8_lossy(&status.stderr).trim()
            ));
        }
        // 回读验证，确认钥匙串可非交互解开。
        let verify = Command::new("/usr/bin/security")
            .args(["find-generic-password", "-s", SERVICE, "-a", ACCOUNT, "-w"])
            .stdin(Stdio::null())
            .output()
            .map_err(|e| format!("verify security: {e}"))?;
        if verify.status.success()
            && decode_key_b64(&String::from_utf8_lossy(&verify.stdout)) == Some(key)
        {
            Ok(key)
        } else {
            Err("macOS Keychain stored key could not be verified non-interactively".into())
        }
    }

    #[cfg(target_os = "linux")]
    fn load_or_create_os_key() -> std::result::Result<[u8; 32], String> {
        if std::env::var_os("DBUS_SESSION_BUS_ADDRESS").is_none() {
            return Err("DBUS_SESSION_BUS_ADDRESS is not set".into());
        }
        if let Ok(key) = load_or_create_secret_tool() {
            return Ok(key);
        }
        load_or_create_kwallet()
    }

    #[cfg(target_os = "linux")]
    fn load_or_create_secret_tool() -> std::result::Result<[u8; 32], String> {
        let out = Command::new("secret-tool")
            .args(["lookup", "application", SERVICE, "key", ACCOUNT])
            .stdin(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("secret-tool lookup: {e}"))?;
        if out.status.success() {
            if let Some(key) = decode_key_b64(&String::from_utf8_lossy(&out.stdout)) {
                return Ok(key);
            }
        }
        let key = aead_envelope::generate_key().map_err(|e| e.to_string())?;
        let encoded = base64::engine::general_purpose::STANDARD.encode(key);
        let mut child = Command::new("secret-tool")
            .args([
                "store",
                "--label=Fira Music Master Credential Key",
                "application",
                SERVICE,
                "key",
                ACCOUNT,
            ])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("secret-tool store: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            stdin
                .write_all(encoded.as_bytes())
                .map_err(|e| format!("secret-tool stdin: {e}"))?;
        }
        let status = child
            .wait_with_output()
            .map_err(|e| format!("secret-tool wait: {e}"))?;
        if status.status.success() {
            Ok(key)
        } else {
            Err(format!(
                "secret-tool store failed: {}",
                String::from_utf8_lossy(&status.stderr).trim()
            ))
        }
    }

    #[cfg(target_os = "linux")]
    fn load_or_create_kwallet() -> std::result::Result<[u8; 32], String> {
        let out = Command::new("kwallet-query")
            .args(["-f", SERVICE, "-r", ACCOUNT, "kdewallet"])
            .stdin(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("kwallet-query read: {e}"))?;
        if out.status.success() {
            if let Some(key) = decode_key_b64(&String::from_utf8_lossy(&out.stdout)) {
                return Ok(key);
            }
        }
        let key = aead_envelope::generate_key().map_err(|e| e.to_string())?;
        let encoded = base64::engine::general_purpose::STANDARD.encode(key);
        let mut child = Command::new("kwallet-query")
            .args(["-f", SERVICE, "-w", ACCOUNT, "kdewallet"])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("kwallet-query write: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            stdin
                .write_all(encoded.as_bytes())
                .map_err(|e| format!("kwallet-query stdin: {e}"))?;
        }
        let status = child
            .wait_with_output()
            .map_err(|e| format!("kwallet-query wait: {e}"))?;
        if status.status.success() {
            Ok(key)
        } else {
            Err(format!(
                "kwallet-query write failed: {}",
                String::from_utf8_lossy(&status.stderr).trim()
            ))
        }
    }
}

/// Android Keystore 加密：真正的密钥在 `CredentialCipher.kt` 里生成并保管，
/// Rust 只通过 JNI 调 `encrypt` / `decrypt`，拿到的都是 IV + 密文。
#[cfg(target_os = "android")]
mod android_keystore {
    use super::{FiraError, Result};
    use jni_sys::{jclass, jvalue, JNIEnv, JavaVM, JNI_EDETACHED, JNI_OK, JNI_VERSION_1_6};
    use std::ffi::c_void;
    use std::ptr;

    const METHOD_ENCRYPT: &[u8] = b"encrypt\0";
    const METHOD_DECRYPT: &[u8] = b"decrypt\0";
    const SIGNATURE: &[u8] = b"([B)[B\0";

    pub(super) fn protect(data: &[u8]) -> Result<Vec<u8>> {
        call(data, true)
    }

    pub(super) fn unprotect(data: &[u8]) -> Result<Vec<u8>> {
        call(data, false)
    }

    fn internal(message: &str) -> FiraError {
        FiraError::internal(format!("android credential cipher: {message}"))
    }

    fn call(data: &[u8], encrypt: bool) -> Result<Vec<u8>> {
        let ctx = ndk_context::android_context();
        let vm = ctx.vm().cast::<JavaVM>();
        if vm.is_null() {
            return Err(internal("JavaVM is not initialized"));
        }
        let class = crate::android_context::credential_cipher_class()
            .ok_or_else(|| internal("CredentialCipher class is not available"))?;

        // SAFETY: vm 来自 MainActivity 登记的 ndk-context，存活到进程结束。
        unsafe {
            let fns = &**vm;
            let get_env = fns
                .GetEnv
                .ok_or_else(|| internal("JNI GetEnv is unavailable"))?;
            let attach = fns
                .AttachCurrentThread
                .ok_or_else(|| internal("JNI AttachCurrentThread is unavailable"))?;
            // GetEnv / AttachCurrentThread 写出的是 `JNIEnv*`（指向函数表指针的
            // 指针），不是函数表指针本身。
            let mut env: *mut JNIEnv = ptr::null_mut();
            let mut attached = false;
            let mut status = get_env(
                vm,
                (&mut env as *mut *mut JNIEnv).cast::<*mut c_void>(),
                JNI_VERSION_1_6,
            );
            if status == JNI_EDETACHED {
                status = attach(
                    vm,
                    (&mut env as *mut *mut JNIEnv).cast::<*mut c_void>(),
                    ptr::null_mut(),
                );
                if status != JNI_OK {
                    return Err(internal("cannot attach the credential thread to the JVM"));
                }
                attached = true;
            } else if status != JNI_OK {
                return Err(internal("cannot get the JNI environment"));
            }
            if env.is_null() {
                return Err(internal("the JVM returned no JNI environment"));
            }

            let result = call_with_env(env, class, data, encrypt);
            if attached {
                if let Some(detach) = fns.DetachCurrentThread {
                    detach(vm);
                }
            }
            result
        }
    }

    /// SAFETY: `env` 必须是已附加到当前线程的 `JNIEnv*`，`class` 是全局类引用。
    unsafe fn call_with_env(
        env: *mut JNIEnv,
        class: jclass,
        data: &[u8],
        encrypt: bool,
    ) -> Result<Vec<u8>> {
        // SAFETY: env 由调用方保证有效。
        let fns = unsafe { &**env };
        let (
            Some(new_byte_array),
            Some(set_region),
            Some(get_region),
            Some(new_array_length),
            Some(get_static_method),
            Some(call_static),
            Some(delete_local_ref),
            Some(exception_check),
            Some(exception_clear),
        ) = (
            fns.NewByteArray,
            fns.SetByteArrayRegion,
            fns.GetByteArrayRegion,
            fns.GetArrayLength,
            fns.GetStaticMethodID,
            fns.CallStaticObjectMethodA,
            fns.DeleteLocalRef,
            fns.ExceptionCheck,
            fns.ExceptionClear,
        )
        else {
            return Err(internal("required JNI functions are unavailable"));
        };

        let len = i32::try_from(data.len())
            .map_err(|_| internal("credential is too large to encrypt"))?;
        // SAFETY: 下面每个 JNI 调用都只在 env 的线程栈内使用局部引用。
        unsafe {
            let input = new_byte_array(env, len);
            if input.is_null() {
                clear_pending(env, exception_check, exception_clear);
                return Err(internal("cannot allocate the JNI byte array"));
            }
            set_region(env, input, 0, len, data.as_ptr().cast());
            if clear_pending(env, exception_check, exception_clear) {
                delete_local_ref(env, input);
                return Err(internal("cannot copy the credential into the JVM"));
            }

            let method = if encrypt {
                get_static_method(
                    env,
                    class,
                    METHOD_ENCRYPT.as_ptr().cast(),
                    SIGNATURE.as_ptr().cast(),
                )
            } else {
                get_static_method(
                    env,
                    class,
                    METHOD_DECRYPT.as_ptr().cast(),
                    SIGNATURE.as_ptr().cast(),
                )
            };
            let method_threw = clear_pending(env, exception_check, exception_clear);
            if method_threw || method.is_null() {
                delete_local_ref(env, input);
                return Err(internal("CredentialCipher method is missing"));
            }

            let args = [jvalue { l: input }];
            let sealed = call_static(env, class, method, args.as_ptr());
            delete_local_ref(env, input);
            if sealed.is_null() {
                clear_pending(env, exception_check, exception_clear);
                return Err(internal("CredentialCipher returned no data"));
            }

            let out_len = new_array_length(env, sealed);
            if out_len < 0 {
                delete_local_ref(env, sealed);
                clear_pending(env, exception_check, exception_clear);
                return Err(internal("CredentialCipher returned an invalid byte array"));
            }
            let mut out = vec![0u8; out_len as usize];
            get_region(env, sealed, 0, out_len, out.as_mut_ptr().cast());
            delete_local_ref(env, sealed);
            if clear_pending(env, exception_check, exception_clear) {
                return Err(internal("cannot copy the sealed credential out of the JVM"));
            }
            Ok(out)
        }
    }

    /// 有挂起的 Java 异常时清掉并返回 `true`；不让它影响后续 JNI 调用。
    unsafe fn clear_pending(
        env: *mut JNIEnv,
        check: unsafe extern "system" fn(*mut JNIEnv) -> u8,
        clear: unsafe extern "system" fn(*mut JNIEnv),
    ) -> bool {
        // SAFETY: env 由调用方保证有效。
        if unsafe { check(env) } == 0 {
            return false;
        }
        // SAFETY: 同上；清掉异常后线程可以继续执行其它 JNI 调用。
        unsafe { clear(env) };
        true
    }
}

#[cfg(windows)]
mod dpapi {
    //! Windows DPAPI（当前用户范围）。

    use super::{FiraError, Result};
    use fira_types::ErrorCode;
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    /// 附加熵：别的程序就算以同一用户身份调用 DPAPI，不知道这个值也解不开。
    const ENTROPY: &[u8] = b"fira.credentials.v1";

    fn blob(data: &[u8]) -> CRYPT_INTEGER_BLOB {
        CRYPT_INTEGER_BLOB {
            cbData: data.len() as u32,
            pbData: data.as_ptr() as *mut u8,
        }
    }

    /// 把 DPAPI 分配的输出拷出来并释放。
    ///
    /// # Safety
    /// `out` 必须是 DPAPI 成功返回的、由 `LocalAlloc` 分配的缓冲区。
    unsafe fn take(out: CRYPT_INTEGER_BLOB) -> Vec<u8> {
        if out.pbData.is_null() {
            return Vec::new();
        }
        // SAFETY: DPAPI 保证 pbData 指向 cbData 字节的有效内存。
        let v = unsafe { std::slice::from_raw_parts(out.pbData, out.cbData as usize) }.to_vec();
        // SAFETY: 缓冲区由 DPAPI 用 LocalAlloc 分配，按文档必须用 LocalFree 释放。
        unsafe { LocalFree(out.pbData.cast()) };
        v
    }

    fn os_error(what: &str) -> FiraError {
        FiraError::new(
            ErrorCode::Internal,
            format!("{what}: {}", std::io::Error::last_os_error()),
        )
    }

    pub(super) fn protect(data: &[u8]) -> Result<Vec<u8>> {
        let input = blob(data);
        let entropy = blob(ENTROPY);
        let mut out = CRYPT_INTEGER_BLOB {
            cbData: 0,
            pbData: std::ptr::null_mut(),
        };
        // SAFETY: 输入 / 熵指向活着的切片；DPAPI 不会写它们。其余可选参数传空指针。
        let ok = unsafe {
            CryptProtectData(
                &input,
                std::ptr::null(),
                &entropy,
                std::ptr::null(),
                std::ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 {
            return Err(os_error("CryptProtectData"));
        }
        // SAFETY: 调用成功，out 由 DPAPI 分配。
        Ok(unsafe { take(out) })
    }

    pub(super) fn unprotect(data: &[u8]) -> Result<Vec<u8>> {
        let input = blob(data);
        let entropy = blob(ENTROPY);
        let mut out = CRYPT_INTEGER_BLOB {
            cbData: 0,
            pbData: std::ptr::null_mut(),
        };
        // SAFETY: 同上；不要描述字符串（ppszDataDescr 传空）。
        let ok = unsafe {
            CryptUnprotectData(
                &input,
                std::ptr::null_mut(),
                &entropy,
                std::ptr::null(),
                std::ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out,
            )
        };
        if ok == 0 {
            return Err(os_error("CryptUnprotectData"));
        }
        // SAFETY: 调用成功，out 由 DPAPI 分配。
        Ok(unsafe { take(out) })
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_core::CredentialStore;

    fn temp_dir(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("fira-bridge-creds-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn roundtrip_persists_across_reopen_without_plaintext() {
        let dir = temp_dir("roundtrip");
        let store = FileCredentials::open(&dir);
        assert_eq!(store.get("smb.nas"), None);
        store.set("smb.nas", "hunter2-秘密").unwrap();
        store.set("plex.token", "abc").unwrap();
        assert_eq!(store.get("smb.nas").as_deref(), Some("hunter2-秘密"));

        let reopened = FileCredentials::open(&dir);
        assert_eq!(reopened.get("smb.nas").as_deref(), Some("hunter2-秘密"));
        assert_eq!(reopened.get("plex.token").as_deref(), Some("abc"));

        let on_disk = std::fs::read_to_string(dir.join(FILE_NAME)).unwrap();
        assert!(on_disk.contains("smb.nas"));
        #[cfg(any(windows, target_os = "macos", target_os = "linux"))]
        {
            assert!(
                !on_disk.contains("hunter2"),
                "secret must not be stored in clear text"
            );
            let b64 = base64::engine::general_purpose::STANDARD.encode("hunter2-秘密");
            assert!(
                !on_disk.contains(&b64),
                "secret must be encrypted, not just encoded"
            );
        }

        reopened.delete("smb.nas").unwrap();
        reopened.delete("missing").unwrap();
        let again = FileCredentials::open(&dir);
        assert_eq!(again.get("smb.nas"), None);
        assert_eq!(again.get("plex.token").as_deref(), Some("abc"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupt_file_starts_empty() {
        let dir = temp_dir("corrupt");
        std::fs::write(dir.join(FILE_NAME), b"{ not json").unwrap();
        let store = FileCredentials::open(&dir);
        assert_eq!(store.get("x"), None);
        store.set("x", "y").unwrap();
        assert_eq!(FileCredentials::open(&dir).get("x").as_deref(), Some("y"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn legacy_plain_store_auto_migrates_to_encrypted() {
        let dir = temp_dir("migrate-plain");
        let b64 = base64::engine::general_purpose::STANDARD.encode("legacy-pass-密码");
        let legacy = serde_json::json!({
            "version": 1,
            "scheme": "plain",
            "entries": { "smb.old": b64 }
        });
        std::fs::write(
            dir.join(FILE_NAME),
            serde_json::to_vec_pretty(&legacy).unwrap(),
        )
        .unwrap();

        let store = FileCredentials::open(&dir);
        assert_eq!(store.get("smb.old").as_deref(), Some("legacy-pass-密码"));

        let on_disk = std::fs::read_to_string(dir.join(FILE_NAME)).unwrap();
        assert!(!on_disk.contains("\"plain\""));
        assert!(!on_disk.contains(&b64));
        assert!(!on_disk.contains("legacy-pass"));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn aead_envelope_roundtrip_unique_nonce_and_tamper_rejection() {
        let raw = aead_envelope::generate_key().unwrap();
        let key_a = aead_envelope::derive_machine_bound_key(&raw, b"machine-a").unwrap();
        let key_b = aead_envelope::derive_machine_bound_key(&raw, b"machine-b").unwrap();
        assert_ne!(key_a, key_b);

        let c1 = aead_envelope::encrypt(&key_a, b"secret-token-123").unwrap();
        let c2 = aead_envelope::encrypt(&key_a, b"secret-token-123").unwrap();
        assert_ne!(c1, c2, "each encryption must use a fresh random nonce");
        assert_eq!(
            aead_envelope::decrypt(&key_a, &c1).unwrap(),
            b"secret-token-123"
        );
        assert!(aead_envelope::decrypt(&key_b, &c1).is_err());

        let mut tampered = c1.clone();
        let last = tampered.len() - 1;
        tampered[last] ^= 0x01;
        assert!(aead_envelope::decrypt(&key_a, &tampered).is_err());
        assert!(aead_envelope::decrypt(&key_a, &[0u8; 8]).is_err());
    }
}
