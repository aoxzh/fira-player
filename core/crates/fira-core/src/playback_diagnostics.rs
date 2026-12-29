// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Live loopback stream proxy diagnostics and token lifecycle RPCs (C1).
//!
//! Exposed over the zero-FRB `get_setting` / `set_setting` channels:
//! - `__fira_query__:playback:proxy_stats:<optional_stream_uri>` -> JSON [`ProxyDiagnosticsSnapshot`]
//! - `__fira_cmd__:playback:release_token` (value = stream proxy URL or token) -> releases the token

use crate::stream_proxy::ProxyDiagnosticsSnapshot;
use crate::FiraCore;
use fira_types::{FiraError, Result};

/// Zero-FRB `get_setting` query prefix returning live [`ProxyDiagnosticsSnapshot`] JSON.
pub const QUERY_PLAYBACK_PROXY_STATS_PREFIX: &str = "__fira_query__:playback:proxy_stats:";

/// Zero-FRB `set_setting` command releasing a loopback proxy stream URL / token on player stop.
pub const CMD_PLAYBACK_RELEASE_TOKEN: &str = "__fira_cmd__:playback:release_token";

/// Zero-FRB `set_setting` command explicitly stopping an active playback / Jellyfin transcode session (`{"uri": "...", "position_ms"?: u64}`).
pub const CMD_PLAYBACK_STOP_SESSION: &str = "__fira_cmd__:playback:stop_session";

impl FiraCore {
    /// Returns a live diagnostics snapshot from the internal loopback HTTP Range proxy.
    pub fn proxy_diagnostics_snapshot(&self, uri: Option<&str>) -> ProxyDiagnosticsSnapshot {
        let trimmed = uri.map(str::trim).filter(|s| !s.is_empty());
        self.proxy.diagnostics_snapshot(trimmed)
    }

    /// Explicitly releases a loopback proxy stream URL (or token) to reclaim VFS/ISO handles on stop.
    pub fn release_proxy_stream_url(&self, uri: &str) -> bool {
        let released = self.proxy.release_stream_url(uri);
        self.spawn_stop_transcode_session_for_uri(uri, None);
        released
    }

    pub(crate) fn try_handle_proxy_diagnostics_query(&self, key: &str) -> Result<Option<String>> {
        let Some(arg) = key.strip_prefix(QUERY_PLAYBACK_PROXY_STATS_PREFIX) else {
            return Ok(None);
        };
        let uri = (!arg.trim().is_empty()).then_some(arg.trim());
        let snap = self.proxy_diagnostics_snapshot(uri);
        let json = serde_json::to_string(&snap)
            .map_err(|e| FiraError::internal(format!("encode proxy diagnostics snapshot: {e}")))?;
        Ok(Some(json))
    }

    pub(crate) fn try_handle_playback_maintenance_cmd(
        &self,
        key: &str,
        value: &str,
    ) -> Result<bool> {
        if key == CMD_PLAYBACK_RELEASE_TOKEN {
            let _ = self.release_proxy_stream_url(value);
            return Ok(true);
        }
        if key == CMD_PLAYBACK_STOP_SESSION {
            let trimmed = value.trim();
            let (uri, position_ms) = if trimmed.starts_with('{') {
                let parsed: serde_json::Value = serde_json::from_str(trimmed).map_err(|e| {
                    FiraError::invalid(format!("invalid playback stop_session json: {e}"))
                })?;
                let u = parsed
                    .get("uri")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let pos = parsed.get("position_ms").and_then(|v| v.as_u64());
                (u, pos)
            } else {
                (trimmed.to_string(), None)
            };
            if !uri.is_empty() {
                let _ = self.proxy.release_stream_url(&uri);
                self.spawn_stop_transcode_session_for_uri(&uri, position_ms);
            }
            return Ok(true);
        }
        Ok(false)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use fira_vfs::failover::FailoverVfs;
    use fira_vfs::{LocalVfs, Vfs, VfsPath};
    use std::sync::Arc;

    #[tokio::test]
    async fn proxy_stats_query_and_release_cmd_work_over_zero_frb_setting_channel() {
        let dir =
            std::env::temp_dir().join(format!("fira-proxy-diag-test-{}", uuid::Uuid::new_v4()));
        let bad = dir.join("missing");
        let good = dir.join("good");
        std::fs::create_dir_all(&good).unwrap();
        std::fs::write(good.join("clip.mkv"), b"0123456789ABCDEF").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let failover: Arc<dyn Vfs> = Arc::new(
            FailoverVfs::new(vec![
                Arc::new(LocalVfs::new(&bad).unwrap()) as Arc<dyn Vfs>,
                Arc::new(LocalVfs::new(&good).unwrap()) as Arc<dyn Vfs>,
            ])
            .unwrap(),
        );
        // Trigger failover onto backend index 1.
        let uri = core
            .proxy
            .register_video(failover, VfsPath::parse("clip.mkv").unwrap(), None)
            .await
            .unwrap();

        let client = reqwest::Client::new();
        let _ = client
            .get(&uri)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();
        let _ = client
            .get(&uri)
            .send()
            .await
            .unwrap()
            .bytes()
            .await
            .unwrap();

        let raw = core
            .get_setting(format!("{QUERY_PLAYBACK_PROXY_STATS_PREFIX}{uri}"))
            .await
            .unwrap()
            .unwrap();
        let snap: ProxyDiagnosticsSnapshot = serde_json::from_str(&raw).unwrap();
        assert_eq!(snap.active_tokens, 1);
        assert_eq!(snap.stream_backing.as_deref(), Some("vfs"));
        assert_eq!(snap.failover_index, Some(1));
        assert_eq!(snap.cache_misses, 1);
        assert_eq!(snap.cache_hits, 1);
        assert_eq!(snap.cache_hit_rate_pct, 50.0);
        assert_eq!(snap.bytes_served, 32);

        // Release token via zero-FRB command channel.
        core.set_setting(CMD_PLAYBACK_RELEASE_TOKEN.to_string(), uri.clone())
            .await
            .unwrap();
        let raw_after = core
            .get_setting(format!("{QUERY_PLAYBACK_PROXY_STATS_PREFIX}{uri}"))
            .await
            .unwrap()
            .unwrap();
        let snap_after: ProxyDiagnosticsSnapshot = serde_json::from_str(&raw_after).unwrap();
        assert_eq!(snap_after.active_tokens, 0);
        assert_eq!(snap_after.stream_backing, None);

        let _ = std::fs::remove_dir_all(&dir);
    }
}
