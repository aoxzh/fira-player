// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 元数据刮削装配：串联 `CredentialStore`、`fira-enrich`、`ArtworkCache` 与 `fira-library` 候选队列。

use crate::FiraCore;
use fira_enrich::{
    ArtworkCache, BangumiClient, EnrichCandidate, EnrichOutcome, EnrichQuery, EnrichService,
    TmdbClient,
};
use fira_library::{EnrichApplyPayload, EnrichCandidateInput};
use fira_types::*;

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
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    /// 批量刮削片库中尚未补全元数据或海报的顶层电影/剧集条目。
    pub async fn enrich_library(&self, limit: u32) -> Result<EnrichRunStats> {
        let items = self.library.list_items_needing_enrich(limit).await?;
        if items.is_empty() {
            return Ok(EnrichRunStats::default());
        }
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
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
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
                let art = service
                    .download_artwork(cand.poster_url.as_deref(), cand.backdrop_url.as_deref())
                    .await;
                let payload = payload_from_candidate(cand, art);
                self.library.apply_enrich_metadata(item_id, payload).await?;
                stats.auto_applied += 1;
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
