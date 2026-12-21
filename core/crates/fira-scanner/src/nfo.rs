// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Kodi / Jellyfin / TinyMediaManager `.nfo` 本地元数据优先解析器（LIB-02）。

use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};

/// 解析后的 NFO 文档类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum NfoKind {
    /// `<movie>`。
    Movie,
    /// `<tvshow>`。
    TvShow,
    /// `<episodedetails>`。
    Episode,
}

/// 从 `.nfo` 提取的影视元数据。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ParsedNfo {
    /// 根节点类型。
    pub kind: Option<NfoKind>,
    /// 主标题。
    pub title: Option<String>,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0–10）。
    pub rating: Option<f32>,
    /// 季号（单集 NFO）。
    pub season: Option<u32>,
    /// 集号（单集 NFO）。
    pub episode: Option<u32>,
    /// TMDB ID。
    pub tmdb_id: Option<i64>,
    /// IMDb ID。
    pub imdb_id: Option<String>,
    /// Bangumi ID。
    pub bangumi_id: Option<i64>,
    /// 类型标签列表。
    pub genres: Vec<String>,
    /// 导演列表。
    pub directors: Vec<String>,
    /// 演员名称列表。
    pub actors: Vec<String>,
}

/// 解析 `.nfo` XML 文本。容错处理常见的非法尾随字符与空白。
pub fn parse_nfo(xml: &str) -> Option<ParsedNfo> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(true);

    let mut out = ParsedNfo::default();
    let mut stack: Vec<String> = Vec::new();
    let mut current_uniqueid_type: Option<String> = None;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_ascii_lowercase();
                if stack.is_empty() {
                    out.kind = match name.as_str() {
                        "movie" => Some(NfoKind::Movie),
                        "tvshow" => Some(NfoKind::TvShow),
                        "episodedetails" => Some(NfoKind::Episode),
                        _ => None,
                    };
                }
                if name == "uniqueid" {
                    current_uniqueid_type = e.attributes().flatten().find_map(|attr| {
                        let k = attr.key.as_ref().to_ascii_lowercase();
                        (k == "type").then(|| attr.value.as_ref().to_ascii_lowercase())
                    });
                }
                stack.push(name);
            }
            Ok(Event::Text(e)) => {
                let raw = e.into_inner();
                let text = quick_xml::escape::unescape(&raw)
                    .map(|s| s.trim().to_string())
                    .unwrap_or_else(|_| raw.trim().to_string());
                if text.is_empty() {
                    continue;
                }
                let tag = stack.last().map(String::as_str).unwrap_or_default();
                let parent = stack
                    .len()
                    .checked_sub(2)
                    .and_then(|i| stack.get(i))
                    .map(String::as_str);

                match (parent, tag) {
                    (Some("actor"), "name") => out.actors.push(text),
                    (Some("ratings") | Some("rating"), "value") => {
                        if out.rating.is_none() {
                            out.rating = text.parse::<f32>().ok();
                        }
                    }
                    (_, "title") if stack.len() == 2 => out.title = Some(text),
                    (_, "originaltitle") if stack.len() == 2 => out.original_title = Some(text),
                    (_, "year") if stack.len() == 2 => out.year = text.parse::<i32>().ok(),
                    (_, "plot") if stack.len() == 2 => out.overview = Some(text),
                    (_, "rating") if stack.len() == 2 && out.rating.is_none() => {
                        out.rating = text.parse::<f32>().ok();
                    }
                    (_, "season") if stack.len() == 2 => out.season = text.parse::<u32>().ok(),
                    (_, "episode") if stack.len() == 2 => out.episode = text.parse::<u32>().ok(),
                    (_, "tmdbid") => out.tmdb_id = text.parse::<i64>().ok(),
                    (_, "imdbid") => out.imdb_id = Some(text),
                    (_, "uniqueid") => match current_uniqueid_type.as_deref() {
                        Some("tmdb") => out.tmdb_id = text.parse::<i64>().ok(),
                        Some("imdb") => out.imdb_id = Some(text),
                        Some("bangumi" | "bgm") => out.bangumi_id = text.parse::<i64>().ok(),
                        _ => {}
                    },
                    (_, "genre") => out.genres.push(text),
                    (_, "director") => out.directors.push(text),
                    _ => {}
                }
            }
            Ok(Event::End(_)) => {
                if stack.last().map(String::as_str) == Some("uniqueid") {
                    current_uniqueid_type = None;
                }
                stack.pop();
            }
            Ok(Event::Eof) => break,
            Err(_) => return out.kind.map(|_| out),
            _ => {}
        }
    }

    out.kind.map(|_| out)
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn parses_jellyfin_movie_nfo() {
        let xml = r#"
        <?xml version="1.0" encoding="utf-8"?>
        <movie>
          <title>盗梦空间</title>
          <originaltitle>Inception</originaltitle>
          <year>2010</year>
          <rating>8.8</rating>
          <plot>进入梦境窃取潜意识机密。</plot>
          <uniqueid type="tmdb" default="true">27205</uniqueid>
          <uniqueid type="imdb">tt1375666</uniqueid>
          <genre>科幻</genre>
          <genre>悬疑</genre>
          <director>Christopher Nolan</director>
          <actor><name>Leonardo DiCaprio</name></actor>
        </movie>
        "#;
        let parsed = parse_nfo(xml).expect("valid nfo");
        assert_eq!(parsed.kind, Some(NfoKind::Movie));
        assert_eq!(parsed.title.as_deref(), Some("盗梦空间"));
        assert_eq!(parsed.original_title.as_deref(), Some("Inception"));
        assert_eq!(parsed.year, Some(2010));
        assert_eq!(parsed.tmdb_id, Some(27205));
        assert_eq!(parsed.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(parsed.genres, vec!["科幻", "悬疑"]);
        assert_eq!(parsed.actors, vec!["Leonardo DiCaprio"]);
    }
}
