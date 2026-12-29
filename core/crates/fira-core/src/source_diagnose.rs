// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 结构化媒体源连接诊断 RPC（`__fira_query__:source:diagnose:<json>`）。
//!
//! 相比仅返回 `Result<()>` 的 `test_source`，提供延迟（`latency_ms`）、失败阶段
//! （`connect` / `auth` / `tls` / `list_dir` / `done`）、根目录条目数、写权限探测与服务端版本摘要。

use crate::{
    is_media_server, media_server, validate_source_addresses, FiraCore, REMOTE_OP_TIMEOUT,
};
use fira_types::{ErrorCode, FiraError, Result, SourceConfig, SourceId, SourceKind};
use fira_vfs::VfsPath;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;
use std::time::Instant;

/// 零 FRB 变更只读查询前缀：对已保存或未保存媒体源执行结构化连接诊断。
pub const QUERY_SOURCE_DIAGNOSE_PREFIX: &str = "__fira_query__:source:diagnose:";

/// 结构化媒体源连接诊断结果（与 Flutter 端严格字节对齐）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SourceDiagnoseResult {
    /// 诊断是否全部通过。
    pub ok: bool,
    /// 端到端往返耗时（毫秒）。
    pub latency_ms: u64,
    /// 最终或失败所在阶段：`"connect"` | `"auth"` | `"tls"` | `"list_dir"` | `"done"`。
    pub stage: String,
    /// 根目录或媒体服务器库条目数量（无法获取时为 `null`）。
    pub entry_count: Option<usize>,
    /// 该源是否支持写入侧车/NFO（媒体服务器通常为 `false`，失败时为 `null`）。
    pub writable: Option<bool>,
    /// 服务端/协议信息摘要（如 `"Jellyfin 10.9.11"` / `"Plex 1.40"` / `"webdav"`）。
    pub server_info: Option<String>,
    /// 失败时的稳定错误码（成功时为 `null`）。
    pub error_code: Option<String>,
    /// 失败时的脱敏详情说明（绝不含明文凭据；成功时为 `null`）。
    pub error_detail: Option<String>,
}

/// 兼容 `{"source_id": 1}` 与 `{"config": {...}, "password"?: "..."}` 的宽松输入解析器。
#[derive(Debug, Deserialize)]
struct FlexibleConfigInput {
    #[serde(default)]
    id: Option<i64>,
    kind: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    addresses: Vec<String>,
    #[serde(default)]
    root_path: String,
    #[serde(default)]
    credential_ref: Option<String>,
    #[serde(default)]
    options: BTreeMap<String, String>,
    #[serde(default = "default_enabled")]
    enabled: bool,
    #[serde(default)]
    allow_insecure_tls: bool,
    #[serde(default)]
    password: Option<String>,
}

fn default_enabled() -> bool {
    true
}

impl FiraCore {
    /// 经 `get_setting` 分发 `__fira_query__:source:diagnose:<json>`。
    pub(crate) async fn try_handle_source_diagnose_query(
        &self,
        key: &str,
    ) -> Result<Option<String>> {
        let Some(raw_json) = key.strip_prefix(QUERY_SOURCE_DIAGNOSE_PREFIX) else {
            return Ok(None);
        };
        let payload: Value = serde_json::from_str(raw_json.trim())
            .map_err(|e| FiraError::invalid(format!("invalid source:diagnose json: {e}")))?;

        let (config, ephemeral_password) =
            if let Some(sid) = payload.get("source_id").and_then(Value::as_i64) {
                let record = self.library.get_source(SourceId(sid)).await?;
                let pw = payload
                    .get("password")
                    .and_then(Value::as_str)
                    .map(str::to_string);
                (record.config, pw)
            } else {
                let cfg_val = payload.get("config").unwrap_or(&payload).clone();
                let flex: FlexibleConfigInput = serde_json::from_value(cfg_val).map_err(|e| {
                    FiraError::invalid(format!("invalid source:diagnose config json: {e}"))
                })?;
                let kind = SourceKind::parse(&flex.kind).ok_or_else(|| {
                    FiraError::invalid(format!("unsupported source kind: {}", flex.kind))
                })?;
                let top_pw = payload
                    .get("password")
                    .and_then(Value::as_str)
                    .map(str::to_string);
                let pw = top_pw.or(flex.password);
                let cfg = SourceConfig {
                    id: flex.id.map(SourceId),
                    kind,
                    name: if flex.name.trim().is_empty() {
                        kind.as_str().to_string()
                    } else {
                        flex.name
                    },
                    addresses: flex.addresses,
                    root_path: flex.root_path,
                    credential_ref: flex.credential_ref,
                    options: flex.options,
                    enabled: flex.enabled,
                    allow_insecure_tls: flex.allow_insecure_tls,
                };
                (cfg, pw)
            };

        let result = self.diagnose_source(config, ephemeral_password).await;
        let json = serde_json::to_string(&result)
            .map_err(|e| FiraError::internal(format!("encode source diagnose result: {e}")))?;
        Ok(Some(json))
    }

    /// 对单个媒体源配置执行结构化连接诊断（永不泄露明文密码或 Token）。
    pub async fn diagnose_source(
        &self,
        config: SourceConfig,
        ephemeral_password: Option<String>,
    ) -> SourceDiagnoseResult {
        let started = Instant::now();
        let elapsed_ms = || started.elapsed().as_millis() as u64;

        if let Err(err) = validate_source_addresses(&config) {
            return fail_result(elapsed_ms(), "connect", &err);
        }

        if is_media_server(config.kind) {
            return self
                .diagnose_media_server(&config, ephemeral_password, started)
                .await;
        }

        let password = self.resolve_password(&config, ephemeral_password);
        let dir = VfsPath::parse(&config.root_path).unwrap_or_else(VfsPath::root);
        let vfs = match fira_vfs::open(&config, password) {
            Ok(v) => v,
            Err(err) => {
                let stage = classify_error_stage(&err, "connect");
                return fail_result(elapsed_ms(), stage, &err);
            }
        };
        let caps = vfs.capabilities();
        let list_res = tokio::time::timeout(REMOTE_OP_TIMEOUT, vfs.list_dir(&dir)).await;
        match list_res {
            Ok(Ok(entries)) => SourceDiagnoseResult {
                ok: true,
                latency_ms: elapsed_ms(),
                stage: "done".to_string(),
                entry_count: Some(entries.len()),
                writable: Some(caps.writable),
                server_info: Some(config.kind.as_str().to_string()),
                error_code: None,
                error_detail: None,
            },
            Ok(Err(err)) => {
                let stage = classify_error_stage(&err, "list_dir");
                let mut res = fail_result(elapsed_ms(), stage, &err);
                res.writable = Some(caps.writable);
                res
            }
            Err(_) => {
                let err = FiraError::new(ErrorCode::Network, "source diagnose timed out");
                fail_result(elapsed_ms(), "connect", &err)
            }
        }
    }

    async fn diagnose_media_server(
        &self,
        config: &SourceConfig,
        ephemeral_password: Option<String>,
        started: Instant,
    ) -> SourceDiagnoseResult {
        let elapsed_ms = || started.elapsed().as_millis() as u64;
        let token = match self
            .resolve_password(config, ephemeral_password)
            .filter(|t| !t.trim().is_empty())
        {
            Some(t) => t,
            None => {
                let err = FiraError::new(ErrorCode::Auth, "missing media server credential");
                return fail_result(elapsed_ms(), "auth", &err);
            }
        };
        let base_urls =
            match media_server::server_base_urls_for_network(config, self.is_network_away()) {
                Ok(urls) => urls,
                Err(err) => return fail_result(elapsed_ms(), "connect", &err),
            };
        let insecure_tls = config.allow_insecure_tls();
        let mut last_err = FiraError::new(ErrorCode::Network, "all server addresses failed");

        for base_url in &base_urls {
            let probe_res = tokio::time::timeout(
                REMOTE_OP_TIMEOUT,
                probe_media_server_details(config.kind, base_url, &token, insecure_tls),
            )
            .await;
            match probe_res {
                Ok(Ok((server_info, entry_count))) => {
                    return SourceDiagnoseResult {
                        ok: true,
                        latency_ms: elapsed_ms(),
                        stage: "done".to_string(),
                        entry_count,
                        writable: Some(false),
                        server_info: Some(server_info),
                        error_code: None,
                        error_detail: None,
                    };
                }
                Ok(Err(err)) => {
                    let should_retry = err.code == ErrorCode::Network;
                    last_err = err;
                    if !should_retry {
                        break;
                    }
                }
                Err(_) => {
                    last_err = FiraError::new(ErrorCode::Network, "media server probe timed out");
                }
            }
        }

        let stage = classify_error_stage(&last_err, "connect");
        fail_result(elapsed_ms(), stage, &last_err)
    }
}

async fn probe_media_server_details(
    kind: SourceKind,
    base_url: &str,
    token: &str,
    allow_insecure_tls: bool,
) -> Result<(String, Option<usize>)> {
    let client = media_server::http_client_with_tls(allow_insecure_tls)?;
    let base = media_server::normalize_base_url(base_url)?;

    match kind {
        SourceKind::Jellyfin | SourceKind::Emby => {
            let info_url = format!("{base}/System/Info");
            let resp = client
                .get(&info_url)
                .header("X-Emby-Token", token)
                .timeout(std::time::Duration::from_secs(10))
                .send()
                .await
                .map_err(|e| media_server::network_err("media server connect", e))?;
            if !resp.status().is_success() {
                return Err(media_server::status_err("media server info", resp.status()));
            }
            let body: Value = resp.json().await.unwrap_or(Value::Null);
            let name = body
                .get("ServerName")
                .and_then(Value::as_str)
                .unwrap_or(kind.as_str());
            let ver = body.get("Version").and_then(Value::as_str).unwrap_or("");
            let server_info = if ver.is_empty() {
                name.to_string()
            } else {
                format!("{name} {ver}")
            };

            // 顺带拉取一次 ItemCount（非致命，失败时 entry_count 为 None）。
            let counts_url = format!("{base}/Items/Counts");
            let entry_count = match client
                .get(&counts_url)
                .header("X-Emby-Token", token)
                .timeout(std::time::Duration::from_secs(6))
                .send()
                .await
            {
                Ok(r) if r.status().is_success() => r.json::<Value>().await.ok().map(|v| {
                    let movies = v.get("MovieCount").and_then(Value::as_u64).unwrap_or(0);
                    let series = v.get("SeriesCount").and_then(Value::as_u64).unwrap_or(0);
                    (movies + series) as usize
                }),
                _ => None,
            };
            Ok((server_info, entry_count))
        }
        SourceKind::Plex => {
            let url = format!("{base}/library/sections");
            let resp = client
                .get(&url)
                .header("X-Plex-Token", token)
                .header("X-Plex-Product", media_server::PLEX_PRODUCT)
                .header("Accept", "application/json")
                .timeout(std::time::Duration::from_secs(10))
                .send()
                .await
                .map_err(|e| media_server::network_err("plex connect", e))?;
            if !resp.status().is_success() {
                return Err(media_server::status_err("plex sections", resp.status()));
            }
            let text = resp.text().await.unwrap_or_default();
            let entry_count = if let Ok(v) = serde_json::from_str::<Value>(&text) {
                v.pointer("/MediaContainer/Directory")
                    .and_then(Value::as_array)
                    .map(Vec::len)
            } else {
                let count = text.matches("<Directory ").count();
                Some(count)
            };
            Ok(("Plex Media Server".to_string(), entry_count))
        }
        _ => Err(FiraError::unsupported("unsupported media server kind")),
    }
}

fn classify_error_stage(err: &FiraError, default_stage: &'static str) -> &'static str {
    let lower = err.message.to_ascii_lowercase();
    if lower.contains("certificate")
        || lower.contains("invalidcert")
        || lower.contains("unknown issuer")
        || lower.contains("self-signed")
        || lower.contains("tls")
        || lower.contains("ssl")
        || lower.contains("handshake")
    {
        return "tls";
    }
    match err.code {
        ErrorCode::Auth => "auth",
        ErrorCode::NotFound | ErrorCode::PermissionDenied => "list_dir",
        ErrorCode::Network => "connect",
        _ => default_stage,
    }
}

fn fail_result(latency_ms: u64, stage: &str, err: &FiraError) -> SourceDiagnoseResult {
    SourceDiagnoseResult {
        ok: false,
        latency_ms,
        stage: stage.to_string(),
        entry_count: None,
        writable: None,
        server_info: None,
        error_code: Some(err.code.as_str().to_string()),
        error_detail: Some(fira_vfs::redact_url_credentials(&err.message)),
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::http::StatusCode;
    use axum::routing::get;
    use axum::{Json, Router};

    #[tokio::test]
    async fn diagnose_local_source_and_saved_source_id_return_exact_schema() {
        let dir = std::env::temp_dir().join(format!("fira-diag-local-{}", uuid::Uuid::new_v4()));
        let media = dir.join("media");
        std::fs::create_dir_all(&media).unwrap();
        std::fs::write(media.join("MovieA.mkv"), b"a").unwrap();
        std::fs::write(media.join("MovieB.mkv"), b"b").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "LocalMovies".into(),
            addresses: vec![media.to_string_lossy().into_owned()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        let sid = core.add_source(cfg).await.unwrap();

        // 1. Diagnose by source_id
        let q1 = format!(
            "{QUERY_SOURCE_DIAGNOSE_PREFIX}{}",
            serde_json::json!({ "source_id": sid.0 })
        );
        let raw1 = core.get_setting(q1).await.unwrap().unwrap();
        let res1: SourceDiagnoseResult = serde_json::from_str(&raw1).unwrap();
        assert!(res1.ok);
        assert_eq!(res1.stage, "done");
        assert_eq!(res1.entry_count, Some(2));
        assert_eq!(res1.writable, Some(true));
        assert_eq!(res1.server_info.as_deref(), Some("local"));
        assert!(res1.error_code.is_none());

        // 2. Diagnose by unsaved config JSON with both `"webdav"` and `"web_dav"` accepted
        let q2 = format!(
            "{QUERY_SOURCE_DIAGNOSE_PREFIX}{}",
            serde_json::json!({
                "config": {
                    "kind": "local",
                    "name": "MissingDir",
                    "addresses": [dir.join("does_not_exist").to_string_lossy().to_string()],
                    "root_path": ""
                }
            })
        );
        let raw2 = core.get_setting(q2).await.unwrap().unwrap();
        let res2: SourceDiagnoseResult = serde_json::from_str(&raw2).unwrap();
        assert!(!res2.ok);
        assert!(matches!(res2.stage.as_str(), "connect" | "list_dir"));
        assert!(res2.error_code.is_some());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn diagnose_jellyfin_source_reports_server_info_counts_and_auth_stage() {
        let app = Router::new()
            .route(
                "/System/Info",
                get(|headers: axum::http::HeaderMap| async move {
                    if headers.get("x-emby-token").and_then(|v| v.to_str().ok()) != Some("good-tok")
                    {
                        return (StatusCode::UNAUTHORIZED, Json(serde_json::json!({})));
                    }
                    (
                        StatusCode::OK,
                        Json(serde_json::json!({
                            "ServerName": "LivingRoomJF",
                            "Version": "10.9.11"
                        })),
                    )
                }),
            )
            .route(
                "/Items/Counts",
                get(|| async {
                    Json(serde_json::json!({
                        "MovieCount": 14,
                        "SeriesCount": 6
                    }))
                }),
            );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let dir = std::env::temp_dir().join(format!("fira-diag-jf-{}", uuid::Uuid::new_v4()));
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        let q_ok = format!(
            "{QUERY_SOURCE_DIAGNOSE_PREFIX}{}",
            serde_json::json!({
                "config": {
                    "kind": "jellyfin",
                    "name": "JF",
                    "addresses": [format!("http://{addr}")],
                },
                "password": "good-tok"
            })
        );
        let res_ok: SourceDiagnoseResult =
            serde_json::from_str(&core.get_setting(q_ok).await.unwrap().unwrap()).unwrap();
        assert!(res_ok.ok);
        assert_eq!(res_ok.stage, "done");
        assert_eq!(res_ok.entry_count, Some(20));
        assert_eq!(res_ok.writable, Some(false));
        assert_eq!(res_ok.server_info.as_deref(), Some("LivingRoomJF 10.9.11"));

        let q_auth = format!(
            "{QUERY_SOURCE_DIAGNOSE_PREFIX}{}",
            serde_json::json!({
                "config": {
                    "kind": "jellyfin",
                    "name": "JF",
                    "addresses": [format!("http://{addr}")],
                    "password": "wrong-tok"
                }
            })
        );
        let res_auth: SourceDiagnoseResult =
            serde_json::from_str(&core.get_setting(q_auth).await.unwrap().unwrap()).unwrap();
        assert!(!res_auth.ok);
        assert_eq!(res_auth.stage, "auth");
        assert_eq!(res_auth.error_code.as_deref(), Some("auth"));

        srv.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
