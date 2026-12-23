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
    pub async fn enrich_media_item(&self, item_id: MediaItemId) -> Result<EnrichRunStats> {
        let detail = self.library.get_media_detail(item_id).await?;
        let service = self.build_enrich_service()?;
        let query = EnrichQuery {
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
        };

        let outcome = service.enrich_one(&query).await?;
        let mut stats = EnrichRunStats {
            processed: 1,
            ..Default::default()
        };
        self.apply_outcome(&service, item_id, outcome, &mut stats)
            .await?;
        if detail.summary.kind == MediaKind::Series {
            let updated_eps = self
                .enrich_series_episodes(&service, item_id, None, None)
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
    async fn enrich_series_episodes(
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
        // 若所有分集均已有剧情简介且均有剧照，则跳过重复联网请求
        let needs_ep_enrich = detail.episodes.iter().any(|ep| {
            ep.overview.as_deref().is_none_or(|s| s.trim().is_empty())
                || ep
                    .backdrop_path
                    .as_deref()
                    .is_none_or(|s| s.trim().is_empty())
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

        // 仅对本地实际存在的单集下载剧照（避免为 1000 集远端列表无谓下载）
        let local_keys: std::collections::HashSet<(u32, u32)> = detail
            .episodes
            .iter()
            .filter_map(|ep| Some((ep.season_no.unwrap_or(1), ep.episode_no?)))
            .collect();
        let single_season = local_keys
            .iter()
            .filter_map(|(s, _)| (*s > 0).then_some(*s))
            .collect::<std::collections::HashSet<_>>()
            .len()
            == 1;

        let mut payloads = Vec::with_capacity(remote_eps.len());
        let mut downloaded_stills = 0usize;
        for ep in remote_eps {
            let matches_local = local_keys.contains(&(ep.season_no, ep.episode_no))
                || (single_season
                    && ep.season_no == 1
                    && local_keys.iter().any(|(_, e)| *e == ep.episode_no));
            let backdrop_path = if matches_local && downloaded_stills < 24 {
                if let Some(ref url) = ep.still_url {
                    let cached = service.download_episode_still(url).await;
                    if cached.is_some() {
                        downloaded_stills += 1;
                    }
                    cached.map(|p| p.to_string_lossy().to_string())
                } else {
                    None
                }
            } else {
                None
            };
            payloads.push(EpisodeEnrichPayload {
                season_no: ep.season_no,
                episode_no: ep.episode_no,
                title: ep.title,
                original_title: ep.original_title,
                overview: ep.overview,
                backdrop_path,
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
