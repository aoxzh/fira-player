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
    /// `<season>`。
    Season,
    /// `<episodedetails>`。
    Episode,
}

impl NfoKind {
    /// 返回标准 XML 根节点标签名。
    pub fn root_tag(self) -> &'static str {
        match self {
            Self::Movie => "movie",
            Self::TvShow => "tvshow",
            Self::Season => "season",
            Self::Episode => "episodedetails",
        }
    }
}

/// `<actor>` 节点的完整解析信息（含可选角色与头像缩略图 URL）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedNfoActor {
    /// 演员 / 出演者姓名。
    pub name: String,
    /// 饰演角色（可选）。
    pub role: Option<String>,
    /// 演员头像 / 缩略图 URL（`<actor><thumb>`）。
    pub thumb: Option<String>,
}

/// 从 `.nfo` 提取的影视元数据。
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ParsedNfo {
    /// 根节点类型。
    pub kind: Option<NfoKind>,
    /// 主标题。
    pub title: Option<String>,
    /// 排序标题（`<sorttitle>`）。
    #[serde(default)]
    pub sort_title: Option<String>,
    /// 原名。
    pub original_title: Option<String>,
    /// 宣传标语（`<tagline>`）。
    #[serde(default)]
    pub tagline: Option<String>,
    /// 发行番号 / 编号（`<num>`，Peach / Jellyfin / Kodi 扩展字段）。
    #[serde(default)]
    pub num: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 首映 / 播出日期（`YYYY-MM-DD`，来自 `<premiered>` / `<aired>` / `<releasedate>`）。
    #[serde(default)]
    pub premiered: Option<String>,
    /// 片长（分钟，来自 `<runtime>`）。
    #[serde(default)]
    pub runtime_minutes: Option<u32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0–10）。
    pub rating: Option<f32>,
    /// 分级 / 审查标签（`<mpaa>` 或 `<certification>`）。
    #[serde(default)]
    pub mpaa: Option<String>,
    /// 季号（单集或分季 NFO）。
    pub season: Option<u32>,
    /// 集号（单集 NFO）。
    pub episode: Option<u32>,
    /// TMDB ID。
    pub tmdb_id: Option<i64>,
    /// IMDb ID。
    pub imdb_id: Option<String>,
    /// Bangumi ID。
    pub bangumi_id: Option<i64>,
    /// TVDB ID。
    #[serde(default)]
    pub tvdb_id: Option<i64>,
    /// 出品方 / 制作公司列表（`<studio>`）。
    #[serde(default)]
    pub studios: Vec<String>,
    /// 制片商（`<maker>`）。
    #[serde(default)]
    pub maker: Option<String>,
    /// 发行厂牌（`<label>`）。
    #[serde(default)]
    pub label: Option<String>,
    /// 所属系列 / 合集名称（`<series>`、`<set><name>` 或裸 `<set>`）。
    #[serde(default)]
    pub series: Option<String>,
    /// 类型标签列表（`<genre>`）。
    pub genres: Vec<String>,
    /// 自定义标签列表（`<tag>`）。
    #[serde(default)]
    pub tags: Vec<String>,
    /// 导演列表。
    pub directors: Vec<String>,
    /// 编剧列表（`<credits>`）。
    #[serde(default)]
    pub writers: Vec<String>,
    /// 演员名称列表。
    pub actors: Vec<String>,
    /// 完整演员条目列表（包含 `<actor><thumb>` 头像地址与角色）。
    #[serde(default)]
    pub actor_details: Vec<ParsedNfoActor>,
    /// 海报 / 缩略图 URL 或相对路径列表（顶层 `<thumb>`，按 `aspect="poster"`/`""` 优先排序）。
    #[serde(default)]
    pub thumbs: Vec<String>,
    /// 透明 Logo URL 或相对路径列表（`<thumb aspect="clearlogo|logo">`）。
    #[serde(default)]
    pub clearlogos: Vec<String>,
    /// 横幅 / 背景图 URL 或相对路径列表（`<fanart><thumb>`）。
    #[serde(default)]
    pub fanarts: Vec<String>,
}

/// 解析 `.nfo` XML 文本。容错处理 UTF-8 BOM、非法尾随字符、XML 实体转义与 CDATA。
pub fn parse_nfo(xml: &str) -> Option<ParsedNfo> {
    let xml = xml.trim_start_matches('\u{feff}');
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);

    let mut out = ParsedNfo::default();
    let mut stack: Vec<String> = Vec::new();
    let mut current_uniqueid_type: Option<String> = None;
    let mut current_thumb_aspect: Option<String> = None;
    let mut current_rating_is_default = false;
    let mut has_default_rating = false;
    let mut fallback_outline: Option<String> = None;
    let mut current_actor: Option<ParsedNfoActor> = None;
    let mut current_text = String::new();
    let mut preferred_thumbs: Vec<String> = Vec::new();
    let mut secondary_thumbs: Vec<String> = Vec::new();
    let mut banner_thumbs: Vec<String> = Vec::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let name = e.name().as_ref().to_ascii_lowercase();
                if stack.is_empty() {
                    out.kind = match name.as_str() {
                        "movie" => Some(NfoKind::Movie),
                        "tvshow" => Some(NfoKind::TvShow),
                        "season" => Some(NfoKind::Season),
                        "episodedetails" => Some(NfoKind::Episode),
                        _ => None,
                    };
                }
                if name == "uniqueid" {
                    current_uniqueid_type = e.attributes().flatten().find_map(|attr| {
                        let k = attr.key.as_ref().to_ascii_lowercase();
                        (k == "type").then(|| attr.value.as_ref().to_ascii_lowercase())
                    });
                } else if name == "rating" {
                    current_rating_is_default = e.attributes().flatten().any(|attr| {
                        attr.key.as_ref().eq_ignore_ascii_case("default")
                            && attr.value.as_ref().eq_ignore_ascii_case("true")
                    });
                } else if name == "thumb" && stack.len() == 1 {
                    current_thumb_aspect = e.attributes().flatten().find_map(|attr| {
                        let k = attr.key.as_ref().to_ascii_lowercase();
                        (k == "aspect").then(|| attr.value.as_ref().trim().to_ascii_lowercase())
                    });
                } else if name == "actor" {
                    current_actor = Some(ParsedNfoActor::default());
                }
                current_text.clear();
                stack.push(name);
            }
            Ok(Event::Text(e)) => {
                let raw = e.into_inner();
                match quick_xml::escape::unescape(&raw) {
                    Ok(decoded) => current_text.push_str(&decoded),
                    Err(_) => current_text.push_str(&raw),
                }
            }
            Ok(Event::GeneralRef(e)) => {
                let name = e.into_inner();
                if let Some(resolved) = quick_xml::escape::resolve_xml_entity(&name) {
                    current_text.push_str(resolved);
                } else if let Some(ch) = resolve_numeric_entity(&name) {
                    current_text.push(ch);
                }
            }
            Ok(Event::CData(e)) => {
                current_text.push_str(&e.into_inner());
            }
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();

                if !text.is_empty() {
                    let tag = stack.last().map(String::as_str).unwrap_or_default();
                    let parent = stack
                        .len()
                        .checked_sub(2)
                        .and_then(|i| stack.get(i))
                        .map(String::as_str);

                    match (parent, tag) {
                        (Some("actor"), "name") => {
                            out.actors.push(text.clone());
                            if let Some(ref mut a) = current_actor {
                                a.name = text;
                            }
                        }
                        (Some("actor"), "role") => {
                            if let Some(ref mut a) = current_actor {
                                a.role = Some(text);
                            }
                        }
                        (Some("actor"), "thumb") => {
                            if let Some(ref mut a) = current_actor {
                                a.thumb = Some(text);
                            }
                        }
                        (Some("set"), "name") => {
                            if out.series.is_none() {
                                out.series = Some(text);
                            }
                        }
                        (Some("ratings") | Some("rating"), "value") => {
                            if let Ok(val) = text.parse::<f32>() {
                                if current_rating_is_default && !has_default_rating {
                                    out.rating = Some(val);
                                    has_default_rating = true;
                                } else if out.rating.is_none() {
                                    out.rating = Some(val);
                                }
                            }
                        }
                        (Some("fanart"), "thumb") => out.fanarts.push(text),
                        (_, "thumb") if stack.len() == 2 => match current_thumb_aspect.as_deref() {
                            None | Some("" | "poster") => preferred_thumbs.push(text),
                            Some("clearlogo" | "logo") => out.clearlogos.push(text),
                            Some("banner") => banner_thumbs.push(text),
                            Some(_) => secondary_thumbs.push(text),
                        },
                        (_, "title") if stack.len() == 2 => out.title = Some(text),
                        (_, "sorttitle") if stack.len() == 2 => out.sort_title = Some(text),
                        (_, "originaltitle") if stack.len() == 2 => {
                            out.original_title = Some(text);
                        }
                        (_, "tagline") if stack.len() == 2 => out.tagline = Some(text),
                        (_, "runtime") if stack.len() == 2 => {
                            if let Some(mins) = parse_runtime_minutes(&text) {
                                out.runtime_minutes = Some(mins);
                            }
                        }
                        (_, "year") if stack.len() == 2 => {
                            if let Ok(y) = text.parse::<i32>() {
                                if y > 1800 {
                                    out.year = Some(y);
                                }
                            }
                        }
                        (_, "premiered") if stack.len() == 2 => {
                            if out.year.is_none() {
                                out.year = parse_year_prefix(&text);
                            }
                            out.premiered = Some(text);
                        }
                        (_, "aired" | "releasedate")
                            if stack.len() == 2 && out.premiered.is_none() =>
                        {
                            if out.year.is_none() {
                                out.year = parse_year_prefix(&text);
                            }
                            out.premiered = Some(text);
                        }
                        (_, "releasedate") if stack.len() == 2 => {
                            if out.year.is_none() {
                                out.year = parse_year_prefix(&text);
                            }
                        }
                        (_, "plot") if stack.len() == 2 => out.overview = Some(text),
                        (_, "outline") if stack.len() == 2 && fallback_outline.is_none() => {
                            fallback_outline = Some(text);
                        }
                        (_, "rating") if stack.len() == 2 && out.rating.is_none() => {
                            out.rating = text.parse::<f32>().ok();
                        }
                        (_, "season" | "seasonnumber") if stack.len() == 2 => {
                            out.season = text.parse::<u32>().ok();
                        }
                        (_, "episode") if stack.len() == 2 => {
                            out.episode = text.parse::<u32>().ok();
                        }
                        (_, "tmdbid") => out.tmdb_id = text.parse::<i64>().ok(),
                        (_, "imdbid") => out.imdb_id = Some(text),
                        (_, "id") if stack.len() == 2 && out.imdb_id.is_none() => {
                            if text.to_ascii_lowercase().starts_with("tt") {
                                out.imdb_id = Some(text);
                            }
                        }
                        (_, "tvdbid") => out.tvdb_id = text.parse::<i64>().ok(),
                        (_, "uniqueid") => match current_uniqueid_type.as_deref() {
                            Some("tmdb" | "themoviedb") => out.tmdb_id = text.parse::<i64>().ok(),
                            Some("imdb") => out.imdb_id = Some(text),
                            Some("bangumi" | "bgm") => out.bangumi_id = text.parse::<i64>().ok(),
                            Some("tvdb") => out.tvdb_id = text.parse::<i64>().ok(),
                            _ => {}
                        },
                        (_, "genre") => out.genres.push(text),
                        (_, "tag") => out.tags.push(text),
                        (_, "studio") => out.studios.push(text),
                        (_, "maker") if stack.len() == 2 => out.maker = Some(text),
                        (_, "label") if stack.len() == 2 => out.label = Some(text),
                        (_, "series") if stack.len() == 2 => out.series = Some(text),
                        (_, "set") if stack.len() == 2 && out.series.is_none() => {
                            out.series = Some(text);
                        }
                        (_, "num") if stack.len() == 2 => out.num = Some(text),
                        (_, "mpaa" | "certification") if stack.len() == 2 && out.mpaa.is_none() => {
                            out.mpaa = Some(text);
                        }
                        (_, "director") => out.directors.push(text),
                        (_, "credits") => out.writers.push(text),
                        _ => {}
                    }
                }

                let closing = stack.last().map(String::as_str);
                if closing == Some("uniqueid") {
                    current_uniqueid_type = None;
                } else if closing == Some("rating") {
                    current_rating_is_default = false;
                } else if closing == Some("thumb") && stack.len() == 2 {
                    current_thumb_aspect = None;
                } else if closing == Some("actor") {
                    if let Some(actor) = current_actor.take() {
                        if !actor.name.is_empty() {
                            out.actor_details.push(actor);
                        }
                    }
                }
                stack.pop();
            }
            Ok(Event::Eof) => break,
            Err(_) => {
                finalize_nfo_thumbs(&mut out, preferred_thumbs, secondary_thumbs, banner_thumbs);
                if out.overview.is_none() {
                    out.overview = fallback_outline;
                }
                return out.kind.map(|_| out);
            }
            _ => {}
        }
    }

    finalize_nfo_thumbs(&mut out, preferred_thumbs, secondary_thumbs, banner_thumbs);
    if out.overview.is_none() {
        out.overview = fallback_outline;
    }
    out.kind.map(|_| out)
}

fn finalize_nfo_thumbs(
    out: &mut ParsedNfo,
    preferred: Vec<String>,
    secondary: Vec<String>,
    banners: Vec<String>,
) {
    out.thumbs.extend(preferred);
    out.thumbs.extend(secondary);
    out.thumbs.extend(banners);
}

fn parse_runtime_minutes(raw: &str) -> Option<u32> {
    let digits: String = raw
        .trim()
        .chars()
        .take_while(|c| c.is_ascii_digit())
        .collect();
    let mins = digits.parse::<u32>().ok()?;
    (mins > 0 && mins <= 10_000).then_some(mins)
}

fn parse_year_prefix(date_str: &str) -> Option<i32> {
    let prefix = date_str.trim().get(0..4)?;
    let year = prefix.parse::<i32>().ok()?;
    (1888..=2100).contains(&year).then_some(year)
}

fn resolve_numeric_entity(name: &str) -> Option<char> {
    let rest = name.strip_prefix('#')?;
    let code = if let Some(hex) = rest.strip_prefix(['x', 'X']) {
        u32::from_str_radix(hex, 16).ok()?
    } else {
        rest.parse::<u32>().ok()?
    };
    char::from_u32(code)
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
          <premiered>2010-07-16</premiered>
          <rating>8.8</rating>
          <plot>进入梦境窃取潜意识机密。</plot>
          <uniqueid type="tmdb" default="true">27205</uniqueid>
          <uniqueid type="imdb">tt1375666</uniqueid>
          <uniqueid type="tvdb">999</uniqueid>
          <genre>科幻</genre>
          <genre>悬疑</genre>
          <director>Christopher Nolan</director>
          <actor><name>Leonardo DiCaprio</name></actor>
          <thumb aspect="poster">https://example.invalid/poster.jpg</thumb>
          <fanart><thumb>https://example.invalid/fanart.jpg</thumb></fanart>
        </movie>
        "#;
        let parsed = parse_nfo(xml).expect("valid nfo");
        assert_eq!(parsed.kind, Some(NfoKind::Movie));
        assert_eq!(parsed.title.as_deref(), Some("盗梦空间"));
        assert_eq!(parsed.original_title.as_deref(), Some("Inception"));
        assert_eq!(parsed.year, Some(2010));
        assert_eq!(parsed.premiered.as_deref(), Some("2010-07-16"));
        assert_eq!(parsed.tmdb_id, Some(27205));
        assert_eq!(parsed.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(parsed.tvdb_id, Some(999));
        assert_eq!(parsed.genres, vec!["科幻", "悬疑"]);
        assert_eq!(parsed.actors, vec!["Leonardo DiCaprio"]);
        assert_eq!(parsed.thumbs, vec!["https://example.invalid/poster.jpg"]);
        assert_eq!(parsed.fanarts, vec!["https://example.invalid/fanart.jpg"]);
    }

    #[test]
    fn parses_xml_entities_and_season_nfo() {
        let xml = r#"<?xml version="1.0" encoding="utf-8" standalone="yes"?>
        <season>
          <seasonnumber>2</seasonnumber>
          <title>Tom &amp; Jerry &lt;Season 2&gt; &quot;Special&quot;</title>
          <plot><![CDATA[包含 <尖括号> 与 & 符号的剧情简介]]></plot>
        </season>"#;
        let parsed = parse_nfo(xml).expect("valid season nfo");
        assert_eq!(parsed.kind, Some(NfoKind::Season));
        assert_eq!(parsed.season, Some(2));
        assert_eq!(
            parsed.title.as_deref(),
            Some("Tom & Jerry <Season 2> \"Special\"")
        );
        assert_eq!(
            parsed.overview.as_deref(),
            Some("包含 <尖括号> 与 & 符号的剧情简介")
        );
    }

    #[test]
    fn parses_bom_legacy_id_themoviedb_outline_premiered_year_and_default_rating() {
        let xml = "\u{feff}<?xml version=\"1.0\" encoding=\"utf-8\"?>
        <movie>
          <title>Dune</title>
          <premiered>2021-10-22</premiered>
          <outline>A mythic and emotionally charged hero's journey.</outline>
          <id>tt1160419</id>
          <uniqueid type=\"themoviedb\">438631</uniqueid>
          <ratings>
            <rating name=\"rotten\" max=\"10\"><value>7.5</value></rating>
            <rating name=\"tmdb\" max=\"10\" default=\"true\"><value>8.1</value></rating>
          </ratings>
        </movie>";
        let parsed = parse_nfo(xml).expect("valid nfo");
        assert_eq!(parsed.title.as_deref(), Some("Dune"));
        assert_eq!(parsed.year, Some(2021));
        assert_eq!(
            parsed.overview.as_deref(),
            Some("A mythic and emotionally charged hero's journey.")
        );
        assert_eq!(parsed.imdb_id.as_deref(), Some("tt1160419"));
        assert_eq!(parsed.tmdb_id, Some(438_631));
        assert_eq!(parsed.rating, Some(8.1));
    }

    #[test]
    fn parses_extended_emby_kodi_tags_and_prefers_poster_aspect_thumb() {
        let xml = r#"<?xml version="1.0" encoding="utf-8"?>
        <movie>
          <title>The Dark Knight</title>
          <sorttitle>Batman 02</sorttitle>
          <tagline>Why So Serious?</tagline>
          <runtime>152 min</runtime>
          <releasedate>2008-07-18</releasedate>
          <set>The Dark Knight Collection</set>
          <credits>Jonathan Nolan</credits>
          <credits>Christopher Nolan</credits>
          <thumb aspect="banner">banner.jpg</thumb>
          <thumb aspect="clearlogo">logo.png</thumb>
          <thumb aspect="poster">poster.jpg</thumb>
          <thumb>fallback.jpg</thumb>
          <fanart><thumb>fanart.jpg</thumb></fanart>
        </movie>"#;
        let parsed = parse_nfo(xml).expect("valid extended nfo");
        assert_eq!(parsed.sort_title.as_deref(), Some("Batman 02"));
        assert_eq!(parsed.tagline.as_deref(), Some("Why So Serious?"));
        assert_eq!(parsed.runtime_minutes, Some(152));
        assert_eq!(parsed.premiered.as_deref(), Some("2008-07-18"));
        assert_eq!(parsed.year, Some(2008));
        assert_eq!(parsed.series.as_deref(), Some("The Dark Knight Collection"));
        assert_eq!(parsed.writers, vec!["Jonathan Nolan", "Christopher Nolan"]);
        assert_eq!(
            parsed.thumbs.first().map(String::as_str),
            Some("poster.jpg")
        );
        assert_eq!(parsed.clearlogos, vec!["logo.png"]);
        assert_eq!(parsed.fanarts, vec!["fanart.jpg"]);
    }
}
