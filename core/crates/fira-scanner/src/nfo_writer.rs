// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 标准 Kodi / Jellyfin / TinyMediaManager 兼容 `.nfo` 写回器（ENR-03）。
//!
//! 默认遵循非破坏性原则：仅在用户显式开启写回时生成标准 UTF-8 XML，
//! 并通过「同目录临时文件 + 落盘同步 + 原子替换」写入，且支持 `overwrite = false` 保护已有 `.nfo`。

use crate::nfo::NfoKind;
use bytes::Bytes;
use fira_types::{ErrorCode, FiraError, Result};
use fira_vfs::{Vfs, VfsPath};
use serde::{Deserialize, Serialize};
use std::fmt::Write as _;
use std::fs::OpenOptions;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

/// 标准电影目录 NFO 文件名。
pub const MOVIE_NFO_FILENAME: &str = "movie.nfo";
/// 标准剧集根目录 NFO 文件名。
pub const TVSHOW_NFO_FILENAME: &str = "tvshow.nfo";
/// 标准分季目录 NFO 文件名。
pub const SEASON_NFO_FILENAME: &str = "season.nfo";

/// 标准 UTF-8 XML 声明头。
pub const XML_DECLARATION: &str = r#"<?xml version="1.0" encoding="utf-8" standalone="yes"?>"#;

/// 演员条目（兼容 Kodi / Jellyfin / TMM `<actor>` 结构）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NfoActor {
    /// 演员姓名。
    pub name: String,
    /// 饰演角色名（可选）。
    pub role: Option<String>,
    /// 排序序号（可选）。
    pub order: Option<u32>,
    /// 头像 URL（可选）。
    pub thumb: Option<String>,
}

/// 评分条目（兼容 Kodi `<ratings><rating>` 结构）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NfoRating {
    /// 评分来源名称（如 `tmdb`、`imdb`、`bangumi`、`default`）。
    pub name: String,
    /// 分值（通常 `0.0..=10.0`）。
    pub value: f32,
    /// 评价人数（可选）。
    pub votes: Option<u64>,
    /// 满分分值（默认 10）。
    pub max: Option<u32>,
    /// 是否为默认主评分。
    pub default: bool,
}

/// 海报 / 缩略图 / 背景图条目（`<thumb>` / `<fanart><thumb>`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NfoArtwork {
    /// 图片 URL 或相对路径。
    pub url: String,
    /// 画面类型（如 `poster`、`banner`、`clearlogo`、`thumb`）。
    pub aspect: Option<String>,
    /// 预览图 URL（可选）。
    pub preview: Option<String>,
    /// 关联季号（分季海报可选）。
    pub season: Option<u32>,
}

/// 统一的 NFO 文档写回载荷（支持 `movie.nfo`、`tvshow.nfo`、`season.nfo`、`<episode>.nfo`）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NfoDocument {
    /// 文档根节点类型。
    pub kind: NfoKind,
    /// 主标题。
    pub title: String,
    /// 原名（可选）。
    pub original_title: Option<String>,
    /// 排序标题（可选）。
    pub sort_title: Option<String>,
    /// 发行番号 / 编号（`<num>`，可选）。
    #[serde(default)]
    pub num: Option<String>,
    /// 剧情简介（可选）。
    pub plot: Option<String>,
    /// 宣传语（可选）。
    pub tagline: Option<String>,
    /// 内容分级（`<mpaa>`，如 `R18` / `NC-17`，可选）。
    #[serde(default)]
    pub mpaa: Option<String>,
    /// 认证分级（`<certification>`，可选）。
    #[serde(default)]
    pub certification: Option<String>,
    /// 年份（可选）。
    pub year: Option<i32>,
    /// 首映 / 播出日期（`YYYY-MM-DD`，电影/剧集/季输出 `<premiered>`，单集输出 `<aired>`）。
    pub premiered: Option<String>,
    /// 片长（分钟，可选）。
    pub runtime_minutes: Option<u32>,
    /// 季号（分季输出 `<seasonnumber>`，单集输出 `<season>`）。
    pub season: Option<u32>,
    /// 集号（单集输出 `<episode>`）。
    pub episode: Option<u32>,
    /// TMDB ID。
    pub tmdb_id: Option<i64>,
    /// IMDb ID（如 `tt1375666`）。
    pub imdb_id: Option<String>,
    /// Bangumi ID。
    pub bangumi_id: Option<i64>,
    /// TVDB ID。
    pub tvdb_id: Option<i64>,
    /// 综合评分（0–10，写入 `<rating>` 并作为无 `ratings` 时的默认评分）。
    pub rating: Option<f32>,
    /// 多源评分列表（写入 `<ratings>`）。
    pub ratings: Vec<NfoRating>,
    /// 类型标签列表（`<genre>`）。
    pub genres: Vec<String>,
    /// 出品方 / 制作公司列表（`<studio>`）。
    pub studios: Vec<String>,
    /// 制片商（`<maker>`，可选）。
    #[serde(default)]
    pub maker: Option<String>,
    /// 发行厂牌（`<label>`，可选）。
    #[serde(default)]
    pub label: Option<String>,
    /// 所属系列名称（`<series>`，可选）。
    #[serde(default)]
    pub series: Option<String>,
    /// 合集名称（`<set><name>`，可选；未填时若 `series` 非空则回退写入 `series`）。
    #[serde(default)]
    pub set_name: Option<String>,
    /// 自定义标签（`<tag>`）。
    pub tags: Vec<String>,
    /// 导演列表（`<director>`）。
    pub directors: Vec<String>,
    /// 编剧列表（`<credits>`）。
    pub writers: Vec<String>,
    /// 演员列表（`<actor>`）。
    pub actors: Vec<NfoActor>,
    /// 海报 / 缩略图列表（顶层 `<thumb>`）。
    pub thumbs: Vec<NfoArtwork>,
    /// 背景图 / 横幅剧照列表（`<fanart><thumb>`）。
    pub fanarts: Vec<NfoArtwork>,
}

impl NfoDocument {
    /// 创建电影 `movie.nfo` 文档骨架。
    pub fn movie(title: impl Into<String>) -> Self {
        Self::new(NfoKind::Movie, title)
    }

    /// 创建剧集 `tvshow.nfo` 文档骨架。
    pub fn tvshow(title: impl Into<String>) -> Self {
        Self::new(NfoKind::TvShow, title)
    }

    /// 创建分季 `season.nfo` 文档骨架。
    pub fn season(season_no: u32, title: impl Into<String>) -> Self {
        let mut doc = Self::new(NfoKind::Season, title);
        doc.season = Some(season_no);
        doc
    }

    /// 创建单集 `<episode>.nfo` 文档骨架。
    pub fn episode(season_no: u32, episode_no: u32, title: impl Into<String>) -> Self {
        let mut doc = Self::new(NfoKind::Episode, title);
        doc.season = Some(season_no);
        doc.episode = Some(episode_no);
        doc
    }

    fn new(kind: NfoKind, title: impl Into<String>) -> Self {
        Self {
            kind,
            title: title.into(),
            original_title: None,
            sort_title: None,
            num: None,
            plot: None,
            tagline: None,
            mpaa: None,
            certification: None,
            year: None,
            premiered: None,
            runtime_minutes: None,
            season: None,
            episode: None,
            tmdb_id: None,
            imdb_id: None,
            bangumi_id: None,
            tvdb_id: None,
            rating: None,
            ratings: Vec::new(),
            genres: Vec::new(),
            studios: Vec::new(),
            maker: None,
            label: None,
            series: None,
            set_name: None,
            tags: Vec::new(),
            directors: Vec::new(),
            writers: Vec::new(),
            actors: Vec::new(),
            thumbs: Vec::new(),
            fanarts: Vec::new(),
        }
    }
}

/// 原子写回 `.nfo` 的结果状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NfoWriteOutcome {
    /// 已原子写入新文件或覆盖旧文件。
    Written,
    /// 目标 `.nfo` 已存在且 `overwrite == false`，已安全跳过未改动原文件。
    SkippedExisting,
}

/// 根据视频文件名推导同目录同名 `.nfo` 文件名（如 `Ep01.mkv` -> `Ep01.nfo`）。
pub fn nfo_filename_for_video(video_file_name: &str) -> String {
    let stem = video_file_name
        .rsplit_once('.')
        .map(|(s, _)| s)
        .filter(|s| !s.is_empty())
        .unwrap_or(video_file_name);
    format!("{stem}.nfo")
}

/// 渲染标准 UTF-8 `.nfo` XML 文本（兼容 Kodi / Jellyfin / TinyMediaManager）。
pub fn render_nfo(doc: &NfoDocument) -> Result<String> {
    if doc.title.trim().is_empty() {
        return Err(FiraError::invalid(
            "NFO document requires a non-empty title",
        ));
    }

    let root = doc.kind.root_tag();
    let mut xml = String::with_capacity(1024);
    xml.push_str(XML_DECLARATION);
    xml.push('\n');
    let _ = writeln!(xml, "<{root}>");

    write_tag(&mut xml, 1, "title", &doc.title);
    if let Some(orig) = non_empty(&doc.original_title) {
        write_tag(&mut xml, 1, "originaltitle", orig);
    }
    if let Some(sort) = non_empty(&doc.sort_title) {
        write_tag(&mut xml, 1, "sorttitle", sort);
    }
    if let Some(num) = non_empty(&doc.num) {
        write_tag(&mut xml, 1, "num", num);
    }

    match doc.kind {
        NfoKind::Season => {
            if let Some(season) = doc.season {
                write_tag(&mut xml, 1, "seasonnumber", &season.to_string());
            }
        }
        NfoKind::Episode => {
            if let Some(season) = doc.season {
                write_tag(&mut xml, 1, "season", &season.to_string());
            }
            if let Some(episode) = doc.episode {
                write_tag(&mut xml, 1, "episode", &episode.to_string());
            }
        }
        NfoKind::Movie | NfoKind::TvShow => {}
    }

    // 评分：输出 Kodi 现代 <ratings> 与兼容旧版 <rating>
    let effective_rating = doc
        .rating
        .or_else(|| doc.ratings.iter().find(|r| r.default).map(|r| r.value))
        .or_else(|| doc.ratings.first().map(|r| r.value));

    if !doc.ratings.is_empty() {
        xml.push_str("  <ratings>\n");
        let any_default = doc.ratings.iter().any(|r| r.default);
        for (idx, r) in doc.ratings.iter().enumerate() {
            if !r.value.is_finite() {
                continue;
            }
            let max = r.max.unwrap_or(10);
            let is_default = r.default || (!any_default && idx == 0);
            let _ = writeln!(
                xml,
                "    <rating name=\"{}\" max=\"{max}\" default=\"{}\">",
                escape_xml_attr(&r.name),
                if is_default { "true" } else { "false" }
            );
            write_tag(&mut xml, 3, "value", &format_rating(r.value));
            if let Some(votes) = r.votes {
                write_tag(&mut xml, 3, "votes", &votes.to_string());
            }
            xml.push_str("    </rating>\n");
        }
        xml.push_str("  </ratings>\n");
    }
    if let Some(r) = effective_rating.filter(|v| v.is_finite()) {
        write_tag(&mut xml, 1, "rating", &format_rating(r));
    }

    if let Some(plot) = non_empty(&doc.plot) {
        write_tag(&mut xml, 1, "plot", plot);
    }
    if let Some(tagline) = non_empty(&doc.tagline) {
        write_tag(&mut xml, 1, "tagline", tagline);
    }
    if let Some(mpaa) = non_empty(&doc.mpaa) {
        write_tag(&mut xml, 1, "mpaa", mpaa);
    }
    if let Some(cert) = non_empty(&doc.certification) {
        write_tag(&mut xml, 1, "certification", cert);
    }
    if let Some(runtime) = doc.runtime_minutes.filter(|&m| m > 0) {
        write_tag(&mut xml, 1, "runtime", &runtime.to_string());
    }
    if let Some(year) = doc.year {
        write_tag(&mut xml, 1, "year", &year.to_string());
    }
    if let Some(premiered) = non_empty(&doc.premiered) {
        let date_tag = if doc.kind == NfoKind::Episode {
            "aired"
        } else {
            "premiered"
        };
        write_tag(&mut xml, 1, date_tag, premiered);
    }

    // 外部数据库唯一标识（按优先级选第一个作为 default="true"）
    let mut unique_ids: Vec<(&str, String)> = Vec::new();
    if let Some(id) = doc.tmdb_id {
        unique_ids.push(("tmdb", id.to_string()));
    }
    if let Some(id) = non_empty(&doc.imdb_id) {
        unique_ids.push(("imdb", id.to_string()));
    }
    if let Some(id) = doc.tvdb_id {
        unique_ids.push(("tvdb", id.to_string()));
    }
    if let Some(id) = doc.bangumi_id {
        unique_ids.push(("bangumi", id.to_string()));
    }
    for (idx, (id_type, value)) in unique_ids.iter().enumerate() {
        if idx == 0 {
            let _ = writeln!(
                xml,
                "  <uniqueid type=\"{id_type}\" default=\"true\">{}</uniqueid>",
                escape_xml_text(value)
            );
        } else {
            let _ = writeln!(
                xml,
                "  <uniqueid type=\"{id_type}\">{}</uniqueid>",
                escape_xml_text(value)
            );
        }
    }

    for genre in &doc.genres {
        if !genre.trim().is_empty() {
            write_tag(&mut xml, 1, "genre", genre.trim());
        }
    }
    for tag in &doc.tags {
        if !tag.trim().is_empty() {
            write_tag(&mut xml, 1, "tag", tag.trim());
        }
    }
    for studio in &doc.studios {
        if !studio.trim().is_empty() {
            write_tag(&mut xml, 1, "studio", studio.trim());
        }
    }
    if let Some(maker) = non_empty(&doc.maker) {
        write_tag(&mut xml, 1, "maker", maker);
    }
    if let Some(label) = non_empty(&doc.label) {
        write_tag(&mut xml, 1, "label", label);
    }
    if let Some(series) = non_empty(&doc.series) {
        write_tag(&mut xml, 1, "series", series);
    }
    if let Some(set_name) = non_empty(&doc.set_name).or_else(|| non_empty(&doc.series)) {
        xml.push_str("  <set>\n");
        write_tag(&mut xml, 2, "name", set_name);
        xml.push_str("  </set>\n");
    }
    for director in &doc.directors {
        if !director.trim().is_empty() {
            write_tag(&mut xml, 1, "director", director.trim());
        }
    }
    for writer in &doc.writers {
        if !writer.trim().is_empty() {
            write_tag(&mut xml, 1, "credits", writer.trim());
        }
    }

    for actor in &doc.actors {
        if actor.name.trim().is_empty() {
            continue;
        }
        xml.push_str("  <actor>\n");
        write_tag(&mut xml, 2, "name", actor.name.trim());
        if let Some(role) = non_empty(&actor.role) {
            write_tag(&mut xml, 2, "role", role);
        }
        if let Some(order) = actor.order {
            write_tag(&mut xml, 2, "order", &order.to_string());
        }
        if let Some(thumb) = non_empty(&actor.thumb) {
            write_tag(&mut xml, 2, "thumb", thumb);
        }
        xml.push_str("  </actor>\n");
    }

    for thumb in &doc.thumbs {
        if thumb.url.trim().is_empty() {
            continue;
        }
        write_artwork_thumb(&mut xml, 1, thumb);
    }

    let valid_fanarts: Vec<&NfoArtwork> = doc
        .fanarts
        .iter()
        .filter(|f| !f.url.trim().is_empty())
        .collect();
    if !valid_fanarts.is_empty() {
        xml.push_str("  <fanart>\n");
        for fanart in valid_fanarts {
            write_artwork_thumb(&mut xml, 2, fanart);
        }
        xml.push_str("  </fanart>\n");
    }

    let _ = writeln!(xml, "</{root}>");
    Ok(xml)
}

/// 便捷渲染 `movie.nfo`（确保根节点为 `<movie>`）。
pub fn render_movie_nfo(doc: &NfoDocument) -> Result<String> {
    let mut cloned = doc.clone();
    cloned.kind = NfoKind::Movie;
    render_nfo(&cloned)
}

/// 便捷渲染 `tvshow.nfo`（确保根节点为 `<tvshow>`）。
pub fn render_tvshow_nfo(doc: &NfoDocument) -> Result<String> {
    let mut cloned = doc.clone();
    cloned.kind = NfoKind::TvShow;
    render_nfo(&cloned)
}

/// 便捷渲染 `season.nfo`（确保根节点为 `<season>`）。
pub fn render_season_nfo(doc: &NfoDocument) -> Result<String> {
    let mut cloned = doc.clone();
    cloned.kind = NfoKind::Season;
    render_nfo(&cloned)
}

/// 便捷渲染 `<episode>.nfo`（确保根节点为 `<episodedetails>`）。
pub fn render_episode_nfo(doc: &NfoDocument) -> Result<String> {
    let mut cloned = doc.clone();
    cloned.kind = NfoKind::Episode;
    render_nfo(&cloned)
}

/// 安全原子写入本机 `.nfo` 文件：
///
/// - 当 `overwrite == false` 且目标已存在时立即返回 [`NfoWriteOutcome::SkippedExisting`]，绝不覆写用户已有 `.nfo`；
/// - 先写入同目录唯一临时文件并 `sync_all()` 刷盘，再通过原子替换/链接落位，避免断电或中断产生半截损坏 XML。
pub fn write_nfo_atomic(path: &Path, xml: &str, overwrite: bool) -> Result<NfoWriteOutcome> {
    if !overwrite && path.exists() {
        return Ok(NfoWriteOutcome::SkippedExisting);
    }

    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(parent)?;

    let tmp_path = unique_temp_path(parent, path);
    let write_res = (|| -> std::io::Result<()> {
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&tmp_path)?;
        file.write_all(xml.as_bytes())?;
        file.sync_all()?;
        Ok(())
    })();

    if let Err(err) = write_res {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(FiraError::from(err));
    }

    if !overwrite {
        // 优先使用 hard_link 实现无竞态的非覆写落位；若文件系统不支持硬链接再回退检查 + rename。
        match std::fs::hard_link(&tmp_path, path) {
            Ok(()) => {
                let _ = std::fs::remove_file(&tmp_path);
                return Ok(NfoWriteOutcome::Written);
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                let _ = std::fs::remove_file(&tmp_path);
                return Ok(NfoWriteOutcome::SkippedExisting);
            }
            Err(_) => {
                if path.exists() {
                    let _ = std::fs::remove_file(&tmp_path);
                    return Ok(NfoWriteOutcome::SkippedExisting);
                }
            }
        }
    }

    if let Err(err) = std::fs::rename(&tmp_path, path) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(FiraError::from(err));
    }

    Ok(NfoWriteOutcome::Written)
}

/// 通过可写 [`Vfs`] 原子写回 `.nfo`（支持 SMB / WebDAV / SFTP / 本机），同样遵守 `overwrite` 保护。
pub async fn write_nfo_vfs(
    vfs: &dyn Vfs,
    path: &VfsPath,
    xml: &str,
    overwrite: bool,
) -> Result<NfoWriteOutcome> {
    if !vfs.capabilities().writable {
        return Err(FiraError::new(
            ErrorCode::PermissionDenied,
            "target VFS is read-only; cannot write NFO sidecar",
        ));
    }
    if !overwrite && vfs.stat(path).await.is_ok() {
        return Ok(NfoWriteOutcome::SkippedExisting);
    }
    vfs.write_atomic(path, Bytes::copy_from_slice(xml.as_bytes()))
        .await?;
    Ok(NfoWriteOutcome::Written)
}

fn unique_temp_path(parent: &Path, target: &Path) -> PathBuf {
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let seq = SEQ.fetch_add(1, Ordering::Relaxed);
    let base = target
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("sidecar.nfo");
    parent.join(format!(".{base}.{}.{seq}.fira.tmp", std::process::id()))
}

fn non_empty(opt: &Option<String>) -> Option<&str> {
    opt.as_deref().map(str::trim).filter(|s| !s.is_empty())
}

fn format_rating(val: f32) -> String {
    let rounded = (f64::from(val) * 10.0).round() / 10.0;
    format!("{rounded:.1}")
}

fn write_tag(buf: &mut String, indent_level: usize, tag: &str, value: &str) {
    for _ in 0..indent_level {
        buf.push_str("  ");
    }
    let _ = writeln!(buf, "<{tag}>{}</{tag}>", escape_xml_text(value));
}

fn write_artwork_thumb(buf: &mut String, indent_level: usize, art: &NfoArtwork) {
    for _ in 0..indent_level {
        buf.push_str("  ");
    }
    buf.push_str("<thumb");
    if let Some(aspect) = non_empty(&art.aspect) {
        let _ = write!(buf, " aspect=\"{}\"", escape_xml_attr(aspect));
    }
    if let Some(season) = art.season {
        let _ = write!(buf, " type=\"season\" season=\"{season}\"");
    }
    if let Some(preview) = non_empty(&art.preview) {
        let _ = write!(buf, " preview=\"{}\"", escape_xml_attr(preview));
    }
    let _ = writeln!(buf, ">{}</thumb>", escape_xml_text(art.url.trim()));
}

/// 转义 XML 1.0 文本内容，并剥离非法的低位控制字符。
pub fn escape_xml_text(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            c if is_valid_xml_char(c) => out.push(c),
            _ => {}
        }
    }
    out
}

/// 转义 XML 1.0 属性值内容。
pub fn escape_xml_attr(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&apos;"),
            c if is_valid_xml_char(c) => out.push(c),
            _ => {}
        }
    }
    out
}

fn is_valid_xml_char(c: char) -> bool {
    matches!(c, '\u{9}' | '\u{A}' | '\u{D}' | '\u{20}'..='\u{D7FF}' | '\u{E000}'..='\u{FFFD}' | '\u{10000}'..='\u{10FFFF}')
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::nfo::parse_nfo;

    #[test]
    fn roundtrip_movie_nfo_with_special_chars_and_cjk() {
        let mut doc = NfoDocument::movie("盗梦空间 & 梦中梦 <IMAX>");
        doc.original_title = Some("Inception: \"Dream\" & 'Reality'".into());
        doc.year = Some(2010);
        doc.premiered = Some("2010-07-16".into());
        doc.runtime_minutes = Some(148);
        doc.plot = Some("进入梦境 <第一层 & 第二层> 窃取潜意识机密。".into());
        doc.rating = Some(8.8);
        doc.ratings = vec![NfoRating {
            name: "tmdb".into(),
            value: 8.8,
            votes: Some(36_000),
            max: Some(10),
            default: true,
        }];
        doc.tmdb_id = Some(27205);
        doc.imdb_id = Some("tt1375666".into());
        doc.tvdb_id = Some(4242);
        doc.bangumi_id = Some(10086);
        doc.genres = vec!["科幻".into(), "悬疑 & 惊悚".into()];
        doc.directors = vec!["Christopher Nolan".into()];
        doc.actors = vec![
            NfoActor {
                name: "Leonardo DiCaprio".into(),
                role: Some("Dom Cobb".into()),
                order: Some(0),
                thumb: Some("https://image.tmdb.org/t/p/w500/leo.jpg".into()),
            },
            NfoActor {
                name: "渡辺謙".into(),
                role: Some("Saito".into()),
                order: Some(1),
                thumb: None,
            },
        ];
        doc.thumbs = vec![NfoArtwork {
            url: "https://image.tmdb.org/t/p/original/poster.jpg?a=1&b=2".into(),
            aspect: Some("poster".into()),
            preview: Some("https://image.tmdb.org/t/p/w342/poster.jpg".into()),
            season: None,
        }];
        doc.fanarts = vec![NfoArtwork {
            url: "https://image.tmdb.org/t/p/original/backdrop.jpg".into(),
            aspect: None,
            preview: None,
            season: None,
        }];

        let xml = render_movie_nfo(&doc).expect("render movie nfo");
        assert!(xml.starts_with(XML_DECLARATION));
        assert!(xml.contains("&amp;"));
        assert!(xml.contains("&lt;IMAX&gt;"));

        let parsed = parse_nfo(&xml).expect("parse roundtrip movie");
        assert_eq!(parsed.kind, Some(NfoKind::Movie));
        assert_eq!(parsed.title.as_deref(), Some("盗梦空间 & 梦中梦 <IMAX>"));
        assert_eq!(
            parsed.original_title.as_deref(),
            Some("Inception: \"Dream\" & 'Reality'")
        );
        assert_eq!(parsed.year, Some(2010));
        assert_eq!(parsed.premiered.as_deref(), Some("2010-07-16"));
        assert_eq!(
            parsed.overview.as_deref(),
            Some("进入梦境 <第一层 & 第二层> 窃取潜意识机密。")
        );
        assert_eq!(parsed.rating, Some(8.8));
        assert_eq!(parsed.tmdb_id, Some(27205));
        assert_eq!(parsed.imdb_id.as_deref(), Some("tt1375666"));
        assert_eq!(parsed.tvdb_id, Some(4242));
        assert_eq!(parsed.bangumi_id, Some(10086));
        assert_eq!(parsed.genres, vec!["科幻", "悬疑 & 惊悚"]);
        assert_eq!(parsed.directors, vec!["Christopher Nolan"]);
        assert_eq!(parsed.actors, vec!["Leonardo DiCaprio", "渡辺謙"]);
        assert_eq!(
            parsed.thumbs,
            vec!["https://image.tmdb.org/t/p/original/poster.jpg?a=1&b=2"]
        );
        assert_eq!(
            parsed.fanarts,
            vec!["https://image.tmdb.org/t/p/original/backdrop.jpg"]
        );
    }

    #[test]
    fn roundtrip_tvshow_season_and_episode_nfos() {
        // tvshow.nfo
        let mut show = NfoDocument::tvshow("葬送的芙莉莲");
        show.original_title = Some("葬送のフリーレン".into());
        show.year = Some(2023);
        show.premiered = Some("2023-09-29".into());
        show.bangumi_id = Some(400_602);
        show.tmdb_id = Some(209_867);
        show.tvdb_id = Some(424_536);
        show.rating = Some(9.1);
        show.genres = vec!["奇幻".into(), "冒险".into()];
        let show_xml = render_tvshow_nfo(&show).expect("tvshow xml");
        let parsed_show = parse_nfo(&show_xml).expect("parsed tvshow");
        assert_eq!(parsed_show.kind, Some(NfoKind::TvShow));
        assert_eq!(parsed_show.title.as_deref(), Some("葬送的芙莉莲"));
        assert_eq!(parsed_show.bangumi_id, Some(400_602));
        assert_eq!(parsed_show.tmdb_id, Some(209_867));
        assert_eq!(parsed_show.tvdb_id, Some(424_536));

        // season.nfo
        let mut season = NfoDocument::season(1, "第 1 季");
        season.year = Some(2023);
        season.premiered = Some("2023-09-29".into());
        season.plot = Some("勇者一行打倒魔王之后的旅程。".into());
        let season_xml = render_season_nfo(&season).expect("season xml");
        assert!(season_xml.contains("<seasonnumber>1</seasonnumber>"));
        let parsed_season = parse_nfo(&season_xml).expect("parsed season");
        assert_eq!(parsed_season.kind, Some(NfoKind::Season));
        assert_eq!(parsed_season.season, Some(1));
        assert_eq!(parsed_season.title.as_deref(), Some("第 1 季"));

        // <episode>.nfo
        let mut ep = NfoDocument::episode(1, 3, "杀人魔法");
        ep.premiered = Some("2023-09-29".into());
        ep.plot = Some("芙莉莲与菲伦面对封印解除的魔族。".into());
        ep.rating = Some(8.9);
        ep.tmdb_id = Some(4_567_890);
        let ep_xml = render_episode_nfo(&ep).expect("episode xml");
        assert!(ep_xml.contains("<episodedetails>"));
        assert!(ep_xml.contains("<aired>2023-09-29</aired>"));
        let parsed_ep = parse_nfo(&ep_xml).expect("parsed episode");
        assert_eq!(parsed_ep.kind, Some(NfoKind::Episode));
        assert_eq!(parsed_ep.season, Some(1));
        assert_eq!(parsed_ep.episode, Some(3));
        assert_eq!(parsed_ep.title.as_deref(), Some("杀人魔法"));
        assert_eq!(parsed_ep.premiered.as_deref(), Some("2023-09-29"));
        assert_eq!(parsed_ep.rating, Some(8.9));
    }

    #[test]
    fn atomic_write_respects_overwrite_guard_and_leaves_no_temp_files() {
        let dir = std::env::temp_dir().join(format!("fira_nfo_atomic_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        let target = dir.join(MOVIE_NFO_FILENAME);
        let original = render_movie_nfo(&NfoDocument::movie("原始标题")).expect("render 1");
        let updated = render_movie_nfo(&NfoDocument::movie("覆盖标题")).expect("render 2");

        // 首次写入成功
        let first = write_nfo_atomic(&target, &original, false).expect("first write");
        assert_eq!(first, NfoWriteOutcome::Written);
        assert_eq!(std::fs::read_to_string(&target).expect("read 1"), original);

        // overwrite = false 不得覆写已有 NFO
        let second = write_nfo_atomic(&target, &updated, false).expect("skip write");
        assert_eq!(second, NfoWriteOutcome::SkippedExisting);
        assert_eq!(std::fs::read_to_string(&target).expect("read 2"), original);

        // overwrite = true 原子覆盖
        let third = write_nfo_atomic(&target, &updated, true).expect("overwrite");
        assert_eq!(third, NfoWriteOutcome::Written);
        assert_eq!(std::fs::read_to_string(&target).expect("read 3"), updated);

        // 目录内不应残留任何临时文件
        let entries: Vec<_> = std::fs::read_dir(&dir)
            .expect("readdir")
            .filter_map(|e| e.ok())
            .collect();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].file_name(), MOVIE_NFO_FILENAME);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn derives_episode_nfo_filename_from_video() {
        assert_eq!(
            nfo_filename_for_video("Frieren - S01E03 [1080p].mkv"),
            "Frieren - S01E03 [1080p].nfo"
        );
    }

    #[tokio::test]
    async fn vfs_write_nfo_respects_overwrite_guard() {
        let dir = std::env::temp_dir().join(format!("fira_nfo_vfs_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("mkdir");

        let vfs = fira_vfs::LocalVfs::new(&dir).expect("local vfs");
        let path = VfsPath::parse(TVSHOW_NFO_FILENAME).expect("vfs path");
        let xml1 = render_tvshow_nfo(&NfoDocument::tvshow("第一版")).expect("xml1");
        let xml2 = render_tvshow_nfo(&NfoDocument::tvshow("第二版")).expect("xml2");

        assert_eq!(
            write_nfo_vfs(&vfs, &path, &xml1, false)
                .await
                .expect("write 1"),
            NfoWriteOutcome::Written
        );
        assert_eq!(
            write_nfo_vfs(&vfs, &path, &xml2, false)
                .await
                .expect("skip"),
            NfoWriteOutcome::SkippedExisting
        );
        assert_eq!(
            write_nfo_vfs(&vfs, &path, &xml2, true)
                .await
                .expect("overwrite"),
            NfoWriteOutcome::Written
        );

        let final_xml = std::fs::read_to_string(dir.join(TVSHOW_NFO_FILENAME)).expect("read");
        assert_eq!(final_xml, xml2);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn roundtrips_extended_peach_mhti_nfo_fields() {
        let mut doc = NfoDocument::movie("Sample Studio Feature");
        doc.num = Some("SSIS-123".into());
        doc.year = Some(2025);
        doc.premiered = Some("2025-02-14".into());
        doc.mpaa = Some("R18".into());
        doc.certification = Some("JP-18+".into());
        doc.studios = vec!["Studio Alpha".into()];
        doc.maker = Some("Maker One".into());
        doc.label = Some("Label Prime".into());
        doc.series = Some("Collector Series".into());
        doc.tags = vec!["Subtitled".into(), "4K".into()];
        doc.actors = vec![NfoActor {
            name: "Performer A".into(),
            role: Some("Lead".into()),
            order: Some(0),
            thumb: Some("https://example.invalid/actor-a.jpg".into()),
        }];

        let xml = render_movie_nfo(&doc).expect("render extended nfo");
        assert!(xml.contains("<num>SSIS-123</num>"));
        assert!(xml.contains("<maker>Maker One</maker>"));
        assert!(xml.contains("<label>Label Prime</label>"));
        assert!(xml.contains("<series>Collector Series</series>"));
        assert!(xml.contains("<set>\n    <name>Collector Series</name>\n  </set>"));
        assert!(xml.contains("<mpaa>R18</mpaa>"));
        assert!(xml.contains("<certification>JP-18+</certification>"));
        assert!(xml.contains("<thumb>https://example.invalid/actor-a.jpg</thumb>"));

        let parsed = crate::nfo::parse_nfo(&xml).expect("parse extended nfo");
        assert_eq!(parsed.num.as_deref(), Some("SSIS-123"));
        assert_eq!(parsed.studios, vec!["Studio Alpha"]);
        assert_eq!(parsed.maker.as_deref(), Some("Maker One"));
        assert_eq!(parsed.label.as_deref(), Some("Label Prime"));
        assert_eq!(parsed.series.as_deref(), Some("Collector Series"));
        assert_eq!(parsed.tags, vec!["Subtitled", "4K"]);
        assert_eq!(parsed.mpaa.as_deref(), Some("R18"));
        assert_eq!(parsed.actors, vec!["Performer A"]);
        assert_eq!(parsed.actor_details.len(), 1);
        assert_eq!(
            parsed.actor_details[0].thumb.as_deref(),
            Some("https://example.invalid/actor-a.jpg")
        );
    }
}
