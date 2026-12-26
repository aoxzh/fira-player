// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! IPTV 直播源引擎（M3U/M3U8 扩展解析 + XMLTV EPG 节目单 + 回看模板 + 防盗链代理播放）。
//!
//! 严格合规红线：
//! - 100% Clean-room MPL-2.0 实现，绝不内置、硬编码或分发任何第三方电视频道或直播流地址；
//! - 播放列表与 EPG 仅由用户主动导入（本地 `.m3u`/`.m3u8`、粘贴文本或自定义 URL），
//!   持久化存储在 `<data_dir>/iptv/`；
//! - 携带 `User-Agent` / `Referer` / `#KODIPROP` 请求头的频道自动经本机 `127.0.0.1`
//!   [`crate::LoopbackStreamProxy`] 服务端注入请求头并改写 HLS 清单，杜绝 403 与凭据泄露。

use crate::{FiraCore, REMOTE_OP_TIMEOUT};
use fira_types::{now_ms, CoreEvent, ErrorCode, FiraError, LibraryScope, Result};
use quick_xml::events::Event;
use quick_xml::{Reader, XmlVersion};
use ring::digest::{digest, SHA256};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::RwLock;
use std::time::Duration;

/// 远端 M3U 播放列表允许下载的最大字节数（16 MiB）。
const MAX_REMOTE_M3U_BYTES: usize = 16 * 1024 * 1024;

/// 远端 XMLTV EPG 允许下载的最大原始字节数（32 MiB）。
const MAX_REMOTE_EPG_BYTES: usize = 32 * 1024 * 1024;

/// 解压 `.xml.gz` 时允许产出的最大 XML 字节数（64 MiB，防 gzip 炸弹）。
const MAX_DECOMPRESSED_EPG_BYTES: usize = 64 * 1024 * 1024;

/// M3U 文件头部元数据（`#EXTM3U` 行属性）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct IptvPlaylistMeta {
    /// 从 `url-tvg` / `x-tvg-url` 自动发现的 EPG 节目单地址列表。
    pub epg_urls: Vec<String>,
}

/// 从 M3U/M3U8 解析出的原始频道条目。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedM3uChannel {
    /// 频道显示名称。
    pub name: String,
    /// 校验后的 HTTP/HTTPS 直播流地址。
    pub stream_url: String,
    /// `#EXTINF` 时长（直播通常为 `-1`）。
    pub duration_secs: i64,
    /// `tvg-id`（用于匹配 XMLTV EPG）。
    pub tvg_id: Option<String>,
    /// `tvg-name`。
    pub tvg_name: Option<String>,
    /// `tvg-logo` 台标 URL。
    pub tvg_logo: Option<String>,
    /// `tvg-chno` 频道号。
    pub tvg_chno: Option<String>,
    /// 分组名（`group-title` 或 `#EXTGRP`）。
    pub group_title: Option<String>,
    /// 回看模式（`default` / `append` / `shift` / `flussonic` 等）。
    pub catchup: Option<String>,
    /// 回看地址模板（`catchup-source`）。
    pub catchup_source: Option<String>,
    /// 支持回看的天数（`catchup-days`）。
    pub catchup_days: Option<u32>,
    /// 自定义 `User-Agent`（来自 `#EXTVLCOPT` / `#KODIPROP` / 管道参数）。
    pub user_agent: Option<String>,
    /// 自定义 `Referer`（来自 `#EXTVLCOPT` / `#KODIPROP` / 管道参数）。
    pub referer: Option<String>,
    /// 其余扩展 HTTP 请求头（如 `Origin`、`Cookie`）。
    pub extra_headers: Vec<(String, String)>,
}

/// 完整解析后的 M3U/M3U8 播放列表。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedM3u {
    /// 文件头元数据（含 EPG URL 列表）。
    pub meta: IptvPlaylistMeta,
    /// 解析出的有效频道列表。
    pub channels: Vec<ParsedM3uChannel>,
}

/// XMLTV `<channel>` 元数据。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct EpgChannelInfo {
    /// 频道 XMLTV `id`。
    pub id: String,
    /// 频道显示名列表（`<display-name>`）。
    pub display_names: Vec<String>,
    /// 频道台标 URL（`<icon src="...">`）。
    pub icon_url: Option<String>,
}

/// XMLTV 单条电视节目信息。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EpgProgram {
    /// 对应 XMLTV 频道 `id`。
    pub channel_id: String,
    /// 节目开始时间（Unix 秒）。
    pub start_epoch_secs: i64,
    /// 节目结束时间（Unix 秒）。
    pub stop_epoch_secs: i64,
    /// 节目标题。
    pub title: String,
    /// 节目简介（可选）。
    pub description: Option<String>,
    /// 节目分类标签列表。
    pub categories: Vec<String>,
}

/// 已索引的 XMLTV EPG 节目单（支持 O(log N) 当前/下档查询与时间窗查询）。
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct EpgSchedule {
    /// 按频道 `id` 索引的频道元数据。
    pub channels: HashMap<String, EpgChannelInfo>,
    /// 按频道 `id` 分组且按 `start_epoch_secs` 升序排列的节目列表。
    pub programs_by_channel: HashMap<String, Vec<EpgProgram>>,
    /// 最近更新时间（Unix 毫秒）。
    pub updated_at_ms: i64,
}

impl EpgSchedule {
    /// 解析标准 XMLTV UTF-8 XML 字符串。
    pub fn parse_xmltv(xml: &str) -> Result<Self> {
        let stripped = xml.strip_prefix('\u{FEFF}').unwrap_or(xml);
        let mut reader = Reader::from_str(stripped);
        reader.config_mut().trim_text(false);

        let mut channels: HashMap<String, EpgChannelInfo> = HashMap::new();
        let mut programs_by_channel: HashMap<String, Vec<EpgProgram>> = HashMap::new();

        let mut cur_channel: Option<EpgChannelInfo> = None;
        let mut cur_prog: Option<EpgProgram> = None;
        let mut active_tag: Option<XmltvTextTag> = None;
        let mut text_buf = String::new();
        let mut buf = Vec::new();

        loop {
            match reader.read_event_into(&mut buf) {
                Ok(Event::Start(ref e)) => {
                    let local = e.local_name();
                    let name = local.as_ref();
                    match name {
                        "channel" => {
                            let id = attr_value(e, "id").unwrap_or_default();
                            if !id.is_empty() {
                                cur_channel = Some(EpgChannelInfo {
                                    id,
                                    display_names: Vec::new(),
                                    icon_url: None,
                                });
                            }
                        }
                        "display-name" if cur_channel.is_some() => {
                            active_tag = Some(XmltvTextTag::DisplayName);
                            text_buf.clear();
                        }
                        "icon" => {
                            if let Some(ch) = cur_channel.as_mut() {
                                if ch.icon_url.is_none() {
                                    ch.icon_url = attr_value(e, "src").filter(|u| is_http_url(u));
                                }
                            }
                        }
                        "programme" => {
                            let ch_id = attr_value(e, "channel").unwrap_or_default();
                            let start = attr_value(e, "start")
                                .as_deref()
                                .and_then(parse_xmltv_timestamp);
                            let stop = attr_value(e, "stop")
                                .as_deref()
                                .and_then(parse_xmltv_timestamp);
                            if let (false, Some(s), Some(t)) = (ch_id.is_empty(), start, stop) {
                                if t > s {
                                    cur_prog = Some(EpgProgram {
                                        channel_id: ch_id,
                                        start_epoch_secs: s,
                                        stop_epoch_secs: t,
                                        title: String::new(),
                                        description: None,
                                        categories: Vec::new(),
                                    });
                                }
                            }
                        }
                        "title" if cur_prog.is_some() => {
                            active_tag = Some(XmltvTextTag::Title);
                            text_buf.clear();
                        }
                        "desc" if cur_prog.is_some() => {
                            active_tag = Some(XmltvTextTag::Desc);
                            text_buf.clear();
                        }
                        "category" if cur_prog.is_some() => {
                            active_tag = Some(XmltvTextTag::Category);
                            text_buf.clear();
                        }
                        _ => {}
                    }
                }
                Ok(Event::Empty(ref e)) => {
                    let local = e.local_name();
                    let name = local.as_ref();
                    if name == "icon" {
                        if let Some(ch) = cur_channel.as_mut() {
                            if ch.icon_url.is_none() {
                                ch.icon_url = attr_value(e, "src").filter(|u| is_http_url(u));
                            }
                        }
                    }
                }
                Ok(Event::Text(ref e)) => {
                    if active_tag.is_some() {
                        text_buf.push_str(e.as_ref());
                    }
                }
                Ok(Event::GeneralRef(ref e)) => {
                    if active_tag.is_some() {
                        if let Some(ch) = decode_xml_general_ref(e.as_ref()) {
                            text_buf.push(ch);
                        }
                    }
                }
                Ok(Event::CData(ref e)) => {
                    if active_tag.is_some() {
                        text_buf.push_str(e.as_ref());
                    }
                }
                Ok(Event::End(ref e)) => {
                    let local = e.local_name();
                    let name = local.as_ref();
                    match name {
                        "display-name" if active_tag == Some(XmltvTextTag::DisplayName) => {
                            let val = text_buf.trim();
                            if !val.is_empty() {
                                if let Some(ch) = cur_channel.as_mut() {
                                    if !ch.display_names.iter().any(|d| d == val) {
                                        ch.display_names.push(val.to_string());
                                    }
                                }
                            }
                            active_tag = None;
                            text_buf.clear();
                        }
                        "title" if active_tag == Some(XmltvTextTag::Title) => {
                            let val = text_buf.trim();
                            if !val.is_empty() {
                                if let Some(p) = cur_prog.as_mut() {
                                    if p.title.is_empty() {
                                        p.title = val.to_string();
                                    }
                                }
                            }
                            active_tag = None;
                            text_buf.clear();
                        }
                        "desc" if active_tag == Some(XmltvTextTag::Desc) => {
                            let val = text_buf.trim();
                            if !val.is_empty() {
                                if let Some(p) = cur_prog.as_mut() {
                                    if p.description.is_none() {
                                        p.description = Some(val.to_string());
                                    }
                                }
                            }
                            active_tag = None;
                            text_buf.clear();
                        }
                        "category" if active_tag == Some(XmltvTextTag::Category) => {
                            let val = text_buf.trim();
                            if !val.is_empty() {
                                if let Some(p) = cur_prog.as_mut() {
                                    if !p.categories.iter().any(|c| c == val) {
                                        p.categories.push(val.to_string());
                                    }
                                }
                            }
                            active_tag = None;
                            text_buf.clear();
                        }
                        "channel" => {
                            if let Some(ch) = cur_channel.take() {
                                channels.insert(ch.id.clone(), ch);
                            }
                            active_tag = None;
                        }
                        "programme" => {
                            if let Some(p) = cur_prog.take() {
                                if !p.title.is_empty() {
                                    programs_by_channel
                                        .entry(p.channel_id.clone())
                                        .or_default()
                                        .push(p);
                                }
                            }
                            active_tag = None;
                        }
                        _ => {}
                    }
                }
                Ok(Event::Eof) => break,
                Err(err) => {
                    return Err(FiraError::new(
                        ErrorCode::Decode,
                        format!(
                            "XMLTV parse error at position {}: {err}",
                            reader.error_position()
                        ),
                    ));
                }
                _ => {}
            }
            buf.clear();
        }

        for list in programs_by_channel.values_mut() {
            list.sort_by_key(|p| (p.start_epoch_secs, p.stop_epoch_secs));
        }

        Ok(Self {
            channels,
            programs_by_channel,
            updated_at_ms: now_ms(),
        })
    }

    /// 解析原始 XMLTV 字节流（自动识别并安全解压 `.xml.gz` Gzip 负载，带 64 MiB 解压上限）。
    pub fn parse_xmltv_bytes(bytes: &[u8]) -> Result<Self> {
        if bytes.starts_with(&[0x1F, 0x8B]) {
            let decompressed = gunzip_bounded(bytes, MAX_DECOMPRESSED_EPG_BYTES)?;
            let xml = String::from_utf8_lossy(&decompressed);
            Self::parse_xmltv(&xml)
        } else {
            let xml = String::from_utf8_lossy(bytes);
            Self::parse_xmltv(&xml)
        }
    }

    /// 统计总节目条数。
    pub fn total_programs(&self) -> usize {
        self.programs_by_channel.values().map(Vec::len).sum()
    }

    /// 根据频道 ID（支持忽略大小写与 `<display-name>` 匹配）定位节目列表。
    fn resolve_channel_key(&self, channel_key: &str) -> Option<&str> {
        let trimmed = channel_key.trim();
        if trimmed.is_empty() {
            return None;
        }
        if self.programs_by_channel.contains_key(trimmed) {
            return self
                .programs_by_channel
                .get_key_value(trimmed)
                .map(|(k, _)| k.as_str());
        }
        // 大小写不敏感匹配频道 ID
        if let Some((k, _)) = self
            .programs_by_channel
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(trimmed))
        {
            return Some(k.as_str());
        }
        // 回落匹配 `<display-name>`
        for ch in self.channels.values() {
            if ch
                .display_names
                .iter()
                .any(|dn| dn.eq_ignore_ascii_case(trimmed))
                && self.programs_by_channel.contains_key(&ch.id)
            {
                return Some(ch.id.as_str());
            }
        }
        None
    }

    /// O(log N) 查询指定频道在 `now_epoch_secs` 时刻正在播出的节目（`now`）与下一档节目（`next`）。
    pub fn now_and_next(
        &self,
        channel_id: &str,
        now_epoch_secs: i64,
    ) -> (Option<EpgProgram>, Option<EpgProgram>) {
        let Some(key) = self.resolve_channel_key(channel_id) else {
            return (None, None);
        };
        let Some(progs) = self.programs_by_channel.get(key) else {
            return (None, None);
        };
        if progs.is_empty() {
            return (None, None);
        }

        // 第一个 start > now 的下标
        let idx = progs.partition_point(|p| p.start_epoch_secs <= now_epoch_secs);
        let current = if idx > 0 {
            let cand = &progs[idx - 1];
            if cand.start_epoch_secs <= now_epoch_secs && now_epoch_secs < cand.stop_epoch_secs {
                Some(cand.clone())
            } else {
                None
            }
        } else {
            None
        };

        let next = progs.get(idx).cloned();
        (current, next)
    }

    /// 查询与 `[window_start, window_end)` 时间窗口有交集的全部节目（按开始时间升序）。
    pub fn programs_in_window(
        &self,
        channel_id: &str,
        window_start: i64,
        window_end: i64,
    ) -> Vec<EpgProgram> {
        if window_end <= window_start {
            return Vec::new();
        }
        let Some(key) = self.resolve_channel_key(channel_id) else {
            return Vec::new();
        };
        let Some(progs) = self.programs_by_channel.get(key) else {
            return Vec::new();
        };
        progs
            .iter()
            .filter(|p| p.stop_epoch_secs > window_start && p.start_epoch_secs < window_end)
            .cloned()
            .collect()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum XmltvTextTag {
    DisplayName,
    Title,
    Desc,
    Category,
}

/// 持久化保存的 IPTV 播放列表摘要。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IptvPlaylistRecord {
    /// 播放列表唯一 ID。
    pub id: String,
    /// 用户命名的播放列表显示名。
    pub name: String,
    /// 可选来源 URL（仅在 URL 导入时记录）。
    #[serde(default)]
    pub source_url: Option<String>,
    /// 关联的 XMLTV EPG 地址列表（来自 `#EXTM3U` 或用户显式传入）。
    #[serde(default)]
    pub epg_urls: Vec<String>,
    /// 播放列表包含的有效频道总数。
    pub channel_count: usize,
    /// 最近导入/刷新时间（Unix 毫秒）。
    pub updated_at: i64,
}

/// 持久化保存的单个 IPTV 频道条目。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IptvChannel {
    /// 确定性频道 ID。
    pub id: String,
    /// 所属播放列表 ID。
    pub playlist_id: String,
    /// 频道显示名称。
    pub name: String,
    /// 直播流地址（HTTP/HTTPS）。
    pub stream_url: String,
    /// `tvg-id`。
    pub tvg_id: Option<String>,
    /// `tvg-name`。
    pub tvg_name: Option<String>,
    /// 台标 URL。
    pub tvg_logo: Option<String>,
    /// 频道号。
    pub tvg_chno: Option<String>,
    /// 频道分组名。
    pub group_title: Option<String>,
    /// 回看模式。
    pub catchup: Option<String>,
    /// 回看 URL 模板。
    pub catchup_source: Option<String>,
    /// 回看天数。
    pub catchup_days: Option<u32>,
    /// 自定义 `User-Agent`。
    pub user_agent: Option<String>,
    /// 自定义 `Referer`。
    pub referer: Option<String>,
    /// 额外 HTTP 请求头。
    #[serde(default)]
    pub extra_headers: Vec<(String, String)>,
    /// 是否被用户收藏（查询时动态填充）。
    #[serde(default)]
    pub is_favorite: bool,
}

impl IptvChannel {
    /// 汇总该频道需要携带的全部自定义 HTTP 请求头。
    pub fn request_headers(&self) -> Vec<(String, String)> {
        let mut headers = Vec::new();
        if let Some(ref ua) = self.user_agent {
            if !ua.trim().is_empty() {
                headers.push(("User-Agent".to_string(), ua.trim().to_string()));
            }
        }
        if let Some(ref referer) = self.referer {
            if !referer.trim().is_empty() {
                headers.push(("Referer".to_string(), referer.trim().to_string()));
            }
        }
        for (k, v) in &self.extra_headers {
            if !k.trim().is_empty() && !v.trim().is_empty() {
                headers.push((k.trim().to_string(), v.trim().to_string()));
            }
        }
        headers
    }
}

/// IPTV 频道播放解析结果。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IptvPlaybackTarget {
    /// 频道 ID。
    pub channel_id: String,
    /// 频道名称。
    pub channel_name: String,
    /// 最终交给播放器打开的 URL（需请求头时为 `127.0.0.1` 回环代理 URL，否则为直链）。
    pub uri: String,
    /// 是否经本机回环代理转发并注入请求头。
    pub via_proxy: bool,
    /// 该频道关联的自定义 HTTP 请求头列表。
    pub headers: Vec<(String, String)>,
}

/// 频道当前正在播出与下一档 EPG 节目信息。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct IptvNowNext {
    /// 频道 ID。
    pub channel_id: String,
    /// 实际命中的 XMLTV EPG 频道标识（未命中为 `None`）。
    pub epg_channel_id: Option<String>,
    /// 当前正在播出的节目。
    pub now: Option<EpgProgram>,
    /// 下一档即将播出的节目。
    pub next: Option<EpgProgram>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct StoredPlaylistFile {
    record: IptvPlaylistRecord,
    channels: Vec<IptvChannel>,
}

#[derive(Default)]
struct IptvState {
    playlists: BTreeMap<String, StoredPlaylistFile>,
    favorites: HashSet<String>,
    epg: EpgSchedule,
}

#[derive(Default)]
pub(crate) struct IptvHub {
    state: RwLock<IptvState>,
}

impl IptvHub {
    pub(crate) fn load_from_dir(dir: &Path) -> Self {
        let mut state = IptvState::default();
        if let Ok(raw) = std::fs::read_to_string(dir.join("favorites.json")) {
            if let Ok(favs) = serde_json::from_str::<HashSet<String>>(&raw) {
                state.favorites = favs;
            }
        }
        if let Ok(raw) = std::fs::read_to_string(dir.join("epg_cache.json")) {
            if let Ok(epg) = serde_json::from_str::<EpgSchedule>(&raw) {
                state.epg = epg;
            }
        }
        let pl_dir = dir.join("playlists");
        if let Ok(entries) = std::fs::read_dir(pl_dir) {
            for entry in entries.flatten() {
                let p = entry.path();
                if !p.is_file()
                    || p.extension()
                        .and_then(|s| s.to_str())
                        .is_none_or(|e| !e.eq_ignore_ascii_case("json"))
                {
                    continue;
                }
                if let Ok(raw) = std::fs::read_to_string(&p) {
                    if let Ok(stored) = serde_json::from_str::<StoredPlaylistFile>(&raw) {
                        state.playlists.insert(stored.record.id.clone(), stored);
                    }
                }
            }
        }
        Self {
            state: RwLock::new(state),
        }
    }

    pub(crate) fn clear_all(&self) {
        if let Ok(mut guard) = self.state.write() {
            *guard = IptvState::default();
        }
    }
}

/// 解析扩展 M3U / M3U8 直播播放列表（支持 `#EXTM3U`、`#EXTINF`、`#EXTGRP`、`#EXTVLCOPT`、`#KODIPROP` 与管道头）。
pub fn parse_m3u(content: &str) -> ParsedM3u {
    let cleaned = content.strip_prefix('\u{FEFF}').unwrap_or(content);
    let mut meta = IptvPlaylistMeta::default();
    let mut channels = Vec::new();

    let mut pending: Option<PendingChannel> = None;

    for raw_line in cleaned.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }

        if let Some(rest) = strip_ascii_prefix(line, "#EXTM3U") {
            let attrs = parse_m3u_attrs(rest);
            for key in ["url-tvg", "x-tvg-url", "tvg-url"] {
                if let Some(val) = attrs.get(key) {
                    for candidate in val.split(',') {
                        let u = candidate.trim();
                        if is_http_url(u) && !meta.epg_urls.iter().any(|e| e == u) {
                            meta.epg_urls.push(u.to_string());
                        }
                    }
                }
            }
            continue;
        }

        if let Some(rest) = strip_ascii_prefix(line, "#EXTINF:") {
            let mut ch = pending.take().unwrap_or_default();
            parse_extinf_line(rest, &mut ch);
            pending = Some(ch);
            continue;
        }

        if let Some(rest) = strip_ascii_prefix(line, "#EXTGRP:") {
            let grp = rest.trim();
            if !grp.is_empty() {
                let ch = pending.get_or_insert_with(PendingChannel::default);
                if ch.group_title.is_none() {
                    ch.group_title = Some(grp.to_string());
                }
            }
            continue;
        }

        if let Some(rest) = strip_ascii_prefix(line, "#EXTVLCOPT:") {
            let ch = pending.get_or_insert_with(PendingChannel::default);
            apply_vlcopt_directive(rest, ch);
            continue;
        }

        if let Some(rest) = strip_ascii_prefix(line, "#KODIPROP:") {
            let ch = pending.get_or_insert_with(PendingChannel::default);
            apply_kodiprop_directive(rest, ch);
            continue;
        }

        if line.starts_with('#') {
            continue;
        }

        // 频道流地址行（支持 Kodi/VLC 风格的 `url|User-Agent=...&Referer=...` 管道头）
        let mut ch = pending.take().unwrap_or_default();
        let (url_part, pipe_headers) = match line.split_once('|') {
            Some((u, h)) => (u.trim(), Some(h.trim())),
            None => (line, None),
        };
        if !is_http_url(url_part) {
            continue;
        }
        if let Some(h) = pipe_headers {
            apply_query_style_headers(h, &mut ch);
        }

        let name = ch
            .name
            .filter(|n| !n.trim().is_empty())
            .or_else(|| ch.tvg_name.clone())
            .or_else(|| ch.tvg_id.clone())
            .unwrap_or_else(|| fallback_channel_name(url_part));

        channels.push(ParsedM3uChannel {
            name,
            stream_url: url_part.to_string(),
            duration_secs: ch.duration_secs,
            tvg_id: ch.tvg_id,
            tvg_name: ch.tvg_name,
            tvg_logo: ch.tvg_logo,
            tvg_chno: ch.tvg_chno,
            group_title: ch.group_title,
            catchup: ch.catchup,
            catchup_source: ch.catchup_source,
            catchup_days: ch.catchup_days,
            user_agent: ch.user_agent,
            referer: ch.referer,
            extra_headers: ch.extra_headers,
        });
    }

    ParsedM3u { meta, channels }
}

/// 根据频道的 `catchup` 与 `catchup-source` 模板构造时移/回看流地址。
pub fn build_catchup_url(
    channel: &IptvChannel,
    start_epoch_secs: i64,
    end_epoch_secs: i64,
) -> Option<String> {
    if end_epoch_secs <= start_epoch_secs {
        return None;
    }
    let mode = channel.catchup.as_deref()?.trim().to_ascii_lowercase();
    let template = channel.catchup_source.as_deref()?.trim();
    if template.is_empty() {
        return None;
    }
    let duration = end_epoch_secs.saturating_sub(start_epoch_secs);
    let expanded = template
        .replace("${start}", &start_epoch_secs.to_string())
        .replace("{start}", &start_epoch_secs.to_string())
        .replace("${utc}", &start_epoch_secs.to_string())
        .replace("{utc}", &start_epoch_secs.to_string())
        .replace("${end}", &end_epoch_secs.to_string())
        .replace("{end}", &end_epoch_secs.to_string())
        .replace("${utcend}", &end_epoch_secs.to_string())
        .replace("{utcend}", &end_epoch_secs.to_string())
        .replace("${duration}", &duration.to_string())
        .replace("{duration}", &duration.to_string());

    let url = match mode.as_str() {
        "append" => format!("{}{}", channel.stream_url, expanded),
        "shift" => {
            let sep = if channel.stream_url.contains('?') {
                '&'
            } else {
                '?'
            };
            format!(
                "{}{sep}utc={start_epoch_secs}&lutc={end_epoch_secs}",
                channel.stream_url
            )
        }
        _ => expanded,
    };
    is_http_url(&url).then_some(url)
}

/// 解析标准 XMLTV 时间戳（如 `20261223193000 +0800`、`20261223113000 +0000` 或 `20261223113000`）为 Unix 秒。
pub fn parse_xmltv_timestamp(raw: &str) -> Option<i64> {
    let trimmed = raw.trim();
    if trimmed.len() < 12 {
        return None;
    }
    let mut parts = trimmed.split_whitespace();
    let dt = parts.next()?;
    let tz = parts.next();

    if dt.len() < 12 || !dt.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let year: i64 = dt[0..4].parse().ok()?;
    let month: i64 = dt[4..6].parse().ok()?;
    let day: i64 = dt[6..8].parse().ok()?;
    let hour: i64 = dt[8..10].parse().ok()?;
    let minute: i64 = dt[10..12].parse().ok()?;
    let second: i64 = if dt.len() >= 14 {
        dt[12..14].parse().ok()?
    } else {
        0
    };

    if !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || !(0..=23).contains(&hour)
        || !(0..=59).contains(&minute)
        || !(0..=60).contains(&second)
    {
        return None;
    }

    let days = days_from_civil(year, month, day);
    let local_secs = days
        .checked_mul(86_400)?
        .checked_add(hour * 3_600 + minute * 60 + second)?;

    let offset_secs = match tz {
        None => 0,
        Some(z) if z.eq_ignore_ascii_case("Z") || z.eq_ignore_ascii_case("UTC") => 0,
        Some(off) => {
            let sign: i64 = if off.starts_with('-') {
                -1
            } else if off.starts_with('+') {
                1
            } else {
                return None;
            };
            let digits = &off[1..];
            if digits.len() != 4 || !digits.chars().all(|c| c.is_ascii_digit()) {
                return None;
            }
            let oh: i64 = digits[0..2].parse().ok()?;
            let om: i64 = digits[2..4].parse().ok()?;
            sign * (oh * 3_600 + om * 60)
        }
    };

    Some(local_secs - offset_secs)
}

impl FiraCore {
    /// IPTV 持久化存储根目录（`<data_dir>/iptv`）。
    pub fn iptv_dir(&self) -> PathBuf {
        self.data_dir.join("iptv")
    }

    /// 从 M3U/M3U8 文本导入直播源播放列表并原子持久化。
    pub fn iptv_import_m3u_text(
        &self,
        name: &str,
        content: &str,
        epg_url: Option<&str>,
    ) -> Result<IptvPlaylistRecord> {
        self.iptv_import_m3u_inner(name, content, None, epg_url)
    }

    /// 从用户主动提供的 HTTP/HTTPS URL 下载并导入 M3U/M3U8 直播源播放列表（16 MiB 上限）。
    pub async fn iptv_import_m3u_url(&self, name: &str, url: &str) -> Result<IptvPlaylistRecord> {
        let trimmed = url.trim();
        if !is_http_url(trimmed) {
            return Err(FiraError::invalid(
                "IPTV playlist URL must use http or https scheme",
            ));
        }
        let client = reqwest::Client::builder()
            .user_agent(fira_enrich::BANGUMI_USER_AGENT)
            .connect_timeout(Duration::from_secs(8))
            .timeout(REMOTE_OP_TIMEOUT)
            .build()
            .map_err(|e| FiraError::internal(format!("build IPTV HTTP client: {e}")))?;

        let resp = client.get(trimmed).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("fetch M3U failed: {}", e.without_url()),
            )
        })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("fetch M3U returned HTTP {}", resp.status().as_u16()),
            ));
        }
        if let Some(len) = resp.content_length() {
            if len as usize > MAX_REMOTE_M3U_BYTES {
                return Err(FiraError::invalid("remote M3U exceeds 16 MiB limit"));
            }
        }
        let bytes = resp.bytes().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("read M3U body failed: {}", e.without_url()),
            )
        })?;
        if bytes.len() > MAX_REMOTE_M3U_BYTES {
            return Err(FiraError::invalid("remote M3U exceeds 16 MiB limit"));
        }
        let text = String::from_utf8_lossy(&bytes);
        self.iptv_import_m3u_inner(name, &text, Some(trimmed.to_string()), None)
    }

    fn iptv_import_m3u_inner(
        &self,
        name: &str,
        content: &str,
        source_url: Option<String>,
        explicit_epg_url: Option<&str>,
    ) -> Result<IptvPlaylistRecord> {
        let display_name = name.trim();
        if display_name.is_empty() {
            return Err(FiraError::invalid("IPTV playlist name cannot be empty"));
        }

        let parsed = parse_m3u(content);
        if parsed.channels.is_empty() {
            return Err(FiraError::invalid(
                "no valid HTTP/HTTPS IPTV channels found in M3U content",
            ));
        }

        let playlist_id = make_playlist_id(display_name, source_url.as_deref());
        let mut epg_urls = parsed.meta.epg_urls;
        if let Some(u) = explicit_epg_url.map(str::trim).filter(|u| is_http_url(u)) {
            if !epg_urls.iter().any(|e| e == u) {
                epg_urls.insert(0, u.to_string());
            }
        }

        let channels: Vec<IptvChannel> = parsed
            .channels
            .into_iter()
            .enumerate()
            .map(|(idx, c)| {
                let id = make_channel_id(&playlist_id, &c.stream_url, &c.name, idx);
                IptvChannel {
                    id,
                    playlist_id: playlist_id.clone(),
                    name: c.name,
                    stream_url: c.stream_url,
                    tvg_id: c.tvg_id,
                    tvg_name: c.tvg_name,
                    tvg_logo: c.tvg_logo,
                    tvg_chno: c.tvg_chno,
                    group_title: c.group_title,
                    catchup: c.catchup,
                    catchup_source: c.catchup_source,
                    catchup_days: c.catchup_days,
                    user_agent: c.user_agent,
                    referer: c.referer,
                    extra_headers: c.extra_headers,
                    is_favorite: false,
                }
            })
            .collect();

        let record = IptvPlaylistRecord {
            id: playlist_id.clone(),
            name: display_name.to_string(),
            source_url,
            epg_urls,
            channel_count: channels.len(),
            updated_at: now_ms(),
        };

        let stored = StoredPlaylistFile {
            record: record.clone(),
            channels,
        };
        let pl_dir = self.iptv_dir().join("playlists");
        std::fs::create_dir_all(&pl_dir)?;
        write_json_atomic(&pl_dir.join(format!("{playlist_id}.json")), &stored)?;

        if let Ok(mut guard) = self.iptv_hub().state.write() {
            guard.playlists.insert(playlist_id, stored);
        }
        let _ = self.events.send(CoreEvent::LibraryChanged {
            scope: LibraryScope::Sources,
        });
        Ok(record)
    }

    /// 列出全部已导入的 IPTV 播放列表（按名称升序）。
    pub fn iptv_list_playlists(&self) -> Vec<IptvPlaylistRecord> {
        let mut out: Vec<IptvPlaylistRecord> = self
            .iptv_hub()
            .state
            .read()
            .map(|s| s.playlists.values().map(|p| p.record.clone()).collect())
            .unwrap_or_default();
        out.sort_by_key(|p| p.name.to_lowercase());
        out
    }

    /// 删除指定 IPTV 播放列表及其本地持久化文件。
    pub fn iptv_delete_playlist(&self, playlist_id: &str) -> Result<bool> {
        let removed = self
            .iptv_hub()
            .state
            .write()
            .ok()
            .and_then(|mut s| s.playlists.remove(playlist_id))
            .is_some();
        let safe_id = sanitize_id(playlist_id);
        let path = self
            .iptv_dir()
            .join("playlists")
            .join(format!("{safe_id}.json"));
        if path.exists() {
            let _ = std::fs::remove_file(path);
        }
        if removed {
            let _ = self.events.send(CoreEvent::LibraryChanged {
                scope: LibraryScope::Sources,
            });
        }
        Ok(removed)
    }

    /// 按播放列表、分组、关键词与收藏状态筛选列出 IPTV 频道。
    pub fn iptv_list_channels(
        &self,
        playlist_id: Option<&str>,
        group: Option<&str>,
        query: Option<&str>,
        favorites_only: bool,
    ) -> Vec<IptvChannel> {
        let Ok(guard) = self.iptv_hub().state.read() else {
            return Vec::new();
        };
        let norm_group = group
            .map(|g| g.trim().to_ascii_lowercase())
            .filter(|g| !g.is_empty());
        let norm_query = query
            .map(|q| q.trim().to_lowercase())
            .filter(|q| !q.is_empty());

        let mut out = Vec::new();
        for (pid, stored) in &guard.playlists {
            if let Some(filter_pid) = playlist_id {
                if pid != filter_pid {
                    continue;
                }
            }
            for ch in &stored.channels {
                let is_fav = guard.favorites.contains(&ch.id);
                if favorites_only && !is_fav {
                    continue;
                }
                if let Some(ref g) = norm_group {
                    let ch_grp = ch
                        .group_title
                        .as_deref()
                        .unwrap_or("")
                        .trim()
                        .to_ascii_lowercase();
                    if ch_grp != *g {
                        continue;
                    }
                }
                if let Some(ref q) = norm_query {
                    let matches_name = ch.name.to_lowercase().contains(q);
                    let matches_tvg = ch
                        .tvg_name
                        .as_deref()
                        .is_some_and(|n| n.to_lowercase().contains(q));
                    let matches_grp = ch
                        .group_title
                        .as_deref()
                        .is_some_and(|g| g.to_lowercase().contains(q));
                    if !(matches_name || matches_tvg || matches_grp) {
                        continue;
                    }
                }
                let mut cloned = ch.clone();
                cloned.is_favorite = is_fav;
                out.push(cloned);
            }
        }
        out
    }

    /// 列出已导入播放列表中的所有频道分组名（去重排序）。
    pub fn iptv_list_groups(&self, playlist_id: Option<&str>) -> Vec<String> {
        let Ok(guard) = self.iptv_hub().state.read() else {
            return Vec::new();
        };
        let mut groups = BTreeSet::new();
        for (pid, stored) in &guard.playlists {
            if let Some(filter_pid) = playlist_id {
                if pid != filter_pid {
                    continue;
                }
            }
            for ch in &stored.channels {
                if let Some(g) = ch
                    .group_title
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                {
                    groups.insert(g.to_string());
                }
            }
        }
        groups.into_iter().collect()
    }

    /// 切换指定频道的收藏状态并持久化，返回切换后的收藏状态（`true` = 已收藏）。
    pub fn iptv_toggle_favorite(&self, channel_id: &str) -> Result<bool> {
        let (is_fav, snapshot) = {
            let mut guard = self
                .iptv_hub()
                .state
                .write()
                .map_err(|_| FiraError::internal("iptv lock poisoned"))?;
            let exists = guard
                .playlists
                .values()
                .any(|p| p.channels.iter().any(|c| c.id == channel_id));
            if !exists {
                return Err(FiraError::not_found(format!(
                    "IPTV channel not found: {channel_id}"
                )));
            }
            let now_fav = if guard.favorites.contains(channel_id) {
                guard.favorites.remove(channel_id);
                false
            } else {
                guard.favorites.insert(channel_id.to_string());
                true
            };
            (now_fav, guard.favorites.clone())
        };

        let dir = self.iptv_dir();
        std::fs::create_dir_all(&dir)?;
        write_json_atomic(&dir.join("favorites.json"), &snapshot)?;
        Ok(is_fav)
    }

    /// 直接加载 XMLTV EPG 字符串并缓存到本地 `<data_dir>/iptv/epg_cache.json`，返回解析到的节目总数。
    pub fn iptv_load_epg_xml(&self, xml: &str) -> Result<usize> {
        let schedule = EpgSchedule::parse_xmltv(xml)?;
        self.store_epg_schedule(schedule)
    }

    /// 加载 XMLTV 原始字节流（支持 `.xml` 与 `.xml.gz`）并缓存，返回解析到的节目总数。
    pub fn iptv_load_epg_bytes(&self, bytes: &[u8]) -> Result<usize> {
        let schedule = EpgSchedule::parse_xmltv_bytes(bytes)?;
        self.store_epg_schedule(schedule)
    }

    /// 从用户提供的 HTTP/HTTPS URL 拉取 XMLTV EPG（支持 `.xml` / `.xml.gz` / HTTP gzip）并更新本地缓存。
    pub async fn iptv_refresh_epg(&self, epg_url: &str) -> Result<usize> {
        let trimmed = epg_url.trim();
        if !is_http_url(trimmed) {
            return Err(FiraError::invalid("EPG URL must use http or https scheme"));
        }
        let client = reqwest::Client::builder()
            .user_agent(fira_enrich::BANGUMI_USER_AGENT)
            .connect_timeout(Duration::from_secs(8))
            .timeout(Duration::from_secs(30))
            .build()
            .map_err(|e| FiraError::internal(format!("build EPG HTTP client: {e}")))?;

        let resp = client.get(trimmed).send().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("fetch EPG failed: {}", e.without_url()),
            )
        })?;
        if !resp.status().is_success() {
            return Err(FiraError::new(
                ErrorCode::Network,
                format!("fetch EPG returned HTTP {}", resp.status().as_u16()),
            ));
        }
        if let Some(len) = resp.content_length() {
            if len as usize > MAX_REMOTE_EPG_BYTES {
                return Err(FiraError::invalid("remote EPG exceeds 32 MiB limit"));
            }
        }
        let bytes = resp.bytes().await.map_err(|e| {
            FiraError::new(
                ErrorCode::Network,
                format!("read EPG body failed: {}", e.without_url()),
            )
        })?;
        if bytes.len() > MAX_REMOTE_EPG_BYTES {
            return Err(FiraError::invalid("remote EPG exceeds 32 MiB limit"));
        }
        self.iptv_load_epg_bytes(&bytes)
    }

    fn store_epg_schedule(&self, schedule: EpgSchedule) -> Result<usize> {
        let count = schedule.total_programs();
        let dir = self.iptv_dir();
        std::fs::create_dir_all(&dir)?;
        write_json_atomic(&dir.join("epg_cache.json"), &schedule)?;
        if let Ok(mut guard) = self.iptv_hub().state.write() {
            guard.epg = schedule;
        }
        Ok(count)
    }

    /// 查询指定频道在 `now_epoch_secs` 时的当前播出与下一档节目（自动按 `tvg_id` -> `tvg_name` -> `name` -> 原始 ID 匹配）。
    pub fn iptv_get_now_next(&self, channel_id: &str, now_epoch_secs: i64) -> IptvNowNext {
        let Ok(guard) = self.iptv_hub().state.read() else {
            return IptvNowNext {
                channel_id: channel_id.to_string(),
                epg_channel_id: None,
                now: None,
                next: None,
            };
        };

        let candidates = epg_lookup_keys(&guard, channel_id);
        for key in candidates {
            if let Some(resolved_id) = guard.epg.resolve_channel_key(&key) {
                let (now, next) = guard.epg.now_and_next(resolved_id, now_epoch_secs);
                return IptvNowNext {
                    channel_id: channel_id.to_string(),
                    epg_channel_id: Some(resolved_id.to_string()),
                    now,
                    next,
                };
            }
        }

        IptvNowNext {
            channel_id: channel_id.to_string(),
            epg_channel_id: None,
            now: None,
            next: None,
        }
    }

    /// 查询指定频道在 `[start_epoch_secs, end_epoch_secs)` 时间窗口内的全部 EPG 节目。
    pub fn iptv_get_programs_in_window(
        &self,
        channel_id: &str,
        start_epoch_secs: i64,
        end_epoch_secs: i64,
    ) -> Vec<EpgProgram> {
        let Ok(guard) = self.iptv_hub().state.read() else {
            return Vec::new();
        };
        for key in epg_lookup_keys(&guard, channel_id) {
            if let Some(resolved_id) = guard.epg.resolve_channel_key(&key) {
                return guard
                    .epg
                    .programs_in_window(resolved_id, start_epoch_secs, end_epoch_secs);
            }
        }
        Vec::new()
    }

    /// 解析指定 IPTV 频道的播放地址：当频道声明了 `User-Agent`/`Referer`/扩展请求头时自动通过
    /// `LoopbackStreamProxy::register_remote_http_stream` 签发回环代理地址；否则返回直链。
    pub async fn iptv_resolve_playback(&self, channel_id: &str) -> Result<IptvPlaybackTarget> {
        let channel = self
            .iptv_hub()
            .state
            .read()
            .ok()
            .and_then(|s| {
                s.playlists
                    .values()
                    .find_map(|p| p.channels.iter().find(|c| c.id == channel_id).cloned())
            })
            .ok_or_else(|| FiraError::not_found(format!("IPTV channel not found: {channel_id}")))?;

        let headers = channel.request_headers();
        if !headers.is_empty() {
            let proxy_url = self
                .proxy
                .register_remote_http_stream(channel.stream_url.clone(), headers.clone())
                .await?;
            Ok(IptvPlaybackTarget {
                channel_id: channel.id,
                channel_name: channel.name,
                uri: proxy_url,
                via_proxy: true,
                headers,
            })
        } else {
            Ok(IptvPlaybackTarget {
                channel_id: channel.id,
                channel_name: channel.name,
                uri: channel.stream_url,
                via_proxy: false,
                headers: Vec::new(),
            })
        }
    }
}

fn epg_lookup_keys(state: &IptvState, channel_id: &str) -> Vec<String> {
    let mut keys = Vec::new();
    if let Some(ch) = state
        .playlists
        .values()
        .find_map(|p| p.channels.iter().find(|c| c.id == channel_id))
    {
        if let Some(ref tid) = ch.tvg_id {
            if !tid.trim().is_empty() {
                keys.push(tid.trim().to_string());
            }
        }
        if let Some(ref tname) = ch.tvg_name {
            if !tname.trim().is_empty() {
                keys.push(tname.trim().to_string());
            }
        }
        if !ch.name.trim().is_empty() {
            keys.push(ch.name.trim().to_string());
        }
    }
    keys.push(channel_id.to_string());
    keys
}

#[derive(Default)]
struct PendingChannel {
    name: Option<String>,
    duration_secs: i64,
    tvg_id: Option<String>,
    tvg_name: Option<String>,
    tvg_logo: Option<String>,
    tvg_chno: Option<String>,
    group_title: Option<String>,
    catchup: Option<String>,
    catchup_source: Option<String>,
    catchup_days: Option<u32>,
    user_agent: Option<String>,
    referer: Option<String>,
    extra_headers: Vec<(String, String)>,
}

fn parse_extinf_line(rest: &str, ch: &mut PendingChannel) {
    // 查找第一个不在双引号内的逗号，分隔「时长+属性」与「频道名称」
    let mut in_quotes = false;
    let mut comma_pos = None;
    for (i, b) in rest.bytes().enumerate() {
        match b {
            b'"' => in_quotes = !in_quotes,
            b',' if !in_quotes => {
                comma_pos = Some(i);
                break;
            }
            _ => {}
        }
    }

    let (head, display) = match comma_pos {
        Some(idx) => (&rest[..idx], rest[idx + 1..].trim()),
        None => (rest, ""),
    };
    if !display.is_empty() {
        ch.name = Some(display.to_string());
    }

    let head_trimmed = head.trim();
    let dur_end = head_trimmed
        .find(|c: char| c.is_ascii_whitespace())
        .unwrap_or(head_trimmed.len());
    let dur_token = &head_trimmed[..dur_end];
    if let Ok(d) = dur_token.parse::<f64>() {
        ch.duration_secs = d.round() as i64;
    }

    let attrs = parse_m3u_attrs(&head_trimmed[dur_end..]);
    if let Some(v) = attrs.get("tvg-id").or_else(|| attrs.get("channel-id")) {
        ch.tvg_id = Some(v.clone());
    }
    if let Some(v) = attrs.get("tvg-name") {
        ch.tvg_name = Some(v.clone());
    }
    if let Some(v) = attrs.get("tvg-logo").filter(|u| is_http_url(u)) {
        ch.tvg_logo = Some(v.clone());
    }
    if let Some(v) = attrs.get("tvg-chno") {
        ch.tvg_chno = Some(v.clone());
    }
    if let Some(v) = attrs.get("group-title") {
        ch.group_title = Some(v.clone());
    }
    if let Some(v) = attrs.get("catchup") {
        ch.catchup = Some(v.clone());
    }
    if let Some(v) = attrs.get("catchup-source") {
        ch.catchup_source = Some(v.clone());
    }
    if let Some(v) = attrs
        .get("catchup-days")
        .and_then(|s| s.parse::<u32>().ok())
    {
        ch.catchup_days = Some(v);
    }
}

fn parse_m3u_attrs(input: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    let bytes = input.as_bytes();
    let mut i = 0usize;
    while i < bytes.len() {
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        let key_start = i;
        while i < bytes.len() && !bytes[i].is_ascii_whitespace() && bytes[i] != b'=' {
            i += 1;
        }
        let key = input[key_start..i].trim().to_ascii_lowercase();
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() || bytes[i] != b'=' {
            continue;
        }
        i += 1;
        while i < bytes.len() && bytes[i].is_ascii_whitespace() {
            i += 1;
        }
        if i >= bytes.len() {
            break;
        }
        let val = if bytes[i] == b'"' || bytes[i] == b'\'' {
            let q = bytes[i];
            i += 1;
            let val_start = i;
            while i < bytes.len() && bytes[i] != q {
                i += 1;
            }
            let slice = &input[val_start..i];
            if i < bytes.len() {
                i += 1;
            }
            slice.trim().to_string()
        } else {
            let val_start = i;
            while i < bytes.len() && !bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            input[val_start..i].trim().to_string()
        };
        if !key.is_empty() && !val.is_empty() {
            map.insert(key, val);
        }
    }
    map
}

fn apply_vlcopt_directive(rest: &str, ch: &mut PendingChannel) {
    let Some((k, v)) = rest.split_once('=') else {
        return;
    };
    let val = v.trim();
    if val.is_empty() {
        return;
    }
    match k.trim().to_ascii_lowercase().as_str() {
        "http-user-agent" => ch.user_agent = Some(val.to_string()),
        "http-referrer" | "http-referer" => ch.referer = Some(val.to_string()),
        "http-origin" => push_extra_header(&mut ch.extra_headers, "Origin", val),
        _ => {}
    }
}

fn apply_kodiprop_directive(rest: &str, ch: &mut PendingChannel) {
    let Some((k, v)) = rest.split_once('=') else {
        return;
    };
    let val = v.trim();
    if val.is_empty() {
        return;
    }
    match k.trim().to_ascii_lowercase().as_str() {
        "inputstream.adaptive.stream_headers" | "http-headers" => {
            apply_query_style_headers(val, ch);
        }
        "http-user-agent" => ch.user_agent = Some(val.to_string()),
        "http-referrer" | "http-referer" => ch.referer = Some(val.to_string()),
        _ => {}
    }
}

fn apply_query_style_headers(raw: &str, ch: &mut PendingChannel) {
    for pair in raw.split('&') {
        let Some((k, v)) = pair.split_once('=') else {
            continue;
        };
        let key = percent_encoding::percent_decode_str(k.trim())
            .decode_utf8_lossy()
            .trim()
            .to_string();
        let val = percent_encoding::percent_decode_str(v.trim())
            .decode_utf8_lossy()
            .trim()
            .to_string();
        if key.is_empty() || val.is_empty() {
            continue;
        }
        match key.to_ascii_lowercase().as_str() {
            "user-agent" => ch.user_agent = Some(val),
            "referer" | "referrer" => ch.referer = Some(val),
            _ => push_extra_header(&mut ch.extra_headers, &key, &val),
        }
    }
}

fn push_extra_header(headers: &mut Vec<(String, String)>, key: &str, val: &str) {
    if let Some(existing) = headers
        .iter_mut()
        .find(|(k, _)| k.eq_ignore_ascii_case(key))
    {
        existing.1 = val.to_string();
    } else {
        headers.push((key.to_string(), val.to_string()));
    }
}

fn strip_ascii_prefix<'a>(line: &'a str, prefix: &str) -> Option<&'a str> {
    if line.len() >= prefix.len() && line[..prefix.len()].eq_ignore_ascii_case(prefix) {
        Some(&line[prefix.len()..])
    } else {
        None
    }
}

fn is_http_url(raw: &str) -> bool {
    reqwest::Url::parse(raw.trim())
        .map(|u| matches!(u.scheme(), "http" | "https"))
        .unwrap_or(false)
}

fn fallback_channel_name(url: &str) -> String {
    reqwest::Url::parse(url)
        .ok()
        .and_then(|u| {
            u.path_segments()
                .and_then(|mut s| s.next_back())
                .filter(|s| !s.is_empty())
                .map(str::to_string)
        })
        .unwrap_or_else(|| "Live Channel".to_string())
}

fn attr_value(e: &quick_xml::events::BytesStart<'_>, target: &str) -> Option<String> {
    for attr in e.attributes().with_checks(false).flatten() {
        if attr.key.as_ref().eq_ignore_ascii_case(target) {
            if let Ok(val) = attr.normalized_value(XmlVersion::Implicit1_0) {
                let s = val.trim();
                if !s.is_empty() {
                    return Some(s.to_string());
                }
            }
        }
    }
    None
}

fn decode_xml_general_ref(raw: &str) -> Option<char> {
    match raw {
        "amp" => Some('&'),
        "lt" => Some('<'),
        "gt" => Some('>'),
        "quot" => Some('"'),
        "apos" => Some('\''),
        s if s.starts_with("#x") || s.starts_with("#X") => u32::from_str_radix(&s[2..], 16)
            .ok()
            .and_then(char::from_u32),
        s if s.starts_with('#') => s[1..].parse::<u32>().ok().and_then(char::from_u32),
        _ => None,
    }
}

/// Howard Hinnant 公历日期转 Unix 纪元天数（精确支持闰年与百年规则）。
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let m = month + if month > 2 { -3 } else { 9 };
    let doy = (153 * m + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

fn make_playlist_id(name: &str, source_url: Option<&str>) -> String {
    let key = format!("{}|{}", name.trim(), source_url.unwrap_or(""));
    let hash = hex::encode(&digest(&SHA256, key.as_bytes()).as_ref()[..8]);
    format!("pl-{hash}")
}

fn make_channel_id(playlist_id: &str, stream_url: &str, name: &str, idx: usize) -> String {
    let key = format!("{playlist_id}|{stream_url}|{name}|{idx}");
    let hash = hex::encode(&digest(&SHA256, key.as_bytes()).as_ref()[..8]);
    format!("ch-{hash}")
}

fn sanitize_id(raw: &str) -> String {
    raw.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '-' | '_') {
                c
            } else {
                '_'
            }
        })
        .collect()
}

fn write_json_atomic<T: Serialize>(path: &Path, value: &T) -> Result<()> {
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    std::fs::create_dir_all(parent)?;
    let file_name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("data.json");
    let tmp = parent.join(format!(".{file_name}.{}.tmp", std::process::id()));
    let json = serde_json::to_string_pretty(value)
        .map_err(|e| FiraError::internal(format!("serialize iptv JSON: {e}")))?;
    std::fs::write(&tmp, json)?;
    if let Err(err) = std::fs::rename(&tmp, path) {
        let _ = std::fs::remove_file(&tmp);
        return Err(FiraError::from(err));
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// 纯 Rust RFC 1952 (Gzip) + RFC 1951 (DEFLATE) 有限输出解压器（用于 `.xml.gz` EPG）
// ---------------------------------------------------------------------------

/// 安全解压 Gzip（`.xml.gz`）字节流，严格限制最大输出体积以防御压缩炸弹。
pub fn gunzip_bounded(input: &[u8], max_output: usize) -> Result<Vec<u8>> {
    if input.len() < 18 || input[0] != 0x1F || input[1] != 0x8B {
        return Err(FiraError::new(ErrorCode::Decode, "invalid gzip header"));
    }
    if input[2] != 8 {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "unsupported gzip compression method",
        ));
    }
    let flags = input[3];
    let mut pos = 10usize;

    if (flags & 0x04) != 0 {
        if pos + 2 > input.len() {
            return Err(FiraError::new(ErrorCode::Decode, "truncated gzip FEXTRA"));
        }
        let xlen = u16::from_le_bytes([input[pos], input[pos + 1]]) as usize;
        pos = pos.saturating_add(2 + xlen);
    }
    if (flags & 0x08) != 0 {
        while pos < input.len() && input[pos] != 0 {
            pos += 1;
        }
        pos += 1;
    }
    if (flags & 0x10) != 0 {
        while pos < input.len() && input[pos] != 0 {
            pos += 1;
        }
        pos += 1;
    }
    if (flags & 0x02) != 0 {
        pos += 2;
    }
    if pos + 8 > input.len() {
        return Err(FiraError::new(ErrorCode::Decode, "truncated gzip payload"));
    }

    let deflate_slice = &input[pos..input.len() - 8];
    let out = inflate_raw_bounded(deflate_slice, max_output)?;

    let expected_crc = u32::from_le_bytes([
        input[input.len() - 8],
        input[input.len() - 7],
        input[input.len() - 6],
        input[input.len() - 5],
    ]);
    let actual_crc = crc32_ieee(&out);
    if actual_crc != expected_crc {
        return Err(FiraError::new(
            ErrorCode::Decode,
            "gzip CRC32 checksum mismatch",
        ));
    }
    Ok(out)
}

fn crc32_ieee(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for &b in data {
        crc ^= u32::from(b);
        for _ in 0..8 {
            let mask = (crc & 1).wrapping_neg();
            crc = (crc >> 1) ^ (0xEDB8_8320 & mask);
        }
    }
    !crc
}

struct BitReader<'a> {
    data: &'a [u8],
    byte_pos: usize,
    bit_buf: u64,
    bit_count: u32,
}

impl<'a> BitReader<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self {
            data,
            byte_pos: 0,
            bit_buf: 0,
            bit_count: 0,
        }
    }

    fn ensure(&mut self, bits: u32) -> Result<()> {
        while self.bit_count < bits {
            if self.byte_pos >= self.data.len() {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    "unexpected EOF in deflate stream",
                ));
            }
            self.bit_buf |= u64::from(self.data[self.byte_pos]) << self.bit_count;
            self.byte_pos += 1;
            self.bit_count += 8;
        }
        Ok(())
    }

    fn read_bits(&mut self, bits: u32) -> Result<u32> {
        if bits == 0 {
            return Ok(0);
        }
        self.ensure(bits)?;
        let val = (self.bit_buf & ((1u64 << bits) - 1)) as u32;
        self.bit_buf >>= bits;
        self.bit_count -= bits;
        Ok(val)
    }

    fn align_byte(&mut self) {
        let drop = self.bit_count % 8;
        self.bit_buf >>= drop;
        self.bit_count -= drop;
    }

    fn read_exact_bytes(&mut self, count: usize) -> Result<Vec<u8>> {
        self.align_byte();
        let mut out = Vec::with_capacity(count);
        for _ in 0..count {
            out.push(self.read_bits(8)? as u8);
        }
        Ok(out)
    }
}

struct HuffmanTree {
    counts: [u16; 16],
    symbols: Vec<u16>,
}

impl HuffmanTree {
    fn from_lengths(lengths: &[u8]) -> Result<Self> {
        let mut counts = [0u16; 16];
        for &len in lengths {
            if len as usize >= 16 {
                return Err(FiraError::new(ErrorCode::Decode, "invalid huffman length"));
            }
            if len > 0 {
                counts[len as usize] += 1;
            }
        }
        let mut offsets = [0u16; 16];
        let mut sum = 0u16;
        for bits in 1..16 {
            offsets[bits] = sum;
            sum = sum.saturating_add(counts[bits]);
        }
        let mut symbols = vec![0u16; sum as usize];
        for (sym, &len) in lengths.iter().enumerate() {
            if len > 0 {
                let idx = offsets[len as usize] as usize;
                if idx < symbols.len() {
                    symbols[idx] = sym as u16;
                    offsets[len as usize] += 1;
                }
            }
        }
        Ok(Self { counts, symbols })
    }

    fn decode(&self, reader: &mut BitReader<'_>) -> Result<u16> {
        let mut code = 0i32;
        let mut first = 0i32;
        let mut index = 0i32;
        for len in 1..16 {
            code |= reader.read_bits(1)? as i32;
            let count = i32::from(self.counts[len]);
            if code - count < first {
                let sym_idx = (index + (code - first)) as usize;
                return self.symbols.get(sym_idx).copied().ok_or_else(|| {
                    FiraError::new(ErrorCode::Decode, "huffman symbol out of range")
                });
            }
            index += count;
            first = (first + count) << 1;
            code <<= 1;
        }
        Err(FiraError::new(ErrorCode::Decode, "invalid huffman code"))
    }
}

fn inflate_raw_bounded(input: &[u8], max_output: usize) -> Result<Vec<u8>> {
    const LEN_BASE: [usize; 29] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
        131, 163, 195, 227, 258,
    ];
    const LEN_EXTRA: [u32; 29] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
    ];
    const DIST_BASE: [usize; 30] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
        2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
    ];
    const DIST_EXTRA: [u32; 30] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12,
        13, 13,
    ];
    const CL_ORDER: [usize; 19] = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
    ];

    let mut reader = BitReader::new(input);
    let mut out = Vec::new();

    loop {
        let bfinal = reader.read_bits(1)?;
        let btype = reader.read_bits(2)?;
        match btype {
            0 => {
                reader.align_byte();
                let len = reader.read_bits(16)? as usize;
                let nlen = reader.read_bits(16)? as usize;
                if (len ^ 0xFFFF) != nlen {
                    return Err(FiraError::new(
                        ErrorCode::Decode,
                        "invalid stored deflate block length",
                    ));
                }
                if out.len().saturating_add(len) > max_output {
                    return Err(FiraError::invalid(
                        "gzip decompressed payload exceeds limit",
                    ));
                }
                let raw = reader.read_exact_bytes(len)?;
                out.extend_from_slice(&raw);
            }
            1 | 2 => {
                let (lit_tree, dist_tree) = if btype == 1 {
                    let mut lit_lens = vec![0u8; 288];
                    for b in &mut lit_lens[0..144] {
                        *b = 8;
                    }
                    for b in &mut lit_lens[144..256] {
                        *b = 9;
                    }
                    for b in &mut lit_lens[256..280] {
                        *b = 7;
                    }
                    for b in &mut lit_lens[280..288] {
                        *b = 8;
                    }
                    let dist_lens = vec![5u8; 32];
                    (
                        HuffmanTree::from_lengths(&lit_lens)?,
                        HuffmanTree::from_lengths(&dist_lens)?,
                    )
                } else {
                    let hlit = reader.read_bits(5)? as usize + 257;
                    let hdist = reader.read_bits(5)? as usize + 1;
                    let hclen = reader.read_bits(4)? as usize + 4;
                    let mut cl_lens = [0u8; 19];
                    for i in 0..hclen {
                        cl_lens[CL_ORDER[i]] = reader.read_bits(3)? as u8;
                    }
                    let cl_tree = HuffmanTree::from_lengths(&cl_lens)?;
                    let total = hlit + hdist;
                    let mut all_lens = Vec::with_capacity(total);
                    while all_lens.len() < total {
                        let sym = cl_tree.decode(&mut reader)?;
                        match sym {
                            0..=15 => all_lens.push(sym as u8),
                            16 => {
                                let prev = *all_lens.last().ok_or_else(|| {
                                    FiraError::new(ErrorCode::Decode, "repeat with no prev length")
                                })?;
                                let repeat = reader.read_bits(2)? as usize + 3;
                                for _ in 0..repeat {
                                    all_lens.push(prev);
                                }
                            }
                            17 => {
                                let repeat = reader.read_bits(3)? as usize + 3;
                                all_lens.resize(all_lens.len() + repeat, 0);
                            }
                            18 => {
                                let repeat = reader.read_bits(7)? as usize + 11;
                                all_lens.resize(all_lens.len() + repeat, 0);
                            }
                            _ => {
                                return Err(FiraError::new(
                                    ErrorCode::Decode,
                                    "invalid code-length symbol",
                                ));
                            }
                        }
                    }
                    if all_lens.len() < total {
                        return Err(FiraError::new(ErrorCode::Decode, "truncated huffman table"));
                    }
                    (
                        HuffmanTree::from_lengths(&all_lens[..hlit])?,
                        HuffmanTree::from_lengths(&all_lens[hlit..total])?,
                    )
                };

                loop {
                    let sym = lit_tree.decode(&mut reader)?;
                    match sym {
                        0..=255 => {
                            if out.len() >= max_output {
                                return Err(FiraError::invalid(
                                    "gzip decompressed payload exceeds limit",
                                ));
                            }
                            out.push(sym as u8);
                        }
                        256 => break,
                        257..=285 => {
                            let idx = (sym - 257) as usize;
                            let length = LEN_BASE[idx] + reader.read_bits(LEN_EXTRA[idx])? as usize;
                            let dsym = dist_tree.decode(&mut reader)? as usize;
                            if dsym >= DIST_BASE.len() {
                                return Err(FiraError::new(
                                    ErrorCode::Decode,
                                    "invalid deflate distance symbol",
                                ));
                            }
                            let dist =
                                DIST_BASE[dsym] + reader.read_bits(DIST_EXTRA[dsym])? as usize;
                            if dist == 0 || dist > out.len() {
                                return Err(FiraError::new(
                                    ErrorCode::Decode,
                                    "deflate distance exceeds output history",
                                ));
                            }
                            if out.len().saturating_add(length) > max_output {
                                return Err(FiraError::invalid(
                                    "gzip decompressed payload exceeds limit",
                                ));
                            }
                            for _ in 0..length {
                                let b = out[out.len() - dist];
                                out.push(b);
                            }
                        }
                        _ => {
                            return Err(FiraError::new(
                                ErrorCode::Decode,
                                "invalid deflate literal/length symbol",
                            ));
                        }
                    }
                }
            }
            _ => {
                return Err(FiraError::new(
                    ErrorCode::Decode,
                    "reserved deflate block type",
                ));
            }
        }
        if bfinal != 0 {
            break;
        }
    }
    Ok(out)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use axum::http::{header, HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    use axum::routing::get;
    use axum::Router;
    use std::sync::Arc;

    fn temp_iptv_dir(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "fira_core_iptv_{tag}_{}_{}",
            std::process::id(),
            now_ms()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    /// 构造标准 Gzip 封装（使用 RFC 1951 Stored 块）以零外部依赖测试 `.xml.gz` 解析。
    fn make_stored_gzip(payload: &[u8]) -> Vec<u8> {
        let mut out = vec![0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0xFF];
        let mut offset = 0usize;
        while offset < payload.len() || (payload.is_empty() && offset == 0) {
            let remaining = payload.len() - offset;
            let chunk_len = remaining.min(65_535);
            let is_final = offset + chunk_len >= payload.len();
            out.push(if is_final { 0x01 } else { 0x00 });
            let len16 = chunk_len as u16;
            out.extend_from_slice(&len16.to_le_bytes());
            out.extend_from_slice(&(!len16).to_le_bytes());
            out.extend_from_slice(&payload[offset..offset + chunk_len]);
            offset += chunk_len;
            if payload.is_empty() {
                break;
            }
        }
        let crc = crc32_ieee(payload);
        let isize32 = (payload.len() as u32).to_le_bytes();
        out.extend_from_slice(&crc.to_le_bytes());
        out.extend_from_slice(&isize32);
        out
    }

    #[test]
    fn parses_extended_m3u_attributes_vlcopt_kodiprop_and_catchup() {
        let m3u = r#"#EXTM3U url-tvg="https://epg.example.invalid/guide.xml,https://epg.example.invalid/backup.xml.gz"
#EXTINF:-1 tvg-id="ch.news" tvg-name="World News, HD" tvg-logo="https://img.example.invalid/news.png" tvg-chno="101" group-title="News" catchup="default" catchup-source="https://catchup.example.invalid/news?start={start}&end={end}" catchup-days="7",World News HD
#EXTVLCOPT:http-user-agent=FiraIptvUA/1.0
#EXTVLCOPT:http-referrer=https://portal.example.invalid/
#KODIPROP:inputstream.adaptive.stream_headers=Origin=https%3A%2F%2Fportal.example.invalid
https://live.example.invalid/news/index.m3u8

#EXTINF:-1 tvg-id="ch.sports",Sports Direct
#EXTGRP:Sports
https://live.example.invalid/sports.m3u8|User-Agent=PipeUA%2F2.0

#EXTINF:-1,Unsafe Blocked
file:///etc/passwd
"#;

        let parsed = parse_m3u(m3u);
        assert_eq!(parsed.meta.epg_urls.len(), 2);
        assert_eq!(parsed.channels.len(), 2);

        let ch0 = &parsed.channels[0];
        assert_eq!(ch0.name, "World News HD");
        assert_eq!(ch0.tvg_id.as_deref(), Some("ch.news"));
        assert_eq!(ch0.tvg_name.as_deref(), Some("World News, HD"));
        assert_eq!(ch0.tvg_chno.as_deref(), Some("101"));
        assert_eq!(ch0.group_title.as_deref(), Some("News"));
        assert_eq!(ch0.catchup.as_deref(), Some("default"));
        assert_eq!(ch0.catchup_days, Some(7));
        assert_eq!(ch0.user_agent.as_deref(), Some("FiraIptvUA/1.0"));
        assert_eq!(
            ch0.referer.as_deref(),
            Some("https://portal.example.invalid/")
        );
        assert_eq!(
            ch0.extra_headers,
            vec![(
                "Origin".to_string(),
                "https://portal.example.invalid".to_string()
            )]
        );

        let ch1 = &parsed.channels[1];
        assert_eq!(ch1.group_title.as_deref(), Some("Sports"));
        assert_eq!(ch1.user_agent.as_deref(), Some("PipeUA/2.0"));

        // 验证回看模板构造
        let model = IptvChannel {
            id: "ch-1".to_string(),
            playlist_id: "pl-1".to_string(),
            name: ch0.name.clone(),
            stream_url: ch0.stream_url.clone(),
            tvg_id: ch0.tvg_id.clone(),
            tvg_name: ch0.tvg_name.clone(),
            tvg_logo: ch0.tvg_logo.clone(),
            tvg_chno: ch0.tvg_chno.clone(),
            group_title: ch0.group_title.clone(),
            catchup: ch0.catchup.clone(),
            catchup_source: ch0.catchup_source.clone(),
            catchup_days: ch0.catchup_days,
            user_agent: ch0.user_agent.clone(),
            referer: ch0.referer.clone(),
            extra_headers: ch0.extra_headers.clone(),
            is_favorite: false,
        };
        assert_eq!(
            build_catchup_url(&model, 1_700_000_000, 1_700_003_600).as_deref(),
            Some("https://catchup.example.invalid/news?start=1700000000&end=1700003600")
        );
    }

    #[test]
    fn parses_xmltv_timezones_gzip_and_computes_now_and_next() {
        // 2026-12-23 20:00:00 +0800 == 2026-12-23 12:00:00 UTC
        let t_utc = parse_xmltv_timestamp("20261223120000 +0000").unwrap();
        let t_cn = parse_xmltv_timestamp("20261223200000 +0800").unwrap();
        assert_eq!(t_utc, t_cn);

        let xml = r#"<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="ch.news">
    <display-name>World News HD</display-name>
    <icon src="https://img.example.invalid/news.png" />
  </channel>
  <programme start="20261223190000 +0800" stop="20261223200000 +0800" channel="ch.news">
    <title>Evening News &amp; Weather</title>
    <desc>Daily headlines</desc>
    <category>News</category>
  </programme>
  <programme start="20261223200000 +0800" stop="20261223210000 +0800" channel="ch.news">
    <title>Cinema Documentary</title>
    <category>Documentary</category>
  </programme>
</tv>"#;

        let gz = make_stored_gzip(xml.as_bytes());
        let schedule = EpgSchedule::parse_xmltv_bytes(&gz).unwrap();
        assert_eq!(schedule.total_programs(), 2);

        let mid_first = parse_xmltv_timestamp("20261223193000 +0800").unwrap();
        let (now, next) = schedule.now_and_next("ch.news", mid_first);
        assert_eq!(now.unwrap().title, "Evening News & Weather");
        assert_eq!(next.unwrap().title, "Cinema Documentary");

        let window = schedule.programs_in_window(
            "World News HD",
            parse_xmltv_timestamp("20261223194500 +0800").unwrap(),
            parse_xmltv_timestamp("20261223201500 +0800").unwrap(),
        );
        assert_eq!(window.len(), 2);
    }

    #[tokio::test]
    async fn iptv_hub_persists_filters_favorites_epg_and_proxies_header_gated_hls() {
        let base_holder = Arc::new(tokio::sync::Mutex::new(String::new()));
        let base_for_m3u = base_holder.clone();

        let app = Router::new()
            .route(
                "/playlist.m3u",
                get(move || {
                    let b = base_for_m3u.clone();
                    async move {
                        let base = b.lock().await.clone();
                        format!(
                            "#EXTM3U url-tvg=\"{base}/epg.xml.gz\"\n\
                             #EXTINF:-1 tvg-id=\"ch.protected\" group-title=\"Cinema\",Protected 4K\n\
                             #EXTVLCOPT:http-user-agent=FiraIptvTestUA/1.0\n\
                             #EXTVLCOPT:http-referrer={base}/\n\
                             {base}/live/protected.m3u8\n\
                             #EXTINF:-1 tvg-id=\"ch.open\" group-title=\"Public\",Open Stream\n\
                             {base}/live/open.m3u8\n"
                        )
                    }
                }),
            )
            .route(
                "/epg.xml.gz",
                get(|| async {
                    let xml = r#"<tv><channel id="ch.protected"><display-name>Protected 4K</display-name></channel><programme start="20261223100000 +0000" stop="20261223120000 +0000" channel="ch.protected"><title>Live Feature</title></programme><programme start="20261223120000 +0000" stop="20261223130000 +0000" channel="ch.protected"><title>Next Show</title></programme></tv>"#;
                    make_stored_gzip(xml.as_bytes())
                }),
            )
            .route(
                "/live/protected.m3u8",
                get(|headers: HeaderMap| async move {
                    let ok = headers
                        .get(header::USER_AGENT)
                        .and_then(|v| v.to_str().ok())
                        == Some("FiraIptvTestUA/1.0")
                        && headers.get(header::REFERER).is_some();
                    if !ok {
                        return (StatusCode::FORBIDDEN, "forbidden").into_response();
                    }
                    (
                        StatusCode::OK,
                        "#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4.0,\nseg.ts\n#EXT-X-ENDLIST\n",
                    )
                        .into_response()
                }),
            )
            .route(
                "/live/seg.ts",
                get(|headers: HeaderMap| async move {
                    let ok = headers
                        .get(header::USER_AGENT)
                        .and_then(|v| v.to_str().ok())
                        == Some("FiraIptvTestUA/1.0")
                        && headers.get(header::REFERER).is_some();
                    if !ok {
                        return (StatusCode::FORBIDDEN, "forbidden").into_response();
                    }
                    (StatusCode::OK, b"IPTV-PROXIED-LIVE-TS".to_vec()).into_response()
                }),
            );

        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let base = format!("http://{addr}");
        *base_holder.lock().await = base.clone();
        let server = tokio::spawn(async move {
            let _ = axum::serve(listener, app).await;
        });

        let dir = temp_iptv_dir("e2e");
        let core = FiraCore::open(dir.join("data"), None).await.unwrap();

        // 1. 导入远端 M3U 并自动发现 EPG 地址
        let pl = core
            .iptv_import_m3u_url("My Live TV", &format!("{base}/playlist.m3u"))
            .await
            .unwrap();
        assert_eq!(pl.channel_count, 2);
        assert_eq!(pl.epg_urls, vec![format!("{base}/epg.xml.gz")]);

        // 2. 分组、关键词与收藏筛选
        assert_eq!(
            core.iptv_list_groups(Some(&pl.id)),
            vec!["Cinema".to_string(), "Public".to_string()]
        );
        let cinema = core.iptv_list_channels(Some(&pl.id), Some("Cinema"), None, false);
        assert_eq!(cinema.len(), 1);
        let protected_id = cinema[0].id.clone();

        assert!(core.iptv_toggle_favorite(&protected_id).unwrap());
        assert_eq!(core.iptv_list_channels(None, None, None, true).len(), 1);

        // 3. 刷新 .xml.gz EPG 并查询当前/下一档节目
        let loaded_progs = core.iptv_refresh_epg(&pl.epg_urls[0]).await.unwrap();
        assert_eq!(loaded_progs, 2);
        let ts = parse_xmltv_timestamp("20261223110000 +0000").unwrap();
        let nn = core.iptv_get_now_next(&protected_id, ts);
        assert_eq!(nn.now.unwrap().title, "Live Feature");
        assert_eq!(nn.next.unwrap().title, "Next Show");

        // 4. 带自定义请求头频道走本机 127.0.0.1 代理播放，无头频道返回直链
        let target = core.iptv_resolve_playback(&protected_id).await.unwrap();
        assert!(target.via_proxy);
        assert!(target.uri.starts_with("http://127.0.0.1:"));

        let http = reqwest::Client::new();
        let m3u8 = http
            .get(&target.uri)
            .send()
            .await
            .unwrap()
            .text()
            .await
            .unwrap();
        let ts_rel = m3u8
            .lines()
            .find(|l| l.starts_with("/hls/") && l.ends_with(".ts"))
            .expect("rewritten hls segment");
        let ts_resp = http
            .get(format!("http://{}{ts_rel}", core.proxy().local_addr()))
            .send()
            .await
            .unwrap();
        assert_eq!(ts_resp.status(), StatusCode::OK);
        assert_eq!(
            ts_resp.bytes().await.unwrap().as_ref(),
            b"IPTV-PROXIED-LIVE-TS"
        );

        let open_ch = core.iptv_list_channels(Some(&pl.id), Some("Public"), None, false);
        let open_target = core.iptv_resolve_playback(&open_ch[0].id).await.unwrap();
        assert!(!open_target.via_proxy);
        assert_eq!(open_target.uri, format!("{base}/live/open.m3u8"));

        // 5. 验证重启持久化和删除
        let reopened = FiraCore::open(dir.join("data"), None).await.unwrap();
        assert_eq!(reopened.iptv_list_playlists().len(), 1);
        assert_eq!(reopened.iptv_list_channels(None, None, None, true).len(), 1);
        assert!(reopened.iptv_delete_playlist(&pl.id).unwrap());
        assert!(reopened.iptv_list_playlists().is_empty());

        server.abort();
        let _ = std::fs::remove_dir_all(&dir);
    }
}
