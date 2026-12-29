// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 自定义媒体库（Custom Media Libraries）：多源多文件夹绑定、安全前缀匹配、
//! 剧集子集归属、自动 2×2 拼贴封面、儿童/多档案可见性过滤与单库精准重扫清理。

use crate::credits::{
    map_summary_row, matching_badges_for_height, min_width_for_height, GenreCount, LibraryFilter,
    LibraryKindFilter, WatchedStateFilter, ANIME_GENRE_KEYS,
};
use crate::db::{DbResultExt, Library};
use crate::normalize::norm_key;
use crate::profiles::item_allowed_for_profile;
use fira_types::{now_ms, FiraError, MediaItemSummary, Result, SourceId};
use rusqlite::types::Value;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

fn default_content_type() -> String {
    "mixed".to_string()
}

fn default_icon() -> String {
    "video_library".to_string()
}

fn default_cover_mode() -> String {
    "auto_collage".to_string()
}

fn default_true() -> bool {
    true
}

/// 绑定到自定义媒体库的单条源目录输入。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomLibraryFolderInput {
    /// 所属媒体源 ID。
    pub source_id: i64,
    /// 规范化 VFS 相对目录路径（`""` 表示整个媒体源）。
    #[serde(default)]
    pub folder_path: String,
}

/// 自定义媒体库已绑定的源目录详情。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomLibraryFolder {
    /// 绑定记录主键 ID。
    pub id: i64,
    /// 所属媒体源 ID。
    pub source_id: i64,
    /// 媒体源名称。
    pub source_name: String,
    /// 媒体源类型（`local` / `smb` / `webdav` / ...）。
    pub source_kind: String,
    /// 规范化 VFS 相对目录路径（`""` 表示整个媒体源）。
    pub folder_path: String,
}

/// 创建或更新自定义媒体库的输入载荷。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomLibraryInput {
    /// 显示名称。
    pub name: String,
    /// 内容分类：`movie` | `tv` | `anime` | `mixed` | `home_video`。
    #[serde(default = "default_content_type")]
    pub content_type: String,
    /// 图标预设键名。
    #[serde(default = "default_icon")]
    pub icon: String,
    /// 可选强调色（`#RRGGBB`）。
    #[serde(default)]
    pub accent_color: Option<String>,
    /// 封面模式：`auto_collage` | `custom`。
    #[serde(default = "default_cover_mode")]
    pub cover_mode: String,
    /// 自定义本地封面路径（仅 `cover_mode == "custom"` 时使用）。
    #[serde(default)]
    pub custom_cover_path: Option<String>,
    /// 默认视图模式：`None` | `grid` | `backdrop` | `list` | `folder`。
    #[serde(default)]
    pub default_view_mode: Option<String>,
    /// 是否在首页「我的媒体库」货架展示。
    #[serde(default = "default_true")]
    pub show_on_home: bool,
    /// 是否按 `content_type` 严格过滤绑定目录内的条目类型。
    #[serde(default)]
    pub strict_kind: bool,
    /// 是否在儿童档案中隐藏此媒体库。
    #[serde(default)]
    pub hide_for_kids: bool,
    /// 允许查看的档案 ID 列表（空数组表示对所有档案可见，仍受 `hide_for_kids` 与分级限制）。
    #[serde(default)]
    pub allowed_profile_ids: Vec<i64>,
    /// 绑定的多源多目录列表。
    #[serde(default)]
    pub folders: Vec<CustomLibraryFolderInput>,
}

/// 自定义媒体库摘要（与前端 JSON RPC 契约严格对齐）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CustomLibrarySummary {
    /// 自增主键 ID。
    pub id: i64,
    /// 稳定外部 UID。
    pub uid: String,
    /// 显示名称。
    pub name: String,
    /// 内容分类：`movie` | `tv` | `anime` | `mixed` | `home_video`。
    pub content_type: String,
    /// 图标预设键名。
    pub icon: String,
    /// 可选强调色（`#RRGGBB`）。
    pub accent_color: Option<String>,
    /// 封面模式：`auto_collage` | `custom`。
    pub cover_mode: String,
    /// 自定义本地封面路径。
    pub custom_cover_path: Option<String>,
    /// 默认视图模式。
    pub default_view_mode: Option<String>,
    /// 展示排序序号（升序）。
    pub sort_order: i64,
    /// 是否在首页展示。
    pub show_on_home: bool,
    /// 是否按 `content_type` 严格过滤条目类型。
    pub strict_kind: bool,
    /// 是否在儿童模式下隐藏。
    pub hide_for_kids: bool,
    /// 最近扫描时间戳（Unix 毫秒）。
    pub last_scanned_at: Option<i64>,
    /// 绑定的源目录列表。
    pub folders: Vec<CustomLibraryFolder>,
    /// 允许访问的档案 ID 列表（空表示不限）。
    pub allowed_profile_ids: Vec<i64>,
    /// 当前匹配的顶层影视条目总数。
    pub item_count: u64,
    /// 最多 4 张用于 2×2 拼贴封面的本地海报/剧照路径。
    pub preview_posters: Vec<String>,
}

/// 规范化自定义媒体库绑定目录路径：统一正斜杠、去除首尾 `/`、折叠重复斜杠并拒绝 `..`。
///
/// 返回 `""` 表示绑定整个媒体源。
pub fn normalize_folder_path(raw: &str) -> Result<String> {
    let replaced = raw.trim().replace('\\', "/");
    let trimmed = replaced.trim_matches('/');
    if trimmed.is_empty() {
        return Ok(String::new());
    }
    let mut parts = Vec::new();
    for seg in trimmed.split('/') {
        let s = seg.trim();
        if s.is_empty() || s == "." {
            continue;
        }
        if s == ".." {
            return Err(FiraError::invalid(
                "folder_path must not contain parent traversal ('..')",
            ));
        }
        parts.push(s);
    }
    Ok(parts.join("/"))
}

fn normalize_content_type(raw: &str) -> Result<String> {
    let lower = raw.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return Ok("mixed".to_string());
    }
    match lower.as_str() {
        "movie" | "tv" | "anime" | "mixed" | "home_video" => Ok(lower),
        _ => Err(FiraError::invalid(format!(
            "unsupported custom library content_type '{raw}'"
        ))),
    }
}

fn normalize_cover_mode(raw: &str) -> Result<String> {
    let lower = raw.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return Ok("auto_collage".to_string());
    }
    match lower.as_str() {
        "auto_collage" | "custom" => Ok(lower),
        _ => Err(FiraError::invalid(format!(
            "unsupported custom library cover_mode '{raw}'"
        ))),
    }
}

fn normalize_view_mode(raw: Option<&str>) -> Result<Option<String>> {
    let Some(val) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let lower = val.to_ascii_lowercase();
    match lower.as_str() {
        "grid" | "backdrop" | "list" | "folder" => Ok(Some(lower)),
        _ => Err(FiraError::invalid(format!(
            "unsupported custom library default_view_mode '{val}'"
        ))),
    }
}

fn normalize_accent_color(raw: Option<&str>) -> Result<Option<String>> {
    let Some(val) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let bytes = val.as_bytes();
    if bytes.len() == 7 && bytes[0] == b'#' && bytes[1..].iter().all(|b| b.is_ascii_hexdigit()) {
        Ok(Some(val.to_ascii_uppercase()))
    } else {
        Err(FiraError::invalid(format!(
            "invalid accent_color '{val}' (expected #RRGGBB)"
        )))
    }
}

#[derive(Debug, Clone)]
struct CustomLibraryRow {
    id: i64,
    uid: String,
    name: String,
    content_type: String,
    icon: String,
    accent_color: Option<String>,
    cover_mode: String,
    custom_cover_path: Option<String>,
    default_view_mode: Option<String>,
    sort_order: i64,
    show_on_home: bool,
    strict_kind: bool,
    hide_for_kids: bool,
    last_scanned_at: Option<i64>,
}

#[derive(Debug, Clone)]
struct ProfileFilterCtx {
    id: i64,
    is_owner: bool,
    is_kids: bool,
    max_rating: Option<String>,
    blocked_source_ids: Vec<i64>,
}

impl ProfileFilterCtx {
    fn has_item_restriction(&self) -> bool {
        self.is_kids || self.max_rating.is_some() || !self.blocked_source_ids.is_empty()
    }
}

fn load_profile_ctx(
    conn: &Connection,
    profile_id: Option<i64>,
) -> Result<Option<ProfileFilterCtx>> {
    let Some(pid) = profile_id else {
        return Ok(None);
    };
    conn.query_row(
        "SELECT id, uid, is_kids, max_rating, COALESCE(blocked_source_ids_json, '[]')
         FROM user_profile WHERE id = ?1",
        params![pid],
        |r| {
            let uid: String = r.get(1)?;
            let is_owner = uid == crate::profiles::DEFAULT_OWNER_PROFILE_UID;
            let blocked_raw: String = r.get(4)?;
            let blocked_source_ids = if is_owner {
                Vec::new()
            } else {
                crate::profiles::parse_blocked_source_ids(&blocked_raw)
            };
            Ok(ProfileFilterCtx {
                id: r.get(0)?,
                is_owner,
                is_kids: r.get::<_, i32>(2)? != 0,
                max_rating: r.get(3)?,
                blocked_source_ids,
            })
        },
    )
    .optional()
    .db()
}

fn load_library_row(conn: &Connection, id: i64) -> Result<Option<CustomLibraryRow>> {
    conn.query_row(
        "SELECT id, uid, name, content_type, icon, accent_color, cover_mode,
                custom_cover_path, default_view_mode, sort_order, show_on_home,
                strict_kind, hide_for_kids, last_scanned_at
         FROM custom_library
         WHERE id = ?1",
        params![id],
        |r| {
            Ok(CustomLibraryRow {
                id: r.get(0)?,
                uid: r.get(1)?,
                name: r.get(2)?,
                content_type: r.get(3)?,
                icon: r.get(4)?,
                accent_color: r.get(5)?,
                cover_mode: r.get(6)?,
                custom_cover_path: r.get(7)?,
                default_view_mode: r.get(8)?,
                sort_order: r.get(9)?,
                show_on_home: r.get::<_, i32>(10)? != 0,
                strict_kind: r.get::<_, i32>(11)? != 0,
                hide_for_kids: r.get::<_, i32>(12)? != 0,
                last_scanned_at: r.get(13)?,
            })
        },
    )
    .optional()
    .db()
}

fn load_library_folders(conn: &Connection, library_id: i64) -> Result<Vec<CustomLibraryFolder>> {
    let mut stmt = conn
        .prepare(
            "SELECT clf.id, clf.source_id, s.name, s.kind, clf.folder_path
             FROM custom_library_folder clf
             INNER JOIN source s ON s.id = clf.source_id
             WHERE clf.library_id = ?1
             ORDER BY clf.id ASC",
        )
        .db()?;
    let rows = stmt
        .query_map(params![library_id], |r| {
            Ok(CustomLibraryFolder {
                id: r.get(0)?,
                source_id: r.get(1)?,
                source_name: r.get(2)?,
                source_kind: r.get(3)?,
                folder_path: r.get(4)?,
            })
        })
        .db()?;
    let mut out = Vec::new();
    for r in rows {
        out.push(r.db()?);
    }
    Ok(out)
}

fn load_library_profile_ids(conn: &Connection, library_id: i64) -> Result<Vec<i64>> {
    let mut stmt = conn
        .prepare(
            "SELECT profile_id FROM custom_library_profile WHERE library_id = ?1 ORDER BY profile_id ASC",
        )
        .db()?;
    let rows = stmt.query_map(params![library_id], |r| r.get(0)).db()?;
    let mut out = Vec::new();
    for r in rows {
        out.push(r.db()?);
    }
    Ok(out)
}

fn library_visible_for_profile(
    row: &CustomLibraryRow,
    allowed_profile_ids: &[i64],
    profile: Option<&ProfileFilterCtx>,
) -> bool {
    let Some(p) = profile else {
        return true;
    };
    if p.is_kids && row.hide_for_kids {
        return false;
    }
    if !allowed_profile_ids.is_empty() && !allowed_profile_ids.contains(&p.id) {
        return false;
    }
    true
}

/// 追加自定义媒体库的目录归属条件（直接文件匹配 + 剧集通过子分集文件匹配），
/// 使用 B-Tree 范围 `[prefix || '/', prefix || '0')` 确保 `Anime` 绝不误命中 `Anime2`。
fn append_library_membership_clause(
    sql: &mut String,
    values: &mut Vec<Value>,
    library_id: i64,
    strict_kind: bool,
    content_type: &str,
) {
    values.push(Value::Integer(library_id));
    let lib_param = values.len();
    sql.push_str(&format!(
        " AND (
            EXISTS (
                SELECT 1
                FROM media_item_file mif
                INNER JOIN media_file mf ON mf.id = mif.file_id
                INNER JOIN custom_library_folder clf
                   ON clf.library_id = ?{lib_param} AND clf.source_id = mf.source_id
                WHERE mif.item_id = mi.id
                  AND (
                      clf.folder_path = ''
                      OR (mf.path >= clf.folder_path || '/' AND mf.path < clf.folder_path || '0')
                      OR mf.path = clf.folder_path
                  )
            )
            OR (
                mi.kind = 'series'
                AND EXISTS (
                    SELECT 1
                    FROM media_item ep
                    INNER JOIN media_item_file mif ON mif.item_id = ep.id
                    INNER JOIN media_file mf ON mf.id = mif.file_id
                    INNER JOIN custom_library_folder clf
                       ON clf.library_id = ?{lib_param} AND clf.source_id = mf.source_id
                    WHERE ep.parent_id = mi.id
                      AND ep.kind = 'episode'
                      AND (
                          clf.folder_path = ''
                          OR (mf.path >= clf.folder_path || '/' AND mf.path < clf.folder_path || '0')
                          OR mf.path = clf.folder_path
                      )
                )
            )
        )"
    ));

    if strict_kind {
        match content_type {
            "movie" => sql.push_str(" AND mi.kind = 'movie'"),
            "tv" => sql.push_str(" AND mi.kind = 'series'"),
            "home_video" => sql.push_str(" AND mi.kind = 'other'"),
            "anime" => {
                sql.push_str(
                    " AND mi.kind IN ('movie', 'series') AND (mi.bangumi_id IS NOT NULL OR EXISTS (SELECT 1 FROM media_genre mg INNER JOIN genre g ON g.id = mg.genre_id WHERE mg.item_id = mi.id AND g.norm_name IN (",
                );
                for (idx, kw) in ANIME_GENRE_KEYS.iter().enumerate() {
                    if idx > 0 {
                        sql.push_str(", ");
                    }
                    values.push(Value::Text(norm_key(kw)));
                    sql.push_str(&format!("?{}", values.len()));
                }
                sql.push_str(")))");
            }
            _ => {}
        }
    }
}

fn load_item_genres_map(conn: &Connection, item_ids: &[i64]) -> Result<HashMap<i64, Vec<String>>> {
    let mut map: HashMap<i64, Vec<String>> = HashMap::new();
    if item_ids.is_empty() {
        return Ok(map);
    }
    for chunk in item_ids.chunks(500) {
        let placeholders = (1..=chunk.len())
            .map(|i| format!("?{i}"))
            .collect::<Vec<_>>()
            .join(", ");
        let sql = format!(
            "SELECT mg.item_id, g.name
             FROM media_genre mg
             INNER JOIN genre g ON g.id = mg.genre_id
             WHERE mg.item_id IN ({placeholders})"
        );
        let mut stmt = conn.prepare(&sql).db()?;
        let params: Vec<Value> = chunk.iter().copied().map(Value::Integer).collect();
        let rows = stmt
            .query_map(rusqlite::params_from_iter(params.iter()), |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?))
            })
            .db()?;
        for r in rows {
            let (iid, gname) = r.db()?;
            map.entry(iid).or_default().push(gname);
        }
    }
    Ok(map)
}

fn compute_library_stats_and_posters(
    conn: &Connection,
    row: &CustomLibraryRow,
    profile: Option<&ProfileFilterCtx>,
) -> Result<(u64, Vec<String>)> {
    let needs_profile_check = profile.is_some_and(ProfileFilterCtx::has_item_restriction);

    if !needs_profile_check {
        let mut count_sql = String::from(
            "SELECT COUNT(*)
             FROM media_item mi
             WHERE mi.is_nsfw = 0
               AND mi.kind IN ('movie', 'series', 'other')
               AND mi.parent_id IS NULL
               AND COALESCE(mi.extra_type, '') = ''",
        );
        let mut count_vals = Vec::new();
        append_library_membership_clause(
            &mut count_sql,
            &mut count_vals,
            row.id,
            row.strict_kind,
            &row.content_type,
        );
        let item_count: i64 = conn
            .query_row(
                &count_sql,
                rusqlite::params_from_iter(count_vals.iter()),
                |r| r.get(0),
            )
            .db()?;

        if item_count <= 0 {
            return Ok((0, Vec::new()));
        }

        let mut poster_sql = String::from(
            "SELECT COALESCE(NULLIF(TRIM(mi.poster_path), ''), NULLIF(TRIM(mi.backdrop_path), '')) AS cover
             FROM media_item mi
             WHERE mi.is_nsfw = 0
               AND mi.kind IN ('movie', 'series', 'other')
               AND mi.parent_id IS NULL
               AND COALESCE(mi.extra_type, '') = ''
               AND COALESCE(NULLIF(TRIM(mi.poster_path), ''), NULLIF(TRIM(mi.backdrop_path), '')) IS NOT NULL",
        );
        let mut poster_vals = Vec::new();
        append_library_membership_clause(
            &mut poster_sql,
            &mut poster_vals,
            row.id,
            row.strict_kind,
            &row.content_type,
        );
        poster_sql.push_str(" ORDER BY mi.added_at DESC, mi.id DESC LIMIT 4");
        let mut stmt = conn.prepare(&poster_sql).db()?;
        let rows = stmt
            .query_map(rusqlite::params_from_iter(poster_vals.iter()), |r| {
                r.get::<_, String>(0)
            })
            .db()?;
        let mut posters = Vec::new();
        for r in rows {
            posters.push(r.db()?);
        }
        return Ok((item_count as u64, posters));
    }

    // 有儿童模式或最高分级限制：拉取匹配条目（含 overlay_json 与 cover），批量按档案分级过滤后统计数量与前 4 张封面。
    let Some(prof) = profile.filter(|p| p.has_item_restriction()) else {
        return Ok((0, Vec::new()));
    };
    let mut sql = String::from(
        "SELECT mi.id,
                COALESCE(mi.overlay_json, ''),
                COALESCE(NULLIF(TRIM(mi.poster_path), ''), NULLIF(TRIM(mi.backdrop_path), ''))
         FROM media_item mi
         WHERE mi.is_nsfw = 0
           AND mi.kind IN ('movie', 'series', 'other')
           AND mi.parent_id IS NULL
           AND COALESCE(mi.extra_type, '') = ''",
    );
    let mut vals = Vec::new();
    append_library_membership_clause(
        &mut sql,
        &mut vals,
        row.id,
        row.strict_kind,
        &row.content_type,
    );
    sql.push_str(" ORDER BY mi.added_at DESC, mi.id DESC");
    let mut stmt = conn.prepare(&sql).db()?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(vals.iter()), |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
            ))
        })
        .db()?;
    let mut raw_items = Vec::new();
    for r in rows {
        raw_items.push(r.db()?);
    }
    let ids: Vec<i64> = raw_items.iter().map(|(id, _, _)| *id).collect();
    let genres_map = load_item_genres_map(conn, &ids)?;

    let mut count = 0u64;
    let mut posters = Vec::new();
    for (id, overlay_json, cover) in raw_items {
        let genres = genres_map.get(&id).map(Vec::as_slice).unwrap_or(&[]);
        if !crate::profiles::item_source_allowed_for_blocked_ids(
            conn,
            id,
            &prof.blocked_source_ids,
        )? {
            continue;
        }
        if item_allowed_for_profile(
            prof.is_kids,
            prof.max_rating.as_deref(),
            &overlay_json,
            genres,
        ) {
            count += 1;
            if posters.len() < 4 {
                if let Some(c) = cover {
                    posters.push(c);
                }
            }
        }
    }
    Ok((count, posters))
}

fn build_library_summary(
    conn: &Connection,
    row: CustomLibraryRow,
    profile: Option<&ProfileFilterCtx>,
) -> Result<Option<CustomLibrarySummary>> {
    let allowed_profile_ids = load_library_profile_ids(conn, row.id)?;
    if !library_visible_for_profile(&row, &allowed_profile_ids, profile) {
        return Ok(None);
    }
    let folders = load_library_folders(conn, row.id)?;
    let (item_count, preview_posters) = compute_library_stats_and_posters(conn, &row, profile)?;
    Ok(Some(CustomLibrarySummary {
        id: row.id,
        uid: row.uid,
        name: row.name,
        content_type: row.content_type,
        icon: row.icon,
        accent_color: row.accent_color,
        cover_mode: row.cover_mode,
        custom_cover_path: row.custom_cover_path,
        default_view_mode: row.default_view_mode,
        sort_order: row.sort_order,
        show_on_home: row.show_on_home,
        strict_kind: row.strict_kind,
        hide_for_kids: row.hide_for_kids,
        last_scanned_at: row.last_scanned_at,
        folders,
        allowed_profile_ids,
        item_count,
        preview_posters,
    }))
}

struct PreparedCustomLibraryInput {
    name: String,
    content_type: String,
    icon: String,
    accent_color: Option<String>,
    cover_mode: String,
    custom_cover_path: Option<String>,
    default_view_mode: Option<String>,
    show_on_home: bool,
    strict_kind: bool,
    hide_for_kids: bool,
    profile_ids: Vec<i64>,
    folders: Vec<(i64, String)>,
}

fn validate_and_prepare_input(input: CustomLibraryInput) -> Result<PreparedCustomLibraryInput> {
    let name = input.name.trim().to_string();
    if name.is_empty() {
        return Err(FiraError::invalid("custom library name must not be empty"));
    }
    let content_type = normalize_content_type(&input.content_type)?;
    let icon = {
        let trimmed = input.icon.trim();
        if trimmed.is_empty() {
            "video_library".to_string()
        } else {
            trimmed.to_string()
        }
    };
    let accent_color = normalize_accent_color(input.accent_color.as_deref())?;
    let cover_mode = normalize_cover_mode(&input.cover_mode)?;
    let custom_cover_path = input
        .custom_cover_path
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);
    let default_view_mode = normalize_view_mode(input.default_view_mode.as_deref())?;

    let mut seen_folders: HashSet<(i64, String)> = HashSet::new();
    let mut normalized_folders = Vec::new();
    for folder in input.folders {
        if folder.source_id <= 0 {
            return Err(FiraError::invalid("folder source_id must be positive"));
        }
        let norm_path = normalize_folder_path(&folder.folder_path)?;
        if seen_folders.insert((folder.source_id, norm_path.clone())) {
            normalized_folders.push((folder.source_id, norm_path));
        }
    }

    let mut seen_profiles: HashSet<i64> = HashSet::new();
    let mut profile_ids = Vec::new();
    for pid in input.allowed_profile_ids {
        if pid > 0 && seen_profiles.insert(pid) {
            profile_ids.push(pid);
        }
    }

    Ok(PreparedCustomLibraryInput {
        name,
        content_type,
        icon,
        accent_color,
        cover_mode,
        custom_cover_path,
        default_view_mode,
        show_on_home: input.show_on_home,
        strict_kind: input.strict_kind,
        hide_for_kids: input.hide_for_kids,
        profile_ids,
        folders: normalized_folders,
    })
}

impl Library {
    /// 创建自定义媒体库并返回完整摘要。
    pub async fn create_custom_library(
        &self,
        input: CustomLibraryInput,
    ) -> Result<CustomLibrarySummary> {
        let PreparedCustomLibraryInput {
            name,
            content_type,
            icon,
            accent_color,
            cover_mode,
            custom_cover_path,
            default_view_mode,
            show_on_home,
            strict_kind,
            hide_for_kids,
            profile_ids,
            folders,
        } = validate_and_prepare_input(input)?;

        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let now = now_ms();

            for &(source_id, _) in &folders {
                let exists: bool = tx
                    .query_row(
                        "SELECT 1 FROM source WHERE id = ?1",
                        params![source_id],
                        |_| Ok(()),
                    )
                    .optional()
                    .db()?
                    .is_some();
                if !exists {
                    return Err(FiraError::not_found(format!(
                        "source {source_id} not found"
                    )));
                }
            }

            for &pid in &profile_ids {
                let exists: bool = tx
                    .query_row(
                        "SELECT 1 FROM user_profile WHERE id = ?1",
                        params![pid],
                        |_| Ok(()),
                    )
                    .optional()
                    .db()?
                    .is_some();
                if !exists {
                    return Err(FiraError::not_found(format!(
                        "user profile {pid} not found"
                    )));
                }
            }

            let next_sort: i64 = tx
                .query_row(
                    "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM custom_library",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let uid = format!("clib:{}", uuid::Uuid::new_v4().simple());

            tx.execute(
                "INSERT INTO custom_library (
                    uid, name, content_type, icon, accent_color, cover_mode,
                    custom_cover_path, default_view_mode, sort_order, show_on_home,
                    strict_kind, hide_for_kids, last_scanned_at, created_at, updated_at
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, NULL, ?13, ?13)",
                params![
                    uid,
                    name,
                    content_type,
                    icon,
                    accent_color,
                    cover_mode,
                    custom_cover_path,
                    default_view_mode,
                    next_sort,
                    i32::from(show_on_home),
                    i32::from(strict_kind),
                    i32::from(hide_for_kids),
                    now,
                ],
            )
            .db()?;
            let library_id = tx.last_insert_rowid();

            for (source_id, folder_path) in &folders {
                tx.execute(
                    "INSERT INTO custom_library_folder (library_id, source_id, folder_path, created_at)
                     VALUES (?1, ?2, ?3, ?4)",
                    params![library_id, source_id, folder_path, now],
                )
                .db()?;
            }

            for &pid in &profile_ids {
                tx.execute(
                    "INSERT INTO custom_library_profile (library_id, profile_id) VALUES (?1, ?2)",
                    params![library_id, pid],
                )
                .db()?;
            }

            tx.commit().db()?;

            let row = load_library_row(conn, library_id)?.ok_or_else(|| {
                FiraError::not_found(format!("custom library {library_id} not found"))
            })?;
            build_library_summary(conn, row, None)?.ok_or_else(|| {
                FiraError::internal("newly created custom library unexpectedly hidden")
            })
        })
        .await
    }

    /// 更新自定义媒体库元数据、绑定目录与可见档案列表。
    pub async fn update_custom_library(
        &self,
        id: i64,
        input: CustomLibraryInput,
    ) -> Result<CustomLibrarySummary> {
        let PreparedCustomLibraryInput {
            name,
            content_type,
            icon,
            accent_color,
            cover_mode,
            custom_cover_path,
            default_view_mode,
            show_on_home,
            strict_kind,
            hide_for_kids,
            profile_ids,
            folders,
        } = validate_and_prepare_input(input)?;

        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let now = now_ms();

            let exists: bool = tx
                .query_row(
                    "SELECT 1 FROM custom_library WHERE id = ?1",
                    params![id],
                    |_| Ok(()),
                )
                .optional()
                .db()?
                .is_some();
            if !exists {
                return Err(FiraError::not_found(format!(
                    "custom library {id} not found"
                )));
            }

            for &(source_id, _) in &folders {
                let src_exists: bool = tx
                    .query_row(
                        "SELECT 1 FROM source WHERE id = ?1",
                        params![source_id],
                        |_| Ok(()),
                    )
                    .optional()
                    .db()?
                    .is_some();
                if !src_exists {
                    return Err(FiraError::not_found(format!(
                        "source {source_id} not found"
                    )));
                }
            }

            for &pid in &profile_ids {
                let prof_exists: bool = tx
                    .query_row(
                        "SELECT 1 FROM user_profile WHERE id = ?1",
                        params![pid],
                        |_| Ok(()),
                    )
                    .optional()
                    .db()?
                    .is_some();
                if !prof_exists {
                    return Err(FiraError::not_found(format!(
                        "user profile {pid} not found"
                    )));
                }
            }

            tx.execute(
                "UPDATE custom_library
                 SET name = ?1, content_type = ?2, icon = ?3, accent_color = ?4,
                     cover_mode = ?5, custom_cover_path = ?6, default_view_mode = ?7,
                     show_on_home = ?8, strict_kind = ?9, hide_for_kids = ?10, updated_at = ?11
                 WHERE id = ?12",
                params![
                    name,
                    content_type,
                    icon,
                    accent_color,
                    cover_mode,
                    custom_cover_path,
                    default_view_mode,
                    i32::from(show_on_home),
                    i32::from(strict_kind),
                    i32::from(hide_for_kids),
                    now,
                    id,
                ],
            )
            .db()?;

            tx.execute(
                "DELETE FROM custom_library_folder WHERE library_id = ?1",
                params![id],
            )
            .db()?;
            for (source_id, folder_path) in &folders {
                tx.execute(
                    "INSERT INTO custom_library_folder (library_id, source_id, folder_path, created_at)
                     VALUES (?1, ?2, ?3, ?4)",
                    params![id, source_id, folder_path, now],
                )
                .db()?;
            }

            tx.execute(
                "DELETE FROM custom_library_profile WHERE library_id = ?1",
                params![id],
            )
            .db()?;
            for &pid in &profile_ids {
                tx.execute(
                    "INSERT INTO custom_library_profile (library_id, profile_id) VALUES (?1, ?2)",
                    params![id, pid],
                )
                .db()?;
            }

            tx.commit().db()?;

            let row = load_library_row(conn, id)?
                .ok_or_else(|| FiraError::not_found(format!("custom library {id} not found")))?;
            build_library_summary(conn, row, None)?
                .ok_or_else(|| FiraError::internal("updated custom library unexpectedly hidden"))
        })
        .await
    }

    /// 删除自定义媒体库（绝不删除其引用的媒体源、文件或影视条目）。
    pub async fn delete_custom_library(&self, id: i64) -> Result<bool> {
        self.write(move |conn| {
            let deleted = conn
                .execute("DELETE FROM custom_library WHERE id = ?1", params![id])
                .db()?;
            Ok(deleted > 0)
        })
        .await
    }

    /// 按传入 ID 顺序重排自定义媒体库展示顺序。
    pub async fn reorder_custom_libraries(&self, ids: Vec<i64>) -> Result<()> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let now = now_ms();
            let mut order = 0i64;
            let mut seen = HashSet::new();
            for id in ids {
                if seen.insert(id) {
                    tx.execute(
                        "UPDATE custom_library SET sort_order = ?1, updated_at = ?2 WHERE id = ?3",
                        params![order, now, id],
                    )
                    .db()?;
                    order += 1;
                }
            }
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 更新自定义媒体库的最近扫描时间戳。
    pub async fn mark_custom_library_scanned(&self, library_id: i64) -> Result<()> {
        self.write(move |conn| {
            let now = now_ms();
            conn.execute(
                "UPDATE custom_library SET last_scanned_at = ?1, updated_at = ?1 WHERE id = ?2",
                params![now, library_id],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 读取单个自定义媒体库摘要（不应用档案隐藏，供编辑与重扫调用）。
    pub async fn get_custom_library(&self, id: i64) -> Result<CustomLibrarySummary> {
        self.read(move |conn| {
            let row = load_library_row(conn, id)?
                .ok_or_else(|| FiraError::not_found(format!("custom library {id} not found")))?;
            build_library_summary(conn, row, None)?
                .ok_or_else(|| FiraError::not_found(format!("custom library {id} not found")))
        })
        .await
    }

    /// 列出对指定档案可见的全部自定义媒体库（按 `sort_order ASC, id ASC` 排序）。
    pub async fn list_custom_libraries(
        &self,
        profile_id: Option<i64>,
    ) -> Result<Vec<CustomLibrarySummary>> {
        self.read(move |conn| {
            let profile = load_profile_ctx(conn, profile_id)?;
            let mut stmt = conn
                .prepare(
                    "SELECT id, uid, name, content_type, icon, accent_color, cover_mode,
                            custom_cover_path, default_view_mode, sort_order, show_on_home,
                            strict_kind, hide_for_kids, last_scanned_at
                     FROM custom_library
                     ORDER BY sort_order ASC, id ASC",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(CustomLibraryRow {
                        id: r.get(0)?,
                        uid: r.get(1)?,
                        name: r.get(2)?,
                        content_type: r.get(3)?,
                        icon: r.get(4)?,
                        accent_color: r.get(5)?,
                        cover_mode: r.get(6)?,
                        custom_cover_path: r.get(7)?,
                        default_view_mode: r.get(8)?,
                        sort_order: r.get(9)?,
                        show_on_home: r.get::<_, i32>(10)? != 0,
                        strict_kind: r.get::<_, i32>(11)? != 0,
                        hide_for_kids: r.get::<_, i32>(12)? != 0,
                        last_scanned_at: r.get(13)?,
                    })
                })
                .db()?;
            let mut all_rows = Vec::new();
            for r in rows {
                all_rows.push(r.db()?);
            }
            let mut out = Vec::new();
            for row in all_rows {
                if let Some(summary) = build_library_summary(conn, row, profile.as_ref())? {
                    out.push(summary);
                }
            }
            Ok(out)
        })
        .await
    }

    /// 按多维筛选条件查询指定自定义媒体库内的顶层影视条目（支持儿童/分级档案过滤与分页）。
    pub async fn list_custom_library_items(
        &self,
        library_id: i64,
        profile_id: Option<i64>,
        filter: LibraryFilter,
    ) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let Some(lib_row) = load_library_row(conn, library_id)? else {
                return Err(FiraError::not_found(format!(
                    "custom library {library_id} not found"
                )));
            };
            let profile = load_profile_ctx(conn, profile_id)?;
            let allowed_profile_ids = load_library_profile_ids(conn, library_id)?;
            if !library_visible_for_profile(&lib_row, &allowed_profile_ids, profile.as_ref()) {
                return Ok(Vec::new());
            }

            let needs_profile_item_filter =
                profile.as_ref().is_some_and(ProfileFilterCtx::has_item_restriction);

            let mut values: Vec<Value> = Vec::new();
            let progress_join = match profile.as_ref() {
                Some(ctx) if !ctx.is_owner => {
                    values.push(Value::Integer(ctx.id));
                    format!(
                        "LEFT JOIN profile_watch_progress wp ON wp.media_uid = mi.uid AND wp.profile_id = ?{}",
                        values.len()
                    )
                }
                Some(ctx) => {
                    values.push(Value::Integer(ctx.id));
                    let p_idx = values.len();
                    format!(
                        "LEFT JOIN (
                            SELECT media_uid AS item_uid, position_ms, is_watched
                            FROM profile_watch_progress
                            WHERE profile_id = ?{p_idx}
                            UNION ALL
                            SELECT w.item_uid, w.position_ms, w.is_watched
                            FROM watch_progress w
                            WHERE NOT EXISTS (
                                SELECT 1 FROM profile_watch_progress p
                                WHERE p.profile_id = ?{p_idx} AND p.media_uid = w.item_uid
                            )
                        ) wp ON wp.item_uid = mi.uid"
                    )
                }
                None => String::from("LEFT JOIN watch_progress wp ON wp.item_uid = mi.uid"),
            };

            let mut sql = format!(
                "SELECT mi.id, mi.uid, mi.kind, mi.parent_id, mi.season_no, mi.episode_no,
                        mi.title, mi.original_title, mi.year,
                        CASE WHEN LENGTH(mi.overview) > 240 THEN SUBSTR(mi.overview, 1, 240) ELSE mi.overview END,
                        mi.rating, mi.duration_ms, mi.poster_path, mi.backdrop_path, mi.resolution_badge,
                        mi.hdr_badge, mi.video_codec, COALESCE(wp.position_ms, 0),
                        COALESCE(wp.is_watched, 0), mi.is_favorite, 0,
                        COALESCE(mi.overlay_json, '')
                 FROM media_item mi
                 {progress_join}
                 WHERE mi.is_nsfw = 0
                   AND mi.kind IN ('movie', 'series', 'other')
                   AND mi.parent_id IS NULL
                   AND COALESCE(mi.extra_type, '') = ''"
            );

            append_library_membership_clause(
                &mut sql,
                &mut values,
                library_id,
                lib_row.strict_kind,
                &lib_row.content_type,
            );

            match filter.kind {
                LibraryKindFilter::All => {}
                LibraryKindFilter::Movie => sql.push_str(" AND mi.kind = 'movie'"),
                LibraryKindFilter::Series => sql.push_str(" AND mi.kind = 'series'"),
                LibraryKindFilter::Other => sql.push_str(" AND mi.kind = 'other'"),
                LibraryKindFilter::Anime => {
                    sql.push_str(
                        " AND mi.kind IN ('movie', 'series') AND (mi.bangumi_id IS NOT NULL OR EXISTS (SELECT 1 FROM media_genre mg INNER JOIN genre g ON g.id = mg.genre_id WHERE mg.item_id = mi.id AND g.norm_name IN (",
                    );
                    for (idx, kw) in ANIME_GENRE_KEYS.iter().enumerate() {
                        if idx > 0 {
                            sql.push_str(", ");
                        }
                        values.push(Value::Text(norm_key(kw)));
                        sql.push_str(&format!("?{}", values.len()));
                    }
                    sql.push_str(")))");
                }
            }

            if let Some(ref genre) = filter.genre {
                let norm = norm_key(genre);
                if !norm.is_empty() {
                    values.push(Value::Text(norm));
                    sql.push_str(&format!(
                        " AND EXISTS (
                            SELECT 1 FROM media_genre mg
                            INNER JOIN genre g ON g.id = mg.genre_id
                            WHERE mg.item_id = mi.id AND g.norm_name = ?{}
                        )",
                        values.len()
                    ));
                }
            }

            if let Some(year_min) = filter.year_min {
                values.push(Value::Integer(i64::from(year_min)));
                sql.push_str(&format!(
                    " AND mi.year IS NOT NULL AND mi.year >= ?{}",
                    values.len()
                ));
            }
            if let Some(year_max) = filter.year_max {
                values.push(Value::Integer(i64::from(year_max)));
                sql.push_str(&format!(
                    " AND mi.year IS NOT NULL AND mi.year <= ?{}",
                    values.len()
                ));
            }

            if filter.hdr_only {
                sql.push_str(
                    " AND (
                        (mi.hdr_badge IS NOT NULL AND TRIM(mi.hdr_badge) != '')
                        OR EXISTS (
                            SELECT 1 FROM media_item_file mif
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE mif.item_id = mi.id AND mf.hdr_type != 'sdr'
                        )
                        OR EXISTS (
                            SELECT 1 FROM media_item ep
                            INNER JOIN media_item_file mif ON mif.item_id = ep.id
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE ep.parent_id = mi.id AND mf.hdr_type != 'sdr'
                        )
                    )",
                );
            }

            if let Some(min_h) = filter.min_resolution_height.filter(|&h| h > 0) {
                let min_w = min_width_for_height(min_h);
                let badges = matching_badges_for_height(min_h);

                values.push(Value::Integer(i64::from(min_h)));
                let h_param = values.len();
                values.push(Value::Integer(i64::from(min_w)));
                let w_param = values.len();

                sql.push_str(&format!(
                    " AND (
                        EXISTS (
                            SELECT 1 FROM media_item_file mif
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE mif.item_id = mi.id
                              AND (COALESCE(mf.height, 0) >= ?{h_param} OR (?{w_param} > 0 AND COALESCE(mf.width, 0) >= ?{w_param}))
                        )
                        OR EXISTS (
                            SELECT 1 FROM media_item ep
                            INNER JOIN media_item_file mif ON mif.item_id = ep.id
                            INNER JOIN media_file mf ON mf.id = mif.file_id
                            WHERE ep.parent_id = mi.id
                              AND (COALESCE(mf.height, 0) >= ?{h_param} OR (?{w_param} > 0 AND COALESCE(mf.width, 0) >= ?{w_param}))
                        )
                        OR UPPER(COALESCE(mi.resolution_badge, '')) IN ("
                ));
                for (idx, badge) in badges.iter().enumerate() {
                    if idx > 0 {
                        sql.push_str(", ");
                    }
                    values.push(Value::Text(badge.to_ascii_uppercase()));
                    sql.push_str(&format!("?{}", values.len()));
                }
                sql.push_str("))");
            }

            match filter.watched_state {
                WatchedStateFilter::All => {}
                WatchedStateFilter::Unwatched => {
                    sql.push_str(" AND COALESCE(wp.is_watched, 0) = 0");
                }
                WatchedStateFilter::InProgress => {
                    sql.push_str(
                        " AND COALESCE(wp.is_watched, 0) = 0 AND COALESCE(wp.position_ms, 0) > 0",
                    );
                }
                WatchedStateFilter::Watched => {
                    sql.push_str(" AND COALESCE(wp.is_watched, 0) != 0");
                }
            }

            if filter.favorites_only {
                sql.push_str(" AND mi.is_favorite = 1");
            }

            crate::credits::append_extended_library_filters_sql(&mut sql, &mut values, &filter);
            sql.push_str(crate::credits::library_sort_order_clause(filter.sort_by));

            let limit = if filter.limit == 0 { 120 } else { filter.limit };
            if !needs_profile_item_filter {
                values.push(Value::Integer(i64::from(limit)));
                let limit_param = values.len();
                values.push(Value::Integer(i64::from(filter.offset)));
                let offset_param = values.len();
                sql.push_str(&format!(" LIMIT ?{limit_param} OFFSET ?{offset_param}"));
            }

            let mut stmt = conn.prepare(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    Ok((map_summary_row(r)?, r.get::<_, String>(21)?))
                })
                .db()?;
            let mut raw = Vec::new();
            for r in rows {
                raw.push(r.db()?);
            }

            let mut items: Vec<MediaItemSummary> = if let Some(prof) =
                profile.as_ref().filter(|p| p.has_item_restriction())
            {
                let ids: Vec<i64> = raw.iter().map(|(s, _)| s.id.0).collect();
                let genres_map = load_item_genres_map(conn, &ids)?;
                raw.into_iter()
                    .filter(|(s, overlay)| {
                        if !prof.blocked_source_ids.is_empty()
                            && !crate::profiles::item_source_allowed_for_blocked_ids(
                                conn,
                                s.id.0,
                                &prof.blocked_source_ids,
                            )
                            .unwrap_or(true)
                        {
                            return false;
                        }
                        let genres = genres_map.get(&s.id.0).map(Vec::as_slice).unwrap_or(&[]);
                        item_allowed_for_profile(
                            prof.is_kids,
                            prof.max_rating.as_deref(),
                            overlay,
                            genres,
                        )
                    })
                    .skip(filter.offset as usize)
                    .take(limit as usize)
                    .map(|(s, _)| s)
                    .collect()
            } else {
                raw.into_iter().map(|(s, _)| s).collect()
            };

            crate::populate_episode_counts(conn, &mut items)?;
            Ok(items)
        })
        .await
    }

    /// 列出指定自定义媒体库内关联的全部类型标签及作品数（按作品数降序）。
    pub async fn list_custom_library_genres(
        &self,
        library_id: i64,
        profile_id: Option<i64>,
    ) -> Result<Vec<GenreCount>> {
        self.read(move |conn| {
            let Some(lib_row) = load_library_row(conn, library_id)? else {
                return Err(FiraError::not_found(format!(
                    "custom library {library_id} not found"
                )));
            };
            let profile = load_profile_ctx(conn, profile_id)?;
            let allowed_profile_ids = load_library_profile_ids(conn, library_id)?;
            if !library_visible_for_profile(&lib_row, &allowed_profile_ids, profile.as_ref()) {
                return Ok(Vec::new());
            }

            let mut sql = String::from(
                "SELECT g.id, g.name, COUNT(DISTINCT mg.item_id) AS cnt
                 FROM genre g
                 INNER JOIN media_genre mg ON mg.genre_id = g.id
                 INNER JOIN media_item mi ON mi.id = mg.item_id
                 WHERE mi.is_nsfw = 0
                   AND mi.kind IN ('movie', 'series', 'other')
                   AND mi.parent_id IS NULL
                   AND COALESCE(mi.extra_type, '') = ''",
            );
            let mut values = Vec::new();
            append_library_membership_clause(
                &mut sql,
                &mut values,
                library_id,
                lib_row.strict_kind,
                &lib_row.content_type,
            );
            sql.push_str(" GROUP BY g.id, g.name HAVING cnt > 0 ORDER BY cnt DESC, g.name ASC");

            let mut stmt = conn.prepare(&sql).db()?;
            let rows = stmt
                .query_map(rusqlite::params_from_iter(values.iter()), |r| {
                    Ok(GenreCount {
                        id: r.get(0)?,
                        name: r.get(1)?,
                        item_count: r.get::<_, i64>(2)?.max(0) as u64,
                    })
                })
                .db()?;
            let mut out = Vec::new();
            for r in rows {
                out.push(r.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 精准清理指定媒体源下特定前缀目录中已消失（删除/重命名）的文件与由此产生的孤立条目。
    ///
    /// 安全护栏：
    /// - 严格限定在 `prefixes` 范围内（`Anime` 绝不触及 `Anime2`）；
    /// - 若某个前缀在库内原有文件数 `> 0`，但本次 `seen_paths` 在该前缀下为 0 个文件，
    ///   视为网络共享未挂载或临时空目录，拒绝清理该前缀，绝不误删用户的媒体库。
    pub async fn prune_missing_files_in_prefixes(
        &self,
        source_id: SourceId,
        prefixes: Vec<String>,
        seen_paths: HashSet<String>,
    ) -> Result<u64> {
        let mut normalized = Vec::new();
        let mut dedup = HashSet::new();
        for raw in prefixes {
            let norm = normalize_folder_path(&raw)?;
            if dedup.insert(norm.clone()) {
                normalized.push(norm);
            }
        }
        if normalized.is_empty() {
            return Ok(0);
        }
        if normalized.iter().any(String::is_empty) {
            return self.prune_missing_source_paths(source_id, seen_paths).await;
        }

        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let source_exists: bool = tx
                .query_row(
                    "SELECT 1 FROM source WHERE id = ?1",
                    params![source_id.0],
                    |_| Ok(()),
                )
                .optional()
                .db()?
                .is_some();
            if !source_exists {
                return Err(FiraError::not_found(format!(
                    "source {source_id} not found"
                )));
            }

            let mut stale_ids: Vec<i64> = Vec::new();
            let mut seen_stale: HashSet<i64> = HashSet::new();

            for prefix in &normalized {
                let range_start = format!("{prefix}/");
                let range_end = format!("{prefix}0");
                let existing_in_prefix: Vec<(i64, String)> = {
                    let mut stmt = tx
                        .prepare(
                            "SELECT id, path FROM media_file
                             WHERE source_id = ?1
                               AND ((path >= ?2 AND path < ?3) OR path = ?4)",
                        )
                        .db()?;
                    let rows = stmt
                        .query_map(
                            params![source_id.0, range_start, range_end, prefix],
                            |r| Ok((r.get(0)?, r.get(1)?)),
                        )
                        .db()?;
                    let mut out = Vec::new();
                    for r in rows {
                        out.push(r.db()?);
                    }
                    out
                };

                if existing_in_prefix.is_empty() {
                    continue;
                }

                let prefix_slash = format!("{prefix}/");
                let has_any_seen_in_prefix = seen_paths
                    .iter()
                    .any(|p| p == prefix || p.starts_with(&prefix_slash));
                // 安全护栏：非空前缀若本次扫描返回 0 个文件，禁止清库。
                if !has_any_seen_in_prefix {
                    continue;
                }

                for (fid, path) in existing_in_prefix {
                    if !seen_paths.contains(&path) && seen_stale.insert(fid) {
                        stale_ids.push(fid);
                    }
                }
            }

            if stale_ids.is_empty() {
                tx.commit().db()?;
                return Ok(0);
            }

            let mut affected_items: HashSet<i64> = HashSet::new();
            for fid in &stale_ids {
                let mut stmt = tx
                    .prepare("SELECT item_id FROM media_item_file WHERE file_id = ?1")
                    .db()?;
                let rows = stmt.query_map(params![fid], |r| r.get::<_, i64>(0)).db()?;
                for r in rows {
                    affected_items.insert(r.db()?);
                }
                tx.execute(
                    "DELETE FROM media_item_file WHERE file_id = ?1",
                    params![fid],
                )
                .db()?;
                tx.execute("DELETE FROM media_stream WHERE file_id = ?1", params![fid])
                    .db()?;
                tx.execute("DELETE FROM media_file WHERE id = ?1", params![fid])
                    .db()?;
            }

            let mut affected_parents: HashSet<i64> = HashSet::new();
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
                        .optional()
                        .db()?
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
                } else {
                    crate::refresh_surviving_item_badges_tx(&tx, item_id)?;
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
            Ok(stale_ids.len() as u64)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::profiles::CreateProfileInput;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{SourceConfig, SourceKind};
    use fira_vfs::VfsPath;
    use std::collections::BTreeMap;
    use std::sync::atomic::{AtomicU64, Ordering};

    fn temp_db(tag: &str) -> std::path::PathBuf {
        static COUNTER: AtomicU64 = AtomicU64::new(0);
        let n = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "fira_custom_lib_{tag}_{}_{n}.sqlite",
            std::process::id()
        ));
        let _ = std::fs::remove_file(&path);
        path
    }

    fn scanned(rel: &str, poster: Option<&str>) -> ScannedVideo {
        let (parent, file) = match rel.rsplit_once('/') {
            Some((p, f)) => (Some(p), f),
            None => (None, rel),
        };
        ScannedVideo {
            path: VfsPath::parse(rel).expect("path"),
            size: 1_000_000,
            mtime_ms: 1_700_000_000_000,
            parsed: parse_video_filename(file, parent),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: vec![],
            sidecar_poster: poster.and_then(VfsPath::parse),
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        }
    }

    async fn add_local_source(lib: &Library, name: &str, path: &str) -> SourceId {
        lib.add_source(SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: name.into(),
            addresses: vec![path.into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        })
        .await
        .expect("add source")
    }

    #[test]
    fn normalize_folder_path_handles_slashes_and_rejects_traversal() {
        assert_eq!(normalize_folder_path("").unwrap(), "");
        assert_eq!(normalize_folder_path("///").unwrap(), "");
        assert_eq!(
            normalize_folder_path(r"\Anime\2024\").unwrap(),
            "Anime/2024"
        );
        assert_eq!(normalize_folder_path("/Movies//4K/").unwrap(), "Movies/4K");
        assert!(normalize_folder_path("Anime/../Secret").is_err());
    }

    #[tokio::test]
    async fn custom_library_prefix_boundary_multi_source_and_series_via_episodes() {
        let db = temp_db("prefix_series");
        let lib = Library::open(&db).expect("open");
        let src_a = add_local_source(&lib, "NAS A", "/nas-a").await;
        let src_b = add_local_source(&lib, "NAS B", "/nas-b").await;

        lib.ingest_scanned_videos_with_artwork(
            src_a,
            vec![
                scanned(
                    "Anime/Frieren/Frieren.S01E01.mkv",
                    Some("Anime/Frieren/poster.jpg"),
                ),
                scanned("Anime/Frieren/Frieren.S01E02.mkv", None),
                scanned("Anime/Spirited.Away.2001.mkv", Some("Anime/poster.jpg")),
                // Anime2 MUST NOT match prefix "Anime"
                scanned("Anime2/Decoy.Movie.2020.mkv", None),
                scanned("Anime-Old/Old.Movie.2019.mkv", None),
            ],
            HashMap::from([
                (
                    "Anime/Frieren/poster.jpg".to_string(),
                    "/cache/frieren.jpg".to_string(),
                ),
                (
                    "Anime/poster.jpg".to_string(),
                    "/cache/spirited.jpg".to_string(),
                ),
            ]),
        )
        .await
        .expect("ingest A");

        lib.ingest_scanned_videos(
            src_b,
            vec![
                scanned("OVA/Akira.1988.mkv", None),
                scanned("Docs/Planet.Earth.2006.mkv", None),
            ],
        )
        .await
        .expect("ingest B");

        let created = lib
            .create_custom_library(CustomLibraryInput {
                name: "Anime Hub".into(),
                content_type: "anime".into(),
                icon: "animation".into(),
                accent_color: Some("#ff6b1a".into()),
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: Some("grid".into()),
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: false,
                allowed_profile_ids: vec![],
                folders: vec![
                    CustomLibraryFolderInput {
                        source_id: src_a.0,
                        folder_path: r"\Anime\".into(),
                    },
                    CustomLibraryFolderInput {
                        source_id: src_b.0,
                        folder_path: "/OVA/".into(),
                    },
                ],
            })
            .await
            .expect("create custom lib");

        assert_eq!(created.accent_color.as_deref(), Some("#FF6B1A"));
        assert_eq!(created.folders.len(), 2);
        assert_eq!(created.folders[0].folder_path, "Anime");
        assert_eq!(created.folders[1].folder_path, "OVA");
        // Frieren (series via episodes) + Spirited Away + Akira = 3 (Decoy & Old excluded!)
        assert_eq!(created.item_count, 3);
        assert_eq!(created.preview_posters.len(), 2);

        let items = lib
            .list_custom_library_items(created.id, None, LibraryFilter::default())
            .await
            .expect("list items");
        let titles: Vec<&str> = items.iter().map(|m| m.title.as_str()).collect();
        assert_eq!(titles.len(), 3);
        assert!(titles.iter().any(|t| t.contains("Frieren")));
        assert!(titles.iter().any(|t| t.contains("Spirited")));
        assert!(titles.iter().any(|t| t.contains("Akira")));
        assert!(!titles.iter().any(|t| t.contains("Decoy")));
        assert!(!titles.iter().any(|t| t.contains("Old")));

        let frieren = items.iter().find(|m| m.title.contains("Frieren")).unwrap();
        assert_eq!(frieren.child_count, 2);

        // Genres scoped to this custom library only
        let all_media = lib.list_media(None, 50, 0).await.unwrap();
        let decoy = all_media
            .iter()
            .find(|m| m.title.contains("Decoy"))
            .unwrap();
        lib.upsert_item_genres(frieren.id, vec!["奇幻".into(), "动画".into()])
            .await
            .unwrap();
        lib.upsert_item_genres(decoy.id, vec!["纪录片".into()])
            .await
            .unwrap();

        let genres = lib
            .list_custom_library_genres(created.id, None)
            .await
            .expect("lib genres");
        let gnames: Vec<&str> = genres.iter().map(|g| g.name.as_str()).collect();
        assert!(gnames.contains(&"奇幻"));
        assert!(gnames.contains(&"动画"));
        assert!(!gnames.contains(&"纪录片"));

        // Deleting custom library NEVER deletes underlying sources or media items
        assert!(lib.delete_custom_library(created.id).await.unwrap());
        assert_eq!(lib.list_media(None, 50, 0).await.unwrap().len(), 6);
        assert_eq!(lib.list_sources().await.unwrap().len(), 2);

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn custom_library_profile_visibility_reorder_and_cascade_source_delete() {
        let db = temp_db("profile_cascade");
        let lib = Library::open(&db).expect("open");
        let src = add_local_source(&lib, "Main", "/main").await;

        lib.ingest_scanned_videos(
            src,
            vec![
                scanned("Movies/G.Movie.2020.mkv", None),
                scanned("Movies/R.Movie.2021.mkv", None),
            ],
        )
        .await
        .unwrap();

        let owner = lib.list_profiles().await.unwrap()[0].clone();
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .unwrap();

        let lib_a = lib
            .create_custom_library(CustomLibraryInput {
                name: "Adult Only".into(),
                content_type: "mixed".into(),
                icon: "movie".into(),
                accent_color: None,
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: None,
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: true,
                allowed_profile_ids: vec![],
                folders: vec![CustomLibraryFolderInput {
                    source_id: src.0,
                    folder_path: "".into(),
                }],
            })
            .await
            .unwrap();

        let lib_b = lib
            .create_custom_library(CustomLibraryInput {
                name: "Owner Private".into(),
                content_type: "mixed".into(),
                icon: "lock".into(),
                accent_color: None,
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: None,
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: false,
                allowed_profile_ids: vec![owner.id],
                folders: vec![CustomLibraryFolderInput {
                    source_id: src.0,
                    folder_path: "Movies".into(),
                }],
            })
            .await
            .unwrap();

        let lib_c = lib
            .create_custom_library(CustomLibraryInput {
                name: "Family".into(),
                content_type: "mixed".into(),
                icon: "family".into(),
                accent_color: None,
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: None,
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: false,
                allowed_profile_ids: vec![],
                folders: vec![CustomLibraryFolderInput {
                    source_id: src.0,
                    folder_path: "Movies".into(),
                }],
            })
            .await
            .unwrap();

        // Owner sees all 3; Kids sees only Family (lib_c)
        assert_eq!(
            lib.list_custom_libraries(Some(owner.id))
                .await
                .unwrap()
                .len(),
            3
        );
        let kids_libs = lib.list_custom_libraries(Some(kids.id)).await.unwrap();
        assert_eq!(kids_libs.len(), 1);
        assert_eq!(kids_libs[0].id, lib_c.id);
        assert!(lib
            .list_custom_library_items(lib_a.id, Some(kids.id), LibraryFilter::default())
            .await
            .unwrap()
            .is_empty());

        // Reorder: C, A, B
        lib.reorder_custom_libraries(vec![lib_c.id, lib_a.id, lib_b.id])
            .await
            .unwrap();
        let reordered = lib.list_custom_libraries(None).await.unwrap();
        assert_eq!(
            reordered.iter().map(|l| l.id).collect::<Vec<_>>(),
            vec![lib_c.id, lib_a.id, lib_b.id]
        );

        // Cascade delete: deleting source removes custom_library_folder rows without breaking custom_library rows
        lib.delete_source(src).await.unwrap();
        let after_del = lib.get_custom_library(lib_c.id).await.unwrap();
        assert!(after_del.folders.is_empty());
        assert_eq!(after_del.item_count, 0);

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn prune_missing_files_in_prefixes_respects_boundaries_and_empty_guardrail() {
        let db = temp_db("prune_prefixes");
        let lib = Library::open(&db).expect("open");
        let src = add_local_source(&lib, "NAS", "/nas").await;

        lib.ingest_scanned_videos(
            src,
            vec![
                scanned("Anime/Keep.2024.mkv", None),
                scanned("Anime/Removed.2023.mkv", None),
                scanned("Anime2/Untouched.2022.mkv", None),
            ],
        )
        .await
        .unwrap();

        // Guardrail: 0 seen paths on non-empty prefix MUST prune 0 files
        let guarded = lib
            .prune_missing_files_in_prefixes(src, vec!["Anime".into()], HashSet::new())
            .await
            .unwrap();
        assert_eq!(guarded, 0);
        assert_eq!(lib.list_media(None, 20, 0).await.unwrap().len(), 3);

        // Seen only Keep.2024.mkv -> removes Removed.2023.mkv, keeps Keep.2024.mkv AND Anime2/Untouched.2022.mkv
        let seen = HashSet::from(["Anime/Keep.2024.mkv".to_string()]);
        let removed = lib
            .prune_missing_files_in_prefixes(src, vec!["Anime".into()], seen)
            .await
            .unwrap();
        assert_eq!(removed, 1);

        let remaining = lib.list_media(None, 20, 0).await.unwrap();
        let titles: Vec<&str> = remaining.iter().map(|m| m.title.as_str()).collect();
        assert_eq!(titles.len(), 2);
        assert!(titles.iter().any(|t| t.contains("Keep")));
        assert!(titles.iter().any(|t| t.contains("Untouched")));
        assert!(!titles.iter().any(|t| t.contains("Removed")));

        let _ = std::fs::remove_file(&db);
    }

    #[tokio::test]
    async fn custom_library_201_items_av1_filter_and_asc_sorts_before_limit() {
        use crate::credits::LibrarySortBy;
        use fira_scanner::filename::parse_video_filename;
        use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
        use fira_types::{HdrFormat, VideoProbeInfo};
        use fira_vfs::VfsPath;

        let db = temp_db("custom_lib_201_av1_asc");
        let lib = Library::open(&db).expect("open");
        let src = add_local_source(&lib, "NAS", "/nas").await;

        let custom = lib
            .create_custom_library(CustomLibraryInput {
                name: "Cinema 201".into(),
                content_type: "movie".into(),
                icon: "movie".into(),
                accent_color: None,
                cover_mode: "auto_collage".into(),
                custom_cover_path: None,
                default_view_mode: None,
                show_on_home: true,
                strict_kind: false,
                hide_for_kids: false,
                allowed_profile_ids: vec![],
                folders: vec![CustomLibraryFolderInput {
                    source_id: src.0,
                    folder_path: "Cinema".into(),
                }],
            })
            .await
            .unwrap();

        let mut batch = Vec::with_capacity(201);
        for i in 1..=201u32 {
            let is_av1 = i == 201;
            let is_lowest = i == 1;
            let file_name = format!("Film_{i:03}.2024.mkv");
            batch.push(ScannedVideo {
                path: VfsPath::parse(&format!("Cinema/{file_name}")).unwrap(),
                size: 2000 + u64::from(i),
                mtime_ms: 1_700_000_000 + i64::from(i),
                parsed: parse_video_filename(&file_name, Some("Cinema")),
                nfo: Some(ParsedNfo {
                    kind: Some(NfoKind::Movie),
                    title: Some(format!("Film {i:03}")),
                    year: Some(2024),
                    rating: Some(if is_lowest { 1.0 } else { 8.0 }),
                    tmdb_id: Some(20_000 + i64::from(i)),
                    ..Default::default()
                }),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 5_400_000,
                    video_codec: Some(if is_av1 { "av1".into() } else { "h264".into() }),
                    width: Some(if is_av1 { 3840 } else { 1920 }),
                    height: Some(if is_av1 { 2160 } else { 1080 }),
                    hdr: if is_av1 {
                        HdrFormat::Hdr10
                    } else {
                        HdrFormat::Sdr
                    },
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            });
        }
        lib.ingest_scanned_videos(src, batch).await.unwrap();

        lib.write(|conn| {
            for i in 1..=201i64 {
                let uid = format!("tmdb:movie:{}", 20_000 + i);
                conn.execute(
                    "UPDATE media_item SET added_at = ?1 WHERE uid = ?2",
                    params![1_700_000_000_000i64 + i * 1000, uid],
                )
                .db()?;
            }
            Ok(())
        })
        .await
        .unwrap();

        // Issue #13: Custom library AV1 filter returns sole AV1 item (#201) on page 1
        let av1_p1 = lib
            .list_custom_library_items(
                custom.id,
                None,
                LibraryFilter {
                    video_codecs: vec!["av1".into()],
                    sort_by: LibrarySortBy::TitleAsc,
                    limit: 200,
                    offset: 0,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(av1_p1.len(), 1);
        assert_eq!(av1_p1[0].title, "Film 201");

        // Issue #14: Custom library RatingAsc page 1 first item == Film 001 (1.0), stable after page 2
        let r_p1 = lib
            .list_custom_library_items(
                custom.id,
                None,
                LibraryFilter {
                    sort_by: LibrarySortBy::RatingAsc,
                    limit: 200,
                    offset: 0,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        let r_p2 = lib
            .list_custom_library_items(
                custom.id,
                None,
                LibraryFilter {
                    sort_by: LibrarySortBy::RatingAsc,
                    limit: 200,
                    offset: 200,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(r_p1.len(), 200);
        assert_eq!(r_p2.len(), 1);
        assert_eq!(r_p1[0].title, "Film 001");
        assert_eq!(r_p1[0].rating, Some(1.0));

        // Issue #14: Custom library AddedAsc page 1 first item == Film 001 (earliest), page 2 == Film 201
        let a_p1 = lib
            .list_custom_library_items(
                custom.id,
                None,
                LibraryFilter {
                    sort_by: LibrarySortBy::AddedAsc,
                    limit: 200,
                    offset: 0,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        let a_p2 = lib
            .list_custom_library_items(
                custom.id,
                None,
                LibraryFilter {
                    sort_by: LibrarySortBy::AddedAsc,
                    limit: 200,
                    offset: 200,
                    ..Default::default()
                },
            )
            .await
            .unwrap();
        assert_eq!(a_p1.len(), 200);
        assert_eq!(a_p2.len(), 1);
        assert_eq!(a_p1[0].title, "Film 001");
        assert_eq!(a_p2[0].title, "Film 201");

        let _ = std::fs::remove_file(&db);
    }
}
