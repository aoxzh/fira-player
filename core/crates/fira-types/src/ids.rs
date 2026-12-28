// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 强类型 ID。
//!
//! - 数据库本地自增 ID（`SourceId`、`MediaItemId`……）仅在本机有效，不能写入同步日志；
//! - 跨设备、跨源稳定身份使用 [`MediaUid`] 与 [`DeviceId`]。

use serde::{Deserialize, Serialize};
use std::fmt;

macro_rules! local_id {
    ($(#[$doc:meta] $name:ident),* $(,)?) => {$(
        #[$doc]
        #[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
        #[serde(transparent)]
        pub struct $name(pub i64);

        impl fmt::Display for $name {
            fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
                write!(f, "{}", self.0)
            }
        }
    )*};
}

local_id! {
    /// 媒体源（本地文件夹、SMB、WebDAV、Jellyfin、Plex……）。
    SourceId,
    /// 媒体文件（某个源中的具体视频文件）。
    FileId,
    /// 影视条目（电影、剧集、季、单集或其他视频）。
    MediaItemId,
    /// 演职员。
    PersonId,
    /// 合集 / 自定义影单。
    CollectionId,
    /// 海报 / 剧照 / Logo 图片。
    ArtworkId,
}

/// 跨设备、跨源稳定的影视条目身份。
///
/// 生成优先级：
/// 1. `tmdb:<movie|tv|ep>:<id>`（单集附带 `:s<season>:e<episode>`）
/// 2. `bangumi:<subject_id>`（单集附带 `:ep:<ep>`）
/// 3. `imdb:<tt...>`
/// 4. `h:<规范化标题+年份+季集 FNV-1a 64 位哈希>`
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(transparent)]
pub struct MediaUid(pub String);

impl MediaUid {
    /// 由 TMDB ID 生成电影或剧集稳定标识。
    pub fn from_tmdb(kind: &str, id: i64) -> Self {
        Self(format!("tmdb:{}:{id}", kind.to_ascii_lowercase()))
    }

    /// 由 TMDB 剧集 ID 与季集编号生成单集稳定标识。
    pub fn from_tmdb_episode(series_tmdb_id: i64, season_no: u32, episode_no: u32) -> Self {
        Self(format!(
            "tmdb:tv:{series_tmdb_id}:s{season_no}:e{episode_no}"
        ))
    }

    /// 由 Bangumi 条目 ID 生成稳定标识。
    pub fn from_bangumi(subject_id: i64, episode_no: Option<u32>) -> Self {
        match episode_no {
            Some(ep) => Self(format!("bangumi:{subject_id}:e{ep}")),
            None => Self(format!("bangumi:{subject_id}")),
        }
    }

    /// 由 Bangumi 条目 ID 与季集编号生成单集稳定标识。
    ///
    /// 第 1 季沿用 `bangumi:<subject_id>:e<episode_no>` 保持与既有观影进度兼容；
    /// 特别篇（`season_no == 0`）或第 2 季及以上编码为 `bangumi:<subject_id>:s<season_no>:e<episode_no>`，
    /// 避免不同季或特别篇与第 1 季同名集号碰撞覆写。
    pub fn from_bangumi_episode(subject_id: i64, season_no: u32, episode_no: u32) -> Self {
        if season_no == 1 {
            Self::from_bangumi(subject_id, Some(episode_no))
        } else {
            Self(format!("bangumi:{subject_id}:s{season_no}:e{episode_no}"))
        }
    }

    /// 由 IMDb ID（如 `tt1375666`）生成稳定标识。
    pub fn from_imdb(imdb_id: &str) -> Self {
        Self(format!("imdb:{}", imdb_id.trim().to_ascii_lowercase()))
    }

    /// 无外部数据库 ID 时，由规范化片名、年份与可选季集编号计算稳定 FNV-1a 哈希。
    pub fn from_metadata(
        kind: &str,
        title: &str,
        year: Option<i32>,
        season_no: Option<u32>,
        episode_no: Option<u32>,
    ) -> Self {
        let norm_title = title
            .split_whitespace()
            .collect::<Vec<_>>()
            .join(" ")
            .to_lowercase();
        let key = format!(
            "{}\u{1f}{}\u{1f}{}\u{1f}{}\u{1f}{}",
            kind.to_ascii_lowercase(),
            norm_title,
            year.map(|y| y.to_string()).unwrap_or_default(),
            season_no.map(|s| s.to_string()).unwrap_or_default(),
            episode_no.map(|e| e.to_string()).unwrap_or_default(),
        );
        let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
        for byte in key.as_bytes() {
            hash ^= u64::from(*byte);
            hash = hash.wrapping_mul(0x0100_0000_01b3);
        }
        Self(format!("h:{hash:016x}"))
    }
}

impl fmt::Display for MediaUid {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

/// 设备 ID（首次启动生成 UUIDv7，保存在本机数据目录）。
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(transparent)]
pub struct DeviceId(pub String);

impl DeviceId {
    /// 生成一个新的设备 ID（UUIDv7）。
    pub fn generate() -> Self {
        Self(uuid::Uuid::now_v7().to_string())
    }
}

impl fmt::Display for DeviceId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

/// 插件 ID（反向域名格式，例如 `dev.fira.opensubtitles`）。
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(transparent)]
pub struct PluginId(pub String);

impl fmt::Display for PluginId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn media_uid_from_metadata_is_deterministic() {
        let a = MediaUid::from_metadata("movie", "Inception  ", Some(2010), None, None);
        let b = MediaUid::from_metadata("MOVIE", "inception", Some(2010), None, None);
        assert_eq!(a, b);
        assert!(a.0.starts_with("h:"));
    }

    #[test]
    fn media_uid_tmdb_and_bangumi_formats() {
        assert_eq!(MediaUid::from_tmdb("movie", 27205).0, "tmdb:movie:27205");
        assert_eq!(
            MediaUid::from_tmdb_episode(1396, 1, 2).0,
            "tmdb:tv:1396:s1:e2"
        );
        assert_eq!(
            MediaUid::from_bangumi(400602, Some(3)).0,
            "bangumi:400602:e3"
        );
        assert_eq!(
            MediaUid::from_bangumi_episode(400602, 1, 1).0,
            "bangumi:400602:e1"
        );
        assert_eq!(
            MediaUid::from_bangumi_episode(400602, 0, 1).0,
            "bangumi:400602:s0:e1"
        );
        assert_eq!(
            MediaUid::from_bangumi_episode(400602, 2, 1).0,
            "bangumi:400602:s2:e1"
        );
    }
}
