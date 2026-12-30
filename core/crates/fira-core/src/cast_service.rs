// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Cast domain service facade on [`FiraCore`].

use crate::FiraCore;
use fira_types::Result;

impl FiraCore {
    /// Dispatch a cast domain RPC query (`status`, `direct`, `probe_dlna`) to [`crate::cast`].
    pub(crate) async fn execute_cast_query(&self, raw_key: &str) -> Result<Option<String>> {
        self.try_handle_cast_direct_query(raw_key).await
    }
}
