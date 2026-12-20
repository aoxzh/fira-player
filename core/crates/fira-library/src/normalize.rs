// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 文本规范化：简繁归一（OpenCC）、汉字拼音与首字母、日文假名/罗马字（复用自 `moonmusic`）。

use ferrous_opencc::config::BuiltinConfig;
use ferrous_opencc::OpenCC;
use pinyin::ToPinyin;
use std::sync::OnceLock;
use wana_kana::ConvertJapanese;

fn converter() -> Option<&'static OpenCC> {
    static CONVERTER: OnceLock<Option<OpenCC>> = OnceLock::new();
    CONVERTER
        .get_or_init(|| OpenCC::from_config(BuiltinConfig::T2s).ok())
        .as_ref()
}

/// 繁体转简体（纯 ASCII 直接跳过）。
pub fn to_simplified(s: &str) -> String {
    if s.is_ascii() {
        return s.to_string();
    }
    match converter() {
        Some(opencc) => opencc.convert(s),
        None => s.to_string(),
    }
}

/// 去重与比较规范化键：简繁归一、小写、折叠空白。
pub fn norm_key(s: &str) -> String {
    to_simplified(s)
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

/// 排序键（移除英文冠词并将汉字转全拼）。
pub fn sort_key(s: &str) -> String {
    let lower = norm_key(s);
    for prefix in ["the ", "a ", "an "] {
        if let Some(rest) = lower.strip_prefix(prefix) {
            return pinyin_of(rest).to_lowercase();
        }
    }
    pinyin_of(&lower).to_lowercase()
}

/// 汉字转无声调全拼。
pub fn pinyin_of(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for c in s.chars() {
        match c.to_pinyin() {
            Some(p) => out.push_str(p.plain()),
            None => out.push(c),
        }
    }
    out
}

/// 汉字转拼音首字母。
pub fn initials_of(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c.to_pinyin() {
            Some(p) => out.push_str(p.first_letter()),
            None => out.push(c),
        }
    }
    out
}

fn contains_kana(s: &str) -> bool {
    s.chars()
        .any(|c| ('\u{3040}'..='\u{309F}').contains(&c) || ('\u{30A0}'..='\u{30FF}').contains(&c))
}

/// 日文假名转罗马字（Hepburn）。
pub fn kana_romaji_of(s: &str) -> String {
    if !contains_kana(s) {
        return String::new();
    }
    s.to_romaji().to_lowercase()
}

/// 日文假名统一转平假名。
pub fn to_hiragana_norm(s: &str) -> String {
    if !contains_kana(s) {
        return String::new();
    }
    s.to_hiragana().to_lowercase()
}

/// 构造写入 FTS5 `keys` 列的多语言搜索键。
pub fn search_keys(parts: &[&str]) -> String {
    let mut keys: Vec<String> = Vec::with_capacity(parts.len() * 4);
    for part in parts {
        let text = norm_key(part);
        if text.is_empty() {
            continue;
        }
        let full = pinyin_of(&text).to_lowercase();
        let initials = initials_of(&text).to_lowercase();
        let hira = to_hiragana_norm(&text);
        let romaji = kana_romaji_of(&text);
        for key in [text, full, initials, hira, romaji] {
            if !key.is_empty() && !keys.iter().any(|k| k == &key) {
                keys.push(key);
            }
        }
    }
    keys.join(" ")
}

/// 将用户输入展开为 FTS5 前缀查询表达式。
pub fn fts_query(input: &str) -> Option<String> {
    let text = norm_key(input);
    let mut groups: Vec<String> = Vec::new();
    let mut seen: Vec<String> = Vec::new();
    let hira = to_hiragana_norm(&text);
    let romaji = kana_romaji_of(&text);
    for variant in [
        text.clone(),
        pinyin_of(&text).to_lowercase(),
        initials_of(&text).to_lowercase(),
        hira,
        romaji,
    ] {
        if variant.is_empty() || seen.iter().any(|v| v == &variant) {
            continue;
        }
        seen.push(variant.clone());
        let terms: Vec<String> = variant
            .split(' ')
            .filter(|t| !t.is_empty() && t.chars().any(|c| c.is_alphanumeric()))
            .map(|t| format!("\"{}\"*", t.replace('"', "\"\"")))
            .collect();
        if !terms.is_empty() {
            groups.push(terms.join(" "));
        }
    }
    if groups.is_empty() {
        None
    } else {
        Some(groups.join(" OR "))
    }
}
