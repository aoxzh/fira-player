//! 基于 HTTP 的无 NAS 多设备同步通道（阶段 D1，对接 `lekis-node` 的 `/api/sync/v1/*`）。
//!
//! 协议约定：
//! - `POST <base>/api/sync/v1/push`：`{ "device_id": "...", "ops": [SyncOp...] }`
//! - `POST <base>/api/sync/v1/pull`：`{ "device_id": "...", "since": [["dev", Hlc], ...] }`
//!   返回 `{ "ops": [SyncOp...] }`
//! - 鉴权：携带 `Authorization: Bearer <token>` 请求头（与 `lekis-node` 的 `LEKIS_API_TOKEN` 一致）。

use crate::{Hlc, SyncChannel, SyncOp};
use async_trait::async_trait;
use fira_types::{ErrorCode, FiraError, Result};
use serde::{Deserialize, Serialize};
use std::time::Duration;

/// 推送请求体。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HttpPushRequest {
    /// 发送方设备 ID。
    pub device_id: String,
    /// 本次追加的操作列表。
    pub ops: Vec<SyncOp>,
}

/// 推送响应体。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HttpPushResponse {
    /// 服务端接收写入的操作条数。
    pub accepted: usize,
}

/// 拉取请求体。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HttpPullRequest {
    /// 拉取方设备 ID（服务端会跳过该设备自己推送的操作）。
    pub device_id: String,
    /// 按远端设备记录的游标 `(device_id, last_hlc)`。
    pub since: Vec<(String, Hlc)>,
}

/// 拉取响应体。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HttpPullResponse {
    /// 增量操作列表（按 HLC 升序）。
    pub ops: Vec<SyncOp>,
}

/// 对接 `lekis-node` `/api/sync/v1/*` 的 HTTP 同步通道。
#[derive(Clone)]
pub struct HttpSyncChannel {
    channel_name: String,
    base_url: String,
    token: String,
    device_id: String,
    client: reqwest::Client,
}

impl std::fmt::Debug for HttpSyncChannel {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("HttpSyncChannel")
            .field("channel_name", &self.channel_name)
            .field("base_url", &self.base_url)
            .field("token", &if self.token.is_empty() { "" } else { "[REDACTED]" })
            .field("device_id", &self.device_id)
            .finish_non_exhaustive()
    }
}

impl HttpSyncChannel {
    /// 创建 HTTP 同步通道（`base_url` 如 `https://node.example.com` 或 `http://192.168.1.10:4533`）。
    pub fn new(
        base_url: impl Into<String>,
        token: impl Into<String>,
        device_id: impl Into<String>,
    ) -> Result<Self> {
        let base_url = base_url.into().trim().trim_end_matches('/').to_string();
        if !base_url.starts_with("http://") && !base_url.starts_with("https://") {
            return Err(FiraError::invalid(
                "sync server URL must start with http:// or https://",
            ));
        }
        let device_id = device_id.into();
        if device_id.trim().is_empty() {
            return Err(FiraError::invalid("sync device_id must not be empty"));
        }
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(30))
            .build()
            .map_err(|e| FiraError::internal(format!("build sync http client: {e}")))?;
        let channel_name = format!("http:{base_url}");
        Ok(Self {
            channel_name,
            base_url,
            token: token.into(),
            device_id,
            client,
        })
    }

    fn map_status(status: reqwest::StatusCode, action: &str) -> FiraError {
        let code = match status.as_u16() {
            401 | 403 => ErrorCode::Auth,
            404 => ErrorCode::NotFound,
            429 => ErrorCode::RateLimited,
            400 | 422 => ErrorCode::InvalidArgument,
            _ => ErrorCode::Network,
        };
        FiraError::new(
            code,
            format!("sync {action} failed with HTTP {}", status.as_u16()),
        )
    }
}

#[async_trait]
impl SyncChannel for HttpSyncChannel {
    fn name(&self) -> &str {
        &self.channel_name
    }

    async fn push(&self, ops: &[SyncOp]) -> Result<()> {
        if ops.is_empty() {
            return Ok(());
        }
        let url = format!("{}/api/sync/v1/push", self.base_url);
        let body = HttpPushRequest {
            device_id: self.device_id.clone(),
            ops: ops.to_vec(),
        };
        let mut req = self.client.post(&url).json(&body);
        if !self.token.is_empty() {
            req = req.bearer_auth(&self.token);
        }
        let resp = req
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("sync push error: {}", e.without_url()),
                )
            })?;
        if !resp.status().is_success() {
            return Err(Self::map_status(resp.status(), "push"));
        }
        Ok(())
    }

    async fn pull(&self, since: &[(String, Hlc)]) -> Result<Vec<SyncOp>> {
        let url = format!("{}/api/sync/v1/pull", self.base_url);
        let body = HttpPullRequest {
            device_id: self.device_id.clone(),
            since: since.to_vec(),
        };
        let mut req = self.client.post(&url).json(&body);
        if !self.token.is_empty() {
            req = req.bearer_auth(&self.token);
        }
        let resp = req
            .send()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Network,
                    format!("sync pull error: {}", e.without_url()),
                )
            })?;
        if !resp.status().is_success() {
            return Err(Self::map_status(resp.status(), "pull"));
        }
        let payload: HttpPullResponse = resp
            .json()
            .await
            .map_err(|e| {
                FiraError::new(
                    ErrorCode::Decode,
                    format!("sync pull decode: {}", e.without_url()),
                )
            })?;
        Ok(payload.ops)
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn debug_impl_redacts_bearer_token() {
        let ch = HttpSyncChannel::new("https://node.example.invalid", "super-secret-token", "dev1")
            .expect("channel");
        let rendered = format!("{ch:?}");
        assert!(!rendered.contains("super-secret-token"));
        assert!(rendered.contains("[REDACTED]"));
    }
}
