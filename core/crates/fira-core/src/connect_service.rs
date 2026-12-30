// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Connect remote playback service facade on [`FiraCore`].

use crate::FiraCore;
use fira_types::Result;

impl FiraCore {
    /// Dispatch a Connect domain RPC command (`__fira_cmd__:connect:*`) to [`crate::connect`].
    pub(crate) async fn execute_connect_command(&self, key: &str, payload: &str) -> Result<()> {
        self.handle_connect_cmd(key, payload).await
    }
}
