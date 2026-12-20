// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player（焰狮影院）在线元数据刮削引擎。
//!
//! 整合 TMDB（电影/剧集）、Bangumi（番剧动画）、提供方级熔断器、确定性置信度打分器
//! 与本地 WebP 艺术图缓存，供 `fira-core` 按需触发自动应用或进入待确认队列。

pub mod artwork;
pub mod bangumi;
pub mod circuit;
pub mod tmdb;

pub use artwork::{
    sha256_hex, transcode_to_webp, ArtworkCache, ArtworkKind, BACKDROP_MAX_WIDTH, MAX_IMAGE_BYTES,
    POSTER_MAX_WIDTH,
};
pub use bangumi::{BangumiClient, BANGUMI_USER_AGENT, DEFAULT_BANGUMI_API_BASE};
pub use circuit::{CircuitBreaker, CircuitState, DEFAULT_COOLDOWN, DEFAULT_FAILURE_THRESHOLD};
pub use tmdb::{TmdbClient, DEFAULT_TMDB_API_BASE, DEFAULT_TMDB_IMAGE_BASE};

use ferrous_opencc::config::BuiltinConfig;
use ferrous_opencc::OpenCC;
use fira_types::{ErrorCode, FiraError, MediaItemId, MediaKind, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::{Arc, OnceLock};
use tokio::sync::Semaphore;

/// 自动应用置信度阈值（`confidence >= 0.85` 自动写库）。
pub const AUTO_APPLY_THRESHOLD: f32 = 0.85;

/// 待人工确认队列最低置信度阈值（`0.50 <= confidence < 0.85`）。
pub const REVIEW_THRESHOLD: f32 = 0.50;

/// 进入待人工确认队列的最大候选数。
pub const MAX_REVIEW_CANDIDATES: usize = 5;

/// 批量刮削默认并发度上限。
pub const DEFAULT_CONCURRENCY: usize = 4;

/// 发起元数据刮削时的本地条目查询参数。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EnrichQuery {
    /// 本机影视条目 ID。
    pub item_id: MediaItemId,
    /// 条目类型（通常为电影或剧集）。
    pub kind: MediaKind,
    /// 本地解析出的主标题。
    pub title: String,
    /// 可选原名 / 副标题。
    pub original_title: Option<String>,
    /// 可选发行/首播年份。
    pub year: Option<i32>,
    /// 是否优先检索 Bangumi（番剧库或含动漫特征时置为 `true`）。
    pub prefer_anime: bool,
}

/// 单个提供方返回的未打分标准化候选。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichMatch {
    /// 提供方标识（`tmdb` / `bangumi`）。
    pub provider: String,
    /// 提供方内部唯一 ID。
    pub provider_id: String,
    /// 标准化主标题（优先中文译名）。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 远端海报图片 URL。
    pub poster_url: Option<String>,
    /// 远端横幅剧照 URL。
    pub backdrop_url: Option<String>,
}

/// 经置信度打分后的刮削候选。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EnrichCandidate {
    /// 提供方标识（`tmdb` / `bangumi`）。
    pub provider: String,
    /// 提供方内部唯一 ID。
    pub provider_id: String,
    /// 标准化主标题。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 远端海报图片 URL。
    pub poster_url: Option<String>,
    /// 远端横幅剧照 URL。
    pub backdrop_url: Option<String>,
    /// 匹配置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

impl EnrichCandidate {
    /// 由原始 [`EnrichMatch`] 与置信度构造候选。
    pub fn from_match(matched: EnrichMatch, confidence: f32) -> Self {
        Self {
            provider: matched.provider,
            provider_id: matched.provider_id,
            title: matched.title,
            original_title: matched.original_title,
            year: matched.year,
            overview: matched.overview,
            rating: matched.rating,
            poster_url: matched.poster_url,
            backdrop_url: matched.backdrop_url,
            confidence: confidence.clamp(0.0, 1.0),
        }
    }
}

/// 单条刮削任务的最终决策结果。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum EnrichOutcome {
    /// 高置信度（`>= 0.85`），可直接自动应用。
    AutoApplied(EnrichCandidate),
    /// 中等置信度（`0.50..0.85`），写入待人工确认队列（最多 5 条）。
    PendingReview(Vec<EnrichCandidate>),
    /// 无达到阈值的候选结果。
    NoMatch,
}

/// 本地 WebP 海报与剧照下载缓存结果。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadedArtwork {
    /// 已缓存的本地 WebP 海报路径。
    pub poster_path: Option<PathBuf>,
    /// 已缓存的本地 WebP 横幅剧照路径。
    pub backdrop_path: Option<PathBuf>,
}

/// 批量刮削中单个条目的输出。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct BatchEnrichItem {
    /// 对应条目 ID。
    pub item_id: MediaItemId,
    /// 刮削决策结果。
    pub outcome: EnrichOutcome,
}

/// 元数据刮削统一服务（可廉价克隆并在异步任务间共享）。
#[derive(Clone)]
pub struct EnrichService {
    inner: Arc<EnrichServiceInner>,
}

struct EnrichServiceInner {
    tmdb: TmdbClient,
    bangumi: BangumiClient,
    tmdb_breaker: CircuitBreaker,
    bangumi_breaker: CircuitBreaker,
    artwork: ArtworkCache,
    semaphore: Semaphore,
}

impl std::fmt::Debug for EnrichService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("EnrichService")
            .field("tmdb", &self.inner.tmdb)
            .field("bangumi", &self.inner.bangumi)
            .field("tmdb_state", &self.inner.tmdb_breaker.state())
            .field("bangumi_state", &self.inner.bangumi_breaker.state())
            .field("artwork_root", &self.inner.artwork.root())
            .finish()
    }
}

impl EnrichService {
    /// 使用默认熔断器（阈值 3、冷却 60 秒）与默认并发上限（4）创建服务。
    pub fn new(tmdb: TmdbClient, bangumi: BangumiClient, artwork: ArtworkCache) -> Self {
        Self::with_breakers(
            tmdb,
            bangumi,
            CircuitBreaker::with_defaults("tmdb"),
            CircuitBreaker::with_defaults("bangumi"),
            artwork,
            DEFAULT_CONCURRENCY,
        )
    }

    /// 使用自定义熔断策略与并发上限创建服务。
    pub fn with_breakers(
        tmdb: TmdbClient,
        bangumi: BangumiClient,
        tmdb_breaker: CircuitBreaker,
        bangumi_breaker: CircuitBreaker,
        artwork: ArtworkCache,
        max_concurrency: usize,
    ) -> Self {
        Self {
            inner: Arc::new(EnrichServiceInner {
                tmdb,
                bangumi,
                tmdb_breaker,
                bangumi_breaker,
                artwork,
                semaphore: Semaphore::new(max_concurrency.max(1)),
            }),
        }
    }

    /// 获取 TMDB 熔断器引用。
    pub fn tmdb_breaker(&self) -> &CircuitBreaker {
        &self.inner.tmdb_breaker
    }

    /// 获取 Bangumi 熔断器引用。
    pub fn bangumi_breaker(&self) -> &CircuitBreaker {
        &self.inner.bangumi_breaker
    }

    /// 获取本地艺术图缓存引用。
    pub fn artwork(&self) -> &ArtworkCache {
        &self.inner.artwork
    }

    /// 获取 TMDB 客户端引用。
    pub fn tmdb(&self) -> &TmdbClient {
        &self.inner.tmdb
    }

    /// 获取 Bangumi 客户端引用。
    pub fn bangumi(&self) -> &BangumiClient {
        &self.inner.bangumi
    }

    /// 对单个影视条目执行在线刮削与置信度决策。
    pub async fn enrich_one(&self, query: &EnrichQuery) -> Result<EnrichOutcome> {
        let _permit = self
            .inner
            .semaphore
            .acquire()
            .await
            .map_err(|_| FiraError::internal("enrich concurrency semaphore closed"))?;

        let mut raw_matches: Vec<EnrichMatch> = Vec::new();
        let search_title = query.title.trim();
        if search_title.is_empty() {
            return Ok(EnrichOutcome::NoMatch);
        }

        if query.prefer_anime {
            self.collect_bangumi(search_title, &mut raw_matches).await;
            let best_so_far = raw_matches
                .iter()
                .map(|m| score_candidate(query, m))
                .fold(0.0_f32, f32::max);
            if best_so_far < AUTO_APPLY_THRESHOLD && self.inner.tmdb.is_configured() {
                self.collect_tmdb(query, &mut raw_matches).await;
            }
        } else {
            if self.inner.tmdb.is_configured() {
                self.collect_tmdb(query, &mut raw_matches).await;
            }
            let best_so_far = raw_matches
                .iter()
                .map(|m| score_candidate(query, m))
                .fold(0.0_f32, f32::max);
            // 当 TMDB 未配置，或剧集/番剧在 TMDB 未达到自动应用阈值时，尝试 Bangumi 回退。
            let should_try_bangumi = self.inner.bangumi.is_enabled()
                && (!self.inner.tmdb.is_configured()
                    || (query.kind == MediaKind::Series && best_so_far < AUTO_APPLY_THRESHOLD));
            if should_try_bangumi {
                self.collect_bangumi(search_title, &mut raw_matches).await;
            }
        }

        Ok(classify_matches(query, raw_matches))
    }

    /// 批量并发刮削（受内部 `Semaphore` 并发度控制，返回顺序与输入一致）。
    pub async fn enrich_batch(&self, queries: Vec<EnrichQuery>) -> Vec<BatchEnrichItem> {
        let total = queries.len();
        let mut results: Vec<Option<BatchEnrichItem>> = vec![None; total];
        let mut set = tokio::task::JoinSet::new();

        for (idx, query) in queries.into_iter().enumerate() {
            let svc = self.clone();
            set.spawn(async move {
                let item_id = query.item_id;
                let outcome = match svc.enrich_one(&query).await {
                    Ok(out) => out,
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_enrich",
                            item_id = %item_id,
                            error = %err,
                            "enrich_one failed in batch"
                        );
                        EnrichOutcome::NoMatch
                    }
                };
                (idx, BatchEnrichItem { item_id, outcome })
            });
        }

        while let Some(joined) = set.join_next().await {
            if let Ok((idx, item)) = joined {
                if let Some(slot) = results.get_mut(idx) {
                    *slot = Some(item);
                }
            }
        }

        results.into_iter().flatten().collect()
    }

    /// 并发下载海报与横幅剧照并转码写入本地 WebP 缓存。
    pub async fn download_artwork(
        &self,
        poster_url: Option<&str>,
        backdrop_url: Option<&str>,
    ) -> DownloadedArtwork {
        let poster_fut = async {
            let url = poster_url?.trim();
            if url.is_empty() {
                return None;
            }
            match self
                .inner
                .artwork
                .fetch_and_cache(ArtworkKind::Poster, url)
                .await
            {
                Ok(path) => Some(path),
                Err(err) => {
                    tracing::warn!(
                        target: "fira_enrich::artwork",
                        error = %err,
                        "poster download/transcode failed"
                    );
                    None
                }
            }
        };

        let backdrop_fut = async {
            let url = backdrop_url?.trim();
            if url.is_empty() {
                return None;
            }
            match self
                .inner
                .artwork
                .fetch_and_cache(ArtworkKind::Backdrop, url)
                .await
            {
                Ok(path) => Some(path),
                Err(err) => {
                    tracing::warn!(
                        target: "fira_enrich::artwork",
                        error = %err,
                        "backdrop download/transcode failed"
                    );
                    None
                }
            }
        };

        let (poster_path, backdrop_path) = tokio::join!(poster_fut, backdrop_fut);
        DownloadedArtwork {
            poster_path,
            backdrop_path,
        }
    }

    async fn collect_tmdb(&self, query: &EnrichQuery, out: &mut Vec<EnrichMatch>) {
        if !self.inner.tmdb_breaker.allow_request() {
            tracing::debug!(
                target: "fira_enrich",
                "skipping TMDB query because circuit breaker is open"
            );
            return;
        }
        match self
            .inner
            .tmdb
            .search(query.kind, &query.title, query.year)
            .await
        {
            Ok(mut hits) => {
                self.inner.tmdb_breaker.record_success();
                // 若带年份未命中，再做一次不带年份的宽泛检索（避免本地文件名年份误差导致漏刮）。
                if hits.is_empty() && query.year.is_some() {
                    if let Ok(fallback_hits) =
                        self.inner.tmdb.search(query.kind, &query.title, None).await
                    {
                        hits = fallback_hits;
                    }
                }
                out.extend(hits);
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.tmdb_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "TMDB search failed"
                );
            }
        }
    }

    async fn collect_bangumi(&self, title: &str, out: &mut Vec<EnrichMatch>) {
        if !self.inner.bangumi.is_enabled() {
            return;
        }
        if !self.inner.bangumi_breaker.allow_request() {
            tracing::debug!(
                target: "fira_enrich",
                "skipping Bangumi query because circuit breaker is open"
            );
            return;
        }
        match self.inner.bangumi.search_anime(title, 8).await {
            Ok(hits) => {
                self.inner.bangumi_breaker.record_success();
                out.extend(hits);
            }
            Err(err) => {
                if should_trip_circuit(&err) {
                    self.inner.bangumi_breaker.record_failure();
                }
                tracing::warn!(
                    target: "fira_enrich",
                    code = err.code.as_str(),
                    error = %err.message,
                    "Bangumi search failed"
                );
            }
        }
    }
}

fn should_trip_circuit(err: &FiraError) -> bool {
    matches!(
        err.code,
        ErrorCode::Network | ErrorCode::RateLimited | ErrorCode::Internal
    )
}

/// 将原始提供方候选列表按置信度打分、去重并归类为 [`EnrichOutcome`]。
pub fn classify_matches(query: &EnrichQuery, matches: Vec<EnrichMatch>) -> EnrichOutcome {
    let mut seen: HashSet<(String, String)> = HashSet::new();
    let mut scored: Vec<EnrichCandidate> = Vec::new();

    for m in matches {
        if !seen.insert((m.provider.clone(), m.provider_id.clone())) {
            continue;
        }
        let confidence = score_candidate(query, &m);
        scored.push(EnrichCandidate::from_match(m, confidence));
    }

    scored.sort_by(|a, b| {
        b.confidence
            .total_cmp(&a.confidence)
            .then_with(|| a.provider.cmp(&b.provider))
            .then_with(|| a.provider_id.cmp(&b.provider_id))
    });

    let Some(best) = scored.first() else {
        return EnrichOutcome::NoMatch;
    };

    if best.confidence >= AUTO_APPLY_THRESHOLD {
        if let Some(top) = scored.into_iter().next() {
            return EnrichOutcome::AutoApplied(top);
        }
        return EnrichOutcome::NoMatch;
    }

    let review: Vec<EnrichCandidate> = scored
        .into_iter()
        .filter(|c| c.confidence >= REVIEW_THRESHOLD)
        .take(MAX_REVIEW_CANDIDATES)
        .collect();

    if review.is_empty() {
        EnrichOutcome::NoMatch
    } else {
        EnrichOutcome::PendingReview(review)
    }
}

/// 确定性置信度打分器（`0.0..=1.0`）。
///
/// 规则：
/// - 同时比较规范化（简繁归一、小写、去标点空白）的 `title` 与 `original_title`；
/// - 完全匹配标题 + 相同年份：`>= 0.92`（实际 `0.96`）；
/// - 完全匹配标题 + 缺少年份：`~0.86`；
/// - 子串包含 / 模糊拼写：`~0.60..0.78`（进入待确认队列）；
/// - 年份偏差 `>= 2` 年给予显著惩罚，防止同名翻拍误自动套用。
pub fn score_candidate(query: &EnrichQuery, candidate: &EnrichMatch) -> f32 {
    let mut query_titles: Vec<String> = Vec::with_capacity(2);
    let qt = normalize_title(&query.title);
    if !qt.is_empty() {
        query_titles.push(qt);
    }
    if let Some(ref orig) = query.original_title {
        let qo = normalize_title(orig);
        if !qo.is_empty() && !query_titles.iter().any(|x| x == &qo) {
            query_titles.push(qo);
        }
    }

    let mut cand_titles: Vec<String> = Vec::with_capacity(2);
    let ct = normalize_title(&candidate.title);
    if !ct.is_empty() {
        cand_titles.push(ct);
    }
    if let Some(ref orig) = candidate.original_title {
        let co = normalize_title(orig);
        if !co.is_empty() && !cand_titles.iter().any(|x| x == &co) {
            cand_titles.push(co);
        }
    }

    if query_titles.is_empty() || cand_titles.is_empty() {
        return 0.0;
    }

    let mut best_title_sim = 0.0_f32;
    let mut exact_title = false;
    for q in &query_titles {
        for c in &cand_titles {
            if q == c {
                best_title_sim = 1.0;
                exact_title = true;
            } else {
                let sim = fuzzy_title_similarity(q, c);
                if sim > best_title_sim {
                    best_title_sim = sim;
                }
            }
        }
    }

    let score = match (query.year, candidate.year) {
        (Some(qy), Some(cy)) => {
            let diff = qy.abs_diff(cy);
            match diff {
                0 => {
                    if exact_title {
                        0.96
                    } else {
                        (best_title_sim * 0.85 + 0.12).min(0.84)
                    }
                }
                1 => {
                    if exact_title {
                        0.90
                    } else {
                        (best_title_sim * 0.85 + 0.04).min(0.82)
                    }
                }
                2 => (best_title_sim * 0.82 - 0.08).max(0.0),
                _ => (best_title_sim * 0.72 - 0.18).max(0.0),
            }
        }
        _ => {
            if exact_title {
                0.86
            } else {
                (best_title_sim * 0.85).clamp(0.0, 0.82)
            }
        }
    };

    score.clamp(0.0, 1.0)
}

fn opencc_t2s() -> Option<&'static OpenCC> {
    static CONVERTER: OnceLock<Option<OpenCC>> = OnceLock::new();
    CONVERTER
        .get_or_init(|| OpenCC::from_config(BuiltinConfig::T2s).ok())
        .as_ref()
}

fn normalize_title(raw: &str) -> String {
    let simplified = if raw.is_ascii() {
        raw.to_string()
    } else if let Some(cc) = opencc_t2s() {
        cc.convert(raw)
    } else {
        raw.to_string()
    };

    let mut out = String::with_capacity(simplified.len());
    for ch in simplified.chars() {
        if ch.is_alphanumeric() {
            for lower in ch.to_lowercase() {
                out.push(lower);
            }
        }
    }
    out
}

fn fuzzy_title_similarity(a: &str, b: &str) -> f32 {
    let a_chars: Vec<char> = a.chars().collect();
    let b_chars: Vec<char> = b.chars().collect();
    let len_a = a_chars.len();
    let len_b = b_chars.len();
    let max_len = len_a.max(len_b);
    let min_len = len_a.min(len_b);
    if max_len == 0 {
        return 0.0;
    }

    let dist = levenshtein(&a_chars, &b_chars);
    let lev_sim = (1.0 - (dist as f32 / max_len as f32)).clamp(0.0, 0.84);

    if min_len >= 2 && (a.contains(b) || b.contains(a)) {
        let ratio = min_len as f32 / max_len as f32;
        let sub_sim = (0.64 + 0.20 * ratio).min(0.84);
        return lev_sim.max(sub_sim);
    }

    lev_sim
}

fn levenshtein(a: &[char], b: &[char]) -> usize {
    if a.is_empty() {
        return b.len();
    }
    if b.is_empty() {
        return a.len();
    }
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    let mut curr: Vec<usize> = vec![0; b.len() + 1];

    for (i, ca) in a.iter().enumerate() {
        curr[0] = i + 1;
        for (j, cb) in b.iter().enumerate() {
            let cost = usize::from(ca != cb);
            let del = prev[j + 1] + 1;
            let ins = curr[j] + 1;
            let sub = prev[j] + cost;
            curr[j + 1] = del.min(ins).min(sub);
        }
        std::mem::swap(&mut prev, &mut curr);
    }
    prev[b.len()]
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used, clippy::panic)]
mod tests {
    use super::*;
    use axum::extract::{Query, State};
    use axum::http::{HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use std::collections::HashMap;
    use std::io::Cursor;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::time::Duration;

    #[derive(Clone, Default)]
    struct MockState {
        tmdb_hits: Arc<AtomicUsize>,
        tmdb_fail_mode: Arc<std::sync::atomic::AtomicBool>,
        bangumi_hits: Arc<AtomicUsize>,
        image_hits: Arc<AtomicUsize>,
        saw_bearer: Arc<std::sync::atomic::AtomicBool>,
        saw_api_key_query: Arc<std::sync::atomic::AtomicBool>,
        saw_bangumi_ua: Arc<std::sync::atomic::AtomicBool>,
        poster_png: Arc<Vec<u8>>,
        backdrop_png: Arc<Vec<u8>>,
    }

    fn make_png(width: u32, height: u32) -> Vec<u8> {
        let img = image::RgbImage::from_fn(width, height, |x, y| {
            image::Rgb([(x % 251) as u8, (y % 251) as u8, 200])
        });
        let mut buf = Vec::new();
        image::DynamicImage::ImageRgb8(img)
            .write_to(&mut Cursor::new(&mut buf), image::ImageFormat::Png)
            .expect("png encode");
        buf
    }

    async fn mock_tmdb_movie(
        State(state): State<MockState>,
        headers: HeaderMap,
        Query(params): Query<HashMap<String, String>>,
    ) -> impl IntoResponse {
        state.tmdb_hits.fetch_add(1, Ordering::SeqCst);
        if headers
            .get(axum::http::header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.starts_with("Bearer eyJ"))
        {
            state.saw_bearer.store(true, Ordering::SeqCst);
        }
        if params.contains_key("api_key") {
            state.saw_api_key_query.store(true, Ordering::SeqCst);
        }
        if state.tmdb_fail_mode.load(Ordering::SeqCst) {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(serde_json::json!({ "status_message": "upstream 500" })),
            );
        }

        let q = params.get("query").map(String::as_str).unwrap_or("");
        if q.contains("Inception") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "results": [
                        {
                            "id": 27205,
                            "title": "盗梦空间",
                            "original_title": "Inception",
                            "release_date": "2010-07-16",
                            "overview": "在潜意识梦境中窃取秘密的盗贼。",
                            "vote_average": 8.4,
                            "poster_path": "/inception_poster.png",
                            "backdrop_path": "/inception_backdrop.png"
                        }
                    ]
                })),
            )
        } else if q.contains("Dune") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "results": [
                        {
                            "id": 693134,
                            "title": "Dune: Part Two",
                            "original_title": "Dune: Part Two",
                            "release_date": "2024-02-27",
                            "overview": "保罗·厄崔迪与弗雷曼人联手。",
                            "vote_average": 8.2,
                            "poster_path": "/dune2_poster.png",
                            "backdrop_path": "/dune2_backdrop.png"
                        }
                    ]
                })),
            )
        } else {
            (StatusCode::OK, Json(serde_json::json!({ "results": [] })))
        }
    }

    async fn mock_bangumi_v0(
        State(state): State<MockState>,
        headers: HeaderMap,
        Json(body): Json<serde_json::Value>,
    ) -> impl IntoResponse {
        state.bangumi_hits.fetch_add(1, Ordering::SeqCst);
        if headers
            .get(axum::http::header::USER_AGENT)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|ua| ua == BANGUMI_USER_AGENT)
        {
            state.saw_bangumi_ua.store(true, Ordering::SeqCst);
        }
        let kw = body.get("keyword").and_then(|v| v.as_str()).unwrap_or("");
        if kw.contains("芙莉") || kw.contains("Frieren") {
            (
                StatusCode::OK,
                Json(serde_json::json!({
                    "data": [
                        {
                            "id": 400602,
                            "name": "葬送のフリーレン",
                            "name_cn": "葬送的芙莉莲",
                            "summary": "打倒魔王之后的精灵魔法使之旅。",
                            "date": "2023-09-29",
                            "rating": { "score": 8.8 },
                            "images": {
                                "large": "http://127.0.0.1/placeholder.png"
                            }
                        }
                    ]
                })),
            )
        } else {
            (StatusCode::OK, Json(serde_json::json!({ "data": [] })))
        }
    }

    async fn mock_poster(State(state): State<MockState>) -> impl IntoResponse {
        state.image_hits.fetch_add(1, Ordering::SeqCst);
        (
            [(axum::http::header::CONTENT_TYPE, "image/png")],
            (*state.poster_png).clone(),
        )
    }

    async fn mock_backdrop(State(state): State<MockState>) -> impl IntoResponse {
        state.image_hits.fetch_add(1, Ordering::SeqCst);
        (
            [(axum::http::header::CONTENT_TYPE, "image/png")],
            (*state.backdrop_png).clone(),
        )
    }

    async fn spawn_mock_server(state: MockState) -> String {
        let app = Router::new()
            .route("/3/search/movie", get(mock_tmdb_movie))
            .route("/v0/search/subjects", post(mock_bangumi_v0))
            .route("/t/p/w500/inception_poster.png", get(mock_poster))
            .route("/t/p/w1280/inception_backdrop.png", get(mock_backdrop))
            .with_state(state);

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind mock server");
        let addr = listener.local_addr().expect("local addr");
        tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });
        format!("http://{addr}")
    }

    fn temp_cache_dir(suffix: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_enrich_test_{}_{}",
            std::process::id(),
            suffix
        ));
        let _ = std::fs::remove_dir_all(&dir);
        dir
    }

    #[tokio::test]
    async fn tmdb_v4_bearer_auto_apply_and_pending_review() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("tmdb_v4");

        let v4_token = "eyJhbGciOiJIUzI1NiJ9.mock_tmdb_read_access_token_payload.sig";
        let client = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some(v4_token.to_string()),
            client.clone(),
        )
        .expect("tmdb client");
        assert!(tmdb.uses_bearer_auth());

        let service = EnrichService::new(
            tmdb,
            BangumiClient::disabled(),
            ArtworkCache::with_client(&cache_dir, client),
        );

        // 1. 精确标题 + 精确年份 -> AutoApplied (>= 0.92)
        let exact_query = EnrichQuery {
            item_id: MediaItemId(1),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
        };
        let outcome = service
            .enrich_one(&exact_query)
            .await
            .expect("enrich exact");
        assert!(state.saw_bearer.load(Ordering::SeqCst));
        assert!(!state.saw_api_key_query.load(Ordering::SeqCst));
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "tmdb");
                assert_eq!(cand.provider_id, "27205");
                assert_eq!(cand.title, "盗梦空间");
                assert!(cand.confidence >= 0.92, "confidence = {}", cand.confidence);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        // 2. 子串匹配 ("Dune" vs "Dune: Part Two") 无年份 -> PendingReview
        let fuzzy_query = EnrichQuery {
            item_id: MediaItemId(2),
            kind: MediaKind::Movie,
            title: "Dune".into(),
            original_title: None,
            year: None,
            prefer_anime: false,
        };
        let outcome2 = service
            .enrich_one(&fuzzy_query)
            .await
            .expect("enrich fuzzy");
        match outcome2 {
            EnrichOutcome::PendingReview(cands) => {
                assert_eq!(cands.len(), 1);
                assert_eq!(cands[0].provider_id, "693134");
                assert!(
                    cands[0].confidence >= REVIEW_THRESHOLD
                        && cands[0].confidence < AUTO_APPLY_THRESHOLD,
                    "confidence = {}",
                    cands[0].confidence
                );
            }
            other => panic!("expected PendingReview, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn bangumi_anime_search_prefers_name_cn() {
        let state = MockState::default();
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("bangumi");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            None,
            client.clone(),
        )
        .expect("tmdb");
        let bgm = BangumiClient::with_endpoint(&base, None, client.clone()).expect("bgm");
        let service = EnrichService::new(tmdb, bgm, ArtworkCache::with_client(&cache_dir, client));

        let query = EnrichQuery {
            item_id: MediaItemId(10),
            kind: MediaKind::Series,
            title: "葬送的芙莉蓮".into(), // 繁体也能经 OpenCC 与简体精确匹配
            original_title: None,
            year: Some(2023),
            prefer_anime: true,
        };
        let outcome = service.enrich_one(&query).await.expect("enrich anime");
        assert!(state.saw_bangumi_ua.load(Ordering::SeqCst));
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                assert_eq!(cand.provider, "bangumi");
                assert_eq!(cand.provider_id, "400602");
                assert_eq!(cand.title, "葬送的芙莉莲");
                assert_eq!(cand.original_title.as_deref(), Some("葬送のフリーレン"));
                assert_eq!(cand.year, Some(2023));
                assert!(cand.confidence >= 0.92);
            }
            other => panic!("expected AutoApplied, got {other:?}"),
        }

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn circuit_breaker_trips_after_three_500s_and_blocks_subsequent_calls() {
        let state = MockState::default();
        state.tmdb_fail_mode.store(true, Ordering::SeqCst);
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("circuit");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            Some("v3_short_key_12345".into()),
            client.clone(),
        )
        .expect("tmdb");

        let service = EnrichService::with_breakers(
            tmdb,
            BangumiClient::disabled(),
            CircuitBreaker::new("tmdb", 3, Duration::from_secs(30)),
            CircuitBreaker::with_defaults("bangumi"),
            ArtworkCache::with_client(&cache_dir, client),
            4,
        );

        let query = EnrichQuery {
            item_id: MediaItemId(99),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
        };

        for _ in 0..3 {
            let res = service.enrich_one(&query).await.expect("graceful nomatch");
            assert_eq!(res, EnrichOutcome::NoMatch);
        }
        assert_eq!(state.tmdb_hits.load(Ordering::SeqCst), 3);
        assert_eq!(service.tmdb_breaker().state(), CircuitState::Open);

        // 第 4、5 次调用在冷却期内必须被熔断器拦下，服务端不再收到请求
        for _ in 0..2 {
            let res = service
                .enrich_one(&query)
                .await
                .expect("blocked by circuit");
            assert_eq!(res, EnrichOutcome::NoMatch);
        }
        assert_eq!(state.tmdb_hits.load(Ordering::SeqCst), 3);

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[tokio::test]
    async fn artwork_download_transcodes_to_webp_and_deduplicates_on_second_call() {
        let state = MockState {
            poster_png: Arc::new(make_png(1200, 1800)),
            backdrop_png: Arc::new(make_png(1920, 1080)),
            ..Default::default()
        };
        let base = spawn_mock_server(state.clone()).await;
        let cache_dir = temp_cache_dir("artwork");
        let client = reqwest::Client::new();

        let tmdb = TmdbClient::with_endpoints(
            format!("{base}/3"),
            format!("{base}/t/p"),
            None,
            client.clone(),
        )
        .expect("tmdb");
        let service = EnrichService::new(
            tmdb,
            BangumiClient::disabled(),
            ArtworkCache::with_client(&cache_dir, client),
        );

        let poster_url = format!("{base}/t/p/w500/inception_poster.png");
        let backdrop_url = format!("{base}/t/p/w1280/inception_backdrop.png");

        // 首次下载：命中远端 2 次并转码缩放为 WebP
        let first = service
            .download_artwork(Some(&poster_url), Some(&backdrop_url))
            .await;
        assert_eq!(state.image_hits.load(Ordering::SeqCst), 2);

        let poster_path = first.poster_path.expect("poster cached");
        let backdrop_path = first.backdrop_path.expect("backdrop cached");
        assert!(poster_path.to_string_lossy().ends_with(".webp"));
        assert!(backdrop_path.to_string_lossy().ends_with(".webp"));

        let poster_img = image::open(&poster_path).expect("open cached poster");
        assert_eq!(poster_img.width(), 600);
        assert_eq!(poster_img.height(), 900);

        let backdrop_img = image::open(&backdrop_path).expect("open cached backdrop");
        assert_eq!(backdrop_img.width(), 1280);
        assert_eq!(backdrop_img.height(), 720);

        // 二次请求相同 URL：命中本地去重缓存，远端请求数不变
        let second = service
            .download_artwork(Some(&poster_url), Some(&backdrop_url))
            .await;
        assert_eq!(second.poster_path.as_ref(), Some(&poster_path));
        assert_eq!(second.backdrop_path.as_ref(), Some(&backdrop_path));
        assert_eq!(state.image_hits.load(Ordering::SeqCst), 2);

        let _ = std::fs::remove_dir_all(&cache_dir);
    }

    #[test]
    fn confidence_scoring_curves_are_deterministic() {
        let base_query = EnrichQuery {
            item_id: MediaItemId(1),
            kind: MediaKind::Movie,
            title: "Inception".into(),
            original_title: None,
            year: Some(2010),
            prefer_anime: false,
        };
        let exact_match = EnrichMatch {
            provider: "tmdb".into(),
            provider_id: "27205".into(),
            title: "盗梦空间".into(),
            original_title: Some("Inception".into()),
            year: Some(2010),
            overview: None,
            rating: Some(8.4),
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&base_query, &exact_match) >= 0.92);

        let mut no_year_query = base_query.clone();
        no_year_query.year = None;
        let no_year_score = score_candidate(&no_year_query, &exact_match);
        assert!(
            (0.85..=0.88).contains(&no_year_score),
            "no_year_score = {no_year_score}"
        );

        let mut wrong_year_match = exact_match.clone();
        wrong_year_match.year = Some(2024);
        let wrong_year_score = score_candidate(&base_query, &wrong_year_match);
        assert!(
            wrong_year_score < AUTO_APPLY_THRESHOLD,
            "mismatched year must be penalized: {wrong_year_score}"
        );

        let unrelated = EnrichMatch {
            provider: "tmdb".into(),
            provider_id: "1".into(),
            title: "Totally Different Film".into(),
            original_title: None,
            year: Some(1999),
            overview: None,
            rating: None,
            poster_url: None,
            backdrop_url: None,
        };
        assert!(score_candidate(&base_query, &unrelated) < REVIEW_THRESHOLD);
    }
}
