// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Clean-room watch-progress scrobbler & two-way history sync engine (`SCB-01`).
//!
//! Supports:
//! - **Trakt.tv API v2** (`TraktClient`): OAuth2 Device Code flow, `/scrobble/{start|pause|stop}`,
//!   and `/sync/history` pull/push.
//! - **Bangumi.tv API v0** (`BangumiScrobblerClient`): Bearer PAT auth,
//!   episode collection PUT (`subject_id` / `episode_id`), and
//!   watching anime collections GET (`subject_type=2&type=3`).
//! - **Simkl API** (`SimklClient`): `/scrobble/{start|pause|stop}` and `/sync/history`.
//!
//! All tokens and client secrets are redacted in `Debug` implementations and never logged.

use crate::bangumi::{BANGUMI_USER_AGENT, DEFAULT_BANGUMI_API_BASE};
use crate::circuit::CircuitBreaker;
use async_trait::async_trait;
use fira_types::{ErrorCode, FiraError, Result};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::fmt;
use std::sync::Arc;
use std::time::Duration;

/// Default Trakt.tv API v2 base URL.
pub const DEFAULT_TRAKT_API_BASE: &str = "https://api.trakt.tv";
/// Default Simkl API base URL.
pub const DEFAULT_SIMKL_API_BASE: &str = "https://api.simkl.com";
/// Default progress percentage threshold at which `Stop` marks an item watched.
pub const DEFAULT_SCROBBLE_WATCHED_THRESHOLD: f32 = 80.0;

/// Cross-provider media identifiers used for scrobbling and watched history sync.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ScrobbleMediaIds {
    /// TMDB movie or TV show ID.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tmdb_id: Option<u64>,
    /// IMDb ID (e.g. `"tt0816692"`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub imdb_id: Option<String>,
    /// Bangumi subject ID.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bangumi_id: Option<u64>,
    /// Bangumi episode ID (used for Bangumi v0 episode collection updates).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bangumi_episode_id: Option<u64>,
    /// TheTVDB ID.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tvdb_id: Option<u64>,
    /// MyAnimeList ID (used by Simkl anime scrobble & history sync).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mal_id: Option<u64>,
    /// AniList ID (used by Simkl anime scrobble & history sync).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub anilist_id: Option<u64>,
    /// Simkl native ID.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub simkl_id: Option<u64>,
    /// Whether this item is anime (routes Simkl history & scrobble payloads accurately).
    #[serde(default)]
    pub is_anime: bool,
    /// Media title (movie or series title).
    pub title: String,
    /// Optional release / first-air year.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub year: Option<i32>,
    /// Optional season number (1-indexed for TV episodes).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub season: Option<u32>,
    /// Optional episode number (1-indexed for TV episodes).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub episode: Option<u32>,
}

impl ScrobbleMediaIds {
    /// Returns `true` if this media descriptor refers to a TV/anime episode rather than a movie.
    pub fn is_episode(&self) -> bool {
        self.season.is_some() || self.episode.is_some() || self.bangumi_episode_id.is_some()
    }
}

/// Playback lifecycle event reported to a scrobbler provider.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ScrobbleAction {
    /// Playback started or resumed.
    Start,
    /// Playback paused.
    Pause,
    /// Playback stopped or finished.
    Stop,
}

impl ScrobbleAction {
    /// REST path segment (`"start"`, `"pause"`, `"stop"`).
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Start => "start",
            Self::Pause => "pause",
            Self::Stop => "stop",
        }
    }
}

/// Standardized outcome returned by [`ScrobblerProvider::scrobble`].
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ScrobbleOutcome {
    /// Provider name (`"trakt"`, `"bangumi"`, `"simkl"`).
    pub provider: String,
    /// Action reported.
    pub action: ScrobbleAction,
    /// Clamped progress percentage (`0.0..=100.0`).
    pub progress_percent: f32,
    /// Whether the provider marked the movie/episode as watched/scrobbled.
    pub marked_watched: bool,
    /// Optional provider-assigned scrobble or record ID.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub remote_id: Option<String>,
}

/// Single watched history entry pulled from or pushed to a scrobbler provider.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchedHistoryEntry {
    /// Provider name (`"trakt"`, `"bangumi"`, `"simkl"`).
    pub provider: String,
    /// Media identifiers.
    pub ids: ScrobbleMediaIds,
    /// ISO-8601 UTC watched timestamp (e.g. `"2026-12-23T12:00:00Z"`).
    pub watched_at: String,
}

/// Single paused playback resume entry returned by Trakt `GET /sync/playback`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TraktPlaybackItem {
    /// Provider-assigned playback record ID (used for `DELETE /sync/playback/{id}`).
    pub id: u64,
    /// Clamped playback progress percentage (`0.0..=100.0`).
    pub progress: f32,
    /// ISO-8601 UTC timestamp when playback was paused (`paused_at`).
    pub paused_at: String,
    /// Media identifiers (movie or show + episode).
    pub ids: ScrobbleMediaIds,
}

/// Unified asynchronous watch-sync & scrobbler provider contract.
#[async_trait]
pub trait ScrobblerProvider: Send + Sync {
    /// Stable lowercase provider identifier (`"trakt"`, `"bangumi"`, `"simkl"`).
    fn provider_name(&self) -> &'static str;

    /// Report playback progress (`Start`, `Pause`, or `Stop`).
    async fn scrobble(
        &self,
        action: ScrobbleAction,
        media: &ScrobbleMediaIds,
        progress_percent: f32,
    ) -> Result<ScrobbleOutcome>;

    /// Pull recent watched history entries from the remote account.
    async fn pull_watched_history(&self, limit: u32) -> Result<Vec<WatchedHistoryEntry>>;

    /// Push local watched history entries to the remote account, returning count accepted.
    async fn push_watched_history(&self, entries: &[WatchedHistoryEntry]) -> Result<u64>;
}

// ============================================================================
// Trakt.tv API v2
// ============================================================================

/// Response returned by `POST /oauth/device/code`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TraktDeviceCode {
    /// Secret polling code (not shown to user).
    pub device_code: String,
    /// Short code displayed to the user for manual entry.
    pub user_code: String,
    /// Verification page URL (e.g. `https://trakt.tv/activate`).
    pub verification_url: String,
    /// Expiration window in seconds.
    pub expires_in: u64,
    /// Minimum polling interval in seconds.
    pub interval: u64,
}

/// OAuth2 token payload returned once the user approves a Trakt device code.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TraktTokenResponse {
    /// Bearer access token.
    pub access_token: String,
    /// Token type (`"bearer"`).
    pub token_type: String,
    /// Lifetime in seconds.
    pub expires_in: u64,
    /// Refresh token.
    pub refresh_token: String,
    /// Granted OAuth scope.
    #[serde(default)]
    pub scope: String,
    /// Unix timestamp (seconds) when token was issued.
    #[serde(default)]
    pub created_at: u64,
}

impl fmt::Debug for TraktTokenResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TraktTokenResponse")
            .field("access_token", &"[REDACTED]")
            .field("token_type", &self.token_type)
            .field("expires_in", &self.expires_in)
            .field("refresh_token", &"[REDACTED]")
            .field("scope", &self.scope)
            .field("created_at", &self.created_at)
            .finish()
    }
}

/// Outcome of polling `POST /oauth/device/token`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TraktDevicePollResult {
    /// User has not completed activation yet (HTTP 400).
    Pending,
    /// Polling too quickly; back off (HTTP 429).
    SlowDown,
    /// User authorized the device; tokens issued (HTTP 200).
    Authorized(TraktTokenResponse),
    /// Device code expired or unknown (HTTP 404 / 410).
    Expired,
    /// User explicitly denied the request (HTTP 418).
    Denied,
}

/// Trakt.tv API v2 scrobbler & history sync client.
#[derive(Clone)]
pub struct TraktClient {
    api_base: String,
    client_id: String,
    client_secret: Option<String>,
    access_token: Option<String>,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
}

impl fmt::Debug for TraktClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TraktClient")
            .field("api_base", &self.api_base)
            .field("client_id_present", &!self.client_id.is_empty())
            .field(
                "client_secret",
                &self.client_secret.as_ref().map(|_| "[REDACTED]"),
            )
            .field(
                "access_token",
                &self.access_token.as_ref().map(|_| "[REDACTED]"),
            )
            .finish()
    }
}

impl TraktClient {
    /// Create a Trakt.tv API v2 client pointing at `https://api.trakt.tv`.
    pub fn new(
        client_id: impl Into<String>,
        client_secret: Option<String>,
        access_token: Option<String>,
    ) -> Result<Self> {
        let client = build_http_client()?;
        Self::with_endpoint(
            DEFAULT_TRAKT_API_BASE,
            client_id,
            client_secret,
            access_token,
            client,
        )
    }

    /// Create a Trakt client with a custom endpoint (for proxies or local mock tests).
    pub fn with_endpoint(
        api_base: impl Into<String>,
        client_id: impl Into<String>,
        client_secret: Option<String>,
        access_token: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = validate_api_base(api_base.into(), "Trakt")?;
        let cid = client_id.into().trim().to_string();
        if cid.is_empty() {
            return Err(FiraError::invalid("Trakt client_id must not be empty"));
        }
        Ok(Self {
            api_base: base,
            client_id: cid,
            client_secret: clean_opt(client_secret),
            access_token: clean_opt(access_token),
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("trakt")),
        })
    }

    /// Start the OAuth2 Device Code flow (`POST /oauth/device/code`).
    pub async fn request_device_code(&self) -> Result<TraktDeviceCode> {
        self.check_circuit()?;
        let url = format!("{}/oauth/device/code", self.api_base);
        let resp = self
            .client
            .post(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .json(&json!({ "client_id": self.client_id }))
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt device code request", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt device code"));
        }
        let code: TraktDeviceCode = resp.json().await.map_err(|e| {
            FiraError::new(ErrorCode::Decode, format!("Trakt device code JSON: {e}"))
        })?;
        self.breaker.record_success();
        Ok(code)
    }

    /// Poll for OAuth2 device authorization (`POST /oauth/device/token`).
    pub async fn poll_device_token(&self, device_code: &str) -> Result<TraktDevicePollResult> {
        let code = device_code.trim();
        if code.is_empty() {
            return Err(FiraError::invalid("Trakt device_code must not be empty"));
        }
        let secret = self.client_secret.as_deref().ok_or_else(|| {
            FiraError::new(
                ErrorCode::Auth,
                "Trakt client_secret is required to poll device token",
            )
        })?;

        let url = format!("{}/oauth/device/token", self.api_base);
        let resp = self
            .client
            .post(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .json(&json!({
                "code": code,
                "client_id": self.client_id,
                "client_secret": secret,
            }))
            .send()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Network, format!("Trakt token poll: {e}")))?;

        match resp.status().as_u16() {
            200 => {
                let token: TraktTokenResponse = resp.json().await.map_err(|e| {
                    FiraError::new(ErrorCode::Decode, format!("Trakt token JSON: {e}"))
                })?;
                Ok(TraktDevicePollResult::Authorized(token))
            }
            400 => Ok(TraktDevicePollResult::Pending),
            404 | 410 => Ok(TraktDevicePollResult::Expired),
            418 => Ok(TraktDevicePollResult::Denied),
            429 => Ok(TraktDevicePollResult::SlowDown),
            other => Err(FiraError::new(
                ErrorCode::Network,
                format!("Trakt device poll failed with HTTP {other}"),
            )),
        }
    }

    /// Refresh an expired Trakt OAuth2 access token using `POST /oauth/token` (`grant_type=refresh_token`).
    pub async fn refresh_access_token(&self, refresh_token: &str) -> Result<TraktTokenResponse> {
        let rt = refresh_token.trim();
        if rt.is_empty() {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "Trakt refresh_token must not be empty",
            ));
        }
        let secret = self.client_secret.as_deref().ok_or_else(|| {
            FiraError::new(
                ErrorCode::Auth,
                "Trakt client_secret is required to refresh access token",
            )
        })?;
        self.check_circuit()?;
        let url = format!("{}/oauth/token", self.api_base);
        let resp = self
            .client
            .post(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .json(&json!({
                "refresh_token": rt,
                "client_id": self.client_id,
                "client_secret": secret,
                "redirect_uri": "urn:ietf:wg:oauth:2.0:oob",
                "grant_type": "refresh_token",
            }))
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt token refresh", e))?;
        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt token refresh"));
        }
        let token: TraktTokenResponse = resp.json().await.map_err(|e| {
            FiraError::new(ErrorCode::Decode, format!("Trakt refresh token JSON: {e}"))
        })?;
        self.breaker.record_success();
        Ok(token)
    }

    /// Clone this client with an updated OAuth2 bearer access token.
    pub fn with_access_token(&self, access_token: impl Into<String>) -> Self {
        let mut next = self.clone();
        next.access_token = clean_opt(Some(access_token.into()));
        next
    }

    /// Pull paused playback resume positions from Trakt (`GET /sync/playback`).
    pub async fn pull_playback_progress(
        &self,
        limit: Option<u32>,
    ) -> Result<Vec<TraktPlaybackItem>> {
        self.check_circuit()?;
        let token = self.require_token()?;
        let url = match limit {
            Some(lim) if lim > 0 => {
                let capped = lim.clamp(1, 200);
                format!("{}/sync/playback?limit={capped}", self.api_base)
            }
            _ => format!("{}/sync/playback", self.api_base),
        };

        let resp = self
            .client
            .get(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt playback pull", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt playback pull"));
        }
        let raw: Vec<Value> = resp
            .json()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Decode, format!("Trakt playback JSON: {e}")))?;
        self.breaker.record_success();

        let mut out = Vec::with_capacity(raw.len());
        for item in raw {
            let Some(id) = item.get("id").and_then(Value::as_u64) else {
                continue;
            };
            let progress = item
                .get("progress")
                .and_then(Value::as_f64)
                .map(|p| clamp_progress(p as f32))
                .unwrap_or(0.0);
            let paused_at = item
                .get("paused_at")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let kind = item.get("type").and_then(Value::as_str).unwrap_or("");
            if kind == "movie" {
                if let Some(movie) = item.get("movie") {
                    out.push(TraktPlaybackItem {
                        id,
                        progress,
                        paused_at,
                        ids: parse_trakt_object_ids(movie, None),
                    });
                }
            } else if kind == "episode" {
                if let Some(show) = item.get("show") {
                    let ep = item.get("episode");
                    out.push(TraktPlaybackItem {
                        id,
                        progress,
                        paused_at,
                        ids: parse_trakt_object_ids(show, ep),
                    });
                }
            }
        }
        Ok(out)
    }

    /// Remove a paused playback resume entry on Trakt (`DELETE /sync/playback/{id}`).
    pub async fn delete_playback_progress(&self, playback_id: u64) -> Result<()> {
        if playback_id == 0 {
            return Err(FiraError::invalid("Trakt playback_id must be positive"));
        }
        self.check_circuit()?;
        let token = self.require_token()?;
        let url = format!("{}/sync/playback/{playback_id}", self.api_base);

        let resp = self
            .client
            .delete(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt playback delete", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt playback delete"));
        }
        self.breaker.record_success();
        Ok(())
    }

    fn require_token(&self) -> Result<&str> {
        self.access_token.as_deref().ok_or_else(|| {
            FiraError::new(
                ErrorCode::Auth,
                "Trakt OAuth access_token is not configured",
            )
        })
    }

    fn check_circuit(&self) -> Result<()> {
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Trakt scrobbler circuit breaker is open",
            ));
        }
        Ok(())
    }

    fn record_network_err(&self, ctx: &str, err: reqwest::Error) -> FiraError {
        self.breaker.record_failure();
        FiraError::new(ErrorCode::Network, format!("{ctx} failed: {err}"))
    }

    fn map_http_status(&self, status: reqwest::StatusCode, ctx: &str) -> FiraError {
        if status.is_server_error() || status.as_u16() == 429 {
            self.breaker.record_failure();
        }
        map_status_code(status, ctx)
    }
}

#[async_trait]
impl ScrobblerProvider for TraktClient {
    fn provider_name(&self) -> &'static str {
        "trakt"
    }

    async fn scrobble(
        &self,
        action: ScrobbleAction,
        media: &ScrobbleMediaIds,
        progress_percent: f32,
    ) -> Result<ScrobbleOutcome> {
        self.check_circuit()?;
        let token = self.require_token()?;
        let progress = clamp_progress(progress_percent);
        let payload = build_trakt_scrobble_body(media, progress);

        let url = format!("{}/scrobble/{}", self.api_base, action.as_str());
        let resp = self
            .client
            .post(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .bearer_auth(token)
            .json(&payload)
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt scrobble", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt scrobble"));
        }
        let body: Value = resp.json().await.unwrap_or_else(|_| json!({}));
        self.breaker.record_success();

        let resp_action = body.get("action").and_then(Value::as_str).unwrap_or("");
        let marked_watched = resp_action == "scrobble"
            || (action == ScrobbleAction::Stop && progress >= DEFAULT_SCROBBLE_WATCHED_THRESHOLD);
        let remote_id = body.get("id").and_then(|v| {
            v.as_u64()
                .map(|n| n.to_string())
                .or_else(|| v.as_str().map(str::to_string))
        });

        Ok(ScrobbleOutcome {
            provider: "trakt".to_string(),
            action,
            progress_percent: progress,
            marked_watched,
            remote_id,
        })
    }

    async fn pull_watched_history(&self, limit: u32) -> Result<Vec<WatchedHistoryEntry>> {
        self.check_circuit()?;
        let token = self.require_token()?;
        let capped = limit.clamp(1, 200);
        let url = format!("{}/sync/history?limit={capped}", self.api_base);

        let resp = self
            .client
            .get(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt history pull", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt history pull"));
        }
        let raw: Vec<Value> = resp
            .json()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Decode, format!("Trakt history JSON: {e}")))?;
        self.breaker.record_success();

        let mut out = Vec::with_capacity(raw.len());
        for item in raw {
            let watched_at = item
                .get("watched_at")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let kind = item.get("type").and_then(Value::as_str).unwrap_or("");
            if kind == "movie" {
                if let Some(movie) = item.get("movie") {
                    out.push(WatchedHistoryEntry {
                        provider: "trakt".to_string(),
                        ids: parse_trakt_object_ids(movie, None),
                        watched_at,
                    });
                }
            } else if kind == "episode" {
                if let Some(show) = item.get("show") {
                    let ep = item.get("episode");
                    out.push(WatchedHistoryEntry {
                        provider: "trakt".to_string(),
                        ids: parse_trakt_object_ids(show, ep),
                        watched_at,
                    });
                }
            }
        }
        Ok(out)
    }

    async fn push_watched_history(&self, entries: &[WatchedHistoryEntry]) -> Result<u64> {
        if entries.is_empty() {
            return Ok(0);
        }
        self.check_circuit()?;
        let token = self.require_token()?;
        let payload = build_trakt_history_push_body(entries);
        let url = format!("{}/sync/history", self.api_base);

        let resp = self
            .client
            .post(&url)
            .header("trakt-api-version", "2")
            .header("trakt-api-key", &self.client_id)
            .bearer_auth(token)
            .json(&payload)
            .send()
            .await
            .map_err(|e| self.record_network_err("Trakt history push", e))?;

        let status = resp.status();
        if !status.is_success() {
            return Err(self.map_http_status(status, "Trakt history push"));
        }
        let body: Value = resp.json().await.unwrap_or_else(|_| json!({}));
        self.breaker.record_success();

        let added = body.get("added");
        let movies = added
            .and_then(|a| a.get("movies"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let episodes = added
            .and_then(|a| a.get("episodes"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        Ok(movies + episodes)
    }
}

fn build_trakt_ids(ids: &ScrobbleMediaIds) -> Value {
    let mut map = serde_json::Map::new();
    if let Some(tmdb) = ids.tmdb_id {
        map.insert("tmdb".into(), json!(tmdb));
    }
    if let Some(imdb) = ids.imdb_id.as_deref().filter(|s| !s.trim().is_empty()) {
        map.insert("imdb".into(), json!(imdb.trim()));
    }
    if let Some(tvdb) = ids.tvdb_id {
        map.insert("tvdb".into(), json!(tvdb));
    }
    Value::Object(map)
}

fn build_trakt_scrobble_body(media: &ScrobbleMediaIds, progress: f32) -> Value {
    let ids = build_trakt_ids(media);
    if media.is_episode() {
        json!({
            "show": {
                "title": media.title,
                "year": media.year,
                "ids": ids,
            },
            "episode": {
                "season": media.season.unwrap_or(1),
                "number": media.episode.unwrap_or(1),
            },
            "progress": progress,
        })
    } else {
        json!({
            "movie": {
                "title": media.title,
                "year": media.year,
                "ids": ids,
            },
            "progress": progress,
        })
    }
}

fn build_trakt_history_push_body(entries: &[WatchedHistoryEntry]) -> Value {
    let mut movies = Vec::new();
    let mut shows = Vec::new();
    for entry in entries {
        let ids = build_trakt_ids(&entry.ids);
        if entry.ids.is_episode() {
            shows.push(json!({
                "title": entry.ids.title,
                "year": entry.ids.year,
                "ids": ids,
                "seasons": [{
                    "number": entry.ids.season.unwrap_or(1),
                    "episodes": [{
                        "number": entry.ids.episode.unwrap_or(1),
                        "watched_at": entry.watched_at,
                    }]
                }]
            }));
        } else {
            movies.push(json!({
                "title": entry.ids.title,
                "year": entry.ids.year,
                "ids": ids,
                "watched_at": entry.watched_at,
            }));
        }
    }
    json!({
        "movies": movies,
        "shows": shows,
    })
}

fn parse_trakt_object_ids(primary: &Value, episode: Option<&Value>) -> ScrobbleMediaIds {
    let ids = primary.get("ids");
    ScrobbleMediaIds {
        tmdb_id: ids.and_then(|i| i.get("tmdb")).and_then(Value::as_u64),
        imdb_id: ids
            .and_then(|i| i.get("imdb"))
            .and_then(Value::as_str)
            .map(str::to_string),
        bangumi_id: None,
        bangumi_episode_id: None,
        tvdb_id: ids.and_then(|i| i.get("tvdb")).and_then(Value::as_u64),
        mal_id: None,
        anilist_id: None,
        simkl_id: None,
        is_anime: false,
        title: primary
            .get("title")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
        year: primary
            .get("year")
            .and_then(Value::as_i64)
            .map(|y| y as i32),
        season: episode
            .and_then(|e| e.get("season"))
            .and_then(Value::as_u64)
            .map(|n| n as u32),
        episode: episode
            .and_then(|e| e.get("number"))
            .and_then(Value::as_u64)
            .map(|n| n as u32),
    }
}

// ============================================================================
// Bangumi.tv API v0 Scrobbler
// ============================================================================

/// Watching anime collection item returned by Bangumi API v0.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BangumiWatchingAnime {
    /// Bangumi subject ID.
    pub subject_id: u64,
    /// Original title.
    pub name: String,
    /// Chinese localized title (if available).
    #[serde(default)]
    pub name_cn: String,
    /// Current watched episode count.
    pub ep_status: u32,
    /// Total episodes (0 if ongoing/unknown).
    pub total_episodes: u32,
    /// Last updated ISO-8601 timestamp.
    #[serde(default)]
    pub updated_at: String,
}

/// Bangumi.tv API v0 watch progress scrobbler using Personal Access Token (`Bearer`).
#[derive(Clone)]
pub struct BangumiScrobblerClient {
    api_base: String,
    access_token: String,
    username: Option<String>,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
}

impl fmt::Debug for BangumiScrobblerClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BangumiScrobblerClient")
            .field("api_base", &self.api_base)
            .field("access_token", &"[REDACTED]")
            .field("username", &self.username)
            .finish()
    }
}

impl BangumiScrobblerClient {
    /// Create a Bangumi v0 scrobbler targeting `https://api.bgm.tv`.
    pub fn new(access_token: impl Into<String>, username: Option<String>) -> Result<Self> {
        let client = build_http_client()?;
        Self::with_endpoint(DEFAULT_BANGUMI_API_BASE, access_token, username, client)
    }

    /// Create a Bangumi v0 scrobbler with a custom endpoint (for proxies or local mock tests).
    pub fn with_endpoint(
        api_base: impl Into<String>,
        access_token: impl Into<String>,
        username: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = validate_api_base(api_base.into(), "Bangumi")?;
        let token = access_token.into().trim().to_string();
        if token.is_empty() {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "Bangumi Personal Access Token must not be empty",
            ));
        }
        Ok(Self {
            api_base: base,
            access_token: token,
            username: clean_opt(username),
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("bangumi_scrobbler")),
        })
    }

    /// Mark an anime episode as watched (`type = 2`) on Bangumi API v0.
    ///
    /// Endpoint: `PUT /v0/users/<self>/collections/{subject_id}/episodes/{episode_id}` (`<self>` = `-`).
    pub async fn mark_episode_watched(&self, subject_id: u64, episode_id: u64) -> Result<()> {
        if subject_id == 0 || episode_id == 0 {
            return Err(FiraError::invalid(
                "Bangumi subject_id and episode_id must be positive",
            ));
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Bangumi scrobbler circuit breaker is open",
            ));
        }

        let self_segment = "-";
        let url = format!(
            "{}/v0/users/{self_segment}/collections/{subject_id}/episodes/{episode_id}",
            self.api_base
        );
        let resp = self
            .client
            .put(&url)
            .bearer_auth(&self.access_token)
            .json(&json!({ "type": 2 }))
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(ErrorCode::Network, format!("Bangumi mark watched: {e}"))
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.is_server_error() || status.as_u16() == 429 {
                self.breaker.record_failure();
            }
            return Err(map_status_code(status, "Bangumi mark episode watched"));
        }
        self.breaker.record_success();
        Ok(())
    }

    /// Fetch the user's currently watching anime list (`subject_type=2` anime, `type=3` watching).
    ///
    /// Endpoint: `GET /v0/users/{username}/collections?subject_type=2&type=3`
    pub async fn fetch_watching_anime(&self, username: &str) -> Result<Vec<BangumiWatchingAnime>> {
        let user = username.trim();
        if user.is_empty() {
            return Err(FiraError::invalid("Bangumi username must not be empty"));
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Bangumi scrobbler circuit breaker is open",
            ));
        }

        let encoded_user = utf8_percent_encode(user, NON_ALPHANUMERIC).to_string();
        let url = format!(
            "{}/v0/users/{encoded_user}/collections?subject_type=2&type=3",
            self.api_base
        );
        let resp = self
            .client
            .get(&url)
            .bearer_auth(&self.access_token)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(ErrorCode::Network, format!("Bangumi fetch watching: {e}"))
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.is_server_error() || status.as_u16() == 429 {
                self.breaker.record_failure();
            }
            return Err(map_status_code(status, "Bangumi fetch watching anime"));
        }

        let body: Value = resp.json().await.map_err(|e| {
            FiraError::new(ErrorCode::Decode, format!("Bangumi collection JSON: {e}"))
        })?;
        self.breaker.record_success();

        let data = body
            .get("data")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        let mut out = Vec::with_capacity(data.len());
        for entry in data {
            let subject_id = entry
                .get("subject_id")
                .and_then(Value::as_u64)
                .or_else(|| {
                    entry
                        .get("subject")
                        .and_then(|s| s.get("id"))
                        .and_then(Value::as_u64)
                })
                .unwrap_or(0);
            if subject_id == 0 {
                continue;
            }
            let subject = entry.get("subject");
            let name = subject
                .and_then(|s| s.get("name"))
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let name_cn = subject
                .and_then(|s| s.get("name_cn"))
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let ep_status = entry.get("ep_status").and_then(Value::as_u64).unwrap_or(0) as u32;
            let total_episodes = subject
                .and_then(|s| s.get("eps"))
                .and_then(Value::as_u64)
                .unwrap_or(0) as u32;
            let updated_at = entry
                .get("updated_at")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();

            out.push(BangumiWatchingAnime {
                subject_id,
                name,
                name_cn,
                ep_status,
                total_episodes,
                updated_at,
            });
        }
        Ok(out)
    }
}

#[async_trait]
impl ScrobblerProvider for BangumiScrobblerClient {
    fn provider_name(&self) -> &'static str {
        "bangumi"
    }

    async fn scrobble(
        &self,
        action: ScrobbleAction,
        media: &ScrobbleMediaIds,
        progress_percent: f32,
    ) -> Result<ScrobbleOutcome> {
        let progress = clamp_progress(progress_percent);
        let should_mark =
            action == ScrobbleAction::Stop && progress >= DEFAULT_SCROBBLE_WATCHED_THRESHOLD;

        if !should_mark {
            return Ok(ScrobbleOutcome {
                provider: "bangumi".to_string(),
                action,
                progress_percent: progress,
                marked_watched: false,
                remote_id: None,
            });
        }

        let (Some(subject_id), Some(episode_id)) = (media.bangumi_id, media.bangumi_episode_id)
        else {
            return Err(FiraError::invalid(
                "Bangumi scrobble requires both bangumi_id and bangumi_episode_id",
            ));
        };

        self.mark_episode_watched(subject_id, episode_id).await?;
        Ok(ScrobbleOutcome {
            provider: "bangumi".to_string(),
            action,
            progress_percent: progress,
            marked_watched: true,
            remote_id: Some(format!("{subject_id}:{episode_id}")),
        })
    }

    async fn pull_watched_history(&self, limit: u32) -> Result<Vec<WatchedHistoryEntry>> {
        let user = self.username.as_deref().ok_or_else(|| {
            FiraError::invalid("Bangumi username must be configured to pull watching anime")
        })?;
        let watching = self.fetch_watching_anime(user).await?;
        Ok(watching
            .into_iter()
            .take(limit.clamp(1, 200) as usize)
            .map(|a| WatchedHistoryEntry {
                provider: "bangumi".to_string(),
                ids: ScrobbleMediaIds {
                    bangumi_id: Some(a.subject_id),
                    title: if !a.name_cn.trim().is_empty() {
                        a.name_cn
                    } else {
                        a.name
                    },
                    episode: (a.ep_status > 0).then_some(a.ep_status),
                    ..Default::default()
                },
                watched_at: a.updated_at,
            })
            .collect())
    }

    async fn push_watched_history(&self, entries: &[WatchedHistoryEntry]) -> Result<u64> {
        let mut accepted = 0u64;
        for entry in entries {
            if let (Some(subject_id), Some(ep_id)) =
                (entry.ids.bangumi_id, entry.ids.bangumi_episode_id)
            {
                self.mark_episode_watched(subject_id, ep_id).await?;
                accepted += 1;
            }
        }
        Ok(accepted)
    }
}

// ============================================================================
// Simkl API Scrobbler
// ============================================================================

/// Simkl scrobbler & history sync client.
#[derive(Clone)]
pub struct SimklClient {
    api_base: String,
    client_id: String,
    access_token: String,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
}

impl fmt::Debug for SimklClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SimklClient")
            .field("api_base", &self.api_base)
            .field("client_id_present", &!self.client_id.is_empty())
            .field("access_token", &"[REDACTED]")
            .finish()
    }
}

impl SimklClient {
    /// Create a Simkl client targeting `https://api.simkl.com`.
    pub fn new(client_id: impl Into<String>, access_token: impl Into<String>) -> Result<Self> {
        let client = build_http_client()?;
        Self::with_endpoint(DEFAULT_SIMKL_API_BASE, client_id, access_token, client)
    }

    /// Create a Simkl client with a custom endpoint (for proxies or local mock tests).
    pub fn with_endpoint(
        api_base: impl Into<String>,
        client_id: impl Into<String>,
        access_token: impl Into<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = validate_api_base(api_base.into(), "Simkl")?;
        let cid = client_id.into().trim().to_string();
        let token = access_token.into().trim().to_string();
        if cid.is_empty() {
            return Err(FiraError::invalid("Simkl client_id must not be empty"));
        }
        if token.is_empty() {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "Simkl access_token must not be empty",
            ));
        }
        Ok(Self {
            api_base: base,
            client_id: cid,
            access_token: token,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("simkl")),
        })
    }
}

#[async_trait]
impl ScrobblerProvider for SimklClient {
    fn provider_name(&self) -> &'static str {
        "simkl"
    }

    async fn scrobble(
        &self,
        action: ScrobbleAction,
        media: &ScrobbleMediaIds,
        progress_percent: f32,
    ) -> Result<ScrobbleOutcome> {
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Simkl scrobbler circuit breaker is open",
            ));
        }
        let progress = clamp_progress(progress_percent);
        let payload = build_simkl_scrobble_body(media, progress);
        let url = format!("{}/scrobble/{}", self.api_base, action.as_str());

        let resp = self
            .client
            .post(&url)
            .header("simkl-api-key", &self.client_id)
            .bearer_auth(&self.access_token)
            .json(&payload)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(ErrorCode::Network, format!("Simkl scrobble: {e}"))
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.is_server_error() || status.as_u16() == 429 {
                self.breaker.record_failure();
            }
            return Err(map_status_code(status, "Simkl scrobble"));
        }
        let body: Value = resp.json().await.unwrap_or_else(|_| json!({}));
        self.breaker.record_success();

        let marked_watched =
            action == ScrobbleAction::Stop && progress >= DEFAULT_SCROBBLE_WATCHED_THRESHOLD;
        let remote_id = body.get("id").and_then(|v| {
            v.as_u64()
                .map(|n| n.to_string())
                .or_else(|| v.as_str().map(str::to_string))
        });

        Ok(ScrobbleOutcome {
            provider: "simkl".to_string(),
            action,
            progress_percent: progress,
            marked_watched,
            remote_id,
        })
    }

    async fn pull_watched_history(&self, limit: u32) -> Result<Vec<WatchedHistoryEntry>> {
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Simkl scrobbler circuit breaker is open",
            ));
        }
        let capped = limit.clamp(1, 200);
        let url = format!("{}/sync/history?limit={capped}", self.api_base);
        let resp = self
            .client
            .get(&url)
            .header("simkl-api-key", &self.client_id)
            .bearer_auth(&self.access_token)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(ErrorCode::Network, format!("Simkl history pull: {e}"))
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.is_server_error() || status.as_u16() == 429 {
                self.breaker.record_failure();
            }
            return Err(map_status_code(status, "Simkl history pull"));
        }
        let body: Value = resp
            .json()
            .await
            .map_err(|e| FiraError::new(ErrorCode::Decode, format!("Simkl history JSON: {e}")))?;
        self.breaker.record_success();

        let mut out = Vec::new();
        if let Some(movies) = body.get("movies").and_then(Value::as_array) {
            for item in movies {
                let movie = item.get("movie").unwrap_or(item);
                let watched_at = item
                    .get("last_watched_at")
                    .or_else(|| item.get("watched_at"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                out.push(WatchedHistoryEntry {
                    provider: "simkl".to_string(),
                    ids: parse_simkl_object_ids(movie, None, false),
                    watched_at,
                });
            }
        }
        if let Some(shows) = body.get("shows").and_then(Value::as_array) {
            for item in shows {
                let show = item.get("show").unwrap_or(item);
                let watched_at = item
                    .get("last_watched_at")
                    .or_else(|| item.get("watched_at"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                out.push(WatchedHistoryEntry {
                    provider: "simkl".to_string(),
                    ids: parse_simkl_object_ids(show, item.get("episode"), false),
                    watched_at,
                });
            }
        }
        if let Some(anime_list) = body.get("anime").and_then(Value::as_array) {
            for item in anime_list {
                let anime = item
                    .get("show")
                    .or_else(|| item.get("anime"))
                    .unwrap_or(item);
                let watched_at = item
                    .get("last_watched_at")
                    .or_else(|| item.get("watched_at"))
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                out.push(WatchedHistoryEntry {
                    provider: "simkl".to_string(),
                    ids: parse_simkl_object_ids(anime, item.get("episode"), true),
                    watched_at,
                });
            }
        }
        out.truncate(capped as usize);
        Ok(out)
    }

    async fn push_watched_history(&self, entries: &[WatchedHistoryEntry]) -> Result<u64> {
        if entries.is_empty() {
            return Ok(0);
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "Simkl scrobbler circuit breaker is open",
            ));
        }
        let payload = build_simkl_history_push_body(entries);
        let url = format!("{}/sync/history", self.api_base);

        let resp = self
            .client
            .post(&url)
            .header("simkl-api-key", &self.client_id)
            .bearer_auth(&self.access_token)
            .json(&payload)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(ErrorCode::Network, format!("Simkl history push: {e}"))
            })?;

        let status = resp.status();
        if !status.is_success() {
            if status.is_server_error() || status.as_u16() == 429 {
                self.breaker.record_failure();
            }
            return Err(map_status_code(status, "Simkl history push"));
        }
        let body: Value = resp.json().await.unwrap_or_else(|_| json!({}));
        self.breaker.record_success();

        let added = body.get("added");
        let movies = added
            .and_then(|a| a.get("movies"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let shows = added
            .and_then(|a| a.get("shows"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let episodes = added
            .and_then(|a| a.get("episodes"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        let anime = added
            .and_then(|a| a.get("anime"))
            .and_then(Value::as_u64)
            .unwrap_or(0);
        Ok(movies + shows + episodes + anime)
    }
}

fn build_simkl_ids(ids: &ScrobbleMediaIds) -> Value {
    let mut map = serde_json::Map::new();
    if let Some(simkl) = ids.simkl_id {
        map.insert("simkl".into(), json!(simkl));
    }
    if let Some(tmdb) = ids.tmdb_id {
        map.insert("tmdb".into(), json!(tmdb));
    }
    if let Some(imdb) = ids.imdb_id.as_deref().filter(|s| !s.trim().is_empty()) {
        map.insert("imdb".into(), json!(imdb.trim()));
    }
    if let Some(tvdb) = ids.tvdb_id {
        map.insert("tvdb".into(), json!(tvdb));
    }
    if let Some(mal) = ids.mal_id {
        map.insert("mal".into(), json!(mal));
    }
    if let Some(anilist) = ids.anilist_id {
        map.insert("anilist".into(), json!(anilist));
    }
    Value::Object(map)
}

fn is_simkl_anime(media: &ScrobbleMediaIds) -> bool {
    media.is_anime
        || media.mal_id.is_some()
        || media.anilist_id.is_some()
        || media.bangumi_id.is_some()
}

fn build_simkl_scrobble_body(media: &ScrobbleMediaIds, progress: f32) -> Value {
    let ids = build_simkl_ids(media);
    if media.is_episode() {
        let mut ep = serde_json::Map::new();
        if let Some(season) = media.season {
            ep.insert("season".into(), json!(season));
        } else if !is_simkl_anime(media) {
            ep.insert("season".into(), json!(1));
        }
        ep.insert("number".into(), json!(media.episode.unwrap_or(1)));
        if is_simkl_anime(media) {
            json!({
                "anime": {
                    "title": media.title,
                    "year": media.year,
                    "ids": ids,
                },
                "episode": Value::Object(ep),
                "progress": progress,
            })
        } else {
            json!({
                "show": {
                    "title": media.title,
                    "year": media.year,
                    "ids": ids,
                },
                "episode": Value::Object(ep),
                "progress": progress,
            })
        }
    } else {
        json!({
            "movie": {
                "title": media.title,
                "year": media.year,
                "ids": ids,
            },
            "progress": progress,
        })
    }
}

fn build_simkl_history_push_body(entries: &[WatchedHistoryEntry]) -> Value {
    let mut movies = Vec::new();
    let mut shows = Vec::new();
    let mut anime = Vec::new();
    for entry in entries {
        let ids = build_simkl_ids(&entry.ids);
        if entry.ids.is_episode() && is_simkl_anime(&entry.ids) {
            anime.push(json!({
                "title": entry.ids.title,
                "year": entry.ids.year,
                "ids": ids,
                "episodes": [{
                    "number": entry.ids.episode.unwrap_or(1),
                    "watched_at": entry.watched_at,
                }],
            }));
        } else if entry.ids.is_episode() {
            shows.push(json!({
                "title": entry.ids.title,
                "year": entry.ids.year,
                "ids": ids,
                "seasons": [{
                    "number": entry.ids.season.unwrap_or(1),
                    "episodes": [{
                        "number": entry.ids.episode.unwrap_or(1),
                        "watched_at": entry.watched_at,
                    }],
                }],
            }));
        } else {
            movies.push(json!({
                "title": entry.ids.title,
                "year": entry.ids.year,
                "ids": ids,
                "watched_at": entry.watched_at,
            }));
        }
    }
    let mut body = serde_json::Map::new();
    if !movies.is_empty() {
        body.insert("movies".into(), Value::Array(movies));
    }
    if !shows.is_empty() {
        body.insert("shows".into(), Value::Array(shows));
    }
    if !anime.is_empty() {
        body.insert("anime".into(), Value::Array(anime));
    }
    Value::Object(body)
}

fn parse_simkl_object_ids(
    obj: &Value,
    episode: Option<&Value>,
    is_anime: bool,
) -> ScrobbleMediaIds {
    let mut ids = parse_trakt_object_ids(obj, episode);
    let raw_ids = obj.get("ids");
    let parse_u64 = |key: &str| -> Option<u64> {
        raw_ids.and_then(|v| v.get(key)).and_then(|v| {
            v.as_u64()
                .or_else(|| v.as_str().and_then(|s| s.parse().ok()))
        })
    };
    ids.mal_id = parse_u64("mal");
    ids.anilist_id = parse_u64("anilist");
    ids.simkl_id = parse_u64("simkl");
    ids.is_anime = is_anime || ids.mal_id.is_some() || ids.anilist_id.is_some();
    ids
}

// ============================================================================
// Shared Helpers
// ============================================================================

fn build_http_client() -> Result<reqwest::Client> {
    reqwest::Client::builder()
        .user_agent(BANGUMI_USER_AGENT)
        .timeout(Duration::from_secs(15))
        .connect_timeout(Duration::from_secs(5))
        .build()
        .map_err(|e| FiraError::internal(format!("failed to build scrobbler HTTP client: {e}")))
}

fn validate_api_base(raw: String, provider: &str) -> Result<String> {
    let trimmed = raw.trim().trim_end_matches('/');
    let parsed = url::Url::parse(trimmed)
        .map_err(|e| FiraError::invalid(format!("invalid {provider} api_base: {e}")))?;
    if !matches!(parsed.scheme(), "http" | "https") {
        return Err(FiraError::invalid(format!(
            "{provider} api_base must use http:// or https://"
        )));
    }
    Ok(trimmed.to_string())
}

fn clean_opt(v: Option<String>) -> Option<String> {
    v.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

fn clamp_progress(progress: f32) -> f32 {
    if progress.is_finite() {
        progress.clamp(0.0, 100.0)
    } else {
        0.0
    }
}

fn map_status_code(status: reqwest::StatusCode, ctx: &str) -> FiraError {
    let code = match status.as_u16() {
        401 | 403 => ErrorCode::Auth,
        404 => ErrorCode::NotFound,
        429 => ErrorCode::RateLimited,
        400 | 422 => ErrorCode::InvalidArgument,
        _ => ErrorCode::Network,
    };
    FiraError::new(code, format!("{ctx} failed with HTTP {}", status.as_u16()))
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::extract::{Path as AxumPath, Query, State};
    use axum::http::{HeaderMap, StatusCode};
    use axum::routing::{get, post, put};
    use axum::{Json, Router};
    use std::collections::HashMap;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use tokio::net::TcpListener;

    async fn spawn_mock_server(router: Router) -> (String, tokio::task::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let handle = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });
        (format!("http://{addr}"), handle)
    }

    #[tokio::test]
    async fn trakt_device_oauth_scrobble_and_history_roundtrip() {
        let poll_counter = Arc::new(AtomicUsize::new(0));
        let router = Router::new()
            .route(
                "/oauth/device/code",
                post(|headers: HeaderMap, Json(body): Json<Value>| async move {
                    assert_eq!(headers.get("trakt-api-version").unwrap(), "2");
                    assert_eq!(headers.get("trakt-api-key").unwrap(), "trakt-cid-demo");
                    assert_eq!(body["client_id"], "trakt-cid-demo");
                    Json(json!({
                        "device_code": "dev-code-123",
                        "user_code": "FIRA-42",
                        "verification_url": "https://trakt.tv/activate",
                        "expires_in": 600,
                        "interval": 5
                    }))
                }),
            )
            .route(
                "/oauth/device/token",
                post({
                    let counter = Arc::clone(&poll_counter);
                    move |Json(body): Json<Value>| {
                        let counter = Arc::clone(&counter);
                        async move {
                            assert_eq!(body["code"], "dev-code-123");
                            let step = counter.fetch_add(1, Ordering::SeqCst);
                            match step {
                                0 => (StatusCode::BAD_REQUEST, Json(json!({}))),
                                1 => (StatusCode::TOO_MANY_REQUESTS, Json(json!({}))),
                                _ => (
                                    StatusCode::OK,
                                    Json(json!({
                                        "access_token": "trakt-tok-secret",
                                        "token_type": "bearer",
                                        "expires_in": 7200,
                                        "refresh_token": "trakt-ref-secret",
                                        "scope": "public",
                                        "created_at": 1735000000
                                    })),
                                ),
                            }
                        }
                    }
                }),
            )
            .route(
                "/scrobble/{action}",
                post(
                    |headers: HeaderMap,
                     AxumPath(action): AxumPath<String>,
                     Json(body): Json<Value>| async move {
                        assert_eq!(
                            headers.get("authorization").unwrap(),
                            "Bearer trakt-tok-secret"
                        );
                        assert_eq!(headers.get("trakt-api-version").unwrap(), "2");
                        let out_action = if action == "stop" {
                            "scrobble"
                        } else {
                            action.as_str()
                        };
                        Json(json!({
                            "id": 98765,
                            "action": out_action,
                            "progress": body["progress"]
                        }))
                    },
                ),
            )
            .route(
                "/sync/history",
                get(|headers: HeaderMap| async move {
                    assert_eq!(
                        headers.get("authorization").unwrap(),
                        "Bearer trakt-tok-secret"
                    );
                    Json(json!([
                        {
                            "watched_at": "2026-12-23T10:00:00Z",
                            "type": "movie",
                            "movie": {
                                "title": "Interstellar",
                                "year": 2014,
                                "ids": { "tmdb": 157336, "imdb": "tt0816692" }
                            }
                        },
                        {
                            "watched_at": "2026-12-23T11:00:00Z",
                            "type": "episode",
                            "show": {
                                "title": "Frieren",
                                "year": 2023,
                                "ids": { "tmdb": 209867, "tvdb": 424536 }
                            },
                            "episode": { "season": 1, "number": 3 }
                        }
                    ]))
                })
                .post(|Json(body): Json<Value>| async move {
                    let m = body["movies"].as_array().map_or(0, Vec::len);
                    let e = body["shows"].as_array().map_or(0, Vec::len);
                    Json(json!({ "added": { "movies": m, "episodes": e } }))
                }),
            );

        let (base, server) = spawn_mock_server(router).await;
        let client = TraktClient::with_endpoint(
            &base,
            "trakt-cid-demo",
            Some("trakt-sec-demo".into()),
            Some("trakt-tok-secret".into()),
            reqwest::Client::new(),
        )
        .unwrap();

        // Ensure Debug never leaks secrets.
        let dbg = format!("{client:?}");
        assert!(!dbg.contains("trakt-sec-demo"));
        assert!(!dbg.contains("trakt-tok-secret"));
        assert!(dbg.contains("[REDACTED]"));

        // OAuth2 Device Code flow.
        let dev = client.request_device_code().await.unwrap();
        assert_eq!(dev.user_code, "FIRA-42");
        assert_eq!(
            client.poll_device_token(&dev.device_code).await.unwrap(),
            TraktDevicePollResult::Pending
        );
        assert_eq!(
            client.poll_device_token(&dev.device_code).await.unwrap(),
            TraktDevicePollResult::SlowDown
        );
        let TraktDevicePollResult::Authorized(tok) =
            client.poll_device_token(&dev.device_code).await.unwrap()
        else {
            unreachable!("expected Authorized");
        };
        assert_eq!(tok.access_token, "trakt-tok-secret");
        assert!(!format!("{tok:?}").contains("trakt-tok-secret"));

        // Scrobble start & stop.
        let movie = ScrobbleMediaIds {
            tmdb_id: Some(157336),
            imdb_id: Some("tt0816692".into()),
            title: "Interstellar".into(),
            year: Some(2014),
            ..Default::default()
        };
        let started = client
            .scrobble(ScrobbleAction::Start, &movie, 15.0)
            .await
            .unwrap();
        assert!(!started.marked_watched);

        let stopped = client
            .scrobble(ScrobbleAction::Stop, &movie, 92.5)
            .await
            .unwrap();
        assert!(stopped.marked_watched);
        assert_eq!(stopped.remote_id.as_deref(), Some("98765"));

        // Pull & push watched history.
        let history = client.pull_watched_history(20).await.unwrap();
        assert_eq!(history.len(), 2);
        assert_eq!(history[0].ids.tmdb_id, Some(157336));
        assert_eq!(history[1].ids.season, Some(1));
        assert_eq!(history[1].ids.episode, Some(3));

        let pushed = client.push_watched_history(&history).await.unwrap();
        assert_eq!(pushed, 2);

        server.abort();
    }

    #[tokio::test]
    async fn bangumi_pat_mark_watched_and_fetch_watching_anime() {
        let marked = Arc::new(AtomicUsize::new(0));
        let self_ep_route = format!(
            "/v0/users/{}/collections/{{subject_id}}/episodes/{{episode_id}}",
            "-"
        );
        let router = Router::new()
            .route(
                &self_ep_route,
                put(
                    |State(cnt): State<Arc<AtomicUsize>>,
                     headers: HeaderMap,
                     AxumPath((sub_id, ep_id)): AxumPath<(u64, u64)>,
                     Json(body): Json<Value>| async move {
                        assert_eq!(headers.get("authorization").unwrap(), "Bearer bgm-pat-xyz");
                        assert_eq!(sub_id, 400602);
                        assert_eq!(ep_id, 1234567);
                        assert_eq!(body["type"], 2);
                        cnt.fetch_add(1, Ordering::SeqCst);
                        StatusCode::NO_CONTENT
                    },
                ),
            )
            .route(
                "/v0/users/{username}/collections",
                get(
                    |headers: HeaderMap,
                     AxumPath(username): AxumPath<String>,
                     Query(q): Query<HashMap<String, String>>| async move {
                        assert_eq!(headers.get("authorization").unwrap(), "Bearer bgm-pat-xyz");
                        assert_eq!(username, "fira_demo");
                        assert_eq!(q.get("subject_type").map(String::as_str), Some("2"));
                        assert_eq!(q.get("type").map(String::as_str), Some("3"));
                        Json(json!({
                            "data": [
                                {
                                    "subject_id": 400602,
                                    "ep_status": 12,
                                    "updated_at": "2026-12-23T09:00:00Z",
                                    "subject": {
                                        "id": 400602,
                                        "name": "Sousou no Frieren",
                                        "name_cn": "葬送的芙莉莲",
                                        "eps": 28
                                    }
                                }
                            ]
                        }))
                    },
                ),
            )
            .with_state(Arc::clone(&marked));

        let (base, server) = spawn_mock_server(router).await;
        let client = BangumiScrobblerClient::with_endpoint(
            &base,
            "bgm-pat-xyz",
            Some("fira_demo".into()),
            reqwest::Client::new(),
        )
        .unwrap();

        assert!(!format!("{client:?}").contains("bgm-pat-xyz"));

        let ep = ScrobbleMediaIds {
            bangumi_id: Some(400602),
            bangumi_episode_id: Some(1234567),
            title: "葬送的芙莉莲".into(),
            episode: Some(12),
            ..Default::default()
        };

        // Below threshold / Pause does not call PUT.
        let paused = client
            .scrobble(ScrobbleAction::Pause, &ep, 50.0)
            .await
            .unwrap();
        assert!(!paused.marked_watched);
        assert_eq!(marked.load(Ordering::SeqCst), 0);

        // Stop >= 80% marks episode watched.
        let done = client
            .scrobble(ScrobbleAction::Stop, &ep, 88.0)
            .await
            .unwrap();
        assert!(done.marked_watched);
        assert_eq!(marked.load(Ordering::SeqCst), 1);

        // Fetch watching anime & pull_watched_history.
        let watching = client.fetch_watching_anime("fira_demo").await.unwrap();
        assert_eq!(watching.len(), 1);
        assert_eq!(watching[0].name_cn, "葬送的芙莉莲");
        assert_eq!(watching[0].ep_status, 12);

        let history = client.pull_watched_history(10).await.unwrap();
        assert_eq!(history.len(), 1);
        assert_eq!(history[0].ids.bangumi_id, Some(400602));

        server.abort();
    }

    #[tokio::test]
    async fn simkl_scrobble_and_history_sync() {
        let router = Router::new()
            .route(
                "/scrobble/{action}",
                post(
                    |headers: HeaderMap, AxumPath(_action): AxumPath<String>| async move {
                        assert_eq!(headers.get("simkl-api-key").unwrap(), "simkl-cid");
                        assert_eq!(headers.get("authorization").unwrap(), "Bearer simkl-tok");
                        Json(json!({ "id": 555 }))
                    },
                ),
            )
            .route(
                "/sync/history",
                get(|headers: HeaderMap| async move {
                    assert_eq!(headers.get("simkl-api-key").unwrap(), "simkl-cid");
                    Json(json!({
                        "movies": [
                            {
                                "last_watched_at": "2026-12-23T08:00:00Z",
                                "movie": {
                                    "title": "Dune",
                                    "year": 2021,
                                    "ids": { "tmdb": 438631 }
                                }
                            }
                        ]
                    }))
                })
                .post(|| async move { Json(json!({ "added": { "movies": 1, "shows": 0 } })) }),
            );

        let (base, server) = spawn_mock_server(router).await;
        let client =
            SimklClient::with_endpoint(&base, "simkl-cid", "simkl-tok", reqwest::Client::new())
                .unwrap();

        assert!(!format!("{client:?}").contains("simkl-tok"));

        let movie = ScrobbleMediaIds {
            tmdb_id: Some(438631),
            title: "Dune".into(),
            year: Some(2021),
            ..Default::default()
        };
        let res = client
            .scrobble(ScrobbleAction::Stop, &movie, 95.0)
            .await
            .unwrap();
        assert!(res.marked_watched);
        assert_eq!(res.remote_id.as_deref(), Some("555"));

        let pulled = client.pull_watched_history(10).await.unwrap();
        assert_eq!(pulled.len(), 1);
        assert_eq!(pulled[0].ids.tmdb_id, Some(438631));

        let pushed = client.push_watched_history(&pulled).await.unwrap();
        assert_eq!(pushed, 1);

        // 验证番剧 Simkl payload 使用 anime 字段并携带 mal/anilist ID。
        let anime_ep = ScrobbleMediaIds {
            title: "Frieren".into(),
            year: Some(2023),
            episode: Some(5),
            mal_id: Some(52991),
            anilist_id: Some(154587),
            is_anime: true,
            ..Default::default()
        };
        let scrobble_body = build_simkl_scrobble_body(&anime_ep, 92.0);
        assert_eq!(scrobble_body["anime"]["ids"]["mal"], 52991);
        assert_eq!(scrobble_body["anime"]["ids"]["anilist"], 154587);
        assert_eq!(scrobble_body["episode"]["number"], 5);
        assert!(scrobble_body.get("show").is_none());

        let push_body = build_simkl_history_push_body(&[WatchedHistoryEntry {
            provider: "simkl".into(),
            ids: anime_ep,
            watched_at: "2026-12-23T08:00:00Z".into(),
        }]);
        assert_eq!(push_body["anime"][0]["ids"]["mal"], 52991);
        assert_eq!(push_body["anime"][0]["episodes"][0]["number"], 5);

        server.abort();
    }

    #[tokio::test]
    async fn trakt_sync_playback_get_and_delete() {
        use axum::routing::delete;
        let deleted_id = Arc::new(AtomicUsize::new(0));
        let router = Router::new()
            .route(
                "/sync/playback",
                get(
                    |headers: HeaderMap, Query(q): Query<HashMap<String, String>>| async move {
                        assert_eq!(headers.get("trakt-api-version").unwrap(), "2");
                        assert_eq!(headers.get("trakt-api-key").unwrap(), "trakt-cid");
                        assert_eq!(headers.get("authorization").unwrap(), "Bearer trakt-tok");
                        assert_eq!(q.get("limit").map(String::as_str), Some("25"));
                        Json(json!([
                            {
                                "id": 101,
                                "progress": 42.5,
                                "paused_at": "2026-12-25T10:00:00.000Z",
                                "type": "movie",
                                "movie": {
                                    "title": "Interstellar",
                                    "year": 2014,
                                    "ids": { "tmdb": 157336, "imdb": "tt0816692" }
                                }
                            },
                            {
                                "id": 202,
                                "progress": 67.25,
                                "paused_at": "2026-12-25T11:30:00.000Z",
                                "type": "episode",
                                "show": {
                                    "title": "Severance",
                                    "year": 2022,
                                    "ids": { "tmdb": 95396, "imdb": "tt11280740" }
                                },
                                "episode": {
                                    "season": 1,
                                    "number": 4
                                }
                            }
                        ]))
                    },
                ),
            )
            .route(
                "/sync/playback/{id}",
                delete(
                    |State(del): State<Arc<AtomicUsize>>,
                     headers: HeaderMap,
                     AxumPath(id): AxumPath<u64>| async move {
                        assert_eq!(headers.get("trakt-api-version").unwrap(), "2");
                        assert_eq!(headers.get("trakt-api-key").unwrap(), "trakt-cid");
                        assert_eq!(headers.get("authorization").unwrap(), "Bearer trakt-tok");
                        if id == 101 {
                            del.store(id as usize, Ordering::SeqCst);
                            StatusCode::NO_CONTENT
                        } else {
                            StatusCode::NOT_FOUND
                        }
                    },
                ),
            )
            .with_state(Arc::clone(&deleted_id));

        let (base, server) = spawn_mock_server(router).await;
        let client = TraktClient::with_endpoint(
            &base,
            "trakt-cid",
            None,
            Some("trakt-tok".into()),
            reqwest::Client::new(),
        )
        .unwrap();

        let items = client.pull_playback_progress(Some(25)).await.unwrap();
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].id, 101);
        assert!((items[0].progress - 42.5).abs() < 0.01);
        assert_eq!(items[0].paused_at, "2026-12-25T10:00:00.000Z");
        assert_eq!(items[0].ids.tmdb_id, Some(157336));
        assert_eq!(items[0].ids.imdb_id.as_deref(), Some("tt0816692"));
        assert!(!items[0].ids.is_episode());

        assert_eq!(items[1].id, 202);
        assert_eq!(items[1].ids.tmdb_id, Some(95396));
        assert_eq!(items[1].ids.season, Some(1));
        assert_eq!(items[1].ids.episode, Some(4));
        assert!(items[1].ids.is_episode());

        client.delete_playback_progress(101).await.unwrap();
        assert_eq!(deleted_id.load(Ordering::SeqCst), 101);

        let not_found = client.delete_playback_progress(999).await.unwrap_err();
        assert_eq!(not_found.code, ErrorCode::NotFound);

        let invalid = client.delete_playback_progress(0).await.unwrap_err();
        assert_eq!(invalid.code, ErrorCode::InvalidArgument);

        server.abort();
    }
}
