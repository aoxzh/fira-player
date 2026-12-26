// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Blu-ray 蓝光原盘结构与 Kodi 级菜单解析引擎（PRD 2.2，100% Clean-room MPL-2.0）。
//!
//! 完整解析蓝光 BDMV 目录核心结构：
//! - `BDMV/index.bdmv`（`INDX0100`/`0200`/`0300`）：`FirstPlayback`、`TopMenu` 与 `Titles[]` 表（HDMV / BD-J）；
//! - `BDMV/MovieObject.bdmv`（`MOBJ0100`/`0200`）：HDMV 指令流解析 `PlayPL` / `PlayPL_PI` / `PlayPL_MK`
//!   与对象跳转，将菜单/标题映射至精确 `.mpls` 播放列表；
//! - `BDMV/META/DL/bdmt_*.xml`：提取光盘标题、语言与光盘缩略图引用；
//! - `BDMV/PLAYLIST/*.mpls`（`MPLS0100`/`0200`/`0300`）：`PlayItem` 片段与 45 kHz 时长、
//!   `STN_table` 音视频/PGS 字幕轨道元数据、`PlayListMark` 章节表；
//! - 高层 [`BdmvDiscMenu`] 模型与 [`inspect_bdmv_disc`]：自动归类主正片、加长版/分集与其他花絮，
//!   并提供 [`detect_bluray_iso_signature`] 识别 UDF（`BEA01`/`NSR02`/`NSR03`）蓝光 ISO 镜像。

use fira_types::{ChapterMark, ErrorCode, FiraError, Result};
use fira_vfs::{EntryKind, Vfs, VfsPath};
use quick_xml::events::Event;
use quick_xml::Reader;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

/// MPLS / INDX / MOBJ 通用头部固定长度（40 字节）。
pub const MPLS_HEADER_SIZE: usize = 40;
/// 蓝光 45 kHz 时钟频率（每秒 45,000 ticks）。
pub const BDMV_CLOCK_HZ: u64 = 45_000;
/// 默认正片最小时长阈值（5 分钟 = 300,000 ms），用于过滤菜单、警告片与短预告。
pub const MIN_MAIN_FEATURE_DURATION_MS: u64 = 300_000;
/// 花絮保留最小时长阈值（30 秒），过滤极短过渡黑屏或警告图。
const MIN_EXTRA_DURATION_MS: u64 = 30_000;
/// 单个 BDMV 元数据文件最大读取大小（4 MiB）。
const MAX_BDMV_FILE_BYTES: u64 = 4 * 1024 * 1024;
/// UDF 卷识别序列标准起始偏移（第 16 扇区 * 2048B = 32768）。
const UDF_VRS_OFFSET: usize = 32_768;
/// UDF 扇区长度（2048 字节）。
const UDF_SECTOR_SIZE: usize = 2048;

// ---------------------------------------------------------------------------
// 1. BDMV/index.bdmv 解析器
// ---------------------------------------------------------------------------

/// `index.bdmv` 中的对象执行引擎类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BdmvObjectType {
    /// HDMV 导航指令对象（对应 `MovieObject.bdmv` 中的 `mobj_id`）。
    Hdmv,
    /// BD-J Java 交互菜单对象（对应 `BDMV/BDJO/<bdjo_name>.bdjo`）。
    BdJ,
    /// 未知或保留类型。
    Unknown(u8),
}

/// `index.bdmv` 中的播放模式类型（电影 vs 交互式菜单）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BdmvPlaybackType {
    /// 标准影片播放（HDMV `0` 或 BD-J `2`）。
    Movie,
    /// 交互式菜单/应用（HDMV `1` 或 BD-J `3`）。
    Interactive,
    /// 未知值。
    Unknown(u8),
}

/// `index.bdmv` 中的单条入口记录（`FirstPlayback`、`TopMenu` 或 `Titles[i]`）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvIndexEntry {
    /// 对象类型（HDMV 或 BD-J）。
    pub object_type: BdmvObjectType,
    /// 播放模式（电影或交互菜单）。
    pub playback_type: BdmvPlaybackType,
    /// 标题访问权限位（`Titles[]` 有效：0=允许、1=禁止、2/3=隐藏禁止）。
    pub access_type: u8,
    /// HDMV 对象 ID（`object_type == Hdmv` 时有值）。
    pub mobj_id: Option<u16>,
    /// BD-J 对象文件名（5 位字符如 `"00000"`，`object_type == BdJ` 时有值）。
    pub bdjo_name: Option<String>,
}

/// 解析后的 `BDMV/index.bdmv` 索引结构。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvIndex {
    /// 版本号（`"0100"` / `"0200"` / `"0300"`）。
    pub version: String,
    /// 插入光盘首次自动播放入口。
    pub first_playback: BdmvIndexEntry,
    /// 顶层主菜单入口（遥控器 Top Menu）。
    pub top_menu: BdmvIndexEntry,
    /// 标题表（Title 1..=N）。
    pub titles: Vec<BdmvIndexEntry>,
}

/// 解析 `BDMV/index.bdmv` 二进制内容（支持 `INDX0100`/`0200`/`0300`）。
pub fn parse_index_bdmv(data: &[u8]) -> Result<BdmvIndex> {
    if data.len() < MPLS_HEADER_SIZE {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: index.bdmv header too short",
        ));
    }
    if &data[0..4] != b"INDX" {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: invalid index.bdmv magic (expected 'INDX')",
        ));
    }
    let version_bytes = &data[4..8];
    if !matches!(version_bytes, b"0100" | b"0200" | b"0300") {
        return Err(FiraError::new(
            ErrorCode::Decode,
            format!(
                "bdmv: unsupported index.bdmv version '{}'",
                String::from_utf8_lossy(version_bytes)
            ),
        ));
    }
    let version = String::from_utf8_lossy(version_bytes).into_owned();
    let indexes_start = read_u32_be(data, 8)? as usize;

    // Indexes 节最小长度：4B length + 12B FirstPlayback + 12B TopMenu + 2B num_titles = 30B
    let indexes_header_end = indexes_start.checked_add(30).ok_or_else(|| {
        FiraError::new(
            ErrorCode::Decode,
            "bdmv: index.bdmv Indexes offset overflow",
        )
    })?;
    if indexes_start < MPLS_HEADER_SIZE || indexes_header_end > data.len() {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: index.bdmv Indexes section out of bounds",
        ));
    }
    let section_len = read_u32_be(data, indexes_start)? as usize;
    let section_end = indexes_start
        .checked_add(4)
        .and_then(|v| v.checked_add(section_len))
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: Indexes section overflow"))?;
    if section_end > data.len() || section_len < 26 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: truncated index.bdmv Indexes section",
        ));
    }

    let first_playback = parse_index_entry(&data[indexes_start + 4..indexes_start + 16], false)?;
    let top_menu = parse_index_entry(&data[indexes_start + 16..indexes_start + 28], false)?;
    let num_titles = read_u16_be(data, indexes_start + 28)? as usize;

    let mut cursor = indexes_header_end;
    let mut titles = Vec::with_capacity(num_titles.min((section_end - cursor) / 12));
    for idx in 0..num_titles {
        let next_cursor = cursor.checked_add(12).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: index.bdmv Title #{idx} offset overflow"),
            )
        })?;
        if next_cursor > section_end {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: index.bdmv Title #{idx} truncated"),
            ));
        }
        titles.push(parse_index_entry(&data[cursor..next_cursor], true)?);
        cursor = next_cursor;
    }

    Ok(BdmvIndex {
        version,
        first_playback,
        top_menu,
        titles,
    })
}

fn parse_index_entry(entry: &[u8], has_access_type: bool) -> Result<BdmvIndexEntry> {
    if entry.len() < 12 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: index entry shorter than 12 bytes",
        ));
    }
    let raw_obj_type = (entry[0] >> 6) & 0x03;
    let access_type = if has_access_type {
        (entry[0] >> 4) & 0x03
    } else {
        0
    };
    let raw_pb_type = (entry[4] >> 6) & 0x03;

    match raw_obj_type {
        1 => {
            let playback_type = match raw_pb_type {
                0 => BdmvPlaybackType::Movie,
                1 => BdmvPlaybackType::Interactive,
                other => BdmvPlaybackType::Unknown(other),
            };
            let mobj_id = read_u16_be(entry, 6)?;
            Ok(BdmvIndexEntry {
                object_type: BdmvObjectType::Hdmv,
                playback_type,
                access_type,
                mobj_id: Some(mobj_id),
                bdjo_name: None,
            })
        }
        2 => {
            let playback_type = match raw_pb_type {
                2 => BdmvPlaybackType::Movie,
                3 => BdmvPlaybackType::Interactive,
                other => BdmvPlaybackType::Unknown(other),
            };
            let bdjo_name = std::str::from_utf8(&entry[6..11])
                .unwrap_or_default()
                .trim_matches(char::from(0))
                .trim()
                .to_string();
            Ok(BdmvIndexEntry {
                object_type: BdmvObjectType::BdJ,
                playback_type,
                access_type,
                mobj_id: None,
                bdjo_name: (!bdjo_name.is_empty()).then_some(bdjo_name),
            })
        }
        other => Ok(BdmvIndexEntry {
            object_type: BdmvObjectType::Unknown(other),
            playback_type: BdmvPlaybackType::Unknown(raw_pb_type),
            access_type,
            mobj_id: None,
            bdjo_name: None,
        }),
    }
}

// ---------------------------------------------------------------------------
// 2. BDMV/MovieObject.bdmv 解析器
// ---------------------------------------------------------------------------

/// 从 HDMV 导航指令提取的播放列表引用操作类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HdmvPlayOpcode {
    /// `PlayPL <playlist_id>`。
    PlayPl,
    /// `PlayPL_PI <playlist_id>, <play_item_id>`。
    PlayPlPi,
    /// `PlayPL_MK <playlist_id>, <mark_id>`。
    PlayPlMk,
}

/// 单条 HDMV 播放列表指令解析结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HdmvPlayCommand {
    /// 指令类型。
    pub opcode: HdmvPlayOpcode,
    /// 目标播放列表编号（如 `800` 对应 `00800.mpls`）。
    pub playlist_id: u32,
    /// 可选目标 PlayItem 或 Mark 参数（立即数形式时有值）。
    pub target_param: Option<u32>,
}

impl HdmvPlayCommand {
    /// 返回对应的标准 `.mpls` 文件名（例如 `00800.mpls`）。
    pub fn playlist_file_name(&self) -> String {
        format!("{:05}.mpls", self.playlist_id)
    }
}

/// 解析后的单个 HDMV `MovieObject`。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvMovieObject {
    /// 对象序号（0 起，与 `index.bdmv` 的 `mobj_id` 对应）。
    pub id: u16,
    /// 是否允许恢复播放意图。
    pub resume_intention: bool,
    /// 是否屏蔽菜单呼出。
    pub menu_call_mask: bool,
    /// 是否屏蔽标题搜索。
    pub title_search_mask: bool,
    /// 该对象包含的导航指令总数。
    pub command_count: u16,
    /// 提取出的直接播放列表命令（`PlayPL` / `PlayPL_PI` / `PlayPL_MK`）。
    pub play_commands: Vec<HdmvPlayCommand>,
    /// 该对象通过 `JumpObject` / `CallObject` 跳转到的其他 `mobj_id`。
    pub referenced_mobj_ids: Vec<u16>,
}

/// 解析 `BDMV/MovieObject.bdmv` 二进制文件（支持 `MOBJ0100`/`0200`/`0300`）。
pub fn parse_movie_object_bdmv(data: &[u8]) -> Result<Vec<BdmvMovieObject>> {
    if data.len() < MPLS_HEADER_SIZE + 10 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: MovieObject.bdmv too short",
        ));
    }
    if &data[0..4] != b"MOBJ" {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: invalid MovieObject.bdmv magic (expected 'MOBJ')",
        ));
    }
    let version_bytes = &data[4..8];
    if !matches!(version_bytes, b"0100" | b"0200" | b"0300") {
        return Err(FiraError::new(
            ErrorCode::Decode,
            format!(
                "bdmv: unsupported MovieObject.bdmv version '{}'",
                String::from_utf8_lossy(version_bytes)
            ),
        ));
    }

    let section_len = read_u32_be(data, MPLS_HEADER_SIZE)? as usize;
    let section_end = MPLS_HEADER_SIZE
        .checked_add(4)
        .and_then(|v| v.checked_add(section_len))
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: MovieObjects section overflow"))?;
    if section_end > data.len() || section_len < 6 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: truncated MovieObjects section",
        ));
    }

    let num_mobjs = read_u16_be(data, MPLS_HEADER_SIZE + 8)? as usize;
    let mut cursor = MPLS_HEADER_SIZE + 10;
    let mut objects = Vec::with_capacity(num_mobjs.min((section_end - cursor) / 4));

    for idx in 0..num_mobjs {
        let header_end = cursor.checked_add(4).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: MovieObject #{idx} header offset overflow"),
            )
        })?;
        if header_end > section_end {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: MovieObject #{idx} header truncated"),
            ));
        }
        let flags = data[cursor];
        let resume_intention = (flags & 0x80) != 0;
        let menu_call_mask = (flags & 0x40) != 0;
        let title_search_mask = (flags & 0x20) != 0;
        let cmd_count = read_u16_be(data, cursor + 2)?;
        cursor = header_end;

        let cmds_bytes = (cmd_count as usize)
            .checked_mul(12)
            .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: command count overflow"))?;
        let cmds_end = cursor.checked_add(cmds_bytes).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: MovieObject #{idx} commands offset overflow"),
            )
        })?;
        if cmds_end > section_end {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: MovieObject #{idx} navigation commands truncated"),
            ));
        }

        let mut play_commands = Vec::new();
        let mut referenced_mobj_ids = Vec::new();

        for _ in 0..cmd_count {
            let next_cmd = cursor.checked_add(12).ok_or_else(|| {
                FiraError::new(
                    ErrorCode::Decode,
                    "bdmv: MovieObject command offset overflow",
                )
            })?;
            let opcode = read_u32_be(data, cursor)?;
            let dst = read_u32_be(data, cursor + 4)?;
            let src = read_u32_be(data, cursor + 8)?;
            cursor = next_cmd;

            let group = (opcode >> 29) & 0x07;
            let sub_group = (opcode >> 24) & 0x07;
            let imm_op1 = ((opcode >> 23) & 0x01) != 0;
            let imm_op2 = ((opcode >> 22) & 0x01) != 0;
            let branch_opt = (opcode >> 16) & 0x0F;

            // Group 0 (Branch), SubGroup 2 (Play): PlayPL (0), PlayPL_PI (1), PlayPL_MK (2)
            if group == 0 && sub_group == 2 && imm_op1 && dst <= 99_999 {
                let kind = match branch_opt {
                    0 => Some(HdmvPlayOpcode::PlayPl),
                    1 => Some(HdmvPlayOpcode::PlayPlPi),
                    2 => Some(HdmvPlayOpcode::PlayPlMk),
                    _ => None,
                };
                if let Some(op) = kind {
                    let param = if op != HdmvPlayOpcode::PlayPl && imm_op2 {
                        Some(src)
                    } else {
                        None
                    };
                    play_commands.push(HdmvPlayCommand {
                        opcode: op,
                        playlist_id: dst,
                        target_param: param,
                    });
                }
            } else if group == 0
                && sub_group == 1
                && matches!(branch_opt, 0 | 1)
                && imm_op1
                && dst <= u32::from(u16::MAX)
            {
                // JumpObject (0) / CallObject (1)
                let target_id = dst as u16;
                if !referenced_mobj_ids.contains(&target_id) {
                    referenced_mobj_ids.push(target_id);
                }
            }
        }

        objects.push(BdmvMovieObject {
            id: idx as u16,
            resume_intention,
            menu_call_mask,
            title_search_mask,
            command_count: cmd_count,
            play_commands,
            referenced_mobj_ids,
        });
    }

    Ok(objects)
}

/// 根据 `mobj_id` 解析该 HDMV 对象直接或经 `JumpObject`/`CallObject` 引用的所有 `.mpls` 编号。
pub fn resolve_mobj_playlists(objects: &[BdmvMovieObject], mobj_id: u16) -> Vec<u32> {
    let mut visited = HashSet::new();
    let mut stack = vec![mobj_id];
    let mut playlists = Vec::new();

    while let Some(cur_id) = stack.pop() {
        if !visited.insert(cur_id) {
            continue;
        }
        let Some(obj) = objects.iter().find(|o| o.id == cur_id) else {
            continue;
        };
        for cmd in &obj.play_commands {
            if !playlists.contains(&cmd.playlist_id) {
                playlists.push(cmd.playlist_id);
            }
        }
        for &next_id in &obj.referenced_mobj_ids {
            if !visited.contains(&next_id) {
                stack.push(next_id);
            }
        }
    }

    playlists
}

// ---------------------------------------------------------------------------
// 3. BDMV/META/DL/bdmt_*.xml 光盘元数据解析器
// ---------------------------------------------------------------------------

/// `bdmt_*.xml` 中的光盘缩略图条目。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvThumbnail {
    /// 图片相对文件名或路径（通常位于 `BDMV/META/DL/` 下）。
    pub href: String,
    /// 图片宽度（来自 `size="WxH"` 属性，可选）。
    pub width: Option<u32>,
    /// 图片高度（来自 `size="WxH"` 属性，可选）。
    pub height: Option<u32>,
}

/// 解析自 `BDMV/META/DL/bdmt_<lang>.xml` 的光盘元数据。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvDiscMetadata {
    /// 语言代码（如 `eng`、`zho`、`jpn`，来自文件名或传入参数）。
    pub language: Option<String>,
    /// 光盘标题（`<di:name>`）。
    pub title: Option<String>,
    /// 套装碟数（`<di:numSets>`，可选）。
    pub num_sets: Option<u32>,
    /// 当前碟序号（`<di:setNumber>`，可选）。
    pub set_number: Option<u32>,
    /// 光盘封面缩略图列表（`<di:thumbnail>`）。
    pub thumbnails: Vec<BdmvThumbnail>,
}

/// 判断 `bdmt_*.xml` 中的光盘标题是否为刻录/制作工具生成的占位名称
/// （如 `BDMV`、`DISC 1`、`UNTITLED`、`MAIN` 等），避免覆盖包含真实片名与年份的目录名。
pub fn is_generic_bdmv_disc_title(raw: &str) -> bool {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return true;
    }
    let normalized: String = trimmed
        .to_ascii_lowercase()
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { ' ' })
        .collect();
    let collapsed = normalized.split_whitespace().collect::<Vec<_>>().join(" ");
    if matches!(
        collapsed.as_str(),
        "" | "bdmv"
            | "bd"
            | "bdrom"
            | "bd rom"
            | "bluray"
            | "blu ray"
            | "bluray disc"
            | "blu ray disc"
            | "disc"
            | "disk"
            | "dvd"
            | "dvd video"
            | "volume"
            | "untitled"
            | "unknown"
            | "main"
            | "movie"
            | "video"
            | "avchd"
    ) {
        return true;
    }
    // 匹配 `disc 1` / `disk 02` / `volume 1` / `bd 01`
    let parts: Vec<&str> = collapsed.split_whitespace().collect();
    parts.len() == 2
        && matches!(parts[0], "disc" | "disk" | "volume" | "bd" | "dvd")
        && parts[1].chars().all(|c| c.is_ascii_digit())
}

/// 按分辨率面积从高到低排序 `bdmt_*.xml` 缩略图（无尺寸信息排在最后，同尺寸保持原序）。
pub fn rank_bdmv_thumbnails(thumbnails: &[BdmvThumbnail]) -> Vec<&BdmvThumbnail> {
    let mut indexed: Vec<(usize, &BdmvThumbnail)> = thumbnails.iter().enumerate().collect();
    indexed.sort_by(|(idx_a, a), (idx_b, b)| {
        let area_a = a
            .width
            .zip(a.height)
            .map(|(w, h)| u64::from(w).saturating_mul(u64::from(h)))
            .unwrap_or(0);
        let area_b = b
            .width
            .zip(b.height)
            .map(|(w, h)| u64::from(w).saturating_mul(u64::from(h)))
            .unwrap_or(0);
        area_b.cmp(&area_a).then_with(|| idx_a.cmp(idx_b))
    });
    indexed.into_iter().map(|(_, t)| t).collect()
}

/// 解析 `BDMV/META/DL/bdmt_<lang>.xml` 文件。
pub fn parse_bdmt_xml(xml: &str, language_hint: Option<&str>) -> Result<BdmvDiscMetadata> {
    let xml = xml.trim_start_matches('\u{feff}');
    let mut reader = Reader::from_str(xml);
    reader.config_mut().trim_text(false);

    let mut out = BdmvDiscMetadata {
        language: language_hint
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_ascii_lowercase),
        ..Default::default()
    };

    let mut stack: Vec<String> = Vec::new();
    let mut current_text = String::new();
    let mut has_explicit_title_name = false;

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = local_tag_lower(e.name().as_ref());
                if local == "thumbnail" {
                    if let Some(thumb) = parse_bdmt_thumbnail_attrs(&e) {
                        out.thumbnails.push(thumb);
                    }
                }
                current_text.clear();
                stack.push(local);
            }
            Ok(Event::Empty(e)) => {
                let local = local_tag_lower(e.name().as_ref());
                if local == "thumbnail" {
                    if let Some(thumb) = parse_bdmt_thumbnail_attrs(&e) {
                        out.thumbnails.push(thumb);
                    }
                }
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
            Ok(Event::CData(e)) => current_text.push_str(&e.into_inner()),
            Ok(Event::End(_)) => {
                let text = current_text.trim().to_string();
                current_text.clear();
                let tag = stack.pop().unwrap_or_default();
                let parent = stack.last().map(String::as_str);

                if !text.is_empty() {
                    match (parent, tag.as_str()) {
                        (Some("title"), "name") if !has_explicit_title_name => {
                            out.title = Some(text);
                            has_explicit_title_name = true;
                        }
                        (_, "name") if out.title.is_none() => out.title = Some(text),
                        (_, "numsets") => out.num_sets = text.parse::<u32>().ok(),
                        (_, "setnumber") => out.set_number = text.parse::<u32>().ok(),
                        _ => {}
                    }
                }
            }
            Ok(Event::Eof) => break,
            Err(err) => {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    format!("bdmv: invalid bdmt XML: {err}"),
                ));
            }
            _ => {}
        }
    }

    Ok(out)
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

fn decode_bdmt_xml_bytes(bytes: &[u8]) -> Option<String> {
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        return std::str::from_utf8(&bytes[3..]).ok().map(str::to_string);
    }
    if bytes.starts_with(&[0xFF, 0xFE]) && bytes.len() >= 4 {
        let units: Vec<u16> = bytes[2..]
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16(&units).ok();
    }
    if bytes.starts_with(&[0xFE, 0xFF]) && bytes.len() >= 4 {
        let units: Vec<u16> = bytes[2..]
            .chunks_exact(2)
            .map(|c| u16::from_be_bytes([c[0], c[1]]))
            .collect();
        return String::from_utf16(&units).ok();
    }
    std::str::from_utf8(bytes).ok().map(str::to_string)
}

fn parse_bdmt_thumbnail_attrs(e: &quick_xml::events::BytesStart<'_>) -> Option<BdmvThumbnail> {
    let mut href = None;
    let mut size = None;
    for attr in e.attributes().flatten() {
        let k = local_tag_lower(attr.key.as_ref());
        let v = quick_xml::escape::unescape(&attr.value)
            .map(|c| c.into_owned())
            .unwrap_or_else(|_| attr.value.to_string());
        match k.as_str() {
            "href" => {
                let clean = v.trim().replace('\\', "/");
                if !clean.is_empty() {
                    href = Some(clean);
                }
            }
            "size" => size = parse_size_pair(&v),
            _ => {}
        }
    }
    Some(BdmvThumbnail {
        href: href?,
        width: size.map(|(w, _)| w),
        height: size.map(|(_, h)| h),
    })
}

fn parse_size_pair(raw: &str) -> Option<(u32, u32)> {
    let (w, h) = raw
        .trim()
        .split_once('x')
        .or_else(|| raw.trim().split_once('X'))?;
    Some((w.trim().parse().ok()?, h.trim().parse().ok()?))
}

fn local_tag_lower(raw: &str) -> String {
    raw.rsplit_once(':')
        .map(|(_, local)| local)
        .unwrap_or(raw)
        .to_ascii_lowercase()
}

// ---------------------------------------------------------------------------
// 4. BDMV/PLAYLIST/*.mpls（含 PlayItem + STN_table 轨道 + PlayListMark 章节）
// ---------------------------------------------------------------------------

/// `STN_table` 解析出的视频流元数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvVideoStream {
    /// 轨道 PID（如有）。
    pub pid: Option<u16>,
    /// 视频编码（`hevc` / `h264` / `mpeg2` / `vc1`）。
    pub codec: String,
    /// 分辨率标签（`2160p` / `1080p` / `1080i` / `720p` / `576p` / `480p` 等）。
    pub resolution: Option<String>,
    /// 帧率描述（`23.976` / `24` / `25` / `29.97` / `50` / `59.94`）。
    pub frame_rate: Option<String>,
    /// 动态范围提示（`hdr10` / `dolby_vision` / `sdr`）。
    pub dynamic_range: Option<String>,
}

/// `STN_table` 解析出的音频流元数据。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvAudioStream {
    /// 轨道 PID（如有）。
    pub pid: Option<u16>,
    /// 音频编码（`truehd` / `dts_hd_ma` / `dts_hd_hr` / `dts` / `eac3` / `ac3` / `lpcm`）。
    pub codec: String,
    /// 声道布局提示（`mono` / `stereo` / `multi`）。
    pub channels: Option<String>,
    /// 采样率（Hz，如 `48000` / `96000` / `192000`）。
    pub sample_rate_hz: Option<u32>,
    /// ISO-639-2 三字母语言码（如 `eng`、`jpn`、`zho`）。
    pub language: Option<String>,
}

/// `STN_table` 解析出的字幕流元数据（PGS / TextST）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvSubtitleStream {
    /// 轨道 PID（如有）。
    pub pid: Option<u16>,
    /// 字幕格式（`pgs` / `textst`）。
    pub codec: String,
    /// ISO-639-2 三字母语言码（如 `zho`、`eng`、`jpn`）。
    pub language: Option<String>,
}

/// MPLS 播放列表中的单个 `PlayItem`（对应 `BDMV/STREAM/<clip>.m2ts` 的播放片段）。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvPlayItem {
    /// 片段编号（5 位字符，如 `"00001"`）。
    pub clip_id: String,
    /// 片段文件名（如 `"00001.m2ts"`）。
    pub clip_file_name: String,
    /// 编码容器标识（通常为 `"M2TS"`）。
    pub codec_id: String,
    /// 起始时钟（45 kHz ticks）。
    pub in_time_ticks: u32,
    /// 结束时钟（45 kHz ticks）。
    pub out_time_ticks: u32,
    /// 该片段实际播放时长（毫秒）。
    pub duration_ms: u64,
    /// 是否标记为多视角片段（`is_multi_angle`）。
    pub is_multi_angle: bool,
    /// 与上一片段的连接条件（1 = 非无缝、5/6 = 无缝衔接）。
    pub connection_condition: u8,
    /// `STN_table` 主视频轨道列表。
    pub video_streams: Vec<BdmvVideoStream>,
    /// `STN_table` 主音频轨道列表。
    pub audio_streams: Vec<BdmvAudioStream>,
    /// `STN_table` PGS/TextST 字幕轨道列表。
    pub subtitle_streams: Vec<BdmvSubtitleStream>,
}

impl BdmvPlayItem {
    /// 返回标准蓝光目录内相对路径（`BDMV/STREAM/<clip>.m2ts`）。
    pub fn stream_rel_path(&self) -> String {
        format!("BDMV/STREAM/{}", self.clip_file_name)
    }
}

/// 从 `PlayListMark`（`mark_type == 0x01`）提取的蓝光章节标记。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvChapter {
    /// 章节序号（从 1 开始）。
    pub index: u32,
    /// 章节标题（默认 `Chapter 01`）。
    pub title: String,
    /// 相对于整条播放列表开头的起始时间（毫秒）。
    pub start_ms: u64,
    /// 结束时间（毫秒，由下一章节或总时长推导）。
    pub end_ms: Option<u64>,
    /// 所属 `PlayItem` 的 0 基索引。
    pub play_item_id: u16,
}

/// 解析后的单条 `.mpls` 播放列表。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvPlaylist {
    /// 播放列表文件名（如 `"00800.mpls"`）。
    pub name: String,
    /// 从文件名提取的数字编号（如 `800`，无法解析时为 `None`）。
    pub playlist_id: Option<u32>,
    /// MPLS 版本标识（`"0100"` / `"0200"` / `"0300"`）。
    pub version: String,
    /// 播放列表总时长（毫秒）。
    pub total_duration_ms: u64,
    /// 按播放顺序排列的 `PlayItem` 列表。
    pub play_items: Vec<BdmvPlayItem>,
    /// 提取出的 Entry-mark 章节列表。
    pub chapters: Vec<BdmvChapter>,
    /// 是否包含多视角片段。
    pub has_multi_angle: bool,
}

impl BdmvPlaylist {
    /// 返回按播放顺序排列的 `BDMV/STREAM/*.m2ts` 相对路径列表。
    pub fn ordered_m2ts_paths(&self) -> Vec<String> {
        self.play_items
            .iter()
            .map(BdmvPlayItem::stream_rel_path)
            .collect()
    }

    /// 转换为通用 [`ChapterMark`] 列表（可直接交给播放器和 `intro_detect` 使用）。
    pub fn to_chapter_marks(&self) -> Vec<ChapterMark> {
        self.chapters
            .iter()
            .map(|c| ChapterMark {
                title: c.title.clone(),
                start_ms: c.start_ms,
                end_ms: c.end_ms,
            })
            .collect()
    }

    /// 汇总该播放列表首片段的视频/音频/字幕轨道元数据。
    pub fn primary_streams(
        &self,
    ) -> (
        &[BdmvVideoStream],
        &[BdmvAudioStream],
        &[BdmvSubtitleStream],
    ) {
        match self.play_items.first() {
            Some(first) => (
                &first.video_streams,
                &first.audio_streams,
                &first.subtitle_streams,
            ),
            None => (&[], &[], &[]),
        }
    }

    fn clip_signature(&self) -> Vec<(&str, u32, u32)> {
        self.play_items
            .iter()
            .map(|p| (p.clip_id.as_str(), p.in_time_ticks, p.out_time_ticks))
            .collect()
    }
}

/// 将 45 kHz 蓝光时钟 ticks 换算为毫秒。
pub fn ticks_to_ms(ticks: u64) -> u64 {
    ticks.saturating_mul(1000) / BDMV_CLOCK_HZ
}

/// 解析蓝光 `BDMV/PLAYLIST/*.mpls` 二进制缓冲区（含 `PlayItem`、`STN_table` 与 `PlayListMark`）。
pub fn parse_mpls(playlist_name: &str, data: &[u8]) -> Result<BdmvPlaylist> {
    if data.len() < MPLS_HEADER_SIZE {
        return Err(FiraError::new(
            ErrorCode::Decode,
            format!(
                "bdmv: MPLS header too short ({} < {MPLS_HEADER_SIZE} bytes)",
                data.len()
            ),
        ));
    }

    if &data[0..4] != b"MPLS" {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: invalid MPLS magic (expected 'MPLS')",
        ));
    }

    let version_bytes = &data[4..8];
    if !matches!(version_bytes, b"0100" | b"0200" | b"0300") {
        return Err(FiraError::new(
            ErrorCode::Decode,
            format!(
                "bdmv: unsupported MPLS version '{}'",
                String::from_utf8_lossy(version_bytes)
            ),
        ));
    }
    let version = String::from_utf8_lossy(version_bytes).into_owned();

    let playlist_start = read_u32_be(data, 8)? as usize;
    let mark_start = read_u32_be(data, 12)? as usize;

    let (play_items, cumulative_ticks, total_ticks) = parse_playlist_section(data, playlist_start)?;
    let total_duration_ms = ticks_to_ms(total_ticks);
    let has_multi_angle = play_items.iter().any(|p| p.is_multi_angle);

    let chapters = if mark_start > 0 && mark_start < data.len() {
        parse_playlist_marks(
            data,
            mark_start,
            &play_items,
            &cumulative_ticks,
            total_duration_ms,
        )?
    } else {
        Vec::new()
    };

    let playlist_id = playlist_name
        .rsplit(['/', '\\'])
        .next()
        .and_then(|f| f.strip_suffix(".mpls").or_else(|| f.strip_suffix(".MPLS")))
        .and_then(|stem| stem.parse::<u32>().ok());

    Ok(BdmvPlaylist {
        name: playlist_name.to_string(),
        playlist_id,
        version,
        total_duration_ms,
        play_items,
        chapters,
        has_multi_angle,
    })
}

fn parse_playlist_section(data: &[u8], start: usize) -> Result<(Vec<BdmvPlayItem>, Vec<u64>, u64)> {
    let header_end = start.checked_add(10).ok_or_else(|| {
        FiraError::new(
            ErrorCode::Decode,
            format!("bdmv: PlayList_start_address {start} overflow"),
        )
    })?;
    if start < MPLS_HEADER_SIZE || header_end > data.len() {
        return Err(FiraError::new(
            ErrorCode::Decode,
            format!("bdmv: PlayList_start_address {start} out of bounds"),
        ));
    }

    let section_len = read_u32_be(data, start)? as usize;
    let section_end = start
        .checked_add(4)
        .and_then(|v| v.checked_add(section_len))
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: PlayList section overflow"))?;
    if section_end > data.len() || section_len < 6 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: truncated PlayList section",
        ));
    }

    let num_play_items = read_u16_be(data, start + 6)? as usize;
    let mut cursor = header_end;
    let mut items = Vec::with_capacity(num_play_items.min((section_end - cursor) / 22));
    let mut cumulative_ticks = Vec::with_capacity(num_play_items.min((section_end - cursor) / 22));
    let mut total_ticks: u64 = 0;

    for idx in 0..num_play_items {
        let len_end = cursor.checked_add(2).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: PlayItem #{idx} length offset overflow"),
            )
        })?;
        if len_end > section_end {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: truncated PlayItem #{idx} length"),
            ));
        }
        let item_len = read_u16_be(data, cursor)? as usize;
        cursor = len_end;

        let item_end = cursor
            .checked_add(item_len)
            .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: PlayItem length overflow"))?;
        if item_end > section_end || item_len < 20 {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: PlayItem #{idx} truncated ({item_len} bytes)"),
            ));
        }

        let body = &data[cursor..item_end];
        let clip_id = std::str::from_utf8(&body[0..5])
            .unwrap_or_default()
            .trim()
            .to_string();
        let codec_id = std::str::from_utf8(&body[5..9])
            .unwrap_or_default()
            .trim()
            .to_string();
        if clip_id.is_empty() {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: PlayItem #{idx} has empty clip id"),
            ));
        }

        let flags_byte = body[10];
        let is_multi_angle = (flags_byte & 0x10) != 0;
        let connection_condition = flags_byte & 0x0F;
        let in_time_ticks = read_u32_be(body, 12)?;
        let out_time_ticks = read_u32_be(body, 16)?;
        let dur_ticks = u64::from(out_time_ticks.saturating_sub(in_time_ticks));

        cumulative_ticks.push(total_ticks);
        total_ticks = total_ticks.saturating_add(dur_ticks);

        let (video_streams, audio_streams, subtitle_streams) =
            parse_play_item_stn_table(body, is_multi_angle);

        items.push(BdmvPlayItem {
            clip_file_name: format!("{clip_id}.m2ts"),
            clip_id,
            codec_id,
            in_time_ticks,
            out_time_ticks,
            duration_ms: ticks_to_ms(dur_ticks),
            is_multi_angle,
            connection_condition,
            video_streams,
            audio_streams,
            subtitle_streams,
        });

        cursor = item_end;
    }

    Ok((items, cumulative_ticks, total_ticks))
}

fn parse_play_item_stn_table(
    body: &[u8],
    is_multi_angle: bool,
) -> (
    Vec<BdmvVideoStream>,
    Vec<BdmvAudioStream>,
    Vec<BdmvSubtitleStream>,
) {
    // 固定字段到 still_time 结束共 32 字节
    let mut offset = 32usize;
    if offset >= body.len() {
        return (Vec::new(), Vec::new(), Vec::new());
    }

    if is_multi_angle {
        let Some(angle_hdr_end) = offset.checked_add(2) else {
            return (Vec::new(), Vec::new(), Vec::new());
        };
        if angle_hdr_end > body.len() {
            return (Vec::new(), Vec::new(), Vec::new());
        }
        let num_angles = body[offset] as usize;
        offset = angle_hdr_end;
        let extra_angles = num_angles.saturating_sub(1);
        let Some(next_offset) = extra_angles
            .checked_mul(10)
            .and_then(|bytes| offset.checked_add(bytes))
        else {
            return (Vec::new(), Vec::new(), Vec::new());
        };
        offset = next_offset;
    }

    let Some(stn_header_end) = offset.checked_add(16) else {
        return (Vec::new(), Vec::new(), Vec::new());
    };
    if stn_header_end > body.len() {
        return (Vec::new(), Vec::new(), Vec::new());
    }
    let Ok(stn_len) = read_u16_be(body, offset).map(|v| v as usize) else {
        return (Vec::new(), Vec::new(), Vec::new());
    };
    let stn_end = offset
        .checked_add(2)
        .and_then(|v| v.checked_add(stn_len))
        .unwrap_or(body.len())
        .min(body.len());
    if stn_len < 14 || stn_header_end > stn_end {
        return (Vec::new(), Vec::new(), Vec::new());
    }

    let num_video = body[offset + 4] as usize;
    let num_audio = body[offset + 5] as usize;
    let num_pg = body[offset + 6] as usize;
    let mut cursor = stn_header_end;

    let mut videos = Vec::with_capacity(num_video);
    for _ in 0..num_video {
        let Some((pid, attrs)) = read_stn_stream_pair(body, stn_end, &mut cursor) else {
            break;
        };
        if let Some(v) = decode_stn_video_stream(pid, attrs) {
            videos.push(v);
        }
    }

    let mut audios = Vec::with_capacity(num_audio);
    for _ in 0..num_audio {
        let Some((pid, attrs)) = read_stn_stream_pair(body, stn_end, &mut cursor) else {
            break;
        };
        if let Some(a) = decode_stn_audio_stream(pid, attrs) {
            audios.push(a);
        }
    }

    let mut subs = Vec::with_capacity(num_pg);
    for _ in 0..num_pg {
        let Some((pid, attrs)) = read_stn_stream_pair(body, stn_end, &mut cursor) else {
            break;
        };
        if let Some(s) = decode_stn_subtitle_stream(pid, attrs) {
            subs.push(s);
        }
    }

    (videos, audios, subs)
}

fn read_stn_stream_pair<'a>(
    body: &'a [u8],
    stn_end: usize,
    cursor: &mut usize,
) -> Option<(Option<u16>, &'a [u8])> {
    if *cursor >= stn_end {
        return None;
    }
    let entry_len = body[*cursor] as usize;
    *cursor += 1;
    let entry_end = cursor.checked_add(entry_len)?;
    if entry_end > stn_end {
        return None;
    }
    let entry_slice = &body[*cursor..entry_end];
    *cursor = entry_end;

    // stream_type == 1 (PlayItem stream): bytes 1..3 = ref_to_stream_PID
    let pid = if entry_slice.len() >= 3 && entry_slice[0] == 1 {
        Some(u16::from_be_bytes([entry_slice[1], entry_slice[2]]))
    } else {
        None
    };

    if *cursor >= stn_end {
        return None;
    }
    let attr_len = body[*cursor] as usize;
    *cursor += 1;
    let attr_end = cursor.checked_add(attr_len)?;
    if attr_end > stn_end {
        return None;
    }
    let attr_slice = &body[*cursor..attr_end];
    *cursor = attr_end;

    Some((pid, attr_slice))
}

fn decode_stn_video_stream(pid: Option<u16>, attrs: &[u8]) -> Option<BdmvVideoStream> {
    let coding = *attrs.first()?;
    let codec = match coding {
        0x01 => "mpeg1",
        0x02 => "mpeg2",
        0x1B => "h264",
        0x24 => "hevc",
        0xEA => "vc1",
        _ => "unknown",
    }
    .to_string();

    let (resolution, frame_rate) = if let Some(&fmt_byte) = attrs.get(1) {
        let res = match (fmt_byte >> 4) & 0x0F {
            1 => Some("480i"),
            2 => Some("576i"),
            3 => Some("480p"),
            4 => Some("1080i"),
            5 => Some("720p"),
            6 => Some("1080p"),
            7 => Some("576p"),
            8 => Some("2160p"),
            _ => None,
        }
        .map(str::to_string);
        let fps = match fmt_byte & 0x0F {
            1 => Some("23.976"),
            2 => Some("24"),
            3 => Some("25"),
            4 => Some("29.97"),
            6 => Some("50"),
            7 => Some("59.94"),
            _ => None,
        }
        .map(str::to_string);
        (res, fps)
    } else {
        (None, None)
    };

    let dynamic_range = if coding == 0x24 {
        attrs.get(2).map(|&b| match (b >> 4) & 0x0F {
            1 => "hdr10".to_string(),
            2 => "dolby_vision".to_string(),
            _ => "sdr".to_string(),
        })
    } else {
        None
    };

    Some(BdmvVideoStream {
        pid,
        codec,
        resolution,
        frame_rate,
        dynamic_range,
    })
}

fn decode_stn_audio_stream(pid: Option<u16>, attrs: &[u8]) -> Option<BdmvAudioStream> {
    let coding = *attrs.first()?;
    let codec = match coding {
        0x80 => "lpcm",
        0x81 => "ac3",
        0x82 => "dts",
        0x83 => "truehd",
        0x84 => "eac3",
        0x85 => "dts_hd_hr",
        0x86 => "dts_hd_ma",
        0xA1 => "eac3_secondary",
        0xA2 => "dts_express",
        _ => "unknown",
    }
    .to_string();

    let (channels, sample_rate_hz) = if let Some(&fmt_byte) = attrs.get(1) {
        let ch = match (fmt_byte >> 4) & 0x0F {
            1 => Some("mono"),
            3 => Some("stereo"),
            6 => Some("multi"),
            12 => Some("combo"),
            _ => None,
        }
        .map(str::to_string);
        let sr = match fmt_byte & 0x0F {
            1 => Some(48_000),
            4 => Some(96_000),
            5 => Some(192_000),
            _ => None,
        };
        (ch, sr)
    } else {
        (None, None)
    };

    let language = attrs.get(2..5).and_then(parse_iso639_2);
    Some(BdmvAudioStream {
        pid,
        codec,
        channels,
        sample_rate_hz,
        language,
    })
}

fn decode_stn_subtitle_stream(pid: Option<u16>, attrs: &[u8]) -> Option<BdmvSubtitleStream> {
    let coding = *attrs.first()?;
    let (codec, lang_offset) = match coding {
        0x90 => ("pgs", 1),
        0x92 => ("textst", 2),
        _ => ("unknown", 1),
    };
    let language = attrs
        .get(lang_offset..lang_offset + 3)
        .and_then(parse_iso639_2);
    Some(BdmvSubtitleStream {
        pid,
        codec: codec.to_string(),
        language,
    })
}

fn parse_iso639_2(bytes: &[u8]) -> Option<String> {
    let s = std::str::from_utf8(bytes)
        .ok()?
        .trim_matches(char::from(0))
        .trim()
        .to_ascii_lowercase();
    (s.len() == 3 && s.bytes().all(|b| b.is_ascii_alphabetic())).then_some(s)
}

fn parse_playlist_marks(
    data: &[u8],
    start: usize,
    play_items: &[BdmvPlayItem],
    cumulative_ticks: &[u64],
    total_duration_ms: u64,
) -> Result<Vec<BdmvChapter>> {
    let header_end = start
        .checked_add(6)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: PlayListMark header overflow"))?;
    if header_end > data.len() {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: PlayListMark header truncated",
        ));
    }
    let section_len = read_u32_be(data, start)? as usize;
    let section_end = start
        .checked_add(4)
        .and_then(|v| v.checked_add(section_len))
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: PlayListMark overflow"))?;
    if section_end > data.len() || section_len < 2 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "bdmv: truncated PlayListMark section",
        ));
    }

    let mark_count = read_u16_be(data, start + 4)? as usize;
    let mut cursor = header_end;
    let mut raw_chapters: Vec<(u64, u16)> = Vec::new();

    for idx in 0..mark_count {
        let next_cursor = cursor.checked_add(14).ok_or_else(|| {
            FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: PlayListMark entry #{idx} offset overflow"),
            )
        })?;
        if next_cursor > section_end {
            return Err(FiraError::new(
                ErrorCode::Decode,
                format!("bdmv: truncated PlayListMark entry #{idx}"),
            ));
        }
        let mark_type = data[cursor + 1];
        let play_item_id = read_u16_be(data, cursor + 2)?;
        let mark_timestamp = read_u32_be(data, cursor + 4)?;
        cursor = next_cursor;

        // 0x01 = Entry-mark（标准蓝光章节跳转点）
        if mark_type != 0x01 {
            continue;
        }
        let Some(item) = play_items.get(play_item_id as usize) else {
            continue;
        };
        let base_ticks = cumulative_ticks
            .get(play_item_id as usize)
            .copied()
            .unwrap_or(0);
        let rel_ticks = u64::from(mark_timestamp.saturating_sub(item.in_time_ticks));
        let abs_ms = ticks_to_ms(base_ticks.saturating_add(rel_ticks)).min(total_duration_ms);
        raw_chapters.push((abs_ms, play_item_id));
    }

    raw_chapters.sort_by_key(|(ms, _)| *ms);
    raw_chapters.dedup_by_key(|(ms, _)| *ms);

    let mut chapters = Vec::with_capacity(raw_chapters.len());
    for (i, &(start_ms, play_item_id)) in raw_chapters.iter().enumerate() {
        let end_ms = raw_chapters
            .get(i + 1)
            .map(|(next_ms, _)| *next_ms)
            .or_else(|| (total_duration_ms > start_ms).then_some(total_duration_ms));
        let index = (i as u32) + 1;
        chapters.push(BdmvChapter {
            index,
            title: format!("Chapter {index:02}"),
            start_ms,
            end_ms,
            play_item_id,
        });
    }

    Ok(chapters)
}

// ---------------------------------------------------------------------------
// 5. 高层蓝光光盘菜单模型（BdmvDiscMenu）与 UDF ISO 检测
// ---------------------------------------------------------------------------

/// `index.bdmv` 标题号经 `MovieObject.bdmv` 解析后关联到的 `.mpls` 列表。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvTitleEntry {
    /// 1 基标题编号（Title 1..=N）。
    pub title_number: u16,
    /// 对象引擎类型（HDMV / BD-J）。
    pub object_type: BdmvObjectType,
    /// 播放模式。
    pub playback_type: BdmvPlaybackType,
    /// 访问控制位。
    pub access_type: u8,
    /// 若为 HDMV 标题，记录对应的 `mobj_id`。
    pub mobj_id: Option<u16>,
    /// 若为 BD-J 标题，记录对应的 `.bdjo` 文件名。
    pub bdjo_name: Option<String>,
    /// 通过 `MovieObject.bdmv` 解析得到的关联 `.mpls` 编号列表。
    pub playlist_ids: Vec<u32>,
}

/// 蓝光原盘完整菜单与版本分类模型（供 Kodi 级“选择版本/正片/花絮/章节”菜单使用）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BdmvDiscMenu {
    /// 光盘名称（来自 `bdmt_*.xml`）。
    pub disc_title: Option<String>,
    /// 光盘元数据语言码。
    pub disc_language: Option<String>,
    /// 光盘缩略图列表（来自 `bdmt_*.xml`）。
    pub thumbnails: Vec<BdmvThumbnail>,
    /// 光盘是否包含 HDMV 导航菜单。
    pub has_hdmv_menu: bool,
    /// 光盘是否包含 BD-J Java 菜单。
    pub has_bdj_menu: bool,
    /// `index.bdmv` 解析结果（如有）。
    pub index: Option<BdmvIndex>,
    /// `MovieObject.bdmv` 解析出的对象列表。
    pub movie_objects: Vec<BdmvMovieObject>,
    /// 标题表与 `.mpls` 映射关系。
    pub title_entries: Vec<BdmvTitleEntry>,
    /// 智能选出的主正片播放列表。
    pub main_feature: Option<BdmvPlaylist>,
    /// 备选版本 / 导演剪辑版 / 剧集分集列表。
    pub alternate_editions: Vec<BdmvPlaylist>,
    /// 花絮 / 制作特辑 / 预告片列表。
    pub extras: Vec<BdmvPlaylist>,
}

impl BdmvDiscMenu {
    /// 返回分辨率最高的 `bdmt_*.xml` 光盘缩略图条目（如有）。
    pub fn best_thumbnail(&self) -> Option<&BdmvThumbnail> {
        rank_bdmv_thumbnails(&self.thumbnails).into_iter().next()
    }
}

/// 从 `BDMV/META/DL/` 安全解析最高分辨率且真实存在的 `bdmt_*.xml` 光盘缩略图 VFS 路径。
///
/// 兼容 `cover.jpg`、`META/DL/cover.jpg`、`BDMV/META/DL/cover.jpg` 等 `href` 写法，
/// 拒绝包含 `..` 的路径穿越，并在区分大小写的文件系统（Linux / NAS）上支持大小写无关回退匹配。
pub async fn resolve_bdmv_thumbnail_path(
    vfs: &dyn Vfs,
    disc_root: &VfsPath,
    thumbnails: &[BdmvThumbnail],
) -> Option<VfsPath> {
    if thumbnails.is_empty() {
        return None;
    }
    let bdmv_dir = resolve_bdmv_dir(disc_root);
    let meta_dir = bdmv_dir.join("META").join("DL");
    let meta_files: HashMap<String, VfsPath> = vfs
        .list_dir(&meta_dir)
        .await
        .ok()
        .map(|entries| {
            entries
                .into_iter()
                .filter(|e| e.meta.kind == EntryKind::File && e.meta.size > 0)
                .filter_map(|e| {
                    let name = e.path.file_name()?.to_ascii_lowercase();
                    Some((name, e.path))
                })
                .collect()
        })
        .unwrap_or_default();

    for thumb in rank_bdmv_thumbnails(thumbnails) {
        let normalized = thumb.href.trim().replace('\\', "/");
        let trimmed = normalized.trim_start_matches("./").trim_matches('/');
        if trimmed.is_empty() || trimmed.split('/').any(|s| s == ".." || s.is_empty()) {
            continue;
        }
        let stripped = strip_bdmv_meta_prefix(trimmed);
        // 1. 直接匹配 BDMV/META/DL 下的文件名（支持大小写无关回退）
        if !stripped.contains('/') {
            if let Some(found) = meta_files.get(&stripped.to_ascii_lowercase()) {
                return Some(found.clone());
            }
        }
        // 2. 子路径直接探测 BDMV/META/DL/<stripped>
        if let Some(rel) = VfsPath::parse(stripped) {
            let candidate = meta_dir.join(rel.as_str());
            if let Ok(meta) = vfs.stat(&candidate).await {
                if meta.kind == EntryKind::File && meta.size > 0 {
                    return Some(candidate);
                }
            }
        }
    }
    None
}

fn strip_bdmv_meta_prefix(path: &str) -> &str {
    let lower = path.to_ascii_lowercase();
    if lower.starts_with("bdmv/meta/dl/") {
        &path["bdmv/meta/dl/".len()..]
    } else if lower.starts_with("meta/dl/") {
        &path["meta/dl/".len()..]
    } else if lower.starts_with("dl/") {
        &path["dl/".len()..]
    } else {
        path
    }
}

/// 从蓝光原盘的全部 `.mpls` 播放列表中选出主正片：
///
/// - 过滤空列表以及时长不足 5 分钟（[`MIN_MAIN_FEATURE_DURATION_MS`]）的菜单、警告片、短花絮；
/// - 合并引用完全相同 `PlayItem` 序列的重复视角/副本列表（优先非多视角、章节数更多、编号更靠前）；
/// - 选择有效总时长最长的播放列表作为主正片（同长时优先有章节、章节多、非多视角、片段简洁）。
pub fn select_main_feature_playlist(playlists: &[BdmvPlaylist]) -> Option<&BdmvPlaylist> {
    select_main_feature_playlist_with_min_duration(playlists, MIN_MAIN_FEATURE_DURATION_MS)
}

/// 支持自定义最小时长阈值的蓝光主正片选择器。
pub fn select_main_feature_playlist_with_min_duration(
    playlists: &[BdmvPlaylist],
    min_duration_ms: u64,
) -> Option<&BdmvPlaylist> {
    let mut deduped: HashMap<Vec<(&str, u32, u32)>, &BdmvPlaylist> = HashMap::new();

    for pl in playlists {
        if pl.play_items.is_empty() || pl.total_duration_ms < min_duration_ms {
            continue;
        }
        let sig = pl.clip_signature();
        match deduped.get(&sig) {
            Some(existing) if !is_better_duplicate(pl, existing) => {}
            _ => {
                deduped.insert(sig, pl);
            }
        }
    }

    deduped.into_values().max_by(|a, b| {
        a.total_duration_ms
            .cmp(&b.total_duration_ms)
            .then_with(|| (!a.chapters.is_empty()).cmp(&!b.chapters.is_empty()))
            .then_with(|| a.chapters.len().cmp(&b.chapters.len()))
            .then_with(|| (!a.has_multi_angle).cmp(&!b.has_multi_angle))
            .then_with(|| b.play_items.len().cmp(&a.play_items.len()))
            .then_with(|| b.name.cmp(&a.name))
    })
}

/// 将已解析的 `index.bdmv`、`MovieObject.bdmv`、`bdmt_*.xml` 与 `*.mpls` 组装为 [`BdmvDiscMenu`]。
pub fn build_bdmv_disc_menu(
    index: Option<BdmvIndex>,
    movie_objects: Vec<BdmvMovieObject>,
    metadata: Option<BdmvDiscMetadata>,
    playlists: Vec<BdmvPlaylist>,
) -> BdmvDiscMenu {
    let mut has_hdmv_menu = false;
    let mut has_bdj_menu = false;
    let mut title_entries = Vec::new();

    if let Some(ref idx) = index {
        for entry in std::iter::once(&idx.first_playback)
            .chain(std::iter::once(&idx.top_menu))
            .chain(idx.titles.iter())
        {
            match entry.object_type {
                BdmvObjectType::Hdmv => has_hdmv_menu = true,
                BdmvObjectType::BdJ => has_bdj_menu = true,
                BdmvObjectType::Unknown(_) => {}
            }
        }
        for (i, t) in idx.titles.iter().enumerate() {
            let playlist_ids = t
                .mobj_id
                .map(|mid| resolve_mobj_playlists(&movie_objects, mid))
                .unwrap_or_default();
            title_entries.push(BdmvTitleEntry {
                title_number: (i as u16) + 1,
                object_type: t.object_type,
                playback_type: t.playback_type,
                access_type: t.access_type,
                mobj_id: t.mobj_id,
                bdjo_name: t.bdjo_name.clone(),
                playlist_ids,
            });
        }
    }

    // 去重所有非空播放列表，便于清晰划分主正片 / 备选版本 / 花絮
    let mut deduped: Vec<BdmvPlaylist> = Vec::new();
    {
        let mut by_sig: HashMap<Vec<(String, u32, u32)>, usize> = HashMap::new();
        for pl in playlists {
            if pl.play_items.is_empty() {
                continue;
            }
            let sig: Vec<(String, u32, u32)> = pl
                .play_items
                .iter()
                .map(|p| (p.clip_id.clone(), p.in_time_ticks, p.out_time_ticks))
                .collect();
            if let Some(&existing_idx) = by_sig.get(&sig) {
                if is_better_duplicate(&pl, &deduped[existing_idx]) {
                    deduped[existing_idx] = pl;
                }
            } else {
                by_sig.insert(sig, deduped.len());
                deduped.push(pl);
            }
        }
    }

    let main_name = select_main_feature_playlist(&deduped).map(|p| p.name.clone());
    let mut main_feature = None;
    let mut alternate_editions = Vec::new();
    let mut extras = Vec::new();

    if let Some(ref target_name) = main_name {
        if let Some(pos) = deduped.iter().position(|p| &p.name == target_name) {
            main_feature = Some(deduped.remove(pos));
        }
    }

    let main_dur = main_feature
        .as_ref()
        .map(|m| m.total_duration_ms)
        .unwrap_or(0);
    // 与主正片时长接近（>= 65%）或 >= 20 分钟的长片归为备选版本/剧集单集，其余 >= 30s 归为花絮
    let alt_threshold_ms = if main_dur > 0 {
        (main_dur.saturating_mul(65) / 100).min(1_200_000)
    } else {
        1_200_000
    };

    for pl in deduped {
        if pl.total_duration_ms >= alt_threshold_ms
            && pl.total_duration_ms >= MIN_MAIN_FEATURE_DURATION_MS
        {
            alternate_editions.push(pl);
        } else if pl.total_duration_ms >= MIN_EXTRA_DURATION_MS {
            extras.push(pl);
        }
    }

    alternate_editions.sort_by(|a, b| {
        b.total_duration_ms
            .cmp(&a.total_duration_ms)
            .then_with(|| a.name.cmp(&b.name))
    });
    extras.sort_by(|a, b| {
        b.total_duration_ms
            .cmp(&a.total_duration_ms)
            .then_with(|| a.name.cmp(&b.name))
    });

    let (disc_title, disc_language, thumbnails) = match metadata {
        Some(m) => (m.title, m.language, m.thumbnails),
        None => (None, None, Vec::new()),
    };

    BdmvDiscMenu {
        disc_title,
        disc_language,
        thumbnails,
        has_hdmv_menu,
        has_bdj_menu,
        index,
        movie_objects,
        title_entries,
        main_feature,
        alternate_editions,
        extras,
    }
}

/// 将任意相对蓝光路径（支持 Windows `\` 与 POSIX `/`）规范化为 [`VfsPath`]。
pub fn normalize_bdmv_rel_path(raw: &str) -> Option<VfsPath> {
    let normalized = raw.trim().replace('\\', "/");
    let trimmed = normalized.trim_matches('/');
    if trimmed.is_empty() {
        Some(VfsPath::root())
    } else {
        VfsPath::parse(trimmed)
    }
}

fn resolve_bdmv_dir(root: &VfsPath) -> VfsPath {
    let parts: Vec<&str> = root.as_str().split('/').filter(|s| !s.is_empty()).collect();
    if let Some(pos) = parts.iter().position(|p| p.eq_ignore_ascii_case("BDMV")) {
        let joined = parts[..=pos].join("/");
        return VfsPath::parse(&joined).unwrap_or_else(|| root.clone());
    }
    root.join("BDMV")
}

/// 异步扫描 VFS 中的蓝光原盘根目录（支持传入包含 `BDMV/` 的父目录、直接传入 `BDMV` 目录、
/// 或 `BDMV/STREAM` 等子目录），返回完整的 [`BdmvDiscMenu`] 模型。
pub async fn inspect_bdmv_disc(vfs: &dyn Vfs, root: &VfsPath) -> Result<BdmvDiscMenu> {
    let bdmv_dir = resolve_bdmv_dir(root);

    let index = match read_small_file(vfs, &bdmv_dir.join("index.bdmv")).await {
        Some(bytes) => parse_index_bdmv(&bytes).ok(),
        None => None,
    };

    let movie_objects = match read_small_file(vfs, &bdmv_dir.join("MovieObject.bdmv")).await {
        Some(bytes) => parse_movie_object_bdmv(&bytes).unwrap_or_default(),
        None => Vec::new(),
    };

    // 读取 BDMV/META/DL/bdmt_*.xml（优先中文 zho/chi，其次 eng，再次 jpn 与其他语言）。
    // 按语言优先级合并标题与缩略图：若高优先级语言文件缺少标题（或为占位名）或缺少缩略图，
    // 自动向后续语言文件回退补齐。
    let meta_dir = bdmv_dir.join("META").join("DL");
    let mut metadata: Option<BdmvDiscMetadata> = None;
    if let Ok(entries) = vfs.list_dir(&meta_dir).await {
        let mut candidates: Vec<(u8, String, VfsPath)> = Vec::new();
        for entry in entries {
            if entry.meta.kind != EntryKind::File {
                continue;
            }
            let name = entry.path.file_name().unwrap_or_default();
            let lower = name.to_ascii_lowercase();
            if lower.starts_with("bdmt_") && lower.ends_with(".xml") {
                let lang = lower
                    .trim_start_matches("bdmt_")
                    .trim_end_matches(".xml")
                    .to_string();
                let priority = match lang.as_str() {
                    "zho" | "chi" | "zh" => 0,
                    "eng" | "en" => 1,
                    "jpn" | "ja" => 2,
                    _ => 3,
                };
                candidates.push((priority, lang, entry.path));
            }
        }
        candidates.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        let mut merged = BdmvDiscMetadata::default();
        let mut fallback_generic_title: Option<(String, Option<String>)> = None;
        let mut parsed_any = false;
        for (_, lang, path) in candidates {
            if let Some(bytes) = read_small_file(vfs, &path).await {
                if let Some(text) = decode_bdmt_xml_bytes(&bytes) {
                    if let Ok(parsed) = parse_bdmt_xml(&text, Some(&lang)) {
                        parsed_any = true;
                        if merged.title.is_none() {
                            if let Some(ref t) = parsed.title {
                                if !is_generic_bdmv_disc_title(t) {
                                    merged.title = Some(t.clone());
                                    merged.language = parsed.language.clone();
                                } else if fallback_generic_title.is_none() {
                                    fallback_generic_title =
                                        Some((t.clone(), parsed.language.clone()));
                                }
                            }
                        }
                        if merged.language.is_none() {
                            merged.language = parsed.language.clone();
                        }
                        if merged.num_sets.is_none() {
                            merged.num_sets = parsed.num_sets;
                        }
                        if merged.set_number.is_none() {
                            merged.set_number = parsed.set_number;
                        }
                        if merged.thumbnails.is_empty() && !parsed.thumbnails.is_empty() {
                            merged.thumbnails = parsed.thumbnails;
                        }
                        if merged.title.is_some() && !merged.thumbnails.is_empty() {
                            break;
                        }
                    }
                }
            }
        }
        if merged.title.is_none() {
            if let Some((generic, lang)) = fallback_generic_title {
                merged.title = Some(generic);
                if merged.language.is_none() {
                    merged.language = lang;
                }
            }
        }
        if parsed_any {
            metadata = Some(merged);
        }
    }

    // 读取 BDMV/PLAYLIST/*.mpls
    let playlist_dir = bdmv_dir.join("PLAYLIST");
    let mut playlists = Vec::new();
    if let Ok(entries) = vfs.list_dir(&playlist_dir).await {
        for entry in entries {
            if entry.meta.kind != EntryKind::File {
                continue;
            }
            let name = entry.path.file_name().unwrap_or_default().to_string();
            if !name.to_ascii_lowercase().ends_with(".mpls") {
                continue;
            }
            if let Some(bytes) = read_small_file(vfs, &entry.path).await {
                if let Ok(pl) = parse_mpls(&name, &bytes) {
                    playlists.push(pl);
                }
            }
        }
    }

    Ok(build_bdmv_disc_menu(
        index,
        movie_objects,
        metadata,
        playlists,
    ))
}

async fn read_small_file(vfs: &dyn Vfs, path: &VfsPath) -> Option<bytes::Bytes> {
    let meta = vfs.stat(path).await.ok()?;
    if meta.kind != EntryKind::File || meta.size == 0 || meta.size > MAX_BDMV_FILE_BYTES {
        return None;
    }
    vfs.read_range(path, 0..meta.size).await.ok()
}

/// 检测 `.iso` 镜像头部字节是否包含蓝光 UDF（`BEA01` + `NSR02`/`NSR03`）卷识别序列签名。
///
/// 支持传入从文件偏移 `0` 开始的缓冲区（至少包含 32 KiB 后的 VRS 扇区）或已从偏移 `32768` 读取的切片。
pub fn detect_bluray_iso_signature(header_bytes: &[u8]) -> bool {
    let start_offset = if header_bytes.len() >= UDF_VRS_OFFSET + UDF_SECTOR_SIZE {
        UDF_VRS_OFFSET
    } else if header_bytes.len() >= UDF_SECTOR_SIZE * 2 && header_bytes.get(1..6) == Some(b"BEA01")
    {
        0
    } else {
        return false;
    };

    let mut saw_bea01 = false;
    let mut saw_nsr = false;
    let mut pos = start_offset;
    let mut sectors_checked = 0usize;

    while pos
        .checked_add(6)
        .is_some_and(|end| end <= header_bytes.len())
        && sectors_checked < 16
    {
        let ident = &header_bytes[pos + 1..pos + 6];
        match ident {
            b"BEA01" => saw_bea01 = true,
            b"NSR02" | b"NSR03" => saw_nsr = true,
            b"TEA01" => break,
            _ => {}
        }
        let Some(next_pos) = pos.checked_add(UDF_SECTOR_SIZE) else {
            break;
        };
        pos = next_pos;
        sectors_checked += 1;
    }

    saw_bea01 && saw_nsr
}

fn is_better_duplicate(candidate: &BdmvPlaylist, existing: &BdmvPlaylist) -> bool {
    let cand_key = (
        !candidate.has_multi_angle,
        candidate.chapters.len(),
        std::cmp::Reverse(&candidate.name),
    );
    let exist_key = (
        !existing.has_multi_angle,
        existing.chapters.len(),
        std::cmp::Reverse(&existing.name),
    );
    cand_key > exist_key
}

fn read_u16_be(bytes: &[u8], offset: usize) -> Result<u16> {
    let end = offset
        .checked_add(2)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: u16 offset overflow"))?;
    let slice = bytes
        .get(offset..end)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: unexpected EOF reading u16"))?;
    Ok(u16::from_be_bytes([slice[0], slice[1]]))
}

fn read_u32_be(bytes: &[u8], offset: usize) -> Result<u32> {
    let end = offset
        .checked_add(4)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: u32 offset overflow"))?;
    let slice = bytes
        .get(offset..end)
        .ok_or_else(|| FiraError::new(ErrorCode::Decode, "bdmv: unexpected EOF reading u32"))?;
    Ok(u32::from_be_bytes([slice[0], slice[1], slice[2], slice[3]]))
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use fira_vfs::LocalVfs;

    fn build_synthetic_stn_table() -> Vec<u8> {
        let mut stn_body = Vec::new();
        stn_body.extend_from_slice(&0u16.to_be_bytes()); // reserved
        stn_body.push(1); // 1 primary video
        stn_body.push(2); // 2 primary audio
        stn_body.push(2); // 2 PGS subtitles
        stn_body.extend_from_slice(&[0u8; 9]); // ig/sec_a/sec_v/pip/dv + 4B reserved

        // Primary Video: HEVC (0x24) 2160p (8) @ 23.976 (1), HDR10 (1)
        let v_entry = [1u8, 0x10, 0x11]; // stream_type=1, PID=0x1011
        let v_attr = [0x24u8, (8 << 4) | 1, 1 << 4];
        stn_body.push(v_entry.len() as u8);
        stn_body.extend_from_slice(&v_entry);
        stn_body.push(v_attr.len() as u8);
        stn_body.extend_from_slice(&v_attr);

        // Primary Audio 1: TrueHD (0x83), multi (6), 48kHz (1), eng
        let a1_entry = [1u8, 0x11, 0x00];
        let a1_attr = [0x83u8, (6 << 4) | 1, b'e', b'n', b'g'];
        stn_body.push(a1_entry.len() as u8);
        stn_body.extend_from_slice(&a1_entry);
        stn_body.push(a1_attr.len() as u8);
        stn_body.extend_from_slice(&a1_attr);

        // Primary Audio 2: DTS-HD MA (0x86), multi (6), 48kHz (1), jpn
        let a2_entry = [1u8, 0x11, 0x01];
        let a2_attr = [0x86u8, (6 << 4) | 1, b'j', b'p', b'n'];
        stn_body.push(a2_entry.len() as u8);
        stn_body.extend_from_slice(&a2_entry);
        stn_body.push(a2_attr.len() as u8);
        stn_body.extend_from_slice(&a2_attr);

        // Subtitle 1: PGS (0x90) zho
        let s1_entry = [1u8, 0x12, 0x00];
        let s1_attr = [0x90u8, b'z', b'h', b'o'];
        stn_body.push(s1_entry.len() as u8);
        stn_body.extend_from_slice(&s1_entry);
        stn_body.push(s1_attr.len() as u8);
        stn_body.extend_from_slice(&s1_attr);

        // Subtitle 2: PGS (0x90) eng
        let s2_entry = [1u8, 0x12, 0x01];
        let s2_attr = [0x90u8, b'e', b'n', b'g'];
        stn_body.push(s2_entry.len() as u8);
        stn_body.extend_from_slice(&s2_entry);
        stn_body.push(s2_attr.len() as u8);
        stn_body.extend_from_slice(&s2_attr);

        let mut out = Vec::new();
        out.extend_from_slice(&(stn_body.len() as u16).to_be_bytes());
        out.extend_from_slice(&stn_body);
        out
    }

    fn build_synthetic_mpls(
        version: &[u8; 4],
        items: &[(&str, u32, u32, bool)],
        marks: &[(u8, u16, u32)],
        include_stn: bool,
    ) -> Vec<u8> {
        let mut playlist_body = Vec::new();
        playlist_body.extend_from_slice(&0u16.to_be_bytes()); // reserved
        playlist_body.extend_from_slice(&(items.len() as u16).to_be_bytes());
        playlist_body.extend_from_slice(&0u16.to_be_bytes()); // subpaths

        let stn = if include_stn {
            Some(build_synthetic_stn_table())
        } else {
            None
        };

        for &(clip_id, in_ticks, out_ticks, multi_angle) in items {
            let mut item_body = Vec::new();
            let mut id_bytes = [b'0'; 5];
            for (i, b) in clip_id.as_bytes().iter().take(5).enumerate() {
                id_bytes[i] = *b;
            }
            item_body.extend_from_slice(&id_bytes);
            item_body.extend_from_slice(b"M2TS");
            item_body.push(0); // reserved
            item_body.push(if multi_angle { 0x15 } else { 0x05 });
            item_body.push(0); // stc_id
            item_body.extend_from_slice(&in_ticks.to_be_bytes());
            item_body.extend_from_slice(&out_ticks.to_be_bytes());
            item_body.extend_from_slice(&[0u8; 8]); // UO mask
            item_body.push(0); // random access
            item_body.push(0); // still mode
            item_body.extend_from_slice(&0u16.to_be_bytes()); // still time (byte 30..32)

            if multi_angle {
                item_body.push(1); // number_of_angles = 1 (no extra angle entries)
                item_body.push(0); // angle flags
            }
            if let Some(ref stn_bytes) = stn {
                item_body.extend_from_slice(stn_bytes);
            }

            playlist_body.extend_from_slice(&(item_body.len() as u16).to_be_bytes());
            playlist_body.extend_from_slice(&item_body);
        }

        let mut mark_body = Vec::new();
        mark_body.extend_from_slice(&(marks.len() as u16).to_be_bytes());
        for &(mark_type, play_item_id, timestamp) in marks {
            mark_body.push(0);
            mark_body.push(mark_type);
            mark_body.extend_from_slice(&play_item_id.to_be_bytes());
            mark_body.extend_from_slice(&timestamp.to_be_bytes());
            mark_body.extend_from_slice(&0xFFFFu16.to_be_bytes());
            mark_body.extend_from_slice(&0u32.to_be_bytes());
        }

        let playlist_start = MPLS_HEADER_SIZE as u32;
        let mark_start = playlist_start + 4 + (playlist_body.len() as u32);

        let mut buf = Vec::new();
        buf.extend_from_slice(b"MPLS");
        buf.extend_from_slice(version);
        buf.extend_from_slice(&playlist_start.to_be_bytes());
        buf.extend_from_slice(&mark_start.to_be_bytes());
        buf.extend_from_slice(&0u32.to_be_bytes());
        buf.resize(MPLS_HEADER_SIZE, 0);

        buf.extend_from_slice(&(playlist_body.len() as u32).to_be_bytes());
        buf.extend_from_slice(&playlist_body);

        buf.extend_from_slice(&(mark_body.len() as u32).to_be_bytes());
        buf.extend_from_slice(&mark_body);

        buf
    }

    fn build_synthetic_index_bdmv() -> Vec<u8> {
        let mut section = Vec::new();
        // FirstPlayback: HDMV (1), Movie (0), mobj_id = 0
        section.extend_from_slice(&[1 << 6, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
        // TopMenu: BD-J (2), Interactive (3), bdjo_name = "00000"
        let mut top = [0u8; 12];
        top[0] = 2 << 6;
        top[4] = 3 << 6;
        top[6..11].copy_from_slice(b"00000");
        section.extend_from_slice(&top);
        // 2 titles
        section.extend_from_slice(&2u16.to_be_bytes());
        // Title 1: HDMV (1), access=0, Movie (0), mobj_id = 1
        let mut t1 = [0u8; 12];
        t1[0] = 1 << 6;
        t1[6..8].copy_from_slice(&1u16.to_be_bytes());
        section.extend_from_slice(&t1);
        // Title 2: BD-J (2), access=1, Movie (2), bdjo_name = "00002"
        let mut t2 = [0u8; 12];
        t2[0] = (2 << 6) | (1 << 4);
        t2[4] = 2 << 6;
        t2[6..11].copy_from_slice(b"00002");
        section.extend_from_slice(&t2);

        let mut buf = Vec::new();
        buf.extend_from_slice(b"INDX0300");
        buf.extend_from_slice(&(MPLS_HEADER_SIZE as u32).to_be_bytes());
        buf.extend_from_slice(&0u32.to_be_bytes());
        buf.resize(MPLS_HEADER_SIZE, 0);
        buf.extend_from_slice(&(section.len() as u32).to_be_bytes());
        buf.extend_from_slice(&section);
        buf
    }

    fn build_synthetic_movie_object_bdmv() -> Vec<u8> {
        let mut section = Vec::new();
        section.extend_from_slice(&0u32.to_be_bytes()); // reserved
        section.extend_from_slice(&2u16.to_be_bytes()); // 2 MovieObjects

        // MOBJ #0: JumpObject -> MOBJ #1 (group=0, sub_group=1, imm1=1, opt=0)
        section.extend_from_slice(&[0x80, 0, 0, 1]); // resume_intention=true, 1 cmd
        let jump_op: u32 = (1 << 24) | (1 << 23);
        section.extend_from_slice(&jump_op.to_be_bytes());
        section.extend_from_slice(&1u32.to_be_bytes());
        section.extend_from_slice(&0u32.to_be_bytes());

        // MOBJ #1: PlayPL 800, PlayPL_MK 801 mark 2
        section.extend_from_slice(&[0x00, 0, 0, 2]); // 2 cmds
        let play_pl_op: u32 = (2 << 24) | (1 << 23);
        section.extend_from_slice(&play_pl_op.to_be_bytes());
        section.extend_from_slice(&800u32.to_be_bytes());
        section.extend_from_slice(&0u32.to_be_bytes());

        let play_pl_mk_op: u32 = (2 << 24) | (1 << 23) | (1 << 22) | (2 << 16);
        section.extend_from_slice(&play_pl_mk_op.to_be_bytes());
        section.extend_from_slice(&801u32.to_be_bytes());
        section.extend_from_slice(&2u32.to_be_bytes());

        let mut buf = Vec::new();
        buf.extend_from_slice(b"MOBJ0200");
        buf.extend_from_slice(&0u32.to_be_bytes());
        buf.resize(MPLS_HEADER_SIZE, 0);
        buf.extend_from_slice(&(section.len() as u32).to_be_bytes());
        buf.extend_from_slice(&section);
        buf
    }

    #[test]
    fn parses_index_movie_object_and_bdmt_xml() {
        let index = parse_index_bdmv(&build_synthetic_index_bdmv()).expect("index.bdmv");
        assert_eq!(index.version, "0300");
        assert_eq!(index.first_playback.object_type, BdmvObjectType::Hdmv);
        assert_eq!(index.first_playback.mobj_id, Some(0));
        assert_eq!(index.top_menu.object_type, BdmvObjectType::BdJ);
        assert_eq!(index.top_menu.bdjo_name.as_deref(), Some("00000"));
        assert_eq!(index.titles.len(), 2);
        assert_eq!(index.titles[0].mobj_id, Some(1));
        assert_eq!(index.titles[1].access_type, 1);

        let mobjs = parse_movie_object_bdmv(&build_synthetic_movie_object_bdmv()).expect("mobj");
        assert_eq!(mobjs.len(), 2);
        assert!(mobjs[0].resume_intention);
        assert_eq!(mobjs[0].referenced_mobj_ids, vec![1]);
        assert_eq!(mobjs[1].play_commands.len(), 2);
        assert_eq!(mobjs[1].play_commands[0].playlist_file_name(), "00800.mpls");
        assert_eq!(mobjs[1].play_commands[1].opcode, HdmvPlayOpcode::PlayPlMk);
        assert_eq!(mobjs[1].play_commands[1].target_param, Some(2));
        // JumpObject 追踪：MOBJ #0 -> MOBJ #1 -> [800, 801]
        assert_eq!(resolve_mobj_playlists(&mobjs, 0), vec![800, 801]);

        let xml = r#"<?xml version="1.0" encoding="utf-8"?>
        <disclib xmlns="urn:BDA:bdmv;disclib">
          <di:discinfo xmlns:di="urn:BDA:bdmv;discinfo">
            <di:title>
              <di:name>Dune: Part Two &amp; UHD</di:name>
              <di:numSets>2</di:numSets>
              <di:setNumber>1</di:setNumber>
            </di:title>
            <di:description>
              <di:thumbnail href="dune_large.jpg" size="640x360"/>
              <di:thumbnail href="dune_small.jpg" size="416x240"/>
            </di:description>
          </di:discinfo>
        </disclib>"#;
        let meta = parse_bdmt_xml(xml, Some("eng")).expect("bdmt");
        assert_eq!(meta.title.as_deref(), Some("Dune: Part Two & UHD"));
        assert_eq!(meta.language.as_deref(), Some("eng"));
        assert_eq!(meta.num_sets, Some(2));
        assert_eq!(meta.set_number, Some(1));
        assert_eq!(meta.thumbnails.len(), 2);
        assert_eq!(meta.thumbnails[0].href, "dune_large.jpg");
        assert_eq!(meta.thumbnails[0].width, Some(640));
        assert_eq!(meta.thumbnails[0].height, Some(360));
    }

    #[test]
    fn parses_mpls_stn_table_streams_and_chapters() {
        let in_t = 45_000 * 10;
        let out_t = in_t + 45_000 * 7200; // 120 min
        let raw = build_synthetic_mpls(
            b"0300",
            &[("00001", in_t, out_t, false)],
            &[
                (0x01, 0, in_t),
                (0x01, 0, in_t + 45_000 * 600),
                (0x02, 0, in_t + 45_000 * 900), // link point ignored
                (0x01, 0, in_t + 45_000 * 3600),
            ],
            true,
        );

        let pl = parse_mpls("00800.mpls", &raw).expect("valid mpls");
        assert_eq!(pl.version, "0300");
        assert_eq!(pl.playlist_id, Some(800));
        assert_eq!(pl.total_duration_ms, 7_200_000);
        assert_eq!(pl.ordered_m2ts_paths(), vec!["BDMV/STREAM/00001.m2ts"]);
        assert_eq!(pl.chapters.len(), 3);
        assert_eq!(pl.chapters[1].start_ms, 600_000);

        let (videos, audios, subs) = pl.primary_streams();
        assert_eq!(videos.len(), 1);
        assert_eq!(videos[0].codec, "hevc");
        assert_eq!(videos[0].resolution.as_deref(), Some("2160p"));
        assert_eq!(videos[0].frame_rate.as_deref(), Some("23.976"));
        assert_eq!(videos[0].dynamic_range.as_deref(), Some("hdr10"));

        assert_eq!(audios.len(), 2);
        assert_eq!(audios[0].codec, "truehd");
        assert_eq!(audios[0].language.as_deref(), Some("eng"));
        assert_eq!(audios[1].codec, "dts_hd_ma");
        assert_eq!(audios[1].language.as_deref(), Some("jpn"));

        assert_eq!(subs.len(), 2);
        assert_eq!(subs[0].codec, "pgs");
        assert_eq!(subs[0].language.as_deref(), Some("zho"));
        assert_eq!(subs[1].language.as_deref(), Some("eng"));
    }

    #[tokio::test]
    async fn inspects_full_bdmv_directory_and_classifies_editions_and_extras() {
        let dir = std::env::temp_dir().join(format!("fira_bdmv_disc_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let bdmv = dir.join("BDMV");
        std::fs::create_dir_all(bdmv.join("PLAYLIST")).expect("mkdir playlist");
        std::fs::create_dir_all(bdmv.join("META").join("DL")).expect("mkdir meta");

        std::fs::write(bdmv.join("index.bdmv"), build_synthetic_index_bdmv()).expect("index");
        std::fs::write(
            bdmv.join("MovieObject.bdmv"),
            build_synthetic_movie_object_bdmv(),
        )
        .expect("mobj");
        std::fs::write(
            bdmv.join("META").join("DL").join("bdmt_eng.xml"),
            r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>Solaris 4K</di:name></di:title><di:description><di:thumbnail href="cover.jpg" size="640x360"/></di:description></di:discinfo></disclib>"#,
        )
        .expect("bdmt");

        // 主正片 00800.mpls（无缝分支 3 段共 90 分钟）
        let seg_a = ("00101", 45_000 * 10, 45_000 * 1810, false);
        let seg_b = ("00102", 45_000 * 20, 45_000 * 1820, false);
        let seg_c = ("00103", 45_000 * 30, 45_000 * 1830, false);
        std::fs::write(
            bdmv.join("PLAYLIST").join("00800.mpls"),
            build_synthetic_mpls(
                b"0300",
                &[seg_a, seg_b, seg_c],
                &[(0x01, 0, seg_a.1), (0x01, 1, seg_b.1 + 45_000 * 300)],
                true,
            ),
        )
        .expect("write main");

        // 导演剪辑版 00801.mpls（80 分钟，不同片段序列 -> 归入 alternate_editions）
        std::fs::write(
            bdmv.join("PLAYLIST").join("00801.mpls"),
            build_synthetic_mpls(b"0300", &[("00104", 0, 45_000 * 4800, false)], &[], true),
        )
        .expect("write alt");

        // 幕后花絮 00200.mpls（8 分钟 -> 归入 extras）
        std::fs::write(
            bdmv.join("PLAYLIST").join("00200.mpls"),
            build_synthetic_mpls(b"0300", &[("00200", 0, 45_000 * 480, false)], &[], false),
        )
        .expect("write extra");

        // 10 秒警告片 00099.mpls -> 自动过滤
        std::fs::write(
            bdmv.join("PLAYLIST").join("00099.mpls"),
            build_synthetic_mpls(b"0300", &[("00099", 0, 45_000 * 10, false)], &[], false),
        )
        .expect("write warning");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let menu = inspect_bdmv_disc(&vfs, &VfsPath::root())
            .await
            .expect("inspect disc");

        assert_eq!(menu.disc_title.as_deref(), Some("Solaris 4K"));
        assert!(menu.has_hdmv_menu);
        assert!(menu.has_bdj_menu);
        assert_eq!(menu.thumbnails.len(), 1);
        assert_eq!(menu.title_entries.len(), 2);
        assert_eq!(menu.title_entries[0].playlist_ids, vec![800, 801]);

        let main = menu.main_feature.expect("main feature");
        assert_eq!(main.name, "00800.mpls");
        assert_eq!(main.total_duration_ms, 5_400_000);
        assert_eq!(main.chapters[1].start_ms, 2_100_000);

        assert_eq!(menu.alternate_editions.len(), 1);
        assert_eq!(menu.alternate_editions[0].name, "00801.mpls");

        assert_eq!(menu.extras.len(), 1);
        assert_eq!(menu.extras[0].name, "00200.mpls");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn detects_bluray_udf_iso_signature_and_rejects_malformed_mpls() {
        let mut iso = vec![0u8; UDF_VRS_OFFSET + UDF_SECTOR_SIZE * 4];
        iso[UDF_VRS_OFFSET + 1..UDF_VRS_OFFSET + 6].copy_from_slice(b"BEA01");
        iso[UDF_VRS_OFFSET + UDF_SECTOR_SIZE + 1..UDF_VRS_OFFSET + UDF_SECTOR_SIZE + 6]
            .copy_from_slice(b"NSR03");
        iso[UDF_VRS_OFFSET + UDF_SECTOR_SIZE * 2 + 1..UDF_VRS_OFFSET + UDF_SECTOR_SIZE * 2 + 6]
            .copy_from_slice(b"TEA01");
        assert!(detect_bluray_iso_signature(&iso));
        assert!(detect_bluray_iso_signature(&iso[UDF_VRS_OFFSET..]));

        let non_udf = vec![0u8; UDF_VRS_OFFSET + UDF_SECTOR_SIZE * 2];
        assert!(!detect_bluray_iso_signature(&non_udf));

        // 畸形与截断缓冲区容错
        assert!(parse_mpls("bad.mpls", b"short").is_err());
        assert!(parse_index_bdmv(b"short").is_err());
        assert!(parse_movie_object_bdmv(b"short").is_err());

        let mut truncated =
            build_synthetic_mpls(b"0200", &[("00001", 0, 45_000 * 600, false)], &[], true);
        truncated.truncate(48);
        assert!(parse_mpls("trunc.mpls", &truncated).is_err());
    }

    #[test]
    fn normalizes_windows_backslash_bdmv_paths_and_bdmt_thumbnail_href() {
        let p = normalize_bdmv_rel_path(r"\Movies\Disc\BDMV\STREAM\00001.m2ts").expect("path");
        assert_eq!(p.as_str(), "Movies/Disc/BDMV/STREAM/00001.m2ts");
        assert_eq!(resolve_bdmv_dir(&p).as_str(), "Movies/Disc/BDMV");
        assert!(normalize_bdmv_rel_path(r"Movies\..\secret\BDMV").is_none());

        let xml = r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>Demo</di:name></di:title><di:description><di:thumbnail href="META\DL\cover.jpg" size="640x360"/></di:description></di:discinfo></disclib>"#;
        let meta = parse_bdmt_xml(xml, Some("zho")).expect("bdmt");
        assert_eq!(meta.thumbnails[0].href, "META/DL/cover.jpg");
    }

    #[tokio::test]
    async fn bdmt_xml_decodes_numeric_entities_utf16_merges_languages_and_ranks_thumbnails() {
        // 1. Numeric XML entities + UTF-8 BOM + <title><name> precedence
        let xml = "\u{feff}<disclib><di:discinfo xmlns:di=\"urn:BDA:bdmv;discinfo\">\
            <di:extra><di:name>Wrong Name</di:name></di:extra>\
            <di:title><di:name>Schindler&#39;s List &#x2014; 4K</di:name></di:title>\
            <di:description>\
              <di:thumbnail href=\"small.jpg\" size=\"416x240\"/>\
              <di:thumbnail href=\"../escape.jpg\" size=\"9999x9999\"/>\
              <di:thumbnail href=\"LARGE_COVER.JPG\" size=\"640x360\"/>\
            </di:description></di:discinfo></disclib>";
        let parsed = parse_bdmt_xml(xml, Some("eng")).expect("parse bdmt");
        assert_eq!(
            parsed.title.as_deref(),
            Some("Schindler's List \u{2014} 4K")
        );
        assert_eq!(
            rank_bdmv_thumbnails(&parsed.thumbnails)[0].href,
            "../escape.jpg"
        );
        assert_eq!(
            rank_bdmv_thumbnails(&parsed.thumbnails)[1].href,
            "LARGE_COVER.JPG"
        );

        // 2. Generic disc title detection
        assert!(is_generic_bdmv_disc_title("BDMV"));
        assert!(is_generic_bdmv_disc_title("DISC 1"));
        assert!(is_generic_bdmv_disc_title("  Blu-Ray_Disc  "));
        assert!(!is_generic_bdmv_disc_title("The Matrix"));
        assert!(!is_generic_bdmv_disc_title("黑客帝国"));

        // 3. Multi-language merge + UTF-16 LE BOM + thumbnail resolution (ignoring traversal & picking 640x360)
        let dir = std::env::temp_dir().join(format!("fira_bdmt_enrich_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let meta_dl = dir.join("BDMV").join("META").join("DL");
        std::fs::create_dir_all(&meta_dl).expect("mkdir meta/dl");

        // zho file has generic title "DISC 1" and NO thumbnails
        std::fs::write(
            meta_dl.join("bdmt_zho.xml"),
            r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>DISC 1</di:name></di:title></di:discinfo></disclib>"#,
        )
        .expect("write zho");

        // eng file is UTF-16 LE with real title and 2 thumbnails (+ traversal entry)
        let eng_xml = r#"<disclib><di:discinfo xmlns:di="urn:BDA:bdmv;discinfo"><di:title><di:name>Blade Runner 2049</di:name></di:title><di:description><di:thumbnail href="thumb_sm.jpg" size="416x240"/><di:thumbnail href="../secret.jpg" size="1920x1080"/><di:thumbnail href="META\DL\thumb_lg.jpg" size="640x360"/></di:description></di:discinfo></disclib>"#;
        let mut utf16_bytes = vec![0xFFu8, 0xFEu8];
        for unit in eng_xml.encode_utf16() {
            utf16_bytes.extend_from_slice(&unit.to_le_bytes());
        }
        std::fs::write(meta_dl.join("bdmt_eng.xml"), utf16_bytes).expect("write eng utf16");
        std::fs::write(meta_dl.join("thumb_sm.jpg"), b"small-img").expect("write sm");
        std::fs::write(meta_dl.join("THUMB_LG.JPG"), b"large-img").expect("write lg");

        let vfs = LocalVfs::new(&dir).expect("vfs");
        let menu = inspect_bdmv_disc(&vfs, &VfsPath::root())
            .await
            .expect("inspect");
        assert_eq!(menu.disc_title.as_deref(), Some("Blade Runner 2049"));
        assert_eq!(menu.disc_language.as_deref(), Some("eng"));
        assert_eq!(menu.thumbnails.len(), 3);

        let resolved_thumb = resolve_bdmv_thumbnail_path(&vfs, &VfsPath::root(), &menu.thumbnails)
            .await
            .expect("resolved thumb");
        assert!(resolved_thumb
            .as_str()
            .to_ascii_lowercase()
            .ends_with("bdmv/meta/dl/thumb_lg.jpg"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn malformed_extreme_offsets_return_decode_error_without_overflow_panic() {
        // 1. index.bdmv with u32::MAX Indexes_start_address (would overflow `indexes_start + 30` on 32-bit)
        let mut bad_index = vec![0u8; MPLS_HEADER_SIZE + 32];
        bad_index[0..8].copy_from_slice(b"INDX0200");
        bad_index[8..12].copy_from_slice(&u32::MAX.to_be_bytes());
        let err =
            parse_index_bdmv(&bad_index).expect_err("u32::MAX indexes_start must fail cleanly");
        assert_eq!(err.code, ErrorCode::Decode);

        // 2. index.bdmv with near-MAX offset (u32::MAX - 10)
        bad_index[8..12].copy_from_slice(&(u32::MAX - 10).to_be_bytes());
        assert_eq!(
            parse_index_bdmv(&bad_index)
                .expect_err("near-MAX indexes_start")
                .code,
            ErrorCode::Decode
        );

        // 3. MPLS with u32::MAX PlayList_start_address (would overflow `start + 10` on 32-bit)
        let mut bad_mpls = vec![0u8; MPLS_HEADER_SIZE + 32];
        bad_mpls[0..8].copy_from_slice(b"MPLS0200");
        bad_mpls[8..12].copy_from_slice(&u32::MAX.to_be_bytes());
        assert_eq!(
            parse_mpls("overflow.mpls", &bad_mpls)
                .expect_err("u32::MAX playlist_start must fail cleanly")
                .code,
            ErrorCode::Decode
        );

        // 4. Direct helper boundary tests at usize::MAX (exercises checked_add even on 64-bit)
        assert_eq!(
            parse_playlist_section(&bad_mpls, usize::MAX - 2)
                .expect_err("usize::MAX - 2 playlist section")
                .code,
            ErrorCode::Decode
        );
        assert_eq!(
            parse_playlist_marks(&bad_mpls, usize::MAX - 1, &[], &[], 0)
                .expect_err("usize::MAX - 1 marks section")
                .code,
            ErrorCode::Decode
        );
        assert_eq!(
            read_u16_be(&bad_mpls, usize::MAX)
                .expect_err("usize::MAX u16")
                .code,
            ErrorCode::Decode
        );
        assert_eq!(
            read_u32_be(&bad_mpls, usize::MAX - 1)
                .expect_err("usize::MAX - 1 u32")
                .code,
            ErrorCode::Decode
        );
    }
}
