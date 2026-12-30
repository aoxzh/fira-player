// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 多用户家庭档案、家长控制内容分级与分档案观影进度（PRD `NOD-05`）。
//!
//! 保留单用户 `watch_progress` 表完全兼容桌面/移动端客户端，同时为 `fira-node`
//! 与家庭共享场景提供独立的 `user_profile` 与 `profile_watch_progress` 持久化。

use crate::db::{DbResultExt, Library};
use crate::normalize::fts_query;
use fira_types::{now_ms, FiraError, MediaItemId, MediaItemSummary, MediaKind, MediaUid, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::Value as JsonValue;
use sha2::{Digest, Sha256};

/// 默认主档案稳定 UID（Migration 0010 幂等初始化，不可删除）。
pub const DEFAULT_OWNER_PROFILE_UID: &str = "owner";

/// 默认档案头像主题色（焰狮橙）。
pub const DEFAULT_AVATAR_COLOR: &str = "#FF6B1A";

/// 家庭用户档案信息（永不对外暴露 `pin_hash`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct UserProfile {
    /// 自增主键 ID。
    pub id: i64,
    /// 稳定外部标识（默认主档案为 `"owner"`）。
    pub uid: String,
    /// 档案显示名称。
    pub name: String,
    /// 头像主题色（`#RRGGBB`）。
    pub avatar_color: String,
    /// 是否启用儿童模式（限制成人内容并默认收敛至 PG 级以下）。
    pub is_kids: bool,
    /// 允许观看的最高内容分级（如 `G`、`PG`、`PG-13`、`R`、`TV-Y`、`TV-PG`、`TV-14`、`TV-MA`；`None` 表示不限）。
    pub max_rating: Option<String>,
    /// 是否已配置访问 PIN（绝不返回哈希密文）。
    pub has_pin: bool,
    /// 该档案被禁止访问的媒体源 ID 列表（默认主档案永为空，仅非主档案生效）。
    #[serde(default)]
    pub blocked_source_ids: Vec<i64>,
    /// 创建时间（Unix 毫秒）。
    pub created_at: i64,
    /// 更新时间（Unix 毫秒）。
    pub updated_at: i64,
}

impl UserProfile {
    /// 判断该档案是否启用了任何条目级访问限制（儿童模式、分级上限或禁用媒体源）。
    pub fn has_item_restrictions(&self) -> bool {
        self.is_kids || self.max_rating.is_some() || !self.effective_blocked_source_ids().is_empty()
    }

    /// 该档案实际生效的禁用媒体源 ID 列表（默认 Owner 主档案永远为空，防止锁死）。
    pub fn effective_blocked_source_ids(&self) -> &[i64] {
        if self.uid == DEFAULT_OWNER_PROFILE_UID {
            &[]
        } else {
            &self.blocked_source_ids
        }
    }
}

/// 新建用户档案输入。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CreateProfileInput {
    /// 档案名称（1..=64 字符）。
    pub name: String,
    /// 可选头像主题色（`#RRGGBB`，默认 `#FF6B1A`）。
    pub avatar_color: Option<String>,
    /// 是否启用儿童模式。
    #[serde(default)]
    pub is_kids: bool,
    /// 可选最高内容分级（空字符串视为不限）。
    pub max_rating: Option<String>,
    /// 可选访问 PIN（明文仅用于立即加盐 SHA-256 哈希，不落明文）。
    pub pin: Option<String>,
}

/// 更新用户档案输入。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpdateProfileInput {
    /// 更新显示名称（`None` 保持不变）。
    pub name: Option<String>,
    /// 更新头像主题色（`None` 保持不变）。
    pub avatar_color: Option<String>,
    /// 更新儿童模式标记（`None` 保持不变）。
    pub is_kids: Option<bool>,
    /// 更新最高分级（`Some(Some(r))` 设置，`Some(None)` 清除，`None` 保持不变）。
    pub max_rating: Option<Option<String>>,
    /// 更新访问 PIN（`Some(Some(p))` 设置新 PIN，`Some(None)` 清除 PIN，`None` 保持不变）。
    pub pin: Option<Option<String>>,
}

/// 分档案观影进度记录。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProfileWatchProgress {
    /// 所属档案 ID。
    pub profile_id: i64,
    /// 跨设备稳定影视条目 UID。
    pub media_uid: String,
    /// 当前播放位置（毫秒）。
    pub position_ms: u64,
    /// 视频总时长（毫秒）。
    pub duration_ms: u64,
    /// 是否已看完。
    pub is_watched: bool,
    /// 累计播放次数。
    pub play_count: u32,
    /// 最近播放时间（Unix 毫秒）。
    pub last_played_at: i64,
}

/// 写入分档案观影进度输入。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SaveProfileProgressInput {
    /// 影视条目稳定 UID。
    pub media_uid: String,
    /// 当前播放位置（毫秒）。
    pub position_ms: u64,
    /// 视频总时长（毫秒）。
    #[serde(default)]
    pub duration_ms: u64,
    /// 可选显式标记是否看完（超过 92% 时自动标为已看）。
    pub is_watched: Option<bool>,
    /// 可选播放时间戳（Unix 毫秒，默认使用当前时间）。
    pub last_played_at: Option<i64>,
}

/// 标准化内容分级等级（数值越大年龄限制越高）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ContentRatingTier {
    /// 全年龄 / 幼儿（`G`, `TV-Y`, `TV-G`, `U`, `0+`）。
    AllAges = 0,
    /// 家长指导 / 低龄儿童（`TV-Y7`, `PG`, `TV-PG`, `6+`, `7+`）。
    ParentalGuidance = 1,
    /// 青少年（`PG-13`, `TV-14`, `12+`, `13+`, `14+`, `15+`）。
    Teen = 2,
    /// 限制级（`R`, `TV-MA`, `16+`, `17+`）。
    Mature = 3,
    /// 仅限成人（`NC-17`, `X`, `18+`）。
    AdultsOnly = 4,
}

impl ContentRatingTier {
    /// 解析常见 MPAA / TV / 年龄分级字符串。
    pub fn parse(raw: &str) -> Option<Self> {
        let normalized = raw.trim().to_ascii_uppercase().replace(['_', ' '], "-");
        match normalized.as_str() {
            "G" | "TV-Y" | "TV-G" | "U" | "ALL" | "0+" | "EVERYONE" => Some(Self::AllAges),
            "PG" | "TV-Y7" | "TV-Y7-FV" | "TV-PG" | "6+" | "7+" | "8+" | "10+" => {
                Some(Self::ParentalGuidance)
            }
            "PG-13" | "PG13" | "TV-14" | "TV14" | "12+" | "12A" | "13+" | "14+" | "15+" => {
                Some(Self::Teen)
            }
            "R" | "TV-MA" | "TVMA" | "16+" | "17+" | "M" | "MA15+" => Some(Self::Mature),
            "NC-17" | "NC17" | "X" | "XXX" | "18+" | "R18" | "R-18" | "ADULT" => {
                Some(Self::AdultsOnly)
            }
            _ => None,
        }
    }
}

/// 规范化可选内容分级标签；空串转为 `None`，不支持的分级返回参数错误。
pub fn normalize_rating_ceiling(raw: Option<&str>) -> Result<Option<String>> {
    let Some(val) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(None);
    };
    let upper = val.to_ascii_uppercase().replace(['_', ' '], "-");
    if ContentRatingTier::parse(&upper).is_none() {
        return Err(FiraError::invalid(format!(
            "unsupported max_rating '{val}' (expected G, PG, PG-13, R, NC-17, TV-Y, TV-Y7, TV-G, TV-PG, TV-14, TV-MA, or age rating)"
        )));
    }
    Ok(Some(upper))
}

/// 校验并规范化 `#RRGGBB` 十六进制头像颜色。
pub fn normalize_avatar_color(raw: Option<&str>) -> Result<String> {
    let Some(val) = raw.map(str::trim).filter(|s| !s.is_empty()) else {
        return Ok(DEFAULT_AVATAR_COLOR.to_string());
    };
    let bytes = val.as_bytes();
    if bytes.len() == 7 && bytes[0] == b'#' && bytes[1..].iter().all(|b| b.is_ascii_hexdigit()) {
        Ok(val.to_ascii_uppercase())
    } else {
        Err(FiraError::invalid(
            "avatar_color must be a 6-digit hex color like '#FF6B1A'",
        ))
    }
}

/// 为档案 PIN 生成加盐 SHA-256 哈希（格式：`sha256$<32hex-salt>$<64hex-digest>`，零 unsafe）。
pub fn hash_profile_pin(pin: &str) -> Result<String> {
    let trimmed = pin.trim();
    if trimmed.len() < 4 || trimmed.len() > 32 {
        return Err(FiraError::invalid(
            "profile PIN must be between 4 and 32 characters",
        ));
    }
    let salt = uuid::Uuid::new_v4().simple().to_string();
    let digest = compute_salted_pin_digest(&salt, trimmed);
    Ok(format!("sha256${salt}${}", hex::encode(digest)))
}

/// 常量时间校验明文 PIN 与加盐 SHA-256 存储哈希。
pub fn verify_profile_pin_hash(pin: &str, stored_hash: &str) -> bool {
    let mut parts = stored_hash.split('$');
    let Some(scheme) = parts.next() else {
        return false;
    };
    let Some(salt) = parts.next() else {
        return false;
    };
    let Some(expected_hex) = parts.next() else {
        return false;
    };
    if scheme != "sha256" || parts.next().is_some() || salt.is_empty() {
        return false;
    }
    let Ok(expected_bytes) = hex::decode(expected_hex) else {
        return false;
    };
    let actual_bytes = compute_salted_pin_digest(salt, pin.trim());
    ct_eq_bytes(&actual_bytes, &expected_bytes)
}

fn compute_salted_pin_digest(salt: &str, pin: &str) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(salt.as_bytes());
    hasher.update(b":");
    hasher.update(pin.as_bytes());
    let digest = hasher.finalize();
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

fn ct_eq_bytes(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (&x, &y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

/// 判断单条影视元数据是否满足档案的儿童模式与最高内容分级限制。
pub fn item_allowed_for_profile(
    is_kids: bool,
    max_rating: Option<&str>,
    overlay_json_raw: &str,
    genres: &[String],
) -> bool {
    let explicit_ceiling = max_rating.and_then(ContentRatingTier::parse);
    let effective_ceiling = match (is_kids, explicit_ceiling) {
        (true, Some(c)) => Some(c.min(ContentRatingTier::ParentalGuidance)),
        (true, None) => Some(ContentRatingTier::ParentalGuidance),
        (false, ceiling) => ceiling,
    };

    let Some(ceiling) = effective_ceiling else {
        return true;
    };

    let overlay = serde_json::from_str::<JsonValue>(overlay_json_raw).ok();
    if let Some(obj) = overlay.as_ref().and_then(JsonValue::as_object) {
        if obj.get("adult").and_then(JsonValue::as_bool) == Some(true)
            && ceiling < ContentRatingTier::AdultsOnly
        {
            return false;
        }
        for key in [
            "content_rating",
            "mpaa",
            "certification",
            "parental_rating",
            "age_rating",
        ] {
            if let Some(raw_rating) = obj.get(key).and_then(JsonValue::as_str) {
                if let Some(item_tier) = ContentRatingTier::parse(raw_rating) {
                    if item_tier > ceiling {
                        return false;
                    }
                }
            }
        }
    }

    if is_kids || ceiling <= ContentRatingTier::ParentalGuidance {
        for g in genres {
            let norm = g.trim().to_ascii_lowercase();
            if is_mature_genre(&norm) {
                return false;
            }
        }
    }

    true
}

fn is_mature_genre(norm: &str) -> bool {
    matches!(
        norm,
        "horror"
            | "thriller"
            | "crime"
            | "adult"
            | "erotica"
            | "gore"
            | "slasher"
            | "war"
            | "恐怖"
            | "惊悚"
            | "犯罪"
            | "成人"
            | "限制级"
            | "情色"
            | "血腥"
            | "暴力"
    )
}

/// 规范化禁用媒体源 ID 列表：过滤非正数、排序并去重。
pub fn normalize_blocked_source_ids(ids: &[i64]) -> Vec<i64> {
    let mut out: Vec<i64> = ids.iter().copied().filter(|&id| id > 0).collect();
    out.sort_unstable();
    out.dedup();
    out
}

pub(crate) fn parse_blocked_source_ids(raw: &str) -> Vec<i64> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed == "[]" {
        return Vec::new();
    }
    serde_json::from_str::<Vec<i64>>(trimmed)
        .map(|ids| normalize_blocked_source_ids(&ids))
        .unwrap_or_default()
}

/// 判断条目关联的媒体源是否至少存在一个已启用且未被屏蔽的源（多版本条目仅当全部文件都属于被屏蔽或已禁用源时拒绝；无文件条目不因源 ACL 误伤）。
pub(crate) fn item_source_allowed_for_blocked_ids(
    conn: &Connection,
    item_id: i64,
    blocked_source_ids: &[i64],
) -> Result<bool> {
    if blocked_source_ids.is_empty() {
        return Ok(true);
    }
    let mut stmt = conn
        .prepare_cached(
            "SELECT DISTINCT mf.source_id, s.enabled
             FROM media_item_file mif
             INNER JOIN media_file mf ON mf.id = mif.file_id
             INNER JOIN source s ON s.id = mf.source_id
             WHERE mif.item_id = ?1
             UNION
             SELECT DISTINCT mf.source_id, s.enabled
             FROM media_item ep
             INNER JOIN media_item_file mif ON mif.item_id = ep.id
             INNER JOIN media_file mf ON mf.id = mif.file_id
             INNER JOIN source s ON s.id = mf.source_id
             WHERE ep.parent_id = ?1",
        )
        .db()?;
    let rows = stmt
        .query_map(params![item_id], |r| {
            Ok((r.get::<_, i64>(0)?, r.get::<_, i32>(1)? != 0))
        })
        .db()?;
    let mut has_any = false;
    for row in rows {
        let (sid, enabled) = row.db()?;
        has_any = true;
        if enabled && !blocked_source_ids.contains(&sid) {
            return Ok(true);
        }
    }
    Ok(!has_any)
}

fn row_to_profile(row: &rusqlite::Row<'_>) -> rusqlite::Result<UserProfile> {
    let pin_hash: Option<String> = row.get(6)?;
    let uid: String = row.get(1)?;
    let blocked_raw: String = row.get(9).unwrap_or_else(|_| "[]".to_string());
    let blocked_source_ids = if uid == DEFAULT_OWNER_PROFILE_UID {
        Vec::new()
    } else {
        parse_blocked_source_ids(&blocked_raw)
    };
    Ok(UserProfile {
        id: row.get(0)?,
        uid,
        name: row.get(2)?,
        avatar_color: row.get(3)?,
        is_kids: row.get::<_, i32>(4)? != 0,
        max_rating: row.get(5)?,
        has_pin: pin_hash.as_deref().is_some_and(|s| !s.is_empty()),
        blocked_source_ids,
        created_at: row.get(7)?,
        updated_at: row.get(8)?,
    })
}

pub(crate) fn load_profile_by_id(conn: &Connection, id: i64) -> Result<UserProfile> {
    conn.query_row(
        "SELECT id, uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at,
                COALESCE(blocked_source_ids_json, '[]')
         FROM user_profile WHERE id = ?1",
        params![id],
        row_to_profile,
    )
    .optional()
    .db()?
    .ok_or_else(|| FiraError::not_found(format!("user profile {id} not found")))
}

pub(crate) fn load_item_genres(conn: &Connection, item_id: i64) -> Result<Vec<String>> {
    let mut stmt = conn
        .prepare(
            "SELECT g.name
             FROM media_genre mg
             INNER JOIN genre g ON g.id = mg.genre_id
             WHERE mg.item_id = ?1",
        )
        .db()?;
    let rows = stmt
        .query_map(params![item_id], |r| r.get::<_, String>(0))
        .db()?;
    let mut out = Vec::new();
    for r in rows {
        out.push(r.db()?);
    }
    Ok(out)
}

/// 结合数据库内标签、私密 NSFW 标记、所属剧集父级分级与档案禁用媒体源 ACL，判断条目是否允许指定家庭档案访问。
pub(crate) fn item_allowed_for_profile_in_db(
    conn: &Connection,
    profile: &UserProfile,
    item_id: i64,
    parent_id: Option<i64>,
    overlay_json: &str,
) -> Result<bool> {
    let blocked = profile.effective_blocked_source_ids();
    if !blocked.is_empty() && !item_source_allowed_for_blocked_ids(conn, item_id, blocked)? {
        return Ok(false);
    }
    if !profile.is_kids && profile.max_rating.is_none() {
        return Ok(true);
    }
    let restricts_nsfw = profile.is_kids
        || profile
            .max_rating
            .as_deref()
            .and_then(ContentRatingTier::parse)
            .is_some_and(|t| t < ContentRatingTier::AdultsOnly);
    if restricts_nsfw {
        let item_is_nsfw: i64 = conn
            .query_row(
                "SELECT COALESCE(is_nsfw, 0) FROM media_item WHERE id = ?1",
                params![item_id],
                |r| r.get(0),
            )
            .optional()
            .db()?
            .unwrap_or(0);
        if item_is_nsfw != 0 {
            return Ok(false);
        }
    }
    let genres = load_item_genres(conn, item_id)?;
    if !item_allowed_for_profile(
        profile.is_kids,
        profile.max_rating.as_deref(),
        overlay_json,
        &genres,
    ) {
        return Ok(false);
    }
    if let Some(pid) = parent_id {
        let parent_row: Option<(String, i64)> = conn
            .query_row(
                "SELECT COALESCE(overlay_json, ''), COALESCE(is_nsfw, 0) FROM media_item WHERE id = ?1",
                params![pid],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()
            .db()?;
        let (parent_overlay, parent_is_nsfw) = parent_row.unwrap_or_else(|| (String::new(), 0));
        if restricts_nsfw && parent_is_nsfw != 0 {
            return Ok(false);
        }
        let parent_genres = load_item_genres(conn, pid)?;
        if !item_allowed_for_profile(
            profile.is_kids,
            profile.max_rating.as_deref(),
            &parent_overlay,
            &parent_genres,
        ) {
            return Ok(false);
        }
    }
    Ok(true)
}

pub(crate) struct ProfileMediaCandidate {
    pub(crate) summary: MediaItemSummary,
    pub(crate) overlay_json: String,
}

pub(crate) fn collect_profile_candidates(
    stmt: &mut rusqlite::Statement<'_>,
    params: impl rusqlite::Params,
) -> Result<Vec<ProfileMediaCandidate>> {
    let rows = stmt
        .query_map(params, |r| {
            let kind_str: String = r.get(2)?;
            Ok(ProfileMediaCandidate {
                summary: MediaItemSummary {
                    id: MediaItemId(r.get(0)?),
                    uid: MediaUid(r.get(1)?),
                    kind: MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                    parent_id: r.get::<_, Option<i64>>(3)?.map(MediaItemId),
                    season_no: r.get::<_, Option<i64>>(4)?.map(|v| v as u32),
                    episode_no: r.get::<_, Option<i64>>(5)?.map(|v| v as u32),
                    title: r.get(6)?,
                    original_title: r.get(7)?,
                    year: r.get(8)?,
                    overview: r.get(9)?,
                    rating: r.get::<_, Option<f64>>(10)?.map(|v| v as f32),
                    duration_ms: r.get::<_, i64>(11)?.max(0) as u64,
                    poster_path: r.get(12)?,
                    backdrop_path: r.get(13)?,
                    resolution_badge: r.get(14)?,
                    hdr_badge: r.get(15)?,
                    video_codec: r.get(16)?,
                    position_ms: r.get::<_, i64>(17)?.max(0) as u64,
                    is_watched: r.get::<_, i32>(18)? != 0,
                    is_favorite: r.get::<_, i32>(19)? != 0,
                    child_count: r.get::<_, i64>(20)?.max(0) as u32,
                },
                overlay_json: r.get(21)?,
            })
        })
        .db()?;
    let mut out = Vec::new();
    for item in rows {
        out.push(item.db()?);
    }
    Ok(out)
}

pub(crate) fn resolve_profile_in_db(
    conn: &rusqlite::Connection,
    selector: &str,
) -> Result<UserProfile> {
    let trimmed = selector.trim();
    if trimmed.is_empty() {
        return Err(FiraError::invalid("profile selector must not be empty"));
    }
    if let Ok(id) = trimmed.parse::<i64>() {
        let mut stmt = conn
            .prepare_cached(
                "SELECT id, uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at,
                        COALESCE(blocked_source_ids_json, '[]')
                 FROM user_profile WHERE id = ?1",
            )
            .db()?;
        if let Some(profile) = stmt
            .query_row(params![id], row_to_profile)
            .optional()
            .db()?
        {
            return Ok(profile);
        }
    }
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at,
                    COALESCE(blocked_source_ids_json, '[]')
             FROM user_profile WHERE uid = ?1",
        )
        .db()?;
    stmt.query_row(params![trimmed], row_to_profile)
        .optional()
        .db()?
        .ok_or_else(|| FiraError::not_found(format!("user profile '{trimmed}' not found")))
}

pub(crate) fn load_active_profile_in_db(
    conn: &rusqlite::Connection,
    active_profile_setting_key: &str,
) -> Result<UserProfile> {
    let mut stmt = conn
        .prepare_cached("SELECT value FROM setting WHERE key = ?1")
        .db()?;
    let active_raw: Option<String> = stmt
        .query_row(params![active_profile_setting_key], |r| r.get(0))
        .optional()
        .db()?;
    if let Some(raw) = active_raw.filter(|s| !s.trim().is_empty()) {
        if let Ok(profile) = resolve_profile_in_db(conn, &raw) {
            return Ok(profile);
        }
    }
    resolve_profile_in_db(conn, DEFAULT_OWNER_PROFILE_UID)
}

impl Library {
    /// 列出全部家庭用户档案（默认主档案排在最前）。
    pub async fn list_profiles(&self) -> Result<Vec<UserProfile>> {
        self.read(|conn| {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at,
                            COALESCE(blocked_source_ids_json, '[]')
                     FROM user_profile
                     ORDER BY CASE WHEN uid = 'owner' THEN 0 ELSE 1 END ASC, id ASC",
                )
                .db()?;
            let rows = stmt.query_map([], row_to_profile).db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 按主键 ID 读取单个用户档案。
    pub async fn get_profile(&self, id: i64) -> Result<UserProfile> {
        self.read(move |conn| load_profile_by_id(conn, id)).await
    }

    /// 按主键数字 ID 或稳定 `uid`（如 `"owner"` 或 `"1"`）解析用户档案。
    pub async fn resolve_profile(&self, selector: &str) -> Result<UserProfile> {
        let trimmed = selector.trim().to_string();
        if trimmed.is_empty() {
            return Err(FiraError::invalid("profile selector must not be empty"));
        }
        self.read(move |conn| resolve_profile_in_db(conn, &trimmed))
            .await
    }

    /// 新建用户档案并返回完整记录。
    pub async fn create_profile(&self, input: CreateProfileInput) -> Result<UserProfile> {
        let name = input.name.trim().to_string();
        if name.is_empty() || name.chars().count() > 64 {
            return Err(FiraError::invalid(
                "profile name must be between 1 and 64 characters",
            ));
        }
        let avatar_color = normalize_avatar_color(input.avatar_color.as_deref())?;
        let max_rating = normalize_rating_ceiling(input.max_rating.as_deref())?;
        let pin_hash = match input
            .pin
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(pin) => Some(hash_profile_pin(pin)?),
            None => None,
        };
        let is_kids = input.is_kids;
        let uid = format!("prof_{}", uuid::Uuid::new_v4().simple());

        self.write(move |conn| {
            let now = now_ms();
            conn.execute(
                "INSERT INTO user_profile
                 (uid, name, avatar_color, is_kids, max_rating, pin_hash, created_at, updated_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                params![
                    uid,
                    name,
                    avatar_color,
                    i32::from(is_kids),
                    max_rating,
                    pin_hash,
                    now,
                    now,
                ],
            )
            .db()?;
            let id = conn.last_insert_rowid();
            load_profile_by_id(conn, id)
        })
        .await
    }

    /// 更新现有用户档案属性（名称、头像色、儿童模式、分级上限与 PIN）。
    pub async fn update_profile(&self, id: i64, input: UpdateProfileInput) -> Result<UserProfile> {
        let next_name = match input.name {
            Some(raw) => {
                let trimmed = raw.trim().to_string();
                if trimmed.is_empty() || trimmed.chars().count() > 64 {
                    return Err(FiraError::invalid(
                        "profile name must be between 1 and 64 characters",
                    ));
                }
                Some(trimmed)
            }
            None => None,
        };
        let next_color = match input.avatar_color {
            Some(raw) => Some(normalize_avatar_color(Some(&raw))?),
            None => None,
        };
        let next_rating = match input.max_rating {
            Some(opt) => Some(normalize_rating_ceiling(opt.as_deref())?),
            None => None,
        };
        let next_pin_hash = match input.pin {
            Some(Some(raw)) if !raw.trim().is_empty() => Some(Some(hash_profile_pin(&raw)?)),
            Some(_) => Some(None),
            None => None,
        };
        let next_is_kids = input.is_kids;

        self.write(move |conn| {
            let existing = load_profile_by_id(conn, id)?;
            let existing_pin_hash: Option<String> = conn
                .query_row(
                    "SELECT pin_hash FROM user_profile WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .db()?;

            let final_name = next_name.unwrap_or(existing.name);
            let final_color = next_color.unwrap_or(existing.avatar_color);
            let final_kids = next_is_kids.unwrap_or(existing.is_kids);
            let final_rating = next_rating.unwrap_or(existing.max_rating);
            let final_pin = next_pin_hash.unwrap_or(existing_pin_hash);

            conn.execute(
                "UPDATE user_profile
                 SET name = ?1, avatar_color = ?2, is_kids = ?3, max_rating = ?4, pin_hash = ?5, updated_at = ?6
                 WHERE id = ?7",
                params![
                    final_name,
                    final_color,
                    i32::from(final_kids),
                    final_rating,
                    final_pin,
                    now_ms(),
                    id,
                ],
            )
            .db()?;
            load_profile_by_id(conn, id)
        })
        .await
    }

    /// 删除指定用户档案（默认 `"owner"` 档案受保护不可删除；级联清理该档案的观影进度与视频书签）。
    pub async fn delete_profile(&self, id: i64) -> Result<bool> {
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let uid: Option<String> = tx
                .query_row(
                    "SELECT uid FROM user_profile WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(uid) = uid else {
                tx.commit().db()?;
                return Ok(false);
            };
            if uid == DEFAULT_OWNER_PROFILE_UID {
                return Err(FiraError::invalid("cannot delete default Owner profile"));
            }
            tx.execute(
                "DELETE FROM video_bookmark WHERE profile_id = ?1",
                params![id],
            )
            .db()?;
            let affected = tx
                .execute("DELETE FROM user_profile WHERE id = ?1", params![id])
                .db()?;
            tx.commit().db()?;
            Ok(affected > 0)
        })
        .await
    }

    /// 校验用户档案的可选 PIN（未设置 PIN 时返回 `Ok(true)`；档案不存在时返回 `NotFound`）。
    pub async fn verify_profile_pin(&self, id: i64, pin: String) -> Result<bool> {
        self.read(move |conn| {
            let row: Option<Option<String>> = conn
                .query_row(
                    "SELECT pin_hash FROM user_profile WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let Some(stored) = row else {
                return Err(FiraError::not_found(format!("user profile {id} not found")));
            };
            let Some(hash) = stored.filter(|s| !s.is_empty()) else {
                return Ok(true);
            };
            Ok(verify_profile_pin_hash(&pin, &hash))
        })
        .await
    }

    /// 读取指定家庭档案被屏蔽的媒体源 ID 列表（默认 Owner 主档案始终返回空列表）。
    pub async fn get_profile_blocked_sources(&self, profile_id: i64) -> Result<Vec<i64>> {
        self.read(move |conn| {
            let profile = load_profile_by_id(conn, profile_id)?;
            Ok(profile.effective_blocked_source_ids().to_vec())
        })
        .await
    }

    /// 设置指定家庭档案被屏蔽的媒体源 ID 列表（拒绝在默认 Owner 主档案上屏蔽媒体源）。
    pub async fn set_profile_blocked_sources(
        &self,
        profile_id: i64,
        blocked_source_ids: Vec<i64>,
    ) -> Result<Vec<i64>> {
        let normalized = normalize_blocked_source_ids(&blocked_source_ids);
        self.write(move |conn| {
            let profile = load_profile_by_id(conn, profile_id)?;
            if profile.uid == DEFAULT_OWNER_PROFILE_UID {
                if normalized.is_empty() {
                    return Ok(Vec::new());
                }
                return Err(FiraError::invalid(
                    "cannot block sources on default Owner profile",
                ));
            }
            let encoded = serde_json::to_string(&normalized)
                .map_err(|e| FiraError::internal(format!("encode blocked_source_ids: {e}")))?;
            conn.execute(
                "UPDATE user_profile SET blocked_source_ids_json = ?1, updated_at = ?2 WHERE id = ?3",
                params![encoded, now_ms(), profile_id],
            )
            .db()?;
            Ok(normalized)
        })
        .await
    }

    /// 列出指定档案的全部观影进度（按最近播放倒序）。
    pub async fn list_profile_progress(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<ProfileWatchProgress>> {
        self.read(move |conn| {
            let _ = load_profile_by_id(conn, profile_id)?;
            let mut stmt = conn
                .prepare(
                    "SELECT profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at
                     FROM profile_watch_progress
                     WHERE profile_id = ?1
                     ORDER BY last_played_at DESC, media_uid ASC
                     LIMIT ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(params![profile_id, i64::from(limit)], |r| {
                    Ok(ProfileWatchProgress {
                        profile_id: r.get(0)?,
                        media_uid: r.get(1)?,
                        position_ms: r.get::<_, i64>(2)?.max(0) as u64,
                        duration_ms: r.get::<_, i64>(3)?.max(0) as u64,
                        is_watched: r.get::<_, i32>(4)? != 0,
                        play_count: r.get::<_, i64>(5)?.max(0) as u32,
                        last_played_at: r.get(6)?,
                    })
                })
                .db()?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.db()?);
            }
            Ok(out)
        })
        .await
    }

    /// 读取指定档案在单个影片上的观影进度。
    pub async fn get_profile_progress(
        &self,
        profile_id: i64,
        media_uid: String,
    ) -> Result<Option<ProfileWatchProgress>> {
        self.read(move |conn| {
            let _ = load_profile_by_id(conn, profile_id)?;
            conn.query_row(
                "SELECT profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at
                 FROM profile_watch_progress
                 WHERE profile_id = ?1 AND media_uid = ?2",
                params![profile_id, media_uid],
                |r| {
                    Ok(ProfileWatchProgress {
                        profile_id: r.get(0)?,
                        media_uid: r.get(1)?,
                        position_ms: r.get::<_, i64>(2)?.max(0) as u64,
                        duration_ms: r.get::<_, i64>(3)?.max(0) as u64,
                        is_watched: r.get::<_, i32>(4)? != 0,
                        play_count: r.get::<_, i64>(5)?.max(0) as u32,
                        last_played_at: r.get(6)?,
                    })
                },
            )
            .optional()
            .db()
        })
        .await
    }

    /// 保存指定档案的观影进度（播放超过 92% 自动标记已看；完全隔离于其他档案和单用户 `watch_progress`）。
    pub async fn save_profile_progress(
        &self,
        profile_id: i64,
        input: SaveProfileProgressInput,
    ) -> Result<ProfileWatchProgress> {
        let media_uid = input.media_uid.trim().to_string();
        if media_uid.is_empty() {
            return Err(FiraError::invalid("media_uid must not be empty"));
        }
        let is_watched = crate::compute_is_watched(
            input.is_watched.unwrap_or(false),
            input.position_ms,
            input.duration_ms,
        );
        let last_played_at = input
            .last_played_at
            .filter(|&ts| ts > 0)
            .unwrap_or_else(now_ms);
        let position_ms = input.position_ms;
        let duration_ms = input.duration_ms;

        self.write(move |conn| {
            let _ = load_profile_by_id(conn, profile_id)?;
            conn.execute(
                "INSERT INTO profile_watch_progress
                 (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                 VALUES (?1, ?2, ?3, ?4, ?5, 1, ?6)
                 ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                   position_ms = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (profile_watch_progress.position_ms > 0 OR profile_watch_progress.is_watched = 1)
                     THEN profile_watch_progress.position_ms
                     ELSE excluded.position_ms
                   END,
                   duration_ms = CASE
                     WHEN excluded.duration_ms > 0 THEN excluded.duration_ms
                     ELSE profile_watch_progress.duration_ms
                   END,
                   is_watched = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (profile_watch_progress.position_ms > 0 OR profile_watch_progress.is_watched = 1)
                     THEN profile_watch_progress.is_watched
                     ELSE excluded.is_watched
                   END,
                   play_count = CASE
                     WHEN excluded.is_watched = 1 AND profile_watch_progress.is_watched = 0
                     THEN profile_watch_progress.play_count + 1
                     ELSE profile_watch_progress.play_count
                   END,
                   last_played_at = CASE
                     WHEN excluded.position_ms = 0 AND excluded.is_watched = 0
                          AND (profile_watch_progress.position_ms > 0 OR profile_watch_progress.is_watched = 1)
                     THEN profile_watch_progress.last_played_at
                     ELSE excluded.last_played_at
                   END",
                params![
                    profile_id,
                    media_uid,
                    position_ms as i64,
                    duration_ms as i64,
                    i32::from(is_watched),
                    last_played_at,
                ],
            )
            .db()?;

            conn.query_row(
                "SELECT profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at
                 FROM profile_watch_progress
                 WHERE profile_id = ?1 AND media_uid = ?2",
                params![profile_id, media_uid],
                |r| {
                    Ok(ProfileWatchProgress {
                        profile_id: r.get(0)?,
                        media_uid: r.get(1)?,
                        position_ms: r.get::<_, i64>(2)?.max(0) as u64,
                        duration_ms: r.get::<_, i64>(3)?.max(0) as u64,
                        is_watched: r.get::<_, i32>(4)? != 0,
                        play_count: r.get::<_, i64>(5)?.max(0) as u32,
                        last_played_at: r.get(6)?,
                    })
                },
            )
            .db()
        })
        .await
    }

    /// 清理指定档案在单个影片上的 `profile_watch_progress` 记录（用于默认主档案以 `watch_progress` 为权威源时消除陈旧覆盖）。
    pub async fn delete_profile_progress_row(
        &self,
        profile_id: i64,
        media_uid: String,
    ) -> Result<()> {
        self.write(move |conn| {
            conn.execute(
                "DELETE FROM profile_watch_progress WHERE profile_id = ?1 AND media_uid = ?2",
                params![profile_id, media_uid],
            )
            .db()?;
            Ok(())
        })
        .await
    }

    /// 按档案显式切换单个条目（电影、单集或整部剧集）的已看/未看状态：
    /// - 默认 `"owner"` 主档案写入 `watch_progress`（兼容单用户与跨设备同步）并清理陈旧 `profile_watch_progress` 行；
    /// - 家庭成员档案仅写入 `profile_watch_progress`，严格不污染主档案与其他成员。
    pub async fn set_item_watched_for_profile(
        &self,
        item_id: MediaItemId,
        watched: bool,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.get_profile(profile_id).await?;
        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            self.set_item_watched(item_id, watched).await?;
            self.write(move |conn| {
                conn.execute(
                    "DELETE FROM profile_watch_progress
                     WHERE profile_id = ?1
                       AND media_uid IN (
                         SELECT uid FROM media_item WHERE id = ?2 OR parent_id = ?2
                       )",
                    params![profile_id, item_id.0],
                )
                .db()?;
                Ok(())
            })
            .await?;
            return Ok(());
        }

        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let info: Option<(String, MediaKind, i64)> = tx
                .query_row(
                    "SELECT uid, kind, duration_ms FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        let kind_str: String = r.get(1)?;
                        Ok((
                            r.get::<_, String>(0)?,
                            MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                            r.get::<_, i64>(2)?.max(0),
                        ))
                    },
                )
                .optional()
                .db()?;

            let Some((uid, kind, duration_ms)) = info else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };

            let mut targets = vec![(uid, duration_ms)];
            if kind == MediaKind::Series {
                let mut stmt = tx
                    .prepare(
                        "SELECT uid, duration_ms FROM media_item WHERE parent_id = ?1 AND kind = 'episode'",
                    )
                    .db()?;
                let rows = stmt
                    .query_map(params![item_id.0], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0)))
                    })
                    .db()?;
                for row in rows {
                    targets.push(row.db()?);
                }
            }

            for (target_uid, target_dur) in targets {
                if watched {
                    tx.execute(
                        "INSERT INTO profile_watch_progress
                         (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                         VALUES (?1, ?2, ?3, ?3, 1, 1, ?4)
                         ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                           duration_ms = CASE
                             WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                             ELSE excluded.duration_ms
                           END,
                           position_ms = CASE
                             WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                             ELSE excluded.position_ms
                           END,
                           is_watched = 1,
                           play_count = CASE
                             WHEN profile_watch_progress.is_watched = 0 THEN MAX(profile_watch_progress.play_count, 0) + 1
                             ELSE MAX(profile_watch_progress.play_count, 1)
                           END,
                           last_played_at = excluded.last_played_at",
                        params![profile_id, target_uid, target_dur, now],
                    )
                    .db()?;
                } else {
                    tx.execute(
                        "INSERT INTO profile_watch_progress
                         (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                         VALUES (?1, ?2, 0, ?3, 0, 0, ?4)
                         ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                           position_ms = 0,
                           is_watched = 0,
                           last_played_at = excluded.last_played_at",
                        params![profile_id, target_uid, target_dur, now],
                    )
                    .db()?;
                }
            }

            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 按档案显式切换剧集指定季全部单集的已看/未看状态，返回更新的分集数量。
    pub async fn set_season_watched_for_profile(
        &self,
        series_id: MediaItemId,
        season_number: i32,
        watched: bool,
        profile_id: i64,
    ) -> Result<u32> {
        let profile = self.get_profile(profile_id).await?;
        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            let updated = self
                .set_season_watched(series_id, season_number, watched)
                .await?;
            self.write(move |conn| {
                conn.execute(
                    "DELETE FROM profile_watch_progress
                     WHERE profile_id = ?1
                       AND media_uid IN (
                         SELECT uid FROM media_item
                         WHERE parent_id = ?2 AND kind = 'episode' AND COALESCE(season_no, 0) = ?3
                       )",
                    params![profile_id, series_id.0, season_number],
                )
                .db()?;
                Ok(())
            })
            .await?;
            return Ok(updated);
        }

        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let mut stmt = tx
                .prepare(
                    "SELECT uid, duration_ms
                     FROM media_item
                     WHERE parent_id = ?1 AND kind = 'episode' AND COALESCE(season_no, 0) = ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(params![series_id.0, season_number], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?.max(0)))
                })
                .db()?;
            let mut targets = Vec::new();
            for row in rows {
                targets.push(row.db()?);
            }
            drop(stmt);

            let mut updated = 0u32;
            for (uid, dur) in targets {
                if watched {
                    tx.execute(
                        "INSERT INTO profile_watch_progress
                         (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                         VALUES (?1, ?2, ?3, ?3, 1, 1, ?4)
                         ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                           duration_ms = CASE
                             WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                             ELSE excluded.duration_ms
                           END,
                           position_ms = CASE
                             WHEN profile_watch_progress.duration_ms > 0 THEN profile_watch_progress.duration_ms
                             ELSE excluded.position_ms
                           END,
                           is_watched = 1,
                           play_count = MAX(profile_watch_progress.play_count, 1),
                           last_played_at = excluded.last_played_at",
                        params![profile_id, uid, dur, now],
                    )
                    .db()?;
                } else {
                    tx.execute(
                        "INSERT INTO profile_watch_progress
                         (profile_id, media_uid, position_ms, duration_ms, is_watched, play_count, last_played_at)
                         VALUES (?1, ?2, 0, ?3, 0, 0, ?4)
                         ON CONFLICT(profile_id, media_uid) DO UPDATE SET
                           position_ms = 0,
                           is_watched = 0,
                           last_played_at = excluded.last_played_at",
                        params![profile_id, uid, dur, now],
                    )
                    .db()?;
                }
                updated += 1;
            }
            tx.commit().db()?;
            Ok(updated)
        })
        .await
    }

    /// 按档案清除单个条目的「继续观看」未看完续播断点（不将其标记为已看，不改动已看状态）。
    pub async fn clear_watch_progress_for_profile(
        &self,
        item_id: MediaItemId,
        profile_id: i64,
    ) -> Result<()> {
        let profile = self.get_profile(profile_id).await?;
        if profile.uid == DEFAULT_OWNER_PROFILE_UID {
            self.clear_watch_progress(item_id).await?;
            let now = now_ms();
            self.write(move |conn| {
                conn.execute(
                    "UPDATE profile_watch_progress
                     SET position_ms = 0, is_watched = 0, last_played_at = ?3
                     WHERE profile_id = ?1
                       AND is_watched = 0
                       AND position_ms > 0
                       AND media_uid IN (
                         SELECT uid FROM media_item WHERE id = ?2 OR parent_id = ?2
                       )",
                    params![profile_id, item_id.0, now],
                )
                .db()?;
                Ok(())
            })
            .await?;
            return Ok(());
        }

        let now = now_ms();
        self.write(move |conn| {
            let tx = conn.transaction().db()?;
            let info: Option<(String, MediaKind)> = tx
                .query_row(
                    "SELECT uid, kind FROM media_item WHERE id = ?1",
                    params![item_id.0],
                    |r| {
                        let kind_str: String = r.get(1)?;
                        Ok((
                            r.get::<_, String>(0)?,
                            MediaKind::parse(&kind_str).unwrap_or(MediaKind::Other),
                        ))
                    },
                )
                .optional()
                .db()?;

            let Some((uid, kind)) = info else {
                return Err(FiraError::not_found(format!(
                    "media item {item_id} not found"
                )));
            };

            let mut target_uids = vec![uid];
            if kind == MediaKind::Series {
                let mut stmt = tx
                    .prepare("SELECT uid FROM media_item WHERE parent_id = ?1 AND kind = 'episode'")
                    .db()?;
                let rows = stmt
                    .query_map(params![item_id.0], |r| r.get::<_, String>(0))
                    .db()?;
                for row in rows {
                    target_uids.push(row.db()?);
                }
            }

            for target_uid in target_uids {
                tx.execute(
                    "UPDATE profile_watch_progress
                     SET position_ms = 0, is_watched = 0, last_played_at = ?3
                     WHERE profile_id = ?1 AND media_uid = ?2 AND is_watched = 0 AND position_ms > 0",
                    params![profile_id, target_uid, now],
                )
                .db()?;
            }
            tx.commit().db()?;
            Ok(())
        })
        .await
    }

    /// 按档案列出影视条目：绑定该档案的独立观影进度并强制执行儿童模式 / `max_rating` 家长过滤。
    pub async fn list_media_for_profile(
        &self,
        profile_id: i64,
        kind: Option<MediaKind>,
        query: Option<String>,
        limit: u32,
        offset: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        let search_fts = query.as_deref().and_then(fts_query);
        let has_query = query
            .as_deref()
            .map(str::trim)
            .is_some_and(|s| !s.is_empty());
        if has_query && search_fts.is_none() {
            return Ok(Vec::new());
        }

        self.read(move |conn| {
            let profile = load_profile_by_id(conn, profile_id)?;
            let is_owner = profile.uid == DEFAULT_OWNER_PROFILE_UID;
            let needs_filter = profile.has_item_restrictions();
            let overlay_col = if profile.is_kids || profile.max_rating.is_some() {
                "COALESCE(m.overlay_json, '')"
            } else {
                "''"
            };
            let progress_cols = if is_owner {
                "CASE
                   WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                   THEN p.position_ms
                   ELSE COALESCE(w.position_ms, 0)
                 END,
                 CASE
                   WHEN p.media_uid IS NOT NULL AND (w.item_uid IS NULL OR p.last_played_at > w.last_played_at)
                   THEN p.is_watched
                   ELSE COALESCE(w.is_watched, 0)
                 END"
            } else {
                "COALESCE(p.position_ms, 0), COALESCE(p.is_watched, 0)"
            };
            let progress_join = if is_owner {
                "LEFT JOIN profile_watch_progress p
                   ON p.media_uid = m.uid AND p.profile_id = ?1
                 LEFT JOIN watch_progress w
                   ON w.item_uid = m.uid"
            } else {
                "LEFT JOIN profile_watch_progress p
                   ON p.media_uid = m.uid AND p.profile_id = ?1"
            };

            let candidates = if let Some(fts) = search_fts {
                if let Some(k) = kind {
                    let limit_clause = if needs_filter { "" } else { " LIMIT ?4 OFFSET ?5" };
                    let sql = format!(
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                {progress_cols}, m.is_favorite, 0, {overlay_col}
                         FROM search_index s
                         INNER JOIN media_item m ON m.id = s.item_id
                         {progress_join}
                         WHERE search_index MATCH ?2 AND m.kind = ?3
                           AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                           AND m.is_nsfw = 0
                         ORDER BY bm25(search_index) ASC{limit_clause}"
                    );
                    let mut stmt = conn.prepare_cached(&sql).db()?;
                    if needs_filter {
                        collect_profile_candidates(&mut stmt, params![profile_id, fts, k.as_str()])?
                    } else {
                        collect_profile_candidates(
                            &mut stmt,
                            params![profile_id, fts, k.as_str(), i64::from(limit), i64::from(offset)],
                        )?
                    }
                } else {
                    let limit_clause = if needs_filter { "" } else { " LIMIT ?3 OFFSET ?4" };
                    let sql = format!(
                        "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                                m.title, m.original_title, m.year,
                                CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                                m.rating, m.duration_ms,
                                m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                                {progress_cols}, m.is_favorite, 0, {overlay_col}
                         FROM search_index s
                         INNER JOIN media_item m ON m.id = s.item_id
                         {progress_join}
                         WHERE search_index MATCH ?2
                           AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                           AND m.is_nsfw = 0
                         ORDER BY bm25(search_index) ASC{limit_clause}"
                    );
                    let mut stmt = conn.prepare_cached(&sql).db()?;
                    if needs_filter {
                        collect_profile_candidates(&mut stmt, params![profile_id, fts])?
                    } else {
                        collect_profile_candidates(
                            &mut stmt,
                            params![profile_id, fts, i64::from(limit), i64::from(offset)],
                        )?
                    }
                }
            } else if let Some(k) = kind {
                let top_predicate = match k {
                    MediaKind::Movie | MediaKind::Series => "AND m.parent_id IS NULL",
                    MediaKind::Other => {
                        "AND m.parent_id IS NULL AND COALESCE(m.extra_type, '') = ''"
                    }
                    MediaKind::Season | MediaKind::Episode => "",
                };
                let limit_clause = if needs_filter { "" } else { " LIMIT ?3 OFFSET ?4" };
                let sql = format!(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            {progress_cols}, m.is_favorite, 0, {overlay_col}
                     FROM media_item m
                     {progress_join}
                     WHERE m.kind = ?2
                       {top_predicate}
                       AND m.is_nsfw = 0
                     ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC{limit_clause}"
                );
                let mut stmt = conn.prepare_cached(&sql).db()?;
                if needs_filter {
                    collect_profile_candidates(&mut stmt, params![profile_id, k.as_str()])?
                } else {
                    collect_profile_candidates(
                        &mut stmt,
                        params![profile_id, k.as_str(), i64::from(limit), i64::from(offset)],
                    )?
                }
            } else {
                let limit_clause = if needs_filter { "" } else { " LIMIT ?2 OFFSET ?3" };
                let sql = format!(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            m.poster_path, m.backdrop_path, m.resolution_badge, m.hdr_badge, m.video_codec,
                            {progress_cols}, m.is_favorite, 0, {overlay_col}
                     FROM media_item m
                     {progress_join}
                     WHERE m.kind IN ('movie', 'series', 'other')
                       AND m.parent_id IS NULL
                       AND COALESCE(m.extra_type, '') = ''
                       AND m.is_nsfw = 0
                     ORDER BY m.added_at DESC, m.sort_title ASC, m.id DESC{limit_clause}"
                );
                let mut stmt = conn.prepare_cached(&sql).db()?;
                if needs_filter {
                    collect_profile_candidates(&mut stmt, params![profile_id])?
                } else {
                    collect_profile_candidates(
                        &mut stmt,
                        params![profile_id, i64::from(limit), i64::from(offset)],
                    )?
                }
            };

            let mut filtered = Vec::with_capacity(candidates.len().min(limit as usize));
            if !needs_filter {
                for cand in candidates {
                    filtered.push(cand.summary);
                }
            } else {
                let mut skipped = 0u32;
                for cand in candidates {
                    if !item_allowed_for_profile_in_db(
                        conn,
                        &profile,
                        cand.summary.id.0,
                        cand.summary.parent_id.map(|p| p.0),
                        &cand.overlay_json,
                    )? {
                        continue;
                    }
                    if skipped < offset {
                        skipped += 1;
                        continue;
                    }
                    filtered.push(cand.summary);
                    if filtered.len() >= limit as usize {
                        break;
                    }
                }
            }
            crate::populate_episode_counts(conn, &mut filtered)?;
            Ok(filtered)
        })
        .await
    }

    /// 按档案获取「继续观看」列表（严格隔离于其他档案，同时遵守儿童模式与内容分级限制）。
    pub async fn list_continue_watching_for_profile(
        &self,
        profile_id: i64,
        limit: u32,
    ) -> Result<Vec<MediaItemSummary>> {
        self.read(move |conn| {
            let profile = load_profile_by_id(conn, profile_id)?;
            let is_owner = profile.uid == DEFAULT_OWNER_PROFILE_UID;
            let needs_filter = profile.has_item_restrictions();
            let overlay_col = if profile.is_kids || profile.max_rating.is_some() {
                "COALESCE(m.overlay_json, '')"
            } else {
                "''"
            };
            let limit_clause = if needs_filter { "" } else { " LIMIT ?2" };
            let sql = if is_owner {
                format!(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), parent.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), parent.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            eff.position_ms, eff.is_watched, m.is_favorite, 0, {overlay_col}
                     FROM media_item m
                     LEFT JOIN media_item parent ON parent.id = m.parent_id
                     INNER JOIN (
                       SELECT media_uid AS item_uid, position_ms, is_watched, last_played_at
                       FROM profile_watch_progress
                       WHERE profile_id = ?1
                       UNION ALL
                       SELECT w.item_uid, w.position_ms, w.is_watched, w.last_played_at
                       FROM watch_progress w
                       WHERE NOT EXISTS (
                         SELECT 1 FROM profile_watch_progress p
                         WHERE p.profile_id = ?1 AND p.media_uid = w.item_uid
                       )
                     ) eff ON eff.item_uid = m.uid
                     WHERE eff.position_ms > 0 AND eff.is_watched = 0
                       AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                       AND m.is_nsfw = 0
                     ORDER BY eff.last_played_at DESC{limit_clause}"
                )
            } else {
                format!(
                    "SELECT m.id, m.uid, m.kind, m.parent_id, m.season_no, m.episode_no,
                            m.title, m.original_title, m.year,
                            CASE WHEN LENGTH(m.overview) > 240 THEN SUBSTR(m.overview, 1, 240) ELSE m.overview END,
                            m.rating, m.duration_ms,
                            COALESCE(NULLIF(TRIM(m.poster_path), ''), parent.poster_path),
                            COALESCE(NULLIF(TRIM(m.backdrop_path), ''), parent.backdrop_path),
                            m.resolution_badge, m.hdr_badge, m.video_codec,
                            COALESCE(p.position_ms, 0), COALESCE(p.is_watched, 0), m.is_favorite, 0, {overlay_col}
                     FROM media_item m
                     LEFT JOIN media_item parent ON parent.id = m.parent_id
                     INNER JOIN profile_watch_progress p
                       ON p.media_uid = m.uid AND p.profile_id = ?1
                     WHERE p.position_ms > 0 AND p.is_watched = 0
                       AND NOT (m.kind = 'other' AND (m.parent_id IS NOT NULL OR COALESCE(m.extra_type, '') != ''))
                       AND m.is_nsfw = 0
                     ORDER BY p.last_played_at DESC{limit_clause}"
                )
            };
            let mut stmt = conn.prepare_cached(&sql).db()?;
            let candidates = if needs_filter {
                collect_profile_candidates(&mut stmt, params![profile_id])?
            } else {
                collect_profile_candidates(&mut stmt, params![profile_id, i64::from(limit)])?
            };
            let mut out = Vec::with_capacity(candidates.len().min(limit as usize));
            for cand in candidates {
                if needs_filter
                    && !item_allowed_for_profile_in_db(
                        conn,
                        &profile,
                        cand.summary.id.0,
                        cand.summary.parent_id.map(|p| p.0),
                        &cand.overlay_json,
                    )?
                {
                    continue;
                }
                out.push(cand.summary);
                if out.len() >= limit as usize {
                    break;
                }
            }
            crate::populate_episode_counts(conn, &mut out)?;
            Ok(out)
        })
        .await
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use crate::ManualMetadataOverride;
    use fira_scanner::filename::parse_video_filename;
    use fira_scanner::ScannedVideo;
    use fira_types::{SourceConfig, SourceKind};
    use fira_vfs::VfsPath;
    use serde_json::json;
    use std::collections::BTreeMap;

    fn temp_db(label: &str) -> std::path::PathBuf {
        let p = std::env::temp_dir().join(format!(
            "fira_profiles_{label}_{}.sqlite",
            uuid::Uuid::new_v4().simple()
        ));
        let _ = std::fs::remove_file(&p);
        p
    }

    #[test]
    fn salted_pin_hashing_and_verification() {
        let h1 = hash_profile_pin("1234").expect("hash pin");
        let h2 = hash_profile_pin("1234").expect("hash pin again");
        assert!(h1.starts_with("sha256$"));
        // Random salt ensures identical PINs yield distinct stored hashes.
        assert_ne!(h1, h2);
        assert!(verify_profile_pin_hash("1234", &h1));
        assert!(verify_profile_pin_hash("1234", &h2));
        assert!(!verify_profile_pin_hash("1235", &h1));
        assert!(!verify_profile_pin_hash("", &h1));
        assert!(hash_profile_pin("123").is_err());
    }

    #[test]
    fn rating_ceiling_and_kids_filter_logic() {
        assert!(item_allowed_for_profile(
            false,
            Some("PG-13"),
            r#"{"content_rating":"PG"}"#,
            &[]
        ));
        assert!(!item_allowed_for_profile(
            false,
            Some("PG-13"),
            r#"{"content_rating":"R"}"#,
            &[]
        ));
        assert!(!item_allowed_for_profile(
            true,
            None,
            r#"{"content_rating":"PG-13"}"#,
            &[]
        ));
        assert!(item_allowed_for_profile(
            true,
            None,
            r#"{"content_rating":"G"}"#,
            &["Animation".into(), "Family".into()]
        ));
        assert!(!item_allowed_for_profile(
            true,
            None,
            "{}",
            &["Horror".into()]
        ));
    }

    #[tokio::test]
    async fn profile_crud_isolated_progress_and_parental_filtering() {
        let db = temp_db("crud_filter");
        let lib = Library::open(&db).expect("open db");

        // Default Owner profile is seeded automatically.
        let profiles = lib.list_profiles().await.expect("list profiles");
        assert_eq!(profiles.len(), 1);
        assert_eq!(profiles[0].uid, DEFAULT_OWNER_PROFILE_UID);
        assert_eq!(profiles[0].name, "Owner");
        assert!(!profiles[0].has_pin);
        let owner_id = profiles[0].id;

        // Owner cannot be deleted.
        assert!(lib.delete_profile(owner_id).await.is_err());

        // Create a Kids profile with PIN and PG ceiling.
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Mia".into(),
                avatar_color: Some("#2ec4b6".into()),
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: Some("2468".into()),
            })
            .await
            .expect("create kids profile");
        assert_eq!(kids.avatar_color, "#2EC4B6");
        assert!(kids.is_kids);
        assert_eq!(kids.max_rating.as_deref(), Some("PG"));
        assert!(kids.has_pin);

        assert!(lib
            .verify_profile_pin(kids.id, "2468".into())
            .await
            .expect("verify ok"));
        assert!(!lib
            .verify_profile_pin(kids.id, "0000".into())
            .await
            .expect("verify bad"));
        assert!(lib
            .verify_profile_pin(owner_id, "".into())
            .await
            .expect("owner no pin"));

        // Seed 2 movies: Totoro (G) and Alien (R).
        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Movies".into(),
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("add source");

        lib.ingest_scanned_videos(
            sid,
            vec![
                ScannedVideo {
                    path: VfsPath::parse("My Neighbor Totoro (1988).mkv").expect("path"),
                    size: 1_000,
                    mtime_ms: 100,
                    parsed: parse_video_filename("My Neighbor Totoro (1988).mkv", None),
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
                },
                ScannedVideo {
                    path: VfsPath::parse("Alien (1979).mkv").expect("path"),
                    size: 2_000,
                    mtime_ms: 100,
                    parsed: parse_video_filename("Alien (1979).mkv", None),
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
                },
            ],
        )
        .await
        .expect("ingest");

        let all = lib.list_media(None, 20, 0).await.expect("list media");
        assert_eq!(all.len(), 2);
        let totoro = all
            .iter()
            .find(|m| m.title.contains("Totoro"))
            .expect("totoro");
        let alien = all
            .iter()
            .find(|m| m.title.contains("Alien"))
            .expect("alien");

        lib.set_manual_metadata_override(
            totoro.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "G"})),
                ..Default::default()
            },
        )
        .await
        .expect("set totoro rating");
        lib.set_manual_metadata_override(
            alien.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "R"})),
                ..Default::default()
            },
        )
        .await
        .expect("set alien rating");

        // Owner sees both; Kids sees only Totoro.
        let owner_items = lib
            .list_media_for_profile(owner_id, None, None, 20, 0)
            .await
            .expect("owner items");
        assert_eq!(owner_items.len(), 2);

        let kids_items = lib
            .list_media_for_profile(kids.id, None, None, 20, 0)
            .await
            .expect("kids items");
        assert_eq!(kids_items.len(), 1);
        assert_eq!(kids_items[0].id, totoro.id);

        // Save isolated watch progress for Owner vs Kids.
        lib.save_profile_progress(
            owner_id,
            SaveProfileProgressInput {
                media_uid: alien.uid.0.clone(),
                position_ms: 500_000,
                duration_ms: 7_000_000,
                is_watched: None,
                last_played_at: Some(1_000),
            },
        )
        .await
        .expect("owner progress");
        lib.save_profile_progress(
            kids.id,
            SaveProfileProgressInput {
                media_uid: totoro.uid.0.clone(),
                position_ms: 120_000,
                duration_ms: 5_000_000,
                is_watched: None,
                last_played_at: Some(2_000),
            },
        )
        .await
        .expect("kids progress");

        let owner_cw = lib
            .list_continue_watching_for_profile(owner_id, 10)
            .await
            .expect("owner cw");
        assert_eq!(owner_cw.len(), 1);
        assert_eq!(owner_cw[0].uid, alien.uid);
        assert_eq!(owner_cw[0].position_ms, 500_000);

        let kids_cw = lib
            .list_continue_watching_for_profile(kids.id, 10)
            .await
            .expect("kids cw");
        assert_eq!(kids_cw.len(), 1);
        assert_eq!(kids_cw[0].uid, totoro.uid);
        assert_eq!(kids_cw[0].position_ms, 120_000);

        // Single-user watch_progress remains completely untouched.
        assert!(lib
            .list_continue_watching(10)
            .await
            .expect("legacy cw")
            .is_empty());

        // Deleting Kids profile cascades its progress cleanly.
        assert!(lib.delete_profile(kids.id).await.expect("delete kids"));
        assert!(lib.get_profile(kids.id).await.is_err());

        let _ = std::fs::remove_file(&db);
        let _ = std::fs::remove_file(db.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn kids_search_filters_before_limit_and_detail_blocks_r_rated() {
        let db = temp_db("kids_search_limit");
        let lib = Library::open(&db).expect("open db");
        let owner = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .expect("owner");
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: Some("#2EC4B6".into()),
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .expect("create kids");

        let sid = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Local".into(),
                addresses: vec!["/media".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("source");

        let mk = |path: &str| ScannedVideo {
            path: VfsPath::parse(path).expect("path"),
            size: 1024,
            mtime_ms: 1000,
            parsed: parse_video_filename(path, None),
            nfo: None,
            series_nfo: None,
            probe: None,
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };
        lib.ingest_scanned_videos(
            sid,
            vec![
                mk("Shadow Quest (2020).mkv"),
                mk("Shadow Quest Junior (2021).mkv"),
            ],
        )
        .await
        .expect("ingest");

        let all = lib.list_media(None, 10, 0).await.expect("all");
        let r_movie = all
            .iter()
            .find(|m| m.title == "Shadow Quest")
            .expect("r movie");
        let pg_movie = all
            .iter()
            .find(|m| m.title == "Shadow Quest Junior")
            .expect("pg movie");

        lib.set_manual_metadata_override(
            r_movie.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "R"})),
                ..Default::default()
            },
        )
        .await
        .expect("r rating");
        lib.set_manual_metadata_override(
            pg_movie.id,
            ManualMetadataOverride {
                overlay_json: Some(json!({"content_rating": "PG"})),
                ..Default::default()
            },
        )
        .await
        .expect("pg rating");

        // Even with limit = 1, filtering happens BEFORE limit so PG movie is returned!
        let kids_hits = lib
            .search_media_for_profile(kids.id, "Shadow Quest", 1)
            .await
            .expect("kids search");
        assert_eq!(kids_hits.len(), 1);
        assert_eq!(kids_hits[0].id, pg_movie.id);

        // Detail entry for R-rated movie is denied for Kids profile.
        let denied = lib.get_media_detail_for_profile(r_movie.id, kids.id).await;
        assert!(denied.is_err());

        // Switching back to adult Owner profile finds both movies and allows detail access.
        let owner_hits = lib
            .search_media_for_profile(owner.id, "Shadow Quest", 10)
            .await
            .expect("owner search");
        assert_eq!(owner_hits.len(), 2);
        assert!(lib
            .get_media_detail_for_profile(r_movie.id, owner.id)
            .await
            .is_ok());

        let _ = std::fs::remove_file(&db);
        let _ = std::fs::remove_file(db.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db.with_extension("sqlite-shm"));
    }

    #[test]
    fn adult_flag_and_content_rating_strict_isolation() {
        // TMDB adult == true must be blocked under Kids, PG, PG-13, and R ceilings.
        assert!(!item_allowed_for_profile(
            true,
            None,
            r#"{"adult":true}"#,
            &[]
        ));
        assert!(!item_allowed_for_profile(
            false,
            Some("PG"),
            r#"{"adult":true}"#,
            &[]
        ));
        assert!(!item_allowed_for_profile(
            false,
            Some("PG-13"),
            r#"{"adult":true}"#,
            &[]
        ));
        assert!(!item_allowed_for_profile(
            false,
            Some("R"),
            r#"{"adult":true}"#,
            &[]
        ));
        // Allowed only for AdultsOnly ceiling or unrestricted adult profile.
        assert!(item_allowed_for_profile(
            false,
            Some("NC-17"),
            r#"{"adult":true}"#,
            &[]
        ));
        assert!(item_allowed_for_profile(
            false,
            None,
            r#"{"adult":true}"#,
            &[]
        ));
        // R and TV-MA rejected under Kids Mode & PG-13, allowed under R.
        for rating in ["R", "TV-MA"] {
            let ov = format!(r#"{{"content_rating":"{rating}"}}"#);
            assert!(!item_allowed_for_profile(true, None, &ov, &[]));
            assert!(!item_allowed_for_profile(false, Some("PG-13"), &ov, &[]));
            assert!(item_allowed_for_profile(false, Some("R"), &ov, &[]));
        }
    }

    #[tokio::test]
    async fn blocked_source_ids_acl_enforced_across_library_surfaces() {
        use crate::credits::{CreditInput, CreditRole, LibraryFilter};

        let db = temp_db("source_acl");
        let lib = Library::open(&db).expect("open db");
        let owner = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .expect("owner");
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: Some("#2EC4B6".into()),
                is_kids: false,
                max_rating: None,
                pin: None,
            })
            .await
            .expect("create kids");

        // Owner profile rejects blocking non-empty source lists, allows empty no-op.
        assert!(lib
            .set_profile_blocked_sources(owner.id, vec![1])
            .await
            .is_err());
        assert_eq!(
            lib.set_profile_blocked_sources(owner.id, vec![])
                .await
                .expect("owner empty acl"),
            Vec::<i64>::new()
        );

        let src_a = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Family".into(),
                addresses: vec!["/family".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("src a");
        let src_b = lib
            .add_source(SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: "Adult".into(),
                addresses: vec!["/adult".into()],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled: true,
                allow_insecure_tls: false,
            })
            .await
            .expect("src b");

        // Normalization: dedup, sort, drop <= 0.
        let saved = lib
            .set_profile_blocked_sources(kids.id, vec![src_b.0, -1, 0, src_b.0])
            .await
            .expect("set blocked");
        assert_eq!(saved, vec![src_b.0]);
        assert_eq!(
            lib.get_profile_blocked_sources(kids.id)
                .await
                .expect("get blocked"),
            vec![src_b.0]
        );
        assert_eq!(
            lib.get_profile_blocked_sources(owner.id)
                .await
                .expect("owner blocked"),
            Vec::<i64>::new()
        );

        let mk = |path: &str, height: u32| ScannedVideo {
            path: VfsPath::parse(path).expect("path"),
            size: 1024 * i64::from(height) as u64,
            mtime_ms: 1000,
            parsed: parse_video_filename(path, None),
            nfo: None,
            series_nfo: None,
            probe: Some(fira_types::VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 1_800_000,
                video_codec: Some("hevc".into()),
                width: Some(height * 16 / 9),
                height: Some(height),
                ..Default::default()
            }),
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };

        let mk_ep = |path: &str, filename: &str, folder: &str, height: u32| ScannedVideo {
            path: VfsPath::parse(path).expect("path"),
            size: 1024 * i64::from(height) as u64,
            mtime_ms: 1000,
            parsed: parse_video_filename(filename, Some(folder)),
            nfo: None,
            series_nfo: None,
            probe: Some(fira_types::VideoProbeInfo {
                container: "mkv".into(),
                duration_ms: 1_800_000,
                video_codec: Some("hevc".into()),
                width: Some(height * 16 / 9),
                height: Some(height),
                ..Default::default()
            }),
            external_subtitles: Vec::new(),
            sidecar_poster: None,
            sidecar_backdrop: None,
            sidecar_episode_thumb: None,
            season_nfo: None,
            sidecar_clearlogo: None,
            sidecar_season_poster: None,
        };

        lib.ingest_scanned_videos(
            src_a,
            vec![
                mk("Alpha Family (2020) 1080p.mkv", 1080),
                mk("Shared Hybrid (2021) 1080p.mkv", 1080),
            ],
        )
        .await
        .expect("ingest a");
        lib.ingest_scanned_videos(
            src_b,
            vec![
                mk("Beta Secret (2022) 2160p.mkv", 2160),
                mk("Shared Hybrid (2021) 2160p.mkv", 2160),
                mk_ep(
                    "SecretShow/SecretShow S01E01.mkv",
                    "SecretShow S01E01.mkv",
                    "SecretShow",
                    1080,
                ),
                mk_ep(
                    "SecretShow/SecretShow S01E02.mkv",
                    "SecretShow S01E02.mkv",
                    "SecretShow",
                    1080,
                ),
            ],
        )
        .await
        .expect("ingest b");

        let all = lib.list_media(None, 20, 0).await.expect("all");
        let movie_a = all
            .iter()
            .find(|m| m.title == "Alpha Family")
            .expect("alpha");
        let movie_b = all.iter().find(|m| m.title == "Beta Secret").expect("beta");
        let movie_ab = all
            .iter()
            .find(|m| m.title == "Shared Hybrid")
            .expect("shared");
        let series_b = all
            .iter()
            .find(|m| m.title == "SecretShow")
            .expect("secret show");

        // Genres & credits spanning allowed and blocked sources.
        lib.upsert_item_genres(movie_a.id, vec!["Family".into()])
            .await
            .expect("g a");
        lib.upsert_item_genres(movie_b.id, vec!["SecretOnly".into()])
            .await
            .expect("g b");
        let credit = CreditInput {
            name: "Shared Director".into(),
            original_name: None,
            tmdb_id: Some(9001),
            biography: None,
            profile_image_path: None,
            role: CreditRole::Director,
            character_name: None,
            position: 0,
        };
        lib.upsert_item_credits(movie_a.id, vec![credit.clone()])
            .await
            .expect("c a");
        lib.upsert_item_credits(movie_b.id, vec![credit])
            .await
            .expect("c b");

        // Save continue-watching & bookmark on blocked items for Kids profile.
        let series_detail = lib
            .get_media_detail_for_profile(series_b.id, owner.id)
            .await
            .expect("owner series detail");
        let ep1 = &series_detail.episodes[0];
        for uid in [&movie_a.uid.0, &movie_b.uid.0, &ep1.uid.0] {
            lib.save_profile_progress(
                kids.id,
                SaveProfileProgressInput {
                    media_uid: uid.clone(),
                    position_ms: 300_000,
                    duration_ms: 1_800_000,
                    is_watched: Some(uid == &ep1.uid.0),
                    last_played_at: Some(2_000),
                },
            )
            .await
            .expect("save prog");
        }
        lib.upsert_video_bookmark(None, &movie_b.uid.0, kids.id, 120_000, "SecretBM", "")
            .await
            .expect("bm b");
        lib.upsert_video_bookmark(None, &movie_a.uid.0, kids.id, 60_000, "SafeBM", "")
            .await
            .expect("bm a");

        // Catalog filter hides Source B-only items, keeps Movie A and multi-version Movie AB.
        let kids_cat = lib
            .list_items_filtered_for_profile(LibraryFilter::default(), Some(kids.id))
            .await
            .expect("kids cat");
        let kids_ids: Vec<i64> = kids_cat.iter().map(|m| m.id.0).collect();
        assert!(kids_ids.contains(&movie_a.id.0));
        assert!(kids_ids.contains(&movie_ab.id.0));
        assert!(!kids_ids.contains(&movie_b.id.0));
        assert!(!kids_ids.contains(&series_b.id.0));

        // Search hides Source B-only items.
        assert!(lib
            .search_media_for_profile(kids.id, "Beta Secret", 10)
            .await
            .expect("search b")
            .is_empty());
        assert_eq!(
            lib.search_media_for_profile(kids.id, "Shared Hybrid", 10)
                .await
                .expect("search ab")
                .len(),
            1
        );

        // Continue watching & Next Up exclude blocked-source items.
        let kids_cw = lib
            .list_continue_watching_for_profile(kids.id, 10)
            .await
            .expect("kids cw");
        assert_eq!(kids_cw.len(), 1);
        assert_eq!(kids_cw[0].id, movie_a.id);

        let kids_next_up = lib
            .list_next_up_episodes_for_profile(Some(kids.id), 10)
            .await
            .expect("kids next up");
        assert!(kids_next_up.is_empty());

        // Genres exclude SecretOnly.
        let kids_genres = lib
            .list_genres_for_profile(Some(kids.id))
            .await
            .expect("kids genres");
        assert!(kids_genres.iter().any(|g| g.name == "Family"));
        assert!(!kids_genres.iter().any(|g| g.name == "SecretOnly"));

        // Person detail excludes Movie B for Kids, keeps Movie A.
        let owner_genres = lib
            .list_genres_for_profile(Some(owner.id))
            .await
            .expect("owner genres");
        assert!(owner_genres.iter().any(|g| g.name == "SecretOnly"));
        let movie_a_credits = lib
            .list_item_credits(movie_a.id)
            .await
            .expect("item credits");
        let person_id = movie_a_credits[0].person_id;
        let kids_person = lib
            .get_person_detail_for_profile(person_id, Some(kids.id))
            .await
            .expect("kids person");
        assert_eq!(kids_person.credits.len(), 1);
        assert_eq!(kids_person.credits[0].item.id, movie_a.id);
        let owner_person = lib
            .get_person_detail_for_profile(person_id, Some(owner.id))
            .await
            .expect("owner person");
        assert_eq!(owner_person.credits.len(), 2);

        // Detail & versions & playback bundle enforce source ACL.
        assert!(lib
            .get_media_detail_for_profile(movie_b.id, kids.id)
            .await
            .is_err());
        assert!(lib
            .get_media_detail_for_profile(series_b.id, kids.id)
            .await
            .is_err());
        assert!(lib
            .list_item_versions_for_profile(movie_b.id, Some(kids.id))
            .await
            .is_err());
        let kids_ab_versions = lib
            .list_item_versions_for_profile(movie_ab.id, Some(kids.id))
            .await
            .expect("kids ab versions");
        assert_eq!(kids_ab_versions.len(), 1);
        assert_eq!(kids_ab_versions[0].source_id, src_a);
        let kids_best = lib
            .select_best_version_for_profile(movie_ab.id, Some(kids.id), false)
            .await
            .expect("kids best")
            .expect("has best");
        assert_eq!(kids_best.source_id, src_a);

        // Playback resolution bundle denies Movie B and picks Source A for multi-version Movie AB.
        assert!(lib
            .load_playback_resolution_bundle(movie_b.id, Some(kids.id), "active_profile", false)
            .await
            .is_err());
        let ab_bundle = lib
            .load_playback_resolution_bundle(movie_ab.id, Some(kids.id), "active_profile", false)
            .await
            .expect("ab bundle");
        assert_eq!(ab_bundle.detail.source_id, Some(src_a));
        assert!(ab_bundle.versions.iter().all(|v| v.source_id == src_a));

        // Bookmarks hide blocked-source Movie B bookmark.
        let kids_bms = lib
            .list_all_video_bookmarks(kids.id, None, None, 20, false)
            .await
            .expect("kids bms");
        assert_eq!(kids_bms.len(), 1);
        assert_eq!(kids_bms[0].label, "SafeBM");

        // Owner still sees everything.
        let owner_cat = lib
            .list_items_filtered_for_profile(LibraryFilter::default(), Some(owner.id))
            .await
            .expect("owner cat");
        assert_eq!(owner_cat.len(), 4);
        assert_eq!(
            lib.list_item_versions_for_profile(movie_ab.id, Some(owner.id))
                .await
                .expect("owner ab versions")
                .len(),
            2
        );
        assert!(lib
            .get_media_detail_for_profile(movie_b.id, owner.id)
            .await
            .is_ok());

        let _ = std::fs::remove_file(&db);
        let _ = std::fs::remove_file(db.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db.with_extension("sqlite-shm"));
    }

    #[tokio::test]
    async fn nsfw_items_and_blocked_or_disabled_multiversion_sources_enforce_profile_acl() {
        use fira_scanner::filename::parse_video_filename;
        use fira_scanner::{NfoKind, ParsedNfo, ScannedVideo};
        use fira_types::{ErrorCode, HdrFormat, SourceConfig, SourceKind, VideoProbeInfo};
        use fira_vfs::VfsPath;
        use std::collections::BTreeMap;

        let db = std::env::temp_dir().join(format!(
            "fira_profile_nsfw_multiver_{}_{}.sqlite",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_file(&db);
        let lib = Library::open(&db).expect("open db");

        let owner = lib
            .resolve_profile(DEFAULT_OWNER_PROFILE_UID)
            .await
            .expect("owner");
        let kids = lib
            .create_profile(CreateProfileInput {
                name: "Kids".into(),
                avatar_color: None,
                is_kids: true,
                max_rating: Some("PG".into()),
                pin: None,
            })
            .await
            .expect("kids");
        let teen_r = lib
            .create_profile(CreateProfileInput {
                name: "MatureR".into(),
                avatar_color: None,
                is_kids: false,
                max_rating: Some("R".into()),
                pin: None,
            })
            .await
            .expect("r-limited");
        let adults_nc17 = lib
            .create_profile(CreateProfileInput {
                name: "AdultNC17".into(),
                avatar_color: None,
                is_kids: false,
                max_rating: Some("NC-17".into()),
                pin: None,
            })
            .await
            .expect("nc17");

        let make_src = |name: &str, enabled: bool, is_nsfw: bool| {
            let mut cfg = SourceConfig {
                id: None,
                kind: SourceKind::Local,
                name: name.into(),
                addresses: vec![format!("/{name}")],
                root_path: String::new(),
                credential_ref: None,
                options: BTreeMap::new(),
                enabled,
                allow_insecure_tls: false,
            };
            cfg.set_is_nsfw(is_nsfw);
            cfg
        };
        let src_blocked = lib
            .add_source(make_src("BlockedHigh", true, false))
            .await
            .unwrap();
        let src_allowed = lib
            .add_source(make_src("AllowedLow", true, false))
            .await
            .unwrap();
        let src_disabled = lib
            .add_source(make_src("DisabledHigh", false, false))
            .await
            .unwrap();
        let src_nsfw = lib
            .add_source(make_src("PrivateNsfw", true, true))
            .await
            .unwrap();

        lib.set_profile_blocked_sources(kids.id, vec![src_blocked.0])
            .await
            .unwrap();
        lib.set_profile_blocked_sources(teen_r.id, vec![src_blocked.0])
            .await
            .unwrap();

        // 1. Private NSFW movie + NSFW series/episode (clean overlay_json='{}', no mature genres)
        lib.ingest_scanned_videos(
            src_nsfw,
            vec![
                ScannedVideo {
                    path: VfsPath::parse("PrivateFilm.2025.mp4").unwrap(),
                    size: 1_000_000,
                    mtime_ms: 100,
                    parsed: parse_video_filename("PrivateFilm.2025.mp4", None),
                    nfo: None,
                    series_nfo: None,
                    season_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                },
                ScannedVideo {
                    path: VfsPath::parse("PrivateShow/S01E01.mp4").unwrap(),
                    size: 1_000_000,
                    mtime_ms: 101,
                    parsed: parse_video_filename("S01E01.mp4", Some("PrivateShow")),
                    nfo: None,
                    series_nfo: None,
                    season_nfo: None,
                    probe: None,
                    external_subtitles: vec![],
                    sidecar_poster: None,
                    sidecar_backdrop: None,
                    sidecar_clearlogo: None,
                    sidecar_season_poster: None,
                    sidecar_episode_thumb: None,
                },
            ],
        )
        .await
        .unwrap();

        let nsfw_items = lib
            .list_nsfw_media(crate::NsfwLibraryFilter::default())
            .await
            .unwrap();
        let nsfw_movie = nsfw_items
            .iter()
            .find(|m| m.summary.kind == MediaKind::Movie)
            .expect("nsfw movie");
        let nsfw_series = nsfw_items
            .iter()
            .find(|m| m.summary.kind == MediaKind::Series)
            .expect("nsfw series");
        let nsfw_series_detail = lib.get_media_detail(nsfw_series.summary.id).await.unwrap();
        let nsfw_ep = &nsfw_series_detail.episodes[0];
        // Clear is_nsfw on the episode alone to verify parent series is_nsfw inheritance also blocks Kids!
        lib.set_item_nsfw(nsfw_ep.id, false).await.unwrap();

        for blocked_prof in [kids.id, teen_r.id] {
            for target_id in [nsfw_movie.summary.id, nsfw_series.summary.id, nsfw_ep.id] {
                let err = lib
                    .get_media_detail_for_profile(target_id, blocked_prof)
                    .await
                    .unwrap_err();
                assert_eq!(err.code, ErrorCode::PermissionDenied);
                let bundle_err = lib
                    .load_playback_resolution_bundle(
                        target_id,
                        Some(blocked_prof),
                        "active_profile",
                        false,
                    )
                    .await
                    .unwrap_err();
                assert_eq!(bundle_err.code, ErrorCode::PermissionDenied);
            }
        }
        // Owner and NC-17 (AdultsOnly) profiles can still access NSFW items.
        assert!(lib
            .get_media_detail_for_profile(nsfw_movie.summary.id, owner.id)
            .await
            .is_ok());
        assert!(lib
            .get_media_detail_for_profile(nsfw_movie.summary.id, adults_nc17.id)
            .await
            .is_ok());

        // 2. Multi-version Movie with higher-scoring DV P5 on BLOCKED source, higher-scoring on DISABLED source,
        //    and lower-scoring DV P8.1 on ALLOWED enabled source.
        let shared_nfo = || {
            Some(ParsedNfo {
                kind: Some(NfoKind::Movie),
                title: Some("MultiVerACL".into()),
                year: Some(2025),
                tmdb_id: Some(919_293),
                ..Default::default()
            })
        };
        lib.ingest_scanned_videos(
            src_blocked,
            vec![ScannedVideo {
                path: VfsPath::parse("MultiVerACL/BDMV/index.bdmv").unwrap(),
                size: 50_000_000_000,
                mtime_ms: 200,
                parsed: parse_video_filename("MultiVerACL.2025.2160p.DV.mkv", None),
                nfo: shared_nfo(),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "bdmv".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: Some(5),
                    dv_compat_id: Some(0),
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();
        lib.ingest_scanned_videos(
            src_disabled,
            vec![ScannedVideo {
                path: VfsPath::parse("MultiVerACL.2025.2160p.Disabled.mkv").unwrap(),
                size: 40_000_000_000,
                mtime_ms: 201,
                parsed: parse_video_filename("MultiVerACL.2025.2160p.mkv", None),
                nfo: shared_nfo(),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(3840),
                    height: Some(2160),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: Some(7),
                    dv_compat_id: Some(6),
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();
        lib.ingest_scanned_videos(
            src_allowed,
            vec![ScannedVideo {
                path: VfsPath::parse("MultiVerACL.2025.1080p.Allowed.mkv").unwrap(),
                size: 8_000_000_000,
                mtime_ms: 202,
                parsed: parse_video_filename("MultiVerACL.2025.1080p.mkv", None),
                nfo: shared_nfo(),
                series_nfo: None,
                season_nfo: None,
                probe: Some(VideoProbeInfo {
                    container: "mkv".into(),
                    duration_ms: 7_200_000,
                    video_codec: Some("hevc".into()),
                    width: Some(1920),
                    height: Some(1080),
                    hdr: HdrFormat::DolbyVision,
                    dv_profile: Some(8),
                    dv_compat_id: Some(1),
                    ..Default::default()
                }),
                external_subtitles: vec![],
                sidecar_poster: None,
                sidecar_backdrop: None,
                sidecar_clearlogo: None,
                sidecar_season_poster: None,
                sidecar_episode_thumb: None,
            }],
        )
        .await
        .unwrap();

        let mv = lib
            .list_media(Some(MediaKind::Movie), 20, 0)
            .await
            .unwrap()
            .into_iter()
            .find(|m| m.title == "MultiVerACL")
            .expect("multi-version movie");

        // Kids has src_blocked blocked -> get_media_detail_for_profile & playback bundle MUST
        // skip BOTH src_blocked AND src_disabled, selecting src_allowed with P8.1 (8, 1)!
        let kids_detail = lib
            .get_media_detail_for_profile(mv.id, kids.id)
            .await
            .expect("kids allowed version");
        assert_eq!(kids_detail.source_id, Some(src_allowed));
        assert_eq!(
            kids_detail.file_path.as_deref(),
            Some("MultiVerACL.2025.1080p.Allowed.mkv")
        );
        assert_eq!(kids_detail.dv_profile, Some(8));
        assert_eq!(kids_detail.dv_compat_id, Some(1));

        let kids_bundle = lib
            .load_playback_resolution_bundle(mv.id, Some(kids.id), "active_profile", false)
            .await
            .expect("kids bundle");
        assert_eq!(kids_bundle.detail.source_id, Some(src_allowed));
        assert_eq!(kids_bundle.detail.dv_profile, Some(8));
        assert_eq!(kids_bundle.detail.dv_compat_id, Some(1));

        // Blocking src_allowed as well leaves only blocked + disabled sources -> PermissionDenied!
        lib.set_profile_blocked_sources(kids.id, vec![src_blocked.0, src_allowed.0])
            .await
            .unwrap();
        let err_all_blocked = lib
            .get_media_detail_for_profile(mv.id, kids.id)
            .await
            .unwrap_err();
        assert_eq!(err_all_blocked.code, ErrorCode::PermissionDenied);

        // Owner sees enabled src_blocked (P5), NOT disabled src_disabled.
        let mut cfg_blocked = lib.get_source(src_blocked).await.unwrap().config;
        cfg_blocked.enabled = false;
        lib.update_source(cfg_blocked).await.unwrap();
        let owner_detail = lib
            .get_media_detail_for_profile(mv.id, owner.id)
            .await
            .expect("owner detail skips disabled sources");
        assert_eq!(owner_detail.source_id, Some(src_allowed));
        assert_eq!(owner_detail.dv_profile, Some(8));
        assert_eq!(owner_detail.dv_compat_id, Some(1));

        let _ = std::fs::remove_file(&db);
        let _ = std::fs::remove_file(db.with_extension("sqlite-wal"));
        let _ = std::fs::remove_file(db.with_extension("sqlite-shm"));
    }
}
