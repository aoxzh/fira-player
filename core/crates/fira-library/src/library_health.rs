// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 媒体库健康检查与重复片源检测清理（复用自 Lekis LIB-10 / LIB-11）。

use crate::db::DbResultExt;
use crate::normalize::norm_key;
use crate::Library;
use fira_types::{MediaItemId, Result, SourceId};
use rusqlite::params;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 库健康问题类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HealthIssueKind {
    /// 缺少海报图片。
    MissingPoster,
    /// 未命中任何外部元数据（无 TMDB / IMDb / Bangumi ID 且无简介）。
    UnmatchedMetadata,
    /// 本地源文件不存在或孤立片目无关联文件。
    MissingFile,
    /// 光盘原盘条目（Blu-ray BDMV 文件夹或蓝光/DVD ISO 镜像）。
    OpticalDisc,
}

/// 媒体库健康总览。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct HealthSummary {
    /// 电影与剧集总数（不含单集行）。
    pub total_items: u64,
    /// 重复影片分组数。
    pub duplicate_group_count: u64,
    /// 缺少海报的条目数。
    pub missing_poster_count: u64,
    /// 未匹配元数据的条目数。
    pub unmatched_metadata_count: u64,
    /// 失效本地文件或无文件孤立条目数。
    pub missing_file_count: u64,
    /// 光盘原盘条目数（Blu-ray BDMV 文件夹与 ISO 镜像）。
    pub optical_disc_count: u64,
}

/// 重复影片组内的单个版本。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DuplicateVideoEntry {
    /// 媒体条目 ID。
    pub item_id: MediaItemId,
    /// 文件表 ID。
    pub file_id: i64,
    /// 所属媒体源 ID。
    pub source_id: SourceId,
    /// 所属媒体源名称。
    pub source_name: String,
    /// 标题。
    pub title: String,
    /// 源内相对路径。
    pub path: String,
    /// 容器格式。
    pub container: String,
    /// 分辨率标签（如 `4K` / `1080p`）。
    pub resolution_badge: Option<String>,
    /// HDR 标签（如 `DV` / `HDR10`）。
    pub hdr_badge: Option<String>,
    /// 视频编码（如 `hevc` / `av1`）。
    pub video_codec: Option<String>,
    /// 文件大小（字节）。
    pub size_bytes: u64,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 质量分。
    pub quality_score: i64,
    /// 是否推荐保留（每组恰好一个）。
    pub suggested_keep: bool,
}

impl DuplicateVideoEntry {
    fn keep_rank(&self) -> (u8, u8, i64, u64) {
        let res_rank = match self.resolution_badge.as_deref() {
            Some("8K") => 5,
            Some("4K") => 4,
            Some("1080p") => 3,
            Some("720p") => 2,
            Some(_) => 1,
            None => 0,
        };
        let hdr_rank = match self.hdr_badge.as_deref() {
            Some("DV" | "DoVi") => 4,
            Some("HDR10+") => 3,
            Some("HDR10" | "HDR" | "HLG") => 2,
            _ => 0,
        };
        (res_rank, hdr_rank, self.quality_score, self.size_bytes)
    }
}

/// 一组重复影片版本。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DuplicateVideoGroup {
    /// 分组键。
    pub key: String,
    /// 代表标题。
    pub title: String,
    /// 年份（如有）。
    pub year: Option<i32>,
    /// 推荐保留的文件 ID。
    pub keep_file_id: i64,
    /// 所有版本（按画质降序）。
    pub entries: Vec<DuplicateVideoEntry>,
}

/// 单条库健康问题记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HealthIssueItem {
    /// 问题分类。
    pub kind: HealthIssueKind,
    /// 媒体条目 ID。
    pub item_id: MediaItemId,
    /// 关联文件 ID（若有）。
    pub file_id: Option<i64>,
    /// 所属媒体源 ID（若有）。
    pub source_id: Option<SourceId>,
    /// 标题。
    pub title: String,
    /// 年份（如有）。
    pub year: Option<i32>,
    /// 文件路径或定位信息。
    pub path: String,
    /// 问题说明。
    pub detail: String,
}

/// 完整的媒体库健康诊断报告（`LIB-10`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LibraryHealthReport {
    /// 各项健康指标总览。
    pub summary: HealthSummary,
    /// 重复影片分组列表。
    pub duplicate_groups: Vec<DuplicateVideoGroup>,
    /// 失效或不可达的本地文件与孤立条目。
    pub missing_files: Vec<HealthIssueItem>,
    /// 缺少海报封面的条目。
    pub missing_posters: Vec<HealthIssueItem>,
    /// 未匹配外部元数据的条目。
    pub unmatched_metadata: Vec<HealthIssueItem>,
    /// 光盘原盘（BDMV 文件夹 / 蓝光与 DVD ISO 镜像）清单。
    pub optical_discs: Vec<HealthIssueItem>,
}

/// 待删除文件的元数据定位信息（供核心层决定是否同步删除磁盘/NAS 文件）。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaFileRef {
    /// 文件表 ID。
    pub file_id: i64,
    /// 所属媒体源 ID。
    pub source_id: SourceId,
    /// 源内相对路径。
    pub path: String,
}

#[derive(Debug)]
struct RawDupRow {
    item_id: i64,
    kind: String,
    title: String,
    year: Option<i32>,
    season_no: Option<i64>,
    episode_no: Option<i64>,
    tmdb_id: Option<i64>,
    imdb_id: Option<String>,
    bangumi_id: Option<i64>,
    file_id: i64,
    source_id: i64,
    source_name: String,
    path: String,
    container: String,
    width: Option<i64>,
    height: Option<i64>,
    hdr_type: String,
    video_codec: Option<String>,
    size_bytes: u64,
    duration_ms: u64,
    quality_score: i64,
    item_res: Option<String>,
    item_hdr: Option<String>,
    item_codec: Option<String>,
}

fn derive_resolution_badge(
    width: Option<i64>,
    height: Option<i64>,
    fallback: Option<String>,
) -> Option<String> {
    if let Some(h) = height.or_else(|| width.map(|w| w * 9 / 16)) {
        if h >= 4000 {
            return Some("8K".into());
        }
        if h >= 2000 {
            return Some("4K".into());
        }
        if h >= 1000 {
            return Some("1080p".into());
        }
        if h >= 700 {
            return Some("720p".into());
        }
        if h > 0 {
            return Some(format!("{h}p"));
        }
    }
    fallback
}

fn derive_hdr_badge(hdr_type: &str, fallback: Option<String>) -> Option<String> {
    match hdr_type.to_ascii_lowercase().as_str() {
        "dovi" | "dv" | "dolby_vision" => Some("DV".into()),
        "hdr10plus" | "hdr10+" => Some("HDR10+".into()),
        "hdr10" => Some("HDR10".into()),
        "hlg" => Some("HLG".into()),
        "" | "sdr" => fallback,
        other => Some(other.to_ascii_uppercase()),
    }
}

fn duplicate_group_key(row: &RawDupRow) -> String {
    if row.kind == "episode" {
        let base = if let Some(id) = row.tmdb_id {
            format!("tmdb:{id}")
        } else if let Some(id) = row.bangumi_id {
            format!("bgm:{id}")
        } else {
            norm_key(&row.title)
        };
        return format!(
            "ep:{base}:s{}:e{}",
            row.season_no.unwrap_or(0),
            row.episode_no.unwrap_or(0)
        );
    }
    if let Some(id) = row.tmdb_id {
        return format!("movie:tmdb:{id}");
    }
    if let Some(ref imdb) = row.imdb_id {
        if !imdb.trim().is_empty() {
            return format!("movie:imdb:{}", imdb.trim().to_ascii_lowercase());
        }
    }
    if let Some(id) = row.bangumi_id {
        return format!("movie:bgm:{id}");
    }
    format!(
        "movie:title:{}:{}",
        norm_key(&row.title),
        row.year.unwrap_or(0)
    )
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum LocalFileStatus {
    Exists,
    RootUnreachable,
    FileMissing,
}

fn check_local_file_status(addresses_json: &str, rel_path: &str) -> LocalFileStatus {
    let addrs: Vec<String> = serde_json::from_str(addresses_json).unwrap_or_default();
    let Some(base) = addrs.first().map(|s| s.trim()).filter(|s| !s.is_empty()) else {
        return LocalFileStatus::RootUnreachable;
    };
    let root = std::path::PathBuf::from(base);
    if !root.exists() {
        return LocalFileStatus::RootUnreachable;
    }
    let mut full = root;
    for seg in rel_path.split(['/', '\\']).filter(|s| !s.is_empty()) {
        full.push(seg);
    }
    if full.exists() {
        LocalFileStatus::Exists
    } else {
        LocalFileStatus::FileMissing
    }
}

fn collect_optical_disc_issues(conn: &rusqlite::Connection) -> Result<Vec<HealthIssueItem>> {
    let mut stmt = conn
        .prepare(
            "SELECT mf.id, mf.source_id, mf.path, mf.container,
                    mf.width, mf.height, mf.hdr_type,
                    s.name, s.kind,
                    mi.id, mi.title, mi.year, mi.resolution_badge, mi.hdr_badge
             FROM media_file mf
             JOIN source s ON s.id = mf.source_id
             LEFT JOIN media_item_file mif ON mif.file_id = mf.id
             LEFT JOIN media_item mi ON mi.id = mif.item_id
             WHERE LOWER(mf.container) IN ('bdmv', 'bdmv_iso', 'iso')
                OR LOWER(mf.path) LIKE '%.bdmv'
                OR LOWER(mf.path) LIKE '%.mpls'
                OR LOWER(mf.path) LIKE '%.iso'
             ORDER BY mf.id DESC",
        )
        .db()?;

    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, Option<i64>>(4)?,
                r.get::<_, Option<i64>>(5)?,
                r.get::<_, String>(6)?,
                r.get::<_, String>(7)?,
                r.get::<_, String>(8)?,
                r.get::<_, Option<i64>>(9)?,
                r.get::<_, Option<String>>(10)?,
                r.get::<_, Option<i32>>(11)?,
                r.get::<_, Option<String>>(12)?,
                r.get::<_, Option<String>>(13)?,
            ))
        })
        .db()?;

    let mut out = Vec::new();
    for row in rows {
        let (
            file_id,
            source_id,
            path,
            container,
            width,
            height,
            hdr_type,
            source_name,
            source_kind,
            item_id,
            title,
            year,
            item_res,
            item_hdr,
        ) = row.db()?;
        let lower_container = container.to_ascii_lowercase();
        let lower_path = path.to_ascii_lowercase();
        let kind_label = if lower_container == "bdmv"
            || lower_path.ends_with(".bdmv")
            || lower_path.ends_with(".mpls")
        {
            "Blu-ray BDMV folder"
        } else if lower_container == "bdmv_iso" {
            if source_kind == "local" {
                "Blu-ray UDF ISO image"
            } else {
                "Remote Blu-ray ISO image (mount share or extract BDMV for menus)"
            }
        } else if source_kind == "local" {
            "Optical disc ISO image"
        } else {
            "Remote optical disc ISO image (mount share or extract BDMV for menus)"
        };

        let mut tags = Vec::new();
        if let Some(res) = derive_resolution_badge(width, height, item_res) {
            tags.push(res);
        }
        if let Some(hdr) = derive_hdr_badge(&hdr_type, item_hdr) {
            tags.push(hdr);
        }
        if !source_name.trim().is_empty() {
            tags.push(source_name);
        }
        let detail = if tags.is_empty() {
            kind_label.to_string()
        } else {
            format!("{kind_label} ({})", tags.join(" · "))
        };

        out.push(HealthIssueItem {
            kind: HealthIssueKind::OpticalDisc,
            item_id: MediaItemId(item_id.unwrap_or(0)),
            file_id: Some(file_id),
            source_id: Some(SourceId(source_id)),
            title: title.unwrap_or_else(|| path.clone()),
            year,
            path,
            detail,
        });
    }
    Ok(out)
}

fn collect_missing_file_issues(conn: &rusqlite::Connection) -> Result<Vec<HealthIssueItem>> {
    let mut out = Vec::new();
    // 1. 本地源中磁盘上已不存在或根目录不可达的文件
    let mut stmt = conn
        .prepare(
            "SELECT mf.id, mf.source_id, mf.path, s.addresses_json,
                    mi.id, mi.title, mi.year
             FROM media_file mf
             JOIN source s ON s.id = mf.source_id
             LEFT JOIN media_item_file mif ON mif.file_id = mf.id
             LEFT JOIN media_item mi ON mi.id = mif.item_id
             WHERE s.kind = 'local'
             ORDER BY mf.id DESC",
        )
        .db()?;
    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, Option<i64>>(4)?,
                r.get::<_, Option<String>>(5)?,
                r.get::<_, Option<i32>>(6)?,
            ))
        })
        .db()?;
    for row in rows {
        let (file_id, source_id, path, addrs_json, item_id, title, year) = row.db()?;
        let detail = match check_local_file_status(&addrs_json, &path) {
            LocalFileStatus::Exists => continue,
            LocalFileStatus::RootUnreachable => {
                "Local source folder unreachable (drive disconnected?)"
            }
            LocalFileStatus::FileMissing => "Local file missing on disk",
        };
        out.push(HealthIssueItem {
            kind: HealthIssueKind::MissingFile,
            item_id: MediaItemId(item_id.unwrap_or(0)),
            file_id: Some(file_id),
            source_id: Some(SourceId(source_id)),
            title: title.unwrap_or_else(|| path.clone()),
            year,
            path,
            detail: detail.into(),
        });
    }

    // 2. 没有任何文件关联的孤立电影 / 单集条目
    let mut orphan_stmt = conn
        .prepare(
            "SELECT mi.id, mi.title, mi.year, mi.kind
             FROM media_item mi
             WHERE mi.kind IN ('movie', 'episode')
               AND NOT EXISTS (SELECT 1 FROM media_item_file mif WHERE mif.item_id = mi.id)
             ORDER BY mi.id DESC",
        )
        .db()?;
    let orphans = orphan_stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<i32>>(2)?,
                r.get::<_, String>(3)?,
            ))
        })
        .db()?;
    for row in orphans {
        let (item_id, title, year, kind) = row.db()?;
        out.push(HealthIssueItem {
            kind: HealthIssueKind::MissingFile,
            item_id: MediaItemId(item_id),
            file_id: None,
            source_id: None,
            title,
            year,
            path: String::new(),
            detail: format!("Orphan {kind} entry without media file"),
        });
    }
    Ok(out)
}

fn collect_duplicate_groups(conn: &rusqlite::Connection) -> Result<Vec<DuplicateVideoGroup>> {
    let mut stmt = conn
        .prepare(
            "SELECT mi.id, mi.kind, mi.title, mi.year, mi.season_no, mi.episode_no,
                    mi.tmdb_id, mi.imdb_id, mi.bangumi_id,
                    mf.id, mf.source_id, s.name, mf.path, mf.container,
                    mf.width, mf.height, mf.hdr_type, mf.video_codec,
                    mf.size, mf.duration_ms, mif.quality_score,
                    mi.resolution_badge, mi.hdr_badge, mi.video_codec
             FROM media_item_file mif
             JOIN media_item mi ON mi.id = mif.item_id
             JOIN media_file mf ON mf.id = mif.file_id
             JOIN source s ON s.id = mf.source_id
             WHERE mi.kind IN ('movie', 'episode')
             ORDER BY mi.id ASC, mf.id ASC",
        )
        .db()?;

    let rows = stmt
        .query_map([], |r| {
            Ok(RawDupRow {
                item_id: r.get(0)?,
                kind: r.get(1)?,
                title: r.get(2)?,
                year: r.get(3)?,
                season_no: r.get(4)?,
                episode_no: r.get(5)?,
                tmdb_id: r.get(6)?,
                imdb_id: r.get(7)?,
                bangumi_id: r.get(8)?,
                file_id: r.get(9)?,
                source_id: r.get(10)?,
                source_name: r.get(11)?,
                path: r.get(12)?,
                container: r.get(13)?,
                width: r.get(14)?,
                height: r.get(15)?,
                hdr_type: r.get(16)?,
                video_codec: r.get(17)?,
                size_bytes: r.get::<_, i64>(18)?.max(0) as u64,
                duration_ms: r.get::<_, i64>(19)?.max(0) as u64,
                quality_score: r.get(20)?,
                item_res: r.get(21)?,
                item_hdr: r.get(22)?,
                item_codec: r.get(23)?,
            })
        })
        .db()?;

    let mut grouped: BTreeMap<String, (Option<i32>, Vec<DuplicateVideoEntry>)> = BTreeMap::new();
    for r in rows {
        let row = r.db()?;
        let key = duplicate_group_key(&row);
        let year = row.year;
        let entry = DuplicateVideoEntry {
            item_id: MediaItemId(row.item_id),
            file_id: row.file_id,
            source_id: SourceId(row.source_id),
            source_name: row.source_name,
            title: row.title,
            path: row.path,
            container: row.container,
            resolution_badge: derive_resolution_badge(row.width, row.height, row.item_res),
            hdr_badge: derive_hdr_badge(&row.hdr_type, row.item_hdr),
            video_codec: row.video_codec.or(row.item_codec),
            size_bytes: row.size_bytes,
            duration_ms: row.duration_ms,
            quality_score: row.quality_score,
            suggested_keep: false,
        };
        let bucket = grouped.entry(key).or_insert_with(|| (year, Vec::new()));
        if bucket.0.is_none() {
            bucket.0 = year;
        }
        bucket.1.push(entry);
    }

    let mut out = Vec::new();
    for (key, (year, mut entries)) in grouped {
        if entries.len() < 2 {
            continue;
        }
        entries.sort_by(|a, b| {
            b.keep_rank()
                .cmp(&a.keep_rank())
                .then_with(|| a.file_id.cmp(&b.file_id))
        });
        entries[0].suggested_keep = true;
        let keep_file_id = entries[0].file_id;
        let title = entries[0].title.clone();
        out.push(DuplicateVideoGroup {
            key,
            title,
            year,
            keep_file_id,
            entries,
        });
    }
    out.sort_by_key(|a| a.title.to_lowercase());
    Ok(out)
}

impl Library {
    /// 获取媒体库健康总览。
    pub async fn health_summary(&self) -> Result<HealthSummary> {
        self.read(|conn| {
            let total_items: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item WHERE kind IN ('movie', 'series')",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let missing_poster_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item
                         WHERE kind IN ('movie', 'series')
                           AND (poster_path IS NULL OR TRIM(poster_path) = '')",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let unmatched_metadata_count: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM media_item
                         WHERE kind IN ('movie', 'series')
                           AND tmdb_id IS NULL AND imdb_id IS NULL AND bangumi_id IS NULL
                           AND (overview IS NULL OR TRIM(overview) = '')",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let duplicate_group_count = collect_duplicate_groups(conn)?.len() as u64;
            let missing_file_count = collect_missing_file_issues(conn)?.len() as u64;
            let optical_disc_count = collect_optical_disc_issues(conn)?.len() as u64;
            Ok(HealthSummary {
                total_items: total_items.max(0) as u64,
                duplicate_group_count,
                missing_poster_count: missing_poster_count.max(0) as u64,
                unmatched_metadata_count: unmatched_metadata_count.max(0) as u64,
                missing_file_count,
                optical_disc_count,
            })
        })
        .await
    }

    /// 生成完整的媒体库健康诊断报告（一次性返回总览、重复组、失效文件、缺失海报、未匹配元数据与光盘/BDMV 条目）。
    pub async fn health_report(&self, limit: u32) -> Result<LibraryHealthReport> {
        let summary = self.health_summary().await?;
        let duplicate_groups = self.health_duplicates().await?;
        let missing_files = self
            .health_issues(HealthIssueKind::MissingFile, limit)
            .await?;
        let missing_posters = self
            .health_issues(HealthIssueKind::MissingPoster, limit)
            .await?;
        let unmatched_metadata = self
            .health_issues(HealthIssueKind::UnmatchedMetadata, limit)
            .await?;
        let optical_discs = self
            .health_issues(HealthIssueKind::OpticalDisc, limit)
            .await?;
        Ok(LibraryHealthReport {
            summary,
            duplicate_groups,
            missing_files,
            missing_posters,
            unmatched_metadata,
            optical_discs,
        })
    }

    /// 列出全部重复影片分组（按画质推荐保留版本）。
    pub async fn health_duplicates(&self) -> Result<Vec<DuplicateVideoGroup>> {
        self.read(collect_duplicate_groups).await
    }

    /// 按分类列出媒体库健康问题条目。
    pub async fn health_issues(
        &self,
        kind: HealthIssueKind,
        limit: u32,
    ) -> Result<Vec<HealthIssueItem>> {
        let limit = i64::from(limit.clamp(1, 500));
        self.read(move |conn| match kind {
                HealthIssueKind::MissingFile => {
                    let mut list = collect_missing_file_issues(conn)?;
                    list.truncate(limit as usize);
                    Ok(list)
                }
                HealthIssueKind::OpticalDisc => {
                    let mut list = collect_optical_disc_issues(conn)?;
                    list.truncate(limit as usize);
                    Ok(list)
                }
                HealthIssueKind::MissingPoster => {
                    let mut stmt = conn
                        .prepare(
                            "SELECT mi.id, mi.title, mi.year,
                                    COALESCE((SELECT mf.path FROM media_item_file mif
                                              JOIN media_file mf ON mf.id = mif.file_id
                                              WHERE mif.item_id = mi.id LIMIT 1), '')
                             FROM media_item mi
                             WHERE mi.kind IN ('movie', 'series')
                               AND (mi.poster_path IS NULL OR TRIM(mi.poster_path) = '')
                             ORDER BY mi.added_at DESC
                             LIMIT ?1",
                        )
                        .db()?;
                    let rows = stmt
                        .query_map(params![limit], |r| {
                            Ok(HealthIssueItem {
                                kind: HealthIssueKind::MissingPoster,
                                item_id: MediaItemId(r.get(0)?),
                                file_id: None,
                                source_id: None,
                                title: r.get(1)?,
                                year: r.get(2)?,
                                path: r.get(3)?,
                                detail: "Missing poster artwork".into(),
                            })
                        })
                        .db()?;
                    let mut out = Vec::new();
                    for row in rows {
                        out.push(row.db()?);
                    }
                    Ok(out)
                }
                HealthIssueKind::UnmatchedMetadata => {
                    let mut stmt = conn
                        .prepare(
                            "SELECT mi.id, mi.title, mi.year,
                                    COALESCE((SELECT mf.path FROM media_item_file mif
                                              JOIN media_file mf ON mf.id = mif.file_id
                                              WHERE mif.item_id = mi.id LIMIT 1), '')
                             FROM media_item mi
                             WHERE mi.kind IN ('movie', 'series')
                               AND mi.tmdb_id IS NULL AND mi.imdb_id IS NULL AND mi.bangumi_id IS NULL
                               AND (mi.overview IS NULL OR TRIM(mi.overview) = '')
                             ORDER BY mi.added_at DESC
                             LIMIT ?1",
                        )
                        .db()?;
                    let rows = stmt
                        .query_map(params![limit], |r| {
                            Ok(HealthIssueItem {
                                kind: HealthIssueKind::UnmatchedMetadata,
                                item_id: MediaItemId(r.get(0)?),
                                file_id: None,
                                source_id: None,
                                title: r.get(1)?,
                                year: r.get(2)?,
                                path: r.get(3)?,
                                detail: "Unmatched TMDB / IMDb / Bangumi metadata".into(),
                            })
                        })
                        .db()?;
                    let mut out = Vec::new();
                    for row in rows {
                        out.push(row.db()?);
                    }
                    Ok(out)
                }
            })
            .await
    }

    /// 查找指定文件记录的所属源和相对路径。
    pub async fn get_media_file_ref(&self, file_id: i64) -> Result<Option<MediaFileRef>> {
        self.read(move |conn| {
            let mut stmt = conn
                .prepare("SELECT id, source_id, path FROM media_file WHERE id = ?1")
                .db()?;
            let mut rows = stmt.query(params![file_id]).db()?;
            if let Some(row) = rows.next().db()? {
                Ok(Some(MediaFileRef {
                    file_id: row.get(0).db()?,
                    source_id: SourceId(row.get(1).db()?),
                    path: row.get(2).db()?,
                }))
            } else {
                Ok(None)
            }
        })
        .await
    }

    /// 从资料库移除指定文件记录；若其所属电影/单集已无剩余文件，则同时清理孤立条目。
    pub async fn remove_media_file(&self, file_id: i64) -> Result<bool> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let affected_items: Vec<i64> = {
                let mut stmt = tx
                    .prepare("SELECT item_id FROM media_item_file WHERE file_id = ?1")
                    .db()?;
                let rows = stmt.query_map(params![file_id], |r| r.get(0)).db()?;
                let mut ids = Vec::new();
                for r in rows {
                    ids.push(r.db()?);
                }
                ids
            };

            let deleted = tx
                .execute("DELETE FROM media_file WHERE id = ?1", params![file_id])
                .db()?;

            let mut affected_parents = std::collections::HashSet::new();
            for item_id in affected_items {
                let remaining: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![item_id],
                        |r| r.get(0),
                    )
                    .db()?;
                if remaining == 0 {
                    let parent_id: Option<i64> = tx
                        .query_row(
                            "SELECT parent_id FROM media_item WHERE id = ?1",
                            params![item_id],
                            |r| r.get(0),
                        )
                        .ok()
                        .flatten();
                    if let Some(pid) = parent_id {
                        affected_parents.insert(pid);
                    }
                    tx.execute(
                        "DELETE FROM search_index WHERE item_id = ?1",
                        params![item_id],
                    )
                    .db()?;
                    tx.execute(
                        "DELETE FROM media_item WHERE id = ?1 AND kind IN ('movie', 'episode', 'other')",
                        params![item_id],
                    )
                    .db()?;
                }
            }
            for parent_id in affected_parents {
                let remaining_children: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item WHERE parent_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                let remaining_files: i64 = tx
                    .query_row(
                        "SELECT COUNT(*) FROM media_item_file WHERE item_id = ?1",
                        params![parent_id],
                        |r| r.get(0),
                    )
                    .db()?;
                if remaining_children == 0 && remaining_files == 0 {
                    tx.execute(
                        "DELETE FROM search_index WHERE item_id = ?1",
                        params![parent_id],
                    )
                    .db()?;
                    tx.execute(
                        "DELETE FROM media_item WHERE id = ?1 AND kind = 'series'",
                        params![parent_id],
                    )
                    .db()?;
                }
            }
            tx.commit().db()?;
            Ok(deleted > 0)
        })
        .await
    }

    /// 清理所有已失效的本地文件与孤立条目，返回清理条数。
    pub async fn prune_missing_files(&self) -> Result<u64> {
        let issues = self
            .health_issues(HealthIssueKind::MissingFile, 500)
            .await?;
        let mut removed = 0u64;
        for issue in issues {
            if let Some(fid) = issue.file_id {
                if self.remove_media_file(fid).await? {
                    removed += 1;
                }
            } else if issue.item_id.0 > 0 {
                let id = issue.item_id.0;
                let deleted = self
                    .write(move |conn| {
                        conn.execute("DELETE FROM search_index WHERE item_id = ?1", params![id])
                            .db()?;
                        let n = conn
                            .execute(
                                "DELETE FROM media_item WHERE id = ?1 AND kind IN ('movie', 'episode')",
                                params![id],
                            )
                            .db()?;
                        Ok(n > 0)
                    })
                    .await?;
                if deleted {
                    removed += 1;
                }
            }
        }
        Ok(removed)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use fira_scanner::{filename::parse_video_filename, ScannedVideo};
    use fira_types::{HdrFormat, SourceConfig, SourceKind, VideoProbeInfo};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;

    #[tokio::test]
    async fn detects_duplicates_prefers_4k_hdr_and_removes_lower_copy() {
        let tmp =
            std::env::temp_dir().join(format!("fira_health_test_{}.sqlite", std::process::id()));
        let _ = std::fs::remove_file(&tmp);
        let lib = Library::open(&tmp).unwrap();
        let src_id = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Smb,
                name: "NAS".into(),
                addresses: vec!["smb://nas/movies".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let v_1080 = ScannedVideo {
            path: VfsPath::parse("Dune.2021.1080p.mkv").unwrap(),
            size: 4_000_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Dune (2021) 1080p.mkv", None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 9_300_000,
                width: Some(1920),
                height: Some(1080),
                hdr: HdrFormat::Sdr,
                video_codec: Some("h264".into()),
                ..VideoProbeInfo::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        let v_4k = ScannedVideo {
            path: VfsPath::parse("Dune.2021.2160p.HDR10.mkv").unwrap(),
            size: 24_000_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Dune (2021) 2160p HDR10.mkv", None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 9_300_000,
                width: Some(3840),
                height: Some(2160),
                hdr: HdrFormat::Hdr10,
                video_codec: Some("hevc".into()),
                ..VideoProbeInfo::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };

        lib.ingest_scanned_videos(src_id, vec![v_1080, v_4k])
            .await
            .unwrap();

        let summary = lib.health_summary().await.unwrap();
        assert_eq!(summary.duplicate_group_count, 1);
        assert_eq!(summary.missing_poster_count, 1);

        let dups = lib.health_duplicates().await.unwrap();
        assert_eq!(dups.len(), 1);
        assert_eq!(dups[0].entries.len(), 2);
        assert!(dups[0].entries[0].suggested_keep);
        assert_eq!(dups[0].entries[0].resolution_badge.as_deref(), Some("4K"));
        assert!(!dups[0].entries[1].suggested_keep);

        let drop_id = dups[0].entries[1].file_id;
        assert!(lib.remove_media_file(drop_id).await.unwrap());
        assert!(lib.health_duplicates().await.unwrap().is_empty());
        let _ = std::fs::remove_file(&tmp);
    }

    #[tokio::test]
    async fn health_report_detects_optical_discs_unreachable_roots_and_uid_link_lookup() {
        let base =
            std::env::temp_dir().join(format!("fira_health_report_test_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let media_dir = base.join("local_media");
        std::fs::create_dir_all(&media_dir).unwrap();
        let db_path = base.join("lib.sqlite");
        let lib = Library::open(&db_path).unwrap();

        let local_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local Disk".into(),
                addresses: vec![media_dir.to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let unreachable_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Unplugged USB".into(),
                addresses: vec![base.join("nonexistent_drive").to_string_lossy().to_string()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        let jf_sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Jellyfin,
                name: "Home Jellyfin".into(),
                addresses: vec!["https://jf.example.invalid".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .unwrap();

        // Create actual local BDMV descriptor file so it is NOT flagged missing
        let bdmv_dir = media_dir.join("Dune_BDMV").join("BDMV");
        std::fs::create_dir_all(&bdmv_dir).unwrap();
        std::fs::write(bdmv_dir.join("index.bdmv"), b"INDX0300").unwrap();
        std::fs::write(media_dir.join("BladeRunner.iso"), b"iso").unwrap();

        let bdmv_video = ScannedVideo {
            path: VfsPath::parse("Dune_BDMV/BDMV/index.bdmv").unwrap(),
            size: 50_000_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Dune (2021) 2160p HDR10.bdmv", None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "bdmv".into(),
                width: Some(3840),
                height: Some(2160),
                hdr: HdrFormat::Hdr10,
                video_codec: Some("hevc".into()),
                ..VideoProbeInfo::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        let iso_video = ScannedVideo {
            path: VfsPath::parse("BladeRunner.iso").unwrap(),
            size: 40_000_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Blade Runner (1982).iso", None),
            nfo: None,
            series_nfo: None,
            probe: Some(VideoProbeInfo {
                container: "bdmv_iso".into(),
                ..VideoProbeInfo::default()
            }),
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        let missing_video = ScannedVideo {
            path: VfsPath::parse("Gone.2020.mkv").unwrap(),
            size: 1_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Gone (2020).mkv", None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(local_sid, vec![bdmv_video, iso_video, missing_video])
            .await
            .unwrap();

        let unplugged_video = ScannedVideo {
            path: VfsPath::parse("USB_Film.2023.mkv").unwrap(),
            size: 2_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("USB Film (2023).mkv", None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(unreachable_sid, vec![unplugged_video])
            .await
            .unwrap();

        // Also link Dune to Jellyfin to test fixed find_media_file_link_by_uid SQL join
        let jf_dune = ScannedVideo {
            path: VfsPath::parse("jf-item-999").unwrap(),
            size: 12_000_000_000,
            mtime_ms: 1000,
            parsed: parse_video_filename("Dune (2021) 1080p.mkv", None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(jf_sid, vec![jf_dune])
            .await
            .unwrap();

        let report = lib.health_report(100).await.unwrap();
        assert_eq!(report.summary.optical_disc_count, 2);
        assert_eq!(report.optical_discs.len(), 2);
        assert!(report
            .optical_discs
            .iter()
            .any(|d| d.detail.contains("Blu-ray BDMV folder") && d.detail.contains("4K")));
        assert!(report
            .optical_discs
            .iter()
            .any(|d| d.detail.contains("Blu-ray UDF ISO image")));

        assert_eq!(report.summary.missing_file_count, 2);
        assert!(report
            .missing_files
            .iter()
            .any(|m| m.detail.contains("Local file missing on disk")));
        assert!(report
            .missing_files
            .iter()
            .any(|m| m.detail.contains("Local source folder unreachable")));

        // Verify find_media_file_link_by_uid works via media_item_file and prefers Jellyfin
        let dune = lib
            .list_media(Some(fira_types::MediaKind::Movie), 20, 0)
            .await
            .unwrap()
            .into_iter()
            .find(|m| m.title == "Dune")
            .unwrap();
        let (linked_sid, linked_path) = lib
            .find_media_file_link_by_uid(dune.uid.0)
            .await
            .unwrap()
            .expect("linked media server file");
        assert_eq!(linked_sid, jf_sid);
        assert_eq!(linked_path, "jf-item-999");

        let _ = std::fs::remove_dir_all(&base);
    }
}
