// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 在线字幕搜索与下载（PRD `ENR-05`）。
//!
//! - 内置 OpenSubtitles REST API v1 客户端（支持可选用户 API Key、规范 `User-Agent`、
//!   客户端限流与提供方熔断器）；
//! - 提供纯 Rust OpenSubtitles 64 位文件哈希算法（仅读取文件头 64 KiB + 尾 64 KiB + 文件大小，
//!   零整文件 I/O，可直接配合 `Vfs::read_range` 使用）；
//! - 提供可扩展的 [`SubtitleProvider`] Trait 与 [`SubtitleSearchHub`] 聚合器，便于社区插件接入
//!   Assrt / SubHD / Zimuku 等其他字幕源。

#[path = "subtitle_hansub.rs"]
pub mod hansub;

pub use hansub::{
    build_episode_query, build_movie_query, choose_hansub_title, compute_shooter_hash,
    compute_shooter_hash_from_reader, compute_thunder_cid, compute_thunder_cid_from_reader,
    extract_movie_title_from_path, extract_release_code, extract_series_from_path,
    looks_like_subtitle, normalize_language_code, rank_episode_title, rank_movie_title,
    rank_title_for_code, shooter_hash_ranges, thunder_cid_ranges, unpack_subtitle_payload,
    ShooterSubtitleClient, SubtitleCatClient, ThunderSubtitleClient, UnpackedSubtitle,
    DEFAULT_SHOOTER_API_BASE, DEFAULT_SUBTITLECAT_BASE, DEFAULT_THUNDER_API_BASE,
    HANSUB_BROWSER_USER_AGENT, SHOOTER_HASH_CHUNK_SIZE, SHOOTER_HASH_MIN_FILE_SIZE,
    THUNDER_CID_CHUNK_SIZE, THUNDER_CID_THRESHOLD,
};

use crate::circuit::CircuitBreaker;
use async_trait::async_trait;
use fira_types::{ErrorCode, FiraError, Result};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fmt;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::Mutex;

/// 默认 OpenSubtitles REST API v1 基地址。
pub const DEFAULT_OPENSUBTITLES_API_BASE: &str = "https://api.opensubtitles.com/api/v1";

/// OpenSubtitles API v1 要求的标准 `User-Agent` 格式（`AppName vX.Y`）。
pub const OPENSUBTITLES_USER_AGENT: &str = "FiraPlayer v0.1.0";

/// OpenSubtitles 64 位文件哈希头尾各需读取的字节数（64 KiB）。
pub const OPENSUBTITLES_HASH_CHUNK_SIZE: usize = 65_536;

/// 单份在线字幕文件允许下载的最大字节数（16 MiB），防止异常响应耗尽内存。
pub const MAX_SUBTITLE_DOWNLOAD_BYTES: usize = 16 * 1024 * 1024;

/// OpenSubtitles 客户端默认请求最小间隔（毫秒），防止触发远端速率限制。
pub const DEFAULT_OPENSUBTITLES_MIN_INTERVAL: Duration = Duration::from_millis(250);

/// 在线字幕检索请求参数。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SubtitleSearchQuery {
    /// 影片或剧集标题（发送前会自动剥离可能误传的路径前缀，避免泄露本地路径）。
    pub title: Option<String>,
    /// 可选原名 / 英文片名（供 SubtitleCat 等以发行原名为索引的字幕源优先匹配）。
    #[serde(default)]
    pub original_title: Option<String>,
    /// 可选发行/首播年份（供 `TitleMatcher` 电影精确匹配）。
    #[serde(default)]
    pub year: Option<i32>,
    /// 可选视频文件名（仅保留 basename，不含目录，供 `CodeMatcher` / 迅雷 / 射手匹配）。
    #[serde(default)]
    pub file_name: Option<String>,
    /// IMDb 编号（支持 `tt1234567` 或纯数字字符串）。
    pub imdb_id: Option<String>,
    /// TMDB 数字编号。
    pub tmdb_id: Option<u64>,
    /// 季号（剧集适用）。
    pub season: Option<u32>,
    /// 集号（剧集适用）。
    pub episode: Option<u32>,
    /// OpenSubtitles 64 位文件哈希（16 位小写十六进制字符串）。
    pub file_hash: Option<String>,
    /// 迅雷 40 位 SHA-1 CID 文件哈希（大写十六进制）。
    #[serde(default)]
    pub thunder_cid: Option<String>,
    /// 射手（SVPlayer）4 点 MD5 文件哈希（分号分隔）。
    #[serde(default)]
    pub shooter_hash: Option<String>,
    /// 可选视频文件总字节数（供部分第三方字幕提供方辅助匹配）。
    pub file_size: Option<u64>,
    /// 期望字幕语言列表（ISO 639-1 / OpenSubtitles 语言码，如 `zh-cn`、`zh-tw`、`en`）。
    pub languages: Vec<String>,
    /// 听障字幕过滤策略：`Some(true)` 仅返回听障字幕，`Some(false)` 排除听障字幕，`None` 全部包含。
    pub hearing_impaired: Option<bool>,
}

impl SubtitleSearchQuery {
    /// 创建一个新的空白查询构建器。
    pub fn new() -> Self {
        Self::default()
    }

    /// 设置查询标题。
    pub fn with_title(mut self, title: impl Into<String>) -> Self {
        let trimmed = title.into().trim().to_string();
        if !trimmed.is_empty() {
            self.title = Some(trimmed);
        }
        self
    }

    /// 设置原名 / 英文标题。
    pub fn with_original_title(mut self, original_title: impl Into<String>) -> Self {
        let trimmed = original_title.into().trim().to_string();
        if !trimmed.is_empty() {
            self.original_title = Some(trimmed);
        }
        self
    }

    /// 设置发行年份。
    pub fn with_year(mut self, year: i32) -> Self {
        if year > 0 {
            self.year = Some(year);
        }
        self
    }

    /// 设置视频文件名（自动剥离目录前缀，仅保留 basename）。
    pub fn with_file_name(mut self, file_name: impl Into<String>) -> Self {
        let sanitized = sanitize_query_text(&file_name.into());
        if !sanitized.is_empty() {
            self.file_name = Some(sanitized);
        }
        self
    }

    /// 设置 IMDb ID。
    pub fn with_imdb_id(mut self, imdb_id: impl Into<String>) -> Self {
        let trimmed = imdb_id.into().trim().to_string();
        if !trimmed.is_empty() {
            self.imdb_id = Some(trimmed);
        }
        self
    }

    /// 设置 TMDB ID。
    pub fn with_tmdb_id(mut self, tmdb_id: u64) -> Self {
        self.tmdb_id = Some(tmdb_id);
        self
    }

    /// 设置季号与集号。
    pub fn with_episode(mut self, season: u32, episode: u32) -> Self {
        self.season = Some(season);
        self.episode = Some(episode);
        self
    }

    /// 设置 OpenSubtitles 64 位文件哈希。
    pub fn with_file_hash(mut self, file_hash: impl Into<String>) -> Self {
        let trimmed = file_hash.into().trim().to_ascii_lowercase();
        if !trimmed.is_empty() {
            self.file_hash = Some(trimmed);
        }
        self
    }

    /// 设置迅雷 40 位 SHA-1 CID 文件哈希。
    pub fn with_thunder_cid(mut self, cid: impl Into<String>) -> Self {
        let trimmed = cid.into().trim().to_ascii_uppercase();
        if !trimmed.is_empty() {
            self.thunder_cid = Some(trimmed);
        }
        self
    }

    /// 设置射手（SVPlayer）4 点 MD5 文件哈希。
    pub fn with_shooter_hash(mut self, hash: impl Into<String>) -> Self {
        let trimmed = hash.into().trim().to_ascii_lowercase();
        if !trimmed.is_empty() {
            self.shooter_hash = Some(trimmed);
        }
        self
    }

    /// 设置目标语言列表。
    pub fn with_languages<I, S>(mut self, languages: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: Into<String>,
    {
        self.languages = languages
            .into_iter()
            .map(|s| s.into().trim().to_ascii_lowercase())
            .filter(|s| !s.is_empty())
            .collect();
        self
    }

    /// 判断查询是否未提供任何有效检索条件。
    pub fn is_empty(&self) -> bool {
        let has_title = self
            .title
            .as_deref()
            .map(|s| !sanitize_query_text(s).is_empty())
            .unwrap_or(false);
        let has_orig = self
            .original_title
            .as_deref()
            .map(|s| !sanitize_query_text(s).is_empty())
            .unwrap_or(false);
        let has_file_name = self
            .file_name
            .as_deref()
            .map(|s| !sanitize_query_text(s).is_empty())
            .unwrap_or(false);
        let has_imdb = self
            .imdb_id
            .as_deref()
            .and_then(normalize_imdb_numeric)
            .is_some();
        let has_hash = self
            .file_hash
            .as_deref()
            .and_then(normalize_moviehash)
            .is_some();
        let has_thunder = self
            .thunder_cid
            .as_deref()
            .map(|c| c.trim().len() == 40)
            .unwrap_or(false);
        let has_shooter = self
            .shooter_hash
            .as_deref()
            .map(|h| h.split(';').count() == 4)
            .unwrap_or(false);
        !(has_title
            || has_orig
            || has_file_name
            || has_imdb
            || self.tmdb_id.is_some()
            || has_hash
            || has_thunder
            || has_shooter)
    }
}

/// 在线字幕检索返回的单条候选元数据。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SubtitleSearchResult {
    /// 字幕提供方标识（如 `"opensubtitles"`、`"assrt"`、`"subhd"`）。
    pub provider: String,
    /// 提供方内部的字幕记录 ID。
    pub id: String,
    /// 用于发起下载的文件 ID（OpenSubtitles v1 为 `files[0].file_id`）。
    pub file_id: String,
    /// 建议字幕文件名。
    pub file_name: String,
    /// 字幕语言代码（如 `"zh-cn"`、`"en"`）。
    pub language: String,
    /// 字幕格式扩展名（如 `"srt"`、`"ass"`、`"vtt"`）。
    pub format: String,
    /// 社区评分（可选，通常为 `0.0..=10.0`）。
    pub rating: Option<f32>,
    /// 累计下载次数。
    pub download_count: u64,
    /// 是否为听障字幕（HI / SDH）。
    pub hearing_impaired: bool,
    /// 对应压制组 / 发行版本名（如 `Movie.2024.2160p.WEB-DL`）。
    pub release: Option<String>,
    /// 对应帧率（可选）。
    pub fps: Option<f32>,
    /// 是否由文件哈希精确命中。
    #[serde(default)]
    pub moviehash_match: bool,
    /// 是否来自可信上传者。
    #[serde(default)]
    pub from_trusted: bool,
}

/// 在线字幕下载结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadedSubtitle {
    /// 字幕提供方标识。
    pub provider: String,
    /// 下载使用的文件 ID。
    pub file_id: String,
    /// 服务端返回或推断的字幕文件名。
    pub file_name: String,
    /// 字幕格式扩展名（小写，如 `"srt"`、`"ass"`、`"vtt"`）。
    pub format: String,
    /// 原始字幕字节内容。
    pub content: Vec<u8>,
    /// 远端接口返回的当日剩余下载额度（若提供方支持）。
    pub remaining_downloads: Option<u64>,
}

impl DownloadedSubtitle {
    /// 将字幕字节内容自动检测编码（UTF-8/BOM、UTF-16LE/BE、GB18030/GBK、Shift-JIS、Big5 等）并解码为 UTF-8 文本。
    pub fn to_utf8_lossy(&self) -> String {
        crate::subtitle_translate::decode_subtitle_bytes(&self.content)
    }
}

/// 返回计算 OpenSubtitles 64 位哈希所需的两段 `(offset, len)` 读取区间，便于配合 `Vfs::read_range` 使用。
///
/// 当 `file_size < 65_536` 时返回 `InvalidArgument` 错误。
pub fn opensubtitles_hash_ranges(file_size: u64) -> Result<((u64, u64), (u64, u64))> {
    let chunk = OPENSUBTITLES_HASH_CHUNK_SIZE as u64;
    if file_size < chunk {
        return Err(FiraError::invalid(format!(
            "file size {file_size} is smaller than OpenSubtitles minimum hash size ({chunk} bytes)"
        )));
    }
    let tail_offset = file_size - chunk;
    Ok(((0, chunk), (tail_offset, chunk)))
}

/// 根据文件大小、文件头 64 KiB 与文件尾 64 KiB 纯 Rust 计算标准 OpenSubtitles 64 位哈希。
///
/// 算法规范（OpenSubtitles / MPC hash）：
/// `hash = file_size + sum(head_64k as little-endian u64) + sum(tail_64k as little-endian u64) (mod 2^64)`，
/// 结果格式化为 16 位小写十六进制字符串。零整文件读取，直接兼容 `Vfs::read_range`。
pub fn compute_opensubtitles_hash(
    file_size: u64,
    head_64k: &[u8],
    tail_64k: &[u8],
) -> Result<String> {
    let chunk = OPENSUBTITLES_HASH_CHUNK_SIZE;
    if file_size < chunk as u64 {
        return Err(FiraError::invalid(format!(
            "file size {file_size} is smaller than {chunk} bytes required for OpenSubtitles hash"
        )));
    }
    if head_64k.len() < chunk {
        return Err(FiraError::invalid(format!(
            "head buffer too short for OpenSubtitles hash: got {}, need at least {chunk}",
            head_64k.len()
        )));
    }
    if tail_64k.len() < chunk {
        return Err(FiraError::invalid(format!(
            "tail buffer too short for OpenSubtitles hash: got {}, need at least {chunk}",
            tail_64k.len()
        )));
    }

    let mut hash = file_size;
    for word in head_64k[..chunk].chunks_exact(8) {
        let arr: [u8; 8] = [
            word[0], word[1], word[2], word[3], word[4], word[5], word[6], word[7],
        ];
        hash = hash.wrapping_add(u64::from_le_bytes(arr));
    }
    for word in tail_64k[..chunk].chunks_exact(8) {
        let arr: [u8; 8] = [
            word[0], word[1], word[2], word[3], word[4], word[5], word[6], word[7],
        ];
        hash = hash.wrapping_add(u64::from_le_bytes(arr));
    }

    Ok(format!("{hash:016x}"))
}

/// 从任意支持 `Read + Seek` 的数据源计算 OpenSubtitles 64 位哈希（仅寻道读取头尾各 64 KiB）。
pub fn compute_opensubtitles_hash_from_reader<R: Read + Seek>(reader: &mut R) -> Result<String> {
    let file_size = reader.seek(SeekFrom::End(0))?;
    let chunk = OPENSUBTITLES_HASH_CHUNK_SIZE;
    if file_size < chunk as u64 {
        return Err(FiraError::invalid(format!(
            "file size {file_size} is smaller than {chunk} bytes required for OpenSubtitles hash"
        )));
    }

    let mut head = vec![0u8; chunk];
    reader.seek(SeekFrom::Start(0))?;
    reader.read_exact(&mut head)?;

    let mut tail = vec![0u8; chunk];
    reader.seek(SeekFrom::Start(file_size - chunk as u64))?;
    reader.read_exact(&mut tail)?;

    compute_opensubtitles_hash(file_size, &head, &tail)
}

/// 从本地文件路径计算 OpenSubtitles 64 位哈希（仅读取头尾各 64 KiB）。
pub fn compute_opensubtitles_hash_from_path(path: &Path) -> Result<String> {
    let mut file = std::fs::File::open(path)?;
    compute_opensubtitles_hash_from_reader(&mut file)
}

/// 可扩展在线字幕提供方抽象接口（内置 OpenSubtitles，社区插件可实现 Assrt / SubHD / Zimuku 等）。
#[async_trait]
pub trait SubtitleProvider: Send + Sync {
    /// 提供方唯一标识（小写字母/数字/连字符，如 `"opensubtitles"`）。
    fn provider_id(&self) -> &str;

    /// 当前提供方是否启用。
    fn is_enabled(&self) -> bool {
        true
    }

    /// 检索匹配的在线字幕候选列表。
    async fn search(&self, query: &SubtitleSearchQuery) -> Result<Vec<SubtitleSearchResult>>;

    /// 下载指定字幕候选的正文内容。
    async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle>;
}

/// 多提供方在线字幕检索聚合器（并发向多个 [`SubtitleProvider`] 发起搜索并统一排序）。
#[derive(Default, Clone)]
pub struct SubtitleSearchHub {
    providers: Vec<Arc<dyn SubtitleProvider>>,
}

impl fmt::Debug for SubtitleSearchHub {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let ids: Vec<&str> = self.providers.iter().map(|p| p.provider_id()).collect();
        f.debug_struct("SubtitleSearchHub")
            .field("providers", &ids)
            .finish()
    }
}

/// 多提供方聚合检索的详细报告（包含健康结果与单源隔离错误）。
#[derive(Debug, Clone, Default)]
pub struct SubtitleSearchReport {
    /// 已去重并按哈希命中、语言偏好、评分和下载量排序的候选列表。
    pub results: Vec<SubtitleSearchResult>,
    /// 本次查询正常完成（未抛错）的提供方 ID 列表。
    pub succeeded_providers: Vec<String>,
    /// 本次查询失败的 `(provider_id, error_message)` 列表（已单源隔离，不拖垮其他提供方）。
    pub provider_errors: Vec<(String, String)>,
}

impl SubtitleSearchHub {
    /// 创建空的字幕提供方聚合器。
    pub fn new() -> Self {
        Self {
            providers: Vec::new(),
        }
    }

    /// 注册一个字幕提供方。
    pub fn register(&mut self, provider: Arc<dyn SubtitleProvider>) {
        self.providers.push(provider);
    }

    /// 返回当前已注册的提供方数量。
    pub fn len(&self) -> usize {
        self.providers.len()
    }

    /// 是否尚未注册任何提供方。
    pub fn is_empty(&self) -> bool {
        self.providers.is_empty()
    }

    /// 并发查询所有已启用提供方并返回包含健康结果与单源故障明细的完整报告。
    pub async fn search_all_detailed(&self, query: &SubtitleSearchQuery) -> SubtitleSearchReport {
        let mut report = SubtitleSearchReport::default();
        if query.is_empty() {
            return report;
        }
        let mut join_set = tokio::task::JoinSet::new();
        for provider in &self.providers {
            if !provider.is_enabled() {
                continue;
            }
            let p = Arc::clone(provider);
            let q = query.clone();
            join_set.spawn(async move {
                let id = p.provider_id().to_string();
                let res = p.search(&q).await;
                (id, res)
            });
        }

        let mut merged = Vec::new();
        while let Some(joined) = join_set.join_next().await {
            if let Ok((id, outcome)) = joined {
                match outcome {
                    Ok(mut items) => {
                        report.succeeded_providers.push(id);
                        merged.append(&mut items);
                    }
                    Err(err) => {
                        let msg = err.to_string();
                        tracing::warn!(
                            target: "fira_enrich::subtitle_search",
                            provider = %id,
                            error = %msg,
                            "subtitle provider search failed (isolated)"
                        );
                        report.provider_errors.push((id, msg));
                    }
                }
            }
        }

        dedup_subtitle_results(&mut merged);
        sort_subtitle_results_with_langs(&mut merged, &query.languages);
        report.results = merged;
        report
    }

    /// 并发查询所有已启用提供方并合并排序结果（哈希精确命中优先，其次评分与下载量）。
    pub async fn search_all(&self, query: &SubtitleSearchQuery) -> Vec<SubtitleSearchResult> {
        self.search_all_detailed(query).await.results
    }

    /// 弹性多源检索：只要有任意一个提供方成功即返回合并结果（隔离 403/限流/超时）；
    /// 仅当所有已启用提供方全部失败时才返回聚合错误。
    pub async fn search_all_resilient(
        &self,
        query: &SubtitleSearchQuery,
    ) -> Result<Vec<SubtitleSearchResult>> {
        if query.is_empty() {
            return Ok(Vec::new());
        }
        let report = self.search_all_detailed(query).await;
        if !report.succeeded_providers.is_empty() || report.provider_errors.is_empty() {
            return Ok(report.results);
        }
        let detail = report
            .provider_errors
            .iter()
            .map(|(p, e)| format!("{p}: {e}"))
            .collect::<Vec<_>>()
            .join("; ");
        Err(FiraError::new(
            ErrorCode::Network,
            format!("all subtitle providers failed ({detail})"),
        ))
    }

    /// 按候选的 `provider` 字段路由到对应提供方执行下载。
    pub async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle> {
        let provider = self
            .providers
            .iter()
            .find(|p| p.provider_id() == result.provider)
            .ok_or_else(|| {
                FiraError::not_found(format!(
                    "subtitle provider '{}' is not registered",
                    result.provider
                ))
            })?;
        provider.download(result).await
    }
}

/// OpenSubtitles REST API v1 客户端。
///
/// 内置：
/// - 可选用户 `Api-Key` 请求头（日志与 `Debug` 严格脱敏）；
/// - 符合 OpenSubtitles 要求的 `User-Agent`；
/// - 最小请求间隔限流与 [`CircuitBreaker`] 提供方熔断器；
/// - 两段式下载流程（`POST /download` 换取临时下载链接，再拉取字幕正文并校验体积上限）。
#[derive(Clone)]
pub struct OpenSubtitlesClient {
    api_base: String,
    api_key: Option<String>,
    user_agent: String,
    enabled: bool,
    client: reqwest::Client,
    breaker: Arc<CircuitBreaker>,
    min_interval: Duration,
    last_request: Arc<Mutex<Option<Instant>>>,
}

impl fmt::Debug for OpenSubtitlesClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("OpenSubtitlesClient")
            .field("api_base", &self.api_base)
            .field("user_agent", &self.user_agent)
            .field("enabled", &self.enabled)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .field("circuit_state", &self.breaker.state())
            .finish()
    }
}

impl OpenSubtitlesClient {
    /// 使用官方默认基地址创建 OpenSubtitles 客户端。
    ///
    /// OpenSubtitles REST API v1 强制要求有效 `Api-Key`（无密钥请求会被服务端直接拒绝并返回 HTTP 403）。
    /// 当未配置密钥时自动进入禁用状态，避免在多提供方聚合中产生无效 403 请求。
    pub fn new(api_key: Option<String>) -> Result<Self> {
        let effective_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty())
            .or_else(|| {
                option_env!("FIRA_OPENSUBTITLES_API_KEY")
                    .map(str::trim)
                    .filter(|k| !k.is_empty())
                    .map(str::to_string)
            });

        if effective_key.is_none() {
            return Ok(Self::disabled());
        }

        let client = reqwest::Client::builder()
            .user_agent(OPENSUBTITLES_USER_AGENT)
            .timeout(Duration::from_secs(15))
            .connect_timeout(Duration::from_secs(6))
            .pool_max_idle_per_host(4)
            .build()
            .map_err(|e| {
                FiraError::internal(format!("failed to build OpenSubtitles HTTP client: {e}"))
            })?;

        Self::with_endpoint(DEFAULT_OPENSUBTITLES_API_BASE, effective_key, client)
    }

    /// 使用自定义 API 基地址创建 OpenSubtitles 客户端（便于代理与离线单测）。
    pub fn with_endpoint(
        api_base: impl Into<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = api_base.into();
        url::Url::parse(base.trim())
            .map_err(|e| FiraError::invalid(format!("invalid OpenSubtitles api_base: {e}")))?;

        let cleaned_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());

        Ok(Self {
            api_base: base.trim().trim_end_matches('/').to_string(),
            api_key: cleaned_key,
            user_agent: OPENSUBTITLES_USER_AGENT.to_string(),
            enabled: true,
            client,
            breaker: Arc::new(CircuitBreaker::with_defaults("opensubtitles")),
            min_interval: DEFAULT_OPENSUBTITLES_MIN_INTERVAL,
            last_request: Arc::new(Mutex::new(None)),
        })
    }

    /// 创建一个禁用状态的客户端（不发起任何网络请求）。
    pub fn disabled() -> Self {
        Self {
            api_base: DEFAULT_OPENSUBTITLES_API_BASE.to_string(),
            api_key: None,
            user_agent: OPENSUBTITLES_USER_AGENT.to_string(),
            enabled: false,
            client: reqwest::Client::new(),
            breaker: Arc::new(CircuitBreaker::with_defaults("opensubtitles")),
            min_interval: DEFAULT_OPENSUBTITLES_MIN_INTERVAL,
            last_request: Arc::new(Mutex::new(None)),
        }
    }

    /// 自定义请求最小间隔（测试或高配额账号可调小）。
    pub fn with_min_interval(mut self, interval: Duration) -> Self {
        self.min_interval = interval;
        self
    }

    /// 自定义提供方熔断器（便于精细控制阈值或测试）。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = breaker;
        self
    }

    /// 自定义 `User-Agent`（OpenSubtitles 推荐 `AppName vX.Y` 格式）。
    pub fn with_user_agent(mut self, user_agent: impl Into<String>) -> Self {
        let ua = user_agent.into();
        let trimmed = ua.trim();
        if !trimmed.is_empty() {
            self.user_agent = trimmed.to_string();
        }
        self
    }

    /// 是否已配置用户 API Key。
    pub fn has_api_key(&self) -> bool {
        self.api_key.is_some()
    }

    /// 返回当前熔断器句柄。
    pub fn circuit_breaker(&self) -> &Arc<CircuitBreaker> {
        &self.breaker
    }

    /// 调用 OpenSubtitles `GET /subtitles` 检索候选字幕。
    pub async fn search_subtitles(
        &self,
        query: &SubtitleSearchQuery,
    ) -> Result<Vec<SubtitleSearchResult>> {
        if !self.enabled || query.is_empty() {
            return Ok(Vec::new());
        }
        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "OpenSubtitles provider circuit breaker is open",
            ));
        }

        self.pace_request().await;

        let mut url = url::Url::parse(&format!("{}/subtitles", self.api_base))
            .map_err(|e| FiraError::invalid(format!("invalid OpenSubtitles search URL: {e}")))?;

        {
            let mut pairs = url.query_pairs_mut();
            if let Some(title) = query.title.as_deref() {
                let sanitized = sanitize_query_text(title);
                if !sanitized.is_empty() {
                    pairs.append_pair("query", &sanitized);
                }
            }
            if let Some(imdb) = query.imdb_id.as_deref().and_then(normalize_imdb_numeric) {
                pairs.append_pair("imdb_id", &imdb);
            }
            if let Some(tmdb) = query.tmdb_id {
                pairs.append_pair("tmdb_id", &tmdb.to_string());
            }
            if let Some(season) = query.season {
                pairs.append_pair("season_number", &season.to_string());
            }
            if let Some(episode) = query.episode {
                pairs.append_pair("episode_number", &episode.to_string());
            }
            if let Some(hash) = query.file_hash.as_deref().and_then(normalize_moviehash) {
                pairs.append_pair("moviehash", &hash);
            }
            if !query.languages.is_empty() {
                let langs: Vec<String> = query
                    .languages
                    .iter()
                    .map(|l| l.trim().to_ascii_lowercase())
                    .filter(|l| !l.is_empty())
                    .collect();
                if !langs.is_empty() {
                    pairs.append_pair("languages", &langs.join(","));
                }
            }
            if let Some(hi) = query.hearing_impaired {
                pairs.append_pair("hearing_impaired", if hi { "only" } else { "exclude" });
            }
        }

        let mut req = self
            .client
            .get(url)
            .header(reqwest::header::USER_AGENT, &self.user_agent)
            .header(reqwest::header::ACCEPT, "application/json");
        if let Some(key) = self.api_key.as_deref() {
            req = req.header("Api-Key", key);
        }

        let resp = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                self.breaker.record_failure();
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!("OpenSubtitles search request failed: {}", err.without_url()),
                ));
            }
        };

        let status = resp.status();
        if !status.is_success() {
            let retry_after = resp
                .headers()
                .get(reqwest::header::RETRY_AFTER)
                .and_then(|v| v.to_str().ok())
                .map(str::to_string);
            return Err(self.handle_http_error(status.as_u16(), retry_after.as_deref()));
        }

        let payload: OsSearchResponse = resp.json().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode OpenSubtitles search response: {}",
                    e.without_url()
                ),
            )
        })?;

        self.breaker.record_success();

        let mut results: Vec<SubtitleSearchResult> = payload
            .data
            .into_iter()
            .filter_map(os_entry_to_result)
            .collect();
        sort_subtitle_results(&mut results);
        Ok(results)
    }

    /// 通过 `file_id` 调用 OpenSubtitles `POST /download` 并拉取完整字幕内容。
    pub async fn download_by_file_id(
        &self,
        file_id: &str,
        fallback_file_name: Option<&str>,
    ) -> Result<DownloadedSubtitle> {
        if !self.enabled {
            return Err(FiraError::unsupported("OpenSubtitles client is disabled"));
        }
        let numeric_file_id: u64 = file_id.trim().parse().map_err(|_| {
            FiraError::invalid(format!(
                "invalid OpenSubtitles file_id '{file_id}': expected positive integer"
            ))
        })?;

        if !self.breaker.allow_request() {
            return Err(FiraError::new(
                ErrorCode::RateLimited,
                "OpenSubtitles provider circuit breaker is open",
            ));
        }

        self.pace_request().await;

        let endpoint = format!("{}/download", self.api_base);
        let mut req = self
            .client
            .post(&endpoint)
            .header(reqwest::header::USER_AGENT, &self.user_agent)
            .header(reqwest::header::ACCEPT, "application/json")
            .json(&serde_json::json!({ "file_id": numeric_file_id }));
        if let Some(key) = self.api_key.as_deref() {
            req = req.header("Api-Key", key);
        }

        let resp = match req.send().await {
            Ok(resp) => resp,
            Err(err) => {
                self.breaker.record_failure();
                return Err(FiraError::new(
                    ErrorCode::Network,
                    format!(
                        "OpenSubtitles download request failed: {}",
                        err.without_url()
                    ),
                ));
            }
        };

        let status = resp.status();
        if !status.is_success() {
            let retry_after = resp
                .headers()
                .get(reqwest::header::RETRY_AFTER)
                .and_then(|v| v.to_str().ok())
                .map(str::to_string);
            return Err(self.handle_http_error(status.as_u16(), retry_after.as_deref()));
        }

        let dl_info: OsDownloadResponse = resp.json().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode OpenSubtitles download metadata: {}",
                    e.without_url()
                ),
            )
        })?;

        if dl_info.link.trim().is_empty() {
            self.breaker.record_failure();
            return Err(FiraError::new(
                ErrorCode::Decode,
                "OpenSubtitles download response did not include a file link",
            ));
        }

        let file_resp = self
            .client
            .get(dl_info.link.trim())
            .header(reqwest::header::USER_AGENT, &self.user_agent)
            .send()
            .await
            .map_err(|e| {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("failed to download subtitle file: {}", e.without_url()),
                )
            })?;

        if !file_resp.status().is_success() {
            return Err(self.handle_http_error(file_resp.status().as_u16(), None));
        }

        if let Some(len) = file_resp.content_length() {
            if len as usize > MAX_SUBTITLE_DOWNLOAD_BYTES {
                return Err(FiraError::invalid(format!(
                    "subtitle file size {len} exceeds maximum allowed {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes"
                )));
            }
        }

        let bytes = file_resp.bytes().await.map_err(|e| {
            self.breaker.record_failure();
            FiraError::new(
                ErrorCode::Network,
                format!("failed to read subtitle bytes: {}", e.without_url()),
            )
        })?;
        if bytes.len() > MAX_SUBTITLE_DOWNLOAD_BYTES {
            return Err(FiraError::invalid(format!(
                "subtitle payload size {} exceeds maximum allowed {MAX_SUBTITLE_DOWNLOAD_BYTES} bytes",
                bytes.len()
            )));
        }

        self.breaker.record_success();

        let file_name = dl_info
            .file_name
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .or(fallback_file_name)
            .unwrap_or("subtitle.srt")
            .to_string();
        let unpacked = unpack_subtitle_payload(&bytes, &file_name, None)?;

        Ok(DownloadedSubtitle {
            provider: "opensubtitles".to_string(),
            file_id: numeric_file_id.to_string(),
            file_name: unpacked.file_name,
            format: unpacked.format,
            content: unpacked.content,
            remaining_downloads: dl_info.remaining,
        })
    }

    async fn pace_request(&self) {
        if self.min_interval.is_zero() {
            return;
        }
        let sleep_for = {
            let mut guard = self.last_request.lock().await;
            let now = Instant::now();
            let wait = guard
                .and_then(|prev| {
                    self.min_interval
                        .checked_sub(now.saturating_duration_since(prev))
                })
                .unwrap_or(Duration::ZERO);
            *guard = Some(now + wait);
            wait
        };
        if !sleep_for.is_zero() {
            tokio::time::sleep(sleep_for).await;
        }
    }

    fn handle_http_error(&self, status: u16, retry_after: Option<&str>) -> FiraError {
        match status {
            401 | 403 => FiraError::new(
                ErrorCode::Auth,
                format!("OpenSubtitles authentication rejected (HTTP {status})"),
            ),
            404 => FiraError::not_found("OpenSubtitles subtitle resource not found"),
            406 => FiraError::new(
                ErrorCode::RateLimited,
                "OpenSubtitles download quota exceeded (HTTP 406)",
            ),
            429 => {
                self.breaker.record_failure();
                let suffix = retry_after
                    .map(|v| format!(" (retry_after={v})"))
                    .unwrap_or_default();
                FiraError::new(
                    ErrorCode::RateLimited,
                    format!("OpenSubtitles rate limit exceeded (HTTP 429){suffix}"),
                )
            }
            s if s >= 500 => {
                self.breaker.record_failure();
                FiraError::new(
                    ErrorCode::Network,
                    format!("OpenSubtitles server error (HTTP {s})"),
                )
            }
            s => FiraError::new(
                ErrorCode::Network,
                format!("OpenSubtitles unexpected HTTP status {s}"),
            ),
        }
    }
}

#[async_trait]
impl SubtitleProvider for OpenSubtitlesClient {
    fn provider_id(&self) -> &str {
        "opensubtitles"
    }

    fn is_enabled(&self) -> bool {
        self.enabled
    }

    async fn search(&self, query: &SubtitleSearchQuery) -> Result<Vec<SubtitleSearchResult>> {
        self.search_subtitles(query).await
    }

    async fn download(&self, result: &SubtitleSearchResult) -> Result<DownloadedSubtitle> {
        self.download_by_file_id(&result.file_id, Some(&result.file_name))
            .await
    }
}

/// 剥离误传的目录路径，仅保留安全检索词，防止本地文件系统路径泄露至远端 API。
pub fn sanitize_query_text(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    // 若包含路径分隔符（Windows 盘符或 POSIX 绝对/相对路径），只取最后一段文件名。
    let last_segment = trimmed
        .rsplit(['/', '\\'])
        .find(|seg| !seg.is_empty())
        .unwrap_or(trimmed);
    last_segment.trim().to_string()
}

fn normalize_imdb_numeric(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    let stripped = trimmed
        .strip_prefix("tt")
        .or_else(|| trimmed.strip_prefix("TT"))
        .unwrap_or(trimmed);
    let digits: String = stripped.chars().filter(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        None
    } else {
        Some(digits)
    }
}

fn normalize_moviehash(raw: &str) -> Option<String> {
    let trimmed = raw.trim().to_ascii_lowercase();
    if trimmed.len() == 16 && trimmed.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(trimmed)
    } else {
        None
    }
}

pub(crate) fn infer_subtitle_format(file_name: &str) -> String {
    let ext = file_name
        .rsplit('.')
        .next()
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty() && s.len() <= 6);
    match ext.as_deref() {
        Some("srt" | "ass" | "ssa" | "vtt" | "sub" | "sup" | "smi" | "lrc") => {
            ext.unwrap_or_else(|| "srt".to_string())
        }
        _ => "srt".to_string(),
    }
}

fn dedup_subtitle_results(results: &mut Vec<SubtitleSearchResult>) {
    let mut seen = HashSet::new();
    results.retain(|r| seen.insert((r.provider.clone(), r.file_id.clone())));
}

fn sort_subtitle_results(results: &mut [SubtitleSearchResult]) {
    sort_subtitle_results_with_langs(results, &[]);
}

fn sort_subtitle_results_with_langs(
    results: &mut [SubtitleSearchResult],
    preferred_langs: &[String],
) {
    let norm_prefs: Vec<String> = preferred_langs
        .iter()
        .map(|l| normalize_language_code(l))
        .collect();
    let lang_rank = |lang: &str| -> usize {
        if norm_prefs.is_empty() {
            return 0;
        }
        let norm = normalize_language_code(lang);
        norm_prefs
            .iter()
            .position(|p| p == &norm)
            .unwrap_or(norm_prefs.len() + 1)
    };
    let format_rank = |fmt: &str| -> u8 {
        match fmt.to_ascii_lowercase().as_str() {
            "ass" | "ssa" => 0,
            "srt" => 1,
            "vtt" => 2,
            _ => 3,
        }
    };

    results.sort_by(|a, b| {
        b.moviehash_match
            .cmp(&a.moviehash_match)
            .then_with(|| lang_rank(&a.language).cmp(&lang_rank(&b.language)))
            .then_with(|| b.from_trusted.cmp(&a.from_trusted))
            .then_with(|| b.rating.unwrap_or(0.0).total_cmp(&a.rating.unwrap_or(0.0)))
            .then_with(|| b.download_count.cmp(&a.download_count))
            .then_with(|| format_rank(&a.format).cmp(&format_rank(&b.format)))
            .then_with(|| a.provider.cmp(&b.provider))
            .then_with(|| a.id.cmp(&b.id))
    });
}

#[derive(Debug, Deserialize)]
struct OsSearchResponse {
    #[serde(default)]
    data: Vec<OsSubtitleEntry>,
}

#[derive(Debug, Deserialize)]
struct OsSubtitleEntry {
    #[serde(default)]
    id: String,
    attributes: OsSubtitleAttributes,
}

#[derive(Debug, Deserialize)]
struct OsSubtitleAttributes {
    #[serde(default)]
    language: Option<String>,
    #[serde(default)]
    download_count: u64,
    #[serde(default)]
    ratings: Option<f32>,
    #[serde(default)]
    hearing_impaired: Option<bool>,
    #[serde(default)]
    release: Option<String>,
    #[serde(default)]
    fps: Option<f32>,
    #[serde(default)]
    moviehash_match: Option<bool>,
    #[serde(default)]
    from_trusted: Option<bool>,
    #[serde(default)]
    files: Vec<OsSubtitleFile>,
}

#[derive(Debug, Deserialize)]
struct OsSubtitleFile {
    file_id: u64,
    #[serde(default)]
    file_name: Option<String>,
}

#[derive(Debug, Deserialize)]
struct OsDownloadResponse {
    #[serde(default)]
    link: String,
    #[serde(default)]
    file_name: Option<String>,
    #[serde(default)]
    remaining: Option<u64>,
}

fn os_entry_to_result(entry: OsSubtitleEntry) -> Option<SubtitleSearchResult> {
    let primary_file = entry.attributes.files.into_iter().next()?;
    let file_id = primary_file.file_id.to_string();
    let file_name = primary_file
        .file_name
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| format!("{file_id}.srt"));
    let format = infer_subtitle_format(&file_name);
    let language = entry
        .attributes
        .language
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "und".to_string());
    let release = entry
        .attributes
        .release
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

    Some(SubtitleSearchResult {
        provider: "opensubtitles".to_string(),
        id: if entry.id.trim().is_empty() {
            file_id.clone()
        } else {
            entry.id
        },
        file_id,
        file_name,
        language,
        format,
        rating: entry
            .attributes
            .ratings
            .filter(|r| r.is_finite() && *r > 0.0),
        download_count: entry.attributes.download_count,
        hearing_impaired: entry.attributes.hearing_impaired.unwrap_or(false),
        release,
        fps: entry.attributes.fps.filter(|f| f.is_finite() && *f > 0.0),
        moviehash_match: entry.attributes.moviehash_match.unwrap_or(false),
        from_trusted: entry.attributes.from_trusted.unwrap_or(false),
    })
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::{Query, State};
    use axum::http::{HeaderMap, StatusCode};
    use axum::routing::{get, post};
    use axum::{Json, Router};
    use std::collections::HashMap;
    use std::io::Cursor;
    use std::sync::atomic::{AtomicU32, Ordering};

    #[test]
    fn opensubtitles_hash_matches_known_arithmetic_vector() {
        // 构造一个 2 * 64 KiB = 131072 字节的文件：
        // 头 64 KiB 全为 1u64.to_le_bytes()（8192 个 u64，和为 8192）
        // 尾 64 KiB 全为 2u64.to_le_bytes()（8192 个 u64，和为 16384）
        // 总哈希 = 131072 + 8192 + 16384 = 155648 = 0x0000000000026000
        let mut head = Vec::with_capacity(OPENSUBTITLES_HASH_CHUNK_SIZE);
        let mut tail = Vec::with_capacity(OPENSUBTITLES_HASH_CHUNK_SIZE);
        for _ in 0..(OPENSUBTITLES_HASH_CHUNK_SIZE / 8) {
            head.extend_from_slice(&1u64.to_le_bytes());
            tail.extend_from_slice(&2u64.to_le_bytes());
        }
        let file_size = (OPENSUBTITLES_HASH_CHUNK_SIZE * 2) as u64;
        let hash = compute_opensubtitles_hash(file_size, &head, &tail).unwrap();
        assert_eq!(hash, "0000000000026000");

        // 通过 Read + Seek 计算（中间填充任意数据不应影响结果）
        let mut full = Vec::new();
        full.extend_from_slice(&head);
        full.extend_from_slice(&[0xFF; 4096]);
        full.extend_from_slice(&tail);
        let expected_with_middle =
            compute_opensubtitles_hash(full.len() as u64, &head, &tail).unwrap();
        let mut cursor = Cursor::new(full);
        let reader_hash = compute_opensubtitles_hash_from_reader(&mut cursor).unwrap();
        assert_eq!(reader_hash, expected_with_middle);
    }

    #[test]
    fn opensubtitles_hash_wrapping_and_small_file_validation() {
        // 验证 u64 溢出回绕行为（全 0xFF 字节：每个 u64 为 u64::MAX = -1 mod 2^64）
        let head = vec![0xFFu8; OPENSUBTITLES_HASH_CHUNK_SIZE];
        let tail = vec![0xFFu8; OPENSUBTITLES_HASH_CHUNK_SIZE];
        let file_size = 100_000u64;
        // 8192 + 8192 = 16384 个 -1，总计 100_000 - 16384 = 83616 = 0x146a0
        let hash = compute_opensubtitles_hash(file_size, &head, &tail).unwrap();
        assert_eq!(hash, format!("{:016x}", 100_000u64 - 16_384));

        // 小于 64 KiB 必须拒绝
        let err = compute_opensubtitles_hash(1024, &head, &tail).unwrap_err();
        assert_eq!(err.code, ErrorCode::InvalidArgument);

        let ranges = opensubtitles_hash_ranges(200_000).unwrap();
        assert_eq!(ranges, ((0, 65_536), (200_000 - 65_536, 65_536)));
    }

    #[test]
    fn sanitize_query_text_strips_local_paths() {
        assert_eq!(
            sanitize_query_text(r"D:\Media\Movies\Inception.2010.mkv"),
            "Inception.2010.mkv"
        );
        assert_eq!(
            sanitize_query_text("/mnt/nas/videos/Spirited Away.mkv"),
            "Spirited Away.mkv"
        );
        assert_eq!(sanitize_query_text("  Dune Part Two  "), "Dune Part Two");
    }

    #[tokio::test]
    async fn opensubtitles_search_download_and_circuit_breaker_flow() {
        #[derive(Clone)]
        struct MockState {
            base_url: Arc<Mutex<String>>,
            rate_limit_hits: Arc<AtomicU32>,
        }

        let state = MockState {
            base_url: Arc::new(Mutex::new(String::new())),
            rate_limit_hits: Arc::new(AtomicU32::new(0)),
        };

        let app = Router::new()
            .route(
                "/api/v1/subtitles",
                get(
                    |State(st): State<MockState>,
                     headers: HeaderMap,
                     Query(params): Query<HashMap<String, String>>| async move {
                        if params.get("query").map(String::as_str) == Some("trigger_429") {
                            st.rate_limit_hits.fetch_add(1, Ordering::SeqCst);
                            return (StatusCode::TOO_MANY_REQUESTS, Json(serde_json::json!({})));
                        }
                        assert_eq!(
                            headers.get("api-key").and_then(|v| v.to_str().ok()),
                            Some("test-os-key")
                        );
                        assert!(headers
                            .get("user-agent")
                            .and_then(|v| v.to_str().ok())
                            .unwrap_or("")
                            .starts_with("FiraPlayer"));
                        assert_eq!(params.get("imdb_id").map(String::as_str), Some("1375666"));
                        assert_eq!(params.get("languages").map(String::as_str), Some("zh-cn,en"));

                        (
                            StatusCode::OK,
                            Json(serde_json::json!({
                                "data": [
                                    {
                                        "id": "sub-1",
                                        "attributes": {
                                            "language": "en",
                                            "download_count": 500,
                                            "ratings": 8.0,
                                            "hearing_impaired": false,
                                            "release": "Inception.2010.BluRay",
                                            "fps": 23.976,
                                            "moviehash_match": false,
                                            "from_trusted": false,
                                            "files": [{ "file_id": 1001, "file_name": "inception.en.srt" }]
                                        }
                                    },
                                    {
                                        "id": "sub-2",
                                        "attributes": {
                                            "language": "zh-cn",
                                            "download_count": 120,
                                            "ratings": 9.5,
                                            "hearing_impaired": true,
                                            "release": "Inception.2010.REMUX",
                                            "fps": 23.976,
                                            "moviehash_match": true,
                                            "from_trusted": true,
                                            "files": [{ "file_id": 2002, "file_name": "inception.chs.ass" }]
                                        }
                                    }
                                ]
                            })),
                        )
                    },
                ),
            )
            .route(
                "/api/v1/download",
                post(
                    |State(st): State<MockState>,
                     headers: HeaderMap,
                     Json(body): Json<serde_json::Value>| async move {
                        assert_eq!(
                            headers.get("api-key").and_then(|v| v.to_str().ok()),
                            Some("test-os-key")
                        );
                        assert_eq!(body["file_id"], 2002);
                        let base = st.base_url.lock().await.clone();
                        Json(serde_json::json!({
                            "link": format!("{base}/files/2002.ass"),
                            "file_name": "inception.chs.ass",
                            "remaining": 19
                        }))
                    },
                ),
            )
            .route(
                "/files/2002.ass",
                get(|| async { "[Script Info]\nTitle: Inception\n" }),
            )
            .with_state(state.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        *state.base_url.lock().await = format!("http://{addr}");
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let breaker = Arc::new(CircuitBreaker::new(
            "opensubtitles",
            2,
            Duration::from_secs(30),
        ));
        let client = OpenSubtitlesClient::with_endpoint(
            format!("http://{addr}/api/v1"),
            Some("test-os-key".to_string()),
            reqwest::Client::new(),
        )
        .unwrap()
        .with_min_interval(Duration::ZERO)
        .with_circuit_breaker(breaker.clone());

        // Debug 输出绝不泄露 API Key
        let dbg_str = format!("{client:?}");
        assert!(!dbg_str.contains("test-os-key"));
        assert!(dbg_str.contains("[REDACTED]"));

        // 通过 Hub 聚合检索与下载
        let mut hub = SubtitleSearchHub::new();
        hub.register(Arc::new(client.clone()));

        let query = SubtitleSearchQuery::new()
            .with_title("Inception")
            .with_imdb_id("tt1375666")
            .with_languages(["zh-cn", "en"]);
        let results = hub.search_all(&query).await;
        assert_eq!(results.len(), 2);
        // 哈希匹配优先排在第一位
        assert_eq!(results[0].id, "sub-2");
        assert_eq!(results[0].format, "ass");
        assert!(results[0].moviehash_match);
        assert!(results[0].hearing_impaired);

        let downloaded = hub.download(&results[0]).await.unwrap();
        assert_eq!(downloaded.file_name, "inception.chs.ass");
        assert_eq!(downloaded.format, "ass");
        assert_eq!(downloaded.remaining_downloads, Some(19));
        assert!(downloaded.to_utf8_lossy().contains("Title: Inception"));

        // 连续 2 次 429 触发熔断，第 3 次直接本地拒绝不打到服务端
        let bad_q = SubtitleSearchQuery::new().with_title("trigger_429");
        assert_eq!(
            client.search(&bad_q).await.unwrap_err().code,
            ErrorCode::RateLimited
        );
        assert_eq!(
            client.search(&bad_q).await.unwrap_err().code,
            ErrorCode::RateLimited
        );
        assert_eq!(
            client.search(&bad_q).await.unwrap_err().code,
            ErrorCode::RateLimited
        );
        assert_eq!(state.rate_limit_hits.load(Ordering::SeqCst), 2);

        server.abort();
    }
}
