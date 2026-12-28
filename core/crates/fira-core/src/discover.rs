// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Cinema Discovery & Trailers Hub (`dev.fira.plugin.official-discover`).
//!
//! - Strictly `include_adult=false` (App Store safe, zero copyrighted media streams).
//! - TMDB API key stays strictly inside Rust OS keychain (`CRED_TMDB_API_KEY`) — never crosses to Dart.
//! - Cross-matches TMDB results against local SQLite library items so users get instant
//!   "In Your Library -> Play" badges.
//! - Exposed via zero-FRB `__fira_query__:discover:*` JSON RPCs.

use crate::enrich::CRED_TMDB_API_KEY;
use crate::FiraCore;
use fira_enrich::{TmdbClient, TmdbDiscoverItem, TmdbVideoItem};
use fira_types::{FiraError, MediaItemSummary, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// Zero-FRB query prefix for TMDB trending items + local library cross-match.
pub const QUERY_DISCOVER_TRENDING_PREFIX: &str = "__fira_query__:discover:trending:";

/// Zero-FRB query prefix for TMDB upcoming movies + local library cross-match.
pub const QUERY_DISCOVER_UPCOMING_PREFIX: &str = "__fira_query__:discover:upcoming:";

/// Zero-FRB query prefix for TMDB official trailers/videos.
pub const QUERY_DISCOVER_VIDEOS_PREFIX: &str = "__fira_query__:discover:videos:";

/// A discovery card enriched with local-library ownership cross-matching.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiscoverMediaCard {
    /// TMDB numeric ID.
    pub tmdb_id: i64,
    /// `"movie"` or `"tv"`.
    pub media_type: String,
    /// Localized display title.
    pub title: String,
    /// Original title (if available).
    pub original_title: Option<String>,
    /// Release / first-air year.
    pub year: Option<i32>,
    /// Release / first-air date (`YYYY-MM-DD`).
    pub release_date: Option<String>,
    /// Synopsis.
    pub overview: Option<String>,
    /// TMDB rating (`0.0..=10.0`).
    pub rating: Option<f32>,
    /// Poster URL.
    pub poster_url: Option<String>,
    /// Backdrop URL.
    pub backdrop_url: Option<String>,
    /// TMDB genre IDs.
    #[serde(default)]
    pub genre_ids: Vec<i32>,
    /// Matched local library `media_item.id` when already owned in user's local/NAS library.
    pub in_library_item_id: Option<i64>,
    /// Matched local library title (for UI badge/preview).
    pub in_library_title: Option<String>,
}

/// Envelope returned by `__fira_query__:discover:{trending,upcoming}:*`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiscoverFeedResponse {
    /// True when TMDB API key / read token is configured in OS keychain.
    pub configured: bool,
    /// Discovery cards with local-library cross-match metadata.
    pub items: Vec<DiscoverMediaCard>,
    /// Optional non-fatal error message for UI attribution.
    pub error: Option<String>,
}

/// Envelope returned by `__fira_query__:discover:videos:*`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiscoverVideosResponse {
    /// True when TMDB API key / read token is configured.
    pub configured: bool,
    /// Official trailers & clips sorted with official trailers first.
    pub videos: Vec<TmdbVideoItem>,
    /// Optional non-fatal error message.
    pub error: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct TrendingQueryParams {
    #[serde(default = "default_media_type")]
    media_type: String,
    #[serde(default = "default_time_window")]
    time_window: String,
    #[serde(default = "default_page")]
    page: u32,
    #[serde(default)]
    language: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct UpcomingQueryParams {
    #[serde(default = "default_page")]
    page: u32,
    #[serde(default)]
    language: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct VideosQueryParams {
    #[serde(default = "default_movie_media_type")]
    media_type: String,
    tmdb_id: i64,
    #[serde(default)]
    language: Option<String>,
}

fn default_media_type() -> String {
    "all".to_string()
}

fn default_movie_media_type() -> String {
    "movie".to_string()
}

fn default_time_window() -> String {
    "week".to_string()
}

fn default_page() -> u32 {
    1
}

/// Extracts a numeric TMDB ID from a local library UID such as `tmdb:693134` or `tmdb:movie:693134`.
pub fn extract_tmdb_id_from_uid(uid: &str) -> Option<i64> {
    let lower = uid.trim().to_ascii_lowercase();
    let idx = lower.find("tmdb")?;
    let rest = &lower[idx + 4..];
    let rest = rest.trim_start_matches([':', '/', '_', '-']);
    let rest = rest
        .strip_prefix("movie")
        .or_else(|| rest.strip_prefix("series"))
        .or_else(|| rest.strip_prefix("tv"))
        .unwrap_or(rest)
        .trim_start_matches([':', '/', '_', '-']);
    let digits: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        None
    } else {
        digits.parse::<i64>().ok().filter(|&id| id > 0)
    }
}

fn normalize_match_title(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

/// Cross-matches TMDB discovery items against local library summaries (by TMDB UID first, then exact normalized title + optional year).
pub fn cross_match_discover_with_library(
    items: Vec<TmdbDiscoverItem>,
    library_items: &[MediaItemSummary],
) -> Vec<DiscoverMediaCard> {
    let mut by_tmdb_id: HashMap<i64, (i64, String)> = HashMap::new();
    let mut by_title_year: HashMap<(String, Option<i32>), (i64, String)> = HashMap::new();
    let mut by_title_only: HashMap<String, (i64, String)> = HashMap::new();

    for local in library_items {
        let entry = (local.id.0, local.title.clone());
        if let Some(tid) = extract_tmdb_id_from_uid(&local.uid.0) {
            by_tmdb_id.entry(tid).or_insert_with(|| entry.clone());
        }
        let norm = normalize_match_title(&local.title);
        if !norm.is_empty() {
            by_title_year
                .entry((norm.clone(), local.year))
                .or_insert_with(|| entry.clone());
            by_title_only.entry(norm).or_insert_with(|| entry.clone());
        }
        if let Some(orig) = local.original_title.as_deref() {
            let norm_orig = normalize_match_title(orig);
            if !norm_orig.is_empty() {
                by_title_year
                    .entry((norm_orig.clone(), local.year))
                    .or_insert_with(|| entry.clone());
                by_title_only
                    .entry(norm_orig)
                    .or_insert_with(|| entry.clone());
            }
        }
    }

    items
        .into_iter()
        .map(|item| {
            let matched = by_tmdb_id
                .get(&item.tmdb_id)
                .or_else(|| {
                    let norm = normalize_match_title(&item.title);
                    if norm.is_empty() {
                        return None;
                    }
                    by_title_year
                        .get(&(norm.clone(), item.year))
                        .or_else(|| by_title_only.get(&norm))
                })
                .or_else(|| {
                    let orig = item.original_title.as_deref()?;
                    let norm = normalize_match_title(orig);
                    if norm.is_empty() {
                        return None;
                    }
                    by_title_year
                        .get(&(norm.clone(), item.year))
                        .or_else(|| by_title_only.get(&norm))
                });

            DiscoverMediaCard {
                tmdb_id: item.tmdb_id,
                media_type: item.media_type,
                title: item.title,
                original_title: item.original_title,
                year: item.year,
                release_date: item.release_date,
                overview: item.overview,
                rating: item.rating,
                poster_url: item.poster_url,
                backdrop_url: item.backdrop_url,
                genre_ids: item.genre_ids,
                in_library_item_id: matched.map(|(id, _)| *id),
                in_library_title: matched.map(|(_, t)| t.clone()),
            }
        })
        .collect()
}

impl FiraCore {
    fn build_discover_tmdb_client(&self) -> Result<TmdbClient> {
        let tmdb_key = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(CRED_TMDB_API_KEY));
        TmdbClient::new(tmdb_key)
    }

    /// Fetches TMDB trending movies/TV and cross-matches against the user's non-NSFW local library.
    pub async fn discover_trending(
        &self,
        media_type: &str,
        time_window: &str,
        page: u32,
        language: Option<&str>,
    ) -> Result<DiscoverFeedResponse> {
        let client = self.build_discover_tmdb_client()?;
        self.discover_trending_with_client(&client, media_type, time_window, page, language)
            .await
    }

    /// Testable variant injecting a mock/custom [`TmdbClient`].
    pub async fn discover_trending_with_client(
        &self,
        client: &TmdbClient,
        media_type: &str,
        time_window: &str,
        page: u32,
        language: Option<&str>,
    ) -> Result<DiscoverFeedResponse> {
        if !client.is_configured() {
            return Ok(DiscoverFeedResponse {
                configured: false,
                items: Vec::new(),
                error: None,
            });
        }
        let raw_items = match client
            .trending(media_type, time_window, page, language)
            .await
        {
            Ok(list) => list,
            Err(err) => {
                return Ok(DiscoverFeedResponse {
                    configured: true,
                    items: Vec::new(),
                    error: Some(err.to_string()),
                });
            }
        };
        let local_items = self
            .library
            .list_media(None, 2000, 0)
            .await
            .unwrap_or_default();
        Ok(DiscoverFeedResponse {
            configured: true,
            items: cross_match_discover_with_library(raw_items, &local_items),
            error: None,
        })
    }

    /// Fetches TMDB upcoming movies and cross-matches against the user's local library.
    pub async fn discover_upcoming(
        &self,
        page: u32,
        language: Option<&str>,
    ) -> Result<DiscoverFeedResponse> {
        let client = self.build_discover_tmdb_client()?;
        self.discover_upcoming_with_client(&client, page, language)
            .await
    }

    /// Testable variant injecting a mock/custom [`TmdbClient`].
    pub async fn discover_upcoming_with_client(
        &self,
        client: &TmdbClient,
        page: u32,
        language: Option<&str>,
    ) -> Result<DiscoverFeedResponse> {
        if !client.is_configured() {
            return Ok(DiscoverFeedResponse {
                configured: false,
                items: Vec::new(),
                error: None,
            });
        }
        let raw_items = match client.upcoming_movies(page, language).await {
            Ok(list) => list,
            Err(err) => {
                return Ok(DiscoverFeedResponse {
                    configured: true,
                    items: Vec::new(),
                    error: Some(err.to_string()),
                });
            }
        };
        let local_items = self
            .library
            .list_media(None, 2000, 0)
            .await
            .unwrap_or_default();
        Ok(DiscoverFeedResponse {
            configured: true,
            items: cross_match_discover_with_library(raw_items, &local_items),
            error: None,
        })
    }

    /// Fetches official trailers/clips for a TMDB movie or TV show.
    pub async fn discover_videos(
        &self,
        media_type: &str,
        tmdb_id: i64,
        language: Option<&str>,
    ) -> Result<DiscoverVideosResponse> {
        let client = self.build_discover_tmdb_client()?;
        self.discover_videos_with_client(&client, media_type, tmdb_id, language)
            .await
    }

    /// Testable variant injecting a mock/custom [`TmdbClient`].
    pub async fn discover_videos_with_client(
        &self,
        client: &TmdbClient,
        media_type: &str,
        tmdb_id: i64,
        language: Option<&str>,
    ) -> Result<DiscoverVideosResponse> {
        if !client.is_configured() {
            return Ok(DiscoverVideosResponse {
                configured: false,
                videos: Vec::new(),
                error: None,
            });
        }
        match client.videos(media_type, tmdb_id, language).await {
            Ok(videos) => Ok(DiscoverVideosResponse {
                configured: true,
                videos,
                error: None,
            }),
            Err(err) => Ok(DiscoverVideosResponse {
                configured: true,
                videos: Vec::new(),
                error: Some(err.to_string()),
            }),
        }
    }

    /// Zero-FRB `get_setting` dispatcher for `__fira_query__:discover:*`.
    pub(crate) async fn try_handle_discover_query(&self, key: &str) -> Result<Option<String>> {
        if let Some(raw_json) = key.strip_prefix(QUERY_DISCOVER_TRENDING_PREFIX) {
            let params: TrendingQueryParams = if raw_json.trim().is_empty() {
                TrendingQueryParams {
                    media_type: default_media_type(),
                    time_window: default_time_window(),
                    page: default_page(),
                    language: None,
                }
            } else {
                serde_json::from_str(raw_json).map_err(|e| {
                    FiraError::invalid(format!("invalid discover:trending json: {e}"))
                })?
            };
            let res = self
                .discover_trending(
                    &params.media_type,
                    &params.time_window,
                    params.page,
                    params.language.as_deref(),
                )
                .await?;
            return Ok(Some(serde_json::to_string(&res).map_err(|e| {
                FiraError::internal(format!("encode discover trending: {e}"))
            })?));
        }

        if let Some(raw_json) = key.strip_prefix(QUERY_DISCOVER_UPCOMING_PREFIX) {
            let params: UpcomingQueryParams = if raw_json.trim().is_empty() {
                UpcomingQueryParams {
                    page: default_page(),
                    language: None,
                }
            } else {
                serde_json::from_str(raw_json).map_err(|e| {
                    FiraError::invalid(format!("invalid discover:upcoming json: {e}"))
                })?
            };
            let res = self
                .discover_upcoming(params.page, params.language.as_deref())
                .await?;
            return Ok(Some(serde_json::to_string(&res).map_err(|e| {
                FiraError::internal(format!("encode discover upcoming: {e}"))
            })?));
        }

        if let Some(raw_json) = key.strip_prefix(QUERY_DISCOVER_VIDEOS_PREFIX) {
            let params: VideosQueryParams = serde_json::from_str(raw_json)
                .map_err(|e| FiraError::invalid(format!("invalid discover:videos json: {e}")))?;
            let res = self
                .discover_videos(
                    &params.media_type,
                    params.tmdb_id,
                    params.language.as_deref(),
                )
                .await?;
            return Ok(Some(serde_json::to_string(&res).map_err(|e| {
                FiraError::internal(format!("encode discover videos: {e}"))
            })?));
        }

        Ok(None)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_types::{MediaItemId, MediaKind, MediaUid};

    #[test]
    fn extracts_tmdb_ids_and_cross_matches_local_library() {
        assert_eq!(extract_tmdb_id_from_uid("tmdb:693134"), Some(693134));
        assert_eq!(extract_tmdb_id_from_uid("tmdb:movie:157336"), Some(157336));
        assert_eq!(extract_tmdb_id_from_uid("tmdb_tv_1399"), Some(1399));
        assert_eq!(extract_tmdb_id_from_uid("local:abc"), None);

        let local = vec![
            MediaItemSummary {
                id: MediaItemId(42),
                uid: MediaUid("tmdb:movie:693134".into()),
                kind: MediaKind::Movie,
                parent_id: None,
                season_no: None,
                episode_no: None,
                title: "Dune: Part Two".into(),
                original_title: Some("Dune: Part Two".into()),
                year: Some(2024),
                overview: None,
                rating: Some(8.4),
                poster_path: None,
                backdrop_path: None,
                duration_ms: 0,
                position_ms: 0,
                is_watched: false,
                is_favorite: false,
                child_count: 0,
                resolution_badge: None,
                hdr_badge: None,
                video_codec: None,
            },
            MediaItemSummary {
                id: MediaItemId(99),
                uid: MediaUid("local:file:interstellar".into()),
                kind: MediaKind::Movie,
                parent_id: None,
                season_no: None,
                episode_no: None,
                title: "Interstellar".into(),
                original_title: None,
                year: Some(2014),
                overview: None,
                rating: None,
                poster_path: None,
                backdrop_path: None,
                duration_ms: 0,
                position_ms: 0,
                is_watched: false,
                is_favorite: false,
                child_count: 0,
                resolution_badge: None,
                hdr_badge: None,
                video_codec: None,
            },
        ];

        let discover = vec![
            TmdbDiscoverItem {
                tmdb_id: 693134,
                media_type: "movie".into(),
                title: "沙丘2".into(),
                original_title: Some("Dune: Part Two".into()),
                year: Some(2024),
                release_date: Some("2024-02-27".into()),
                overview: None,
                rating: Some(8.3),
                poster_url: None,
                backdrop_url: None,
                genre_ids: vec![878],
            },
            TmdbDiscoverItem {
                tmdb_id: 157336,
                media_type: "movie".into(),
                title: "Interstellar".into(),
                original_title: None,
                year: Some(2014),
                release_date: Some("2014-11-05".into()),
                overview: None,
                rating: Some(8.4),
                poster_url: None,
                backdrop_url: None,
                genre_ids: vec![878],
            },
            TmdbDiscoverItem {
                tmdb_id: 999999,
                media_type: "tv".into(),
                title: "Not In Library".into(),
                original_title: None,
                year: Some(2025),
                release_date: None,
                overview: None,
                rating: None,
                poster_url: None,
                backdrop_url: None,
                genre_ids: vec![],
            },
        ];

        let cards = cross_match_discover_with_library(discover, &local);
        assert_eq!(cards[0].in_library_item_id, Some(42));
        assert_eq!(cards[1].in_library_item_id, Some(99));
        assert_eq!(cards[2].in_library_item_id, None);
    }
}
