// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 片头/片尾/前情提要/下集预告智能识别、Jellyfin/Emby `MediaSegments` 归一化与整季传播（ENR-08）。

use fira_types::{ChapterMark, SegmentKind};
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::OnceLock;

/// 来源：视频内封章节智能识别。
pub const SOURCE_CHAPTER: &str = "chapter";
/// 来源：Jellyfin `MediaSegments` / Intro Skipper。
pub const SOURCE_JELLYFIN: &str = "jellyfin";
/// 来源：Emby `MediaSegments` / Intro Skipper。
pub const SOURCE_EMBY: &str = "emby";
/// 来源：用户手动标记。
pub const SOURCE_MANUAL: &str = "manual";
/// 来源：同季手动标记传播生成的候选区间。
pub const SOURCE_SEASON_PROPAGATED: &str = "season_propagated";

/// 跳过区间类型（涵盖片头、片尾、前情提要与下集预告）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IntroSegmentKind {
    /// 片头 / OP / Opening。
    Intro,
    /// 片尾 / ED / Ending / Credits。
    Outro,
    /// 前情提要 / Previously On。
    Recap,
    /// 下集预告 / Next Episode Preview。
    Preview,
}

impl IntroSegmentKind {
    /// 转为数据库与序列化稳定字符串。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Intro => "intro",
            Self::Outro => "outro",
            Self::Recap => "recap",
            Self::Preview => "preview",
        }
    }

    /// 从字符串解析类型（不区分大小写）。
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "intro" | "opening" | "op" => Some(Self::Intro),
            "outro" | "ending" | "ed" | "credits" => Some(Self::Outro),
            "recap" => Some(Self::Recap),
            "preview" | "next_episode" => Some(Self::Preview),
            _ => None,
        }
    }

    /// 转换为 `fira-types` 的基础 [`SegmentKind`]（`Preview` 暂无对应枚举时返回 `None`）。
    pub fn to_fira_kind(self) -> Option<SegmentKind> {
        match self {
            Self::Intro => Some(SegmentKind::Intro),
            Self::Outro => Some(SegmentKind::Outro),
            Self::Recap => Some(SegmentKind::Recap),
            Self::Preview => None,
        }
    }

    /// 从 `fira-types` 的 [`SegmentKind`] 构造。
    pub fn from_fira_kind(kind: SegmentKind) -> Self {
        match kind {
            SegmentKind::Intro => Self::Intro,
            SegmentKind::Outro => Self::Outro,
            SegmentKind::Recap => Self::Recap,
        }
    }
}

/// 统一的可跳过区间结构（章节识别 / Jellyfin / Emby / 手动标记 / 整季传播共用）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IntroSegment {
    /// 区间类型。
    pub kind: IntroSegmentKind,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒，严格大于 `start_ms`）。
    pub end_ms: u64,
    /// 来源标识（`chapter` / `jellyfin` / `emby` / `manual` / `season_propagated`）。
    pub source: String,
    /// 置信度（`0.0..=1.0`）。
    pub confidence: f32,
}

impl IntroSegment {
    /// 区间时长（毫秒）。
    pub fn duration_ms(&self) -> u64 {
        self.end_ms.saturating_sub(self.start_ms)
    }

    /// 判断给定播放时间点（毫秒）是否落在该区间内（左闭右开）。
    pub fn contains_position(&self, position_ms: u64) -> bool {
        position_ms >= self.start_ms && position_ms < self.end_ms
    }

    /// 转换为 `fira-types` 的轻量 [`fira_types::IntroSegment`]（`Preview` 返回 `None`）。
    pub fn to_fira_segment(&self) -> Option<fira_types::IntroSegment> {
        Some(fira_types::IntroSegment {
            kind: self.kind.to_fira_kind()?,
            start_ms: self.start_ms,
            end_ms: self.end_ms,
            source: self.source.clone(),
        })
    }
}

/// Jellyfin 10.10+ / Emby `MediaSegments` 接口返回的单条区间载荷。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct MediaSegmentPayload {
    /// 区间类型（如 `Intro` / `Outro` / `Recap` / `Preview` / `Commercial`）。
    #[serde(
        rename = "Type",
        alias = "type",
        alias = "SegmentType",
        alias = "segment_type"
    )]
    pub segment_type: String,
    /// 起始时间（Jellyfin/Emby Ticks，10,000 ticks = 1 ms）。
    #[serde(rename = "StartTicks", alias = "start_ticks")]
    pub start_ticks: Option<i64>,
    /// 结束时间（Jellyfin/Emby Ticks，10,000 ticks = 1 ms）。
    #[serde(rename = "EndTicks", alias = "end_ticks")]
    pub end_ticks: Option<i64>,
    /// 起始时间（秒，兼容部分 Intro Skipper 插件载荷）。
    #[serde(rename = "StartSeconds", alias = "start_seconds", alias = "IntroStart")]
    pub start_seconds: Option<f64>,
    /// 结束时间（秒，兼容部分 Intro Skipper 插件载荷）。
    #[serde(rename = "EndSeconds", alias = "end_seconds", alias = "IntroEnd")]
    pub end_seconds: Option<f64>,
    /// 起始时间（毫秒）。
    #[serde(rename = "StartMs", alias = "start_ms")]
    pub start_ms: Option<u64>,
    /// 结束时间（毫秒）。
    #[serde(rename = "EndMs", alias = "end_ms")]
    pub end_ms: Option<u64>,
}

/// Jellyfin `/MediaSegments/{itemId}` 标准包装响应。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct MediaSegmentsResponse {
    /// 区间列表。
    #[serde(rename = "Items", alias = "items", default)]
    pub items: Vec<MediaSegmentPayload>,
}

/// 同季兄弟单集规格（用于将手动标记的 OP/ED 传播到整季）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SeasonEpisodeSpec {
    /// 目标单集的跨设备稳定 ID（`item_stable_id`）。
    pub item_stable_id: String,
    /// 目标单集总时长（毫秒；0 表示未知，不截断上界）。
    pub duration_ms: u64,
}

/// 整季传播产出的单条候选区间。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PropagatedIntroSegment {
    /// 目标单集的跨设备稳定 ID。
    pub item_stable_id: String,
    /// 归一化并按时长截断后的候选区间。
    pub segment: IntroSegment,
}

struct ChapterMatchers {
    preview_ascii: Option<Regex>,
    recap_ascii: Option<Regex>,
    intro_ascii: Option<Regex>,
    outro_ascii: Option<Regex>,
}

fn matchers() -> &'static ChapterMatchers {
    static MATCHERS: OnceLock<ChapterMatchers> = OnceLock::new();
    MATCHERS.get_or_init(|| ChapterMatchers {
        preview_ascii: Regex::new(
            r"(?i)(?:^|[^a-z0-9])(?:next\s+episode|next\s+time(?:\s+on)?|next\s+week|sneak\s+peek|preview|coming\s+up|epilogue\s+preview)(?:$|[^a-z0-9])",
        )
        .ok(),
        recap_ascii: Regex::new(
            r"(?i)(?:^|[^a-z0-9])(?:previously(?:\s+on)?|last\s+time(?:\s+on)?|recap|story\s+so\s+far)(?:$|[^a-z0-9])",
        )
        .ok(),
        intro_ascii: Regex::new(
            r"(?i)(?:^|[^a-z0-9])(?:opening(?:\s+(?:credits|theme|song|sequence|title|titles))?|intro|main\s+titles?|title\s+sequence|op(?:\s*[0-9]{1,2})?)(?:$|[^a-z0-9])",
        )
        .ok(),
        outro_ascii: Regex::new(
            r"(?i)(?:^|[^a-z0-9])(?:ending(?:\s+(?:credits|theme|song|sequence))?|end\s+credits|closing(?:\s+(?:credits|theme))?|outro|staff\s+roll|credits|ed(?:\s*[0-9]{1,2})?)(?:$|[^a-z0-9])",
        )
        .ok(),
    })
}

const PREVIEW_CJK: &[&str] = &[
    "下集预告",
    "下集預告",
    "下回预告",
    "下回預告",
    "次回予告",
    "次回预告",
    "次回預告",
    "预告",
    "預告",
    "予告",
];
const RECAP_CJK: &[&str] = &[
    "前情提要",
    "前情回顾",
    "前情回顧",
    "上集回顾",
    "上集回顧",
    "剧情回顾",
    "劇情回顧",
    "前回のあらすじ",
    "あらすじ",
    "これまでのお話",
];
const INTRO_CJK: &[&str] = &[
    "片头曲",
    "片頭曲",
    "片头",
    "片頭",
    "前奏",
    "主题曲",
    "主題曲",
    "主題歌",
    "オープニング",
    "开场",
    "開場",
];
const OUTRO_CJK: &[&str] = &[
    "片尾曲",
    "片尾",
    "演职员表",
    "演職員表",
    "制作人员",
    "製作人員",
    "エンディング",
    "スタッフロール",
    "エンドロール",
    "クレジット",
    "谢幕",
    "謝幕",
];

/// 根据章节标题识别其跳过区间类型（支持中/英/日多语言与 `OP`/`ED` 简写）。
///
/// 使用词边界匹配，避免把 `Operation`、`Stop`、`Edited` 等普通英文词误判为 `OP`/`ED`。
pub fn classify_chapter_title(title: &str) -> Option<IntroSegmentKind> {
    let trimmed = title.trim();
    if trimmed.is_empty() {
        return None;
    }

    let m = matchers();

    // 1. 下集预告优先于片尾（例如 "Next Episode Preview"）
    if PREVIEW_CJK.iter().any(|kw| trimmed.contains(kw))
        || m.preview_ascii
            .as_ref()
            .is_some_and(|re| re.is_match(trimmed))
    {
        return Some(IntroSegmentKind::Preview);
    }

    // 2. 前情提要优先于片头（例如 "Previously On..."）
    if RECAP_CJK.iter().any(|kw| trimmed.contains(kw))
        || m.recap_ascii
            .as_ref()
            .is_some_and(|re| re.is_match(trimmed))
    {
        return Some(IntroSegmentKind::Recap);
    }

    // 3. 片头优先于片尾（例如 "Opening Credits" 必须识别为 Intro 而非 Outro）
    if INTRO_CJK.iter().any(|kw| trimmed.contains(kw))
        || m.intro_ascii
            .as_ref()
            .is_some_and(|re| re.is_match(trimmed))
    {
        return Some(IntroSegmentKind::Intro);
    }

    // 4. 片尾 / 演职员表
    if OUTRO_CJK.iter().any(|kw| trimmed.contains(kw))
        || m.outro_ascii
            .as_ref()
            .is_some_and(|re| re.is_match(trimmed))
    {
        return Some(IntroSegmentKind::Outro);
    }

    None
}

/// 从容器探测得到的 [`ChapterMark`] 列表自动识别片头、片尾、前情提要与下集预告。
///
/// - 当章节缺少 `end_ms` 时，自动按排序后下一章节的 `start_ms`（或 `total_duration_ms`）补全；
/// - 结合时长与相对位置启发式过滤误报（如片头须位于前 35% 且时长在 15s–240s 之间，片尾须靠近结尾）。
pub fn detect_intro_segments(
    chapters: &[ChapterMark],
    total_duration_ms: u64,
) -> Vec<IntroSegment> {
    if chapters.is_empty() {
        return Vec::new();
    }

    let mut sorted: Vec<&ChapterMark> = chapters.iter().collect();
    sorted.sort_by_key(|c| c.start_ms);

    let inferred_total =
        total_duration_ms.max(sorted.iter().filter_map(|c| c.end_ms).max().unwrap_or(0));

    let mut resolved = Vec::with_capacity(sorted.len());
    for (idx, chapter) in sorted.iter().enumerate() {
        let end_ms = chapter
            .end_ms
            .or_else(|| sorted.get(idx + 1).map(|next| next.start_ms))
            .unwrap_or(inferred_total);
        if end_ms > chapter.start_ms {
            resolved.push((chapter.title.as_str(), chapter.start_ms, end_ms));
        }
    }

    detect_intro_segments_from_tuples(&resolved, inferred_total)
}

/// 直接从 `(title, start_ms, end_ms)` 章节元组列表识别跳过区间。
pub fn detect_intro_segments_from_tuples(
    chapters: &[(&str, u64, u64)],
    total_duration_ms: u64,
) -> Vec<IntroSegment> {
    let mut best_by_kind: HashMap<IntroSegmentKind, IntroSegment> = HashMap::new();

    for &(title, start_ms, end_ms) in chapters {
        if end_ms <= start_ms {
            continue;
        }
        let Some(kind) = classify_chapter_title(title) else {
            continue;
        };
        let Some(confidence) = evaluate_heuristics(kind, start_ms, end_ms, total_duration_ms)
        else {
            continue;
        };

        let candidate = IntroSegment {
            kind,
            start_ms,
            end_ms,
            source: SOURCE_CHAPTER.to_string(),
            confidence,
        };

        match best_by_kind.get(&kind) {
            Some(existing) if existing.confidence > candidate.confidence => {}
            Some(existing) if (existing.confidence - candidate.confidence).abs() < f32::EPSILON => {
                let prefer_candidate = match kind {
                    IntroSegmentKind::Intro | IntroSegmentKind::Recap => {
                        candidate.start_ms < existing.start_ms
                    }
                    IntroSegmentKind::Outro | IntroSegmentKind::Preview => {
                        candidate.start_ms > existing.start_ms
                    }
                };
                if prefer_candidate {
                    best_by_kind.insert(kind, candidate);
                }
            }
            _ => {
                best_by_kind.insert(kind, candidate);
            }
        }
    }

    let mut out: Vec<IntroSegment> = best_by_kind.into_values().collect();
    out.sort_by_key(|seg| seg.start_ms);
    out
}

fn evaluate_heuristics(
    kind: IntroSegmentKind,
    start_ms: u64,
    end_ms: u64,
    total_duration_ms: u64,
) -> Option<f32> {
    let duration_ms = end_ms.saturating_sub(start_ms);

    match kind {
        IntroSegmentKind::Intro => {
            // 常见片头长度 15s–240s（番剧通常 85s–95s，美剧 20s–120s）
            if !(15_000..=240_000).contains(&duration_ms) {
                return None;
            }
            if total_duration_ms > 0 {
                // 片头须在全片前 35% 以内开始
                let max_start = total_duration_ms.saturating_mul(35) / 100;
                if start_ms > max_start {
                    return None;
                }
                let ideal_start = total_duration_ms.saturating_mul(25) / 100;
                if start_ms <= ideal_start && (30_000..=150_000).contains(&duration_ms) {
                    Some(0.95)
                } else {
                    Some(0.85)
                }
            } else {
                Some(0.82)
            }
        }
        IntroSegmentKind::Outro => {
            // 剧集/番剧片尾通常 15s–240s；长电影演职员表可达 15 分钟（占总长 <= 20%）
            let max_outro_ms = if total_duration_ms >= 3_600_000 {
                (total_duration_ms / 5).clamp(360_000, 900_000)
            } else {
                360_000
            };
            if duration_ms < 15_000 || duration_ms > max_outro_ms {
                return None;
            }
            if total_duration_ms > 0 {
                // 片尾须位于后半段靠近结尾（>= 55% 处开始）
                let min_start = total_duration_ms.saturating_mul(55) / 100;
                if start_ms < min_start {
                    return None;
                }
                let strong_start = total_duration_ms.saturating_mul(65) / 100;
                if start_ms >= strong_start && duration_ms <= 240_000 {
                    Some(0.95)
                } else {
                    Some(0.85)
                }
            } else {
                Some(0.82)
            }
        }
        IntroSegmentKind::Recap => {
            if !(5_000..=240_000).contains(&duration_ms) {
                return None;
            }
            if total_duration_ms > 0 {
                let max_start = total_duration_ms.saturating_mul(25) / 100;
                if start_ms > max_start {
                    return None;
                }
                Some(0.90)
            } else {
                Some(0.80)
            }
        }
        IntroSegmentKind::Preview => {
            if !(5_000..=180_000).contains(&duration_ms) {
                return None;
            }
            if total_duration_ms > 0 {
                let min_start = total_duration_ms.saturating_mul(65) / 100;
                if start_ms < min_start {
                    return None;
                }
                Some(0.90)
            } else {
                Some(0.80)
            }
        }
    }
}

/// 将 Jellyfin / Emby `MediaSegments`（含 Intro Skipper 插件）载荷归一化为统一的 [`IntroSegment`] 列表。
///
/// - 自动换算 `StartTicks`/`EndTicks`（10,000 ticks = 1 ms）、`StartSeconds`/`EndSeconds` 与 `StartMs`/`EndMs`；
/// - 忽略 `Commercial` / `Unknown` 等非跳过段以及非法时间范围（`end_ms <= start_ms`）。
pub fn normalize_media_segments(
    payloads: &[MediaSegmentPayload],
    source: &str,
) -> Vec<IntroSegment> {
    let source_name = if source.trim().is_empty() {
        SOURCE_JELLYFIN
    } else {
        source.trim()
    };

    let mut out = Vec::new();
    for item in payloads {
        let Some(kind) = IntroSegmentKind::parse(&item.segment_type) else {
            continue;
        };
        let Some(start_ms) = extract_ms(item.start_ms, item.start_ticks, item.start_seconds) else {
            continue;
        };
        let Some(end_ms) = extract_ms(item.end_ms, item.end_ticks, item.end_seconds) else {
            continue;
        };
        if end_ms <= start_ms {
            continue;
        }
        out.push(IntroSegment {
            kind,
            start_ms,
            end_ms,
            source: source_name.to_string(),
            confidence: 0.98,
        });
    }

    out.sort_by_key(|seg| seg.start_ms);
    out
}

fn extract_ms(ms: Option<u64>, ticks: Option<i64>, seconds: Option<f64>) -> Option<u64> {
    if let Some(v) = ms {
        return Some(v);
    }
    if let Some(t) = ticks {
        return (t >= 0).then_some((t as u64) / 10_000);
    }
    if let Some(s) = seconds {
        if s.is_finite() && s >= 0.0 {
            return Some((s * 1000.0).round() as u64);
        }
    }
    None
}

/// 将单集手动标记的 OP/ED 区间 `(start_ms, end_ms)` 传播为同季兄弟单集的候选 [`IntroSegment`]。
///
/// - 自动跳过源单集自身（`sibling.item_stable_id == source_item_stable_id`）；
/// - 对已知总时长的兄弟单集将 `[start_ms, end_ms]` 截断到 `[0, duration_ms]`；
/// - 若截断后 `end_ms <= start_ms`（例如超短特别篇）则安全跳过该集。
pub fn propagate_season_segment(
    source_item_stable_id: &str,
    kind: IntroSegmentKind,
    start_ms: u64,
    end_ms: u64,
    siblings: &[SeasonEpisodeSpec],
) -> Vec<PropagatedIntroSegment> {
    if end_ms <= start_ms {
        return Vec::new();
    }

    let mut out = Vec::new();
    for sibling in siblings {
        if sibling.item_stable_id == source_item_stable_id
            || sibling.item_stable_id.trim().is_empty()
        {
            continue;
        }

        let (clamped_start, clamped_end) = if sibling.duration_ms > 0 {
            (
                start_ms.min(sibling.duration_ms),
                end_ms.min(sibling.duration_ms),
            )
        } else {
            (start_ms, end_ms)
        };

        if clamped_end <= clamped_start {
            continue;
        }

        out.push(PropagatedIntroSegment {
            item_stable_id: sibling.item_stable_id.clone(),
            segment: IntroSegment {
                kind,
                start_ms: clamped_start,
                end_ms: clamped_end,
                source: SOURCE_SEASON_PROPAGATED.to_string(),
                confidence: 0.75,
            },
        });
    }

    out
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn classifies_multilingual_chapter_titles_without_false_positives() {
        // Intro variants
        for title in [
            "OP",
            "OP1",
            "OP 2 - Brave Shine",
            "Opening",
            "Opening Credits",
            "Intro",
            "Title Sequence",
            "片头",
            "片頭曲",
            "オープニング",
            "前奏",
        ] {
            assert_eq!(
                classify_chapter_title(title),
                Some(IntroSegmentKind::Intro),
                "expected Intro for {title:?}"
            );
        }

        // Outro variants
        for title in [
            "ED",
            "ED1",
            "Ending",
            "End Credits",
            "Ending Theme",
            "Credits",
            "Outro",
            "片尾",
            "片尾曲",
            "エンディング",
            "スタッフロール",
        ] {
            assert_eq!(
                classify_chapter_title(title),
                Some(IntroSegmentKind::Outro),
                "expected Outro for {title:?}"
            );
        }

        // Recap variants
        for title in [
            "Previously on",
            "Previously on Breaking Bad",
            "Recap",
            "前情提要",
            "上集回顾",
            "あらすじ",
            "前回のあらすじ",
        ] {
            assert_eq!(
                classify_chapter_title(title),
                Some(IntroSegmentKind::Recap),
                "expected Recap for {title:?}"
            );
        }

        // Preview variants
        for title in [
            "Next Episode",
            "Next Episode Preview",
            "Preview",
            "下集预告",
            "下集預告",
            "次回予告",
        ] {
            assert_eq!(
                classify_chapter_title(title),
                Some(IntroSegmentKind::Preview),
                "expected Preview for {title:?}"
            );
        }

        // Non-matches (false positive guard)
        for title in [
            "Operation Dawn",
            "Stop the Train",
            "Edited Scene",
            "Red Wedding",
            "Part A",
            "Part B",
            "Episode 01",
            "正片",
            "本編",
        ] {
            assert_eq!(
                classify_chapter_title(title),
                None,
                "expected None for {title:?}"
            );
        }
    }

    #[test]
    fn detects_anime_chapters_with_inferred_end_times_and_heuristics() {
        let total = 1_440_000; // 24 min anime episode
        let chapters = vec![
            ChapterMark {
                title: "前情提要".into(),
                start_ms: 0,
                end_ms: None,
            },
            ChapterMark {
                title: "オープニング".into(),
                start_ms: 45_000,
                end_ms: None,
            },
            ChapterMark {
                title: "Part A".into(),
                start_ms: 135_000,
                end_ms: None,
            },
            ChapterMark {
                title: "Part B".into(),
                start_ms: 720_000,
                end_ms: None,
            },
            ChapterMark {
                title: "ED - Anytime Anywhere".into(),
                start_ms: 1_310_000,
                end_ms: None,
            },
            ChapterMark {
                title: "次回予告".into(),
                start_ms: 1_400_000,
                end_ms: None,
            },
        ];

        let segments = detect_intro_segments(&chapters, total);
        assert_eq!(segments.len(), 4);

        assert_eq!(segments[0].kind, IntroSegmentKind::Recap);
        assert_eq!(segments[0].start_ms, 0);
        assert_eq!(segments[0].end_ms, 45_000);

        assert_eq!(segments[1].kind, IntroSegmentKind::Intro);
        assert_eq!(segments[1].start_ms, 45_000);
        assert_eq!(segments[1].end_ms, 135_000);
        assert!(segments[1].confidence >= 0.9);

        assert_eq!(segments[2].kind, IntroSegmentKind::Outro);
        assert_eq!(segments[2].start_ms, 1_310_000);
        assert_eq!(segments[2].end_ms, 1_400_000);

        assert_eq!(segments[3].kind, IntroSegmentKind::Preview);
        assert_eq!(segments[3].start_ms, 1_400_000);
        assert_eq!(segments[3].end_ms, 1_440_000);
    }

    #[test]
    fn rejects_intro_or_outro_violating_duration_or_position_heuristics() {
        let total = 1_440_000; // 24 min
        let bad = vec![
            // Intro too short (5s < 15s)
            ("OP", 0, 5_000),
            // Intro too long (600s > 240s)
            ("Opening", 10_000, 610_000),
            // Intro too late (at 70% > 35%)
            ("Intro", 1_000_000, 1_090_000),
            // Outro too early (at 10% < 55%)
            ("Ending", 140_000, 230_000),
        ];

        let segments = detect_intro_segments_from_tuples(&bad, total);
        assert!(segments.is_empty(), "got unexpected segments: {segments:?}");
    }

    #[test]
    fn normalizes_jellyfin_and_emby_media_segments() {
        let payloads = vec![
            MediaSegmentPayload {
                segment_type: "Intro".into(),
                start_ticks: Some(120_000_000), // 12,000 ms
                end_ticks: Some(1_020_000_000), // 102,000 ms
                ..Default::default()
            },
            MediaSegmentPayload {
                segment_type: "Outro".into(),
                start_seconds: Some(1320.5),
                end_seconds: Some(1410.0),
                ..Default::default()
            },
            MediaSegmentPayload {
                segment_type: "Commercial".into(),
                start_ticks: Some(500_000_000),
                end_ticks: Some(600_000_000),
                ..Default::default()
            },
            MediaSegmentPayload {
                segment_type: "Preview".into(),
                start_ms: Some(1_410_000),
                end_ms: Some(1_440_000),
                ..Default::default()
            },
        ];

        let normalized = normalize_media_segments(&payloads, SOURCE_JELLYFIN);
        assert_eq!(normalized.len(), 3);
        assert_eq!(normalized[0].kind, IntroSegmentKind::Intro);
        assert_eq!(normalized[0].start_ms, 12_000);
        assert_eq!(normalized[0].end_ms, 102_000);
        assert_eq!(normalized[0].source, SOURCE_JELLYFIN);

        assert_eq!(normalized[1].kind, IntroSegmentKind::Outro);
        assert_eq!(normalized[1].start_ms, 1_320_500);
        assert_eq!(normalized[1].end_ms, 1_410_000);

        assert_eq!(normalized[2].kind, IntroSegmentKind::Preview);
        assert_eq!(normalized[2].start_ms, 1_410_000);
        assert_eq!(normalized[2].end_ms, 1_440_000);
    }

    #[test]
    fn propagates_season_segment_with_clamping() {
        let siblings = vec![
            SeasonEpisodeSpec {
                item_stable_id: "tmdb:tv:100:s1e1".into(),
                duration_ms: 1_440_000,
            },
            SeasonEpisodeSpec {
                item_stable_id: "tmdb:tv:100:s1e2".into(),
                duration_ms: 1_440_000,
            },
            SeasonEpisodeSpec {
                item_stable_id: "tmdb:tv:100:s1e3".into(),
                duration_ms: 1_350_000, // shorter than outro end 1_410_000
            },
            SeasonEpisodeSpec {
                item_stable_id: "tmdb:tv:100:s1e4".into(),
                duration_ms: 600_000, // shorter than outro start 1_320_000 -> skipped
            },
            SeasonEpisodeSpec {
                item_stable_id: "tmdb:tv:100:s1e5".into(),
                duration_ms: 0, // unknown duration -> kept as-is
            },
        ];

        let propagated = propagate_season_segment(
            "tmdb:tv:100:s1e1",
            IntroSegmentKind::Outro,
            1_320_000,
            1_410_000,
            &siblings,
        );

        assert_eq!(propagated.len(), 3);
        assert_eq!(propagated[0].item_stable_id, "tmdb:tv:100:s1e2");
        assert_eq!(propagated[0].segment.start_ms, 1_320_000);
        assert_eq!(propagated[0].segment.end_ms, 1_410_000);
        assert_eq!(propagated[0].segment.source, SOURCE_SEASON_PROPAGATED);

        assert_eq!(propagated[1].item_stable_id, "tmdb:tv:100:s1e3");
        assert_eq!(propagated[1].segment.start_ms, 1_320_000);
        assert_eq!(propagated[1].segment.end_ms, 1_350_000);

        assert_eq!(propagated[2].item_stable_id, "tmdb:tv:100:s1e5");
        assert_eq!(propagated[2].segment.start_ms, 1_320_000);
        assert_eq!(propagated[2].segment.end_ms, 1_410_000);
    }

    #[test]
    fn static_chapter_regexes_all_compile() {
        let m = matchers();
        assert!(m.preview_ascii.is_some());
        assert!(m.recap_ascii.is_some());
        assert!(m.intro_ascii.is_some());
        assert!(m.outro_ascii.is_some());
    }
}
