// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Online subtitle search/download, bilingual AI translation, and danmaku FRB APIs.

use crate::state;
use fira_types::*;
use flutter_rust_bridge::frb;

/// 在线字幕检索候选 DTO（ENR-05）。
#[derive(Debug, Clone)]
pub struct OnlineSubtitleResultDto {
    pub provider: String,
    pub id: String,
    pub file_id: String,
    pub file_name: String,
    pub language: String,
    pub format: String,
    pub rating: Option<f32>,
    pub download_count: u64,
    pub hearing_impaired: bool,
    pub release: Option<String>,
    pub fps: Option<f32>,
    pub moviehash_match: bool,
    pub from_trusted: bool,
}


/// 在线字幕下载结果 DTO（ENR-05）。
#[derive(Debug, Clone)]
pub struct OnlineSubtitleDownloadDto {
    pub provider: String,
    pub file_id: String,
    pub file_name: String,
    pub format: String,
    pub content_utf8: String,
    pub remaining_downloads: Option<u64>,
    pub saved_path: Option<String>,
}


/// AI 双语字幕翻译请求 DTO（ENR-06）。
#[derive(Debug, Clone)]
pub struct BilingualTranslationRequestDto {
    pub source_content: String,
    pub format_hint: Option<String>,
    pub focus_time_ms: u64,
    /// `"bilingual_translated_top"` | `"bilingual_original_top"` | `"translated_only"`。
    pub mode: String,
    pub secondary_style_tag: Option<String>,
    pub base_url: String,
    pub api_key: Option<String>,
    pub model: String,
    pub target_lang: String,
    pub batch_size: Option<u32>,
    pub concurrency: Option<u32>,
}


/// AI 双语字幕翻译结果 DTO（ENR-06）。
#[derive(Debug, Clone)]
pub struct BilingualTranslationResultDto {
    pub content: String,
    pub format: String,
    pub source_hash: String,
    pub target_lang: String,
    pub provider: String,
    pub from_cache: bool,
}


/// 单条弹幕 DTO（ENR-07）。
#[derive(Debug, Clone)]
pub struct DanmakuCommentDto {
    pub time_sec: f64,
    /// `"scroll"` | `"top"` | `"bottom"`。
    pub mode: String,
    pub color_rgb: u32,
    pub text: String,
    pub source: String,
}


/// 弹幕拉取结果 DTO（ENR-07）。
#[derive(Debug, Clone)]
pub struct DanmakuFetchResultDto {
    pub comments: Vec<DanmakuCommentDto>,
    pub source: String,
    pub matched_episode_id: Option<u64>,
    pub shift_sec: f64,
}


/// 写入或清除 OpenSubtitles API Key（存入系统钥匙串，ENR-05）。
#[frb]
pub fn set_opensubtitles_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_opensubtitles_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}


/// 写入或清除弹弹play 开放平台凭据（存入系统钥匙串，ENR-07）。
#[frb]
pub fn set_dandanplay_credentials(
    app_id: Option<String>,
    app_secret: Option<String>,
) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_dandanplay_credentials(app_id.as_deref(), app_secret.as_deref())
        .map_err(|e| e.to_string())
}


/// 写入或清除 AI 双语字幕翻译 API Key（存入系统钥匙串，ENR-06）。
#[frb]
pub fn set_ai_translator_api_key(api_key: Option<String>) -> std::result::Result<(), String> {
    let s = state().map_err(|e| e.to_string())?;
    s.core
        .set_ai_translator_api_key(api_key.as_deref())
        .map_err(|e| e.to_string())
}


/// 在线搜索字幕（支持 OpenSubtitles 64 位头尾哈希匹配与片名/季集检索，ENR-05）。
#[frb]
pub fn search_online_subtitles(
    item_id: Option<i64>,
    title: Option<String>,
    imdb_id: Option<String>,
    tmdb_id: Option<u64>,
    season: Option<u32>,
    episode: Option<u32>,
    languages: Vec<String>,
) -> std::result::Result<Vec<OnlineSubtitleResultDto>, String> {
    let s = state().map_err(|e| e.to_string())?;
    let mut query = fira_enrich::SubtitleSearchQuery::new();
    if let Some(t) = title {
        query = query.with_title(t);
    }
    if let Some(imdb) = imdb_id {
        query = query.with_imdb_id(imdb);
    }
    if let Some(tmdb) = tmdb_id {
        query = query.with_tmdb_id(tmdb);
    }
    query.season = season;
    query.episode = episode;
    if !languages.is_empty() {
        query = query.with_languages(languages);
    }
    let results = s
        .runtime
        .block_on(
            s.core
                .search_online_subtitles(item_id.map(MediaItemId), query),
        )
        .map_err(|e| e.to_string())?;
    Ok(results.into_iter().map(to_online_subtitle_dto).collect())
}


/// 下载在线字幕候选，可选保存到视频同目录侧车或应用本地字幕缓存（ENR-05）。
#[frb]
pub fn download_online_subtitle(
    subtitle: OnlineSubtitleResultDto,
    save_next_to_item_id: Option<i64>,
) -> std::result::Result<OnlineSubtitleDownloadDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let input = from_online_subtitle_dto(subtitle);
    let downloaded = s
        .runtime
        .block_on(
            s.core
                .download_online_subtitle(&input, save_next_to_item_id.map(MediaItemId)),
        )
        .map_err(|e| e.to_string())?;
    Ok(OnlineSubtitleDownloadDto {
        provider: downloaded.subtitle.provider.clone(),
        file_id: downloaded.subtitle.file_id.clone(),
        file_name: downloaded.subtitle.file_name.clone(),
        format: downloaded.subtitle.format.clone(),
        content_utf8: downloaded.subtitle.to_utf8_lossy(),
        remaining_downloads: downloaded.subtitle.remaining_downloads,
        saved_path: downloaded.saved_path,
    })
}


/// AI 双语字幕翻译（优先命中 SQLite 翻译缓存，ENR-06）。
#[frb]
pub fn translate_subtitle_bilingual(
    req: BilingualTranslationRequestDto,
) -> std::result::Result<BilingualTranslationResultDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let mut cfg =
        fira_enrich::SubtitleTranslatorConfig::new(req.base_url, req.model, req.target_lang)
            .with_api_key(req.api_key);
    if let Some(batch) = req.batch_size {
        cfg = cfg.with_batching(batch as usize, req.concurrency.unwrap_or(3) as usize);
    } else if let Some(conc) = req.concurrency {
        let default_batch = cfg.batch_size;
        cfg = cfg.with_batching(default_batch, conc as usize);
    }
    let core_req = fira_core::BilingualTranslationRequest {
        source_content: req.source_content,
        format_hint: req.format_hint.as_deref().and_then(parse_subtitle_format),
        focus_time_ms: req.focus_time_ms,
        mode: parse_bilingual_mode(&req.mode),
        ass_options: fira_enrich::AssBilingualOptions {
            secondary_style_tag: req.secondary_style_tag,
        },
        translator_config: cfg,
    };
    let outcome = s
        .runtime
        .block_on(s.core.translate_subtitle_bilingual(core_req))
        .map_err(|e| e.to_string())?;
    Ok(BilingualTranslationResultDto {
        content: outcome.content,
        format: outcome.format.extension().to_string(),
        source_hash: outcome.cache_key.source_hash,
        target_lang: outcome.cache_key.target_lang,
        provider: outcome.cache_key.provider,
        from_cache: outcome.from_cache,
    })
}


/// 拉取影片弹幕（优先本地/VFS 同目录 `.xml`/`.json`，按需回落在线弹弹play，ENR-07）。
#[frb]
pub fn fetch_danmaku_for_item(
    item_id: i64,
    allow_online: bool,
) -> std::result::Result<DanmakuFetchResultDto, String> {
    let s = state().map_err(|e| e.to_string())?;
    let fetched = s
        .runtime
        .block_on(
            s.core
                .fetch_danmaku_for_item(MediaItemId(item_id), allow_online),
        )
        .map_err(|e| e.to_string())?;
    Ok(DanmakuFetchResultDto {
        comments: fetched
            .comments
            .into_iter()
            .map(|c| DanmakuCommentDto {
                time_sec: c.time_sec,
                mode: match c.mode {
                    fira_enrich::DanmakuMode::Scroll => "scroll".to_string(),
                    fira_enrich::DanmakuMode::Top => "top".to_string(),
                    fira_enrich::DanmakuMode::Bottom => "bottom".to_string(),
                },
                color_rgb: c.color_rgb,
                text: c.text,
                source: c.source,
            })
            .collect(),
        source: fetched.source,
        matched_episode_id: fetched.matched_episode_id,
        shift_sec: fetched.shift_sec,
    })
}


fn to_online_subtitle_dto(r: fira_enrich::SubtitleSearchResult) -> OnlineSubtitleResultDto {
    OnlineSubtitleResultDto {
        provider: r.provider,
        id: r.id,
        file_id: r.file_id,
        file_name: r.file_name,
        language: r.language,
        format: r.format,
        rating: r.rating,
        download_count: r.download_count,
        hearing_impaired: r.hearing_impaired,
        release: r.release,
        fps: r.fps,
        moviehash_match: r.moviehash_match,
        from_trusted: r.from_trusted,
    }
}


fn from_online_subtitle_dto(dto: OnlineSubtitleResultDto) -> fira_enrich::SubtitleSearchResult {
    fira_enrich::SubtitleSearchResult {
        provider: dto.provider,
        id: dto.id,
        file_id: dto.file_id,
        file_name: dto.file_name,
        language: dto.language,
        format: dto.format,
        rating: dto.rating,
        download_count: dto.download_count,
        hearing_impaired: dto.hearing_impaired,
        release: dto.release,
        fps: dto.fps,
        moviehash_match: dto.moviehash_match,
        from_trusted: dto.from_trusted,
    }
}


fn parse_subtitle_format(raw: &str) -> Option<fira_enrich::SubtitleFormat> {
    match raw
        .trim()
        .trim_start_matches('.')
        .to_ascii_lowercase()
        .as_str()
    {
        "srt" => Some(fira_enrich::SubtitleFormat::Srt),
        "vtt" | "webvtt" => Some(fira_enrich::SubtitleFormat::WebVtt),
        "ass" | "ssa" => Some(fira_enrich::SubtitleFormat::Ass),
        _ => None,
    }
}


fn parse_bilingual_mode(raw: &str) -> fira_enrich::BilingualMode {
    match raw.trim().to_ascii_lowercase().as_str() {
        "bilingual_original_top" | "original_top" => {
            fira_enrich::BilingualMode::BilingualOriginalTop
        }
        "translated_only" => fira_enrich::BilingualMode::TranslatedOnly,
        _ => fira_enrich::BilingualMode::BilingualTranslatedTop,
    }
}

