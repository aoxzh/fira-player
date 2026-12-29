// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 元数据刮削装配：串联 `CredentialStore`、`fira-enrich`、`ArtworkCache` 与 `fira-library` 候选队列。

use crate::{EnrichProgressSnapshot, FiraCore};
use fira_enrich::{
    ArtworkCache, BangumiClient, EnrichCandidate, EnrichMatch, EnrichOutcome, EnrichQuery,
    EnrichService, FanartClient, OmdbClient, TmdbClient, TvdbClient, WikidataClient,
    DEFAULT_BANGUMI_API_BASE,
};
use fira_library::{
    CreditInput, CreditRole, EnrichApplyPayload, EnrichCandidateInput, EnrichCandidateRecord,
    EpisodeEnrichPayload, ManualMetadataOverride,
};
use fira_types::*;
use serde_json::json;
use std::sync::OnceLock;
use std::time::Duration;

/// TMDB API Key / v4 Read Access Token 在系统钥匙串中的引用键名（永不回传 Dart）。
pub const CRED_TMDB_API_KEY: &str = "enrich.tmdb_api_key";

/// Bangumi Access Token（可选）在系统钥匙串中的引用键名。
pub const CRED_BANGUMI_TOKEN: &str = "enrich.bangumi_token";

/// Fanart.tv v3 API Key（可选）键名。
pub const CRED_FANART_API_KEY: &str = "enrich.fanart_api_key";

/// TheTVDB v4 API Key（可选）键名。
pub const CRED_TVDB_API_KEY: &str = "enrich.tvdb_api_key";

/// TheTVDB v4 订阅者 PIN（可选）键名。
pub const CRED_TVDB_PIN: &str = "enrich.tvdb_pin";

/// OMDb API Key（可选 BYOK）键名。
pub const CRED_OMDB_API_KEY: &str = "enrich.omdb_api_key";

/// 批量刮削元数据 API 默认并发度。
const METADATA_CONCURRENCY: usize = 5;

/// 批量刮削艺术图下载与转码默认并发度（与元数据 API 解耦，提升片库吞吐）。
const ARTWORK_CONCURRENCY: usize = 8;

/// 跨请求复用的共享 HTTP 客户端（消除逐条 `reqwest::Client::new()` 建连开销）。
fn shared_enrich_http_client() -> &'static reqwest::Client {
    static CLIENT: OnceLock<reqwest::Client> = OnceLock::new();
    CLIENT.get_or_init(|| {
        reqwest::Client::builder()
            .user_agent(fira_enrich::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(10))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(8)
            .build()
            .unwrap_or_else(|_| reqwest::Client::new())
    })
}

/// 内部 RPC 命令键：为下一次手动刮削/候选匹配显式开启本地 NFO 与本地海报覆写权限（默认关闭，一次性消费）。
pub const CMD_ENRICH_SET_MANUAL_OVERWRITE_NEXT: &str =
    "__fira_cmd__:enrich:set_manual_overwrite_next";

/// 内部 RPC 命令键：协作式取消正在进行的片库或批量刮削循环。
pub const CMD_ENRICH_CANCEL: &str = "__fira_cmd__:enrich:cancel";

/// 内部 RPC 命令键：带可选 `force_overwrite_local`（默认 `false`）参数的手动候选绑定。
pub const CMD_ENRICH_APPLY_CANDIDATE: &str = "__fira_cmd__:enrich:apply_candidate";

/// 内部 RPC 结果读取前缀：刮削命令结果（读取即弹出）。
pub const CMD_RESULT_ENRICH_PREFIX: &str = "__fira_cmd_result__:enrich:";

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

/// 实时只读检索返回的单个刮削候选（供 Fix Match 对话框可视化挑选）。
#[derive(Debug, Clone, PartialEq)]
pub struct SearchEnrichCandidate {
    /// 提供方标识（`tmdb` / `bangumi` / `itunes` / `tvmaze` / `anilist` / `imdb`）。
    pub provider: String,
    /// 提供方条目 ID。
    pub provider_id: String,
    /// 候选媒体类型（`Movie` / `Series`）。
    pub media_kind: MediaKind,
    /// 主标题。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 远端海报 URL。
    pub poster_url: Option<String>,
    /// 远端横幅剧照 URL。
    pub backdrop_url: Option<String>,
    /// 匹配置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

/// 手动应用选中候选后的回写汇总结果。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct ApplyEnrichResult {
    /// 更新后的本机媒体条目 ID。
    pub item_id: MediaItemId,
    /// 生效后的媒体类型（支持 `Movie <-> Series` 重分类）。
    pub media_kind: MediaKind,
    /// 生效后的主标题。
    pub title: String,
    /// 生效后的原名。
    pub original_title: Option<String>,
    /// 生效后的年份。
    pub year: Option<i32>,
    /// 若开启剧集同步分集刮削，本次更新的分集数。
    pub episodes_updated: u32,
    /// 是否成功写出了 TMM `.nfo` 包。
    pub nfo_written: bool,
    /// 写出的主 `.nfo` 路径（如有）。
    pub nfo_path: Option<String>,
}

/// 影片识别工作台（Match Workbench）单行展示模型，包含原始路径与实时 `smart_parser` 预测。
#[derive(Debug, Clone, PartialEq)]
pub struct MatchWorkbenchItem {
    /// 条目本机 ID。
    pub item_id: MediaItemId,
    /// 当前条目类型（`Movie` / `Series`）。
    pub media_kind: MediaKind,
    /// 当前标题。
    pub title: String,
    /// 当前原名。
    pub original_title: Option<String>,
    /// 当前年份。
    pub year: Option<i32>,
    /// 本地海报路径（如有）。
    pub poster_path: Option<String>,
    /// 所属媒体源 ID（如有）。
    pub source_id: Option<SourceId>,
    /// 所属媒体源名称（如有）。
    pub source_name: Option<String>,
    /// 原始文件路径（电影为自身文件，剧集为首集文件）。
    pub file_path: Option<String>,
    /// 识别状态：`"unmatched"` | `"pending_review"` | `"missing_poster"` | `"matched"`。
    pub status: String,
    /// `smart_parser` 实时预测主标题。
    pub parsed_title_guess: String,
    /// `smart_parser` 实时预测副标题 / 英文原名。
    pub parsed_secondary_title: Option<String>,
    /// `smart_parser` 实时预测年份。
    pub parsed_year_guess: Option<i32>,
    /// `smart_parser` 实时预测季号。
    pub parsed_season: Option<u32>,
    /// `smart_parser` 实时预测集号。
    pub parsed_episode: Option<u32>,
    /// `smart_parser` 解析置信度（`0.0..=1.0`）。
    pub parse_confidence: f32,
    /// 置信度最高的待确认候选（如有）。
    pub top_candidate: Option<EnrichCandidateRecord>,
}

/// 批量一键智能刮削未识别条目的统计结果。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct BatchScrapeResult {
    /// 处理条目总数。
    pub processed: u32,
    /// 高置信度自动落库数。
    pub auto_applied: u32,
    /// 进入待人工确认队列数。
    pub pending_review: u32,
    /// 未命中数。
    pub no_match: u32,
    /// 同步写入 TMM `.nfo` 成功的条目数。
    pub nfo_written: u32,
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

    /// 为指定条目的下一次手动刮削 / Fix Match 显式设置是否允许覆写本地 `.nfo` 与本地侧车艺术图（默认 `false`）。
    pub fn set_manual_overwrite_next(&self, item_id: MediaItemId, overwrite: bool) {
        if let Ok(mut guard) = self.manual_overwrite_next.lock() {
            if overwrite {
                guard.insert(item_id.0);
            } else {
                guard.remove(&item_id.0);
            }
        }
    }

    /// 为下一次手动刮削 / Fix Match 设置全局一次性覆写授权（适配 Flutter `setSetting('__fira_cmd__:enrich:set_manual_overwrite_next', '1')`）。
    pub fn set_manual_overwrite_next_any(&self, overwrite: bool) {
        self.manual_overwrite_next_any
            .store(overwrite, std::sync::atomic::Ordering::Release);
    }

    pub(crate) fn consume_manual_overwrite_opt_in(&self, item_id: MediaItemId) -> bool {
        let per_item = self
            .manual_overwrite_next
            .lock()
            .ok()
            .map(|mut guard| guard.remove(&item_id.0))
            .unwrap_or(false);
        let global = self
            .manual_overwrite_next_any
            .swap(false, std::sync::atomic::Ordering::AcqRel);
        per_item || global
    }

    async fn inspect_local_protection(&self, item_id: MediaItemId) -> LocalMetaProtection {
        let Ok(val) = self.library.get_item_overlay_json(item_id).await else {
            return LocalMetaProtection::default();
        };
        let has_local_nfo = val
            .get("local_nfo")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        let has_local_poster = val
            .get("local_poster")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        let has_local_backdrop = val
            .get("local_backdrop")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        let has_lock_data = val
            .get("lock_data")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        let nfo_poster_url = val
            .get("nfo_poster_url")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| s.starts_with("http://") || s.starts_with("https://"))
            .map(str::to_string);
        let nfo_backdrop_url = val
            .get("nfo_backdrop_url")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| s.starts_with("http://") || s.starts_with("https://"))
            .map(str::to_string);
        LocalMetaProtection {
            has_local_nfo,
            has_local_poster,
            has_local_backdrop,
            has_lock_data,
            nfo_poster_url,
            nfo_backdrop_url,
        }
    }

    /// 优先下载并缓存本地 `.nfo` 自身声明的 `<thumb>`/`<fanart>` HTTP 图片 URL（绝不覆盖已有本地侧车图），
    /// 返回是否补全了至少一张艺术图。
    async fn try_fill_artwork_from_nfo_urls(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        detail: &fira_library::MediaItemDetail,
        prot: &LocalMetaProtection,
    ) -> bool {
        if !prot.has_local_nfo {
            return false;
        }
        let need_poster = !is_local_art_path(detail.summary.poster_path.as_deref());
        let need_backdrop = !is_local_art_path(detail.summary.backdrop_path.as_deref());
        let poster_url = need_poster
            .then_some(prot.nfo_poster_url.as_deref())
            .flatten();
        let backdrop_url = need_backdrop
            .then_some(prot.nfo_backdrop_url.as_deref())
            .flatten();
        if poster_url.is_none() && backdrop_url.is_none() {
            return false;
        }
        let art = service.download_artwork(poster_url, backdrop_url).await;
        if art.poster_path.is_none() && art.backdrop_path.is_none() {
            return false;
        }
        let payload = EnrichApplyPayload {
            poster_path: art.poster_path.map(|p| p.to_string_lossy().to_string()),
            backdrop_path: art.backdrop_path.map(|p| p.to_string_lossy().to_string()),
            overwrite_local: false,
            ..Default::default()
        };
        self.library
            .apply_enrich_metadata(item_id, payload)
            .await
            .is_ok()
    }

    pub(crate) async fn handle_enrich_cmd(&self, key: &str, value: &str) -> Result<()> {
        match key {
            CMD_ENRICH_SET_MANUAL_OVERWRITE_NEXT => {
                let trimmed = value.trim();
                if trimmed == "1"
                    || trimmed.eq_ignore_ascii_case("true")
                    || trimmed.eq_ignore_ascii_case("yes")
                {
                    self.set_manual_overwrite_next_any(true);
                    return Ok(());
                }
                if trimmed == "0"
                    || trimmed.eq_ignore_ascii_case("false")
                    || trimmed.eq_ignore_ascii_case("no")
                {
                    self.set_manual_overwrite_next_any(false);
                    if let Ok(mut guard) = self.manual_overwrite_next.lock() {
                        guard.clear();
                    }
                    return Ok(());
                }
                let (item_id, overwrite) = if trimmed.starts_with('{') {
                    let v: serde_json::Value = serde_json::from_str(trimmed).map_err(|e| {
                        FiraError::invalid(format!(
                            "invalid enrich:set_manual_overwrite_next json: {e}"
                        ))
                    })?;
                    let id = v
                        .get("item_id")
                        .and_then(|x| x.as_i64())
                        .ok_or_else(|| FiraError::invalid("missing item_id"))?;
                    let ov = v
                        .get("overwrite")
                        .or_else(|| v.get("force_overwrite_local"))
                        .and_then(|x| x.as_bool())
                        .unwrap_or(true);
                    (id, ov)
                } else if let Some((id_str, flag_str)) = trimmed.split_once(':') {
                    let id = id_str
                        .trim()
                        .parse::<i64>()
                        .map_err(|_| FiraError::invalid(format!("invalid item_id: {value}")))?;
                    let f = flag_str.trim();
                    let ov = !(f == "0" || f.eq_ignore_ascii_case("false"));
                    (id, ov)
                } else {
                    let id = trimmed
                        .parse::<i64>()
                        .map_err(|_| FiraError::invalid(format!("invalid item_id: {value}")))?;
                    (id, true)
                };
                self.set_manual_overwrite_next(MediaItemId(item_id), overwrite);
                Ok(())
            }
            CMD_ENRICH_CANCEL => {
                self.cancel_enrich();
                Ok(())
            }
            CMD_ENRICH_APPLY_CANDIDATE => {
                #[derive(serde::Deserialize)]
                struct ApplyCandidateCmd {
                    #[serde(default)]
                    req_id: Option<String>,
                    item_id: i64,
                    provider: String,
                    external_id: String,
                    #[serde(default)]
                    target_kind: Option<String>,
                    #[serde(default)]
                    apply_to_series: bool,
                    #[serde(default)]
                    write_nfo: bool,
                    #[serde(default)]
                    force_overwrite_local: bool,
                }
                let cmd: ApplyCandidateCmd = serde_json::from_str(value).map_err(|e| {
                    FiraError::invalid(format!("invalid enrich:apply_candidate json: {e}"))
                })?;
                let target_kind = cmd.target_kind.as_deref().and_then(MediaKind::parse);
                let result = self
                    .apply_enrich_candidate_with_options(
                        MediaItemId(cmd.item_id),
                        &cmd.provider,
                        &cmd.external_id,
                        target_kind,
                        cmd.apply_to_series,
                        cmd.write_nfo,
                        cmd.force_overwrite_local,
                    )
                    .await?;
                let payload = serde_json::to_string(&result).map_err(|e| {
                    FiraError::internal(format!("encode apply_candidate result: {e}"))
                })?;
                self.store_rpc_result(cmd.req_id.as_deref(), payload);
                Ok(())
            }
            _ => Err(FiraError::invalid(format!("unknown enrich cmd: {key}"))),
        }
    }

    /// 刮削单个影视条目（高置信度自动下载 WebP 海报并落库，中置信度写入待确认队列）。
    ///
    /// 严格本地优先策略：默认 `overwrite_local = false`，本地 `.nfo` 与本地侧车艺术图已完备时直接跳过在线请求；
    /// 仅当用户显式开启覆写（`__fira_cmd__:enrich:set_manual_overwrite_next` 或手动载荷 `force_overwrite_local: true`）才允许覆写本地数据。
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
        let opt_in_overwrite = self.consume_manual_overwrite_opt_in(item_id);
        let prot = self.inspect_local_protection(item_id).await;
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
        let item_title = detail.summary.title.clone();
        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: true,
            finished: false,
            done: 0,
            total: 1,
            current_title: item_title.clone(),
            ..Default::default()
        })
        .await;

        // 1. 优先响应直接 ID 精确绑定（enrich.manual_match.{id}）
        if let Some(raw_match) = manual_match_raw {
            let _ = self.library.delete_setting(manual_match_key).await;
            let _ = self.library.delete_setting(manual_query_key.clone()).await;

            if let Some(manual) = parse_manual_match_setting(&raw_match, detail.summary.kind) {
                let explicit_overwrite = opt_in_overwrite || manual.force_overwrite_local;
                let allow_overwrite = explicit_overwrite || !prot.has_any_local();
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
                if allow_overwrite && matches!(outcome, EnrichOutcome::AutoApplied(_)) {
                    let _ = self
                        .reset_stale_metadata_for_rematch(
                            item_id,
                            detail.summary.kind == MediaKind::Series,
                        )
                        .await;
                }
                let matched_provider = match &outcome {
                    EnrichOutcome::AutoApplied(c) => (c.provider.clone(), c.provider_id.clone()),
                    _ => (manual.provider.clone(), manual.provider_id.clone()),
                };
                self.apply_outcome(service, item_id, outcome, allow_overwrite, &mut stats)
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
                        .enrich_series_episodes_inner(
                            service,
                            item_id,
                            Some(&matched_provider.0),
                            Some(&matched_provider.1),
                            allow_overwrite,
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
                self.publish_enrich_progress(EnrichProgressSnapshot {
                    active: false,
                    finished: true,
                    done: 1,
                    total: 1,
                    current_title: item_title,
                    matched: stats.auto_applied,
                    pending_review: stats.pending_review,
                    failed: stats.no_match,
                    ..Default::default()
                })
                .await;
                return Ok(stats);
            }
        }

        // 2. 响应自定义片名/年份查询（enrich.manual_query.{id}）或常规自动刮削
        let smart_hint = detail
            .file_path
            .as_deref()
            .and_then(parse_smart_from_rel_path);
        let is_manual_query = manual_query_raw.is_some();

        // 若本地 `.nfo` 自带 `<thumb>`/`<fanart>` 图片 URL 且本地侧车图缺失，先优先拉取 NFO 自身指定的艺术图。
        let detail = if !is_manual_query
            && !opt_in_overwrite
            && self
                .try_fill_artwork_from_nfo_urls(service, item_id, &detail, &prot)
                .await
        {
            stats.auto_applied += 1;
            self.library
                .get_media_detail(item_id)
                .await
                .unwrap_or(detail)
        } else {
            detail
        };

        // 自动刮削路径下，若本地 `.nfo` 与本地艺术图已完备（未显式 opt-in 覆写），直接跳过零联网请求。
        if !is_manual_query && !opt_in_overwrite && is_complete_local_item(&detail, &prot) {
            if stats.auto_applied > 0 {
                let _ = self.events.send(CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog,
                });
            }
            self.publish_enrich_progress(EnrichProgressSnapshot {
                active: false,
                finished: true,
                done: 1,
                total: 1,
                current_title: item_title,
                matched: stats.auto_applied,
                ..Default::default()
            })
            .await;
            return Ok(stats);
        }

        // 读取数据库已持久化（含本地 `.nfo` 解析出）的外部 ID，避免单条刮削忽略 NFO 的 `<tmdbid>`/`<bangumiid>`/`<imdb_id>`。
        let db_ids = self
            .library
            .get_series_provider_ids(item_id)
            .await
            .unwrap_or_default();

        let mut query_force_overwrite = false;
        let query = if let Some(raw_query) = manual_query_raw {
            let _ = self.library.delete_setting(manual_query_key).await;
            if let Some(manual_q) = parse_manual_query_setting(&raw_query, detail.summary.kind) {
                query_force_overwrite = manual_q.force_overwrite_local;
                EnrichQuery {
                    item_id,
                    kind: manual_q.kind,
                    prefer_anime: should_prefer_anime(
                        manual_q.kind,
                        &manual_q.title,
                        None,
                        detail.file_path.as_deref(),
                    ),
                    title: manual_q.title,
                    original_title: None,
                    year: manual_q.year,
                    ..Default::default()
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
                        detail.file_path.as_deref(),
                    ),
                    embedded_tmdb_id: db_ids
                        .tmdb_id
                        .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_tmdb_id)),
                    embedded_imdb_id: db_ids
                        .imdb_id
                        .clone()
                        .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_imdb_id.clone())),
                    embedded_bangumi_id: db_ids
                        .bangumi_id
                        .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_bangumi_id)),
                    folder_title_hint: smart_hint
                        .as_ref()
                        .and_then(|p| p.folder_title_hint.clone()),
                    season_hint: smart_hint.as_ref().and_then(|p| p.season),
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
                    detail.file_path.as_deref(),
                ),
                embedded_tmdb_id: db_ids
                    .tmdb_id
                    .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_tmdb_id)),
                embedded_imdb_id: db_ids
                    .imdb_id
                    .clone()
                    .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_imdb_id.clone())),
                embedded_bangumi_id: db_ids
                    .bangumi_id
                    .or_else(|| smart_hint.as_ref().and_then(|p| p.embedded_bangumi_id)),
                folder_title_hint: smart_hint
                    .as_ref()
                    .and_then(|p| p.folder_title_hint.clone()),
                season_hint: smart_hint.as_ref().and_then(|p| p.season),
            }
        };

        let explicit_overwrite = opt_in_overwrite || query_force_overwrite;
        let allow_overwrite = if is_manual_query {
            explicit_overwrite || !prot.has_any_local()
        } else {
            opt_in_overwrite
        };

        let outcome = service.enrich_one(&query).await?;
        if is_manual_query && allow_overwrite && matches!(outcome, EnrichOutcome::AutoApplied(_)) {
            let _ = self
                .reset_stale_metadata_for_rematch(item_id, detail.summary.kind == MediaKind::Series)
                .await;
        }
        let matched_hint = match &outcome {
            EnrichOutcome::AutoApplied(c) => Some((c.provider.clone(), c.provider_id.clone())),
            _ => None,
        };
        self.apply_outcome(service, item_id, outcome, allow_overwrite, &mut stats)
            .await?;
        if detail.summary.kind == MediaKind::Series {
            let updated_eps = self
                .enrich_series_episodes_inner(
                    service,
                    item_id,
                    matched_hint.as_ref().map(|(p, _)| p.as_str()),
                    matched_hint.as_ref().map(|(_, id)| id.as_str()),
                    is_manual_query && allow_overwrite,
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
        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: false,
            finished: true,
            done: 1,
            total: 1,
            current_title: item_title,
            matched: stats.auto_applied,
            pending_review: stats.pending_review,
            failed: stats.no_match,
            ..Default::default()
        })
        .await;
        Ok(stats)
    }

    /// 批量刮削片库中尚未补全元数据、海报或单集剧情简介的顶层电影/剧集条目。
    pub async fn enrich_library(&self, limit: u32) -> Result<EnrichRunStats> {
        let service = self.build_enrich_service()?;
        self.enrich_library_with_service(limit, &service).await
    }

    /// 协作式取消正在进行的片库或批量刮削循环。
    pub fn cancel_enrich(&self) {
        self.enrich_cancel
            .store(true, std::sync::atomic::Ordering::SeqCst);
    }

    fn is_enrich_cancelled(&self) -> bool {
        self.enrich_cancel
            .load(std::sync::atomic::Ordering::Acquire)
    }

    /// 使用指定 [`EnrichService`] 批量刮削片库（逐条推送实时 `EnrichProgressSnapshot`，支持协作式取消）。
    pub async fn enrich_library_with_service(
        &self,
        limit: u32,
        service: &EnrichService,
    ) -> Result<EnrichRunStats> {
        self.enrich_cancel
            .store(false, std::sync::atomic::Ordering::SeqCst);
        let items = self
            .library
            .list_items_needing_enrich_for_source(None, limit)
            .await?;
        if items.is_empty() {
            self.publish_enrich_progress(EnrichProgressSnapshot {
                active: false,
                finished: true,
                done: 0,
                total: 0,
                ..Default::default()
            })
            .await;
            return Ok(EnrichRunStats::default());
        }
        let total = items.len() as u32;
        let first_title = items.first().map(|i| i.title.clone()).unwrap_or_default();
        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: true,
            finished: false,
            done: 0,
            total,
            current_title: first_title,
            ..Default::default()
        })
        .await;

        let mut stats = EnrichRunStats::default();
        let mut pending_online = Vec::with_capacity(items.len());
        for item in items {
            if self.is_enrich_cancelled() {
                break;
            }
            if item.has_local_nfo {
                let prot = self.inspect_local_protection(item.id).await;
                if let Ok(detail) = self.library.get_media_detail(item.id).await {
                    let filled = self
                        .try_fill_artwork_from_nfo_urls(service, item.id, &detail, &prot)
                        .await;
                    let refreshed = if filled {
                        stats.auto_applied += 1;
                        self.library
                            .get_media_detail(item.id)
                            .await
                            .unwrap_or(detail)
                    } else {
                        detail
                    };
                    if is_complete_local_item(&refreshed, &prot) {
                        stats.processed += 1;
                        continue;
                    }
                }
            }
            pending_online.push(item);
        }

        if self.is_enrich_cancelled() {
            self.publish_enrich_progress(EnrichProgressSnapshot {
                active: false,
                finished: true,
                done: stats.processed,
                total,
                current_title: String::new(),
                matched: stats.auto_applied,
                pending_review: stats.pending_review,
                failed: stats.no_match,
                ..Default::default()
            })
            .await;
            return Ok(stats);
        }

        let series_ids: Vec<MediaItemId> = pending_online
            .iter()
            .filter(|i| i.kind == MediaKind::Series)
            .map(|i| i.id)
            .collect();

        let sem = std::sync::Arc::new(tokio::sync::Semaphore::new(METADATA_CONCURRENCY));
        let art_sem = std::sync::Arc::new(tokio::sync::Semaphore::new(ARTWORK_CONCURRENCY));
        let mut set = tokio::task::JoinSet::new();
        for item in pending_online {
            let item_title = item.title.clone();
            let prot = self.inspect_local_protection(item.id).await;
            let existing_detail =
                if prot.has_local_poster || prot.has_local_backdrop || prot.has_local_nfo {
                    self.library.get_media_detail(item.id).await.ok()
                } else {
                    None
                };
            let skip_poster = (prot.has_local_poster || prot.has_local_nfo)
                && existing_detail
                    .as_ref()
                    .is_some_and(|d| is_local_art_path(d.summary.poster_path.as_deref()));
            let skip_backdrop = (prot.has_local_backdrop || prot.has_local_nfo)
                && existing_detail
                    .as_ref()
                    .is_some_and(|d| is_local_art_path(d.summary.backdrop_path.as_deref()));
            let query = build_smart_enrich_query_from_row(&item);
            let svc = service.clone();
            let permit_sem = sem.clone();
            let artwork_sem = art_sem.clone();
            let cancel_flag = self.enrich_cancel.clone();
            set.spawn(async move {
                let _permit = permit_sem.acquire_owned().await;
                if cancel_flag.load(std::sync::atomic::Ordering::Acquire) {
                    return None;
                }
                let item_id = query.item_id;
                let outcome = match svc.enrich_one(&query).await {
                    Ok(out) => out,
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core::enrich",
                            item_id = %item_id,
                            error = %err,
                            "enrich_one failed in enrich_library"
                        );
                        EnrichOutcome::NoMatch
                    }
                };
                drop(_permit);
                let prefetched_art = if let EnrichOutcome::AutoApplied(ref cand) = outcome {
                    if !cancel_flag.load(std::sync::atomic::Ordering::Acquire) {
                        let _art_permit = artwork_sem.acquire_owned().await;
                        Some(
                            svc.download_artwork(
                                (!skip_poster)
                                    .then_some(cand.poster_url.as_deref())
                                    .flatten(),
                                (!skip_backdrop)
                                    .then_some(cand.backdrop_url.as_deref())
                                    .flatten(),
                            )
                            .await,
                        )
                    } else {
                        None
                    }
                } else {
                    None
                };
                Some((item_id, item_title, outcome, prefetched_art))
            });
        }

        while let Some(joined) = set.join_next().await {
            if self.is_enrich_cancelled() {
                set.abort_all();
                break;
            }
            if let Ok(Some((item_id, item_title, outcome, prefetched_art))) = joined {
                let prev_applied = stats.auto_applied;
                stats.processed += 1;
                let _ = self
                    .apply_outcome_with_art(
                        service,
                        item_id,
                        outcome,
                        false,
                        prefetched_art,
                        &mut stats,
                    )
                    .await;
                self.publish_enrich_progress(EnrichProgressSnapshot {
                    active: true,
                    finished: false,
                    done: stats.processed,
                    total,
                    current_title: item_title,
                    matched: stats.auto_applied,
                    pending_review: stats.pending_review,
                    failed: stats.no_match,
                    ..Default::default()
                })
                .await;
                if stats.auto_applied > prev_applied {
                    let _ = self.events.send(CoreEvent::LibraryChanged {
                        scope: LibraryScope::Catalog,
                    });
                }
            }
        }
        if !self.is_enrich_cancelled() {
            for sid in series_ids {
                if self.is_enrich_cancelled() {
                    break;
                }
                let _ = self.enrich_series_episodes(service, sid, None, None).await;
            }
        }
        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: false,
            finished: true,
            done: if self.is_enrich_cancelled() {
                stats.processed
            } else {
                total
            },
            total,
            current_title: String::new(),
            matched: stats.auto_applied,
            pending_review: stats.pending_review,
            failed: stats.no_match,
            ..Default::default()
        })
        .await;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(stats)
    }

    /// 处理待确认候选条目：接受则下载本地 WebP 海报/剧照并落库；忽略则标记 dismissed。
    ///
    /// 严格本地优先策略：当条目已有本地 `.nfo`/本地海报且未显式调用 `__fira_cmd__:enrich:set_manual_overwrite_next` 时，
    /// 仅补填缺失字段，绝不覆盖本地数据。
    pub async fn resolve_enrich_candidate(&self, candidate_id: i64, accept: bool) -> Result<()> {
        if !accept {
            return self.library.dismiss_enrich_candidate(candidate_id).await;
        }
        let cand = self.library.get_enrich_candidate(candidate_id).await?;
        let opt_in_overwrite = self.consume_manual_overwrite_opt_in(cand.media_item_id);
        let prot = self.inspect_local_protection(cand.media_item_id).await;
        let allow_overwrite = opt_in_overwrite || !prot.has_any_local();
        let existing_detail = self.library.get_media_detail(cand.media_item_id).await.ok();

        let service = self.build_enrich_service()?;
        let skip_poster = !allow_overwrite
            && (prot.has_local_poster || prot.has_local_nfo)
            && existing_detail
                .as_ref()
                .is_some_and(|d| is_local_art_path(d.summary.poster_path.as_deref()));
        let skip_backdrop = !allow_overwrite
            && (prot.has_local_backdrop || prot.has_local_nfo)
            && existing_detail
                .as_ref()
                .is_some_and(|d| is_local_art_path(d.summary.backdrop_path.as_deref()));
        let art = service
            .download_artwork(
                (!skip_poster)
                    .then_some(cand.poster_url.as_deref())
                    .flatten(),
                (!skip_backdrop)
                    .then_some(cand.backdrop_url.as_deref())
                    .flatten(),
            )
            .await;
        let provider_clone = cand.provider.clone();
        let provider_id_clone = cand.provider_id.clone();
        let is_series = cand.media_kind == MediaKind::Series;

        if allow_overwrite {
            self.reset_stale_metadata_for_rematch(cand.media_item_id, is_series)
                .await?;
        }
        let poster_dims = art.poster_width.zip(art.poster_height);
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
            overwrite_local: allow_overwrite,
        };
        self.library
            .apply_enrich_metadata(cand.media_item_id, payload)
            .await?;
        let _ = self
            .sync_provider_genres_and_credits_with_options(
                &service,
                cand.media_item_id,
                cand.media_kind,
                &provider_clone,
                &provider_id_clone,
                poster_dims,
                allow_overwrite,
            )
            .await;
        if is_series {
            let _ = self
                .enrich_series_episodes_inner(
                    &service,
                    cand.media_item_id,
                    Some(&provider_clone),
                    Some(&provider_id_clone),
                    allow_overwrite,
                )
                .await;
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(())
    }

    /// 显式手动匹配（Fix Match）前清除旧匹配遗留的剧情简介、海报、背景图与外部 ID，
    /// 避免 `COALESCE` 保留错误剧集/影片的陈旧字段；当 `clear_child_episodes` 为真时同步清空子分集的陈旧剧情与剧照。
    async fn reset_stale_metadata_for_rematch(
        &self,
        item_id: MediaItemId,
        clear_child_episodes: bool,
    ) -> Result<()> {
        self.library
            .write(move |conn| {
                conn.execute(
                    "UPDATE media_item SET
                        original_title = NULL,
                        year = NULL,
                        overview = NULL,
                        rating = NULL,
                        poster_path = NULL,
                        backdrop_path = NULL,
                        tmdb_id = NULL,
                        bangumi_id = NULL,
                        imdb_id = NULL
                     WHERE id = ?1",
                    [item_id.0],
                )
                .map_err(|e| FiraError::new(ErrorCode::Database, e.to_string()))?;
                if clear_child_episodes {
                    conn.execute(
                        "UPDATE media_item SET
                            original_title = NULL,
                            overview = NULL,
                            rating = NULL,
                            poster_path = NULL,
                            backdrop_path = NULL,
                            tmdb_id = NULL,
                            bangumi_id = NULL,
                            imdb_id = NULL
                         WHERE parent_id = ?1 AND kind = 'episode'",
                        [item_id.0],
                    )
                    .map_err(|e| FiraError::new(ErrorCode::Database, e.to_string()))?;
                }
                Ok(())
            })
            .await
    }

    async fn clear_stale_episode_metadata(&self, series_id: MediaItemId) -> Result<()> {
        self.library
            .write(move |conn| {
                conn.execute(
                    "UPDATE media_item SET
                        original_title = NULL,
                        overview = NULL,
                        rating = NULL,
                        poster_path = NULL,
                        backdrop_path = NULL,
                        tmdb_id = NULL,
                        bangumi_id = NULL,
                        imdb_id = NULL
                     WHERE parent_id = ?1 AND kind = 'episode'",
                    [series_id.0],
                )
                .map_err(|e| FiraError::new(ErrorCode::Database, e.to_string()))?;
                Ok(())
            })
            .await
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
        self.enrich_series_episodes_inner(
            service,
            series_id,
            hint_provider,
            hint_provider_id,
            false,
        )
        .await
    }

    async fn enrich_series_episodes_inner(
        &self,
        service: &EnrichService,
        series_id: MediaItemId,
        hint_provider: Option<&str>,
        hint_provider_id: Option<&str>,
        force: bool,
    ) -> Result<u32> {
        let detail = self.library.get_media_detail(series_id).await?;
        if detail.summary.kind != MediaKind::Series || detail.episodes.is_empty() {
            return Ok(0);
        }
        // 非强制自动刮削：若剧集级 `tvshow.nfo` 声明 `<lockdata>true</lockdata>`，严格跳过分集联网刮削。
        if !force {
            let prot = self.inspect_local_protection(series_id).await;
            if prot.has_lock_data {
                return Ok(0);
            }
        }
        // 非强制自动刮削：若单集 `<episodedetails>` 自带 HTTP `<thumb>`，先优先直接缓存本地，再判断是否仍需联网。
        let is_local_art = |p: Option<&str>| {
            p.map(str::trim).is_some_and(|s| {
                !s.is_empty() && !s.starts_with("http://") && !s.starts_with("https://")
            })
        };
        let mut nfo_still_updates: Vec<EpisodeEnrichPayload> = Vec::new();
        if !force {
            for ep in &detail.episodes {
                let Some(url) = ep
                    .poster_path
                    .as_deref()
                    .map(str::trim)
                    .filter(|u| u.starts_with("http://") || u.starts_with("https://"))
                else {
                    continue;
                };
                if let Some(ep_no) = ep.episode_no {
                    if let Some(local_path) = service.download_episode_still(url).await {
                        let s = local_path.to_string_lossy().to_string();
                        nfo_still_updates.push(EpisodeEnrichPayload {
                            season_no: ep.season_no.unwrap_or(1),
                            episode_no: ep_no,
                            poster_path: Some(s.clone()),
                            backdrop_path: Some(s),
                            ..Default::default()
                        });
                    }
                }
            }
        }
        let nfo_still_applied = if !nfo_still_updates.is_empty() {
            self.library
                .apply_episode_enrich_batch_with_options(series_id, nfo_still_updates, false)
                .await
                .unwrap_or(0)
        } else {
            0
        };
        let detail = if nfo_still_applied > 0 {
            self.library.get_media_detail(series_id).await?
        } else {
            detail
        };
        // 非强制自动刮削：若所有分集均已有剧情简介且均有本地封面/剧照（非未缓存的远端 HTTP URL），则跳过重复联网请求。
        // 显式 Fix Match (`force = true`) 绝不跳过，必须全量重拉并覆盖所有分集剧情与截图。
        if !force {
            let needs_ep_enrich = detail.episodes.iter().any(|ep| {
                ep.overview.as_deref().is_none_or(|s| s.trim().is_empty())
                    || !is_local_art(ep.poster_path.as_deref())
            });
            if !needs_ep_enrich {
                return Ok(nfo_still_applied);
            }
        }

        let ids = self.library.get_series_provider_ids(series_id).await?;
        let hint_prov_norm = hint_provider.map(|s| s.trim().to_ascii_lowercase());
        let hint_parsed_id = hint_provider_id.and_then(|s| s.trim().parse::<i64>().ok());
        let (tmdb_id, bangumi_id, tvmaze_id) = match hint_prov_norm.as_deref() {
            Some("tmdb") if force && hint_parsed_id.is_some() => (hint_parsed_id, None, None),
            Some("bangumi" | "bgm") if force && hint_parsed_id.is_some() => {
                (None, hint_parsed_id, None)
            }
            Some("tvmaze") if force && hint_parsed_id.is_some() => (None, None, hint_parsed_id),
            _ => (
                ids.tmdb_id.or_else(|| {
                    (hint_prov_norm.as_deref() == Some("tmdb"))
                        .then_some(hint_parsed_id)
                        .flatten()
                }),
                ids.bangumi_id.or_else(|| {
                    matches!(hint_prov_norm.as_deref(), Some("bangumi" | "bgm"))
                        .then_some(hint_parsed_id)
                        .flatten()
                }),
                (hint_prov_norm.as_deref() == Some("tvmaze"))
                    .then_some(hint_parsed_id)
                    .flatten(),
            ),
        };

        let seasons: Vec<u32> = detail
            .episodes
            .iter()
            .map(|ep| ep.season_no.unwrap_or(1))
            .collect();
        let prefer_anime = should_prefer_anime(
            MediaKind::Series,
            &detail.summary.title,
            detail.summary.original_title.as_deref(),
            detail.file_path.as_deref(),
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

        // 显式重匹配时，即使新剧集暂无部分或全部剧照/剧情，也要清空旧错误剧集遗留的剧情与截图，防止串剧残留。
        if force {
            let _ = self.clear_stale_episode_metadata(series_id).await;
        }
        if remote_eps.is_empty() {
            return Ok(0);
        }

        // 仅对本地实际存在的分集并发下载剧照（最多 120 集，6 路并发）；
        // 当 `force == true` 时忽略旧本地图缓存状态，确保所有匹配分集重新下载并替换新剧集剧照。
        let local_keys: std::collections::HashSet<(u32, u32)> = detail
            .episodes
            .iter()
            .filter_map(|ep| Some((ep.season_no.unwrap_or(1), ep.episode_no?)))
            .collect();
        let has_local_art_keys: std::collections::HashSet<(u32, u32)> = if force {
            std::collections::HashSet::new()
        } else {
            detail
                .episodes
                .iter()
                .filter(|ep| is_local_art(ep.poster_path.as_deref()))
                .filter_map(|ep| Some((ep.season_no.unwrap_or(1), ep.episode_no?)))
                .collect()
        };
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
            .apply_episode_enrich_batch_with_options(series_id, payloads, force)
            .await
    }

    async fn apply_outcome(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        outcome: EnrichOutcome,
        overwrite_local: bool,
        stats: &mut EnrichRunStats,
    ) -> Result<()> {
        self.apply_outcome_with_art(service, item_id, outcome, overwrite_local, None, stats)
            .await
    }

    async fn apply_outcome_with_art(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        outcome: EnrichOutcome,
        overwrite_local: bool,
        prefetched_art: Option<fira_enrich::DownloadedArtwork>,
        stats: &mut EnrichRunStats,
    ) -> Result<()> {
        match outcome {
            EnrichOutcome::AutoApplied(cand) => {
                let provider = cand.provider.clone();
                let provider_id = cand.provider_id.clone();
                let prot = self.inspect_local_protection(item_id).await;
                let existing_detail = self.library.get_media_detail(item_id).await.ok();
                let skip_poster = !overwrite_local
                    && (prot.has_local_poster || prot.has_local_nfo)
                    && existing_detail
                        .as_ref()
                        .is_some_and(|d| is_local_art_path(d.summary.poster_path.as_deref()));
                let skip_backdrop = !overwrite_local
                    && (prot.has_local_backdrop || prot.has_local_nfo)
                    && existing_detail
                        .as_ref()
                        .is_some_and(|d| is_local_art_path(d.summary.backdrop_path.as_deref()));
                let art = match prefetched_art {
                    Some(mut pre) => {
                        if skip_poster {
                            pre.poster_path = None;
                            pre.poster_width = None;
                            pre.poster_height = None;
                        }
                        if skip_backdrop {
                            pre.backdrop_path = None;
                        }
                        pre
                    }
                    None => {
                        service
                            .download_artwork(
                                (!skip_poster)
                                    .then_some(cand.poster_url.as_deref())
                                    .flatten(),
                                (!skip_backdrop)
                                    .then_some(cand.backdrop_url.as_deref())
                                    .flatten(),
                            )
                            .await
                    }
                };
                let poster_dims = art.poster_width.zip(art.poster_height);
                let mut payload = payload_from_candidate(cand, art);
                payload.overwrite_local = overwrite_local;
                self.library.apply_enrich_metadata(item_id, payload).await?;
                if let Ok(detail) = self.library.get_media_detail(item_id).await {
                    let _ = self
                        .sync_provider_genres_and_credits_with_options(
                            service,
                            item_id,
                            detail.summary.kind,
                            &provider,
                            &provider_id,
                            poster_dims,
                            overwrite_local,
                        )
                        .await;
                }
                stats.auto_applied += 1;
                let _ = self
                    .enrich_series_episodes_inner(
                        service,
                        item_id,
                        Some(&provider),
                        Some(&provider_id),
                        overwrite_local,
                    )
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

    /// 实时只读多提供方候选检索（不修改 SQLite，不丢弃低置信度候选，供 Fix Match 交互式挑选）。
    pub async fn search_enrich_candidates(
        &self,
        query: &str,
        year: Option<i32>,
        kind: MediaKind,
        provider: Option<&str>,
        limit: u32,
    ) -> Result<Vec<SearchEnrichCandidate>> {
        let service = self.build_enrich_service()?;
        self.search_enrich_candidates_with_service(&service, query, year, kind, provider, limit)
            .await
    }

    /// 使用指定 [`EnrichService`] 执行实时只读多提供方候选检索（便于离线测试）。
    pub async fn search_enrich_candidates_with_service(
        &self,
        service: &EnrichService,
        query: &str,
        year: Option<i32>,
        kind: MediaKind,
        provider: Option<&str>,
        limit: u32,
    ) -> Result<Vec<SearchEnrichCandidate>> {
        let max_items = if limit == 0 { 15 } else { limit.min(50) } as usize;
        let want_plugin_provider = provider
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .is_some_and(|p| p.starts_with("plugin:"));
        let mut out: Vec<SearchEnrichCandidate> = if want_plugin_provider {
            Vec::new()
        } else {
            let hits = service
                .search_candidates(query, year, kind, provider, max_items)
                .await?;
            hits.into_iter()
                .map(|c| SearchEnrichCandidate {
                    provider: c.provider,
                    provider_id: c.provider_id,
                    media_kind: kind,
                    title: c.title,
                    original_title: c.original_title,
                    year: c.year,
                    overview: c.overview,
                    rating: c.rating,
                    poster_url: c.poster_url,
                    backdrop_url: c.backdrop_url,
                    confidence: c.confidence,
                })
                .collect()
        };

        // Merge enabled Plugin API 1.4 `Capability::Metadata` providers when querying all or a specific `plugin:<id>`.
        if provider.is_none() || want_plugin_provider {
            let plugin_hits = self.invoke_metadata_plugins(query, year, kind).await;
            for hit in plugin_hits {
                if let Some(target_p) = provider.map(str::trim).filter(|s| !s.is_empty()) {
                    if !hit.provider.eq_ignore_ascii_case(target_p) {
                        continue;
                    }
                }
                out.push(hit);
            }
        }

        // 将最近检索结果缓存至内存，确保点击任意提供方（含 iTunes/TVMaze/AniList/IMDb 与 Metadata 插件）都能秒级绑定
        if let Ok(mut cache) = self.search_candidate_cache.write() {
            if cache.len() > 256 {
                cache.clear();
            }
            for c in &out {
                cache.insert(
                    (c.provider.to_ascii_lowercase(), c.provider_id.clone()),
                    EnrichMatch {
                        provider: c.provider.clone(),
                        provider_id: c.provider_id.clone(),
                        title: c.title.clone(),
                        original_title: c.original_title.clone(),
                        year: c.year,
                        overview: c.overview.clone(),
                        rating: c.rating,
                        poster_url: c.poster_url.clone(),
                        backdrop_url: c.backdrop_url.clone(),
                    },
                );
            }
        }

        Ok(out)
    }

    /// 将用户选中的外部提供方候选精确绑定至指定媒体条目。
    ///
    /// 默认严格遵守本地优先策略（`force_overwrite_local = false`）；
    /// 若需覆写已有本地 `.nfo`/海报，请先通过 `__fira_cmd__:enrich:set_manual_overwrite_next` 显式授权，
    /// 或调用 [`Self::apply_enrich_candidate_with_options`] 传入 `force_overwrite_local = true`。
    pub async fn apply_enrich_candidate(
        &self,
        item_id: MediaItemId,
        provider: &str,
        external_id: &str,
        target_kind: Option<MediaKind>,
        apply_to_series: bool,
        write_nfo: bool,
    ) -> Result<ApplyEnrichResult> {
        let opt_in = self.consume_manual_overwrite_opt_in(item_id);
        self.apply_enrich_candidate_with_options(
            item_id,
            provider,
            external_id,
            target_kind,
            apply_to_series,
            write_nfo,
            opt_in,
        )
        .await
    }

    /// 带显式 `force_overwrite_local` 开关的候选精确绑定。
    #[allow(clippy::too_many_arguments)]
    pub async fn apply_enrich_candidate_with_options(
        &self,
        item_id: MediaItemId,
        provider: &str,
        external_id: &str,
        target_kind: Option<MediaKind>,
        apply_to_series: bool,
        write_nfo: bool,
        force_overwrite_local: bool,
    ) -> Result<ApplyEnrichResult> {
        let service = self.build_enrich_service()?;
        self.apply_enrich_candidate_with_service_and_options(
            &service,
            item_id,
            provider,
            external_id,
            target_kind,
            apply_to_series,
            write_nfo,
            force_overwrite_local,
        )
        .await
    }

    /// 使用指定 [`EnrichService`] 执行候选精确绑定（便于离线测试；自动消费 `set_manual_overwrite_next` 授权）。
    #[allow(clippy::too_many_arguments)]
    pub async fn apply_enrich_candidate_with_service(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        provider: &str,
        external_id: &str,
        target_kind: Option<MediaKind>,
        apply_to_series: bool,
        write_nfo: bool,
    ) -> Result<ApplyEnrichResult> {
        let opt_in = self.consume_manual_overwrite_opt_in(item_id);
        self.apply_enrich_candidate_with_service_and_options(
            service,
            item_id,
            provider,
            external_id,
            target_kind,
            apply_to_series,
            write_nfo,
            opt_in,
        )
        .await
    }

    /// 使用指定 [`EnrichService`] 与显式 `force_overwrite_local` 开关执行候选精确绑定（便于离线测试）。
    #[allow(clippy::too_many_arguments)]
    pub async fn apply_enrich_candidate_with_service_and_options(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        provider: &str,
        external_id: &str,
        target_kind: Option<MediaKind>,
        apply_to_series: bool,
        write_nfo: bool,
        force_overwrite_local: bool,
    ) -> Result<ApplyEnrichResult> {
        let prov = provider.trim().to_ascii_lowercase();
        let pid = external_id.trim();
        if prov.is_empty() || pid.is_empty() {
            return Err(FiraError::invalid(
                "provider and external_id must be non-empty",
            ));
        }

        let raw_detail = self.library.get_media_detail(item_id).await?;
        // 若用户在单集上触发 Fix Match 并勾选 apply_to_series，自动提升至其所属剧集并全季刷新。
        let (target_item_id, detail) =
            if apply_to_series && raw_detail.summary.kind == MediaKind::Episode {
                if let Some(parent_id) = raw_detail.summary.parent_id {
                    (parent_id, self.library.get_media_detail(parent_id).await?)
                } else {
                    (item_id, raw_detail)
                }
            } else {
                (item_id, raw_detail)
            };
        let effective_kind = target_kind.unwrap_or(detail.summary.kind);

        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: true,
            finished: false,
            done: 0,
            total: 1,
            current_title: detail.summary.title.clone(),
            ..Default::default()
        })
        .await;

        let cached_hit = self
            .search_candidate_cache
            .read()
            .ok()
            .and_then(|c| c.get(&(prov.clone(), pid.to_string())).cloned());

        // 对 TMDB / Bangumi / IMDb 优先拉取最完整的精确详情，失败时回退到内存检索缓存；
        // 对 iTunes / TVMaze / AniList 优先使用检索缓存，未命中时再发起直连查询。
        let matched = if matches!(prov.as_str(), "tmdb" | "bangumi" | "bgm" | "imdb") {
            match service
                .lookup_by_provider_id(effective_kind, &prov, pid)
                .await
            {
                Ok(Some(m)) => m,
                Ok(None) | Err(_) => cached_hit.ok_or_else(|| {
                    FiraError::not_found(format!("candidate {prov}:{pid} could not be resolved"))
                })?,
            }
        } else if let Some(hit) = cached_hit {
            hit
        } else {
            service
                .lookup_by_provider_id(effective_kind, &prov, pid)
                .await?
                .ok_or_else(|| FiraError::not_found(format!("candidate {prov}:{pid} not found")))?
        };

        // 1. 如需 Movie <-> Series 重分类，安全迁移而不丢失文件与观影进度
        let effective_item_id = if let Some(tk) = target_kind {
            if tk != detail.summary.kind {
                self.library
                    .reclassify_media_item_kind(target_item_id, tk)
                    .await?
            } else {
                target_item_id
            }
        } else {
            target_item_id
        };

        let prot = self.inspect_local_protection(effective_item_id).await;
        let allow_overwrite = force_overwrite_local || !prot.has_any_local();
        let skip_poster = !allow_overwrite
            && (prot.has_local_poster || prot.has_local_nfo)
            && is_local_art_path(detail.summary.poster_path.as_deref());
        let skip_backdrop = !allow_overwrite
            && (prot.has_local_backdrop || prot.has_local_nfo)
            && is_local_art_path(detail.summary.backdrop_path.as_deref());

        // 2. 下载 WebP 海报与横幅剧照（未授权覆写时跳过已有本地艺术图的槽位）
        let art = service
            .download_artwork(
                (!skip_poster)
                    .then_some(matched.poster_url.as_deref())
                    .flatten(),
                (!skip_backdrop)
                    .then_some(matched.backdrop_url.as_deref())
                    .flatten(),
            )
            .await;

        let matched_provider = matched.provider.clone();
        let matched_provider_id = matched.provider_id.clone();
        let tmdb_id = (matched_provider == "tmdb")
            .then(|| matched_provider_id.parse::<i64>().ok())
            .flatten();
        let bangumi_id = (matched_provider == "bangumi")
            .then(|| matched_provider_id.parse::<i64>().ok())
            .flatten();
        let imdb_id = (matched_provider == "imdb" || prov == "imdb")
            .then(|| {
                if matched_provider == "imdb" {
                    matched_provider_id.clone()
                } else {
                    pid.to_ascii_lowercase()
                }
            })
            .filter(|s| s.starts_with("tt"));

        // 仅在允许覆写时（显式 force_overwrite_local == true 或条目无任何本地 NFO/艺术图）清除旧匹配元数据
        if allow_overwrite {
            self.reset_stale_metadata_for_rematch(
                effective_item_id,
                apply_to_series && effective_kind == MediaKind::Series,
            )
            .await?;
        }

        let poster_dims = art.poster_width.zip(art.poster_height);
        let payload = EnrichApplyPayload {
            title: Some(matched.title),
            original_title: matched.original_title,
            year: matched.year,
            overview: matched.overview,
            rating: matched.rating,
            poster_path: art.poster_path.map(|p| p.to_string_lossy().to_string()),
            backdrop_path: art.backdrop_path.map(|p| p.to_string_lossy().to_string()),
            tmdb_id,
            bangumi_id,
            accepted_candidate_id: None,
            overwrite_local: allow_overwrite,
        };
        self.library
            .apply_enrich_metadata(effective_item_id, payload)
            .await?;

        // 3. 记录人工匹配来源与 IMDb ID（如适用）到 overlay_json
        let mut manual_overlay = serde_json::Map::new();
        manual_overlay.insert("match_source".to_string(), json!("manual"));
        manual_overlay.insert("manual_match".to_string(), json!(true));
        manual_overlay.insert("manual_provider".to_string(), json!(prov));
        manual_overlay.insert("manual_external_id".to_string(), json!(pid));
        manual_overlay.insert("recognition_status".to_string(), json!("online_matched"));
        if force_overwrite_local {
            manual_overlay.insert("manual_overwrite".to_string(), json!(true));
        }
        let _ = self
            .library
            .set_manual_metadata_override(
                effective_item_id,
                ManualMetadataOverride {
                    imdb_id: if allow_overwrite {
                        imdb_id.map(Some)
                    } else {
                        None
                    },
                    overlay_json: Some(serde_json::Value::Object(manual_overlay)),
                    ..Default::default()
                },
            )
            .await;

        // 4. 同步类型标签、演职员与标准化 overlay_json（单次 TMDB 往返 + 可选增强源补全）
        let _ = self
            .sync_provider_genres_and_credits_with_options(
                service,
                effective_item_id,
                effective_kind,
                &matched_provider,
                &matched_provider_id,
                poster_dims,
                allow_overwrite,
            )
            .await;

        // 5. 若为剧集且开启同步分集刮削，按 allow_overwrite 决定仅补空还是强制覆写
        let episodes_updated = if apply_to_series && effective_kind == MediaKind::Series {
            self.enrich_series_episodes_inner(
                service,
                effective_item_id,
                Some(&matched_provider),
                Some(&matched_provider_id),
                allow_overwrite,
            )
            .await
            .unwrap_or(0)
        } else {
            0
        };

        // 6. 可选写出 TMM `.nfo` + 侧车艺术图包（未授权覆写时严禁覆盖已有磁盘 `.nfo`）
        let mut nfo_written = false;
        let mut nfo_path = None;
        if write_nfo {
            if let Ok(rep) = self
                .write_nfo_bundle_for_item(
                    effective_item_id,
                    allow_overwrite,
                    apply_to_series,
                    true,
                )
                .await
            {
                nfo_written = true;
                nfo_path = Some(rep.main_nfo_path);
            }
        }

        let updated_detail = self.library.get_media_detail(effective_item_id).await.ok();
        let final_title = updated_detail
            .as_ref()
            .map(|d| d.summary.title.clone())
            .unwrap_or_else(|| detail.summary.title.clone());
        let final_orig = updated_detail
            .as_ref()
            .and_then(|d| d.summary.original_title.clone());
        let final_year = updated_detail.as_ref().and_then(|d| d.summary.year);

        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: false,
            finished: true,
            done: 1,
            total: 1,
            current_title: final_title.clone(),
            matched: 1,
            ..Default::default()
        })
        .await;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });

        Ok(ApplyEnrichResult {
            item_id: effective_item_id,
            media_kind: effective_kind,
            title: final_title,
            original_title: final_orig,
            year: final_year,
            episodes_updated,
            nfo_written,
            nfo_path,
        })
    }

    /// 列出未识别、待确认或缺失海报的影视条目，并附加 `smart_parser` 实时预测结果（供 Match Workbench 渲染）。
    pub async fn list_unmatched_or_low_confidence_items(
        &self,
        source_id: Option<SourceId>,
        filter: &str,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MatchWorkbenchItem>> {
        let rows = self
            .library
            .list_unmatched_or_low_confidence_items(source_id, filter, limit, offset)
            .await?;

        Ok(rows
            .into_iter()
            .map(|row| {
                let parsed = row
                    .file_path
                    .as_deref()
                    .and_then(parse_smart_from_rel_path)
                    .unwrap_or_else(|| {
                        fira_scanner::filename::parse_video_filename(&row.title, None)
                    });
                MatchWorkbenchItem {
                    item_id: row.item_id,
                    media_kind: row.kind,
                    title: row.title,
                    original_title: row.original_title,
                    year: row.year,
                    poster_path: row.poster_path,
                    source_id: row.source_id,
                    source_name: row.source_name,
                    file_path: row.file_path,
                    status: row.status,
                    parsed_title_guess: parsed.title,
                    parsed_secondary_title: parsed.secondary_title,
                    parsed_year_guess: parsed.year,
                    parsed_season: parsed.season,
                    parsed_episode: parsed.episode,
                    parse_confidence: parsed.parse_confidence,
                    top_candidate: row.top_candidate,
                }
            })
            .collect())
    }

    /// 一键批量智能刮削未识别条目：对原始 NAS/网盘路径重新运行 `smart_parser` 提取清洗片名与嵌入式 ID，
    /// 并发执行多阶段刮削回退链，并可选自动导出 TMM `.nfo` 包。
    pub async fn batch_auto_scrape_unmatched(
        &self,
        source_id: Option<SourceId>,
        write_nfo: bool,
        limit: u32,
    ) -> Result<BatchScrapeResult> {
        let service = self.build_enrich_service()?;
        self.batch_auto_scrape_unmatched_with_service(&service, source_id, write_nfo, limit)
            .await
    }

    /// 使用指定 [`EnrichService`] 执行批量一键智能刮削（支持协作式取消，便于离线测试）。
    pub async fn batch_auto_scrape_unmatched_with_service(
        &self,
        service: &EnrichService,
        source_id: Option<SourceId>,
        write_nfo: bool,
        limit: u32,
    ) -> Result<BatchScrapeResult> {
        self.enrich_cancel
            .store(false, std::sync::atomic::Ordering::SeqCst);
        let effective_limit = if limit == 0 { 200 } else { limit.min(1000) };
        let items = self
            .library
            .list_items_needing_enrich_for_source(source_id, effective_limit)
            .await?;
        if items.is_empty() {
            self.publish_enrich_progress(EnrichProgressSnapshot {
                active: false,
                finished: true,
                done: 0,
                total: 0,
                ..Default::default()
            })
            .await;
            return Ok(BatchScrapeResult::default());
        }

        let total = items.len() as u32;
        let first_title = items.first().map(|i| i.title.clone()).unwrap_or_default();
        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: true,
            finished: false,
            done: 0,
            total,
            current_title: first_title,
            ..Default::default()
        })
        .await;

        let mut summary = BatchScrapeResult::default();
        let mut pending_online = Vec::with_capacity(items.len());
        for item in items {
            if self.is_enrich_cancelled() {
                break;
            }
            if item.has_local_nfo {
                let prot = self.inspect_local_protection(item.id).await;
                if let Ok(detail) = self.library.get_media_detail(item.id).await {
                    let filled = self
                        .try_fill_artwork_from_nfo_urls(service, item.id, &detail, &prot)
                        .await;
                    let refreshed = if filled {
                        summary.auto_applied += 1;
                        self.library
                            .get_media_detail(item.id)
                            .await
                            .unwrap_or(detail)
                    } else {
                        detail
                    };
                    if is_complete_local_item(&refreshed, &prot) {
                        summary.processed += 1;
                        continue;
                    }
                }
            }
            pending_online.push(item);
        }

        if self.is_enrich_cancelled() {
            self.publish_enrich_progress(EnrichProgressSnapshot {
                active: false,
                finished: true,
                done: summary.processed,
                total,
                current_title: String::new(),
                matched: summary.auto_applied,
                pending_review: summary.pending_review,
                failed: summary.no_match,
                ..Default::default()
            })
            .await;
            return Ok(summary);
        }

        let sem = std::sync::Arc::new(tokio::sync::Semaphore::new(METADATA_CONCURRENCY));
        let art_sem = std::sync::Arc::new(tokio::sync::Semaphore::new(ARTWORK_CONCURRENCY));
        let mut set = tokio::task::JoinSet::new();
        for item in pending_online {
            let item_title = item.title.clone();
            let prot = self.inspect_local_protection(item.id).await;
            let existing_detail =
                if prot.has_local_poster || prot.has_local_backdrop || prot.has_local_nfo {
                    self.library.get_media_detail(item.id).await.ok()
                } else {
                    None
                };
            let skip_poster = (prot.has_local_poster || prot.has_local_nfo)
                && existing_detail
                    .as_ref()
                    .is_some_and(|d| is_local_art_path(d.summary.poster_path.as_deref()));
            let skip_backdrop = (prot.has_local_backdrop || prot.has_local_nfo)
                && existing_detail
                    .as_ref()
                    .is_some_and(|d| is_local_art_path(d.summary.backdrop_path.as_deref()));
            let query = build_smart_enrich_query_from_row(&item);
            let svc = service.clone();
            let permit_sem = sem.clone();
            let artwork_sem = art_sem.clone();
            let cancel_flag = self.enrich_cancel.clone();
            set.spawn(async move {
                let _permit = permit_sem.acquire_owned().await;
                if cancel_flag.load(std::sync::atomic::Ordering::Acquire) {
                    return None;
                }
                let item_id = query.item_id;
                let outcome = match svc.enrich_one(&query).await {
                    Ok(out) => out,
                    Err(err) => {
                        tracing::warn!(
                            target: "fira_core::enrich",
                            item_id = %item_id,
                            error = %err,
                            "enrich_one failed in batch_auto_scrape_unmatched"
                        );
                        EnrichOutcome::NoMatch
                    }
                };
                drop(_permit);
                let prefetched_art = if let EnrichOutcome::AutoApplied(ref cand) = outcome {
                    if !cancel_flag.load(std::sync::atomic::Ordering::Acquire) {
                        let _art_permit = artwork_sem.acquire_owned().await;
                        Some(
                            svc.download_artwork(
                                (!skip_poster)
                                    .then_some(cand.poster_url.as_deref())
                                    .flatten(),
                                (!skip_backdrop)
                                    .then_some(cand.backdrop_url.as_deref())
                                    .flatten(),
                            )
                            .await,
                        )
                    } else {
                        None
                    }
                } else {
                    None
                };
                Some((item_id, item_title, outcome, prefetched_art))
            });
        }

        while let Some(joined) = set.join_next().await {
            if self.is_enrich_cancelled() {
                set.abort_all();
                break;
            }
            if let Ok(Some((item_id, item_title, outcome, prefetched_art))) = joined {
                summary.processed += 1;
                let was_auto = matches!(outcome, EnrichOutcome::AutoApplied(_));
                let mut inner_stats = EnrichRunStats::default();
                if self
                    .apply_outcome_with_art(
                        service,
                        item_id,
                        outcome,
                        false,
                        prefetched_art,
                        &mut inner_stats,
                    )
                    .await
                    .is_ok()
                {
                    summary.auto_applied += inner_stats.auto_applied;
                    summary.pending_review += inner_stats.pending_review;
                    summary.no_match += inner_stats.no_match;
                    // 自动批量刮削严禁覆写磁盘上已有的 `.nfo` 与本地侧车艺术图（overwrite = false）
                    if was_auto
                        && write_nfo
                        && self
                            .write_nfo_bundle_for_item(item_id, false, true, true)
                            .await
                            .is_ok()
                    {
                        summary.nfo_written += 1;
                    }
                } else {
                    summary.no_match += 1;
                }
                self.publish_enrich_progress(EnrichProgressSnapshot {
                    active: true,
                    finished: false,
                    done: summary.processed,
                    total,
                    current_title: item_title,
                    matched: summary.auto_applied,
                    pending_review: summary.pending_review,
                    failed: summary.no_match,
                    ..Default::default()
                })
                .await;
            }
        }

        self.publish_enrich_progress(EnrichProgressSnapshot {
            active: false,
            finished: true,
            done: if self.is_enrich_cancelled() {
                summary.processed
            } else {
                total
            },
            total,
            current_title: String::new(),
            matched: summary.auto_applied,
            pending_review: summary.pending_review,
            failed: summary.no_match,
            ..Default::default()
        })
        .await;
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Catalog,
        });
        Ok(summary)
    }

    /// 将刮削解析出的类型标签与演职员列表持久化到资料库（默认不覆写已有本地类型/演职员）。
    pub async fn apply_enriched_genres_and_credits(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
        credits: Vec<CreditInput>,
    ) -> Result<()> {
        self.apply_enriched_genres_and_credits_with_options(item_id, genres, credits, false)
            .await
    }

    /// 将刮削解析出的类型标签与演职员列表持久化到资料库；当 `overwrite_local == false` 时仅在原列表为空时补填。
    pub async fn apply_enriched_genres_and_credits_with_options(
        &self,
        item_id: MediaItemId,
        genres: Vec<String>,
        credits: Vec<CreditInput>,
        overwrite_local: bool,
    ) -> Result<()> {
        if !genres.is_empty() {
            self.library
                .upsert_item_genres_with_options(item_id, genres, overwrite_local)
                .await?;
        }
        if !credits.is_empty() {
            self.library
                .upsert_item_credits_with_options(item_id, credits, overwrite_local)
                .await?;
        }
        Ok(())
    }

    async fn optional_provider_key(&self, key: &str) -> Option<String> {
        if let Some(secret) = self
            .credentials
            .as_ref()
            .and_then(|s| s.get(key))
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
        {
            return Some(secret);
        }
        self.library
            .get_setting(key.to_string())
            .await
            .ok()
            .flatten()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    }

    #[allow(clippy::too_many_arguments)]
    async fn sync_provider_genres_and_credits_with_options(
        &self,
        service: &EnrichService,
        item_id: MediaItemId,
        kind: MediaKind,
        provider: &str,
        provider_id: &str,
        poster_dims: Option<(u32, u32)>,
        overwrite_local: bool,
    ) -> Result<()> {
        let mut genres = Vec::new();
        let mut credits = Vec::new();
        let mut overlay = serde_json::Map::new();
        let mut external_ids = serde_json::Map::new();
        let mut resolved_imdb_id: Option<String> = None;
        let mut resolved_tvdb_id: Option<i64> = None;
        let mut resolved_clearlogo: Option<String> = None;
        let mut resolved_content_rating: Option<String> = None;
        let mut resolved_season_posters = serde_json::Map::new();
        let mut item_title_for_wiki: Option<String> = None;

        let existing_prot = self.inspect_local_protection(item_id).await;
        let recognition_status = if !overwrite_local && existing_prot.has_local_nfo {
            "nfo_matched"
        } else {
            "online_matched"
        };
        overlay.insert("recognition_status".to_string(), json!(recognition_status));
        if let Some((w, h)) = poster_dims {
            overlay.insert("poster_width".to_string(), json!(w));
            overlay.insert("poster_height".to_string(), json!(h));
        }

        match provider {
            "tmdb" => {
                if let Ok(tmdb_num) = provider_id.parse::<i64>() {
                    external_ids.insert("tmdb_id".to_string(), json!(tmdb_num));
                    if service.tmdb().is_configured() {
                        if let Ok(Some(detail)) = service.tmdb().fetch_detail(kind, tmdb_num).await
                        {
                            let (g, c) = parse_tmdb_detail_genres_and_credits_with_image_base(
                                &detail.raw_json,
                                service.tmdb().image_base(),
                            );
                            genres = if g.is_empty() { detail.genres } else { g };
                            credits = c;
                            overlay.insert("adult".to_string(), json!(detail.adult));
                            resolved_content_rating = detail.content_rating;
                            resolved_clearlogo = detail.clearlogo_url;
                            resolved_imdb_id = detail.external_ids.imdb_id;
                            resolved_tvdb_id = detail.external_ids.tvdb_id;
                            for (season_no, url) in detail.season_posters {
                                resolved_season_posters.insert(season_no.to_string(), json!(url));
                            }
                            item_title_for_wiki = Some(detail.base.title);
                        }
                    }
                }
            }
            "bangumi" => {
                if let Ok(bgm_num) = provider_id.parse::<i64>() {
                    external_ids.insert("bangumi_id".to_string(), json!(bgm_num));
                }
                let token = self
                    .credentials
                    .as_ref()
                    .and_then(|s| s.get(CRED_BANGUMI_TOKEN))
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty());
                if let Ok((g, c)) = fetch_bangumi_genres_and_credits(
                    shared_enrich_http_client(),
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
            "imdb" => {
                let norm = provider_id.trim().to_ascii_lowercase();
                if norm.starts_with("tt") {
                    resolved_imdb_id = Some(norm);
                }
            }
            "tvdb" => {
                if let Ok(tid) = provider_id.parse::<i64>() {
                    resolved_tvdb_id = Some(tid);
                }
            }
            _ => {}
        }

        // 可选第三方增强源补全（Fanart.tv / TVDB v4 / OMDb / 零密钥 Wikidata）
        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let fanart_key = self.optional_provider_key(CRED_FANART_API_KEY).await;
        if let Some(key) = fanart_key {
            if resolved_clearlogo.is_none() || (is_tv && resolved_season_posters.is_empty()) {
                if let Ok(fanart) = FanartClient::with_endpoint(
                    fira_enrich::DEFAULT_FANART_API_BASE,
                    Some(key),
                    shared_enrich_http_client().clone(),
                ) {
                    let fetched = if is_tv {
                        if let Some(tid) = resolved_tvdb_id {
                            fanart.fetch_tv(&tid.to_string()).await.ok().flatten()
                        } else {
                            None
                        }
                    } else {
                        let lookup = resolved_imdb_id
                            .as_deref()
                            .or_else(|| (provider == "tmdb").then_some(provider_id));
                        if let Some(id) = lookup {
                            fanart.fetch_movie(id).await.ok().flatten()
                        } else {
                            None
                        }
                    };
                    if let Some(fa) = fetched {
                        if resolved_clearlogo.is_none() {
                            resolved_clearlogo = fa.clearlogo_url;
                        }
                        if resolved_season_posters.is_empty() {
                            for (s, url) in fa.season_posters {
                                resolved_season_posters.insert(s.to_string(), json!(url));
                            }
                        }
                    }
                }
            }
        }

        if is_tv {
            if let (Some(tvdb_id), Some(key)) = (
                resolved_tvdb_id,
                self.optional_provider_key(CRED_TVDB_API_KEY).await,
            ) {
                if resolved_clearlogo.is_none() || resolved_season_posters.is_empty() {
                    let pin = self.optional_provider_key(CRED_TVDB_PIN).await;
                    if let Ok(tvdb) = TvdbClient::with_endpoint(
                        fira_enrich::DEFAULT_TVDB_API_BASE,
                        Some(key),
                        pin,
                        shared_enrich_http_client().clone(),
                    ) {
                        if let Ok(Some(det)) = tvdb.fetch_series_extended(tvdb_id).await {
                            if resolved_clearlogo.is_none() {
                                resolved_clearlogo = det.clearlogo_url;
                            }
                            for (s, url) in det.season_posters {
                                resolved_season_posters
                                    .entry(s.to_string())
                                    .or_insert_with(|| json!(url));
                            }
                            if resolved_imdb_id.is_none() {
                                resolved_imdb_id = det.imdb_id;
                            }
                        }
                    }
                }
            }
        }

        if let (Some(imdb_id), Some(key)) = (
            resolved_imdb_id.as_deref(),
            self.optional_provider_key(CRED_OMDB_API_KEY).await,
        ) {
            if let Ok(omdb) = OmdbClient::with_endpoint(
                fira_enrich::DEFAULT_OMDB_API_BASE,
                Some(key),
                shared_enrich_http_client().clone(),
            ) {
                if let Ok(Some(meta)) = omdb.fetch_by_imdb_id(imdb_id).await {
                    if resolved_content_rating.is_none() {
                        resolved_content_rating = meta.rated;
                    }
                    let mut ratings = serde_json::Map::new();
                    if let Some(v) = meta.imdb_rating {
                        ratings.insert("imdb".to_string(), json!(v));
                    }
                    if let Some(v) = meta.rotten_tomatoes_score {
                        ratings.insert("rotten_tomatoes".to_string(), json!(v));
                    }
                    if let Some(v) = meta.metacritic_score {
                        ratings.insert("metacritic".to_string(), json!(v));
                    }
                    if !ratings.is_empty() {
                        overlay.insert(
                            "omdb_ratings".to_string(),
                            serde_json::Value::Object(ratings),
                        );
                    }
                }
            }
        }

        // 零密钥 Wikidata 兜底：当主标题缺少中文时，按 IMDb ID 补全中文别名与跨库 ID
        let missing_cjk = item_title_for_wiki
            .as_deref()
            .is_some_and(|t| !t.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c)));
        if missing_cjk {
            if let Some(imdb_id) = resolved_imdb_id.as_deref() {
                if let Ok(wiki) = WikidataClient::with_endpoints(
                    fira_enrich::DEFAULT_WIKIDATA_API_BASE,
                    fira_enrich::DEFAULT_WIKIDATA_SPARQL_ENDPOINT,
                    shared_enrich_http_client().clone(),
                ) {
                    if let Ok(Some(ent)) = wiki.lookup_by_imdb_id(imdb_id).await {
                        if let Some(zh) = ent.zh_hans_title.or(ent.zh_hant_title) {
                            overlay.insert("zh_title_alias".to_string(), json!(zh));
                        }
                        if !external_ids.contains_key("tmdb_id") {
                            if let Some(tid) = ent.tmdb_movie_id.or(ent.tmdb_tv_id) {
                                external_ids.insert("tmdb_id".to_string(), json!(tid));
                            }
                        }
                    }
                }
            }
        }

        if let Some(ref iid) = resolved_imdb_id {
            external_ids.insert("imdb_id".to_string(), json!(iid));
        }
        if let Some(tid) = resolved_tvdb_id {
            external_ids.insert("tvdb_id".to_string(), json!(tid));
        }
        if let Some(rating) = resolved_content_rating {
            overlay.insert("content_rating".to_string(), json!(rating));
        }
        if let Some(logo) = resolved_clearlogo {
            overlay.insert("clearlogo_url".to_string(), json!(logo));
        }
        if !resolved_season_posters.is_empty() {
            overlay.insert(
                "season_posters".to_string(),
                serde_json::Value::Object(resolved_season_posters),
            );
        }
        if !external_ids.is_empty() {
            overlay.insert(
                "external_ids".to_string(),
                serde_json::Value::Object(external_ids),
            );
        }

        let imdb_update = if overwrite_local {
            resolved_imdb_id.map(Some)
        } else {
            None
        };
        let _ = self
            .library
            .set_manual_metadata_override(
                item_id,
                ManualMetadataOverride {
                    imdb_id: imdb_update,
                    overlay_json: Some(serde_json::Value::Object(overlay)),
                    ..Default::default()
                },
            )
            .await;

        self.apply_enriched_genres_and_credits_with_options(
            item_id,
            genres,
            credits,
            overwrite_local,
        )
        .await
    }
}

#[derive(Debug, Clone, Default)]
struct LocalMetaProtection {
    has_local_nfo: bool,
    has_local_poster: bool,
    has_local_backdrop: bool,
    has_lock_data: bool,
    nfo_poster_url: Option<String>,
    nfo_backdrop_url: Option<String>,
}

impl LocalMetaProtection {
    fn has_any_local(&self) -> bool {
        self.has_local_nfo || self.has_local_poster || self.has_local_backdrop || self.has_lock_data
    }
}

fn is_local_art_path(path: Option<&str>) -> bool {
    path.map(str::trim)
        .is_some_and(|s| !s.is_empty() && !s.starts_with("http://") && !s.starts_with("https://"))
}

fn is_complete_local_item(
    detail: &fira_library::MediaItemDetail,
    prot: &LocalMetaProtection,
) -> bool {
    if !prot.has_local_nfo {
        return false;
    }
    if detail.summary.title.trim().is_empty()
        || !is_local_art_path(detail.summary.poster_path.as_deref())
    {
        return false;
    }
    if prot.has_lock_data {
        return true;
    }
    if detail
        .summary
        .overview
        .as_deref()
        .is_none_or(|s| s.trim().is_empty())
    {
        return false;
    }
    if detail.summary.kind == MediaKind::Series {
        let ep_incomplete = detail.episodes.iter().any(|ep| {
            ep.kind == MediaKind::Episode
                && (ep.overview.as_deref().is_none_or(|s| s.trim().is_empty())
                    || !is_local_art_path(ep.poster_path.as_deref()))
        });
        if ep_incomplete {
            return false;
        }
    }
    true
}

/// 从 TMDB `/movie/{id}?append_to_response=credits` 或 `/tv/{id}?append_to_response=credits`
/// 响应 JSON 中提取类型标签与核心演职员列表（使用默认 TMDB 图片基地址）。
pub fn parse_tmdb_detail_genres_and_credits(
    payload: &serde_json::Value,
) -> (Vec<String>, Vec<CreditInput>) {
    parse_tmdb_detail_genres_and_credits_with_image_base(
        payload,
        fira_enrich::DEFAULT_TMDB_IMAGE_BASE,
    )
}

/// 从 TMDB 详情 JSON 中提取类型标签与核心演职员列表，演员头像 URL 严格使用传入的 `image_base`
/// （修复自定义图片代理域名下演职员头像仍硬编码 `image.tmdb.org` 的问题）。
pub fn parse_tmdb_detail_genres_and_credits_with_image_base(
    payload: &serde_json::Value,
    image_base: &str,
) -> (Vec<String>, Vec<CreditInput>) {
    let base = image_base.trim().trim_end_matches('/');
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
                    .map(|p| {
                        let slash = if p.starts_with('/') { "" } else { "/" };
                        format!("{base}/w185{slash}{p}")
                    }),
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

async fn fetch_bangumi_genres_and_credits(
    client: &reqwest::Client,
    api_base: &str,
    token: Option<&str>,
    subject_id: &str,
) -> Result<(Vec<String>, Vec<CreditInput>)> {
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
        overwrite_local: false,
    }
}

fn should_prefer_anime(
    _kind: MediaKind,
    title: &str,
    original: Option<&str>,
    file_path: Option<&str>,
) -> bool {
    if contains_kana(title) || original.is_some_and(contains_kana) {
        return true;
    }
    if let Some(path) = file_path {
        let lower = path.to_ascii_lowercase();
        let anime_dir_markers = [
            "动漫",
            "番剧",
            "动画",
            "国漫",
            "日漫",
            "/anime/",
            "\\anime\\",
            "bangumi",
        ];
        if anime_dir_markers.iter().any(|m| lower.contains(m))
            || lower.starts_with("anime/")
            || lower.starts_with("anime\\")
        {
            return true;
        }
        // 含真实字幕组方括号前缀（如 `[ANi]`、`[LoliHouse]`）通常为番剧压制源
        let file_name = path.rsplit(['/', '\\']).next().unwrap_or(path);
        let stem = file_name
            .rsplit_once('.')
            .map(|(s, _)| s)
            .unwrap_or(file_name);
        if fira_scanner::smart_parser::extract_true_leading_group(stem).is_some() {
            return true;
        }
    }
    false
}

fn parse_smart_from_rel_path(rel_path: &str) -> Option<fira_scanner::filename::ParsedFilename> {
    let parts: Vec<&str> = rel_path
        .split(['/', '\\'])
        .filter(|s| !s.is_empty())
        .collect();
    let (file_name, parents) = parts.split_last()?;
    let ancestors: Vec<&str> = parents.iter().rev().copied().take(4).collect();
    Some(fira_scanner::smart_parser::parse_filename_with_ancestors(
        file_name, &ancestors, None, None,
    ))
}

fn build_smart_enrich_query_from_row(item: &fira_library::ItemForEnrichWithPath) -> EnrichQuery {
    let smart = item
        .file_path
        .as_deref()
        .and_then(parse_smart_from_rel_path);

    // 若数据库中仍是未匹配条目且 smart_parser 能解析出更干净的标题（拯救旧扫描遗留脏标题），优先采用
    let has_external_id = item.tmdb_id.is_some()
        || item.bangumi_id.is_some()
        || item
            .imdb_id
            .as_deref()
            .is_some_and(|s| !s.trim().is_empty());

    let (title, original_title, year) = if item.has_local_nfo {
        // 严格保留本地 `.nfo` 标题，绝不用文件名解析结果替换 NFO 标题
        let best_orig = item
            .original_title
            .clone()
            .or_else(|| smart.as_ref().and_then(|p| p.secondary_title.clone()));
        let best_year = item.year.or_else(|| smart.as_ref().and_then(|p| p.year));
        (item.title.clone(), best_orig, best_year)
    } else if !has_external_id {
        if let Some(ref p) = smart {
            let best_title = if !p.title.trim().is_empty() && p.parse_confidence >= 0.60 {
                p.title.clone()
            } else {
                item.title.clone()
            };
            let best_orig = item
                .original_title
                .clone()
                .or_else(|| p.secondary_title.clone());
            let best_year = item.year.or(p.year);
            (best_title, best_orig, best_year)
        } else {
            (item.title.clone(), item.original_title.clone(), item.year)
        }
    } else {
        (item.title.clone(), item.original_title.clone(), item.year)
    };

    let prefer_anime = should_prefer_anime(
        item.kind,
        &title,
        original_title.as_deref(),
        item.file_path.as_deref(),
    );

    EnrichQuery {
        item_id: item.id,
        kind: item.kind,
        title,
        original_title,
        year,
        prefer_anime,
        embedded_tmdb_id: item
            .tmdb_id
            .or_else(|| smart.as_ref().and_then(|p| p.embedded_tmdb_id)),
        embedded_imdb_id: item
            .imdb_id
            .clone()
            .or_else(|| smart.as_ref().and_then(|p| p.embedded_imdb_id.clone())),
        embedded_bangumi_id: item
            .bangumi_id
            .or_else(|| smart.as_ref().and_then(|p| p.embedded_bangumi_id)),
        folder_title_hint: smart.as_ref().and_then(|p| p.folder_title_hint.clone()),
        season_hint: smart.as_ref().and_then(|p| p.season),
    }
}

fn contains_kana(s: &str) -> bool {
    s.chars()
        .any(|c| ('\u{3040}'..='\u{309F}').contains(&c) || ('\u{30A0}'..='\u{30FF}').contains(&c))
}

struct ParsedManualMatch {
    provider: String,
    provider_id: String,
    kind: MediaKind,
    force_overwrite_local: bool,
}

struct ParsedManualQuery {
    title: String,
    year: Option<i32>,
    kind: MediaKind,
    force_overwrite_local: bool,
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
    let force_overwrite_local = val
        .get("force_overwrite_local")
        .or_else(|| val.get("overwrite_local"))
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    Some(ParsedManualMatch {
        provider,
        provider_id,
        kind,
        force_overwrite_local,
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
            let force_overwrite_local = obj
                .get("force_overwrite_local")
                .or_else(|| obj.get("overwrite_local"))
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            return Some(ParsedManualQuery {
                title,
                year,
                kind,
                force_overwrite_local,
            });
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
        force_overwrite_local: false,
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
                allow_insecure_tls: false,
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
            .route("/img/w780/ep1_still.png", get(|| async { TINY_PNG }))
            .route("/img/w780/ep2_still.png", get(|| async { TINY_PNG }));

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
        assert!(cached_still.ends_with(".jpg"));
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
                allow_insecure_tls: false,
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
        assert!(still.ends_with(".jpg"));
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
                allow_insecure_tls: false,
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

    #[test]
    fn should_prefer_anime_only_triggers_for_anime_signals_not_generic_series() {
        // Western & Chinese live-action dramas must NOT prefer Bangumi over TMDB!
        assert!(!should_prefer_anime(
            MediaKind::Series,
            "Breaking Bad",
            None,
            Some("TV/Breaking Bad/S01E01.mkv")
        ));
        assert!(!should_prefer_anime(
            MediaKind::Series,
            "繁花",
            Some("Blossoms Shanghai"),
            Some("剧集/繁花 (2023)/01.mkv")
        ));
        assert!(!should_prefer_anime(
            MediaKind::Series,
            "庆余年",
            None,
            Some("剧集/庆余年第二季/第05集.mp4")
        ));

        // Kana / anime folder / fansub group SHOULD prefer anime
        assert!(should_prefer_anime(
            MediaKind::Series,
            "葬送的芙莉莲",
            Some("葬送のフリーレン"),
            None
        ));
        assert!(should_prefer_anime(
            MediaKind::Series,
            "Frieren",
            None,
            Some("番剧/Frieren/01.mkv")
        ));
        assert!(should_prefer_anime(
            MediaKind::Series,
            "葬送的芙莉莲",
            None,
            Some("Downloads/[ANi] 葬送的芙莉莲 - 12 [1080P].mp4")
        ));
    }

    #[tokio::test]
    async fn live_search_apply_reclassify_and_workbench_flow_works_end_to_end() {
        use axum::{routing::get, Json, Router};
        use std::collections::BTreeMap;

        let dir = std::env::temp_dir().join(format!(
            "fira_tmm_workbench_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        let messy_dir = media_dir.join("网盘").join("电影");
        std::fs::create_dir_all(&messy_dir).unwrap();
        std::fs::write(
            messy_dir.join("【4K高码】流浪地球2.The.Wandering.Earth.II.2023.国粤双语.HDR.mkv"),
            b"movie",
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "MessyNAS".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        // 1. Match Workbench lists unmatched item with smart_parser preview
        let wb = core
            .list_unmatched_or_low_confidence_items(Some(sid), "unmatched", 20, 0)
            .await
            .unwrap();
        assert_eq!(wb.len(), 1);
        assert_eq!(wb[0].status, "unmatched");
        assert_eq!(wb[0].parsed_title_guess, "流浪地球2");
        assert_eq!(
            wb[0].parsed_secondary_title.as_deref(),
            Some("The Wandering Earth II")
        );
        assert_eq!(wb[0].parsed_year_guess, Some(2023));
        let item_id = wb[0].item_id;

        // 2. Mock TMDB server for read-only live search & apply
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let app = Router::new()
            .route(
                "/3/search/movie",
                get(|| async {
                    Json(serde_json::json!({
                        "results": [{
                            "id": 842675,
                            "title": "流浪地球2",
                            "original_title": "The Wandering Earth II",
                            "release_date": "2023-01-22",
                            "overview": "太阳即将毁灭，人类在地球表面建造出巨大的推进器。",
                            "vote_average": 8.1
                        }]
                    }))
                }),
            )
            .route(
                "/3/movie/842675",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 842675,
                        "title": "流浪地球2",
                        "original_title": "The Wandering Earth II",
                        "release_date": "2023-01-22",
                        "overview": "太阳即将毁灭，人类在地球表面建造出巨大的推进器。",
                        "vote_average": 8.1
                    }))
                }),
            )
            .route(
                "/3/tv/209523",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 209523,
                        "name": "繁花",
                        "original_name": "Blossoms Shanghai",
                        "first_air_date": "2023-12-27",
                        "overview": "九十年代上海滩商战。",
                        "vote_average": 8.7
                    }))
                }),
            );
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let http = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("http://{addr}/3"),
            format!("http://{addr}/t/p"),
            Some("mock-key".into()),
            http,
        )
        .unwrap();
        let artwork = ArtworkCache::new(dir.join("data").join("artwork")).unwrap();
        let service = EnrichService::new(tmdb, fira_enrich::BangumiClient::disabled(), artwork)
            .without_keyless_providers();

        // Read-only live search does NOT mutate SQLite
        let hits = core
            .search_enrich_candidates_with_service(
                &service,
                "流浪地球2",
                Some(2023),
                MediaKind::Movie,
                Some("tmdb"),
                10,
            )
            .await
            .unwrap();
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].provider_id, "842675");
        let wb_still_unmatched = core
            .list_unmatched_or_low_confidence_items(Some(sid), "unmatched", 20, 0)
            .await
            .unwrap();
        assert_eq!(wb_still_unmatched.len(), 1);

        // Apply candidate + write TMM .nfo
        let applied = core
            .apply_enrich_candidate_with_service(
                &service, item_id, "tmdb", "842675", None, false, true,
            )
            .await
            .unwrap();
        assert_eq!(applied.title, "流浪地球2");
        assert!(applied.nfo_written);
        assert!(applied
            .nfo_path
            .as_deref()
            .is_some_and(|p| std::path::Path::new(p).exists()));

        // Reclassify Movie -> Series safely without losing media_file
        let reclassified = core
            .apply_enrich_candidate_with_service(
                &service,
                item_id,
                "tmdb",
                "209523",
                Some(MediaKind::Series),
                false,
                false,
            )
            .await
            .unwrap();
        assert_eq!(reclassified.media_kind, MediaKind::Series);
        let after_reclass = core.library().get_media_detail(item_id).await.unwrap();
        assert_eq!(after_reclass.summary.kind, MediaKind::Series);
        assert_eq!(after_reclass.episodes.len(), 1);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn enrich_library_emits_incremental_progress_events_and_completion_snapshot() {
        let dir = std::env::temp_dir().join(format!(
            "fira_enrich_progress_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        std::fs::write(media_dir.join("Interstellar.2014.mkv"), b"m1").unwrap();
        std::fs::write(media_dir.join("The.Matrix.1999.mkv"), b"m2").unwrap();
        std::fs::write(media_dir.join("Unknown.Tape.2005.mkv"), b"m3").unwrap();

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
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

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
                                    "overview": "穿越虫洞。",
                                    "vote_average": 8.4,
                                    "poster_path": "/interstellar.png"
                                }]
                            }))
                        } else if q.contains("Matrix") {
                            Json(serde_json::json!({
                                "results": [{
                                    "id": 603,
                                    "title": "黑客帝国",
                                    "original_title": "The Matrix",
                                    "release_date": "1999-03-30",
                                    "overview": "矩阵世界。",
                                    "vote_average": 8.2,
                                    "poster_path": "/matrix.png"
                                }]
                            }))
                        } else {
                            Json(serde_json::json!({ "results": [] }))
                        }
                    },
                ),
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

        let mut progress_rx = core.subscribe_enrich_progress();
        let stats = core
            .enrich_library_with_service(20, &service)
            .await
            .unwrap();
        assert_eq!(stats.processed, 3);
        assert_eq!(stats.auto_applied, 2);
        assert_eq!(stats.no_match, 1);

        let mut events = Vec::new();
        while let Ok(ev) = progress_rx.try_recv() {
            events.push(ev);
        }
        // Expect start (0/3), incremental (1/3, 2/3, 3/3), and final finished (3/3, active=false)
        assert!(
            events.len() >= 5,
            "expected >=5 enrich progress events, got {}",
            events.len()
        );
        assert_eq!(events.first().unwrap().done, 0);
        assert_eq!(events.first().unwrap().total, 3);
        assert!(events.first().unwrap().active);
        let done_steps: Vec<u32> = events.iter().map(|e| e.done).collect();
        assert!(done_steps.contains(&1));
        assert!(done_steps.contains(&2));
        assert!(done_steps.contains(&3));
        let last = events.last().unwrap();
        assert!(!last.active);
        assert!(last.finished);
        assert_eq!(last.done, 3);
        assert_eq!(last.total, 3);
        assert_eq!(last.matched, 2);
        assert_eq!(last.failed, 1);

        let persisted = core
            .library()
            .get_setting(crate::SETTING_PROGRESS_ENRICH.to_string())
            .await
            .unwrap()
            .expect("persisted enrich progress json");
        let parsed: EnrichProgressSnapshot = serde_json::from_str(&persisted).unwrap();
        assert!(parsed.finished);
        assert_eq!(parsed.done, 3);
        assert_eq!(parsed.total, 3);
        assert_eq!(parsed.matched, 2);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn fix_match_tv_series_force_overwrites_series_plot_artwork_and_episode_plots_and_stills()
    {
        let dir = std::env::temp_dir().join(format!(
            "fira_fix_match_tv_rematch_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let show_dir = dir.join("media").join("Mystery Show");
        std::fs::create_dir_all(&show_dir).unwrap();
        std::fs::write(show_dir.join("Mystery.Show.S01E01.mkv"), b"ep1").unwrap();
        std::fs::write(show_dir.join("Mystery.Show.S01E02.mkv"), b"ep2").unwrap();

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
                allow_insecure_tls: false,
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

        let app = Router::new()
            // Wrong Series A (TMDB 1001)
            .route(
                "/3/tv/1001",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 1001,
                        "name": "Wrong Show A",
                        "original_name": "Wrong Show A",
                        "first_air_date": "2019-01-01",
                        "overview": "Old wrong series plot A.",
                        "vote_average": 6.1,
                        "poster_path": "/poster_a.png",
                        "backdrop_path": "/backdrop_a.png"
                    }))
                }),
            )
            .route(
                "/3/tv/1001/season/1",
                get(|| async {
                    Json(serde_json::json!({
                        "episodes": [
                            {
                                "season_number": 1,
                                "episode_number": 1,
                                "name": "Wrong Ep 1",
                                "overview": "Old wrong episode 1 plot A.",
                                "still_path": "/still_a1.png",
                                "vote_average": 6.0
                            },
                            {
                                "season_number": 1,
                                "episode_number": 2,
                                "name": "Wrong Ep 2",
                                "overview": "Old wrong episode 2 plot A.",
                                "still_path": "/still_a2.png",
                                "vote_average": 6.2
                            }
                        ]
                    }))
                }),
            )
            // Correct Series B (TMDB 2002)
            .route(
                "/3/tv/2002",
                get(|| async {
                    Json(serde_json::json!({
                        "id": 2002,
                        "name": "Severance",
                        "original_name": "Severance",
                        "first_air_date": "2022-02-18",
                        "overview": "Mark leads a team whose memories have been surgically divided.",
                        "vote_average": 8.7,
                        "poster_path": "/poster_b.png",
                        "backdrop_path": "/backdrop_b.png"
                    }))
                }),
            )
            .route(
                "/3/tv/2002/season/1",
                get(|| async {
                    Json(serde_json::json!({
                        "episodes": [
                            {
                                "season_number": 1,
                                "episode_number": 1,
                                "name": "Good News About Hell",
                                "overview": "Mark is promoted to lead a team of employees.",
                                "still_path": "/still_b1.png",
                                "vote_average": 8.4
                            },
                            {
                                "season_number": 1,
                                "episode_number": 2,
                                "name": "Half Loop",
                                "overview": "The team trains new hire Helly on macrodata refinement.",
                                "still_path": null,
                                "vote_average": 8.6
                            }
                        ]
                    }))
                }),
            )
            .route("/img/w500/poster_a.png", get(|| async { TINY_PNG }))
            .route("/img/w1280/backdrop_a.png", get(|| async { TINY_PNG }))
            .route("/img/w780/still_a1.png", get(|| async { TINY_PNG }))
            .route("/img/w780/still_a2.png", get(|| async { TINY_PNG }))
            .route("/img/w500/poster_b.png", get(|| async { TINY_PNG }))
            .route("/img/w1280/backdrop_b.png", get(|| async { TINY_PNG }))
            .route("/img/w780/still_b1.png", get(|| async { TINY_PNG }));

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

        // 1. Initial match to Wrong Show A
        let first = core
            .apply_enrich_candidate_with_service(
                &service, series_id, "tmdb", "1001", None, true, false,
            )
            .await
            .unwrap();
        assert_eq!(first.title, "Wrong Show A");
        assert_eq!(first.episodes_updated, 2);

        let before = core.library().get_media_detail(series_id).await.unwrap();
        assert_eq!(
            before.summary.overview.as_deref(),
            Some("Old wrong series plot A.")
        );
        let old_series_poster = before.summary.poster_path.clone().unwrap();
        let old_series_backdrop = before.summary.backdrop_path.clone().unwrap();
        let old_ep1 = before
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(1))
            .unwrap();
        let old_ep2 = before
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(2))
            .unwrap();
        assert_eq!(
            old_ep1.overview.as_deref(),
            Some("Old wrong episode 1 plot A.")
        );
        let old_ep1_still = old_ep1.backdrop_path.clone().unwrap();
        assert!(old_ep2.backdrop_path.is_some());

        // 2. Explicit Fix Match to Correct Series B (must force-replace series + ALL episode plots & stills!)
        let mut core_rx = core.subscribe();
        let mut progress_rx = core.subscribe_enrich_progress();
        let rematch = core
            .apply_enrich_candidate_with_service(
                &service, series_id, "tmdb", "2002", None, true, false,
            )
            .await
            .unwrap();
        assert_eq!(rematch.title, "Severance");
        assert_eq!(rematch.episodes_updated, 2);

        let after = core.library().get_media_detail(series_id).await.unwrap();
        assert_eq!(after.summary.title, "Severance");
        assert_eq!(
            after.summary.overview.as_deref(),
            Some("Mark leads a team whose memories have been surgically divided.")
        );
        assert_ne!(
            after.summary.poster_path.as_deref(),
            Some(old_series_poster.as_str())
        );
        assert_ne!(
            after.summary.backdrop_path.as_deref(),
            Some(old_series_backdrop.as_str())
        );

        let new_ep1 = after
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(1))
            .unwrap();
        let new_ep2 = after
            .episodes
            .iter()
            .find(|e| e.episode_no == Some(2))
            .unwrap();
        assert_eq!(new_ep1.title, "Good News About Hell");
        assert_eq!(
            new_ep1.overview.as_deref(),
            Some("Mark is promoted to lead a team of employees.")
        );
        let new_ep1_still = new_ep1.backdrop_path.clone().expect("new ep1 still");
        assert_ne!(new_ep1_still, old_ep1_still);
        assert!(std::path::Path::new(&new_ep1_still).exists());
        assert_eq!(new_ep1.poster_path.as_deref(), Some(new_ep1_still.as_str()));

        // Ep2 has new plot AND stale still A2 is cleared because Series B Ep2 has no still!
        assert_eq!(new_ep2.title, "Half Loop");
        assert_eq!(
            new_ep2.overview.as_deref(),
            Some("The team trains new hire Helly on macrodata refinement.")
        );
        assert_eq!(new_ep2.backdrop_path, None);
        assert_eq!(new_ep2.poster_path, None);

        // Verify LibraryChanged & EnrichProgress events emitted
        let mut saw_library_changed = false;
        while let Ok(ev) = core_rx.try_recv() {
            if matches!(
                ev,
                CoreEvent::LibraryChanged {
                    scope: LibraryScope::Catalog
                }
            ) {
                saw_library_changed = true;
            }
        }
        assert!(saw_library_changed);
        let mut saw_finished_progress = false;
        while let Ok(ev) = progress_rx.try_recv() {
            if ev.finished && !ev.active {
                saw_finished_progress = true;
            }
        }
        assert!(saw_finished_progress);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn strict_local_nfo_priority_blocks_auto_overwrite_fills_partial_gaps_and_allows_explicit_manual_override_surviving_rescan(
    ) {
        use axum::routing::get;
        use axum::{Json, Router};
        use fira_enrich::{
            AniListClient, ArtworkCache, BangumiClient, EnrichService, ImdbSuggestClient,
            ItunesClient, TmdbClient, TvMazeClient,
        };
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::sync::Arc;

        const TINY_PNG: &[u8] = &[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48,
            0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00,
            0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78,
            0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0, 0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
            0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
        ];

        let dir = std::env::temp_dir().join(format!(
            "fira_strict_local_nfo_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        let complete_dir = media_dir.join("CompleteLocalMovie");
        let partial_dir = media_dir.join("PartialLocalMovie");
        std::fs::create_dir_all(&complete_dir).unwrap();
        std::fs::create_dir_all(&partial_dir).unwrap();

        // 1. Complete local NFO + local poster/fanart/clearlogo (NO tmdb_id!)
        std::fs::write(
            complete_dir.join("RandomFileName.2020.mkv"),
            b"complete-mkv",
        )
        .unwrap();
        std::fs::write(complete_dir.join("poster.jpg"), TINY_PNG).unwrap();
        std::fs::write(complete_dir.join("fanart.jpg"), TINY_PNG).unwrap();
        std::fs::write(complete_dir.join("clearlogo.png"), TINY_PNG).unwrap();
        std::fs::write(
            complete_dir.join("RandomFileName.2020.nfo"),
            r#"<movie>
                <title>本地完整影片</title>
                <sorttitle>001_Local</sorttitle>
                <tagline>本地标语</tagline>
                <year>2020</year>
                <premiered>2020-05-01</premiered>
                <mpaa>PG-13</mpaa>
                <rating>9.2</rating>
                <plot>这是完整的本地NFO剧情，严禁自动覆写。</plot>
                <genre>本地科幻</genre>
                <director>本地导演</director>
                <credits>本地编剧</credits>
                <studio>本地制片厂</studio>
                <tag>收藏级</tag>
                <set>本地系列</set>
            </movie>"#,
        )
        .unwrap();

        // 2. Partial local NFO (has local title, original_title, year, poster.jpg, genre, director — MISSING overview & backdrop!)
        std::fs::write(partial_dir.join("BladeRunner2049.mkv"), b"partial-mkv").unwrap();
        std::fs::write(partial_dir.join("poster.jpg"), TINY_PNG).unwrap();
        std::fs::write(
            partial_dir.join("BladeRunner2049.nfo"),
            r#"<movie>
                <title>银翼杀手2049</title>
                <originaltitle>Blade Runner 2049 (Local Cut)</originaltitle>
                <year>2017</year>
                <genre>赛博朋克</genre>
                <director>丹尼斯·维伦纽瓦</director>
            </movie>"#,
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let items = core
            .library()
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap();
        let complete = items
            .iter()
            .find(|i| i.title == "本地完整影片")
            .expect("complete local movie");
        let partial = items
            .iter()
            .find(|i| i.title == "银翼杀手2049")
            .expect("partial local movie");

        // Verify local provenance recorded in overlay_json
        let complete_overlay = core
            .library()
            .get_item_overlay_json(complete.id)
            .await
            .unwrap();
        assert_eq!(complete_overlay["local_nfo"], json!(true));
        assert_eq!(complete_overlay["local_poster"], json!(true));
        assert_eq!(complete_overlay["local_backdrop"], json!(true));
        assert_eq!(complete_overlay["tagline"], json!("本地标语"));
        assert_eq!(complete_overlay["mpaa"], json!("PG-13"));
        assert_eq!(complete_overlay["set_name"], json!("本地系列"));
        assert!(complete_overlay["local_clearlogo"]
            .as_str()
            .is_some_and(|p| p.ends_with("clearlogo.png")));

        // Verify list_items_needing_enrich skips the complete local-NFO movie (even with NO tmdb_id!),
        // while keeping the partial local-NFO movie so its missing overview can be gap-filled!
        let needing = core
            .library()
            .list_items_needing_enrich_for_source(Some(sid), 50)
            .await
            .unwrap();
        assert!(needing.iter().all(|i| i.id != complete.id));
        let partial_need = needing
            .iter()
            .find(|i| i.id == partial.id)
            .expect("partial movie needs overview gap-fill");
        assert!(partial_need.has_local_nfo);
        let q = build_smart_enrich_query_from_row(partial_need);
        assert_eq!(q.title, "银翼杀手2049");

        // Start mock TMDB server tracking request count
        let tmdb_hits = Arc::new(AtomicUsize::new(0));
        let poster_dl_hits = Arc::new(AtomicUsize::new(0));
        let hits_clone = tmdb_hits.clone();
        let hits_clone2 = tmdb_hits.clone();
        let poster_dl_clone = poster_dl_hits.clone();

        let app = Router::new()
            .route(
                "/3/search/movie",
                get(move || {
                    hits_clone.fetch_add(1, Ordering::SeqCst);
                    async {
                        Json(json!({
                            "results": [{
                                "id": 335984,
                                "title": "银翼杀手2049",
                                "original_title": "TMDB Should Not Overwrite Original",
                                "release_date": "2017-10-06",
                                "overview": "TMDB补全的新剧情简介。",
                                "vote_average": 8.0,
                                "poster_path": "/tmdb_poster.png",
                                "backdrop_path": "/tmdb_backdrop.png"
                            }]
                        }))
                    }
                }),
            )
            .route(
                "/3/movie/335984",
                get(move || {
                    hits_clone2.fetch_add(1, Ordering::SeqCst);
                    async {
                        Json(json!({
                            "id": 335984,
                            "title": "TMDB Manual Override Title",
                            "original_title": "Blade Runner 2049",
                            "release_date": "2017-10-06",
                            "overview": "用户手动授权覆写后的剧情简介。",
                            "vote_average": 8.5,
                            "poster_path": "/tmdb_poster.png",
                            "backdrop_path": "/tmdb_backdrop.png"
                        }))
                    }
                }),
            )
            .route(
                "/img/w500/tmdb_poster.png",
                get(move || {
                    poster_dl_clone.fetch_add(1, Ordering::SeqCst);
                    async { TINY_PNG }
                }),
            )
            .route("/img/w1280/tmdb_backdrop.png", get(|| async { TINY_PNG }));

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
        let bgm = BangumiClient::with_endpoint(format!("http://{addr}"), None, http).unwrap();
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

        // (c1) Calling enrich_media_item on COMPLETE local-NFO movie makes ZERO TMDB requests!
        let _ = core
            .enrich_media_item_with_service(complete.id, &service)
            .await
            .unwrap();
        assert_eq!(tmdb_hits.load(Ordering::SeqCst), 0);

        // (c2) Auto-enrich library: fills ONLY missing overview & backdrop on partial movie,
        // NEVER touches local title, local poster.jpg, local genres, local credits, or complete movie!
        let partial_local_poster = partial.poster_path.clone().unwrap();
        let _ = core
            .enrich_library_with_service(50, &service)
            .await
            .unwrap();

        let complete_after = core.library().get_media_detail(complete.id).await.unwrap();
        assert_eq!(complete_after.summary.title, "本地完整影片");
        assert_eq!(
            complete_after.summary.overview.as_deref(),
            Some("这是完整的本地NFO剧情，严禁自动覆写。")
        );

        let partial_after = core.library().get_media_detail(partial.id).await.unwrap();
        assert_eq!(partial_after.summary.title, "银翼杀手2049");
        assert_eq!(
            partial_after.summary.original_title.as_deref(),
            Some("Blade Runner 2049 (Local Cut)")
        );
        assert_eq!(
            partial_after.summary.poster_path.as_deref(),
            Some(partial_local_poster.as_str())
        );
        // Poster download was SKIPPED because local poster.jpg already exists!
        assert_eq!(poster_dl_hits.load(Ordering::SeqCst), 0);
        // Missing overview and backdrop WERE gap-filled!
        assert_eq!(
            partial_after.summary.overview.as_deref(),
            Some("TMDB补全的新剧情简介。")
        );
        assert!(partial_after.summary.backdrop_path.is_some());

        // Applying enriched genres/credits with overwrite_local=false NEVER wipes NFO genres/credits!
        core.apply_enriched_genres_and_credits(
            partial.id,
            vec!["TMDBGenre".into()],
            vec![CreditInput {
                name: "TMDBDirector".into(),
                original_name: None,
                tmdb_id: None,
                biography: None,
                profile_image_path: None,
                role: CreditRole::Director,
                character_name: None,
                position: 0,
            }],
        )
        .await
        .unwrap();
        assert_eq!(
            core.library().list_item_genres(partial.id).await.unwrap(),
            vec!["赛博朋克".to_string()]
        );
        assert_eq!(
            core.library().list_item_credits(partial.id).await.unwrap()[0].name,
            "丹尼斯·维伦纽瓦"
        );

        // (d1) Manual apply_enrich_candidate WITHOUT force_overwrite_local still protects local NFO!
        let protected_res = core
            .apply_enrich_candidate_with_service(
                &service,
                complete.id,
                "tmdb",
                "335984",
                None,
                false,
                false,
            )
            .await
            .unwrap();
        assert_eq!(protected_res.title, "本地完整影片");

        // (d2) Explicit opt-in via __fira_cmd__:enrich:set_manual_overwrite_next ("1" from Flutter UI!)
        // OVERWRITES local NFO AND survives a subsequent rescan!
        core.set_setting(
            CMD_ENRICH_SET_MANUAL_OVERWRITE_NEXT.to_string(),
            "1".to_string(),
        )
        .await
        .unwrap();
        let forced_res = core
            .apply_enrich_candidate_with_service(
                &service,
                complete.id,
                "tmdb",
                "335984",
                None,
                false,
                false,
            )
            .await
            .unwrap();
        assert_eq!(forced_res.title, "TMDB Manual Override Title");
        let after_force = core.library().get_media_detail(complete.id).await.unwrap();
        assert_eq!(after_force.summary.title, "TMDB Manual Override Title");
        assert_eq!(
            after_force.summary.overview.as_deref(),
            Some("用户手动授权覆写后的剧情简介。")
        );
        assert_eq!(
            core.library()
                .get_item_overlay_json(complete.id)
                .await
                .unwrap()["manual_overwrite"],
            json!(true)
        );

        // Force rescan of the source -> manual overwrite MUST survive (not reverted by local NFO!)
        core.rescan_source(sid, true).await.unwrap();
        let after_rescan = core.library().get_media_detail(complete.id).await.unwrap();
        assert_eq!(after_rescan.summary.title, "TMDB Manual Override Title");
        assert_eq!(
            after_rescan.summary.overview.as_deref(),
            Some("用户手动授权覆写后的剧情简介。")
        );

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn emby_local_first_cross_machine_art_uid_upgrade_lockdata_and_nfo_urls_end_to_end() {
        use axum::{extract::State, routing::get, Json, Router};
        use std::sync::{
            atomic::{AtomicUsize, Ordering},
            Arc,
        };

        #[derive(Clone)]
        struct MockEmbyNetState {
            tmdb_search_hits: Arc<AtomicUsize>,
            tmdb_movie_direct_hits: Arc<AtomicUsize>,
            nfo_url_hits: Arc<AtomicUsize>,
            png_bytes: Vec<u8>,
        }

        let tmdb_search_hits = Arc::new(AtomicUsize::new(0));
        let tmdb_movie_direct_hits = Arc::new(AtomicUsize::new(0));
        let nfo_url_hits = Arc::new(AtomicUsize::new(0));

        let state = MockEmbyNetState {
            tmdb_search_hits: tmdb_search_hits.clone(),
            tmdb_movie_direct_hits: tmdb_movie_direct_hits.clone(),
            nfo_url_hits: nfo_url_hits.clone(),
            png_bytes: TINY_PNG.to_vec(),
        };

        let app = Router::new()
            .route(
                "/3/search/movie",
                get(|State(s): State<MockEmbyNetState>| async move {
                    s.tmdb_search_hits.fetch_add(1, Ordering::SeqCst);
                    Json(json!({ "results": [] }))
                }),
            )
            .route(
                "/3/search/tv",
                get(|State(s): State<MockEmbyNetState>| async move {
                    s.tmdb_search_hits.fetch_add(1, Ordering::SeqCst);
                    Json(json!({ "results": [] }))
                }),
            )
            .route(
                "/3/movie/777999",
                get(|State(s): State<MockEmbyNetState>| async move {
                    s.tmdb_movie_direct_hits.fetch_add(1, Ordering::SeqCst);
                    Json(json!({
                        "id": 777999,
                        "title": "Online TMDB Movie Title",
                        "original_title": "Online Original",
                        "release_date": "2021-06-01",
                        "overview": "TMDB 精确 ID 补全的剧情简介。",
                        "vote_average": 8.4,
                        "poster_path": "/tmdb-poster.png",
                        "backdrop_path": "/tmdb-bg.png"
                    }))
                }),
            )
            .route(
                "/nfo-poster.png",
                get(|State(s): State<MockEmbyNetState>| async move {
                    s.nfo_url_hits.fetch_add(1, Ordering::SeqCst);
                    ([("content-type", "image/png")], s.png_bytes.clone())
                }),
            )
            .route(
                "/img/w500/tmdb-poster.png",
                get(|State(s): State<MockEmbyNetState>| async move {
                    ([("content-type", "image/png")], s.png_bytes.clone())
                }),
            )
            .route(
                "/img/w1280/tmdb-bg.png",
                get(|State(s): State<MockEmbyNetState>| async move {
                    ([("content-type", "image/png")], s.png_bytes.clone())
                }),
            )
            .with_state(state);

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let dir = std::env::temp_dir().join(format!(
            "fira_emby_e2e_priority_{}_{}",
            std::process::id(),
            fira_types::now_ms()
        ));
        let media = dir.join("media");
        let show_dir = media.join("Starlight");
        let season_dir = show_dir.join("Season 01");
        let meta_dir = season_dir.join("metadata");
        let upgrade_dir = media.join("UpgradeMovie");
        let nfo_url_dir = media.join("NfoUrlMovie");
        let partial_id_dir = media.join("PartialIdMovie");
        std::fs::create_dir_all(&meta_dir).unwrap();
        std::fs::create_dir_all(&upgrade_dir).unwrap();
        std::fs::create_dir_all(&nfo_url_dir).unwrap();
        std::fs::create_dir_all(&partial_id_dir).unwrap();

        // 1. Emby TV Show with cross-machine `<art>` paths, `<imdb_id>`, `<bangumiid>`, `<lockdata>true</lockdata>`,
        //    non-standard artwork filenames (only resolvable via Emby `<art>` fallback), and `metadata/` episode thumb.
        std::fs::write(show_dir.join("custom_cover.jpg"), TINY_PNG).unwrap();
        std::fs::write(show_dir.join("custom_bg.jpg"), TINY_PNG).unwrap();
        std::fs::write(
            show_dir.join("tvshow.nfo"),
            r#"<?xml version="1.0" encoding="utf-8"?>
            <tvshow>
              <title>星光旅人</title>
              <originaltitle>Starlight Journey</originaltitle>
              <year>2023</year>
              <plot>本地 Emby tvshow.nfo 完整简介。</plot>
              <imdb_id>tt9876543</imdb_id>
              <bangumiid>888123</bangumiid>
              <lockdata>true</lockdata>
              <genre>科幻</genre>
              <writer>本地编剧</writer>
              <actor><name>本地主演</name><role>主角</role></actor>
              <art>
                <poster>/docker/media/Starlight/custom_cover.jpg</poster>
                <fanart>/docker/media/Starlight/custom_bg.jpg</fanart>
              </art>
            </tvshow>"#,
        )
        .unwrap();
        std::fs::write(season_dir.join("Starlight.S01E01.mkv"), b"ep1").unwrap();
        std::fs::write(meta_dir.join("Starlight.S01E01.jpg"), TINY_PNG).unwrap();
        std::fs::write(
            season_dir.join("Starlight.S01E01.nfo"),
            r#"<episodedetails>
              <title>第1集 启航</title>
              <season>1</season>
              <episode>1</episode>
              <plot>本地 Emby 分集简介。</plot>
              <lockdata>true</lockdata>
              <art>
                <thumb>/docker/media/Starlight/Season 01/metadata/Starlight.S01E01.jpg</thumb>
              </art>
            </episodedetails>"#,
        )
        .unwrap();

        // 2. Movie initially WITHOUT NFO (will later receive an NFO upgrading its UID from h:... to tmdb:...)
        std::fs::write(upgrade_dir.join("Chronicle.2020.mkv"), b"movie-upgrade").unwrap();

        // 3. Movie with NFO `<thumb>` HTTP URL (no local poster file) -> MUST download NFO URL before TMDB!
        std::fs::write(nfo_url_dir.join("NfoUrl.2022.mkv"), b"nfo-url-movie").unwrap();
        std::fs::write(
            nfo_url_dir.join("NfoUrl.2022.nfo"),
            format!(
                r#"<movie>
                  <title>本地网址海报电影</title>
                  <year>2022</year>
                  <plot>本地 NFO 剧情，无需联网搜片。</plot>
                  <uniqueid type="tmdb">777888</uniqueid>
                  <thumb aspect="poster">http://{addr}/nfo-poster.png</thumb>
                </movie>"#
            ),
        )
        .unwrap();

        // 4. Movie with NFO `<tmdbid>777999</tmdbid>` but missing plot & poster -> MUST query TMDB by exact ID!
        std::fs::write(partial_id_dir.join("PartialId.2021.mkv"), b"partial-id").unwrap();
        std::fs::write(
            partial_id_dir.join("PartialId.2021.nfo"),
            r#"<movie>
              <title>局部本地片名</title>
              <tmdbid>777999</tmdbid>
            </movie>"#,
        )
        .unwrap();

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "EmbyLocal".into(),
                addresses: vec![media.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: std::collections::BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let list = core.library().list_media(None, 50, 0).await.unwrap();
        let series = list
            .iter()
            .find(|m| m.kind == MediaKind::Series)
            .expect("emby series");
        assert_eq!(series.title, "星光旅人");
        assert!(series
            .poster_path
            .as_deref()
            .is_some_and(|p| p.ends_with("custom_cover.jpg")));
        assert!(series
            .backdrop_path
            .as_deref()
            .is_some_and(|p| p.ends_with("custom_bg.jpg")));
        let series_ids = core
            .library()
            .get_series_provider_ids(series.id)
            .await
            .unwrap();
        assert_eq!(series_ids.imdb_id.as_deref(), Some("tt9876543"));
        assert_eq!(series_ids.bangumi_id, Some(888123));
        assert_eq!(
            core.library()
                .get_item_overlay_json(series.id)
                .await
                .unwrap()["lock_data"],
            json!(true)
        );
        let series_detail = core.library().get_media_detail(series.id).await.unwrap();
        assert_eq!(series_detail.episodes.len(), 1);
        assert_eq!(series_detail.episodes[0].title, "第1集 启航");
        assert!(series_detail.episodes[0]
            .poster_path
            .as_deref()
            .is_some_and(|p| p.ends_with("Starlight.S01E01.jpg")));
        assert_eq!(
            core.library().list_item_genres(series.id).await.unwrap(),
            vec!["科幻".to_string()]
        );
        let credits = core.library().list_item_credits(series.id).await.unwrap();
        assert!(credits.iter().any(|c| c.name == "本地编剧"));
        assert!(credits.iter().any(|c| c.name == "本地主演"));

        // Save watch progress on UpgradeMovie BEFORE adding its local NFO
        let upgrade_before = list
            .iter()
            .find(|m| m.title.contains("Chronicle"))
            .expect("upgrade movie before nfo");
        assert!(upgrade_before.uid.0.starts_with("h:"));
        core.library()
            .save_watch_progress(fira_types::WatchProgress {
                item_uid: upgrade_before.uid.0.clone(),
                position_ms: 600_000,
                duration_ms: 3_600_000,
                is_watched: false,
                play_count: 1,
                last_played_at: fira_types::now_ms(),
                selected_audio_lang: None,
                selected_sub_lang: None,
                sub_offset_ms: 0,
                audio_offset_ms: 0,
            })
            .await
            .unwrap();

        // Now write local NFO + poster for UpgradeMovie and run a NORMAL incremental scan (force = false)
        std::fs::write(upgrade_dir.join("poster.jpg"), TINY_PNG).unwrap();
        std::fs::write(
            upgrade_dir.join("Chronicle.2020.nfo"),
            r#"<movie>
              <title>编年史（本地优先）</title>
              <year>2020</year>
              <plot>新增本地 NFO 剧情。</plot>
              <uniqueid type="tmdb">550123</uniqueid>
              <lockdata>true</lockdata>
            </movie>"#,
        )
        .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let list_after_upgrade = core.library().list_media(None, 50, 0).await.unwrap();
        let upgraded_matches: Vec<_> = list_after_upgrade
            .iter()
            .filter(|m| m.title.contains("编年史") || m.title.contains("Chronicle"))
            .collect();
        assert_eq!(
            upgraded_matches.len(),
            1,
            "UID upgrade from h:... to tmdb:... MUST NOT leave duplicate cards"
        );
        let upgraded = upgraded_matches[0];
        assert_eq!(upgraded.uid.0, "tmdb:movie:550123");
        assert_eq!(upgraded.title, "编年史（本地优先）");
        assert_eq!(
            upgraded.position_ms, 600_000,
            "watch progress MUST migrate across UID upgrade"
        );

        let http = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("http://{addr}/3"),
            format!("http://{addr}/img"),
            Some("mock-key".to_string()),
            http.clone(),
        )
        .unwrap();
        let bgm = BangumiClient::with_endpoint(format!("http://{addr}"), None, http).unwrap();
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

        // Emby locked series MUST trigger ZERO online calls across single-item, library, and batch enrich!
        let _ = core
            .enrich_media_item_with_service(series.id, &service)
            .await
            .unwrap();
        assert_eq!(tmdb_search_hits.load(Ordering::SeqCst), 0);

        // NfoUrlMovie MUST download its own NFO `<thumb>` URL and skip TMDB search completely!
        let nfo_url_item = list_after_upgrade
            .iter()
            .find(|m| m.title == "本地网址海报电影")
            .expect("nfo url movie");
        let _ = core
            .enrich_media_item_with_service(nfo_url_item.id, &service)
            .await
            .unwrap();
        assert_eq!(nfo_url_hits.load(Ordering::SeqCst), 1);
        assert_eq!(tmdb_search_hits.load(Ordering::SeqCst), 0);
        let nfo_url_after = core
            .library()
            .get_media_detail(nfo_url_item.id)
            .await
            .unwrap();
        assert_eq!(nfo_url_after.summary.title, "本地网址海报电影");
        assert!(nfo_url_after
            .summary
            .poster_path
            .as_deref()
            .is_some_and(|p| !p.starts_with("http")));

        // PartialIdMovie MUST use its NFO `<tmdbid>777999</tmdbid>` direct lookup (0 fuzzy searches!),
        // fill missing plot & poster, and strictly preserve local NFO title!
        let partial_item = list_after_upgrade
            .iter()
            .find(|m| m.title == "局部本地片名")
            .expect("partial id movie");
        let _ = core
            .enrich_media_item_with_service(partial_item.id, &service)
            .await
            .unwrap();
        assert_eq!(tmdb_movie_direct_hits.load(Ordering::SeqCst), 1);
        assert_eq!(tmdb_search_hits.load(Ordering::SeqCst), 0);
        let partial_after = core
            .library()
            .get_media_detail(partial_item.id)
            .await
            .unwrap();
        assert_eq!(partial_after.summary.title, "局部本地片名");
        assert_eq!(
            partial_after.summary.overview.as_deref(),
            Some("TMDB 精确 ID 补全的剧情简介。")
        );
        assert!(partial_after.summary.poster_path.is_some());

        // Batch auto-scrape MUST also make ZERO online requests now that all local items are complete/locked
        let batch_res = core
            .batch_auto_scrape_unmatched_with_service(&service, Some(sid), false, 50)
            .await
            .unwrap();
        assert_eq!(batch_res.processed, 0);
        assert_eq!(tmdb_search_hits.load(Ordering::SeqCst), 0);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn cmd_enrich_cancel_cooperatively_stops_enrichment_loop() {
        let dir = std::env::temp_dir().join(format!(
            "fira_enrich_cancel_test_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        let media_dir = dir.join("media");
        std::fs::create_dir_all(&media_dir).unwrap();
        for i in 1..=5 {
            std::fs::write(media_dir.join(format!("Film{i}.2024.mkv")), b"video").unwrap();
        }

        let core = FiraCore::open(dir.join("data"), None).await.unwrap();
        let sid = core
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();
        core.scan_source(sid, false).await.unwrap();

        let hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let core_for_cancel = core.clone();
        let hits_for_route = hits.clone();
        let app = Router::new().route(
            "/3/search/movie",
            get(move || {
                let h = hits_for_route.clone();
                let c = core_for_cancel.clone();
                async move {
                    if h.fetch_add(1, std::sync::atomic::Ordering::SeqCst) == 0 {
                        // Cancel cooperatively via the locked RPC key on the first item.
                        let _ = c
                            .set_setting(CMD_ENRICH_CANCEL.to_string(), "{}".to_string())
                            .await;
                    }
                    tokio::time::sleep(std::time::Duration::from_millis(40)).await;
                    Json(serde_json::json!({ "results": [] }))
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let http = reqwest::Client::new();
        let tmdb = TmdbClient::with_endpoints(
            format!("http://{addr}/3"),
            format!("http://{addr}/img"),
            Some("k".into()),
            http,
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

        let stats = core
            .enrich_library_with_service(10, &service)
            .await
            .unwrap();
        assert!(
            stats.processed < 5,
            "enrich loop must stop early after __fira_cmd__:enrich:cancel (processed={})",
            stats.processed
        );
        let snap = core.current_enrich_progress().expect("progress snapshot");
        assert!(!snap.active);
        assert!(snap.finished);

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
