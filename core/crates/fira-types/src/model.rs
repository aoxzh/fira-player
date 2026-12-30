// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Fira Player 影视领域核心模型。

use crate::ids::*;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// 媒体源类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourceKind {
    /// 本机文件夹（含移动硬盘）。
    Local,
    /// SMB 2/3 共享。
    Smb,
    /// WebDAV（Nextcloud、群晖 WebDAV 等）。
    #[serde(alias = "webdav")]
    WebDav,
    /// OpenList / Alist 原生 REST API v3 网盘聚合源。
    #[serde(alias = "openlist", alias = "alist")]
    OpenList,
    /// NFS v3 共享。
    Nfs,
    /// SFTP。
    Sftp,
    /// Jellyfin 媒体服务器。
    Jellyfin,
    /// Emby 媒体服务器。
    Emby,
    /// Plex 媒体服务器。
    Plex,
    /// DLNA / UPnP 媒体服务器。
    Dlna,
    /// 插件或声明式规则提供的媒体源。
    Plugin,
}

impl SourceKind {
    /// 是否为文件系统类源（由本机 VFS 直接遍历扫描与代理流播放）。
    pub fn is_filesystem(self) -> bool {
        matches!(
            self,
            Self::Local | Self::Smb | Self::WebDav | Self::OpenList | Self::Nfs | Self::Sftp
        )
    }

    /// 稳定字符串标识（用于数据库存储）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Local => "local",
            Self::Smb => "smb",
            Self::WebDav => "webdav",
            Self::OpenList => "openlist",
            Self::Nfs => "nfs",
            Self::Sftp => "sftp",
            Self::Jellyfin => "jellyfin",
            Self::Emby => "emby",
            Self::Plex => "plex",
            Self::Dlna => "dlna",
            Self::Plugin => "plugin",
        }
    }

    /// 从字符串解析。
    pub fn parse(s: &str) -> Option<Self> {
        match s.trim().to_ascii_lowercase().as_str() {
            "local" => Some(Self::Local),
            "smb" => Some(Self::Smb),
            "webdav" | "web_dav" => Some(Self::WebDav),
            "openlist" | "open_list" | "alist" => Some(Self::OpenList),
            "nfs" => Some(Self::Nfs),
            "sftp" => Some(Self::Sftp),
            "jellyfin" => Some(Self::Jellyfin),
            "emby" => Some(Self::Emby),
            "plex" => Some(Self::Plex),
            "dlna" => Some(Self::Dlna),
            "plugin" => Some(Self::Plugin),
            _ => None,
        }
    }
}

/// 媒体源 `options` 中存储扫描模式的键名。
pub const SCAN_MODE_OPTION_KEY: &str = "scan_mode";

/// 媒体源 `options` 中存储选定扫描路径列表的键名（JSON 字符串数组或换行分隔路径）。
pub const SELECTED_PATHS_OPTION_KEY: &str = "selected_paths";

/// 媒体源 `options` 中标记是否为私有 NSFW 资料库源的键名（默认 `false`）。
pub const IS_NSFW_OPTION_KEY: &str = "is_nsfw";

/// 媒体源 `options` 中标记是否允许自签名/无效 HTTPS TLS 证书的键名（默认 `false`）。
pub const ALLOW_INSECURE_TLS_OPTION_KEY: &str = "allow_insecure_tls";

/// 媒体源扫描范围模式（复用 Lekis 1.3 的按需扫库策略，`SRC-08`，并支持媒体服务器零索引直连模式）。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourceScanMode {
    /// 扫描源内全部目录。
    #[default]
    All,
    /// 仅扫描选定的子目录与视频文件。
    Selected,
    /// 不自动扫描，按需远程浏览并直连播放（适合大容量网盘/OpenList）。
    #[serde(alias = "on_demand")]
    BrowseOnly,
    /// 零索引直连模式（仅适用于 Jellyfin / Emby / Plex）：不导入本地 SQLite，实时直连服务器浏览、搜索与播放。
    #[serde(alias = "direct_mode")]
    Direct,
}

impl SourceScanMode {
    /// 持久化与 API 使用的稳定字符串标识（`all` / `selected` / `on_demand` / `direct`）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::All => "all",
            Self::Selected => "selected",
            Self::BrowseOnly => "on_demand",
            Self::Direct => "direct",
        }
    }

    /// 从字符串解析扫描模式（兼容 `on_demand`、`browse_only` 与 `direct`）。
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "all" => Some(Self::All),
            "selected" => Some(Self::Selected),
            "on_demand" | "ondemand" | "browse_only" | "browseonly" => Some(Self::BrowseOnly),
            "direct" | "direct_mode" | "directmode" => Some(Self::Direct),
            _ => None,
        }
    }

    /// 是否为按需浏览模式（自动全库扫描时跳过，仅显式指定或按需浏览时访问）。
    pub fn is_on_demand(self) -> bool {
        matches!(self, Self::BrowseOnly)
    }

    /// 是否为零索引直连模式（Jellyfin / Emby / Plex 实时直连，不导入本地 SQLite）。
    pub fn is_direct(self) -> bool {
        matches!(self, Self::Direct)
    }

    /// 是否应在自动全库扫描中跳过（`on_demand` 与 `direct` 均跳过）。
    pub fn skips_auto_scan(self) -> bool {
        matches!(self, Self::BrowseOnly | Self::Direct)
    }
}

/// 媒体源配置。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SourceConfig {
    /// 本机 ID；新建时为 `None`。
    pub id: Option<SourceId>,
    /// 源类型。
    pub kind: SourceKind,
    /// 显示名称。
    pub name: String,
    /// 访问地址列表（按优先级排列，支持在家局域网 + 外网/Tailscale 多地址故障转移）。
    pub addresses: Vec<String>,
    /// 源内根路径。
    pub root_path: String,
    /// 系统钥匙串中的凭据引用 ID（绝不存明文密码）。
    pub credential_ref: Option<String>,
    /// 扩展配置选项（如 username、scan_mode、fast_scan、library_type）。
    pub options: BTreeMap<String, String>,
    /// 是否启用。
    pub enabled: bool,
    /// 是否允许自签名/无效 HTTPS TLS 证书（默认 `false`，仅用户显式开启时生效）。
    #[serde(default)]
    pub allow_insecure_tls: bool,
}

impl SourceConfig {
    /// 读取当前媒体源的扫描模式（未配置或为空时默认为 [`SourceScanMode::All`]）。
    pub fn scan_mode(&self) -> SourceScanMode {
        self.options
            .get(SCAN_MODE_OPTION_KEY)
            .and_then(|raw| SourceScanMode::parse(raw))
            .unwrap_or(SourceScanMode::All)
    }

    /// 更新当前媒体源配置中的扫描模式选项。
    pub fn set_scan_mode(&mut self, mode: SourceScanMode) {
        self.options
            .insert(SCAN_MODE_OPTION_KEY.to_string(), mode.as_str().to_string());
    }

    /// 读取 `selected` 模式下配置的待扫描相对路径列表（支持换行/分号分隔与 JSON 字符串数组格式）。
    pub fn selected_paths(&self) -> Vec<String> {
        let Some(raw) = self
            .options
            .get(SELECTED_PATHS_OPTION_KEY)
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
        else {
            return Vec::new();
        };
        if let Some(inner) = raw.strip_prefix('[').and_then(|s| s.strip_suffix(']')) {
            return parse_json_string_array_inner(inner);
        }
        raw.split(['\n', ';'])
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect()
    }

    /// 设置 `selected` 模式下的待扫描相对路径列表。
    pub fn set_selected_paths(&mut self, paths: Vec<String>) {
        let cleaned: Vec<String> = paths
            .into_iter()
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect();
        if cleaned.is_empty() {
            self.options.remove(SELECTED_PATHS_OPTION_KEY);
        } else {
            self.options
                .insert(SELECTED_PATHS_OPTION_KEY.to_string(), cleaned.join("\n"));
        }
    }

    /// 读取该媒体源是否标记为私有 NSFW 资料库源（默认 `false`）。
    pub fn is_nsfw(&self) -> bool {
        self.options
            .get(IS_NSFW_OPTION_KEY)
            .is_some_and(|v| v.trim().eq_ignore_ascii_case("true") || v.trim() == "1")
    }

    /// 更新该媒体源的私有 NSFW 资料库标记。
    pub fn set_is_nsfw(&mut self, is_nsfw: bool) {
        if is_nsfw {
            self.options
                .insert(IS_NSFW_OPTION_KEY.to_string(), "true".to_string());
        } else {
            self.options.remove(IS_NSFW_OPTION_KEY);
        }
    }

    /// 读取该媒体源是否显式允许自签名/无效 HTTPS TLS 证书（默认 `false`）。
    ///
    /// 同时兼容直接字段 `allow_insecure_tls` 与 `options["allow_insecure_tls"]`（`"true"` / `"1"`）。
    pub fn allow_insecure_tls(&self) -> bool {
        self.allow_insecure_tls
            || self
                .options
                .get(ALLOW_INSECURE_TLS_OPTION_KEY)
                .is_some_and(|v| v.trim().eq_ignore_ascii_case("true") || v.trim() == "1")
    }

    /// 更新该媒体源的自签名/无效 HTTPS TLS 证书放行开关，并同步到 `options`。
    pub fn set_allow_insecure_tls(&mut self, allow: bool) {
        self.allow_insecure_tls = allow;
        if allow {
            self.options.insert(
                ALLOW_INSECURE_TLS_OPTION_KEY.to_string(),
                "true".to_string(),
            );
        } else {
            self.options.remove(ALLOW_INSECURE_TLS_OPTION_KEY);
        }
    }
}

/// 私有 NSFW 资料库条目的细分内容分类（仅在官方 NSFW 插件显式启用后使用）。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NsfwSubKind {
    /// 番号 / 制片商发行作品（Peach-Mitao 风格）。
    Jav,
    /// 成人动画 / 里番 / OVA（MHTI 风格）。
    Ova,
    /// 其他私有成人媒体。
    #[default]
    Other,
}

impl NsfwSubKind {
    /// 稳定字符串标识。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Jav => "jav",
            Self::Ova => "ova",
            Self::Other => "other",
        }
    }

    /// 从字符串解析。
    pub fn parse(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "jav" | "code" | "peach" => Self::Jav,
            "ova" | "anime" | "mhti" | "hentai" => Self::Ova,
            _ => Self::Other,
        }
    }
}

/// 私有 NSFW 媒体条目的结构化扩展标签（序列化存储在 `media_item.nsfw_tags_json`）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NsfwTags {
    /// 是否带有中文字幕标记（`-C` / `-UC` / `中字` / `中文字幕`）。
    #[serde(default)]
    pub subtitled_c: bool,
    /// 是否带有无码 / 破解标记（`-U` / `-UC` / `无码` / `破解`）。
    #[serde(default)]
    pub uncensored_u: bool,
    /// 是否为 VR / 8KVR 视频。
    #[serde(default)]
    pub vr: bool,
    /// 是否带有 4K / 8K 高清标记。
    #[serde(default)]
    pub four_k: bool,
    /// 是否带有流出 / leak 标记。
    #[serde(default)]
    pub leak: bool,
    /// 多段分卷序号（如 `CD1`/`CD2`/`-A`/`-B` -> `Some(1)`/`Some(2)`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub part_index: Option<u32>,
    /// 制片商（`<maker>`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub maker: Option<String>,
    /// 发行厂牌（`<label>`）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    /// 细分类型（`jav` / `ova` / `other`）。
    #[serde(default)]
    pub subkind: NsfwSubKind,
    /// 其他自定义或 `.nfo` `<tag>` 标签。
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub extra_tags: Vec<String>,
}

/// 影视条目类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MediaKind {
    /// 电影。
    Movie,
    /// 剧集 / 番剧主条目。
    Series,
    /// 分季。
    Season,
    /// 单集。
    Episode,
    /// 其他独立视频（家庭录像、纪录短片、演唱会等）。
    Other,
}

impl MediaKind {
    /// 稳定字符串形式。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Movie => "movie",
            Self::Series => "series",
            Self::Season => "season",
            Self::Episode => "episode",
            Self::Other => "other",
        }
    }

    /// 从字符串解析。
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "movie" => Some(Self::Movie),
            "series" => Some(Self::Series),
            "season" => Some(Self::Season),
            "episode" => Some(Self::Episode),
            "other" => Some(Self::Other),
            _ => None,
        }
    }
}

/// HDR 动态范围格式。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HdrFormat {
    /// 标准动态范围。
    #[default]
    Sdr,
    /// HDR10（PQ / BT.2020）。
    Hdr10,
    /// HDR10+。
    Hdr10Plus,
    /// HLG。
    Hlg,
    /// 杜比视界（Dolby Vision）。
    DolbyVision,
}

impl HdrFormat {
    /// 技术徽章文案（SDR 返回 `None`）。
    pub fn badge(self) -> Option<&'static str> {
        match self {
            Self::Sdr => None,
            Self::Hdr10 => Some("HDR10"),
            Self::Hdr10Plus => Some("HDR10+"),
            Self::Hlg => Some("HLG"),
            Self::DolbyVision => Some("DV"),
        }
    }

    /// 稳定字符串形式。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Sdr => "sdr",
            Self::Hdr10 => "hdr10",
            Self::Hdr10Plus => "hdr10_plus",
            Self::Hlg => "hlg",
            Self::DolbyVision => "dolby_vision",
        }
    }

    /// 从字符串解析。
    pub fn parse(s: &str) -> Self {
        match s {
            "hdr10" => Self::Hdr10,
            "hdr10_plus" => Self::Hdr10Plus,
            "hlg" => Self::Hlg,
            "dolby_vision" => Self::DolbyVision,
            _ => Self::Sdr,
        }
    }
}

/// 媒体流类型（视频 / 音频 / 字幕）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StreamKind {
    /// 视频轨。
    Video,
    /// 音轨。
    Audio,
    /// 字幕轨。
    Subtitle,
}

impl StreamKind {
    /// 稳定字符串形式。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Video => "video",
            Self::Audio => "audio",
            Self::Subtitle => "subtitle",
        }
    }

    /// 从字符串解析。
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "video" => Some(Self::Video),
            "audio" => Some(Self::Audio),
            "subtitle" => Some(Self::Subtitle),
            _ => None,
        }
    }
}

/// 单条媒体轨道信息（内封或外挂）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaStreamInfo {
    /// 轨道序号（外挂字幕可用负数或顺序编号）。
    pub index: i32,
    /// 类型。
    pub kind: StreamKind,
    /// 编码标识（如 `hevc`、`av1`、`h264`、`aac`、`dts`、`truehd`、`ass`、`srt`、`pgs`）。
    pub codec: String,
    /// 语言代码（ISO 639-1/2，如 `zh`、`ja`、`en`）。
    pub language: Option<String>,
    /// 显示名称（如 `简体特效 ASS`、`日语 FLAC 5.1`）。
    pub title: Option<String>,
    /// 视频宽度（仅视频轨）。
    pub width: Option<u32>,
    /// 视频高度（仅视频轨）。
    pub height: Option<u32>,
    /// 声道数（仅音轨）。
    pub channels: Option<u16>,
    /// 是否默认轨。
    pub is_default: bool,
    /// 是否强制字幕轨。
    pub is_forced: bool,
    /// 是否为外挂文件。
    pub is_external: bool,
    /// 外挂文件在源内的相对路径。
    pub external_path: Option<String>,
}

/// 轻量媒体头尾探测结果（由 `fira-media-probe` 产出）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoProbeInfo {
    /// 封装容器格式（如 `mkv`、`mp4`、`webm`、`ts`、`strm`）。
    pub container: String,
    /// 总时长（毫秒；未探测到时为 0）。
    pub duration_ms: u64,
    /// 主视频编码。
    pub video_codec: Option<String>,
    /// 视频宽度。
    pub width: Option<u32>,
    /// 视频高度。
    pub height: Option<u32>,
    /// HDR 类型。
    pub hdr: HdrFormat,
    /// 估算总码率（bps）。
    pub bitrate_bps: Option<u64>,
    /// Dolby Vision profile identifier (e.g. `5`, `7`, `8`, `10`), if probed from container metadata.
    #[serde(default)]
    pub dv_profile: Option<u8>,
    /// Dolby Vision base-layer signal compatibility ID (`0`=P5, `1`=HDR10/P8.1, `4`=HLG/P8.4, `6`=P7).
    #[serde(default)]
    pub dv_compat_id: Option<u8>,
    /// 内封轨道列表。
    pub streams: Vec<MediaStreamInfo>,
    /// 章节列表。
    pub chapters: Vec<ChapterMark>,
}

impl VideoProbeInfo {
    /// 分辨率分级徽章（`4K` / `2K` / `1080p` / `720p` / `SD`）。
    pub fn resolution_badge(&self) -> Option<&'static str> {
        let w = self.width.unwrap_or(0);
        let h = self.height.unwrap_or(0);
        if w >= 3600 || h >= 2000 {
            Some("4K")
        } else if w >= 2400 || h >= 1350 {
            Some("2K")
        } else if w >= 1800 || h >= 1000 {
            Some("1080p")
        } else if w >= 1200 || h >= 680 {
            Some("720p")
        } else if w > 0 || h > 0 {
            Some("SD")
        } else {
            None
        }
    }
}

/// 视频章节标记（用于章节跳转与 OP/ED 自动跳过识别）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ChapterMark {
    /// 章节标题。
    pub title: String,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒，可选）。
    pub end_ms: Option<u64>,
}

/// 片头/片尾跳过区间。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SegmentKind {
    /// 片头 / OP。
    Intro,
    /// 片尾 / ED。
    Outro,
    /// 前情提要。
    Recap,
}

/// 一段可跳过的片头/片尾区间。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IntroSegment {
    /// 类型。
    pub kind: SegmentKind,
    /// 起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒）。
    pub end_ms: u64,
    /// 来源（`chapter` / `jellyfin` / `manual`）。
    pub source: String,
}

/// 观影进度与单片播放偏好（通过 HLC 跨设备同步）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchProgress {
    /// 稳定跨设备影视标识。
    pub item_uid: String,
    /// 当前位置（毫秒）。
    pub position_ms: u64,
    /// 总时长（毫秒）。
    pub duration_ms: u64,
    /// 是否已看完。
    pub is_watched: bool,
    /// 累计播放次数。
    pub play_count: u32,
    /// 最近播放时间（Unix 毫秒）。
    pub last_played_at: i64,
    /// 上次选择的音轨语言偏好。
    pub selected_audio_lang: Option<String>,
    /// 上次选择的字幕语言偏好。
    pub selected_sub_lang: Option<String>,
    /// 字幕时间偏移（毫秒）。
    pub sub_offset_ms: i32,
    /// 音频时间偏移（毫秒）。
    pub audio_offset_ms: i32,
}

/// 影视库中的一条核心条目摘要（供海报墙与搜索列表使用）。
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MediaItemSummary {
    /// 本机 ID。
    pub id: MediaItemId,
    /// 跨设备稳定 ID。
    pub uid: MediaUid,
    /// 类型。
    pub kind: MediaKind,
    /// 父级 ID（季 → 剧集，单集 → 季或剧集）。
    pub parent_id: Option<MediaItemId>,
    /// 季号。
    pub season_no: Option<u32>,
    /// 集号。
    pub episode_no: Option<u32>,
    /// 标题。
    pub title: String,
    /// 原名。
    pub original_title: Option<String>,
    /// 年份。
    pub year: Option<i32>,
    /// 简介。
    pub overview: Option<String>,
    /// 评分（0.0–10.0）。
    pub rating: Option<f32>,
    /// 时长（毫秒）。
    pub duration_ms: u64,
    /// 本地海报路径（可为空）。
    pub poster_path: Option<String>,
    /// 本地横幅剧照路径（可为空）。
    pub backdrop_path: Option<String>,
    /// 分辨率徽章（如 `4K`、`1080p`）。
    pub resolution_badge: Option<String>,
    /// HDR 徽章（如 `DV`、`HDR10`）。
    pub hdr_badge: Option<String>,
    /// 主视频编码（如 `HEVC`、`AV1`）。
    pub video_codec: Option<String>,
    /// 观看进度（毫秒）。
    pub position_ms: u64,
    /// 是否已看完。
    pub is_watched: bool,
    /// 是否收藏。
    pub is_favorite: bool,
    /// 子条目数（如剧集总集数）。
    pub child_count: u32,
}

/// 播放解析目标（核心交给 `libmpv` 播放的最终指令）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlaybackTarget {
    /// 条目 ID。
    pub item_id: MediaItemId,
    /// 稳定 ID。
    pub item_uid: String,
    /// 标题。
    pub title: String,
    /// 副标题（如 `S01E03 · 葬送的芙莉莲`）。
    pub subtitle: Option<String>,
    /// 最终播放地址：本机文件为绝对文件路径，网络源为 `http://127.0.0.1:<port>/stream/<token>/<name>`。
    pub uri: String,
    /// 是否走回环代理流。
    pub via_proxy: bool,
    /// 容器扩展名提示。
    pub container: String,
    /// 文件大小（字节；未知为 0）。
    pub size_bytes: u64,
    /// 上次续播进度（毫秒）。
    pub resume_position_ms: u64,
    /// 总时长（毫秒）。
    pub duration_ms: u64,
    /// Dolby Vision profile identifier probed from container metadata, if available.
    #[serde(default)]
    pub dolby_vision_profile: Option<u8>,
    /// Dolby Vision base-layer signal compatibility ID probed from container metadata, if available.
    #[serde(default)]
    pub dolby_vision_compat_id: Option<u8>,
    /// 同目录外挂字幕列表（本地路径或回环代理 URL）。
    pub external_subtitles: Vec<ExternalSubtitleTarget>,
}

/// 外挂字幕播放目标。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExternalSubtitleTarget {
    /// 显示标题（文件名或语言标签）。
    pub title: String,
    /// 语言代码（可选）。
    pub language: Option<String>,
    /// 格式（`ass` / `srt` / `vtt` / `sup`）。
    pub format: String,
    /// 本地路径或回环代理 URL。
    pub uri: String,
}

/// 解析 JSON 字符串数组内容（位于 `[` 与 `]` 之间），正确处理路径内逗号与转义引号/反斜杠。
fn parse_json_string_array_inner(inner: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut chars = inner.chars().peekable();
    while let Some(&ch) = chars.peek() {
        if ch.is_whitespace() || ch == ',' {
            chars.next();
            continue;
        }
        if ch == '"' {
            chars.next();
            let mut buf = String::new();
            let mut escaped = false;
            for c in chars.by_ref() {
                if escaped {
                    match c {
                        '"' => buf.push('"'),
                        '\\' => buf.push('\\'),
                        '/' => buf.push('/'),
                        'n' => buf.push('\n'),
                        'r' => buf.push('\r'),
                        't' => buf.push('\t'),
                        other => {
                            buf.push('\\');
                            buf.push(other);
                        }
                    }
                    escaped = false;
                } else if c == '\\' {
                    escaped = true;
                } else if c == '"' {
                    break;
                } else {
                    buf.push(c);
                }
            }
            let cleaned = buf.trim();
            if !cleaned.is_empty() {
                out.push(cleaned.to_string());
            }
        } else {
            let mut buf = String::new();
            while let Some(&c) = chars.peek() {
                if c == ',' {
                    break;
                }
                buf.push(c);
                chars.next();
            }
            let cleaned = buf.trim();
            if !cleaned.is_empty() {
                out.push(cleaned.to_string());
            }
        }
    }
    out
}

#[cfg(test)]
#[allow(clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn selected_paths_parses_json_array_with_commas_and_escapes() {
        let mut cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Test".into(),
            addresses: vec!["/media".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        cfg.options.insert(
            SELECTED_PATHS_OPTION_KEY.into(),
            r#"["Movies, 4K", "Anime\\2026", "Director's \"Cut\""]"#.into(),
        );
        assert_eq!(
            cfg.selected_paths(),
            vec![
                "Movies, 4K".to_string(),
                r"Anime\2026".to_string(),
                r#"Director's "Cut""#.to_string(),
            ]
        );
    }

    #[test]
    fn selected_paths_parses_newline_and_semicolon_lists() {
        let mut cfg = SourceConfig {
            id: None,
            kind: SourceKind::Local,
            name: "Test".into(),
            addresses: vec!["/media".into()],
            root_path: String::new(),
            credential_ref: None,
            options: BTreeMap::new(),
            enabled: true,
            allow_insecure_tls: false,
        };
        cfg.options.insert(
            SELECTED_PATHS_OPTION_KEY.into(),
            "Movies\nTV Shows; Anime/Season 1 ".into(),
        );
        assert_eq!(
            cfg.selected_paths(),
            vec![
                "Movies".to_string(),
                "TV Shows".to_string(),
                "Anime/Season 1".to_string(),
            ]
        );
    }

    #[test]
    fn source_config_allow_insecure_tls_defaults_false_and_round_trips() {
        // Legacy JSON without `allow_insecure_tls` must deserialize to `false`.
        let legacy_json = r#"{
            "id": null,
            "kind": "web_dav",
            "name": "NAS",
            "addresses": ["https://nas.local:5006/dav"],
            "root_path": "",
            "credential_ref": null,
            "options": {},
            "enabled": true
        }"#;
        let mut cfg: SourceConfig =
            serde_json::from_str(legacy_json).expect("legacy SourceConfig should deserialize");
        assert!(!cfg.allow_insecure_tls);
        assert!(!cfg.allow_insecure_tls());

        cfg.set_allow_insecure_tls(true);
        assert!(cfg.allow_insecure_tls);
        assert!(cfg.allow_insecure_tls());
        assert_eq!(
            cfg.options
                .get(ALLOW_INSECURE_TLS_OPTION_KEY)
                .map(String::as_str),
            Some("true")
        );

        let encoded = serde_json::to_string(&cfg).expect("serialize");
        let decoded: SourceConfig = serde_json::from_str(&encoded).expect("deserialize");
        assert!(decoded.allow_insecure_tls);
        assert!(decoded.allow_insecure_tls());

        cfg.set_allow_insecure_tls(false);
        assert!(!cfg.allow_insecure_tls);
        assert!(!cfg.allow_insecure_tls());
        assert!(!cfg.options.contains_key(ALLOW_INSECURE_TLS_OPTION_KEY));
    }
}
