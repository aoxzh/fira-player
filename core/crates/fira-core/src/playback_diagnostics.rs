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
