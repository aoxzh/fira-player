// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! AI 双语字幕翻译引擎与 SRT / WebVTT / ASS 完整解析序列化器（PRD `ENR-06`）。
//!
//! 核心能力：
//! - 完整解析与序列化 SRT、WebVTT 与 ASS/SSA 字幕（ASS 完整保留 `[Script Info]`、
//!   `[V4+ Styles]`、`Dialogue` 元数据与 `{...}` 特效覆盖标签，自动跳过矢量绘图指令 `\p1`）；
//! - 兼容 OpenAI / DeepSeek / Ollama `/v1/chat/completions` 与本地 HY-MT OpenAI 协议服务；
//! - 支持「译文在上 / 原文在上 / 仅译文」三种双语输出模式，ASS 支持 `\N` 换行与可选副样式标签；
//! - 支持围绕当前播放位置优先调度的分批并发翻译（[`SubtitleTranslator::translate_prioritized`]）；
//! - 提供与 PRD 5.3 `subtitle_translation_cache(source_hash, target_lang, provider, content)`
//!   精确对应的确定性内容哈希缓存键生成器（[`compute_translation_cache_key`]）。

use fira_types::{ErrorCode, FiraError, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fmt;
use std::ops::Range;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::Semaphore;

/// 默认单批翻译字幕条数。
pub const DEFAULT_TRANSLATE_BATCH_SIZE: usize = 20;

/// 默认翻译最大并发批次数。
pub const DEFAULT_TRANSLATE_CONCURRENCY: usize = 3;

/// 默认 LLM 请求超时（秒）。
pub const DEFAULT_TRANSLATE_TIMEOUT_SECS: u64 = 60;

/// 自动识别并解码现实世界字幕字节流为干净的 UTF-8 文本（剥离 BOM）。
///
/// 按优先级检测：
/// 1. UTF-8 BOM (`EF BB BF`)、UTF-16LE BOM (`FF FE`)、UTF-16BE BOM (`FE FF`)；
/// 2. 无 BOM UTF-16LE / UTF-16BE 启发式（常见于老旧 Windows 字幕工具导出的 `.srt`/`.ass`）；
/// 3. 严格合法 UTF-8；
/// 4. 传统东亚多字节编码（GB18030 / GBK、Shift-JIS、Big5、EUC-KR），基于零解码错误与有效 CJK/假名/谚文打分择优，
///    最后回落 Windows-1252 / lossy UTF-8。
pub fn decode_subtitle_bytes(bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return String::new();
    }

    // 1. 显式 BOM 优先
    if let Some(rest) = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        return match std::str::from_utf8(rest) {
            Ok(s) => s.to_string(),
            Err(_) => String::from_utf8_lossy(rest).into_owned(),
        };
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        let (cow, _) = encoding_rs::UTF_16LE.decode_without_bom_handling(rest);
        return cow.strip_prefix('\u{FEFF}').unwrap_or(&cow).to_string();
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        let (cow, _) = encoding_rs::UTF_16BE.decode_without_bom_handling(rest);
        return cow.strip_prefix('\u{FEFF}').unwrap_or(&cow).to_string();
    }

    // 2. 无 BOM UTF-16LE / UTF-16BE 启发式（检查前 512 字节中奇偶位 0x00 占比）
    if bytes.len() >= 4 && bytes.len() % 2 == 0 {
        let sample_len = bytes.len().min(512) & !1;
        let pairs = sample_len / 2;
        let mut even_zeros = 0usize;
        let mut odd_zeros = 0usize;
        for chunk in bytes[..sample_len].chunks_exact(2) {
            if chunk[0] == 0 {
                even_zeros += 1;
            }
            if chunk[1] == 0 {
                odd_zeros += 1;
            }
        }
        let threshold = (pairs / 4).max(1);
        if odd_zeros >= threshold && even_zeros == 0 {
            let (cow, _) = encoding_rs::UTF_16LE.decode_without_bom_handling(bytes);
            return cow.strip_prefix('\u{FEFF}').unwrap_or(&cow).to_string();
        }
        if even_zeros >= threshold && odd_zeros == 0 {
            let (cow, _) = encoding_rs::UTF_16BE.decode_without_bom_handling(bytes);
            return cow.strip_prefix('\u{FEFF}').unwrap_or(&cow).to_string();
        }
    }

    // 3. 严格合法 UTF-8
    if let Ok(s) = std::str::from_utf8(bytes) {
        return s.strip_prefix('\u{FEFF}').unwrap_or(s).to_string();
    }

    // 4. 非 UTF-8 传统编码（GB18030/GBK、Shift-JIS、Big5、EUC-KR、Windows-1252）
    let candidates: &[(&'static encoding_rs::Encoding, i32)] = &[
        (encoding_rs::GB18030, 20),
        (encoding_rs::SHIFT_JIS, 10),
        (encoding_rs::BIG5, 2),
        (encoding_rs::EUC_KR, 1),
        (encoding_rs::WINDOWS_1252, 0),
    ];

    let mut best_text: Option<String> = None;
    let mut best_score = i64::MIN;

    for &(enc, tie_bonus) in candidates {
        let (cow, had_errors) = enc.decode_without_bom_handling(bytes);
        let text = cow.as_ref();
        let score = score_decoded_subtitle(enc, text, had_errors, tie_bonus);
        if score > best_score {
            best_score = score;
            best_text = Some(text.strip_prefix('\u{FEFF}').unwrap_or(text).to_string());
        }
    }

    best_text.unwrap_or_else(|| String::from_utf8_lossy(bytes).into_owned())
}

fn score_decoded_subtitle(
    enc: &'static encoding_rs::Encoding,
    text: &str,
    had_errors: bool,
    tie_bonus: i32,
) -> i64 {
    let mut cjk = 0i64;
    let mut kana = 0i64;
    let mut halfwidth_kana = 0i64;
    let mut hangul = 0i64;
    let mut cjk_punct = 0i64;
    let mut bad = 0i64;
    let mut latin_ext = 0i64;

    for ch in text.chars() {
        match ch {
            '\u{FFFD}' => bad += 10,
            '\u{0000}'..='\u{0008}' | '\u{000B}' | '\u{000C}' | '\u{000E}'..='\u{001F}' => {
                bad += 4;
            }
            '\u{E000}'..='\u{F8FF}' => bad += 5,
            '\u{4E00}'..='\u{9FFF}' => cjk += 1,
            '\u{3041}'..='\u{3096}' | '\u{30A1}'..='\u{30F6}' => kana += 1,
            '\u{FF61}'..='\u{FF9F}' => halfwidth_kana += 1,
            '\u{AC00}'..='\u{D7AF}' => hangul += 1,
            '\u{3000}'..='\u{303F}' | '\u{FF01}'..='\u{FF5E}' => cjk_punct += 1,
            '\u{00C0}'..='\u{00FF}' => latin_ext += 1,
            _ => {}
        }
    }

    let mut score = if had_errors { -500 } else { 500 };
    score -= bad * 25;
    if enc == encoding_rs::GB18030 {
        // GB18030/GBK 为简体中文事实标准，同无错条件下优先于字节区间重叠的 EUC-KR/Big5
        score += cjk * 6 + cjk_punct * 4 + kana * 2;
    } else if enc == encoding_rs::SHIFT_JIS {
        // 真实日文字幕含大量全角平/片假名，而 GBK 误解为 Shift-JIS 会产生大量半角片假名
        score += kana * 12 + cjk * 4 + cjk_punct * 3 - halfwidth_kana * 8;
    } else if enc == encoding_rs::EUC_KR {
        score += hangul * 4 + cjk * 3;
    } else if enc == encoding_rs::WINDOWS_1252 {
        score += latin_ext * 2;
    } else {
        score += cjk * 4 + cjk_punct * 3;
    }
    score + i64::from(tie_bonus)
}

/// 字幕文本容器格式。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SubtitleFormat {
    /// SubRip (`.srt`)。
    Srt,
    /// WebVTT (`.vtt`)。
    WebVtt,
    /// Advanced SubStation Alpha / SubStation Alpha (`.ass` / `.ssa`)。
    Ass,
}

impl SubtitleFormat {
    /// 根据文件内容与可选扩展名提示自动检测字幕格式。
    pub fn detect(raw: &str, extension_hint: Option<&str>) -> Self {
        if let Some(ext) = extension_hint {
            match ext
                .trim()
                .trim_start_matches('.')
                .to_ascii_lowercase()
                .as_str()
            {
                "ass" | "ssa" => return Self::Ass,
                "vtt" => return Self::WebVtt,
                "srt" => return Self::Srt,
                _ => {}
            }
        }
        let cleaned = strip_bom(raw).trim_start();
        if cleaned.starts_with("WEBVTT") {
            return Self::WebVtt;
        }
        if cleaned.contains("[Script Info]")
            || cleaned.contains("[Events]")
            || cleaned.contains("[V4+ Styles]")
            || cleaned.contains("[V4 Styles]")
        {
            return Self::Ass;
        }
        Self::Srt
    }

    /// 返回标准文件扩展名（不含前导点）。
    pub fn extension(self) -> &'static str {
        match self {
            Self::Srt => "srt",
            Self::WebVtt => "vtt",
            Self::Ass => "ass",
        }
    }
}

/// 双语字幕排版输出模式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BilingualMode {
    /// 双语对照：译文在上、原文在下（默认）。
    #[default]
    BilingualTranslatedTop,
    /// 双语对照：原文在上、译文在下。
    BilingualOriginalTop,
    /// 仅输出译文。
    TranslatedOnly,
}

impl BilingualMode {
    /// 稳定字符串标识（用于缓存键区分不同输出排版）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BilingualTranslatedTop => "bilingual_translated_top",
            Self::BilingualOriginalTop => "bilingual_original_top",
            Self::TranslatedOnly => "translated_only",
        }
    }
}

/// ASS 双语序列化附加选项。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AssBilingualOptions {
    /// 插入到第二行之前的 ASS 内联样式覆盖标签（例如 `Some("{\\rSecondary}".into())`
    /// 或 `Some("{\\fs18\\c&HCCCCCC&}".into())`）。
    pub secondary_style_tag: Option<String>,
}

/// 单条标准化字幕时间轴条目（用于翻译调度与 SRT/VTT/ASS 统一抽取）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SubtitleCue {
    /// 字幕条目序号（从 1 开始）。
    pub index: usize,
    /// 开始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒）。
    pub end_ms: u64,
    /// 可翻译的纯文本内容（换行统一为 `\n`，ASS 覆盖标签已剥离）。
    pub text: String,
    /// 可选样式名或 WebVTT cue 设置。
    pub style: Option<String>,
}

/// WebVTT 单条 Cue（保留可选标识符与时间轴后缀设置）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct VttCue {
    /// 可选 cue 标识符行。
    pub identifier: Option<String>,
    /// 开始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒）。
    pub end_ms: u64,
    /// 时间行之后的 cue 设置（如 `align:start position:0%`）。
    pub settings: Option<String>,
    /// 字幕文本（`\n` 分隔多行）。
    pub text: String,
}

/// ASS/SSA 单条 `Dialogue` 事件（无损保留所有字段与特效标签）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AssDialogueEvent {
    /// 事件前缀关键字（通常为 `"Dialogue"`）。
    pub descriptor: String,
    /// `Text` 字段之前的全部逗号分隔字段原文（Layer, Start, End, Style, Name, MarginL...）。
    pub prefix_fields: Vec<String>,
    /// 解析后的开始时间（毫秒）。
    pub start_ms: u64,
    /// 解析后的结束时间（毫秒）。
    pub end_ms: u64,
    /// 样式名（`Style` 字段原文）。
    pub style: String,
    /// 原始 `Text` 字段内容（含 `{...}` 覆盖标签、`\N` 换行与逗号）。
    pub raw_text: String,
    /// 剥离覆盖标签后的纯文本；若为矢量绘图行（`\p1` 等）或空文本则为 `None`。
    pub plain_text: Option<String>,
}

/// ASS/SSA 文档中的单行记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum AssLine {
    /// 原样保留的行（`[Script Info]`、`[V4+ Styles]`、`Format:`、`Comment:`、空行等）。
    Raw(String),
    /// 可参与翻译的 `Dialogue:` 事件行。
    Dialogue(AssDialogueEvent),
}

/// 完整解析后的 ASS/SSA 文档。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AssDocument {
    /// 按原顺序保存的全部文档行。
    pub lines: Vec<AssLine>,
    /// `[Events]` 段的字段列名列表（默认标准 10 列）。
    pub event_format_columns: Vec<String>,
}

/// 统一的多格式字幕文档模型（支持无损回写与双语渲染）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum SubtitleDocument {
    /// SRT 文档。
    Srt {
        /// 全部 SRT 条目。
        cues: Vec<SubtitleCue>,
    },
    /// WebVTT 文档。
    WebVtt {
        /// 头部块（含 `WEBVTT` 及可选 `STYLE`/`NOTE` 区块）。
        header: String,
        /// 全部 WebVTT 条目。
        cues: Vec<VttCue>,
    },
    /// ASS/SSA 文档。
    Ass(AssDocument),
}

impl SubtitleDocument {
    /// 按格式自动或显式解析字幕全文。
    pub fn parse(raw: &str, format_hint: Option<SubtitleFormat>) -> Result<Self> {
        let format = format_hint.unwrap_or_else(|| SubtitleFormat::detect(raw, None));
        match format {
            SubtitleFormat::Srt => Ok(Self::Srt {
                cues: parse_srt(raw)?,
            }),
            SubtitleFormat::WebVtt => {
                let (header, cues) = parse_vtt(raw)?;
                Ok(Self::WebVtt { header, cues })
            }
            SubtitleFormat::Ass => Ok(Self::Ass(parse_ass(raw)?)),
        }
    }

    /// 当前文档对应的字幕格式。
    pub fn format(&self) -> SubtitleFormat {
        match self {
            Self::Srt { .. } => SubtitleFormat::Srt,
            Self::WebVtt { .. } => SubtitleFormat::WebVtt,
            Self::Ass(_) => SubtitleFormat::Ass,
        }
    }

    /// 提取待翻译的标准化字幕条目列表（ASS 自动跳过纯绘图/空文本行）。
    pub fn extract_translatable_cues(&self) -> Vec<SubtitleCue> {
        match self {
            Self::Srt { cues } => cues.clone(),
            Self::WebVtt { cues, .. } => cues
                .iter()
                .enumerate()
                .map(|(i, c)| SubtitleCue {
                    index: i + 1,
                    start_ms: c.start_ms,
                    end_ms: c.end_ms,
                    text: c.text.clone(),
                    style: c.settings.clone(),
                })
                .collect(),
            Self::Ass(doc) => {
                let mut out = Vec::new();
                for line in &doc.lines {
                    if let AssLine::Dialogue(ev) = line {
                        if let Some(plain) = ev.plain_text.as_ref() {
                            out.push(SubtitleCue {
                                index: out.len() + 1,
                                start_ms: ev.start_ms,
                                end_ms: ev.end_ms,
                                text: plain.clone(),
                                style: Some(ev.style.clone()),
                            });
                        }
                    }
                }
                out
            }
        }
    }

    /// 将文档直接序列化回原格式文本（不修改台词内容）。
    pub fn serialize(&self) -> String {
        match self {
            Self::Srt { cues } => serialize_srt(cues),
            Self::WebVtt { header, cues } => serialize_vtt(header, cues),
            Self::Ass(doc) => serialize_ass(doc),
        }
    }

    /// 将与 [`Self::extract_translatable_cues`] 一一对应的译文列表渲染为双语/译文字幕文本。
    pub fn render_with_translations(
        &self,
        translations: &[String],
        mode: BilingualMode,
        ass_options: &AssBilingualOptions,
    ) -> String {
        match self {
            Self::Srt { cues } => render_bilingual_srt(cues, translations, mode),
            Self::WebVtt { header, cues } => {
                let updated: Vec<VttCue> = cues
                    .iter()
                    .enumerate()
                    .map(|(i, c)| {
                        let translated = translations.get(i).map(String::as_str).unwrap_or("");
                        let mut cloned = c.clone();
                        cloned.text = merge_plain_bilingual(&c.text, translated, mode);
                        cloned
                    })
                    .collect();
                serialize_vtt(header, &updated)
            }
            Self::Ass(doc) => render_bilingual_ass(doc, translations, mode, ass_options),
        }
    }
}

/// 解析 SRT 字幕文本。
pub fn parse_srt(raw: &str) -> Result<Vec<SubtitleCue>> {
    let normalized = normalize_newlines(strip_bom(raw));
    let mut cues = Vec::new();
    let mut seq = 1usize;

    for block in normalized.split("\n\n") {
        let lines: Vec<&str> = block
            .lines()
            .map(str::trim_end)
            .filter(|l| !l.trim().is_empty())
            .collect();
        if lines.is_empty() {
            continue;
        }
        let Some(timing_idx) = lines.iter().position(|l| l.contains("-->")) else {
            continue;
        };
        if timing_idx + 1 >= lines.len() {
            continue;
        }
        let Some((start_ms, end_ms, _settings)) = parse_timing_line(lines[timing_idx]) else {
            continue;
        };
        let text = lines[timing_idx + 1..].join("\n").trim().to_string();
        if text.is_empty() {
            continue;
        }
        cues.push(SubtitleCue {
            index: seq,
            start_ms,
            end_ms,
            text,
            style: None,
        });
        seq += 1;
    }

    Ok(cues)
}

/// 将 [`SubtitleCue`] 列表序列化为标准 SRT 文本。
pub fn serialize_srt(cues: &[SubtitleCue]) -> String {
    let mut out = String::new();
    for (idx, cue) in cues.iter().enumerate() {
        let display_idx = if cue.index > 0 { cue.index } else { idx + 1 };
        out.push_str(&format!(
            "{display_idx}\n{} --> {}\n{}\n\n",
            format_srt_timestamp(cue.start_ms),
            format_srt_timestamp(cue.end_ms),
            cue.text
        ));
    }
    out
}

/// 按指定 [`BilingualMode`] 将 SRT 字幕与译文渲染为双语/译文 SRT。
pub fn render_bilingual_srt(
    cues: &[SubtitleCue],
    translations: &[String],
    mode: BilingualMode,
) -> String {
    let merged: Vec<SubtitleCue> = cues
        .iter()
        .enumerate()
        .map(|(i, cue)| {
            let translated = translations.get(i).map(String::as_str).unwrap_or("");
            let mut next = cue.clone();
            next.text = merge_plain_bilingual(&cue.text, translated, mode);
            next
        })
        .collect();
    serialize_srt(&merged)
}

/// 解析 WebVTT 字幕文本，返回 `(头部块, Cue 列表)`。
pub fn parse_vtt(raw: &str) -> Result<(String, Vec<VttCue>)> {
    let normalized = normalize_newlines(strip_bom(raw));
    let mut header_blocks = Vec::new();
    let mut cues = Vec::new();
    let mut saw_first_cue = false;

    for raw_block in normalized.split("\n\n") {
        let block = raw_block.trim();
        if block.is_empty() {
            continue;
        }
        let lines: Vec<&str> = block.lines().map(str::trim_end).collect();
        if let Some(timing_idx) = lines.iter().position(|l| l.contains("-->")) {
            if let Some((start_ms, end_ms, settings)) = parse_timing_line(lines[timing_idx]) {
                let identifier = if timing_idx > 0 {
                    let id_str = lines[..timing_idx].join("\n").trim().to_string();
                    if id_str.is_empty() {
                        None
                    } else {
                        Some(id_str)
                    }
                } else {
                    None
                };
                let text = lines[timing_idx + 1..].join("\n").trim().to_string();
                if !text.is_empty() {
                    saw_first_cue = true;
                    cues.push(VttCue {
                        identifier,
                        start_ms,
                        end_ms,
                        settings,
                        text,
                    });
                }
                continue;
            }
        }
        if !saw_first_cue {
            header_blocks.push(block.to_string());
        }
    }

    let header = if header_blocks.is_empty() {
        "WEBVTT".to_string()
    } else {
        let joined = header_blocks.join("\n\n");
        if joined.starts_with("WEBVTT") {
            joined
        } else {
            format!("WEBVTT\n\n{joined}")
        }
    };

    Ok((header, cues))
}

/// 将 WebVTT 头部与 Cue 列表序列化为标准 `.vtt` 文本。
pub fn serialize_vtt(header: &str, cues: &[VttCue]) -> String {
    let mut out = String::new();
    let trimmed_header = header.trim();
    if trimmed_header.is_empty() {
        out.push_str("WEBVTT\n\n");
    } else {
        out.push_str(trimmed_header);
        out.push_str("\n\n");
    }

    for cue in cues {
        if let Some(id) = cue.identifier.as_deref() {
            if !id.trim().is_empty() {
                out.push_str(id.trim());
                out.push('\n');
            }
        }
        out.push_str(&format_vtt_timestamp(cue.start_ms));
        out.push_str(" --> ");
        out.push_str(&format_vtt_timestamp(cue.end_ms));
        if let Some(settings) = cue.settings.as_deref() {
            let trimmed = settings.trim();
            if !trimmed.is_empty() {
                out.push(' ');
                out.push_str(trimmed);
            }
        }
        out.push('\n');
        out.push_str(&cue.text);
        out.push_str("\n\n");
    }
    out
}

/// 完整解析 ASS/SSA 字幕文档（保留所有节头、样式表、注释与特效标签）。
pub fn parse_ass(raw: &str) -> Result<AssDocument> {
    let normalized = normalize_newlines(strip_bom(raw));
    let mut lines = Vec::new();
    let mut in_events = false;
    let mut format_cols: Vec<String> = vec![
        "Layer", "Start", "End", "Style", "Name", "MarginL", "MarginR", "MarginV", "Effect", "Text",
    ]
    .into_iter()
    .map(str::to_string)
    .collect();

    for line in normalized.split('\n') {
        let trimmed = line.trim();
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            in_events = trimmed.eq_ignore_ascii_case("[Events]");
            lines.push(AssLine::Raw(line.to_string()));
            continue;
        }

        if in_events {
            if let Some(rest) = strip_ascii_prefix(trimmed, "Format:") {
                let cols: Vec<String> = rest
                    .split(',')
                    .map(|c| c.trim().to_string())
                    .filter(|c| !c.is_empty())
                    .collect();
                if !cols.is_empty() {
                    format_cols = cols;
                }
                lines.push(AssLine::Raw(line.to_string()));
                continue;
            }

            if let Some(rest) = strip_ascii_prefix(trimmed, "Dialogue:") {
                if let Some(ev) = parse_ass_dialogue_line("Dialogue", rest, &format_cols) {
                    lines.push(AssLine::Dialogue(ev));
                    continue;
                }
            }
        }

        lines.push(AssLine::Raw(line.to_string()));
    }

    Ok(AssDocument {
        lines,
        event_format_columns: format_cols,
    })
}

/// 将 [`AssDocument`] 序列化为完整 ASS/SSA 文本。
pub fn serialize_ass(doc: &AssDocument) -> String {
    let mut out_lines = Vec::with_capacity(doc.lines.len());
    for line in &doc.lines {
        match line {
            AssLine::Raw(raw) => out_lines.push(raw.clone()),
            AssLine::Dialogue(ev) => {
                out_lines.push(format_ass_dialogue_line(ev, &ev.raw_text));
            }
        }
    }
    out_lines.join("\n")
}

/// 将译文按 [`BilingualMode`] 与 [`AssBilingualOptions`] 回写进 ASS 文档，完整保留原样式与特效标签。
pub fn render_bilingual_ass(
    doc: &AssDocument,
    translations: &[String],
    mode: BilingualMode,
    options: &AssBilingualOptions,
) -> String {
    let mut out_lines = Vec::with_capacity(doc.lines.len());
    let mut tr_cursor = 0usize;

    for line in &doc.lines {
        match line {
            AssLine::Raw(raw) => out_lines.push(raw.clone()),
            AssLine::Dialogue(ev) => {
                if ev.plain_text.is_none() {
                    // 矢量绘图或空对话行原样保留
                    out_lines.push(format_ass_dialogue_line(ev, &ev.raw_text));
                    continue;
                }
                let translated = translations
                    .get(tr_cursor)
                    .map(String::as_str)
                    .unwrap_or("");
                tr_cursor += 1;

                let rendered_text = merge_ass_bilingual(&ev.raw_text, translated, mode, options);
                out_lines.push(format_ass_dialogue_line(ev, &rendered_text));
            }
        }
    }

    out_lines.join("\n")
}

/// 从 ASS `Text` 字段剥离 `{...}` 覆盖标签并返回可翻译纯文本；若为矢量绘图（`\p1`..`\p9`）则返回 `None`。
pub fn extract_ass_plain_text(raw_text: &str) -> Option<String> {
    let mut plain = String::with_capacity(raw_text.len());
    let mut chars = raw_text.chars().peekable();
    let mut drawing_mode = false;

    while let Some(ch) = chars.next() {
        if ch == '{' {
            let mut tag_buf = String::new();
            for tc in chars.by_ref() {
                if tc == '}' {
                    break;
                }
                tag_buf.push(tc);
            }
            if let Some(mode_on) = detect_ass_drawing_mode(&tag_buf) {
                drawing_mode = mode_on;
            }
            continue;
        }
        if drawing_mode {
            continue;
        }
        if ch == '\\' {
            if let Some(&next) = chars.peek() {
                match next {
                    'N' | 'n' => {
                        chars.next();
                        plain.push('\n');
                        continue;
                    }
                    'h' => {
                        chars.next();
                        plain.push(' ');
                        continue;
                    }
                    _ => {}
                }
            }
        }
        plain.push(ch);
    }

    let cleaned = plain
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    if cleaned.is_empty() {
        None
    } else {
        Some(cleaned)
    }
}

/// 分离 ASS 行首连续的 `{...}` 覆盖标签前缀与正文主体。
fn split_leading_ass_tags(raw_text: &str) -> (&str, &str) {
    let bytes = raw_text.as_bytes();
    let mut pos = 0usize;
    while pos < bytes.len() && bytes[pos] == b'{' {
        if let Some(rel_end) = raw_text[pos..].find('}') {
            pos += rel_end + 1;
        } else {
            break;
        }
    }
    (&raw_text[..pos], &raw_text[pos..])
}

fn merge_ass_bilingual(
    raw_text: &str,
    translated: &str,
    mode: BilingualMode,
    options: &AssBilingualOptions,
) -> String {
    let tr_trimmed = translated.trim();
    if tr_trimmed.is_empty() {
        return raw_text.to_string();
    }

    let (leading_tags, body) = split_leading_ass_tags(raw_text);
    let tr_ass = escape_ass_translation(tr_trimmed);
    let secondary_tag = options
        .secondary_style_tag
        .as_deref()
        .map(str::trim)
        .unwrap_or("");

    let plain_orig = extract_ass_plain_text(raw_text).unwrap_or_default();
    if plain_orig.trim() == tr_trimmed {
        return raw_text.to_string();
    }

    match mode {
        BilingualMode::TranslatedOnly => format!("{leading_tags}{tr_ass}"),
        BilingualMode::BilingualTranslatedTop => {
            format!("{leading_tags}{tr_ass}\\N{secondary_tag}{body}")
        }
        BilingualMode::BilingualOriginalTop => {
            format!("{leading_tags}{body}\\N{secondary_tag}{tr_ass}")
        }
    }
}

fn escape_ass_translation(text: &str) -> String {
    normalize_newlines(text)
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\\N")
}

fn merge_plain_bilingual(original: &str, translated: &str, mode: BilingualMode) -> String {
    let tr = translated.trim();
    let orig = original.trim();
    if tr.is_empty() {
        return orig.to_string();
    }
    if tr == orig {
        return orig.to_string();
    }
    match mode {
        BilingualMode::TranslatedOnly => tr.to_string(),
        BilingualMode::BilingualTranslatedTop => format!("{tr}\n{orig}"),
        BilingualMode::BilingualOriginalTop => format!("{orig}\n{tr}"),
    }
}

/// 翻译结果持久化缓存键（精确对应 PRD 5.3 `subtitle_translation_cache` 表字段）。
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct TranslationCacheKey {
    /// 标准化后源字幕全文的 SHA-256 十六进制摘要（对应 `source_hash` 列）。
    pub source_hash: String,
    /// 标准化后的目标语言标识（对应 `target_lang` 列）。
    pub target_lang: String,
    /// 标准化后的翻译提供方/模型/排版标识（对应 `provider` 列）。
    pub provider: String,
    /// 以上三元组组合生成的单一确定性缓存键（适用于 KV 缓存或文件名）。
    pub composite_key: String,
}

/// 计算源字幕规范化内容的 SHA-256 十六进制哈希（自动去除 BOM 并统一 `\n` 换行）。
pub fn compute_subtitle_source_hash(source_content: &str) -> String {
    let normalized = normalize_newlines(strip_bom(source_content));
    let mut hasher = Sha256::new();
    hasher.update(normalized.as_bytes());
    hex::encode(hasher.finalize())
}

/// 生成与 PRD 5.3 `subtitle_translation_cache(source_hash, target_lang, provider, content)`
/// 精确匹配的确定性缓存键。
pub fn compute_translation_cache_key(
    source_content: &str,
    target_lang: &str,
    provider: &str,
    mode: BilingualMode,
) -> TranslationCacheKey {
    let source_hash = compute_subtitle_source_hash(source_content);
    let norm_lang = target_lang.trim().to_ascii_lowercase();
    let norm_provider = format!("{}:{}", provider.trim().to_ascii_lowercase(), mode.as_str());

    let mut composite_hasher = Sha256::new();
    composite_hasher.update(source_hash.as_bytes());
    composite_hasher.update(b"\0");
    composite_hasher.update(norm_lang.as_bytes());
    composite_hasher.update(b"\0");
    composite_hasher.update(norm_provider.as_bytes());
    let composite_key = hex::encode(composite_hasher.finalize());

    TranslationCacheKey {
        source_hash,
        target_lang: norm_lang,
        provider: norm_provider,
        composite_key,
    }
}

/// 根据当前播放位置 `focus_time_ms` 生成优先级排序后的批次索引范围。
///
/// 调度策略：
/// 1. 首先定位覆盖或紧随 `focus_time_ms` 的焦点批次 `focus_batch`；
/// 2. 按与 `focus_batch` 的距离升序排列，同距离优先选择播放方向前方（`batch_idx > focus_batch`）
///    的批次，确保观众当前看到与即将看到的台词最先译出。
pub fn plan_prioritized_batches(
    cues: &[SubtitleCue],
    batch_size: usize,
    focus_time_ms: u64,
) -> Vec<Range<usize>> {
    if cues.is_empty() {
        return Vec::new();
    }
    let effective_batch = batch_size.max(1);
    let num_batches = cues.len().div_ceil(effective_batch);

    let focus_cue_idx = cues
        .iter()
        .position(|c| c.end_ms >= focus_time_ms)
        .unwrap_or(cues.len() - 1);
    let focus_batch = focus_cue_idx / effective_batch;

    let mut batch_indices: Vec<usize> = (0..num_batches).collect();
    batch_indices.sort_by_key(|&b| {
        let dist = b.abs_diff(focus_batch);
        let is_before = b < focus_batch;
        (dist, is_before, b)
    });

    batch_indices
        .into_iter()
        .map(|b| {
            let start = b * effective_batch;
            let end = (start + effective_batch).min(cues.len());
            start..end
        })
        .collect()
}

/// AI 双语字幕翻译器配置（兼容 OpenAI / DeepSeek / Ollama / 本地 HY-MT OpenAI 协议服务）。
#[derive(Clone, Serialize, Deserialize)]
pub struct SubtitleTranslatorConfig {
    /// OpenAI 兼容接口基地址（如 `http://127.0.0.1:11434/v1` 或 `https://api.openai.com/v1`，
    /// 也允许直接传入完整 `/v1/chat/completions` URL）。
    pub base_url: String,
    /// 可选 API Key（本地 Ollama / HY-MT 服务可为空）。
    pub api_key: Option<String>,
    /// 模型名称（如 `qwen2.5:7b`、`deepseek-chat`、`gpt-4o-mini`、`hy-mt1.5-1.8b`）。
    pub model: String,
    /// 目标语言名称或代码（如 `"简体中文"`、`"zh-CN"`、`"English"`）。
    pub target_lang: String,
    /// 每批发送给模型的字幕条数（默认 20）。
    pub batch_size: usize,
    /// 并发翻译批次数上限（默认 3）。
    pub concurrency: usize,
    /// 采样温度（默认 0.2）。
    pub temperature: f32,
    /// 单次 HTTP 请求超时（秒，默认 60）。
    pub timeout_secs: u64,
    /// 可选自定义系统提示词。
    pub system_prompt: Option<String>,
}

impl fmt::Debug for SubtitleTranslatorConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SubtitleTranslatorConfig")
            .field("base_url", &self.base_url)
            .field("api_key", &self.api_key.as_ref().map(|_| "[REDACTED]"))
            .field("model", &self.model)
            .field("target_lang", &self.target_lang)
            .field("batch_size", &self.batch_size)
            .field("concurrency", &self.concurrency)
            .field("temperature", &self.temperature)
            .field("timeout_secs", &self.timeout_secs)
            .finish()
    }
}

impl SubtitleTranslatorConfig {
    /// 使用推荐默认参数构造翻译器配置。
    pub fn new(
        base_url: impl Into<String>,
        model: impl Into<String>,
        target_lang: impl Into<String>,
    ) -> Self {
        Self {
            base_url: base_url.into(),
            api_key: None,
            model: model.into(),
            target_lang: target_lang.into(),
            batch_size: DEFAULT_TRANSLATE_BATCH_SIZE,
            concurrency: DEFAULT_TRANSLATE_CONCURRENCY,
            temperature: 0.2,
            timeout_secs: DEFAULT_TRANSLATE_TIMEOUT_SECS,
            system_prompt: None,
        }
    }

    /// 设置可选 API Key。
    pub fn with_api_key(mut self, api_key: Option<String>) -> Self {
        self.api_key = api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());
        self
    }

    /// 设置每批字幕条数与并发数。
    pub fn with_batching(mut self, batch_size: usize, concurrency: usize) -> Self {
        self.batch_size = batch_size.clamp(1, 100);
        self.concurrency = concurrency.clamp(1, 16);
        self
    }
}

/// 单个批次翻译完成后的增量回调载荷（支持边播边译流式更新字幕）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TranslatedBatchChunk {
    /// 本批次对应原 `cues` 切片的起止索引区间。
    pub range: Range<usize>,
    /// 本批次对应的译文列表（长度与 `range.len()` 严格一致）。
    pub translations: Vec<String>,
    /// 截至目前累计已完成翻译的字幕条数。
    pub completed_cues: usize,
    /// 总字幕条数。
    pub total_cues: usize,
}

/// AI 双语字幕翻译客户端。
#[derive(Clone)]
pub struct SubtitleTranslator {
    config: SubtitleTranslatorConfig,
    completions_url: String,
    client: reqwest::Client,
}

impl fmt::Debug for SubtitleTranslator {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SubtitleTranslator")
            .field("config", &self.config)
            .field("completions_url", &self.completions_url)
            .finish()
    }
}

impl SubtitleTranslator {
    /// 根据配置创建翻译客户端。
    pub fn new(config: SubtitleTranslatorConfig) -> Result<Self> {
        let timeout = Duration::from_secs(config.timeout_secs.clamp(5, 600));
        let client = reqwest::Client::builder()
            .timeout(timeout)
            .connect_timeout(Duration::from_secs(10))
            .pool_max_idle_per_host(config.concurrency.clamp(1, 16))
            .build()
            .map_err(|e| {
                FiraError::internal(format!(
                    "failed to build subtitle translator HTTP client: {e}"
                ))
            })?;
        Self::with_client(config, client)
    }

    /// 使用自定义 `reqwest::Client` 创建翻译客户端（便于代理配置与测试）。
    pub fn with_client(
        mut config: SubtitleTranslatorConfig,
        client: reqwest::Client,
    ) -> Result<Self> {
        let base = config.base_url.trim().trim_end_matches('/');
        if base.is_empty() {
            return Err(FiraError::invalid("translator base_url cannot be empty"));
        }
        url::Url::parse(base)
            .map_err(|e| FiraError::invalid(format!("invalid translator base_url: {e}")))?;

        if config.model.trim().is_empty() {
            return Err(FiraError::invalid("translator model cannot be empty"));
        }
        if config.target_lang.trim().is_empty() {
            return Err(FiraError::invalid("translator target_lang cannot be empty"));
        }

        config.batch_size = config.batch_size.clamp(1, 100);
        config.concurrency = config.concurrency.clamp(1, 16);
        config.api_key = config
            .api_key
            .map(|k| k.trim().to_string())
            .filter(|k| !k.is_empty());

        let completions_url = if base.ends_with("/chat/completions") {
            base.to_string()
        } else {
            format!("{base}/chat/completions")
        };

        Ok(Self {
            config,
            completions_url,
            client,
        })
    }

    /// 返回当前翻译器配置只读引用。
    pub fn config(&self) -> &SubtitleTranslatorConfig {
        &self.config
    }

    /// 返回用于缓存键的提供方标识（`openai_compat:<model>`）。
    pub fn provider_cache_id(&self) -> String {
        format!("openai_compat:{}", self.config.model.trim())
    }

    /// 整片顺序批量翻译（等价于 `focus_time_ms = 0`）。
    pub async fn translate_cues(&self, cues: &[SubtitleCue]) -> Result<Vec<String>> {
        self.translate_prioritized(cues, 0).await
    }

    /// 围绕当前播放位置 `focus_time_ms` 优先调度分批并发翻译，返回与 `cues` 等长的译文列表。
    pub async fn translate_prioritized(
        &self,
        cues: &[SubtitleCue],
        focus_time_ms: u64,
    ) -> Result<Vec<String>> {
        self.translate_prioritized_with_callback(cues, focus_time_ms, |_| {})
            .await
    }

    /// 围绕当前播放位置 `focus_time_ms` 优先调度分批并发翻译，并在每批完成时触发流式回调。
    pub async fn translate_prioritized_with_callback<F>(
        &self,
        cues: &[SubtitleCue],
        focus_time_ms: u64,
        mut on_batch: F,
    ) -> Result<Vec<String>>
    where
        F: FnMut(TranslatedBatchChunk) + Send,
    {
        if cues.is_empty() {
            return Ok(Vec::new());
        }

        let plan = plan_prioritized_batches(cues, self.config.batch_size, focus_time_ms);
        let semaphore = Arc::new(Semaphore::new(self.config.concurrency));
        let mut results = vec![String::new(); cues.len()];
        let mut completed_cues = 0usize;
        let total_cues = cues.len();

        let mut join_set = tokio::task::JoinSet::new();
        let mut next_plan_idx = 0usize;

        // 按优先级严格发放信号量槽位，保证焦点批次最先进入远端推理队列。
        while next_plan_idx < plan.len() || !join_set.is_empty() {
            while next_plan_idx < plan.len() {
                let Ok(permit) = semaphore.clone().try_acquire_owned() else {
                    break;
                };
                let range = plan[next_plan_idx].clone();
                next_plan_idx += 1;
                let batch_slice: Vec<SubtitleCue> = cues[range.clone()].to_vec();
                let translator = self.clone();
                join_set.spawn(async move {
                    let _permit = permit;
                    let translated = translator.translate_single_batch(&batch_slice).await?;
                    Ok::<(Range<usize>, Vec<String>), FiraError>((range, translated))
                });
            }

            if let Some(joined) = join_set.join_next().await {
                let (range, batch_translations) = joined.map_err(|e| {
                    FiraError::internal(format!("subtitle translation worker panicked: {e}"))
                })??;
                for (offset, text) in batch_translations.iter().enumerate() {
                    if let Some(slot) = results.get_mut(range.start + offset) {
                        *slot = text.clone();
                    }
                }
                completed_cues += range.len();
                on_batch(TranslatedBatchChunk {
                    range,
                    translations: batch_translations,
                    completed_cues,
                    total_cues,
                });
            }
        }

        Ok(results)
    }

    /// 端到端翻译整份 [`SubtitleDocument`] 并按指定双语模式回写为目标格式文本。
    pub async fn translate_document(
        &self,
        doc: &SubtitleDocument,
        focus_time_ms: u64,
        mode: BilingualMode,
        ass_options: &AssBilingualOptions,
    ) -> Result<String> {
        let cues = doc.extract_translatable_cues();
        let translations = self.translate_prioritized(&cues, focus_time_ms).await?;
        Ok(doc.render_with_translations(&translations, mode, ass_options))
    }

    async fn translate_single_batch(&self, batch: &[SubtitleCue]) -> Result<Vec<String>> {
        if batch.is_empty() {
            return Ok(Vec::new());
        }

        let numbered_input = batch
            .iter()
            .enumerate()
            .map(|(i, cue)| {
                let encoded = normalize_newlines(&cue.text).replace('\n', "\\n");
                format!("{}|{encoded}", i + 1)
            })
            .collect::<Vec<_>>()
            .join("\n");

        let system_prompt = self.config.system_prompt.clone().unwrap_or_else(|| {
            format!(
                "You are a professional cinema subtitle translator. Translate each numbered line \
                 into natural {}. Preserve literal '\\n' line-break markers if present. Return \
                 strictly one line per input in format \"N|translation\" with no extra commentary.",
                self.config.target_lang
            )
        });

        let payload = serde_json::json!({
            "model": self.config.model,
            "temperature": self.config.temperature,
            "messages": [
                { "role": "system", "content": system_prompt },
                { "role": "user", "content": numbered_input }
            ]
        });

        let mut req = self.client.post(&self.completions_url).json(&payload);
        if let Some(key) = self.config.api_key.as_deref() {
            req = req.bearer_auth(key);
        }

        let resp = req.send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("subtitle translation request failed: {}", e.without_url()),
            )
        })?;

        let status = resp.status();
        if !status.is_success() {
            let code = match status.as_u16() {
                401 | 403 => ErrorCode::Auth,
                429 => ErrorCode::RateLimited,
                _ => ErrorCode::Network,
            };
            return Err(FiraError::new(
                code,
                format!("subtitle translator returned HTTP {}", status.as_u16()),
            ));
        }

        let body: ChatCompletionResponse = resp.json().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Decode,
                format!(
                    "failed to decode subtitle translator response: {}",
                    e.without_url()
                ),
            )
        })?;

        let content = body
            .choices
            .into_iter()
            .next()
            .and_then(|c| c.message.content)
            .unwrap_or_default();

        Ok(parse_numbered_translations(&content, batch.len()))
    }
}

#[derive(Debug, Deserialize)]
struct ChatCompletionResponse {
    #[serde(default)]
    choices: Vec<ChatChoice>,
}

#[derive(Debug, Deserialize)]
struct ChatChoice {
    message: ChatMessage,
}

#[derive(Debug, Deserialize)]
struct ChatMessage {
    #[serde(default)]
    content: Option<String>,
}

fn parse_numbered_translations(content: &str, expected_len: usize) -> Vec<String> {
    let mut parsed = vec![String::new(); expected_len];
    let normalized = normalize_newlines(content);
    for raw_line in normalized.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with("```") {
            continue;
        }
        let Some(pipe_pos) = line.find('|') else {
            continue;
        };
        let num_str = line[..pipe_pos]
            .trim()
            .trim_start_matches('[')
            .trim_end_matches(']')
            .trim_end_matches('.');
        let Ok(num) = num_str.parse::<usize>() else {
            continue;
        };
        if num >= 1 && num <= expected_len {
            let text = line[pipe_pos + 1..].trim().replace("\\n", "\n");
            parsed[num - 1] = text;
        }
    }
    parsed
}

fn strip_bom(raw: &str) -> &str {
    raw.strip_prefix('\u{FEFF}').unwrap_or(raw)
}

fn normalize_newlines(raw: &str) -> String {
    raw.replace("\r\n", "\n").replace('\r', "\n")
}

fn strip_ascii_prefix<'a>(line: &'a str, prefix: &str) -> Option<&'a str> {
    if line.len() >= prefix.len() && line[..prefix.len()].eq_ignore_ascii_case(prefix) {
        Some(&line[prefix.len()..])
    } else {
        None
    }
}

fn parse_timing_line(line: &str) -> Option<(u64, u64, Option<String>)> {
    let (left, right) = line.split_once("-->")?;
    let start_ms = parse_srt_vtt_timestamp(left.trim())?;
    let right_trimmed = right.trim();
    let mut right_parts = right_trimmed.splitn(2, |c: char| c.is_ascii_whitespace());
    let end_token = right_parts.next()?;
    let end_ms = parse_srt_vtt_timestamp(end_token)?;
    let settings = right_parts
        .next()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    Some((start_ms, end_ms, settings))
}

fn parse_srt_vtt_timestamp(token: &str) -> Option<u64> {
    let cleaned = token.trim().replace(',', ".");
    let (hms, frac) = match cleaned.split_once('.') {
        Some((a, b)) => (a, b),
        None => (cleaned.as_str(), "0"),
    };
    let parts: Vec<&str> = hms.split(':').collect();
    let (hours, minutes, seconds): (u64, u64, u64) = match parts.as_slice() {
        [h, m, s] => (h.parse().ok()?, m.parse().ok()?, s.parse().ok()?),
        [m, s] => (0, m.parse().ok()?, s.parse().ok()?),
        _ => return None,
    };
    let ms = parse_millis_fraction(frac)?;
    Some(hours * 3_600_000 + minutes * 60_000 + seconds * 1_000 + ms)
}

fn parse_millis_fraction(frac: &str) -> Option<u64> {
    let digits: String = frac.chars().take_while(|c| c.is_ascii_digit()).collect();
    if digits.is_empty() {
        return Some(0);
    }
    let ms = match digits.len() {
        1 => digits.parse::<u64>().ok()? * 100,
        2 => digits.parse::<u64>().ok()? * 10,
        _ => digits[..3].parse::<u64>().ok()?,
    };
    Some(ms)
}

fn format_srt_timestamp(ms: u64) -> String {
    let hours = ms / 3_600_000;
    let minutes = (ms % 3_600_000) / 60_000;
    let seconds = (ms % 60_000) / 1_000;
    let millis = ms % 1_000;
    format!("{hours:02}:{minutes:02}:{seconds:02},{millis:03}")
}

fn format_vtt_timestamp(ms: u64) -> String {
    let hours = ms / 3_600_000;
    let minutes = (ms % 3_600_000) / 60_000;
    let seconds = (ms % 60_000) / 1_000;
    let millis = ms % 1_000;
    format!("{hours:02}:{minutes:02}:{seconds:02}.{millis:03}")
}

fn parse_ass_timestamp(token: &str) -> Option<u64> {
    let cleaned = token.trim();
    let (hms, cs_str) = cleaned.split_once('.')?;
    let parts: Vec<&str> = hms.split(':').collect();
    if parts.len() != 3 {
        return None;
    }
    let hours: u64 = parts[0].trim().parse().ok()?;
    let minutes: u64 = parts[1].trim().parse().ok()?;
    let seconds: u64 = parts[2].trim().parse().ok()?;
    let ms = parse_millis_fraction(cs_str)?;
    Some(hours * 3_600_000 + minutes * 60_000 + seconds * 1_000 + ms)
}

fn parse_ass_dialogue_line(
    descriptor: &str,
    rest: &str,
    format_cols: &[String],
) -> Option<AssDialogueEvent> {
    let col_count = format_cols.len();
    if col_count < 2 {
        return None;
    }
    let trimmed = rest.strip_prefix(' ').unwrap_or(rest);
    let mut parts: Vec<String> = Vec::with_capacity(col_count);
    let mut remainder = trimmed;
    for _ in 0..(col_count - 1) {
        let (field, next) = remainder.split_once(',')?;
        parts.push(field.to_string());
        remainder = next;
    }
    let raw_text = remainder.to_string();

    let find_col = |name: &str| -> Option<usize> {
        format_cols
            .iter()
            .position(|c| c.eq_ignore_ascii_case(name))
    };

    let start_idx = find_col("Start").unwrap_or(1);
    let end_idx = find_col("End").unwrap_or(2);
    let style_idx = find_col("Style").unwrap_or(3);

    let start_ms = parts
        .get(start_idx)
        .and_then(|s| parse_ass_timestamp(s))
        .unwrap_or(0);
    let end_ms = parts
        .get(end_idx)
        .and_then(|s| parse_ass_timestamp(s))
        .unwrap_or(start_ms);
    let style = parts
        .get(style_idx)
        .map(|s| s.trim().to_string())
        .unwrap_or_else(|| "Default".to_string());
    let plain_text = extract_ass_plain_text(&raw_text);

    Some(AssDialogueEvent {
        descriptor: descriptor.to_string(),
        prefix_fields: parts,
        start_ms,
        end_ms,
        style,
        raw_text,
        plain_text,
    })
}

fn format_ass_dialogue_line(ev: &AssDialogueEvent, text: &str) -> String {
    format!("{}: {},{}", ev.descriptor, ev.prefix_fields.join(","), text)
}

fn detect_ass_drawing_mode(tag_block: &str) -> Option<bool> {
    let mut chars = tag_block.chars().peekable();
    let mut result = None;
    while let Some(ch) = chars.next() {
        if ch == '\\' && chars.peek() == Some(&'p') {
            chars.next();
            // 排除 \pos / \pbo 等以 p 开头但后面跟字母的标签
            if let Some(&next) = chars.peek() {
                if next.is_ascii_digit() {
                    let mut digits = String::new();
                    while let Some(&d) = chars.peek() {
                        if d.is_ascii_digit() {
                            digits.push(d);
                            chars.next();
                        } else {
                            break;
                        }
                    }
                    if let Ok(level) = digits.parse::<u32>() {
                        result = Some(level > 0);
                    }
                }
            }
        }
    }
    result
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use axum::extract::State;
    use axum::routing::post;
    use axum::{Json, Router};
    use std::sync::Mutex;

    #[test]
    fn srt_parse_serialize_and_bilingual_modes_round_trip() {
        let srt = "\u{FEFF}1\r\n00:00:01,500 --> 00:00:04,200\r\nHello world!\r\nSecond line\r\n\r\n2\r\n00:00:05,000 --> 00:00:08,000\r\nHow are you?\r\n";
        let doc = SubtitleDocument::parse(srt, None).unwrap();
        assert_eq!(doc.format(), SubtitleFormat::Srt);

        let cues = doc.extract_translatable_cues();
        assert_eq!(cues.len(), 2);
        assert_eq!(cues[0].start_ms, 1_500);
        assert_eq!(cues[0].end_ms, 4_200);
        assert_eq!(cues[0].text, "Hello world!\nSecond line");

        let round_tripped = parse_srt(&doc.serialize()).unwrap();
        assert_eq!(round_tripped, cues);

        let translations = vec!["你好世界！\n第二行".to_string(), "你好吗？".to_string()];

        let top = doc.render_with_translations(
            &translations,
            BilingualMode::BilingualTranslatedTop,
            &AssBilingualOptions::default(),
        );
        assert!(top.contains("你好世界！\n第二行\nHello world!\nSecond line"));

        let orig_top = doc.render_with_translations(
            &translations,
            BilingualMode::BilingualOriginalTop,
            &AssBilingualOptions::default(),
        );
        assert!(orig_top.contains("How are you?\n你好吗？"));

        let only = doc.render_with_translations(
            &translations,
            BilingualMode::TranslatedOnly,
            &AssBilingualOptions::default(),
        );
        assert!(only.contains("你好吗？"));
        assert!(!only.contains("How are you?"));
    }

    #[test]
    fn vtt_parse_and_serialize_preserves_header_and_settings() {
        let vtt = "WEBVTT - Demo\n\nNOTE translator test\n\ncue-1\n00:01.250 --> 00:04.500 align:start\nGood morning\n";
        let doc = SubtitleDocument::parse(vtt, None).unwrap();
        assert_eq!(doc.format(), SubtitleFormat::WebVtt);

        let cues = doc.extract_translatable_cues();
        assert_eq!(cues.len(), 1);
        assert_eq!(cues[0].start_ms, 1_250);
        assert_eq!(cues[0].end_ms, 4_500);
        assert_eq!(cues[0].style.as_deref(), Some("align:start"));

        let out = doc.render_with_translations(
            &["早上好".to_string()],
            BilingualMode::BilingualTranslatedTop,
            &AssBilingualOptions::default(),
        );
        assert!(out.starts_with("WEBVTT - Demo"));
        assert!(out.contains("NOTE translator test"));
        assert!(out.contains("00:00:01.250 --> 00:00:04.500 align:start"));
        assert!(out.contains("早上好\nGood morning"));
    }

    #[test]
    fn ass_parse_preserves_headers_styles_override_tags_and_skips_drawings() {
        let ass = concat!(
            "[Script Info]\n",
            "Title: Demo Anime\n",
            "ScriptType: v4.00+\n",
            "\n",
            "[V4+ Styles]\n",
            "Format: Name, Fontname, Fontsize\n",
            "Style: Default,Noto Sans,48\n",
            "Style: Secondary,Noto Sans,34\n",
            "\n",
            "[Events]\n",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n",
            "Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Keep comment untouched\n",
            "Dialogue: 0,0:00:02.00,0:00:05.50,Default,Hero,0,0,0,,{\\an8\\pos(960,80)}Hello, {\\i1}world{\\i0}!\\NLet's go\n",
            "Dialogue: 0,0:00:06.00,0:00:07.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100{\\p0}\n"
        );

        let doc = SubtitleDocument::parse(ass, None).unwrap();
        assert_eq!(doc.format(), SubtitleFormat::Ass);

        // 矢量绘图行不应被送入翻译队列
        let cues = doc.extract_translatable_cues();
        assert_eq!(cues.len(), 1);
        assert_eq!(cues[0].start_ms, 2_000);
        assert_eq!(cues[0].end_ms, 5_500);
        assert_eq!(cues[0].text, "Hello, world!\nLet's go");

        // 无损回写原文档
        assert_eq!(doc.serialize(), ass);

        // 双语渲染（含副样式标签）
        let opts = AssBilingualOptions {
            secondary_style_tag: Some("{\\rSecondary}".to_string()),
        };
        let rendered = doc.render_with_translations(
            &["你好，世界！\n我们出发吧".to_string()],
            BilingualMode::BilingualTranslatedTop,
            &opts,
        );
        assert!(rendered.contains("[V4+ Styles]\nFormat: Name, Fontname, Fontsize"));
        assert!(rendered
            .contains("Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Keep comment untouched"));
        assert!(rendered.contains(
            "Dialogue: 0,0:00:02.00,0:00:05.50,Default,Hero,0,0,0,,{\\an8\\pos(960,80)}你好，世界！\\N我们出发吧\\N{\\rSecondary}Hello, {\\i1}world{\\i0}!\\NLet's go"
        ));
        // 矢量绘图行原样保留
        assert!(rendered.contains("{\\p1}m 0 0 l 100 0 100 100{\\p0}"));
    }

    #[test]
    fn prioritized_batch_scheduler_orders_around_playback_focus() {
        let cues: Vec<SubtitleCue> = (0..10)
            .map(|i| SubtitleCue {
                index: i + 1,
                start_ms: (i as u64) * 10_000,
                end_ms: (i as u64 + 1) * 10_000,
                text: format!("Line {}", i + 1),
                style: None,
            })
            .collect();

        // batch_size = 2 -> 5 批: 0(0..2), 1(2..4), 2(4..6), 3(6..8), 4(8..10)
        // focus_time_ms = 45_000 -> 命中 cue index 4（40s..50s） -> batch 2
        // 预期调度顺序: batch 2 -> batch 3(后+1) -> batch 1(前-1) -> batch 4(后+2) -> batch 0(前-2)
        let plan = plan_prioritized_batches(&cues, 2, 45_000);
        assert_eq!(plan, vec![4..6, 6..8, 2..4, 8..10, 0..2]);

        // focus = 0 退化为严格顺序
        let seq_plan = plan_prioritized_batches(&cues, 2, 0);
        assert_eq!(seq_plan, vec![0..2, 2..4, 4..6, 6..8, 8..10]);
    }

    #[test]
    fn translation_cache_key_normalizes_line_endings_bom_and_differentiates_params() {
        let crlf = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,000\r\nHi\r\n";
        let lf = "1\n00:00:01,000 --> 00:00:02,000\nHi\n";
        let k1 = compute_translation_cache_key(
            crlf,
            "zh-CN",
            "OpenAI:gpt-4o-mini",
            BilingualMode::BilingualTranslatedTop,
        );
        let k2 = compute_translation_cache_key(
            lf,
            " zh-cn ",
            "openai:gpt-4o-mini",
            BilingualMode::BilingualTranslatedTop,
        );
        assert_eq!(k1, k2);
        assert_eq!(k1.source_hash.len(), 64);

        let k3 = compute_translation_cache_key(
            lf,
            "zh-cn",
            "openai:gpt-4o-mini",
            BilingualMode::TranslatedOnly,
        );
        assert_ne!(k1.composite_key, k3.composite_key);
    }

    #[tokio::test]
    async fn openai_compatible_translator_executes_in_prioritized_order() {
        let seen_first_lines: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));

        let app = Router::new()
            .route(
                "/v1/chat/completions",
                post(
                    |State(seen): State<Arc<Mutex<Vec<String>>>>,
                     Json(body): Json<serde_json::Value>| async move {
                        let user_msg = body["messages"][1]["content"]
                            .as_str()
                            .unwrap_or("")
                            .to_string();
                        if let Some(first) = user_msg.lines().next() {
                            seen.lock().unwrap().push(first.to_string());
                        }
                        let translated = user_msg
                            .lines()
                            .filter_map(|line| line.split_once('|'))
                            .map(|(n, txt)| format!("{n}|[ZH]{txt}"))
                            .collect::<Vec<_>>()
                            .join("\n");
                        Json(serde_json::json!({
                            "choices": [{
                                "message": { "content": translated }
                            }]
                        }))
                    },
                ),
            )
            .with_state(seen_first_lines.clone());

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let cfg =
            SubtitleTranslatorConfig::new(format!("http://{addr}/v1"), "hy-mt1.5-1.8b", "简体中文")
                .with_api_key(Some("secret-key".to_string()))
                .with_batching(2, 1);

        // Debug 脱敏检查
        let dbg_text = format!("{cfg:?}");
        assert!(!dbg_text.contains("secret-key"));
        assert!(dbg_text.contains("[REDACTED]"));

        let translator = SubtitleTranslator::new(cfg).unwrap();
        let cues: Vec<SubtitleCue> = (0..6)
            .map(|i| SubtitleCue {
                index: i + 1,
                start_ms: (i as u64) * 10_000,
                end_ms: (i as u64 + 1) * 10_000,
                text: format!("Cue{i}"),
                style: None,
            })
            .collect();

        // focus = 25_000ms -> Cue2 (20..30s) -> batch 1 (2..4) 最先翻译
        let mut callback_ranges = Vec::new();
        let out = translator
            .translate_prioritized_with_callback(&cues, 25_000, |chunk| {
                callback_ranges.push(chunk.range);
            })
            .await
            .unwrap();

        assert_eq!(
            out,
            vec!["[ZH]Cue0", "[ZH]Cue1", "[ZH]Cue2", "[ZH]Cue3", "[ZH]Cue4", "[ZH]Cue5"]
        );
        assert_eq!(callback_ranges, vec![2..4, 4..6, 0..2]);
        assert_eq!(
            seen_first_lines.lock().unwrap().as_slice(),
            &["1|Cue2", "1|Cue4", "1|Cue0"]
        );

        server.abort();
    }

    #[test]
    fn decode_subtitle_bytes_handles_utf8_bom_utf16le_utf16be_gb18030_and_shift_jis() {
        let zh_srt = "1\r\n00:00:01,000 --> 00:00:03,500\r\n欢迎来到焰狮影院，请坐好！\r\n";

        // 1. UTF-8 BOM
        let mut utf8_bom = vec![0xEF, 0xBB, 0xBF];
        utf8_bom.extend_from_slice(zh_srt.as_bytes());
        assert_eq!(decode_subtitle_bytes(&utf8_bom), zh_srt);

        // 2. UTF-16LE BOM
        let mut utf16le_bom = vec![0xFF, 0xFE];
        for unit in zh_srt.encode_utf16() {
            utf16le_bom.extend_from_slice(&unit.to_le_bytes());
        }
        assert_eq!(decode_subtitle_bytes(&utf16le_bom), zh_srt);

        // 3. UTF-16BE BOM
        let mut utf16be_bom = vec![0xFE, 0xFF];
        for unit in zh_srt.encode_utf16() {
            utf16be_bom.extend_from_slice(&unit.to_be_bytes());
        }
        assert_eq!(decode_subtitle_bytes(&utf16be_bom), zh_srt);

        // 4. BOM-less UTF-16LE
        let mut utf16le_nobom = Vec::new();
        for unit in zh_srt.encode_utf16() {
            utf16le_nobom.extend_from_slice(&unit.to_le_bytes());
        }
        assert_eq!(decode_subtitle_bytes(&utf16le_nobom), zh_srt);

        // 5. GB18030 / GBK Chinese SRT & ASS
        let (gbk_bytes, _, had_err) = encoding_rs::GB18030.encode(zh_srt);
        assert!(!had_err);
        let decoded_gbk = decode_subtitle_bytes(&gbk_bytes);
        assert_eq!(decoded_gbk, zh_srt);
        let parsed = SubtitleDocument::parse(&decoded_gbk, Some(SubtitleFormat::Srt)).unwrap();
        assert_eq!(
            parsed.extract_translatable_cues()[0].text,
            "欢迎来到焰狮影院，请坐好！"
        );

        let zh_ass = "[Script Info]\r\nTitle: 测试字幕\r\n[Events]\r\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\r\nDialogue: 0,0:00:01.00,0:00:04.00,Default,,0,0,0,,{\\an8}你好，世界！\r\n";
        let (gbk_ass, _, _) = encoding_rs::GB18030.encode(zh_ass);
        let decoded_ass = decode_subtitle_bytes(&gbk_ass);
        assert_eq!(decoded_ass, zh_ass);

        // 6. Shift-JIS Japanese SRT
        let jp_srt = "1\n00:00:02,000 --> 00:00:05,000\nこれは日本語の字幕テストです。\n";
        let (sjis_bytes, _, sjis_err) = encoding_rs::SHIFT_JIS.encode(jp_srt);
        assert!(!sjis_err);
        assert_eq!(decode_subtitle_bytes(&sjis_bytes), jp_srt);
    }
}
