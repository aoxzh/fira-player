// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! TMDB（The Movie Database）元数据检索客户端。
//!
//! 特性：
//! - 同时兼容 TMDB v3 API Key（`api_key` 查询参数）与 v4 Read Access Token（`Authorization: Bearer`）；
//! - 内置中国大陆连通性多域名有序故障转移（API：`custom → api.themoviedb.org → api.tmdb.org`，
//!   图片：`custom → image.tmdb.org → media.themoviedb.org`）；
//! - 支持 `Retry-After` 限流退避（`429`）与可选 [`CircuitBreaker`] 熔断集成；
//! - 单次 HTTP 往返拉取完整详情（`credits,images,external_ids,release_dates,content_ratings`），
//!   并按槽位执行语言优先级 + 宽高比过滤 + 贝叶斯投票加权选图（海报、无字背景图、透明台标 ClearLogo）。
//! - 日志与错误信息中绝不输出凭据原文。

use crate::circuit::CircuitBreaker;
use crate::EnrichMatch;
use fira_types::{ErrorCode, FiraError, MediaKind, Result};
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};
use std::fmt;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// 详情响应内存缓存默认 TTL（让单条目的 `fetch_by_id` + `fetch_detail` 真正复用同一 HTTP 往返）。
const DETAIL_CACHE_TTL: Duration = Duration::from_secs(120);

/// 详情响应内存缓存最大条目数。
const DETAIL_CACHE_MAX_ENTRIES: usize = 128;

/// 默认 TMDB API 基地址。
pub const DEFAULT_TMDB_API_BASE: &str = "https://api.themoviedb.org/3";

/// 中国区备用 TMDB API 基地址（域名故障转移）。
pub const FALLBACK_TMDB_API_BASE: &str = "https://api.tmdb.org/3";

/// 默认 TMDB 图片基地址。
pub const DEFAULT_TMDB_IMAGE_BASE: &str = "https://image.tmdb.org/t/p";

/// 中国区备用 TMDB 图片基地址（域名故障转移）。
pub const FALLBACK_TMDB_IMAGE_BASE: &str = "https://media.themoviedb.org/t/p";

/// 单个 `429 Retry-After` 退避最大等待秒数（避免批处理被异常长响应头拖死）。
const MAX_RETRY_AFTER_SECS: u64 = 5;

/// TMDB 发现页（热门 / 即将上映）条目（严格 `include_adult=false`）。
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TmdbDiscoverItem {
    /// TMDB 数字 ID。
    pub tmdb_id: i64,
    /// `"movie"` 或 `"tv"`。
    pub media_type: String,
    /// 主标题。
    pub title: String,
    /// 原标题（可选）。
    pub original_title: Option<String>,
    /// 发行或首播年份。
    pub year: Option<i32>,
    /// 发行或首播日期（`YYYY-MM-DD`）。
    pub release_date: Option<String>,
    /// 简介（可选）。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 竖版海报 URL。
    pub poster_url: Option<String>,
    /// 横版背景剧照 URL。
    pub backdrop_url: Option<String>,
    /// TMDB 类型 ID 列表。
    #[serde(default)]
    pub genre_ids: Vec<i32>,
}

/// TMDB 官方预告片 / 花絮条目（仅元数据与官方页面链接，绝不含盗版正片流）。
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TmdbVideoItem {
    /// TMDB 视频条目标识。
    pub id: String,
    /// 站点视频键（如 YouTube video id）。
    pub key: String,
    /// 预告片名称。
    pub name: String,
    /// 托管站点（如 `"YouTube"` / `"Vimeo"`）。
    pub site: String,
    /// 类型（如 `"Trailer"` / `"Teaser"` / `"Clip"`）。
    pub video_type: String,
    /// 是否官方发布。
    pub official: bool,
    /// 发布时间（可选）。
    pub published_at: Option<String>,
    /// 规范官方播放页 URL（如 `https://www.youtube.com/watch?v=...`）。
    pub url: Option<String>,
}

/// TMDB R18（`include_adult=true`）可见性诊断结果（MHTI 风格自检）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TmdbR18ProbeResult {
    /// API 凭据请求是否成功。
    pub ok: bool,
    /// 返回结果中是否检测到 `adult == true` 的 R18 条目。
    pub adult_results_visible: bool,
    /// 本次诊断返回的条目总数。
    pub result_count: usize,
    /// 面向用户的诊断说明。
    pub message: String,
}

/// TMDB 外部跨库 ID（来自 `append_to_response=external_ids`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct TmdbExternalIds {
    /// IMDb ID（如 `"tt1375666"`）。
    pub imdb_id: Option<String>,
    /// TheTVDB 数字 ID（仅 TV）。
    pub tvdb_id: Option<i64>,
}

/// TMDB 单次详情请求（`append_to_response=credits,images,external_ids,release_dates,content_ratings`）解析结果。
#[derive(Debug, Clone)]
pub struct TmdbDetail {
    /// 标准化基础匹配（其中的 `poster_url` / `backdrop_url` 已按贝叶斯评分与语言策略择优）。
    pub base: EnrichMatch,
    /// 最佳透明台标 ClearLogo URL（`.png`，`w500`）。
    pub clearlogo_url: Option<String>,
    /// 分季竖版海报（`season_number -> w500/w780 URL`）。
    pub season_posters: BTreeMap<u32, String>,
    /// 外部跨库 ID（`imdb_id` / `tvdb_id`）。
    pub external_ids: TmdbExternalIds,
    /// TMDB 官方 `adult` 成人标记。
    pub adult: bool,
    /// 规范化内容分级（US/CN/JP/GB 优先，电影取 `release_dates`，剧集取 `content_ratings`）。
    pub content_rating: Option<String>,
    /// 原始语言 ISO-639-1（如 `"zh"`, `"ja"`, `"en"`）。
    pub original_language: Option<String>,
    /// 类型标签名称列表。
    pub genres: Vec<String>,
    /// 完整原始 JSON（供调用方免二次 HTTP 请求直接提取演职员 `credits`）。
    pub raw_json: serde_json::Value,
}

/// TMDB `images` 数组中的单张候选图片（用于贝叶斯排序测试与选图）。
#[derive(Debug, Clone, Default, Deserialize)]
pub struct TmdbImageCandidate {
    /// TMDB 相对路径（如 `"/abc.jpg"` 或 `"/logo.png"`）。
    #[serde(default)]
    pub file_path: String,
    /// ISO-639-1 语言代码（`null` 表示无字图）。
    #[serde(default)]
    pub iso_639_1: Option<String>,
    /// ISO-3166-1 国家/地区代码（如 `"CN"`, `"TW"`, `"HK"`）。
    #[serde(default)]
    pub iso_3166_1: Option<String>,
    /// 宽高比（`width / height`）。
    #[serde(default)]
    pub aspect_ratio: f64,
    /// 宽度（像素）。
    #[serde(default)]
    pub width: u32,
    /// 高度（像素）。
    #[serde(default)]
    pub height: u32,
    /// 平均分（0..=10）。
    #[serde(default)]
    pub vote_average: f64,
    /// 投票数。
    #[serde(default)]
    pub vote_count: u64,
}

/// 计算图片贝叶斯投票加权分数：`vote_average * (vote_count / (vote_count + 5.0))`。
pub fn bayesian_image_score(vote_average: f64, vote_count: u64) -> f64 {
    if !vote_average.is_finite() || vote_average <= 0.0 || vote_count == 0 {
        return 0.0;
    }
    let count = vote_count as f64;
    vote_average * (count / (count + 5.0))
}

fn normalized_image_lang(img: &TmdbImageCandidate) -> Option<String> {
    let lang = img
        .iso_639_1
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("xx"))?
        .to_ascii_lowercase();
    let region = img
        .iso_3166_1
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_ascii_uppercase);
    if lang == "zh" {
        return match region.as_deref() {
            Some("CN") | Some("SG") => Some("zh-CN".to_string()),
            Some("TW") => Some("zh-TW".to_string()),
            Some("HK") => Some("zh-HK".to_string()),
            _ => Some("zh".to_string()),
        };
    }
    Some(lang)
}

fn poster_or_logo_lang_tier(img: &TmdbImageCandidate, original_language: Option<&str>) -> u8 {
    let orig = original_language
        .map(str::trim)
        .map(str::to_ascii_lowercase);
    match normalized_image_lang(img).as_deref() {
        Some("zh-CN") => 0,
        Some("zh") => 1,
        Some("zh-TW") | Some("zh-HK") => 2,
        Some("en") => 3,
        Some(other) if orig.as_deref() == Some(other) => 4,
        None => 5,
        Some(_) => 6,
    }
}

fn backdrop_lang_tier(img: &TmdbImageCandidate, original_language: Option<&str>) -> u8 {
    let orig = original_language
        .map(str::trim)
        .map(str::to_ascii_lowercase);
    match normalized_image_lang(img).as_deref() {
        None => 0, // 无字背景图永远最优先
        Some("zh-CN") => 1,
        Some("zh") => 2,
        Some("en") => 3,
        Some("zh-TW") | Some("zh-HK") => 4,
        Some(other) if orig.as_deref() == Some(other) => 5,
        Some(_) => 6,
    }
}

fn compare_ranked_image(a: &TmdbImageCandidate, b: &TmdbImageCandidate) -> std::cmp::Ordering {
    let sa = bayesian_image_score(a.vote_average, a.vote_count);
    let sb = bayesian_image_score(b.vote_average, b.vote_count);
    sb.partial_cmp(&sa)
        .unwrap_or(std::cmp::Ordering::Equal)
        .then_with(|| {
            let area_a = u64::from(a.width) * u64::from(a.height);
            let area_b = u64::from(b.width) * u64::from(b.height);
            area_b.cmp(&area_a)
        })
}

/// 按语言（`zh-CN > zh > zh-TW/zh-HK > en > orig > null`）、宽高比（`0.55..=0.80`）与贝叶斯评分选出最佳海报。
pub fn select_best_poster<'a>(
    candidates: &'a [TmdbImageCandidate],
    original_language: Option<&str>,
) -> Option<(&'a TmdbImageCandidate, &'static str)> {
    let valid: Vec<&TmdbImageCandidate> = candidates
        .iter()
        .filter(|c| !c.file_path.trim().is_empty())
        .collect();
    if valid.is_empty() {
        return None;
    }
    let aspect_ok = |c: &TmdbImageCandidate| {
        let ratio = if c.aspect_ratio > 0.0 {
            c.aspect_ratio
        } else if c.height > 0 {
            f64::from(c.width) / f64::from(c.height)
        } else {
            0.0
        };
        (0.55..=0.80).contains(&ratio)
    };
    let best = valid.into_iter().min_by(|a, b| {
        let a_ok = !aspect_ok(a);
        let b_ok = !aspect_ok(b);
        a_ok.cmp(&b_ok)
            .then_with(|| {
                poster_or_logo_lang_tier(a, original_language)
                    .cmp(&poster_or_logo_lang_tier(b, original_language))
            })
            .then_with(|| compare_ranked_image(a, b))
    })?;
    let size = if best.width >= 780 { "w780" } else { "w500" };
    Some((best, size))
}

/// 按**无字图优先**（`null > zh-CN > zh > en`）、宽高比（`1.60..=1.95`）与贝叶斯评分选出最佳横幅剧照。
pub fn select_best_backdrop<'a>(
    candidates: &'a [TmdbImageCandidate],
    original_language: Option<&str>,
) -> Option<&'a TmdbImageCandidate> {
    let valid: Vec<&TmdbImageCandidate> = candidates
        .iter()
        .filter(|c| !c.file_path.trim().is_empty())
        .collect();
    if valid.is_empty() {
        return None;
    }
    let aspect_ok = |c: &TmdbImageCandidate| {
        let ratio = if c.aspect_ratio > 0.0 {
            c.aspect_ratio
        } else if c.height > 0 {
            f64::from(c.width) / f64::from(c.height)
        } else {
            0.0
        };
        (1.60..=1.95).contains(&ratio)
    };
    valid.into_iter().min_by(|a, b| {
        let a_ok = !aspect_ok(a);
        let b_ok = !aspect_ok(b);
        a_ok.cmp(&b_ok)
            .then_with(|| {
                backdrop_lang_tier(a, original_language)
                    .cmp(&backdrop_lang_tier(b, original_language))
            })
            .then_with(|| compare_ranked_image(a, b))
    })
}

/// 按语言（`zh-CN > zh > zh-TW/zh-HK > en > orig > null`）与贝叶斯评分选出最佳透明 PNG 台标 ClearLogo。
pub fn select_best_clearlogo<'a>(
    candidates: &'a [TmdbImageCandidate],
    original_language: Option<&str>,
) -> Option<&'a TmdbImageCandidate> {
    let valid: Vec<&TmdbImageCandidate> = candidates
        .iter()
        .filter(|c| {
            let p = c.file_path.trim().to_ascii_lowercase();
            !p.is_empty() && !p.ends_with(".svg")
        })
        .collect();
    if valid.is_empty() {
        return None;
    }
    valid.into_iter().min_by(|a, b| {
        let a_not_png = !a.file_path.trim().to_ascii_lowercase().ends_with(".png");
        let b_not_png = !b.file_path.trim().to_ascii_lowercase().ends_with(".png");
        a_not_png
            .cmp(&b_not_png)
            .then_with(|| {
                poster_or_logo_lang_tier(a, original_language)
                    .cmp(&poster_or_logo_lang_tier(b, original_language))
            })
            .then_with(|| compare_ranked_image(a, b))
    })
}

/// 从 TMDB 详情 JSON 提取规范化内容分级（US > CN > JP > GB 优先，电影查 `release_dates`，剧集查 `content_ratings`）。
pub fn extract_content_rating(payload: &serde_json::Value, is_tv: bool) -> Option<String> {
    const COUNTRY_PRIORITY: &[&str] = &["US", "CN", "JP", "GB"];

    if is_tv {
        let results = payload
            .get("content_ratings")
            .and_then(|c| c.get("results"))
            .and_then(|v| v.as_array())?;
        for cc in COUNTRY_PRIORITY {
            if let Some(rating) = results.iter().find_map(|entry| {
                let iso = entry.get("iso_3166_1").and_then(|v| v.as_str())?;
                if !iso.eq_ignore_ascii_case(cc) {
                    return None;
                }
                entry
                    .get("rating")
                    .and_then(|v| v.as_str())
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(ToString::to_string)
            }) {
                return Some(rating);
            }
        }
        return results.iter().find_map(|entry| {
            entry
                .get("rating")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        });
    }

    let results = payload
        .get("release_dates")
        .and_then(|r| r.get("results"))
        .and_then(|v| v.as_array())?;

    let pick_cert_from_entry = |entry: &serde_json::Value| -> Option<String> {
        let arr = entry.get("release_dates").and_then(|v| v.as_array())?;
        // 优先影院公映类型 (type == 3)
        if let Some(theatrical) = arr.iter().find_map(|rd| {
            let is_theatrical = rd.get("type").and_then(|v| v.as_u64()) == Some(3);
            if !is_theatrical {
                return None;
            }
            rd.get("certification")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        }) {
            return Some(theatrical);
        }
        arr.iter().find_map(|rd| {
            rd.get("certification")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        })
    };

    for cc in COUNTRY_PRIORITY {
        if let Some(cert) = results.iter().find_map(|entry| {
            let iso = entry.get("iso_3166_1").and_then(|v| v.as_str())?;
            if !iso.eq_ignore_ascii_case(cc) {
                return None;
            }
            pick_cert_from_entry(entry)
        }) {
            return Some(cert);
        }
    }
    results.iter().find_map(pick_cert_from_entry)
}

/// 将单次 TMDB 详情 JSON 解析为结构化 [`TmdbDetail`]。
pub fn parse_tmdb_detail_response(
    payload: serde_json::Value,
    is_tv: bool,
    image_base: &str,
) -> Option<TmdbDetail> {
    let img_base = image_base.trim().trim_end_matches('/');
    let id = payload.get("id").and_then(|v| v.as_i64())?;
    let pick_str = |key: &str| -> Option<String> {
        payload
            .get(key)
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
    };
    let title = if is_tv {
        pick_str("name").or_else(|| pick_str("title"))
    } else {
        pick_str("title").or_else(|| pick_str("name"))
    }?;
    let original_title = if is_tv {
        pick_str("original_name").or_else(|| pick_str("original_title"))
    } else {
        pick_str("original_title").or_else(|| pick_str("original_name"))
    };
    let date_str = if is_tv {
        pick_str("first_air_date").or_else(|| pick_str("release_date"))
    } else {
        pick_str("release_date").or_else(|| pick_str("first_air_date"))
    };
    let year = date_str.as_deref().and_then(parse_year_prefix);
    let overview = pick_str("overview");
    let rating = payload
        .get("vote_average")
        .and_then(|v| v.as_f64())
        .filter(|v| v.is_finite() && *v > 0.0)
        .map(|v| (v as f32).clamp(0.0, 10.0));
    let original_language = pick_str("original_language");
    let adult = payload
        .get("adult")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    let parse_images = |field: &str| -> Vec<TmdbImageCandidate> {
        payload
            .get("images")
            .and_then(|im| im.get(field))
            .and_then(|v| v.as_array())
            .map(|arr| {
                arr.iter()
                    .filter_map(|v| serde_json::from_value::<TmdbImageCandidate>(v.clone()).ok())
                    .collect()
            })
            .unwrap_or_default()
    };

    let posters = parse_images("posters");
    let backdrops = parse_images("backdrops");
    let logos = parse_images("logos");

    let poster_url = select_best_poster(&posters, original_language.as_deref())
        .map(|(img, size)| format!("{img_base}/{size}{}", ensure_leading_slash(&img.file_path)))
        .or_else(|| {
            pick_str("poster_path").map(|p| format!("{img_base}/w500{}", ensure_leading_slash(&p)))
        });

    let backdrop_url = select_best_backdrop(&backdrops, original_language.as_deref())
        .map(|img| format!("{img_base}/w1280{}", ensure_leading_slash(&img.file_path)))
        .or_else(|| {
            pick_str("backdrop_path")
                .map(|p| format!("{img_base}/w1280{}", ensure_leading_slash(&p)))
        });

    let clearlogo_url = select_best_clearlogo(&logos, original_language.as_deref())
        .map(|img| format!("{img_base}/w500{}", ensure_leading_slash(&img.file_path)));

    let mut season_posters = BTreeMap::new();
    if let Some(seasons) = payload.get("seasons").and_then(|v| v.as_array()) {
        for s in seasons {
            let Some(num) = s
                .get("season_number")
                .and_then(|v| v.as_u64())
                .map(|n| n as u32)
            else {
                continue;
            };
            if let Some(p) = s
                .get("poster_path")
                .and_then(|v| v.as_str())
                .map(str::trim)
                .filter(|s| !s.is_empty())
            {
                season_posters.insert(num, format!("{img_base}/w500{}", ensure_leading_slash(p)));
            }
        }
    }

    let ext = payload.get("external_ids");
    let imdb_id = ext
        .and_then(|e| e.get("imdb_id"))
        .or_else(|| payload.get("imdb_id"))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|s| s.to_ascii_lowercase());
    let tvdb_id = ext
        .and_then(|e| e.get("tvdb_id"))
        .and_then(|v| v.as_i64())
        .filter(|&v| v > 0);

    let genres = payload
        .get("genres")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|g| {
                    g.get("name")
                        .and_then(|v| v.as_str())
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                        .map(ToString::to_string)
                })
                .collect()
        })
        .unwrap_or_default();

    let content_rating = extract_content_rating(&payload, is_tv);

    Some(TmdbDetail {
        base: EnrichMatch {
            provider: "tmdb".to_string(),
            provider_id: id.to_string(),
            title,
            original_title,
            year,
            overview,
            rating,
            poster_url,
            backdrop_url,
        },
        clearlogo_url,
        season_posters,
        external_ids: TmdbExternalIds { imdb_id, tvdb_id },
        adult,
        content_rating,
        original_language,
        genres,
        raw_json: payload,
    })
}

type DetailCache = Arc<Mutex<HashMap<(bool, i64), (Instant, TmdbDetail)>>>;

/// TMDB 客户端（支持多域名有序故障转移、单次详情缓存与熔断集成）。
#[derive(Clone)]
pub struct TmdbClient {
    api_bases: Vec<String>,
    image_bases: Vec<String>,
    api_key: Option<String>,
    client: reqwest::Client,
    breaker: Option<Arc<CircuitBreaker>>,
    detail_cache: DetailCache,
}

impl fmt::Debug for TmdbClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("TmdbClient")
            .field("api_base", &self.api_base())
            .field("api_bases", &self.api_bases)
            .field("image_base", &self.image_base())
            .field("image_bases", &self.image_bases)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .finish()
    }
}

impl TmdbClient {
    /// 使用官方默认基地址与中国区备用域名创建 TMDB 客户端。
    ///
    /// 当未传入用户凭据时，自动检查编译期可选环境变量 `FIRA_TMDB_API_KEY`（开源开发构建默认为空）。
    pub fn new(api_key: Option<String>) -> Result<Self> {
        let effective_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty())
            .or_else(|| {
                option_env!("FIRA_TMDB_API_KEY")
                    .map(str::trim)
                    .filter(|k| !k.is_empty())
                    .map(str::to_string)
            });
        let client = reqwest::Client::builder()
            .user_agent(crate::bangumi::BANGUMI_USER_AGENT)
            .timeout(Duration::from_secs(12))
            .connect_timeout(Duration::from_secs(5))
            .pool_max_idle_per_host(6)
            .build()
            .map_err(|e| FiraError::internal(format!("failed to build TMDB HTTP client: {e}")))?;
        Self::with_failover_endpoints(
            vec![
                DEFAULT_TMDB_API_BASE.to_string(),
                FALLBACK_TMDB_API_BASE.to_string(),
            ],
            vec![
                DEFAULT_TMDB_IMAGE_BASE.to_string(),
                FALLBACK_TMDB_IMAGE_BASE.to_string(),
            ],
            effective_key,
            client,
        )
    }

    /// 使用自定义 API 与图片基地址创建 TMDB 客户端（非回环地址自动追加官方备用域名做故障转移）。
    pub fn with_endpoints(
        api_base: impl Into<String>,
        image_base: impl Into<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let api_base_str = api_base.into();
        let image_base_str = image_base.into();
        let api_parsed = url::Url::parse(api_base_str.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TMDB api_base: {e}")))?;
        let img_parsed = url::Url::parse(image_base_str.trim())
            .map_err(|e| FiraError::invalid(format!("invalid TMDB image_base: {e}")))?;

        let mut api_bases = vec![api_base_str.trim().trim_end_matches('/').to_string()];
        if !is_loopback_host(&api_parsed) {
            push_unique(&mut api_bases, DEFAULT_TMDB_API_BASE);
            push_unique(&mut api_bases, FALLBACK_TMDB_API_BASE);
        }

        let mut image_bases = vec![image_base_str.trim().trim_end_matches('/').to_string()];
        if !is_loopback_host(&img_parsed) {
            push_unique(&mut image_bases, DEFAULT_TMDB_IMAGE_BASE);
            push_unique(&mut image_bases, FALLBACK_TMDB_IMAGE_BASE);
        }

        Self::with_failover_endpoints(api_bases, image_bases, api_key, client)
    }

    /// 显式指定有序 API / 图片故障转移域名列表创建客户端。
    pub fn with_failover_endpoints(
        api_bases: Vec<String>,
        image_bases: Vec<String>,
        api_key: Option<String>,
        client: reqwest::Client,
    ) -> Result<Self> {
        let mut cleaned_api = Vec::new();
        for base in api_bases {
            let trimmed = base.trim().trim_end_matches('/');
            if trimmed.is_empty() {
                continue;
            }
            url::Url::parse(trimmed)
                .map_err(|e| FiraError::invalid(format!("invalid TMDB api_base: {e}")))?;
            push_unique(&mut cleaned_api, trimmed);
        }
        if cleaned_api.is_empty() {
            return Err(FiraError::invalid("TMDB api_bases must not be empty"));
        }

        let mut cleaned_img = Vec::new();
        for base in image_bases {
            let trimmed = base.trim().trim_end_matches('/');
            if trimmed.is_empty() {
                continue;
            }
            url::Url::parse(trimmed)
                .map_err(|e| FiraError::invalid(format!("invalid TMDB image_base: {e}")))?;
            push_unique(&mut cleaned_img, trimmed);
        }
        if cleaned_img.is_empty() {
            return Err(FiraError::invalid("TMDB image_bases must not be empty"));
        }

        let cleaned_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());

        Ok(Self {
            api_bases: cleaned_api,
            image_bases: cleaned_img,
            api_key: cleaned_key,
            client,
            breaker: None,
            detail_cache: Arc::new(Mutex::new(HashMap::new())),
        })
    }

    /// 绑定提供方熔断器（在每次故障转移请求前后自动检查与更新状态）。
    pub fn with_circuit_breaker(mut self, breaker: Arc<CircuitBreaker>) -> Self {
        self.breaker = Some(breaker);
        self
    }

    /// 获取内部连接池复用的 `reqwest::Client`。
    pub fn http_client(&self) -> &reqwest::Client {
        &self.client
    }

    /// 是否已配置有效的 TMDB 凭据。
    pub fn is_configured(&self) -> bool {
        self.api_key.is_some()
    }

    /// 当前凭据是否按 v4 Read Access Token（Bearer）模式发送。
    pub fn uses_bearer_auth(&self) -> bool {
        self.api_key.as_deref().is_some_and(is_bearer_token)
    }

    /// 首选 API 基地址。
    pub fn api_base(&self) -> &str {
        self.api_bases
            .first()
            .map(String::as_str)
            .unwrap_or(DEFAULT_TMDB_API_BASE)
    }

    /// 有序 API 故障转移基地址列表。
    pub fn api_bases(&self) -> &[String] {
        &self.api_bases
    }

    /// 首选图片基地址。
    pub fn image_base(&self) -> &str {
        self.image_bases
            .first()
            .map(String::as_str)
            .unwrap_or(DEFAULT_TMDB_IMAGE_BASE)
    }

    /// 有序图片故障转移基地址列表。
    pub fn image_bases(&self) -> &[String] {
        &self.image_bases
    }

    /// 执行带域名故障转移、`429 Retry-After` 退避与熔断器统计的 TMDB API GET 请求。
    async fn send_api_get(
        &self,
        endpoint: &str,
        query_pairs: &[(&str, String)],
        key: &str,
    ) -> Result<reqwest::Response> {
        if let Some(breaker) = &self.breaker {
            if !breaker.allow_request() {
                return Err(FiraError::new(
                    ErrorCode::Network,
                    "TMDB circuit breaker is open",
                ));
            }
        }

        let mut last_err: Option<FiraError> = None;
        for (idx, base) in self.api_bases.iter().enumerate() {
            let mut url = url::Url::parse(&format!("{base}{endpoint}"))
                .map_err(|e| FiraError::invalid(format!("invalid TMDB URL: {e}")))?;
            {
                let mut pairs = url.query_pairs_mut();
                for (k, v) in query_pairs {
                    pairs.append_pair(k, v);
                }
                if !is_bearer_token(key) {
                    pairs.append_pair("api_key", key);
                }
            }

            let mut attempts = 0u8;
            loop {
                attempts += 1;
                let mut req = self.client.get(url.clone());
                if is_bearer_token(key) {
                    req = req.bearer_auth(key);
                }
                match req.send().await {
                    Ok(resp) => {
                        let status = resp.status();
                        let code = status.as_u16();
                        if code == 429 && attempts == 1 {
                            let wait_secs =
                                parse_retry_after_secs(resp.headers()).min(MAX_RETRY_AFTER_SECS);
                            if wait_secs > 0 {
                                tokio::time::sleep(Duration::from_secs(wait_secs)).await;
                            }
                            continue;
                        }
                        if matches!(code, 502..=504) && idx + 1 < self.api_bases.len() {
                            last_err = Some(FiraError::new(
                                ErrorCode::Network,
                                format!("TMDB request failed with HTTP {code}"),
                            ));
                            break;
                        }
                        if let Some(breaker) = &self.breaker {
                            if status.is_success() || code == 404 {
                                breaker.record_success();
                            } else if matches!(code, 429 | 500..=599) {
                                breaker.record_failure();
                            }
                        }
                        return Ok(resp);
                    }
                    Err(e) => {
                        last_err = Some(FiraError::new(
                            ErrorCode::Network,
                            format!("TMDB request failed: {}", e.without_url()),
                        ));
                        // 网络连接/超时错误立即尝试下一个备用域名
                        break;
                    }
                }
            }
        }

        if let Some(breaker) = &self.breaker {
            breaker.record_failure();
        }
        Err(last_err.unwrap_or_else(|| FiraError::new(ErrorCode::Network, "TMDB request failed")))
    }

    /// 检索电影或剧集元数据（严格默认 `include_adult=false`）。
    pub async fn search(
        &self,
        kind: MediaKind,
        query: &str,
        year: Option<i32>,
    ) -> Result<Vec<EnrichMatch>> {
        self.search_with_options(kind, query, year, false).await
    }

    /// 检索电影或剧集元数据（显式控制 `include_adult`；仅当官方 NSFW 插件与 TMDB R18 开关同时启用时才可传 `true`）。
    pub async fn search_with_options(
        &self,
        kind: MediaKind,
        query: &str,
        year: Option<i32>,
        include_adult: bool,
    ) -> Result<Vec<EnrichMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };

        let trimmed = query.trim();
        if trimmed.is_empty() {
            return Ok(Vec::new());
        }

        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let endpoint = if is_tv { "/search/tv" } else { "/search/movie" };
        let mut params = vec![
            ("query", trimmed.to_string()),
            ("language", "zh-CN".to_string()),
            (
                "include_adult",
                if include_adult { "true" } else { "false" }.to_string(),
            ),
        ];
        if let Some(y) = year {
            let param = if is_tv { "first_air_date_year" } else { "year" };
            params.push((param, y.to_string()));
        }

        let resp = self.send_api_get(endpoint, &params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB search failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB search response: {}", e.without_url()),
            )
        })?;

        let mut out = Vec::with_capacity(payload.results.len());
        for item in payload.results {
            if let Some(m) = self.item_to_match(item, is_tv) {
                out.push(m);
            }
        }
        Ok(out)
    }

    /// 单次 HTTP 往返获取电影/剧集完整详情（含 `credits,images,external_ids,release_dates,content_ratings`），
    /// 并按槽位执行语言 + 宽高比 + 贝叶斯投票加权选图。
    pub async fn fetch_detail(&self, kind: MediaKind, tmdb_id: i64) -> Result<Option<TmdbDetail>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        if tmdb_id <= 0 {
            return Ok(None);
        }
        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        if let Ok(mut guard) = self.detail_cache.lock() {
            if let Some((fetched_at, cached)) = guard.get(&(is_tv, tmdb_id)) {
                if fetched_at.elapsed() < DETAIL_CACHE_TTL {
                    return Ok(Some(cached.clone()));
                }
                guard.remove(&(is_tv, tmdb_id));
            }
        }
        let endpoint = if is_tv {
            format!("/tv/{tmdb_id}")
        } else {
            format!("/movie/{tmdb_id}")
        };
        let params = vec![
            ("language", "zh-CN".to_string()),
            (
                "append_to_response",
                "credits,images,external_ids,release_dates,content_ratings".to_string(),
            ),
            (
                "include_image_language",
                "zh,zh-CN,zh-HK,zh-TW,en,null".to_string(),
            ),
        ];

        let resp = self.send_api_get(&endpoint, &params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(None);
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB detail failed with HTTP {}", status.as_u16()),
            ));
        }
        let payload: serde_json::Value = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB detail response: {}", e.without_url()),
            )
        })?;
        let parsed = parse_tmdb_detail_response(payload, is_tv, self.image_base());
        if let Some(ref detail) = parsed {
            if let Ok(mut guard) = self.detail_cache.lock() {
                if guard.len() >= DETAIL_CACHE_MAX_ENTRIES {
                    let now = Instant::now();
                    guard.retain(|_, (ts, _)| now.duration_since(*ts) < DETAIL_CACHE_TTL);
                    if guard.len() >= DETAIL_CACHE_MAX_ENTRIES {
                        guard.clear();
                    }
                }
                guard.insert((is_tv, tmdb_id), (Instant::now(), detail.clone()));
            }
        }
        Ok(parsed)
    }

    /// 按 TMDB 数字 ID 直接获取单部电影或剧集元数据（底层走单次 `fetch_detail` 并自动择优海报/无字剧照）。
    pub async fn fetch_by_id(&self, kind: MediaKind, tmdb_id: i64) -> Result<Option<EnrichMatch>> {
        Ok(self.fetch_detail(kind, tmdb_id).await?.map(|d| d.base))
    }

    /// 通过 TMDB `/find/{imdb_id}?external_source=imdb_id` 按 IMDb ID 反查元数据。
    pub async fn find_by_imdb_id(
        &self,
        kind: MediaKind,
        imdb_id: &str,
    ) -> Result<Option<EnrichMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(None);
        };
        let cleaned = imdb_id.trim();
        if cleaned.is_empty() {
            return Ok(None);
        }
        let is_tv = matches!(
            kind,
            MediaKind::Series | MediaKind::Season | MediaKind::Episode
        );
        let endpoint = format!("/find/{cleaned}");
        let params = vec![
            ("external_source", "imdb_id".to_string()),
            ("language", "zh-CN".to_string()),
        ];

        let resp = self.send_api_get(&endpoint, &params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(None);
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                500..=599 => ErrorCode::Network,
                _ => ErrorCode::Internal,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB find failed with HTTP {}", status.as_u16()),
            ));
        }
        let payload: TmdbFindResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB find response: {}", e.without_url()),
            )
        })?;
        if is_tv {
            if let Some(item) = payload.tv_results.into_iter().next() {
                return Ok(self.item_to_match(item, true));
            }
            if let Some(item) = payload.movie_results.into_iter().next() {
                return Ok(self.item_to_match(item, false));
            }
        } else {
            if let Some(item) = payload.movie_results.into_iter().next() {
                return Ok(self.item_to_match(item, false));
            }
            if let Some(item) = payload.tv_results.into_iter().next() {
                return Ok(self.item_to_match(item, true));
            }
        }
        Ok(None)
    }

    fn item_to_match(&self, item: TmdbResultItem, is_tv: bool) -> Option<EnrichMatch> {
        let title = if is_tv {
            item.name.or(item.title)
        } else {
            item.title.or(item.name)
        };
        let title = title
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())?;

        let original_title = if is_tv {
            item.original_name.or(item.original_title)
        } else {
            item.original_title.or(item.original_name)
        }
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());

        let date_str = if is_tv {
            item.first_air_date.or(item.release_date)
        } else {
            item.release_date.or(item.first_air_date)
        };
        let parsed_year = date_str.as_deref().and_then(parse_year_prefix);

        let overview = item
            .overview
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());

        let rating = item
            .vote_average
            .filter(|v| v.is_finite() && *v > 0.0)
            .map(|v| (v as f32).clamp(0.0, 10.0));

        let poster_url = item
            .poster_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
            .map(|p| format!("{}/w500{}", self.image_base(), ensure_leading_slash(p)));

        let backdrop_url = item
            .backdrop_path
            .as_deref()
            .map(str::trim)
            .filter(|p| !p.is_empty())
            .map(|p| format!("{}/w1280{}", self.image_base(), ensure_leading_slash(p)));

        Some(EnrichMatch {
            provider: "tmdb".to_string(),
            provider_id: item.id.to_string(),
            title,
            original_title,
            year: parsed_year,
            overview,
            rating,
            poster_url,
            backdrop_url,
        })
    }

    /// 拉取指定 TMDB 剧集某一季的全部单集元数据（中文标题、分集剧情简介、剧照与评分）。
    pub async fn fetch_season_episodes(
        &self,
        tv_id: i64,
        season_no: u32,
    ) -> Result<Vec<crate::EpisodeMatch>> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(Vec::new());
        };
        if tv_id <= 0 {
            return Ok(Vec::new());
        }
        let endpoint = format!("/tv/{tv_id}/season/{season_no}");
        let params = vec![("language", "zh-CN".to_string())];
        let resp = self.send_api_get(&endpoint, &params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("TMDB season failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSeasonResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB season response: {}", e.without_url()),
            )
        })?;

        let mut out = Vec::with_capacity(payload.episodes.len());
        for ep in payload.episodes {
            if ep.episode_number == 0 {
                continue;
            }
            let title = ep
                .name
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let overview = ep
                .overview
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(ToString::to_string);
            let still_url = ep
                .still_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w780{}", self.image_base(), ensure_leading_slash(p)));
            let rating = ep
                .vote_average
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));
            let duration_ms = ep.runtime.filter(|&m| m > 0).map(|m| m * 60_000);

            out.push(crate::EpisodeMatch {
                season_no: ep.season_number.unwrap_or(season_no),
                episode_no: ep.episode_number,
                title,
                original_title: None,
                overview,
                still_url,
                rating,
                duration_ms,
            });
        }
        Ok(out)
    }

    /// 拉取 TMDB 热门电影/剧集（`/trending/{media_type}/{time_window}`，严格 `include_adult=false`）。
    pub async fn trending(
        &self,
        media_type: &str,
        time_window: &str,
        page: u32,
        language: Option<&str>,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        let norm_media = match media_type.trim().to_ascii_lowercase().as_str() {
            "movie" => "movie",
            "tv" | "series" => "tv",
            _ => "all",
        };
        let norm_window = match time_window.trim().to_ascii_lowercase().as_str() {
            "day" => "day",
            _ => "week",
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");
        let safe_page = page.clamp(1, 50);
        let endpoint = format!("/trending/{norm_media}/{norm_window}");
        let params = vec![
            ("language", lang.to_string()),
            ("include_adult", "false".to_string()),
            ("page", safe_page.to_string()),
        ];
        self.fetch_discover_list(&endpoint, &params, key, norm_media)
            .await
    }

    /// 拉取 TMDB 即将上映电影（`/movie/upcoming`，严格 `include_adult=false`）。
    pub async fn upcoming_movies(
        &self,
        page: u32,
        language: Option<&str>,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");
        let safe_page = page.clamp(1, 50);
        let params = vec![
            ("language", lang.to_string()),
            ("include_adult", "false".to_string()),
            ("page", safe_page.to_string()),
        ];
        self.fetch_discover_list("/movie/upcoming", &params, key, "movie")
            .await
    }

    /// 拉取指定影片/剧集的官方预告片列表（`/{movie|tv}/{id}/videos`）。
    pub async fn videos(
        &self,
        media_type: &str,
        tmdb_id: i64,
        language: Option<&str>,
    ) -> Result<Vec<TmdbVideoItem>> {
        let Some(key) = self.api_key.as_deref() else {
            return Err(FiraError::new(
                ErrorCode::Auth,
                "TMDB API key is not configured",
            ));
        };
        if tmdb_id <= 0 {
            return Ok(Vec::new());
        }
        let segment = match media_type.trim().to_ascii_lowercase().as_str() {
            "tv" | "series" => "tv",
            _ => "movie",
        };
        let lang = language
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or("en-US");
        let endpoint = format!("/{segment}/{tmdb_id}/videos");
        let params = vec![("language", lang.to_string())];

        let resp = self.send_api_get(&endpoint, &params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB videos failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbVideosResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!("failed to parse TMDB videos response: {}", e.without_url()),
            )
        })?;

        let mut out: Vec<TmdbVideoItem> = payload
            .results
            .into_iter()
            .filter_map(|v| {
                let key_str = v.key.trim().to_string();
                let name = v.name.trim().to_string();
                if key_str.is_empty() || name.is_empty() {
                    return None;
                }
                let site = v.site.trim().to_string();
                let canonical_url = match site.to_ascii_lowercase().as_str() {
                    "youtube" => Some(format!("https://www.youtube.com/watch?v={key_str}")),
                    "vimeo" => Some(format!("https://vimeo.com/{key_str}")),
                    _ => None,
                };
                Some(TmdbVideoItem {
                    id: v.id,
                    key: key_str,
                    name,
                    site,
                    video_type: v.video_type,
                    official: v.official,
                    published_at: v.published_at,
                    url: canonical_url,
                })
            })
            .collect();

        out.sort_by_key(|v| {
            let type_rank = match v.video_type.to_ascii_lowercase().as_str() {
                "trailer" => 0,
                "teaser" => 1,
                "clip" => 2,
                _ => 3,
            };
            (!v.official, type_rank)
        });
        Ok(out)
    }

    async fn fetch_discover_list(
        &self,
        endpoint: &str,
        params: &[(&str, String)],
        key: &str,
        fallback_media_type: &str,
    ) -> Result<Vec<TmdbDiscoverItem>> {
        let resp = self.send_api_get(endpoint, params, key).await?;
        let status = resp.status();
        if status.as_u16() == 404 {
            return Ok(Vec::new());
        }
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 | 503 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("TMDB discover failed with HTTP {}", status.as_u16()),
            ));
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse TMDB discover response: {}",
                    e.without_url()
                ),
            )
        })?;

        let mut out = Vec::with_capacity(payload.results.len());
        for item in payload.results {
            if item.adult == Some(true) {
                continue;
            }
            let item_media = item
                .media_type
                .as_deref()
                .map(|m| m.trim().to_ascii_lowercase())
                .filter(|m| matches!(m.as_str(), "movie" | "tv"))
                .unwrap_or_else(|| {
                    if fallback_media_type == "tv" || (item.name.is_some() && item.title.is_none())
                    {
                        "tv".to_string()
                    } else {
                        "movie".to_string()
                    }
                });
            let is_tv = item_media == "tv";
            let title = if is_tv {
                item.name.or(item.title)
            } else {
                item.title.or(item.name)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let Some(title) = title else {
                continue;
            };
            let original_title = if is_tv {
                item.original_name.or(item.original_title)
            } else {
                item.original_title.or(item.original_name)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let release_date = if is_tv {
                item.first_air_date.or(item.release_date)
            } else {
                item.release_date.or(item.first_air_date)
            }
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
            let year = release_date.as_deref().and_then(parse_year_prefix);
            let overview = item
                .overview
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let rating = item
                .vote_average
                .filter(|v| v.is_finite() && *v > 0.0)
                .map(|v| (v as f32).clamp(0.0, 10.0));
            let poster_url = item
                .poster_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w500{}", self.image_base(), ensure_leading_slash(p)));
            let backdrop_url = item
                .backdrop_path
                .as_deref()
                .map(str::trim)
                .filter(|p| !p.is_empty())
                .map(|p| format!("{}/w780{}", self.image_base(), ensure_leading_slash(p)));

            out.push(TmdbDiscoverItem {
                tmdb_id: item.id,
                media_type: item_media,
                title,
                original_title,
                year,
                release_date,
                overview,
                rating,
                poster_url,
                backdrop_url,
                genre_ids: item.genre_ids,
            });
        }
        Ok(out)
    }

    /// 诊断当前 TMDB API Key / Bearer Token 是否已开启成人内容可见性（`include_adult=true`）。
    pub async fn test_r18_visibility(&self) -> Result<TmdbR18ProbeResult> {
        let Some(key) = self.api_key.as_deref() else {
            return Ok(TmdbR18ProbeResult {
                ok: false,
                adult_results_visible: false,
                result_count: 0,
                message: "TMDB API key is not configured".to_string(),
            });
        };

        let params = vec![
            ("query", "adult".to_string()),
            ("language", "en-US".to_string()),
            ("include_adult", "true".to_string()),
            ("page", "1".to_string()),
        ];

        let resp = self.send_api_get("/search/movie", &params, key).await?;
        let status = resp.status();
        if !status.is_success() {
            return Ok(TmdbR18ProbeResult {
                ok: false,
                adult_results_visible: false,
                result_count: 0,
                message: format!("TMDB returned HTTP {}", status.as_u16()),
            });
        }

        let payload: TmdbSearchResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to parse TMDB R18 probe response: {}",
                    e.without_url()
                ),
            )
        })?;
        let result_count = payload.results.len();
        let adult_results_visible = payload.results.iter().any(|item| item.adult == Some(true));
        let message = if adult_results_visible {
            format!("TMDB R18 visibility confirmed ({result_count} results)")
        } else {
            format!(
                "TMDB API reachable ({result_count} results), but no adult-flagged entries were returned; check TMDB account adult content preference"
            )
        };
        Ok(TmdbR18ProbeResult {
            ok: true,
            adult_results_visible,
            result_count,
            message,
        })
    }

    /// 通过内置 HTTP 客户端拉取图片字节；若 URL 匹配任一已配置 TMDB 图片域名，自动按顺序故障转移。
    pub async fn fetch_image_bytes(&self, url: &str) -> Result<Vec<u8>> {
        let trimmed = url.trim();
        let candidate_urls = self.expand_image_failover_urls(trimmed);
        let mut last_err: Option<FiraError> = None;

        for (idx, candidate) in candidate_urls.iter().enumerate() {
            let parsed = url::Url::parse(candidate)
                .map_err(|e| FiraError::invalid(format!("invalid TMDB image URL: {e}")))?;
            match self.client.get(parsed).send().await {
                Ok(resp) => {
                    let status = resp.status();
                    if status.is_success() {
                        let bytes = resp.bytes().await.map_err(|e| {
                            FiraError::new(
                                ErrorCode::Network,
                                format!("TMDB image body read failed: {}", e.without_url()),
                            )
                        })?;
                        return Ok(bytes.to_vec());
                    }
                    let code = match status.as_u16() {
                        404 => ErrorCode::NotFound,
                        429 | 503 => ErrorCode::RateLimited,
                        _ => ErrorCode::Network,
                    };
                    last_err = Some(FiraError::new(
                        code,
                        format!("TMDB image fetch returned HTTP {}", status.as_u16()),
                    ));
                    if matches!(status.as_u16(), 401 | 403 | 404) || idx + 1 >= candidate_urls.len()
                    {
                        break;
                    }
                }
                Err(e) => {
                    last_err = Some(FiraError::new(
                        ErrorCode::Network,
                        format!("TMDB image fetch failed: {}", e.without_url()),
                    ));
                }
            }
        }
        Err(last_err
            .unwrap_or_else(|| FiraError::new(ErrorCode::Network, "TMDB image fetch failed")))
    }

    fn expand_image_failover_urls(&self, url: &str) -> Vec<String> {
        for base in &self.image_bases {
            if let Some(suffix) = url.strip_prefix(base.as_str()) {
                let mut urls = Vec::with_capacity(self.image_bases.len());
                push_unique(&mut urls, url);
                for alt in &self.image_bases {
                    let candidate = format!("{alt}{suffix}");
                    push_unique(&mut urls, &candidate);
                }
                return urls;
            }
        }
        vec![url.to_string()]
    }
}

fn push_unique(list: &mut Vec<String>, item: &str) {
    if !list.iter().any(|existing| existing == item) {
        list.push(item.to_string());
    }
}

fn is_loopback_host(url: &url::Url) -> bool {
    matches!(
        url.host_str(),
        Some("127.0.0.1") | Some("localhost") | Some("::1") | Some("[::1]")
    )
}

fn parse_retry_after_secs(headers: &reqwest::header::HeaderMap) -> u64 {
    headers
        .get(reqwest::header::RETRY_AFTER)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.trim().parse::<u64>().ok())
        .unwrap_or(1)
}

fn is_bearer_token(key: &str) -> bool {
    key.starts_with("eyJ") || key.len() > 64
}

fn ensure_leading_slash(path: &str) -> String {
    if path.starts_with('/') {
        path.to_string()
    } else {
        format!("/{path}")
    }
}

pub(crate) fn parse_year_prefix(date: &str) -> Option<i32> {
    let trimmed = date.trim();
    if trimmed.len() < 4 {
        return None;
    }
    let prefix = trimmed.get(0..4)?;
    prefix
        .parse::<i32>()
        .ok()
        .filter(|y| (1880..=2100).contains(y))
}

#[derive(Debug, Deserialize)]
struct TmdbSeasonResponse {
    #[serde(default)]
    episodes: Vec<TmdbEpisodeItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbEpisodeItem {
    season_number: Option<u32>,
    episode_number: u32,
    name: Option<String>,
    overview: Option<String>,
    still_path: Option<String>,
    vote_average: Option<f64>,
    runtime: Option<u64>,
}

#[derive(Debug, Deserialize)]
struct TmdbSearchResponse {
    #[serde(default)]
    results: Vec<TmdbResultItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbFindResponse {
    #[serde(default)]
    movie_results: Vec<TmdbResultItem>,
    #[serde(default)]
    tv_results: Vec<TmdbResultItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbVideosResponse {
    #[serde(default)]
    results: Vec<TmdbRawVideoItem>,
}

#[derive(Debug, Deserialize)]
struct TmdbRawVideoItem {
    #[serde(default)]
    id: String,
    #[serde(default)]
    key: String,
    #[serde(default)]
    name: String,
    #[serde(default)]
    site: String,
    #[serde(default, rename = "type")]
    video_type: String,
    #[serde(default)]
    official: bool,
    #[serde(default)]
    published_at: Option<String>,
}

#[derive(Debug, Deserialize)]
struct TmdbResultItem {
    id: i64,
    #[serde(default)]
    media_type: Option<String>,
    title: Option<String>,
    original_title: Option<String>,
    name: Option<String>,
    original_name: Option<String>,
    release_date: Option<String>,
    first_air_date: Option<String>,
    overview: Option<String>,
    vote_average: Option<f64>,
    poster_path: Option<String>,
    backdrop_path: Option<String>,
    #[serde(default)]
    genre_ids: Vec<i32>,
    #[serde(default)]
    adult: Option<bool>,
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::{http::StatusCode, routing::get, Json, Router};
    use serde_json::json;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn bayesian_score_penalizes_single_perfect_vote() {
        let one_vote_ten = bayesian_image_score(10.0, 1);
        let fifty_votes_eight = bayesian_image_score(8.0, 50);
        assert!(
            fifty_votes_eight > one_vote_ten,
            "8.0/50 ({fifty_votes_eight:.2}) must beat 10.0/1 ({one_vote_ten:.2})"
        );
    }

    #[test]
    fn slot_ranking_picks_zh_poster_textless_backdrop_and_png_logo() {
        let posters = vec![
            TmdbImageCandidate {
                file_path: "/en_hi.jpg".into(),
                iso_639_1: Some("en".into()),
                aspect_ratio: 0.667,
                width: 1000,
                height: 1500,
                vote_average: 9.0,
                vote_count: 100,
                ..Default::default()
            },
            TmdbImageCandidate {
                file_path: "/zh_cn.jpg".into(),
                iso_639_1: Some("zh".into()),
                iso_3166_1: Some("CN".into()),
                aspect_ratio: 0.667,
                width: 1000,
                height: 1500,
                vote_average: 7.5,
                vote_count: 20,
            },
            TmdbImageCandidate {
                file_path: "/zh_cn_bad_aspect.jpg".into(),
                iso_639_1: Some("zh".into()),
                iso_3166_1: Some("CN".into()),
                aspect_ratio: 1.77,
                width: 1920,
                height: 1080,
                vote_average: 10.0,
                vote_count: 999,
            },
        ];
        let (poster, size) = select_best_poster(&posters, Some("en")).unwrap();
        assert_eq!(poster.file_path, "/zh_cn.jpg");
        assert_eq!(size, "w780");

        let backdrops = vec![
            TmdbImageCandidate {
                file_path: "/zh_text.jpg".into(),
                iso_639_1: Some("zh".into()),
                iso_3166_1: Some("CN".into()),
                aspect_ratio: 1.778,
                width: 1920,
                height: 1080,
                vote_average: 9.0,
                vote_count: 50,
            },
            TmdbImageCandidate {
                file_path: "/textless.jpg".into(),
                iso_639_1: None,
                aspect_ratio: 1.778,
                width: 1920,
                height: 1080,
                vote_average: 7.2,
                vote_count: 15,
                ..Default::default()
            },
        ];
        let bd = select_best_backdrop(&backdrops, Some("en")).unwrap();
        assert_eq!(bd.file_path, "/textless.jpg");

        let logos = vec![
            TmdbImageCandidate {
                file_path: "/zh_logo.svg".into(),
                iso_639_1: Some("zh".into()),
                iso_3166_1: Some("CN".into()),
                vote_average: 9.0,
                vote_count: 50,
                ..Default::default()
            },
            TmdbImageCandidate {
                file_path: "/zh_logo.png".into(),
                iso_639_1: Some("zh".into()),
                iso_3166_1: Some("CN".into()),
                width: 800,
                height: 300,
                vote_average: 8.0,
                vote_count: 10,
                ..Default::default()
            },
        ];
        assert_eq!(
            select_best_clearlogo(&logos, Some("en")).unwrap().file_path,
            "/zh_logo.png"
        );
    }

    #[test]
    fn parses_single_call_movie_and_tv_detail_with_certifications_and_external_ids() {
        let movie_json = json!({
            "id": 27205,
            "title": "盗梦空间",
            "original_title": "Inception",
            "original_language": "en",
            "release_date": "2010-07-16",
            "adult": false,
            "vote_average": 8.4,
            "genres": [{ "id": 28, "name": "动作" }],
            "external_ids": { "imdb_id": "tt1375666" },
            "release_dates": {
                "results": [
                    { "iso_3166_1": "GB", "release_dates": [{ "type": 3, "certification": "12A" }] },
                    { "iso_3166_1": "US", "release_dates": [{ "type": 3, "certification": "PG-13" }] }
                ]
            },
            "images": {
                "posters": [
                    { "file_path": "/p_zh.jpg", "iso_639_1": "zh", "iso_3166_1": "CN", "aspect_ratio": 0.667, "width": 1000, "height": 1500, "vote_average": 8.5, "vote_count": 30 }
                ],
                "backdrops": [
                    { "file_path": "/b_none.jpg", "iso_639_1": null, "aspect_ratio": 1.778, "width": 1920, "height": 1080, "vote_average": 8.0, "vote_count": 20 }
                ],
                "logos": [
                    { "file_path": "/logo_zh.png", "iso_639_1": "zh", "iso_3166_1": "CN", "width": 600, "height": 200, "vote_average": 8.0, "vote_count": 10 }
                ]
            }
        });
        let detail =
            parse_tmdb_detail_response(movie_json, false, "https://img.example/t/p").unwrap();
        assert_eq!(detail.content_rating.as_deref(), Some("PG-13"));
        assert!(!detail.adult);
        assert_eq!(detail.external_ids.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(
            detail.clearlogo_url.as_deref(),
            Some("https://img.example/t/p/w500/logo_zh.png")
        );
        assert_eq!(
            detail.base.poster_url.as_deref(),
            Some("https://img.example/t/p/w780/p_zh.jpg")
        );
        assert_eq!(
            detail.base.backdrop_url.as_deref(),
            Some("https://img.example/t/p/w1280/b_none.jpg")
        );

        let tv_json = json!({
            "id": 1396,
            "name": "绝命毒师",
            "adult": false,
            "external_ids": { "imdb_id": "tt0903747", "tvdb_id": 81189 },
            "content_ratings": {
                "results": [{ "iso_3166_1": "US", "rating": "TV-MA" }]
            },
            "seasons": [
                { "season_number": 1, "poster_path": "/s1.jpg" },
                { "season_number": 2, "poster_path": "/s2.jpg" }
            ]
        });
        let tv_detail =
            parse_tmdb_detail_response(tv_json, true, "https://img.example/t/p").unwrap();
        assert_eq!(tv_detail.content_rating.as_deref(), Some("TV-MA"));
        assert_eq!(tv_detail.external_ids.tvdb_id, Some(81189));
        assert_eq!(
            tv_detail.season_posters.get(&1).map(String::as_str),
            Some("https://img.example/t/p/w500/s1.jpg")
        );
    }

    #[tokio::test]
    async fn api_failover_switches_to_secondary_domain_and_respects_retry_after() {
        let primary_hits = Arc::new(AtomicUsize::new(0));
        let p_clone = Arc::clone(&primary_hits);

        let primary = Router::new().route(
            "/3/movie/27205",
            get(move || {
                let h = Arc::clone(&p_clone);
                async move {
                    h.fetch_add(1, Ordering::SeqCst);
                    StatusCode::BAD_GATEWAY
                }
            }),
        );
        let fallback_hits = Arc::new(AtomicUsize::new(0));
        let f_clone = Arc::clone(&fallback_hits);
        let fallback = Router::new().route(
            "/3/movie/27205",
            get(move || {
                let h = Arc::clone(&f_clone);
                async move {
                    let n = h.fetch_add(1, Ordering::SeqCst);
                    if n == 0 {
                        (
                            StatusCode::TOO_MANY_REQUESTS,
                            [(reqwest::header::RETRY_AFTER, "0")],
                            Json(json!({})),
                        )
                    } else {
                        (
                            StatusCode::OK,
                            [(reqwest::header::RETRY_AFTER, "0")],
                            Json(json!({ "id": 27205, "title": "盗梦空间", "adult": false })),
                        )
                    }
                }
            }),
        );

        let l1 = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let l2 = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let a1 = l1.local_addr().unwrap();
        let a2 = l2.local_addr().unwrap();
        let s1 = tokio::spawn(async move { axum::serve(l1, primary).await.unwrap() });
        let s2 = tokio::spawn(async move { axum::serve(l2, fallback).await.unwrap() });

        let client = TmdbClient::with_failover_endpoints(
            vec![format!("http://{a1}/3"), format!("http://{a2}/3")],
            vec![
                "https://image.tmdb.org/t/p".into(),
                "https://media.themoviedb.org/t/p".into(),
            ],
            Some("test-v3-key".into()),
            reqwest::Client::new(),
        )
        .unwrap();

        let detail = client
            .fetch_detail(MediaKind::Movie, 27205)
            .await
            .unwrap()
            .unwrap();
        assert_eq!(detail.base.title, "盗梦空间");
        assert_eq!(primary_hits.load(Ordering::SeqCst), 1);
        assert_eq!(fallback_hits.load(Ordering::SeqCst), 2);

        s1.abort();
        s2.abort();
    }
}
