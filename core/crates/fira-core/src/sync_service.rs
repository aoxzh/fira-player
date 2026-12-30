// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Sync, LAN sync, and LAN push service facade on [`FiraCore`].

use crate::rpc_registry::{SyncCommand, SyncQuery};
use crate::{lan_push, sync_engine, FiraCore};
use fira_types::Result;

impl FiraCore {
    /// Dispatch a typed [`SyncQuery`] to the underlying sync / LAN sync / LAN push subsystems.
    pub(crate) async fn execute_sync_query(&self, query: SyncQuery) -> Result<Option<String>> {
        match query {
            SyncQuery::PendingStats => {
                self.handle_sync_query(sync_engine::QUERY_SYNC_PENDING_STATS)
                    .await
            }
            SyncQuery::LanSync { raw_key } => self.try_handle_lan_sync_query(&raw_key).await,
            SyncQuery::LanPushPoll => self.handle_lan_push_query(lan_push::QUERY_LAN_PUSH_POLL),
        }
    }

    /// Dispatch a typed [`SyncCommand`] to the underlying sync / LAN sync / LAN push subsystems.
    pub(crate) async fn execute_sync_command(&self, command: SyncCommand) -> Result<()> {
        match command {
            SyncCommand::Sync { key, payload } => self.handle_sync_cmd(&key, &payload).await,
            SyncCommand::LanSync { key, payload } => self.handle_lan_sync_cmd(&key, &payload).await,
            SyncCommand::LanPush { key, payload } => self.handle_lan_push_cmd(&key, &payload).await,
        }
    }
}
