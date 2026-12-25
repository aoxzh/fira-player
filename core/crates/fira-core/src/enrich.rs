// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 元数据刮削装配：串联 `CredentialStore`、`fira-enrich`、`ArtworkCache` 与 `fira-library` 候选队列。

use crate::FiraCore;
use fira_enrich::{
    ArtworkCache, BangumiClient, EnrichCandidate, EnrichOutcome, EnrichQuery, EnrichService,
    TmdbClient, DEFAULT_BANGUMI_API_BASE, DEFAULT_TMDB_API_BASE,
};
use fira_library::{
    CreditInput, CreditRole, EnrichApplyPayload, EnrichCandidateInput, EpisodeEnrichPayload,
};
use fira_types::*;
use std::time::Duration;

/// TMDB API Key / v4 Read Access Token 在系统钥匙串中的引用键名（永不回传 Dart）。
pub const CRED_TMDB_API_KEY: &str = "enrich.tmdb_api_key";

/// Bangumi Access Token（可选）在系统钥匙串中的引用键名。
pub const CRED_BANGUMI_TOKEN: &str = "enrich.bangumi_token";

/// 刮削批处理统计。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EnrichRunStats {
    /// 已尝试刮削的条目总数。
    pub processed: u32,
    /// 高置信度自动落库条目数。
    pub auto_applied: u32,
    /// 进入待人工确认候选队列的条目数。
    pub pending_review: u32,
    /// 未命中或低置信度跳过条目数。
    pub no_match: u32,
}

/// 刮削凭据配置状态（仅布尔值，不暴露任何密钥原文）。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EnrichConfigStatus {
    /// 是否已配置 TMDB API Key / Bearer Token。
    pub has_tmdb_key: bool,
    /// 是否已配置 Bangumi Access Token。
    pub has_bangumi_token: bool,
}

impl FiraCore {
    /// 查询当前刮削凭据是否已配置（绝不回传明文密钥）。
    pub fn enrich_config_status(&self) -> EnrichConfigStatus {
        let store = self.credentials.as_ref();
        EnrichConfigStatus {
            has_tmdb_key: store
                .and_then(|s| s.get(CRED_TMDB_API_KEY))
                .is_some_and(|v| !v.trim().is_empty()),
            has_bangumi_token: store
                .and_then(|s| s.get(CRED_BANGUMI_TOKEN))
                .is_some_and(|v| !v.trim().is_empty()),
        }
    }

    /// 写入或清除 TMDB API Key（仅持久化到系统加密钥匙串）。
    pub fn set_tmdb_api_key(&self, api_key: Option<&str>) -> Result<()> {
        self.set_enrich_secret(CRED_TMDB_API_KEY, api_key)
    }

    /// 写入或清除 Bangumi Access Token（仅持久化到系统加密钥匙串）。
    pub fn set_bangumi_token(&self, token: Option<&str>) -> Result<()> {
        self.set_enrich_secret(CRED_BANGUMI_TOKEN, token)
    }

    fn set_enrich_secret(&self, key: &str, value: Option<&str>) -> Result<()> {
        let store = self
            .credentials
            .as_ref()
            .ok_or_else(|| FiraError::invalid("credential store unavailable"))?;
        match value.map(str::trim).filter(|v| !v.is_empty()) {
            Some(secret) => store.set(key, secret),
            None => store.delete(key),
        }
    }

    fn build_enrich_service(&self) -> Result<EnrichService> {
        let tmdb_key = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(CRED_TMDB_API_KEY))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let bangumi_token = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(CRED_BANGUMI_TOKEN))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());

        let tmdb = TmdbClient::new(tmdb_key)?;
        let bangumi = BangumiClient::new(bangumi_token)?;
        let artwork = ArtworkCache::new(self.data_dir.join("artwork"))?;
        Ok(EnrichService::new(tmdb, bangumi, artwork))
    }

    /// 刮削单个影视条目（高置信度自动下载 WebP 海报并落库，中置信度写入待确认队列）。
    ///
    /// 自动读取并消费 `FixMatchDialog` 写入的 `enrich.manual_match.{id}`（直接 TMDB/IMDb/Bangumi ID 精确拉取）
    /// 与 `enrich.manual_query.{id}`（自定义片名与可选年份检索）覆写设置。
    pub async fn enrich_media_item(&self, item_id: MediaItemId) -> Result<EnrichRunStats> {
        let service = self.build_enrich_service()?;
        self.enrich_media_item_with_service(item_id, &service).await
    }

    /// 使用指定 [`EnrichService`] 刮削单个影视条目（便于离线单测）。
    pub async fn enrich_media_item_with_service(
        &self,
        item_id: MediaItemId,
        service: &EnrichService,
    ) -> Result<EnrichRunStats> {
        let detail = self.library.get_media_detail(item_id).await?;
        let manual_match_key = format!("enrich.manual_match.{}", item_id.0);
        let manual_query_key = format!("enrich.manual_query.{}", item_id.0);

        let manual_match_raw = self
            .library
            .get_setting(manual_match_key.clone())
            .await
            .ok()
            .flatten()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        let manual_query_raw = self
            .library
            .get_setting(manual_query_key.clone())
            .await
            .ok()
            .flatten()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());

        let mut stats = EnrichRunStats {
            processed: 1,
            ..Default::default()
        };

        // 1. 优先响应直接 ID 精确绑定（enrich.manual_match.{id}）
        if let Some(raw_match) = manual_match_raw {
            let _ = self.library.delete_setting(manual_match_key).await;
            let _ = self.library.delete_setting(manual_query_key.clone()).await;

            if let Some(manual) = parse_manual_match_setting(&raw_match, detail.summary.kind) {
                let lookup_kind = manual.kind;
                let outcome = match service
                    .lookup_by_provider_id(lookup_kind, &manual.provider, &manual.provider_id)
                    .await?
                {
                    Some(matched) => {
                        EnrichOutcome::AutoApplied(EnrichCandidate::from_match(matched, 1.0))
                    }
                    None => EnrichOutcome::NoMatch,
                };
                self.apply_outcome(service, item_id, outcome, &mut stats)
                    .await?;

                // 若用户显式指定了 IMDb ID，确保将 imdb_id 同步持久化到 media_item
                if manual.provider.eq_ignore_ascii_case("imdb") {
                    let _ = self
                        .library
                        .set_manual_metadata_override(
                            item_id,
                            fira_library::ManualMetadataOverride {
                                imdb_id: Some(Some(manual.provider_id.clone())),
                                ..Default::default()
                            },
                        )
                        .await;
                }

                if detail.summary.kind == MediaKind::Series {
                    let updated_eps = self
                        .enrich_series_episodes(
                            service,
                            item_id,
                            Some(&manual.provider),
                            Some(&manual.provider_id),
                        )
                        .await
                        .unwrap_or(0);
                    if updated_eps > 0 && stats.auto_applied == 0 {
                        stats.auto_applied = 1;
                    }
                }
                let _ = self.events.send(CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                });
                return Ok(stats);
            }
        }

        // 2. 响应自定义片名/年份查询（enrich.manual_query.{id}）或常规自动刮削
        let query = if let Some(raw_query) = manual_query_raw {
            let _ = self.library.delete_setting(manual_query_key).await;
            if let Some(manual_q) = parse_manual_query_setting(&raw_query, detail.summary.kind) {
                EnrichQuery {
                    item_id,
                    kind: manual_q.kind,
                    prefer_anime: should_prefer_anime(manual_q.kind, &manual_q.title, None),
                    title: manual_q.title,
                    original_title: None,
                    year: manual_q.year,
                }
            } else {
                EnrichQuery {
                    item_id,
                    kind: detail.summary.kind,
                    title: detail.summary.title.clone(),
                    original_title: detail.summary.original_title.clone(),
                    year: detail.summary.year,
                    prefer_anime: should_prefer_anime(
                        detail.summary.kind,
                        &detail.summary.title,
                        detail.summary.original_title.as_deref(),
                    ),
                }
            }
        } else {
            EnrichQuery {
                item_id,
                kind: detail.summary.kind,
                title: detail.summary.title.clone(),
                original_title: detail.summary.original_title.clone(),
                year: detail.summary.year,
                prefer_anime: should_prefer_anime(
                    detail.summary.kind,
                    &detail.summary.title,
                    detail.summary.original_title.as_deref(),
                ),
            }
        };

        let outcome = service.enrich_one(&query).await?;
        self.apply_outcome(service, item_id, outcome, &mut stats)
            .await?;
        if detail.summary.kind == MediaKind::Series {
            let updated_eps = self
                .enrich_series_episodes(service, item_id, None, None)
                .await
                .unwrap_or(0);
            if updated_eps > 0 && stats.auto_applied == 0 {
                stats.auto_applied = 1;
            }
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    /// 批量刮削片库中尚未补全元数据、海报或单集剧情简介的顶层电影/剧集条目。
    pub async fn enrich_library(&self, limit: u32) -> Result<EnrichRunStats> {
        let items = self.library.list_items_needing_enrich(limit).await?;
        if items.is_empty() {
            return Ok(EnrichRunStats::default());
        }
        let series_ids: Vec<MediaItemId> = items
            .iter()
            .filter(|i| i.kind == MediaKind::Series)
            .map(|i| i.id)
            .collect();
        let service = self.build_enrich_service()?;
        let queries: Vec<EnrichQuery> = items
            .into_iter()
            .map(|item| EnrichQuery {
                item_id: item.id,
                kind: item.kind,
                prefer_anime: should_prefer_anime(
                    item.kind,
                    &item.title,
                    item.original_title.as_deref(),
                ),
                title: item.title,
                original_title: item.original_title,
                year: item.year,
            })
            .collect();

        let results = service.enrich_batch(queries).await;
        let mut stats = EnrichRunStats::default();
        for batch_item in results {
            stats.processed += 1;
            let _ = self
                .apply_outcome(&service, batch_item.item_id, batch_item.outcome, &mut stats)
                .await;
        }
        for sid in series_ids {
            let _ = self.enrich_series_episodes(&service, sid, None, None).await;
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    /// 处理待确认候选条目：接受则下载本地 WebP 海报/剧照并落库；忽略则标记 dismissed。
    pub async fn resolve_enrich_candidate(&self, candidate_id: i64, accept: bool) -> Result<()> {
        if !accept {
            return self.library.dismiss_enrich_candidate(candidate_id).await;
        }
        let cand = self.library.get_enrich_candidate(candidate_id).await?;
        let service = self.build_enrich_service()?;
        let art = service
            .download_artwork(cand.poster_url.as_deref(), cand.backdrop_url.as_deref())
            .await;
        let provider_clone = cand.provider.clone();
        let provider_id_clone = cand.provider_id.clone();
        let is_series = cand.media_kind == MediaKind::Series;

        let payload = EnrichApplyPayload {
            title: Some(cand.title),
            original_title: cand.original_title,
            year: cand.year,
            overview: cand.overview,
            rating: cand.rating,
            poster_path: art.poster_path.map(|p| p.to_string_lossy().to_string()),
            backdrop_path: art.backdrop_path.map(|p| p.to_string_lossy().to_string()),
            tmdb_id: (cand.provider == "tmdb")
                .then(|| cand.provider_id.parse::<i64>().ok())
                .flatten(),
            bangumi_id: (cand.provider == "bangumi")
                .then(|| cand.provider_id.parse::<i64>().ok())
                .flatten(),
            accepted_candidate_id: Some(cand.id),
        };
        self.library
            .apply_enrich_metadata(cand.media_item_id, payload)
            .await?;
        let _ = self
            .sync_provider_genres_and_credits(
                cand.media_item_id,
                cand.media_kind,
                &provider_clone,
                &provider_id_clone,
            )
            .await;
        if is_series {
            let _ = self
                .enrich_series_episodes(
                    &service,
                    cand.media_item_id,
                    Some(&provider_clone),
                    Some(&provider_id_clone),
                )
                .await;
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 为指定剧集下的所有分集拉取并写入单集标题、具体分集剧情简介（overview）与 16:9 剧照。
    ///
    /// 同时回写单集的 `poster_path` 与 `backdrop_path`，并使用有界并发下载缓存本地 WebP 缩略图。
    pub(crate) async fn enrich_series_episodes(
        &self,
        service: &EnrichService,
        series_id: MediaItemId,
        hint_provider: Option<&str>,
        hint_provider_id: Option<&str>,
    ) -> Result<u32> {
        let detail = self.library.get_media_detail(series_id).await?;
        if detail.summary.kind != MediaKind::Series || detail.episodes.is_empty() {
            return Ok(0);
        }
        // 若所有分集均已有剧情简介且均有本地封面/剧照（非未缓存的远端 HTTP URL），则跳过重复联网请求
        let is_local_art = |p: Option<&str>| {
            p.map(str::trim).is_some_and(|s| {
                !s.is_empty() && !s.starts_with("http://") && !s.starts_with("https://")
            })
        };
        let needs_ep_enrich = detail.episodes.iter().any(|ep| {
            ep.overview.as_deref().is_none_or(|s| s.trim().is_empty())
                || !is_local_art(ep.poster_path.as_deref())
                || !is_local_art(ep.backdrop_path.as_deref())
        });
        if !needs_ep_enrich {
            return Ok(0);
        }

        let ids = self.library.get_series_provider_ids(series_id).await?;
        let tmdb_id = ids.tmdb_id.or_else(|| {
            (hint_provider == Some("tmdb"))
                .then(|| hint_provider_id.and_then(|s| s.parse::<i64>().ok()))
                .flatten()
        });
        let bangumi_id = ids.bangumi_id.or_else(|| {
            (hint_provider == Some("bangumi"))
                .then(|| hint_provider_id.and_then(|s| s.parse::<i64>().ok()))
                .flatten()
        });
        let tvmaze_id = (hint_provider == Some("tvmaze"))
            .then(|| hint_provider_id.and_then(|s| s.parse::<i64>().ok()))
            .flatten();

        let seasons: Vec<u32> = detail
            .episodes
            .iter()
            .map(|ep| ep.season_no.unwrap_or(1))
            .collect();
        let prefer_anime = should_prefer_anime(
            MediaKind::Series,
            &detail.summary.title,
            detail.summary.original_title.as_deref(),
        );

        let remote_eps = service
            .fetch_series_episodes(
                tmdb_id,
                bangumi_id,
                tvmaze_id,
                &detail.summary.title,
                detail.summary.original_title.as_deref(),
                &seasons,
                prefer_anime,
            )
            .await;
        if remote_eps.is_empty() {
            return Ok(0);
        }

        // 仅对本地实际存在且尚无本地剧照的单集并发下载剧照（最多 120 集，6 路并发，不阻塞大库扫库）
        let local_keys: std::collections::HashSet<(u32, u32)> = detail
            .episodes
            .iter()
            .filter_map(|ep| Some((ep.season_no.unwrap_or(1), ep.episode_no?)))
            .collect();
        let has_local_art_keys: std::collections::HashSet<(u32, u32)> = detail
            .episodes
            .iter()
            .filter(|ep| {
                is_local_art(ep.poster_path.as_deref()) && is_local_art(ep.backdrop_path.as_deref())
            })
            .filter_map(|ep| Some((ep.season_no.unwrap_or(1), ep.episode_no?)))
            .collect();
        let single_season = local_keys
            .iter()
            .filter_map(|(s, _)| (*s > 0).then_some(*s))
            .collect::<std::collections::HashSet<_>>()
            .len()
            == 1;

        let sem = std::sync::Arc::new(tokio::sync::Semaphore::new(6));
        let mut download_set = tokio::task::JoinSet::new();
        let mut scheduled_downloads = 0usize;
        let mut downloaded_map: std::collections::HashMap<usize, String> =
            std::collections::HashMap::new();

        for (idx, ep) in remote_eps.iter().enumerate() {
            let matches_local = local_keys.contains(&(ep.season_no, ep.episode_no))
                || (single_season
                    && ep.season_no == 1
                    && local_keys.iter().any(|(_, e)| *e == ep.episode_no));
            let already_has_local_art = has_local_art_keys.contains(&(ep.season_no, ep.episode_no))
                || (single_season
                    && ep.season_no == 1
                    && has_local_art_keys.iter().any(|(_, e)| *e == ep.episode_no));
            if matches_local && !already_has_local_art && scheduled_downloads < 120 {
                if let Some(ref url) = ep.still_url {
                    scheduled_downloads += 1;
                    let svc = service.clone();
                    let u = url.clone();
                    let permit_sem = sem.clone();
                    download_set.spawn(async move {
                        let _permit = permit_sem.acquire_owned().await;
                        let path = svc
                            .download_episode_still(&u)
                            .await
                            .map(|p| p.to_string_lossy().to_string());
                        (idx, path)
                    });
                }
            }
        }

        while let Some(joined) = download_set.join_next().await {
            if let Ok((idx, Some(local_path))) = joined {
                downloaded_map.insert(idx, local_path);
            }
        }

        let mut payloads = Vec::with_capacity(remote_eps.len());
        for (idx, ep) in remote_eps.into_iter().enumerate() {
            let still_path = downloaded_map.remove(&idx);
            payloads.push(EpisodeEnrichPayload {
                season_no: ep.season_no,
                episode_no: ep.episode_no,
                title: ep.title,
                original_title: ep.original_title,
                overview: ep.overview,
                poster_path: still_path.clone(),
                backdrop_path: still_path,
                rating: ep.rating,
                duration_ms: ep.duration_ms,
            });
        }

        self.library
            .apply_episode_enrich_batch(series_id, payloads)
            .await
    }

    async fn apply_outcome(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        outcome: EnrichOutcome,
        stats: &mut EnrichRunStats,
    ) -> Result<()> {
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                let provider = cand.provider.clone();
                let provider_id = cand.provider_id.clone();
                let art = service
                    .download_artwork(cand.poster_url.as_deref(), cand.backdrop_url.as_deref())
                    .await;
                let payload = payload_from_candidate(cand, art);
                self.library.apply_enrich_metadata(item_id, payload).await?;
                if let Ok(detail) = self.library.get_media_detail(item_id).await {
                    let _ = self
                        .sync_provider_genres_and_credits(
                            item_id,
                            detail.summary.kind,
                            &provider,
                            &provider_id,
                        )
                        .await;
                }
                stats.auto_applied += 1;
                let _ = self
                    .enrich_series_episodes(service, item_id, Some(&provider), Some(&provider_id))
                    .await;
            }
            EnrichOutcome::PendingReview(cands) => {
                let inputs: Vec<EnrichCandidateInput> = cands
                    .into_iter()
                    .map(|c| EnrichCandidateInput {
                        provider: c.provider,
                        provider_id: c.provider_id,
                        title: c.title,
                        original_title: c.original_title,
                        year: c.year,
                        overview: c.overview,
                        rating: c.rating,
                        poster_url: c.poster_url,
                        backdrop_url: c.backdrop_url,
                        confidence: c.confidence,
                    })
                    .collect();
                self.library.save_enrich_candidates(item_id, inputs).await?;
                stats.pending_review += 1;
            }
            EnrichOutcome::NoMatch => {
                stats.no_match += 1;
            }
        }
        Ok(())
    }

    /// 将刮削解析出的类型标签与演职员列表持久化到资料库（仅在列表非空时覆盖，不破坏既有有效数据）。
    pub async fn apply_enriched_genres_and_credits(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
        credits: Vec<CreditInput>,
    ) -> Result<()> {
        if !genres.is_empty() {
            self.library.upsert_item_genres(item_id, genres).await?;
        }
        if !credits.is_empty() {
            self.library.upsert_item_credits(item_id, credits).await?;
        }
        Ok(())
    }

    async fn sync_provider_genres_and_credits(
        &self,
        item_id: MediaItemId,
        kind: MediaKind,
        provider: &str,
        provider_id: &str,
    ) -> Result<()> {
        let mut genres = Vec::new();
        let mut credits = Vec::new();

        match provider {
            "tmdb" => {
                if let Some(key) = self
                    .credentials
                    .as_ref()
                    .and_then(|s| s.get(CRED_TMDB_API_KEY))
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                {
                    if let Ok((g, c)) = fetch_tmdb_genres_and_credits(
                        DEFAULT_TMDB_API_BASE,
                        &key,
                        kind,
                        provider_id,
                    )
                    .await
                    {
                        genres = g;
                        credits = c;
                    }
                }
            }
            "bangumi" => {
                let token = self
                    .credentials
                    .as_ref()
                    .and_then(|s| s.get(CRED_BANGUMI_TOKEN))
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty());
                if let Ok((g, c)) = fetch_bangumi_genres_and_credits(
                    DEFAULT_BANGUMI_API_BASE,
                    token.as_deref(),
                    provider_id,
                )
                .await
                {
                    genres = g;
                    credits = c;
                }
                if genres.is_empty() {
                    genres.push("Animation".to_string());
                }
            }
            "anilist" => {
                genres.push("Animation".to_string());
            }
            _ => {}
        }

        self.apply_enriched_genres_and_credits(item_id, genres, credits)
            .await
    }
}

/// 从 TMDB `/movie/{id}?append_to_response=credits` 或 `/tv/{id}?append_to_response=credits`
/// 响应 JSON 中提取类型标签与核心演职员列表。
pub fn parse_tmdb_detail_genres_and_credits(
    payload: &serde_json::Value,
) -> (Vec<String>, Vec<CreditInput>) {
    let mut genres = Vec::new();
    if let Some(arr) = payload.get("genres").and_then(|v| v.as_array()) {
        for g in arr {
            if let Some(name) = g
                .get("name")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                genres.push(name.to_string());
            }
        }
    }

    let mut credits = Vec::new();
    let credits_obj = payload.get("credits");
    if let Some(cast) = credits_obj
        .and_then(|c| c.get("cast"))
        .and_then(|v| v.as_array())
    {
        for (idx, member) in cast.iter().take(24).enumerate() {
            let Some(name) = member
                .get("name")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            else {
                continue;
            };
            credits.push(CreditInput {
                name: name.to_string(),
                original_name: member
                    .get("original_name")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty() && *s != name)
                    .map(str::to_string),
                tmdb_id: member.get("id").and_then(|v| v.as_i64()),
                biography: None,
                profile_image_path: member
                    .get("profile_path")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(|p| format!("{}/w185{p}", fira_enrich::DEFAULT_TMDB_IMAGE_BASE)),
                role: CreditRole::Actor,
                character_name: member
                    .get("character")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string),
                position: member
                    .get("order")
                    .and_then(|v| v.as_u64())
                    .map(|o| o as u32)
                    .unwrap_or(idx as u32),
            });
        }
    }

    if let Some(crew) = credits_obj
        .and_then(|c| c.get("crew"))
        .and_then(|v| v.as_array())
    {
        for (idx, member) in crew.iter().enumerate() {
            let Some(name) = member
                .get("name")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            else {
                continue;
            };
            let job = member
                .get("job")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .trim()
                .to_ascii_lowercase();
            let role = match job.as_str() {
                "director" => CreditRole::Director,
                "writer" | "screenplay" | "story" => CreditRole::Writer,
                "producer" | "executive producer" => CreditRole::Producer,
                _ => continue,
            };
            credits.push(CreditInput {
                name: name.to_string(),
                original_name: member
                    .get("original_name")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty() && *s != name)
                    .map(str::to_string),
                tmdb_id: member.get("id").and_then(|v| v.as_i64()),
                biography: None,
                profile_image_path: None,
                role,
                character_name: None,
                position: idx as u32,
            });
        }
    }

    (genres, credits)
}

/// 从 Bangumi `/v0/subjects/{id}` 与 `/v0/subjects/{id}/persons` JSON 中提取类型标签与主创人员。
pub fn parse_bangumi_subject_genres_and_credits(
    subject: &serde_json::Value,
    persons: &[serde_json::Value],
) -> (Vec<String>, Vec<CreditInput>) {
    let mut genres = Vec::new();
    if subject.get("type").and_then(|v| v.as_u64()) == Some(2) {
        genres.push("Animation".to_string());
    }
    if let Some(tags) = subject.get("tags").and_then(|v| v.as_array()) {
        for tag in tags.iter().take(6) {
            if let Some(name) = tag
                .get("name")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty() && s.chars().count() <= 12)
            {
                if !genres.iter().any(|g| g.eq_ignore_ascii_case(name)) {
                    genres.push(name.to_string());
                }
            }
        }
    }

    let mut credits = Vec::new();
    for (idx, person) in persons.iter().take(24).enumerate() {
        let Some(name) = person
            .get("name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let relation = person
            .get("relation")
            .and_then(|v| v.as_str())
            .unwrap_or_default();
        let role = if relation.contains("导演") || relation.contains("监督") {
            CreditRole::Director
        } else if relation.contains("脚本")
            || relation.contains("系列构成")
            || relation.contains("原作")
        {
            CreditRole::Writer
        } else if relation.contains("动画制作") || relation.contains("制作") {
            CreditRole::Studio
        } else if relation.contains("主演") || relation.contains("声优") {
            CreditRole::Actor
        } else {
            continue;
        };
        credits.push(CreditInput {
            name: name.to_string(),
            original_name: None,
            tmdb_id: None,
            biography: None,
            profile_image_path: None,
            role,
            character_name: None,
            position: idx as u32,
        });
    }

    (genres, credits)
}

async fn fetch_tmdb_genres_and_credits(
    api_base: &str,
    api_key: &str,
    kind: MediaKind,
    tmdb_id: &str,
) -> Result<(Vec<String>, Vec<CreditInput>)> {
    let seg = if kind == MediaKind::Series {
        "tv"
    } else {
        "movie"
    };
    let client = reqwest::Client::builder()
        .user_agent(fira_enrich::BANGUMI_USER_AGENT)
        .timeout(Duration::from_secs(6))
        .build()
        .map_err(|e| FiraError::internal(format!("tmdb detail client: {e}")))?;

    let is_bearer = api_key.starts_with("eyJ") || api_key.len() > 64;
    let url = if is_bearer {
        format!(
            "{}/{seg}/{tmdb_id}?language=zh-CN&append_to_response=credits",
            api_base.trim_end_matches('/')
        )
    } else {
        format!(
            "{}/{seg}/{tmdb_id}?language=zh-CN&append_to_response=credits&api_key={api_key}",
            api_base.trim_end_matches('/')
        )
    };
    let mut req = client.get(&url);
    if is_bearer {
        req = req.bearer_auth(api_key);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.without_url().to_string()))?;
    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("tmdb detail HTTP {}", resp.status().as_u16()),
        ));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Decode, e.without_url().to_string()))?;
    Ok(parse_tmdb_detail_genres_and_credits(&val))
}

async fn fetch_bangumi_genres_and_credits(
    api_base: &str,
    token: Option<&str>,
    subject_id: &str,
) -> Result<(Vec<String>, Vec<CreditInput>)> {
    let client = reqwest::Client::builder()
        .user_agent(fira_enrich::BANGUMI_USER_AGENT)
        .timeout(Duration::from_secs(6))
        .build()
        .map_err(|e| FiraError::internal(format!("bangumi detail client: {e}")))?;

    let subj_url = format!(
        "{}/v0/subjects/{subject_id}",
        api_base.trim_end_matches('/')
    );
    let mut req = client.get(&subj_url);
    if let Some(t) = token {
        req = req.bearer_auth(t);
    }
    let resp = req
        .send()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Network, e.without_url().to_string()))?;
    if !resp.status().is_success() {
        return Err(FiraError::new(
            ErrorCode::Network,
            format!("bangumi subject HTTP {}", resp.status().as_u16()),
        ));
    }
    let subject: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| FiraError::new(ErrorCode::Decode, e.without_url().to_string()))?;

    let persons_url = format!(
        "{}/v0/subjects/{subject_id}/persons",
        api_base.trim_end_matches('/')
    );
    let mut preq = client.get(&persons_url);
    if let Some(t) = token {
        preq = preq.bearer_auth(t);
    }
    let persons = match preq.send().await {
        Ok(pr) if pr.status().is_success() => pr
            .json::<Vec<serde_json::Value>>()
            .await
            .unwrap_or_default(),
        _ => Vec::new(),
    };
    Ok(parse_bangumi_subject_genres_and_credits(&subject, &persons))
}

fn payload_from_candidate(
    cand: EnrichCandidate,
    art: fira_enrich::DownloadedArtwork,
) -> EnrichApplyPayload {
    EnrichApplyPayload {
        title: Some(cand.title),
        original_title: cand.original_title,
        year: cand.year,
        overview: cand.overview,
        rating: cand.rating,
        poster_path: art.poster_path.map(|p| p.to_string_lossy().to_string()),
        backdrop_path: art.backdrop_path.map(|p| p.to_string_lossy().to_string()),
        tmdb_id: (cand.provider == "tmdb")
            .then(|| cand.provider_id.parse::<i64>().ok())
            .flatten(),
        bangumi_id: (cand.provider == "bangumi")
            .then(|| cand.provider_id.parse::<i64>().ok())
            .flatten(),
        accepted_candidate_id: None,
    }
}

fn should_prefer_anime(kind: MediaKind, title: &str, original: Option<&str>) -> bool {
    if kind == MediaKind::Movie {
        return contains_kana(title) || original.is_some_and(contains_kana);
    }
    true
}

fn contains_kana(s: &str) -> bool {
    s.chars()
        .any(|c| ('\u{3040}'..='\u{309F}').contains(&c) || ('\u{30A0}'..='\u{30FF}').contains(&c))
}

struct ParsedManualMatch {
    provider: String,
    provider_id: String,
    kind: MediaKind,
}

struct ParsedManualQuery {
    title: String,
    year: Option<i32>,
    kind: MediaKind,
}

fn parse_manual_match_setting(raw: &str, fallback_kind: MediaKind) -> Option<ParsedManualMatch> {
    let val: serde_json::Value = serde_json::from_str(raw).ok()?;
    let provider = val
        .get("provider")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())?
        .to_ascii_lowercase();
    let provider_id = val
        .get("provider_id")
        .and_then(|v| {
            v.as_str()
                .map(str::to_string)
                .or_else(|| v.as_i64().map(|n| n.to_string()))
        })
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())?;
    let kind = val
        .get("media_kind")
        .or_else(|| val.get("kind"))
        .and_then(|v| v.as_str())
        .and_then(MediaKind::parse)
        .unwrap_or(fallback_kind);
    Some(ParsedManualMatch {
        provider,
        provider_id,
        kind,
    })
}

fn parse_manual_query_setting(raw: &str, fallback_kind: MediaKind) -> Option<ParsedManualQuery> {
    if let Ok(val) = serde_json::from_str::<serde_json::Value>(raw) {
        if let Some(obj) = val.as_object() {
            let title = obj
                .get("title")
                .or_else(|| obj.get("query"))
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())?
                .to_string();
            let year = obj
                .get("year")
                .and_then(|v| {
                    v.as_i64()
                        .map(|n| n as i32)
                        .or_else(|| v.as_str().and_then(|s| s.trim().parse::<i32>().ok()))
                })
                .filter(|y| (1880..=2100).contains(y));
            let kind = obj
                .get("kind")
                .or_else(|| obj.get("media_kind"))
                .and_then(|v| v.as_str())
                .and_then(MediaKind::parse)
                .unwrap_or(fallback_kind);
            return Some(ParsedManualQuery { title, year, kind });
        }
    }
    let plain = raw.trim();
    if plain.is_empty() {
        return None;
    }
    Some(ParsedManualQuery {
        title: plain.to_string(),
        year: None,
        kind: fallback_kind,
    })
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::routing::get;
    use axum::{Json, Router};
    use fira_enrich::{AniListClient, ImdbSuggestClient, ItunesClient, TvMazeClient};
    use std::collections::BTreeMap;
    use std::path::Path;

    const TINY_PNG: &[u8] = &[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44,
        0x52, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x01, 0x08, 0x02, 0x00, 0x00, 0x00, 0x7B,
        0x40, 0xE8, 0xDD, 0x00, 0x00, 0x00, 0x0F, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8,
        0xCF, 0xC0, 0xC0, 0xF0, 0x9F, 0x01, 0x00, 0x07, 0xFF, 0x01, 0xFF, 0x01, 0x7F, 0x89, 0xA7,
        0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ];

    #[tokio::test]
    async fn episode_stills_populate_from_local_sidecar_and_tmdb_online_enrichment() {
        let dir = std::env::temp_dir().join(format!(
            "fira_ep_stills_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let show_dir = dir.join("media").join("Frieren");
        std::fs::create_dir_all(&show_dir).unwrap();

        // Ep1 有本地 `<ep_stem>-thumb.png` 侧车；Ep2 无侧车，等待 TMDB 在线刮削补全剧照与剧情
        std::fs::write(show_dir.join("poster.png"), TINY_PNG).unwrap();
        std::fs::write(show_dir.join("Frieren.S01E01.mkv"), b"ep1").unwrap();
        std::fs::write(show_dir.join("Frieren.S01E01-thumb.png"), TINY_PNG).unwrap();
        std::fs::write(show_dir.join("Frieren.S01E02.mkv"), b"ep2").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "TV".into(),
                addresses: vec![dir.join("media").to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let series_list = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap();
        let series_id = series_list[0].id;
        let before = core.library().get_media_detail(series_id).await.unwrap();
        assert_eq!(before.episodes.len(), 2);

        // Ep1 已命中本地 -thumb.png，Ep2 尚未被父目录 poster.png 污染
        let ep1_before = before
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(1))
            .unwrap();
        assert!(ep1_before
            .poster_path
            .as_deref()
            .unwrap()
            .ends_with("Frieren.S01E01-thumb.png"));
        let ep2_before = before
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(2))
            .unwrap();
        assert!(ep2_before.poster_path.is_none());

        // 启动本地 Mock TMDB 季分集与剧照图片服务
        let app = Router::new()
            .route(
                "/3/tv/209867/season/1",
                get(|| async {
                    Json(serde_json::json!({
                        "episodes": [
                            {
                                "season_number": 1,
                                "episode_number": 1,
                                "name": "冒险的终点",
                                "overview": "勇者一行结束了十年讨伐之旅。",
                                "still_path": "/ep1_still.png",
                                "vote_average": 8.9,
                                "runtime": 28
                            },
                            {
                                "season_number": 1,
                                "episode_number": 2,
                                "name": "没必要是魔法",
                                "overview": "芙莉莲带着菲伦踏上新旅程。",
                                "still_path": "/ep2_still.png",
                                "vote_average": 8.7,
                                "runtime": 24
                            }
                        ]
                    }))
                }),
            )
            .route("/img/w500/ep1_still.png", get(|| async { TINY_PNG }))
            .route("/img/w500/ep2_still.png", get(|| async { TINY_PNG }));

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let http = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("http://{addr}/3"),
            format!("http://{addr}/img"),
            Some("mock-tmdb-key".to_string()),
            http.clone(),
        )
        .unwrap();
        let artwork = ArtworkCache::new(dir.join("data").join("artwork")).unwrap();
        let service = EnrichService::with_all_clients(
            tmdb,
            BangumiClient::disabled(),
            ItunesClient::disabled(),
            TvMazeClient::disabled(),
            AniListClient::disabled(),
            ImdbSuggestClient::disabled(),
            artwork,
        );

        let updated = core
            .enrich_series_episodes(&service, series_id, Some("tmdb"), Some("209867"))
            .await
            .unwrap();
        assert_eq!(updated, 2);

        let after = core.library().get_media_detail(series_id).await.unwrap();
        let ep1_after = after
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(1))
            .unwrap();
        assert_eq!(ep1_after.title, "冒险的终点");
        assert!(ep1_after
            .poster_path
            .as_deref()
            .unwrap()
            .ends_with("Frieren.S01E01-thumb.png"));

        let ep2_after = after
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(2))
            .unwrap();
        assert_eq!(ep2_after.title, "没必要是魔法");
        assert_eq!(
            ep2_after.overview.as_deref(),
            Some("芙莉莲带着菲伦踏上新旅程。")
        );
        let cached_still = ep2_after.poster_path.as_deref().expect("ep2 poster_path");
        assert!(cached_still.ends_with(".webp"));
        assert!(Path::new(cached_still).is_file());
        assert_eq!(ep2_after.backdrop_path.as_deref(), Some(cached_still));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn episode_stills_merge_bangumi_cn_overview_with_tvmaze_stills() {
        let dir = std::env::temp_dir().join(format!(
            "fira_ep_bgm_tvmaze_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let show_dir = dir.join("media").join("Frieren");
        std::fs::create_dir_all(&show_dir).unwrap();
        std::fs::write(show_dir.join("Frieren.S01E01.mkv"), b"ep1").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Anime".into(),
                addresses: vec![dir.join("media").to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let series_id = core
            .library()
            .list_media(Some(MediaKind::Series), 10, 0)
            .await
            .unwrap()[0]
            .id;

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let still_url = format!("http://{addr}/tvmaze/ep1.png");
        let app = Router::new()
            .route(
                "/v0/episodes",
                get(|| async {
                    Json(serde_json::json!({
                        "data": [{
                            "ep": 1,
                            "sort": 1,
                            "type": 0,
                            "name": "冒険の終わり",
                            "name_cn": "冒险的终点",
                            "desc": "魔王被讨伐后的告别。",
                            "duration_seconds": 1680
                        }]
                    }))
                }),
            )
            .route(
                "/search/shows",
                get(|| async {
                    Json(serde_json::json!([{
                        "score": 1.0,
                        "show": {
                            "id": 777,
                            "name": "Frieren",
                            "premiered": "2023-09-29"
                        }
                    }]))
                }),
            )
            .route(
                "/shows/777/episodes",
                get({
                    let still_url = still_url.clone();
                    move || {
                        let still_url = still_url.clone();
                        async move {
                            Json(serde_json::json!([{
                                "season": 1,
                                "number": 1,
                                "name": "The Journey's End",
                                "summary": "<p>English summary</p>",
                                "runtime": 28,
                                "image": {
                                    "medium": still_url,
                                    "original": still_url
                                }
                            }]))
                        }
                    }
                }),
            )
            .route("/tvmaze/ep1.png", get(|| async { TINY_PNG }));

        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let http = reqwest::Client::new();
        let bgm =
            BangumiClient::with_endpoint(format!("http://{addr}"), None, http.clone()).unwrap();
        let tvmaze = TvMazeClient::with_endpoint(format!("http://{addr}"), http.clone()).unwrap();
        let artwork = ArtworkCache::new(dir.join("data").join("artwork")).unwrap();
        let service = EnrichService::with_all_clients(
            TmdbClient::new(None).unwrap(),
            bgm,
            ItunesClient::disabled(),
            tvmaze,
            AniListClient::disabled(),
            ImdbSuggestClient::disabled(),
            artwork,
        );

        let updated = core
            .enrich_series_episodes(&service, series_id, Some("bangumi"), Some("400602"))
            .await
            .unwrap();
        assert_eq!(updated, 1);

        let after = core.library().get_media_detail(series_id).await.unwrap();
        let ep1 = &after.episodes[0];
        assert_eq!(ep1.title, "冒险的终点");
        assert_eq!(ep1.overview.as_deref(), Some("魔王被讨伐后的告别。"));
        let still = ep1.poster_path.as_deref().expect("tvmaze still cached");
        assert!(still.ends_with(".webp"));
        assert!(Path::new(still).is_file());
        assert_eq!(ep1.backdrop_path.as_deref(), Some(still));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn enrich_media_item_honors_manual_query_and_manual_match_and_clears_overrides() {
        let dir = std::env::temp_dir().join(format!(
            "fira_fix_match_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Mysterious.Clip.2001.mkv"), b"movie").unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let item_id = core
            .library()
            .list_media(Some(MediaKind::Movie), 10, 0)
            .await
            .unwrap()[0]
            .id;

        let app = Router::new()
            .route(
                "/3/search/movie",
                get(
                    |axum::extract::Query(params): axum::extract::Query<
                        std::collections::HashMap<String, String>,
                    >| async move {
                        let q = params.get("query").cloned().unwrap_or_default();
                        if q.contains("Interstellar") {
                            Json(serde_json::json!({
                                "results": [{
                                    "id": 157336,
                                    "title": "星际穿越",
                                    "original_title": "Interstellar",
                                    "release_date": "2014-11-05",
                                    "overview": "穿越虫洞寻找新家园。",
                                    "vote_average": 8.4,
                                    "poster_path": "/interstellar.png"
                                }]
                            }))
                        } else {
                            Json(serde_json::json!({ "results": [] }))
                        }
                    },
                ),
            )
            .route(
                "/3/movie/603",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 603,
                        "title": "黑客帝国",
                        "original_title": "The Matrix",
                        "release_date": "1999-03-30",
                        "overview": "红药丸还是蓝药丸。",
                        "vote_average": 8.2,
                        "poster_path": "/matrix.png"
                    }))
                }),
            )
            .route(
                "/3/find/tt0133093",
                get(|| async {
                    Json(serde_json::json!({
                        "movie_results": [{
                            "id": 603,
                            "title": "黑客帝国 IMDb",
                            "original_title": "The Matrix",
                            "release_date": "1999-03-30",
                            "overview": "通过 IMDb ID 精确匹配。",
                            "vote_average": 8.7
                        }],
                        "tv_results": []
                    }))
                }),
            )
            .route(
                "/v0/subjects/400602",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 400602,
                        "name": "葬送のフリーレン",
                        "name_cn": "葬送的芙莉莲",
                        "summary": "打倒魔王之后的故事。",
                        "date": "2023-09-29",
                        "rating": { "score": 8.8 }
                    }))
                }),
            )
            .route("/img/w500/interstellar.png", get(|| async { TINY_PNG }))
            .route("/img/w500/matrix.png", get(|| async { TINY_PNG }));

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let http = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("http://{addr}/3"),
            format!("http://{addr}/img"),
            Some("mock-key".to_string()),
            http.clone(),
        )
        .unwrap();
        let bgm =
            BangumiClient::with_endpoint(format!("http://{addr}"), None, http.clone()).unwrap();
        let artwork = ArtworkCache::new(dir.join("data").join("artwork")).unwrap();
        let service = EnrichService::with_all_clients(
            tmdb,
            bgm,
            ItunesClient::disabled(),
            TvMazeClient::disabled(),
            AniListClient::disabled(),
            ImdbSuggestClient::disabled(),
            artwork,
        );

        // Case 1: enrich.manual_query.{id} overrides title/year and gets consumed
        let qkey = format!("enrich.manual_query.{}", item_id.0);
        core.library()
            .set_setting(
                qkey.clone(),
                serde_json::json!({ "title": "Interstellar", "year": 2014, "kind": "movie" })
                    .to_string(),
            )
            .await
            .unwrap();
        let stats1 = core
            .enrich_media_item_with_service(item_id, &service)
            .await
            .unwrap();
        assert_eq!(stats1.auto_applied, 1);
        assert!(core.library().get_setting(qkey).await.unwrap().is_none());
        let after1 = core.library().get_media_detail(item_id).await.unwrap();
        assert_eq!(after1.summary.title, "星际穿越");
        assert_eq!(after1.summary.year, Some(2014));

        // Case 2: enrich.manual_match.{id} direct TMDB ID lookup
        let mkey = format!("enrich.manual_match.{}", item_id.0);
        core.library()
            .set_setting(
                mkey.clone(),
                serde_json::json!({ "provider": "tmdb", "provider_id": "603", "media_kind": "movie" })
                    .to_string(),
            )
            .await
            .unwrap();
        let stats2 = core
            .enrich_media_item_with_service(item_id, &service)
            .await
            .unwrap();
        assert_eq!(stats2.auto_applied, 1);
        assert!(core
            .library()
            .get_setting(mkey.clone())
            .await
            .unwrap()
            .is_none());
        let after2 = core.library().get_media_detail(item_id).await.unwrap();
        assert_eq!(after2.summary.title, "黑客帝国");
        assert_eq!(after2.summary.year, Some(1999));

        // Case 3: enrich.manual_match.{id} direct IMDb ID lookup via TMDB /find
        core.library()
            .set_setting(
                mkey.clone(),
                serde_json::json!({ "provider": "imdb", "provider_id": "tt0133093", "media_kind": "movie" })
                    .to_string(),
            )
            .await
            .unwrap();
        let stats3 = core
            .enrich_media_item_with_service(item_id, &service)
            .await
            .unwrap();
        assert_eq!(stats3.auto_applied, 1);
        let after3 = core.library().get_media_detail(item_id).await.unwrap();
        assert_eq!(after3.summary.title, "黑客帝国 IMDb");

        // Case 4: enrich.manual_match.{id} direct Bangumi subject lookup
        core.library()
            .set_setting(
                mkey.clone(),
                serde_json::json!({ "provider": "bangumi", "provider_id": "400602", "media_kind": "series" })
                    .to_string(),
            )
            .await
            .unwrap();
        let stats4 = core
            .enrich_media_item_with_service(item_id, &service)
            .await
            .unwrap();
        assert_eq!(stats4.auto_applied, 1);
        let after4 = core.library().get_media_detail(item_id).await.unwrap();
        assert_eq!(after4.summary.title, "葬送的芙莉莲");
        assert_eq!(after4.summary.year, Some(2023));

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
